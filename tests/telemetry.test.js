import test from 'node:test';
import assert from 'node:assert/strict';
import { createTelemetry } from '../src/telemetry.js';

function browser() {
  const memory = new Map(), tasks = new Map(), listeners = {}, calls = [];
  let time = 1800000000000;
  const target = {
    crypto, navigator: {},
    localStorage: {
      getItem: key => memory.get(key),
      setItem: (key, value) => memory.set(key, value),
      removeItem: key => memory.delete(key),
    },
    addEventListener: (name, fn) => { listeners[name] = fn; },
    setTimeout(fn, delay) { tasks.set(fn, time + delay); return fn; },
    clearTimeout: fn => tasks.delete(fn),
    async fetch(url, options) {
      calls.push({ url, time, ...options });
      return target.respond();
    },
    respond: () => Response.json({ code: 0 }),
  };
  const open = () => createTelemetry(target, { now: () => Math.floor(time / 1000) });
  async function flush() {
    await new Promise(resolve => setImmediate(resolve));
    for (let count = 0; tasks.size; count++) {
      assert.ok(count < 80, 'retry loop is bounded');
      const [fn, when] = [...tasks].sort((a, b) => a[1] - b[1])[0];
      time = Math.max(time, when);
      tasks.delete(fn);
      await fn();
    }
  }
  return { open, calls, flush, target, memory, listeners, advance: seconds => { time += 1000 * seconds; } };
}

test('startup retries the original payload at most twice and honors Retry-After', async () => {
  const b = browser();
  b.target.respond = () => b.calls.length === 1
    ? new Response('', { status: 429, headers: { 'Retry-After': '60' } })
    : new Response('', { status: 503 });
  const client = b.open();
  await client.setConsent('startup', true);
  client.start();
  client.start();
  await b.flush();
  assert.equal(b.calls.length, 3);
  assert.equal(new Set(b.calls.map(req => req.body)).size, 1);
  assert.ok(b.calls[1].time - b.calls[0].time >= 60000);
  assert.ok(b.calls[2].time - b.calls[1].time >= 30000);
  b.target.respond = () => new Response('', { status: 403 });
  b.open().start();
  await b.flush();
  assert.equal(b.calls.length, 4);
  assert.notEqual(b.calls[3].body, b.calls[0].body);
});

test('offline reports are sanitized, capped, replayed five per launch and expired', async () => {
  const b = browser();
  const client = b.open();
  client.start();
  await client.setConsent('diagnostics', true);
  b.target.respond = () => { throw new Error('offline'); };
  for (let n = 0; n < 22; n++) {
    await client.record('GameLoad');
    await b.flush();
    b.advance(61);
  }
  assert.equal(client.settings().pending.length, 20);
  const expected = client.settings().pending[0];
  const [key] = b.memory.keys();
  const state = JSON.parse(b.memory.get(key));
  state.pending[0].message = 'not safe';
  b.memory.set(key, JSON.stringify(state));
  b.calls.length = 0;
  b.target.respond = () => Response.json({ code: 0 });
  b.open().start();
  await b.flush();
  assert.equal(b.calls.length, 5);
  const first = JSON.parse(b.calls[0].body);
  assert.equal(first.timestamp, expected.time);
  assert.equal(first.event_id, expected.id);
  assert.doesNotMatch(b.calls[0].body, /not safe/);
  assert.equal(client.settings().pending.length, 15);
  b.advance(604801);
  b.open().start();
  await b.flush();
  assert.equal(JSON.parse(b.memory.get(key)).pending.length, 0);
});

test('storage failure and withdrawal suppress sending; startup is discarded on exit', async () => {
  const b = browser();
  const client = b.open();
  client.start();
  const set = b.target.localStorage.setItem;
  b.target.localStorage.setItem = () => { throw new Error('quota'); };
  assert.equal(await client.setConsent('startup', true), false);
  assert.deepEqual(b.calls, []);
  b.target.localStorage.setItem = set;
  await client.setConsent('diagnostics', true);
  await client.record('ScriptError');
  await client.setConsent('diagnostics', false);
  assert.equal(client.settings().pending.length, 0);
  await client.setConsent('startup', true);
  b.listeners.pagehide();
  await b.flush();
  assert.equal(b.calls.length, 0);
});

test('a failed settings write cannot revive consent after withdrawal', async () => {
  const b = browser();
  const client = b.open();
  client.start();
  await client.setConsent('diagnostics', true);
  await client.record('ScriptError');
  const set = b.target.localStorage.setItem;
  b.target.localStorage.setItem = () => { throw new Error('quota'); };
  assert.equal(await client.setConsent('diagnostics', false), false);
  b.target.localStorage.setItem = set;
  await client.record('PageLoad');
  const next = b.open();
  next.start();
  await b.flush();
  assert.equal(client.settings().diagnostics, false);
  assert.equal(next.settings().diagnostics, false);
  assert.equal(b.calls.length, 0);
});

test('a pending startup cannot transfer to a new installation in another tab', async () => {
  const b = browser();
  const client = b.open();
  await client.setConsent('startup', true);
  client.start();
  b.memory.clear();
  await b.open().setConsent('startup', true);
  b.listeners.storage({ key: null });
  await b.flush();
  assert.equal(b.calls.length, 0);
});

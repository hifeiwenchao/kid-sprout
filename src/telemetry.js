import manifest from '../package.json' with { type: 'json' };

const { version } = manifest;
const KEY = 'kid-sprout:telemetry:v1';
const UUID = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const VERSION = /^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$/;
const messages = new Map([
  ['PageLoad', '学习页面加载失败'], ['GameLoad', '游戏加载失败'],
  ['ScriptError', '页面出现未处理异常'], ['UnhandledRejection', '异步任务未完成'],
]);
const blank = () => ({ startup: false, diagnostics: false, pending: [] });

// Stored reports are untrusted. Rebuild requests from a short list of safe fields.
function read(storage, now) {
  const raw = storage.getItem(KEY);
  let state;
  try { state = JSON.parse(raw || 'null'); } catch { return blank(); }
  if (typeof state?.id !== 'string' || !UUID.test(state.id)) return blank();
  // Consent is separate from the queue. A concurrent queue write must never turn it back on.
  const startup = storage.getItem(KEY + ':startup') === state.id;
  const diagnostics = storage.getItem(KEY + ':diagnostics') === state.id;
  const pending = diagnostics && Array.isArray(state.pending) ? state.pending.filter(event =>
    typeof event?.id === 'string' && UUID.test(event.id) && typeof event.version === 'string' &&
    VERSION.test(event.version) && messages.has(event.type) &&
    Number.isInteger(event.time) && event.time >= now - 604800 && event.time <= now + 300
  ).slice(-20).map(({ id, time, version, type }) => ({ id, time, version, type })) : [];
  const retryAt = diagnostics && Number.isFinite(state.retryAt) ? Math.min(state.retryAt, now + 604801) : 0;
  return { id: state.id, startup, diagnostics, pending, retryAt };
}

export function createTelemetry(target, { now = () => Math.floor(Date.now() / 1000), enabled = true } = {}) {
  let active = true, started = false, sent = false;
  const jobs = new Map(), last = new Map();
  const revoked = new Set();
  function current() {
    const state = read(target.localStorage, now());
    for (const kind of revoked) state[kind] = false;
    if (!state.diagnostics) { state.pending = []; state.retryAt = 0; }
    return state;
  }
  function settings() {
    try { return current(); } catch { return blank(); }
  }

  async function update(change, enable) {
    function apply() {
      const state = current();
      if (change(state) === false) return false;
      const { id, pending, retryAt } = state;
      const serialized = JSON.stringify({ id, pending, retryAt });
      target.localStorage.setItem(KEY, serialized);
      if (target.localStorage.getItem(KEY) !== serialized) return false;
      if (enable) target.localStorage.setItem(KEY + ':' + enable, id);
      return true;
    }
    try {
      return target.navigator.locks ? await target.navigator.locks.request(KEY, apply) : apply();
    } catch { return false; }
  }

  function cancel(kind) {
    for (const [id, job] of jobs) {
      if (job.kind !== kind) continue;
      target.clearTimeout(job.timer);
      job.controller?.abort();
      jobs.delete(id);
    }
  }

  function schedule(event, installation, attempt = 0, delay = 0) {
    const kind = event.type ? 'diagnostics' : 'startup';
    if (!enabled || !active || jobs.has(event.id)) return;
    const job = { kind };
    jobs.set(event.id, job);
    job.timer = target.setTimeout(async () => {
      const state = settings();
      const present = kind === 'startup' || state.pending.some(item => item.id === event.id);
      if (!state[kind] || state.id !== installation || !present || now() - event.time > (event.type ? 604800 : 86400)) {
        jobs.delete(event.id);
        return;
      }
      if (event.type && state.retryAt > now()) {
        jobs.delete(event.id);
        schedule(event, installation, attempt, (state.retryAt - now()) * 1000);
        return;
      }
      const payload = {
        app_id: 'kid-sprout', installation_id: installation, event_id: event.id,
        version: event.version, timestamp: event.time, channel: 'web',
      };
      if (event.type) {
        payload.level = 'error';
        payload.exception = { type: event.type, message: messages.get(event.type) };
      } else payload.event = 'startup';
      job.controller = new AbortController();
      const timeout = target.setTimeout(() => job.controller.abort(), 2000);
      let retry = false, retryAfter = 0, remove = false;
      try {
        const response = await target.fetch('/api/telemetry/v1/' + (event.type ? 'crash' : 'report'), {
          method: 'POST', credentials: 'omit', referrerPolicy: 'no-referrer', redirect: 'error',
          headers: { 'Content-Type': 'application/json' }, signal: job.controller.signal,
          body: JSON.stringify(payload),
        });
        retry = response.status === 429 || (response.status >= 500 && response.status <= 599);
        retryAfter = Math.min(604801, Number(response.headers.get('Retry-After')) || 0);
        remove = response.status === 200 ? (await response.json().catch(() => null))?.code === 0 : !retry;
      } catch { retry = true; }
      finally { target.clearTimeout(timeout); }
      if (jobs.get(event.id) !== job) return;
      jobs.delete(event.id);
      const seconds = Math.max(attempt === 0 ? 5 : 30, retryAfter);
      if (event.type && (remove || (retry && retryAfter > 0))) {
        await update(current => {
          if (!current.diagnostics || !current.pending.some(e => e.id === event.id)) return false;
          if (remove) current.pending = current.pending.filter(e => e.id !== event.id);
          else current.retryAt = Math.max(current.retryAt, now() + seconds);
        });
      }
      if (retry && attempt < 2 && settings()[kind]) {
        schedule(event, installation, attempt + 1, seconds * 1000 + Math.random() * 800);
      }
    }, delay);
  }

  function startup() {
    const state = settings();
    if (!started || sent || !state.startup || !target.crypto?.randomUUID) return;
    sent = true;
    schedule({ id: target.crypto.randomUUID(), time: now(), version }, state.id);
  }

  async function setConsent(kind, value) {
    if (!['startup', 'diagnostics'].includes(kind) || typeof value !== 'boolean') return false;
    if (!value) {
      revoked.add(kind);
      cancel(kind);
      // Complete withdrawal synchronously, even if the page is closed before a Web Lock is granted.
      try { target.localStorage.removeItem(KEY + ':' + kind); } catch { return false; }
      revoked.delete(kind);
      if (kind === 'startup') return true;
      last.clear();
      return update(state => !state.diagnostics);
    }
    const saved = await update(state => {
      state.id ??= target.crypto.randomUUID();
    }, kind);
    if (saved) revoked.delete(kind);
    if (saved && kind === 'startup') startup();
    return saved;
  }

  async function record(type) {
    if (!enabled || !active || !messages.has(type) || !target.crypto?.randomUUID) return;
    const consent = settings();
    if (!consent.diagnostics) return;
    const time = now();
    if (time - last.get(type) < 60) return;
    last.set(type, time);
    const event = { id: target.crypto.randomUUID(), time, version, type };
    if (await update(state => {
      if (!state.diagnostics || state.id !== consent.id) return false;
      state.pending = [...state.pending.slice(-19), event];
    })) schedule(event, consent.id);
  }

  function start() {
    if (!enabled || started) return;
    started = true;
    startup();
    if (settings().diagnostics) {
      update(state => state.diagnostics).then(saved => {
        const state = settings();
        if (saved) state.pending.slice(0, 5).forEach(event => schedule(event, state.id));
      });
    }
  }

  if (enabled) {
    target.addEventListener('error', () => record('ScriptError'));
    target.addEventListener('unhandledrejection', () => record('UnhandledRejection'));
    target.addEventListener('storage', event => {
      if (event.key !== null && !event.key.startsWith(KEY)) return;
      const state = settings();
      if (!state.startup) cancel('startup');
      if (!state.diagnostics) { cancel('diagnostics'); last.clear(); }
    });
    target.addEventListener('pagehide', () => {
      active = false;
      cancel('startup');
      cancel('diagnostics');
    });
    target.addEventListener('pageshow', () => { active = true; });
  }
  return { start, record, settings, setConsent };
}

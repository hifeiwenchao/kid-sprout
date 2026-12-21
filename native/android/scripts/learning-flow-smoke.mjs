/**
 * Run with a dedicated phone emulator and the debug app installed:
 * ANDROID_SERIAL=emulator-5554 node scripts/learning-flow-smoke.mjs
 * Uses the current course progress and earns two stars.
 */
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';

const serial = process.env.ANDROID_SERIAL;
assert.match(serial ?? '', /^emulator-\d+$/, 'Select a dedicated emulator with ANDROID_SERIAL');
const app = 'com.feiwenchao.kidsprout';
const adb = (...args) => execFileSync('adb', ['-s', serial, ...args.map(String)], { encoding: 'utf8', timeout: 15000 });
const input = (...args) => adb('shell', 'input', ...args);
let nodes = [];

async function refresh() {
  await delay(350);
  const xml = adb('exec-out', 'uiautomator', 'dump', '/dev/tty');
  assert(xml.includes('package="' + app + '"'), 'Expected the learning app in the foreground');
  nodes = [...xml.matchAll(/<node [^>]*>/g)].map(([tag]) => {
    const text = tag.match(/text="([^"]+)"/)?.[1] ?? tag.match(/content-desc="([^"]+)"/)?.[1] ?? '';
    const [left, top, right, bottom] = tag.match(/bounds="([^"]+)"/)[1].match(/\d+/g).map(Number);
    return {
      text, x: Math.round((left + right) / 2), y: Math.round((top + bottom) / 2), height: bottom - top,
      selected: tag.includes('selected="true"'), left, top, right, bottom,
    };
  });
}

function find(label) {
  return nodes.find(node => node.height > 10 && (typeof label === 'string' ? node.text === label : label.test(node.text)));
}

async function reveal(label) {
  const size = adb('shell', 'wm', 'size').trim().split(' ').at(-1).split('x').map(Number);
  for (let attempt = 0; attempt < 10 && !find(label); attempt++) {
    const x = Math.round(size[0] * 0.8);
    input('swipe', x, Math.round(size[1] * 0.74), x, Math.round(size[1] * 0.39), 420);
    await refresh();
  }
  assert(find(label), 'Missing control ' + label + ' in ' + nodes.map(n => n.text).filter(Boolean).join(', '));
  return find(label);
}

async function tap(label) {
  const { x, y } = await reveal(label);
  input('tap', x, y);
  await refresh();
}

function stars() {
  return Number(find(/^我的成就，已收获/).text.match(/\d+/)[0]);
}

function assertSelected(label) {
  const item = find(label);
  assert(item, 'Missing ' + label);
  assert(nodes.some(n => n.selected && n.left <= item.x && n.right >= item.x && n.top <= item.y && n.bottom >= item.y),
    'Expected selection on ' + label);
}

function assertHomeNavigation() {
  const tabs = ['学习', '画板', '游戏'].map(find);
  assert(tabs.every(Boolean), 'Expected learning, drawing and games tabs');
  assert(tabs[0].x < tabs[1].x && tabs[1].x < tabs[2].x);
  assert(tabs.every(tab => tab.y === tabs[0].y));
  assertSelected('学习');
  const subjects = ['数字', '拼音', '字母'].map(find);
  assert(subjects.every(card => card && card.y === subjects[0].y && card.y < tabs[0].y));
  assert(!find('探索'));
}

async function checkSubjectNavigation() {
  assertHomeNavigation();
  await tap('拼音');
  for (const subject of ['拼音', '字母', '数字']) {
    if (subject !== '拼音') await tap(subject);
    assertSelected('学习');
    assertSelected(subject);
  }
  await tap('返回学习首页');
  assertHomeNavigation();
  await tap(/^拼音天地，/);
  assert(find(/^拼音第 \d+ 课$/));
  input('keyevent', 'BACK');
  await refresh();
  assertSelected('拼音');
  input('keyevent', 'BACK');
  await refresh();
  assertHomeNavigation();
  await tap('画板');
  assertSelected('画板');
  await tap('学习');
  assertHomeNavigation();
}

function nextAfterLetterGame() {
  for (const subject of ['字母森林', '数字乐园', '拼音天地']) {
    const shortcut = find(new RegExp('^' + subject + '，'));
    assert(shortcut, 'Missing direct lesson for ' + subject);
    const action = shortcut.text.split('，')[1];
    if (!action.startsWith('复习')) return action.replace('开始学习', '继续学习');
  }
  return '复习 · 字母 A';
}

async function completeLetterGame() {
  const before = stars();
  for (let round = 1; round <= 5; round++) {
    assert(find('第 ' + round + ' / 5 关'));
    const letter = await reveal(/^[A-Z]$/);
    await tap(letter.text.toLowerCase());
    await tap(round === 5 ? '完成挑战 · 领取星星' : '下一关 →');
  }
  // An updated star count alone used to leave the final round visible in Compose.
  assert.equal(stars(), before + 1);
  assert(find('再玩一次'));
  assert(find('选择其他游戏'));
  assert(!find('完成挑战 · 领取星星'));
}

adb('shell', 'am', 'start', '-S', '-W', '-n', app + '/.MainActivity');
await refresh();
if (find('拒绝并继续')) await tap('拒绝并继续');
const initialStars = stars();
await checkSubjectNavigation();
const next = nextAfterLetterGame();
await tap('游戏');
assertSelected('游戏');
await tap('大小写找朋友');
await completeLetterGame();
await tap('再玩一次');
await completeLetterGame();
await tap(next);
assert(find(next.split(' · ')[1]));
await tap('关闭');
assertSelected('学习');
assertSelected(next.split(' · ')[1].slice(0, 2));
await tap('游戏');
assert(find('最近玩过'));
assert(!find('再玩一次'));
assert.equal(stars(), initialStars + 2);
console.log('PASS: game completion, replay, ' + next + ', return to library and single awards');

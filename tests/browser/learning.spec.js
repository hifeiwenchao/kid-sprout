import { expect, test } from '@playwright/test';

test.beforeEach(async ({ page }) => {
  await page.addInitScript(() => {
    window.SpeechSynthesisUtterance = class {
      constructor(text) { this.text = text; }
    };
    const phrases = [];
    window.spokenPhrases = phrases;
    Object.defineProperty(window, 'speechSynthesis', {
      configurable: true,
      value: {
        getVoices: () => [{ lang: 'zh-CN' }, { lang: 'en-US' }],
        cancel() {},
        speak(utterance) { phrases.push(utterance.text); },
      },
    });
  });
});

test('opening a lesson leaves progress unchanged until the lesson is completed', async ({ page }) => {
  const cases = [
    { route: 'numbers', card: '认识数字 0，零', progress: '0 / 11', completed: '1 / 11' },
    { route: 'alphabet', card: '认识字母 A，小写 a，Apple 苹果', progress: '0 / 26', completed: '1 / 26' },
    { route: 'pinyin', card: '第1课 a o e', progress: '0 / 14', completed: '1 / 14' },
  ];

  for (const { route, card, progress, completed } of cases) {
    await page.goto('/#' + route);
    await page.getByRole('button', { name: card, exact: true }).click();
    await page.getByRole('button', { name: '关闭', exact: true }).click();
    await page.getByRole('link', { name: '探索首页', exact: true }).click();
    await expect(page.locator('[data-subject-progress="' + route + '"]')).toHaveText(progress);

    await page.goto('/#' + route);
    await page.getByRole('button', { name: card, exact: true }).click();
    await page.getByRole('button', { name: /^完成这一课/ }).click();
    await page.getByRole('button', { name: '关闭', exact: true }).click();
    await page.getByRole('link', { name: '探索首页', exact: true }).click();
    await expect(page.locator('[data-subject-progress="' + route + '"]')).toHaveText(completed);
    await page.reload();
    await expect(page.locator('[data-subject-progress="' + route + '"]')).toHaveText(completed);
  }
});

test('fruit lesson counts distinct taps in any order and resets between lessons', async ({ page }) => {
  await page.goto('/#numbers');
  await page.getByRole('button', { name: '认识数字 3，三' }).click();
  const fruits = page.getByRole('dialog').getByRole('button', { name: /^第 [123] 颗草莓$/ });
  await fruits.nth(2).click();
  await expect(fruits.nth(2)).toHaveText('1');
  await fruits.nth(0).click();
  await fruits.nth(2).click();
  await fruits.nth(1).click();
  await expect(fruits.nth(2)).toHaveText('1');
  await expect(page.getByRole('dialog').getByRole('status').filter({ hasText: '已经数了' })).toHaveText('已经数了 3 颗草莓。');
  expect(await page.evaluate(() => window.spokenPhrases.slice(-4))).toEqual(['一', '二', '二', '三']);

  await page.getByRole('button', { name: /^完成这一课/ }).click();
  await page.getByRole('button', { name: '下一个朋友' }).click();
  await page.getByRole('button', { name: '第 4 朵小花' }).click();
  expect(await page.evaluate(() => window.spokenPhrases.at(-1))).toBe('一');
});

test('finishing a legacy numbers game gives a reward and keeps lesson records separate', async ({ page }) => {
  await page.goto('/#games');
  await page.locator('#games [data-play="numbers:find"]').click();
  const dialog = page.getByRole('dialog');
  const numerals = '零一二三四五六七八九十';
  for (let round = 1; round <= 5; round++) {
    const heading = await dialog.getByRole('heading', { level: 2 }).textContent();
    const symbol = heading.match(/「(.)」/)[1];
    await dialog.getByRole('button', { name: '数字 ' + numerals.indexOf(symbol), exact: true }).click();
    await dialog.getByRole('button', { name: round === 5 ? '看看我的小奖励' : '继续下一关' }).click();
  }
  await expect(dialog.getByRole('heading', { name: '你是数字小能手！' })).toBeVisible();
  expect(await page.evaluate(() => {
    const { learned, wins } = JSON.parse(localStorage.getItem('number-garden'));
    return { learned, wins };
  })).toEqual({ learned: [], wins: 1 });
});

test('saved progress continues to count toward course completion', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('number-garden', JSON.stringify({ learned: [0, 1], wins: 3 }));
    localStorage.setItem('sprout-learning', JSON.stringify({ alphabet: ['A'], pinyin: ['lesson-1'] }));
  });
  await page.goto('/#home');
  await expect(page.locator('[data-subject-progress="numbers"]')).toHaveText('2 / 11');
  await expect(page.locator('[data-subject-progress="alphabet"]')).toHaveText('1 / 26');
  await expect(page.locator('[data-subject-progress="pinyin"]')).toHaveText('1 / 14');
  await page.getByRole('button', { name: '数字好朋友 下一位朋友：数字 2' }).click();
  await expect(page.getByRole('dialog').getByRole('heading', { name: '你好，我是数字二！' })).toBeVisible();
});

import { readFile } from 'node:fs/promises';
import { expect, test } from '@playwright/test';

test('opens a direct link and restores the correct view when navigating history', async ({ page }) => {
  await page.goto('/#pinyin');
  const navigation = page.getByRole('navigation', { name: '主要导航' });
  const pinyin = navigation.getByRole('link', { name: '拼音天地' });
  const drawing = navigation.getByRole('link', { name: '小小画板' });
  const games = navigation.getByRole('link', { name: '游戏大厅' });
  const visiblePage = page.locator('[data-page]:visible');

  await expect(pinyin).toHaveAttribute('aria-current', 'page');
  await expect(visiblePage).toHaveAttribute('id', 'pinyin');
  await drawing.click();
  await expect(page).toHaveURL(/#drawing$/);
  await expect(visiblePage).toHaveAttribute('id', 'drawing');
  await games.click();
  await expect(visiblePage).toHaveAttribute('id', 'games');
  await page.goBack();
  await expect(drawing).toHaveAttribute('aria-current', 'page');
  await expect(visiblePage).toHaveAttribute('id', 'drawing');
  await page.goBack();
  await expect(visiblePage).toHaveAttribute('id', 'pinyin');
  await page.goForward();
  await expect(page).toHaveURL(/#drawing$/);
  await expect(visiblePage).toHaveAttribute('id', 'drawing');
});

test('keeps other views unloaded at startup and preserves focus during rapid navigation', async ({ page }) => {
  const delayedStyles = '/assets/pinyin-*.css';
  let finishLoading;
  const resumeLoading = new Promise(resolve => { finishLoading = resolve; });
  await page.route(delayedStyles, async route => {
    await resumeLoading;
    await route.continue();
  });

  try {
    await page.goto('/');
    const home = page.getByRole('heading', { name: /嗨，小小探险家/ });
    await expect(home).toBeVisible();
    await expect(page.locator('[data-page]:not(#home) > *')).toHaveCount(0);

    const pinyinLoad = page.waitForRequest(delayedStyles);
    const navigation = page.getByRole('navigation', { name: '主要导航' });
    await navigation.getByRole('link', { name: '拼音天地' }).click();
    await pinyinLoad;
    await expect(page.getByText('正在加载…')).toBeVisible();
    await navigation.getByRole('link', { name: '探索首页' }).click();
    await expect(home).toBeFocused();

    finishLoading();
    await expect(page.locator('#pinyin h1')).toBeAttached();
    await expect(page.locator('[data-page]:visible')).toHaveAttribute('id', 'home');
    await expect(home).toBeFocused();
  } finally {
    finishLoading();
  }
});

test('reloads a deep link after its stylesheet fails to load', async ({ page }) => {
  await page.route('/assets/pinyin-*.css', route => route.abort(), { times: 1 });
  await page.goto('/#pinyin');
  await page.getByRole('button', { name: '重新加载' }).click();
  await expect(page.locator('#pinyin h1')).toBeVisible();
  await expect(page.locator('.pinyin-hero')).toHaveCSS('display', 'grid');
  await expect(page).toHaveURL(/#pinyin$/);
});

test('keeps a newer modal open while loading the continue-learning page', async ({ page }) => {
  let resume;
  const pending = new Promise(resolve => { resume = resolve; });
  await page.route('/assets/pinyin-*.css', async route => {
    await pending;
    await route.continue();
  });
  try {
    await page.goto('/');
    await page.locator('[data-continue="pinyin"]').click();
    await expect(page.getByText('正在加载…')).toBeVisible();
    await page.getByRole('button', { name: '查看我的小成就' }).click();
    const dialog = page.getByRole('dialog');
    const title = await dialog.getByRole('heading').first().textContent();
    resume();
    await expect(page.locator('#pinyin h1')).toBeVisible();
    await expect(dialog.getByRole('heading').first()).toHaveText(title);
    await expect(dialog.getByRole('heading').first()).toBeFocused();
  } finally {
    resume();
  }
});

test('retries an incorrect game answer and awards a single win', async ({ page }) => {
  await page.goto('/#games');
  await page.getByRole('button', { name: '关闭声音' }).click();
  await page.getByRole('button', { name: /空空小书架/ }).click();

  const game = page.getByRole('dialog');
  const feedback = game.getByRole('status');
  const submit = game.getByRole('button', { name: '选好啦' });
  const emptyShelves = game.getByRole('button', { name: /空空的/ });
  await game.getByRole('button', { name: /🧸/ }).first().click();
  await submit.click();
  await expect(feedback).toContainText('再试一次');
  await expect(game.getByText('第 1 / 5 关')).toBeVisible();
  await game.getByRole('button', { name: '清空重来' }).click();

  for (let round = 1; round <= 5; round++) {
    await expect(game.getByText(`第 ${round} / 5 关`)).toBeVisible();
    for (const shelf of await emptyShelves.all()) await shelf.click();
    await submit.click();
    await expect(feedback).toContainText('答对啦');
    const next = game.getByRole('button', { name: round < 5 ? '下一关' : '领取小星星' });
    if (round === 5) {
      await next.evaluate(button => {
        button.click();
        button.click();
      });
    } else {
      await next.click();
    }
  }

  await expect(game.getByRole('heading', { name: '小小探险家，真棒！' })).toBeVisible();
  await page.reload();
  await page.getByRole('button', { name: '查看我的小成就' }).click();
  await expect(page.getByRole('dialog')).toContainText(/已经完成\s*1\s*次小游戏/);
});

test('draws using touch, restores ink with undo and redo, and exports a PNG', async ({ page }) => {
  await page.goto('/#drawing');
  const board = page.locator('#drawing-canvas');
  const undo = page.getByRole('button', { name: '撤销上一笔' });
  const redo = page.getByRole('button', { name: '重做上一笔' });
  const centerInk = () => board.evaluate(canvas => (
    canvas.getContext('2d').getImageData(canvas.width / 2, canvas.height / 2, 1, 1).data[3]
  ));

  await expect(undo).toBeDisabled();
  await board.scrollIntoViewIfNeeded();
  const bounds = await board.boundingBox();
  await page.touchscreen.tap(Math.round(bounds.x + bounds.width / 2), Math.round(bounds.y + bounds.height / 2));
  await expect(undo).toBeEnabled();
  await expect.poll(centerInk).toBeGreaterThan(0);

  await undo.click();
  await expect.poll(centerInk).toBe(0);
  await redo.click();
  await expect.poll(centerInk).toBeGreaterThan(0);

  const [download] = await Promise.all([
    page.waitForEvent('download'),
    page.getByRole('button', { name: '保存我的画' }).click(),
  ]);
  expect(download.suggestedFilename()).toMatch(/^萌呀画作-\d{4}-\d{2}-\d{2}\.png$/);
  const png = await readFile(await download.path());
  expect(png.subarray(0, 8).toString('hex')).toBe('89504e470d0a1a0a');
  expect([png.readUInt32BE(16), png.readUInt32BE(20)]).toEqual([1200, 900]);
});

import { test, expect } from '@playwright/test';

async function enable(dialog, control) {
  await control.click();
  const answer = dialog.getByPlaceholder('输入答案');
  await expect(control).not.toBeChecked();
  await answer.fill('0');
  await dialog.getByRole('button', { name: '家长确认开启' }).click();
  await expect(dialog.getByText(/答案不对/)).toBeVisible();
  const [a, b] = (await dialog.locator('form label').textContent()).match(/\d+/g).map(Number);
  await answer.fill(String(a + b));
  await dialog.getByRole('button', { name: '家长确认开启' }).click();
  await expect(control).toBeChecked();
}

test('parent opt-ins are independent and private; startup counts once per document', async ({ page }) => {
  const reports = [];
  await page.route('**/api/telemetry/**', async route => {
    const request = route.request();
    const headers = await request.allHeaders();
    expect(headers.cookie).toBeUndefined();
    expect(headers.referer).toBeUndefined();
    expect(headers['content-type']).toBe('application/json');
    reports.push({ path: new URL(request.url()).pathname, data: request.postDataJSON() });
    await route.fulfill({ json: { code: 0, message: 'ok', data: null } });
  });
  await page.context().addCookies([{ name: 'test', value: 'private', url: 'http://127.0.0.1:4174/' }]);
  await page.goto('/');
  const parents = page.locator('[data-action="parents"]:visible').first();
  const dialog = page.getByRole('dialog');
  const statistics = dialog.getByRole('switch', { name: '启动统计' });
  const errors = dialog.getByRole('switch', { name: '异常日志' });
  await parents.click();
  await expect(statistics).not.toBeChecked();
  await expect(errors).not.toBeChecked();
  await expect.poll(() => dialog.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
  await statistics.click();
  await dialog.getByRole('button', { name: '取消', exact: true }).click();
  expect(reports).toHaveLength(0);
  await enable(dialog, errors);
  await page.evaluate(() => window.dispatchEvent(new ErrorEvent('error', {
    message: 'token=test-secret@example.org', filename: '/Users/private/project.js',
  })));
  await expect.poll(() => reports.length).toBe(1);
  expect(reports[0].path).toBe('/api/telemetry/v1/crash');
  expect(reports[0].data).toMatchObject({ app_id: 'kid-sprout', level: 'error', exception: { type: 'ScriptError' } });
  expect(JSON.stringify(reports)).not.toMatch(/token|private|secret|example.org/);
  await enable(dialog, statistics);
  await expect.poll(() => reports.length).toBe(2);
  expect(reports[1].path).toBe('/api/telemetry/v1/report');
  expect(reports[1].data).toMatchObject({
    app_id: 'kid-sprout', event: 'startup', installation_id: reports[0].data.installation_id,
  });
  await errors.click();
  await expect(errors).not.toBeChecked();
  await dialog.getByText('和宝贝一起出发').click();
  await page.locator('[data-nav="games"]:visible').first().click();
  await expect(page.locator('#games')).toBeVisible();
  await page.reload();
  await expect.poll(() => reports.length).toBe(3);
  expect(reports[2].data.installation_id).toBe(reports[1].data.installation_id);
  expect(reports[2].data.event_id).not.toBe(reports[1].data.event_id);
  await parents.click();
  await expect(errors).not.toBeChecked();
  await statistics.click();
  await expect(statistics).not.toBeChecked();
  await page.reload();
  await parents.click();
  await expect(statistics).not.toBeChecked();
  expect(reports).toHaveLength(3);
});

test('an open parent panel reflects consent changes from another tab', async ({ page, context }) => {
  const requests = [];
  await context.route('**/api/telemetry/**', async route => {
    requests.push(route.request().url());
    await route.fulfill({ json: { code: 0 } });
  });
  const other = await context.newPage();
  for (const tab of [page, other]) {
    await tab.goto('/');
    await tab.locator('[data-action="parents"]:visible').first().click();
  }
  const control = tab => tab.getByRole('switch', { name: '异常日志' });
  await enable(other.getByRole('dialog'), control(other));
  await expect(control(page)).toBeChecked();
  await page.bringToFront();
  await control(page).click();
  await expect(control(other)).not.toBeChecked();
  await other.evaluate(() => window.dispatchEvent(new ErrorEvent('error')));
  await other.reload();
  await other.locator('[data-action="parents"]:visible').first().click();
  await expect(control(other)).not.toBeChecked();
  expect(requests).toHaveLength(0);
});

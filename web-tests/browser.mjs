// Run after scripts/build_web.mjs with Playwright available locally or on NODE_PATH.
import assert from 'node:assert/strict';
import { mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';

const { chromium } = createRequire(import.meta.url)('playwright');
const app = new URL('../outputs/web/index.html', import.meta.url);
const screens = process.env.TASKDECK_SCREEN_DIR;
const errors = [];
const browser = await chromium.launch({ executablePath: process.env.CHROME_PATH || undefined });

async function openPlanner(name, width, height) {
  const mobile = name === 'mobile';
  const page = await browser.newPage({
    viewport: { width, height }, isMobile: mobile, hasTouch: mobile, reducedMotion: 'reduce'
  });
  page.setDefaultTimeout(5000);
  page.on('pageerror', error => errors.push(error.message));
  await page.goto(app.href);
  await page.locator('#list .task').first().waitFor();
  assert.equal(await page.locator('#title').innerText(), 'Today');
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  assert.ok(overflow <= 0, `${name} overflows by ${overflow}px`);
  if (screens) {
    mkdirSync(screens, { recursive: true });
    await page.screenshot({ path: join(screens, name + '.png'), animations: 'disabled' });
  }
  return page;
}

async function checkTasks(page) {
  const tasks = page.locator('#list .task');
  const title = 'Browser smoke check';
  const edited = 'Edited browser check';
  const original = tasks.filter({ hasText: title });
  const task = tasks.filter({ hasText: edited });
  const submit = page.locator('#modal button[type=submit]');
  const quick = page.locator('#quick input');
  await quick.fill(title);
  await quick.press('Enter');
  await original.waitFor();
  await page.locator('#query').fill(title);
  await page.waitForFunction(() => document.querySelectorAll('#list .task').length === 1);
  assert.ok(await original.isVisible(), 'Search should show only the added task');
  await page.locator('#query').fill('');

  await page.reload();
  await original.hover();
  await original.locator('[data-action=edit]').click();
  await page.locator('#modal [name=title]').fill(edited);
  await submit.click();
  await task.hover();
  await task.locator('[data-action=play]').click();
  const pause = page.locator('#focus [data-action=pause]');
  const stop = page.locator('#focus [data-action=stop]');
  await pause.waitFor();
  const panel = page.locator('#focus');
  assert.ok((await panel.innerText()).includes(edited), 'Wrong task in focus');
  const readClock = panel => panel.innerText.match(/\d+(?::\d\d){1,2}/)?.[0];
  const initial = await panel.evaluate(readClock);
  assert.ok(initial, 'Missing focus timer');
  await page.waitForFunction(value => {
    const current = document.querySelector('#focus').innerText.match(/\d+(?::\d\d){1,2}/)?.[0];
    return current && current !== value;
  }, initial);
  await pause.click();
  await pause.waitFor({ state: 'hidden' });
  await page.reload();
  await stop.waitFor();
  assert.ok(!await pause.isVisible(), 'The timer resumed on reload');
  assert.notEqual(await panel.evaluate(readClock), initial, 'Elapsed time reset on reload');
  await stop.click();
  await submit.click();
  await stop.waitFor({ state: 'hidden' });

  await task.locator('[data-action=toggle]').click();
  await page.locator('#example button').click();
  await submit.click();
  await submit.waitFor({ state: 'hidden' });
  await page.reload();
  await task.waitFor();
  assert.equal(await tasks.count(), 1, 'Sample cleanup should preserve only the user task');
  await page.locator('#views [data-view=completed]').click();
  assert.equal(await page.locator('#title').innerText(), 'Completed');
  await task.waitFor();
}

try {
  const desktop = await openPlanner('desktop', 1440, 960);
  const mobile = await openPlanner('mobile', 390, 844);
  await mobile.close();
  await checkTasks(desktop);
  assert.deepEqual(errors, []);
  console.log('TaskDeck layout, task, persistence, focus and sample cleanup checks passed.');
} finally {
  await browser.close();
}

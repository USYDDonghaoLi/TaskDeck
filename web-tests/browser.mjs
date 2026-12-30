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
  const firstRow = await page.locator('#list .task').first().boundingBox();
  assert.ok(firstRow.y < height / 3, `${name} first task starts too low at ${firstRow.y}px`);
  assert.equal(await page.locator('[data-action=new]:visible').count(), 1);
  if (screens) {
    mkdirSync(screens, { recursive: true });
    await page.screenshot({ path: join(screens, name + '.png'), animations: 'disabled' });
  }
  return page;
}

async function checkCompactControls(page) {
  const list = page.locator('#list');
  const originalTop = (await list.boundingBox()).y;
  await page.locator('#filters').click();
  await page.locator('#modal select[name=priority]').selectOption({ label: 'Urgent' });
  await page.locator('#modal button[type=submit]').click();
  assert.equal(await page.locator('#listName').innerText(), 'Urgent');
  assert.equal((await list.boundingBox()).y, originalTop);
  await page.getByRole('button', { name: 'Clear filters' }).click();
  assert.equal((await list.boundingBox()).y, originalTop);

  const plan = page.locator('#planToggle');
  const details = page.locator('#planDetails');
  assert.equal(await plan.getAttribute('aria-expanded'), 'false');
  assert.equal(await plan.locator('.metric').count(), 3);
  await plan.click();
  assert.ok(await details.isVisible());
  await details.locator('[data-action=budget]').click();
  assert.equal(await page.locator('#modalTitle').innerText(), 'Daily budget');
  await page.locator('#modal .icon[data-action=close]').click();
  await plan.click();
  assert.ok(!await details.isVisible());

  const slots = page.locator('#slotToggle');
  const options = page.locator('#slotOptions');
  const results = page.locator('#slotResults');
  await slots.click();
  await options.locator('[data-minutes="30"]').click();
  assert.ok(await results.isVisible());
  assert.ok(!await options.isVisible());
  await slots.click();
  assert.equal(await options.locator('[aria-pressed=true]').getAttribute('data-minutes'), '30');
  await slots.press('Escape');
  assert.ok(!await options.isVisible());
  assert.ok(await results.isVisible());
  await slots.press('Escape');
  assert.ok(!await results.isVisible());
  await slots.click();
  await options.locator('[data-minutes="15"]').click();
  await slots.click();
  await options.locator('[data-minutes="15"]').click();
  assert.ok(!await results.isVisible());

  await slots.click();
  await options.locator('[data-minutes="30"]').click();
  await page.locator('#query').fill('test');
  await page.locator('#query').fill('');
  assert.ok(!await results.isVisible(), 'A previous time slot reappeared after a search');
}

async function checkMobileTimer(page) {
  const choose = async minutes => {
    await page.locator('#slotToggle').click();
    await page.locator(`#slotOptions [data-minutes="${minutes}"]`).click();
    await page.locator('#slotResults .slotMatch').first().click();
  };
  const results = page.locator('#slotResults');
  const jump = page.locator('#jump');
  await choose(15);
  assert.ok(!await results.isVisible(), 'Time suggestions persisted after starting focus');
  await page.locator('#quick').scrollIntoViewIfNeeded();
  const reserved = await page.locator('.workspace').boundingBox();
  const handle = page.locator('#focusHandle');
  await handle.waitFor();
  assert.equal(await page.locator('#jump .jumpTask').textContent(), '', 'Collapsed focus bar exposes the task');
  await handle.tap();
  const timer = await page.locator('#focusDock').boundingBox();
  const expanded = await page.locator('.workspace').boundingBox();
  assert.ok(timer.y + timer.height <= expanded.y + 1 && reserved.y > 0, 'Timer overlaps the task scrollport');
  await jump.tap();
  assert.ok(await page.locator('#focus [data-action=pause]').evaluate(el => document.activeElement === el));
  await choose(30);
  await page.locator('#modal .icon[data-action=close]').click();
  assert.ok(await results.isVisible(), 'Cancelling a switch should keep the previous suggestions');
  await page.locator('#slotResults .slotMatch').first().click();
  await page.locator('#modal [type=submit]').click();
  assert.ok(!await results.isVisible(), 'Time suggestions persisted after switching focus');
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
  const rowClock = task.locator('#rowClock');
  assert.equal(await rowClock.innerText(), await page.locator('#clock').innerText());
  await page.locator('#query').fill(edited);
  assert.equal(await rowClock.innerText(), await page.locator('#clock').innerText());
  const handle = page.locator('#focusHandle'), pin = page.locator('#dockPin');
  await page.mouse.move(1,1);
  await handle.waitFor();
  await handle.press('Enter');
  await pin.press('Enter');
  assert.equal(await pin.getAttribute('aria-pressed'), 'true');
  await page.reload();
  await pin.waitFor();
  assert.equal(await pin.getAttribute('aria-pressed'), 'true');
  assert.equal(await page.locator('#jump strong').innerText(), await page.locator('#clock').innerText());
  await pin.press('Enter');
  await pin.press('Escape');
  await handle.waitFor();
  await stop.waitFor();
  assert.ok(!await pause.isVisible(), 'The timer resumed on reload');
  assert.notEqual(await panel.evaluate(readClock), initial, 'Elapsed time reset on reload');
  await stop.click();
  await submit.click();
  await stop.waitFor({ state: 'hidden' });
  await page.locator('#focusDock').waitFor({state:'hidden'});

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
  await desktop.setViewportSize({width:1260, height:748});
  const sidebar = await desktop.locator('#sidebar').evaluate(el => el.scrollHeight - el.clientHeight);
  assert.ok(sidebar <= 1, 'The sample sidebar needs scrolling to reach Settings');
  const mobile = await openPlanner('mobile', 390, 844);
  await mobile.setViewportSize({width:360, height:780});
  await checkCompactControls(mobile);
  await checkMobileTimer(mobile);
  await mobile.close();
  await checkCompactControls(desktop);
  await checkTasks(desktop);
  assert.deepEqual(errors, []);
  console.log('TaskDeck layout, task, persistence, focus and sample cleanup checks passed.');
} finally {
  await browser.close();
}

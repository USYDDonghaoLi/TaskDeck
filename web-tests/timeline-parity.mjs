import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
import {newDeck, planBlocks, plannerBounds, plannerConflicts, plannerDays, plannerSlot,
  saveTask, smartPreview} from '../web/model.mjs';

const zone = process.env.TZ;
const stamp = value => new Date(value).toISOString().replace('.000Z', 'Z');
const fixtures = [];
for (const day of ['2026-03-08', '2026-11-01', '2026-04-05', '2026-10-04', '2018-11-04',
  '2011-12-29', '2011-12-31', '2028-02-29', '2026-12-31', '2027-01-01']) {
  const {start, end} = plannerBounds(day);
  const deck = newDeck();
  const at = minutes => new Date(start + minutes * 60_000);
  const task = (title, offset, estimatedMinutes, fields = {}) =>
    saveTask(deck, {title, estimatedMinutes, dueAt:offset === null ? null : at(offset), ...fields}, at(-6000));
  task('Inbox', null, 40);
  task('Ended yesterday', -80, 80);
  task('Crosses midnight', -30, 90);
  task('Carry forward', -12, 22);
  task('Morning', 10, 12);
  task('Adjacent', 22, 5);
  task('Same start shorter', 22, 1);
  task('Same start and end', 22, 5);
  task('Transition', 80, 85);
  task('Late meeting', 1200, 60);
  task('Completed', 12, 80, {completedAt:at(90)});
  task('Deleted', 5, 240, {deletedAt:at(30)});
  task('Long plan', (end - start) / 60_000 - 20, 3600);
  task('Tomorrow meeting', (end - start) / 60_000 + 5, 30);
  const placement = stamp(end - 10 * 60_000);
  const conflicts = plannerConflicts(deck, deck.tasks[0], placement);
  assert.deepEqual(conflicts.map(item => item.title), ['Long plan', 'Tomorrow meeting']);
  const blocks = planBlocks(deck, day);
  assert.equal(blocks.length, 9);
  assert.equal(blocks[0].start, stamp(start));
  assert.equal(blocks.at(-1).end, stamp(end));
  for (const block of blocks) {
    const others = blocks.filter(other => other !== block && block.start < other.end && block.end > other.start);
    assert.deepEqual(new Set(block.conflicts.map(item => item.id)), new Set(others.map(other => other.task.id)));
    assert.ok(others.every(other => other.column !== block.column));
    assert.ok(block.column >= 0 && block.column < block.columnCount);
  }
  const slots = [-1, 0, 1, 30, 59, 60, 75, 90, 105, 120, 135, 150, 165, 180, 720, 1439, 1440]
    .map(minute => ({minute, instant:plannerSlot(day, minute)}));
  const week = plannerDays(day, true);
  assert.equal(week.length, zone === 'Pacific/Apia' && day.startsWith('2011-12') ? 6 : 7);
  const smart = smartPreview(deck,deck.tasks.filter(t=>!t.completedAt && !t.deletedAt).slice(0,6).map(t=>t.id),
    day,0,1440,at(17)).map(r=>({id:r.task.id,instant:r.start}));
  fixtures.push({day, week, slots, smart, tasks:deck.tasks, placement, conflicts:conflicts.map(item => item.id),
    blocks:blocks.map(({task, start, end, column, columnCount, conflicts}) =>
      ({id:task.id, start, end, column, columnCount, conflicts:conflicts.map(item => item.id)}))});
}
execFileSync(process.argv[2], ['timeline', zone], {input:JSON.stringify(fixtures)});
console.log('Timeline dates, slots, clipping, columns, conflicts and smart scheduling passed in', zone);

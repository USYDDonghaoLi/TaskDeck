import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  dayKey, effectiveReminderAt, focusPause, focusStart, movePlan, newDeck, parseDeck, planBlocks,
  plannerBounds, plannerConflicts, plannerDays, plannerFits, plannerInstant, plannerSlot, plannerSuggestion,
  saveTask, serializeDeck
} from '../web/model.mjs';

const day = '2026-03-04';
const clock = value => new Date(day + 'T' + value);
const stamp = value => new Date(value).toISOString().replace('.000Z', 'Z');
const task = (deck, title, dueAt, estimatedMinutes = 30, fields = {}) =>
  saveTask(deck, {title, dueAt, estimatedMinutes, ...fields}, clock('06:00'));

function setZone(t, name) {
  const previous = process.env.TZ;
  t.after(() => {
    if (previous === undefined) delete process.env.TZ;
    else process.env.TZ = previous;
  });
  process.env.TZ = name;
}

test('day and week navigation uses actual local dates and Monday bounds', () => {
  assert.deepEqual(plannerDays(clock('22:55'), false), [day]);
  assert.deepEqual(plannerDays('2026-03-08', true),
    ['2026-03-02', '2026-03-03', day, '2026-03-05', '2026-03-06', '2026-03-07', '2026-03-08']);
  assert.deepEqual(plannerDays('2026-12-28', true),
    ['2026-12-28', '2026-12-29', '2026-12-30', '2026-12-31', '2027-01-01', '2027-01-02', '2027-01-03']);
  assert.deepEqual(plannerDays('2028-02-29'), ['2028-02-29']);
  for (const invalid of ['2026-02-29', '2026-13-03', '1582-12-31', '2026-04-31']) {
    assert.deepEqual(plannerDays(invalid), []);
    assert.equal(plannerSlot(invalid, 700), null);
  }
  for (const bad of [-1, 1440, 2.5, Infinity, '540', null]) assert.equal(plannerSlot(day, bad), null);
  assert.equal(plannerSlot(day, 0), stamp(clock('00:00')));
  assert.equal(plannerSlot(day, 1439), stamp(clock('23:59')));
});

test('manual placements retain exact seconds, preserve untouched folds and reject invalid local times', t => {
  setZone(t, 'America/Los_Angeles');
  const first = '2026-11-01T08:30:00Z', second = '2026-11-01T09:30:00Z';
  assert.equal(plannerInstant('2026-11-01', '01:30', second), second);
  assert.equal(plannerInstant('2026-11-01', '01:30:00', second), second);
  assert.equal(plannerInstant('2026-11-01', '01:30'), first);
  assert.equal(plannerInstant('2026-11-01', '01:30:41', second), '2026-11-01T08:30:41Z');
  assert.equal(plannerInstant('2026-03-08', '02:10:42'), null);
  assert.equal(plannerInstant(day, '24:00:00'), null);
  assert.equal(plannerInstant(day, '11:59:60'), null);
  const deck = newDeck();
  const item = task(deck, 'Retain seconds', clock('09:30:41'));
  const tomorrow = plannerInstant('2026-03-05', '09:30:41', item.dueAt);
  movePlan(deck, item, tomorrow);
  assert.equal(item.dueAt, stamp('2026-03-05T09:30:41'));
});

test('Inbox scheduling suggests the next quarter today and 09:00 on other dates', () => {
  assert.equal(plannerSuggestion(day, clock('11:15:00')), stamp(clock('11:30')));
  assert.equal(plannerSuggestion(day, clock('17:29:59')), stamp(clock('17:30')));
  assert.equal(plannerSuggestion(day, clock('23:58:00')), stamp(clock('23:45')));
  assert.equal(plannerSuggestion('2026-03-05', clock('11:15:00')), stamp('2026-03-05T09:00'));
});

test('DST gaps are not selectable, repeated slots use the earlier instant, and elapsed time is real', t => {
  setZone(t, 'America/New_York');
  const spring = plannerBounds('2026-03-08'), fall = plannerBounds('2026-11-01');
  assert.equal(spring.end - spring.start, 23 * 3600000);
  assert.equal(fall.end - fall.start, 25 * 3600000);
  assert.equal(plannerSlot('2026-03-08', 150), null);
  assert.equal(plannerSlot('2026-11-01', 90), '2026-11-01T05:30:00Z');
  const deck = newDeck();
  task(deck, 'Gap', '2026-03-08T01:40', 30);
  task(deck, 'After', '2026-03-08T03:09', 10);
  task(deck, 'Fold', '2026-11-01T01:40', 30);
  const [gap] = planBlocks(deck, '2026-03-08');
  assert.equal(gap.end, stamp('2026-03-08T03:10'));
  assert.equal(gap.hasConflicts, true);
  assert.equal(planBlocks(deck, '2026-11-01')[0].end, '2026-11-01T06:10:00Z');
  process.env.TZ = 'Australia/Lord_Howe';
  assert.equal(plannerSlot('2026-10-04', 140), null);
  assert.equal(plannerSlot('2026-10-04', 150), stamp('2026-10-04T02:30'));
});

test('missing midnights and missing calendar dates do not duplicate the following day', t => {
  setZone(t, 'America/Sao_Paulo');
  const {start, end} = plannerBounds('2018-11-04');
  assert.equal(start, +new Date('2018-11-04T01:00'));
  assert.equal(end, +new Date('2018-11-05T00:00'));
  assert.equal(plannerSlot('2018-11-04', 0), null);
  process.env.TZ = 'Pacific/Apia';
  assert.equal(plannerBounds('2011-12-30'), null);
  assert.equal(plannerBounds('2011-12-29').end, plannerBounds('2011-12-31').start);
  assert.deepEqual(plannerDays('2011-12-29', true),
    ['2011-12-26', '2011-12-27', '2011-12-28', '2011-12-29', '2011-12-31', '2012-01-01']);
});

test('day clipping handles midnight, adjacent tasks and all four visible dates of a 60-hour plan', () => {
  const deck = newDeck();
  task(deck, 'Earlier', '2026-03-03T23:30', 30);
  task(deck, 'Completed', clock('10:00'), 50, {completedAt: clock('10:15')});
  task(deck, 'Deleted', clock('11:00'), 50, {deletedAt: clock('09:00')});
  task(deck, 'Inbox', null);
  const long = task(deck, 'Long', '2026-03-02T23:30', 3600);
  task(deck, 'Later', '2026-03-05T11:30', 1);
  const original = structuredClone(deck);
  const [block] = planBlocks(deck, day);
  assert.equal(block.task.id, long.id);
  assert.equal(block.start, stamp(clock('00:00')));
  assert.equal(block.end, stamp('2026-03-05T00:00'));
  assert.equal(block.hasConflicts, false);
  assert.deepEqual(block.conflicts, []);
  assert.equal(planBlocks(deck, '2026-03-02')[0].start, long.dueAt);
  assert.equal(planBlocks(deck, '2026-03-03')[0].conflicts[0].title, 'Earlier');
  assert.equal(planBlocks(deck, '2026-03-05')[0].end, stamp('2026-03-05T11:30'));
  assert.equal(planBlocks(deck, '2026-03-05')[1].columnCount, 1);
  assert.deepEqual(deck, original);
});

test('columns reuse the first free slot and apply the peak width to the whole connected group', () => {
  const deck = newDeck();
  for (const [name, start, duration] of [
    ['B', '09:00', 40], ['A', '09:00', 90], ['C', '09:05', 30],
    ['D', '09:35', 50], ['E', '09:40', 25], ['F', '10:25', 20], ['G', '10:45', 15]
  ]) task(deck, name, clock(start), duration);
  const blocks = planBlocks(deck, day);
  assert.deepEqual(blocks.map(b => [b.task.title, b.column, b.columnCount]), [
    ['A', 0, 3], ['B', 1, 3], ['C', 2, 3], ['D', 2, 3], ['E', 1, 3], ['F', 1, 3], ['G', 0, 1]
  ]);
  assert.deepEqual(blocks[3].conflicts.map(t => t.title), ['A', 'B', 'E']);
  assert.deepEqual(blocks[5].conflicts.map(t => t.title), ['A']);
  assert.deepEqual(blocks[6].conflicts, []);
});

test('equal clipped intervals break ties by ID and a dense group needs no pairwise storage', () => {
  const deck = newDeck();
  const sample = task(deck, 'Sample', clock('09:00'), 15);
  const count = 5000;
  deck.tasks = Array.from({length: count}, (_, index) => ({
    ...sample, id: '00000000-0000-4000-a000-' + String(count - index).padStart(12, '0')
  }));
  const blocks = planBlocks(deck, day);
  assert.equal(blocks.length, count);
  assert.ok(blocks.every((b, i) => b.hasConflicts && b.column === i && b.columnCount === count));
  assert.equal(blocks[0].task.id, deck.tasks.at(-1).id);
  assert.equal(typeof Object.getOwnPropertyDescriptor(blocks[0], 'conflicts').get, 'function');
  assert.equal(blocks[0].conflicts.length, count - 1);
});

test('agenda placement checks the full prospective interval and only accepts reviewed conflict snapshots', () => {
  const deck = newDeck();
  const custom = clock('09:00');
  const moved = task(deck, 'Move', null, 150, {reminderEnabled: true, reminderAt: custom});
  const original = structuredClone(moved);
  task(deck, 'Ends at start', clock('22:00'), 60);
  const before = task(deck, 'Before midnight', clock('23:30'), 30);
  const after = task(deck, 'After midnight', '2026-03-05T01:00', 60);
  task(deck, 'Starts at end', '2026-03-05T01:30', 20);
  const start = clock('23:00');
  const approvals = plannerConflicts(deck, moved, start);
  assert.deepEqual(approvals.map(t => t.id), [before.id, after.id]);
  for (const wrong of [[], [approvals[0]], [approvals[0], approvals[0]]]) {
    assert.throws(() => movePlan(deck, original, start, wrong), /conflicts/);
  }
  saveTask(deck, {id: after.id, notes: 'Changed during preview'});
  assert.throws(() => movePlan(deck, original, start, approvals), /conflicts/);
  assert.deepEqual(moved, original);
  const fresh = plannerConflicts(deck, moved, start);
  movePlan(deck, original, start, fresh);
  assert.equal(moved.dueAt, stamp(start));
  assert.equal(effectiveReminderAt(moved), stamp(custom));
  assert.throws(() => movePlan(deck, original, clock('14:00')), /changed/);
  assert.deepEqual(parseDeck(serializeDeck(deck)), deck);
});

test('a move preserves recurrence, deadline and exact focus state and never alters a closed or edited task', () => {
  const deck = newDeck();
  const current = task(deck, 'Running', clock('10:00'), 20, {recurrence: 'weekly', recurrenceInterval: 2,
    recurrenceFromCompletion: true, reminderEnabled: true, deadlineDay: day, subtasks: ['Draft']});
  focusStart(deck, current.id, clock('08:00'));
  const before = structuredClone(deck);
  movePlan(deck, before.tasks[0], clock('09:00'));
  assert.deepEqual(current, {...before.tasks[0], recurrenceOriginAt:before.tasks[0].dueAt, dueAt: stamp(clock('09:00'))});
  assert.deepEqual(deck.activeFocus, before.activeFocus);
  assert.equal(effectiveReminderAt(current), current.dueAt);
  assert.deepEqual(plannerConflicts(deck, current, clock('09:05')), []);
  focusPause(deck, clock('08:05'));
  const paused = structuredClone(deck);
  movePlan(deck, paused.tasks[0], clock('09:15'));
  assert.deepEqual(deck.activeFocus, paused.activeFocus);
  assert.deepEqual(deck.focusSessions, paused.focusSessions);
  const snapshot = planBlocks(deck, day)[0].task;
  assert.throws(() => movePlan(deck, snapshot, snapshot.dueAt), /different/);
  saveTask(deck, {id: current.id, estimatedMinutes: 123});
  assert.throws(() => movePlan(deck, snapshot, clock('12:00')), /changed/);
  for (const field of ['deletedAt', 'completedAt']) {
    const closed = task(deck, 'Closed', clock('15:00'), 20, {[field]: clock('11:00')});
    assert.throws(() => movePlan(deck, closed, clock('14:00')), /changed/);
  }
});

test('new placements require the first and last occupied second in both supported calendars', t => {
  setZone(t, 'UTC');
  const deck = newDeck();
  const taskToMove = task(deck, 'End boundary', null, 1);
  const lastMinute = plannerSlot('9999-12-31', 1439);
  assert.equal(plannerFits(taskToMove, lastMinute), true);
  assert.equal(plannerFits(taskToMove, '9999-12-31T23:59:01Z'), false);
  assert.throws(() => movePlan(deck, taskToMove, '9999-12-31T23:59:01Z'), /whole task/);
  assert.equal(taskToMove.dueAt, null);
  process.env.TZ = 'America/Los_Angeles';
  assert.equal(plannerSlot('9999-12-31', 1439), null);
  process.env.TZ = 'Asia/Shanghai';
  assert.equal(plannerSlot('1583-01-01', 0), null);
  assert.equal(dayKey('2026-03-03T20:00:00Z'), day);
});

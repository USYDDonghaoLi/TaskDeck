import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  budget, dayKey, elapsed, focusedSeconds, focusPause, focusStart, focusStop, newDeck, parseDeck,
  restoreTask, saveTask, serializeDeck, tasksFor, toggleTask, trashTask
} from '../web/model.mjs';

const day = '2026-03-06';
const at = time => new Date(day + 'T' + time);

test('the daily budget counts only work scheduled for that day, including same-day completions', () => {
  const deck = newDeck();
  const now = at('13:00');
  const work = saveTask(deck, {title: 'Build', dueAt: day, estimatedMinutes: 360}, now);
  const review = saveTask(deck, {title: 'Review', dueAt: day, estimatedMinutes: 210, priority: 'urgent'}, now);
  assert.deepEqual(tasksFor(deck, 'today', now), [review, work]);
  toggleTask(deck, review.id, now);
  assert.deepEqual(tasksFor(deck, 'today', now), [work, review]);
  toggleTask(deck, work.id, now);
  for (let i = 0; i < 8; i++) {
    const extra = saveTask(deck, {title: 'Quick job'}, now);
    toggleTask(deck, extra.id, now);
  }
  assert.equal(tasksFor(deck, 'completed', now).length, 10);
  assert.deepEqual(budget(deck, now), {planned: 570, available: 0, excess: 90, completed: 2, total: 2});
  trashTask(deck, review.id, now);
  assert.deepEqual(budget(deck, now), {planned: 360, available: 120, excess: 0, completed: 1, total: 1});
  assert.deepEqual(tasksFor(deck, 'trash', now), [review]);
  restoreTask(deck, review.id);
  assert.equal(budget(deck, now).completed, 2);
});

test('local dates, inbox and the seven-day window stay aligned across daylight saving changes', () => {
  const deck = newDeck();
  const now = at('23:59');
  const add = dueAt => saveTask(deck, {title: dueAt || 'Inbox', dueAt}, now);
  const inbox = add(null);
  const past = add('2026-03-05T23:59:59');
  const first = add(day);
  const next = add('2026-03-07');
  const last = add('2026-03-12T23:59:59');
  const later = add('2026-03-13');
  const early = add('2026-03-08');
  toggleTask(deck, early.id, now);
  assert.deepEqual(tasksFor(deck, 'inbox', now), [inbox]);
  assert.deepEqual(tasksFor(deck, 'overdue', now), [past]);
  assert.deepEqual(tasksFor(deck, 'tomorrow', now), [next]);
  assert.deepEqual(tasksFor(deck, 'week', now), [first, next, last]);
  assert.deepEqual(tasksFor(deck, 'all', now), [past, first, next, last, later, inbox]);
  assert.equal(budget(deck, '2026-03-08').total, 0);
  saveTask(deck, {id: inbox.id, dueAt: day}, now);
  assert.equal(budget(deck, now).total, 2);
});

test('editing steps preserves their IDs, completion and order, while recurrence starts fresh', () => {
  const deck = newDeck();
  const task = saveTask(deck, {
    title: 'Publish', dueAt: at('09:00'), recurrence: 'weekdays', reminderEnabled: true,
    subtasks: [{title: 'Draft', completedAt: at('08:00')}, 'Check']
  }, at('07:00'));
  const [draft, check] = task.subtasks;
  saveTask(deck, {id: task.id, subtasks: [check, {id: draft.id, title: 'Write'}]}, at('10:00'));
  assert.deepEqual(task.subtasks[1], {...draft, title: 'Write', position: 1});
  toggleTask(deck, task.id, at('11:00'));
  const next = deck.tasks[1];
  assert.equal(task.generatedNextTaskID, next.id);
  assert.equal(dayKey(next.dueAt), '2026-03-09');
  assert.equal(new Date(next.dueAt).getHours(), 9);
  assert.deepEqual(next.subtasks.map(step => step.title), ['Check', 'Write']);
  assert.ok(next.subtasks.every(step => !step.completedAt && ![draft.id, check.id].includes(step.id)));
  toggleTask(deck, task.id, at('12:00'));
  toggleTask(deck, task.id, at('13:00'));
  assert.equal(deck.tasks.length, 2);
  saveTask(deck, {id: next.id, dueAt: null}, at('13:00'));
  assert.equal(next.recurrence, 'none');
  assert.equal(next.reminderEnabled, false);
});

test('late completion skips missed dates and month ends clamp to the last valid day', () => {
  for (const [recurrence, dueAt, completedAt, expected] of [
    ['daily', '2025-06-03T09:00', at('08:00'), day],
    ['weekly', '2026-02-06T09:00', at('09:00'), '2026-03-13'],
    ['monthly', '2026-01-31T09:00', '2026-01-31T09:30', '2026-02-28'],
    ['monthly', '2026-01-31T09:00', at('10:00'), '2026-03-31']
  ]) {
    const deck = newDeck();
    const task = saveTask(deck, {title: 'Check', recurrence, dueAt}, dueAt);
    toggleTask(deck, task.id, completedAt);
    assert.equal(dayKey(deck.tasks[1].dueAt), expected);
  }
});

test('pause, restore, resume and switch record each interval once, including notes on paused tasks', () => {
  let deck = newDeck();
  const a = saveTask(deck, {title: 'A'}, at('09:00'));
  const b = saveTask(deck, {title: 'B'}, at('09:00'));
  focusStart(deck, a.id, at('09:30'));
  focusPause(deck, at('09:35'));
  deck = parseDeck(serializeDeck(deck));
  assert.equal(elapsed(deck, at('10:00')), 300);
  saveTask(deck, {id: a.id, title: 'Updated'}, at('10:00'));
  focusStart(deck, a.id, at('10:00'));
  focusStart(deck, a.id, at('10:01'));
  assert.equal(elapsed(deck, at('10:02')), 420);
  focusStart(deck, b.id, at('10:02'));
  focusPause(deck, at('10:03'));
  focusStop(deck, at('10:05'), ' Done ');
  assert.equal(deck.activeFocus, null);
  assert.deepEqual(deck.focusSessions.map(s => [s.taskTitle, s.durationSeconds, s.note]), [
    ['A', 300, null], ['Updated', 120, null], ['B', 60, 'Done']
  ]);
  assert.equal(focusedSeconds(deck, day, at('11:00')), 480);
  focusStart(deck, b.id, at('11:00'));
  trashTask(deck, b.id, at('11:01'));
  assert.throws(() => focusStart(deck, b.id, at('11:02')));
  focusStart(deck, a.id, at('11:02'));
  toggleTask(deck, a.id, at('11:03'));
  assert.equal(deck.activeFocus, null);
  assert.equal(focusedSeconds(deck, day, at('11:04')), 600);
});

test('cross-midnight time is split between local days before and after saving', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title: 'Night shift'}, at('23:00'));
  const now = new Date('2026-03-07T00:01:30');
  focusStart(deck, task.id, at('23:59:30'));
  const slices = () => [day, dayKey(now)].map(key => focusedSeconds(deck, key, now));
  assert.deepEqual(slices(), [30, 90]);
  focusStop(deck, now);
  assert.deepEqual(slices(), [30, 90]);
  deck.focusSessions[0].durationSeconds = 77;
  assert.deepEqual(slices(), [19, 58]);
});

test('native archives accept uppercase UUIDs, whole-second UTC dates and historical paused time', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title: 'Check', subtasks: ['One', 'Two']}, at('10:00:00.999'));
  focusStart(deck, task.id, at('10:01'));
  focusPause(deck, at('10:03'));
  const encoded = serializeDeck(deck);
  assert.doesNotMatch(encoded, /\.\d+Z/);
  assert.deepEqual(parseDeck(encoded), deck);
  const archive = JSON.parse(encoded);
  archive.tasks[0].id = task.id.toUpperCase();
  archive.tasks[0].subtasks.reverse();
  delete archive.budgetMinutes;
  delete archive.activeFocus.runningSince;
  archive.activeFocus.direction = 'Default category';
  archive.focusSessions = [];
  const restored = parseDeck(JSON.stringify(archive));
  assert.deepEqual(restored.tasks, deck.tasks);
  focusStop(restored, at('10:30'));
  assert.equal(focusedSeconds(restored, day), 120);
  assert.equal(restored.focusSessions[0].direction, 'Default category');
  assert.equal(parseDeck('[{"title":"Legacy"}]').tasks[0].estimatedMinutes, 25);
});

test('invalid or ambiguous imports and edits do not replace valid data', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title: 'Keep', subtasks: ['One']});
  const encoded = serializeDeck(deck);
  for (const invalid of [
    {...deck, schemaVersion: 6}, {...deck, tasks: [task, task]},
    {...deck, activeFocus: {taskID: task.id, accumulatedSeconds: -1}},
    [{title: ' '}], [{title: 'Bad date', dueAt: '2026-02-30'}],
    [{title: 'Bad ID', id: 'invalid'}], [{title: 'Bad priority', priority: 'later'}],
    [task, {title: 'Duplicate steps', subtasks: task.subtasks}]
  ]) assert.throws(() => parseDeck(JSON.stringify(invalid)));
  assert.throws(() => saveTask(deck, {id: task.id, estimatedMinutes: 0}));
  assert.throws(() => saveTask(deck, {title: 'Other', subtasks: task.subtasks}));
  assert.deepEqual(deck, parseDeck(encoded));
});

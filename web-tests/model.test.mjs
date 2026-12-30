import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  budget, dayKey, elapsed, estimateReview, focusedSeconds, focusPause, focusStart, focusStop, newDeck, parseDeck,
  parseQuickEntry, restoreTask, saveTask, serializeDeck, slotSuggestions, tasksFor, toggleTask, trashTask
} from '../web/model.mjs';

const day = '2026-03-06';
const at = time => new Date(day + 'T' + time);
const iso = date => new Date(date).toISOString().replace('.000Z', 'Z');

test('invisible quick-entry titles never create or overwrite a task', () => {
  const deck = newDeck();
  const existing = saveTask(deck, {title: 'Keep this task'});
  for (const raw of ['\u200B 15m', '\u0085 @today', '\u200B\uFEFF']) {
    const {title} = parseQuickEntry(raw);
    assert.throws(() => saveTask(deck, {title}), /title/);
    assert.throws(() => saveTask(deck, {id:existing.id, title}), /title/);
  }
  assert.deepEqual(deck.tasks.map(task => task.title), ['Keep this task']);
});

test('one-line capture resolves complete tokens in any order and preserves direction spelling', () => {
  const now = at('23:55');
  assert.deepEqual(parseQuickEntry(' !2  Check\t#QA_版本-2   1H05M   layout @TomOrRow/07:06 ', now), {
    title: 'Check layout', direction: 'QA_版本-2', priority: 'important', estimatedMinutes: 65,
    dueAt: iso('2026-03-07T07:06'), isInbox: false, hasTokens: true
  });
  for (const token of ['@今天', '@TODAY']) {
    assert.equal(parseQuickEntry('Plan ' + token, now).dueAt, iso(at('09:00')));
  }
  assert.equal(parseQuickEntry('Review @明天/00:15', now).dueAt, iso('2026-03-07T00:15'));
  for (const token of ['@收件箱', '@inBox']) {
    assert.deepEqual(parseQuickEntry('Read ' + token + ' !1', now), {
      title: 'Read', direction: null, priority: 'urgent', estimatedMinutes: null,
      dueAt: null, isInbox: true, hasTokens: true
    });
  }
  const literal = parseQuickEntry('Email name@localhost C# #123 #Équipe\u0301٢ !3', now);
  assert.equal(literal.title, 'Email name@localhost C# #123');
  assert.equal(literal.direction, 'Équipe\u0301٢');
  assert.equal(literal.priority, 'normal');
  for (const [duration, expected] of [
    ['1m', 1], ['05M', 5], ['3600m', 3600], ['1h', 60], ['60H', 3600],
    ['01h05m', 65], ['1h1m', 61], ['59H59M', 3599]
  ]) assert.equal(parseQuickEntry('Test ' + duration, now).estimatedMinutes, expected);
});

test('invalid, ambiguous or title-only entries keep their original text', () => {
  const now = at('12:15');
  const literal = title => ({title, priority: null, direction: null, estimatedMinutes: null,
    dueAt: null, isInbox: false, hasTokens: false});
  for (const raw of [
    '', 'Title   only', '#Work', '!1  @today  #Work  30m', '!1 !2 15m',
    'Ship   @today @inbox !1 !2 #QA #Dev  1h 15m', 'Read #123 #_abc #1st #a.b # 😀',
    'Build 0m 3601m 61h 0h20m 1h60m 1h0m 60h1m 1.5h 1h005m -5m !4 !01 １m',
    'Call @2025-02-29 @1900-02-29 @1582-10-10 @2026-04-31 @2026-13-01',
    'Call @today/24:00 @tomorrow/12:60 @today/9:00 @inbox/09:00 @明天10:00 @2026-3-06',
    'Plan today, sync@today v1h30m #tag, story#12'
  ]) assert.deepEqual(parseQuickEntry('  ' + raw + '  ', now), literal(raw));
  const partial = parseQuickEntry('  Ship  !1   !2 @tomorrow @inbox #Ops #QA  15m ', now);
  assert.deepEqual(partial, {...literal('Ship !1 !2 @tomorrow @inbox #Ops #QA'), estimatedMinutes: 15, hasTokens: true});
  assert.deepEqual(parseQuickEntry('Review 20m 1h !3', now),
    {...literal('Review 20m 1h'), priority: 'normal', hasTokens: true});
  assert.equal(parseQuickEntry('Plan @2000-02-29/23:59', now).dueAt, iso('2000-02-29T23:59'));
});

test('local quick dates reject skipped clock times and unsupported UTC overflow', t => {
  const previous = process.env.TZ;
  t.after(() => {
    if (previous === undefined) delete process.env.TZ;
    else process.env.TZ = previous;
  });
  process.env.TZ = 'America/New_York';
  const now = new Date('2026-03-07T08:30');
  for (const token of ['@2026-03-08/02:30', '@tomorrow/02:30', '@9999-12-31/23:01']) {
    assert.equal(parseQuickEntry('Call ' + token, now).title, 'Call ' + token);
  }
  assert.equal(parseQuickEntry('Call @tomorrow/03:00', now).dueAt, '2026-03-08T07:00:00Z');
  assert.equal(parseQuickEntry('Call @2026-11-01/01:30', now).dueAt, '2026-11-01T05:30:00Z');
  assert.equal(parseQuickEntry('Review @1583-01-01', now).title, 'Review');
});

test('slot suggestions use remaining seconds against current estimates across the full history', () => {
  const deck = newDeck(), now = at('09:00');
  const work = saveTask(deck, {title: 'Prepare', estimatedMinutes: 90, dueAt: at('18:30')}, '2026-03-05');
  focusStart(deck, work.id, '2026-03-05T11:00');
  focusStop(deck, '2026-03-05T11:14:59');
  saveTask(deck, {id: work.id, estimatedMinutes: 30}, now);
  assert.equal(work.originalEstimatedMinutes, 90);
  assert.deepEqual(slotSuggestions(deck, 15, now), []);
  assert.deepEqual(slotSuggestions(deck, 30, now), [{task: work, remainingSeconds: 901}]);
  focusStart(deck, work.id, at('08:30'));
  assert.deepEqual(slotSuggestions(deck, 60, now), []);
  focusPause(deck, at('08:30:01'));
  assert.deepEqual(slotSuggestions(deck, 60, now), []);
  focusStop(deck, at('08:31'));
  assert.deepEqual(slotSuggestions(deck, 15, now), [{task: work, remainingSeconds: 900}]);
  focusStart(deck, work.id, at('08:32'));
  focusStop(deck, at('08:46:59'));
  assert.equal(slotSuggestions(deck, 15, now)[0].remainingSeconds, 1);
  focusStart(deck, work.id, at('08:47'));
  focusStop(deck, at('08:47:01'));
  assert.deepEqual(slotSuggestions(deck, 60, now), []);
  saveTask(deck, {id: work.id, estimatedMinutes: 20}, now);
  assert.deepEqual(slotSuggestions(deck, 60, now), []);
});

test('suggestions rank priority, schedule, remaining time and ID without modifying the plan', () => {
  const deck = newDeck(), now = at('09:00');
  const add = (title, dueAt, estimatedMinutes, priority = 'normal', id) =>
    saveTask(deck, {title, priority, estimatedMinutes, dueAt, id}, now);
  const yesterday = add('Overdue', '2026-03-05', 15);
  const inbox = add('Inbox', null, 15);
  const urgent = add('Urgent idea', null, 4, 'urgent');
  const important = add('Project', at('19:30'), 15, 'important');
  const second = add('Second', day, 5, 'normal', '00000000-0000-4000-8000-000000000002');
  const first = add('First', day, 5, 'normal', '00000000-0000-4000-8000-000000000001');
  const largest = add('Longest', day, 10);
  const later = add('Later', at('21:00'), 15);
  add('Future', '2026-03-07', 5, 'urgent');
  add('Too long', day, 16, 'urgent');
  toggleTask(deck, add('Done', day, 1, 'urgent').id, now);
  trashTask(deck, add('Trash', day, 1, 'urgent').id, now);
  const before = structuredClone(deck);
  assert.deepEqual(slotSuggestions(deck, 15, now).map(row => row.task),
    [urgent, important, yesterday, largest, first, second, later, inbox]);
  assert.deepEqual(slotSuggestions(deck, 0, now), []);
  assert.deepEqual(deck, before);
});

test('the original estimate survives edits, rescheduling and backups while a new occurrence starts fresh', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title: 'Review', estimatedMinutes: 60, dueAt: day, recurrence: 'daily'}, at('08:00'));
  saveTask(deck, {id: task.id, estimatedMinutes: 90, originalEstimatedMinutes: 5, dueAt: at('09:00')});
  assert.equal(task.originalEstimatedMinutes, 60);
  assert.equal(budget(deck, at('09:00')).planned, 90);
  toggleTask(deck, task.id, at('10:00'));
  const restored = parseDeck(serializeDeck(deck));
  assert.deepEqual(restored.tasks.map(t => [t.estimatedMinutes, t.originalEstimatedMinutes]), [[90, 60], [90, 90]]);
  saveTask(restored, {id: task.id, estimatedMinutes: 75});
  assert.equal(restored.tasks[0].originalEstimatedMinutes, 60);
  assert.equal(budget(restored, at('12:00')).planned, 75);
});

test('legacy and invalid baselines use the current estimate only on first read', () => {
  for (const originalEstimatedMinutes of [undefined, null, '45', false, 5.5, 0, -1, 3601]) {
    const deck = parseDeck(JSON.stringify([{title: 'Legacy', estimatedMinutes: 45, originalEstimatedMinutes}]));
    saveTask(deck, {id: deck.tasks[0].id, estimatedMinutes: 75});
    assert.equal(parseDeck(serializeDeck(deck)).tasks[0].originalEstimatedMinutes, 45);
  }
  assert.equal(parseDeck('[{"title":"Legacy"}]').tasks[0].originalEstimatedMinutes, 25);
});

test('review compares lifetime recorded focus only for tracked completions without changing period totals', () => {
  const deck = newDeck();
  const yesterday = new Date('2026-03-05T10:00');
  const done = saveTask(deck, {title: 'Draft', estimatedMinutes: 60}, yesterday);
  focusStart(deck, done.id, yesterday);
  focusStop(deck, new Date('2026-03-05T11:00'));
  saveTask(deck, {id: done.id, title: 'Final', estimatedMinutes: 90});
  focusStart(deck, done.id, at('08:00'));
  toggleTask(deck, done.id, at('08:25'));
  const untracked = saveTask(deck, {title: 'Final', estimatedMinutes: 120}, at('09:00'));
  toggleTask(deck, untracked.id, at('09:15'));
  const open = saveTask(deck, {title: 'Draft', estimatedMinutes: 15}, at('09:30'));
  focusStart(deck, open.id, at('10:00'));
  focusStop(deck, at('10:30'));
  const review = estimateReview([done, untracked], deck.focusSessions);
  assert.equal(review.tracked, 1);
  assert.deepEqual(review.totals, {originalMinutes: 60, actualSeconds: 5100, deltaSeconds: 1500, deltaPercent: 42});
  assert.deepEqual(review.rows[0], {task: done, ...review.totals});
  assert.deepEqual(review.rows[1], {task: untracked, originalMinutes: 120, actualSeconds: null});
  assert.equal(estimateReview([untracked], deck.focusSessions).totals, null);
  assert.equal(estimateReview([], []).totals, null);
  assert.equal(focusedSeconds(deck, day), 55 * 60);
});

test('explicit zero counts as tracked and aggregate percentages use summed durations, not average errors', () => {
  const deck = newDeck();
  const a = saveTask(deck, {title: 'Read', estimatedMinutes: 10}, at('08:00'));
  const b = saveTask(deck, {title: 'Edit', estimatedMinutes: 20}, at('08:00'));
  focusStart(deck, a.id, at('09:00'));
  toggleTask(deck, a.id, at('09:01'));
  deck.focusSessions[0].durationSeconds = 0;
  focusStart(deck, b.id, at('09:02'));
  toggleTask(deck, b.id, at('09:32'));
  const copy = parseDeck(serializeDeck(deck));
  const {rows, tracked, totals} = estimateReview(copy.tasks, copy.focusSessions);
  assert.equal(tracked, 2);
  assert.equal(rows[0].actualSeconds, 0);
  assert.equal(rows[0].deltaPercent, -100);
  assert.equal(rows[1].deltaPercent, 50);
  assert.deepEqual(totals, {originalMinutes: 30, actualSeconds: 1800, deltaSeconds: 0, deltaPercent: 0});
  for (const [seconds, expected] of [[1050, -13], [1199, 0], [1200, 0], [1201, 0], [1350, 13]]) {
    const result = estimateReview([b], [{taskID: b.id, durationSeconds: seconds}]);
    assert.equal(result.rows[0].deltaPercent, expected);
    assert.equal(result.totals.deltaSeconds, seconds - 1200);
  }
});

test('focus records and active timers fit native duration limits and reject reversed timestamps', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title: 'Review'});
  focusStart(deck, task.id, at('08:00'));
  const session = focusPause(deck, at('08:01'));
  const read = () => parseDeck(serializeDeck(deck));
  for (const value of [-1, 0.5, 2147483648]) {
    session.durationSeconds = value;
    assert.throws(read, /Invalid focus session/);
  }
  session.durationSeconds = 2147483647;
  assert.equal(read().focusSessions[0].durationSeconds, 2147483647);
  session.endedAt = at('07:59');
  assert.throws(read, /Invalid focus session/);
  session.endedAt = at('08:01');
  for (const value of [-1, 2147483648]) {
    deck.activeFocus.accumulatedSeconds = value;
    assert.throws(read, /Invalid timer duration/);
  }
  deck.activeFocus.accumulatedSeconds = 0.5;
  assert.equal(read().activeFocus.accumulatedSeconds, 0.5);
  deck.activeFocus.runningSince = at('07:59');
  assert.throws(read, /before it starts/);
});

test('pausing past the active timer limit leaves it intact and stopping still saves both valid segments', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title: 'Long timer'});
  focusStart(deck, task.id, at('08:00'));
  focusPause(deck, at('08:00'));
  assert.equal(deck.focusSessions.length, 0);
  deck.activeFocus.accumulatedSeconds = 2147483647;
  focusStart(deck, task.id, at('08:01'));
  const before = structuredClone(deck);
  assert.throws(() => focusPause(deck, at('08:02')), /supported duration/);
  assert.deepEqual(deck, before);
  focusStop(deck, at('08:02'));
  assert.deepEqual(parseDeck(serializeDeck(deck)).focusSessions.map(s => s.durationSeconds), [2147483647, 60]);
});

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

import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, toggleTask, trashTask, focusStart, focusPause, focusStop, focusedSeconds,
  dayKey, dailyPreferences, setDailyPriorities, dailyReview, encodeWorkspace, decodeWorkspace,
  serializeDeck, previewWorkspaceImport, previewWorkspaceRestore, replaceWorkspace
} from '../web/model.mjs';

const local = (day, hour = 0, minute = 0) => new Date(2026, 2, day, hour, minute);
const today = local(8, 17);
const key = dayKey(today);
const add = (deck, title, fields = {}) => saveTask(deck, {title, estimatedMinutes: 25, ...fields}, local(4));

test('morning filters use local civil days, not elapsed time, with distinct open and scheduled totals', () => {
  const deck = newDeck();
  const older = add(deck, 'Older', {dueAt:local(5), deadlineDay:key});
  const previous = add(deck, 'Yesterday', {dueAt:local(7,23,59)});
  const scheduled = add(deck, 'Today', {dueAt:local(8), estimatedMinutes:50});
  const deadline = add(deck, 'No scheduled date', {deadlineDay:key});
  const future = add(deck, 'Future', {dueAt:local(9)});
  const completed = add(deck, 'Done', {dueAt:local(8,11), deadlineDay:key});
  toggleTask(deck, completed.id, local(8,12));
  const trash = add(deck, 'Trash', {dueAt:local(7), deadlineDay:key});
  trashTask(deck, trash.id, local(8,9));
  const review = dailyReview(deck, undefined, today);
  assert.deepEqual(review.overdue, [older, previous]);
  assert.deepEqual(review.deadlines, [older, deadline]);
  assert.deepEqual(review.planned, [scheduled, completed]);
  assert.equal(review.plan.planned, 75);
  assert.equal(review.plan.completed, 1);
  assert.equal(review.open.length, 5);
  assert.ok(review.open.includes(future));
  assert.deepEqual(review.tomorrowIDs, [older.id, previous.id, scheduled.id]);
});

test('top priorities preserve manual order and completion progress, never the repeat successor or yesterday', () => {
  const deck = newDeck();
  const tasks = ['A','B','C','D'].map(title => add(deck, title, {dueAt:local(8,9), recurrence:'daily'}));
  const [a, b, c, d] = tasks.map(task => task.id);
  const edit = (current, ids) => setDailyPriorities(deck, current, ids, key, today);
  const chosen = edit(undefined, [b, a, c]);
  assert.deepEqual(chosen, {day:key, ids:[b,a,c]});
  for (const invalid of [[a,b,c,d],[a,a],['missing'],null]) assert.equal(edit(chosen, invalid), null);
  toggleTask(deck, a, today);
  assert.ok(tasks[0].generatedNextTaskID);
  const top = dailyReview(deck, chosen, today).top;
  assert.deepEqual(top.map(task => task.id), [b,a,c]);
  assert.equal(top.filter(task => task.completedAt).length, 1);
  assert.deepEqual(edit(chosen, [a,b]), {day:key, ids:[a,b]});
  assert.equal(edit(edit(chosen, [b,c]), [a,b,c]), null);
  assert.equal(edit(chosen, []), undefined);
  assert.equal(setDailyPriorities(deck, chosen, [b], key, local(9)), null);
  assert.equal(dailyPreferences(deck, chosen, local(9)), undefined);
  assert.equal(dailyPreferences(deck, {day:key, ids:'bad'}, today), undefined);
  trashTask(deck, b, today);
  assert.deepEqual(dailyPreferences(deck, chosen, today), {day:key, ids:[a,c]});
});

test('local choices survive reload but stay out of portable backups, imports and restored workspaces', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title:'Local priority'});
  const daily = {day:dayKey(), ids:[task.id]};
  const current = {deck, samples:[], daily};
  const saved = decodeWorkspace(encodeWorkspace(current));
  assert.deepEqual(saved.daily, daily);
  const portable = serializeDeck(deck);
  assert.equal(Object.hasOwn(JSON.parse(portable), 'daily'), false);
  for (const source of [portable, JSON.stringify(deck.tasks)]) {
    const {replacement} = previewWorkspaceImport(saved, source);
    const imported = replaceWorkspace(saved, replacement);
    assert.equal(imported.daily, undefined);
    assert.equal(imported.recovery.daily, undefined);
    assert.equal(previewWorkspaceRestore(imported).daily, undefined);
  }
  assert.equal(decodeWorkspace(encodeWorkspace({...current, daily:{...daily,day:'2001-01-01'}})).daily, undefined);
});

test('evening totals split overnight work, count actual completion dates, and preserve untracked and zero durations', () => {
  const deck = newDeck();
  const a = add(deck, 'Completed off schedule', {dueAt:local(7), estimatedMinutes:45});
  const b = add(deck, 'Completed no timer');
  const c = add(deck, 'Explicit zero');
  const d = add(deck, 'Ongoing', {dueAt:local(8,16)});
  focusStart(deck, a.id, local(7,23,59));
  focusStop(deck, local(8,0,1));
  saveTask(deck, {id:a.id, estimatedMinutes:50}, local(8,9));
  for (const task of [a,b,c]) toggleTask(deck, task.id, local(8,10));
  deck.focusSessions.push({...deck.focusSessions[0], taskID:c.id, taskTitle:c.title,
    id:crypto.randomUUID(), startedAt:local(8).toISOString(), endedAt:local(8).toISOString(), durationSeconds:0});
  const trash = add(deck, 'Deleted completion');
  toggleTask(deck, trash.id, local(8,11));
  trashTask(deck, trash.id, local(8,12));
  focusStart(deck, d.id, local(8,16,50));
  const review = dailyReview(deck, undefined, today);
  assert.equal(review.done.length, 3);
  assert.equal(review.done.find(row => row.id === a.id).estimate, 50);
  assert.equal(review.done.find(row => row.id === a.id).actual, 60);
  assert.equal(review.done.find(row => row.id === b.id).actual, null);
  assert.equal(review.done.find(row => row.id === c.id).actual, 0);
  assert.equal(review.other[0].actual, 600);
  assert.equal(review.seconds, 660);
  assert.equal(review.seconds, focusedSeconds(deck,key,today));
});

test('preview excludes active or paused tasks, never moves plans, and retains detached focus history', () => {
  const deck = newDeck();
  const stale = add(deck, 'Removed');
  focusStart(deck, stale.id, local(8,9));
  focusStop(deck, local(8,10));
  deck.tasks = [];
  const running = add(deck, 'Timer', {dueAt:local(7)});
  const todayTask = add(deck, 'Tonight', {dueAt:local(8,23)});
  focusStart(deck, running.id, local(8,16,45));
  for (const pause of [false,true]) {
    if (pause) focusPause(deck, local(8,16,50));
    const original = structuredClone(deck);
    const review = dailyReview(deck, undefined, today);
    assert.deepEqual(review.tomorrowIDs, [todayTask.id]);
    const detached = review.other.find(row => row.id === stale.id);
    assert.equal(detached.title, stale.title);
    assert.equal(detached.estimate, null);
    assert.equal(detached.actual, 3600);
    assert.equal(review.seconds, pause ? 3900 : 4500);
    assert.deepEqual(deck, original);
  }
});

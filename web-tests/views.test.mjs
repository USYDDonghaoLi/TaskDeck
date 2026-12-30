import {test} from 'node:test';
import assert from 'node:assert/strict';
import {matchesTaskFilters, parseSavedViews} from '../web/model.mjs';

const today = new Date('2026-12-30T12:00:00');
const tomorrow = new Date('2026-12-31T00:00:00');
const task = {priority:'urgent', dueAt:null, deadlineDay:'2026-12-30'};
const saved = {name:'Urgent & due', view:'inbox', direction:'', query:'', priority:'urgent', date:'deadlineToday', sort:'due'};

test('Saved views keep relative filters instead of matches or fixed dates', () => {
  const [restored] = parseSavedViews(JSON.stringify([saved]));
  assert.deepEqual(restored, saved);
  assert.equal(matchesTaskFilters(task, restored.priority, restored.date, today), true);
  assert.equal(matchesTaskFilters(task, restored.priority, restored.date, tomorrow), false);
  assert.equal(matchesTaskFilters(task, 'all', 'unscheduled', today), true);
  assert.equal(matchesTaskFilters(task, 'all', 'pastDeadline', today), false);
  assert.equal(matchesTaskFilters(task, 'all', 'pastDeadline', tomorrow), true);
  assert.equal(matchesTaskFilters({...task, completedAt:today}, 'urgent', 'pastDeadline', tomorrow), false);
  assert.equal(matchesTaskFilters(task, 'normal', 'hasDeadline', tomorrow), false);
  assert.equal(matchesTaskFilters(task, 'urgent', 'hasDeadline', tomorrow), true);
});

test('Plan time and deadline filters are independent', () => {
  const planned = {...task, dueAt:tomorrow};
  assert.equal(matchesTaskFilters(planned, 'all', 'upcoming', today), true);
  assert.equal(matchesTaskFilters(planned, 'all', 'deadlineToday', today), true);
  assert.equal(matchesTaskFilters(planned, 'all', 'today', tomorrow), true);
  assert.equal(matchesTaskFilters(planned, 'all', 'overdue', tomorrow), false);
  assert.equal(matchesTaskFilters(planned, 'all', 'overdue', new Date(+tomorrow + 1)), true);
  assert.equal(matchesTaskFilters({...planned, completedAt:today}, 'all', 'upcoming', today), false);
});

test('Reject corrupted, duplicate and unrecognized preferences before writing', () => {
  assert.deepEqual(parseSavedViews(null), []);
  for (const raw of ['','null','{}','[{}]','["Bad"]']) assert.throws(() => parseSavedViews(raw));
  for (const entry of [{name:' '},{name:'\u200B'},{name:'a'.repeat(49)},{name:'URGENT & DUE '},
    {name:'B', date:'constructor'},{name:'New',priority:'__proto__'},{view:'fake'},{sort:'wrong'},{query:1}]) {
    assert.throws(() => parseSavedViews(JSON.stringify([saved, {...saved, ...entry}])));
  }
});

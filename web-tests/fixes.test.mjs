import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, repeatPreview, saveTask, dayKey, smartPreview, dailyReview, skipOccurrence, serializeDeck,
  previewWorkspaceImport, keepSample, focusStart, parseDeck} from '../web/model.mjs';

test('Selected weekdays and the final weekday of a month are predictable', () => {
  const dueAt = new Date(2027,0,1,9);
  assert.deepEqual(repeatPreview({dueAt,recurrence:'days-5'}),['2027-01-04','2027-01-06','2027-01-11']);
  assert.deepEqual(repeatPreview({dueAt,recurrence:'lastWeekday'}),['2027-01-29','2027-02-26','2027-03-31']);
  for (const recurrence of ['days-0','days-128','days-01']) assert.throws(()=>repeatPreview({dueAt,recurrence}));
});

test('A later move frees a slot for a previously blocked selection', () => {
  const deck = newDeck(), now = new Date(2027,0,5,8);
  const a = saveTask(deck, {title:'Long',estimatedMinutes:60,priority:'urgent'}, now);
  const b = saveTask(deck, {title:'Short',estimatedMinutes:30,dueAt:new Date(2027,0,5,9,15)}, now);
  const rows = smartPreview(deck,[a.id,b.id],dayKey(now),540,630,now);
  assert.deepEqual(rows.map(r=>+new Date(r.start)),[+new Date(2027,0,5,9,30),+new Date(2027,0,5,9)]);
});

test('Monthly plans recover their anchor after February and honor an explicit date change', () => {
  for (const year of [2027,2028]) {
    let deck = newDeck();
    const a = saveTask(deck,{title:'Month',dueAt:new Date(year,0,31,9),recurrence:'monthly'});
    skipOccurrence(deck,a.id,new Date(year,0,31,10));
    assert.equal(new Date(a.dueAt).getDate(), year === 2028 ? 29 : 28);
    deck = parseDeck(serializeDeck(deck));
    const b = skipOccurrence(deck,a.id,new Date(year,1,28,10));
    assert.equal(new Date(b.dueAt).getDate(),31);
    saveTask(deck,{id:a.id,dueAt:new Date(year,2,20,9),onlyThis:false});
    assert.equal(new Date(skipOccurrence(deck,a.id,new Date(year,2,20,10)).dueAt).getDate(),20);
  }
});

test('Keep a sample with its own timer, preserve budget and warn on a missed unscheduled deadline', () => {
  const deck = newDeck(), now = new Date(2027,0,5,8);
  const a = saveTask(deck,{title:'Example',estimatedMinutes:60,deadlineDay:'2027-01-03'},now);
  const b = saveTask(deck,{title:'Other'},now);
  const current = {deck,samples:[a.id,b.id]};
  keepSample(current,a.id);
  assert.deepEqual(current.samples,[b.id]);
  assert.deepEqual(dailyReview(deck,undefined,now).pastDeadline,[a]);
  focusStart(deck,a.id,now);
  const goal = {taskID:a.id,initiatedAt:deck.activeFocus.initiatedAt,seconds:600};
  const data = JSON.parse(serializeDeck(deck,goal));
  delete data.budgetMinutes;
  deck.budgetMinutes = 360;
  const {replacement} = previewWorkspaceImport(current,JSON.stringify(data));
  assert.equal(replacement.deck.budgetMinutes,360);
  assert.deepEqual(replacement.slotGoal,goal);
  assert.throws(()=>parseDeck(JSON.stringify({...data,focusGoalSeconds:-1})));
});

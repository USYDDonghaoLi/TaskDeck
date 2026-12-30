import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, lastOccupiedDay, deadlineReference, dayKey, previewBatchEdit,
  applyBatchEdit, previewBudgetMoves, weeklyReview, toggleTask
} from '../web/model.mjs';

const target = '2027-03-13';
const on = (day,hour,minute=0) => new Date(2027,2,day,hour,minute);
const busyAt = (start,end) => [{startAt:start.toISOString(),endAt:end.toISOString()}];

test('single and split plans respect the last occupied second, including clock changes', () => {
  const deck = newDeck();
  assert.equal(lastOccupiedDay(on(13,23),60),target);
  assert.equal(lastOccupiedDay(on(13,23,30),60),'2027-03-14');
  const crossing = saveTask(deck,{title:'Overnight',dueAt:on(13,23,30),estimatedMinutes:60});
  const endAtMidnight = saveTask(deck,{title:'Split',dueAt:on(12,9),estimatedMinutes:120,
    plannedBlocks:[{startAt:on(12,9),minutes:60},{startAt:on(13,23),minutes:60}]});
  assert.equal(deadlineReference(crossing),'2027-03-14');
  assert.equal(deadlineReference(endAtMidnight),target);
  assert.equal(deadlineReference(saveTask(deck,{title:'Inbox'})),null);
  // The elapsed time to the next midnight is not always 24 hours.
  const length = (+on(15,0)-on(14,0))/60000;
  assert.equal(lastOccupiedDay(on(14,0),length),'2027-03-14');
  assert.equal(lastOccupiedDay(on(14,0),length+1),'2027-03-15');
});

test('batch moves check calendars through the following day and recheck on confirmation', () => {
  const deck = newDeck();
  const exact = saveTask(deck,{title:'Ends at midnight',dueAt:on(12,23),estimatedMinutes:60,deadlineDay:target});
  const late = saveTask(deck,{title:'Past midnight',dueAt:on(12,23,30),estimatedMinutes:60,deadlineDay:target});
  const busy = busyAt(on(14,0),on(14,1));
  const preview = previewBatchEdit(deck,[exact.id,late.id],'dueAt',target,busy);
  assert.deepEqual(preview.edits.map(e=>[e.late,e.calendarOverlap]),[[false,false],[true,true]]);
  assert.equal(preview.edits[1].overlap,true);
  const before = structuredClone(deck);
  assert.throws(()=>applyBatchEdit(deck,preview,[]),/selection/);
  assert.deepEqual(deck,before);
  applyBatchEdit(deck,preview,busy);
  assert.equal(dayKey(deck.tasks[0].dueAt),target);
  assert.equal(deck.tasks[1].deadlineDay,target);
  assert.equal(deadlineReference(deck.tasks[1]),'2027-03-14');
});

test('budget moves respect end dates and busy times without changing the draft',()=>{
  const deck=newDeck();
  const task=saveTask(deck,{title:'Long booking',dueAt:on(12,9),deadlineDay:target,estimatedMinutes:16*60});
  const before=structuredClone(deck);
  const [move]=previewBudgetMoves(deck,[task.id],on(13,9),busyAt(on(14,0),on(14,1)));
  assert.equal(move.late,true);
  assert.equal(move.calendarOverlap,true);
  const [adjacent]=previewBudgetMoves(deck,[task.id],on(13,9),busyAt(on(14,1),on(14,2)));
  assert.equal(adjacent.calendarOverlap,false);
  assert.deepEqual(deck,before);
});

test('weekly history still compares undated completions to their original planned day',()=>{
  const deck=newDeck();
  const task=saveTask(deck,{title:'Night shift',dueAt:on(13,23,30),estimatedMinutes:60},on(12,12));
  toggleTask(deck,task.id,on(14,0,20));
  const trend=weeklyReview(deck,undefined,on(14,12)).trends.at(-1);
  assert.deepEqual([trend.dated,trend.late],[1,1]);
});

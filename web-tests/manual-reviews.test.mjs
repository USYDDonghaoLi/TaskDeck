import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, repeatMoveReview, movePlan, previewBudgetMoves, previewBatchEdit,
  applyBatchEdit, focusStart, focusPause, runningGoalEnd, dayKey} from '../web/model.mjs';

const at = (day,hour,minute=0) => new Date(2027,2,day,hour,minute);
const now = at(2,9,58), start = at(2,10);
function sample() {
  const deck = newDeck();
  const active = saveTask(deck,{title:'Writing',dueAt:at(2,9),estimatedMinutes:60},at(1,8));
  const next = saveTask(deck,{title:'Review',dueAt:at(1,10),estimatedMinutes:20},at(1,8));
  const {taskID,initiatedAt} = focusStart(deck,active.id,at(2,9));
  const focusUntil = runningGoalEnd({deck,slotGoal:{taskID,initiatedAt,seconds:65*60}});
  return {deck,active,next,focusUntil};
}

test('extended timer occupies five minutes across the editor, planner, budget and batch', ()=>{
  const {deck,active,next,focusUntil} = sample();
  assert.equal(focusUntil,+at(2,10,5));
  const review = repeatMoveReview(deck,next,start,[],now,focusUntil);
  assert.deepEqual(review.details,[{source:'focus',id:active.id,until:focusUntil,minutes:5}]);
  assert.equal(Date.parse(review.alternative),+at(2,10,15));
  const [proposal] = previewBudgetMoves(deck,[next.id],start,[],now,focusUntil);
  const batch = previewBatchEdit(deck,[next.id],'dueAt',dayKey(start),[],now,focusUntil);
  assert.deepEqual(proposal.repeats,review);
  assert.deepEqual(batch.edits[0].repeats,review);
  const draft = {id:next.id,dueAt:start};
  assert.throws(()=>saveTask(deck,draft,now,{focusUntil}),/Review/);
  assert.throws(()=>movePlan(deck,next,start,[],[],now,true,{focusUntil}),/Review/);
  const approved = {approval:review.approval,focusUntil};
  assert.throws(()=>saveTask(deck,draft,now,{...approved,focusUntil:focusUntil+60000}),/Review/);
  assert.throws(()=>applyBatchEdit(deck,batch,[],now,focusUntil+60000),/selection/);
  assert.equal(Date.parse(next.dueAt),+at(1,10));
  saveTask(deck,draft,now,approved);
  assert.equal(Date.parse(next.dueAt),+start);
});

test('paused, own and exactly adjacent timers release the extra hold', ()=>{
  const {deck,active,next,focusUntil} = sample();
  assert.equal(repeatMoveReview(deck,active,start,[],now,focusUntil).approval,null);
  assert.equal(repeatMoveReview(deck,next,at(2,10,5),[],now,focusUntil).approval,null);
  focusPause(deck,now);
  assert.equal(repeatMoveReview(deck,next,start,[],now,focusUntil).approval,null);
});

test('editing a plan checks predicted repeats, earliest start and merged calendar intervals before saving', ()=>{
  const deck = newDeck(), before = at(1,8);
  const next = saveTask(deck,{title:'Review',estimatedMinutes:20},before);
  saveTask(deck,{title:'Routine',dueAt:at(1,10),estimatedMinutes:15,recurrence:'daily'},before);
  const edit = {id:next.id,dueAt:start};
  assert.throws(()=>saveTask(deck,edit,before,{}),/Review/);
  const busy = [{startAt:at(2,10),endAt:at(2,10,10)},{startAt:at(2,10,5),endAt:at(2,10,20)}];
  const review = repeatMoveReview(deck,next,start,busy,before);
  assert.deepEqual(review.details,[{source:'calendar',minutes:20}]);
  assert.deepEqual(review.repeatMinutes,[15]);
  assert.equal(Date.parse(review.alternative),+at(2,10,30));
  assert.throws(()=>saveTask(deck,edit,before,{approval:review.approval}),/Review/);
  saveTask(deck,edit,before,{approval:review.approval,busy});
  saveTask(deck,{id:next.id,title:'Renamed'},before,{});
  const availableAt = at(2,11);
  assert.throws(()=>saveTask(deck,{id:next.id,availableAt},before,{}),/Review/);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, movePlan, repeatMoveReview, previewBatchEdit, previewBudgetMoves,
  toggleTask, skipOccurrence, plannerConflicts, dayKey
} from '../web/model.mjs';

const at = (d,h=9,m=0)=>new Date(2027,2,d,h,m);
const now = at(1,8);
function sample(tentative=false) {
  const deck = newDeck();
  const series = saveTask(deck,{title:'Daily',dueAt:at(1),estimatedMinutes:60,recurrence:'daily',recurrenceFromCompletion:tentative},now);
  const task = saveTask(deck,{title:'Draft',estimatedMinutes:60},now);
  return {deck,series,task};
}

test('moves, budget and batch warn about projected repeats before moving',()=>{
  const {deck,series,task} = sample();
  const review = repeatMoveReview(deck,task,at(2),[],now);
  assert.equal(review.firm[0].id,series.id);
  assert.equal(Date.parse(review.alternative),+at(2,10));
  const busy = [{startAt:at(2,10),endAt:at(2,10,30)}];
  const [proposal] = previewBudgetMoves(deck,[task.id],at(2),busy,now);
  const [edit] = previewBatchEdit(deck,[task.id],'dueAt',dayKey(at(2)),busy,now).edits;
  assert.deepEqual(proposal.repeats,edit.repeats);
  assert.equal(Date.parse(edit.repeats.alternative),+at(2,10,30));
  assert.throws(()=>movePlan(deck,task,at(2),[],[],now),/conflicts/);
  movePlan(deck,task,at(2),[],review.firm,now);
  assert.equal(Date.parse(task.dueAt),+at(2));
});

test('single repeat warnings expire on materialization or skip and never block their own source',()=>{
  const {deck,series,task} = sample();
  assert.equal(repeatMoveReview(deck,series,at(2),[],now).hits.length,0);
  const prior = repeatMoveReview(deck,task,at(2),[],now);
  toggleTask(deck,series.id,at(1,10));
  assert.equal(repeatMoveReview(deck,task,at(2),[],now).hits.length,0);
  assert.equal(plannerConflicts(deck,task,at(2)).length,1);
  const other = sample();
  skipOccurrence(other.deck,other.series.id,at(1));
  assert.equal(repeatMoveReview(other.deck,other.task,at(2),[],now).hits.length,0);
  assert.throws(()=>movePlan(deck,task,at(2),[],prior.firm,now),/conflicts/);
});

test('completion estimates are informational and exact ending boundaries remain open',()=>{
  const {deck,task} = sample(true);
  assert.equal(repeatMoveReview(deck,task,at(2,10),[],now).hits.length,0);
  const review = repeatMoveReview(deck,task,at(2),[],now);
  assert.equal(review.hits.length,1);
  assert.equal(review.firm.length,0);
  assert.equal(review.alternative,undefined);
  movePlan(deck,task,at(2),[],[],now);
});

test('repeat alternatives wait for materials without hiding the original conflict', () => {
  const {deck,task,series} = sample();
  saveTask(deck,{id:task.id,availableAt:at(2,10,35)},now);
  const review = repeatMoveReview(deck,task,at(2),[],now);
  assert.equal(Date.parse(review.alternative),+at(2,10,45));
  assert.equal(review.firm[0].id,series.id);
  saveTask(deck,{id:task.id,availableAt:at(3)},now);
  const later = repeatMoveReview(deck,task,at(2),[],now);
  assert.equal(later.alternative,undefined);
  assert.deepEqual(later.firm,review.firm);
});

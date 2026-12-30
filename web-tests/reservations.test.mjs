import { test } from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, toggleTask, repeatReservations, smartPreview, plannerBounds, skipOccurrence, trashTask, dayKey} from '../web/model.mjs';
const at = day => new Date(2027,2,day,9);
const bounds = day => plannerBounds(dayKey(at(day)));
function setup(extra = {}) {
  const deck = newDeck(), now = new Date(2027,2,1,8);
  const series = saveTask(deck,{title:'Daily',dueAt:at(1),estimatedMinutes:60,recurrence:'daily',...extra},now);
  const other = saveTask(deck,{title:'Work',estimatedMinutes:60},now);
  const holds = day => repeatReservations(deck.tasks,bounds(day),now);
  const plan = (reserveRepeats=true) => smartPreview(deck,[other.id],dayKey(at(2)),540,660,now,{reserveRepeats})[0];
  return {deck,now,series,other,holds,plan};
}
test('scheduled repeats protect the next session without creating tasks or double counting',()=>{
  const {deck,series,holds,plan} = setup();
  const before = structuredClone(deck);
  assert.equal(holds(1).length,0);
  assert.equal(holds(2).length,1);
  assert.equal(Date.parse(plan().start),+at(2)+3600000);
  assert.equal(Date.parse(plan(false).start),+at(2));
  assert.deepEqual(deck,before);
  toggleTask(deck,series.id,new Date(2027,2,1,10));
  assert.equal(holds(2).length,0);
  assert.equal(holds(3).length,1);
  assert.equal(Date.parse(plan(false).start),+at(2)+3600000);
  toggleTask(deck,series.id,new Date(2027,2,1,11));
  assert.equal(holds(3).length,1);
});
test('predictions follow skipping and deletion, completion-based estimates do not reserve time',()=>{
  const {deck,series,holds,plan} = setup({recurrenceFromCompletion:true});
  assert.equal(holds(2)[0].tentative,true);
  assert.equal(Date.parse(plan().start),+at(2));
  skipOccurrence(deck,series.id,at(1));
  assert.equal(holds(2).length,0);
  assert.equal(holds(3).length,1);
  trashTask(deck,series.id,at(1));
  assert.equal(holds(3).length,0);
});
test('monthly projection keeps the 31st anchor and handles midnight overlap',()=>{
  const d=newDeck();
  const now=new Date(2027,0,29,9);
  saveTask(d,{title:'Month',dueAt:new Date(2027,0,31,23,30),estimatedMinutes:60,recurrence:'monthly'},now);
  const a=repeatReservations(d.tasks,plannerBounds('2027-03-01'),now);
  assert.equal(a.length,1);
  assert.equal(dayKey(new Date(a[0].from)),'2027-02-28');
  assert.equal(repeatReservations(d.tasks,plannerBounds('2027-03-31'),now).length,1);
});

test('a temporary move preserves the original future reservations without blocking itself',()=>{
  const {deck,now,series,other} = setup({dueAt:new Date(2027,2,1,11), priority:'urgent'});
  const rows = smartPreview(deck,[series.id,other.id],dayKey(now),540,600,now,{days:2});
  assert.equal(Date.parse(rows[0].start),+at(1));
  assert.equal(Date.parse(rows[1].start),+at(2));
  const self = setup();
  assert.equal(Date.parse(smartPreview(self.deck,[self.series.id],dayKey(at(2)),540,600,now)[0].start),+at(2));
});
test('a split never collides with its own next occurrence and a one-off move leaves later starts free',()=>{
  const {deck,series,now} = setup({estimatedMinutes:120});
  const split = smartPreview(deck,[series.id],dayKey(now),540,600,now,{days:2,split:true,minimum:30,maximum:60});
  assert.equal(split[0].start,null);
  const other = setup({dueAt:new Date(2027,2,1,11)});
  const busy = [{startAt:at(2),endAt:new Date(2027,2,2,10)}];
  const later = smartPreview(other.deck,[other.series.id],dayKey(now),540,660,now,{days:2,busy});
  assert.equal(Date.parse(later[0].start),+at(1));
});
test('day and range projections agree across a daylight saving change',()=>{
  const {deck} = setup({dueAt:new Date(2027,2,12,2,30)});
  const range = {start: bounds(13).start,end:bounds(17).end};
  const single = repeatReservations(deck.tasks,bounds(15),at(12));
  const multi = repeatReservations(deck.tasks,range,at(12));
  assert.deepEqual(single,multi.filter(h=>dayKey(new Date(h.from))===dayKey(at(15))));
  assert.equal(new Date(single[0].from).getHours(),2);
});

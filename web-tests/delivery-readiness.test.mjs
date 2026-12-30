import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, nextProjectStep, readyForFocus, slotSuggestions,
  tasksFor, reminderQueue, toggleTask, trashTask, startSlotFocus
} from '../web/model.mjs';

const now = new Date(2027,2,1,9);
const at = min => new Date(+now + min*60000);
const stamp = min => at(min).toISOString().replace('.000Z','Z');

function fixture() {
  const deck = newDeck();
  const first = saveTask(deck,{title:'Draft',estimatedMinutes:30,dueAt:now},now);
  const last = saveTask(deck,{title:'Proofread',priority:'urgent',estimatedMinutes:15,
    dueAt:at(30),reminderEnabled:true},now);
  first.project = {id:crypto.randomUUID(),name:'Brief',deadlineAt:stamp(120),requires:[]};
  last.project = {...first.project,requires:[first.id]};
  return {deck,first,last};
}

test('project suggestions wait for every prerequisite and recheck a stale focus offer',()=>{
  const {deck,first,last} = fixture();
  assert.equal(tasksFor(deck,'today',now).length,2);
  assert.equal(nextProjectStep(deck,now).id,first.id);
  assert.deepEqual(slotSuggestions(deck,30,now).map(row=>row.task.id),[first.id]);
  assert.equal(readyForFocus(last,[last],now),false);
  toggleTask(deck,first.id,at(10));
  assert.equal(nextProjectStep(deck,at(10)).id,last.id);
  assert.deepEqual(slotSuggestions(deck,30,at(10)).map(row=>row.task.id),[last.id]);
  last.availableAt = stamp(15);
  assert.equal(nextProjectStep(deck,at(10)),undefined);
  assert.equal(nextProjectStep(deck,at(15)).id,last.id);
  toggleTask(deck,first.id,at(16));
  assert.throws(()=>startSlotFocus(deck,last.id,30,at(16)));
  assert.equal(deck.activeFocus,null);
  toggleTask(deck,first.id,at(17));
  trashTask(deck,first.id,at(18));
  assert.equal(readyForFocus(last,deck.tasks,at(18)),false);
});

test('upcoming project reminders arm on unlock and are withdrawn again on reopening',()=>{
  const {deck,first,last} = fixture();
  assert.deepEqual(reminderQueue(deck,[],now),{checkpoint:[],pending:[]});
  toggleTask(deck,first.id,at(5));
  const armed = reminderQueue(deck,[],at(6));
  assert.deepEqual(armed.checkpoint,[[last.id,stamp(30)]]);
  assert.deepEqual(reminderQueue(deck,armed.checkpoint,at(30)).pending,[last]);
  toggleTask(deck,first.id,at(31));
  const locked = reminderQueue(deck,armed.checkpoint,at(32));
  assert.deepEqual(locked,{checkpoint:[],pending:[]});
  toggleTask(deck,first.id,at(33));
  assert.deepEqual(reminderQueue(deck,locked.checkpoint,at(34)).pending,[]);
});

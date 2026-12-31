import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,deliveryForecast,focusStart,focusStop,previewDelivery,applyDelivery,undoDelivery,
  parseDeck,serializeDeck} from '../web/model.mjs';

const at = min => new Date(2027,2,5,0,min);
const iso = min => at(min).toISOString().replace('.000Z','Z');
const part = (startAt,minutes=30) => ({startAt:iso(startAt),minutes});
const busy = [{startAt:iso(570),endAt:iso(630)}];
const rules = {split:true,minimum:15};
function setup(tracked=30) {
  const deck = newDeck(), id = crypto.randomUUID();
  function step(title,estimate,start,requires=[]) {
    const task = saveTask(deck,{title,estimatedMinutes:estimate,dueAt:at(start)},at(0));
    task.project = {id,name:'Issue',deadlineAt:iso(810),requires};
    return task;
  }
  const work = step('Draft',60,540);
  work.plannedBlocks = [part(540),part(600)];
  const proof = step('Proof',30,630,[work.id]);
  const other = step('Separate task',30,720);
  if (tracked) {
    focusStart(deck,work.id,at(540));
    focusStop(deck,at(540+tracked));
  }
  const plan = (now=580,events=busy) => deliveryForecast(deck,id,at(now),540,1020,events,rules)[0];
  return {deck,id,work,proof,other,plan};
}

test('Only the future remainder and successors move after a recorded first session',()=>{
  const {deck,id,work,proof,other} = setup();
  const before = structuredClone(deck);
  const snapshot = previewDelivery(deck,id,540,1020,busy,undefined,at(580),rules);
  assert.deepEqual(deck,before);
  assert.equal(snapshot.options.length,1);
  const choice = snapshot.options[0];
  assert.deepEqual(choice.parts[work.id],[part(540),part(630)]);
  assert.deepEqual(choice.parts[proof.id],[part(660)]);
  assert.deepEqual(choice.parts[other.id],[part(720)]);
  assert.equal(choice.shortage,0);
  const undo = applyDelivery(deck,snapshot,0,busy,undefined,at(580));
  assert.equal(deck.tasks[0].dueAt,iso(540));
  assert.deepEqual(deck.tasks[0].plannedBlocks,[part(540),part(630)]);
  assert.deepEqual(deck.focusSessions,before.focusSessions);
  const copy = parseDeck(serializeDeck(deck));
  assert.deepEqual(copy.tasks[0].plannedBlocks,deck.tasks[0].plannedBlocks);
  assert.throws(()=>undoDelivery(deck,undo,busy,undefined,at(640)));
  focusStart(deck,work.id,at(581));
  focusStop(deck,at(586));
  undoDelivery(deck,undo,busy,undefined,at(587));
  assert.deepEqual(deck.tasks,before.tasks);
  assert.equal(deck.focusSessions.length,2);
});

test('Unconfirmed time, an active timer and a locked conflicting block prevent repairs',()=>{
  const {deck,work,plan} = setup(20);
  assert.equal(plan().reason,'review');
  focusStart(deck,work.id,at(560));
  assert.equal(plan().reason,'active');
  focusStop(deck,at(570));
  work.scheduleLocked = true;
  assert.equal(plan().reason,'locked');
  assert.deepEqual(plan(580,[]).parts[work.id],work.plannedBlocks);
});

test('An ongoing booking stays occupied once, including any focus already logged inside it',()=>{
  assert.equal(setup(10).plan(555).reason,'review');
  assert.equal(setup(0).plan(555).reason,'review');
  const {deck,id,work,proof,plan} = setup(15);
  const choice = plan(555);
  assert.deepEqual(choice.parts[work.id],[part(540),part(630)]);
  assert.deepEqual(choice.parts[proof.id],[part(660)]);
  work.plannedBlocks = [];
  const final = plan(555,[]);
  assert.deepEqual(final.parts[work.id],[part(540,60)]);
  assert.deepEqual(final.parts[proof.id],[part(600)]);
  deck.tasks = [work];
  const [live] = deliveryForecast(deck,id,at(555),540,1020,[]);
  assert.equal(live.finish,iso(600));
  assert.equal(live.latestStart,null);
});

test('Extra logged minutes shrink only future work, including a remainder under the block minimum',()=>{
  const {work,plan} = setup(47);
  const choice = plan(590);
  assert.deepEqual(choice.parts[work.id],[part(540),part(630,13)]);
});

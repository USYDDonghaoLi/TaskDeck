import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, reviseRemaining, focusStart, focusPause, focusStop, slotSuggestions,
  parseDeck, serializeDeck, smartPreview, toggleTask, scheduleParts} from '../web/model.mjs';

const at = (minutes, seconds = 0) => new Date(2027, 4, 12, 6, minutes, seconds);

test('re-estimating an overrun plans only additional work and preserves original and actual time', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title:'Overrun',estimatedMinutes:30},at(0));
  focusStart(deck,task.id,at(0));
  focusPause(deck,at(10));
  focusStart(deck,task.id,at(20));
  focusStop(deck,at(45));
  assert.deepEqual(slotSuggestions(deck,20,at(45)),[]);
  const records = structuredClone(deck.focusSessions);
  reviseRemaining(deck,task.id,20);
  assert.equal(task.estimatedMinutes,55);
  assert.equal(task.originalEstimatedMinutes,30);
  assert.deepEqual(deck.focusSessions,records);
  assert.equal(slotSuggestions(deck,20,at(45))[0].remainingSeconds,1200);
  const [plan] = smartPreview(deck,[task.id],'2027-05-12',540,720,at(45),{remaining:true});
  assert.deepEqual(plan.plannedBlocks.map(p=>p.minutes),[20]);
  focusStart(deck,task.id,at(50));
  assert.throws(()=>reviseRemaining(deck,task.id,40),/Finish focus/);
  focusStop(deck,at(55));
  assert.equal(slotSuggestions(deck,15,at(55))[0].remainingSeconds,900);
  reviseRemaining(deck,task.id,30);
  assert.equal(task.estimatedMinutes,70);
  assert.deepEqual(parseDeck(serializeDeck(deck)),deck);
});

test('work left rounds up partial minutes, protects single locks and refuses invalid edits without mutation', () => {
  const deck = newDeck();
  const task = saveTask(deck, {title:'Lock',estimatedMinutes:30,dueAt:at(60),scheduleLocked:true},at(0));
  const original = scheduleParts(task);
  focusStart(deck,task.id,at(0));
  focusStop(deck,at(1,1));
  const before = structuredClone(deck);
  for (const value of [5,0,1.5,-1,Infinity,3599,'30']) {
    assert.throws(()=>reviseRemaining(deck,task.id,value));
    assert.deepEqual(deck,before);
  }
  reviseRemaining(deck,task.id,40);
  assert.equal(task.estimatedMinutes,42);
  assert.equal(task.originalEstimatedMinutes,30);
  assert.equal(task.scheduleLocked,true);
  assert.deepEqual(task.plannedBlocks,original);
  assert.equal(deck.focusSessions[0].durationSeconds,61);
  assert.deepEqual(parseDeck(serializeDeck(deck)),deck);
  toggleTask(deck,task.id,at(2));
  assert.throws(()=>reviseRemaining(deck,task.id,40));
});

test('revising work left keeps split blocks at their original times', () => {
  const deck = newDeck();
  const task = saveTask(deck,{title:'Split',estimatedMinutes:60,dueAt:at(60),plannedBlocks:[
    {startAt:at(60),minutes:30},{startAt:at(120),minutes:30}]},at(0));
  const blocks = structuredClone(task.plannedBlocks);
  reviseRemaining(deck,task.id,90);
  assert.deepEqual(task.plannedBlocks,blocks);
  assert.throws(()=>reviseRemaining(deck,task.id,59),/bookings/);
  assert.equal(task.estimatedMinutes,90);
});

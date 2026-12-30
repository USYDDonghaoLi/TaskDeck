import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, startBlockFocus, focusStart, focusPause, focusStop, elapsed, matchingSlotGoal,
  focusTimerTarget, serializeDeck, decodeWorkspace, encodeWorkspace, blockExtension, rememberBlock,
  interruptedSeconds, previewWorkspaceImport
} from '../web/model.mjs';

const at = sec => new Date(Date.UTC(2027,2,1,1) + sec * 1000);
const stamp = sec => at(sec).toISOString().replace('.000Z','Z');
const reload = workspace => decodeWorkspace(encodeWorkspace(workspace));
function setup() {
  const deck = newDeck();
  saveTask(deck,{title:'Draft', estimatedMinutes:120, dueAt:at(0), scheduleLocked:true,
    plannedBlocks:[{startAt:at(0),minutes:30},{startAt:at(86400),minutes:90}]},at(-10));
  saveTask(deck,{title:'Interrupt', estimatedMinutes:10},at(-10));
  return {deck,samples:[]};
}

test('block launch counts down only one part across pause, reload, and resume', () => {
  let ws = setup();
  const task = structuredClone(ws.deck.tasks[0]);
  startBlockFocus(ws,task,0,at(0));
  for (const mode of ['stopwatch','countdown','task']) {
    assert.deepEqual(focusTimerTarget(ws.deck,ws.slotGoal,mode,25,120),{limit:1800,countdown:true});
  }
  assert.equal(ws.slotGoal.block.number,1);
  focusPause(ws.deck,at(120));
  ws = reload(ws);
  assert.equal(matchingSlotGoal(ws.deck,ws.slotGoal).block.count,2);
  focusStart(ws.deck,task.id,at(180));
  const goal = matchingSlotGoal(ws.deck,ws.slotGoal);
  assert.equal(goal.seconds,1800);
  assert.equal(elapsed(ws.deck,at(360)),300);
  const file = serializeDeck(ws.deck,ws.slotGoal);
  assert.doesNotMatch(file,/"block"|"interrupted"/);
  assert.equal(previewWorkspaceImport({deck:newDeck(),samples:[]},file).replacement.slotGoal.seconds,1800);
  focusStop(ws.deck,at(360));
  assert.equal(matchingSlotGoal(ws.deck,ws.slotGoal),undefined);
  assert.deepEqual(ws.deck.focusSessions.map(r=>r.durationSeconds),[120,180]);
  assert.deepEqual(ws.deck.tasks[0],task);
  startBlockFocus(ws,task,1,at(86400));
  assert.equal(ws.slotGoal.seconds,5400);
  assert.equal(ws.slotGoal.block.number,2);
});

test('interrupted blocks remember the unspent goal separately from subsequent timers', () => {
  let ws = setup();
  const [task,next] = ws.deck.tasks;
  startBlockFocus(ws,task,0,at(0));
  ws.slotGoal.seconds = blockExtension(ws,[],at(120)).seconds;
  rememberBlock(ws,at(300));
  focusStop(ws.deck,at(300));
  focusStart(ws.deck,next.id,at(300));
  assert.equal(matchingSlotGoal(ws.deck,ws.slotGoal),undefined);
  focusStop(ws.deck,at(460));
  ws = reload(ws);
  assert.equal(interruptedSeconds(ws,task.id,task.plannedBlocks[0]),1800);
  assert.equal(interruptedSeconds(ws,task.id,task.plannedBlocks[1]),undefined);
  const incoming = previewWorkspaceImport(ws,serializeDeck(ws.deck)).replacement;
  assert.equal(interruptedSeconds(incoming,task.id,task.plannedBlocks[0]),undefined);
  startBlockFocus(ws,ws.deck.tasks[0],0,at(500));
  assert.equal(ws.slotGoal.seconds,1800);
  assert.equal(interruptedSeconds(ws,task.id,task.plannedBlocks[0]),undefined);
});

test('block extensions check only occupied seconds, respect pauses, and preserve estimates', () => {
  const ws=setup();
  const task=structuredClone(ws.deck.tasks[0]);
  startBlockFocus(ws,task,0,at(0));
  const upcoming = [{startAt:stamp(2100),endAt:stamp(2400)}];
  assert.deepEqual(blockExtension(ws,upcoming,at(120)),{busy:false,seconds:2100});
  assert.deepEqual(blockExtension(ws,upcoming,at(1900)),{busy:true,seconds:2200});
  focusPause(ws.deck,at(1900));
  assert.deepEqual(blockExtension(ws,upcoming,at(2000)),{busy:true,seconds:2200});
  assert.deepEqual(blockExtension(ws,upcoming,at(2400)),{busy:false,seconds:2200});
  assert.deepEqual(ws.deck.tasks[0],task);
  ws.slotGoal.seconds=3600*60;
  assert.equal(blockExtension(ws,[],at(2500)),undefined);
});

test('invalid indices, changed schedules and paused timers cannot be displaced by block launch', () => {
  const ws=setup(), task=structuredClone(ws.deck.tasks[0]);
  assert.throws(()=>startBlockFocus(ws,task,2,at(0)),/Reopen Planner/);
  assert.throws(()=>startBlockFocus(ws,{...task,title:'Changed'},0,at(0)),/Reopen Planner/);
  assert.equal(ws.deck.activeFocus,null);
  focusStart(ws.deck,ws.deck.tasks[1].id,at(0));
  focusPause(ws.deck,at(100));
  const original=structuredClone(ws);
  assert.throws(()=>startBlockFocus(ws,task,0,at(300)),/Finish the current timer/);
  assert.deepEqual(ws,original);
});

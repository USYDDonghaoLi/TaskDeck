import assert from 'node:assert/strict';
import test from 'node:test';
import {
  newDeck, saveTask, smartPreview, scheduleContext, affectedBookings, applySmartPlan,
  undoSmartPlan, scheduleMoves, focusStart, focusPause, serializeDeck, parseDeck
} from '../web/model.mjs';

const day = '2027-03-02';
const at = minute => new Date(2027,2,2,0,minute);
const iso = minute => at(minute).toISOString().replace('.000Z','Z');
const part = (minute,minutes) => ({startAt:iso(minute),minutes});
const now = at(480);
const history = part(-900,30), conflict = part(540,60), relocated = part(600,60);
const calendar = [{startAt:iso(540),endAt:iso(600)}];

function fixture(parts = [history,conflict],preferences = {}) {
  const deck = newDeck();
  const task = saveTask(deck, {title:'Two-day review',estimatedMinutes:parts.reduce((n,p)=>n+p.minutes,0),
    dueAt:parts[0].startAt,plannedBlocks:parts},at(-920));
  const options = {busy:calendar,protectDeadlines:true,...preferences};
  const affected = () => affectedBookings(deck,day,now,options);
  const propose = (endMinute = 660) => {
    const rows = smartPreview(deck,[task.id],day,540,endMinute,now,options);
    return {day,startMinute:540,endMinute,rows,options,context:scheduleContext(deck)};
  };
  return {deck,task,options,affected,propose};
}

test('shift only the conflicting future hour, preserving estimates, original blocks and real history', () => {
  for (const protectDeadlines of [false,true]) {
    const {deck,task,affected,propose} = fixture(undefined,{protectDeadlines});
    const original = structuredClone(deck);
    assert.deepEqual(affected(),[task.id]);
    const proposal = propose();
    const [row] = proposal.rows;
    assert.deepEqual(row.affectedParts,[conflict]);
    assert.deepEqual(row.plannedBlocks,[history,relocated]);
    assert.equal(row.start,history.startAt);
    assert.equal(scheduleMoves(row),true);
    assert.deepEqual(deck,original);
    assert.throws(()=>applySmartPlan(deck,proposal,at(540),calendar),/Availability/);
    assert.throws(()=>applySmartPlan(deck,proposal,now,[]),/Availability/);
    const undo = applySmartPlan(deck,proposal,now,calendar);
    assert.deepEqual(task.plannedBlocks,[history,relocated]);
    assert.deepEqual(deck.focusSessions,[]);
    assert.equal(task.estimatedMinutes,90);
    assert.deepEqual(parseDeck(serializeDeck(deck)).tasks[0].plannedBlocks,[history,relocated]);
    assert.throws(()=>undoSmartPlan(deck,undo,now,[]),/calendar/);
    assert.throws(()=>undoSmartPlan(deck,undo,at(540),calendar),/started/);
    assert.throws(()=>undoSmartPlan(deck,undo,now,calendar,+at(600)),/timer/);
    task.title = 'Changed';
    assert.throws(()=>undoSmartPlan(deck,undo,now,calendar),/changed/);
    task.title = 'Two-day review';
    undoSmartPlan(deck,undo,now,calendar);
    assert.deepEqual(deck,original);
  }
});

test('future conflict detection excludes history, locks and active or paused timers', () => {
  const {deck,task,options,affected,propose} = fixture([part(470,30),conflict],{busy:[]});
  assert.equal(propose().rows[0].held,true);
  options.busy = [{startAt:iso(475),endAt:iso(490)}];
  assert.deepEqual(affected(),[]);
  saveTask(deck,{title:'Locked sync',estimatedMinutes:60,dueAt:at(540),scheduleLocked:true},now);
  assert.deepEqual(affected(),[task.id]);
  assert.deepEqual(propose().rows[0].plannedBlocks,[part(470,30),relocated]);
  task.scheduleLocked = true;
  assert.deepEqual(affected(),[]);
  task.scheduleLocked = false;
  focusStart(deck,task.id,now);
  assert.deepEqual(affected(),[]);
  focusPause(deck,at(481));
  assert.deepEqual(affected(),[]);
});

test('an affected block cannot displace a later neighbour or consume unavailable working minutes', () => {
  const tail = part(645,15);
  const {deck,task,propose} = fixture([history,conflict,tail]);
  const [blocked] = propose(750).rows;
  assert.equal(scheduleMoves(blocked),false);
  assert.deepEqual(blocked.affectedParts,[conflict]);
  assert.equal(blocked.held,false);
  assert.deepEqual(task.plannedBlocks,[history,conflict,tail]);
  task.plannedBlocks[2] = part(675,15);
  const [fixed] = propose(750).rows;
  assert.deepEqual(fixed.plannedBlocks,[history,relocated,part(675,15)]);
  assert.deepEqual(deck.focusSessions,[]);
  assert.equal(scheduleMoves(propose(645).rows[0]),false);
});

test('a timer hold and multiple future conflicts are handled as one reversible edit', () => {
  const blocks = [history,part(540,30),part(570,30)];
  const {deck,task,affected,propose} = fixture(blocks,{busy:[],focusUntil:+at(590)});
  assert.deepEqual(affected(),[task.id]);
  assert.equal(scheduleMoves(propose(645).rows[0]),false);
  const proposal = propose(660);
  assert.deepEqual(proposal.rows[0].affectedParts,blocks.slice(1));
  const undo = applySmartPlan(deck,proposal,now,[],+at(590));
  assert.deepEqual(task.plannedBlocks,[history,part(600,30),part(630,30)]);
  undoSmartPlan(deck,undo,now,[],+at(590));
  assert.deepEqual(task.plannedBlocks,blocks);
});

test('a wait keeps history and the unaffected tail while moving the early block past material arrival', () => {
  for (const protectDeadlines of [true,false]) {
    const tail = part(720,30);
    const beforeArrival = part(570,60);
    const {deck,task,affected,propose} = fixture([history,beforeArrival,tail],{busy:[],protectDeadlines});
    saveTask(deck,{id:task.id,availableAt:at(607)},now);
    const before = structuredClone(deck);
    assert.deepEqual(affected(),[task.id]);
    assert.equal(scheduleMoves(propose(660).rows[0]),false);
    const proposal = propose(750);
    const [row] = proposal.rows;
    assert.deepEqual(row.affectedParts,[beforeArrival]);
    assert.deepEqual(row.plannedBlocks,[history,part(615,60),tail]);
    const undo = applySmartPlan(deck,proposal,now);
    assert.deepEqual(task.plannedBlocks,row.plannedBlocks);
    assert.equal(task.availableAt,iso(607));
    assert.deepEqual(affected(),[]);
    undoSmartPlan(deck,undo,now);
    assert.deepEqual(deck,before);
  }
});

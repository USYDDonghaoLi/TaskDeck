import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,saveProject,compareProjectLoad,defaultWorkHours,scheduleDefaults} from '../web/model.mjs';

const at = (h,m=0) => new Date(2027,2,5,h,m);
const stamp = (...parts) => at(...parts).toISOString().replace('.000Z','Z');

function fixture() {
  const deck = newDeck(), ids = [];
  for (const title of ['A','B']) {
    const task = saveTask(deck,{title,estimatedMinutes:90},at(7));
    ids.push(saveProject(deck,{name:title,deadlineAt:at(11),members:{[task.id]:[]}},deck.tasks));
  }
  const rules = {...scheduleDefaults,split:true,minimum:15,workHours:defaultWorkHours()};
  const check = (busy=[],focusUntil) => compareProjectLoad(deck,ids,at(8),540,720,busy,rules,focusUntil);
  return {deck,ids,rules,check};
}

test('two individually feasible commitments compete for the same 120 minutes',()=>{
  const {deck,ids,check} = fixture(), before = structuredClone(deck);
  const plans = check();
  assert.equal(plans.length,2);
  assert.notEqual(plans[0].rows[0].project.id,plans[1].rows[0].project.id);
  for (const plan of plans) {
    assert.equal(plan.shortage,60);
    assert.deepEqual(plan.rows.map(r=>r.finish),[stamp(10,30),stamp(12)]);
  }
  assert.deepEqual(deck,before);
  assert.deepEqual(compareProjectLoad(deck,ids.slice(0,1),at(8),540,720,[],null),[]);
});

test('a shared check respects outside bookings, weekday settings, event padding and locks',()=>{
  const {deck,check,rules} = fixture();
  // Both projects have provisional plans. Do not count this former reservation twice.
  deck.tasks[0].dueAt = stamp(9);
  deck.tasks[1].dueAt = stamp(9);
  assert.equal(check()[0].shortage,60);
  deck.tasks[0].scheduleLocked = true;
  assert.ok(check().every(p=>p.rows.find(r=>r.project.id===deck.tasks[0].project.id).finish===stamp(10,30)));
  deck.tasks[0].scheduleLocked = false;
  const outside = saveTask(deck,{title:'Reserved',estimatedMinutes:15,dueAt:at(9)},at(7));
  assert.equal(check()[0].shortage,75);
  outside.dueAt = null;
  rules.workHours.buffer = 15;
  assert.equal(check([{startAt:stamp(9),endAt:stamp(9,15)}])[0].shortage,90);
  rules.workHours.days[4] = '-';
  assert.equal(check()[0].shortage,180);
});

test('no false zero gap on blocked work, missing estimates or an active timer',()=>{
  const {deck,check} = fixture();
  deck.tasks[0].project.requires.push(crypto.randomUUID());
  assert.ok(check().every(p=>p.shortage===null && p.reason==='blocked' && !p.rows.length));
  deck.tasks[0].project.requires = [];
  deck.focusSessions.push({taskID:deck.tasks[0].id,durationSeconds:90*60});
  assert.equal(check()[0].reason,'estimate');
  deck.focusSessions = [];
  deck.activeFocus = {taskID:deck.tasks[0].id};
  assert.equal(check()[0].reason,'active');
});

test('a started project protects independent bookings but releases its successors in either order',()=>{
  const {deck,check} = fixture();
  const [,started] = deck.tasks;
  started.project.deadlineAt = stamp(12);
  started.estimatedMinutes = 60;
  started.dueAt = stamp(7);
  started.plannedBlocks = [{startAt:stamp(7),minutes:30},{startAt:stamp(9),minutes:30}];
  deck.focusSessions.push({taskID:started.id,durationSeconds:1800,startedAt:stamp(7),endedAt:stamp(7,30)});
  const sibling = saveTask(deck,{title:'Independent',estimatedMinutes:30,dueAt:at(10)},at(7));
  sibling.project = {...started.project};
  const next = saveTask(deck,{title:'Successor',estimatedMinutes:15,dueAt:at(9,30)},at(7));
  next.project = {...started.project,requires:[started.id]};
  const before = structuredClone(deck), [first,second] = check();
  assert.equal(first.shortage,0);
  assert.deepEqual(first.rows.map(r=>r.finish),[stamp(11),stamp(11,45)]);
  assert.equal(second.shortage,45);
  assert.deepEqual(second.rows.map(r=>r.finish),[stamp(10,30),stamp(11,45)]);
  assert.deepEqual(deck,before);
});

test('a third order removes a false gap and a chosen lead constrains alternatives',()=>{
  const deck = newDeck(), ids = [];
  for (const [i,title] of ['A','B','C'].entries()) {
    const task = saveTask(deck,{title,estimatedMinutes:i ? 60 : 30,availableAt:at(9,i ? 0 : 30)},at(7));
    ids.push(saveProject(deck,{name:title,deadlineAt:at(10,30+i*30),members:{[task.id]:[]}},deck.tasks));
  }
  const review = first=>compareProjectLoad(deck,ids,at(8),540,780,[],{...scheduleDefaults,split:false},null,first);
  const [base,best] = review();
  assert.equal(base.shortage,30);
  assert.equal(best.attempts,6);
  assert.equal(best.shortage,0);
  assert.deepEqual(best.rows.map(r=>r.project.name),['B','A','C']);
  assert.equal(review(ids[2])[1].rows[0].project.name,'C');
  assert.deepEqual(review('missing'),[]);
});

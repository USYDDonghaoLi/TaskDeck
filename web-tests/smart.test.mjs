import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, smartPreview, applySmartPlan, undoSmartPlan, focusStart, focusPause} from '../web/model.mjs';

const day = '2027-05-12';
const at = (h,m=0) => new Date(2027,4,12,h,m);
const now = at(8);
const startMinute = 540, endMinute = 720;
const iso = d => d.toISOString().replace('.000Z','Z');
function setup() {
  const deck = newDeck();
  const add = (title, dueAt, estimatedMinutes, priority = 'normal') =>
    saveTask(deck,{title,dueAt,estimatedMinutes,priority},now);
  const preview = (...tasks) => ({day,startMinute,endMinute,
    rows:smartPreview(deck,tasks.map(t=>t.id),day,startMinute,endMinute,now)});
  return {deck,add,preview};
}

test('quarter-hour priority, adjacent bookings, partial fit and lossless undo', () => {
  const {deck,add,preview} = setup();
  add('Morning',at(8,45),35);
  const a = add('Inbox',null,30);
  const b = add('Important',at(15),60,'urgent');
  const c = add('Large',at(16),180,'important');
  const before = structuredClone(deck);
  const proposal = preview(a,b,c);
  assert.deepEqual(proposal.rows.map(r=>[r.task.title,r.start]), [
    ['Important',iso(at(9,30))], ['Large',null], ['Inbox',iso(at(10,30))]
  ]);
  assert.deepEqual(deck,before);
  const undo = applySmartPlan(deck,proposal,now);
  assert.equal(undo.length,2);
  assert.equal(c.dueAt,iso(at(16)));
  undoSmartPlan(deck,undo);
  assert.deepEqual(deck,before);
});

test('active focus and changed slots invalidate previews before any writes', () => {
  const {deck,add,preview} = setup();
  const a = add('Draft',null,30), b = add('More',null,30);
  const proposal = preview(a,b);
  add('New meeting',at(9),30);
  const before = structuredClone(deck);
  assert.throws(()=>applySmartPlan(deck,proposal,now), /Availability/);
  assert.deepEqual(deck,before);
  focusStart(deck,a.id,at(8,30));
  focusPause(deck,at(8,35));
  assert.throws(()=>preview(a), /selection/);
  assert.throws(()=>smartPreview(deck,[b.id],day,541,720,now), /work hours/);
});

test('undo respects original overlaps and refuses new conflicts or changed items atomically', () => {
  const {deck,add,preview} = setup();
  const a = add('A',at(14),30), b = add('B',at(15),30);
  add('Original overlap',at(14),10);
  const undo = applySmartPlan(deck,preview(a,b),now);
  const newTask = add('New overlap',at(15),10);
  const before = structuredClone(deck);
  assert.throws(()=>undoSmartPlan(deck,undo),/occupied/);
  assert.deepEqual(deck,before);
  newTask.dueAt = null;
  b.title = 'Edited';
  assert.throws(()=>undoSmartPlan(deck,undo),/changed/);
  b.title = 'B';
  undoSmartPlan(deck,undo);
  assert.equal(a.dueAt,iso(at(14)));
  assert.equal(b.dueAt,iso(at(15)));
});

test('a large task that cannot move keeps its original reservation and no time in the past is offered', () => {
  const {deck,add} = setup();
  const a = add('Large',at(10),180,'urgent'), b = add('Small',null,20);
  const rows = smartPreview(deck,[a.id,b.id],day,540,720,at(9,31));
  assert.deepEqual(rows.map(r=>r.start),[null,null]);
});

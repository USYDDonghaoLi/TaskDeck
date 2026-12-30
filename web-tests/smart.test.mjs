import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, smartPreview, applySmartPlan, undoSmartPlan, focusStart, focusPause,
  dailyReview, visibleStart, displayMinutes, deadlineReference, budget, planBlocks, tasksFor, plannerConflicts, movePlan, parseDeck, serializeDeck, scheduleMoves} from '../web/model.mjs';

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

test('split across lunch and a weekend, honor busy intervals, persist and undo the whole task', () => {
  const {deck,add} = setup();
  const friday = (h,m=0) => new Date(2027,4,14,h,m);
  const monday = (h,m=0) => new Date(2027,4,17,h,m);
  const locked = add('Fixed',friday(9),30);
  locked.scheduleLocked = true;
  const task = add('One task',null,150);
  const options = {days:4,weekdaysOnly:true,lunch:true,lunchStart:600,lunchEnd:630,split:true,minimum:30,maximum:60,
    busy:[{startAt:iso(friday(11,30)),endAt:iso(friday(12))}]};
  const target = '2027-05-14';
  const review = opts => smartPreview(deck,[task.id],target,540,720,now,opts);
  assert.throws(() => smartPreview(deck,[locked.id],target,540,720,now,options), /selection/);
  assert.equal(review({...options, days:3})[0].start, null);
  assert.throws(() => review({...options, minimum:75}), /limits/);
  const original = structuredClone(deck);
  const rows = review(options);
  assert.deepEqual(rows[0].plannedBlocks, [
    {startAt:iso(friday(9,30)), minutes:30}, {startAt:iso(friday(10,30)), minutes:60},
    {startAt:iso(monday(9)), minutes:60}
  ]);
  const undo = applySmartPlan(deck,{day:target,startMinute,endMinute,options,rows},now);
  assert.deepEqual(parseDeck(serializeDeck(deck)),deck);
  assert.equal(deck.tasks.length,2);
  assert.equal(planBlocks(deck,target).length,3);
  assert.equal(budget(deck,friday(9)).planned,120);
  assert.equal(budget(deck,friday(9)).total,2);
  assert.equal(displayMinutes(task,'2027-05-14'),90);
  assert.equal(displayMinutes(task,'2027-05-17'),60);
  assert.equal(visibleStart(task,'2027-05-17'),iso(monday(9)));
  assert.equal(deadlineReference(task),'2027-05-17');
  assert.equal(dailyReview(deck,null,friday(10)).tomorrowIDs.length,0);
  assert.ok(!dailyReview(deck,null,monday(8)).overdue.includes(task));
  assert.ok(!tasksFor(deck,'overdue',monday(8)).includes(task));
  assert.ok(tasksFor(deck,'overdue',new Date(2027,4,18,8)).includes(task));
  assert.equal(budget(deck,monday(9)).planned,60);
  assert.deepEqual(tasksFor(deck,'today',monday(9)),[task]);
  assert.deepEqual(plannerConflicts(deck,locked,monday(9,30)),[task]);
  assert.throws(() => movePlan(deck,task,monday(13)),/Smart schedule/);
  const bad = structuredClone(deck);
  bad.tasks[1].plannedBlocks[1] = bad.tasks[1].plannedBlocks[0];
  assert.throws(() => parseDeck(serializeDeck(bad)),/schedule/);
  undoSmartPlan(deck,undo);
  assert.deepEqual(deck,original);
});

test('remaining time rounds up, rebalances a short tail and checks all old blocks on undo', () => {
  const {deck,add} = setup();
  const task = add('Started',at(9),150);
  deck.focusSessions.push({taskID:task.id,durationSeconds:4859});
  const options = {remaining:true,split:true,minimum:30,maximum:60};
  const rows = smartPreview(deck,[task.id],day,startMinute,endMinute,now,options);
  assert.deepEqual(rows[0].plannedBlocks.map(p => p.minutes),[40,30]);
  assert.ok(scheduleMoves(rows[0]));
  applySmartPlan(deck,{day,startMinute,endMinute,options,rows},now);
  assert.equal(task.estimatedMinutes,150);
  const moved = smartPreview(deck,[task.id],day,780,960,now,options);
  const undo = applySmartPlan(deck,{day,startMinute:780,endMinute:960,options,rows:moved},now);
  const blocker = add('New conflict',at(10),10);
  assert.throws(() => undoSmartPlan(deck,undo), /occupied/);
  blocker.dueAt = null;
  undoSmartPlan(deck,undo);
  assert.deepEqual(task.plannedBlocks,rows[0].plannedBlocks);
  deck.focusSessions[0].durationSeconds = 9000;
  assert.equal(smartPreview(deck,[task.id],day,startMinute,endMinute,now,options)[0].fullyTracked,true);
});

test('retry an urgent task only after another booking moves', () => {
  const {deck,add} = setup();
  const urgent = add('Urgent',null,60,'urgent');
  const other = add('Ordinary',at(9,15),30);
  const rows = smartPreview(deck,[urgent.id,other.id],day,540,630,now);
  assert.deepEqual(rows.map(r => r.start),[iso(at(9,30)),iso(at(9))]);
});

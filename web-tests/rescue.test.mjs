import assert from 'node:assert/strict';
import test from 'node:test';
import {newDeck,saveTask,smartPreview,affectedBookings,applySmartPlan,undoSmartPlan,scheduleMoves,scheduleContext} from '../web/model.mjs';

const day = '2027-03-01';
const at = minute => new Date(2027,2,1,0,minute);
const iso = minute => at(minute).toISOString().replace('.000Z','Z');
const now = at(480);
const options = {days:2,protectDeadlines:true};

function fixture() {
  const deck = newDeck();
  const add = (title,estimatedMinutes,due,extra={}) =>
    saveTask(deck,{title,estimatedMinutes,dueAt:due == null ? null : at(due),...extra},now);
  const preview = (tasks,prefs=options,end=600) => smartPreview(deck,tasks.map(t=>t.id),day,540,end,now,prefs);
  return {deck,add,preview};
}

test('deadline strategy compares candidates, swaps future bookings and leaves a valid plan in place', () => {
  const {add,preview} = fixture();
  const urgent = add('Urgent',60,null,{priority:'urgent'}), due = add('Due',60,null,{deadlineDay:day});
  const starts = rows => rows.map(r => [r.task.title,r.start]);
  assert.deepEqual(starts(preview([urgent,due],{days:2})),[['Urgent',iso(540)],['Due',iso(1980)]]);
  assert.deepEqual(starts(preview([urgent,due])),[['Due',iso(540)],['Urgent',iso(1980)]]);
  urgent.dueAt = iso(540);
  due.dueAt = iso(1980);
  assert.deepEqual(starts(preview([urgent,due])),[['Due',iso(540)],['Urgent',iso(1980)]]);
  const keep = add('Keep',15,615);
  assert.ok(!preview([keep],options,630).some(scheduleMoves));
});

test('failed swaps retain bookings, active segments stay put and fixed repeats remain protected', () => {
  {
    const {add,preview} = fixture();
    const large = add('Too long',90,540), due = add('Due',60,1980,{deadlineDay:day});
    assert.ok(!preview([large,due],{protectDeadlines:true}).some(scheduleMoves));
  }
  {
    const {add,preview} = fixture();
    const split = add('Started',60,470);
    split.plannedBlocks = [{startAt:iso(470),minutes:30},{startAt:iso(540),minutes:30}];
    const free = add('Open',30);
    const rows = preview([split,free]);
    assert.equal(rows.find(r=>r.task.id===split.id).held,true);
    assert.equal(rows.find(r=>r.task.id===free.id).start,iso(570));
  }
  {
    const {deck,add,preview} = fixture();
    const fixed = add('Repeat',30,540,{recurrence:'daily'});
    const next = add('Next',60);
    deck.focusSessions.push({taskID:next.id,durationSeconds:1800});
    const prefs = {...options,remaining:false,reserveRepeats:false,busy:[{startAt:iso(570),endAt:iso(600)}]};
    const rows = preview([fixed,next],prefs);
    assert.equal(rows.find(r=>r.task.id===fixed.id).held,true);
    assert.deepEqual(rows.find(r=>r.task.id===next.id).plannedBlocks,[{startAt:iso(2010),minutes:30}]);
  }
});

test('affected filter checks actual overlap, final occupied second, locks, timers and repeat holds', () => {
  const {deck,add} = fixture();
  const conflict = add('Overlap',60,540), late = add('Late',30,1980,{deadlineDay:day});
  const hit = add('Event',15,630);
  add('Adjacent',15,645);
  const started = add('Started',90,460);
  add('Fixed',30,540).scheduleLocked = true;
  const timer = add('Timer',30,600);
  deck.activeFocus = {taskID:timer.id};
  const clash = add('Against timer',30,600);
  add('Midnight',60,1380,{deadlineDay:day});
  const crosses = add('Crosses midnight',61,2820,{deadlineDay:'2027-03-02'});
  add('Recurring',15,780,{recurrence:'daily'});
  const next = add('Repeat overlap',30,2220);
  add('Inbox',30);
  assert.ok(Date.parse(started.dueAt) < +now);
  const result = affectedBookings(deck,day,now,{...options,busy:[{startAt:iso(630),endAt:iso(645)}]});
  assert.deepEqual(new Set(result),new Set([conflict.id,late.id,hit.id,clash.id,crosses.id,next.id]));
});

test('preview is read-only, stale calendar and task changes stop apply, guarded undo is atomic', () => {
  const {deck,add,preview} = fixture();
  const task = add('Conflict',30,570);
  const before = structuredClone(deck);
  const busy = [{startAt:iso(570),endAt:iso(600)}], prefs = {...options,busy};
  const proposal = {day,startMinute:540,endMinute:600,options:prefs,rows:preview([task],prefs),context:scheduleContext(deck)};
  assert.equal(proposal.rows[0].start,iso(540));
  assert.throws(()=>applySmartPlan(deck,proposal,now,[]),/Availability/);
  assert.throws(()=>applySmartPlan(deck,proposal,at(541),busy),/Availability/);
  task.title = 'Edited';
  assert.throws(()=>applySmartPlan(deck,proposal,now,busy),/Availability/);
  task.title = 'Conflict';
  assert.deepEqual(deck,before);
  const undo = applySmartPlan(deck,proposal,now,busy);
  assert.throws(()=>undoSmartPlan(deck,undo,now,[]),/calendar/);
  assert.throws(()=>undoSmartPlan(deck,undo,at(540),busy),/started/);
  assert.equal(task.dueAt,iso(540));
  undoSmartPlan(deck,undo,now,busy);
  assert.deepEqual(deck,before);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,smartPreview,defaultWorkHours,parseWorkHours,workWindows,affectedBookings,
  applySmartPlan,undoSmartPlan,serializeDeck} from '../web/model.mjs';

const day = '2027-03-01', at = min=>new Date(2027,2,1,0,min), now = at(0);
const stamp = min=>at(min).toISOString().replace('.000Z','Z');
const window = (from,to)=>({startAt:stamp(from),endAt:stamp(to)});
function setup(duration = 45) {
  const deck = newDeck();
  const task = saveTask(deck,{title:'Draft',direction:'Writing',estimatedMinutes:duration},now);
  const workHours = defaultWorkHours(), options = {workHours};
  const preview = () => smartPreview(deck,[task.id],day,540,1080,now,options)[0];
  return {deck,task,workHours,options,preview};
}

test('work ranges reject malformed and overlapping hours and merge adjacent intervals',()=>{
  assert.deepEqual(workWindows('9:00-10:00,10:00-11:15'),[{from:540,to:675}]);
  assert.deepEqual(workWindows('-'),[]);
  assert.equal(workWindows(''),null);
  for (const bad of ['09:00-09:00','09:00-12:00,10:00-11:00','09:00-10:07','22:00-1:00','12:00-24:15']) {
    assert.throws(()=>workWindows(bad),/15-minute/);
  }
  assert.throws(()=>parseWorkHours({...defaultWorkHours(),buffer:61}),/buffer/);
  assert.throws(()=>parseWorkHours({...defaultWorkHours(),days:[]}),/workday/);
  assert.throws(()=>parseWorkHours({...defaultWorkHours(),preferred:{Writing:'-'}}),/15-minute/);
});

test('weekday overrides, a day off, inherited hours and explicit weekend hours are local',()=>{
  const {deck,task,workHours,options,preview} = setup(150);
  assert.equal(preview().start,stamp(540));
  workHours.days[0] = '09:00-10:00,14:00-16:00';
  assert.equal(preview().start,null);
  options.split = true;
  assert.deepEqual(preview().plannedBlocks.map(p=>p.startAt),[stamp(540),stamp(840)]);
  workHours.days[0] = '-';
  assert.equal(preview().start,null);
  options.days = 2;
  assert.equal(preview().start,stamp(1440+540));
  workHours.days.fill('-');
  workHours.days[5] = '08:00-11:00';
  options.days = 7;
  options.weekdaysOnly = true;
  assert.equal(preview().start,stamp(5*1440+480));
  assert.doesNotMatch(serializeDeck(deck),/08:00-11:00/);
  saveTask(deck,{id:task.id,dueAt:at(540)},now);
  assert.deepEqual(affectedBookings(deck,day,now,options),[task.id]);
});

test('soft direction preference falls back if the interval is occupied or would lose a task',()=>{
  const {deck,task,workHours,options,preview} = setup();
  workHours.days[0] = '09:00-10:00,14:00-16:00';
  workHours.preferred.Writing = '14:30-15:30';
  assert.equal(preview().start,stamp(870));
  options.busy = [window(870,930)];
  assert.equal(preview().start,stamp(540));
  options.busy = [];
  saveTask(deck,{id:task.id,priority:'urgent'},now);
  const next = saveTask(deck,{title:'Other',estimatedMinutes:120},now);
  const rows = smartPreview(deck,[task.id,next.id],day,540,1080,now,options);
  assert.deepEqual(rows.map(r=>r.start),[stamp(540),stamp(840)]);
});

test('meeting buffers avoid actual calendar busy time only, including midnight, and undo preserves history',()=>{
  const {deck,task,workHours,options,preview} = setup(15);
  workHours.days[0] = '00:00-01:00';
  workHours.buffer = 15;
  options.busy = [window(-40,-5)];
  assert.equal(preview().start,stamp(15));
  options.focusUntil = +at(30);
  assert.equal(preview().start,stamp(30));
  delete options.focusUntil;
  saveTask(deck,{id:task.id,dueAt:at(5)},now);
  assert.deepEqual(affectedBookings(deck,day,now,options),[task.id]);
  const before = structuredClone(deck);
  const rows = [preview()];
  const undo = applySmartPlan(deck,{day,startMinute:540,endMinute:1080,options,rows},now,options.busy);
  assert.equal(task.dueAt,stamp(15));
  undoSmartPlan(deck,undo,now,options.busy);
  assert.deepEqual(deck,before);
});

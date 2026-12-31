import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,deliveryForecast,defaultWorkHours} from '../web/model.mjs';

const at = min => new Date(2027,2,5,0,min);
const iso = min => at(min).toISOString().replace('.000Z','Z');
const meeting = (start,end) => ({startAt:iso(start),endAt:iso(end)});

function setup(estimatedMinutes=60) {
  const deck = newDeck();
  const task = saveTask(deck,{title:'Deep work',estimatedMinutes},at(0));
  const id = crypto.randomUUID();
  task.project = {id,name:'Release',deadlineAt:iso(1440+660),requires:[]};
  const rules = {workHours:defaultWorkHours(),split:true,minimum:30};
  const plan = (now,busy=[]) => deliveryForecast(deck,id,at(now),540,1020,busy,rules)[0];
  return {task,rules,plan};
}

test('Project deadlines share weekday defaults, closed days and special weekend hours',()=>{
  const {rules,plan} = setup(120);
  rules.weekdaysOnly = true;
  rules.workHours.days[0] = '10:00-11:00,14:00-17:00';
  const friday = plan(960);
  assert.equal(friday.finish,iso(3*1440+660));
  assert.equal(friday.shortage,60);
  rules.workHours.days[5] = '09:00-10:00';
  assert.equal(plan(960).finish,iso(1440+600));
  rules.workHours.days[5] = '-';
  assert.equal(plan(960).finish,friday.finish);
});

test('Lunch and post-meeting buffers reserve actual project capacity',()=>{
  const {task,rules,plan} = setup();
  rules.lunch = true;
  rules.workHours.buffer = 15;
  assert.equal(plan(690,[meeting(690,780)]).finish,iso(855));
  assert.deepEqual(plan(690).parts[task.id].map(p=>p.startAt),[iso(690),iso(780)]);
});

test('Project chunks avoid unusable head and tail fragments and support continuous work',()=>{
  const {task,rules,plan} = setup();
  assert.deepEqual(plan(480,[meeting(541,571)]).parts[task.id],[{startAt:iso(571),minutes:60}]);
  const busy = [meeting(590,630)];
  assert.deepEqual(plan(480,busy).parts[task.id].map(p=>p.minutes),[30,30]);
  rules.split = false;
  assert.deepEqual(plan(480,busy).parts[task.id],[{startAt:iso(630),minutes:60}]);
});

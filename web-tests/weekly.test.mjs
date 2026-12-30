import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, toggleTask, trashTask, weeklyReview, weeklyPreferences, toggleWeeklyGoal,
  decodeWorkspace, encodeWorkspace, serializeDeck, previewWorkspaceImport, replaceWorkspace
} from '../web/model.mjs';

const local = (day, hour = 0, minute = 0) => new Date(2026, 2, day, hour, minute);
const today = local(8,15);
const monday = '2026-03-02';

test('A split task counts only the blocks assigned to each week', () => {
  const deck = newDeck();
  saveTask(deck,{title:'Across weeks',direction:'Work',estimatedMinutes:45,dueAt:local(8,10),
    plannedBlocks:[{startAt:local(8,10),minutes:30},{startAt:local(9,10),minutes:15}]});
  assert.equal(weeklyReview(deck,undefined,today).directions[0].plannedMinutes,30);
  assert.equal(weeklyReview(deck,undefined,local(9)).directions[0].plannedMinutes,15);
});
const add = (deck,title,fields={})=>saveTask(deck, {title, estimatedMinutes:20, direction:'Work',...fields}, local(-6,15));

test('weekly goals cap at three, roll over expressly, and never move a plan',()=>{
  const deck = newDeck();
  const [a,b,c,d] = ['A','B','C','D'].map(title=>add(deck,title,{dueAt:local(2)}));
  const original = structuredClone(deck);
  const toggle = (goals,task,carry=false)=>toggleWeeklyGoal(deck,goals,task.id,carry,monday,today);
  const goals = toggle(toggle(toggle(undefined,a),b),c);
  assert.equal(toggle(goals,d),null);
  assert.equal(toggle(goals,d,true),null);
  assert.equal(toggleWeeklyGoal(deck,goals,a.id,true,monday,local(9)),null);
  const carried = toggle(goals,b,true);
  const following = weeklyReview(deck,carried,local(9));
  assert.deepEqual(following.goals,[b]);
  assert.deepEqual(following.unfinished,[a,c]);
  assert.deepEqual(weeklyReview(deck,toggle(carried,b),local(9)).goals,[]);
  assert.equal(weeklyPreferences(deck,carried,local(23)),undefined);
  assert.deepEqual(deck,original);
  toggleTask(deck,b.id,today);
  assert.deepEqual(weeklyReview(deck,carried,local(9)).goals,[]);
  assert.equal(toggle(carried,b,true),null);
  trashTask(deck,c.id,today);
  assert.deepEqual(weeklyReview(deck,carried,today).goals.map(task=>task.id),[a.id,b.id]);
});

test('weekly picks survive local reload but do not enter portable archives, imports or recovery points',()=>{
  const deck = newDeck();
  const task = saveTask(deck,{title:'Local'});
  const week = weeklyReview(deck).week;
  const weekly = toggleWeeklyGoal(deck,undefined,task.id,false,week);
  const current = decodeWorkspace(encodeWorkspace({deck, samples:[],weekly}));
  assert.deepEqual(current.weekly,weekly);
  const archive = serializeDeck(deck);
  assert.equal(JSON.parse(archive).weekly,undefined);
  const replacement = previewWorkspaceImport(current,archive).replacement;
  const changed = replaceWorkspace(current,replacement);
  assert.equal(changed.weekly,undefined);
  assert.equal(changed.recovery.weekly,undefined);
  assert.equal(weeklyPreferences(deck,{picks:{[week]:[task.id,task.id]}}),undefined);
});

test('weekly analysis clips at Monday, local six-hour bands, and a spring DST transition',()=>{
  const zone = process.env.TZ;
  try {
    process.env.TZ='America/Los_Angeles';
    const deck = newDeck();
    const a = add(deck,'Inbox'), b = add(deck,'Old');
    add(deck,'Future',{dueAt:local(9)});
    const paused = add(deck,'Paused');
    const done = add(deck,'Done',{dueAt:local(3)});
    toggleTask(deck,done.id,local(4));
    const session = (task,from,to,durationSeconds,direction='Work') => ({
      taskID:task.id, direction, durationSeconds, startedAt:from.toISOString(), endedAt:to.toISOString()
    });
    deck.activeFocus={taskID:paused.id, runningSince:null};
    deck.focusSessions=[
      session(done,local(3,11,50),local(3,12,10),600),
      session(b,local(1,23,59),local(2,0,1),120,'Other'),
      session(b,local(8,1,30),local(8,6,30),14400)
    ];
    const review = weeklyReview(deck,undefined,local(8,15));
    assert.equal(review.week,monday);
    assert.deepEqual(review.periods,[12660,2100,300,0]);
    assert.deepEqual(review.directions,[
      {name:'Work',plannedMinutes:20,focusSeconds:15000},
      {name:'Other',plannedMinutes:0,focusSeconds:60}
    ]);
    assert.deepEqual(review.stale,[a]);
    assert.equal(review.trends.length,4);
    assert.equal(review.trends[0].delta,null);
    assert.deepEqual(review.trends.at(-1),{start:monday,tracked:1,delta:-50,dated:1,late:1});
  } finally {
    if (zone === undefined) delete process.env.TZ;
    else process.env.TZ=zone;
  }
});

test('deadline takes precedence over plan date and missing estimates stay untracked',()=>{
  const deck = newDeck();
  const item = add(deck,'Done',{dueAt:local(3),deadlineDay:'2026-03-06'});
  toggleTask(deck,item.id,local(4));
  const review = weeklyReview(deck,undefined,today);
  assert.deepEqual(review.trends.at(-1),{start:monday,tracked:0,delta:null,dated:1,late:0});
});

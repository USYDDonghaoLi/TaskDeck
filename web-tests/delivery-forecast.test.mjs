import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,deliveryForecast,focusStart,focusStop,dayKey} from '../web/model.mjs';

const at = (hour,minute=0,delta=0) => new Date(2026,2,13+delta,hour,minute,0);
const iso = (...args) => at(...args).toISOString().replace('.000Z','Z');
const project = {id:crypto.randomUUID(),name:'Article',deadlineAt:iso(11,30),requires:[]};

function setup() {
  const deck = newDeck();
  const make = (title,estimatedMinutes,prerequisites=[]) => {
    const step = saveTask(deck,{title,estimatedMinutes},at(6));
    step.project = {...project,requires:prerequisites.map(p=>p.id)};
    return step;
  };
  const outline = make('Outline',30), draft = make('Draft',90,[outline]), proof = make('Proofread',30,[draft]);
  const material = saveTask(deck,{title:'Sort material',estimatedMinutes:30,dueAt:at(10,30)},at(6));
  const forecast = (now=at(8),busy=[]) => deliveryForecast(deck,project.id,now,540,720,busy);
  return {deck,outline,draft,proof,material,forecast};
}

test('Friday preview compares keeping the plan and moving one task, without writing either',()=>{
  const {deck,outline,draft,proof,material,forecast} = setup();
  const original = structuredClone(deck);
  const [base,alternative] = forecast();
  assert.deepEqual(deck,original);
  assert.equal(base.reason,null);
  assert.equal(base.finish,iso(12));
  assert.equal(base.latestStart,null);
  assert.equal(base.shortage,30);
  assert.equal(base.moved,null);
  assert.deepEqual(base.parts[outline.id],[{startAt:iso(9),minutes:30}]);
  assert.deepEqual(base.parts[draft.id],[{startAt:iso(9,30),minutes:60},{startAt:iso(11),minutes:30}]);
  assert.deepEqual(base.parts[proof.id],[{startAt:iso(11,30),minutes:30}]);
  assert.equal(alternative.finish,iso(11,30));
  assert.equal(alternative.latestStart,iso(9));
  assert.equal(alternative.shortage,0);
  assert.equal(alternative.moved,material.id);
  assert.deepEqual(alternative.parts[material.id],[{startAt:iso(11,30),minutes:30}]);
  assert.deepEqual(alternative.parts[draft.id],[{startAt:iso(9,30),minutes:90}]);
});

test('work left, completed steps, earliest starts, locks and meetings constrain both directions',()=>{
  const {deck,outline,draft,proof,material,forecast} = setup();
  material.scheduleLocked = true;
  assert.equal(forecast().length,1);
  outline.completedAt = iso(8);
  draft.availableAt = iso(9,15);
  focusStart(deck,draft.id,at(7));
  assert.equal(forecast()[0].reason,'active');
  focusStop(deck,at(7,45));
  const meeting = [{startAt:iso(10),endAt:iso(10,30)}];
  const result = forecast(at(8),meeting)[0];
  assert.deepEqual(result.parts[draft.id],[{startAt:iso(9,15),minutes:45}]);
  assert.ok(!(outline.id in result.parts));
  assert.equal(result.latestStart,iso(9,15));
  assert.equal(result.finish,iso(11,30));
  proof.dueAt = iso(11);
  proof.scheduleLocked = true;
  assert.equal(forecast(at(8),meeting)[0].latestStart,iso(9,15));
  draft.availableAt = iso(9,16);
  const impossible = forecast(at(8),meeting)[0];
  assert.equal(impossible.reason,'capacity');
  assert.deepEqual(impossible.parts,{});
  proof.dueAt = iso(10);
  assert.equal(forecast(at(8),meeting)[0].reason,'locked');
});

test('a missing, deleted or circular dependency, an exhausted estimate and a long horizon never yield a partial plan',()=>{
  const {outline,draft,proof,deck,forecast} = setup();
  outline.project.requires = [proof.id];
  assert.equal(forecast()[0].reason,'blocked');
  outline.project.requires = [];
  outline.deletedAt = iso(7);
  assert.equal(forecast()[0].reason,'blocked');
  outline.deletedAt = null;
  draft.project.requires = [crypto.randomUUID()];
  assert.equal(forecast()[0].reason,'blocked');
  draft.project.requires = [outline.id];
  deck.focusSessions.push({taskID:draft.id,durationSeconds:5400});
  assert.equal(forecast()[0].reason,'estimate');
  deck.focusSessions = [];
  for (const item of [outline,draft,proof]) item.project.deadlineAt = iso(12,0,14);
  assert.equal(forecast()[0].reason,'bounds');
});

test('repeats occupy future windows, per-task deadlines remain hard and an unlocked past start is repairable',()=>{
  const {outline,material,forecast} = setup();
  material.recurrence = 'daily';
  material.dueAt = iso(9,0,-1);
  outline.dueAt = iso(8,0,-1);
  const [result,other] = forecast();
  assert.equal(other,undefined);
  assert.equal(result.parts[outline.id][0].startAt,iso(9,30));
  assert.equal(result.finish,iso(12));
  outline.deadlineDay = dayKey(at(9,0,-1));
  assert.equal(forecast()[0].reason,'capacity');
});

import {saveProject, projectBlocked, serializeDeck, parseDeck, previewDelivery, applyDelivery, undoDelivery,
  trashTask, restoreTask} from '../web/model.mjs';

test('reject cycles, preserve hidden members on rename and keep explicit seconds after a round trip', () => {
  const deck = newDeck(), now = at(8);
  const one = saveTask(deck,{title:'First'},now), two = saveTask(deck,{title:'Next'},now);
  const both = {[one.id]:[],[two.id]:[one.id]};
  const definition = {id:null,name:'Release',deadlineAt:new Date(+at(11,30) + 15000),members:both};
  assert.throws(()=>saveProject(deck,{...definition,members:{...both,[one.id]:[two.id]}},deck.tasks),/Circular/);
  assert.ok(deck.tasks.every(t=>!t.project));
  const id = saveProject(deck,definition,deck.tasks);
  trashTask(deck,two.id,now);
  saveProject(deck,{...definition,id,name:'Renamed',members:{[one.id]:[]}},deck.tasks);
  const copy = parseDeck(serializeDeck(deck));
  restoreTask(copy,two.id);
  assert.deepEqual(copy.tasks[1].project.requires,[one.id]);
  assert.equal(copy.tasks[1].project.name,'Renamed');
  assert.equal(Date.parse(copy.tasks[1].project.deadlineAt),+definition.deadlineAt);
  assert.ok(projectBlocked(copy.tasks[1],copy.tasks));
  copy.tasks[0].project.requires.push(two.id);
  assert.throws(()=>parseDeck(serializeDeck(copy)),/Circular/);
});

test('preserve completed sessions on undo, refuse out-of-date changes, and keep a single moved task draggable', () => {
  const {deck} = setup(), now = at(8);
  const initial = structuredClone(deck.tasks);
  const preview = previewDelivery(deck,project.id,540,720,[],undefined,now);
  assert.equal(preview.options.length,2);
  assert.throws(()=>applyDelivery(deck,preview,1,[{startAt:iso(10),endAt:iso(11)}],undefined,now));
  assert.deepEqual(deck.tasks,initial);
  const undo = applyDelivery(deck,preview,1,[],undefined,now);
  assert.deepEqual(deck.tasks.map(t=>t.dueAt),[iso(9),iso(9,30),iso(11),iso(11,30)]);
  assert.equal(deck.tasks[3].plannedBlocks.length,0);
  const changed = structuredClone(deck);
  changed.tasks[0].title = 'Other';
  assert.throws(()=>undoDelivery(changed,undo,[],undefined,at(8,10)));
  assert.throws(()=>undoDelivery(deck,undo,[],undefined,at(9,5)));
  focusStart(deck,initial[0].id,at(8,10));
  focusStop(deck,at(8,15));
  undoDelivery(deck,undo,[],undefined,at(8,20));
  assert.deepEqual(deck.tasks,initial);
  assert.equal(deck.focusSessions.at(-1).durationSeconds,300);
  assert.throws(()=>applyDelivery(deck,preview,0,[],undefined,now));
});

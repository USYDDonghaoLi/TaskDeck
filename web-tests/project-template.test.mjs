import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, saveProject, serializeDeck, parseDeck, copyProject, projectChain, projectBlocked,
  focusStart, focusStop} from '../web/model.mjs';

const now = new Date('2027-03-10T12:00:00Z');
const next = new Date(2027,2,16,12);
const create = (source,options={}) => ({source,name:'  Next  ',deadlineAt:next,...options});

function setup() {
  const deck = newDeck();
  const start = '2027-03-10T09:00:00Z';
  const first = saveTask(deck,{title:'Outline',direction:'Product',notes:'Draft a short brief',priority:'important',
    estimatedMinutes:45,subtasks:['Research'],deadlineDay:'2027-03-11',dueAt:start,scheduleLocked:true,
    plannedBlocks:[{startAt:start,minutes:45}],availableAt:'2027-03-09T08:00:00Z',reminderEnabled:true,
    reminderAt:'2027-03-10T08:00:00Z'},now);
  const second = saveTask(deck,{title:'Write'},now);
  const last = saveTask(deck,{title:'Proof'},now);
  first.originalEstimatedMinutes = 25;
  focusStart(deck,first.id,new Date('2027-03-10T09:00:00Z'));
  focusStop(deck,new Date('2027-03-10T09:30:00Z'));
  first.completedAt = first.subtasks[0].completedAt = '2027-03-10T10:00:00Z';
  const members = {[first.id]:[], [second.id]:[first.id], [last.id]:[first.id,second.id]};
  const source = saveProject(deck,{name:'Original',deadlineAt:new Date(2027,2,12,12),members},deck.tasks);
  return {deck,source};
}

test('project templates shift civil deadlines and rebuild internal links without copying work history',()=>{
  const {deck,source} = setup();
  const before = structuredClone(deck);
  const id = copyProject(deck,create(source),before.tasks,now);
  assert.notEqual(id,source);
  assert.deepEqual(deck.tasks.slice(0,3),before.tasks);
  assert.deepEqual(deck.focusSessions,before.focusSessions);
  assert.equal(deck.focusSessions.length,1);
  const [a,b,c] = deck.tasks.slice(3);
  assert.equal(new Set(deck.tasks.map(t=>t.id)).size,6);
  assert.equal(a.project.name,'Next');
  assert.equal(+new Date(a.project.deadlineAt),+next);
  assert.equal(a.deadlineDay,'2027-03-15');
  assert.equal(b.deadlineDay,null);
  assert.deepEqual(c.project.requires,[a.id,b.id]);
  assert.equal(projectBlocked(b,deck.tasks),true);
  assert.equal(a.originalEstimatedMinutes,45);
  assert.equal(a.estimatedMinutes,45);
  assert.equal(a.priority,'important');
  assert.equal(a.notes,'Draft a short brief');
  assert.equal(a.subtasks[0].title,'Research');
  assert.notEqual(a.subtasks[0].id,before.tasks[0].subtasks[0].id);
  assert.equal(a.subtasks[0].completedAt,null);
  for (const task of [a,b,c]) {
    assert.equal(task.project.id,id);
    assert.ok(!task.completedAt && !task.availableAt && !task.dueAt && !task.plannedBlocks.length);
    assert.ok(!task.scheduleLocked && !task.reminderEnabled && !task.reminderAt && !task.deletedAt);
  }
  assert.deepEqual(parseDeck(serializeDeck(deck)).tasks,deck.tasks);
});

test('missing prerequisites require consent and stale, invalid or overflowing copies are atomic',()=>{
  const {deck,source} = setup();
  const expected = structuredClone(deck.tasks);
  deck.tasks[1].deletedAt = '2027-03-10T12:00:00Z';
  const before = structuredClone(deck);
  assert.throws(()=>copyProject(deck,create(source),expected),/latest project/);
  assert.throws(()=>copyProject(deck,create(source),before.tasks),/omitted/);
  assert.throws(()=>copyProject(deck,create(source,{name:'  '}),before.tasks),/Invalid project/);
  assert.throws(()=>copyProject(deck,create(source,{deadlineAt:new Date(1583,0,1,16)}),before.tasks));
  assert.deepEqual(deck,before);
  const id = copyProject(deck,create(source,{omitMissing:true}),before.tasks);
  const added = deck.tasks.filter(t=>t.project.id === id);
  assert.deepEqual(added.map(t=>t.title),['Outline','Proof']);
  assert.deepEqual(added[1].project.requires,[added[0].id]);
});

test('quick links follow selected list order and never reuse existing branches',()=>{
  const links = projectChain(['last','first','second']);
  assert.deepEqual([...links].map(([key,set])=>[key,[...set]]),[
    ['last',[]],['first',['last']],['second',['first']]
  ]);
});

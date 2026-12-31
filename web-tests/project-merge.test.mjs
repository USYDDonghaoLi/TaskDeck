import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, saveProject, serializeDeck, parseDeck, projectBlocked,
  previewFileMerge, reviewMergeProjects, resolveFileMerge} from '../web/model.mjs';

function setup() {
  const deck = newDeck();
  const [a,b,c] = ['Outline','Draft','Check'].map(title=>saveTask(deck,{title}));
  const members = {[a.id]:[],[b.id]:[a.id],[c.id]:[b.id]};
  const id = saveProject(deck,{name:'Original',deadlineAt:new Date('2027-05-17T09:00:00Z'),members},deck.tasks);
  return {deck,id,members};
}

test('one project header decision does not replace independent edits or prerequisites',()=>{
  const {deck,id,members} = setup();
  const current = {deck,samples:[]}, next = structuredClone(deck);
  saveProject(next,{id,name:'Revised',deadlineAt:new Date('2027-05-17T10:00:00Z'),members},next.tasks);
  next.tasks[0].title = 'New title';
  const preview = previewFileMerge(current,serializeDeck(next));
  assert.equal(preview.projectChanges.length,1);
  assert.equal(preview.conflicts.length,1);
  const key = preview.projectChanges[0].key, field = preview.conflicts[0].key;
  assert.throws(()=>resolveFileMerge(current,preview,new Map([[field,'file']])), /each project/);
  const incoming = resolveFileMerge(current,preview,new Map([[key,'file'],[field,'local']]));
  assert.equal(incoming.replacement.deck.tasks[0].title,'Outline');
  assert.ok(incoming.replacement.deck.tasks.every(t=>t.project.name === 'Revised'));
  assert.deepEqual(incoming.replacement.deck.tasks[2].project.requires,[deck.tasks[1].id]);
  const local = resolveFileMerge(current,preview,new Map([[key,'local'],[field,'file']]),true);
  assert.ok(local.updateFile);
  assert.equal(local.replacement.deck.tasks[0].title,'New title');
  assert.ok(parseDeck(local.output).tasks.every(t=>t.project.deadlineAt === deck.tasks[0].project.deadlineAt));
  assert.equal(deck.tasks[0].title,'Outline');
});

test('omitted prerequisites can be included recursively or kept explicitly blocked, without writeback',()=>{
  const {deck} = setup();
  const current = {deck:newDeck(),samples:[]};
  const source = serializeDeck(deck), preview = previewFileMerge(current,source);
  const prior = deck.tasks.slice(0,2).map(t=>t.id);
  const omitted = new Set(prior.map(id=>'tasks-'+id));
  const links = reviewMergeProjects(current,preview,new Map(),omitted);
  assert.deepEqual(links.include,new Set(prior));
  assert.deepEqual(links.missing,[{task:'Check',prior:'Draft'}]);
  assert.throws(()=>resolveFileMerge(current,preview,new Map(),true,omitted), /missing prerequisites/);
  const result = resolveFileMerge(current,preview,new Map(),true,omitted,{keepBlocked:true});
  assert.equal(result.updateFile,false);
  assert.equal(result.output,source);
  const tasks = result.replacement.deck.tasks;
  assert.equal(tasks.length,1);
  assert.equal(projectBlocked(tasks[0],tasks),true);
  assert.equal(current.deck.tasks.length,0);
  assert.equal(reviewMergeProjects(current,preview,new Map()).missing.length,0);
});

test('a project-level edit affects local-only and file-only members but retains their own links',()=>{
  const {deck,id} = setup();
  const current = {deck:structuredClone(deck),samples:[]};
  const extra = saveTask(deck,{title:'Additional'});
  const first = deck.tasks[0];
  deck.tasks = [first,extra];
  saveProject(deck,{id,name:'New name',deadlineAt:new Date('2027-05-17T10:00:00Z'),
    members:{[first.id]:[],[extra.id]:[first.id]}},deck.tasks);
  const preview = previewFileMerge(current,serializeDeck(deck));
  assert.equal(preview.conflicts.length,0);
  const key = preview.projectChanges[0].key;
  for (const [choice,name] of [['file','New name'],['local','Original']]) {
    const result = resolveFileMerge(current,preview,new Map([[key,choice]]),true);
    const tasks = parseDeck(result.output).tasks;
    assert.equal(tasks.length,4);
    assert.ok(tasks.every(t=>t.project.name === name));
    assert.deepEqual(tasks.at(-1).project.requires,[first.id]);
  }
});

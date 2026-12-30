import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {join} from 'node:path';
import {randomUUID} from 'node:crypto';
import {newDeck,saveTask,startBlockFocus,elapsed,blockExtension,previewWorkspaceImport,replaceWorkspace,
  encodeWorkspace,decodeWorkspace,serializeDeck,serializeRecovery} from '../web/model.mjs';

function native(mode, archive) {
  const database = join(process.argv[3],randomUUID()+'.sqlite3');
  return execFileSync(process.argv[2],[mode,database],{input:archive,encoding:'utf8'});
}
function readHandoff(source) {
  const archive = JSON.parse(source);
  assert.equal(archive.schemaVersion,8);
  assert.equal(archive.focusBlock.goalSeconds,3600);
  assert.equal(archive.focusGoalSeconds,3600);
  for (const field of ['interrupted','commitments','calendar','slotGoal']) assert.ok(!(field in archive));
  const here = {deck:newDeck(),samples:[]};
  const {replacement} = previewWorkspaceImport(here,source);
  const copy = decodeWorkspace(encodeWorkspace(replaceWorkspace(here,replacement)));
  assert.equal(copy.deck.activeFocus.runningSince,null);
  assert.equal(copy.slotGoal.block.number,2);
  assert.equal(copy.slotGoal.block.count,2);
  assert.equal(copy.slotGoal.block.minutes,60);
  assert.equal(copy.slotGoal.seconds-elapsed(copy.deck),3000);
  assert.equal(blockExtension(copy,[]).seconds,3900);
  return copy;
}

// Mac to Web, then Web back to a fresh native workspace.
const mac = readHandoff(native('block-source'));
const portable = serializeDeck(mac.deck,mac.slotGoal,{includeCurrentBlock:true});
readHandoff(native('block-import',portable));
const regular = serializeDeck(mac.deck,mac.slotGoal);
assert.equal(JSON.parse(native('block-fallback',regular)).focusBlock,undefined);
for (const change of [{number:1},{goalSeconds:3601},{taskID:randomUUID()},{minutes:'60'},{endAt:'invalid'}]) {
  const stale = JSON.parse(portable);
  Object.assign(stale.focusBlock,change);
  const result = JSON.parse(native('block-fallback',JSON.stringify(stale)));
  assert.equal(result.focusBlock,undefined);
  assert.equal(result.focusGoalSeconds,3600);
}

// A running Web timer is paused at export on the Mac and never double-counted.
const first = new Date('2026-03-02T10:00:00Z');
const second = new Date(+first+7200000);
const web = {deck:newDeck(),samples:[]};
const task = saveTask(web.deck,{title:'Web start',dueAt:first,estimatedMinutes:90,
  plannedBlocks:[{startAt:first,minutes:30},{startAt:second,minutes:60}]},first);
const series = saveTask(web.deck,{title:'Waiting repeat',recurrence:'daily',dueAt:first,
  availableAt:first},first);
saveTask(web.deck,{id:series.id,dueAt:second,onlyThis:true},first);
assert.equal(JSON.parse(serializeDeck(web.deck)).schemaVersion,7);
startBlockFocus(web,task,1,second);
const live = JSON.parse(serializeDeck(web.deck,web.slotGoal,{includeCurrentBlock:true}));
live.exportedAt = new Date(+second+600000).toISOString().replace('.000Z','Z');
const historical = {recovery:{deck:live,samples:[],slotGoal:web.slotGoal}};
const regularRecovery = serializeRecovery(historical,new Date(+second+172800000));
assert.equal(JSON.parse(native('block-fallback',regularRecovery)).focusGoalSeconds,3600);
const restored = readHandoff(native('block-import',JSON.stringify(live)));
assert.equal(restored.deck.focusSessions.length,1);
const waiting = restored.deck.tasks.find(t=>t.id === series.id);
assert.equal(Date.parse(waiting.availableAt),+first);
assert.equal(Date.parse(waiting.recurrenceOriginAt),+first);
assert.equal(JSON.parse(serializeDeck(restored.deck,restored.slotGoal)).schemaVersion,7);
console.log('TaskDeck two-way block handoff passed in '+process.env.TZ);

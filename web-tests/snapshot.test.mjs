import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,focusStart,focusStop,elapsed,serializeDeck,previewWorkspaceImport,replaceWorkspace,
  decodeWorkspace,encodeWorkspace,snapshotTiming,previewWorkspaceRestore} from '../web/model.mjs';

const start = new Date('2027-03-01T15:55:00Z');
const later = new Date(+start+172800000);
function copy() {
  const deck = newDeck(), task = saveTask(deck,{title:'Read'},start);
  focusStart(deck, task.id, start);
  return {...JSON.parse(serializeDeck(deck)), exportedAt: '2027-03-01T16:05:00Z'};
}
const current = {deck:newDeck(),samples:[]};
test('snapshot pauses only on import, including across midnight, without duplicate records',()=>{
  const {replacement} = previewWorkspaceImport(current,JSON.stringify(copy()));
  const fresh = replaceWorkspace(current,replacement,'pause',later);
  assert.equal(elapsed(fresh.deck,later),600);
  focusStop(fresh.deck,later);
  assert.deepEqual(fresh.deck.focusSessions.map(s=>s.durationSeconds),[600]);
  const live = replaceWorkspace(current,replacement,'continue',later);
  assert.equal(elapsed(decodeWorkspace(encodeWorkspace(live)).deck,later),172800);
  const point = previewWorkspaceRestore({...current,recovery:{deck:copy(),samples:[]}});
  assert.equal(elapsed(replaceWorkspace(current,point,'pause',later).deck,later),600);
  assert.equal(replacement.deck.focusSessions.length,0);
});
test('old or skewed snapshots need an explicit decision',()=>{
  for (const stamp of [undefined,'invalid','2026-03-01T00:00:00Z','2028-03-01T00:00:00Z']) {
    const data = {...copy(),exportedAt:stamp};
    const {replacement} = previewWorkspaceImport(current,JSON.stringify(data));
    assert.equal(snapshotTiming(replacement,later).trusted,false);
    assert.throws(()=>replaceWorkspace(current,replacement,'pause',later));
    assert.equal(elapsed(replaceWorkspace(current,replacement,'saved',later).deck,later),0);
  }
});

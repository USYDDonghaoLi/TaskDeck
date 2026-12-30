import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {join} from 'node:path';
import {randomUUID} from 'node:crypto';
import {addFocusRecord, deleteFocusRecord, editFocusRecord, newDeck, parseDeck, saveTask,
  serializeDeck, undoFocusRecord} from '../web/model.mjs';

// A local midnight and a DST jump fall within the synthetic history.
const start = new Date('2026-03-07T23:55:00');
const end = new Date(+start + 1_801_000);
const now = new Date(+end + 9_000_000);
const deck = newDeck();
const task = saveTask(deck, {title:'Manual', direction:'Review', estimatedMinutes:35}, start);
const point = saveTask(deck, {title:'Marker', estimatedMinutes:20}, start);
const stamp = start.toISOString().replace('.000Z','Z');
deck.focusSessions.push({id:randomUUID(), taskID:point.id, taskTitle:point.title, direction:point.direction,
  startedAt:stamp, endedAt:stamp, durationSeconds:0, note:'Point'});
const added = addFocusRecord(deck, {taskID:task.id, startedAt:start, endedAt:end, note:'Initial'}, now);
const revised = editFocusRecord(deck, added.after, {note:'From web'}, now);
assert.equal(revised.after.durationSeconds, 1801);
const file = join(process.argv[3], randomUUID() + '.sqlite3');
const source = execFileSync(process.argv[2], ['records', file], {input:serializeDeck(deck), encoding:'utf8'});
const copy = parseDeck(source);
const restored = copy.focusSessions.find(s => s.id === revised.after.id);
const adjacent = copy.focusSessions.find(s => s.note === 'Adjacent');
assert.equal(restored.note, 'From Mac');
assert.equal(restored.durationSeconds, 1860);
assert.equal(adjacent.startedAt, restored.endedAt);
assert.equal(adjacent.durationSeconds, 8941);
assert.equal(copy.focusSessions.find(s => s.note === 'Preserve zero').durationSeconds, 0);
const saved = structuredClone(restored);
const deletion = deleteFocusRecord(copy, restored);
assert.equal(copy.focusSessions.length, 2);
undoFocusRecord(copy, deletion, now);
assert.deepEqual(copy.focusSessions.find(s => s.id === saved.id), saved);
assert.deepEqual(parseDeck(serializeDeck(copy)), copy);
console.log('Focus history editing, timer precision and undo parity passed in', process.env.TZ);

import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseDeck, saveTask, serializeDeck } from '../web/model.mjs';

const [, , state, directory] = process.argv;
const source = readFileSync(join(directory, 'native.json'), 'utf8');
const deck = parseDeck(source);
const now = new Date(JSON.parse(source).exportedAt);
const [scheduled, inbox] = deck.tasks;

assert.equal(deck.schemaVersion, 5);
assert.equal(inbox.dueAt, null);
assert.equal(scheduled.recurrence, 'weekdays');
assert.equal(scheduled.reminderEnabled, true);
assert.deepEqual(scheduled.subtasks.map(step => !!step.completedAt), [true, false]);
assert.equal(deck.focusSessions[0].taskID, scheduled.id);
assert.equal(deck.activeFocus.taskID, scheduled.id);
assert.equal(deck.activeFocus.runningSince === null, state === 'paused');
writeFileSync(join(directory, 'copy.json'), serializeDeck(deck));

saveTask(deck, { id: scheduled.id, title: 'Check contrast', estimatedMinutes: 45 }, now);
saveTask(deck, {
  title: 'Review notes', direction: 'Planning', estimatedMinutes: 15, priority: 'urgent'
}, now);
deck.budgetMinutes = 330;
const edited = serializeDeck(deck);
assert.deepEqual(parseDeck(edited), deck);
writeFileSync(join(directory, 'edited.json'), edited);

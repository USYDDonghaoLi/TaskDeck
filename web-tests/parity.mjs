import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { effectiveReminderAt, parseDeck, previewWorkspaceImport, saveTask, serializeDeck } from '../web/model.mjs';

const [, , state, directory] = process.argv;
const source = readFileSync(join(directory, 'native.json'), 'utf8');
const deck = parseDeck(source);
const now = new Date(JSON.parse(source).exportedAt);
const [scheduled, inbox] = deck.tasks;

assert.equal(deck.schemaVersion, 5);
assert.equal(scheduled.originalEstimatedMinutes, 60);
assert.equal(scheduled.estimatedMinutes, 25);
assert.deepEqual(scheduled.plannedBlocks.map(p => p.minutes), [10,15]);
assert.equal(scheduled.scheduleLocked, true);
assert.equal(deck.focusSessions.at(-1).durationSeconds, 0);
assert.equal(inbox.dueAt, null);
assert.equal(scheduled.recurrence, state === 'paused' ? 'days-5' : 'weekly');
assert.equal(scheduled.recurrenceInterval, state === 'paused' ? 1 : 3);
assert.equal(scheduled.recurrenceFromCompletion, true);
assert.equal(scheduled.deadlineDay, '2027-01-20');
assert.equal(inbox.deadlineDay, '2028-02-29');
assert.equal(scheduled.reminderEnabled, true);
assert.equal(Date.parse(effectiveReminderAt(scheduled)), 1_800_001_801_000);
assert.equal(Date.parse(effectiveReminderAt(inbox)), 1_800_006_603_000);
assert.deepEqual(scheduled.subtasks.map(step => !!step.completedAt), [true, false]);
assert.equal(deck.focusSessions[0].taskID, scheduled.id);
assert.equal(deck.activeFocus.taskID, scheduled.id);
assert.equal(deck.activeFocus.runningSince === null, state === 'paused');
const {replacement} = previewWorkspaceImport({deck, samples: []}, source);
assert.equal(replacement.slotGoal?.seconds, state === 'paused' ? 600 : undefined);
writeFileSync(join(directory, 'copy.json'), serializeDeck(deck, replacement.slotGoal));

// An older archive has no baseline. Both clients must use its current estimate.
const legacy = JSON.parse(source);
for (const task of legacy.tasks) {
  delete task.originalEstimatedMinutes;
  delete task.plannedBlocks;
  delete task.scheduleLocked;
  delete task.deadlineDay;
  delete task.reminderAt;
  delete task.recurrenceInterval;
  delete task.recurrenceFromCompletion;
}
writeFileSync(join(directory, 'legacy.json'), JSON.stringify(legacy));
const upgraded = parseDeck(JSON.stringify(legacy));
assert.equal(effectiveReminderAt(upgraded.tasks[0]), upgraded.tasks[0].dueAt);
assert.equal(effectiveReminderAt(upgraded.tasks[1]), null);
assert.equal(upgraded.tasks[0].originalEstimatedMinutes, 25);
assert.ok(upgraded.tasks.every(t => !t.deadlineDay && t.recurrenceInterval === 1 && !t.recurrenceFromCompletion));
saveTask(upgraded, {id: scheduled.id, estimatedMinutes: 55}, now);
assert.equal(upgraded.tasks[0].originalEstimatedMinutes, 25);
writeFileSync(join(directory, 'upgraded.json'), serializeDeck(upgraded));

saveTask(deck, { id: scheduled.id, title: 'Check contrast', estimatedMinutes: 45 }, now);
saveTask(deck, { id: inbox.id, reminderAt: new Date(+now + 300_000) }, now);
assert.equal(deck.tasks.find(task => task.id === scheduled.id).originalEstimatedMinutes, 60);
saveTask(deck, {
  title: 'Review notes', direction: 'Planning', estimatedMinutes: 15, priority: 'urgent', dueAt:now,
  reminderEnabled:true, reminderAt:new Date(+now + 123_000),
  plannedBlocks:[{startAt:now,minutes:10}], scheduleLocked:true,
  recurrence:state === 'paused' ? 'lastWeekday' : 'monthly', deadlineDay:'2027-02-01', recurrenceInterval:2, recurrenceFromCompletion:true
}, now);
deck.budgetMinutes = 330;
const edited = serializeDeck(deck);
assert.deepEqual(parseDeck(edited), deck);
writeFileSync(join(directory, 'edited.json'), edited);

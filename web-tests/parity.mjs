import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { execFileSync } from 'node:child_process';
import { previewFileMerge, resolveFileMerge, effectiveReminderAt, parseDeck, previewWorkspaceImport, saveTask, serializeDeck } from '../web/model.mjs';

const [, , state, directory] = process.argv;
const source = readFileSync(join(directory, 'native.json'), 'utf8');
const deck = parseDeck(source);
const now = new Date(JSON.parse(source).exportedAt);
const [scheduled, inbox] = deck.tasks;

// Exercise both JSON readers, both writers and a real SQLite round trip.
function cycle(fields, schemaVersion) {
  const sample = parseDeck('[]');
  const task = saveTask(sample, {title:'Round trip',...fields}, now);
  const input = serializeDeck(sample);
  assert.equal(JSON.parse(input).schemaVersion, schemaVersion);
  const native = execFileSync(join(directory,'archive-check'), ['cycle',join(directory,'cycle.sqlite3')], {input,encoding:'utf8'});
  assert.equal(JSON.parse(native).schemaVersion, schemaVersion);
  assert.deepEqual(parseDeck(native).tasks,[task]);
}
cycle({dueAt:'2027-05-01T11:00:00Z',recurrence:'daily',recurrenceOriginAt:'2027-05-01T09:00:00Z',
  reminderEnabled:true, reminderAt:'2027-05-01T08:30:00Z'}, 6);
cycle({dueAt:'2027-05-01T11:00:00Z',recurrence:'daily',recurrenceOriginAt:'2027-05-01T09:00:00Z',
  reminderEnabled:true, reminderAt:'2027-05-01T08:30:00Z',availableAt:'2027-05-01T08:15:00Z'}, 7);

cycle({dueAt:'2027-05-02T11:00:00Z',recurrence:'daily',recurrenceOriginAt:'2027-05-01T09:00:00Z',
  seriesTiming:{reminderEnabled:true,reminderAt:'2027-05-01T08:30:00Z',deadlineDay:'2027-05-01'}}, 9);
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

// Pass a real Swift archive through browser edits, a native SQLite merge and
// shared-file rewrite, then merge again on the web without duplicating rows.
const transfer = parseDeck(source);
transfer.activeFocus = null;
delete transfer.focusGoalSeconds;
transfer.budgetMinutes = 390;
transfer.tasks[1].deletedAt = JSON.parse(source).exportedAt;
transfer.focusSessions[0].note = 'Checked on web';
const firstBlock = '2027-02-28T09:00:00Z';
const fromWeb = saveTask(transfer, {title:'Web only',estimatedMinutes:30,
  recurrence:'monthly',recurrenceAnchorDay:31,dueAt:firstBlock,scheduleLocked:true,
  plannedBlocks:[{startAt:firstBlock,minutes:15},{startAt:'2027-02-28T11:00:00Z',minutes:15}]},now);
transfer.focusSessions.push({...transfer.focusSessions[1], id: crypto.randomUUID(), taskID: fromWeb.id,
  taskTitle: fromWeb.title, note:'Web zero'});
// The same field decisions must survive a native SQLite round trip.
const splitFile = parseDeck(source);
splitFile.activeFocus = null;
delete splitFile.focusGoalSeconds;
splitFile.tasks.length = 1;
splitFile.focusSessions = [];
saveTask(splitFile, {id:scheduled.id, title:'Reviewed title', notes:'From file', priority:'urgent',
  direction:'Web', dueAt:now, scheduleLocked:false, recurrence:'monthly', recurrenceFromCompletion:false,
  recurrenceAnchorDay:31, subtasks:['Review']},now);
const fieldSource = serializeDeck(splitFile);
writeFileSync(join(directory,'merge-fields.json'),fieldSource);
const response = execFileSync(join(directory, 'archive-check'), ['merge', directory], {
  encoding: 'utf8', input: serializeDeck(transfer)
});
assert.equal(parseDeck(response).budgetMinutes, 390);
assert.deepEqual(parseDeck(response).tasks.find(t => t.id === fromWeb.id),fromWeb);
const withoutAnchor = structuredClone(transfer);
delete withoutAnchor.tasks.find(t => t.id === fromWeb.id).recurrenceAnchorDay;
assert.equal(previewFileMerge({deck:withoutAnchor,samples:[]},response).conflicts.length,1);
const local = {deck: transfer, samples: []};
const incoming = previewFileMerge(local, response);
assert.equal(incoming.conflicts.length, 0);
assert.deepEqual(incoming.additions.tasks.map(item => item.title), ['Mac only']);
const filtered = resolveFileMerge(local, incoming, new Map(), true,
  new Set(['tasks-' + incoming.additions.tasks[0].id]));
assert.equal(filtered.updateFile, false);
assert.equal(filtered.output, response);
assert.equal(filtered.changed, false);
const merged = resolveFileMerge(local, incoming, new Map());
assert.equal(merged.replacement.deck.focusSessions.length, 3);
assert.deepEqual(merged.replacement.deck.tasks.filter(item => item.deletedAt).map(item => item.id), [inbox.id]);
assert.equal(previewFileMerge(merged.replacement, response).identical, 7);


const fieldReturn = readFileSync(join(directory,'merged-fields.json'),'utf8');
const here = parseDeck(source);
here.activeFocus = null;
delete here.focusGoalSeconds;
here.tasks.length = 1;
here.focusSessions = [];
here.tasks[0].estimatedMinutes = 95;
const baseline = {deck:here, samples:[]};
const mixed = previewFileMerge(baseline,fieldSource);
const fieldDecisions = new Map(mixed.conflicts[0].groups.map(({part,key}) =>
  [key, ['title','priority','subtasks'].includes(part) ? 'file' : 'local']));
const picked = resolveFileMerge(baseline,mixed,fieldDecisions,true);
assert.equal(picked.changed,true);
assert.equal(picked.updateFile,true);
assert.deepEqual(parseDeck(fieldReturn).tasks,picked.replacement.deck.tasks);
assert.equal(previewFileMerge(picked.replacement,fieldReturn).conflicts.length,0);

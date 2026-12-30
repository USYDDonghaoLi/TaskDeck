import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, saveTask, searchTasks, matchesTaskFilters, slotSuggestions, smartPreview, skipOccurrence, toggleTask,
  applySmartPlan, undoSmartPlan, deadlineBeforeAvailability, isWaiting, previewFileMerge, resolveFileMerge, parseDeck,
  serializeDeck, movePlan, affectedBookings} from '../web/model.mjs';

const at = (day,hour,minute=0) => new Date(2026,2,day,hour,minute);
const stamp = date => date.toISOString().replace('.000Z','Z');
const now = at(7,7), day = '2026-03-07', earliest = at(7,10,7);
function setup(extra = {}) {
  const deck = newDeck();
  const task = saveTask(deck,{title:'Waiting for materials',estimatedMinutes:30,availableAt:earliest,
    reminderEnabled:true,reminderAt:at(7,8),deadlineDay:'2026-03-06',...extra},now);
  return {deck,task};
}

test('waiting never hides a search result, deadline risk or independent reminder', () => {
  const {deck,task} = setup();
  assert.equal(isWaiting(task,now),true);
  assert.equal(deadlineBeforeAvailability(task),true);
  assert.equal(task.reminderAt,stamp(at(7,8)));
  assert.deepEqual(searchTasks(deck,{query:'materials',view:'today'},now),[task]);
  assert.equal(matchesTaskFilters(task,'all','pastDeadline',now),true);
  assert.equal(matchesTaskFilters(task,'all','waiting',now),true);
  assert.equal(matchesTaskFilters(task,'all','waiting',earliest),false);
  assert.deepEqual(slotSuggestions(deck,30,new Date(+earliest-1000)),[]);
  assert.equal(slotSuggestions(deck,30,earliest)[0].task.id,task.id);
  assert.equal(JSON.parse(serializeDeck(deck)).schemaVersion,7);
  assert.deepEqual(parseDeck(serializeDeck(deck)).tasks,[task]);
  saveTask(deck,{id:task.id,availableAt:null});
  assert.equal(JSON.parse(serializeDeck(deck)).schemaVersion,5);
  assert.equal(slotSuggestions(deck,30,now)[0].task.id,task.id);
});

test('earliest start gates ordinary, split and deadline-protected placements and stale previews', () => {
  for (const options of [{},{split:true,minimum:15,maximum:15},{protectDeadlines:true}]) {
    const {deck,task} = setup({dueAt:at(7,9),deadlineDay:'2026-03-07'});
    assert.equal(deadlineBeforeAvailability(task),false);
    assert.equal(affectedBookings(deck,day,now).includes(task.id),true);
    assert.equal(smartPreview(deck,[task.id],day,540,600,now,options)[0].start,null);
    const rows = smartPreview(deck,[task.id],day,540,720,now,options);
    assert.equal(rows[0].start,stamp(at(7,10,15)));
    const proposal = {day,startMinute:540,endMinute:720,rows,options};
    const undo = applySmartPlan(deck,proposal,now);
    assert.equal(task.availableAt,stamp(earliest));
    assert.equal(task.reminderAt,stamp(at(7,8)));
    undoSmartPlan(deck,undo,now);
    assert.equal(task.dueAt,stamp(at(7,9)));
    saveTask(deck,{id:task.id,availableAt:at(7,12)});
    assert.throws(() => applySmartPlan(deck,proposal,now), /Availability changed/);
  }
});

test('availability follows the original repeat cadence through one-off moves, skip and completion', () => {
  const {deck,task} = setup({dueAt:at(7,11),recurrence:'daily'});
  movePlan(deck,task,at(7,12));
  assert.equal(task.availableAt,stamp(earliest));
  skipOccurrence(deck,task.id,at(7,13));
  assert.equal(task.availableAt,stamp(at(8,10,7)));
  assert.equal(task.dueAt,stamp(at(8,11)));
  toggleTask(deck,task.id,at(8,12));
  assert.equal(deck.tasks[1].availableAt,stamp(at(9,10,7)));
});

test('a wait changes the plan merge group and invalid timestamps are rejected', () => {
  const {deck,task} = setup();
  const local = {deck:structuredClone(deck),samples:[]};
  saveTask(deck,{id:task.id,availableAt:at(9,9),dueAt:at(9,10)});
  const preview = previewFileMerge(local,serializeDeck(deck));
  const [group] = preview.conflicts[0].groups;
  assert.equal(group.part,'plan');
  assert.ok(group.fields.includes('availableAt') && group.fields.includes('dueAt'));
  const merged = resolveFileMerge(local,preview,new Map([[group.key,'file']]),true);
  assert.deepEqual(merged.replacement.deck.tasks,[task]);
  assert.throws(() => saveTask(deck,{id:task.id,availableAt:'bad date'}));
  assert.throws(() => parseDeck(JSON.stringify({...deck,tasks:[{...task,availableAt:'2026-02-30T08:00:00Z'}]})));
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck, dayKey, saveTask, movePlan, skipOccurrence, repeatPreview, toggleTask, parseDeck,
  serializeDeck, effectiveReminderAt, smartPreview, applySmartPlan, undoSmartPlan, previewFileMerge,
  resolveFileMerge, repeatMoveReview, previewBatchEdit, applyBatchEdit, previewBudgetMoves} from '../web/model.mjs';

const at = (month,day,hour=9) => new Date(2026,month-1,day,hour);
const stamp = d => d.toISOString().replace('.000Z','Z');
function setup(extra = {}) {
  const deck = newDeck();
  const task = saveTask(deck, {title:'Standup',dueAt:at(3,7),recurrence:'daily',reminderEnabled:true,...extra},at(3,1));
  return {deck,task};
}

test('one-off moves, preview and skipping preserve local clock, reminders and the original deadline offset', () => {
  const {deck,task} = setup({deadlineDay:'2026-03-07',reminderAt:at(3,7,8)});
  movePlan(deck, task, at(3,7,11));
  assert.equal(task.recurrenceOriginAt,stamp(at(3,7)));
  assert.equal(effectiveReminderAt(task),stamp(at(3,7,8)));
  assert.equal(JSON.parse(serializeDeck(deck)).schemaVersion,6);
  assert.deepEqual(repeatPreview(task,true), [8,9,10].map(day => stamp(at(3,day))));
  const fresh = parseDeck(serializeDeck(deck));
  const next = skipOccurrence(fresh,task.id,at(3,7,12));
  assert.equal(next.dueAt,stamp(at(3,8)));
  assert.equal(next.deadlineDay,'2026-03-08');
  assert.equal(next.reminderAt,stamp(at(3,8,8)));
  assert.equal(next.recurrenceOriginAt,undefined);
  assert.equal(JSON.parse(serializeDeck(fresh)).schemaVersion,5);
  saveTask(fresh,{id:task.id,dueAt:at(3,8,11),onlyThis:false});
  toggleTask(fresh,task.id,at(3,8,12));
  assert.equal(fresh.tasks[1].dueAt,stamp(at(3,9,11)));
});

test('multiple temporary moves preserve monthly phase and completion-based clock across file exchange', () => {
  const {deck,task} = setup({dueAt:at(1,31),recurrence:'monthly'});
  movePlan(deck,task,at(2,1,12));
  movePlan(deck,task,at(2,2,13));
  assert.deepEqual(repeatPreview(task,true), [at(2,28),at(3,31),at(4,30)].map(stamp));
  assert.equal(effectiveReminderAt(task),stamp(at(2,2,13)));
  toggleTask(deck,task.id,at(2,2,14));
  assert.equal(deck.tasks[1].recurrenceAnchorDay,31);
  assert.equal(deck.tasks[1].dueAt,stamp(at(2,28)));
  const second = setup({recurrenceFromCompletion:true,recurrenceInterval:2});
  saveTask(second.deck,{id:second.task.id,dueAt:at(3,8,15)});
  toggleTask(second.deck,second.task.id,at(3,11,17));
  assert.equal(second.deck.tasks[1].dueAt,stamp(at(3,13)));
});

test('smart undo restores the previous origin, even across a reload', () => {
  for (const moved of [true,false]) {
    const {deck,task} = setup();
    if (moved) movePlan(deck,task,at(3,7,10));
    const now = at(3,7,7), day = dayKey(now);
    const before = structuredClone(deck.tasks);
    const rows = smartPreview(deck,[task.id],day,720,840,now);
    const undo = applySmartPlan(deck,{day,startMinute:720,endMinute:840,rows},now);
    assert.equal(task.recurrenceOriginAt,stamp(at(3,7)));
    const fresh = parseDeck(serializeDeck(deck));
    undoSmartPlan(fresh,undo,now);
    assert.deepEqual(fresh.tasks,before);
  }
});

test('a cadence exception merges with the complete schedule and cannot be attached to an unscheduled task', () => {
  const {deck,task} = setup();
  const local = {deck:structuredClone(deck),samples:[]};
  movePlan(deck,task,at(3,7,11));
  const preview = previewFileMerge(local,serializeDeck(deck));
  const [plan] = preview.conflicts[0].groups;
  assert.equal(plan.part,'plan');
  assert.ok(plan.fields.includes('recurrenceOriginAt') && plan.fields.includes('dueAt'));
  const merged = resolveFileMerge(local,preview,new Map([[plan.key,'file']]),true);
  assert.deepEqual(merged.replacement.deck.tasks,[task]);
  task.dueAt = null;
  assert.throws(() => parseDeck(serializeDeck(deck)));
});

test('projected collisions remain reviewable while moving one occurrence, batching and editing', () => {
  const {deck,task} = setup({dueAt:at(3,8,11)});
  const now = at(3,8,7), target = at(3,9,11);
  const weekly = saveTask(deck,{title:'Weekly',dueAt:at(3,8),estimatedMinutes:15,recurrence:'weekly'},now);
  const [preview] = previewBudgetMoves(deck,[weekly.id],target,[],now);
  assert.equal(preview.repeats.firm[0].id,task.id);
  assert.throws(()=>movePlan(deck,weekly,target,[],[],now),/conflicts/);
  movePlan(deck,weekly,target,[],preview.repeats.firm,now);
  assert.equal(weekly.recurrenceOriginAt,stamp(at(3,8)));
  const batch = previewBatchEdit(deck,[weekly.id],'dueAt','2026-03-10',[],now);
  assert.equal(batch.edits[0].repeats.firm[0].id,task.id);
  applyBatchEdit(deck,batch,[],now);
  const edited = saveTask(deck,{id:weekly.id,title:'Weekly review'},now);
  assert.equal(edited.dueAt,stamp(at(3,10,11)));
  assert.equal(edited.recurrenceOriginAt,stamp(at(3,8)));
  assert.equal(repeatMoveReview(deck,task,at(3,15),[],now).firm[0].id,weekly.id);
  assert.equal(repeatPreview(edited,true)[0],stamp(at(3,15)));
  const conflicts = repeatMoveReview(deck,edited,at(3,11,11),[],now).firm;
  movePlan(deck,edited,at(3,11,11),[],conflicts,now,false);
  assert.equal(edited.recurrenceOriginAt,undefined);
  assert.equal(repeatPreview(edited,true)[0],stamp(at(3,18,11)));
});

test('returning a monthly exception to the original civil day preserves the month-end anchor', () => {
  const {deck,task} = setup({dueAt:at(2,28),recurrence:'monthly',recurrenceAnchorDay:31});
  movePlan(deck,task,at(3,1));
  movePlan(deck,task,at(2,28,11),[],[],at(2,28,7),false);
  assert.equal(task.recurrenceAnchorDay,31);
  assert.equal(task.recurrenceOriginAt,undefined);
  assert.equal(repeatPreview(task,true)[0],stamp(at(3,31,11)));
});

test('one-off reminder, availability and deadline edits survive reload without changing the next occurrence', () => {
  for (const skip of [false,true]) {
    const {deck,task} = setup({deadlineDay:'2026-03-07',reminderAt:at(3,7,8),availableAt:at(3,7,7)});
    saveTask(deck,{id:task.id,onlyThis:true,dueAt:at(3,8,12),reminderAt:at(3,8,11),
      deadlineDay:'2026-03-08',availableAt:at(3,8,8)});
    saveTask(deck,{id:task.id,onlyThis:true,reminderEnabled:false,reminderAt:null});
    const copy = parseDeck(serializeDeck(deck));
    if (skip) skipOccurrence(copy, task.id, at(3,8,13));
    else toggleTask(copy, task.id, at(3,8,13));
    const next = copy.tasks.at(-1);
    assert.equal(next.dueAt,stamp(at(3,9)));
    assert.equal(next.reminderAt,stamp(at(3,9,8)));
    assert.equal(next.deadlineDay,'2026-03-09');
    assert.equal(next.availableAt,stamp(at(3,9,7)));
    assert.equal(next.seriesTiming,undefined);
  }
});

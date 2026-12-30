import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, searchTasks, parseSavedViews, previewCapture, applyCapture, undoCapture,
  focusStart, focusStop, toggleTask, parseDeck, serializeDeck, dayKey, trashTask
} from '../web/model.mjs';

const now = new Date(2027,0,15,8);
const later = new Date(+now+60000);
const ids = plan => plan.rows.map(row=>row.task.id);

test('global views remain global, scoped views search within both list and direction',()=>{
  const deck = newDeck();
  const a = saveTask(deck,{direction:'Work',title:'Refund'},now);
  saveTask(deck,{direction:'Home',title:'Trip',subtasks:['Refund packing']},now);
  const b = saveTask(deck,{direction:'Work',title:'Costs',notes:'Refund',dueAt:now},now);
  const c = saveTask(deck,{direction:'Work',title:'Refund old'},now);
  trashTask(deck,c.id,now);
  const saved={name:'Scoped',direction:'Work',query:'REFUND',view:'inbox',priority:'all',date:'all',sort:'default'};
  const [old,local]=parseSavedViews(JSON.stringify([saved,{...saved,name:'Current',limitToList:true}]));
  assert.equal(searchTasks(deck,old,now).length,3);
  assert.deepEqual(searchTasks(deck,local,now),[a]);
  assert.deepEqual(searchTasks(deck,{...local,view:'today'},now),[b]);
  assert.deepEqual(searchTasks(deck,{...local,view:'trash'},now),[c]);
  assert.throws(()=>parseSavedViews(JSON.stringify([{...saved,limitToList:'true'}])));
});

test('preview parses each line once, flags duplicates, skips deselected lines and protects stale workspaces',()=>{
  const deck=newDeck();
  saveTask(deck,{title:'Refund'},now);
  const before=structuredClone(deck);
  const preview=previewCapture(deck,'refund\r\nTomorrow at 3pm Review 1h\n\nReview\nOutline',{now,direction:'Work'});
  assert.deepEqual(deck,before);
  assert.deepEqual(preview.rows.map(row=>row.duplicate),[false,false,false,false]);
  assert.deepEqual(preview.rows.map(row=>row.sameTitle),[true,false,true,false]);
  const [_,review,,outline]=ids(preview);
  assert.throws(()=>applyCapture(deck,preview,[]));
  assert.throws(()=>applyCapture(deck,preview,[review,review]));
  const receipt=applyCapture(deck,preview,[review,outline]);
  assert.equal(deck.tasks.length,3);
  assert.equal(receipt[0].estimatedMinutes,60);
  assert.equal(dayKey(receipt[0].dueAt),'2027-01-16');
  assert.equal(receipt[1].dueAt,null);
  assert.equal(receipt[1].direction,'Work');
  assert.throws(()=>applyCapture(deck,preview,[review]));
  saveTask(deck,{title:'Unrelated'},now);
  undoCapture(deck,receipt,later);
  assert.deepEqual(deck.tasks.filter(t=>!t.deletedAt).map(t=>t.title),['Refund','Unrelated']);
  assert.throws(()=>undoCapture(deck,receipt,later));
  assert.throws(()=>previewCapture(deck,'Line\n'.repeat(101),{now}));
  assert.throws(()=>previewCapture(deck,'x'.repeat(1025),{now}));
  assert.throws(()=>previewCapture(deck,'\n\t',{now}));
});

test('a task copy gets new identities, resetting reminders, checkmarks and recurrence',()=>{
  const deck=newDeck();
  const task=saveTask(deck,{title:'Trip',notes:'Costs',direction:'Home',priority:'important',estimatedMinutes:40,
    dueAt:later,deadlineDay:dayKey(later),recurrence:'weekly',reminderEnabled:true,
    subtasks:[{title:'Packing',completedAt:now}]},now);
  const plan=previewCapture(deck,'Next trip',{templateID:task.id,now});
  const [copy]=applyCapture(deck,plan,ids(plan));
  assert.equal(copy.title,'Next trip');
  assert.equal(copy.estimatedMinutes,40);
  assert.equal(copy.notes,'Costs');
  assert.equal(copy.direction,'Home');
  assert.equal(copy.priority,'important');
  assert.notEqual(copy.id,task.id);
  assert.notEqual(copy.subtasks[0].id,task.subtasks[0].id);
  assert.equal(copy.subtasks[0].completedAt,null);
  assert.equal(copy.dueAt,null);
  assert.equal(copy.deadlineDay,null);
  assert.equal(copy.reminderEnabled,false);
  assert.equal(copy.recurrence,'none');
  assert.equal(parseDeck(serializeDeck(deck)).tasks.length,2);
});

test('one changed, completed or tracked task protects the whole capture from undo',()=>{
  for (const mutate of [
    (deck,id)=>saveTask(deck,{id,notes:'Edited'},later),
    (deck,id)=>toggleTask(deck,id,later),
    (deck,id)=>focusStart(deck,id,now),
    (deck,id)=>{focusStart(deck,id,now);focusStop(deck,later);}
  ]) {
    const deck=newDeck();
    const plan=previewCapture(deck,'One\nTwo',{now});
    const receipt=applyCapture(deck,plan,ids(plan));
    mutate(deck,receipt[1].id);
    const before=structuredClone(deck);
    assert.throws(()=>undoCapture(deck,receipt,later));
    assert.deepEqual(deck,before);
  }
});

test('same title on different days stays selected and exact matches are optional',()=>{
  const deck=newDeck();
  const text='Today at 9am Review\nTomorrow at 3pm Review\nToday at 9am Review';
  const plan=previewCapture(deck,text,{now});
  assert.deepEqual(plan.rows.map(row=>row.duplicate),[false,false,true]);
  assert.deepEqual(plan.rows.map(row=>row.sameTitle),[false,true,true]);
  const receipt=applyCapture(deck,plan,plan.rows.filter(row=>!row.duplicate).map(row=>row.task.id));
  assert.equal(receipt.length,2);
  assert.deepEqual(previewCapture(deck,text,{now}).rows.map(row=>row.duplicate),[true,true,true]);
  undoCapture(deck,receipt,later);
  const again=previewCapture(deck,text,{now});
  assert.deepEqual(again.rows.map(row=>row.duplicate),[false,false,true]);
  assert.equal(applyCapture(deck,again,ids(again)).length,3);
});

test('matching uses parsed fields, keeping an intentional repeat of completed work',()=>{
  const deck=newDeck();
  const a=saveTask(deck,{title:'Refund',direction:'Work',estimatedMinutes:20},now);
  const check=() => previewCapture(deck,'Refund 20m\nRefund 20m #Home\nRefund 20m !1\nRefund 20m #Home\nRefund 10m',
    {now,direction:'Work'}).rows.map(row=>row.duplicate);
  assert.deepEqual(check(),[true,false,false,true,false]);
  toggleTask(deck,a.id,later);
  assert.deepEqual(check(),[false,false,false,true,false]);
  const entry='Tomorrow at 3pm Review';
  const fields=previewCapture(deck,entry,{now}).rows[0].task;
  const changes=[{notes:'Different'},{subtasks:['Step']},{recurrence:'weekly'},{deadlineDay:'2027-01-18'},
    {reminderEnabled:true,reminderAt:now},{scheduleLocked:true}];
  for (const change of changes) {
    const existing=newDeck();
    saveTask(existing,{...fields,...change},now);
    const next=previewCapture(existing,entry,{now}).rows[0];
    assert.ok(next.sameTitle && !next.duplicate);
  }
});

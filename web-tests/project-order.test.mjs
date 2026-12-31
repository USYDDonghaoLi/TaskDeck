import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,saveProject,smartPreview,applySmartPlan,undoSmartPlan,repeatMoveReview,movePlan} from '../web/model.mjs';

const day='2027-03-05', at=(h,m=0)=>new Date(2027,2,5,h,m), now=at(8);
const iso=(...args)=>at(...args).toISOString().replace('.000Z','Z');
function project() {
  const d=newDeck();
  const a=saveTask(d,{title:'Draft',estimatedMinutes:30,dueAt:at(9)},now);
  const b=saveTask(d,{title:'Proof',estimatedMinutes:15,priority:'urgent',dueAt:at(9,30)},now);
  saveProject(d,{name:'Launch',deadlineAt:at(10,30),members:{[a.id]:[],[b.id]:[a.id]}},d.tasks);
  return d;
}
test('rescheduling around a meeting preserves project order even for urgent successors',()=>{
  for(const protectDeadlines of [true,false]) {
    const d=project(), options={protectDeadlines,busy:[{startAt:iso(9),endAt:iso(9,45)}]};
    const rows=smartPreview(d,d.tasks.map(t=>t.id),day,540,720,now,options);
    applySmartPlan(d,{day,startMinute:540,endMinute:720,rows,options},now);
    assert.deepEqual(d.tasks.map(t=>t.dueAt),[iso(9,45),iso(10,15)]);
  }
});
test('manual order conflicts require approval and smart moves respect unselected neighbours',()=>{
  const d=project(), [a,b]=d.tasks;
  assert.equal(smartPreview(d,[b.id],day,540,720,now)[0].start,iso(9,30));
  assert.equal(smartPreview(d,[a.id],day,600,720,now)[0].start,null);
  assert.ok(repeatMoveReview(d,b,at(8,30),[],now).approval);
  assert.throws(()=>movePlan(d,b,at(8,30),[],[],now),/conflicts/);
  a.dueAt=null;
  assert.equal(smartPreview(d,[b.id],day,540,720,now)[0].start,null);
  a.completedAt=iso(7);
  assert.equal(smartPreview(d,[b.id],day,540,720,now)[0].start,iso(9));
  a.deletedAt=iso(8);
  assert.equal(smartPreview(d,[b.id],day,540,720,now)[0].start,null);
});
test('a precise delivery outranks an urgent task when time is tight',()=>{
  const d=newDeck();
  const a=saveTask(d,{title:'Draft',estimatedMinutes:45},now);
  const b=saveTask(d,{title:'Other',priority:'urgent',estimatedMinutes:60},now);
  saveProject(d,{name:'Launch',deadlineAt:at(10),members:{[a.id]:[]}},d.tasks);
  for(const protectDeadlines of [false,true]) {
    const result=smartPreview(d,[a.id,b.id],day,540,720,now,{protectDeadlines});
    assert.equal(result.find(r=>r.task.id===a.id).start,iso(9));
  }
  const task=d.tasks.find(t=>t.id===a.id);
  assert.equal(repeatMoveReview(d,task,at(9,15),[],now).approval,null);
  const late=repeatMoveReview(d,task,at(9,16),[],now);
  assert.equal(late.details.find(t=>t.source==='delivery').minutes,1);
  assert.ok(late.approval);
  assert.ok(!late.alternative);
});

test('stale previews and undo cannot reverse a project chain',()=>{
  const d=project(),[a,b]=d.tasks;
  const old=smartPreview(d,[b.id],day,600,720,at(9,20));
  assert.throws(()=>applySmartPlan(d,{day,startMinute:600,endMinute:720,rows:old},at(9,35)),/changed/);
  a.dueAt=iso(12); b.dueAt=iso(13);
  const rows=smartPreview(d,[a.id],day,540,720,now);
  const undo=applySmartPlan(d,{day,startMinute:540,endMinute:720,rows},now);
  b.dueAt=iso(10);
  assert.throws(()=>undoSmartPlan(d,undo,now),/changed/);
  assert.equal(a.dueAt,iso(9));
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,saveProject,smartPreview,applySmartPlan,repeatMoveReview,movePlan} from '../web/model.mjs';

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

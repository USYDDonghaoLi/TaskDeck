import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,saveProject,previewWeekPlan,confirmWeekPlan,compareWeekPlan,
  encodeWorkspace,decodeWorkspace,removeSampleHistory} from '../web/model.mjs';

const at = (hour,minute=0) => new Date(2027,2,1,hour,minute);
const stamp = (...parts) => at(...parts).toISOString().replace('.000Z','Z');

function fixture(scheduled=true) {
  const deck = newDeck(), workspace = {deck,samples:[]};
  const task = saveTask(deck,{title:'Draft',estimatedMinutes:60,dueAt:scheduled?at(9):null},at(5));
  const id = saveProject(deck,{name:'Private project',deadlineAt:at(10),members:{[task.id]:[]}},deck.tasks);
  const draft = previewWeekPlan(deck,at(8));
  const report = () => compareWeekPlan(workspace,draft.week,at(8)).projects;
  const log = (from,to,durationSeconds) => deck.focusSessions.push({
    taskID:task.id,startedAt:stamp(from),endedAt:stamp(to),durationSeconds
  });
  return {workspace,deck,task:deck.tasks.find(t=>t.id===task.id),id,draft,report,log};
}

test('project promises are local IDs and deadlines, not titles or mutable deadlines',()=>{
  const {workspace,task,draft,report,log} = fixture();
  assert.equal(report()[0].committed,null);
  task.project.deadlineAt = stamp(13);
  assert.equal(confirmWeekPlan(workspace,draft,at(8)),false);
  task.project.deadlineAt = stamp(10);
  assert.equal(confirmWeekPlan(workspace,draft,at(8)),true);
  assert.doesNotMatch(JSON.stringify(workspace.commitments),/Draft|Private/);
  assert.deepEqual(decodeWorkspace(encodeWorkspace(workspace)).commitments,[draft]);
  assert.equal(report()[0].actual,null);
  task.dueAt = stamp(11);
  task.project.deadlineAt = stamp(13);
  log(7,7,0);
  const row = report()[0];
  assert.deepEqual([row.committed,row.latest,row.actual,row.unbooked],[60,60,0,0]);
  assert.deepEqual([row.promised,row.deadline,row.finish,row.late],[stamp(10),stamp(13),stamp(12),true]);
  assert.equal(row.attention,true);
  assert.deepEqual([row.promiseSeconds,row.deadlineSeconds,row.currentLate],[7200,-3600,false]);
  delete workspace.commitments[0].projects;
  assert.equal(report()[0].promised,null);
  assert.equal(report()[0].committed,null);
  assert.equal(report()[0].late,false);
});

test('weekly clipping and lifetime focus use different windows, elapsed blocks give no future capacity',()=>{
  const {workspace,task,draft,report,log} = fixture();
  assert.ok(confirmWeekPlan(workspace,draft,at(8)));
  task.dueAt = stamp(4);
  log(-1,1,1800);
  const past = report()[0];
  assert.deepEqual([past.actual,past.latest,past.unbooked,past.finish],[900,60,30,null]);
  task.dueAt = null;
  assert.deepEqual([report()[0].latest,report()[0].unbooked],[0,30]);
  log(6,7,1800);
  assert.equal(report()[0].needsEstimate,true);
  assert.equal(report()[0].finish,null);
  task.completedAt = stamp(7);
  assert.equal(report()[0].completed,true);
  assert.equal(report()[0].finish,stamp(7));
});

test('unplanned commitments survive reassignment and focus is never counted twice',()=>{
  const {workspace,task,id,draft,report,log} = fixture(false);
  assert.ok(confirmWeekPlan(workspace,draft,at(8)));
  assert.deepEqual([report()[0].committed,report()[0].unbooked],[0,60]);
  log(6,7,1800);
  task.project.id = crypto.randomUUID();
  const rows = report();
  assert.equal(rows.length,2);
  const former = rows.find(p=>p.id===id), current = rows.find(p=>p.id!==id);
  assert.deepEqual([former.actual,former.name,former.unbooked],[1800,null,null]);
  assert.deepEqual([current.actual,current.committed,current.unbooked],[null,null,30]);
  workspace.samples = [task.id];
  removeSampleHistory(workspace);
  assert.equal(workspace.commitments,undefined);
});

test('an overlapping booking or missing prerequisite suppresses the live forecast',()=>{
  const {deck,task,report} = fixture();
  const other = saveTask(deck,{title:'Another',estimatedMinutes:30,dueAt:at(9,30)},at(5));
  assert.equal(report()[0].finish,null);
  assert.equal(report()[0].reviewBookings,true);
  other.dueAt = null;
  assert.equal(report()[0].finish,stamp(10));
  task.project.requires = [crypto.randomUUID()];
  assert.equal(report()[0].finish,null);
  assert.equal(report()[0].reviewBookings,true);
});

test('moving a deadline keeps the original promise and measures both deltas independently',()=>{
  const {workspace,deck,task,report,log} = fixture();
  task.project.deadlineAt = stamp(13);
  task.dueAt = stamp(11);
  log(7,7,0);
  assert.ok(confirmWeekPlan(workspace,previewWeekPlan(deck,at(8)),at(8)));
  task.project.deadlineAt = stamp(10);
  const risk = report()[0];
  assert.deepEqual([risk.promiseSeconds,risk.deadlineSeconds,risk.late,risk.currentLate,risk.attention],
    [-3600,7200,false,true,true]);
  task.project.deadlineAt = stamp(12);
  assert.equal(report()[0].deadlineSeconds,0);
  assert.equal(report()[0].currentLate,false);
  task.dueAt = null;
  assert.deepEqual([report()[0].promiseSeconds,report()[0].deadlineSeconds],[null,null]);
  task.completedAt = stamp(11);
  assert.deepEqual([report()[0].promiseSeconds,report()[0].deadlineSeconds],[-7200,-3600]);
  task.deletedAt = stamp(12);
  const former = report()[0];
  assert.deepEqual([former.promised,former.deadline,former.deadlineSeconds,former.promiseSeconds],[stamp(13),null,null,null]);
});

test('active delays rank ahead of completed and untracked projects without a weekly baseline',()=>{
  const {deck,task,report,id} = fixture();
  task.dueAt = stamp(11);
  const other = saveTask(deck,{title:'Other',estimatedMinutes:60,dueAt:at(9)},at(5));
  const second = saveProject(deck,{name:'Other',deadlineAt:at(9),members:{[other.id]:[]}},deck.tasks);
  assert.deepEqual(report().map(p=>[p.id,p.promiseSeconds,p.deadlineSeconds]),[[id,null,7200],[second,null,3600]]);
  deck.tasks.find(t=>t.id===task.id).completedAt = stamp(12);
  assert.deepEqual(report().map(p=>p.id),[second,id]);
});

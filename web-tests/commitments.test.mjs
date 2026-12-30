import test from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, trashTask, toggleTask, skipOccurrence, focusStart, focusStop, encodeWorkspace, decodeWorkspace, serializeDeck,
  previewWorkspaceImport, previewWorkspaceRestore, replaceWorkspace, previewFileMerge,
  resolveFileMerge, previewWeekPlan, confirmWeekPlan, compareWeekPlan, removeSampleHistory
} from '../web/model.mjs';

const local = (day,hour=8) => new Date(2026,2,day,hour);
const monday = '2026-03-02';
function example() {
  const deck = newDeck();
  const first = saveTask(deck,{title:'Private title',direction:'Private direction',notes:'Private notes',
    estimatedMinutes:120,dueAt:local(2,10)},local(1));
  const split = saveTask(deck,{title:'Split',estimatedMinutes:45,dueAt:local(8,10),
    plannedBlocks:[{startAt:local(8,10),minutes:30},{startAt:local(9,10),minutes:15}]},local(1));
  return {workspace:{deck,samples:[]},first,split};
}
function save(workspace,day) {
  const now = local(day);
  const proposed = previewWeekPlan(workspace.deck,now);
  assert.equal(confirmWeekPlan(workspace,proposed,now),true);
  return proposed;
}

test('an explicit weekly plan protects the original split minutes across daylight saving, moves and reloads',()=>{
  const zone = process.env.TZ;
  try {
    process.env.TZ = 'America/Los_Angeles';
    const {workspace,first,split} = example();
    const {deck} = workspace;
    assert.equal(compareWeekPlan(workspace,monday).saved,undefined);
    const draft = previewWeekPlan(deck,local(2));
    assert.equal(draft.end-draft.start,167*3600000);
    assert.equal(confirmWeekPlan(workspace,draft,local(9)),false);
    first.dueAt = local(9).toISOString();
    assert.equal(confirmWeekPlan(workspace,draft,local(2)),false);
    assert.equal(workspace.commitments,undefined);
    first.dueAt = local(2,10).toISOString();
    const snapshot = save(workspace,2);
    assert.equal(confirmWeekPlan(workspace,snapshot,local(2)),false);
    assert.doesNotMatch(JSON.stringify(workspace.commitments),/Private|Split/);
    first.dueAt = local(9).toISOString();
    const changed = compareWeekPlan(decodeWorkspace(encodeWorkspace(workspace)),monday);
    assert.deepEqual(changed.saved,snapshot);
    assert.equal(changed.committed,150);
    assert.equal(changed.latest,30);
    assert.equal(changed.actual,null);
    assert.deepEqual(changed.changes.map(c=>[c.id,c.current,c.weeks]),[[first.id,0,1]]);
    save(workspace,9);
    const fragment = (a,b,seconds) => ({taskID:split.id,startedAt:a.toISOString(),endedAt:b.toISOString(),durationSeconds:seconds});
    deck.focusSessions = [fragment(local(2),local(2),0)];
    assert.equal(compareWeekPlan(workspace,monday).actual,0);
    const timing = compareWeekPlan(workspace,monday).breakdown.rows;
    assert.equal(timing.find(row=>row.id===split.id).seconds,0);
    assert.equal(timing.find(row=>row.id===first.id).seconds,null);
    assert.equal(compareWeekPlan(workspace,'2026-03-09').actual,null);
    deck.focusSessions.push(fragment(local(8,23),local(9,1),7200));
    const next = compareWeekPlan(workspace,'2026-03-09');
    assert.equal(next.actual,3600);
    assert.equal(next.breakdown.committedSeconds,3600);
    assert.equal(next.breakdown.incidentalSeconds,0);
    assert.equal(next.committed,135);
    assert.deepEqual(next.changes.map(c=>c.weeks),[2,2]);
    assert.equal(compareWeekPlan(workspace,monday).changes[0].weeks,1);
    process.env.TZ = 'Asia/Shanghai';
    assert.equal(compareWeekPlan(workspace,monday).actual,3600);
  } finally {
    if (zone === undefined) delete process.env.TZ;
    else process.env.TZ = zone;
  }
});

test('equal weekly totals reveal untracked commitments and unscheduled focus, independent of status',()=>{
  const deck = newDeck(), workspace = {deck};
  const planned = saveTask(deck,{title:'Same',estimatedMinutes:60,dueAt:local(2)},local(1));
  const incoming = saveTask(deck,{title:'Same',estimatedMinutes:60},local(3));
  deck.focusSessions = [8,9].map(hour=>({
    taskID:incoming.id,taskTitle:'Hidden',startedAt:local(3,hour).toISOString(),
    endedAt:local(3,hour+1).toISOString(),durationSeconds:1800
  }));
  const before = compareWeekPlan(workspace,monday);
  assert.equal(before.actual,3600);
  assert.equal(before.breakdown,undefined);
  save(workspace,2);
  planned.title = 'Renamed';
  planned.completedAt = local(4).toISOString();
  const report = compareWeekPlan(workspace,monday);
  assert.deepEqual([report.committed,report.latest,report.actual,report.added,report.changes.length],[60,60,3600,0,0]);
  assert.deepEqual(report.breakdown,{
    committedSeconds:0,incidentalSeconds:3600,
    rows:[{id:planned.id,task:planned,committedMinutes:60,seconds:null},
          {id:incoming.id,task:incoming,committedMinutes:null,seconds:3600}]
  });
  trashTask(deck,incoming.id,local(5));
  const hidden = compareWeekPlan(workspace,monday).breakdown;
  assert.equal(hidden.incidentalSeconds,3600);
  assert.equal(hidden.rows.at(-1).task,undefined);
  assert.doesNotMatch(JSON.stringify(hidden),/Hidden|Same/);
});

test('moving a commitment outside the week and adding a new plan does not reclassify recorded focus',()=>{
  const {workspace,first} = example();
  const {deck} = workspace;
  save(workspace,2);
  first.dueAt = local(9).toISOString();
  const added = saveTask(deck,{title:'Later',dueAt:local(4),estimatedMinutes:30},local(3));
  deck.focusSessions = [first,added].map((task,index)=>({
    taskID:task.id,startedAt:local(4,8).toISOString(),endedAt:local(4,9).toISOString(),
    durationSeconds:index ? 61 : 1800
  }));
  trashTask(deck,first.id,local(5));
  const report = compareWeekPlan(workspace,monday);
  assert.equal(report.added,1);
  const {committedSeconds,incidentalSeconds,rows} = report.breakdown;
  assert.equal(committedSeconds,1800);
  assert.equal(incidentalSeconds,61);
  assert.equal(committedSeconds+incidentalSeconds,report.actual);
  assert.equal(rows.find(row=>row.id===first.id).task,undefined);
  assert.equal(rows.find(row=>row.id===added.id).committedMinutes,null);
});

test('deleted titles stay hidden, new tasks are counted and only four weekly plans are retained',()=>{
  const {workspace,first} = example();
  save(workspace,2);
  trashTask(workspace.deck,first.id,local(3));
  saveTask(workspace.deck,{title:'New',dueAt:local(4),estimatedMinutes:60},local(3));
  const changed = compareWeekPlan(workspace,monday);
  assert.equal(changed.added,1);
  assert.equal(changed.changes[0].task,undefined);
  assert.equal(changed.latest,90);
  for (const day of [9,16,23,30]) save(workspace,day);
  assert.equal(workspace.commitments.length,4);
  assert.equal(compareWeekPlan(workspace,monday).saved,undefined);
  assert.equal(compareWeekPlan(workspace,'2026-03-30').committed,0);
});

test('weekly plans survive local merge and recovery but never cross workspace replacement or JSON transfer',()=>{
  const {workspace} = example();
  save(workspace,2);
  const before = structuredClone(workspace.commitments);
  assert.equal(JSON.parse(serializeDeck(workspace.deck)).commitments,undefined);
  const remote = example().workspace;
  save(remote,9);
  const source = JSON.stringify({...JSON.parse(serializeDeck(remote.deck)),commitments:remote.commitments});
  const merge = resolveFileMerge(workspace,previewFileMerge(workspace,source),new Map());
  assert.equal(merge.changed,true);
  assert.deepEqual(merge.replacement.commitments,before);
  assert.equal(JSON.parse(merge.output).commitments,undefined);
  const incoming = previewWorkspaceImport(workspace,source).replacement;
  Object.assign(workspace,replaceWorkspace(workspace,incoming));
  assert.equal(workspace.commitments,undefined);
  const reloaded = decodeWorkspace(encodeWorkspace(workspace));
  assert.deepEqual(replaceWorkspace(reloaded,previewWorkspaceRestore(reloaded)).commitments,before);
});

test('clearing samples releases demo-only plans and preserves personal, converted and deliberately empty weeks',()=>{
  function clear(workspace) {
    workspace.deck.tasks = workspace.deck.tasks.filter(t=>!workspace.samples.includes(t.id));
    removeSampleHistory(workspace);
    workspace.samples = [];
    return decodeWorkspace(encodeWorkspace(workspace));
  }
  const {workspace,first,split} = example();
  workspace.samples = [first.id,split.id];
  save(workspace,2);
  const clean = clear(workspace);
  assert.equal(clean.commitments,undefined);
  saveTask(clean.deck,{title:'Personal',dueAt:local(3),estimatedMinutes:25},local(2));
  save(clean,3);
  assert.equal(compareWeekPlan(clean,monday).committed,25);

  const mixed = example();
  mixed.workspace.samples = [mixed.first.id,mixed.split.id];
  save(mixed.workspace,2);
  save(mixed.workspace,9);
  save(mixed.workspace,16);
  // Keep the first task as personal before removing other samples.
  mixed.workspace.samples = [mixed.split.id];
  mixed.workspace.interrupted = [mixed.first,mixed.split].map(task => ({
    taskID:task.id, startAt:task.dueAt, minutes:task.estimatedMinutes, remaining:60
  }));
  const restored = clear(mixed.workspace);
  assert.deepEqual(restored.interrupted.map(row=>row.taskID),[mixed.first.id]);
  assert.equal(compareWeekPlan(restored,monday).committed,120);
  assert.equal(compareWeekPlan(restored,monday).changes.length,0);
  assert.equal(compareWeekPlan(restored,'2026-03-09').saved,undefined);
  assert.equal(compareWeekPlan(restored,'2026-03-16').committed,0);
  assert.ok(!JSON.stringify(restored.commitments).includes(mixed.split.id));
});

test('routine forecasts follow generated IDs and original days, never titles, even across DST and travel',()=>{
  const zone = process.env.TZ;
  try {
    process.env.TZ = 'America/Los_Angeles';
    const deck = newDeck(), workspace = {deck,samples:[]};
    const first = saveTask(deck,{title:'Private',dueAt:local(2,9),estimatedMinutes:30,recurrence:'daily'},local(1));
    saveTask(deck,{title:'Tentative',dueAt:local(2,9),estimatedMinutes:10,
      recurrence:'daily',recurrenceFromCompletion:true},local(1));
    const plan = save(workspace,2);
    assert.equal(plan.routines.length,6);
    assert.equal(plan.routines.at(-1).end-plan.routines.at(-1).start,23*3600000);
    assert.doesNotMatch(JSON.stringify(plan), /Private|Tentative/);
    assert.equal(JSON.parse(serializeDeck(deck)).commitments,undefined);
    toggleTask(deck,first.id,local(2,10));
    const next = deck.tasks.find(t=>t.id===first.generatedNextTaskID);
    const other = saveTask(deck,{title:'Private',dueAt:local(3,9),estimatedMinutes:30},local(2));
    function track(task,day) {
      focusStart(deck,task.id,local(day,9));
      focusStop(deck,new Date(+local(day,9)+1800000));
    }
    track(next,3);
    next.recurrenceOriginAt = next.dueAt;
    next.dueAt = local(9,9).toISOString();
    next.title = 'Edited';
    track(other,4);
    const restored = decodeWorkspace(encodeWorkspace(workspace));
    process.env.TZ = 'Asia/Shanghai';
    const report = compareWeekPlan(restored,monday);
    assert.equal(report.committed,220);
    assert.equal(report.routineMinutes,180);
    assert.equal(report.added,1);
    assert.equal(report.actual,3600);
    assert.equal(report.breakdown.routineSeconds,1800);
    assert.equal(report.breakdown.incidentalSeconds,1800);
    assert.equal(report.breakdown.rows.find(row=>row.id===next.id).routine,true);
    delete restored.commitments[0].routines;
    assert.equal(compareWeekPlan(restored,monday).breakdown.incidentalSeconds,3600);
  } finally {
    if (zone === undefined) delete process.env.TZ; else process.env.TZ = zone;
  }
});

test('skip does not duplicate an ID and a new repeat invalidates a saved forecast preview',()=>{
  const deck = newDeck(), workspace = {deck,samples:[]};
  const first = saveTask(deck,{title:'Brief',dueAt:local(2,9),estimatedMinutes:30},local(1));
  const old = previewWeekPlan(deck,local(2));
  first.recurrence = 'daily';
  assert.equal(confirmWeekPlan(workspace,old,local(2)),false);
  const manual = previewWeekPlan(deck,local(2),false);
  const optOut = {deck,samples:[]};
  assert.equal(confirmWeekPlan(optOut,manual,local(2)),true);
  save(workspace,2);
  skipOccurrence(deck,first.id,local(2));
  toggleTask(deck,first.id,local(3,10));
  const next = deck.tasks.find(t=>t.id===first.generatedNextTaskID);
  skipOccurrence(deck,next.id,local(4));
  focusStart(deck,next.id,local(5));
  focusStop(deck,local(5,9));
  const report = compareWeekPlan(workspace,monday);
  assert.equal(report.breakdown.rows.length,2);
  assert.equal(report.breakdown.routineSeconds,3600);
  assert.equal(report.added,0);
  assert.equal(compareWeekPlan(optOut,monday).breakdown.incidentalSeconds,3600);
  workspace.samples = [first.id];
  removeSampleHistory(workspace);
  assert.equal(workspace.commitments,undefined);
});

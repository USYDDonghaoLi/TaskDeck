import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  newDeck, saveTask, startBlockFocus, focusStart, focusPause, focusStop, elapsed, matchingSlotGoal,
  focusTimerTarget, serializeDeck, decodeWorkspace, encodeWorkspace, blockExtension, rememberBlock,
  interruptedSeconds, previewWorkspaceImport, replaceWorkspace, transferableBlock, reviewBlockExtension, runningGoalEnd, smartPreview,
  affectedBookings, applySmartPlan, undoSmartPlan, pauseForHandoff,
  previewFileMerge, resolveFileMerge, mergeHistoryWarnings
} from '../web/model.mjs';

const at = sec => new Date(Date.UTC(2027,2,1,1) + sec * 1000);
const stamp = sec => at(sec).toISOString().replace('.000Z','Z');
const reload = workspace => decodeWorkspace(encodeWorkspace(workspace));
function setup() {
  const deck = newDeck();
  saveTask(deck,{title:'Draft', estimatedMinutes:120, dueAt:at(0), scheduleLocked:true,
    plannedBlocks:[{startAt:at(0),minutes:30},{startAt:at(86400),minutes:90}]},at(-10));
  saveTask(deck,{title:'Interrupt', estimatedMinutes:10},at(-10));
  return {deck,samples:[]};
}

test('block launch counts down only one part across pause, reload, and resume', () => {
  let ws = setup();
  const task = structuredClone(ws.deck.tasks[0]);
  startBlockFocus(ws,task,0,at(0));
  for (const mode of ['stopwatch','countdown','task']) {
    assert.deepEqual(focusTimerTarget(ws.deck,ws.slotGoal,mode,25,120),{limit:1800,countdown:true});
  }
  assert.equal(ws.slotGoal.block.number,1);
  focusPause(ws.deck,at(120));
  ws = reload(ws);
  assert.equal(matchingSlotGoal(ws.deck,ws.slotGoal).block.count,2);
  focusStart(ws.deck,task.id,at(180));
  const goal = matchingSlotGoal(ws.deck,ws.slotGoal);
  assert.equal(goal.seconds,1800);
  assert.equal(elapsed(ws.deck,at(360)),300);
  const file = serializeDeck(ws.deck,ws.slotGoal);
  assert.doesNotMatch(file,/"block"|"interrupted"/);
  assert.equal(previewWorkspaceImport({deck:newDeck(),samples:[]},file).replacement.slotGoal.seconds,1800);
  focusStop(ws.deck,at(360));
  assert.equal(matchingSlotGoal(ws.deck,ws.slotGoal),undefined);
  assert.deepEqual(ws.deck.focusSessions.map(r=>r.durationSeconds),[120,180]);
  assert.deepEqual(ws.deck.tasks[0],task);
  startBlockFocus(ws,task,1,at(86400));
  assert.equal(ws.slotGoal.seconds,5400);
  assert.equal(ws.slotGoal.block.number,2);
});

test('only a requested handoff restores a matching block with its exact extended goal', () => {
  const ws = setup(), task = ws.deck.tasks[0];
  startBlockFocus(ws,task,1,at(86400));
  focusPause(ws.deck,at(87000));
  ws.slotGoal.seconds = blockExtension(ws,[],at(88000)).seconds;
  ws.interrupted = [{taskID:task.id,startAt:stamp(0),minutes:30,remaining:12}];
  const empty = {deck:newDeck(),samples:[]};
  const ordinary = serializeDeck(ws.deck,ws.slotGoal);
  assert.equal(JSON.parse(ordinary).schemaVersion,5);
  assert.equal(JSON.parse(ordinary).focusBlock,undefined);
  assert.equal(previewWorkspaceImport(empty,ordinary).replacement.slotGoal.block,undefined);
  const file = serializeDeck(ws.deck,ws.slotGoal,{includeCurrentBlock:true});
  assert.doesNotMatch(file,/"interrupted"|"commitments"|"slotGoal"|"calendar"/);
  const archive = JSON.parse(file);
  assert.equal(archive.schemaVersion,8);
  assert.deepEqual(archive.focusBlock,{taskID:task.id,initiatedAt:stamp(86400),number:2,count:2,
    startAt:stamp(86400),endAt:stamp(91800),minutes:90,goalSeconds:5700});
  const replacement = previewWorkspaceImport(empty,file).replacement;
  const copy = reload(replaceWorkspace(empty,replacement));
  assert.equal(copy.deck.activeFocus.runningSince,null);
  assert.deepEqual(copy.slotGoal,ws.slotGoal);
  assert.equal(elapsed(copy.deck),600);
  assert.equal(blockExtension(copy,[]).seconds,6000);
  assert.deepEqual(copy.interrupted,[]);
  assert.equal(JSON.parse(serializeDeck(copy.deck,copy.slotGoal)).focusBlock,undefined);
});

test('stale, malformed and unversioned references fall back to the same timer without block actions', () => {
  const ws = setup(), task = ws.deck.tasks[0];
  startBlockFocus(ws,task,1,at(86400));
  const source = JSON.parse(serializeDeck(ws.deck,ws.slotGoal,{includeCurrentBlock:true}));
  source.exportedAt = stamp(87000);
  const empty = {deck:newDeck(),samples:[]};
  function restore(input) {
    const {replacement} = previewWorkspaceImport(empty,JSON.stringify(input));
    const copy = replaceWorkspace(empty,replacement,'pause',at(99000));
    assert.equal(copy.deck.activeFocus.runningSince,null);
    assert.equal(copy.slotGoal.seconds,5400);
    assert.equal(elapsed(copy.deck),600);
    assert.equal(copy.deck.focusSessions.length,1);
    return copy;
  }
  assert.equal(restore(source).slotGoal.block.number,2);
  const invalid = [null,'stale',{},...[{number:0},{number:1},{count:3},{minutes:89},{minutes:'90'},
    {taskID:ws.deck.tasks[1].id},{goalSeconds:3600},{initiatedAt:stamp(0)},{startAt:stamp(0)},
    {endAt:stamp(91600)}].map(change=>({...source.focusBlock,...change}))];
  for (const focusBlock of invalid) {
    const copy = restore({...source,focusBlock});
    assert.equal(copy.slotGoal.block,undefined);
    assert.equal(blockExtension(copy,[]),undefined);
  }
  assert.equal(restore({...source,schemaVersion:5}).slotGoal.block,undefined);
  source.tasks[0].plannedBlocks[1].startAt = stamp(90000);
  assert.equal(restore(source).slotGoal.block,undefined);
  task.plannedBlocks[1].startAt = stamp(90000);
  assert.equal(transferableBlock(ws.deck,ws.slotGoal),undefined);
  assert.equal(JSON.parse(serializeDeck(ws.deck,ws.slotGoal,{includeCurrentBlock:true})).schemaVersion,5);
});

test('interrupted blocks remember the unspent goal separately from subsequent timers', () => {
  let ws = setup();
  const [task,next] = ws.deck.tasks;
  startBlockFocus(ws,task,0,at(0));
  ws.slotGoal.seconds = blockExtension(ws,[],at(120)).seconds;
  rememberBlock(ws,at(300));
  focusStop(ws.deck,at(300));
  focusStart(ws.deck,next.id,at(300));
  assert.equal(matchingSlotGoal(ws.deck,ws.slotGoal),undefined);
  focusStop(ws.deck,at(460));
  ws = reload(ws);
  assert.equal(interruptedSeconds(ws,task.id,task.plannedBlocks[0]),1800);
  assert.equal(interruptedSeconds(ws,task.id,task.plannedBlocks[1]),undefined);
  const incoming = previewWorkspaceImport(ws,serializeDeck(ws.deck)).replacement;
  assert.equal(interruptedSeconds(incoming,task.id,task.plannedBlocks[0]),undefined);
  startBlockFocus(ws,ws.deck.tasks[0],0,at(500));
  assert.equal(ws.slotGoal.seconds,1800);
  assert.equal(interruptedSeconds(ws,task.id,task.plannedBlocks[0]),undefined);
});

test('block extensions check only occupied seconds, respect pauses, and preserve estimates', () => {
  const ws=setup();
  const task=structuredClone(ws.deck.tasks[0]);
  startBlockFocus(ws,task,0,at(0));
  const upcoming = [{startAt:stamp(2100),endAt:stamp(2400)}];
  assert.deepEqual(blockExtension(ws,upcoming,at(120)),{busy:false,seconds:2100});
  assert.deepEqual(blockExtension(ws,upcoming,at(1900)),{busy:true,seconds:2200});
  focusPause(ws.deck,at(1900));
  assert.deepEqual(blockExtension(ws,upcoming,at(2000)),{busy:true,seconds:2200});
  assert.deepEqual(blockExtension(ws,upcoming,at(2400)),{busy:false,seconds:2200});
  assert.deepEqual(ws.deck.tasks[0],task);
  ws.slotGoal.seconds=3600*60;
  assert.equal(blockExtension(ws,[],at(2500)),undefined);
});

test('invalid indices, changed schedules and paused timers cannot be displaced by block launch', () => {
  const ws=setup(), task=structuredClone(ws.deck.tasks[0]);
  assert.throws(()=>startBlockFocus(ws,task,2,at(0)),/Reopen Planner/);
  assert.throws(()=>startBlockFocus(ws,{...task,title:'Changed'},0,at(0)),/Reopen Planner/);
  assert.equal(ws.deck.activeFocus,null);
  focusStart(ws.deck,ws.deck.tasks[1].id,at(0));
  focusPause(ws.deck,at(100));
  const original=structuredClone(ws);
  assert.throws(()=>startBlockFocus(ws,task,0,at(300)),/Finish the current timer/);
  assert.deepEqual(ws,original);
});

test('extension previews the first local or calendar collision and caps only real extra time', () => {
  const ws = setup();
  const [task] = ws.deck.tasks;
  startBlockFocus(ws,task,0,at(0));
  const next = saveTask(ws.deck,{title:'Next',estimatedMinutes:30,scheduleLocked:true,dueAt:at(1800)},at(-10));
  const review = () => reviewBlockExtension(ws,[],at(1680)).conflict;
  assert.equal(review().title,'Next');
  assert.equal(review().minutes,5);
  assert.equal(review().cap,undefined);
  assert.equal(blockExtension(ws,[],at(1680)).busy,true);
  next.dueAt = stamp(1920);
  assert.equal(review().cap,1920);
  assert.equal(review().minutes,3);
  const sooner = reviewBlockExtension(ws,[{startAt:stamp(1860),endAt:stamp(1920)}],at(1680));
  assert.equal(sooner.conflict.source,'calendar');
  assert.equal(sooner.conflict.cap,1860);
  assert.equal(sooner.conflict.minutes,1);
  next.dueAt = stamp(2100);
  assert.equal(review(),undefined);
  next.completedAt = stamp(1400);
  next.dueAt = stamp(1800);
  assert.equal(review(),undefined);
  task.plannedBlocks[1].startAt = stamp(1800);
  assert.equal(review().id,task.id);
});

test('a live extended block holds its actual end and releases the extra time on pause or stop', () => {
  const date = minute => new Date(2027,2,1,9,minute);
  const deck = newDeck(), ws = {deck,samples:[]};
  const work = saveTask(deck,{title:'Build',estimatedMinutes:60,dueAt:date(0)},date(-1));
  const follow = saveTask(deck,{title:'Follow',estimatedMinutes:30},date(-1));
  const original = structuredClone(work);
  startBlockFocus(ws,work,0,date(0));
  const now = date(58), day = '2027-03-01';
  function propose() {
    const options = {focusUntil:runningGoalEnd(ws),protectDeadlines:true};
    const rows = smartPreview(deck,[follow.id],day,540,720,now,options);
    return {rows,options,day,startMinute:540,endMinute:720};
  }
  const before = propose();
  assert.equal(Date.parse(before.rows[0].start), +date(60));
  ws.slotGoal.seconds = blockExtension(ws,[],now).seconds;
  assert.equal(runningGoalEnd(ws), +date(65));
  assert.throws(()=>applySmartPlan(deck,before,now,[],runningGoalEnd(ws)),/Availability/);
  const after = propose();
  assert.equal(Date.parse(after.rows[0].start), +date(75));
  const undo = applySmartPlan(deck,after,now,[],runningGoalEnd(ws));
  assert.throws(()=>undoSmartPlan(deck,undo,now,[],+date(70)), /timer/);
  undoSmartPlan(deck,undo,now,[],runningGoalEnd(ws));
  follow.dueAt = date(60).toISOString().replace('.000Z','Z');
  assert.deepEqual(affectedBookings(deck,day,now,{focusUntil:runningGoalEnd(ws)}),[follow.id]);
  focusPause(deck,now);
  assert.equal(runningGoalEnd(ws),undefined);
  assert.equal(Date.parse(propose().rows[0].start),+date(60));
  focusStart(deck,work.id,date(59));
  assert.equal(runningGoalEnd(ws), +date(66));
  focusStop(deck,date(60));
  assert.equal(runningGoalEnd(ws),undefined);
  assert.deepEqual(work,original);
});

test('pause and hand off persists one identity when merging the next five minutes back', () => {
  const a = setup(), task = a.deck.tasks[0];
  startBlockFocus(a, task, 0, at(0));
  const expected = structuredClone(a.deck.activeFocus);
  assert.throws(() => pauseForHandoff({...a,samples:[task.id]},expected,at(600)),/timer changed/);
  pauseForHandoff(a, expected, at(600));
  assert.throws(() => pauseForHandoff(a,expected,at(601)),/timer changed/);
  pauseForHandoff(a, a.deck.activeFocus, at(602));
  assert.equal(a.deck.focusSessions.length,1);
  const stored = reload(a), empty = {deck:newDeck(),samples:[]};
  const file = serializeDeck(stored.deck,stored.slotGoal,{includeCurrentBlock:true});
  const b = replaceWorkspace(empty,previewWorkspaceImport(empty,file).replacement);
  assert.equal(b.deck.activeFocus.runningSince,null);
  assert.equal(b.slotGoal.block.number,1);
  assert.equal(a.deck.focusSessions[0].id,b.deck.focusSessions[0].id);
  focusStop(a.deck,at(610));
  focusStart(b.deck,task.id,at(620));
  focusStop(b.deck,at(920));
  const preview = previewFileMerge(a,serializeDeck(b.deck));
  assert.equal(preview.additions.focusSessions.length,1);
  assert.equal(mergeHistoryWarnings(a,preview).size,0);
  const merged = resolveFileMerge(a,preview,new Map());
  assert.deepEqual(merged.replacement.deck.focusSessions.map(row=>row.durationSeconds),[600,300]);
});

test('preview flags identical intervals with new IDs and overlaps, but keeps adjacent work', () => {
  const a = setup(), task = a.deck.tasks[0];
  focusStart(a.deck, task.id, at(0));
  focusStop(a.deck,at(600));
  const b = structuredClone(a.deck), local = a.deck.focusSessions[0];
  const copy = offset => ({...local,id:crypto.randomUUID(),startedAt:stamp(offset),endedAt:stamp(offset+600)});
  const duplicate = copy(0), overlap = copy(590), adjacent = copy(600);
  b.focusSessions = [duplicate,overlap,adjacent];
  const preview = previewFileMerge(a,serializeDeck(b));
  const warnings = mergeHistoryWarnings(a,preview);
  assert.equal(warnings.size,2);
  assert.equal(warnings.get(duplicate.id).duplicate,true);
  assert.equal(warnings.get(overlap.id).duplicate,false);
  assert.equal(warnings.get(overlap.id).local.id,local.id);
  assert.throws(() => resolveFileMerge(a,preview,new Map()), /overlapping/);
  const selected = resolveFileMerge(a,preview,new Map(),false,
    new Set([duplicate,overlap].map(r=>'focusSessions-'+r.id)));
  assert.deepEqual(selected.replacement.deck.focusSessions.map(row=>row.id),[local.id,adjacent.id]);
  b.focusSessions = [{...copy(2400),id:local.id},duplicate];
  const revised = previewFileMerge(a,serializeDeck(b));
  const fromFile = new Map([[revised.conflicts[0].key,'file']]);
  assert.equal(mergeHistoryWarnings(a,revised).size,1);
  assert.equal(mergeHistoryWarnings(a,revised,fromFile).size,0);
  assert.equal(resolveFileMerge(a,revised,fromFile).replacement.deck.focusSessions.length,2);
});

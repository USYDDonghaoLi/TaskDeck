import assert from 'node:assert/strict';
import test from 'node:test';
import {
  previewFileMerge, resolveFileMerge, readSharedFile, updateSharedFile, differingMergeFields, toggleTask, trashTask,
  newDeck, saveTask, focusStart, focusPause, focusStop, serializeDeck, dayKey, weeklyReview, deleteFocusRecord,
  decodeWorkspace, encodeWorkspace, previewWorkspaceImport, previewWorkspaceRestore, replaceWorkspace,
  discardRecovery, workspaceUpdate, withStorageLock, saveWorkspace
} from '../web/model.mjs';

const key = 'synthetic-workspace';
const at = minutes => new Date(Date.UTC(2026, 3, 12, 11, minutes));
function example(title = 'Example') {
  const deck = newDeck();
  deck.budgetMinutes = 300;
  const task = saveTask(deck, {title}, at(0));
  const active = focusStart(deck, task.id, at(1));
  const slotGoal = {taskID: task.id, initiatedAt: active.initiatedAt, seconds: 600};
  focusPause(deck, at(4));
  return {deck, samples: [task.id], slotGoal};
}

function storageFor(workspace) {
  return {
    raw: encodeWorkspace(workspace),
    getItem(name) { assert.equal(name, key); return this.raw; },
    setItem(name, raw) { assert.equal(name, key); this.raw = raw; }
  };
}

test('legacy arrays preserve history, budget and sample history ownership, and require stopping all timers', () => {
  const current = example();
  const source = '  ' + JSON.stringify(example('Incoming').deck.tasks);
  assert.throws(() => previewWorkspaceImport(current, source), /Stop the running or paused timer/);
  focusStart(current.deck, current.samples[0], at(5));
  assert.throws(() => previewWorkspaceImport(current, source), /Stop the running or paused timer/);
  focusStop(current.deck, at(6));
  const before = structuredClone(current);
  const {legacy, replacement} = previewWorkspaceImport(current, source);
  assert.equal(legacy, true);
  assert.deepEqual(current, before);
  assert.deepEqual(replacement.deck.tasks.map(task => task.title), ['Incoming']);
  assert.deepEqual(replacement.deck.focusSessions, current.deck.focusSessions);
  assert.deepEqual(replacement.samples, current.samples);
  assert.equal(replacement.deck.activeFocus, null);
  assert.equal(replacement.deck.budgetMinutes, 300);
  assert.equal(replacement.slotGoal, undefined);
});

test('archive preview is non-destructive, accepts paused timers and rejects orphaned timers', () => {
  const current = example();
  const before = structuredClone(current);
  const incoming = example('Incoming');
  incoming.deck.budgetMinutes = 90;
  const {legacy, replacement} = previewWorkspaceImport(current, serializeDeck(incoming.deck));
  assert.equal(legacy, false);
  assert.equal(replacement.deck.activeFocus.taskID, incoming.samples[0]);
  assert.equal(replacement.deck.budgetMinutes, 90);
  assert.deepEqual(replacement.samples, []);
  assert.notDeepEqual(replacement.deck.focusSessions, before.deck.focusSessions);
  incoming.deck.tasks = [];
  assert.throws(() => previewWorkspaceImport(current, serializeDeck(incoming.deck)), /open task/);
  assert.throws(() => previewWorkspaceImport(current, '{'));
  assert.deepEqual(current, before);
});

test('pre-upgrade storage remains readable and recovery restores samples, timer, local goal and latest intervening edits', () => {
  const original = example();
  const {deck, samples} = original;
  const old = decodeWorkspace(JSON.stringify({deck, samples}));
  assert.deepEqual(old.samples, samples);
  assert.equal(old.deck.activeFocus.accumulatedSeconds, 180);
  assert.equal(old.recovery, undefined);
  const current = decodeWorkspace(encodeWorkspace(original));
  const imported = decodeWorkspace(encodeWorkspace({...current, deck:newDeck(), samples:[], recovery:current}));
  saveTask(imported.deck, {title: 'After import'});
  const restored = decodeWorkspace(encodeWorkspace(replaceWorkspace(imported, previewWorkspaceRestore(imported))));
  assert.deepEqual(restored.deck, current.deck);
  assert.deepEqual(restored.samples, current.samples);
  assert.deepEqual(restored.slotGoal, original.slotGoal);
  assert.equal(restored.deck.activeFocus.runningSince, null);
  assert.equal(restored.recovery.recovery, undefined);
  assert.equal(previewWorkspaceRestore(restored).deck.tasks[0].title, 'After import');
  assert.doesNotMatch(serializeDeck(restored.deck), /After import|recovery|slotGoal|samples/);
  discardRecovery(restored);
  assert.deepEqual(decodeWorkspace(encodeWorkspace(restored)), current);
  assert.throws(() => previewWorkspaceRestore(restored), /No recovery/);
});

test('restore and full import cannot displace a running or paused timer', () => {
  const current = {...example(), recovery: example('Previous')};
  const {replacement} = previewWorkspaceImport(current, serializeDeck(newDeck()));
  for (const running of [false, true]) {
    if (running) focusStart(current.deck,current.samples[0],at(5));
    const before = structuredClone(current);
    for (const next of [replacement, previewWorkspaceRestore(current)]) {
      assert.throws(() => replaceWorkspace(current, next), /Stop the running or paused timer/);
      assert.deepEqual(current, before);
    }
  }
});

test('quota failure retains both the current workspace and its previous recovery point', () => {
  const first = example('First'), second = example('Second');
  focusStop(first.deck,at(5));
  focusStop(second.deck,at(5));
  const current = replaceWorkspace(first, second);
  const storage = storageFor(current);
  const before = storage.raw;
  storage.setItem = () => { throw new Error('Quota'); };
  assert.throws(() => saveWorkspace(storage, key, before, replaceWorkspace(current, example('Third')), true), /Nothing was replaced/);
  assert.equal(storage.raw, before);
  const latest = decodeWorkspace(storage.raw);
  assert.equal(latest.deck.tasks[0].title, 'Second');
  assert.equal(previewWorkspaceRestore(latest).deck.tasks[0].title, 'First');
});

test('a damaged recovery point cannot replace or lock a valid workspace', () => {
  const current = decodeWorkspace(encodeWorkspace({...example(), recovery: {deck: {schemaVersion: 99}}}));
  assert.throws(() => previewWorkspaceRestore(current));
  assert.equal(current.deck.tasks[0].title, 'Example');
});

test('concurrent submissions recheck inside the lock, reject stale drafts, and ignore delayed events', async () => {
  const storage = storageFor(example());
  const initial = storage.raw;
  let queue = Promise.resolve();
  const platform = {navigator: {locks: {request(name, run) {
    assert.equal(name, key);
    queue = queue.then(run);
    return queue;
  }}}};
  const first = example('First edit');
  const draft = example('Keep my draft');
  const submit = data => withStorageLock(key, () => saveWorkspace(storage, key, initial, data), assert.fail, platform);
  const [saved, rejected] = await Promise.all([submit(first), submit(draft)]);
  assert.equal(rejected, null);
  assert.equal(storage.raw, saved);
  assert.equal(draft.deck.tasks[0].title, 'Keep my draft');
  assert.equal(workspaceUpdate(storage, key, initial, true).deferred, true);
  const latest = saveWorkspace(storage, key, saved, example('Third edit'));
  assert.deepEqual(workspaceUpdate(storage, key, initial, false), {latest, deferred: false});
  assert.equal(workspaceUpdate(storage, key, latest, false), null);
  storage.raw = null;
  assert.deepEqual(workspaceUpdate(storage, key, latest, false), {latest: null, deferred: true});
  assert.equal(saveWorkspace(storage, key, latest, draft), null);
});

test('no lock APIs retain the stale check and warn once per attempt', async () => {
  const storage = storageFor(example());
  let warnings = 0;
  const submit = () => withStorageLock(key, () => saveWorkspace(storage, key, 'outdated', example()), () => warnings++, {});
  assert.equal(await submit(), null);
  assert.equal(warnings, 1);
});

test('write failures are never retried outside the lock', async () => {
  const platform = {navigator: {locks: {request: (name, run) => run()}}};
  let attempts = 0;
  await assert.rejects(withStorageLock(key, () => {
    attempts++;
    throw new DOMException('Denied', 'SecurityError');
  }, assert.fail, platform), /Denied/);
  assert.equal(attempts, 1);
});

test('IndexedDB fallback runs the critical section inside a readwrite transaction', async () => {
  let inside = false;
  const database = {
    close() {},
    transaction(name, mode) {
      assert.equal(name, 'locks');
      assert.equal(mode, 'readwrite');
      return {objectStore() {
        return {get() {
          const request = {};
          queueMicrotask(() => { inside = true; request.onsuccess(); inside = false; });
          return request;
        }};
      }};
    }
  };
  const platform = {indexedDB: {open() {
    const request = {result: database};
    queueMicrotask(() => request.onsuccess());
    return request;
  }}};
  assert.equal(await withStorageLock(key, () => inside, assert.fail, platform), true);
});

function personalExample() {
  const current = example('Personal');
  current.samples = [];
  focusStop(current.deck, at(10));
  delete current.slotGoal;
  return current;
}

test('file merge is explicit per conflict, preserves local-only records and keeps a reversible snapshot', () => {
  const local = personalExample();
  const file = structuredClone(local.deck);
  file.budgetMinutes = 720;
  file.tasks[0].deletedAt = '2026-04-12T12:25:00Z';
  file.focusSessions[0].note = 'Remote version';
  saveTask(file, {title:'Incoming'});
  saveTask(local.deck, {title:'Only here'});
  local.samples.push(saveTask(local.deck, {title:'Demo'}).id);
  const source = serializeDeck(file);
  const preview = previewFileMerge(local, source);
  assert.equal(preview.localOnly, 1);
  assert.deepEqual(preview.conflicts.map(row => row.differences), [['deletedAt'], ['note']]);
  assert.throws(() => resolveFileMerge(local, preview, new Map()), /Choose a version/);
  const choices = new Map(preview.conflicts.map(row => [row.key, row.field === 'tasks' ? 'file' : 'local']));
  const merged = resolveFileMerge(local, preview, choices, true);
  assert.equal(merged.updateFile, true);
  assert.equal(merged.replacement.deck.budgetMinutes, 300);
  assert.equal(merged.replacement.deck.tasks[0].deletedAt, file.tasks[0].deletedAt);
  assert.equal(merged.replacement.deck.focusSessions[0].note, local.deck.focusSessions[0].note);
  assert.equal(JSON.parse(merged.output).budgetMinutes, 720);
  assert.doesNotMatch(merged.output, /Demo|Remote version|recovery/);
  const persisted = decodeWorkspace(encodeWorkspace(merged.replacement));
  assert.equal(persisted.sharedOriginal.source, source);
  assert.deepEqual(previewWorkspaceRestore(persisted).deck, local.deck);
  const again = resolveFileMerge(persisted, previewFileMerge(persisted, merged.output), new Map(), true);
  assert.equal(again.changed, false);
  assert.equal(again.updateFile, false);
  assert.deepEqual(again.replacement.recovery, persisted.recovery);
  saveTask(local.deck, {title:'Another edit'});
  assert.throws(() => resolveFileMerge(local, preview, choices), /workspace changed/);
});

test('file merge refuses timers, unstable IDs, demo collisions, duplicate steps and new history overlaps', () => {
  const current = personalExample(), active = example('Active');
  assert.throws(() => previewFileMerge(current, serializeDeck(active.deck)), /timers/);
  assert.throws(() => previewFileMerge(active, serializeDeck(current.deck)), /timers/);
  assert.throws(() => previewFileMerge(current, '[]'), /stable/);
  const file = structuredClone(current.deck);
  current.samples.push(file.tasks[0].id);
  assert.throws(() => previewFileMerge(current, serializeDeck(file)), /sample data/);
  current.samples = [];
  const unstable = JSON.parse(serializeDeck(file));
  delete unstable.tasks[0].id;
  assert.throws(() => previewFileMerge(current, JSON.stringify(unstable)), /stable/);
  file.focusSessions[0].id = crypto.randomUUID();
  const overlap = previewFileMerge(current, serializeDeck(file));
  assert.throws(() => resolveFileMerge(current, overlap, new Map()), /overlapping/);
  file.focusSessions = [];
  const step = {id:crypto.randomUUID(), title:'Child'};
  saveTask(file, {title:'Second', subtasks:[step]});
  saveTask(current.deck, {title:'Local', subtasks:[step]});
  const duplicate = previewFileMerge(current, serializeDeck(file));
  assert.throws(() => resolveFileMerge(current, duplicate, new Map()), /Duplicate/);
});

test('shared file writer aborts if another writer or workspace changes while staging', async () => {
  let file = 'old', staged, aborts = 0, drift = true;
  const handle = {
    getFile: () => new Blob([file]),
    createWritable: ({mode}) => {
      assert.equal(mode, 'exclusive');
      return {
        write: value => { staged = value; if (drift) file = 'outside'; },
        close: () => { file = staged; }, abort: () => { aborts++; }
      };
    }
  };
  await assert.rejects(() => updateSharedFile(handle, 'old', 'new', () => true), /shared file changed/);
  assert.equal(file, 'outside');
  drift = false;
  await assert.rejects(() => updateSharedFile(handle, 'outside', 'new', () => false), /workspace changed/);
  assert.equal(aborts, 2);
  assert.equal(file, 'outside');
  await updateSharedFile(handle, 'outside', 'new', () => true);
  assert.equal(file, 'new');
  await assert.rejects(() => readSharedFile({size:50*1024*1024+1}), /50 MB/);
  await assert.rejects(() => readSharedFile(new Blob([new Uint8Array([255])])), TypeError);
});


test('file-only optional fields are conflicts in either comparison direction', () => {
  const local = {title:'Monthly',dueAt:'2026-02-28T09:00:00Z'};
  const file = {...local,recurrenceAnchorDay:31};
  assert.deepEqual(differingMergeFields(local,file),['recurrenceAnchorDay']);
  assert.deepEqual(differingMergeFields(file,local),['recurrenceAnchorDay']);
  assert.deepEqual(differingMergeFields(file,{...file}),[]);
  assert.deepEqual(differingMergeFields(local,{...local,scheduleLocked:true,plannedBlocks:[{startAt:local.dueAt,minutes:10}]}),
    ['scheduleLocked','plannedBlocks']);
});

test('two independent completions cannot create duplicate repeat chains',()=>{
  const local = personalExample();
  const task = saveTask(local.deck,{title:'Recurring',dueAt:at(30),recurrence:'daily'},at(12));
  const file = structuredClone(local.deck);
  const remote = toggleTask(file,task.id,at(30)).generatedNextTaskID;
  function resolve(choice) {
    const preview = previewFileMerge(local,serializeDeck(file));
    assert.equal(preview.conflicts.length,1);
    return resolveFileMerge(local,preview,new Map([[preview.conflicts[0].key,choice]]),true);
  }
  assert.throws(()=>resolve('local'),/repeating task/);
  assert.equal(resolve('file').replacement.deck.tasks.find(item=>item.id===task.id).generatedNextTaskID,remote);
  const here = toggleTask(local.deck,task.id,at(30)).generatedNextTaskID;
  assert.notEqual(here,remote);
  for (const side of ['local','file']) assert.throws(()=>resolve(side),/repeating task/);
  const next = toggleTask(file,remote,at(31)).generatedNextTaskID;
  assert.throws(()=>resolve('local'),/repeating task/);
  trashTask(file,next,at(32));
  const merged = resolve('local');
  assert.equal(merged.replacement.deck.tasks.filter(item=>item.recurrence==='daily'&&!item.deletedAt&&!item.completedAt).length,1);
  assert.ok(merged.replacement.deck.tasks.find(item=>item.id===next).deletedAt);
  assert.equal(previewFileMerge(merged.replacement,merged.output).conflicts.length,0);
});

test('selective addition keeps deleted focus out of reports until accepted and never trims the source file', () => {
  const deck = newDeck();
  const item = saveTask(deck, {title: 'Local'}, at(0));
  focusStart(deck,item.id,at(1));
  focusStop(deck,at(10));
  const original = structuredClone(deck);
  const incoming = saveTask(original,{title:'Only in file'},at(10));
  const record = deck.focusSessions[0];
  deleteFocusRecord(deck,record);
  saveTask(deck,{title:'Only here'},at(11));
  const local = {deck, samples:[]};
  const source = serializeDeck(original);
  const preview = previewFileMerge(local,source);
  const excluded = new Set(['focusSessions-' + record.id]);
  const subset = resolveFileMerge(local,preview,new Map(),true,excluded);
  assert.equal(subset.changed,true);
  assert.equal(subset.updateFile,false);
  assert.equal(subset.output,source);
  assert.equal(subset.replacement.deck.focusSessions.length,0);
  assert.ok(subset.replacement.deck.tasks.some(task=>task.id===incoming.id));
  const before = previewWorkspaceRestore(subset.replacement);
  assert.deepEqual(before.deck,deck);
  const allSkipped = resolveFileMerge(local,preview,new Map(),true,new Set([...excluded,'tasks-' + incoming.id]));
  assert.equal(allSkipped.changed,false);
  assert.equal(allSkipped.updateFile,false);
  assert.deepEqual(allSkipped.replacement,local);
  const accepted = resolveFileMerge(local,preview,new Map()).replacement;
  const again = resolveFileMerge(accepted,previewFileMerge(accepted,source),new Map());
  assert.deepEqual(again.replacement.deck.focusSessions.map(row=>row.durationSeconds),[540]);
  assert.equal(again.changed,false);
});

test('a selective merge cannot leave the chosen repeat parent without its successor', () => {
  const current = personalExample();
  const parent = saveTask(current.deck,{title:'Daily',dueAt:at(30),recurrence:'daily'},at(12));
  const file = structuredClone(current.deck);
  const successor = toggleTask(file,parent.id,at(30)).generatedNextTaskID;
  const preview = previewFileMerge(current,serializeDeck(file));
  const choice = side => new Map([[preview.conflicts[0].key,side]]);
  const skip = new Set(['tasks-' + successor]);
  assert.throws(()=>resolveFileMerge(current,preview,choice('file'),false,skip),/linked repeating/);
  assert.equal(resolveFileMerge(current,preview,choice('local'),true,skip).changed,false);
});

test('merge checkpoints restore valid local priorities only and do not leak them into shared files', () => {
  const current = personalExample();
  const id = current.deck.tasks[0].id;
  const week = weeklyReview(current.deck).week;
  current.daily = {day:dayKey(),ids:[id]};
  current.weekly = {picks:{[week]:[id]}};
  const file = structuredClone(current.deck);
  saveTask(file,{title:'From file'});
  const preview = previewFileMerge(current,serializeDeck(file));
  const merged = resolveFileMerge(current,preview,new Map());
  assert.doesNotMatch(merged.output,/weekly|daily|recovery/);
  const saved = decodeWorkspace(encodeWorkspace(merged.replacement));
  const restored = previewWorkspaceRestore(saved);
  assert.deepEqual(restored.daily,current.daily);
  assert.deepEqual(restored.weekly,current.weekly);
  saved.recovery.deck.tasks[0].deletedAt = at(30).toISOString();
  const removed = previewWorkspaceRestore(saved);
  assert.equal(removed.daily,undefined);
  assert.equal(removed.weekly,undefined);
  delete saved.recovery.deck.tasks[0].deletedAt;
  saved.recovery.daily.day = '2001-01-01';
  saved.recovery.weekly.picks = {'2001-01-01':[id]};
  const expired = previewWorkspaceRestore(saved);
  assert.equal(expired.daily,undefined);
  assert.equal(expired.weekly,undefined);
});

test('independent edits require explicit sources, with the entire plan selected together', () => {
  const local = {deck:newDeck(),samples:[]};
  const task = saveTask(local.deck,{title:'Draft',notes:'Device notes',estimatedMinutes:25,dueAt:at(0),
    scheduleLocked:true,plannedBlocks:[{startAt:at(0),minutes:10},{startAt:at(60),minutes:15}],
    reminderEnabled:true,reminderAt:at(-5),recurrence:'monthly',recurrenceAnchorDay:31},at(-60));
  const other = structuredClone(local.deck);
  task.estimatedMinutes = 95;
  const incoming = saveTask(other,{id:task.id,title:'Revised',notes:'Other notes',priority:'urgent',
    dueAt:at(10),recurrence:'weekly',scheduleLocked:false,reminderEnabled:false},at(0));
  const source = serializeDeck(other);
  const preview = previewFileMerge(local,source);
  const conflict = preview.conflicts[0];
  assert.deepEqual(conflict.groups.map(group=>group.part),['title','notes','priority','plan']);
  const plan = conflict.groups.find(group=>group.part === 'plan');
  for (const key of ['estimatedMinutes','scheduleLocked','plannedBlocks','reminderEnabled','reminderAt',
    'recurrenceAnchorDay','recurrence','dueAt']) assert.ok(plan.fields.includes(key));
  const select = new Map(conflict.groups.map(({key,part})=>[key,part==='title'||part==='priority'?'file':'local']));
  const result = resolveFileMerge(local,preview,select,true);
  assert.equal(result.fileChanged,true);
  assert.equal(result.updateFile,true);
  assert.equal(result.changed,true);
  assert.deepEqual(result.replacement.deck.tasks[0],{...task,title:'Revised',priority:'urgent'});
  assert.equal(result.replacement.sharedOriginal.source,source);
  assert.deepEqual(previewWorkspaceRestore(result.replacement).deck.tasks,[task]);
  assert.equal(previewFileMerge(result.replacement,result.output).conflicts.length,0);
  select.set(plan.key,'file');
  const reverse = resolveFileMerge(local,preview,select,true);
  assert.deepEqual(reverse.replacement.deck.tasks[0],{...incoming,notes:'Device notes'});
  assert.equal(Object.hasOwn(reverse.replacement.deck.tasks[0],'recurrenceAnchorDay'),false);
  select.delete(plan.key);
  assert.throws(()=>resolveFileMerge(local,preview,select),/Choose a version/);
  select.set(conflict.key,'file');
  assert.throws(()=>resolveFileMerge(local,preview,select),/Choose a version/);
  assert.equal(task.title,'Draft');
  assert.equal(task.estimatedMinutes,95);
});

test('Trash, creation mismatches and focus history can only take one whole source', () => {
  const local = personalExample();
  const file = structuredClone(local.deck);
  file.tasks[0].title = 'Changed';
  file.tasks[0].notes = 'Other text';
  file.focusSessions[0].note = 'Incoming';
  const createdAt = file.tasks[0].createdAt;
  for (const patch of [{createdAt:at(-30).toISOString()},{createdAt,deletedAt:at(30).toISOString()}]) {
    Object.assign(file.tasks[0],patch);
    const preview = previewFileMerge(local,serializeDeck(file));
    assert.deepEqual(preview.conflicts.map(row=>row.groups.map(g=>g.part)),[['record'],['record']]);
    const [task,session] = preview.conflicts;
    const invalid = new Map([[task.key+'/title','file'],[session.key,'local']]);
    assert.throws(()=>resolveFileMerge(local,preview,invalid),/Choose a version/);
    const choices = new Map([[task.key,'file'],[session.key,'local']]);
    const merged = resolveFileMerge(local,preview,choices).replacement;
    assert.deepEqual(merged.deck.tasks,preview.file.tasks);
    assert.deepEqual(merged.deck.focusSessions,local.deck.focusSessions);
  }
});

test('merging unrelated edits cannot silently form a cycle or shared repeat successor', () => {
  const base = {deck:newDeck(),samples:[]};
  const a = saveTask(base.deck,{title:'A',dueAt:at(0),recurrence:'daily'},at(0));
  const b = saveTask(base.deck,{title:'B',dueAt:at(1),recurrence:'daily'},at(0));
  const c = saveTask(base.deck,{title:'C',dueAt:at(2),recurrence:'daily'},at(0));
  const file = structuredClone(base.deck);
  a.generatedNextTaskID = b.id;
  a.completedAt = at(12).toISOString();
  for (const target of [a.id,b.id]) {
    const row = file.tasks[target === a.id ? 1 : 2];
    row.generatedNextTaskID = target;
    row.completedAt = at(15).toISOString();
    row.title += ' revised';
    const preview = previewFileMerge(base,serializeDeck(file));
    const select = new Map(preview.conflicts.flatMap(item=>item.groups.map(({key,part})=>
      [key,item.here.id===a.id || part==='title'?'local':'file'])));
    assert.throws(()=>resolveFileMerge(base,preview,select),/cycle or share/);
    file.tasks[1] = structuredClone(b);
  }
  assert.equal(c.generatedNextTaskID,null);
});

test('the original survives unrelated merges, replacements, restoration and deletion of a recovery point', () => {
  const a = personalExample(), b = newDeck();
  saveTask(b, {title:'From file'});
  const source = serializeDeck(b) + '\n';
  const write = resolveFileMerge(a,previewFileMerge(a,source),new Map(),true,new Set(),{name:'shared.json'});
  const load = x => decodeWorkspace(encodeWorkspace(x));
  const saved = load(write.replacement);
  assert.equal(saved.sharedOriginal.source,source);
  assert.equal(saved.sharedOriginal.name,'shared.json');
  assert.ok(Number.isFinite(Date.parse(saved.sharedOriginal.savedAt)));
  const extra = newDeck();
  saveTask(extra,{title:'Another file'});
  const next = resolveFileMerge(saved,previewFileMerge(saved,serializeDeck(extra)),new Map());
  assert.equal(next.changed,true);
  assert.equal(next.updateFile,false);
  assert.equal(load(next.replacement).sharedOriginal.source,source);
  const replaced = load(replaceWorkspace(next.replacement,previewWorkspaceImport(next.replacement,serializeDeck(extra)).replacement));
  assert.equal(replaced.sharedOriginal.source,source);
  const restored = load(replaceWorkspace(replaced,previewWorkspaceRestore(replaced)));
  discardRecovery(restored);
  assert.equal(load(restored).sharedOriginal.source,source);
  assert.doesNotMatch(serializeDeck(restored.deck),/sharedOriginal|shared\.json/);
  const legacy = JSON.parse(encodeWorkspace(a));
  legacy.recovery = {...legacy,originalFile:source};
  const migrated = load(decodeWorkspace(JSON.stringify(legacy)));
  assert.deepEqual(migrated.sharedOriginal,{source});
  assert.equal(migrated.recovery.originalFile,undefined);
  assert.equal(previewWorkspaceRestore(migrated).deck.tasks.length,1);
});

test('replacing a different original needs approval and quota errors preserve every old copy', () => {
  const local=personalExample(), other=newDeck();
  local.sharedOriginal={source:serializeDeck(newDeck()),name:'older.json'};
  saveTask(other,{title:'Incoming'});
  const source=serializeDeck(other);
  const preview=previewFileMerge(local,source);
  assert.throws(()=>resolveFileMerge(local,preview,new Map(),true),/Confirm replacement/);
  const result=resolveFileMerge(local,preview,new Map(),true,new Set(),{name:'next.json',replaceOriginal:true});
  assert.equal(result.updateFile,true);
  const storage=storageFor(local), raw=storage.raw;
  storage.setItem=()=>{throw new Error('Quota');};
  for (let i=0;i<2;i++) {
    assert.throws(()=>saveWorkspace(storage,key,raw,result.replacement,'merge'),/Nothing was replaced/);
    assert.equal(storage.raw,raw);
    assert.deepEqual(decodeWorkspace(storage.raw).sharedOriginal,local.sharedOriginal);
  }
  assert.equal(result.replacement.sharedOriginal.source,source);
  assert.equal(result.replacement.sharedOriginal.name,'next.json');
});

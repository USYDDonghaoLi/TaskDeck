import assert from 'node:assert/strict';
import test from 'node:test';
import {
  newDeck, saveTask, focusStart, focusPause, focusStop, serializeDeck,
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

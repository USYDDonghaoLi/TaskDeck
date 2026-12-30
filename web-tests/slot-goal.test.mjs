import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  decodeWorkspace, elapsed, encodeWorkspace, focusPause, focusStart, focusStop, focusTimerTarget,
  matchingSlotGoal, newDeck, parseDeck, saveTask, serializeDeck, startSlotFocus
} from '../web/model.mjs';

const at = seconds => new Date(Date.UTC(2026, 3, 10, 9) + seconds * 1000);

function fixture() {
  const deck = newDeck();
  const draft = saveTask(deck, {title: 'Draft', estimatedMinutes: 60}, at(0));
  const note = saveTask(deck, {title: 'Note', estimatedMinutes: 1}, at(0));
  focusStart(deck, draft.id, at(0));
  focusStop(deck, at(3019));
  focusStart(deck, note.id, at(3020));
  focusStop(deck, at(3073));
  return {deck, draft, note};
}

test('Recommendation counts down exact remaining seconds across pause, reload, resume and overtime', () => {
  const {deck, draft} = fixture();
  const slotGoal = startSlotFocus(deck, draft.id, 15, at(3100));
  for (const mode of ['countdown', 'task', 'stopwatch']) {
    assert.deepEqual(focusTimerTarget(deck, slotGoal, mode, 25, 60), {limit: 581, countdown: true});
  }
  assert.equal(deck.activeFocus.estimatedMinutes, 60);
  assert.equal(draft.estimatedMinutes, 60);
  assert.equal(draft.originalEstimatedMinutes, 60);
  assert.equal(draft.dueAt, null);
  focusPause(deck, at(3220));
  const paused = decodeWorkspace(encodeWorkspace({deck, samples: [], slotGoal}));
  assert.equal(elapsed(paused.deck, at(3300)), 120);
  assert.equal(matchingSlotGoal(paused.deck, paused.slotGoal).seconds, 581);
  focusStart(paused.deck, draft.id, at(3300));
  const running = decodeWorkspace(encodeWorkspace(paused));
  const target = focusTimerTarget(running.deck, running.slotGoal, 'countdown', 25, 60);
  assert.equal(target.limit - elapsed(running.deck, at(3765)), -4);
  focusStop(running.deck, at(3765));
  assert.equal(matchingSlotGoal(running.deck, slotGoal), undefined);
  const records = running.deck.focusSessions.filter(s => s.taskID === draft.id);
  assert.deepEqual(records.map(s => s.durationSeconds), [3019, 120, 465]);
});

test('Switching suggestions replaces the goal, ordinary launches restore timer preferences', () => {
  const {deck, draft, note} = fixture();
  const first = startSlotFocus(deck, draft.id, 15, at(3100));
  const next = startSlotFocus(deck, note.id, 15, at(3200));
  assert.equal(matchingSlotGoal(deck, first), undefined);
  assert.equal(focusTimerTarget(deck, next, 'task', 25, 1).limit, 7);
  assert.equal(deck.focusSessions.at(-1).durationSeconds, 100);
  focusStop(deck, at(3205));
  focusStart(deck, note.id, at(3210));
  assert.equal(matchingSlotGoal(deck, next), undefined);
  assert.deepEqual(focusTimerTarget(deck, next, 'countdown', 25, 1), {limit: 1500, countdown: true});
  assert.deepEqual(focusTimerTarget(deck, next, 'task', 25, 1), {limit: 60, countdown: true});
  assert.deepEqual(focusTimerTarget(deck, next, 'stopwatch', 25, 1), {limit: 1500, countdown: false});
});

test('Plain deck exports omit local preferences, stale suggestions and malformed preferences are harmless', () => {
  const {deck, draft, note} = fixture();
  const slotGoal = startSlotFocus(deck, draft.id, 15, at(3100));
  const archive = serializeDeck(deck);
  assert.doesNotMatch(archive, /slotGoal|goalSeconds/);
  const imported = parseDeck(archive);
  assert.equal(imported.activeFocus.estimatedMinutes, 60);
  assert.equal(focusTimerTarget(imported, undefined, 'task', 25, 60).limit, 3600);
  for (const seconds of [0, -1, 0.5, '581', 216001]) {
    assert.equal(matchingSlotGoal(deck, {...slotGoal, seconds}), undefined);
  }
  saveTask(deck, {id: note.id, estimatedMinutes: 30}, at(3110));
  assert.throws(() => startSlotFocus(deck, note.id, 15, at(3120)), /no longer fits/);
  assert.equal(deck.activeFocus.taskID, draft.id);
  assert.equal(matchingSlotGoal(deck, slotGoal).seconds, 581);
});

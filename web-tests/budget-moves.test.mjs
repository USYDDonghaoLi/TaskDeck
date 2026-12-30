import test from 'node:test';
import assert from 'node:assert/strict';
import { newDeck, saveTask, previewBudgetMoves, movePlan } from '../web/model.mjs';

test('budget preview includes previous reservations, preserves the draft and rejects new conflicts', () => {
  const deck = newDeck();
  const day = new Date(2026, 7, 4, 9);
  const target = new Date(2026, 7, 5, 9);
  const add = (title, dueAt = day) => saveTask(deck, {
    title, dueAt: dueAt.toISOString(), estimatedMinutes: 30
  }, day);
  const first = add('First'), second = add('Second'), meeting = add('Reserved', target);
  const before = structuredClone(deck);
  const moves = previewBudgetMoves(deck, [first.id, second.id], target);
  assert.deepEqual(deck, before);
  assert.deepEqual(moves[0].conflicts.map(t => t.id), [meeting.id]);
  assert.deepEqual(moves[1].conflicts.map(t => t.id).sort(), [first.id, meeting.id].sort());
  const draft = structuredClone(deck);
  for (const move of moves) movePlan(draft, move.task, target, move.conflicts);
  assert.ok(draft.tasks.every(t => Date.parse(t.dueAt) === +target));
  add('New conflict', target);
  assert.throws(() => movePlan(deck, first, target, moves[0].conflicts), /conflicts/);
});

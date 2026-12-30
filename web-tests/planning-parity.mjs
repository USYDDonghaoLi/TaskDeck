import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { focusPause, focusStart, newDeck, parseQuickEntry, saveTask, serializeDeck, slotSuggestions } from '../web/model.mjs';

// The native executable receives only synthetic data over stdin. Pin the same local
// clock in both clients, including a skipped hour and a repeated hour on the US coast.
const zone = process.env.TZ;
const now = new Date('2026-03-07T12:00:00');
const raw = [
  'Draft @tomorrow/14:30 30m #Design !1', 'Send @today #Product-1 1H05M !2',
  'Follow up @inbox !3 05m', 'Trip @2028-02-29/00:00 60h #Plans',
  'Leap @2026-02-29', 'Gap @tomorrow/02:30', 'Overlap @2026-11-01/01:30',
  'Same @today @inbox !1 !2 15m 25m', 'Invalid 0m 61h !0', 'Only #One #Two 25m',
  '30m #Design !1', '  Notes   #123  name@localhost   ', 'Review @明天 #设计 1h30m',
  'Read @今天/09:00 #Désign', 'Plan @收件箱 15m', 'Review @2027-01-01/24:00',
  'Long 999999999999999999999h', 'Limit 3601m', 'Limit 3600m', 'History @1500-02-28',
];
const entries = raw.map(value => ({raw: value, ...parseQuickEntry(value, now)}));
assert.equal(entries[0].title, 'Draft');
assert.equal(entries[0].priority, 'urgent');
assert.equal(entries[5].hasTokens, zone !== 'America/Los_Angeles');

const deck = newDeck();
const create = (title, estimatedMinutes, extra = {}) => saveTask(deck, {title, estimatedMinutes, ...extra}, now);
const today = new Date('2026-03-07T15:00:00');
const urgent = create('Priority', 15, {priority:'urgent'});
const part = create('Revised', 60, {dueAt:today});
saveTask(deck, {id:part.id, estimatedMinutes:45}, now);
const edge = create('Extra second', 16, {dueAt:today});
const done = create('Used estimate', 10, {dueAt:today});
for (const [task, seconds] of [[part, 1800], [edge, 59], [done, 600]]) {
  const end = new Date(+now - 86400000);
  focusStart(deck, task.id, new Date(+end - seconds * 1000));
  focusPause(deck, end);
}
const paused = create('Paused', 5, {priority:'urgent'});
focusStart(deck, paused.id, now);
focusPause(deck, now);
create('Past', 30, {dueAt:new Date('2026-03-06T23:59:59')});
create('Tomorrow', 10, {dueAt:new Date('2026-03-08T00:00:00')});
create('Finished', 5, {completedAt:now});
create('Removed', 5, {deletedAt:now});
create('Tied A', 60);
create('Tied B', 60);
const slots = [15, 30, 60].map(minutes => {
  const matches = slotSuggestions(deck, minutes, now);
  return {minutes, ids: matches.map(s => s.task.id), remaining: matches.map(s => s.remainingSeconds)};
});
assert.deepEqual(slots[0].ids, [urgent.id, part.id]);
assert.deepEqual(slots[1].remaining, [900, 1800, 901, 900]);
const input = JSON.stringify({now: now.toISOString().replace('.000Z', 'Z'), entries,
  deck: JSON.parse(serializeDeck(deck)), slots});
execFileSync(process.argv[2], ['planning', zone], {input});
console.log('Quick entry and time slot parity passed in', zone);

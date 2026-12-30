import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { focusPause, focusStart, newDeck, parseQuickEntry, saveTask, serializeDeck, skipOccurrence, slotSuggestions, toggleTask } from '../web/model.mjs';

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
  '明天下午三点或四点开会', 'Tomorrow 3pm or 5pm review', 'Tomorrow at 6pm review for 1 hour', '明天十点开会 预计45分钟',
  '明天下午三点开项目会议 1小时 提前15分钟提醒', '每周五下午四点写周报 30分钟', '下周三之前完成论文初稿 6小时 高优先级',
  '明天上午九点半开会 #工作 !1', '每个工作日上午九点整理邮件', '每天中午十二点散步 30分钟',
  '每周日下午四点半写总结', '每周六早上十点喝咖啡', '今天 明天 午饭', '每周一、周三写报告',
  '明天凌晨两点半开会', '明天上午十点十五分联络客户 提前30分钟提醒', '明天14:30开会 2小时 提前1小时提醒',
  'Write by next Wednesday 6 hours high priority', 'Every Friday at 4pm write report 30 minutes',
  'Tomorrow 3pm review 1 hour remind me 15 min before', 'Day after tomorrow 14:30 plan !2', 'Daily planning 30 minutes',
  'Today 1 hour', 'Work tomorrow 2:30am', 'Work every weekday at 12 pm', 'Every Friday and Monday plan',
  'Tomorrow @today call', '明天 开会 1小时 30m', 'By tomorrow work @today/12:00 #QA', 'Every day 3:05 pm standup',
  '提交 @明天/09:00 提前25分钟提醒', '下午开会 提前25分钟提醒', '每周四下午两点半核查报告', '后天零八点零五分出发',
  '明天下午三点后才能开始 写稿 #工作', 'Draft available tomorrow at 3pm', 'Draft available tomorrow at 2:30am',
  '明天下午三点前交稿', 'Draft available tomorrow', 'Draft not before tomorrow at 12 pm', 'Draft due tomorrow',
  'Draft available tomorrow @today', '明天上午九点后可开始写稿 #工作', '明天后天开会', 'Every Friday after 5pm review',
  'Tomorrow 3pm 🎨 review #设计 25m', 'Work next Sunday 00:00', 'Call tomorrow at 25:00', 'Call tomorrow at 2:30am',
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
const occurrences = [];
for (const [origin, finished, deadlineDay] of [
  ['2026-03-07T02:30:00','2026-03-07T10:05:00','2026-03-09'],
  ['2026-10-31T01:30:00','2026-10-31T13:30:00','2026-10-30'],
  ['2024-01-31T12:00:00','2024-01-31T12:30:00','2024-01-31'],
  ['2024-02-29T23:59:00','2026-12-30T21:00:00','2024-03-01'],
  ['2026-12-31T09:00:00','2026-12-20T12:00:00','2027-01-01']
]) {
  const stamp = new Date(finished);
  for (const recurrence of ['daily','weekly','monthly','weekdays']) {
    for (const recurrenceInterval of recurrence === 'weekdays' ? [1] : [1,3,99]) {
      for (const recurrenceFromCompletion of [false,true]) {
        for (const skipping of [false,true]) {
          const sample = newDeck();
          const reminderAt = new Date(origin);
          reminderAt.setSeconds(23);
          const task = structuredClone(saveTask(sample, {title:'Occurrence', estimatedMinutes:10,
            reminderEnabled:true, reminderAt,
            dueAt:new Date(origin), deadlineDay, recurrence, recurrenceInterval, recurrenceFromCompletion}, stamp));
          if (skipping) skipOccurrence(sample, task.id, stamp);
          else toggleTask(sample, task.id, stamp);
          const next = sample.tasks.at(-1);
          assert.equal(sample.tasks.length, skipping ? 1 : 2);
          occurrences.push({task, now:stamp.toISOString().replace('.000Z','Z'), skipping,
            plan:next.dueAt, deadline:next.deadlineDay, reminder:next.reminderAt});
        }
      }
    }
  }
}
const input = JSON.stringify({now: now.toISOString().replace('.000Z', 'Z'), entries, occurrences,
  deck: JSON.parse(serializeDeck(deck)), slots});
execFileSync(process.argv[2], ['planning', zone], {input});
console.log('Quick entry, time slot and', occurrences.length, 'repeat scenarios passed in', zone);

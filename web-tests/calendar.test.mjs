import test from 'node:test';
import assert from 'node:assert/strict';
import {newDeck,saveTask,parseCalendar,calendarBusy,exportCalendar,smartPreview,calendarFileLimit} from '../web/model.mjs';

const file = (...events) => ['BEGIN:VCALENDAR','VERSION:2.0',
  ...events.flatMap(body => ['BEGIN:VEVENT',body,'END:VEVENT']), 'END:VCALENDAR',''].join('\r\n');
const span = (startAt,endAt) => ({startAt,endAt});

test('calendar import keeps intervals only and ignores free events, cancellations and alarms', () => {
  const source = file(
    'DTSTART:20270115T080000Z\nDTEND:20270115T090000Z\nSUMMARY:Private\nBEGIN:VALARM\nDURATION:PT1M\nEND:VALARM',
    'DTSTART:20270115T090000Z\nDURATION:PT30M\nLOCATION:Secret',
    'DTSTART:20270115T100000Z\nDURATION:PT15M\nTRANSP:TRANSPARENT',
    'DTSTART:20270115T110000Z\nDURATION:PT10M\nSTATUS:CANCELLED',
    'DTSTART:20270115T120000Z\nDURATION:PT5M\nRRULE:FREQ=MONTHLY');
  const result = parseCalendar(source);
  assert.deepEqual(result,{busy:[span('2027-01-15T08:00:00Z','2027-01-15T09:30:00Z')],skipped:1});
  assert.deepEqual(calendarBusy(result.busy,{start:Date.parse('2027-01-15T08:30:00Z'),end:Date.parse('2027-01-15T10:00:00Z')}),
    [span('2027-01-15T08:30:00Z','2027-01-15T09:30:00Z')]);
  assert.throws(() => parseCalendar('BEGIN:VEVENT'), /valid iCalendar/);
  assert.throws(() => parseCalendar('x'.repeat(calendarFileLimit+1)),/2 MB/);
});

test('named zone recurrence crosses daylight saving by wall time, not elapsed days', () => {
  const result = parseCalendar(file(
    'DTSTART;TZID=America/Los_Angeles:20270313T090000\nDURATION:PT30M\nRRULE:FREQ=DAILY;COUNT=2',
    'DTSTART;TZID=America/Los_Angeles:20270314T023000\nDURATION:PT1H',
    'DTSTART;TZID=Invalid/Zone:20270314T090000\nDURATION:PT1H',
    'DTSTART:20270231T123000Z\nDURATION:PT10M',
    'DTSTART:20270315T093000Z\nDURATION:PT10M\nRRULE:FREQ=DAILY;COUNT=99999'));
  assert.deepEqual(result,{busy:[
    span('2027-03-13T17:00:00Z','2027-03-13T17:30:00Z'),
    span('2027-03-14T16:00:00Z','2027-03-14T16:30:00Z')],skipped:4});
});

test('local all-day and floating events block smart scheduling, including the exact boundary', () => {
  const {busy} = parseCalendar(file('DTSTART;VALUE=DATE:20270512','DTSTART:20270513T090000\nDURATION:PT45M'));
  const deck = newDeck();
  const task = saveTask(deck, {title:'Work', estimatedMinutes:30});
  const rows = smartPreview(deck,[task.id],'2027-05-12',540,720,new Date(2027,4,12,7),{days:2,busy});
  assert.equal(Date.parse(rows[0].start),+new Date(2027,4,13,9,45));
  assert.equal(task.dueAt,null);
});

test('private export folds UTF-8 safely, escapes line breaks and preserves whole split bookings', () => {
  const deck = newDeck();
  const bounds = {start:Date.parse('2027-01-15T08:00:00Z'),end:Date.parse('2027-01-15T10:00:00Z')};
  const task = saveTask(deck,{title:'Demo; task, with \\ slash\nBEGIN:VEVENT'+'😀'.repeat(20),direction:'Private',notes:'Secret',
    dueAt:'2027-01-15T07:50:00Z',estimatedMinutes:45,plannedBlocks:[
      {startAt:'2027-01-15T07:50:00Z',minutes:15},{startAt:'2027-01-15T09:30:00Z',minutes:30}
    ]});
  const output = exportCalendar(deck,bounds);
  assert.equal(output.includes(task.id),false);
  assert.doesNotMatch(output,/Demo|Private|Secret/);
  assert.deepEqual(parseCalendar(output).busy,[
    span('2027-01-15T07:50:00Z','2027-01-15T08:05:00Z'),
    span('2027-01-15T09:30:00Z','2027-01-15T10:00:00Z')
  ]);
  const named = exportCalendar(deck,bounds,true);
  assert.ok(named.split('\r\n').every(line => Buffer.byteLength(line) <= 75));
  assert.ok(named.includes('Demo\\; task\\, with \\\\ slash\\nBEGIN:VEVENT'));
  assert.deepEqual(parseCalendar(named),parseCalendar(output));
  task.completedAt = new Date().toISOString();
  assert.equal(exportCalendar(deck,bounds),null);
});

import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {newDeck,saveTask,serializeDeck,parseDeck,dayKey,deliveryForecast,focusStart,focusStop} from '../web/model.mjs';

const zone = process.env.TZ;
const fixtures = [];
const iso = value => value.toISOString().replace('.000Z','Z');
for (const [year,month,day] of [[2026,2,13],[2026,2,8],[2026,10,1],[2026,9,4],[2026,3,5]]) {
  for (let index = 0; index < 8; index++) {
    const start = index < 4 ? 540 : 0, end = start + 180;
    const at = minutes => new Date(year,month,day,0,start+minutes);
    const now = iso(at(0)), deck = newDeck();
    const id = crypto.randomUUID(), deadlineAt = iso(at(150));
    const step = (title,estimatedMinutes,requires = []) => {
      const task = saveTask(deck,{title,estimatedMinutes},at(-80));
      task.project = {id,name:'Article',deadlineAt,requires};
      return task;
    };
    const first = step('Outline',30);
    const middle = step('Write',90,[first.id]);
    const last = step('Review',30,[middle.id]);
    saveTask(deck,{title:'Sort materials',estimatedMinutes:30,dueAt:at(90),
      scheduleLocked:index%3 === 1,recurrence:index%3 === 2 ? 'daily' : 'none'},at(-80));
    if (index%2 === 1) first.availableAt = iso(at(15));
    if (index === 2 || index === 6) {
      last.dueAt = iso(at(150));
      last.scheduleLocked = true;
    }
    if (index === 3 || index === 7) {
      last.deadlineDay = dayKey(at(0));
      focusStart(deck,middle.id,at(-50));
      focusStop(deck,at(-5));
    }
    const busy = index%2 === 1 ? [{startAt:iso(at(65)),endAt:iso(at(80))}] : [];
    const archive = serializeDeck(deck);
    assert.equal(JSON.parse(archive).schemaVersion,10);
    const options = deliveryForecast(deck,id,new Date(now),start,end,busy);
    fixtures.push({archive,id,now,start,end,busy,options});
  }
}
const native = execFileSync(process.argv[2],['delivery',zone],{input:JSON.stringify(fixtures),encoding:'utf8'});
assert.equal(JSON.parse(native).schemaVersion,10);
const first = fixtures[0];
assert.deepEqual(deliveryForecast(parseDeck(native),first.id,new Date(first.now),first.start,first.end,first.busy),
  first.options);
console.log('TaskDeck project forecast and archive round trip passed in '+zone+' ('+fixtures.length+' scenarios).');

if (zone === 'Pacific/Apia') {
  const deck = newDeck(), now = new Date(2011,11,29,18), id = crypto.randomUUID();
  const task = saveTask(deck,{title:'Skipped day',estimatedMinutes:90},now);
  task.project = {id,name:'Calendar',deadlineAt:iso(new Date(2012,0,2,12)),requires:[]};
  const options = deliveryForecast(deck,id,now,540,600);
  const parts = options[0].parts[task.id];
  assert.equal(parts.length,2);
  assert.ok(Date.parse(parts[1].startAt) >= Date.parse(parts[0].startAt) + 3600000);
  const fixture = {archive:serializeDeck(deck),id,now:iso(now),start:540,end:600,busy:[],options};
  execFileSync(process.argv[2],['delivery',zone],{input:JSON.stringify([fixture])});
}

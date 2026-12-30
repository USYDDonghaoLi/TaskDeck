import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createFocusDock,focusDockKey,newDeck,saveTask,focusStart,focusPause,encodeWorkspace,elapsed} from '../web/model.mjs';

function harness(storage = new Map()) {
  let latest, clock = 0, id = 0;
  const ticks = new Map();
  const dock = createFocusDock(state => { latest = state; }, {
    localStorage: storage && {
      getItem: key => storage.get(key),
      setItem: (key,value) => storage.set(key,value)
    },
    setTimeout(callback,ms) {
      ticks.set(++id,{at:clock+ms,callback});
      return id;
    },
    clearTimeout(handle) { ticks.delete(handle); }
  });
  return {
    dock,
    get state() { return latest; },
    wait(ms) {
      clock += ms;
      for (const [key,tick] of ticks) if (tick.at <= clock) {
        ticks.delete(key);
        tick.callback();
      }
    }
  };
}

test('an idle bar hides after 1.2 seconds without unrelated rerenders postponing it', () => {
  const h = harness();
  assert.deepEqual(h.state,{active:false,open:false,pinned:false});
  h.dock.session('session');
  h.wait(1100);
  h.dock.session('session');
  h.wait(99);
  assert.equal(h.state.open,true);
  h.wait(1);
  assert.deepEqual(h.state,{active:true,open:false,pinned:false});
  h.dock.reveal();
  h.wait(800);
  h.dock.reveal();
  h.wait(1199);
  assert.equal(h.state.open,true);
  h.wait(1);
  assert.equal(h.state.open,false);
  h.dock.session('different');
  assert.equal(h.state.open,true);
  h.dock.session('');
  h.wait(5000);
  assert.deepEqual(h.state,{active:false,open:false,pinned:false});
});

test('hover and keyboard navigation hold the bar independently, dismissal clears both', () => {
  const h = harness();
  h.dock.session('session');
  h.wait(1300);
  h.dock.pointer(true);
  h.wait(5000);
  assert.equal(h.state.open,true);
  h.dock.keyboard(true);
  h.dock.pointer(false);
  h.wait(5000);
  assert.equal(h.state.open,true);
  h.dock.keyboard(false);
  h.wait(1200);
  assert.equal(h.state.open,false);
  h.dock.keyboard(true);
  h.dock.dismiss();
  assert.equal(h.state.open,false);
  h.dock.reveal();
  h.wait(1200);
  assert.equal(h.state.open,false);
});

test('only the pin persists across sessions, reloads and storage changes', () => {
  const storage = new Map(), h = harness(storage);
  h.dock.session('private session');
  assert.equal(h.dock.togglePin(),true);
  h.dock.dismiss();
  h.wait(5000);
  assert.deepEqual(h.state,{active:true,open:true,pinned:true});
  assert.deepEqual([...storage],[[focusDockKey,'1']]);
  h.dock.session('');
  assert.deepEqual(h.state,{active:false,open:false,pinned:true});
  const next = harness(storage);
  next.dock.session('paused session');
  next.wait(5000);
  assert.equal(next.state.open,true);
  next.dock.togglePin();
  next.wait(1200);
  assert.equal(next.state.open,false);
  h.dock.load();
  assert.equal(h.state.pinned,false);
});

test('blocked storage permits temporary pinning without changing focus data or elapsed time', () => {
  const deck = newDeck(), at = n => new Date(Date.UTC(2027,1,1,9,0,n));
  const task = saveTask(deck,{title:'Private title'},at(0));
  const h = harness(null);
  focusStart(deck,task.id,at(0));
  h.dock.session(deck.activeFocus.taskID);
  focusPause(deck,at(30));
  const before = structuredClone(deck);
  assert.equal(h.dock.togglePin(),false);
  h.wait(5000);
  assert.deepEqual(h.state,{active:true,open:true,pinned:true});
  assert.equal(elapsed(deck,at(60)),30);
  assert.deepEqual(deck,before);
  assert.equal(encodeWorkspace({deck,samples:[]}).includes(focusDockKey),false);
});

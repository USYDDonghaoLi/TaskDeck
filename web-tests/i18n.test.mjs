import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {bindShell, readLanguage, selectLanguage, t, tr} from '../web/i18n.mjs';
import {dateFilters, priorityFilters, newDeck, saveTask, encodeWorkspace, decodeWorkspace} from '../web/model.mjs';

function browserSettings() {
  const values = new Map();
  const localStorage = {
    getItem: key => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value)
  };
  return {values, localStorage};
}

test('English is the default, the explicit choice persists separately and a denied preference remains usable', () => {
  const site = browserSettings();
  assert.equal(readLanguage(site), 'en');
  assert.equal(t('Search tasks'), 'Search tasks');
  assert.equal(selectLanguage('zh-Hans', site), true);
  assert.equal(readLanguage(site), 'zh-Hans');
  assert.equal(tr('Friday', '周五'), '周五');
  assert.equal(t('Search tasks'), '搜索任务');
  assert.deepEqual([...site.values.keys()], ['taskdeck.language.v1']);
  site.values.set('taskdeck.language.v1', 'unknown');
  assert.equal(readLanguage(site), 'en');
  const restricted = {get localStorage() { throw new Error('Denied'); }};
  assert.equal(readLanguage(restricted), 'en');
  assert.equal(selectLanguage('zh-Hans', restricted), false);
  assert.equal(t('Timer settings'), '计时设置');
  assert.equal(selectLanguage('en', site), true);
  assert.equal(readLanguage(site), 'en');
});

test('substitutions can change order without translating, reparsing or expanding user strings', () => {
  selectLanguage('zh-Hans', browserSettings());
  const literal = 'Today <b>Inbox</b> $& {0}';
  assert.equal(t('Search “{0}”', literal), '搜索“' + literal + '”');
  assert.equal(t('Estimate review · {0} of {1} tracked', 3, 7), '预估回顾 · 7 项中有 3 项记录了专注时间');
  assert.equal(t('Missing message'), 'Missing message');
  assert.equal(t('constructor'), 'constructor');
  assert.equal(t('toString'), 'toString');
});

test('shell translation is reversible and never revisits live task content or draft fields', () => {
  const site = browserSettings();
  readLanguage(site);
  const version = {title: 'Build 33'};
  const nodes = [{data: '  Activity '}, {data: 'TaskDeck'}];
  const attributes = new Map([['aria-label', 'Search tasks'], ['placeholder', 'Search tasks']]);
  const input = {
    value: 'Today',
    getAttribute: name => attributes.get(name),
    setAttribute: (name, value) => attributes.set(name, value)
  };
  const ownerDocument = {
    documentElement: {},
    createTreeWalker() {
      let index = 0;
      return { nextNode() { return this.currentNode = nodes[index++]; } };
    }
  };
  const render = bindShell({ownerDocument, querySelector: () => version, querySelectorAll: () => [input]});
  nodes.push({data: 'Activity'});
  selectLanguage('zh-Hans', site);
  render();
  assert.equal(nodes[0].data, '  活动 ');
  assert.equal(nodes[1].data, 'TaskDeck');
  assert.equal(nodes[2].data, 'Activity');
  assert.equal(input.value, 'Today');
  assert.equal(attributes.get('placeholder'), '搜索任务');
  assert.equal(ownerDocument.documentElement.lang, 'zh-Hans');
  assert.equal(version.title, '构建版本 33');
  selectLanguage('en', site);
  render();
  assert.equal(nodes[0].data, '  Activity ');
  assert.equal(attributes.get('aria-label'), 'Search tasks');
  assert.equal(version.title, 'Build 33');
  assert.equal(ownerDocument.documentElement.lang, 'en');
});

test('language changes never rewrite stored task names, directions, steps, notes or recovery points', () => {
  const site = browserSettings();
  const deck = newDeck();
  saveTask(deck, {title: 'Today', direction: 'Inbox', notes: '<b>Delete</b>', subtasks: ['Search tasks']});
  const raw = encodeWorkspace({deck, samples: [], recovery: {deck, samples: []}});
  site.values.set('taskdeck.web.v1', raw);
  for (const lang of ['zh-Hans','en','zh-Hans']) {
    selectLanguage(lang, site);
    assert.equal(site.values.get('taskdeck.web.v1'), raw);
    const task = decodeWorkspace(raw).deck.tasks[0];
    assert.deepEqual([task.title, task.direction, task.notes, task.subtasks[0].title],
      ['Today', 'Inbox', '<b>Delete</b>', 'Search tasks']);
  }
});

test('the standalone shell, model errors, filters and explicit app messages have Simplified Chinese text', () => {
  selectLanguage('zh-Hans', browserSettings());
  const source = name => readFileSync(new URL('../web/' + name, import.meta.url), 'utf8');
  const html = source('index.html').split('<div class="shell">')[1].split('<dialog')[0];
  const app = source('app.mjs');
  const model = source('model.mjs');
  const keys = new Set([
    ...Object.values(dateFilters), ...Object.values(priorityFilters),
    ...Array.from(app.matchAll(/\bui\('([^']+)'/g), match => match[1]),
    ...Array.from(model.matchAll(/'([A-Z][^'\n]+\.)'/g), match => match[1]),
    ...Array.from(html.matchAll(/(?:aria-label|placeholder|title)="([^"]+)"/g), match => match[1]),
    ...Array.from(html.matchAll(/>\s*([^<>\n]*[A-Za-z][^<>\n]*?)\s*</g), match => match[1].replaceAll('&amp;', '&'))
  ]);
  for (const key of keys) {
    if (['TaskDeck','N','Build {{BUILD}}','v{{VERSION}}'].includes(key)) continue;
    assert.match(t(key), /[\u4e00-\u9fff]/u, 'Missing translation for ' + key);
    assert.deepEqual(t(key).match(/\{\d+\}/g)?.sort(), key.match(/\{\d+\}/g)?.sort(), key);
  }
});

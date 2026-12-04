import assert from 'node:assert/strict';
import {setImmediate as tick} from 'node:timers/promises';
import test from 'node:test';
import {mountModeTranslation, readerTranslationWindow, translateReaderPhase} from '../app/reader-mode-translation.mjs';

test('the screen and the next five screens use layout fragments and exclude already visible paragraphs', () => {
  const rows = [
    {id: 'before', fragments: [{start: -40, end: 0}]},
    {id: 'current', fragments: [{start: -5, end: 30}]},
    {id: 'split', fragments: [{start: 80, end: 100}, {start: 100, end: 237}]},
    {id: 'future', fragments: [{start: 554, end: 606}]},
    {id: 'outside', fragments: [{start: 600, end: 627}]}
  ];
  assert.deepEqual(readerTranslationWindow({rows, start: 0, extent: 100, end: 500}), {
    current: ['current', 'split'], ahead: ['future'], remaining: 100
  });
});

test('the translation phase keeps two active requests and does not issue work after abort', async () => {
  const controller = new AbortController();
  const active = new Map();
  const called = [];
  const promise = translateReaderPhase({units: [{id:'1'}, {id:'2'}, {id:'3'}, {id:'4'}],
    signal: controller.signal, send: unit => new Promise(resolve => {
      active.set(unit.id, resolve);
      called.push(unit.id);
    })});
  assert.deepEqual(called, ['1', '2']);
  active.get('2')();
  await tick();
  assert.deepEqual(called, ['1', '2', '3']);
  controller.abort();
  active.get('1')();
  active.get('3')();
  await promise;
  assert.deepEqual(called, ['1', '2', '3']);
});

test('an explicit translated view finishes its current window before preparing five more pages and titles', async () => {
  const document = Object.assign(new EventTarget(), {body: {dataset: {}}, hidden: false});
  const window = Object.assign(new EventTarget(), {crypto: globalThis.crypto});
  const chapters = [{id:'ch01', titleOriginal:'Chapter One', titleTranslations:{zh:'第一章'}},
    {id:'ch02', title:{en:'Chapter Two',zh:''}}];
  const book = {bookId:'book', contentVersion:'edition', sourceLanguage:'en', chapters};
  const state = {mode:'parallel', variant:'literal', translationTarget:'zh'};
  const passages = new Map(['a', 'b', 'c', 'd'].map(id => [id, {id, original:'Source '+id}]));
  const requests = new Map();
  const applied = [];
  const events = [];
  const mode = mountModeTranslation({document, window, session: {translationAvailable:true, user:{id:'owner'}},
    getReader: () => reader, request: (_, options) => new Promise(resolve => {
      const input = JSON.parse(options.body);
      events.push(input.passageId);
      requests.set(input.passageId, resolve);
    }),
    loadDisclosure: async () => ({acknowledgeTranslation: async () => true}),
    getWindow: () => ({current:['a','b']}),
    getAhead: async () => {events.push('plan future');return ['a','c','d'];},
    paint: {working(){}, clear(){}, refresh(){}, apply: (_, detail)=>applied.push(detail.result.id)}
  });
  const reader = {getBook:()=>book, getState:()=>state, getOwner:()=>'owner',
    modeTranslationPassage:id=>passages.get(id)
  };
  const result = (id, original=passages.get(id)?.original) => new Response(JSON.stringify({
    id, original, translations:{literal:{text:'直译'},interpretive:{text:'意译'}}
  }));
  const activate = () => document.dispatchEvent(new CustomEvent('reader:translation-mode', {detail:{mode:state.mode}}));
  await tick();
  assert.deepEqual(events, [], 'restored state alone does not generate');
  activate();
  await tick();
  assert.deepEqual(events, ['a','b']);
  requests.get('b')(result('b'));
  await tick();
  assert.deepEqual(applied, ['b'], 'the first completed result is ready while its neighbor is still in flight');
  assert.deepEqual(events, ['a','b']);
  requests.get('a')(result('a'));
  await tick();
  assert.deepEqual(events, ['a','b','plan future','c','d']);
  requests.get('d')(result('d','wrong original'));
  await tick();
  assert.deepEqual(applied, ['b','a']);
  assert.equal(events.at(-1), 'chapter-title:ch02');
  requests.get('chapter-title:ch02')(result('chapter-title:ch02','Chapter Two'));
  await tick();
  assert.deepEqual(applied, ['b','a','chapter-title:ch02']);
  state.mode='en';
  activate();
  requests.get('c')(result('c'));
  await tick();
  assert.deepEqual(applied, ['b','a','chapter-title:ch02'], 'original mode fences late responses');
  mode.dispose();
});

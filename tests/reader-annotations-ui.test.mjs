import test from 'node:test';
import assert from 'node:assert/strict';
import {fixture} from './annotation-dom-fixture.mjs';
import {mountReaderHighlights} from '../app/reader-highlights.mjs';
import {mountReaderAnnotations} from '../app/reader-annotations.mjs';
import {mountReaderChatWorkspace} from '../app/reader-chat-workspace.mjs';
import {readingBook} from './reading-fixtures.mjs';
import {readingChatQuoteFromExcerpt} from '../app/reading-chat-quote.mjs';
import {requestUiRoute,t as text} from '../app/ui-locale.mjs';
const tick=()=>new Promise(resolve=>setImmediate(resolve)),gate=()=>{let resolve,reject;const promise=new Promise((yes,no)=>{resolve=yes;reject=no;});return {promise,resolve,reject};};
const selection=()=>({bookId:readingBook.bookId,contentVersion:readingBook.contentVersion,chapterId:'ch01',parts:[{passageId:'p1',language:'en',variant:'interpretive',start:5,end:9,text:'this'}]});
function setup({storage=new Map(),held=false,brokenStorage=false,deniedStorage=false,commentReplies=[],readGate=null}={}){
 const f=fixture('<body><main id="book-page"><div id="reading-pages"><div id="chapter-text"><p id="p1">Read this first.</p><p id="p2">Keep your own question.</p></div></div><div id="page-turner"></div></main><p id="highlight-status"></p></body>');
 let currentOwner='owner-a',book=structuredClone(readingBook),source=selection(),records={highlights:[],comments:[]},server={archive:{kind:'leafhour-reader-annotations',bookId:book.bookId,threads:[]},requests:[]};const calls=[],pending=[],notices=[],dismissals=[];
 const quote=readingChatQuoteFromExcerpt(source,book),thread={id:'thread-a',quote,messages:[{id:'ai-a',origin:'ai',body:'**An explanation** <script>not executable</script> [bad](javascript:alert)',provenance:{source:'external-agent',label:'Synthetic Agent'}}]};if(held)server.archive.threads.push(thread);
 f.win.marginaliaPaletteAdapter={getOwner:()=>currentOwner};f.win.marginaliaReader={dismissTools:options=>dismissals.push(options),getBook:()=>book,getAnchor:()=>({passageId:'p1',chapterId:'ch01'}),captureLayout:()=>()=>true,goToPassage:async()=>{}};
 const api=async(url,input)=>{calls.push({url,input:input&&structuredClone(input)});if(!input){if(readGate)await readGate;return structuredClone(server);}if(url==='/api/comments'){const next=commentReplies.shift();if(next instanceof Error)throw next;if(typeof next==='function')return next(input);return {...input,origin:'user'};}if(url==='/api/highlights')return {...input,id:'canonical-highlight'};if(url.endsWith('/explain')){const entry={...gate(),input};pending.push(entry);return entry.promise;}if(url.endsWith('/cancel')){const request={...server.requests.at(-1),status:'cancelled'};server.requests=[request];return {request};}return {};};
 const store={getItem:k=>storage.get(k)??null,setItem:(k,v)=>{if(brokenStorage)throw Error("quota");storage.set(k,v);},removeItem:k=>storage.delete(k)};
 if(deniedStorage)Object.defineProperty(f.win,'localStorage',{get(){throw Error('denied');}});else f.win.localStorage=store;
 const mount=()=>mountReaderAnnotations({document:f.document,api,getSelection:()=>source,getRecords:()=>records,signedIn:()=>!!currentOwner,available:()=>true,accept:r=>records.highlights.push(r),notify:(...a)=>notices.push(a),storage:deniedStorage?undefined:store,mountWorkspace:mountReaderChatWorkspace});let controller=mount();
 const $=s=>f.document.querySelector(s),settle=(entry,status='completed')=>{const request={id:entry.input.id,threadId:entry.input.threadId,status},row={id:entry.input.threadId,quote:entry.input.quote,highlightId:entry.input.highlightId,messages:[...(entry.input.text?[{id:'user-'+entry.input.id,origin:'user',body:entry.input.text}]:[]),{id:'ai-'+entry.input.id,origin:'ai',body:'A precise explanation.',provenance:{source:'site-agent'}}]};server.archive.threads=[row];server.requests=[request];entry.resolve({request,thread:row});};
 return {...f,$,api,book,calls,pending,storage,notices,dismissals,quote,thread,settle,get controller(){return controller;},remount(){controller.dispose();controller=mount();},dispose(){controller.dispose();},setOwner(value){currentOwner=value;},session(){f.document.dispatchEvent(new Event('reader:session-changed'));},set server(v){server=v;},get server(){return server;},get records(){return records;}};
}
test.afterEach(()=>requestUiRoute('en'));
test('opening an annotation takes keyboard focus and Escape returns to its visible opener',async()=>{
 const f=setup({held:true});try{
  await tick();const origin=f.document.createElement('button');f.document.body.append(origin);origin.focus();f.controller.openThread(f.thread.id,origin);
  const close=f.$('.reader-annotation-close');assert.ok(f.document.activeElement===close,'the hidden passage toolbar must hand focus into the opened card');
  const area=f.$('textarea');area.value='Keep my unfinished thought';area.dispatchEvent(new Event('input'));area.focus();await f.controller.refresh();assert.ok(f.document.activeElement===area,'background refresh preserves the focused editor');
  const escape=new Event('keydown',{cancelable:true});Object.assign(escape,{key:'Escape'});area.dispatchEvent(escape);f.$('.reader-annotation-card').dispatchEvent(escape);
  assert.equal(f.$('.reader-annotation-card').hidden,true);assert.ok(f.document.activeElement===origin);assert.equal(area.value,'Keep my unfinished thought');
 }finally{f.dispose();}
});
test('an annotation made inert by the mobile chat cannot intercept its Escape key',async()=>{
 const f=setup({held:true});try{
  await tick();f.controller.openThread(f.thread.id);const card=f.$('.reader-annotation-card');card.inert=true;
  const escape=new Event('keydown',{cancelable:true});Object.assign(escape,{key:'Escape'});f.document.dispatchEvent(escape);
  assert.equal(escape.defaultPrevented,false);assert.equal(card.hidden,false,'the hidden underlying task must retain its editor');
 }finally{f.dispose();}
});
test('closing annotations skips hidden toolbar openers and returns to the current margin entry',async()=>{
 const f=setup({held:true});try{
  await tick();const toolbar=f.document.createElement('div'),origin=f.document.createElement('button');toolbar.id='paragraph-tools';toolbar.append(origin);f.document.body.append(toolbar);origin.focus();
  f.controller.openThread(f.thread.id,origin);toolbar.setAttribute('hidden','');f.$('.reader-annotation-close').focus();f.$('.reader-annotation-close').dispatchEvent(new Event('click'));
  const summary=f.$('[data-annotation-thread="'+f.thread.id+'"]');assert.ok(summary);assert.ok(f.document.activeElement===summary,'a hidden toolbar cannot be used as the return target');
  f.controller.openThread(f.thread.id,origin);summary.remove();f.$('.reader-annotation-close').focus();f.$('.reader-annotation-close').dispatchEvent(new Event('click'));
  assert.ok(f.document.activeElement===f.$('#book-page'),'the book is the final fallback when both openers are unavailable');
 }finally{f.dispose();}
});
test('a delayed annotation opening does not take focus from a newer editor',async()=>{
 const waiting=gate(),f=setup({readGate:waiting.promise});try{
  const origin=f.document.createElement('button'),editor=f.document.createElement('textarea');f.document.body.append(origin,editor);origin.focus();
  const opening=f.controller.openHighlight({...selection(),id:'saved-mark'},origin);editor.value='A newer thought';editor.focus();waiting.resolve();await opening;
  assert.ok(f.document.activeElement===editor,'later typing owns focus even when the annotation finishes loading');assert.equal(editor.value,'A newer thought');
 }finally{f.dispose();}
});
test('saved annotations have summaries and hiding persists without altering text or generating',async()=>{
 const f=setup({held:true});try{await tick();const summary=f.$('.reader-annotation-summary');assert.ok(summary);assert.match(summary.textContent,/An explanation/);const toggle=f.$('#reader-annotations-toggle');assert.equal(toggle.getAttribute('aria-pressed'),'true');toggle.dispatchEvent(new Event('click'));assert.equal(toggle.getAttribute('aria-pressed'),'false');assert.equal(summary.hidden,true);assert.equal(f.$('#p1').textContent,'Read this first.');assert.equal(f.calls.filter(c=>c.input).length,0);f.remount();await tick();assert.equal(f.$('#reader-annotations-toggle').getAttribute('aria-pressed'),'false');}finally{f.dispose();}
});
test('opening a saved mark uses the annotation card without requesting a model',async()=>{
 const f=setup();try{await tick();await f.controller.openHighlight({...selection(),id:'saved-mark'});assert.equal(f.$('.reader-annotation-card').hidden,false);assert.equal(f.$('.reader-annotation-source blockquote').textContent,'this');assert.ok(f.$('.reader-annotation-save-note'));assert.equal(f.calls.filter(c=>c.input).length,0);}finally{f.dispose();}
});
test('long saved marks support personal thoughts while retaining the smaller AI limit',async()=>{
 const f=setup();try{await tick();const text='a'.repeat(2500);f.book.sections[0].paragraphs[0].original=text;const mark={...selection(),id:'long-mark',parts:[{passageId:'p1',language:'en',variant:'interpretive',start:0,end:text.length,text}]};await f.controller.openHighlight(mark);assert.equal(f.$('.reader-annotation-card').hidden,false);assert.equal(f.$('.reader-annotation-source blockquote').textContent,text);assert.equal(f.$('.reader-annotation-explain').disabled,true);f.$('textarea').value='My own thought about a longer selection';f.$('textarea').dispatchEvent(new Event('input'));assert.equal(f.$('.reader-annotation-save-note').disabled,false);f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();assert.equal(f.calls.find(c=>c.url==='/api/comments').input.quote,text);assert.equal(f.pending.length,0);}finally{f.dispose();}
});
test('unavailable browser storage never dispatches a personal save without a durable retry',async()=>{
 const f=setup({deniedStorage:true});try{await tick();await f.controller.openHighlight({...selection(),id:'saved-mark'});f.$('textarea').value='Keep this thought';f.$('textarea').dispatchEvent(new Event('input'));f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();assert.equal(f.calls.filter(c=>c.url==='/api/comments').length,0);assert.equal(f.$('textarea').value,'Keep this thought');assert.match(f.$('.reader-annotation-status').textContent,/browser|draft/i);}finally{f.dispose();}
});
test('answered questions stay cleared after reopening and remounting an annotation',async()=>{
 for(const markOnly of [false,true]){const f=setup({held:!markOnly});try{await tick();if(markOnly)await f.controller.openHighlight({...selection(),id:'saved-mark'});else f.controller.openThread('thread-a');const area=f.$('textarea');area.value='What does this mean?';area.dispatchEvent(new Event('input'));if(markOnly)f.$('.reader-annotation-explain').dispatchEvent(new Event('click'));else f.$('form').dispatchEvent(new Event('submit',{cancelable:true}));await tick();assert.equal(f.pending.length,1);const id=f.pending[0].input.threadId;f.settle(f.pending[0]);await tick();await tick();assert.equal(area.value,'');f.$('.reader-annotation-close').dispatchEvent(new Event('click'));f.controller.openThread(id);assert.equal(area.value,'');f.remount();await tick();f.controller.openThread(id);assert.equal(f.$('textarea').value,'');}finally{f.dispose();}}
});
test('cold reads resolve existing explanations before opening a saved selection',async()=>{
 const reading=gate(),f=setup({held:true,readGate:reading.promise});try{f.thread.highlightId='saved-mark';const opening=f.controller.openHighlight({...selection(),id:'saved-mark'});await tick();assert.equal(f.$('.reader-annotation-card').hidden,true);reading.resolve();await opening;assert.match(f.$('.reader-annotation-messages').textContent,/An explanation/);assert.equal(f.calls.filter(c=>c.input).length,0);}finally{reading.resolve();f.dispose();}
});
test('own thoughts retry the same id after a lost receipt and preserve a newer draft',async()=>{
 const f=setup({commentReplies:[Error('lost receipt')]});try{await tick();await f.controller.openHighlight({...selection(),id:'saved-mark'});const area=f.$('textarea'),save=f.$('.reader-annotation-save-note');area.value='My own explanation.';area.dispatchEvent(new Event('input'));save.dispatchEvent(new Event('click'));await tick();const first=f.calls.find(c=>c.url==='/api/comments').input;assert.equal(first.text,'My own explanation.');assert.equal(first.quote,'this');assert.equal(f.pending.length,0);area.value='A later thought';area.dispatchEvent(new Event('input'));save.dispatchEvent(new Event('click'));await tick();assert.deepEqual(f.calls.filter(c=>c.url==='/api/comments')[1].input,first);assert.equal(area.value,'A later thought');assert.match(f.$('.reader-annotation-messages').textContent,/My own explanation/);assert.match(f.$('.reader-annotation-messages').textContent,/Mine/);assert.equal(f.pending.length,0);}finally{f.dispose();}
});
test('unconfirmed personal notes survive remount and opening does not submit them',async()=>{
 const f=setup({commentReplies:[Error('lost receipt')]});try{await tick();const mark={...selection(),id:'saved-mark'};await f.controller.openHighlight(mark);f.$('textarea').value='Keep the original request';f.$('textarea').dispatchEvent(new Event('input'));f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();const first=f.calls.find(c=>c.url==='/api/comments').input;f.remount();await tick();await f.controller.openHighlight(mark);assert.equal(f.calls.filter(c=>c.url==='/api/comments').length,1);f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();assert.deepEqual(f.calls.filter(c=>c.url==='/api/comments')[1].input,first);}finally{f.dispose();}
});
test('chapter changes during a pending personal save cannot disable later annotations',async()=>{
 const saving=gate(),f=setup({commentReplies:[input=>saving.promise.then(()=>({...input,origin:'user'}))]});try{await tick();await f.controller.openHighlight({...selection(),id:'saved-mark'});f.$('textarea').value='A pending thought';f.$('textarea').dispatchEvent(new Event('input'));f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();const event=new Event('reader:chapter');Object.defineProperty(event,'detail',{value:{chapterId:'ch02'}});f.document.dispatchEvent(event);saving.resolve();await tick();await f.controller.openHighlight({...selection(),id:'another-mark'});f.$('textarea').value='Another thought';f.$('textarea').dispatchEvent(new Event('input'));assert.equal(f.$('.reader-annotation-save-note').disabled,false);f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();assert.equal(f.calls.filter(c=>c.url==='/api/comments').length,2);}finally{f.dispose();}
});
test('a personal note receipt preserves active IME composition',async()=>{
 const saving=gate(),f=setup({commentReplies:[input=>saving.promise.then(()=>({...input,origin:'user'}))]});try{await tick();await f.controller.openHighlight({...selection(),id:'saved-mark'});const area=f.$('textarea');area.value='Still composing';area.dispatchEvent(new Event('input'));f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();area.dispatchEvent(new Event('compositionstart'));saving.resolve();await tick();assert.equal(area.value,'Still composing');assert.equal(f.$('textarea'),area);area.dispatchEvent(new Event('compositionend'));}finally{f.dispose();}
});
test('several annotations on one paragraph stay reachable in the narrow detail card',async()=>{
 const f=setup({held:true});try{f.server.archive.threads.push({...structuredClone(f.thread),id:'second-note',messages:[{id:'second-ai',origin:'ai',body:'A second explanation.',provenance:{source:'external-agent'}}]});await f.controller.refresh();f.win.innerWidth=390;f.$('.reader-annotation-summary').dispatchEvent(new Event('click'));assert.equal(f.$('.reader-annotation-next').hidden,false);f.$('.reader-annotation-next').dispatchEvent(new Event('click'));assert.match(f.$('.reader-annotation-messages').textContent,/A second explanation/);assert.equal(f.$('.reader-annotation-card').dataset.placement,'fullpage');assert.equal(f.$('.reader-annotation-card').parentElement,f.document.body);}finally{f.dispose();}
});
test('pre-generated notes are read-only until an explicit request and locale preserves the physical editor',async()=>{
 const f=setup({held:true});try{await tick();assert.equal(f.dismissals.length,0);f.$('.reader-annotation-indicator').dispatchEvent(new Event('click'));assert.deepEqual(f.dismissals,[{preserveSelection:true}]);const area=f.$('textarea'),card=f.$('.reader-annotation-card');assert.equal(card.hidden,false);assert.equal(f.$('.reader-annotation-summary-author').textContent,'AI');assert.match(card.textContent,/Synthetic Agent/);assert.match(card.textContent,/<script>/);assert.equal(card.querySelector('script'),null);assert.equal(card.querySelector('a'),null);area.value='未完成的自己的问题';area.dispatchEvent(new Event('input'));area.focus();area.dispatchEvent(new Event('compositionstart'));for(const code of ['zh-Hans','zh-Hant','ja','en']){await requestUiRoute(code);assert.equal(f.$('textarea'),area);assert.equal(area.value,'未完成的自己的问题');assert.equal(f.document.activeElement,area);assert.equal(f.$('.reader-annotation-summary-author').textContent,'AI');assert.equal(f.$('.reader-annotation-close').textContent,'← '+text('chat.back'));assert.equal(area.getAttribute('aria-label'),text('reader.annotation.replyLabel'));}area.dispatchEvent(new Event('compositionend'));assert.equal(f.calls.filter(c=>c.input).length,0);assert.equal(f.$('#p1').textContent,'Read this first.');}finally{f.dispose();}
});
test('unknown initial delivery survives reload and retries the exact tuple without a fake user message',async()=>{
 const f=setup();try{await tick();const first=f.controller.annotate();await tick();assert.equal(f.pending.length,1);assert.equal(f.pending[0].input.highlightId,'canonical-highlight');assert.equal(Object.hasOwn(f.pending[0].input,'text'),false);const input=structuredClone(f.pending[0].input);f.pending[0].reject(Error('connection lost'));await first;assert.equal([...f.storage.keys()].filter(k=>k.includes('pending')).length,1);f.remount();await tick();assert.equal(f.pending.length,1,'mount never generates');await f.controller.annotate();assert.equal(f.pending.length,1,'new action cannot bypass uncertain request');const recover=f.$('#highlight-status').querySelector('button');assert.ok(recover);recover.dispatchEvent(new Event('click'));await tick();f.$('.reader-annotation-actions').children[0].dispatchEvent(new Event('click'));await tick();assert.equal(f.pending.length,2);assert.deepEqual(f.pending[1].input,input);f.settle(f.pending[1]);await tick();await tick();assert.equal([...f.storage.keys()].filter(k=>k.includes('pending')).length,0);assert.equal(f.server.archive.threads[0].messages.some(m=>m.origin==='user'),false);}finally{f.dispose();}
});
test('late answer preserves a newer draft and follow-up retains actual submitted words',async()=>{
 const f=setup({held:true});try{await tick();f.$('.reader-annotation-indicator').dispatchEvent(new Event('click'));const area=f.$('textarea'),form=f.$('form');area.value='What does this mean?';area.dispatchEvent(new Event('input'));form.dispatchEvent(new Event('submit',{cancelable:true}));await tick();assert.equal(f.pending.length,1);assert.equal(f.pending[0].input.text,'What does this mean?');area.value='A newer draft';area.dispatchEvent(new Event('input'));f.settle(f.pending[0]);await tick();await tick();assert.equal(f.$('textarea'),area);assert.equal(area.value,'A newer draft');assert.equal(f.server.archive.threads[0].messages[0].body,'What does this mean?');}finally{f.dispose();}
});
test('owner ABA and a disposed late response cannot paint or write the replacement owner',async()=>{
 const f=setup();try{await tick();const work=f.controller.annotate();await tick();f.setOwner('owner-b');f.session();f.setOwner('owner-a');f.session();const before=[...f.storage];f.settle(f.pending[0]);await work;assert.equal(f.$('.reader-annotation-card'),null);assert.deepEqual([...f.storage],before);await f.controller.refresh();assert.equal(f.pending.length,1);const g=f.controller.annotate();await tick();assert.equal(f.pending.length,1,'existing receipt reconciles or opens existing AI without new generation');await g;}finally{f.dispose();}
});
test('known running request can be cancelled while its original POST is unresolved; close alone never cancels',async()=>{
 const f=setup();try{await tick();const work=f.controller.annotate();await tick();const input=f.pending[0].input;f.server.requests=[{id:input.id,threadId:input.threadId,status:'running'}];await f.controller.refresh();const card=f.$('.reader-annotation-card');f.$('.reader-annotation-close').dispatchEvent(new Event('click'));assert.equal(card.hidden,true);assert.equal(f.calls.some(c=>c.url.endsWith('/cancel')),false);const recover=f.controller.annotate();await recover;f.$('#highlight-status').querySelector('button').dispatchEvent(new Event('click'));await tick();const cancel=f.$('.reader-annotation-actions').children[1];assert.equal(cancel.hidden,false);cancel.dispatchEvent(new Event('click'));await tick();assert.equal(f.calls.filter(c=>c.url.endsWith('/cancel')).length,1);f.pending[0].resolve({request:f.server.requests[0]});await work;assert.equal([...f.storage.keys()].filter(k=>k.includes('pending')).length,0);}finally{f.dispose();}
});

test('source changes cannot hide the exact-ID retry for an uncertain request',async()=>{
 const f=setup();try{await tick();const work=f.controller.annotate();await tick();const old=structuredClone(f.pending[0].input);f.pending[0].reject(Error('lost acknowledgement'));await work;f.book.sections[0].paragraphs[0].original='Read that first.';await f.controller.refresh();const retry=f.$('.reader-annotation-actions').children[0];assert.equal(retry.hidden,false);retry.dispatchEvent(new Event('click'));await tick();assert.deepEqual(f.pending[1].input,old);f.pending[1].reject(Object.assign(Error('new source rejects original tuple'),{status:422}));await tick();await tick();assert.equal([...f.storage.keys()].filter(k=>k.includes('pending')).length,0);}finally{f.dispose();}
});
test('unreadable or unwritable outboxes do not dispatch paid generation or silently overwrite corrupt bytes',async()=>{
 for(const corrupt of [false,true]){const storage=new Map();if(corrupt)storage.set('marginalia-annotation-pending-v1|'+JSON.stringify(['owner-a',readingBook.bookId,readingBook.contentVersion]),'{corrupt');const f=setup({storage,brokenStorage:true});try{await tick();await f.controller.annotate();assert.equal(f.pending.length,0);assert.ok(f.notices.some(row=>row[1]?.id==='reader.annotation.requestStorage'));if(corrupt)assert.equal([...storage.values()][0],'{corrupt');}finally{f.dispose();}}
});
test('annotation billing refusal keeps selected words and offers billing without an uncertain saved request',async()=>{
 for(const error of [Object.assign(Error('Internal credit failure'),{status:402,preSubmit:true}),Object.assign(Error('Internal consent event'),{code:'BILLING_CONSENT_CANCELLED',status:409,preSubmit:true})]){
  const f=setup();try{await tick();const work=f.controller.annotate();await tick();f.pending[0].reject(error);await work;
   const card=f.$('.reader-annotation-card');assert.equal(card.hidden,false);assert.equal(f.$('.reader-annotation-source blockquote').textContent,'this');
   assert.match(f.$('.reader-annotation-status').textContent,error.status===402?/Not enough reading points/:/cancelled.*No reading points/i);assert.doesNotMatch(card.textContent,/selected words changed|result is not confirmed|Internal/i);
   assert.equal([...f.storage.keys()].filter(k=>k.includes('pending')).length,0);
   const link=f.$('.reader-annotation-billing-link');assert.equal(!!link,error.status===402);
   assert.equal(f.$('.reader-annotation-actions').children[0].hidden,false,'a new explicit request remains available');assert.equal(f.$('.reader-annotation-actions').children[2].hidden,true,'there is no saved thread to delete');
   if(error.status===402){assert.equal(link.href,'/billing');await requestUiRoute('ja');assert.match(f.$('.reader-annotation-status').textContent,/ポイントが不足/);assert.equal(link.href,'/billing');await requestUiRoute('en');}
  }finally{f.dispose();}
 }
});

test('same-chapter rerender and focused resize preserve the physical editor outside the reading flow',async()=>{
 const f=setup({held:true});try{await tick();f.$('.reader-annotation-indicator').dispatchEvent(new Event('click'));const card=f.$('.reader-annotation-card'),area=f.$('textarea');assert.equal(card.dataset.placement,'fullpage');area.value='Retain while resizing';area.focus();f.win.innerWidth=390;f.win.dispatchEvent(new Event('resize'));assert.equal(card.dataset.placement,'fullpage');assert.equal(card.parentElement,f.document.body);f.document.activeElement=f.document.body;card.dispatchEvent(new Event('focusout'));f.win.flushFrames();assert.equal(card.dataset.placement,'fullpage');assert.equal(f.$('textarea'),area);assert.equal(area.value,'Retain while resizing');const event=new Event('reader:chapter');Object.defineProperty(event,'detail',{value:{chapterId:'ch01'}});f.document.dispatchEvent(event);await tick();assert.equal(card.hidden,false);assert.equal(f.calls.filter(c=>c.input).length,0);}finally{f.dispose();}
});

test('a failed read-only annotation module load offers an explicit full reload without another module URL',async()=>{
 const f=fixture('<body><div id="chapter-text"></div><button id="show-highlight"></button><button id="annotate-selection"></button><p id="highlight-status"></p></body>');let loads=0,reloads=0;f.document.getSelection=()=>null;f.win.location={reload:()=>reloads++};const controller=mountReaderHighlights({document:f.document,getRecords:()=>({highlights:[]}),signedIn:()=>true,available:()=>true,selectionMatches:()=>false,api:()=>assert.fail('load error cannot create API work'),onSelect(){},onNote(){},onChange(){},announce(){},loginUrl:()=>'/library',loadAnnotationModule:async()=>{loads++;throw Error('module failed');}});try{f.document.dispatchEvent(new Event('reader:ready'));await tick();assert.equal(loads,1);assert.equal(f.document.body.dataset.annotationsState,'error');assert.ok(f.document.getElementById('highlight-status').querySelector('button'));f.document.getElementById('annotate-selection').dispatchEvent(new Event('click'));await tick();assert.equal(loads,1);const reload=f.document.getElementById('highlight-status').querySelector('button');assert.ok(reload);reload.dispatchEvent(new Event('click'));assert.equal(reloads,1);}finally{controller.unmount();}
});

test('cold bootstrap cannot generate for a changed selection or an owner ABA after the click',async()=>{
 for(const invalidation of ['selection','session','none']){const f=setup();f.dispose();await tick();const loading=gate();f.document.getSelection=()=>null;for(const id of ['show-highlight','annotate-selection']){const node=f.document.createElement('button');node.id=id;f.document.body.append(node);}const control=mountReaderHighlights({document:f.document,getRecords:()=>({highlights:[]}),signedIn:()=>true,available:()=>true,selectionMatches:()=>false,api:f.api,onSelect(){},onNote(){},onChange(){},announce(){},loginUrl:()=>'/library',loadAnnotationModule:()=>loading.promise});try{control.updateTools(selection());f.document.getElementById('annotate-selection').dispatchEvent(new Event('click'));if(invalidation==='selection')control.updateTools({...selection(),parts:[{passageId:'p2',language:'en',variant:'interpretive',start:5,end:9,text:'your'}]});else if(invalidation==='session')f.session();loading.resolve({mountReaderAnnotations});await tick();await tick();assert.equal(f.calls.filter(c=>c.input).length,invalidation==='none'?2:0,'A click must retain its valid target or discard an obsolete import');if(invalidation==='none')assert.equal(f.pending[0].input.quote.parts[0].passageId,'p1');}finally{control.unmount();for(const entry of f.pending)entry.reject(Error('test cleanup'));await tick();}}
});

test('Escape in a foreground chat leaves the underlying annotation intact',async()=>{
 const f=setup({held:true});try{
  await tick();f.controller.openThread(f.thread.id);const card=f.$('.reader-annotation-card');assert.equal(card.hidden,false);
  const dialog=f.document.createElement('dialog'),input=f.document.createElement('textarea');dialog.setAttribute('open','');dialog.open=true;dialog.append(input);f.document.body.append(dialog);
  const event=new Event('keydown',{cancelable:true});Object.assign(event,{key:'Escape'});Object.defineProperty(event,'target',{value:input});f.document.dispatchEvent(event);
  assert.equal(card.hidden,false);assert.equal(event.defaultPrevented,false);
 }finally{f.dispose();}
});

test('an explanation remains an independent full-page chat across viewport changes',async()=>{
 const f=setup({held:true});try{
  await tick();f.controller.openThread(f.thread.id);const card=f.$('#reader-annotation-card'),area=f.$('textarea');area.value='An unsent thought';area.dispatchEvent(new Event('input'));
  assert.equal(card.getAttribute('aria-modal'),'true');assert.equal(card.dataset.placement,'fullpage');assert.equal(f.$('#book-page').inert,true);
  for(const width of [390,1440]){f.win.innerWidth=width;f.win.dispatchEvent(new Event('resize'));assert.equal(card.parentElement,f.document.body);assert.equal(card.dataset.placement,'fullpage');assert.equal(area.value,'An unsent thought');}
  area.focus();card.dispatchEvent(Object.assign(new Event('keydown',{cancelable:true}),{key:'Escape'}));assert.equal(card.hidden,true);assert.equal(f.$('#book-page').inert,false);assert.equal(area.value,'An unsent thought');
  f.controller.openThread(f.thread.id);assert.equal(f.$('textarea'),area);assert.equal(area.value,'An unsent thought');f.session();assert.equal(card.isConnected,false);
 }finally{f.dispose();}
});

test('an explanation citation closes once before same-chapter navigation and fences the source jump',async()=>{
 const f=setup({held:true});try{
  await tick();let state={},backs=0,jumped=null;
  f.win.history={get state(){return state;},pushState(next){state=next;},replaceState(next){state=next;},back(){backs++;state={};f.win.dispatchEvent(new Event('popstate'));}};
  const target='/read?book='+encodeURIComponent(f.book.bookId)+'&passage=p2';f.thread.messages[0].body='Read [the source]('+target+').';f.thread.messages[0].sourceRefs=[{passageId:'p2',quote:'Keep your own question.',layer:'original'}];
  await f.controller.refresh();f.win.marginaliaReader.goToPassage=async(passageId,options)=>{assert.equal(f.$('#reader-annotation-card').hidden,true);assert.equal(options.validate(),true);jumped=passageId;};
  f.controller.openThread(f.thread.id);const link=f.$('.reader-annotation-messages a');assert.ok(link);link.dispatchEvent(new Event('click',{cancelable:true}));await tick();assert.equal(jumped,'p2');assert.equal(backs,1);assert.equal(f.$('#book-page').inert,false);
 }finally{f.dispose();}
});

for (const outcome of ['success', 'failure']) test('late note '+outcome+' stays with its original annotation and preserves another draft', async()=>{
 const saving=gate(),f=setup({held:true,commentReplies:[input=>saving.promise.then(()=>({...input,origin:'user'}))]});
 try {
  f.server.archive.threads.push({...structuredClone(f.thread),id:'thread-b',quote:readingChatQuoteFromExcerpt({...selection(),parts:[{...selection().parts[0],start:0,end:4,text:'Read'}]},f.book)});
  await f.controller.refresh();f.controller.openThread('thread-a');
  const area=f.$('textarea'),save=f.$('.reader-annotation-save-note'),status=f.$('.reader-annotation-status');
  area.value='Original note A';area.dispatchEvent(new Event('input'));save.dispatchEvent(new Event('click'));await tick();
  const first=structuredClone(f.calls.find(c=>c.url==='/api/comments').input);
  f.controller.openThread('thread-b');area.value='New draft B';area.dispatchEvent(new Event('input'));
  const statusB=status.textContent;
  if(outcome==='success')saving.resolve();else saving.reject(Error('lost A receipt'));
  await tick();await tick();
  assert.equal(area.value,'New draft B');assert.equal(status.textContent,statusB,'A result must not label B as saved or unconfirmed');
  assert.equal(save.disabled,false);assert.equal(f.calls.filter(c=>c.url==='/api/comments').length,1);
  f.controller.openThread('thread-a');
  if(outcome==='failure') {
   assert.equal(status.textContent,text('reader.annotation.noteUnconfirmed'));
   save.dispatchEvent(new Event('click'));await tick();
   assert.deepEqual(f.calls.filter(c=>c.url==='/api/comments')[1].input,first,'reopening A retries A exact input');
  }
  assert.match(f.$('.reader-annotation-messages').textContent,/Original note A/);
  f.controller.openThread('thread-b');assert.equal(area.value,'New draft B');
  assert.doesNotMatch(f.$('.reader-annotation-messages').textContent,/Original note A/);
 } finally {f.dispose();}
});

test('finishing a different annotation keeps the current empty pending note retryable',async()=>{
 const saving=gate(),f=setup({held:true,commentReplies:[Error('lost B receipt'),input=>saving.promise.then(()=>({...input,origin:'user'}))]});
 try {
  f.server.archive.threads.push({...structuredClone(f.thread),id:'thread-b',quote:readingChatQuoteFromExcerpt({...selection(),parts:[{...selection().parts[0],start:0,end:4,text:'Read'}]},f.book)});await f.controller.refresh();
  const area=f.$('textarea'),save=f.$('.reader-annotation-save-note');
  f.controller.openThread('thread-b');area.value='Pending note B';area.dispatchEvent(new Event('input'));save.dispatchEvent(new Event('click'));await tick();
  const firstB=structuredClone(f.calls.find(c=>c.url==='/api/comments').input);
  area.value='';area.dispatchEvent(new Event('input'));
  f.controller.openThread('thread-a');area.value='Note A';area.dispatchEvent(new Event('input'));save.dispatchEvent(new Event('click'));await tick();
  f.controller.openThread('thread-b');area.value='';area.dispatchEvent(new Event('input'));saving.resolve();await tick();await tick();
  assert.equal(save.disabled,false,'current B pending input remains retryable even with an empty editor');
  save.dispatchEvent(new Event('click'));await tick();
  assert.deepEqual(f.calls.filter(c=>c.url==='/api/comments')[2].input,firstB);
 } finally {f.dispose();}
});

test('reopening the annotation being saved restores its own in-flight notice',async()=>{
 const saving=gate(),f=setup({held:true,commentReplies:[input=>saving.promise.then(()=>({...input,origin:'user'}))]});
 try {
  f.server.archive.threads.push({...structuredClone(f.thread),id:'thread-b',quote:readingChatQuoteFromExcerpt({...selection(),parts:[{...selection().parts[0],start:0,end:4,text:'Read'}]},f.book)});await f.controller.refresh();f.controller.openThread('thread-a');
  const area=f.$('textarea'),status=f.$('.reader-annotation-status');
  area.value='Still saving A';area.dispatchEvent(new Event('input'));f.$('.reader-annotation-save-note').dispatchEvent(new Event('click'));await tick();
  f.controller.openThread('thread-b');assert.notEqual(status.textContent,text('reader.annotation.savingNote'));
  f.controller.openThread('thread-a');assert.equal(status.textContent,text('reader.annotation.savingNote'));
 } finally {saving.resolve();await tick();f.dispose();}
});

for (const variant of ['exact','newer-draft','wrong-id','wrong-text','wrong-passage']) test('fresh note readback before a late POST failure: '+variant,async()=>{
 const saving=gate(),f=setup({held:true,commentReplies:[()=>saving.promise]});
 try {
  await tick();f.controller.openThread('thread-a');
  const area=f.$('textarea'),save=f.$('.reader-annotation-save-note'),status=f.$('.reader-annotation-status');
  area.value='Confirmed original';area.dispatchEvent(new Event('input'));save.dispatchEvent(new Event('click'));await tick();
  const input=structuredClone(f.calls.find(c=>c.url==='/api/comments').input),receipt={...input,origin:'user'};
  if(variant==='wrong-id')receipt.id+='-different';
  if(variant==='wrong-text')receipt.text+=' different';
  if(variant==='wrong-passage')receipt.passageId='p2';
  if(variant==='newer-draft'){area.value='Keep my newer thought';area.dispatchEvent(new Event('input'));}
  f.records.comments.push(receipt);f.document.dispatchEvent(new Event('reader:records-updated'));await tick();await tick();
  saving.reject(Error('old POST lost its acknowledgement'));await tick();await tick();
  if(['exact','newer-draft'].includes(variant)){
   assert.equal(status.textContent,text('reader.annotation.savedNote'));
   assert.equal(area.value,variant==='exact'?'':'Keep my newer thought');
   assert.match(f.$('.reader-annotation-messages').textContent,/Confirmed original/);
   const pending=[...f.storage.values()].filter(v=>v.includes('Confirmed original')).map(v=>{try{return JSON.parse(v);}catch{return null;}}).filter(Boolean);
   assert.equal(pending.some(v=>Object.values(v.entries||{}).some(e=>e.pending?.id===input.id)),false);
   if(variant==='exact'){assert.equal(save.disabled,true);save.dispatchEvent(new Event('click'));await tick();assert.equal(f.calls.filter(c=>c.url==='/api/comments').length,1);}
  }else{
   assert.equal(status.textContent,text('reader.annotation.noteUnconfirmed'));
   save.dispatchEvent(new Event('click'));await tick();
   assert.deepEqual(f.calls.filter(c=>c.url==='/api/comments')[1].input,input,'an unrelated readback must not acknowledge the original tuple');
  }
 }finally{f.dispose();}
});

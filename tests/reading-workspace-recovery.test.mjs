import test from 'node:test';import assert from 'node:assert/strict';
import {fixture,Element} from './annotation-dom-fixture.mjs';
import {requestUiRoute} from '../app/ui-locale.mjs';
const {mountReadingWorkspace}=await import(process.env.WORKSPACE_TEST_MODULE||'../app/reading-workspace.mjs');
const tick=()=>new Promise(r=>setTimeout(r,0));
const key=id=>JSON.stringify(['b','comment',id]);
function setup({getSession=()=>({user:{id:'owner'}}),getOwner=()=> 'owner:1',savedRevision=0,stored,post,get,retryEntry,initialMeta,books=[{bookId:'b',title:'Book'}],url='https://leafhour.com/library?workspace=notes',narrow=false}={}){
 const {document,win}=fixture('<body><main></main></body>');Object.defineProperties(Element.prototype,{href:{configurable:true,get(){return this.getAttribute('href')||'';},set(value){this.setAttribute('href',value);}},firstChild:{configurable:true,get(){return this.childNodes[0];}},lastChild:{configurable:true,get(){return this.childNodes.at(-1);}}});
 win.matchMedia=()=>({matches:narrow});
 win.location=new URL(url);win.history={state:{},replaceState(state,_title,url){this.state=state;win.location=new URL(url,win.location);},pushState(state,title,url){this.replaceState(state,title,url);}};
 const entries=new Map(stored||[]),storage={get length(){return entries.size;},key:i=>[...entries.keys()][i],getItem:k=>entries.get(k)||null,setItem:(k,v)=>entries.set(k,v),removeItem:k=>entries.delete(k)};
 let meta={revision:0,topics:[{id:'topic',name:'Topic'}],recordStates:{},candidates:[],relations:[],capabilities:{generation:true},...initialMeta};const calls=[];
 const api=async(path,body)=>{calls.push({path,body});if(body)return post?.(path,body,{get meta(){return meta;},set meta(v){meta=v;}})||meta;const override=get?.(path);if(override!==undefined)return override;if(path==='/api/library/reflections')return {items:[]};if(path.includes('/reading-summary?'))return {month:new URL(path,'https://leafhour.com').searchParams.get('month'),days:[],books:[],durationSeconds:0,allTime:{durationSeconds:0}};if(path.includes('/notebook?'))return {books:[{bookId:'b',title:'Book'}],entries:[{book:{bookId:'b',title:'Book'},records:{bookId:'b',contentVersion:'v',comments:[{id:'one',origin:'user',text:'Saved',revision:savedRevision,contentVersion:'v',createdAt:'2026-10-29T00:00:00Z',passageId:'p'},{id:'two',origin:'user',text:'Other',revision:0,createdAt:'2026-10-28T00:00:00Z',passageId:'p'}],questions:[],highlights:[]}}],failed:[],completed:1,total:1,nextCursor:null};return meta;};
 let bookReads=0;const root=document.querySelector('main'),controller=mountReadingWorkspace({root,document,window:win,storage,api,retryEntry,getSession,getOwner,getBooks:()=>{bookReads++;return books;},openAuth(){}});controller.update();
 return {root,controller,calls,entries,storage,document,win,bookReads:()=>bookReads};
}
const input=(node,value)=>{node.value=value;node.dispatchEvent(new Event('input'));};const click=node=>node.dispatchEvent(new Event('click'));const draftKey='marginalia-workspace-draft:owner:'+encodeURIComponent(key('one'));
test('initial workspace request shows the shared arrival instead of an empty notebook',async()=>{
 let release;const gate=new Promise(r=>release=r),env=setup({get:path=>path.includes('notebook-workspace')?gate:undefined});
 try{
  const arrival=env.root.querySelector('[data-reading-arrival]');assert.ok(arrival);assert.equal(arrival.hidden,false);
  assert.equal(env.root.querySelector('.rw-notebook').hidden,true);assert.equal(env.root.getAttribute('aria-busy'),'true');
  release({revision:0,topics:[],recordStates:{},candidates:[],relations:[],capabilities:{}});await tick();
  assert.equal(arrival.hidden,true);assert.equal(env.root.querySelector('.rw-notebook').hidden,false);assert.equal(env.root.getAttribute('aria-busy'),'false');
 }finally{release({});env.controller.dispose();}
});
test('a failed initial workspace load exposes retry without a false empty collection',async()=>{
 let fail=true;const env=setup({get:path=>fail&&path.includes('notebook-workspace')?Promise.reject(Error('Unavailable')):undefined});
 try{await tick();assert.equal(env.root.querySelector('.rw-notebook').hidden,true);assert.equal(env.root.querySelector('[data-reading-arrival]').hidden,true);assert.equal(env.root.children[2].hidden,false);fail=false;click(env.root.children[2]);await tick();assert.equal(env.root.querySelector('.rw-notebook').hidden,false);}finally{env.controller.dispose();}
});
test('background refresh retains loaded notes and the in-progress editor',async()=>{
 let hold=false,release;const gate=new Promise(r=>release=r),env=setup({get:path=>hold&&path.includes('notebook-workspace')?gate:undefined});
 try{await tick();const editor=env.root.querySelector('.rw-editor');input(editor,'Unsubmitted draft');editor.focus();hold=true;env.controller.update();assert.equal(env.root.querySelector('.rw-notebook').hidden,false);assert.equal(env.root.querySelector('[data-reading-arrival]').hidden,true);assert.ok(env.root.querySelector('.rw-editor')===editor,'editor node is preserved');release({revision:0,topics:[{id:'topic',name:'Topic'}],recordStates:{},candidates:[],relations:[],capabilities:{}});await tick();assert.ok(env.root.querySelector('.rw-editor')===editor,'editor node is preserved');assert.ok(env.document.activeElement===editor,'editor focus is preserved');assert.equal(editor.value,'Unsubmitted draft');}finally{release({});env.controller.dispose();}
});
test('note detail exposes the exact source and updates older editions without replacing the draft',async()=>{
 let edition='v';
 const env=setup({
  narrow:true,
  url:'https://leafhour.com/library?workspace=notes&ui=en',
  get:path=>{
   if(!path.includes('/notebook?'))return;
   const book={bookId:'b',title:'Book',contentVersion:edition};
   const comments=[
    {id:'one',origin:'user',text:'First thought',passageId:'p',contentVersion:'v',createdAt:'2026-10-29T00:00:00Z'},
    {id:'two',origin:'user',text:'Second thought',quote:'Quoted words',passageId:'p',contentVersion:'v',createdAt:'2026-10-28T00:00:00Z'}
   ];
   return {books:[book],entries:[{book,records:{bookId:'b',contentVersion:'v',comments}}],failed:[],completed:1,total:1,nextCursor:null};
  }
 });
 try{
  await tick();
  click(env.root.querySelectorAll('.rw-note-pick')[1]);
  const location=env.root.querySelector('.rw-note-source'),editor=env.root.querySelector('.rw-editor');
  const link=()=>location.querySelector('a');
  assert.equal(env.document.activeElement,env.root.querySelector('.rw-note-title'));
  assert.equal(new URL(link().href,env.win.location).searchParams.get('noteId'),'two');
  assert.equal(env.root.querySelector('.rw-quote').contains(link()),false);
  input(editor,'Draft words');
  editor.focus();
  edition='new';
  env.controller.update();
  await tick();
  const fallback=new URL(link().href,env.win.location);
  assert.equal(fallback.searchParams.get('book'),'b');
  assert.equal(fallback.searchParams.has('passage'),false);
  assert.equal(fallback.searchParams.has('noteId'),false);
  assert.ok(location.querySelector('.rw-small'));
  assert.equal(env.document.activeElement,editor);
  assert.equal(editor.value,'Draft words');
 }finally{env.controller.dispose();}
});
test('a failed initial notebook transport reports failure instead of leaving a loading message',async()=>{
 const env=setup({get:path=>path.includes('/notebook?')?Promise.reject(Error('Unavailable')):undefined});
 try{await tick();assert.equal(env.root.querySelector('.rw-notebook').hidden,true);assert.equal(env.root.querySelector('[data-reading-arrival]').hidden,true);assert.equal(env.root.querySelector('.rw-status').classList.contains('error'),true);assert.equal(env.root.children[2].hidden,false);}finally{env.controller.dispose();}
});
test('outer entry failure after an owner clear stops the arrival and retries the complete entry',async()=>{
 let retries=0;const env=setup({retryEntry:()=>{retries++;}});
 try{await tick();env.controller.clear();env.controller.failEntry();assert.equal(env.root.querySelector('[data-reading-arrival]').hidden,true);assert.equal(env.root.querySelector('.rw-status').classList.contains('error'),true);assert.equal(env.root.querySelector('.rw-notebook').hidden,true);assert.equal(env.root.children[2].hidden,false);click(env.root.children[2]);assert.equal(retries,1);}finally{env.controller.dispose();}
});
test('partial refresh retains loaded notes for the book whose request failed',async()=>{
 let partial=false;const env=setup({get:path=>partial&&path.includes('/notebook?')?{books:[{bookId:'c',title:'Other book'}],entries:[{book:{bookId:'c',title:'Other book'},records:{bookId:'c',contentVersion:'v',comments:[{id:'new',origin:'user',text:'New record',revision:0,createdAt:'2026-10-29T00:00:00Z',passageId:'p'}],questions:[],highlights:[]}}],failed:[{bookId:'b'}],completed:1,total:1,nextCursor:null}:undefined});
 try{await tick();const editor=env.root.querySelector('.rw-editor');input(editor,'Draft in unavailable book');partial=true;env.controller.update();await tick();assert.ok(env.root.querySelector('.rw-editor')===editor,'failed book remains readable');assert.equal(editor.value,'Draft in unavailable book');assert.equal(env.root.querySelectorAll('.rw-note-row').length,3);assert.equal(env.root.querySelector('.rw-status').classList.contains('error'),true);}finally{env.controller.dispose();}
});
test('delayed edit acknowledgement preserves post-dispatch words and rebases their draft',async()=>{let resolve;const env=setup({post:(path,body)=>path.endsWith('/edit')?new Promise(r=>resolve=()=>r({text:body.text,revision:1})):undefined});await tick();input(env.root.querySelector('.rw-editor'),'First');click(env.root.querySelector('.rw-editor-actions').querySelector('button'));input(env.root.querySelector('.rw-editor'),'First plus newer');resolve();await tick();assert.equal(env.root.querySelector('.rw-editor').value,'First plus newer');assert.equal(JSON.parse(env.entries.get(draftKey)).baseRevision,1);env.controller.dispose();});
test('restored stale draft never silently adopts a newer base revision',async()=>{const env=setup({savedRevision:2,stored:[[draftKey,JSON.stringify({text:'Old local words',baseRevision:0,contentVersion:'v'})]]});await tick();input(env.root.querySelector('.rw-editor'),'Still old');click(env.root.querySelector('.rw-editor-actions').querySelector('button'));await tick();assert.equal(env.calls.filter(c=>c.path.endsWith('/edit')).length,0);assert.equal(JSON.parse(env.entries.get(draftKey)).baseRevision,0);assert.ok(env.root.querySelector('.rw-draft-recovery'));env.controller.dispose();});
test('followup survives an unrelated topic acknowledgement and navigation',async()=>{const env=setup();await tick();input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Unfinished later thought');const topic=env.root.querySelector('.rw-topic-choices').querySelector('input');topic.checked=true;topic.dispatchEvent(new Event('change'));await tick();assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'Unfinished later thought');click(env.root.querySelectorAll('.rw-note-pick')[1]);click(env.root.querySelectorAll('.rw-note-pick')[0]);assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'Unfinished later thought');env.controller.dispose();});

test('hidden current note is excluded from semantic scope and changing filters resets consent',async()=>{const env=setup();await tick();const search=env.root.querySelector('.rw-tools').querySelector('input');input(search,'Other');const action=env.root.querySelector('.rw-analysis-actions').querySelectorAll('button')[0];click(action);const scope=env.root.querySelector('.rw-scope'),checks=scope.querySelector('.rw-scope-list').querySelectorAll('input');assert.equal(checks.length,1);assert.equal(checks[0].checked,false);const consent=scope.querySelector('.rw-checkbox').querySelector('input');consent.checked=true;input(search,'Saved');assert.equal(consent.checked,false);env.controller.dispose();});
test('unknown edit outcome retries exactly the same edit ID and submitted words',async()=>{let first=true;const env=setup({post:(path,body)=>{if(path.endsWith('/edit')){if(first){first=false;return Promise.reject(Error('Lost response'));}return Promise.resolve({text:body.text,revision:1});}}});await tick();input(env.root.querySelector('.rw-editor'),'Submitted');click(env.root.querySelector('.rw-editor-actions').querySelector('button'));await tick();input(env.root.querySelector('.rw-editor'),'Newer');click(env.root.querySelector('.rw-editor-actions').querySelector('button'));await tick();const edits=env.calls.filter(c=>c.path.endsWith('/edit'));assert.equal(edits.length,2);assert.deepEqual(edits[0].body,edits[1].body);assert.equal(env.root.querySelector('.rw-editor').value,'Newer');env.controller.dispose();});
test('metadata conflict refreshes then explicit retry uses current revision and preserves followup',async()=>{let first=true;const env=setup({post:(path,body,state)=>{if(first){first=false;state.meta={...state.meta,revision:2};return Promise.reject(Object.assign(Error('Conflict'),{status:409}));}return Promise.resolve({...state.meta,revision:3});}});await tick();input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Later');env.root.querySelector('.rw-understanding-form').dispatchEvent(new Event('submit',{cancelable:true}));await tick();const retry=env.root.children[2];assert.equal(retry.hidden,false);click(retry);await tick();const changes=env.calls.filter(c=>c.body);assert.equal(changes.length,2);assert.equal(changes[0].body.id,changes[1].body.id);assert.equal(changes[1].body.baseRevision,2);assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'');env.controller.dispose();});
test('review actions retain source targets and adopted relationship meaning',async()=>{const candidate={id:'c',kind:'review',createdAt:'2026-10-29T00:00:00Z',status:'candidate',items:[{text:'Read again',next:'reread',noteKeys:[key('one')]}]},env=setup({initialMeta:{candidates:[candidate],relations:[{id:'r',candidateId:'c',text:'Connection',type:'contrasts',next:'write',noteKeys:[key('one')]}]}});await tick();const link=env.root.querySelector('.rw-candidate').querySelector('a');assert.match(link.href,/passage=p/);assert.match(env.root.querySelector('.rw-adopted').textContent,/Different views/);env.controller.dispose();});
test('lost metadata success response retries the identical body without duplicating a followup',async()=>{let request,first=true;const env=setup({post:(path,body,state)=>{if(first){first=false;request=structuredClone(body);state.meta={...state.meta,revision:1,recordStates:{[key('one')]:{status:'open',topicIds:[],understandings:[{id:body.id,text:body.text,createdAt:'2026-10-29T00:00:00Z'}]}}};return Promise.reject(Error('Lost acknowledgement'));}assert.deepEqual(body,request);return Promise.resolve(state.meta);}});await tick();input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Submitted later words');env.root.querySelector('.rw-understanding-form').dispatchEvent(new Event('submit',{cancelable:true}));await tick();input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Newer later words');click(env.root.children[2]);await tick();assert.equal(env.root.querySelectorAll('.rw-followup').length,1);assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'Newer later words');env.controller.dispose();});
test('switching notes during save keeps the newer draft when returning after acknowledgement',async()=>{let resolve;const env=setup({post:(path,body)=>path.endsWith('/edit')?new Promise(r=>resolve=()=>r({text:body.text,revision:1})):undefined});await tick();input(env.root.querySelector('.rw-editor'),'Submitted');click(env.root.querySelector('.rw-editor-actions').querySelector('button'));input(env.root.querySelector('.rw-editor'),'Newer while saving');click(env.root.querySelectorAll('.rw-note-pick')[1]);resolve();await tick();click(env.root.querySelectorAll('.rw-note-pick')[0]);assert.equal(env.root.querySelector('.rw-editor').value,'Newer while saving');assert.equal(JSON.parse(env.entries.get(draftKey)).baseRevision,1);env.controller.dispose();});
test('choosing saved conflict version archives exact local words before replacing editor',async()=>{const env=setup({savedRevision:2,stored:[[draftKey,JSON.stringify({text:'Exact old words\nwith line break',baseRevision:0,contentVersion:'v'})]]});await tick();click(env.root.querySelector('.rw-draft-recovery').querySelector('button'));assert.equal(env.root.querySelector('.rw-editor').value,'Saved');const archive=[...env.entries].find(([key])=>key.startsWith(draftKey+':archive:'));assert.equal(JSON.parse(archive[1]).text,'Exact old words\nwith line break');assert.match(env.root.querySelector('.rw-draft-archives').textContent,/Exact old words/);env.controller.dispose();});
test('definitively stale adoption can be abandoned so dismissal proceeds without losing prose',async()=>{const candidate={id:'stale',kind:'review',createdAt:'2026-10-29T00:00:00Z',status:'candidate',items:[{text:'Old advice',next:'write',noteKeys:[key('one')]}]},env=setup({initialMeta:{candidates:[candidate]},post:(path,body,state)=>body.action==='adopt-candidate'?Promise.reject(Object.assign(Error('Changed source'),{status:409})):Promise.resolve({...state.meta,revision:1})});await tick();input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Keep my later words');click(env.root.querySelector('.rw-candidate-actions').querySelectorAll('button')[0]);await tick();const abandon=env.root.querySelector('.rw-abandon-change');assert.ok(abandon&&!abandon.hidden);click(abandon);click(env.root.querySelector('.rw-candidate-actions').querySelectorAll('button')[1]);await tick();assert.deepEqual(env.calls.filter(c=>c.body).map(c=>c.body.action),['adopt-candidate','dismiss-candidate']);assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'Keep my later words');env.controller.dispose();});
test('removed-reference rejection can be abandoned but uncertain writes cannot',async()=>{for(const status of [403,404,undefined]){const env=setup({post:()=>Promise.reject(Object.assign(Error('Rejected'),status?{status}:{}))});await tick();input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Recoverable prose');env.root.querySelector('.rw-understanding-form').dispatchEvent(new Event('submit',{cancelable:true}));await tick();const abandon=env.root.querySelector('.rw-abandon-change');assert.ok(abandon);assert.equal(abandon.hidden,!status);if(status){click(abandon);const topic=env.root.querySelector('.rw-topic-choices').querySelector('input');topic.checked=true;topic.dispatchEvent(new Event('change'));await tick();assert.equal(env.calls.filter(c=>c.body).length,2);}assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'Recoverable prose');env.controller.dispose();}});

test('restore file control remains attached after initial labels and reload',async()=>{const env=setup();await tick();assert.ok(env.root.querySelector('.rw-import-label').querySelector('input'),'localized container must not erase its file input');env.controller.update();await tick();assert.ok(env.root.querySelector('.rw-import-label').querySelector('input'));env.controller.dispose();});

test('calendar week change refreshes the displayed review range and requires renewed consent',async()=>{const env=setup({url:'https://leafhour.com/library?workspace=calendar&date=2026-10-29&month=2026-10',initialMeta:{recordStates:{[key('one')]:{status:'open',topicIds:[],understandings:[{id:'later',text:'Earlier reflection',createdAt:'2026-10-22T00:00:00Z',origin:'user'}]}}}});await tick();click(env.root.querySelector('.rw-day-body').querySelectorAll('button').at(-1));const scope=env.root.querySelector('.rw-scope'),selectAll=scope.querySelector('.rw-scope-tools').querySelector('button');click(selectAll);const consent=scope.querySelector('.rw-checkbox').querySelector('input');consent.checked=true;const range=scope.querySelectorAll('.rw-small')[0].textContent;click(env.root.querySelectorAll('.rw-day').find(n=>n.dataset.date==='2026-10-22'));assert.equal(consent.checked,false);assert.notEqual(scope.querySelectorAll('.rw-small')[0].textContent,range);assert.equal(scope.querySelector('.rw-scope-note').querySelector('input').checked,true,'same note belongs to both weeks but range authorization must reset');click(scope.querySelector('.rw-primary'));await tick();assert.equal(env.calls.filter(c=>c.path.endsWith('/analyze')).length,0);env.controller.dispose();});

test('loaded note rows replace the temporary empty state',async()=>{const env=setup();await tick();const list=env.root.querySelector('.rw-note-list');assert.equal(list.children.length,2);assert.ok([...list.children].every(n=>n.classList.contains('rw-note-row')));env.controller.dispose();});

test('unavailable browser storage keeps mounted original and followup drafts through metadata repaint',async()=>{const env=setup();await tick();env.storage.setItem=()=>{throw new DOMException('Full','QuotaExceededError');};input(env.root.querySelector('.rw-editor'),'Original words held in memory');input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Later words held in memory');const topic=env.root.querySelector('.rw-topic-choices').querySelector('input');topic.checked=true;topic.dispatchEvent(new Event('change'));await tick();assert.equal(env.root.querySelector('.rw-editor').value,'Original words held in memory');assert.equal(env.root.querySelector('.rw-understanding-form').querySelector('textarea').value,'Later words held in memory');assert.match(env.root.querySelector('.rw-note-detail').textContent,/refresh|重新整理|刷新|再読み込み/);env.controller.dispose();});

test('public workspace labels follow locale in place without reloading books or replacing an edited note and semantic scope',async()=>{
 await requestUiRoute('en');const book={bookId:'gutenberg-meditations',visibility:'public',title:{zh:'沉思录',en:'Meditations'},author:'Marcus Aurelius'},record={id:'one',origin:'user',text:'Saved 私人 understanding',quote:'原文引用保持原样',quoteOrigin:'original',revision:0,contentVersion:'v',createdAt:'2026-10-29T00:00:00Z',passageId:'p'},data={books:[book],entries:[{book,records:{bookId:book.bookId,contentVersion:'v',comments:[record],questions:[],highlights:[]}}],failed:[],completed:1,total:1,nextCursor:null},snapshot=JSON.stringify(data),env=setup({books:[book],get:path=>path.includes('/notebook?')?data:undefined});
 try{await tick();const heading=env.root.querySelector('.rw-note-title'),row=env.root.querySelector('.rw-note-book'),option=env.root.querySelector('.rw-tools').querySelectorAll('select')[0].querySelectorAll('option')[1],editor=env.root.querySelector('.rw-editor');assert.equal(heading.textContent,'Meditations');input(editor,'Unsubmitted 私人 draft');editor.focus();editor.selectionStart=2;editor.selectionEnd=8;
  click(env.root.querySelector('.rw-analysis-actions').querySelector('button'));const scope=env.root.querySelector('.rw-scope'),query=scope.querySelector('textarea'),check=scope.querySelector('.rw-scope-note').querySelector('input'),consent=scope.querySelector('.rw-checkbox').querySelector('input');query.value='Unsent semantic question';consent.checked=true;const before={calls:env.calls.length,books:env.bookReads(),storage:JSON.stringify([...env.entries]),url:env.win.location.href};
  await requestUiRoute('ja');assert.equal(heading.textContent,'自省録');assert.match(row.textContent,/自省録/);assert.equal(option.textContent,'自省録');assert.equal(scope.querySelector('.rw-scope-note').querySelector('strong').textContent,'自省録');assert.ok(env.root.querySelector('.rw-editor')===editor);assert.equal(editor.value,'Unsubmitted 私人 draft');assert.equal(editor.selectionStart,2);assert.equal(editor.selectionEnd,8);assert.ok(scope.querySelector('textarea')===query);assert.equal(query.value,'Unsent semantic question');assert.equal(consent.checked,true);assert.ok(scope.querySelector('.rw-scope-note').querySelector('input')===check);assert.deepEqual({calls:env.calls.length,books:env.bookReads(),storage:JSON.stringify([...env.entries]),url:env.win.location.href},before);assert.equal(JSON.stringify(data),snapshot);
  const search=env.root.querySelector('.rw-tools').querySelector('input');input(search,'自省録');assert.equal(env.root.querySelectorAll('.rw-note-row').length,1);await requestUiRoute('en');assert.equal(search.value,'自省録');assert.equal(env.root.querySelectorAll('.rw-note-row').length,1);input(search,'沉思录');assert.equal(env.root.querySelectorAll('.rw-note-row').length,1);
 }finally{env.controller.dispose();await requestUiRoute('en');}
});

test('calendar workspace public book labels localize while private titles remain literal',async()=>{
 await requestUiRoute('en');const books=[{bookId:'gutenberg-meditations',visibility:'public',title:{zh:'沉思录',en:'Meditations'}},{bookId:'private',visibility:'private',title:'自己保存的标题'}],summary={month:'2026-10',days:[{date:'2026-10-29',durationSeconds:120,books:books.map(book=>({...book,durationSeconds:60})),details:[]}],books:books.map(book=>({...book,durationSeconds:60,monthSeconds:60})),durationSeconds:120,allTime:{durationSeconds:120}},env=setup({books,url:'https://leafhour.com/library?workspace=calendar&date=2026-10-29&month=2026-10',get:path=>path.includes('/reading-summary?')?summary:undefined});
 try{await tick();const dayNames=env.root.querySelectorAll('.rw-day-book').map(row=>row.querySelector('strong')),tableNames=env.root.querySelector('.rw-book-table').querySelectorAll('a'),before=env.calls.length;assert.equal(dayNames[0].textContent,'Meditations');await requestUiRoute('ja');assert.equal(dayNames[0].textContent,'自省録');assert.equal(tableNames[0].textContent,'自省録');assert.equal(dayNames[1].textContent,'自己保存的标题');assert.equal(tableNames[1].textContent,'自己保存的标题');assert.equal(env.calls.length,before);}finally{env.controller.dispose();await requestUiRoute('en');}
});

test('the real calendar workspace filters recorded devices without refetching or changing the selected day',async()=>{
 await requestUiRoute('en');
 const date='2026-10-29',month=date.slice(0,7),summary=(durationSeconds)=>({month,days:[{date,durationSeconds,notes:1,questions:0,books:[]}],books:[],durationSeconds,allTime:{durationSeconds}});
 const records=[['mac-note','Mac thought','macos'],['phone-note','Phone thought','ios'],['old-note','Unlabelled thought',undefined]].map(([id,text,clientPlatform])=>({id,text,clientPlatform,origin:'user',contentVersion:'v',createdAt:date+'T10:00:00Z',passageId:'p'}));
 const env=setup({url:'https://leafhour.com/library?workspace=calendar&date='+date+'&month='+month,get:path=>{
  if(path.includes('/reading-summary?'))return {...summary(660),platforms:{ios:summary(300),web:summary(360),macos:summary(480)}};
  if(path.includes('/notebook?'))return {books:[{bookId:'b',title:'Book'}],entries:[{book:{bookId:'b',title:'Book'},records:{bookId:'b',contentVersion:'v',comments:records}}],failed:[],completed:1,total:1,nextCursor:null};
 }});
 try{
  await tick();
  const body=env.root.querySelector('.rw-day-body'),source=env.root.querySelector('.rw-calendar-source').querySelector('select');
  assert.match(body.textContent,/Unlabelled thought/);
  const requests=env.calls.length;
  click(body.querySelectorAll('button').at(-1));
  const scope=env.root.querySelector('.rw-scope'),consent=scope.querySelector('.rw-checkbox').querySelector('input');
  click(scope.querySelector('.rw-scope-tools').querySelector('button'));
  consent.checked=true;
  source.focus();source.value='macos';source.dispatchEvent(new Event('change'));
  assert.equal(consent.checked,false,'switching device invalidates earlier review consent');
  assert.match(scope.querySelector('.rw-scope-list').textContent,/Mac thought/);
  assert.doesNotMatch(scope.querySelector('.rw-scope-list').textContent,/Phone thought|Unlabelled thought/);
  assert.equal(env.document.activeElement,source);
  assert.equal(env.win.location.searchParams.get('date'),date);
  assert.equal(env.win.location.searchParams.get('platform'),'macos');
  assert.match(env.root.querySelector('.rw-stats').textContent,/8 min/);
  assert.match(body.textContent,/Mac thought/);
  assert.doesNotMatch(body.textContent,/Phone thought|Unlabelled thought/);
  assert.equal(env.calls.length,requests);
 }finally{env.controller.dispose();}
});

test('older calendar responses keep an unreported device time unavailable',async()=>{
 await requestUiRoute('en');
 const env=setup({url:'https://leafhour.com/library?workspace=calendar&date=2026-10-29&month=2026-10&platform=macos'});
 try{
  await tick();
  const picker=env.root.querySelector('.rw-calendar-source').querySelector('select'),status=env.root.querySelector('.rw-calendar-source-unavailable');
  assert.equal(picker.value,'macos');
  assert.equal(status.hidden,false);
  assert.match(env.root.querySelector('.rw-stats').textContent,/—/);
  const before=env.calls.length;
  picker.value='';picker.dispatchEvent(new Event('change'));
  assert.equal(status.hidden,true);
  assert.match(env.root.querySelector('.rw-stats').textContent,/0 min/);
  assert.equal(env.win.location.searchParams.has('platform'),false);
  assert.equal(env.calls.length,before);
 }finally{env.controller.dispose();}
});

test('the empty notebook offers one next step and restores its detail pane when a note arrives',async()=>{
 let empty=true;
 const env=setup({url:'https://leafhour.com/library?workspace=notes&ui=en',get:path=>{
  if(empty&&path.includes('/notebook?'))return {books:[],entries:[],failed:[],completed:0,total:0,nextCursor:null};
 }});
 try{
  await tick();
  const detail=env.root.querySelector('.rw-note-detail');
  assert.equal(detail.hidden,true);
  assert.ok(env.root.querySelector('.rw-note-list').textContent.trim());
  empty=false;env.controller.update();await tick();
  assert.equal(detail.hidden,false);
  assert.ok(detail.querySelector('.rw-editor'));
 }finally{env.controller.dispose();}
});

test('mobile list, detail and return preserve drafts, focus, and the completed loading state',async()=>{
 const env=setup({narrow:true});
 try{
  await tick();
  const notebook=env.root.querySelector('.rw-notebook'),pick=env.root.querySelector('.rw-note-pick');
  assert.equal(notebook.classList.contains('is-reading'),false);
  assert.equal(pick.getAttribute('aria-pressed'),'true');
  click(pick);
  assert.equal(notebook.classList.contains('is-reading'),true);
  assert.equal(env.root.querySelector('.rw-status').textContent,'');
  input(env.root.querySelector('.rw-editor'),'Local revision');
  click(env.root.querySelector('.rw-return'));
  assert.equal(notebook.classList.contains('is-reading'),false);
  assert.ok(env.document.activeElement===pick);
  assert.equal(env.win.location.searchParams.has('note'),false);
  click(pick);
  assert.equal(env.root.querySelector('.rw-editor').value,'Local revision');
 }finally{env.controller.dispose();}
});

test('long quotations are folded independently of the note, and no-match has a keyboard reset',async()=>{
 const book={bookId:'b',title:'Book'},quote='A long excerpt. '.repeat(30);
 const env=setup({get:path=>path.includes('/notebook?')?{books:[book],entries:[{book,records:{bookId:'b',comments:[{id:'one',origin:'user',text:'My note',quote,quoteOrigin:'original'}]}}],failed:[],completed:1,total:1,nextCursor:null}:undefined});
 try{
  await tick();
  const source=env.root.querySelector('.rw-quote'),search=env.root.querySelector('.rw-tools').querySelector('input');
  assert.equal(source.tagName,'DETAILS');
  assert.equal(source.querySelector('blockquote').textContent,quote);
  assert.equal(env.root.querySelector('.rw-editor').value,'My note');
  input(search,'unmatched');
  click(env.root.querySelector('.rw-note-list').querySelector('button'));
  assert.equal(search.value,'');
  assert.ok(env.document.activeElement===search);
  assert.equal(env.root.querySelectorAll('.rw-note-pick').length,1);
 }finally{env.controller.dispose();}
});

test('unsaved words, later thoughts, and oversized UTF-8 material cannot be dispatched',async()=>{
 const env=setup({initialMeta:{capabilities:{generation:true,maxContextBytes:12,attemptsRemaining:2}}});
 try{
  await tick();
  input(env.root.querySelector('.rw-editor'),'Not submitted');
  click(env.root.querySelector('.rw-analysis-actions').querySelector('button'));
  const scope=env.root.querySelector('.rw-scope'),run=scope.querySelector('.rw-primary');
  const checks=scope.querySelector('.rw-scope-list').querySelectorAll('input');
  assert.ok(checks[0].disabled);
  click(scope.querySelector('.rw-scope-tools').querySelector('button'));
  assert.equal(scope.querySelector('.rw-scope-list').querySelectorAll('input')[0].checked,false);
  const consent=scope.querySelector('.rw-checkbox').querySelector('input');
  const agree=()=>{consent.checked=true;consent.dispatchEvent(new Event('change'));};
  input(scope.querySelector('textarea'),'字节过长');agree();assert.ok(run.disabled);
  input(scope.querySelector('textarea'),'short');assert.equal(consent.checked,false);
  agree();assert.equal(run.disabled,false);
  click(env.root.querySelectorAll('.rw-note-pick')[1]);
  input(env.root.querySelector('.rw-understanding-form').querySelector('textarea'),'Draft followup');
  assert.equal(consent.checked,false);agree();assert.ok(run.disabled);
  click(run);assert.equal(env.calls.filter(c=>c.path.endsWith('/analyze')).length,0);
 }finally{env.controller.dispose();}
});

test('a lost response survives reload as an ID only and is reconciled without a second dispatch',async()=>{
 let request,dispatches=0,checks=0,complete=false;
 const post=(path,body)=>{
  if(path.endsWith('/analyze')){request=body;dispatches++;return Promise.reject(Error('transport interrupted'));}
  if(path.endsWith('/analysis-status')){
   checks++;assert.deepEqual(body,{id:request.id});
   return {status:complete?'complete':'pending'};
  }
 };
 const env=setup({post});let reopened;
 try{
  await tick();click(env.root.querySelector('.rw-analysis-actions').querySelector('button'));
  const scope=env.root.querySelector('.rw-scope'),run=scope.querySelector('.rw-primary');
  input(scope.querySelector('textarea'),'Private prompt');
  const consent=scope.querySelector('.rw-checkbox').querySelector('input');
  consent.checked=true;consent.dispatchEvent(new Event('change'));click(run);click(run);await tick();
  assert.equal(dispatches,1);assert.equal(checks,1);assert.equal(scope.querySelector('.rw-primary').disabled,true);
  assert.equal(env.root.querySelector('.rw-receipt').hidden,false);
  const storageKey='marginalia-workspace-receipt:owner';
  assert.equal(env.entries.get(storageKey),request.id);
  assert.doesNotMatch(JSON.stringify([...env.entries]),/Private prompt/);
  complete=true;
  reopened=setup({post,stored:env.entries,initialMeta:{candidates:[{id:request.id,kind:'search',items:[],status:'candidate',createdAt:'2026-10-29T00:00:00Z'}]}});
  await tick();await tick();
  assert.equal(dispatches,1);assert.equal(checks,2);
  assert.equal(reopened.root.querySelector('.rw-receipt').hidden,true);
  assert.equal(reopened.entries.has(storageKey),false);
 }finally{env.controller.dispose();reopened?.controller.dispose();}
});

test('signing out clears pending topic and file inputs before another reader signs in',async()=>{
 let user='owner';
 const env=setup({getSession:()=>user?{user:{id:user}}:null,getOwner:()=>user?user+':1':'guest:2'});
 try{
  await tick();
  const topic=env.root.querySelector('.rw-topic-form').querySelector('input');
  const file=env.root.querySelector('.rw-import-label').querySelector('input');
  input(topic,'My private topic');file.value='private-backup.json';
  input(env.root.querySelector('.rw-editor'),'Personal draft');
  user=null;env.controller.clear();
  assert.equal(topic.value,'');assert.equal(file.value,'');
  user='other';env.controller.update();await tick();
  assert.equal(topic.value,'');assert.equal(file.value,'');
  assert.equal(env.root.querySelector('.rw-editor').value,'Saved');
  env.root.querySelector('.rw-topic-form').dispatchEvent(new Event('submit'));await tick();
  assert.equal(env.calls.some(c=>c.body?.action==='create-topic'),false);
 }finally{env.controller.dispose();}
});

for(const error of [{status:428},{status:503,preSubmit:true}]){
 test('a request declined before dispatch leaves no receipt ('+error.status+')',async()=>{
  const env=setup({post:path=>path.endsWith('/analyze')?Promise.reject(error):undefined});
  try{
   await tick();click(env.root.querySelector('.rw-analysis-actions').querySelector('button'));
   const scope=env.root.querySelector('.rw-scope');
   input(scope.querySelector('textarea'),'Compare these notes');
   const consent=scope.querySelector('.rw-checkbox').querySelector('input');
   consent.checked=true;consent.dispatchEvent(new Event('change'));click(scope.querySelector('.rw-primary'));await tick();
   assert.equal(env.calls.filter(c=>c.path.endsWith('/analyze')).length,1);
   assert.equal(env.calls.some(c=>c.path.endsWith('/analysis-status')),false);
   assert.equal(env.root.querySelector('.rw-receipt').hidden,true);
   assert.equal(env.entries.has('marginalia-workspace-receipt:owner'),false);
   assert.equal(consent.checked,false);
  }finally{env.controller.dispose();}
 });
}

test('an unavailable calendar cannot hide an unresolved analysis on returning to notes',async()=>{
 const id=crypto.randomUUID();
 const env=setup({url:'https://leafhour.com/library?workspace=calendar',stored:[['marginalia-workspace-receipt:owner',id]],
  get:path=>path.includes('reading-summary?')?Promise.reject(Error('Calendar offline')):undefined,
  post:path=>path.endsWith('/analysis-status')?{status:'pending'}:undefined});
 try{
  await tick();click(env.root.querySelectorAll('.rw-tab')[1]);
  click(env.root.querySelector('.rw-analysis-actions').querySelector('button'));
  assert.equal(env.root.querySelector('.rw-scope').hidden,true);
  assert.equal(env.root.querySelector('.rw-receipt').hidden,false);
  assert.deepEqual(env.calls.find(c=>c.path.endsWith('/analysis-status')).body,{id});
 }finally{env.controller.dispose();}
});

test('filtering the mobile list and reloading cannot open the automatically selected row',async()=>{
 const env=setup({narrow:true});let reopened;
 try{
  await tick();
  const book=env.root.querySelector('.rw-tools').querySelector('select');
  book.value='b';book.dispatchEvent(new Event('change'));
  assert.equal(env.win.location.searchParams.has('note'),false);
  assert.equal(new URL(env.controller.returnTo(),env.win.location).searchParams.has('note'),false);
  reopened=setup({narrow:true,url:env.win.location.href,stored:env.entries});await tick();
  assert.equal(reopened.root.querySelector('.rw-notebook').classList.contains('is-reading'),false);
  click(reopened.root.querySelector('.rw-note-pick'));
  assert.equal(reopened.win.location.searchParams.has('note'),true);
 }finally{env.controller.dispose();reopened?.controller.dispose();}
});


test('one search finds linked and standalone additions without duplicating projected notebook history',async()=>{
 const createdAt='2026-10-29T12:00:00Z',first={id:'first',createdAt,text:'在笔记里写下'};
 const base={bookId:'b',sourceKind:'comment',sourceId:'one',contentVersion:'v',entries:[],createdAt,origin:'user'};
 const items=[
  {...base,id:'later-one',contentVersion:'legacy-unverified',text:first.text,entries:[{...first,id:'second',text:'在旧窗口续写'}]},
  {...base,id:'mark',revisit:true,text:'',entries:[{...first,id:'third',origin:'agent',text:'另一种读法'}]},
  {...base,id:'stray',sourceId:'other',sourceKind:'passage',text:'散在页边的想法'},
  {...base,id:'old',contentVersion:'v0',text:'旧版本的怀表'},
  {...base,id:'agent',origin:'agent',sourceKind:'note',text:'Generated addition'}
 ];
 const env=setup({initialMeta:{recordStates:{[key('one')]:{understandings:[first],topicIds:[]}}},
  get:path=>path==='/api/library/reflections'?{items}:undefined});
 try{
  await tick();
  const search=env.root.querySelector('.rw-tools').querySelector('input');
  assert.equal(env.root.querySelector('.rw-history').children.length,3);
  assert.equal(env.root.querySelector('.rw-capture').getAttribute('aria-pressed'),'true');
  for(const term of ['在旧窗口','在笔记里','另一种读法','散在页边','旧版本']){
   input(search,term);
   const picks=env.root.querySelectorAll('.rw-note-pick');
   assert.equal(picks.length,1,term);
   assert.equal(picks[0].querySelector('mark').textContent,term);
   if(term==='另一种读法')assert.equal(picks[0].querySelector('.rw-hit-label').textContent,'AI');
   assert.equal(!!picks[0].closest('.rw-reflection-row'),['散在页边','旧版本'].includes(term));
  }
  input(search,'Book');
  const writtenByAgent=env.root.querySelectorAll('.rw-reflection-row').find(row=>row.textContent.includes('Generated addition'));
  assert.match(writtenByAgent.querySelector('.rw-kind').textContent,/AI/);
  assert.equal(env.calls.filter(row=>row.body).length,0);
 }finally{env.controller.dispose();}
});

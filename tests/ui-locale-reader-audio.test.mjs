import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import {parse} from 'acorn';
import * as locale from '../app/ui-locale.mjs';
import {fixture,Element,syntheticBook} from './reader-audio-fixture.mjs';
import {createGuideRunner} from '../app/listening-guide-state.mjs';
import {readAudioMetadata} from '../app/reader-audio-metadata.mjs';
import {chapterDisplayTitle} from '../app/book-presentation.mjs';
const source=await readFile(new URL('../app/reader-audio.js',import.meta.url),'utf8');
const ast=parse(source,{ecmaVersion:'latest',sourceType:'module'});
const flush=async()=>{await new Promise(setImmediate);await new Promise(setImmediate);};
const deferred=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});return {promise,resolve,reject};};
// Trusted static HTML only; dynamic/source/user text is never interpreted as markup.
Object.defineProperty(Element.prototype,'innerHTML',{configurable:true,set(value){const parsed=fixture('<body>'+value+'</body>');this.replaceChildren(...parsed.document.body.childNodes);const adopt=n=>{n.ownerDocument=this.ownerDocument;n.childNodes.forEach(adopt);};this.childNodes.forEach(adopt);}});
const voices=[{id:'Sulafat',label:'Literal Voice 来源',description:'Authored voice description 阅读'},{id:'Puck',label:'Puck'},{id:'Charon',label:'Charon'}];
async function audioFixture({request=()=>Response.json({}),saved,preferenceRequest,initialLocale=locale,onDocument=()=>{}}={}){
 const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),book=syntheticBook();onDocument(f.document);const unbindShell=initialLocale.bindUi(f.document.body),faults=[],offFault=initialLocale.onUiLocaleFault(fault=>faults.push(fault));
 let currentBook=book;
 const counts={reader:0,book:0,storage:0,uuid:0,media:0,timer:0,clear:0,font:0};const calls=[],timers=new Map(),storage=new Map(saved?[['marginalia-audio-position-v1',JSON.stringify(saved)]]:[]);let timer=0;
 const media=f.document.createElement('audio');Object.assign(media,{paused:true,currentTime:0,duration:120,playbackRate:1,volume:1,pause(){counts.media++;this.paused=true;this.dispatchEvent(new Event('pause'));},async play(){counts.media++;this.paused=false;this.dispatchEvent(new Event('play'));},load(){counts.media++;}});Object.defineProperty(media,'src',{set(value){counts.media++;this.setAttribute('src',value);},get(){return this.getAttribute('src');}});
 for(const key of ['paused','currentTime','duration','playbackRate','volume']){let value=media[key];Object.defineProperty(media,key,{get(){if(f.document.trap){counts.media++;throw Error('locale read media '+key);}return value;},set(next){if(f.document.trap){counts.media++;throw Error('locale wrote media '+key);}value=next;}});}
 const createElement=f.document.createElement;f.document.createElement=tag=>tag==='audio'?media:createElement(tag);f.document.fonts={get ready(){counts.font++;return Promise.resolve();}};
 f.win.marginaliaReader={formatChapterTitle:chapterDisplayTitle,getBook(){counts.book++;return currentBook;},getChapterId:()=> 'ch01',getState:()=>({mode:'en',variant:'literal',chapterId:'ch01'}),getAnchor:()=>({passageId:'p1'}),getSelectedId:()=> 'p1',getExcerpt:()=>({chapterId:'ch01',parts:[{passageId:'p1',language:'en'}]}),dismissTools(){},ensurePassages:async()=>{},goToPassage(){}};
 const readerDescriptor=Object.getOwnPropertyDescriptor(f.win,'marginaliaReader');Object.defineProperty(f.win,'marginaliaReader',{get(){counts.reader++;return readerDescriptor.value;}});
 const setTimer=(fn,ms)=>{counts.timer++;timers.set(++timer,{fn,ms});return timer;},clearTimer=id=>{counts.clear++;timers.delete(id);};
 const overrides={'./ui-locale.mjs':initialLocale,'./reader-api.mjs':{readerStorageKey:s=>s,readerSession:{user:{id:'synthetic-owner'}},readerFetch:async(url,options={})=>{calls.push({url,options});if(url==='/api/audio/capabilities')return Response.json({speechAvailable:true,dialogueAvailable:true,local:true,voices});if(url==='/api/audio/preferences')return preferenceRequest?preferenceRequest():Response.json({});return request(url,options);}},'./listening-guide-state.mjs':{...await import('../app/listening-guide-state.mjs'),createGuideRunner:options=>createGuideRunner({setTimer,clearTimer,...options})}};
 const bindings={};let body=source;
 for(const declaration of ast.body.filter(n=>n.type==='ImportDeclaration')){const provided=overrides[declaration.source.value]??await import(new URL('../app/'+declaration.source.value.slice(2),import.meta.url));for(const spec of declaration.specifiers)bindings[spec.local.name]=provided[spec.imported?.name||'default'];}
 for(const declaration of [...ast.body].reverse()){if(declaration.type==='ImportDeclaration')body=body.slice(0,declaration.start)+body.slice(declaration.end);else if(declaration.type==='ExportNamedDeclaration')body=body.slice(0,declaration.start)+body.slice(declaration.declaration.start);}
 Object.assign(bindings,overrides['./reader-api.mjs']);
 const context=vm.createContext({...bindings,document:f.document,window:f.win,location:{assign:()=>assert.fail('unexpected navigation')},innerHeight:900,navigator:{},ResizeObserver:class{observe(){}disconnect(){}},localStorage:{getItem(key){counts.storage++;return storage.get(key)||null;},setItem(key,value){counts.storage++;storage.set(key,value);},removeItem(key){counts.storage++;storage.delete(key);}},crypto:{randomUUID(){counts.uuid++;return 'synthetic-id';}},setTimeout:setTimer,clearTimeout:clearTimer,queueMicrotask,Blob,URL:{createObjectURL(){counts.media++;return 'blob:synthetic';},revokeObjectURL(){counts.media++;}},CustomEvent:class extends Event{constructor(name,options){super(name);this.detail=options?.detail;}}});
 // Existing pending-boot counterexamples need the internal controls before boot
 // settles. The full production ready/mount contract is tested without this
 // observation seam in audio-boundary.test.mjs; boot itself still runs here.
 body=body.replace('await boot();assertScope();','void boot();').replace('return {dispatch};','return {dispatch,stop,prepare,showVoices,showGuide,renderDialogue,renderGuideCandidate,showRecords,askAudioScene,showAudioSources,start,loadClip,poll,boot,state:()=>({active,index,epoch,panelRevision,preparedInput,prefs,waitingPlay,guideRunner,owned:ownedLabels.size}),setActive:value=>{active=value;index=0;showPlayer();label();},guideRunner};');
 context.readAudioMetadata=readAudioMetadata;
 const mounted=vm.runInContext('(async()=>{'+body+';const metadata=uiReady.then(()=>readAudioMetadata({readerFetch,readerStorageKey,readerSession,storage:localStorage,valid:()=>true}));return await mountReaderAudio({document,window,readerFetch,readerStorageKey,readerSession,metadata,importInput:document.getElementById("audio-import-input")}).ready;})()',context);
 const handle=await mounted;await flush();const retained=new Map(f.document.querySelectorAll('*').map(n=>[n.id,n]));const $=id=>f.document.getElementById(id)||retained.get(id);
 return {...f,book,handle,media,counts,calls,timers,storage,faults,$,ownerSession:overrides['./reader-api.mjs'].readerSession,setBook:value=>{currentBook=value;},close(){f.win.dispatchEvent(new Event('pagehide'));unbindShell();offFault();}};
}
const snapshot=f=>({...f.counts,calls:f.calls.length,nativeWrites:f.document.nativeWriteAttempts||0});
async function commitAll(f,check){for(const code of ['ja','zh-Hant','zh-Hans','en']){const before=snapshot(f);f.document.trap=true;try{await locale.requestUiRoute(code);}finally{f.document.trap=false;}assert.deepEqual(snapshot(f),before,'language only formats cached leaves');assert.equal(f.faults.length,0,'no swallowed owner faults');check(code);}}
function cleanup(t,f){t.after(async()=>{f.close();await locale.requestUiRoute('en');});}
const session=()=>({id:'s1',status:'ready',mode:'selection',language:'en',variant:'literal',contentVersion:'a'.repeat(64),chapterId:'ch01',clips:[{id:'clip1',passageId:'p1',start:0,end:12,text:'Literal transcript 阅读',voice:'Sulafat',status:'ready'}]});

test('actual audio owner preserves playing media, cached business state and accessible labels through four commits',async t=>{
 await locale.requestUiRoute('en');const f=await audioFixture({request:()=>new Response(new Blob(['audio']))});cleanup(t,f);f.handle.setActive(session());await f.handle.loadClip(0,true);f.media.currentTime=31;f.media.playbackRate=1.25;const state=f.handle.state(),media=f.media;const controls=['audio-toggle','audio-seek','audio-speed','audio-source','audio-ask'].map(f.$);
 await commitAll(f,()=>{assert.equal(f.media,media);assert.equal(media.src,'blob:synthetic');assert.equal(media.currentTime,31);assert.equal(media.playbackRate,1.25);assert.equal(media.paused,false);assert.equal(f.handle.state().active,state.active);assert.equal(f.handle.state().index,state.index);assert.equal(f.handle.state().epoch,state.epoch);assert.equal(f.handle.state().panelRevision,state.panelRevision);assert.deepEqual(['audio-toggle','audio-seek','audio-speed','audio-source','audio-ask'].map(f.$),controls);assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));assert.equal(f.$('audio-now-meta').textContent,locale.t('audio.controls.identity',{layer:locale.t('audio.original'),state:locale.t('audio.controls.paused'),voice:'Literal Voice 来源'}));assert.equal(f.$('settings-listening-summary').isConnected,true);assert.equal(f.$('settings-listening-summary').getAttribute('lang'),null);assert.equal(f.$('show-audio').getAttribute('lang'),null);});
});
test('audio chapter labels use the same public editorial language while preserving the loaded track',async t=>{
 await locale.requestUiRoute('en');
 const f=await audioFixture({request:()=>new Response(new Blob(['audio']))});cleanup(t,f);
 f.book.visibility='public';f.book.chapters[0].titleAttribution='editorial_navigation';
 f.handle.setActive(session());await f.handle.loadClip(0,true);
 const media=f.media;media.currentTime=17;
 const expected={en:'Real chapter',ja:'Real chapter','zh-Hans':'真实章名','zh-Hant':'真实章名'};
 assert.equal(f.$('audio-now-title').textContent,expected.en);
 await commitAll(f,code=>{
  assert.equal(f.$('audio-now-title').textContent,expected[code]);
  assert.equal(f.media,media);
  assert.equal(media.currentTime,17);
  assert.equal(media.paused,false);
 });
});

for(const outcome of ['success','unknown','typed','wrongStatus'])test('pending preparation '+outcome+' settles in effective language without automatic fallback',async t=>{
 await locale.requestUiRoute('en');const pending=deferred(),f=await audioFixture({request:()=>pending.promise});cleanup(t,f);const input={language:'zh',variant:'literal',parts:[{passageId:'p1',language:'zh'}]};const task=f.handle.prepare(input);await flush();const dialog=f.$('audio-dialog'),revision=f.handle.state().panelRevision;
 await commitAll(f,()=>{assert.equal(f.$('audio-dialog'),dialog);assert.equal(dialog.open,true);assert.equal(f.handle.state().panelRevision,revision);assert.equal(f.handle.state().preparedInput,input);assert.equal(dialog.querySelector('.audio-status').textContent,locale.t('audio.checking'));});await locale.requestUiRoute('ja');
 if(outcome==='success')pending.resolve(Response.json({estimate:{seconds:90,usdRange:{low:.01,high:.02}},clips:[{passageId:'p1',start:0,end:21,language:'en',text:'Literal source 阅读'}]}));else pending.resolve(Response.json({error:'译文 Untrusted remote prose',code:'missing_translation'},{status:outcome==='typed'?409:outcome==='wrongStatus'?403:500}));await task;
 assert.equal(f.calls.filter(c=>c.url.includes('prepare')).length,1);assert.equal(f.handle.state().preparedInput,input);
 if(outcome==='success'){assert.match(dialog.textContent,/Literal source 阅读/);assert.equal(dialog.querySelector('blockquote').textContent,'Literal source 阅读');assert.ok(dialog.textContent.includes(locale.t('audio.start')));}
 else{assert.equal(dialog.querySelector('.audio-status').textContent,locale.t('audio.failure'));assert.ok(!dialog.textContent.includes('Untrusted'));assert.equal(dialog.querySelectorAll('button').some(n=>n.textContent===locale.t('audio.fallback')),outcome==='typed');}
 await commitAll(f,()=>assert.equal(f.$('audio-dialog'),dialog));
});
for(const outcome of ['success','failure'])test('manual script dirty textarea and pending estimate '+outcome+' keep native editing identity',async t=>{
 await locale.requestUiRoute('en');const estimate=deferred(),f=await audioFixture({request:()=>estimate.promise});cleanup(t,f);const d={id:'d1',revision:2,turns:[{speaker:'guide',text:'Authored AI 台词',sourceRefs:[{passageId:'p1',quote:'Literal **source**'}]}]};f.handle.renderDialogue(d);const dialog=f.$('audio-dialog'),area=dialog.querySelector('textarea');area.value='Unsaved 用户 draft';area.selectionStart=2;area.selectionEnd=7;area.scrollTop=42;area.composing=true;area.focus();const state=f.handle.state();
 await commitAll(f,()=>{assert.equal(f.$('audio-dialog'),dialog);assert.equal(dialog.querySelector('textarea'),area);assert.equal(area.value,'Unsaved 用户 draft');assert.equal(area.selectionStart,2);assert.equal(area.selectionEnd,7);assert.equal(area.composing,true);assert.equal(area.scrollTop,42);assert.equal(f.document.activeElement,area);assert.equal(f.handle.state().panelRevision,state.panelRevision);assert.ok(dialog.textContent.includes('Literal **source**'));assert.equal(area.getAttribute('aria-label'),locale.t('audio.line',{role:locale.t('audio.guideRole')}));});await locale.requestUiRoute('ja');
 if(outcome==='success')estimate.resolve(Response.json({estimate:{seconds:60}}));else estimate.reject(Error('Untrusted provider error'));await flush();assert.equal(area.value,'Unsaved 用户 draft');assert.ok(dialog.textContent.includes(locale.t(outcome==='success'?'audio.estimateDisclaimer':'audio.actualCost',outcome==='success'?{estimate:locale.t('audio.estimate',{time:locale.t('audio.minutes',{count:1}),cost:locale.t('audio.usage')})}:undefined)));assert.equal(f.calls.filter(c=>c.url==='/api/audio/prepare').length,1);
});

test('voice, speed and guide native selects retain dirty values and focus without media or preference changes',async t=>{
 await locale.requestUiRoute('en');const f=await audioFixture({request:()=>Response.json({sourceCount:1,estimatedDurationSeconds:{min:45,max:60},externalProcessing:{available:true}})});cleanup(t,f);await f.handle.showVoices();const dialog=f.$('audio-dialog'),selects=dialog.querySelectorAll('select');selects[0].value='Puck';selects[1].value='1.5';selects[0].focus();const summary=f.$('settings-listening-summary'),prefs=f.handle.state().prefs;
 await commitAll(f,()=>{assert.deepEqual(dialog.querySelectorAll('select'),selects);assert.equal(selects[0].value,'Puck');assert.equal(selects[1].value,'1.5');assert.equal(f.document.activeElement,selects[0]);assert.equal(f.handle.state().prefs,prefs);assert.equal(f.$('settings-listening-summary'),summary);assert.equal(dialog.querySelector('.audio-policy').textContent,'Authored voice description 阅读');});
 await f.handle.showGuide('explain');const scope=dialog.querySelector('select');scope.value='chapter';scope.focus();await commitAll(f,()=>{assert.equal(dialog.querySelector('select'),scope);assert.equal(scope.value,'chapter');assert.equal(f.document.activeElement,scope);});
});
for(const outcome of ['success','failure'])test('pending guide job '+outcome+' keeps UUID payload, timer and session through locale',async t=>{
 await locale.requestUiRoute('en');const pending=deferred(),f=await audioFixture({request:(url)=>url.endsWith('/guides/prepare')?Response.json({sourceCount:1,externalProcessing:{available:true}}):pending.promise});cleanup(t,f);await f.handle.showGuide('explain');const go=f.$('audio-dialog').querySelectorAll('button').find(n=>n.textContent===locale.t('audio.startGuide'));go.dispatchEvent(new Event('click'));await flush();const call=f.calls.find(c=>c.url==='/api/audio/guides'),payload=call.options.body,runner=f.handle.state().guideRunner;assert.equal(JSON.parse(payload).idempotencyKey,'synthetic-id');
 await commitAll(f,()=>{assert.equal(f.handle.state().guideRunner,runner);assert.equal(call.options.body,payload);assert.equal(runner.active,true);});await locale.requestUiRoute('ja');
 if(outcome==='success')pending.resolve(Response.json({id:'job1',status:'preparing',progress:{stage:'outline',completedBatches:1,totalBatches:2}}));else pending.reject(Error('Remote private prose'));await flush();assert.equal(f.calls.filter(c=>c.url==='/api/audio/guides').length,1);assert.equal(f.$('audio-player-status').textContent,outcome==='success'?locale.t('audio.outline',{completed:1,total:2}):locale.t('audio.failure'));await commitAll(f,()=>assert.equal(call.options.body,payload));
});

test('new explicit Ask uses locale framework while transcript, IDs, citations and existing draft stay literal',async t=>{
 await locale.requestUiRoute('ja');const f=await audioFixture();cleanup(t,f);f.handle.setActive(session());const questions=[];f.document.addEventListener('reader:audio-question',event=>questions.push(event.detail));await f.handle.askAudioScene();assert.equal(questions.length,1);const q=questions[0],draft=q.draft;assert.match(draft,/今聞いた部分/);assert.match(draft,/Literal transcript 阅读/);assert.match(draft,/p1：Literal/);await commitAll(f,()=>{assert.equal(q.draft,draft);assert.equal(questions.length,1);});
});

test('closed old view and disposed owner consume late prepare/estimate completions and failures',async t=>{
 await locale.requestUiRoute('en');for(const failure of [false,true]){const pending=deferred(),f=await audioFixture({request:()=>pending.promise});const task=f.handle.prepare({language:'en'});await flush();await f.handle.showVoices();const dialog=f.$('audio-dialog'),children=[...dialog.querySelector('.audio-dialog-body').childNodes];if(failure)pending.reject(Error('Late private text'));else pending.resolve(Response.json({estimate:{seconds:1},clips:[{text:'OLD'}]}));await task;assert.deepEqual(dialog.querySelector('.audio-dialog-body').childNodes,children);assert.ok(!dialog.textContent.includes('OLD'));f.close();const old=dialog.textContent;await locale.requestUiRoute('ja');assert.equal(dialog.textContent,old);await locale.requestUiRoute('en');}
 const pending=deferred(),f=await audioFixture({request:()=>pending.promise});const task=f.handle.prepare({language:'en'});await flush();f.close();const before=f.$('audio-dialog').textContent;pending.resolve(Response.json({estimate:{seconds:1},clips:[{text:'LATE'}]}));await task;assert.equal(f.$('audio-dialog').textContent,before);
});

test('first meaningful audio controls await the physical ready promise, including English fallback',async()=>{
 const pending=deferred(),observed=deferred();let f,document;const boot=audioFixture({initialLocale:{...locale,uiReady:pending.promise},onDocument:value=>{document=value;observed.resolve();}}).then(value=>f=value);await observed.promise;await flush();assert.equal(f,undefined);assert.equal(document.getElementById('audio-dialog'),null);assert.equal(document.getElementById('reader-audio-media'),null);pending.resolve({effective:'en',fallbackReason:'load-failed'});await boot;assert.equal(f.$('audio-sound-settings').textContent,'Voice');assert.equal(f.$('audio-dialog').querySelector('button').textContent,'Close');f.close();
});

for(const outcome of ['success','failure'])test('pending guide scope '+outcome+' keeps scope input and settles once in the effective locale',async t=>{
 await locale.requestUiRoute('en');const pending=deferred(),f=await audioFixture({request:()=>pending.promise});cleanup(t,f);const task=f.handle.showGuide('explain');await flush();const dialog=f.$('audio-dialog'),select=dialog.querySelector('select'),go=dialog.querySelectorAll('button').find(n=>n.textContent===locale.t('audio.startGuide'));select.value='chapter';select.focus();const state=f.handle.state();
 await commitAll(f,()=>{assert.equal(dialog.querySelector('select'),select);assert.equal(select.value,'chapter');assert.equal(f.document.activeElement,select);assert.equal(go.disabled,true);assert.equal(f.handle.state().panelRevision,state.panelRevision);assert.equal(dialog.querySelector('.audio-guide-scope').textContent,locale.t('audio.checkingScope'));});await locale.requestUiRoute('ja');
 if(outcome==='success')pending.resolve(Response.json({sourceCount:7,estimatedDurationSeconds:{min:120,max:180},externalProcessing:{available:false}}));else pending.reject(Error('Private remote explanation'));await task;assert.equal(f.calls.filter(c=>c.url==='/api/audio/guides/prepare').length,1);assert.equal(select.value,'chapter');assert.equal(go.disabled,true);assert.equal(f.document.activeElement,select);assert.ok(!dialog.textContent.includes('Private remote'));
 if(outcome==='success')assert.equal(dialog.querySelector('.audio-guide-scope').textContent,locale.t('audio.guideScope',{scope:locale.t('audio.wholeChapter'),count:7,time:locale.t('audio.rangeMinutes',{min:2,max:3})}));else assert.equal(dialog.querySelector('.audio-status').textContent,locale.t('audio.failure'));
});

test('historical errors, retained scripts, source leaves and view registry remain literal and bounded',async t=>{
 await locale.requestUiRoute('en');const historical=Object.freeze({message:'Historical error 来源',code:'old'}),f=await audioFixture();cleanup(t,f);const active={...session(),status:'failed',error:historical,clips:[{...session().clips[0],status:'pending'}]};f.handle.setActive(active);await f.handle.loadClip(0);const job={transcript:{turns:[{speaker:'guide',text:'Unverified original AI 台词',sourceRefs:[{passageId:'p1',quote:'Literal **source**'}]}]}};f.handle.renderGuideCandidate(job);const dialog=f.$('audio-dialog'),area=dialog.querySelector('textarea'),source=dialog.querySelector('.audio-turn-source'),literal=source.childNodes.at(-1);assert.equal(literal.textContent,'Literal **source**');Object.defineProperty(literal,'textContent',{get:()=> 'Literal **source**',set:()=>assert.fail('locale wrote source quote')});
 await commitAll(f,()=>{assert.equal(area.value,'Unverified original AI 台词');assert.equal(area.readOnly,true);assert.equal(dialog.querySelector('.audio-turn-source'),source);assert.equal(f.handle.state().active.error,historical);assert.equal(historical.message,'Historical error 来源');assert.equal(f.$('audio-player-status').textContent,locale.t('audio.failed'));});
 await f.handle.showVoices();const bounded=f.handle.state().owned;for(let n=0;n<8;n++)await f.handle.showVoices();assert.equal(f.handle.state().owned,bounded);assert.equal(source.isConnected,false);
});

test('saved records and resume entry format cached chapter/count descriptors without refetching',async t=>{
 await locale.requestUiRoute('en');const records={sessions:[{id:'s',chapterId:'ch01',mode:'selection',readyCount:2,clipCount:3,position:{clipIndex:1}}],dialogues:[{id:'d',chapterId:'ch01',revision:2,turnCount:3,origin:'user-edited-ai'}],guideJobs:[{id:'j',chapterId:'ch01',hasTranscript:true,status:'failed',intent:'book'}]},f=await audioFixture({request:()=>Response.json(records)});cleanup(t,f);await f.handle.showRecords();const dialog=f.$('audio-dialog'),choices=dialog.querySelectorAll('.audio-choice');assert.equal(choices.length,3);const nodes=[...dialog.querySelector('.audio-dialog-body').childNodes];
 await commitAll(f,()=>{assert.deepEqual(dialog.querySelector('.audio-dialog-body').childNodes,nodes);assert.equal(choices[0].querySelector('small').textContent,locale.t('audio.recordProgress',{ready:2,count:3,position:2}));assert.equal(choices[1].querySelector('small').textContent,locale.t('audio.candidateHint'));assert.equal(choices[2].querySelector('small').textContent,locale.t('audio.recordTurns',{count:3,origin:locale.t('audio.edited')}));});assert.equal(f.calls.filter(c=>c.url==='/api/audio/records').length,1);
});

test('pending estimate from a replaced or disposed script cannot write its retained old leaf',async()=>{
 await locale.requestUiRoute('en');for(const disposed of [false,true])for(const failure of [false,true]){const pending=deferred(),f=await audioFixture({request:()=>pending.promise});f.handle.renderDialogue({id:'old',revision:1,turns:[]});const old=f.$('audio-dialog').querySelector('.audio-intro'),before=old.textContent;if(disposed)f.close();else await f.handle.showVoices();if(failure)pending.reject(Error('Late error'));else pending.resolve(Response.json({estimate:{seconds:90}}));await flush();assert.equal(old.textContent,before);f.close();}
});

test('actual runtime initial rejection resolves audio to coherent English without language-triggered reinitialization',async()=>{
 const runtime=locale.createUiLocale({languages:['ja'],getLocation:()=>({href:'https://example.test/read?ui=ja'}),loadCatalogue:async()=>{throw Error('Synthetic initial dictionary failure');}});const starting=runtime.initializeOnce(),f=await audioFixture({initialLocale:runtime});await starting;assert.equal(runtime.getUiLocale(),'en');assert.equal(f.$('audio-sound-settings').textContent,'Voice');assert.equal(f.$('audio-dialog').querySelector('button').textContent,'Close');assert.equal(runtime.getUiLocaleState().requested,'ja');assert.equal(runtime.getUiLocaleState().fallbackReason,'load-failed');f.close();
});

test('disposed media and guide owners consume late blobs/jobs without playback or scheduling',async()=>{
 await locale.requestUiRoute('en');for(const mode of ['media','guide']){const pending=deferred(),f=await audioFixture({request:()=>pending.promise});let task;if(mode==='media'){f.handle.setActive(session());task=f.handle.loadClip(0,true);}else task=f.handle.guideRunner.start({idempotencyKey:'same'});await flush();f.close();const before=snapshot(f);pending.resolve(mode==='media'?new Response(new Blob(['late'])):Response.json({id:'late',status:'preparing'}));await task;assert.equal(f.media.src,null);assert.equal(f.counts.media,before.media);assert.equal(f.counts.timer,before.timer);}
});

test('persisted pagehide pauses audio but retains cached UI ownership for Back restoration',async()=>{
 await locale.requestUiRoute('en');const f=await audioFixture();const event=new Event('pagehide');Object.defineProperty(event,'persisted',{value:true});f.win.dispatchEvent(event);await locale.requestUiRoute('ja');assert.equal(f.$('audio-sound-settings').textContent,locale.t('audio.sound'));f.close();await locale.requestUiRoute('en');
});

test('typed fallback activates corresponding original only on an explicit click',async t=>{
 await locale.requestUiRoute('en');const f=await audioFixture({request:(url,options)=>JSON.parse(options.body).language==='zh'?Response.json({code:'missing_translation',error:'任意文字'},{status:409}):Response.json({estimate:{seconds:12},clips:[{passageId:'p1',start:0,end:12,language:'en',text:'Only original'}]})});cleanup(t,f);const input={language:'zh',variant:'literal',parts:[{passageId:'p1',language:'zh'}]};await f.handle.prepare(input);await locale.requestUiRoute('ja');const fallback=f.$('audio-dialog').querySelectorAll('button').find(n=>n.textContent===locale.t('audio.fallback'));assert.ok(fallback);assert.equal(f.calls.filter(c=>c.url==='/api/audio/prepare').length,1);fallback.dispatchEvent(new Event('click'));await flush();const calls=f.calls.filter(c=>c.url==='/api/audio/prepare');assert.equal(calls.length,2);assert.deepEqual(JSON.parse(calls[1].options.body),{language:'en',variant:'literal',parts:[{passageId:'p1',language:'en'}]});assert.equal(input.language,'zh');assert.ok(f.$('audio-dialog').textContent.includes('Only original'));
});

test('disposed bootstrap ignores late preferences without writing native controls',async()=>{
 await locale.requestUiRoute('en');const pending=deferred(),f=await audioFixture({preferenceRequest:()=>pending.promise});f.close();const before=snapshot(f),speed=f.$('audio-speed').value;f.document.trap=true;pending.resolve(Response.json({speed:1.5}));await flush();f.document.trap=false;assert.equal(f.$('audio-speed').value,speed);assert.equal(f.document.nativeWriteAttempts||0,before.nativeWrites);assert.equal(f.counts.timer,before.timer);assert.equal(f.counts.media,before.media);
});

const sceneTransitions={
 async panel(f){await f.handle.showVoices();},
 async stop(f){await f.handle.stop();},
 async session(f){f.handle.setActive({...session(),id:'replacement-session'});},
 async clip(f){f.handle.state().active.clips[0].id='replacement-clip';},
 async clipABA(f){await f.handle.loadClip(1,false);await f.handle.loadClip(0,false);},
 async ownerABA(f){const owner=f.ownerSession.user.id;f.ownerSession.user.id='other-owner';f.document.dispatchEvent(new Event('reader:session-changed'));f.ownerSession.user.id=owner;f.document.dispatchEvent(new Event('reader:session-changed'));},
 async bookABA(f){const version=f.book.contentVersion;f.book.contentVersion='new-version';f.document.dispatchEvent(new Event('reader:ready'));f.book.contentVersion=version;f.document.dispatchEvent(new Event('reader:ready'));},
 async book(f){f.setBook({...f.book,bookId:'other-book'});},
 async disposed(f){f.close();}
};
const sceneNodeIds=new WeakMap();let sceneNodeSequence=0;
const sceneNodeId=node=>{if(!sceneNodeIds.has(node))sceneNodeIds.set(node,++sceneNodeSequence);return sceneNodeIds.get(node);};
const sceneEffects=f=>({media:f.counts.media,storage:f.counts.storage,calls:f.calls.length,uuid:f.counts.uuid,timer:f.counts.timer,clear:f.counts.clear,text:f.$('audio-dialog').textContent,player:f.$('audio-player-status').textContent,children:[...f.$('audio-dialog').querySelector('.audio-dialog-body').childNodes].map(sceneNodeId)});
for(const action of ['ask','sources'])for(const transition of Object.keys(sceneTransitions))for(const failure of [false,true])test(`scene callbacks ${action} first wait consumes ${failure?'failure':'success'} after ${transition}`,async t=>{
 await locale.requestUiRoute('en');const f=await audioFixture();cleanup(t,f);const active=session();active.clips.push({...active.clips[0],id:'clip2'});f.handle.setActive(active);const pending=deferred();let waits=0;f.win.marginaliaReader.ensurePassages=()=>{waits++;return pending.promise;};const questions=[];f.document.addEventListener('reader:audio-question',event=>questions.push(event.detail));const task=action==='ask'?f.handle.askAudioScene():f.handle.showAudioSources();await flush();assert.equal(waits,1);await sceneTransitions[transition](f);const before=sceneEffects(f);if(failure)pending.reject(Error('Stale scene failure'));else pending.resolve();await task;assert.deepEqual(sceneEffects(f),before,'stale completion has no media/storage/event/view effects');assert.equal(questions.length,0);assert.equal(waits,1,'stale source results cannot start a second passage wait');
});
for(const transition of Object.keys(sceneTransitions))for(const failure of [false,true])test(`scene callbacks sources second wait consumes ${failure?'failure':'success'} after ${transition}`,async t=>{
 await locale.requestUiRoute('en');const f=await audioFixture();cleanup(t,f);const active=session();active.clips.push({...active.clips[0],id:'clip2'});f.handle.setActive(active);const pending=deferred();let waits=0;f.win.marginaliaReader.ensurePassages=()=>++waits===1?Promise.resolve():pending.promise;const task=f.handle.showAudioSources();await flush();assert.equal(waits,2);await sceneTransitions[transition](f);const before=sceneEffects(f);if(failure)pending.reject(Error('Stale second scene failure'));else pending.resolve();await task;assert.deepEqual(sceneEffects(f),before,'second stale completion has no media/storage/view effects');
});
for(const action of ['ask','sources'])for(const failure of [false,true])test(`scene callbacks ${action} accepts pending ${failure?'failure':'success'} through locale commits`,async t=>{
 await locale.requestUiRoute('en');const f=await audioFixture();cleanup(t,f);f.handle.setActive(session());const first=deferred(),second=deferred();let waits=0;f.win.marginaliaReader.ensurePassages=()=>++waits===1?first.promise:second.promise;const questions=[];f.document.addEventListener('reader:audio-question',event=>questions.push(event.detail));const task=action==='ask'?f.handle.askAudioScene():f.handle.showAudioSources();await flush();await commitAll(f,()=>assert.equal(waits,1));
 if(action==='sources'){first.resolve();await flush();assert.equal(waits,2);await commitAll(f,()=>assert.equal(waits,2));}await locale.requestUiRoute('ja');const pending=action==='sources'?second:first;if(failure)pending.reject(Error('Untrusted scene failure'));else pending.resolve();await task;
 if(failure){assert.equal(questions.length,0);assert.equal(action==='ask'?f.$('audio-player-status').textContent:f.$('audio-dialog').querySelector('.audio-status').textContent,locale.t('audio.failure'));}
 else if(action==='ask'){assert.equal(questions.length,1);assert.match(questions[0].draft,/今聞いた部分/);assert.equal(questions[0].bookId,f.book.bookId);assert.equal(questions[0].ownerId,'synthetic-owner');}
 else{assert.equal(f.$('audio-dialog-title').textContent,locale.t('audio.sources'));assert.equal(f.$('audio-dialog').querySelector('.audio-choice strong').textContent,f.book.sections[0].paragraphs[0].original.slice(0,180));}
});

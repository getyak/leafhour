import {t,requestUiRoute} from '../app/ui-locale.mjs';
await requestUiRoute('zh-Hans');
import test from 'node:test';import assert from 'node:assert/strict';import {readFile} from 'node:fs/promises';import {createHash,webcrypto} from 'node:crypto';import vm from 'node:vm';import {createPlaybackState,createReadyClipBuffer} from '../app/audio-state.mjs';
const source=await readFile(new URL('../app/reader-audio.js',import.meta.url),'utf8');
// Legacy focused function tests now inject the real audio owner's descriptor
// formatting boundary. Actual complete-owner integration is exercised separately.
const preparedContexts=new WeakSet();
function runInAudioContext(code,context){
 if(!preparedContexts.has(context)){
  preparedContexts.add(context);context.readyClipBuffer=createReadyClipBuffer();context.t=t;context.createUiLabels=()=>({attr:(target,attr,id,params)=>target?.setAttribute?.(attr,t(id,params)),text:(target,id,params)=>{if(target)target.textContent=t(id,params);},forget(){},prune(){}});context.openImport=()=>context.importInput?.click();context.disposed=false;context.markGeneration=0;context.cancelOwnedSession=()=>{};context.cancelOwnedRequest=()=>{};context.validScope=()=>true;context.bookAudio??=null;context.media??=new EventTarget();
  context.listen=(target,type,handler)=>target?.addEventListener?.(type,handler);
  vm.runInContext(source.slice(source.indexOf('let sceneGeneration='),source.indexOf('const $=id=>')),context);
  vm.runInContext(source.slice(source.indexOf('function transport('),source.indexOf("$('audio-toggle').onclick=")),context);
  const format=vm.runInContext('format',context);
  if(context.node){const node=context.node;context.node=(tag,cls,text)=>node(tag,cls,text===undefined?undefined:format(text));}
  for(const key of ['status','playerStatus'])if(context[key]){const fn=context[key];context[key]=(text,...args)=>fn(format(text),...args);}
 }
 return vm.runInContext(code,context);
}
const navigationBindings=source.slice(source.indexOf("listen(document,'reader:page'"),source.indexOf('function bindMediaSession('));
const marking=source.slice(source.indexOf('function paintSpeakingPassage('),source.indexOf('function label('));
const functions=source.slice(source.indexOf('function resetMedia(')>=0?source.indexOf('function resetMedia('):source.indexOf('async function loadClip('),source.indexOf('async function start('));
test('stop clears local playback immediately even while remote guide cancellation stalls',async()=>{
 let release;const pending=new Promise(r=>release=r),f=fixture();
 Object.assign(f.context,{guideRunner:{cancel:()=>pending},guideResumeKey:'guide',guideRequestKey:'request',localStorage:{removeItem(){}},clearTimeout(){},player:{hidden:false},document:{body:{classList:{remove(){}}}}});
 runInAudioContext(source.slice(source.indexOf('async function stop('),source.indexOf('function resetMedia(')),f.context);
 const stopped=f.context.stop();assert.equal(f.media.paused,true);assert.equal(f.context.player.hidden,true);assert.equal(f.playback.accept(f.previous),false);
 assert.equal(await Promise.race([stopped.then(()=>true),new Promise(r=>setTimeout(()=>r(false),25))]),true);release();
});
function fixture(){const playback=createPlaybackState(),previous=playback.begin({owner:'a',book:'book',session:'s',clip:0}),elements=new Map(),messages=[];const media={src:'blob:previous',paused:false,currentTime:0,pause(){this.paused=true;},removeAttribute(k){delete this[k];},getAttribute(k){return this[k]||null;},load(){},addEventListener(){},async play(){this.paused=false;}};const context=vm.createContext({active:{id:'s',status:'generating',clips:[{id:'first',status:'ready'},{id:'next',status:'pending'}]},index:0,media,playback,blobUrl:'blob:previous',URL:{revokeObjectURL(){},createObjectURL(){return 'blob:next';}},readerSession:{user:{id:'a'}},reader:()=>({getBook:()=>({bookId:'book'})}),prefs:{speed:1,follow:true},$:(id)=>{if(!elements.has(id))elements.set(id,{attributes:{},setAttribute(key,value){this.attributes[key]=value;}});return elements.get(id);},label(){},playerStatus(text){messages.push(text);},mark(){},clearMark(){},remember(){},epoch:1,waitingPlay:null,pollTimer:null,setTimeout(){},readerFetch:async()=>({ok:true,blob:async()=>new Blob(['next'])}),api:async()=>({id:'s',status:'ready',clips:[{id:'first',status:'ready'},{id:'next',status:'ready'}]})});runInAudioContext(functions,context);return {context,previous,media,messages,playback,elements};}
test('waiting for a pending clip invalidates previous audio and continues with the ready clip',async()=>{const f=fixture();await f.context.loadClip(1,true);assert.equal(f.media.getAttribute('src'),null);assert.equal(f.playback.accept(f.previous),false);await f.context.poll('s',1);assert.equal(f.media.src,'blob:next');assert.equal(f.media.paused,false);});
test('interrupted clip never advertises an ongoing generation',async()=>{const f=fixture();f.context.active.status='interrupted';await f.context.loadClip(1,true);assert.match(f.messages.at(-1),/中断|未完成/);assert.doesNotMatch(f.messages.at(-1),/正在准备/);});
test('browsing into a neighboring chapter keeps audio active and releases automatic following',()=>{
 const f=fixture(),listeners=new Map();f.context.document={addEventListener(name,handler){listeners.set(name,handler);}};f.context.window={addEventListener(){}};f.context.autoScrollUntil=0;
 runInAudioContext(navigationBindings,f.context);
 const active=f.context.active;listeners.get('reader:chapter')({type:'reader:chapter'});assert.equal(f.context.active,active);assert.equal(f.playback.accept(f.previous),true);assert.equal(f.playback.following,false);
 f.playback.setFollowing(true);f.context.autoScrollUntil=Date.now()+10000;listeners.get('reader:chapter')({type:'reader:chapter'});assert.equal(f.playback.following,true);
});

test('turning a page suspends audio following while playback stays active',()=>{
 const f=fixture(),listeners=new Map();f.context.document={addEventListener(name,handler){listeners.set(name,handler);}};f.context.window={addEventListener(){}};f.context.autoScrollUntil=0;
 runInAudioContext(navigationBindings,f.context);
 assert.equal(typeof listeners.get('reader:page'),'function');const active=f.context.active;listeners.get('reader:page')({type:'reader:page'});
 assert.equal(f.context.active,active);assert.equal(f.playback.following,false);
});

test('audio follows an offscreen horizontal page even when its vertical bounds look visible',async()=>{
 let navigated=null;const context=vm.createContext({active:{clips:[{passageId:'p20'}]},index:0,prefs:{follow:true},playback:{following:true},autoScrollUntil:0,innerHeight:800,clearMark(){},document:{body:{dataset:{paginated:'true'}},getElementById:()=>({classList:{add(){}},setAttribute(){},getBoundingClientRect:()=>({top:150,bottom:250})})},reader:()=>({isPassageVisible:()=>false,goToPassage:id=>{navigated=id;}})});
 runInAudioContext(marking,context);await context.mark();assert.equal(navigated,'p20');
});

test('a dialogue never forces the reader to turn pages while listening to an explanation',async()=>{
 let navigated=false;const context=vm.createContext({active:{mode:'dialogue',clips:[{passageId:'p20'}]},index:0,prefs:{follow:true},playback:{following:true},autoScrollUntil:0,innerHeight:800,clearMark(){},document:{body:{dataset:{paginated:'true'}},getElementById:()=>({classList:{add(){}},setAttribute(){},getBoundingClientRect:()=>({top:150,bottom:250})})},reader:()=>({isPassageVisible:()=>false,goToPassage:()=>navigated=true})});
 runInAudioContext(marking,context);await context.mark();assert.equal(navigated,false);
});

test('seek feedback is disabled until media duration is known and describes the current position',()=>{
 const f=fixture();
 f.context.player={dataset:{expanded:'true'}};
 f.context.updateClock();assert.equal(f.elements.get('audio-seek').disabled,true);
 f.media.duration=120;f.media.currentTime=30;f.context.updateClock();
 assert.equal(f.elements.get('audio-player-line').hidden,false);
 assert.equal(f.elements.get('audio-seek').disabled,false);assert.equal(f.elements.get('audio-seek').value,'25');assert.equal(f.elements.get('audio-seek').attributes['aria-valuetext'],'0:30，共 2:00');
});
test('preparing audio exposes busy state and restores available controls after failure',async()=>{
 let reject;const pending=new Promise((_,r)=>{reject=r;});const enabled={disabled:false,isConnected:true},unavailable={disabled:true,isConnected:true},attributes={},messages=[];
 const context=vm.createContext({busy:false,panelRevision:1,epoch:1,dialog:{open:true,setAttribute(k,v){attributes[k]=v;}},body:{querySelectorAll:()=>[enabled,unavailable]},stop:async()=>{},status:(message)=>messages.push(message),api:()=>pending,crypto:{randomUUID:()=> 'fixture-id'},prefs:{narrator:'voice'},showPlayer(){},playerStatus(){}});
 runInAudioContext(source.slice(source.indexOf('async function start('),source.indexOf('function estimateLine(')),context);
 const result=context.start({mode:'selection'});await new Promise(setImmediate);
 assert.equal(enabled.disabled,true);assert.equal(attributes['aria-busy'],'true');
 reject(Error('声音服务暂时无法连接'));await result;
 assert.equal(enabled.disabled,false);assert.equal(unavailable.disabled,true);assert.equal(attributes['aria-busy'],'false');assert.equal(messages.at(-1),t('audio.failure'));
});

test('audio action clicks do not become record-list messages, while restore receipts remain visible',async()=>{
 const body={children:[],replaceChildren(){this.children=[];},append(...children){this.children.push(...children);}};
 class Element extends EventTarget{constructor(tag,cls,text){super();this.tag=tag;this.className=cls;this.textContent=text??'';this.children=[];}append(...children){this.children.push(...children);}}
 const context=vm.createContext({body,node:(...args)=>new Element(...args),panelRevision:1,panel:()=>1,unavailable:()=>false,status(){},api:async()=>({sessions:[],dialogues:[]}),exportRecords(){},importInput:{click(){}}});
 const action=source.slice(source.indexOf('const button=('),source.indexOf('\n',source.indexOf('const button=(')));
 const records=source.slice(source.indexOf('async function showRecords('),source.indexOf('function download('));
 runInAudioContext(action+'\n'+records+'\nglobalThis.openRecordsButton=button("已保存的听读",showRecords);',context);
 context.openRecordsButton.dispatchEvent(new Event('click'));await new Promise(setImmediate);
 assert.equal(body.children.filter(child=>child.className==='audio-intro').length,1);
 assert.match(body.children.find(child=>child.className==='audio-intro').textContent,/还没有听读记录/);
 assert.equal(body.children.some(child=>String(child.textContent).includes('[object ')),false);
 await context.showRecords('听读记录已恢复。');assert.equal(body.children.find(child=>child.className==='audio-intro').textContent,'听读记录已恢复。');
});

test('switching an open audio panel preserves a stable focus target without taking focus from outside',()=>{
 const oldControl={},external={},document={body:{},activeElement:oldControl},close={focus(){document.activeElement=this;}};
 const body={contains:node=>node===oldControl,replaceChildren(){if(document.activeElement===oldControl)document.activeElement=document.body;}};
 const dialog={open:true,querySelector:()=>close},context=vm.createContext({body,dialog,document,panelRevision:0,$:()=>({})});
 runInAudioContext(source.slice(source.indexOf('function panel('),source.indexOf('function status(')),context);
 context.panel('准备听读');assert.equal(document.activeElement===close,true);
 document.activeElement=external;context.panel('后台载入');assert.equal(document.activeElement===external,true);
});
test('an unverified guide candidate is inspectable without paid synthesis or editable publication controls',()=>{
 class Element{constructor(tag,cls,text){this.tag=tag;this.className=cls;this.textContent=text??'';this.children=[];}append(...items){this.children.push(...items);}setAttribute(){}}
 const body=new Element('div'),context=vm.createContext({body,node:(...args)=>new Element(...args),panel(){},button:()=>new Element('button'),reader:()=>({getBook:()=>({sections:[]})})});
 runInAudioContext(source.slice(source.indexOf('function renderGuideCandidate('),source.indexOf('function renderDialogue(')),context);
 context.renderGuideCandidate({status:'failed',transcript:{turns:[{speaker:'guide',text:'Needs review.',sourceRefs:[]}]}});
 const nodes=body.children.flatMap(x=>[x,...x.children]);assert.ok(nodes.some(x=>/未通过|未完成/.test(x.textContent)));assert.ok(nodes.some(x=>x.tag==='textarea'&&x.readOnly&&x.value==='Needs review.'));assert.equal(nodes.some(x=>/配音|保存修改/.test(x.textContent)),false);
});
test('narration continuation resumes the exact source offset and ends at the chapter boundary',()=>{
 const context=vm.createContext({active:{mode:'selection',chapterId:'c',contentVersion:'v',language:'en',variant:'literal',clips:[{passageId:'p',end:4}]},reader:()=>({getBook:()=>({contentVersion:'v',sections:[{chapterId:'c',paragraphs:[{id:'p',original:'First source.'}]}]})})});
 runInAudioContext(source.slice(source.indexOf('function nextNarrationInput('),source.indexOf('let lastGuideJob')),context);
 assert.equal(context.nextNarrationInput().from.start,4);context.active.clips[0].end=13;assert.equal(context.nextNarrationInput(),null);context.active.mode='dialogue';assert.equal(context.nextNarrationInput(),null);
});


test('a ready next clip starts downloading during output and adoption uses that same download',async()=>{
 const f=fixture(),calls=[];let finish;
 f.context.crypto=webcrypto;
 f.context.active.status='ready';f.context.active.clips=[{id:'first',status:'ready'},{id:'next',status:'ready',bytes:4,mimeType:'audio/mpeg',sha256:createHash('sha256').update('next').digest('hex')}];
 f.context.readerFetch=async(path,options={})=>{calls.push({path,signal:options.signal});return {ok:true,blob:()=>path.endsWith('/next')?new Promise(resolve=>finish=resolve):Promise.resolve(new Blob(['first']))};};
 await f.context.loadClip(0,true);assert.equal(f.media.paused,false);
 f.context.warmReadyClip();await new Promise(resolve=>setImmediate(resolve));
 assert.deepEqual(calls.map(value=>value.path),['/api/audio/clips/first','/api/audio/clips/next']);
 const adopted=f.context.loadClip(1,true);await new Promise(resolve=>setImmediate(resolve));
 assert.equal(calls.length,2,'The in-flight ready clip must not be fetched twice');
 assert.equal(f.elements.get('audio-toggle').attributes['aria-label'],t('audio.pause'),'An in-flight requested clip offers Pause');
 finish(new Blob(['next'],{type:'audio/mpeg'}));await adopted;
 assert.equal(calls.length,2);assert.equal(f.media.paused,false);assert.equal(calls[1].signal.aborted,false);
});

test('pausing cancels only future ready-clip downloading',async()=>{
 const f=fixture();let signal;
 f.context.active.clips.push({id:'later',status:'ready',bytes:5,sha256:'b'.repeat(64)});f.context.index=1;
 f.context.readerFetch=async(path,options)=>{signal=options.signal;return {ok:true,blob:()=>new Promise(()=>{})};};
 f.context.warmReadyClip();await new Promise(resolve=>setImmediate(resolve));
 assert.equal(signal.aborted,false);f.context.pauseReading();assert.equal(signal.aborted,true);assert.equal(f.media.paused,true);
});

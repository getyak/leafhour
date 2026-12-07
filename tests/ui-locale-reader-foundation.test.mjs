import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {parse} from 'acorn';
import * as locale from '../app/ui-locale.mjs';
import {mountReaderHighlights,textRange} from '../app/reader-highlights.mjs';
import * as readerPagination from '../app/reader-pagination.mjs';

// Synthetic DOM with persistent text nodes and setter traps. Actual owner
// modules run in full; only browser resources, network and B2 owners are DI.
class Element extends EventTarget {
 constructor(tag,doc,text=null){super();this.tagName=tag.toUpperCase();this.ownerDocument=doc;this.nodeType=text===null?1:3;this.childNodes=[];this.parentNode=null;this.attributes=new Map();this.dataset={};this._text=text||'';this._value='';this.style={setProperty(){}};this.hidden=false;this.disabled=false;this.open=false;this.inert=false;this.scrollTop=0;this.scrollLeft=0;this.offsetTop=0;this.offsetHeight=30;this.offsetWidth=600;this.clientHeight=400;this.className='';this.id='';}
 get children(){return this.childNodes.filter(n=>n.nodeType===1);}get parentElement(){return this.parentNode;}get firstElementChild(){return this.children[0];}get lastElementChild(){return this.children.at(-1);}
 get isConnected(){return this===this.ownerDocument?.documentElement||!!this.parentNode?.isConnected;}
 get textContent(){return this.nodeType===3?this._text:this.childNodes.map(n=>n.textContent).join('');}
 set textContent(value){if(this.nodeType===3){this._text=String(value??'');return;}this.replaceChildren();if(value!==undefined&&value!==null&&value!=='')this.append(this.ownerDocument.createTextNode(String(value)));}
 get value(){if(this.tagName==='SELECT')return this._value||this.options.find(o=>o.hasAttribute('selected'))?.value||this.options[0]?.value||'';return this._value;}
 set value(value){if(this.ownerDocument?.trap&&this.id!=='reader-ui-choice'&&['TEXTAREA','INPUT','SELECT'].includes(this.tagName))throw Error('locale wrote editing/native value: '+this.id);this._value=String(value);}
 get options(){return this.children.filter(n=>n.tagName==='OPTION');}
 get classList(){const node=this;return {contains:c=>node.className.split(/\s+/).includes(c),add(...values){node.className=[...new Set([...node.className.split(/\s+/),...values])].filter(Boolean).join(' ');},remove(...values){node.className=node.className.split(/\s+/).filter(c=>!values.includes(c)).join(' ');},toggle(c,force){const on=force??!this.contains(c);on?this.add(c):this.remove(c);return on;}};}
 setAttribute(name,value){value=String(value);this.attributes.set(name,value);if(name==='id')this.id=value;if(name==='class')this.className=value;if(name==='value')this._value=value;if(name==='hidden')this.hidden=true;if(name==='disabled')this.disabled=true;if(name.startsWith('data-'))this.dataset[name.slice(5).replace(/-([a-z])/g,(_,c)=>c.toUpperCase())]=value;}
 getAttribute(name){if(name.startsWith('data-'))return this.dataset[name.slice(5).replace(/-([a-z])/g,(_,c)=>c.toUpperCase())]??null;return this.attributes.get(name)??null;}hasAttribute(name){return this.attributes.has(name);}removeAttribute(name){this.attributes.delete(name);if(name==='hidden')this.hidden=false;}toggleAttribute(name,on){if(on??!this.hasAttribute(name))this.setAttribute(name,'');else this.removeAttribute(name);}
 append(...nodes){for(let node of nodes){if(typeof node==='string')node=this.ownerDocument.createTextNode(node);node.remove();node.parentNode=this;this.childNodes.push(node);}}prepend(...nodes){for(const node of nodes.reverse()){node.remove();node.parentNode=this;this.childNodes.unshift(node);}}
 replaceChildren(...nodes){for(const n of this.childNodes)n.parentNode=null;this.childNodes=[];this.append(...nodes);}
 remove(){if(this.parentNode){this.parentNode.childNodes=this.parentNode.childNodes.filter(n=>n!==this);this.parentNode=null;}}
 after(node){const p=this.parentNode,i=p.childNodes.indexOf(this);node.remove();node.parentNode=p;p.childNodes.splice(i+1,0,node);}
 contains(node){return node===this||this.childNodes.some(child=>child.contains(node));}
 matches(selector){return selector.split(',').some(s=>{s=s.trim();if(!s)return false;if(s.includes(' '))s=s.split(' ').at(-1);let reject=false;s=s.replace(/:not\(([^)]+)\)/g,(_,inner)=>{if(this.matches(inner))reject=true;return '';});if(reject)return false;if(s.includes(':popover-open'))return false;if(s.startsWith('#'))return this.id===s.slice(1);let valid=true;s=s.replace(/\[([^\]=]+)(?:=["']?([^\]"']*)["']?)?\]/g,(_,name,value)=>{let actual=name==='open'?(this.open?'':null):this.getAttribute(name);if(actual===null||value!==undefined&&actual!==value)valid=false;return '';});s=s.replace(/\.([\w-]+)/g,(_,c)=>{if(!this.classList.contains(c))valid=false;return '';});return valid&&(!s||s==='*'||this.tagName===s.toUpperCase());});}
 closest(selector){for(let n=this;n;n=n.parentNode)if(n.matches(selector))return n;return null;}
 querySelectorAll(selector){const out=[];for(const child of this.children){if(child.matches(selector))out.push(child);out.push(...child.querySelectorAll(selector));}return out;}
 querySelector(selector){return this.querySelectorAll(selector)[0]||null;}
 focus(){this.ownerDocument.activeElement=this;}showModal(){this.open=true;}close(){this.open=false;this.dispatchEvent(new Event('close'));}getBoundingClientRect(){return {top:100,bottom:200,left:100,right:700,width:600,height:100};}scrollIntoView(){}normalize(){}getClientRects(){return [this.getBoundingClientRect()];}
}
function fixture(html){
 const document=new EventTarget();Object.assign(document,{hidden:false,activeElement:null,trap:false,createElement:tag=>new Element(tag,document),createTextNode:text=>new Element('#text',document,text),createDocumentFragment:()=>new Element('fragment',document),hasFocus:()=>true,fonts:{ready:Promise.resolve()}});
 const root=new Element('html',document);document.documentElement=root;
 document.getElementById=id=>[root,...root.querySelectorAll('*')].find(n=>n.id===id)||null;document.querySelectorAll=s=>root.querySelectorAll(s);document.querySelector=s=>root.querySelector(s);
 const stack=[root],voids=new Set(['META','LINK','INPUT','BR','IMG','PATH']);
 for(const token of html.match(/<[^>]*>|[^<]+/g)||[]){if(token.startsWith('<!'))continue;if(token.startsWith('</')){const tag=token.slice(2,-1).toUpperCase();while(stack.length>1){if(stack.pop().tagName===tag)break;}continue;}if(token.startsWith('<')){const name=/^<([\w-]+)/.exec(token)?.[1];if(!name)continue;if(name==='html')continue;const node=document.createElement(name);for(const m of token.matchAll(/([\w-]+)(?:="([^"]*)")?/g)){if(m.index<name.length+1)continue;node.setAttribute(m[1],m[2]??'');}stack.at(-1).append(node);if(!voids.has(node.tagName)&&!token.endsWith('/>'))stack.push(node);}else stack.at(-1).append(document.createTextNode(token.replaceAll('&amp;','&').replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&#x27;',"'").replaceAll('&quot;','"')));}
 document.body=document.querySelector('body');document.activeElement=document.body;const win=new EventTarget();win.innerWidth=1400;win.innerHeight=900;win.scrollTo=win.scrollBy=()=>{};document.defaultView=win;
 const frames=new Map(),idles=new Map();let frameId=0,idleId=0;
 win.requestAnimationFrame=callback=>{frames.set(++frameId,callback);return frameId;};win.cancelAnimationFrame=id=>frames.delete(id);
 win.requestIdleCallback=(callback,options={})=>{idles.set(++idleId,{callback,options});return idleId;};win.cancelIdleCallback=id=>idles.delete(id);
 const paint=()=>{const batch=[...frames.values()];frames.clear();for(const callback of batch)callback(performance.now());};
 const runIdle=()=>{const batch=[...idles.values()];idles.clear();for(const {callback}of batch)callback({didTimeout:false,timeRemaining:()=>50});};
 return {document,win,frames,idles,paint,runIdle};
}
const syntheticBook=()=>({bookId:'synthetic-book',contentVersion:'a'.repeat(64),title:{zh:'原书标题 {reader.shell.close}',en:'Literal Source Title'},author:'原作者',description:'Original description {ui.language.label}',sourceLanguage:'en',source:{structure:'numbered_sections'},readingStart:{chapterId:'ch01',passageId:'p1'},chapters:[{id:'ch01',number:1,kind:'body',title:{zh:'真实章名',en:'Real chapter'},startPassageId:'p1'}],sections:[{chapterId:'ch01',number:1,paragraphs:[{id:'p1',original:'Literal **source** {ui.language.label}.',annotationIds:[],termIds:[],translations:{literal:{text:'已有直译 {lo}',status:'draft'},interpretive:{text:'已有意译 {li}',status:'draft'}},source:{printedPage:3}}]}],annotations:[],glossary:[]});
const tick=()=>new Promise(resolve=>setImmediate(resolve));
// Offline UI/storage are separate owners; these existing editing and timer
// probes keep their online facade while exercising the actual page modules.
const onlineReaderOffline=()=>({owner:'owner-a',chapterError:()=> 'reader.b1.chapterFailed',canPrefetch:()=>true,prefetch:(id,ensure)=>ensure(id),prefetchNext:()=>{},isOffline:()=>false,mount:()=>()=>{},refresh:async()=>{}});
const originalGlobals=new Map();function globals(values){for(const [key,value]of Object.entries(values)){originalGlobals.set(key,Object.getOwnPropertyDescriptor(globalThis,key));Object.defineProperty(globalThis,key,{value,writable:true,configurable:true});}}
function resetGlobals(){for(const [key,descriptor]of originalGlobals){if(descriptor)Object.defineProperty(globalThis,key,descriptor);else delete globalThis[key];}originalGlobals.clear();}
async function executeOwner(file,overrides={},inspection=null){
 const source=await readFile(new URL('../app/'+file,import.meta.url),'utf8'),ast=parse(source,{ecmaVersion:'latest',sourceType:'module'}),bindings={};let body=source;
 for(const declaration of ast.body.filter(n=>n.type==='ImportDeclaration')){const specifier=declaration.source.value,provided=overrides[specifier]??await import(new URL('../app/'+specifier.slice(2),import.meta.url));for(const spec of declaration.specifiers)bindings[spec.local.name]=provided[spec.imported?.name||'default'];}
 for(const n of ast.body.filter(n=>n.type==='ImportDeclaration').reverse())body=body.slice(0,n.start)+body.slice(n.end);
 const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;return await new AsyncFunction(...Object.keys(bindings),body+(inspection?'\nreturn ('+inspection+');':''))(...Object.values(bindings));
}
async function readerFixture({recordsAvailable=true,book:providedBook}={}){
 await locale.requestUiRoute('en');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),book=providedBook||syntheticBook(),records={comments:[],questions:[],highlights:[],readingSessions:[],readingMilestones:[],position:null},calls=[],writes=[],pending=[];let uuid=0;
 const selection={rangeCount:0,isCollapsed:true,toString:()=>'',anchorNode:null};f.document.getSelection=()=>selection;const timeouts=new Map();let timer=0;
 globals({document:f.document,window:f.win,location:{search:'?book=synthetic-book',pathname:'/read',origin:'https://example.test'},history:{replaceState(){}},localStorage:{getItem:()=>null,setItem:(...args)=>writes.push(args),removeItem:(...args)=>writes.push(args)},innerWidth:1400,innerHeight:900,scrollY:0,crypto:{randomUUID:()=> 'synthetic-'+ ++uuid},requestAnimationFrame:f.win.requestAnimationFrame,cancelAnimationFrame:f.win.cancelAnimationFrame,setTimeout:(fn,ms)=>{timeouts.set(++timer,{fn,ms});return timer;},clearTimeout:id=>timeouts.delete(id),setInterval:()=>++timer,clearInterval(){},matchMedia:()=>({matches:false,addEventListener(){},removeEventListener(){}}),MutationObserver:class{observe(){}disconnect(){}},ResizeObserver:class{observe(){}disconnect(){}},getSelection:()=>selection,fetch:()=>assert.fail('unexpected real transport'),Node:{TEXT_NODE:3},CustomEvent:class extends Event{constructor(name,options={}){super(name);this.detail=options.detail;}}});
 // Execute the production pre-load facade too: its page UUID belongs to boot,
 // while every effect assertion below takes its own post-boot baseline.
 const apiSource=await readFile(new URL('../app/reader-api.mjs',import.meta.url),'utf8'),apiTree=parse(apiSource,{ecmaVersion:'latest',sourceType:'module'}),facadeInitializer=apiTree.body.find(n=>n.type==='ExportNamedDeclaration'&&n.declaration?.declarations?.some(row=>row.id.name==='readerObservability')).declaration.declarations.find(row=>row.id.name==='readerObservability').init;
 const readerObservability=new Function('crypto','return ('+apiSource.slice(facadeInitializer.start,facadeInitializer.end)+');')(globalThis.crypto);
 const readerApi={readerObservability,readerOffline:onlineReaderOffline(),selectedBookId:'synthetic-book',readerSession:{user:{id:'owner-a'}},readerOwner:'owner-a',readerStorageKey:s=>s+'|owner-a|synthetic-book',readerFetch:async(url,options={})=>{calls.push({url,options});if(options.method==='POST'&&/comments|questions/.test(url))return new Promise(resolve=>pending.push({resolve,payload:JSON.parse(options.body)}));return {ok:url!=='/api/records'||recordsAvailable,json:async()=>url==='/api/records'?records:book};}};
 const ownership=await executeOwner('reader.js',{'./reader-api.mjs':readerApi,'./reader-highlights.mjs':{textRange,mountReaderHighlights:options=>mountReaderHighlights({...options,loadAnnotationModule:async()=>({mountReaderAnnotations:()=>({dispose(){},annotate(){}})})})},'./reader-presence.mjs':{mountReaderPresence:()=>({refresh(){}})},'./reader-loading.mjs':{mountReaderLoading:()=>({start:()=>1,setBook(){},finish(){}})},'./reader-pagination.mjs':{...readerPagination,mountReaderPagination:()=>({active:false,update(){},unmount(){}})},'./reader-book-actions-bootstrap.mjs':{mountReaderBookActionsBootstrap:()=>({dispose(){}})},'./reader-conversation.mjs':{mountReaderConversation:()=>({dispose(){}}),readerInteractionBlocked:()=>false}},'({listenerCount:()=>listenerDisposers.size??listenerDisposers.length,disposed:()=>readerDisposed})');
 for(let i=0;i<6;i++)await tick();assert.equal(f.document.body.dataset.ready,'true','the actual reader booted a synthetic loaded chapter');
 return {...f,ownership,session:readerApi.readerSession,book,records,calls,writes,pending,selection,timeouts,uuid:()=>uuid};
}
function click(document,node){const event=new Event('click');Object.defineProperties(event,{target:{value:node},clientY:{value:140}});document.dispatchEvent(event);}
test('opening the real notes panel with unavailable records shows its recovery state without calling a boolean as a retained form',async()=>{
 const f=await readerFixture({recordsAvailable:false});try{
  const $=id=>f.document.getElementById(id);click(f.document,$('p1'));$('show-comment').dispatchEvent(new Event('click'));
  assert.equal($('note-panel').hidden,false);assert.ok($('panel-content').textContent.length>0);assert.equal($('thought-text'),null);
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});
async function commitAll(document,check){for(const code of ['ja','zh-Hant','zh-Hans','en']){document.trap=true;const result=await locale.requestUiRoute(code);document.trap=false;assert.match(result.kind,/committed/);check(code);}}

test('actual reader boot, source Range, note IME and deferred save survive singleton commits',async()=>{
 const f=await readerFixture();try{
  const $=id=>f.document.getElementById(id),passage=$('p1'),prose=passage.querySelector('p'),text=prose.textContent;click(f.document,passage);$('show-comment').dispatchEvent(new Event('click'));
  const area=$('thought-text');assert.ok(area,'composer absent: '+$('panel-content').textContent+' selected='+f.win.marginaliaReader.getSelectedId());const form=area.closest('form');area.value='用户草稿 {reader.shell.close}';area.selectionStart=2;area.selectionEnd=7;area.composing=true;area.focus();area.dispatchEvent(new Event('input'));
  const saveEvent=new Event('submit',{cancelable:true});form.dispatchEvent(saveEvent);await tick();assert.equal(f.pending.length,1);const submission=f.pending[0].payload;area.value='新的未保存草稿';area.dispatchEvent(new Event('input'));
  const selection={node:prose.childNodes[0],start:1,end:8};Object.assign(f.selection,{rangeCount:1,isCollapsed:false,anchorNode:selection.node,toString:()=>text.slice(1,8),getRangeAt:()=>selection});
  const requests=f.calls.length,writes=f.writes.length,uuid=f.uuid(),nativeValues=['view-mode','translation-variant','preferred-language','reading-purpose','page-layout','parallelLayout','parallelStyle','parallelColor','parallelBackground'].map(id=>$(id).value);
  await commitAll(f.document,code=>{assert.equal($('reader-ui-choice').value,'system','page overrides preserve the selected system mode');assert.equal($('panel-title').textContent,locale.t('reader.b1.writeThought'));assert.equal(form.querySelector('button').textContent,locale.t('record.saving'));assert.equal(f.calls.length,requests);assert.equal(f.writes.length,writes);assert.equal(f.uuid(),uuid);assert.equal($('p1'),passage);assert.equal(passage.querySelector('p'),prose);assert.equal(prose.textContent,text);assert.equal(prose.lang,'en');assert.equal($('thought-text'),area);assert.equal(area.value,'新的未保存草稿');assert.equal(area.composing,true);assert.equal(area.selectionStart,2);assert.equal(area.selectionEnd,7);assert.equal(f.document.activeElement,area);assert.equal(f.selection.getRangeAt(0),selection);assert.deepEqual(nativeValues,['view-mode','translation-variant','preferred-language','reading-purpose','page-layout','parallelLayout','parallelStyle','parallelColor','parallelBackground'].map(id=>$(id).value));});
  f.pending[0].resolve({ok:true,json:async()=>({...submission,origin:'user',bookId:f.book.bookId})});await tick();await tick();assert.equal(area.value,'新的未保存草稿');assert.equal(f.win.marginaliaReader.getPersonalRecords().comments.length,1);assert.equal(f.win.marginaliaReader.getPersonalRecords().comments[0].id,submission.id);assert.equal(f.calls.filter(c=>c.options.method==='POST').length,1);
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

export {fixture,Element,executeOwner,globals,resetGlobals,syntheticBook,tick};

test('queued reader frames and idle callbacks cannot create identifiers or effects after disposal',async()=>{
 const f=await readerFixture();try{
  const baseline={uuid:f.uuid(),requests:f.calls.length,writes:f.writes.length};assert.ok(baseline.uuid>0,'the actual page and reader identifiers are already initialized');assert.ok(f.frames.size>0,'the real optional-observation scheduler queued a frame');
  f.win.dispatchEvent(new Event('pagehide'));assert.equal(f.ownership.disposed(),true);f.paint();f.paint();assert.ok(f.idles.size>0,'both queued paint callbacks reached the real idle boundary');f.runIdle();await tick();await tick();
  assert.deepEqual({uuid:f.uuid(),requests:f.calls.length,writes:f.writes.length},baseline,'a disposed document cannot import observation work or create any new reading effect');
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('page controls never dismiss an open note or replace its unsaved composer',async()=>{
 const f=await readerFixture();try{
  const $=id=>f.document.getElementById(id);click(f.document,$('p1'));$('show-comment').dispatchEvent(new Event('click'));
  const composer=$('thought-text');composer.value='未保存的想法';
  for(const target of [$('page-next'),$('page-previous')]){click(f.document,target);assert.equal($('note-panel').hidden,false);assert.equal($('thought-text'),composer);assert.equal(composer.value,'未保存的想法');}
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('actual reader pending failure retains the same submission and in-place retry after locale',async()=>{
 const f=await readerFixture();try{const $=id=>f.document.getElementById(id);click(f.document,$('p1'));$('show-question').dispatchEvent(new Event('click'));const area=$('thought-text'),form=area.closest('form');area.value='用户自己的问题';area.dispatchEvent(new Event('input'));form.dispatchEvent(new Event('submit',{cancelable:true}));await tick();const id=f.pending[0].payload.id;
  await locale.requestUiRoute('ja');f.pending[0].resolve({ok:false,status:409,json:async()=>({error:'untrusted remote prose {reader.shell.close}'})});await tick();await tick();assert.equal($('thought-text'),area);assert.equal(area.value,'用户自己的问题');assert.equal(form.querySelector('button').textContent,locale.t('record.retry'));assert.equal(form.querySelectorAll('p.form-status').at(-1).textContent,locale.t('receipt.note.pendingLocal'));
  form.dispatchEvent(new Event('submit',{cancelable:true}));await tick();assert.equal(f.pending.length,2);assert.equal(f.pending[1].payload.id,id);assert.deepEqual(f.pending[1].payload,f.pending[0].payload);f.pending[1].resolve({ok:true,json:async()=>({...f.pending[1].payload,origin:'user',bookId:f.book.bookId})});await tick();await tick();
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('actual atmosphere commits only cached labels without audio, mix, input or motion calls',async()=>{
 await locale.requestUiRoute('en');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),calls=[],writes=[];const motion={setActive:()=>calls.push('motion'),setScene:()=>calls.push('scene')};
 globals({document:f.document,window:f.win,location:{search:''},localStorage:{getItem:()=>null,setItem:()=>writes.push('write')},requestAnimationFrame:()=>1,CustomEvent:class extends Event{},matchMedia:()=>({matches:false,addEventListener(){},removeEventListener(){}})});f.win.matchMedia=globalThis.matchMedia;
 // innerHTML parsing only constructs trusted owner-authored static markup.
 Object.defineProperty(Element.prototype,'innerHTML',{configurable:true,set(value){const parsed=fixture('<body>'+value+'</body>');this.replaceChildren(...parsed.document.body.children);const adopt=n=>{n.ownerDocument=this.ownerDocument;n.childNodes.forEach(adopt);};this.childNodes.forEach(adopt);}});
 try{await executeOwner('reader-atmosphere.js',{'./reader-api.mjs':{readerStorageKey:x=>x},'./atmosphere-audio.mjs':{createAtmosphereAudio:()=>({start:async()=>{calls.push('play');return {stop:()=>calls.push('pause'),setMix:()=>calls.push('mix')};}})},'./hearth-motion.mjs':{createHearthMotion:()=>motion},'./nature-motion.mjs':{createNatureMotion:()=>motion}});
 const forest=f.document.querySelector('button[data-scene="forest"]');forest.dispatchEvent(new Event('click'));await tick();const controls=['atmosphere-music','atmosphere-nature','settings-atmosphere-music','settings-atmosphere-nature'].map(id=>f.document.getElementById(id)),before=calls.length,stored=writes.length,values=controls.map(c=>c.value);f.document.getElementById('atmosphere-dialog').showModal();
 await commitAll(f.document,()=>{assert.equal(calls.length,before);assert.equal(writes.length,stored);assert.deepEqual(controls.map(c=>c.value),values);assert.equal(f.document.getElementById('atmosphere-dialog').open,true);assert.equal(f.document.getElementById('atmosphere-preview-name').textContent,locale.t('reader.atmosphere.forest.name'));assert.equal(f.document.getElementById('atmosphere-play-label').textContent,locale.t('reader.atmosphere.pause'));});
 }finally{f.win.dispatchEvent(new Event('pagehide'));delete Element.prototype.innerHTML;resetGlobals();await locale.requestUiRoute('en');}
});

test('actual timer owner uses cached labels without observing or finishing its running clock',async()=>{
 await locale.requestUiRoute('en');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),book=syntheticBook(),rows={readingSessions:[],readingMilestones:[],comments:[],questions:[]},values=new Map(),effects=[],network=[],manualPending=[];let uuid=0,clock;
 const {createReadingClock}=await import('../app/reading-clock.mjs');const bridge={getBook:()=>book,getPersonalRecords:()=>rows,getSelectedId:()=>null,getAnchor:()=>({chapterId:'ch01',passageId:'p1'}),getChapterId:()=> 'ch01',areRecordsAvailable:()=>true,dismissTools(){},ensurePassages:async()=>{},getPositionSaveState:()=>({confirmed:false,durable:true}),retryPositionSave:async()=>{}};
 f.win.marginaliaReader=bridge;f.document.body.dataset.ready='true';
 const storage={get length(){return values.size;},key:i=>[...values.keys()][i]??null,getItem:k=>values.get(k)??null,setItem:(k,v)=>{effects.push('write');values.set(k,String(v));},removeItem:k=>{effects.push('remove');values.delete(k);}};
 globals({document:f.document,window:f.win,localStorage:storage,location:{search:''},crypto:{randomUUID:()=> 'session-'+ ++uuid},setInterval:()=>1,clearInterval(){},setTimeout:()=>1,clearTimeout(){},CustomEvent:class extends Event{constructor(name,options={}){super(name);this.detail=options.detail;}}});
 try{await executeOwner('reading-session.js',{'./reader-api.mjs':{readerOffline:onlineReaderOffline(),readerSession:{user:{id:'owner-a'}},selectedBookId:book.bookId,readerStorageKey:x=>x+'|owner-a',readerFetch:async(url,options)=>{network.push({url,options});const row=JSON.parse(options.body);if(row.source==='manual')return new Promise(resolve=>manualPending.push({resolve,row}));return {ok:true,json:async()=>row};}},'./paper-companion.mjs':{createPaperCompanion:()=>f.document.createElement('span')},'./reader-tools.mjs':{readerToolsReady:Promise.resolve({toolbar:{update:()=>effects.push('toolbar')}})},'./reading-clock.mjs':{createReadingClock:options=>{clock=createReadingClock({...options,now:()=>Date.parse('2026-10-18T12:00:00Z')});return new Proxy(clock,{get(target,name){const value=target[name];return typeof value==='function'?(...args)=>{effects.push('clock.'+String(name));return value.apply(target,args);}:value;}});}}});
 f.document.getElementById('reading-toggle').dispatchEvent(new Event('click'));await tick();const snapshot=clock.view();assert.equal(snapshot.status,'active');const savedValues=[...values],idCount=uuid,effectCount=effects.length,requests=network.length;
 await commitAll(f.document,()=>{assert.equal(effects.length,effectCount,'no toolbar update, clock view/checkpoint/finish or storage from locale');assert.equal(network.length,requests);const login=new URL(f.document.getElementById('reading-login').href,'https://example.test'),target=new URL(login.searchParams.get('next'),'https://example.test');assert.equal(login.searchParams.get('ui'),locale.getUiLinkLocale());assert.equal(target.searchParams.get('ui'),locale.getUiLinkLocale());assert.equal(target.searchParams.get('book'),book.bookId);assert.equal(target.searchParams.get('passage'),'p1');assert.equal(uuid,idCount);assert.deepEqual([...values],savedValues);assert.equal(f.document.getElementById('reading-state').textContent,locale.t('reader.session.state.active',{source:locale.t('reading.time.source.reader_focus')}));});assert.equal(clock.view().id,snapshot.id);
 f.document.getElementById('manual-reading-open').dispatchEvent(new Event('click'));const manual=f.document.getElementById('manual-reading'),start=f.document.getElementById('manual-reading-start'),end=f.document.getElementById('manual-reading-end');manual.querySelector('form').dispatchEvent(new Event('submit',{cancelable:true}));await tick();assert.equal(manualPending.length,1);const entry=structuredClone(manualPending[0].row),manualIdCount=uuid,manualEffects=effects.length,manualRequests=network.length,times=[start.value,end.value];
 await commitAll(f.document,()=>{assert.equal(manual.open,true);assert.deepEqual([start.value,end.value],times);assert.equal(uuid,manualIdCount);assert.equal(effects.length,manualEffects);assert.equal(network.length,manualRequests);assert.deepEqual(manualPending[0].row,entry);assert.equal(f.document.getElementById('manual-reading-save').textContent,locale.t('manual.saving'));});manualPending[0].resolve({ok:true,json:async()=>entry});await tick();await tick();assert.equal(f.document.getElementById('manual-reading-status').textContent,locale.t('manual.saved'));
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('contents owns its open lifecycle and an old close task cannot steal replacement focus',async()=>{
 const {mountContentsDialog}=await import('../app/reader-navigation.mjs');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),book=syntheticBook(),dialog=f.document.getElementById('toc-dialog'),trigger=f.document.getElementById('open-chapter'),closeTasks=[];dialog.close=()=>{dialog.open=false;closeTasks.push(()=>dialog.dispatchEvent(new Event('close')));};
 const make=()=>mountContentsDialog({document:f.document,getBook:()=>book,getChapterId:()=> 'ch01',onNavigate:()=>assert.fail('locale navigated')});
 await locale.requestUiRoute('en');const first=make();first.open(trigger);const list=f.document.getElementById('toc-list'),row=list.children[0];list.scrollTop=83;await commitAll(f.document,()=>{assert.equal(dialog.open,true);assert.equal(list.children[0],row);assert.equal(list.scrollTop,83);assert.equal(first.getOpener(),trigger);});first.unmount();assert.equal(dialog.open,false);assert.equal(trigger.getAttribute('aria-expanded'),'false');
 const replacement=make(),search=f.document.createElement('input');f.document.body.append(search);search.focus();for(const task of closeTasks.splice(0))task();assert.equal(f.document.activeElement,search,'an unopened replacement does not own the queued old close');replacement.open(trigger);const third=make();third.open(trigger);replacement.close();assert.equal(dialog.open,true,'an old close handle cannot close a newly owned modal');replacement.unmount();assert.equal(dialog.open,true,'an old owner cannot close a newly owned modal');third.unmount();for(const task of closeTasks.splice(0))task();await locale.requestUiRoute('en');
});

test('book-info keeps its popover identity and transfers ownership of a generated introduction',async()=>{
 const {mountBookIntroduction}=await import('../app/reader-navigation.mjs');await locale.requestUiRoute('en');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),book=syntheticBook();book.description='';const owner=mountBookIntroduction({document:f.document,getBook:()=>book,getChapter:()=>book.chapters[0]});f.document.dispatchEvent(new Event('reader:ready'));const description=f.document.getElementById('book-info-description'),fallback=description.childNodes[0];assert.equal(description.textContent,locale.t('reader.b1.noIntroduction'));
 await locale.requestUiRoute('ja');assert.equal(description.childNodes[0],fallback);assert.equal(description.textContent,locale.t('reader.b1.noIntroduction'));description.textContent='New AI draft {ui.language.label}';const generated=description.childNodes[0];await commitAll(f.document,()=>{assert.equal(description.childNodes[0],generated);assert.equal(description.textContent,'New AI draft {ui.language.label}');assert.equal(f.document.getElementById('book-info-title').textContent,book.title.zh);});owner.unmount();const label=f.document.getElementById('book-info-extent').textContent;await locale.requestUiRoute('ja');assert.equal(f.document.getElementById('book-info-extent').textContent,label);await locale.requestUiRoute('en');
});

test('actual public reader updates editorial names in place while source text and reading state stay fixed',async()=>{
 const book=syntheticBook();Object.assign(book,{bookId:'gutenberg-alice',visibility:'public',title:{zh:'爱丽丝梦游仙境',en:'Alice’s Adventures in Wonderland'},author:'Lewis Carroll',description:'跟着白兔进入一个熟悉的陌生世界。',source:{structure:'source_chapters'}});Object.assign(book.chapters[0],{titleAttribution:'editorial_navigation',title:{zh:'掉进兔子洞',en:'Down the Rabbit-Hole'}});
 const f=await readerFixture({book});try{
  const $=id=>f.document.getElementById(id),passage=$('p1'),prose=passage.querySelector('p'),text=prose.textContent,heading=$('chapter-text').querySelector('h1');
  assert.equal($('running-book-title').textContent,'Alice’s Adventures in Wonderland');assert.equal(heading.textContent,'Down the Rabbit-Hole');assert.equal(f.document.title,'Down the Rabbit-Hole · Leafhour');
  $('open-chapter').dispatchEvent(new Event('click'));const row=$('toc-list').children[0];$('toc-list').scrollTop=67;const before={requests:f.calls.length,writes:f.writes.length,state:JSON.stringify(f.win.marginaliaReader.getState()),book:JSON.stringify(book)};
  await locale.requestUiRoute('ja');
  assert.equal($('running-book-title').textContent,'不思議の国のアリス');assert.equal($('running-chapter').textContent,'第1章 · Down the Rabbit-Hole');assert.equal($('toc-list').children[0],row);assert.equal($('toc-list').scrollTop,67);assert.equal(row.querySelector('.toc-title-main').textContent,'Down the Rabbit-Hole');
  await locale.requestUiRoute('zh-Hans');assert.equal(heading.textContent,'掉进兔子洞');assert.equal($('running-book-title').textContent,'爱丽丝梦游仙境');
  await locale.requestUiRoute('en');assert.equal(heading.textContent,'Down the Rabbit-Hole');assert.equal($('running-book-title').textContent,'Alice’s Adventures in Wonderland');
  assert.equal($('p1'),passage);assert.equal(passage.querySelector('p'),prose);assert.equal(prose.textContent,text);assert.deepEqual({requests:f.calls.length,writes:f.writes.length,state:JSON.stringify(f.win.marginaliaReader.getState()),book:JSON.stringify(book)},before);
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('parallel settings preview follows the interface language without replacing controls or changing choices',async()=>{
 const {mountParallelSettings}=await import('../app/parallel-reading.mjs');await locale.requestUiRoute('en');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),effects=[],owner=mountParallelSettings({document:f.document,onChange:value=>effects.push(value)}),preview=f.document.getElementById('parallel-preview'),source=preview.querySelector('.parallel-original').querySelector('p'),translation=preview.querySelector('.parallel-translation').querySelector('p'),toggle=preview.querySelector('button');
 try{
  assert.equal(source.lang,'en');assert.equal(source.textContent,'Who in the world am I?');assert.equal(translation.lang,'en');assert.equal(translation.textContent,'Who am I, really?');
  toggle.dispatchEvent(new Event('click'));const expanded=toggle.getAttribute('aria-expanded');toggle.focus();
  await locale.requestUiRoute('ja');assert.equal(source.lang,'en');assert.equal(translation.lang,'ja');assert.equal(translation.textContent,'いったい私は誰なの？');assert.equal(preview.querySelector('button'),toggle);assert.equal(toggle.getAttribute('aria-expanded'),expanded);assert.equal(f.document.activeElement,toggle);assert.deepEqual(effects,[]);
  await locale.requestUiRoute('zh-Hans');assert.equal(translation.lang,'zh-Hans');assert.equal(translation.textContent,'我究竟是谁？');
  owner?.unmount?.();const final=translation.textContent;await locale.requestUiRoute('en');assert.equal(translation.textContent,final,'disposed preview has no locale listener');
 }finally{owner?.unmount?.();await locale.requestUiRoute('en');}
});

test('an English interface keeps genuine Chinese originals and source chapter headings visible through locale changes',async()=>{
 const book=syntheticBook();Object.assign(book,{bookId:'gutenberg-analects-zh',visibility:'public',sourceLanguage:'zh',title:{zh:'论语',en:'論語'},author:'Confucius',description:'',source:{structure:'source_chapters'}});Object.assign(book.chapters[0],{titleAttribution:'source',title:{zh:'學而第一',en:'學而第一'}});Object.assign(book.sections[0].paragraphs[0],{original:'學而時習之，不亦說乎？',translations:{}});
 const f=await readerFixture({book});try{
  const $=id=>f.document.getElementById(id),source=$('p1').querySelector('p'),chapter=$('chapter-text').querySelector('h1'),before=JSON.stringify(book);
  assert.equal(source.textContent,'學而時習之，不亦說乎？');assert.equal(source.lang,'zh-Hans');assert.equal(chapter.textContent,'學而第一');
  for(const code of ['ja','zh-Hans','en']){await locale.requestUiRoute(code);assert.equal($('p1').querySelector('p'),source);assert.equal(source.textContent,'學而時習之，不亦說乎？');assert.equal(chapter.textContent,'學而第一');}
  assert.equal(JSON.stringify(book),before);
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('reader owner ABA and disposal consume late saves without updating a new owner or detached composer',async()=>{
 for(const boundary of ['ownerABA','dispose']){const f=await readerFixture();try{const $=id=>f.document.getElementById(id);click(f.document,$('p1'));$('show-comment').dispatchEvent(new Event('click'));const area=$('thought-text'),form=area.closest('form');area.value='original owner draft';area.dispatchEvent(new Event('input'));form.dispatchEvent(new Event('submit',{cancelable:true}));await tick();const request=f.pending[0];await locale.requestUiRoute('ja');
 if(boundary==='ownerABA'){const owner=f.session.user;f.session.user={id:'owner-b'};f.document.dispatchEvent(new Event('reader:session-changed'));f.session.user=owner;f.document.dispatchEvent(new Event('reader:session-changed'));}else f.win.dispatchEvent(new Event('pagehide'));const before=form.textContent,writes=f.writes.length,records=f.win.marginaliaReader.getPersonalRecords().comments.length;request.resolve({ok:true,json:async()=>({...request.payload,origin:'user',bookId:f.book.bookId})});await tick();await tick();assert.equal(form.textContent,before);assert.equal(area.value,'original owner draft');assert.equal(f.writes.length,writes);assert.equal(f.win.marginaliaReader.getPersonalRecords().comments.length,records);
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}}
});

// These regressions turn the independent review's three actual-owner probes
// into assertions. Transport remains synthetic; real draft/clock owners run.
async function endingFixture({book:providedBook}={}){
 await locale.requestUiRoute('en');const f=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8')),book=providedBook||syntheticBook(),rows={readingSessions:[],readingMilestones:[],comments:[],questions:[]},values=new Map(),writes=[],pending=[],events=[],storeEffects=[];
 let uuid=0,hold=false,sourcePending=[],currentBook=book;
 const session={user:{id:'owner-a'}},reader={getBook:()=>currentBook,getPersonalRecords:()=>rows,getSelectedId:()=>null,getAnchor:()=>({chapterId:'ch01',passageId:'p1'}),getChapterId:()=> 'ch01',areRecordsAvailable:()=>true,dismissTools(){},ensurePassages:()=>hold?new Promise((resolve,reject)=>sourcePending.push({resolve,reject})):Promise.resolve(),getPositionSaveState:()=>({confirmed:true}),retryPositionSave:async()=>{}};
 f.win.marginaliaReader=reader;f.document.body.dataset.ready='true';f.document.addEventListener('reader:record-saved',event=>events.push(event.detail));
 const storage={get length(){return values.size;},key:i=>[...values.keys()][i]??null,getItem:k=>values.get(k)??null,setItem:(k,v)=>{writes.push(k);values.set(k,String(v));},removeItem:k=>{writes.push(k);values.delete(k);}};
 globals({document:f.document,window:f.win,localStorage:storage,location:{search:''},crypto:{randomUUID:()=> 'ending-'+ ++uuid},setInterval:()=>1,clearInterval(){},setTimeout:()=>1,clearTimeout(){},CustomEvent:class extends Event{constructor(name,options={}){super(name);this.detail=options.detail;}}});
 const {createReadingDraftStore}=await import('../app/reading-draft-store.mjs');
 const ownership=await executeOwner('reading-session.js',{'./reader-api.mjs':{readerOffline:onlineReaderOffline(),readerSession:session,selectedBookId:book.bookId,readerStorageKey:x=>x+'|owner-a',readerFetch:async(url,options)=>{const row=JSON.parse(options.body);if(url==='/api/comments'||url==='/api/questions')return new Promise((resolve,reject)=>pending.push({resolve,reject,row}));return {ok:true,json:async()=>row};}},'./paper-companion.mjs':{createPaperCompanion:()=>f.document.createElement('span')},'./reader-tools.mjs':{readerToolsReady:Promise.resolve({toolbar:{update(){}}})},'./reading-draft-store.mjs':{createReadingDraftStore:options=>{const store=createReadingDraftStore(options);return new Proxy(store,{get(target,name){const value=target[name];return ['begin','acknowledge','finish'].includes(name)?(...args)=>{storeEffects.push(name);return value(...args);}:value;}});}}},'({listenerCount:()=>listenerDisposers.size??listenerDisposers.length,replaceStore:store=>{drafts=store;},store:()=>drafts})');
 const $=id=>f.document.getElementById(id);$('reading-toggle').dispatchEvent(new Event('click'));await tick();$('reading-end').dispatchEvent(new Event('click'));await tick();await tick();assert.equal($('reading-ending').open,true,'actual session opens its ending composer');
 return {...f,book,session,reader,rows,values,writes,pending,events,storeEffects,ownership,$,uuid:()=>uuid,holdSource:()=>{hold=true;},sources:()=>sourcePending,setBook:value=>{currentBook=value;},cleanup:async()=>{hold=false;f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}};
}
const afterEndingBoundary=f=>({uuid:f.uuid(),posts:f.pending.length,writes:f.writes.length,events:f.events.length,text:f.$('reading-ending').textContent,value:f.$('ending-comment').value,begin:f.storeEffects.filter(x=>x==='begin').length,ack:f.storeEffects.filter(x=>x==='acknowledge').length});
function endBoundary(f,boundary){
 if(boundary==='dispose')f.document.dispatchEvent(new Event('reader:session-changed'));
 else if(boundary==='pagehide')f.win.dispatchEvent(new Event('pagehide'));
 else if(boundary==='ownerABA'){const original=f.session.user;f.session.user={id:'owner-b'};f.document.dispatchEvent(new Event('reader:session-changed'));f.session.user=original;f.document.dispatchEvent(new Event('reader:session-changed'));}
 else if(boundary==='bookABA'){f.setBook({...f.book,bookId:'book-b'});f.document.dispatchEvent(new Event('reader:ready'));f.setBook(f.book);f.document.dispatchEvent(new Event('reader:ready'));}
 else if(boundary==='store'){f.ownership.replaceStore({});}
}

test('after-reading source hydration cannot create UUID, POST, writes or UI after owner/book/store invalidation',async()=>{
 for(const boundary of ['dispose','pagehide','ownerABA','bookABA','store'])for(const outcome of ['success','failure']){
  const f=await endingFixture();try{f.$('ending-comment').value='owner A draft';f.$('ending-comment').dispatchEvent(new Event('input'));f.holdSource();f.$('save-ending-comment').dispatchEvent(new Event('click'));await tick();assert.equal(f.sources().length,1);assert.equal(f.pending.length,0);const originalStore=f.ownership.store();endBoundary(f,boundary);const before=afterEndingBoundary(f);
   outcome==='success'?f.sources()[0].resolve():f.sources()[0].reject(Error('synthetic source failure'));await tick();await tick();assert.deepEqual(afterEndingBoundary(f),before,boundary+' '+outcome+' must leave every observable save effect unchanged');if(boundary==='store')f.ownership.replaceStore(originalStore);
  }finally{await f.cleanup();}
 }
});

test('after-reading POST success and failure cannot acknowledge, persist or publish after disposal or ABA',async()=>{
 for(const boundary of ['dispose','pagehide','ownerABA','bookABA','store'])for(const outcome of ['success','failure','transport']){
  const f=await endingFixture();let originalStore;try{f.$('ending-comment').value='frozen owner A submission';f.$('ending-comment').dispatchEvent(new Event('input'));f.$('save-ending-comment').dispatchEvent(new Event('click'));await tick();assert.equal(f.pending.length,1);const request=f.pending[0];originalStore=f.ownership.store();endBoundary(f,boundary);const before=afterEndingBoundary(f);
   if(outcome==='transport')request.reject(Error('synthetic network failure'));else request.resolve(outcome==='success'?{ok:true,json:async()=>({...request.row,origin:'user',bookId:f.book.bookId})}:{ok:false,status:409,json:async()=>({error:'synthetic conflict'})});await tick();await tick();assert.deepEqual(afterEndingBoundary(f),before,boundary+' '+outcome+' must consume late results');assert.equal(f.storeEffects.filter(x=>x==='finish').length,1,'release only the captured store busy flag');if(boundary==='store')f.ownership.replaceStore(originalStore);
  }finally{if(originalStore)f.ownership.replaceStore(originalStore);await f.cleanup();}
 }
});

test('live after-reading success and 409 preserve newer input and retry the same frozen UUID across locale commits',async()=>{
 const f=await endingFixture();try{f.$('ending-comment').value='earlier submitted words';f.$('ending-comment').dispatchEvent(new Event('input'));f.$('save-ending-comment').dispatchEvent(new Event('click'));await tick();const request=f.pending[0];f.$('ending-comment').value='newer draft';f.$('ending-comment').dispatchEvent(new Event('input'));await locale.requestUiRoute('ja');request.resolve({ok:false,status:409,json:async()=>({error:'synthetic conflict'})});await tick();await tick();assert.equal(f.$('ending-comment').value,'newer draft');assert.equal(f.$('save-ending-comment').textContent,locale.t('record.retry'));f.$('save-ending-comment').dispatchEvent(new Event('click'));await tick();assert.deepEqual(f.pending[1].row,request.row,'an explicit retry checks the same submitted UUID/text');f.pending[1].resolve({ok:true,json:async()=>({...request.row,origin:'user',bookId:f.book.bookId})});await tick();await tick();assert.equal(f.events.length,1);assert.equal(f.$('ending-comment').value,'newer draft');assert.equal(f.events[0].record.text,'earlier submitted words');
 }finally{await f.cleanup();}
});

test('palette owner subscribers receive account invalidation before teardown and unsubscribe exactly',async()=>{
 const f=await readerFixture();try{const adapter=f.win.marginaliaPaletteAdapter,calls=[];const off=adapter.subscribe(()=>calls.push('unsubscribed')),active=adapter.subscribe(()=>{assert.equal(f.ownership.disposed(),false,'notify before guarded reader teardown');calls.push(adapter.getOwner());});off();off();f.session.user={id:'owner-b'};f.document.dispatchEvent(new Event('reader:session-changed'));assert.deepEqual(calls,['owner-b']);assert.equal(f.ownership.disposed(),true);active();f.document.dispatchEvent(new Event('reader:session-changed'));assert.deepEqual(calls,['owner-b']);assert.equal(f.ownership.listenerCount(),0,'fixed page listeners are released');
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
});

test('replaced reader composers and session draft lists do not accumulate page-owned listener entries',async()=>{
 const f=await readerFixture();try{click(f.document,f.document.getElementById('p1'));const fixed=f.ownership.listenerCount();let oldArea;
  for(let i=0;i<25;i++){f.document.getElementById('show-comment').dispatchEvent(new Event('click'));const area=f.document.getElementById('thought-text');if(oldArea)assert.notEqual(area,oldArea);oldArea=area;assert.equal(f.ownership.listenerCount(),fixed,'dynamic composer listeners must not enter the page registry');f.document.getElementById('panel-tab-annotations').dispatchEvent(new Event('click'));assert.equal(f.ownership.listenerCount(),fixed);const writes=f.writes.length;area.value='detached input';area.dispatchEvent(new Event('input'));assert.equal(f.writes.length,writes,'detached view handlers are inert');}
 }finally{f.win.dispatchEvent(new Event('pagehide'));resetGlobals();await locale.requestUiRoute('en');}
 const session=await endingFixture();try{session.$('ending-comment').value='retained list draft';session.$('ending-comment').dispatchEvent(new Event('input'));const fixed=session.ownership.listenerCount();let oldButton;
  for(let i=0;i<25;i++){session.$('reading-drafts-open').dispatchEvent(new Event('click'));const button=session.$('reading-drafts-list').querySelector('button');assert.ok(button);if(oldButton)assert.notEqual(button,oldButton);oldButton=button;assert.equal(session.ownership.listenerCount(),fixed,'repeated list open must retain only fixed page listeners');session.$('reading-drafts').close();}
 }finally{await session.cleanup();}
});

test('after-reading opening cannot activate drafts or reopen UI after deferred source and owner disposal',async()=>{
 for(const outcome of ['success','failure']){const f=await endingFixture();try{f.$('reading-ending').close();f.holdSource();f.$('reading-end').dispatchEvent(new Event('click'));await tick();assert.equal(f.sources().length,1);f.document.dispatchEvent(new Event('reader:session-changed'));const before=afterEndingBoundary(f);outcome==='success'?f.sources()[0].resolve():f.sources()[0].reject(Error('synthetic opening failure'));await tick();await tick();assert.deepEqual(afterEndingBoundary(f),before);assert.equal(f.$('reading-ending').open,false);
 }finally{await f.cleanup();}}
});

test('after-reading chapter captions follow UI language while their original quote and unsaved thought remain intact',async()=>{
 const book=syntheticBook();Object.assign(book,{bookId:'gutenberg-alice',visibility:'public'});Object.assign(book.chapters[0],{titleAttribution:'editorial_navigation',title:{zh:'掉进兔子洞',en:'Down the Rabbit-Hole'}});const f=await endingFixture({book});
 try{
  const caption=f.$('ending-source-label'),source=f.$('ending-source'),original=source.textContent,thought=f.$('ending-comment');thought.value='Unsent 私人 thought';thought.focus();
  assert.match(caption.textContent,/Down the Rabbit-Hole/);assert.doesNotMatch(caption.textContent,/掉进兔子洞/);const before={uuid:f.uuid(),writes:f.writes.length,posts:f.pending.length};
  await locale.requestUiRoute('zh-Hans');assert.match(caption.textContent,/掉进兔子洞/);await locale.requestUiRoute('ja');assert.match(caption.textContent,/Down the Rabbit-Hole/);
  assert.equal(f.$('ending-source'),source);assert.equal(source.textContent,original);assert.equal(f.$('ending-comment'),thought);assert.equal(thought.value,'Unsent 私人 thought');assert.equal(f.document.activeElement,thought);assert.deepEqual({uuid:f.uuid(),writes:f.writes.length,posts:f.pending.length},before);
 }finally{await f.cleanup();}
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {mountReaderImmersion as mountBaseImmersion} from '../app/reader-immersion.mjs';
import {mountGlobalReading} from '../app/reader-dock.mjs';
import {createParallelPair} from '../app/parallel-reading.mjs';
import {requestUiRoute,bindUi} from '../app/ui-locale.mjs';

test.beforeEach(async()=>{await requestUiRoute('zh-Hans');});

class Element extends EventTarget{
  constructor(){super();this.children=[];this.attributes=new Map();this.dataset={};this.hidden=false;this.inert=false;this.classes=new Set();this.classList={contains:name=>this.classes.has(name),toggle:(name,active)=>active?this.classes.add(name):this.classes.delete(name)};}
  append(...nodes){this.children.push(...nodes);}
  set textContent(value){this.children=[];this.text=String(value);}
  get textContent(){return this.text??this.children.map(child=>child.textContent??'').join('');}
  contains(node){return node===this||this.children.some(child=>child===node||child.contains?.(node));}
  setAttribute(name,value){this.attributes.set(name,String(value));}
  getAttribute(name){return this.attributes.get(name);}
  querySelector(selector){return selector==='.quiet-label'?this.children.find(child=>child.className==='quiet-label')||null:this.firstControl||null;}
  querySelectorAll(selector){const attrs=selector.split(',').map(part=>part.slice(1,-1));const walk=node=>node.children.flatMap(child=>[...(attrs.some(attr=>child.attributes.has(attr))?[child]:[]),...walk(child)]);return walk(this);}
  focus(){this.focused=true;}
}
function fixture(){
  const document=new EventTarget(),nodes=new Map(['reading-header','exit-focus','focus-fullscreen','enter-focus','immersive-reading'].map(id=>[id,new Element()]));
  Object.assign(document,{body:new Element(),documentElement:new Element(),getElementById:id=>nodes.get(id),createElement:()=>new Element(),querySelector:()=>null,fullscreenEnabled:true,fullscreenElement:null});
  const icon=new Element(),label=new Element();label.className='quiet-label';nodes.get('enter-focus').append(icon,label);
  let requests=0;document.documentElement.requestFullscreen=async()=>{requests++;document.fullscreenElement=document.documentElement;document.dispatchEvent(new Event('fullscreenchange'));};
  document.exitFullscreen=async()=>{document.fullscreenElement=null;document.dispatchEvent(new Event('fullscreenchange'));};
  return {document,nodes,requests:()=>requests};
}

function mountReading(options){const owner=mountBaseImmersion(options),reading=mountGlobalReading({...options,immersion:owner});return {...owner,toggleReading:reading.toggleReading,exitReading:reading.exitReading,unmount(){reading.dispose();owner.unmount();}};}
function readingFixture(){
 const f=fixture();for(const id of ['reader-dock-immersion','reader-exit-fullscreen'])f.nodes.set(id,new Element());
 return f;
}
const settle=async()=>{for(let i=0;i<12;i++)await Promise.resolve();};

test('the global reading action enters one quiet layout and restores the preceding view on exit',async()=>{
 const mountReaderImmersion=mountReading,{document,nodes,requests}=readingFixture(),changes=[],layouts=[];
 const control=nodes.get('reader-dock-immersion'),exit=nodes.get('reader-exit-fullscreen');
 const owner=mountReaderImmersion({document,beforeLayout:()=>({passageId:'p2',offset:84}),afterLayout:a=>layouts.push(a),onReadingChange:active=>changes.push(active)});
 owner.setFocused(false);control.dispatchEvent(new Event('click'));await settle();
 assert.equal(document.body.dataset.readingImmersive,'true');assert.equal(nodes.get('reading-header').inert,true);assert.equal(requests(),1);assert.equal(exit.hidden,false);assert.equal(control.getAttribute('aria-pressed'),'true');
 exit.dispatchEvent(new Event('click'));await settle();
 assert.equal(document.body.dataset.readingImmersive,'false');assert.equal(document.fullscreenElement,null);assert.equal(document.body.classList.contains('is-focused'),false);assert.equal(control.focused,true);assert.deepEqual(changes,[true,false]);
 assert.ok(layouts.some(a=>a?.passageId==='p2'&&a.offset===84));owner.unmount();control.dispatchEvent(new Event('click'));await settle();assert.equal(requests(),1);
});

test('global reading remains available without native fullscreen and Escape has a visible matching exit',async()=>{
 const mountReaderImmersion=mountReading;
 for(const unsupported of [true,false]){
  const {document,nodes}=readingFixture();if(unsupported)document.fullscreenEnabled=false;else document.documentElement.requestFullscreen=async()=>{throw Error('Denied');};
  const owner=mountReaderImmersion({document});nodes.get('reader-dock-immersion').dispatchEvent(new Event('click'));await settle();
  assert.equal(document.body.dataset.readingImmersive,'true');assert.equal(nodes.get('reader-exit-fullscreen').hidden,false);assert.equal(document.fullscreenElement,null);
  await owner.handleKeydown({key:'Escape',target:{closest:()=>null},preventDefault(){}});assert.equal(document.body.dataset.readingImmersive,'false');assert.equal(nodes.get('reader-exit-fullscreen').hidden,true);owner.unmount();
 }
});

test('an exit during a pending reading entry restores the page and releases a late owned fullscreen entry',async()=>{
 const mountReaderImmersion=mountReading,{document}=readingFixture(),changes=[];let finish;
 document.documentElement.requestFullscreen=()=>new Promise(resolve=>{finish=()=>{document.fullscreenElement=document.documentElement;document.dispatchEvent(new Event('fullscreenchange'));resolve();};});
 const owner=mountReaderImmersion({document,onReadingChange:active=>changes.push(active)});assert.equal(typeof owner.toggleReading,'function');
 owner.setFocused(false);const pending=owner.toggleReading();assert.equal(document.body.dataset.readingImmersive,'true');await owner.exitReading();assert.equal(document.body.dataset.readingImmersive,'false');
 finish();await pending;assert.equal(document.fullscreenElement,null);assert.equal(document.body.classList.contains('is-focused'),false);assert.deepEqual(changes,[true,false]);owner.unmount();
});

test('browser fullscreen exit and a deliberately opened AI workspace both leave global reading',async()=>{
 const mountReaderImmersion=mountReading,{document,nodes}=readingFixture(),changes=[],chat=new Element();chat.open=false;nodes.set('reader-conversation',chat);
 const owner=mountReaderImmersion({document,onReadingChange:active=>changes.push(active)});assert.equal(typeof owner.toggleReading,'function');await owner.toggleReading();
 document.fullscreenElement=null;document.dispatchEvent(new Event('fullscreenchange'));assert.equal(document.body.dataset.readingImmersive,'false');
 await owner.toggleReading();chat.open=true;document.dispatchEvent(new Event('reader:chat-layout'));await settle();assert.equal(document.body.dataset.readingImmersive,'false');assert.equal(document.fullscreenElement,null);assert.deepEqual(changes,[true,false,true,false]);owner.unmount();
});

test('settling native fullscreen never restores an old anchor after the reader moves',async()=>{
 for(const deny of [true,false]){
  const {document}=readingFixture();let finish,anchor={passageId:'p1',offset:80};
  document.documentElement.requestFullscreen=()=>new Promise((resolve,reject)=>{finish=()=>{if(deny)reject(Error('Denied'));else{document.fullscreenElement=document.documentElement;document.dispatchEvent(new Event('fullscreenchange'));resolve();}};});
  const owner=mountReading({document,beforeLayout:()=>({...anchor}),afterLayout:value=>{if(value)anchor=value;}});
  const pending=owner.toggleReading();anchor={passageId:'p2',offset:60};document.dispatchEvent(new Event('reader:page'));finish();await pending;
  assert.equal(anchor.passageId,'p2');owner.unmount();
 }
});

test('reading opens immersive before JavaScript and bilingual labels only describe accessible groups',async()=>{
  const html=await readFile(new URL('../app/index.html',import.meta.url),'utf8');assert.ok(/<body[^>]*class="is-focused"/.test(html),'first paint must already be immersive');
  const {document}=fixture(),layers=[{kind:'original',label:'原文',text:'Source.'},{kind:'translation',label:'直译',text:'译文。'}];
  const pair=createParallelPair({document,layers,variant:'literal',passageId:'p1',prose:layer=>Object.assign(new Element(),{textContent:layer.text})});
  assert.equal(pair.children[0].getAttribute('aria-label'),'原文');assert.equal(pair.children[1].getAttribute('aria-label'),'直译');
  assert.equal(pair.children.some(column=>column.children.some(node=>node.className==='pair-label')),false);
});

test('tool visibility and browser fullscreen are independent, including a browser-initiated exit',async()=>{
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs').catch(()=>({}));assert.equal(typeof mountReaderImmersion,'function');
  const {document,nodes,requests}=fixture(),reader=mountReaderImmersion({document});
  const firstControl=new Element();nodes.get('reading-header').firstControl=firstControl;
  assert.equal(document.body.classList.contains('is-focused'),true);assert.equal(nodes.get('reading-header').inert,true);assert.equal(requests(),0);
  reader.toggleTools();assert.equal(nodes.get('reading-header').inert,false);assert.equal(document.body.dataset.readingTools,'open');
  assert.equal(firstControl.focused,true,'expanded navigation must be reachable in forward tab order');
  await reader.toggleFullscreen();assert.equal(requests(),1);assert.equal(document.body.dataset.fullscreen,'true');assert.equal(nodes.get('reading-header').inert,true);
  reader.toggleTools();assert.equal(document.fullscreenElement,document.documentElement,'opening navigation must keep fullscreen');
  document.fullscreenElement=null;document.dispatchEvent(new Event('fullscreenchange'));
  assert.equal(document.body.dataset.fullscreen,'false');assert.equal(document.body.classList.contains('is-focused'),true);assert.equal(nodes.get('enter-focus').getAttribute('aria-label'),'全屏阅读');
  reader.setFocused(false);assert.equal(nodes.get('reading-header').inert,false);
});

test('a rejected fullscreen request keeps immersion and announces an honest fallback',async()=>{
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs').catch(()=>({}));assert.equal(typeof mountReaderImmersion,'function');
  const {document}=fixture(),messages=[];document.documentElement.requestFullscreen=async()=>{throw Error('Denied');};
  const reader=mountReaderImmersion({document,announce:text=>messages.push(text)});
  assert.equal(await reader.toggleFullscreen(),false);assert.equal(document.body.classList.contains('is-focused'),true);assert.equal(document.body.dataset.fullscreen,'false');assert.match(messages[0],/沉浸阅读/);
});

test('tools geometry notification observes the committed header visibility exactly once per transition',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,nodes}=fixture(),states=[];
 const reader=mountReaderImmersion({document,onToolsLayout:()=>states.push({inert:nodes.get('reading-header').inert,open:document.body.dataset.readingTools})});
 reader.showTools({focus:false});reader.showTools({focus:false});reader.closeTools();reader.closeTools();reader.unmount();reader.showTools();
 assert.deepEqual(states,[{inert:false,open:'open'},{inert:true,open:'closed'}]);
});

test('nonmodal reading chat leaves page tool dismissal usable without stealing chat interactions',async()=>{
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document}=fixture();
  document.querySelector=selector=>selector.includes(':not(.library-chat-dialog)')?null:{open:true};
  const reader=mountReaderImmersion({document});reader.toggleTools();
  const outside=new Event('click');Object.assign(outside,{detail:0,button:0});Object.defineProperty(outside,'target',{value:{closest:()=>null}});document.dispatchEvent(outside);
  assert.equal(document.body.dataset.readingTools,'closed');
  reader.toggleTools();const inside=new Event('click');Object.assign(inside,{detail:0,button:0});Object.defineProperty(inside,'target',{value:{closest:()=>({tagName:'DIALOG'})}});document.dispatchEvent(inside);
  assert.equal(document.body.dataset.readingTools,'open');
});

test('immersive reading keeps the chapter heading and side tools quiet by default',async()=>{
  const html=await readFile(new URL('../app/index.html',import.meta.url),'utf8');
  assert.match(html,/<body[^>]*data-reading-tools="closed"/,'the side reading-tools panel starts collapsed');
  assert.match(html,/id="reading-tools-panel"[^>]*aria-hidden="true"[^>]*inert/,'the panel is inert and hidden until opened');
  const heading=/<header class="chapter-heading"[\s\S]*?<\/header>/.exec(html)?.[0];assert.ok(heading);assert.equal(heading.includes('<button'),false,'chapter content keeps no standalone tool control');
  assert.equal(html.split('id="listen-chapter"').length-1,1,'the single listen entry stays in the collapsible panel');
  assert.match(html,/id="open-chapter"[^>]*disabled/,'the chapter chooser is inert until the book is ready');
});

// GET-184: the floating immersion/fullscreen pair is gone; explicit show/close
// hooks drive the revealed header and fullscreen failure returns to the pill.
test('immersion exposes show and close hooks and no floating control remains in the reader shell',async()=>{
  const html=await readFile(new URL('../app/index.html',import.meta.url),'utf8');
  assert.equal(html.includes('id="exit-focus"'),false,'the floating tools entry is removed');
  assert.equal(html.includes('id="focus-fullscreen"'),false,'the floating fullscreen control is removed');
  assert.equal(html.includes('class="focus-actions"'),false);
  assert.match(html,/id="reading-tools-trigger"/,'the reading pill is the sole floating entry');
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs');
  const {document,nodes}=fixture(),reader=mountReaderImmersion({document});
  reader.showTools();assert.equal(document.body.dataset.readingTools,'open');assert.equal(nodes.get('reading-header').inert,false);
  reader.closeTools();assert.equal(document.body.dataset.readingTools,'closed');assert.equal(nodes.get('reading-header').inert,true);
});

test('a failed fullscreen request returns focus to the visible pill fallback',async()=>{
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs');
  const {document,nodes}=fixture();document.documentElement.requestFullscreen=async()=>{throw Error('Denied');};
  const pill=new Element();nodes.set('reading-tools-trigger',pill);
  const reader=mountReaderImmersion({document,announce(){},focusReturn:()=>pill});
  nodes.get('enter-focus').focus();await reader.toggleFullscreen();
  assert.equal(pill.focused,true,'fullscreen failure restores the visible pill, not a removed floating control');
});

test('locale changes update fullscreen labels without changing tools, focus or layout',async()=>{
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs');
  const {document,nodes,requests}=fixture();let layouts=0;
  const icon=nodes.get('enter-focus').children[0];
  const reader=mountReaderImmersion({document,beforeLayout(){layouts++;},afterLayout(){layouts++;}});
  reader.showTools({focus:false});
  const control=nodes.get('enter-focus'),opener=new Element();document.activeElement=opener;
  const before={inert:nodes.get('reading-header').inert,tools:document.body.dataset.readingTools,focused:document.body.classList.contains('is-focused')};
  await requestUiRoute('en');
  const label=control.querySelector('.quiet-label');
  assert.equal(label.textContent,'Full screen');assert.equal(control.getAttribute('aria-label'),'Full-screen reading');
  assert.equal(control.children[0],icon,'locale changes preserve the fullscreen icon');
  assert.equal(control.children.length,2,'locale changes reuse the existing label');
  assert.deepEqual({inert:nodes.get('reading-header').inert,tools:document.body.dataset.readingTools,focused:document.body.classList.contains('is-focused')},before);
  assert.equal(document.activeElement,opener);assert.equal(layouts,0);assert.equal(requests(),0);
  await reader.toggleFullscreen();const completedLayouts=layouts;
  await requestUiRoute('ja');assert.equal(label.textContent,'全画面を終了');assert.equal(control.getAttribute('aria-label'),'全画面を終了');
  assert.equal(requests(),1);assert.equal(layouts,completedLayouts);assert.equal(document.fullscreenElement,document.documentElement);
  await requestUiRoute('zh-Hant');assert.equal(label.textContent,'結束全螢幕');assert.equal(control.children[0],icon);assert.equal(control.children.length,2);
  reader.unmount();const detached=label.textContent;await requestUiRoute('en');assert.equal(label.textContent,detached);
});

test('unmount fences a pending fullscreen result from a replacement owner',async()=>{
  const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document}=fixture();
  let reject,layouts=0;const notices=[];document.documentElement.requestFullscreen=()=>new Promise((_,r)=>reject=r);
  const old=mountReaderImmersion({document,afterLayout(){layouts++;},announce:text=>notices.push(text)}),pending=old.toggleFullscreen();
  old.unmount();const next=mountReaderImmersion({document});next.setFocused(false);
  reject(Error('Late browser denial'));assert.equal(await pending,false);
  assert.equal(document.body.classList.contains('is-focused'),false);assert.equal(layouts,0);assert.deepEqual(notices,[]);
  document.fullscreenElement=document.documentElement;document.dispatchEvent(new Event('fullscreenchange'));
  assert.equal(document.body.classList.contains('is-focused'),false,'removed event handlers cannot restore old layout');
  next.unmount();
});

test('parallel reveal labels change in place without revealing text again or replacing source nodes',async()=>{
  const {document}=fixture(),revealed=new Set();let changes=0;
  const pair=createParallelPair({document,passageId:'parallel-locale',variant:'literal',revealed,onReveal:change=>{changes++;change();},layers:[{kind:'original',label:'原文',lang:'en',text:'The original stays literal.'},{kind:'translation',label:'直译',lang:'zh-Hans',text:'已有译文保持原样。'}],prose:layer=>Object.assign(new Element(),{textContent:layer.text,lang:layer.lang})});
  const off=bindUi(pair),original=pair.children[0].children[0],column=pair.children[1],toggle=column.children[0],translation=column.children[1].children[0];
  const event=new Event('click');toggle.dispatchEvent(event);assert.equal(changes,1);assert.equal(revealed.has('parallel-locale:literal'),true);
  for(const [code,label] of [['en','Hide translation'],['ja','訳文を隠す'],['zh-Hant','收起譯文'],['zh-Hans','收起译文']]){
    await requestUiRoute(code);assert.equal(toggle.textContent,label);assert.equal(column.dataset.revealed,'true');assert.equal(toggle.getAttribute('aria-expanded'),'true');
    assert.equal(pair.children[0].children[0],original);assert.equal(column.children[1].children[0],translation);assert.equal(original.textContent,'The original stays literal.');assert.equal(original.lang,'en');assert.equal(translation.textContent,'已有译文保持原样。');assert.equal(changes,1);
  }
  off();
});

// GET-229: these call the production controller, with API fakes only for the
// failure/race boundary. Browser-reserved Escape is verified separately.
test('a delivered F / Escape uses the same native state and a visible exit action',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,nodes,requests}=fixture();
 const exit=new Element();nodes.set('reader-exit-fullscreen',exit);document.activeElement=exit;
 const reader=mountReaderImmersion({document});assert.equal(exit.hidden,true);
 const key=key=>({key,target:{closest:()=>null},preventDefault(){this.defaultPrevented=true;}});
 await reader.handleKeydown(key('f'));assert.equal(requests(),1);assert.equal(exit.hidden,false);
 await reader.handleKeydown(key('Escape'));assert.equal(document.fullscreenElement,null);assert.equal(exit.hidden,true);
 await reader.handleKeydown(key('Escape'));assert.equal(requests(),1,'Escape can never enter fullscreen');
 await reader.handleKeydown(key('f'));exit.dispatchEvent(new Event('click'));await Promise.resolve();assert.equal(document.fullscreenElement,null);
 reader.unmount();exit.dispatchEvent(new Event('click'));assert.equal(requests(),2);
});
test('fullscreen shortcuts leave composition, text, modified and held keys alone',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,requests}=fixture();const reader=mountReaderImmersion({document});
 for(const patch of [{isComposing:true},{keyCode:229},{repeat:true},{ctrlKey:true},{metaKey:true},{altKey:true},{shiftKey:true},{defaultPrevented:true},{target:{isContentEditable:true}},{target:{closest:()=>({})}}]){
  await reader.handleKeydown({key:'f',target:{closest:()=>null},preventDefault(){throw Error('claimed an editing key');},...patch});
 }
 document.dispatchEvent(new Event('compositionstart'));await reader.handleKeydown({key:'f',target:{closest:()=>null},preventDefault(){throw Error('composition claimed');}});document.dispatchEvent(new Event('compositionend'));
 assert.equal(requests(),0);reader.unmount();
});
test('pending and failed exits never invent a successful exit or reenter after an external exit',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,nodes,requests}=fixture();const exit=new Element();nodes.set('reader-exit-fullscreen',exit);const notices=[];
 const reader=mountReaderImmersion({document,announce:v=>notices.push(v)});await reader.toggleFullscreen();let reject,calls=0;document.exitFullscreen=()=>{calls++;return new Promise((_,r)=>reject=r);};
 const pending=reader.exitFullscreen();assert.equal(exit.hidden,false);assert.equal(document.body.dataset.fullscreen,'true');assert.equal(await reader.exitFullscreen(),false);assert.equal(calls,1);
 reject(Error('Denied'));assert.equal(await pending,false);assert.equal(exit.hidden,false);assert.equal(notices.length,1);
 document.fullscreenElement=null;document.dispatchEvent(new Event('fullscreenchange'));assert.equal(exit.hidden,true);assert.equal(await reader.exitFullscreen(),false);assert.equal(requests(),1);reader.unmount();
});
test('unavailable API, fullscreenerror and disposed input keep real state and release ownership',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,nodes,requests}=fixture();document.fullscreenEnabled=false;const exit=new Element();nodes.set('reader-exit-fullscreen',exit);const notices=[];
 const reader=mountReaderImmersion({document,announce:v=>notices.push(v)});assert.equal(await reader.toggleFullscreen(),false);assert.equal(exit.hidden,true);assert.equal(requests(),0);
 document.fullscreenElement=document.documentElement;document.dispatchEvent(new Event('fullscreenchange'));assert.equal(exit.hidden,false,'native exit stays available even when entry is unsupported');assert.equal(nodes.get('enter-focus').hidden,false);
 await reader.exitFullscreen();assert.equal(exit.hidden,true);reader.unmount();document.fullscreenElement=document.documentElement;document.dispatchEvent(new Event('fullscreenerror'));assert.equal(exit.hidden,true);
});
test('a rejected exit that raced an external native exit reports the observed result',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document}=fixture(),notices=[];const reader=mountReaderImmersion({document,announce:v=>notices.push(v)});await reader.toggleFullscreen();let reject;document.exitFullscreen=()=>new Promise((_,r)=>reject=r);const pending=reader.exitFullscreen();document.fullscreenElement=null;document.dispatchEvent(new Event('fullscreenchange'));reject(Error('Already exited'));assert.equal(await pending,true);assert.deepEqual(notices,[]);reader.unmount();
});
test('expanded reader tools provide the header exit without obscuring it with a second button',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,nodes}=fixture(),exit=new Element(),pill=new Element();nodes.set('reader-exit-fullscreen',exit);const reader=mountReaderImmersion({document,focusReturn:()=>pill});await reader.toggleFullscreen();assert.equal(exit.hidden,false);document.activeElement=exit;reader.showTools({focus:false});assert.equal(exit.hidden,true);assert.equal(pill.focused,true);assert.equal(nodes.get('enter-focus').hidden,false);reader.closeTools();assert.equal(exit.hidden,false);reader.unmount();
});
test('repeated mounts release every owned element/document listener including IME and native errors',async()=>{
 const {mountReaderImmersion}=await import('../app/reader-immersion.mjs'),{document,nodes}=fixture(),exit=new Element();nodes.set('reader-exit-fullscreen',exit);const owners=[document,...nodes.values()],live=new Set();
 for(const target of owners){const add=target.addEventListener.bind(target),remove=target.removeEventListener.bind(target);target.addEventListener=(name,fn,options)=>{live.add(fn);add(name,fn,options);};target.removeEventListener=(name,fn,options)=>{live.delete(fn);remove(name,fn,options);};}
 for(let i=0;i<12;i++){const reader=mountReaderImmersion({document});await reader.toggleFullscreen();await reader.exitFullscreen();assert.ok(live.size>0);reader.unmount();reader.unmount();assert.equal(live.size,0);}
});

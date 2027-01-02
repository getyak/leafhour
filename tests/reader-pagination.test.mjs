import test from 'node:test';
import assert from 'node:assert/strict';
import {normalizeAppearance,openingReadingPreferences} from '../app/reading-preferences.mjs';
import {requestUiRoute} from '../app/ui-locale.mjs';
import {captureReadingLayerAnchor,scrollAnchorTarget} from '../app/reader-page-inputs.mjs';
const pagination=()=>import('../app/reader-pagination.mjs').catch(()=>({}));
test.beforeEach(async()=>{await requestUiRoute('zh-Hans');});

test('a reading view switch retains the same displayed layer and falls back across different text',()=>{
 const original={lang:'en',dataset:{readingLayer:'original'},closest:()=>null,getBoundingClientRect:()=>({top:-100,bottom:500,height:600})};
 const translation={...original,lang:'zh',dataset:{readingLayer:'translation',variant:'literal'}};
 let shown=[original];
 const passage={querySelectorAll:()=>shown};
 const text={querySelector:()=>passage},position={passageId:'p1',offset:-128,withinParagraph:.2};
 const shared=captureReadingLayerAnchor(text,position,80,'parallel');
 assert.deepEqual(shared,{...position,readingLayer:{kind:'original',lang:'en',variant:undefined,position:{offset:-100,withinParagraph:.3}}});
 assert.deepEqual(scrollAnchorTarget(text,shared),{node:original,position:shared.readingLayer.position});
 assert.equal(captureReadingLayerAnchor(text,position,80,'zh'),position);
 shown=[translation];
 assert.deepEqual(scrollAnchorTarget(text,shared),{node:passage,position:shared});
 const translated=captureReadingLayerAnchor(text,position,80,'parallel');
 assert.deepEqual(scrollAnchorTarget(text,translated),{node:translation,position:translated.readingLayer.position});
 assert.equal(captureReadingLayerAnchor(text,position,510,'parallel'),position);
 shown=[{...translation,dataset:{...translation.dataset,variant:'interpretive'}}];
 assert.deepEqual(scrollAnchorTarget(text,translated),{node:passage,position:translated});
 shown=[{...translation,lang:'ja'}];
 assert.deepEqual(scrollAnchorTarget(text,translated),{node:passage,position:translated});
 shown=[{...translation,getBoundingClientRect:()=>({top:0,bottom:0,height:0})}];
 assert.deepEqual(scrollAnchorTarget(text,translated),{node:passage,position:translated});
});

test('a paper fragment carries its displayed layer into a reflow and persists a plain page anchor on return',async()=>{
 const {capturePagedReadingLayerAnchor,pageRestorePoint}=await import('../app/reader-page-inputs.mjs');
 const r=(left,top,height)=>({left,right:left+420,top,bottom:top+height,height});
 const bounds={left:0,right:500,top:0,bottom:650};
 const original={lang:'en',dataset:{readingLayer:'original'},closest:()=>null,getClientRects:()=>[r(-540,460,100),r(0,32,500)],getBoundingClientRect:()=>({height:500})};
 const passage={querySelectorAll:()=>[original],getClientRects:()=>[r(-540,430,140),r(0,25,560)]};
 const text={querySelector:()=>passage},viewport={getBoundingClientRect:()=>bounds,scrollLeft:540};
 const paper={passageId:'p1',offset:25,withinParagraph:.2};
 const layer=capturePagedReadingLayerAnchor(text,viewport,paper,'parallel');
 assert.deepEqual(layer.readingLayer,{kind:'original',lang:'en',variant:undefined,position:{offset:32,withinParagraph:1/6}});
 assert.equal(capturePagedReadingLayerAnchor(text,viewport,paper,'zh'),paper);
 const returned=pageRestorePoint(passage,viewport,{...layer,offset:-150,withinParagraph:.1},()=>({step:540,count:5}));
 assert.equal(returned.left,540);
 assert.deepEqual(returned.anchor,{passageId:'p1',offset:25,withinParagraph:.2});
});

test('a right-column reading position takes precedence when both fragments of the paragraph are visible',async()=>{
 const {capturePagedReadingLayerAnchor}=await import('../app/reader-page-inputs.mjs');
 const rect=(left,top,height)=>({left,right:left+420,top,bottom:top+height,height});
 const original={lang:'en',dataset:{readingLayer:'original'},closest:()=>null,getClientRects:()=>[rect(0,350,180),rect(540,40,500)]};
 const passage={querySelectorAll:()=>[original],getClientRects:()=>[rect(0,325,220),rect(540,32,500)]};
 const text={querySelector:()=>passage},viewport={getBoundingClientRect:()=>({left:0,right:1040,top:0,bottom:660})};
 const paper={passageId:'p1',offset:32,withinParagraph:220/720};
 assert.equal(capturePagedReadingLayerAnchor(text,viewport,paper,'parallel').readingLayer.position.withinParagraph,180/680);
});

test('a native source coordinate restores the original line or column after reflow',async()=>{
 const {attachOriginalReadingPoint,pageRestorePoint}=await import('../app/reader-page-inputs.mjs');
 const nodeText={textContent:'A🚆B more source text.'};
 const rect=(left,top,width,height)=>({left,right:left+width,top,bottom:top+height,width,height});
 let geometryAt=offset=>rect(0,offset===3?160:40,8,16);
 const original={
  ownerDocument:{
   createTreeWalker(){let read=false;return {nextNode(){if(read)return null;read=true;return nodeText;}};},
   createRange(){let offset;return {setStart(_node,value){offset=value;},setEnd(){},getClientRects(){return [geometryAt(offset)];}};}
  },
  get textContent(){return nodeText.textContent;},
  lang:'en',dataset:{readingLayer:'original'},closest:()=>null,getBoundingClientRect:()=>rect(0,40,420,400),
  getClientRects:()=>[rect(0,40,420,300),rect(540,30,420,100)]
 };
 const passage={querySelectorAll:()=>[original],getClientRects:original.getClientRects};
 const text={querySelector:()=>passage},viewport={getBoundingClientRect:()=>rect(0,20,500,600),scrollLeft:0};
 const saved={passageId:'p1',offset:0,withinParagraph:.05,sourceCharacterOffset:2};
 const positioned=attachOriginalReadingPoint(text,saved,nodeText.textContent,'en');
 assert.equal(positioned.readingLayer.textPoint.offset,3,'scalar after emoji maps into UTF-16 at B');
 assert.equal(scrollAnchorTarget(text,positioned).position.withinParagraph,.3);
 geometryAt=offset=>offset===3?rect(548,160,8,16):rect(0,40,8,16);
 assert.equal(pageRestorePoint(passage,viewport,positioned,()=>({step:540,count:2})).left,540);
 assert.equal(attachOriginalReadingPoint(text,saved,nodeText.textContent,'zh'),saved);
 assert.equal(attachOriginalReadingPoint(text,saved,'An altered source.','en'),saved);
 const outside={...saved,sourceCharacterOffset:500};
 assert.equal(attachOriginalReadingPoint(text,outside,nodeText.textContent,'en'),outside);
});

test('Web checkpoints count Unicode scalars in the displayed original only',async()=>{
 const {attachOriginalReadingPoint,originalSourceCharacterOffset}=await import('../app/reader-page-inputs.mjs');
 let displayed='甲🚆乙 words';
 const original={
  lang:'zh',dataset:{readingLayer:'original'},closest:()=>null,
  get textContent(){return displayed;},getBoundingClientRect:()=>({height:100})
 };
 const text={querySelector:()=>({querySelectorAll:()=>[original]})};
 const checkpoint={passageId:'p1',offset:30,sourceCharacterOffset:2};
 const shown=attachOriginalReadingPoint(text,checkpoint,displayed,'en');
 assert.equal(shown.readingLayer.textPoint.offset,3);
 assert.equal(originalSourceCharacterOffset(text,shown,displayed),2);
 const insideSurrogate={...shown,readingLayer:{...shown.readingLayer,textPoint:{offset:2,sample:displayed}}};
 assert.equal(originalSourceCharacterOffset(text,insideSurrogate,displayed),1);
 const translated={...shown,readingLayer:{...shown.readingLayer,kind:'translation'}};
 assert.equal(originalSourceCharacterOffset(text,translated,displayed),undefined);
 const source=displayed;
 displayed='Different rendering';
 assert.equal(originalSourceCharacterOffset(text,shown,source),undefined);
});

test('a visible text position restores the same words when a passage wraps differently',async()=>{
 const {capturePagedReadingLayerAnchor,pageRestorePoint}=await import('../app/reader-page-inputs.mjs');
 const source={textContent:'first four then the next words'};
 const rect=(left,top,width,height)=>({left,right:left+width,top,bottom:top+height,width,height});
 let charRect=offset=>offset<11?rect(-500,25,8,16):rect(20,32,8,16);
 const ownerDocument={
  createTreeWalker(){let read=false;return {nextNode(){if(read)return null;read=true;return source;}};},
  createRange(){let offset;return {setStart(_node,value){offset=value;},setEnd(){},getClientRects(){return [charRect(offset)];}};}
 };
 const original={ownerDocument,lang:'en',dataset:{readingLayer:'original'},closest:()=>null,get textContent(){return source.textContent;},
  getClientRects:()=>[rect(-530,20,420,200),rect(0,28,420,400)],getBoundingClientRect:()=>rect(0,-160,420,900)};
 const passage={querySelectorAll:()=>[original],getClientRects:()=>[rect(-530,15,420,230),rect(0,25,420,420)]};
 const text={querySelector:()=>passage},viewport={getBoundingClientRect:()=>({left:0,right:500,top:15,bottom:600}),scrollLeft:540};
 const originalPage={passageId:'p1',offset:25,withinParagraph:230/650};
 const captured=capturePagedReadingLayerAnchor(text,viewport,originalPage,'parallel');
 assert.equal(captured.readingLayer.textPoint.offset,11);
 charRect=offset=>rect(18,offset<11?90:116,8,16);
 assert.equal(scrollAnchorTarget(text,captured).position.withinParagraph,276/900);
 charRect=offset=>rect(18,offset<6?90:offset<18?116:140,8,16);
 assert.equal(captureReadingLayerAnchor(text,originalPage,116,'en',true).readingLayer.textPoint.offset,6);
 assert.equal(captureReadingLayerAnchor(text,originalPage,116,'en',true,captured).readingLayer.textPoint.offset,11);
 assert.equal(captureReadingLayerAnchor(text,originalPage,141,'en',true,captured).readingLayer.textPoint.offset,18);
 charRect=offset=>offset<11?rect(-500,25,8,16):rect(20,32,8,16);
 const exact={...captured,readingLayer:{...captured.readingLayer,position:{offset:0,withinParagraph:.1}}};
 assert.equal(pageRestorePoint(passage,viewport,exact,()=>({step:540,count:3})).left,540);
 source.textContent='first words changed in this edition';
 assert.equal(scrollAnchorTarget(text,captured).position,captured.readingLayer.position);
 ownerDocument.createRange=()=>({setStart(){},setEnd(){}});
 const structural=capturePagedReadingLayerAnchor(text,viewport,originalPage,'parallel');
 assert.equal(structural.readingLayer.textPoint,undefined);
 assert.equal(structural.readingLayer.position.withinParagraph,1/3);
});

test('turning spreads includes the gutter and never creates a blank final spread',async()=>{
  const {pageGeometry}=await pagination();assert.equal(typeof pageGeometry,'function');
  assert.deepEqual(pageGeometry({width:1000,scrollWidth:2600,gap:40,columns:2}),{step:1040,count:3});
  assert.deepEqual(pageGeometry({width:500,scrollWidth:1580,gap:40,columns:1}),{step:540,count:3});
  assert.deepEqual(pageGeometry({width:1000,scrollWidth:1000.2,gap:40,columns:2}),{step:1040,count:1});
});

test('a paragraph spanning pages keeps its fragment when the page shape changes',async()=>{
  const {fragmentProgress,fragmentIndex}=await pagination();assert.equal(typeof fragmentProgress,'function');
  const fragments=[{height:300},{height:600},{height:200}];
  const progress=fragmentProgress(fragments,1);
  assert.equal(progress,300/1100);assert.equal(fragmentIndex(fragments,progress),1);
  assert.equal(fragmentIndex([{height:200},{height:200},{height:200},{height:200},{height:300}],progress),1);
  assert.equal(fragmentIndex(fragments,1),2);
});

test('page shortcuts leave editing, text selections, controls and modified shortcuts alone',async()=>{
  const {pageKeyDirection}=await pagination();assert.equal(typeof pageKeyDirection,'function');
  const event={key:'ArrowRight',target:{closest:()=>null},preventDefault(){}};
  assert.equal(pageKeyDirection(event),1);assert.equal(pageKeyDirection({...event,key:'ArrowLeft'}),-1);
  for(const patch of [{ctrlKey:true},{metaKey:true},{altKey:true},{shiftKey:true},{isComposing:true},{defaultPrevented:true},{target:{isContentEditable:true}},{target:{closest:()=>({})}}])assert.equal(pageKeyDirection({...event,...patch}),0);
  assert.equal(pageKeyDirection(event,{selection:'selected words'}),0);assert.equal(pageKeyDirection(event,{blocked:true}),0);
});

test('page layout survives reopening and invalid imported layouts are rejected',()=>{
  assert.equal(openingReadingPreferences({pageLayout:'spread',mode:'zh'}).pageLayout,'spread');
  assert.equal(openingReadingPreferences({pageLayout:'scroll'}).pageLayout,'scroll');
  assert.equal(normalizeAppearance({}).pageLayout,'spread');
  assert.equal(normalizeAppearance({pageLayout:'unknown'}).pageLayout,'spread');
  assert.throws(()=>normalizeAppearance({pageLayout:'unknown'},true));
});

test('restoring a later page moves the viewport and retains only the reading anchor across reflow',async()=>{
  const {mountReaderPagination}=await pagination();assert.equal(typeof mountReaderPagination,'function');
  class Element extends EventTarget{constructor(){super();this.style={};this.dataset={};this.hidden=false;this.scrollLeft=0;this.clientWidth=1000;}focus(){}}
  const ids=['reading-pages','chapter-text','page-end','page-turner','page-previous','page-next','page-position','page-layout','page-layout-setting','page-layout-hint','book-page'];
  const nodes=new Map(ids.map(id=>[id,new Element()])),viewport=nodes.get('reading-pages'),text=nodes.get('chapter-text');
  viewport.getBoundingClientRect=()=>({left:0,right:viewport.clientWidth,top:100,bottom:600});text.scrollWidth=5160;
  let gap=40,pitch=1040,geometryReads=0;const passages=Array.from({length:5},(_,i)=>{const node=new Element();node.dataset.id='p'+i;node.querySelectorAll=()=>[];node.getClientRects=()=>[{left:i*pitch-viewport.scrollLeft,right:i*pitch-viewport.scrollLeft+450,top:100,bottom:400,height:300}];nodes.set('p'+i,node);return node;});
  text.querySelectorAll=()=>passages;text.querySelector=selector=>passages.find(node=>selector.includes('"'+node.dataset.id+'"'));text.contains=node=>passages.includes(node);
  let resized,frame;const document=Object.assign(new EventTarget(),{body:{dataset:{}},activeElement:null,getElementById:id=>nodes.get(id),defaultView:{getComputedStyle:()=>{geometryReads++;return {columnGap:String(gap),columnCount:'2'};},getSelection:()=>'',scrollTo(){},cancelAnimationFrame(){},requestAnimationFrame:callback=>{frame=callback;},ResizeObserver:class{constructor(callback){resized=callback;}observe(){}}}});
  let turns=0;const pages=mountReaderPagination({document,onTurn:()=>turns++});pages.update({pageLayout:'spread',mode:'en'});
  pages.restore({passageId:'p2',offset:100,font:18,mode:'zh'});
  assert.equal(viewport.scrollLeft,2080);assert.equal(nodes.get('page-position').textContent,'双页 · 3 / 5');
  assert.deepEqual(pages.anchor(),{passageId:'p2',offset:100});
  viewport.clientWidth=500;pitch=540;text.scrollWidth=2660;resized();frame();
  assert.equal(viewport.scrollLeft,1080);assert.equal(pages.anchor().passageId,'p2');
  resized();const staleResize=frame;
  nodes.get('page-next').dispatchEvent(new Event('click'));
  staleResize();
  assert.equal(viewport.scrollLeft,1620);assert.equal(pages.anchor().passageId,'p3');
  resized();const oldNavigationResize=frame;document.dispatchEvent(new Event('reader:jump'));viewport.scrollLeft=0;oldNavigationResize();assert.equal(viewport.scrollLeft,0,'an older resize cannot rewind a new navigation');
  pages.restore({passageId:'p4'});assert.equal(pages.anchor().offset,100);
  viewport.scrollLeft=540;passages[1].matches=()=>true;
  const focus=new Event('focusin');Object.defineProperty(focus,'target',{value:passages[1]});text.dispatchEvent(focus);
  assert.equal(pages.anchor().passageId,'p1');assert.equal(turns,2);
  passages[1].getClientRects=()=>[0,540,1080].map(left=>({left:left-viewport.scrollLeft,right:left-viewport.scrollLeft+450,top:100,bottom:400,height:300}));
  text.dispatchEvent(focus);
  assert.equal(viewport.scrollLeft,540);assert.equal(pages.anchor().withinParagraph,1/3);
  assert.equal(typeof pages.revealRect,'function');pages.revealRect({left:550,top:150},'p1');
  assert.equal(viewport.scrollLeft,1080);assert.equal(pages.anchor().withinParagraph,2/3);
  const anchor=pages.anchor(),reads=geometryReads,turnCount=turns,layout=nodes.get('page-layout').value;
  await requestUiRoute('en');assert.equal(nodes.get('page-position').textContent,'Two pages · 3 / 5');
  await requestUiRoute('ja');assert.equal(nodes.get('page-position').textContent,'見開き · 3 / 5');
  await requestUiRoute('zh-Hant');assert.equal(nodes.get('page-position').textContent,'雙頁 · 3 / 5');
  assert.equal(geometryReads,reads,'locale must not measure or reflow the chapter');assert.equal(turns,turnCount);
  assert.deepEqual(pages.anchor(),anchor);assert.equal(viewport.scrollLeft,1080);assert.equal(nodes.get('page-layout').value,layout);
  viewport.scrollLeft=1620;
  assert.equal(pages.captureLayer(pages.anchor(),'parallel').passageId,'p3','layout uses the visible anchor before a pending scroll event');
  document.dispatchEvent(new Event('reader:layout'));viewport.dispatchEvent(new Event('scroll'));
  assert.equal(nodes.get('page-position').textContent,'雙頁 · 4 / 5');
  assert.equal(pages.anchor().passageId,'p3','native scrolling refreshes the visible anchor');
  resized();frame();assert.equal(viewport.scrollLeft,1620,'layout and resize preserve the native scroll decision');
  assert.equal(turns,turnCount,'native movement does not claim a trusted page turn');
  resized();const resizeBeforeNativeScroll=frame;
  viewport.scrollLeft=2160;viewport.dispatchEvent(new Event('scroll'));
  resizeBeforeNativeScroll();
  assert.equal(viewport.scrollLeft,2160,'a queued resize does not undo newer native movement');
  assert.equal(pages.anchor().passageId,'p4');
  pages.unmount();const label=nodes.get('page-position').textContent;await requestUiRoute('en');assert.equal(nodes.get('page-position').textContent,label);
  const beforeRemount=turns;let replacementTurns=0;
  const replacement=mountReaderPagination({document,onTurn:()=>replacementTurns++});replacement.update({pageLayout:'spread',mode:'en'});
  nodes.get('page-next').dispatchEvent(new Event('click'));assert.equal(replacementTurns,1);assert.equal(turns,beforeRemount,'the unmounted owner cannot turn or save progress again');
  replacement.unmount();
});
test('Next and Previous commit trusted provenance while blocked and programmatic control actions do not',async()=>{
  const {mountReaderPagination}=await pagination();
  class Element extends EventTarget{constructor(){super();this.style={};this.dataset={};this.hidden=false;this.scrollLeft=0;this.clientWidth=300;this.handlers=new Map();}focus(){}addEventListener(name,fn,options){this.handlers.set(name,[...(this.handlers.get(name)||[]),fn]);super.addEventListener(name,fn,options);}trustedClick(){for(const fn of this.handlers.get('click')||[])fn({isTrusted:true});}}
  const ids=['reading-pages','chapter-text','page-end','page-turner','page-previous','page-next','page-position','page-layout','page-layout-setting','page-layout-hint','book-page'],nodes=new Map(ids.map(id=>[id,new Element()])),viewport=nodes.get('reading-pages'),text=nodes.get('chapter-text');
  viewport.getBoundingClientRect=()=>({left:0,right:300,top:0,bottom:500});text.scrollWidth=900;text.contains=()=>false;text.querySelectorAll=()=>[];
  const document=Object.assign(new EventTarget(),{body:{dataset:{}},activeElement:null,getElementById:id=>nodes.get(id),defaultView:{getComputedStyle:()=>({columnGap:'0',columnCount:'1'}),getSelection:()=>'',scrollTo(){},cancelAnimationFrame(){},requestAnimationFrame(){},ResizeObserver:class{observe(){}}}});
  let blocked=false;const commits=[],pages=mountReaderPagination({document,isBlocked:()=>blocked,onTurn:source=>commits.push(source.trusted)});pages.update({pageLayout:'spread',mode:'en'});
  nodes.get('page-next').trustedClick();nodes.get('page-previous').trustedClick();assert.deepEqual(commits,[true,true]);
  nodes.get('page-next').dispatchEvent(new Event('click'));assert.deepEqual(commits,[true,true,false]);blocked=true;nodes.get('page-next').trustedClick();assert.deepEqual(commits,[true,true,false]);pages.unmount();
});

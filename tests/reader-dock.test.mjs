import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {fixture} from './annotation-dom-fixture.mjs';

test('single-book readers without an AI trigger still expose settings and global reading',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs'),{mountReaderImmersion}=await import('../app/reader-immersion.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const immersion=mountReaderImmersion({document});
 const dock=mountReaderDock({document,window:win,immersion,mountPosition:()=>({layout(){},dispose(){}})});
 assert.equal(document.getElementById('reader-dock').hidden,false);
 document.getElementById('reader-dock-immersion').dispatchEvent(new Event('click'));for(let i=0;i<12;i++)await Promise.resolve();
 assert.equal(document.body.dataset.readingImmersive,'true');dock.unmount();immersion.unmount();
});

test('the source reader has a persistent settings dock independent of the sleeping tools',async()=>{
 const {document}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const dock=document.getElementById('reader-dock');assert.ok(dock,'the real reader needs the persistent dock');
 assert.equal(document.getElementById('reading-session').contains(dock),false);
 const settings=document.getElementById('reader-dock-settings');assert.ok(dock.contains(settings));assert.equal(settings.getAttribute('aria-controls'),'settings-dialog');
});

test('the dock uses existing settings and chat, and disposal restores the original chat host',async t=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const host=document.getElementById('reading-tools-chat-slot'),original=host.parentElement,trigger=document.createElement('button');trigger.className='library-chat-trigger';host.append(trigger);
 let opened=0,disposed=0,laidOut=0,config;
 const dock=mountReaderDock({document,window:win,onSettings:()=>opened++,onLayout:()=>laidOut++,mountPosition:options=>{config=options;return {layout(){laidOut++;},dispose(){disposed++;},updateLabels(){}};}});
 assert.ok(document.getElementById('reader-dock').contains(host));assert.equal(config.handle,trigger);assert.equal(config.storageKey,'marginalia:reader-dock-position:v1');
 document.getElementById('reader-dock-settings').dispatchEvent(new Event('click'));assert.equal(opened,1);
 const beforeMotion=laidOut,page=document.getElementById('book-page');
 page.dispatchEvent(Object.assign(new Event('transitionrun'),{propertyName:'transform'}));win.flushFrames();assert.ok(laidOut>beforeMotion,'moving text must trigger placement before the animation completes');
 const duringMotion=laidOut;win.flushFrames();assert.ok(laidOut>duringMotion,'placement continues while the text is moving');
 page.dispatchEvent(Object.assign(new Event('transitionend'),{propertyName:'transform'}));win.flushFrames();
 dock.unmount();assert.equal(host.parentElement,original);assert.equal(disposed,1);
 document.getElementById('reader-dock-settings').dispatchEvent(new Event('click'));assert.equal(opened,1,'disposed dock cannot reopen settings');
});

test('listening hands off from the old tools before using the current player action',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const listen=document.getElementById('reader-dock-listen'),options=document.getElementById('listen-options'),live=document.getElementById('listen-current-sentence'),chapter=document.getElementById('listen-chapter'),calls=[];
 assert.equal(options.hasAttribute('data-tools-handoff'),true);
 options.click=()=>{assert.equal(document.activeElement,listen);calls.push('options');};
 live.click=()=>{assert.equal(document.activeElement,listen);calls.push('sentence');};
 chapter.click=()=>{assert.equal(document.activeElement,listen);calls.push('online chapter');};
 const dock=mountReaderDock({document,window:win,onListen:()=>calls.push('conceal'),mountPosition:()=>({layout(){},dispose(){}})});
 listen.dispatchEvent(new Event('click'));
 live.hidden=false;listen.dispatchEvent(new Event('click'));
 chapter.setAttribute('data-online-default','');listen.dispatchEvent(new Event('click'));
 const player=document.createElement('section'),expand=document.createElement('button');
 player.id='audio-player';expand.id='audio-expand';player.append(expand);document.body.append(player);
 expand.click=()=>{assert.equal(document.activeElement,listen);calls.push('expand');};
 listen.dispatchEvent(new Event('click'));
 expand.disabled=true;listen.dispatchEvent(new Event('click'));
 assert.deepEqual(calls,['conceal','options','conceal','sentence','conceal','online chapter','conceal','expand']);
 dock.unmount();
});

test('conversation updates do not reposition the dock while reading obstacles still do',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const host=document.getElementById('reading-tools-chat-slot'),trigger=document.createElement('button');trigger.className='library-chat-trigger';host.append(trigger);
 let notify,layouts=0,observed=[];
 win.MutationObserver=class{constructor(callback){notify=callback;}observe(){}disconnect(){}};
 win.ResizeObserver=class{observe(node){observed.push(node);}disconnect(){}};
 const dock=mountReaderDock({document,window:win,mountPosition:()=>({layout(){layouts++;},dispose(){}})});
 const original=layouts,message=document.createElement('div');message.className='library-chat-messages';
 notify([{type:'childList',target:message,addedNodes:[document.createTextNode('An arriving answer')],removedNodes:[]}]);
 notify([{type:'attributes',target:trigger,attributeName:'class'}]);win.flushFrames();assert.equal(layouts,original,'streamed message DOM and button decoration do not affect placement');
 notify([{type:'attributes',target:document.getElementById('book-page'),attributeName:'class'}]);win.flushFrames();assert.equal(layouts,original+1);
 const audio=document.createElement('aside');audio.id='audio-player';document.body.append(audio);
 notify([{type:'childList',target:document.body,addedNodes:[audio],removedNodes:[]}]);win.flushFrames();assert.equal(layouts,original+2);assert.ok(observed.includes(audio),'late audio obstacles also get size observation');
 dock.unmount();
});

test('a restored dock position stays inside the reading area beside an expanded sidebar',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const host=document.getElementById('reading-tools-chat-slot'),trigger=document.createElement('button');trigger.className='library-chat-trigger';host.append(trigger);
 document.body.classList.add('has-reader-chat');const chat=document.getElementById('reader-conversation');chat.open=true;chat.getBoundingClientRect=()=>({left:1000,right:1400,top:0,bottom:900,width:400,height:900});
 let config;const dock=mountReaderDock({document,window:win,mountPosition:value=>{config=value;return {layout(){},dispose(){}};}});
 const point=config.resolvePosition({left:1280,top:800,width:280,height:50,bounds:{left:12,top:12,width:1376,height:876}});
 assert.ok(point.left+280<=988,'the sidebar must not cover the settings or conversation buttons');dock.unmount();
});

test('the dock reserves changed lookup controls before restoring the reader anchor',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const node=document.getElementById('reader-dock');
 win.innerHeight=800;
 let top=736;node.getBoundingClientRect=()=>({top,bottom:790,height:790-top,width:296});
 const clearance=()=>document.body.style.getPropertyValue('--reader-controls-clearance');
 const anchor={passageId:'p12',withinParagraph:.25},checks=[];
 const dock=mountReaderDock({document,window:win,
  beforeLayout(){checks.push(['capture',clearance()]);return anchor;},
  afterLayout(position){checks.push(['restore',clearance(),position]);},
  mountPosition:()=>({layout(){},dispose(){}})
 });
 assert.equal(clearance(),'76px');
 top=682;document.dispatchEvent(new Event('reader:lookup-dock'));
 assert.deepEqual(checks,[['capture','76px'],['restore','130px',anchor]]);
 checks.length=0;document.dispatchEvent(new Event('reader:lookup-dock'));
 assert.deepEqual(checks,[['capture','130px']]);
 dock.unmount();
});

test('opening a keyboard inside the conversation keeps the page reservation stable',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 win.innerWidth=320;win.innerHeight=800;win.visualViewport={height:800,offsetTop:0};
 let top=513,position;
 const node=document.getElementById('reader-dock'),drawer=document.getElementById('reader-conversation');
 node.getBoundingClientRect=()=>({top,bottom:top+108,height:108,width:296});
 const dock=mountReaderDock({document,window:win,mountPosition:options=>{position=options;return {layout(){},dispose(){}};}});
 const clearance=()=>document.body.style.getPropertyValue('--reader-controls-clearance');
 assert.equal(clearance(),'299px');
 drawer.open=true;drawer.classList.add('is-reader-chat-mobile');
 position.onLayout();
 win.visualViewport.height=490;
 position.onLayout();
 top=280;position.onLayout();
 assert.equal(clearance(),'299px');
 drawer.open=false;drawer.classList.remove('is-reader-chat-mobile');
 position.onLayout();
 assert.equal(clearance(),'299px','a dragged dock keeps its keyboard-free reservation');
 win.visualViewport.height=800;top=513;position.onLayout();
 assert.equal(clearance(),'299px');
 dock.unmount();
});

test('narrow scroll can tuck controls away while reserving the same reading space',async()=>{
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const page=document.getElementById('book-page'),node=document.getElementById('reader-dock'),toolbar=document.getElementById('reader-dock-toolbar');
 win.innerWidth=390;win.innerHeight=844;
 node.getBoundingClientRect=()=>({top:toolbar.hidden?788:778,bottom:832,width:toolbar.hidden?46:366});
 let notify;
 win.MutationObserver=class{constructor(callback){notify=callback;}observe(){}disconnect(){}};
 const dock=mountReaderDock({document,window:win,translate:id=>id,mountPosition:()=>({layout(){},dispose(){}})});
 const control=node.querySelector('.reader-dock-expand');
 const wheel=(amount,trusted=true)=>{
  const event=Object.assign(new Event('wheel'),{deltaX:0,deltaY:amount,deltaMode:0});
  Object.defineProperty(event,'isTrusted',{value:trusted});page.dispatchEvent(event);win.flushFrames();
 };
 const clearance=()=>document.body.style.getPropertyValue('--reader-controls-clearance');
 const initial=clearance();
 wheel(120,false);assert.equal(toolbar.hidden,false);
 document.getSelection=()=>({isCollapsed:false});
 wheel(120);assert.equal(toolbar.hidden,false);
 document.getSelection=()=>({isCollapsed:true});
 wheel(40);assert.equal(toolbar.hidden,false);
 wheel(50);assert.equal(toolbar.hidden,true);assert.equal(control.hidden,false);
 assert.equal(control.getAttribute('aria-controls'),toolbar.id);assert.equal(control.getAttribute('aria-expanded'),'false');
 assert.equal(clearance(),initial,'hiding the tools leaves reader layout alone');
 control.focus();
 control.dispatchEvent(new Event('click'));win.flushFrames();
 const settings=document.getElementById('reader-dock-settings');
 assert.equal(document.activeElement,settings);assert.equal(toolbar.hidden,false);
 settings.matches=selector=>selector===':focus-visible';
 wheel(120);assert.equal(toolbar.hidden,false);
 page.focus();wheel(120);assert.equal(toolbar.hidden,true);
 const lookup=document.createElement('div');lookup.id='reader-lookup-actions';document.body.append(lookup);
 document.dispatchEvent(new Event('reader:lookup-dock'));win.flushFrames();
 assert.equal(toolbar.hidden,false);assert.equal(control.hidden,true);
 lookup.hidden=true;wheel(120);assert.equal(toolbar.hidden,true);
 const note=document.getElementById('note-panel');
 note.hidden=false;notify([{type:'attributes',target:note,attributeName:'hidden'}]);win.flushFrames();
 assert.equal(toolbar.hidden,false);wheel(130);assert.equal(toolbar.hidden,false);
 note.hidden=true;wheel(120);assert.equal(toolbar.hidden,true);
 document.body.classList.add('has-margin-note');
 notify([{type:'attributes',target:document.body,attributeName:'class'}]);win.flushFrames();
 assert.equal(toolbar.hidden,false);wheel(130);assert.equal(toolbar.hidden,false);
 document.body.classList.remove('has-margin-note');wheel(120);assert.equal(toolbar.hidden,true);
 const info=document.getElementById('book-info');
 info.setAttribute('data-popover-open','');notify([{type:'attributes',target:info,attributeName:'data-popover-open'}]);win.flushFrames();
 assert.equal(toolbar.hidden,false);wheel(130);assert.equal(toolbar.hidden,false);
 info.removeAttribute('data-popover-open');delete info.dataset.popoverOpen;
 const loading=document.getElementById('audio-bootstrap-status');
 loading.hidden=false;wheel(150);assert.equal(toolbar.hidden,false);
 loading.hidden=true;wheel(120);assert.equal(toolbar.hidden,true);
 wheel(-90);assert.equal(toolbar.hidden,false);
 wheel(120);assert.equal(toolbar.hidden,true);
 win.innerWidth=1280;win.dispatchEvent(new Event('resize'));win.dispatchEvent(new Event('scroll'));win.flushFrames();
 assert.equal(toolbar.hidden,false);
 dock.unmount();assert.equal(node.contains(control),false);
});

test('a tucked narrow dock leaves prose clear while focused reading keeps dock clearance',async()=>{
 const css=await readFile(new URL('../app/reader-dock.css',import.meta.url),'utf8');
 assert.match(css,/@media\(max-width:600px\)\{\s*\.reader-dock\[data-compact=true\]\{transform:translateY\(calc\(100% \+ 32px\)\);opacity:0;pointer-events:none\}/);
 assert.match(css,/\.reader-dock\[data-compact=true\]:focus-within\{transform:none;opacity:1;pointer-events:auto\}/);
 assert.match(css,/body\.is-focused\.has-reader-dock:not\(\[data-paginated=true\]\) #book-page\{padding-bottom:max\(160px,calc\(var\(--reader-controls-clearance,80px\) \+ 64px\)\)\}/);
});

async function narrowScreen(){
 const {mountReaderDock}=await import('../app/reader-dock.mjs');
 const {document,win}=fixture(await readFile(new URL('../app/index.html',import.meta.url),'utf8'));
 const node=document.getElementById('reader-dock'),toolbar=document.getElementById('reader-dock-toolbar');
 win.innerWidth=390;win.innerHeight=844;
 node.getBoundingClientRect=()=>({top:778,bottom:832,width:266,height:54});
 const timers=new Map();
 let id=0;
 win.setTimeout=(fn,ms)=>{timers.set(++id,{fn,ms});return id;};
 win.clearTimeout=key=>timers.delete(key);
 const dock=mountReaderDock({document,window:win,translate:id=>id,mountPosition:()=>({layout(){},dispose(){}})});
 const expire=()=>{
  assert.equal(timers.size,1);
  const [[key,timer]]=timers;
  assert.equal(timer.ms,2600);
  timers.delete(key);timer.fn();win.flushFrames();
 };
 const signal=type=>{document.dispatchEvent(new Event(type));win.flushFrames();};
 return {document,win,node,toolbar,timers,dock,expire,signal};
}

test('only visible time without a text selection counts toward the first quiet pause',async()=>{
 const {document,toolbar,timers,dock,expire,signal}=await narrowScreen();
 assert.equal(timers.size,1);
 document.hidden=true;signal('visibilitychange');
 assert.equal(timers.size,0);
 document.hidden=false;signal('visibilitychange');
 assert.equal(timers.size,1);
 let selected=true;
 document.getSelection=()=>({isCollapsed:!selected});
 signal('selectionchange');signal('reader:layout');
 assert.equal(timers.size,0);
 selected=false;signal('selectionchange');
 assert.equal(toolbar.hidden,false);
 expire();
 assert.equal(toolbar.hidden,true);
 dock.unmount();
});

test('edge reveal keeps the dock available after the reading header closes',async()=>{
 const {document,node,toolbar,timers,dock,expire,signal}=await narrowScreen();
 expire();
 assert.equal(node.dataset.compact,'true');
 const session=document.getElementById('reading-session');
 session.dataset.expanded='true';signal('reader:tools-open');
 assert.equal(toolbar.hidden,false);
 session.dataset.expanded='false';signal('reader:layout');
 assert.equal(timers.size,0);
 dock.unmount();
});

test('dock interaction cancels automatic hiding even after relayout',async()=>{
 for(const type of ['pointerdown','focusin','keydown']){
  const {node,toolbar,timers,dock,signal}=await narrowScreen();
  node.dispatchEvent(new Event(type));signal('reader:layout');
  assert.equal(timers.size,0,type);
  assert.equal(toolbar.hidden,false);
  dock.unmount();
 }
});

test('a pending tuck respects late blockers, viewport changes and disposal',async()=>{
 const {document,win,toolbar,timers,dock,expire,signal}=await narrowScreen();
 const note=document.getElementById('note-panel');
 note.hidden=false;expire();
 assert.equal(toolbar.hidden,false);
 note.hidden=true;signal('reader:layout');
 win.innerWidth=601;win.dispatchEvent(new Event('resize'));win.flushFrames();
 assert.equal(timers.size,0);
 win.innerWidth=600;win.dispatchEvent(new Event('resize'));win.flushFrames();
 assert.equal(timers.size,1);
 const pending=[...timers.values()][0];
 dock.unmount();signal('visibilitychange');signal('selectionchange');
 assert.equal(timers.size,0);
 pending.fn();
 assert.equal(toolbar.hidden,false);
});

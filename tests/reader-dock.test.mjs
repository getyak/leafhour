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

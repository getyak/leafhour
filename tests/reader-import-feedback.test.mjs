import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {parse} from 'acorn';
import {fixture} from './annotation-dom-fixture.mjs';
import {mergeLoadedReadingRecords} from '../app/reading-load.mjs';
import {createReaderProgressRefresh} from '../app/reader-progress-refresh.mjs';
const source=await readFile(new URL('../app/reader.js',import.meta.url),'utf8');
const tree=parse(source,{ecmaVersion:'latest',sourceType:'module'});
const reconcile=tree.body.find(node=>node.type==='FunctionDeclaration'&&node.id.name==='reconcileProgress');
const declaration=tree.body.find(node=>node.type==='FunctionDeclaration'&&node.id.name==='importReadingBackup');
assert.ok(declaration,'exercise the actual reader import handler');
const original={comments:[{id:'kept-draft'}],questions:[],position:null};
const backup={kind:'marginalia-personal-records',bookId:'synthetic',comments:[{id:'imported-note'}],questions:[],position:null};
const file=(value=backup)=>({size:100,text:async()=>JSON.stringify(value)});
function setup({request=async(url)=>url.endsWith('/import')?{ok:true}:structuredClone(backup),unavailable=false,adjust=()=>{}}={}){
 const dom=fixture('<body><button id="import-records"></button><p id="import-status"></p><aside id="note-panel" hidden></aside><button id="progress-use-remote"></button><button id="progress-keep-here"></button></body>');
 const $=id=>dom.document.getElementById(id),calls=[],events=[];let panelRenders=0,clears=0;
 const scope={$,document:dom.document,mergeLoadedReadingRecords,book:{bookId:'synthetic',reading:{}},readingNavigation:{begin:()=>()=>true},trackActionFocus:()=>({stop(){},restore(){}}),restoringProgress:false,progressSequence:0,resolveReadingPosition:(book,position)=>position,announceUi:id=>events.push(id),records:structuredClone(original),recordsUnavailable:unavailable,readerEpoch:0,readerDisposed:false,persistTimer:1,clearTimeout:()=>{clears++;},api:async(url,body)=>{calls.push({url,body});return request(url,body);},dispatchReaderEvent:event=>events.push(event),state:{mode:'en',variant:'literal'},overrides:{font:20},updateText:()=>events.push('render'),adjustAppearance:adjust,label:(node,key)=>{node.textContent=key;},READER_UI:'reader.b1.',renderPanel:()=>{panelRenders++;}};
 const code='let recordsImportBusy=false,recordsImportGeneration=0;'+source.slice(declaration.start,declaration.end)+source.slice(reconcile.start,reconcile.end)+';return {run:importReadingBackup,reconcile:reconcileProgress,dispose(){readerDisposed=true;readerEpoch++;},adoptRecovered(){recordsUnavailable=false;},get records(){return records;},get generation(){return recordsImportGeneration;},get unavailable(){return recordsUnavailable;},get busy(){return recordsImportBusy;},get state(){return state;}}';
 const controller=new Function(...Object.keys(scope),code)(...Object.values(scope));
 return {...dom,$,calls,events,controller,get panelRenders(){return panelRenders;},get clears(){return clears;}};
}
for(const [name,input]of [['invalid JSON',{size:4,text:async()=>'{bad'}],['oversized backup',{size:4*1024*1024+1,text:async()=>{throw Error('must not read');}}]])test(name+' cannot start an import or lock existing records',async()=>{
 const f=setup();await f.controller.run(input);
 assert.equal(f.calls.length,0);assert.equal(f.controller.unavailable,false);assert.deepEqual(f.controller.records,original);
 assert.equal(f.$('import-status').textContent,'reader.b1.importFailed');assert.equal(f.$('import-status').getAttribute('role'),'alert');assert.equal(f.$('import-records').disabled,false);
});
test('an unknown import response keeps old records and blocks another write until recovery',async()=>{
 const f=setup({request:async()=>{throw Error('response lost after possible commit');}});f.$('note-panel').hidden=false;await f.controller.run(file());
 assert.equal(f.calls.length,1);assert.equal(f.calls[0].url,'/api/records/import');assert.equal(f.controller.unavailable,true);assert.deepEqual(f.controller.records,original);
 assert.equal(f.$('import-status').textContent,'reader.b1.importUnconfirmed');assert.equal(f.panelRenders,1);assert.equal(f.events.length,0);
 await f.controller.run(file());assert.equal(f.calls.length,1,'another import cannot write stale state before records are recovered');
 f.controller.adoptRecovered();await f.controller.run(file());assert.equal(f.calls.length,2,'a successful read-only recovery can unlock an explicit retry');
});
for(const [name,readback]of [['failed read',()=>{throw Error('read failed');}],['invalid readback',()=>({comments:null,questions:[]})]])test('a confirmed import followed by '+name+' reports a refresh problem without replaying the import',async()=>{
 const f=setup({request:async url=>url.endsWith('/import')?{ok:true}:readback()});await f.controller.run(file());
 assert.deepEqual(f.calls.map(c=>c.url),['/api/records/import','/api/records']);assert.equal(f.$('import-status').textContent,'reader.b1.importRefreshFailed');assert.equal(f.controller.unavailable,true);assert.deepEqual(f.controller.records,original);assert.equal(f.events.length,0);
 await f.controller.run(file());assert.equal(f.calls.length,2);
});
test('a complete import adopts the fresh records and only restores an imported position',async()=>{
 const position={mode:'parallel',variant:'interpretive'},fresh={...backup,position},restored=[];
 const f=setup({request:async url=>url.endsWith('/import')?{ok:true}:fresh,adjust:p=>restored.push(p)});await f.controller.run(file({...backup,position}));
 assert.deepEqual(f.controller.records.comments,[...fresh.comments,...original.comments]);assert.equal(f.controller.unavailable,false);assert.deepEqual(f.controller.state,position);assert.deepEqual(restored,[position]);assert.deepEqual(f.events,['reader:records-updated','reader:jump','render']);assert.equal(f.$('import-status').textContent,'reader.b1.imported');assert.equal(f.$('import-status').getAttribute('role'),'status');assert.equal(f.$('import-records').disabled,false);
 const plain=setup();await plain.controller.run(file());assert.deepEqual(plain.events,['reader:records-updated']);
});
test('concurrent file selections cannot submit overlapping imports',async()=>{
 let release;const pending=new Promise(resolve=>{release=resolve;});const f=setup({request:async url=>{if(url.endsWith('/import'))await pending;return backup;}});
 const first=f.controller.run(file());await Promise.resolve();assert.equal(f.calls.length,1);assert.equal(f.$('import-records').disabled,true);await f.controller.run(file());assert.equal(f.calls.length,1);release();await first;assert.equal(f.calls.length,2);assert.equal(f.controller.busy,false);
});
for(const stage of ['validate','submit','refresh'])test('reader disposal during '+stage+' prevents late record adoption and interface updates',async()=>{
 let release,reached;const pending=new Promise(resolve=>{release=resolve;}),entered=new Promise(resolve=>{reached=resolve;}),f=setup({request:async url=>{if(stage==='submit'&&url.endsWith('/import')||stage==='refresh'&&!url.endsWith('/import')){reached();await pending;}return backup;}});
 const input=stage==='validate'?{size:100,text:async()=>{reached();await pending;return JSON.stringify(backup);}}:file();
 const work=f.controller.run(input);await entered;f.controller.dispose();release();await work;
 assert.deepEqual(f.controller.records,original);assert.equal(f.events.length,0);assert.equal(f.$('import-status').textContent,'');assert.equal(f.controller.busy,false);assert.equal(f.calls.length,stage==='validate'?0:stage==='submit'?1:2);
});

for(const outcome of ['unknown response','success'])test('a foreground snapshot captured before import cannot unlock or replace records after '+outcome,async()=>{
 let release,reached;const pending=new Promise(resolve=>{release=resolve;}),entered=new Promise(resolve=>{reached=resolve;});
 const f=setup({request:async url=>{if(outcome==='unknown response')throw Error('response lost');return backup;}}),adoptions=[];
 const book={bookId:'synthetic',contentVersion:'v1'},sync={revision:0,pending:false,settle:async()=>{},pause(){}};
 const foreground=createReaderProgressRefresh({current:()=>({owner:'synthetic-owner',epoch:0,recordsGeneration:f.controller.generation,book,records:f.controller.records,ready:!f.controller.busy&&!f.controller.unavailable}),sync,read:async()=>{reached();await pending;return {...original,...book};},adopt:value=>{adoptions.push(value);f.controller.adoptRecovered();},local:()=>null,retain(){},conflict(){},updated(){}});
 const old=foreground.refresh();await entered;await f.controller.run(file());release();await old;
 assert.equal(adoptions.length,0,'an import generation fences a snapshot even after busy is cleared');
 assert.equal(f.controller.unavailable,outcome==='unknown response');
});
test('an import readback preserves a note acknowledged while the read was in flight',async()=>{
 let release,reached;const pending=new Promise(resolve=>{release=resolve;}),entered=new Promise(resolve=>{reached=resolve;});
 const f=setup({request:async url=>{if(!url.endsWith('/import')){reached();await pending;}return backup;}});
 const work=f.controller.run(file());await entered;f.controller.records.comments.push({id:'ack-during-read',text:'Keep this acknowledged thought',revision:2});release();await work;
 assert.ok(f.controller.records.comments.some(row=>row.id==='ack-during-read'));assert.ok(f.controller.records.comments.some(row=>row.id==='imported-note'));
});

test('position recovery begun before import cannot apply its old snapshot after import finishes',async()=>{
 let release,reached;const pending=new Promise(resolve=>{release=resolve;}),entered=new Promise(resolve=>{reached=resolve;});let reads=0;
 const f=setup({request:async url=>{if(!url.endsWith('/import')&&++reads===1){reached();await pending;return {...original,position:{chapterId:'old-chapter'}};}return backup;}});
 const old=f.controller.reconcile(true);await entered;await f.controller.run(file());release();await old;
 assert.ok(f.controller.records.comments.some(row=>row.id==='imported-note'));
 assert.deepEqual(f.events,['reader:records-updated'],'a stale position ticket produces no conflict, adoption or layout work');
});

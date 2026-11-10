import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {createIngestionRunner} from '../server/ingestion-runner.mjs';

test('a readable private import survives audio failure and an idempotent reimport repairs handoff',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-import-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const owner={id:'audio-import-owner'};let called=0;
 const library=await createLibraryService({dataDir:dir,catalogDir:null,onBookImported:async(user,book)=>{
  assert.equal(user.id,owner.id);assert.equal((await library.getBook(user,book.bookId)).contentVersion,book.contentVersion);called++;throw Error('audio unavailable');
 }});
 const input={filename:'new.txt',bytes:Buffer.from('Original first chapter.\n\nAnother paragraph.')};
 const book=await library.importDocument(owner,input);assert.equal(called,1);
 assert.equal((await library.list(owner)).length,1);await library.importDocument(owner,input);assert.equal(called,2);
 assert.equal((await library.getBook(owner,book.bookId)).sections[0].paragraphs[0].original,'Original first chapter.');
});

test('a deferred local audio quota schedules a wake at its actual future boundary',async()=>{
 const rows=new Map(),store={read:async(k,d)=>structuredClone(rows.get(k)??d),mutate:async(k,d,fn)=>{const row=structuredClone(rows.get(k)??d),value=await fn(row);rows.set(k,row);return value;}};
 let current=1000,deadline=1030,ticks=0;
 const runner=createIngestionRunner({store,ingestion:{advance:async()=>{}},env:{},now:()=>current,backgroundTick:async()=>{ticks++;if(current>=deadline)deadline=null;},hasBackgroundWork:async()=>deadline!==null&&current>=deadline,backgroundNextAt:async()=>deadline});
 await runner.tick();assert.equal(ticks,1);current=1040;
 await new Promise(resolve=>setTimeout(resolve,60));assert.ok(ticks>=2);await runner.close();
});

test('the existing ingestion wake advances pending audio without any upload job',async()=>{
 const rows=new Map();const store={read:async(k,d)=>structuredClone(rows.get(k)??d),mutate:async(k,d,fn)=>{const row=structuredClone(rows.get(k)??d),value=await fn(row);rows.set(k,row);return value;}};
 let pending=true,ticks=0,wakes=0;
 const runner=createIngestionRunner({store,ingestion:{advance:async()=>{}},env:{SUPABASE_SECRET_KEY:'fixture'},publicOrigin:'https://reader.example',
  backgroundTick:async()=>{ticks++;},hasBackgroundWork:async()=>pending,fetcher:async()=>{wakes++;return Response.json({});}});
 await runner.tick();assert.equal(ticks,1);assert.equal(wakes,1);
 pending=false;await runner.tick();assert.equal(ticks,2);assert.equal(wakes,1);await runner.close();
});

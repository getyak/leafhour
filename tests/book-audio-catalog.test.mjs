import test from 'node:test';
import assert from 'node:assert/strict';
import {catalogOpeningPlan,prepareCatalogOpenings,drainCatalogOpenings} from '../tools/prepare-book-audio.mjs';
import {createAudioCatalogLoader} from '../server/catalog-audio-grants.mjs';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import os from 'node:os';import path from 'node:path';

test('catalog opening preparation respects trusted order, whole chapter size and explicit generate',async()=>{
 const entries=Array.from({length:7},(_,i)=>({id:'book-'+i,title:'Book '+i}));
 const library={getBook:async(owner,id)=>{assert.equal(owner,null);return {bookId:id,contentVersion:'source-v1',visibility:'public',readingStart:{chapterId:'ch01'},chapters:[{id:'ch01',kind:'body'}],sections:[{chapterId:'ch01',paragraphs:[{original:'First chapter.'}]},{chapterId:'ch02',paragraphs:[{original:'Later text must not be sent.'}]}]};}};
 const plan=await catalogOpeningPlan({library,entries});assert.deepEqual(plan.map(x=>x.bookId),entries.slice(0,5).map(e=>e.id));
 assert.ok(plan.every(x=>x.characters==='First chapter.'.length));let calls=0;
 const service={prepare:async(owner,id,input)=>{calls++;assert.equal(input.scope,'chapter');assert.equal(input.chapterId,'ch01');assert.equal(input.variant,'original');return {id:'job-'+id,status:'ready',clips:[]};}};
 assert.equal((await prepareCatalogOpenings({library,entries,service,owner:{id:'verified-owner'}})).generated,false);assert.equal(calls,0);
 const result=await prepareCatalogOpenings({library,entries,service,owner:{id:'verified-owner'},generate:true});assert.equal(calls,5);assert.equal(result.jobs.length,5);
 await assert.rejects(prepareCatalogOpenings({library,entries,service,owner:{id:'verified-owner'},generate:true,maxCharacters:1}),/capacity/);
});

test('audio sharing requires an explicit source-bound catalog grant',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'audio-grants-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const source='a'.repeat(64);await writeFile(path.join(dir,'manifest.json'),JSON.stringify([
  {id:'approved',audioSharing:{permitted:true,sourceSha256:source}},
  {id:'readable'},
  {id:'stale',audioSharing:{permitted:true,sourceSha256:'b'.repeat(64)}},
  {id:'private',audioSharing:{permitted:true,sourceSha256:source}}
 ]));
 const load=await createAudioCatalogLoader({catalogDir:dir,library:{getBook:async(owner,id)=>{assert.equal(owner,null);return {bookId:id,visibility:id==='private'?'private':'public',contentVersion:'render-v1',source:{sha256:source}};}}});
 assert.equal((await load({id:'account'},'approved')).audioSharing.permitted,true);
 for(const id of ['readable','stale','private','absent'])assert.equal(await load(null,id),null,id);
});

test('catalog preparation drains only selected jobs and returns a future quota wake without spinning',async()=>{
 const owner={id:'verified'},jobs=[{id:'selected',bookId:'alice',status:'queued'},{id:'delayed',bookId:'walden',status:'queued'}];let ticks=0,reads=0;
 const service={getJob:async(who,book,id)=>{assert.equal(who,owner);reads++;return id==='delayed'?{...jobs[1],retryAt:Date.now()+3600000}:{...jobs[0],status:ticks?'ready':'queued'};},tick:async input=>{assert.deepEqual(input,{owner,bookId:'alice',jobId:'selected'});ticks++;return {processed:1};}};
 const done=await drainCatalogOpenings({service,owner,jobs});assert.equal(ticks,1);assert.equal(reads,4);assert.deepEqual(done.map(j=>j.status),['ready','queued']);
});

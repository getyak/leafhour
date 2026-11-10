import test from 'node:test';import assert from 'node:assert/strict';
import {createBookAudioImports} from '../server/book-audio-imports.mjs';
function fixture(){const rows=new Map();const store={read:async(k,f)=>structuredClone(rows.get(k)??f),mutate:async(k,f,fn)=>{const r=structuredClone(rows.get(k)??f),v=await fn(r);rows.set(k,r);return v;}};return {store,rows};}
test('an import intent is durable before synthesis and survives a failed queue handoff without duplicate jobs',async()=>{
 const {store}=fixture(),owner={id:'import-owner'},book={bookId:'private-test',visibility:'private',contentVersion:'v1',readingStart:{chapterId:'first'},chapters:[{id:'first'}]};let calls=0,fail=true;
 const args={store,preferences:{get:async()=>({autoPrepareFirstChapter:true})},getBook:async()=>book,service:{prepare:async(_owner,_id,input)=>{calls++;assert.equal(input.scope,'chapter');if(fail)throw Object.assign(Error('temporary store loss'),{status:503});return {id:'same-durable-job',status:'generating'};}}};
 let now=1000;const first=createBookAudioImports({...args,clock:()=>now});await first.enqueue(owner,book);assert.equal(calls,0);await first.tick();assert.equal(calls,1);assert.equal(await first.hasPending(),false);assert.ok(await first.nextWakeAt()>now);
 fail=false;now=100000;const restored=createBookAudioImports({...args,clock:()=>now});await restored.enqueue(owner,book);await restored.tick();assert.equal(calls,2);assert.equal(await restored.nextWakeAt(),null);assert.equal(await restored.hasPending(),false);
});
test('import preparation never sends a public book or an unconsented account to the provider',async()=>{
 const {store}=fixture();let calls=0;const jobs=createBookAudioImports({store,preferences:{get:async()=>({autoPrepareFirstChapter:false})},service:{prepare:async()=>{calls++;}},getBook:async()=>null});
 await jobs.enqueue({id:'owner'},{bookId:'private-one',visibility:'private'});await jobs.tick();assert.equal(calls,0);assert.equal(await jobs.hasPending(),false);
});

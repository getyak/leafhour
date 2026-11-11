import test from 'node:test';
import assert from 'node:assert/strict';
import {createAudioService} from '../server/audio-service.mjs';
import {emptyAudio} from '../server/audio-store.mjs';

const owner={id:'synthetic-audio-read-owner'},book='synthetic-audio-read-book';
async function fixture(t,session,{beforeMutate,mutateError,finalReadError}={}){
 let data={...emptyAudio(),sessions:[structuredClone(session)]},reads=0,mutations=0;
 const store={durable:true,async read(actor,id){assert.equal(actor,owner.id);assert.equal(id,book);reads++;if(reads===2&&finalReadError)throw finalReadError;return structuredClone(data);},async mutate(actor,id,operation){assert.equal(actor,owner.id);assert.equal(id,book);mutations++;if(mutateError)throw mutateError;beforeMutate?.(data);return operation(data);}};
 const audio=await createAudioService({store,getBook:async()=>{throw Error('Snapshot tests must not load a source or invoke a provider');},speechProvider:{available:false},env:{}});
 t.after(()=>audio.close());
 return {audio,get data(){return data;},set data(value){data=value;},get reads(){return reads;},get mutations(){return mutations;}};
}
test('clean audio snapshots use one fresh read per call without caching',async t=>{
 for(const session of [{status:'ready'},{status:'generating',workerState:'queued'},{status:'generating',workerState:'in-flight',lease:{token:'current',expiresAt:Date.now()+3600000}}]){
  const f=await fixture(t,session),first=await f.audio.readData(owner,book);
  assert.deepEqual(first.sessions,[session]);assert.equal(f.reads,1);assert.equal(f.mutations,0);
  f.data={...emptyAudio(),sessions:[{status:'cancelled'}]};
  const next=await f.audio.readData(owner,book);assert.equal(next.sessions[0].status,'cancelled');assert.equal(f.reads,2);assert.equal(f.mutations,0);
 }
});
test('expired and orphaned audio snapshots retain repair and final fresh read',async t=>{
 for(const [session,status] of [[{status:'generating',workerState:'in-flight',lease:{token:'old',expiresAt:0}},'interrupted'],[{status:'generating'},'interrupted'],[{status:'generating',workerState:'queued',lease:{token:'old',expiresAt:0}},'generating']]){
  const f=await fixture(t,session),row=(await f.audio.readData(owner,book)).sessions[0];
  assert.equal(f.reads,2);assert.equal(f.mutations,1);assert.equal(row.status,status);assert.equal(row.lease,null);
  if(status==='interrupted')assert.equal(row.error.code,'interrupted');
 }
});
test('repair rechecks a concurrent lease renewal or cancellation inside the mutation',async t=>{
 for(const replacement of [{status:'generating',workerState:'in-flight',lease:{token:'renewed',expiresAt:Date.now()+3600000}},{status:'cancelled',lease:null}]){
  const f=await fixture(t,{status:'generating',workerState:'in-flight',lease:{token:'old',expiresAt:0}},{beforeMutate:data=>{data.sessions[0]=structuredClone(replacement);}});
  assert.deepEqual((await f.audio.readData(owner,book)).sessions[0],replacement);assert.equal(f.reads,2);assert.equal(f.mutations,1);
 }
});
test('repair failures never return the original stale snapshot',async t=>{
 for(const stage of ['mutateError','finalReadError']){
  const failure=Error('synthetic-'+stage),f=await fixture(t,{status:'generating'},{[stage]:failure});
  await assert.rejects(f.audio.readData(owner,book),error=>error===failure);assert.equal(f.mutations,1);
 }
});

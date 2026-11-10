import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createReadingGuideService} from '../server/reading-guide.mjs';
const user={id:'guide-lifecycle-owner'}, input={bookId:'book-a',contentVersion:'v1',sourceKind:'local-device',locale:'en',context:{title:'Opening',author:'',chapters:[{id:'c',title:'Opening'}],passages:[{id:'p',chapterId:'c',original:'A bounded source opening.'}]}}, output={opening:'A source-bound welcome.',method:'Follow the opening at your pace.',readingQuestion:'What catches your attention?',model:'fixture'};
async function setup(t,extra={}){const dataDir=await mkdtemp(path.join(tmpdir(),'get407-'));t.after(()=>rm(dataDir,{recursive:true,force:true}));return {dataDir,...extra};}
test('concurrent and cold opens observe a durable attempt and reuse one result',async t=>{
 let release,started,calls=0;const began=new Promise(r=>started=r),options=await setup(t,{generator:async()=>{calls++;started();return new Promise(r=>release=r);}}),first=createReadingGuideService(options),cold=createReadingGuideService(options);
 assert.equal((await first.view(user,input)).state,'missing');
 const pending=first.ensure(user,input);await began;
 assert.equal((await cold.ensure(user,input)).state,'preparing');assert.equal((await cold.view(user,input)).state,'preparing');assert.equal(calls,1);
 release(output);const ready=await pending;assert.equal(ready.state,'ready');assert.deepEqual((await cold.ensure(user,input)).guide,ready.guide);assert.equal(calls,1);
});
test('provider transport failure and expired work never replay, even with explicit retry',async t=>{
 let calls=0,now=1000;const options=await setup(t,{clock:()=>now,generator:async()=>{calls++;throw Error('transport result unknown');}}),service=createReadingGuideService(options);
 await assert.rejects(service.ensure(user,input));assert.equal((await service.view(user,input)).state,'unknown');
 assert.equal((await createReadingGuideService(options).ensure(user,input,{retry:true})).state,'unknown');assert.equal(calls,1);
 let started;const began=new Promise(r=>started=r),other=createReadingGuideService({...options,generator:async()=>{started();return new Promise(()=>{});},timeoutMs:30});
 const pending=other.ensure(user,{...input,bookId:'book-expired'});await began;now+=31;
 assert.equal((await service.ensure(user,{...input,bookId:'book-expired'})).state,'unknown');await Promise.all([assert.rejects(pending),new Promise(r=>setTimeout(r,40))]);assert.equal(calls,1);
});
test('completed invalid output requires explicit retry while known safe quota errors do not auto replay',async t=>{
 let calls=0;const service=createReadingGuideService(await setup(t,{generator:async()=>{calls++;return calls===1?{}:output;}}));
 await assert.rejects(service.ensure(user,input));assert.equal((await service.view(user,input)).state,'failed');
 assert.equal((await service.ensure(user,input)).state,'failed');assert.equal(calls,1);
 assert.equal((await service.ensure(user,input,{retry:true})).state,'ready');assert.equal(calls,2);
 assert.equal((await service.view({...user,id:'other'},input)).state,'missing');assert.equal((await service.view(user,{...input,bookId:'other'})).state,'missing');assert.equal((await service.view(user,{...input,contentVersion:'v2'})).state,'missing');
});

test('real adapter invalid completion and proven pre-dispatch failure allow only explicit retry',async t=>{
 const {createReadingGuideGenerator}=await import('../harness/reading-guide-generator.mjs');
 const adapter=createReadingGuideGenerator({makeGenerator:()=>async()=>({summary:'not JSON'})}),service=createReadingGuideService(await setup(t,{generator:adapter}));
 await assert.rejects(service.ensure(user,input));assert.equal((await service.view(user,input)).state,'failed');
 for(const readerStage of ['preparation','initialize']){const safe=createReadingGuideService(await setup(t,{generator:async()=>{throw Object.assign(Error('startup failed'),{readerStage});}}));await assert.rejects(safe.ensure(user,input));assert.equal((await safe.view(user,input)).state,'failed');}
});

async function legacyLanguageFixture(t,generator){
 const rows=new Map(),dataStore={read:async(key,fallback)=>structuredClone(rows.get(key)??fallback),mutate:async(key,fallback,operation)=>{const row=structuredClone(rows.get(key)??fallback),result=await operation(row);rows.set(key,row);return structuredClone(result);}};
 let next=async()=>output,calls=0;const options=await setup(t,{dataStore,generator:async job=>{calls++;return next(job);}}),service=createReadingGuideService(options),old=(await service.ensure(user,input)).guide;
 for(const row of rows.values())if(row.value?.id===old.id){Object.assign(row.value,{opening:'开篇中的文字让人想到安静的阅读，值得留意其中细节。',method:'你可以先慢慢读下去，感受这里呈现的阅读氛围和词语。',readingQuestion:'你觉得这段开篇哪些地方最值得留意？'});Object.assign(old,row.value);}
 next=generator;const reference={kind:'leafhour-reading-guide-context',schemaVersion:1,origin:'ai',guideId:old.id,bookId:input.bookId,contentVersion:input.contentVersion,sourceKind:input.sourceKind,locale:input.locale};
 return {service,old,reference,calls:()=>calls,options};
}

test('old wrong-language cache stays preserved until one explicit replacement, including old chat references',async t=>{
 let release,started;const began=new Promise(resolve=>started=resolve),f=await legacyLanguageFixture(t,async job=>{assert.equal(job.locale,'en');assert.deepEqual(job.context,input.context);started();return new Promise(resolve=>release=resolve);});
 const scope={bookId:input.bookId,contentVersion:input.contentVersion,sourceKind:input.sourceKind};
 assert.equal((await f.service.resolveReference(user,f.reference,scope)).opening,f.old.opening);
 assert.deepEqual((({state,guide})=>({state,guide}))(await f.service.view(user,input)),{state:'failed',guide:null});assert.equal((await f.service.ensure(user,input)).state,'failed');assert.equal(f.calls(),1);
 const pending=f.service.ensure(user,input,{retry:true});await began;assert.equal((await f.service.view(user,input)).state,'preparing');assert.equal((await f.service.ensure(user,input,{retry:true})).state,'preparing');assert.equal(f.calls(),2);
 release(output);const replacement=(await pending).guide;assert.notEqual(replacement.id,f.old.id);assert.equal((await f.service.view(user,input)).guide.id,replacement.id);assert.equal((await f.service.ensure(user,input)).guide.id,replacement.id);assert.equal(f.calls(),2);
 const cold=createReadingGuideService(f.options);assert.equal((await cold.resolveReference(user,f.reference,scope)).opening,f.old.opening);assert.equal((await cold.resolveReference(user,{...f.reference,guideId:replacement.id},scope)).opening,output.opening);
 await assert.rejects(cold.resolveReference({id:'other-owner'},f.reference,scope),error=>error.status===404);
});

test('unknown replacement never repeats automatically or explicitly and keeps the original reference',async t=>{
 const f=await legacyLanguageFixture(t,async()=>{throw Error('transport outcome unknown');});await assert.rejects(f.service.ensure(user,input,{retry:true}));assert.equal((await f.service.view(user,input)).state,'unknown');assert.equal((await f.service.ensure(user,input,{retry:true})).state,'unknown');assert.equal(f.calls(),2);
 assert.equal((await f.service.resolveReference(user,f.reference,{bookId:input.bookId,contentVersion:input.contentVersion,sourceKind:input.sourceKind})).opening,f.old.opening);
});

test('a completed wrong-language replacement keeps the old reference and allows only another explicit retry',async t=>{
 const f=await legacyLanguageFixture(t,async()=>({...output,opening:'这次仍然错误地返回了中文导览说明，不能当作英文结果保存。'}));
 await assert.rejects(f.service.ensure(user,input,{retry:true}));assert.equal((await f.service.view(user,input)).state,'failed');assert.equal((await f.service.ensure(user,input)).state,'failed');assert.equal(f.calls(),2);
 assert.equal((await f.service.resolveReference(user,f.reference,{bookId:input.bookId,contentVersion:input.contentVersion,sourceKind:input.sourceKind})).opening,f.old.opening);
});

test('an expired replacement keeps the old reference and remains unknown across cold explicit retries',async t=>{
 let release,started,now=1000;const began=new Promise(resolve=>started=resolve),f=await legacyLanguageFixture(t,async()=>{started();return new Promise(resolve=>release=resolve);}),options={...f.options,clock:()=>now,timeoutMs:50},service=createReadingGuideService(options);
 const pending=service.ensure(user,input,{retry:true});await began;now+=51;const cold=createReadingGuideService(options);assert.equal((await cold.view(user,input)).state,'unknown');assert.equal((await cold.ensure(user,input,{retry:true})).state,'unknown');assert.equal(f.calls(),2);
 release(output);await assert.rejects(pending);assert.equal((await cold.view(user,input)).state,'unknown');assert.equal((await cold.resolveReference(user,f.reference,{bookId:input.bookId,contentVersion:input.contentVersion,sourceKind:input.sourceKind})).opening,f.old.opening);
});

test('a correct older cache receives only a derived language-check marker without generation or durable changes',async t=>{
 const rows=new Map(),store={read:async(key,fallback)=>structuredClone(rows.get(key)??fallback),mutate:async(key,fallback,operation)=>{const row=structuredClone(rows.get(key)??fallback),result=await operation(row);rows.set(key,row);return structuredClone(result);}};
 let calls=0;const options=await setup(t,{dataStore:store,generator:async()=>{calls++;return output;}}),service=createReadingGuideService(options),saved=(await service.ensure(user,input)).guide;
 for(const row of rows.values())if(row.value?.id===saved.id)delete row.value.languageCheckVersion;
 const before=structuredClone([...rows]),cold=createReadingGuideService(options),result=await cold.view(user,input);assert.equal(result.state,'ready');assert.equal(result.guide.id,saved.id);assert.equal(result.guide.languageCheckVersion,1);assert.equal(calls,1);assert.deepEqual([...rows],before);assert.equal((await cold.ensure(user,input)).guide.id,saved.id);assert.equal(calls,1);
});

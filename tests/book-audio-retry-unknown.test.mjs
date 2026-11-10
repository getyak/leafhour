import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createBookAudioService} from '../server/book-audio-service.mjs';
import {createBookAudioStorage} from '../server/book-audio-storage.mjs';
import {createAudioRoutes} from '../server/audio-routes.mjs';
import {pcmWav} from './audio-fixture.mjs';

const owner={id:'retry-owner'},other={id:'another-owner'};
const hash=value=>createHash('sha256').update(value).digest('hex');
const assetKey=id=>'book-audio/assets/v1/'+id;
const input=(id='initial',passage='p1')=>({contentVersion:'v1',chapterId:'c1',variant:'original',scope:'window',throughPassageId:passage,from:{passageId:passage,start:0},idempotencyKey:id});

async function fixture(t,{catalog=false}={}){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-retry-unknown-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const book={bookId:'retry-book',contentVersion:'v1',visibility:catalog?'public':'private',audioSharing:{permitted:catalog},source:{format:'txt'},chapters:[{id:'c1'}],sections:[{chapterId:'c1',paragraphs:[{id:'p1',original:'One.'},{id:'p2',original:'Two.'},{id:'p3',original:'Three.'}]}]};
 const store=createBookAudioStorage({dataDir:dir}),work=[],calls=[],control={succeed:false,wait:null,entered:null},provider={available:true,model:'fixture',voice:'fixture',configFingerprint:'retry-fixture',async synthesize(value){calls.push(value);if(control.entered)control.entered();if(control.wait)await control.wait;if(!control.succeed&&value.text!=='Three.')throw Object.assign(Error('response unknown'),{providerRequestId:'receipt-'+calls.length});return {bytes:pcmWav(),mimeType:'audio/wav'};}};
 const args={store,provider,getBook:async(user,id)=>{if(!user?.id||id!==book.bookId)throw Object.assign(Error('hidden'),{status:404});return structuredClone(book);},getCatalogBook:async()=>catalog?structuredClone(book):null,schedule:p=>work.push(p)};
 const service=createBookAudioService(args),drain=async()=>{for(let i=0;i<20;i++){await Promise.all(work.splice(0));if(!(await service.tick()).pending)break;}};
 const prepare=async(request=input())=>{const job=await service.prepare(owner,book.bookId,request);await drain();return service.getJob(owner,book.bookId,job.id,{reconcile:false});};
 const approval=async job=>({clipId:job.clips[0].id,previousRequestId:(await store.read(assetKey(job.clips[0].id),null)).requestId,idempotencyKey:'approved-retry',acknowledgeDuplicateCharge:true});
 return {store,service,args,control,calls,work,book,drain,prepare,approval};
}

test('retrying an unknown block requires acknowledgement, its exact receipt and the original authorized owner',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job),before=await f.store.read(assetKey(request.clipId),null);
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,acknowledgeDuplicateCharge:false}),e=>e.status===400&&e.code==='duplicate_charge_acknowledgement_required');
 await assert.rejects(f.service.retryUnknown(other,'retry-book',job.id,request),e=>e.status===404);
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,previousRequestId:'not-the-original-request'}),e=>e.status===409&&e.code==='unknown_request_mismatch');
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,clipId:'f'.repeat(64)}),e=>e.status===404);
 assert.deepEqual(await f.store.read(assetKey(request.clipId),null),before);assert.equal(f.calls.length,1);
});

test('concurrent retry acknowledgements and receipt replay dispatch only one distinct new attempt and retain the old audit',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job),before=await f.store.read(assetKey(request.clipId),null),dispatch='book-audio/dispatches/v1/'+request.clipId+'/'+hash(before.requestId),receipt=await f.store.read(dispatch,null);
 f.control.succeed=true;let release,entered;f.control.wait=new Promise(r=>release=r);const started=new Promise(r=>entered=r);f.control.entered=entered;
 const restarted=createBookAudioService(f.args);
 await Promise.all([f.service.retryUnknown(owner,'retry-book',job.id,request),restarted.retryUnknown(owner,'retry-book',job.id,request)]);await started;
 assert.equal(f.calls.length,2);assert.notEqual(f.calls[1].requestId,before.requestId);
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,idempotencyKey:'unapproved-new-attempt'}),e=>e.status===409&&e.code==='audio_not_unknown');
 release();await f.drain();assert.equal((await f.service.getJob(owner,'retry-book',job.id,{reconcile:false})).status,'ready');
 await createBookAudioService(f.args).retryUnknown(owner,'retry-book',job.id,request);await f.drain();assert.equal(f.calls.length,2);
 const asset=await f.store.read(assetKey(request.clipId),null),audit=asset.unknownRetryApprovals;
 assert.equal(audit.length,1);assert.equal(audit[0].idempotencyKey,request.idempotencyKey);assert.equal(audit[0].previous.requestId,before.requestId);assert.equal(audit[0].previous.providerRequestId,before.providerRequestId);assert.equal(audit[0].previous.submittedAt,before.submittedAt);assert.equal(audit[0].acknowledgeDuplicateCharge,true);assert.deepEqual(await f.store.read(dispatch,null),receipt);
 const exposed=JSON.stringify([await f.service.getManifest(owner,'retry-book',job.editionId),await f.service.exportBook(owner,'retry-book')]);assert.ok(!exposed.includes('unknownRetryApprovals'));assert.ok(!exposed.includes(request.idempotencyKey));
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,idempotencyKey:'ready-must-stay-ready'}),e=>e.status===409&&e.code==='audio_not_unknown');
});

test('an approved retry changes only its chosen unknown block even when the chapter has an earlier unknown block',async t=>{
 const f=await fixture(t,{catalog:true}),first=await f.prepare(input('first','p1')),second=await f.prepare(input('second','p2'));await f.prepare(input('ready','p3'));
 const job=await f.prepare({contentVersion:'v1',chapterId:'c1',variant:'original',scope:'chapter',idempotencyKey:'chapter'}),untouched=await f.store.read(assetKey(first.clips[0].id),null),ready=await f.store.read(assetKey(job.clips[2].id),null),request={...await f.approval(second),idempotencyKey:'retry-only-second'};
 f.control.succeed=true;await f.service.retryUnknown(owner,'retry-book',job.id,request);await f.drain();const after=await f.service.getJob(owner,'retry-book',job.id,{reconcile:false});
 assert.deepEqual(after.clips.map(c=>c.status),['unknown','ready','ready']);assert.equal(f.calls.length,4);assert.equal(f.calls[3].text,'Two.');assert.deepEqual(await f.store.read(assetKey(first.clips[0].id),null),untouched);assert.deepEqual(await f.store.read(assetKey(job.clips[2].id),null),ready);
});

test('a single-block approval never resumes an ordinary pending chapter tail on polling, cron or restart',async t=>{
 const f=await fixture(t),job=await f.prepare({contentVersion:'v1',chapterId:'c1',variant:'original',scope:'chapter',idempotencyKey:'chapter-with-pending-tail'}),request=await f.approval(job);
 assert.deepEqual(job.clips.map(c=>c.status),['unknown','pending','pending']);f.control.succeed=true;await f.service.retryUnknown(owner,'retry-book',job.id,request);await f.drain();
 for(let i=0;i<3;i++){await f.service.getJob(owner,'retry-book',job.id,{reconcile:false});await createBookAudioService(f.args).tick();await f.drain();}
 assert.equal(f.calls.length,2);const after=await f.service.getJob(owner,'retry-book',job.id,{reconcile:false});assert.deepEqual(after.clips.map(c=>c.status),['ready','pending','pending']);
 const resumed=await f.prepare({contentVersion:'v1',chapterId:'c1',variant:'original',scope:'chapter',idempotencyKey:'new-explicit-chapter-preparation'});assert.equal(resumed.status,'ready');assert.equal(f.calls.length,4);
});

test('one retry key binds its exact clip and receipt across jobs in the same account and book',async t=>{
 const f=await fixture(t),first=await f.prepare(input('first','p1')),second=await f.prepare(input('second','p2')),job=await f.prepare({contentVersion:'v1',chapterId:'c1',variant:'original',scope:'chapter',idempotencyKey:'chapter'}),request=await f.approval(first),otherTarget={...await f.approval(second),idempotencyKey:request.idempotencyKey};
 f.control.succeed=true;await f.service.retryUnknown(owner,'retry-book',job.id,request);
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,otherTarget),e=>e.status===409&&e.code==='idempotency_conflict');
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',second.id,otherTarget),e=>e.status===409&&e.code==='idempotency_conflict');await f.drain();assert.equal(f.calls.length,3);assert.equal((await f.store.read(assetKey(second.clips[0].id),null)).status,'unknown');
});

test('a lost acknowledgement after the asset admission remains recoverable with the same retry key',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job);f.control.succeed=true;
 let accountWrites=0;const accountPrefix='book-audio/accounts/v1/',broken=createBookAudioService({...f.args,store:{...f.store,async mutate(key,fallback,fn){if(key.startsWith(accountPrefix)&&++accountWrites===2)throw Error('reply lost after durable asset approval');return f.store.mutate(key,fallback,fn);}}});
 await assert.rejects(broken.retryUnknown(owner,'retry-book',job.id,request),/reply lost/);assert.equal(f.calls.length,1);assert.equal((await f.store.read(assetKey(request.clipId),null)).status,'pending');
 await createBookAudioService(f.args).retryUnknown(owner,'retry-book',job.id,request);await f.drain();assert.equal(f.calls.length,2);assert.equal((await f.service.getJob(owner,'retry-book',job.id,{reconcile:false})).status,'ready');
});

test('a crash between confirmation binding and asset admission retains the target and permits exact replay',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job);f.control.succeed=true;let failed=false;
 const broken=createBookAudioService({...f.args,store:{...f.store,async mutate(key,fallback,fn){if(!failed&&key===assetKey(request.clipId)){failed=true;throw Error('interrupted before asset admission');}return f.store.mutate(key,fallback,fn);}}});
 await assert.rejects(broken.retryUnknown(owner,'retry-book',job.id,request),/interrupted/);assert.equal((await f.store.read(assetKey(request.clipId),null)).status,'unknown');
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,previousRequestId:'changed-target-after-crash'}),e=>e.code==='idempotency_conflict');await f.service.retryUnknown(owner,'retry-book',job.id,request);await f.drain();assert.equal(f.calls.length,2);
});

test('a poll holding an old unknown snapshot cannot revoke a newly activated retry while its provider is running',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job);let paused,releasePoll,entered,releaseProvider,intercept=true;
 const oldPollPaused=new Promise(r=>paused=r),pollGate=new Promise(r=>releasePoll=r),providerEntered=new Promise(r=>entered=r);f.control.succeed=true;f.control.entered=entered;f.control.wait=new Promise(r=>releaseProvider=r);
 const poller=createBookAudioService({...f.args,store:{...f.store,async mutate(key,fallback,fn){if(intercept&&key.startsWith('book-audio/accounts/v1/')){intercept=false;paused();await pollGate;}return f.store.mutate(key,fallback,fn);}}});
 const poll=poller.getJob(owner,'retry-book',job.id,{reconcile:false});await oldPollPaused;await f.service.retryUnknown(owner,'retry-book',job.id,request);await providerEntered;releasePoll();const response=await poll;
 const data=await f.store.read('book-audio/accounts/v1/'+hash(owner.id)+'/'+hash('retry-book'),null),current=data.jobs.find(value=>value.id===job.id);assert.equal(current.status,'generating');assert.equal(response.status,'generating');releaseProvider();await f.drain();assert.equal((await f.service.getJob(owner,'retry-book',job.id,{reconcile:false})).status,'ready');assert.equal(f.calls.length,2);
});

test('a stale or purged private request cannot reopen its unknown audio',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job);f.book.contentVersion='v2';await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,request),e=>e.code==='stale_source');f.book.contentVersion='v1';await f.service.purgeBook(owner,'retry-book');await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,request),e=>e.status===404||e.code==='audio_purged');assert.equal(f.calls.length,1);
});

test('replaying the same approval after another unknown response never authorizes a third submission',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job);await f.service.retryUnknown(owner,'retry-book',job.id,request);await f.drain();assert.equal(f.calls.length,2);
 await createBookAudioService(f.args).retryUnknown(owner,'retry-book',job.id,request);await f.drain();assert.equal(f.calls.length,2);assert.equal((await f.service.getJob(owner,'retry-book',job.id,{reconcile:false})).status,'unknown');
 await assert.rejects(f.service.retryUnknown(owner,'retry-book',job.id,{...request,previousRequestId:f.calls[1].requestId}),e=>e.code==='idempotency_conflict');
});

test('imported unknown history stays fenced and only its newly approved local dispatch can be reconciled',async t=>{
 const from=await fixture(t);await from.prepare();const backup=await from.service.exportBook(owner,'retry-book'),f=await fixture(t);let lookups=0;
 f.args.provider.reconcile=async value=>{lookups++;assert.equal(value.providerRequestId,'fresh-local-header');assert.equal(value.submissionRequestId,f.calls[0].requestId);return {bytes:pcmWav(),mimeType:'audio/wav'};};
 f.args.provider.synthesize=async value=>{f.calls.push(value);throw Object.assign(Error('new response unknown'),{providerRequestId:'fresh-local-header'});};
 await f.service.restoreBook(owner,'retry-book',backup);const job=await f.service.prepare(owner,'retry-book',input('restored'));await f.service.getJob(owner,'retry-book',job.id);assert.equal(lookups,0);assert.equal(f.calls.length,0);
 const request=await f.approval(job);await f.service.retryUnknown(owner,'retry-book',job.id,request);await f.drain();assert.equal(f.calls.length,1);assert.notEqual(f.calls[0].requestId,request.previousRequestId);
 assert.equal((await f.service.reconcileJob(owner,'retry-book',job.id)).status,'ready');assert.equal(lookups,1);
});

test('a private purge racing approval removes its inventoried asset and prevents any new submission',async t=>{
 const f=await fixture(t),job=await f.prepare(),request=await f.approval(job);let entered,release;const started=new Promise(r=>entered=r),paused=new Promise(r=>release=r);let intercept=true;
 const service=createBookAudioService({...f.args,store:{...f.store,async mutate(key,fallback,fn){if(intercept&&key===assetKey(request.clipId)){intercept=false;entered();await paused;}return f.store.mutate(key,fallback,fn);}}});
 const retry=service.retryUnknown(owner,'retry-book',job.id,request);await started;assert.equal((await f.service.purgeBook(owner,'retry-book')).status,'purging');release();await assert.rejects(retry,e=>e.status===404||e.code==='audio_purged');assert.equal((await f.service.purgeBook(owner,'retry-book')).status,'purged');assert.equal(await f.store.read(assetKey(request.clipId),null),null);assert.equal(f.calls.length,1);
});

test('the explicit retry route forwards confirmation to the domain and awaits its receipt',async()=>{
 let release,begin;const entered=new Promise(r=>begin=r),pending=new Promise(r=>release=r),request={clipId:'a'.repeat(64),previousRequestId:'original',idempotencyKey:'approved',acknowledgeDuplicateCharge:true};
 const routes=createAudioRoutes({audio:null,library:{getBook:async()=>({bookId:'retry-book'})},bookAudio:{async retryUnknown(user,bookId,jobId,body){assert.equal(user.id,owner.id);assert.equal(bookId,'retry-book');assert.equal(jobId,'job-one');assert.deepEqual(body,request);return {id:jobId,status:'generating'};}}});
 let settled=false,response;const operation=routes.handle({req:{method:'POST'},res:{setHeader(){}},user:owner,bookId:'retry-book',action:'editions/jobs/job-one/retry-unknown',body:request,send:async(status,data)=>{response={status,data};begin();await pending;}}).then(value=>{settled=true;return value;});
 await Promise.race([entered,operation.then(()=>{throw Error('explicit retry route was not handled');})]);assert.equal(settled,false);assert.equal(response.status,202);release();assert.equal(await operation,true);
});

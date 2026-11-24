import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';
import {createBookAudioStorage} from '../server/book-audio-storage.mjs';
import {createLibraryService} from '../server/library-service.mjs';
import {createBookAudioService} from '../server/book-audio-service.mjs';
import {createBookAudioProvider} from '../server/book-audio-provider.mjs';
import {pcmWav} from './audio-fixture.mjs';
import {executionAuthority,withExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {providerMeterContext,withProviderMeter} from '../server/provider-metering.mjs';

const alice={id:'alice'},bob={id:'bob'};
const book=()=>({bookId:'sample',contentVersion:'source-v1',visibility:'public',audioSharing:{permitted:true},sourceLanguage:'en',targetLanguage:'zh',source:{sha256:'trusted-source',format:'md'},chapters:[{id:'c1'},{id:'c2'}],sections:[{id:'s1',chapterId:'c1',paragraphs:[{id:'p1',original:'# Heading\n\nA **bold** [link](https://example.com).',translations:{literal:{text:'直译一。',sourceVersion:'source-v1',targetLanguage:'zh'},interpretive:{text:'意译一。',sourceVersion:'source-v1',targetLanguage:'zh'}},translationsByLanguage:{ja:{literal:{text:'日本語。',sourceVersion:'source-v1',targetLanguage:'ja'}}}},{id:'p2',original:'The second paragraph.'}]},{id:'s2',chapterId:'c2',paragraphs:[{id:'p3',original:'The next chapter.'}]}]});
const input=(extra={})=>({contentVersion:'source-v1',chapterId:'c1',variant:'original',scope:'chapter',idempotencyKey:'request-one',...extra});
async function setup(t,{books={},catalog=book(),provider:provided,options={}}={}){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-book-audio-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const store=createIngestionStorage({dataDir:dir}),work=[],calls=[];
 const provider=provided||{available:true,provider:'fixture',model:'fixture-model',voice:'fixture-voice',configFingerprint:'fixture-v1',async synthesize(value){calls.push(value);return {bytes:pcmWav(),mimeType:'audio/wav'};}};
 const getBook=async(owner,id)=>{if(id!=='sample'||!owner?.id)throw Object.assign(Error('hidden'),{status:404});return structuredClone(books[owner.id]||catalog);};
 const getCatalogBook=async()=>catalog?.visibility==='public'?structuredClone(catalog):null;
 const args={store,getBook,getCatalogBook,provider,schedule:p=>work.push(p),...options};
 const service=createBookAudioService(args);
 const drain=async()=>{for(let n=0;n<50;n++){await Promise.all(work.splice(0));const result=await service.tick();if(!result.pending)break;}};
 return {dir,store,service,args,work,calls,drain,books,catalog};
}

test('catalog original persists exact canonical ranges and reuses bytes across accounts and service restarts',async t=>{
 const f=await setup(t);let a=await f.service.prepare(alice,'sample',input());await f.drain();a=await f.service.getJob(alice,'sample',a.id);
 assert.equal(a.status,'ready');assert.equal(a.clips.length,2);assert.equal(a.clips[0].text,'Heading\nA bold link.\n');assert.deepEqual([a.clips[0].start,a.clips[0].end],[0,21]);assert.equal(a.clips[0].textRepresentation,'native-plain-v1');assert.equal(a.clips[0].sourceHash,createHash('sha256').update('# Heading\n\nA **bold** [link](https://example.com).').digest('hex'));assert.ok(a.clips[0].durationSeconds>0);
 const first=await f.service.getClip(alice,'sample',a.editionId,a.clips[0].id);assert.deepEqual(first.bytes,pcmWav());
 const restarted=createBookAudioService(f.args),b=await restarted.prepare(bob,'sample',input({idempotencyKey:'bob-one'}));await f.drain();assert.equal(b.editionId,a.editionId);assert.equal(b.clips[0].id,a.clips[0].id);assert.equal(b.status,'ready');assert.equal(f.calls.length,2);
 assert.equal((await restarted.getManifest(bob,'sample',b.editionId)).id,b.editionId);
});

test('private uploads never share editions even when their text and claimed public metadata match',async t=>{
 const privateBook={...book(),visibility:'private'},f=await setup(t,{books:{alice:privateBook,bob:privateBook}});
 const a=await f.service.prepare(alice,'sample',input()),b=await f.service.prepare(bob,'sample',input());await f.drain();assert.notEqual(a.editionId,b.editionId);assert.equal(f.calls.length,4);
 await assert.rejects(f.service.getManifest(bob,'sample',a.editionId),e=>e.status===404);
 await assert.rejects(f.service.getClip(bob,'sample',a.editionId,a.clips[0].id),e=>e.status===404);
});

test('a forged public overlay cannot enter the trusted shared original',async t=>{
 const modified=book();modified.sections[0].paragraphs[0].original='Private replacement';
 const f=await setup(t,{books:{alice:modified}}),a=await f.service.prepare(alice,'sample',input()),b=await f.service.prepare(bob,'sample',input());await f.drain();assert.notEqual(a.editionId,b.editionId);assert.equal(a.clips[0].text,'Private replacement\n');
});

test('translation identity isolates account, target language, variant and actual edited text',async t=>{
 const f=await setup(t),a=await f.service.prepare(alice,'sample',input({variant:'literal',targetLanguage:'zh',scope:'window'})),b=await f.service.prepare(bob,'sample',input({variant:'literal',targetLanguage:'zh',scope:'window'})),c=await f.service.prepare(alice,'sample',input({variant:'interpretive',targetLanguage:'zh',scope:'window',idempotencyKey:'interpretive'})),d=await f.service.prepare(alice,'sample',input({variant:'literal',targetLanguage:'ja',scope:'window',idempotencyKey:'japanese'}));await f.drain();assert.equal(new Set([a.editionId,b.editionId,c.editionId,d.editionId]).size,4);assert.equal(a.clips[0].text,'直译一。');assert.equal(d.clips[0].text,'日本語。');
 f.catalog.sections[0].paragraphs[0].translations.literal.text='修订后的直译。';const changed=await f.service.prepare(alice,'sample',input({variant:'literal',targetLanguage:'zh',scope:'window',idempotencyKey:'edited'}));assert.notEqual(changed.editionId,a.editionId);await f.drain();
 await assert.rejects(f.service.getClip(alice,'sample',a.editionId,a.clips[0].id),e=>e.code==='stale_source');
});

test('missing or outdated translations are never silently filled with original text',async t=>{
 const f=await setup(t);await assert.rejects(f.service.prepare(alice,'sample',input({variant:'literal',scope:'chapter'})),e=>e.code==='missing_translation');
 f.catalog.sections[0].paragraphs[0].translations.literal.sourceVersion='old';await assert.rejects(f.service.prepare(alice,'sample',input({variant:'literal',scope:'window'})),e=>e.code==='stale_source');assert.equal(f.calls.length,0);
});

test('stable full-passage blocks snap backward and a window crosses chapter boundaries',async t=>{
 const long=book();long.sections[0].paragraphs[0].original='a'.repeat(2500);const f=await setup(t,{catalog:long,options:{windowClips:2}});
 const a=await f.service.prepare(alice,'sample',input({scope:'window',from:{passageId:'p1',start:1300}}));assert.deepEqual(a.clips.map(c=>[c.start,c.end]),[[1200,2400],[2400,2501]]);assert.equal(a.continuation.passageId,'p2');
 const b=await f.service.prepare(alice,'sample',input({scope:'window',from:{passageId:'p2',start:0},idempotencyKey:'cross-chapter'}));assert.deepEqual(b.clips.map(c=>c.chapterId),['c1','c2']);assert.equal(b.continuation,null);await f.drain();
});

test('chapter preparation completes without polling playback and concurrent subscribers submit each shared block once',async t=>{
 const f=await setup(t),[a,b]=await Promise.all([f.service.prepare(alice,'sample',input()),f.service.prepare(bob,'sample',input())]);await f.drain();assert.equal(f.calls.length,2);assert.equal((await f.service.getJob(alice,'sample',a.id)).status,'ready');assert.equal((await f.service.getJob(bob,'sample',b.id)).status,'ready');
});

test('text edited during a paid request is never published as ready',async t=>{
 let resolve,started;const wait=new Promise(r=>started=r),pending=new Promise(r=>resolve=r),provider={available:true,model:'test',voice:'test',configFingerprint:'test',async synthesize(){started();return pending;}};
 const f=await setup(t,{provider}),job=await f.service.prepare(alice,'sample',input());await wait;f.catalog.sections[0].paragraphs[0].original='Changed source';resolve({bytes:pcmWav(),mimeType:'audio/wav'});await Promise.all(f.work.splice(0));await assert.rejects(f.service.getJob(alice,'sample',job.id),e=>e.code==='stale_source');
});

test('unknown provider outcome survives restart and a new idempotency key cannot resubmit it',async t=>{
 let calls=0;const provider={available:true,model:'test',voice:'test',configFingerprint:'test',async synthesize(){calls++;throw Error('network disconnected after submit');}},f=await setup(t,{provider}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'unknown');
 const restarted=createBookAudioService(f.args),again=await restarted.prepare(alice,'sample',input({idempotencyKey:'retry-unknown'}));await restarted.tick();await Promise.all(f.work.splice(0));assert.equal(again.status,'unknown');assert.equal(calls,1);
});

test('expired in-flight lease becomes unknown instead of being paid twice',async t=>{
 let now=1000,started;const wait=new Promise(r=>started=r),never=new Promise(()=>{});let calls=0;
 const provider={available:true,model:'test',voice:'test',configFingerprint:'test',async synthesize(){calls++;started();return never;}},f=await setup(t,{provider,options:{clock:()=>now,leaseMs:100}}),job=await f.service.prepare(alice,'sample',input());await wait;now=1200;
 const restarted=createBookAudioService(f.args);await restarted.tick();const status=await restarted.getJob(alice,'sample',job.id);assert.equal(status.status,'unknown');assert.equal(calls,1);
});

test('cancelling one shared subscriber preserves the other subscriber and completed assets',async t=>{
 const f=await setup(t),a=await f.service.prepare(alice,'sample',input()),b=await f.service.prepare(bob,'sample',input());await f.service.cancelJob(alice,'sample',a.id);await f.drain();assert.equal((await f.service.getJob(alice,'sample',a.id)).status,'cancelled');assert.equal((await f.service.getJob(bob,'sample',b.id)).status,'ready');assert.equal(f.calls.length,2);
});

test('pre-response cancellation is a durable exact idempotency tombstone',async t=>{
 const f=await setup(t);assert.deepEqual(await f.service.cancelRequest(alice,'sample','cancel-first'),{status:'cancelled',idempotencyKey:'cancel-first'});const restarted=createBookAudioService(f.args);assert.deepEqual(await restarted.prepare(alice,'sample',input({idempotencyKey:'cancel-first'})),{status:'cancelled',idempotencyKey:'cancel-first'});assert.equal(f.calls.length,0);
});

test('idempotency keys cannot be reused to widen or change the authorized range',async t=>{
 const f=await setup(t);await f.service.prepare(alice,'sample',input({scope:'window'}));await assert.rejects(f.service.prepare(alice,'sample',input({scope:'chapter'})),e=>e.status===409);await f.drain();
});

test('download verifies checksum and authorization again before serving audio',async t=>{
 const f=await setup(t),job=await f.service.prepare(alice,'sample',input());await f.drain();const manifest=await f.service.getManifest(alice,'sample',job.editionId),clip=manifest.clips[0];await f.store.putBlob('book-audio/blobs/v1/'+clip.id+(clip.blobSha256?'/'+clip.blobSha256:''),Buffer.from('corrupted'));await assert.rejects(f.service.getClip(alice,'sample',job.editionId,clip.id),e=>e.code==='checksum_mismatch');
});

test('a passage-bounded window preserves a real continuation without preparing the next paragraph',async t=>{
 const f=await setup(t),job=await f.service.prepare(alice,'sample',input({scope:'window',from:{passageId:'p1',start:0},throughPassageId:'p1'}));assert.deepEqual(job.clips.map(c=>c.passageId),['p1']);assert.deepEqual(job.continuation,{chapterId:'c1',passageId:'p2',start:0});await f.drain();assert.equal(f.calls.length,1);
 await assert.rejects(f.service.prepare(alice,'sample',input({scope:'window',from:{passageId:'p2',start:0},throughPassageId:'p1',idempotencyKey:'backward-bound'})),e=>e.status===400);
});

test('a changed provider configuration keeps previously completed audio readable',async t=>{
 const f=await setup(t),job=await f.service.prepare(alice,'sample',input());await f.drain();const changed=createBookAudioService({...f.args,provider:{...f.args.provider,model:'new-model',configFingerprint:'new-config'}});assert.deepEqual((await changed.getClip(alice,'sample',job.editionId,job.clips[0].id)).bytes,pcmWav());const newer=await changed.prepare(alice,'sample',input({idempotencyKey:'new-model'}));assert.notEqual(newer.editionId,job.editionId);await Promise.all(f.work.splice(0));
});

test('durable generation capacity is checked before any paid provider request',async t=>{
 const f=await setup(t,{options:{reserveGeneration:async()=>{throw Object.assign(Error('capacity exhausted'),{code:'rate_limited',status:429});}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();const status=await f.service.getJob(alice,'sample',job.id);assert.equal(status.status,'queued');assert.ok(status.retryAt>Date.now());assert.equal(await f.service.hasPending(),false);assert.equal(f.calls.length,0);
});

test('editing one source paragraph reuses unchanged assets in a new source-version manifest',async t=>{
 const f=await setup(t),before=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal(f.calls.length,2);f.catalog.contentVersion='source-v2';f.catalog.sections[0].paragraphs[0].original='A changed opening.';const after=await f.service.prepare(alice,'sample',input({contentVersion:'source-v2',idempotencyKey:'source-edit'}));await f.drain();assert.notEqual(after.editionId,before.editionId);assert.equal(after.clips[1].id,before.clips[1].id);assert.equal(f.calls.length,3);
});

test('adding a later translation reuses an unchanged earlier translated block',async t=>{
 const f=await setup(t),before=await f.service.prepare(alice,'sample',input({variant:'literal',scope:'window',throughPassageId:'p1'}));await f.drain();f.catalog.sections[0].paragraphs[1].translations={literal:{text:'后来补充的译文。',sourceVersion:'source-v1',targetLanguage:'zh'}};const after=await f.service.prepare(alice,'sample',input({variant:'literal',idempotencyKey:'translation-append'}));await f.drain();assert.notEqual(after.editionId,before.editionId);assert.equal(after.clips[0].id,before.clips[0].id);assert.equal(f.calls.length,2);
});

test('unknown asset submissions stay blocked when another paragraph creates a newer manifest',async t=>{
 let calls=0;const f=await setup(t,{provider:{available:true,model:'test',voice:'test',async synthesize(){calls++;throw Error('lost response');}}}),before=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',before.id)).status,'unknown');f.catalog.sections[0].paragraphs[1].original='Unrelated edit';const after=await f.service.prepare(alice,'sample',input({idempotencyKey:'changed-edition'}));await f.drain();assert.notEqual(after.editionId,before.editionId);assert.equal(after.status,'unknown');assert.equal(calls,1);
});

test('a cancelled job cannot dispatch after a slow capacity reservation completes',async t=>{
 let release,entered;const started=new Promise(r=>entered=r),pending=new Promise(r=>release=r),f=await setup(t,{options:{reserveGeneration:async()=>{entered();await pending;}}}),job=await f.service.prepare(alice,'sample',input());await started;await f.service.cancelJob(alice,'sample',job.id);release();await Promise.all(f.work.splice(0));assert.equal(f.calls.length,0);assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'cancelled');
});

test('queued capacity resumes the same authorized chapter at its real retry boundary',async t=>{
 let now=1000,limited=true;const f=await setup(t,{options:{clock:()=>now,reserveGeneration:async()=>{if(limited)throw Object.assign(Error('hour capacity'),{code:'rate_limited',status:429,retryAt:120000});}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',job.id)).retryAt,120000);limited=false;now=120001;assert.equal(await f.service.hasPending(),true);await f.service.tick();assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'ready');assert.equal(f.calls.length,2);
});

test('independent service instances share the local asset lease instead of double submitting',async t=>{
 const f=await setup(t),a=createBookAudioService({...f.args,store:createBookAudioStorage({dataDir:f.dir})}),b=createBookAudioService({...f.args,store:createBookAudioStorage({dataDir:f.dir})});const jobs=await Promise.all([a.prepare(alice,'sample',input()),b.prepare(bob,'sample',input())]);await Promise.all(f.work.splice(0));await a.tick();await b.tick();assert.equal((await a.getJob(alice,'sample',jobs[0].id)).status,'ready');assert.equal((await b.getJob(bob,'sample',jobs[1].id)).status,'ready');assert.equal(f.calls.length,2);
});

test('durable provider pool allows two accounts and one request per account at a time',async t=>{
 let release,entered;const pending=new Promise(r=>release=r),twoStarted=new Promise(r=>entered=r);let current=0,peak=0;
 const provider={available:true,model:'test',voice:'test',async synthesize(){current++;peak=Math.max(peak,current);if(current===2)entered();await pending;current--;return {bytes:pcmWav(),mimeType:'audio/wav'};}},privateBook={...book(),visibility:'private'},f=await setup(t,{provider,books:{alice:privateBook,bob:privateBook,charlie:privateBook}});
 await Promise.all([f.service.prepare(alice,'sample',input()),f.service.prepare(bob,'sample',input()),f.service.prepare({id:'charlie'},'sample',input()),f.service.prepare(alice,'sample',input({chapterId:'c2',idempotencyKey:'same-owner-other-chapter'}))]);await twoStarted;await new Promise(r=>setTimeout(r,100));const observed=peak;release();await f.drain();assert.equal(observed,2);assert.equal(peak,2);
});

test('an explicit temporary provider rejection queues a new metered attempt without poisoning the asset',async t=>{
 let now=1000,calls=0;const f=await setup(t,{options:{clock:()=>now},provider:{available:true,model:'test',voice:'test',async synthesize(){if(++calls===1)throw Object.assign(Error('temporary provider capacity'),{code:'rate_limited',submissionState:'rejected',retryAt:120000});return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'queued');now=120001;await f.service.tick();assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'ready');assert.equal(calls,3);
});

test('large chapter enqueue creates bounded metadata writes and reads assets with bounded concurrency',async t=>{
 const catalog=book();catalog.sections[0].paragraphs=Array.from({length:137},(_,n)=>({id:'long-'+n,original:'A long opening paragraph. '.repeat(40)}));
 const f=await setup(t,{catalog}),base=f.store;let writes=0,reads=0,peak=0;
 const store={...base,async read(key,fallback){if(!key.startsWith('book-audio/assets/'))return base.read(key,fallback);reads++;peak=Math.max(peak,reads);await Promise.resolve();const result=await base.read(key,fallback);reads--;return result;},async mutate(key,fallback,fn){writes++;return base.mutate(key,fallback,fn);}};
 const service=createBookAudioService({...f.args,store,provider:{...f.args.provider,available:true},reserveGeneration:async()=>{throw Object.assign(Error('no runtime budget'),{code:'rate_limited'});}}),job=await service.prepare(alice,'sample',input());assert.equal(job.clips.length,137);assert.ok(writes<10,'enqueue must not perform one write per audio block');assert.ok(peak<=16,'asset reads must not burst across an entire chapter');await Promise.all(f.work.splice(0));
});

test('all five real catalog opening passages retain raw native TXT/JSON text and exact UTF-16 anchors',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-book-audio-real-catalog-'));t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:path.join(dir,'library'),catalogDir:path.resolve('catalog')}),work=[];
 const service=createBookAudioService({store:createIngestionStorage({dataDir:path.join(dir,'audio')}),getBook:library.getBook,getCatalogBook:(_owner,id)=>library.getBook(null,id),provider:{available:true,model:'fixture',voice:'fixture',async synthesize(){throw Error('must not dispatch');}},reserveGeneration:async()=>{throw Object.assign(Error('fixture capacity'),{code:'rate_limited'});},schedule:p=>work.push(p)});
 for(const id of ['gutenberg-alice','gutenberg-meditations','gutenberg-walden','gutenberg-flatland','gutenberg-frankenstein']){
  const actual=await library.getBook(alice,id),chapterId=actual.chapters[0].id,p=actual.sections.find(s=>s.chapterId===chapterId).paragraphs[0],job=await service.prepare(alice,id,{contentVersion:actual.contentVersion,chapterId,variant:'original',scope:'window',from:{passageId:p.id,start:0},throughPassageId:p.id,idempotencyKey:'catalog-'+id});
  assert.ok(!['md','markdown'].includes(actual.source.format));for(const clip of job.clips){assert.equal(clip.text,p.original.slice(clip.start,clip.end));assert.ok(clip.end<=p.original.length);assert.equal(clip.sourceHash,createHash('sha256').update(p.original).digest('hex'));}
 }
 await Promise.all(work);
});

test('saved audio remains preparable and discoverable when generation credentials are unavailable',async t=>{
 const f=await setup(t),before=await f.service.prepare(alice,'sample',input());await f.drain();const offline=createBookAudioService({...f.args,provider:{...f.args.provider,available:false}}),after=await offline.prepare(alice,'sample',input({idempotencyKey:'offline-replay'}));assert.equal(after.status,'ready');assert.equal(after.editionId,before.editionId);assert.equal((await offline.playbackCapabilities(alice,'sample')).available,true);assert.equal((await offline.playbackCapabilities(alice,'sample')).generationAvailable,false);assert.equal(f.calls.length,2);
});

test('editing the final character of a long paragraph preserves its unchanged earlier blocks',async t=>{
 const catalog=book();catalog.source.format='txt';catalog.sections[0].paragraphs[0].original='a'.repeat(4800);const f=await setup(t,{catalog}),before=await f.service.prepare(alice,'sample',input());await f.drain();f.catalog.sections[0].paragraphs[0].original='a'.repeat(4799)+'b';const after=await f.service.prepare(alice,'sample',input({idempotencyKey:'last-character'}));await f.drain();assert.deepEqual(after.clips.slice(0,3).map(c=>c.id),before.clips.slice(0,3).map(c=>c.id));assert.equal(f.calls.length,6);
});

test('a definitive rejected request can be retried only by a new explicit idempotency key',async t=>{
 let calls=0;const ids=[],f=await setup(t,{provider:{available:true,model:'test',voice:'test',async synthesize(value){ids.push(value.requestId);if(++calls===1)throw Object.assign(Error('credentials rejected'),{code:'invalid_credentials',submissionState:'rejected'});return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),before=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',before.id)).status,'failed');assert.equal(calls,1);const after=await f.service.prepare(alice,'sample',input({idempotencyKey:'credentials-fixed'}));await f.drain();assert.equal((await f.service.getJob(alice,'sample',after.id)).status,'ready');assert.equal((await f.service.getJob(alice,'sample',before.id)).status,'failed');assert.notEqual(ids[0],ids[1]);assert.equal(calls,3);
});

test('terminal jobs leave the global wake index while future quota waits expose their wake time',async t=>{
 const f=await setup(t);await f.service.prepare(alice,'sample',input());await f.drain();assert.deepEqual((await f.store.read('book-audio/queue/v1',{})).jobs,[]);const queued=createBookAudioService({...f.args,reserveGeneration:async()=>{throw Object.assign(Error('quota'),{code:'rate_limited',retryAt:Date.now()+3600000});}});await queued.prepare(alice,'sample',input({chapterId:'c2',idempotencyKey:'future'}));await Promise.all(f.work.splice(0));assert.ok(await queued.nextWakeAt()>Date.now());
});

test('durable execution and sponsorship use the persisted job owner instead of an unrelated HTTP context',async t=>{
 const seen=[];const f=await setup(t,{provider:{available:true,model:'test',voice:'test',async synthesize(){const authority=executionAuthority(),meter=providerMeterContext();seen.push([authority.ownerId,meter.ownerId,meter.feature,meter.funding]);assert.equal(await authority.authorize({type:'book-speech',bookId:'sample',contentVersion:'source-v1'}),true);return {bytes:pcmWav(),mimeType:'audio/wav'};}}});
 const job=await withExecutionAuthority({ownerId:'unrelated-http-owner',authorize:async()=>false},()=>withProviderMeter({ownerId:'unrelated-http-owner',feature:'conversation',funding:'personal',record:async()=>{throw Error('wrong meter');}},()=>f.service.prepare(alice,'sample',input())));await f.drain();assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'ready');assert.deepEqual(seen,[['alice','alice','book-audio','sponsored'],['alice','alice','book-audio','sponsored']]);
});

test('a shared in-flight result keeps delivery authority after one subscriber cancels',async t=>{
 let release,started;const pending=new Promise(r=>release=r),entered=new Promise(r=>started=r);let calls=0;
 const f=await setup(t,{provider:{available:true,model:'test',voice:'test',async synthesize(){const authority=executionAuthority();if(++calls===1){started();await pending;assert.equal(await authority.authorize({type:'book-speech',bookId:'sample',contentVersion:'source-v1'}),true);}return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),a=await f.service.prepare(alice,'sample',input());await entered;const b=await f.service.prepare(bob,'sample',input());await f.service.cancelJob(alice,'sample',a.id);release();await f.drain();assert.equal((await f.service.getJob(bob,'sample',b.id)).status,'ready');assert.equal(calls,2);
});

test('history reconciliation recovers an unknown paid block and resumes only its existing authorized job',async t=>{
 let generated=0,reconciled=0,reservations=0;const provider={available:true,model:'test',voice:'test',configFingerprint:'test',async synthesize(){if(++generated===1)throw Object.assign(Error('body lost'),{providerRequestId:'server-receipt'});return {bytes:pcmWav(),mimeType:'audio/wav'};},async reconcile(value){reconciled++;assert.equal(value.text,'Heading\nA bold link.\n');assert.equal(value.providerRequestId,'server-receipt');assert.ok(Number.isFinite(Date.parse(value.submittedAt)));return {bytes:pcmWav(),mimeType:'audio/wav',generationId:'server-receipt',historyItemId:'history-one'};}},f=await setup(t,{provider,options:{reserveGeneration:async()=>{reservations++;}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',job.id,{reconcile:false})).status,'unknown');await f.service.reconcileJob(alice,'sample',job.id);await f.drain();const restored=await f.service.getJob(alice,'sample',job.id);assert.equal(restored.status,'ready');assert.equal(reconciled,1);assert.equal(generated,2);assert.equal(reservations,2);assert.deepEqual((await f.service.getClip(alice,'sample',job.editionId,job.clips[0].id)).bytes,pcmWav());
});

test('absent or invalid history leaves an unknown block fenced, and wrong owners never query history',async t=>{
 for(const result of [null,{bytes:Buffer.from('invalid'),mimeType:'audio/wav'}]){
  let generated=0,reconciled=0;const f=await setup(t,{provider:{available:true,model:'test',voice:'test',async synthesize(){generated++;throw Error('lost');},async reconcile(){reconciled++;return result;}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.reconcileJob(alice,'sample',job.id)).status,'unknown');await assert.rejects(f.service.reconcileJob(bob,'sample',job.id),e=>e.status===404);assert.equal(reconciled,1);assert.equal(generated,1);
 }
});

test('private unknown requests without a captured receipt cannot reuse another account same-text history',async t=>{
 let lookups=0;const f=await setup(t,{catalog:{...book(),visibility:'private'},provider:{available:true,model:'test',voice:'test',async synthesize(){throw Error('request receipt lost');},async reconcile(){lookups++;return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.reconcileJob(alice,'sample',job.id)).status,'unknown');assert.equal(lookups,0);
});

test('existing GET retry performs one read-only unknown reconciliation with a durable sixty-second throttle',async t=>{
 let now=1800000000000,lookups=0,generated=0;const f=await setup(t,{options:{clock:()=>now},provider:{available:true,model:'test',voice:'test',async synthesize(){generated++;throw Error('unknown response');},async reconcile(){lookups++;return null;}}}),job=await f.service.prepare(alice,'sample',input());await f.drain();assert.equal((await f.service.getJob(alice,'sample',job.id)).status,'unknown');assert.equal(lookups,1);await f.service.getJob(alice,'sample',job.id);const restarted=createBookAudioService(f.args);await restarted.getJob(alice,'sample',job.id);assert.equal(lookups,1);now+=60001;await restarted.getJob(alice,'sample',job.id);assert.equal(lookups,2);assert.equal(generated,1);
});
test('privacy preflight rejects before paid reservations and late rejection remains safely retryable',async t=>{let allowed=false,reservations=0,providerCalls=0,late=true;const reject=()=>Object.assign(Error('consent required'),{status:428,code:'ai_consent_required',privacyRejected:true,submissionState:'rejected'});const f=await setup(t,{options:{authorizeGeneration:async()=>{if(!allowed)throw reject();},reserveGeneration:async()=>{reservations++;}},provider:{available:true,provider:'fixture',model:'fixture-model',voice:'fixture-voice',configFingerprint:'fixture-v1',async synthesize(){providerCalls++;if(late)throw reject();return {bytes:pcmWav(),mimeType:'audio/wav'};}}});await assert.rejects(f.service.prepare(alice,'sample',input()),e=>e.code==='ai_consent_required');assert.equal(reservations,0);assert.equal(providerCalls,0);allowed=true;const first=await f.service.prepare(alice,'sample',input());await f.drain();const denied=await f.service.getJob(alice,'sample',first.id);assert.equal(denied.status,'failed');assert.equal(denied.clips[0].status,'failed');const asset=await f.store.read('book-audio/assets/v1/'+denied.clips[0].id,null);assert.equal(asset.retryable,true);assert.equal(asset.submittedAt,undefined);late=false;const second=await f.service.prepare(alice,'sample',input({idempotencyKey:'after-grant'}));await f.drain();assert.equal((await f.service.getJob(alice,'sample',second.id)).status,'ready');});

test('WaveNet routes original and translated audio by language and preserves prior edition downloads',async t=>{
 const catalog=book();catalog.sourceLanguage='vi';
 catalog.sections[0].paragraphs[0].original='Trăm năm trong cõi người ta,\nChữ tài chữ mệnh khéo là ghét nhau.';
 const f=await setup(t,{catalog});
 const old=await f.service.prepare(alice,'sample',input());await f.drain();
 const calls=[];
 const provider=createBookAudioProvider({
  env:{READER_BOOK_AUDIO_PROVIDER:'google-wavenet',READER_GOOGLE_TTS_PROJECT:'sample-project'},
  getGoogleAccessToken:async()=> 'fixture-token',
  fetcher:async(_url,options)=>{
   calls.push(JSON.parse(options.body));
   const frame=Buffer.alloc(417);frame.set([0xff,0xfb,0x90,0x00]);
   return Response.json({audioContent:frame.toString('base64')});
  }
 });
 const service=createBookAudioService({...f.args,provider});
 const original=await service.prepare(alice,'sample',input({idempotencyKey:'new-original'}));
 const translated=await service.prepare(alice,'sample',input({idempotencyKey:'new-ja',variant:'literal',targetLanguage:'ja',scope:'window'}));
 await Promise.all(f.work.splice(0));await service.tick();await Promise.all(f.work.splice(0));
 assert.notEqual(original.editionId,old.editionId);
 assert.equal((await service.getJob(alice,'sample',original.id)).status,'ready');
 assert.equal((await service.getJob(alice,'sample',translated.id)).status,'ready');
 assert.equal(original.voice,'vi-VN-Wavenet-A');assert.equal(translated.voice,'ja-JP-Wavenet-A');
 assert.ok(calls.some(call=>call.voice.languageCode==='vi-VN'));
 assert.ok(calls.some(call=>call.voice.languageCode==='ja-JP'));
 assert.deepEqual((await service.getClip(alice,'sample',old.editionId,old.clips[0].id)).bytes,pcmWav());
 const repeat=await service.prepare(bob,'sample',input({idempotencyKey:'new-bob'}));
 assert.equal(repeat.status,'ready');assert.equal(repeat.editionId,original.editionId);
 assert.equal(calls.length,3);
});

test('WaveNet recognizes marked Vietnamese in older private imports labeled English',async t=>{
 const local={...book(),visibility:'private',sourceLanguage:'en'};
 local.sections[0].paragraphs[0].original='Trăm năm trong cõi người ta, Chữ tài chữ mệnh khéo là ghét nhau.';
 const f=await setup(t,{books:{alice:local}});
 const old=await f.service.prepare(alice,'sample',input());await f.drain();
 const provider=createBookAudioProvider({env:{READER_BOOK_AUDIO_PROVIDER:'google-wavenet',READER_GOOGLE_TTS_PROJECT:'sample-project'},getGoogleAccessToken:async()=> 'token',
  fetcher:async(_url,options)=>{
   assert.equal(JSON.parse(options.body).voice.languageCode,'vi-VN');
   const frame=Buffer.alloc(417);frame.set([0xff,0xfb,0x90,0x00]);
   return Response.json({audioContent:frame.toString('base64')});
  }});
 const service=createBookAudioService({...f.args,provider});
 const job=await service.prepare(alice,'sample',input({idempotencyKey:'new-vi'}));await Promise.all(f.work.splice(0));
 assert.equal(job.voice,'vi-VN-Wavenet-A');
 assert.equal((await service.getJob(alice,'sample',job.id)).status,'ready');
 assert.equal((await service.getManifest(alice,'sample',old.editionId)).language,'en');
 await assert.rejects(service.getManifest(bob,'sample',old.editionId),{status:404});
});

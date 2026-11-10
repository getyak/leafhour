import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {createBookAudioService} from '../server/book-audio-service.mjs';
import {createBookAudioStorage} from '../server/book-audio-storage.mjs';
import {pcmWav} from './audio-fixture.mjs';
import {createAudioRoutes} from '../server/audio-routes.mjs';
import {recordProviderDispatch} from '../server/provider-metering.mjs';

const alice={id:'portable-alice'},bob={id:'portable-bob'},sha=bytes=>createHash('sha256').update(bytes).digest('hex');
const source=()=>({bookId:'portable',contentVersion:'v1',visibility:'private',sourceLanguage:'en',targetLanguage:'zh',source:{sha256:'public-fixture',format:'txt'},chapters:[{id:'one'},{id:'two'}],sections:[{chapterId:'one',paragraphs:[{id:'p1',original:'An exact original.',translations:{literal:{text:'准确的直译。',sourceVersion:'v1'},interpretive:{text:'自然的意译。',sourceVersion:'v1'}}},{id:'p2',original:'Another paragraph.',translations:{literal:{text:'另一段。',sourceVersion:'v1'}}}]},{chapterId:'two',paragraphs:[{id:'p3',original:'Next chapter.'}]}]});
const request=(extra={})=>({contentVersion:'v1',chapterId:'one',variant:'original',scope:'chapter',idempotencyKey:'portable-one',...extra});
async function fixture(t,{book=source(),catalog=null,available=true,provider:override,store:wrap}={}){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-audio-portability-'));t.after(()=>rm(dir,{recursive:true,force:true}));const raw=createBookAudioStorage({dataDir:dir}),work=[],calls=[];
 const provider={available,provider:'fixture',model:'fixture-model',voice:'fixture-voice',outputFormat:'wav',configFingerprint:'a'.repeat(64),async synthesize(value){calls.push(value);return {bytes:pcmWav(),mimeType:'audio/wav'};},...override};
 const store=wrap?wrap(raw):raw,args={store,getBook:async(owner,id)=>{if(!owner?.id||id!==book.bookId)throw Object.assign(Error('hidden'),{status:404});return structuredClone(book);},getCatalogBook:async()=>structuredClone(catalog),provider,schedule:p=>work.push(p)},service=createBookAudioService(args);
 const drain=async()=>{for(let i=0;i<30;i++){await Promise.all(work.splice(0));if(!(await service.tick()).pending)break;}};
 return {dir,raw,store,args,service,book,calls,work,drain};
}

test('original and translated saved editions restore under a new account without TTS or queued jobs',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.service.prepare(alice,'portable',request({variant:'literal',targetLanguage:'zh',idempotencyKey:'literal'}));await from.drain();const backup=await from.service.exportBook(alice,'portable',{includeAudio:true});assert.equal(backup.editions.length,2);assert.equal(backup.audio.length,1);
 const to=await fixture(t,{available:false}),result=await to.service.restoreBook(bob,'portable',backup);assert.equal(result.editions,2);assert.equal(result.clips,4);assert.equal(to.calls.length,0);assert.equal(await to.service.hasPending(),false);assert.deepEqual((await to.raw.read('book-audio/queue/v1',{jobs:[]})).jobs,[]);
 for(const id of result.editionIds){const manifest=await to.service.getManifest(bob,'portable',id);assert.equal(manifest.sharing,'private');assert.equal(manifest.status,'ready');for(const c of manifest.clips)assert.deepEqual((await to.service.getClip(bob,'portable',id,c.id)).bytes,pcmWav());}
 await assert.rejects(to.service.getManifest(alice,'portable',result.editionIds[0]),e=>e.status===404);assert.notEqual(result.editionIds[0],backup.editions[0].id);
 const roundtrip=await to.service.exportBook(bob,'portable',{includeAudio:true});assert.equal(roundtrip.editions.length,2);assert.equal(roundtrip.audio[0].sha256,sha(pcmWav()));
});

test('all audio source, layer, range, config and file checks finish before the first restore write',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable',{includeAudio:true});let writes=0;const to=await fixture(t,{available:false,store:raw=>({...raw,mutate:async(...args)=>{writes++;return raw.mutate(...args);},putBlob:async(...args)=>{writes++;return raw.putBlob(...args);}})});
 const mutations=[b=>b.editions[0].clips[0].text='forged text',b=>b.editions[0].clips[0].start++,b=>b.editions[0].identity.variant='literal',b=>b.editions[0].identity.model='forged-model',b=>b.audio[0].sha256='0'.repeat(64),b=>b.audio[0].mimeType='audio/mpeg',b=>b.audio[0].durationSeconds=99,b=>b.audio[0].base64+='junk'];
 for(const change of mutations){const bad=structuredClone(backup);change(bad);writes=0;await assert.rejects(to.service.restoreBook(bob,'portable',bad));assert.equal(writes,0);}
});

test('metadata-only export does not pretend that missing bytes are ready or schedule generation on restore',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable',{includeAudio:false});assert.deepEqual(backup.audio,[]);const to=await fixture(t,{available:false}),restored=await to.service.restoreBook(bob,'portable',backup);assert.equal((await to.service.getManifest(bob,'portable',restored.editionIds[0])).clips[0].status,'pending');assert.equal(to.calls.length,0);assert.equal(await to.service.hasPending(),false);
});

test('export lists stale editions as skipped and never queues missing narration',async t=>{
 const f=await fixture(t);await f.service.prepare(alice,'portable',request());await f.drain();f.book.sections[0].paragraphs[0].original='Changed source.';const exported=await f.service.exportBook(alice,'portable');assert.equal(exported.editions.length,0);assert.equal(exported.skipped.length,1);assert.equal(exported.skipped[0].reason,'stale_source');assert.equal(f.calls.length,2);
});

test('sharing requires explicit current trusted catalog audio permission, and restore cannot forge it',async t=>{
 const catalog={...source(),visibility:'public'},f=await fixture(t,{book:catalog,catalog}),a=await f.service.prepare(alice,'portable',request()),b=await f.service.prepare(bob,'portable',request());await f.drain();assert.notEqual(a.editionId,b.editionId);
 catalog.audioSharing={permitted:true};const approved=await fixture(t,{book:catalog,catalog}),shared=await approved.service.prepare(alice,'portable',request());await approved.drain();const backup=await approved.service.exportBook(alice,'portable');assert.equal((await approved.service.getManifest(alice,'portable',shared.editionId)).sharing,'catalog');
 const revoked=await fixture(t,{book:{...catalog,audioSharing:{permitted:false}},catalog:{...catalog,audioSharing:{permitted:false}},available:false}),result=await revoked.service.restoreBook(bob,'portable',backup);assert.equal((await revoked.service.getManifest(bob,'portable',result.editionIds[0])).sharing,'private');
});

test('private purge physically removes audio files and documents while preserving shared catalog assets',async t=>{
 const f=await fixture(t),job=await f.service.prepare(alice,'portable',request());await f.drain();const result=await f.service.purgeBook(alice,'portable');assert.equal(result.status,'purged');assert.equal(result.clips,2);for(const clip of job.clips){await assert.rejects(f.raw.blob('book-audio/blobs/v1/'+clip.id),e=>e.code==='ENOENT');assert.equal(await f.raw.read('book-audio/assets/v1/'+clip.id,null),null);}assert.equal(await f.raw.read('book-audio/editions/v1/'+job.editionId,null),null);await assert.rejects(f.service.getManifest(alice,'portable',job.editionId),e=>e.status===404);
 const catalog={...source(),visibility:'public',audioSharing:{permitted:true}},shared=await fixture(t,{book:catalog,catalog}),s=await shared.service.prepare(alice,'portable',request());await shared.drain();assert.equal((await shared.service.purgeBook(alice,'portable')).clips,0);assert.deepEqual((await shared.service.getClip(bob,'portable',s.editionId,s.clips[0].id)).bytes,pcmWav());
});

test('a durable purge tombstone prevents an in-flight result from restoring deleted private audio',async t=>{
 let release,entered;const pending=new Promise(r=>release=r),started=new Promise(r=>entered=r),f=await fixture(t,{provider:{async synthesize(){entered();return pending;}}}),job=await f.service.prepare(alice,'portable',request());await started;const result=await f.service.purgeBook(alice,'portable');assert.equal(result.status,'purged');release({bytes:pcmWav(),mimeType:'audio/wav'});await Promise.all(f.work.splice(0));for(const clip of job.clips)await assert.rejects(f.raw.blob('book-audio/blobs/v1/'+clip.id),e=>e.code==='ENOENT');assert.equal(await f.raw.read('book-audio/editions/v1/'+job.editionId,null),null);assert.equal(await f.service.hasPending(),false);
});

test('purge reports pending while an already issued private blob write is settling, then verifies physical removal',async t=>{
 let release,entered;const pending=new Promise(r=>release=r),started=new Promise(r=>entered=r),f=await fixture(t,{store:raw=>({...raw,async putBlob(...args){entered();await pending;return raw.putBlob(...args);}})}),job=await f.service.prepare(alice,'portable',request());await started;assert.equal((await f.service.purgeBook(alice,'portable')).status,'purging');release();await Promise.all(f.work.splice(0));assert.equal((await f.service.purgeBook(alice,'portable')).status,'purged');for(const c of job.clips){await assert.rejects(f.raw.blob('book-audio/blobs/v1/'+c.id),e=>e.code==='ENOENT');assert.equal(await f.raw.read('book-audio/assets/v1/'+c.id,null),null);}
});

test('existing audio backup routes preserve legacy fields and preflight editions before legacy writes',async t=>{
 const f=await fixture(t);await f.service.prepare(alice,'portable',request());await f.drain();let writes=0;
 const legacy={store:{async mutate(_owner,_book,operation){writes++;return operation({sessions:[],dialogues:[],guideJobs:[]});}},async readData(){return {sessions:[],dialogues:[],guideJobs:[]};},async getPreferences(){return {};},capabilities(){return {voices:[]};},async savePreferences(){writes++;}};
 const routes=createAudioRoutes({audio:legacy,bookAudio:f.service,library:{getBook:f.args.getBook}}),invoke=async(action,method,body)=>{let response;await routes.handle({req:{method,url:'/audio/'+action},res:{setHeader(){}},user:alice,bookId:'portable',action,body,send:(status,data)=>response={status,data}});return response;};
 const exported=await invoke('export','GET');assert.equal(exported.data.kind,'marginalia-audio-backup');assert.deepEqual(exported.data.sessions,[]);assert.equal(exported.data.bookEditions.editions.length,1);
 const bad=structuredClone(exported.data);bad.bookEditions.editions[0].clips[0].text='forged';await assert.rejects(invoke('import','POST',bad));assert.equal(writes,0);assert.equal((await invoke('validate','POST',exported.data)).data.bookEditions.editions,1);assert.equal((await invoke('import','POST',exported.data)).data.bookEditions.editions,1);assert.ok(writes>0);
 assert.equal((await invoke('editions/purge','POST',{})).data.status,'purged');
});

test('interactive windows are processed ahead of unsent chapter preparation without changing scope',async t=>{
 let now=1000,limited=true;const f=await fixture(t),service=createBookAudioService({...f.args,clock:()=>now,reserveGeneration:async()=>{if(limited)throw Object.assign(Error('capacity'),{code:'rate_limited',retryAt:61000});}});
 const bulk=await service.prepare(alice,'portable',request()),window=await service.prepare(alice,'portable',request({chapterId:'two',scope:'window',idempotencyKey:'interactive'}));await Promise.all(f.work.splice(0));now=62000;limited=false;await service.tick();await Promise.all(f.work.splice(0));assert.equal(f.calls[0].text,'Next chapter.');assert.equal((await service.getJob(alice,'portable',bulk.id)).clips.length,2);assert.equal((await service.getJob(alice,'portable',window.id)).clips.length,1);
});

test('unknown paid requests stay unknown after migration and cannot be regenerated with a new key',async t=>{
 const from=await fixture(t,{provider:{async synthesize(){throw Error('paid response lost');}}});await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable');assert.equal(backup.editions[0].clips[0].status,'unknown');const to=await fixture(t),result=await to.service.restoreBook(bob,'portable',backup);assert.equal((await to.service.getManifest(bob,'portable',result.editionIds[0])).status,'unknown');const resumed=await to.service.prepare(bob,'portable',request({idempotencyKey:'migration-retry'}));await to.drain();assert.equal(resumed.status,'unknown');assert.equal(to.calls.length,0);
});

test('restoring a private catalog-original backup never promotes it into a public shared edition',async t=>{
 const sourceBook={...source(),visibility:'public'},from=await fixture(t,{book:sourceBook,catalog:sourceBook});await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable');assert.equal(backup.editions[0].sharing,'private');const approved={...sourceBook,audioSharing:{permitted:true}},to=await fixture(t,{book:approved,catalog:approved,available:false}),restored=await to.service.restoreBook(bob,'portable',backup);assert.equal((await to.service.getManifest(bob,'portable',restored.editionIds[0])).sharing,'private');
});

test('a forged catalog backup changes only its restoring account and cannot replace or fence shared audio',async t=>{
 const catalog={...source(),visibility:'public',audioSharing:{permitted:true}},from=await fixture(t,{book:catalog,catalog});await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable'),forged=structuredClone(backup),bytes=pcmWav(4800),checksum=sha(bytes);
 forged.audio=[{sha256:checksum,mimeType:'audio/wav',bytes:bytes.length,durationSeconds:0.2,base64:bytes.toString('base64')}];for(const e of forged.editions)for(const c of e.clips)Object.assign(c,{sha256:checksum,bytes:bytes.length,durationSeconds:0.2});
 const to=await fixture(t,{book:catalog,catalog,available:false}),restored=await to.service.restoreBook(alice,'portable',forged);assert.notEqual(restored.editionIds[0],backup.editions[0].id);const own=await to.service.prepare(alice,'portable',request({idempotencyKey:'restored-personal'}));assert.equal(own.editionId,restored.editionIds[0]);assert.equal(own.status,'ready');assert.equal(to.calls.length,0);
 for(const c of backup.editions[0].clips)assert.equal(await to.raw.read('book-audio/assets/v1/'+c.id,null),null);await assert.rejects(to.service.getManifest(bob,'portable',restored.editionIds[0]),e=>e.status===404);
 const unknown=structuredClone(backup);unknown.audio=[];unknown.includeAudio=false;for(const e of unknown.editions)for(const c of e.clips)Object.assign(c,{status:'unknown',providerRequestId:'forged-receipt',submittedAt:new Date().toISOString(),requestId:'forged-domain'});await to.service.restoreBook(alice,'portable',unknown);
 to.args.provider.available=true;const trusted=await to.service.prepare(bob,'portable',request({idempotencyKey:'trusted-generation'}));await to.drain();assert.equal((await to.service.getJob(bob,'portable',trusted.id)).status,'ready');assert.deepEqual((await to.service.getClip(bob,'portable',trusted.editionId,trusted.clips[0].id)).bytes,pcmWav());
});

test('imported unknown receipts never authorize a provider history probe',async t=>{
 const from=await fixture(t,{provider:{async synthesize(){throw Object.assign(Error('lost'),{providerRequestId:'somebody-elses-receipt'});}}});await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable');let probes=0;const to=await fixture(t,{provider:{async reconcile(){probes++;return {bytes:pcmWav(),mimeType:'audio/wav'};}}});await to.service.restoreBook(bob,'portable',backup);const job=await to.service.prepare(bob,'portable',request({idempotencyKey:'imported-unknown'}));assert.equal((await to.service.getJob(bob,'portable',job.id)).status,'unknown');await to.service.reconcileJob(bob,'portable',job.id);assert.equal(probes,0);
});

test('private purge includes an orphan manifest left by failed admission before a job exists',async t=>{
 const keys=[];const f=await fixture(t,{available:false,store:raw=>({...raw,async mutate(key,...args){const result=await raw.mutate(key,...args);if(key.startsWith('book-audio/editions/'))keys.push(key);return result;}})});await assert.rejects(f.service.prepare(alice,'portable',request()),e=>e.code==='provider_not_configured');assert.ok(keys.length);assert.equal((await f.service.purgeBook(alice,'portable')).status,'purged');for(const key of keys)assert.equal(await f.raw.read(key,null),null);
});

test('private purge includes partial restore files even if final account registration fails',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable'),blobs=[],documents=[];let fail=true;
 const to=await fixture(t,{available:false,store:raw=>({...raw,async mutate(key,...args){if(fail&&key.startsWith('book-audio/accounts/')){fail=false;throw Error('registration failed');}const result=await raw.mutate(key,...args);if(key.startsWith('book-audio/editions/')||key.startsWith('book-audio/assets/'))documents.push(key);return result;},async putBlob(key,bytes){blobs.push(key);return raw.putBlob(key,bytes);}})});await assert.rejects(to.service.restoreBook(bob,'portable',backup));assert.ok(blobs.length);assert.equal((await to.service.purgeBook(bob,'portable')).status,'purged');for(const key of documents)assert.equal(await to.raw.read(key,null),null);for(const key of blobs)await assert.rejects(to.raw.blob(key),e=>e.code==='ENOENT');
});

test('concurrent restores bind ready metadata to immutable bytes and purge also deletes a losing candidate',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const a=await from.service.exportBook(alice,'portable'),b=structuredClone(a),other=pcmWav(4800),checksum=sha(other);b.audio=[{sha256:checksum,mimeType:'audio/wav',bytes:other.length,durationSeconds:0.2,base64:other.toString('base64')}];for(const e of b.editions)for(const c of e.clips)Object.assign(c,{sha256:checksum,bytes:other.length,durationSeconds:0.2});
 let first,second,enteredFirst,enteredSecond,count=0;const gateFirst=new Promise(r=>first=r),gateSecond=new Promise(r=>second=r),startedFirst=new Promise(r=>enteredFirst=r),startedSecond=new Promise(r=>enteredSecond=r),blobs=[];
 const to=await fixture(t,{available:false,store:raw=>({...raw,async putBlob(key,bytes){blobs.push(key);if(++count===1){enteredFirst();await gateFirst;}else if(count===2){enteredSecond();await gateSecond;}return raw.putBlob(key,bytes);}})}),one=to.service.restoreBook(bob,'portable',a);await startedFirst;const two=to.service.restoreBook(bob,'portable',b);await startedSecond;first();const saved=await one;second();await two;const manifest=await to.service.getManifest(bob,'portable',saved.editionIds[0]);assert.deepEqual((await to.service.getClip(bob,'portable',manifest.id,manifest.clips[0].id)).bytes,pcmWav());assert.equal((await to.service.purgeBook(bob,'portable')).status,'purged');for(const key of blobs)await assert.rejects(to.raw.blob(key),e=>e.code==='ENOENT');
});

test('local private history needs a genuine owner-bound dispatch receipt as well as its captured header',async t=>{
 let probes=0;const f=await fixture(t,{provider:{async synthesize(){throw Object.assign(Error('lost'),{providerRequestId:'captured-header'});},async reconcile(){probes++;return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),job=await f.service.prepare(alice,'portable',request({scope:'window',throughPassageId:'p1'}));await f.drain();const asset=await f.raw.read('book-audio/assets/v1/'+job.clips[0].id,null),key='book-audio/dispatches/v1/'+job.clips[0].id+'/'+sha(asset.requestId),receipt=await f.raw.read(key,null);assert.equal(receipt.assetId,job.clips[0].id);await f.raw.mutate(key,{},row=>{row.ownerHash='0'.repeat(64);});assert.equal((await f.service.reconcileJob(alice,'portable',job.id)).status,'unknown');assert.equal(probes,0);await f.raw.mutate(key,{},row=>Object.assign(row,receipt));assert.equal((await f.service.reconcileJob(alice,'portable',job.id)).status,'ready');assert.equal(probes,1);
});

test('a provider result cannot overwrite bytes committed by a concurrent private restore',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable'),other=pcmWav(4800),checksum=sha(other);backup.audio=[{sha256:checksum,mimeType:'audio/wav',bytes:other.length,durationSeconds:0.2,base64:other.toString('base64')}];for(const e of backup.editions)for(const c of e.clips)Object.assign(c,{sha256:checksum,bytes:other.length,durationSeconds:0.2});
 let release,entered;const waiting=new Promise(r=>release=r),started=new Promise(r=>entered=r),blobs=[],to=await fixture(t,{provider:{async synthesize(){entered();await waiting;return {bytes:pcmWav(),mimeType:'audio/wav'};}},store:raw=>({...raw,async putBlob(key,bytes){blobs.push(key);return raw.putBlob(key,bytes);}})}),job=await to.service.prepare(alice,'portable',request());await started;await to.service.restoreBook(alice,'portable',backup);release();await to.drain();assert.deepEqual((await to.service.getClip(alice,'portable',job.editionId,job.clips[0].id)).bytes,other);assert.equal((await to.service.purgeBook(alice,'portable')).status,'purged');for(const key of blobs)await assert.rejects(to.raw.blob(key),e=>e.code==='ENOENT');
});

test('purge fences publication before collecting account inventory',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable');let pause=false,entered,release;const started=new Promise(r=>entered=r),waiting=new Promise(r=>release=r),to=await fixture(t,{available:false,store:raw=>({...raw,async read(key,fallback){const result=await raw.read(key,fallback);if(pause&&key.startsWith('book-audio/accounts/')){pause=false;entered();await waiting;}return result;}})});pause=true;const purging=to.service.purgeBook(bob,'portable');await started;const result=await to.service.restoreBook(bob,'portable',backup).catch(error=>error);release();assert.equal(result.code,'audio_purged');assert.equal((await purging).status,'purged');assert.equal((await to.service.exportBook(bob,'portable')).editions.length,0);
});

test('purge cancels an import handoff that has not admitted its deterministic audio job yet',async t=>{
 const f=await fixture(t),key='import-'+sha(JSON.stringify([alice.id,'portable','v1']));await f.service.purgeBook(alice,'portable');assert.deepEqual(await f.service.prepare(alice,'portable',request({idempotencyKey:key})),{status:'cancelled',idempotencyKey:key});assert.equal(f.calls.length,0);
});

test('saved translated audio enables playback with generation disabled',async t=>{
 const f=await fixture(t);await f.service.prepare(alice,'portable',request({variant:'literal',targetLanguage:'zh'}));await f.drain();f.args.provider.available=false;const capability=await f.service.playbackCapabilities(alice,'portable');assert.equal(capability.available,true);assert.equal(capability.generationAvailable,false);
});

test('a provider-disabled window exposes its saved prefix and the first missing chapter anchor',async t=>{
 const f=await fixture(t);await f.service.prepare(alice,'portable',request());await f.drain();f.args.provider.available=false;const window=await f.service.prepare(alice,'portable',request({scope:'window',from:{passageId:'p2',start:0},idempotencyKey:'saved-tail'}));assert.equal(window.status,'ready');assert.deepEqual(window.clips.map(c=>c.passageId),['p2']);assert.deepEqual(window.continuation,{chapterId:'two',passageId:'p3',start:0});assert.equal(f.calls.length,2);await assert.rejects(f.service.prepare(alice,'portable',request({chapterId:'two',scope:'window',from:{passageId:'p3',start:0},idempotencyKey:'missing-first'})),e=>e.code==='provider_not_configured');
});

test('a maximum-size valid audio backup validates without a recursive base64 regular expression',async t=>{
 const from=await fixture(t);await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable'),bytes=pcmWav(1999978),checksum=sha(bytes),duration=(bytes.length-44)/48000;assert.equal(bytes.length,4000000);backup.audio=[{sha256:checksum,mimeType:'audio/wav',bytes:bytes.length,durationSeconds:duration,base64:bytes.toString('base64')}];for(const e of backup.editions)for(const c of e.clips)Object.assign(c,{sha256:checksum,bytes:bytes.length,durationSeconds:duration});const to=await fixture(t,{available:false});assert.equal((await to.service.validateBookBackup(bob,'portable',backup)).clips,2);
});

test('existing public v3 assets keep their IDs and remain readable from their legacy blob path',async t=>{
 const catalog={...source(),visibility:'public',audioSharing:{permitted:true}},f=await fixture(t,{book:catalog,catalog}),job=await f.service.prepare(alice,'portable',request());await f.drain();const asset=await f.raw.read('book-audio/assets/v1/'+job.clips[0].id,null);assert.ok(asset.blobSha256);await f.raw.putBlob('book-audio/blobs/v1/'+job.clips[0].id,pcmWav());await f.raw.deleteBlob('book-audio/blobs/v1/'+job.clips[0].id+'/'+asset.blobSha256);await f.raw.mutate('book-audio/assets/v1/'+job.clips[0].id,{},row=>{delete row.blobSha256;});assert.deepEqual((await f.service.getClip(bob,'portable',job.editionId,job.clips[0].id)).bytes,pcmWav());
});

test('a legacy catalog unknown request can use its authenticated local provider meter receipt',async t=>{
 let probes=0;const catalog={...source(),visibility:'public',audioSharing:{permitted:true}},f=await fixture(t,{book:catalog,catalog,provider:{async synthesize(value){await recordProviderDispatch({id:value.requestId,provider:'fixture',model:'fixture-model',startedAt:new Date().toISOString()});throw Error('legacy lost response');},async reconcile(){probes++;return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),job=await f.service.prepare(alice,'portable',request({scope:'window',throughPassageId:'p1'}));await f.drain();const asset=await f.raw.read('book-audio/assets/v1/'+job.clips[0].id,null);await f.raw.deleteDocument('book-audio/dispatches/v1/'+job.clips[0].id+'/'+sha(asset.requestId));assert.equal((await f.service.reconcileJob(alice,'portable',job.id)).status,'ready');assert.equal(probes,1);
});

test('an imported unknown marker cannot replace an active local generation lease or discard its paid result',async t=>{
 const from=await fixture(t,{provider:{async synthesize(){throw Object.assign(Error('remote outcome unknown'),{providerRequestId:'remote-receipt'});}}});await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable');let release,entered;const waiting=new Promise(r=>release=r),started=new Promise(r=>entered=r),to=await fixture(t,{provider:{async synthesize(){entered();await waiting;return {bytes:pcmWav(),mimeType:'audio/wav'};}}}),job=await to.service.prepare(alice,'portable',request());await started;
 const key='book-audio/assets/v1/'+job.clips[0].id,before=await to.raw.read(key,null);assert.equal(before.status,'generating');await to.service.restoreBook(alice,'portable',backup);const during=await to.raw.read(key,null);assert.equal(during.status,'generating');assert.deepEqual(during.lease,before.lease);assert.equal(during.requestId,before.requestId);assert.equal(during.submittedAt,before.submittedAt);release();await to.drain();assert.equal((await to.service.getJob(alice,'portable',job.id)).status,'ready');assert.deepEqual((await to.service.getClip(alice,'portable',job.editionId,job.clips[0].id)).bytes,pcmWav());
});

test('imported metadata cannot disable an existing local unknown request receipt',async t=>{
 const from=await fixture(t,{provider:{async synthesize(){throw Error('imported unknown');}}});await from.service.prepare(alice,'portable',request());await from.drain();const backup=await from.service.exportBook(alice,'portable');const to=await fixture(t,{provider:{async synthesize(){throw Object.assign(Error('local unknown'),{providerRequestId:'actual-local-receipt'});}}}),job=await to.service.prepare(alice,'portable',request());await to.drain();const key='book-audio/assets/v1/'+job.clips[0].id,before=await to.raw.read(key,null);await to.service.restoreBook(alice,'portable',backup);assert.deepEqual(await to.raw.read(key,null),before);
});

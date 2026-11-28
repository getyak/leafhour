import test from 'node:test';import assert from 'node:assert/strict';import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';
import {createAudioStore} from '../server/audio-store.mjs';import {createAudioService} from '../server/audio-service.mjs';import {audioBook,audioSelection,geminiSpeechResponse} from './audio-fixture.mjs';
import {createSpeechProvider} from '../server/audio-provider.mjs';
const owner={id:'a'},other={id:'b'};const pause=()=>new Promise(r=>setTimeout(r,15));
async function fixture(t,provider){const dir=await mkdtemp(path.join(tmpdir(),'reader-audio-'));let book=audioBook();const scheduled=[],services=[];const store=await createAudioStore({dataDir:dir});const options={store,schedule:promise=>scheduled.push(promise),getBook:async()=>structuredClone(book),speechProvider:provider||{available:true,model:'test-model',synthesize:async()=>({bytes:Buffer.from('test-audio'),mimeType:'audio/mpeg'})},dialogueGenerator:async()=>({turns:[{speaker:'guide',text:'认真读。',sourceRefs:[{passageId:'p1',quote:'Read'}]}]})};const instance=async(extra={})=>{const service=await createAudioService({...options,...extra});services.push(service);return service;};const audio=await instance();t.after(async()=>{await Promise.all(services.map(service=>service.close()));await Promise.allSettled(scheduled);await rm(dir,{recursive:true,force:true});});return {audio,store,instance,book,request:{...audioSelection,idempotencyKey:'one'}};}
async function settled(audio,id){for(let i=0;i<80;i++){const s=await audio.getSession(owner,'audio-book',id);if(s.status!=='generating')return s;await pause();}throw Error('never settled');}
test('first Gemini Lite selection reuses verified audio from the same owner and prior Flash model',async t=>{
 const {audio,request,instance}=await fixture(t,{available:true,model:'gemini-3.8-flash-tts',
  cacheFingerprint:JSON.stringify(['gemini-3.8-flash-tts','mp3-24000-mono-64kbps-v1']),
  synthesize:async()=>({bytes:Buffer.from('previous-audio'),mimeType:'audio/mpeg',provider:'gemini',model:'gemini-3.8-flash-tts'})});
 const prior=await settled(audio,(await audio.createSession(owner,'audio-book',{...request,voice:'Kore'})).id);
 let newCalls=0;
 const upgraded=await instance({speechProvider:{available:true,model:'gemini-3.8-flash-lite-tts',
  cacheFingerprint:JSON.stringify(['gemini-3.8-flash-lite-tts','mp3-24000-mono-64kbps-v1']),
  synthesize:async()=>{newCalls++;return {bytes:Buffer.from('new-audio'),mimeType:'audio/mpeg',provider:'gemini',model:'gemini-3.8-flash-lite-tts'};}}});
 const reopened=await upgraded.createSession(owner,'audio-book',{...request,voice:'Kore',idempotencyKey:'new-request'});
 assert.equal(reopened.status,'ready');
 assert.equal(reopened.clips[0].model,'gemini-3.8-flash-tts');
 assert.equal(reopened.clips[0].sha256,prior.clips[0].sha256);
 assert.equal((await upgraded.getClip(owner,'audio-book',reopened.clips[0].id)).bytes.toString(),'previous-audio');
 assert.equal(newCalls,0);
 const otherAccount=await upgraded.createSession(other,'audio-book',{...request,voice:'Kore'});
 assert.equal(otherAccount.status,'generating');
 await assert.rejects(upgraded.getClip(other,'audio-book',reopened.clips[0].id),{status:404});
 await upgraded.cancelSession(other,'audio-book',otherAccount.id);
});

test('a queued Flash session does not write Lite bytes under the old model key after a restart',async t=>{
 const {audio,request,store,instance}=await fixture(t,{available:true,model:'gemini-3.8-flash-tts',
  synthesize:async()=>({bytes:Buffer.from('old-audio'),mimeType:'audio/mpeg',provider:'gemini',model:'gemini-3.8-flash-tts'})});
 const prior=await settled(audio,(await audio.createSession(owner,'audio-book',{...request,voice:'Kore'})).id);
 await audio.close();
 await store.mutate(owner.id,'audio-book',d=>{
  const row=d.sessions.find(s=>s.id===prior.id);
  row.status='generating';row.workerState='queued';row.lease=null;row.clips[0].status='pending';
 });
 let calls=0;
 const lite=await instance({speechProvider:{available:true,model:'gemini-3.8-flash-lite-tts',
  synthesize:async()=>{calls++;return {bytes:Buffer.from('new-audio'),mimeType:'audio/mpeg',provider:'gemini',model:'gemini-3.8-flash-lite-tts'};}}});
 const interrupted=await settled(lite,prior.id);
 assert.equal(interrupted.error?.code,'stale_source');
 assert.equal(calls,0);
 const next=await lite.createSession(owner,'audio-book',{...request,voice:'Kore',idempotencyKey:'retry-with-lite'});
 assert.equal((await settled(lite,next.id)).clips[0].model,'gemini-3.8-flash-lite-tts');
 assert.equal(calls,1);
});

test('request cancellation persists before creation and across service instances',async t=>{
 let calls=0;const {audio,request,instance}=await fixture(t,{available:true,model:'m',synthesize:async()=>{calls++;return {bytes:Buffer.from('unit'),mimeType:'audio/mpeg'};}});
 await audio.cancelRequest(owner,'audio-book',request.idempotencyKey);
 const resumed=await instance();
 const result=await resumed.createSession(owner,'audio-book',request);assert.equal(result.status,'cancelled');assert.equal(calls,0);
 const otherResult=await resumed.createSession(other,'audio-book',request);assert.notEqual(otherResult.status,'cancelled');
 for(let i=0;i<80;i++){if((await resumed.getSession(other,'audio-book',otherResult.id)).status!=='generating')break;await pause();}await resumed.close();
});
test('request cancellation aborts an accepted session without its response ID',async t=>{
 let signal;const {audio,request}=await fixture(t,{available:true,model:'m',synthesize:input=>{signal=input.signal;return new Promise(()=>{});}});
 const created=await audio.createSession(owner,'audio-book',request);while(!signal)await pause();
 await audio.cancelRequest(other,'audio-book',request.idempotencyKey);assert.equal(signal.aborted,false);
 await audio.cancelRequest(owner,'audio-book',request.idempotencyKey);assert.equal(signal.aborted,true);assert.equal((await audio.getSession(owner,'audio-book',created.id)).status,'cancelled');
});
test('a request cancelled while source preparation is pending never synthesizes',async t=>{
 let calls=0;const {audio,request,instance}=await fixture(t,{available:true,model:'m',synthesize:async()=>{calls++;return {bytes:Buffer.from('unit'),mimeType:'audio/mpeg'};}});
 let release;const pending=new Promise(r=>release=r);let reads=0;
 const concurrent=await instance({getBook:async()=>{if(++reads===1)await pending;return audioBook();}});
 const create=concurrent.createSession(owner,'audio-book',request);await new Promise(setImmediate);
 await audio.cancelRequest(owner,'audio-book',request.idempotencyKey);release();assert.equal((await create).status,'cancelled');assert.equal(calls,0);
});
test('unknown requests fail closed when cancellation receipt capacity is exhausted',async t=>{
 let calls=0;const {audio,store,request}=await fixture(t,{available:true,model:'m',synthesize:async()=>{calls++;return {bytes:Buffer.from('unit'),mimeType:'audio/mpeg'};}});
 await store.mutate(owner.id,'audio-book',d=>{d.sessionCancelledRequests=Array.from({length:1000},(_,i)=>({key:'cancelled-'+i}));});
 await assert.rejects(audio.cancelRequest(owner,'audio-book','new-key'),{status:413,code:'record_limit'});
 await assert.rejects(audio.createSession(owner,'audio-book',{...request,idempotencyKey:'new-key'}),{status:413,code:'record_limit'});assert.equal(calls,0);
});
test('parallel retries create one session and a key cannot be rebound to other text',async t=>{let calls=0;const {audio,request}=await fixture(t,{available:true,model:'m',synthesize:async()=>{calls++;return {bytes:Buffer.from('audio'),mimeType:'audio/mpeg'};}});const [a,b]=await Promise.all([audio.createSession(owner,'audio-book',request),audio.createSession(owner,'audio-book',request)]);assert.equal(a.id,b.id);assert.equal((await settled(audio,a.id)).status,'ready');assert.equal(calls,1);await assert.rejects(audio.createSession(owner,'audio-book',{...request,parts:[{passageId:'p2'}]}),{status:409});await assert.rejects(audio.getSession(other,'audio-book',a.id),{status:404});});
test('cancelled generation cannot publish a late result',async t=>{let release;const {audio,request}=await fixture(t,{available:true,model:'m',synthesize:()=>new Promise(r=>release=r)});const session=await audio.createSession(owner,'audio-book',request);while(!release)await pause();await audio.cancelSession(owner,'audio-book',session.id);release({bytes:Buffer.from('late'),mimeType:'audio/mpeg'});await pause();const after=await audio.getSession(owner,'audio-book',session.id);assert.equal(after.status,'cancelled');assert.ok(after.clips.every(c=>c.status!=='ready'));});
test('changed content hides cached audio and a fresh instance retains completed audio without regenerating',async t=>{const {audio,request,instance,book}=await fixture(t);const s=await audio.createSession(owner,'audio-book',request),ready=await settled(audio,s.id);assert.deepEqual((await audio.getClip(owner,'audio-book',ready.clips[0].id)).bytes,Buffer.from('test-audio'));const next=await instance();assert.equal((await next.getSession(owner,'audio-book',s.id)).status,'ready');book.sections[0].paragraphs[0].original='Changed.';await assert.rejects(audio.getClip(owner,'audio-book',ready.clips[0].id),{status:409});});
test('402 is recorded without retries and listening position is independent of reading',async t=>{let calls=0;const {audio,request}=await fixture(t,{available:true,model:'m',synthesize:async()=>{calls++;throw Object.assign(Error('余额不足'),{code:'insufficient_credits',status:402});}});const s=await audio.createSession(owner,'audio-book',request);assert.equal((await settled(audio,s.id)).error.code,'insufficient_credits');assert.equal(calls,1);await audio.savePreferences(owner,{narrator:'Kore',speed:1.25});assert.equal((await audio.getPreferences(owner)).speed,1.25);assert.equal((await audio.getPreferences(other)).narrator,'Sulafat');await audio.savePosition(owner,'audio-book',{sessionId:s.id,clipIndex:0,seconds:2});assert.equal((await audio.getSession(owner,'audio-book',s.id)).position.seconds,2);});
test('edited dialogue preserves attribution and does not reuse audio of the previous text',async t=>{const {audio}=await fixture(t),d=await audio.createDialogue(owner,'audio-book',{chapterId:'ch1',contentVersion:'v1'});assert.equal(d.origin,'ai');const changed=await audio.editDialogue(owner,'audio-book',d.id,{revision:d.revision,turns:[{...d.turns[0],text:'我的修改。'}]});assert.equal(changed.origin,'user-edited-ai');assert.equal(changed.revision,2);assert.equal(changed.aiDraft.turns[0].text,'认真读。');});
test('saved scripts and audio are discoverable without a browser resume key and remain owner scoped',async t=>{const {audio,request}=await fixture(t);const d=await audio.createDialogue(owner,'audio-book',{chapterId:'ch1',contentVersion:'v1'});const s=await audio.createSession(owner,'audio-book',request);await settled(audio,s.id);await audio.savePosition(owner,'audio-book',{sessionId:s.id,clipIndex:0,seconds:2});const records=await audio.listRecords(owner,'audio-book');assert.equal(records.dialogues[0].id,d.id);assert.equal(records.sessions[0].id,s.id);assert.equal(records.sessions[0].position.seconds,2);assert.deepEqual(await audio.listRecords(other,'audio-book'),{sessions:[],dialogues:[],guideJobs:[]});});
test('another owner cannot abort a known active session',async t=>{let signal,release;const {audio,request}=await fixture(t,{available:true,model:'m',synthesize:o=>{signal=o.signal;return new Promise(r=>release=r);}});const s=await audio.createSession(owner,'audio-book',request);while(!release)await pause();await assert.rejects(audio.cancelSession(other,'audio-book',s.id),{status:404});assert.equal(signal.aborted,false);release({bytes:Buffer.from('audio'),mimeType:'audio/mpeg'});await settled(audio,s.id);});
test('revoked generation authority prevents publishing and starting later clips',async t=>{let allowed=true,release,calls=0;const {audio,request}=await fixture(t,{available:true,model:'m',synthesize:()=>{calls++;return new Promise(r=>release=r);}});const s=await audio.createSession(owner,'audio-book',{...request,parts:[{passageId:'p1'},{passageId:'p2'}]},{authorize:async()=>{if(!allowed)throw Object.assign(Error('授权已撤回'),{status:403});}});while(!release)await pause();allowed=false;release({bytes:Buffer.from('audio'),mimeType:'audio/mpeg'});const result=await settled(audio,s.id);assert.equal(result.status,'failed');assert.ok(result.clips.every(c=>c.status!=='ready'));assert.equal(calls,1);});
test('one owner cannot start paid sessions in two books concurrently',async t=>{let release;const f=await fixture(t,{available:true,model:'m',synthesize:()=>new Promise(r=>release=r)});const audio=await f.instance({getBook:async(_,id)=>({...audioBook(),bookId:id})});await audio.createSession(owner,'audio-book',f.request);while(!release)await pause();await assert.rejects(audio.createSession(owner,'other-book',{...f.request,idempotencyKey:'second'}),{status:429});release({bytes:Buffer.from('audio'),mimeType:'audio/mpeg'});await settled(audio,(await f.store.read(owner.id,'audio-book')).sessions[0].id);});

test('official WAV generation splits long reading, dialogue and AI answers without changing their text',async t=>{
 const {audio,book}=await fixture(t);const text='Read '+'认真读😀这一句。'.repeat(65);book.sections[0].paragraphs[0].original=text;
 const reading=await audio.prepare(owner,'audio-book',{mode:'chapter',chapterId:'ch1',contentVersion:'v1'});
 const pieces=reading.clips.filter(c=>c.passageId==='p1');assert.ok(pieces.length>1);assert.equal(pieces.map(c=>c.text).join(''),text);assert.ok(pieces.every(c=>c.text.length<=200));for(const clip of pieces)assert.equal(text.slice(clip.start,clip.end),clip.text);
 const answer=await audio.createSession(owner,'audio-book',{mode:'ai-response',text,idempotencyKey:'long-answer'});const ready=await settled(audio,answer.id);assert.equal(ready.chunkingVersion,2);assert.equal(ready.clips.map(c=>c.text).join(''),text);assert.ok(ready.clips.every(c=>c.text.length<=200));
 const d=await audio.createDialogue(owner,'audio-book',{chapterId:'ch1',contentVersion:'v1'});const updated=await audio.editDialogue(owner,'audio-book',d.id,{revision:1,turns:[{...d.turns[0],text}]});const prepared=await audio.prepare(owner,'audio-book',{mode:'dialogue',dialogueId:d.id,revision:updated.revision});assert.ok(prepared.clips.length>1);assert.equal(prepared.clips.map(c=>c.text).join(''),text);assert.ok(prepared.clips.every(c=>c.speaker==='guide'&&c.text.length<=200));
});

test('a trailing-space answer completes official synthesis and impossible blank-only chunks fail before payment',async t=>{
 let calls=0;const provider=createSpeechProvider({env:{GEMINI_API_KEY:'fixture-google'},fetcher:async()=>{calls++;return Response.json(geminiSpeechResponse());}}),{audio}=await fixture(t,provider),text='A careful sentence. '.repeat(10)+' ';
 const s=await audio.createSession(owner,'audio-book',{mode:'ai-response',text,idempotencyKey:'trailing-space'}),ready=await settled(audio,s.id);assert.equal(ready.status,'ready');assert.equal(ready.clips.map(c=>c.text).join(''),text);assert.ok(ready.clips.every(c=>c.text.trim()&&c.text.length<=200));assert.equal(calls,ready.clips.length);
 const before=calls;for(const text of [' '.repeat(201)+'x','x'+' '.repeat(201)])await assert.rejects(audio.createSession(owner,'audio-book',{mode:'ai-response',text,idempotencyKey:'blank-'+text.length}),{status:413});assert.equal(calls,before);
});

test('long English sentences are chunked from their exact selection rather than legacy coarse boundaries',async t=>{
 const {audio,book}=await fixture(t),text='Read '+'a thoughtful reader considers every word and keeps going without punctuation '.repeat(40);book.sections[0].paragraphs[0].original=text;
 const prepared=await audio.prepare(owner,'audio-book',{contentVersion:'v1',chapterId:'ch1',parts:[{passageId:'p1'}]});assert.equal(prepared.clips.map(c=>c.text).join(''),text);
 for(const clip of prepared.clips){assert.ok(clip.text.length<=200);assert.equal(text.slice(clip.start,clip.end),clip.text);if(clip.end<text.length)assert.ok(!(/[A-Za-z]/.test(text[clip.end-1])&&/[A-Za-z]/.test(text[clip.end])));}
});

test('a new encoding cache keeps old WAV sessions intact and reuses only the new MP3 bytes',async t=>{
 let calls=0;const wav=Buffer.from('old-wav'),mp3=Buffer.from('new-mp3'),legacy={available:true,model:'same-gemini-model',synthesize:async()=>{calls++;return {bytes:wav,mimeType:'audio/wav'};}};
 const f=await fixture(t,legacy),old=await f.audio.createSession(owner,'audio-book',f.request),oldReady=await settled(f.audio,old.id);await f.audio.close();
 const compact=await f.instance({speechProvider:{...legacy,cacheFingerprint:'same-model-new-encoding',synthesize:async()=>{calls++;return {bytes:mp3,mimeType:'audio/mpeg'};}}}),created=await compact.createSession(owner,'audio-book',{...f.request,idempotencyKey:'new-encoding'}),ready=await settled(compact,created.id);
 assert.equal(calls,2);assert.equal(ready.clips[0].mimeType,'audio/mpeg');assert.deepEqual((await compact.getClip(owner,'audio-book',ready.clips[0].id)).bytes,mp3);assert.deepEqual((await compact.getClip(owner,'audio-book',oldReady.clips[0].id)).bytes,wav);
 const reused=await compact.createSession(owner,'audio-book',{...f.request,idempotencyKey:'reused-encoding'});assert.equal(reused.status,'ready');assert.equal(calls,2);assert.deepEqual((await compact.getClip(owner,'audio-book',reused.clips[0].id)).bytes,mp3);
});

for(const diagnosticCode of ['connect_timeout','private arbitrary error'])test('audio records retain only fixed transport diagnostics: '+(diagnosticCode==='connect_timeout'?'allowed':'discarded'),async t=>{
 const {audio,request}=await fixture(t,{available:true,model:'synthetic',synthesize:async()=>{throw Object.assign(Error('A fixed public provider failure.'),{status:502,code:'provider_unavailable',diagnosticCode});}});
 const session=await audio.createSession(owner,'audio-book',request),result=await settled(audio,session.id);
 assert.equal(result.status,'failed');assert.equal(result.error.code,'provider_unavailable');
 assert.equal(result.error.diagnosticCode,diagnosticCode==='connect_timeout'?'connect_timeout':undefined);
 assert.equal(JSON.stringify(await audio.listRecords(other,'audio-book')).includes('connect_timeout'),false);
 await assert.rejects(audio.getSession(other,'audio-book',session.id),{status:404});
});

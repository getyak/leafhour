import test from 'node:test';
import assert from 'node:assert/strict';
import {createBookAudioProvider} from '../server/book-audio-provider.mjs';
import {createNaturalSpeechProvider} from '../server/natural-speech-provider.mjs';
import {mediaConfiguration} from '../server/media-config.mjs';
import {withProviderMeter} from '../server/provider-metering.mjs';
import {withExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {assertModuleEnvironment} from '../packages/contracts/runtime-config.mjs';

const providerId='volcengine-seed-tts-3.0';
const model='doubao-seed-tts-3.0';
const voice='multi_female_tuanzi_v3_uranus_bigtts';
const env={READER_BOOK_AUDIO_PROVIDER:providerId,LEAFHOUR_VOLCENGINE_SPEECH_API_KEY:'synthetic-seed-key'};
const headers={'content-type':'text/plain; charset=utf-8'};
const frame=Buffer.alloc(192);
frame.set([0xff,0xf3,0x84,0xc0]);
const audio=Buffer.concat([frame,frame]);
const ready={event:'ready',session_id:'synthetic-session'};
const audioEvent=bytes=>({event:'audio',audio:bytes.toString('base64')});
const final={event:'final',is_final:true,reason:'TTS_STREAM_FINAL_REASON_CLOSED'};
const jsonl=events=>events.map(event=>JSON.stringify(event)).join('\r\n');
const response=(events=[ready,audioEvent(audio),final])=>new Response(jsonl(events),{headers});
const metering=rows=>({ownerId:'fixture-owner',feature:'book-audio',funding:'sponsored',record:async row=>rows.push(row)});

test('Seed submits the authorized mixed-language text and measures only complete audio',async()=>{
 const rows=[],checks=[];
 const text='今天开始读。 Read this, too.';
 let providerRequestId;
 const provider=createBookAudioProvider({env,fetcher:async(url,options)=>{
  assert.deepEqual(checks,['book-speech','book-speech']);
  assert.deepEqual(rows.map(row=>row.status),['unknown']);
  assert.equal(url,'https://voice.cn-beijing.volces.com/api/v3/text-to-speech/'+voice+'/streaming');
  assert.equal(options.method,'POST');
  assert.equal(options.redirect,'error');
  assert.equal(options.headers['X-Api-Key'],env.LEAFHOUR_VOLCENGINE_SPEECH_API_KEY);
  providerRequestId=options.headers['X-Request-Id'];
  assert.match(providerRequestId,/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/);
  assert.deepEqual(JSON.parse(options.body),{text,model_id:model,language_code:'auto',output_format:{format:'mp3',sample_rate:24000,bit_rate:64000},enable_subtitle:false});
  const data=Buffer.from(jsonl([ready,audioEvent(audio.subarray(0,57)),audioEvent(audio.subarray(57)),final]));
  return new Response(new ReadableStream({start(controller){
   for(const [from,to] of [[0,28],[28,61],[61,151],[151,data.length]])controller.enqueue(data.subarray(from,to));
   controller.close();
  }}),{headers});
 }});
 const result=await withProviderMeter(metering(rows),()=>withExecutionAuthority({authorize:async scope=>{
  assert.deepEqual(scope,{type:'book-speech',bookId:'fixture-book',contentVersion:'fixture-v1'});
  checks.push(scope.type);
  return true;
 }},()=>provider.synthesize({text,requestId:'book-audio:fixture-1',bookId:'fixture-book',contentVersion:'fixture-v1',configFingerprint:provider.configFingerprint})));
 assert.deepEqual(result.bytes,audio);
 assert.equal(result.mimeType,'audio/mpeg');
 assert.equal(result.durationSeconds,0.048);
 assert.equal(result.provider,providerId);
 assert.equal(result.model,model);
 assert.equal(result.providerVoice,voice);
 assert.match(result.configFingerprint,/^[a-f0-9]{64}$/);
 assert.equal(result.configFingerprint,provider.configFingerprint);
 assert.equal(result.generationId,providerRequestId);
 assert.deepEqual(rows.map(row=>[row.id,row.provider,row.status]),[['book-audio:fixture-1',providerId,'unknown'],['book-audio:fixture-1',providerId,'completed']]);
 assert.notEqual(createBookAudioProvider({env:{...env,LEAFHOUR_VOLCENGINE_SPEECH_VOICE:'alternate-voice'}}).configFingerprint,provider.configFingerprint);
});

test('Seed dispatch stays unknown after an incomplete or invalid provider stream',async()=>{
 for(const reply of [
  ()=>response([ready,audioEvent(audio)]),
  ()=>response([ready,audioEvent(audio),{...final,reason:'OTHER'}]),
  ()=>response([ready,audioEvent(audio),{event:'error',error:{message:'synthetic-seed-key provider detail'}}]),
  ()=>response([ready,{event:'audio',audio:'YX!Y'},final]),
  ()=>response([ready,audioEvent(audio.subarray(0,200)),final]),
  ()=>response([audioEvent(audio),final]),
  ()=>new Response('x',{headers:{...headers,'content-length':'8000000'}}),
  ()=>new Response('upstream error',{status:503}),
  ()=>new Response('timeout',{status:408})
 ]){
  const rows=[];
  const provider=createBookAudioProvider({env,fetcher:async()=>reply()});
  await assert.rejects(withProviderMeter(metering(rows),()=>provider.synthesize({text:'Short fixture.'})),error=>{
   assert.equal(error.submissionState,'unknown');
   assert.match(error.providerRequestId,/^[a-f0-9-]{36}$/);
   assert.doesNotMatch(String(error),/synthetic-seed-key|provider detail/);
   return true;
  });
  assert.deepEqual(rows.map(row=>row.status),['unknown']);
 }
});

test('Seed book editions retain only source-verified word times across mixed text',async()=>{
 const text='中文。 Read it!';
 const words=[
  {word:'中文',startTime:0,endTime:0.01},
  {word:'read',startTime:0.02,endTime:0.03},
  {word:'it',startTime:0.03,endTime:0.04}
 ];
 let match=true;
 const provider=createBookAudioProvider({env,fetcher:async(_url,options)=>{
  assert.equal(JSON.parse(options.body).enable_subtitle,true);
  return response([ready,audioEvent(audio),{event:'alignment',
   words:match?words:[words[0],{...words[1],word:'changed'},words[2]]},final]);
 }});
 const input={text,language:'zh',editionId:'fixture-edition'};
 const result=await provider.synthesize(input);
 assert.deepEqual(result.timings,[
  {start:0,end:2,startTime:0,endTime:0.01},
  {start:4,end:8,startTime:0.02,endTime:0.03},
  {start:9,end:11,startTime:0.03,endTime:0.04}
 ]);
 match=false;
 const normalized=await provider.synthesize(input);
 assert.equal(normalized.timings,undefined);
 assert.deepEqual(normalized.bytes,audio);
});

test('Seed rechecks an expiring grant after recording dispatch and leaves the network untouched',async()=>{
 const rows=[];
 const provider=createBookAudioProvider({env,fetcher:async()=>assert.fail('revoked request must not reach provider')});
 await assert.rejects(withExecutionAuthority({authorize:async()=>!rows.length},()=>withProviderMeter(metering(rows),()=>provider.synthesize({text:'Private fixture.'}))),{code:'authority_revoked',submissionState:'rejected'});
 assert.deepEqual(rows.map(row=>row.status),['unknown','failed']);
});

test('Seed cancels a stalled response body when the caller aborts',async()=>{
 const controller=new AbortController();
 const rows=[];
 let abortStream;
 const provider=createBookAudioProvider({env,fetcher:async(_url,options)=>{
  assert.ok(options.signal);
  const body=new ReadableStream({start(stream){stream.enqueue(Buffer.from(jsonl([ready])+'\n'));},cancel(){abortStream=true;}});
  setImmediate(()=>controller.abort());
  return new Response(body,{headers});
 }});
 await assert.rejects(withProviderMeter(metering(rows),()=>provider.synthesize({text:'Stalled fixture.',signal:controller.signal})),{submissionState:'unknown'});
 assert.equal(abortStream,true);
 assert.deepEqual(rows.map(row=>row.status),['unknown']);
});

test('Seed narration is opt-in, keeps explicit alternative voices, and sanitizes public capabilities',async()=>{
 const all={...env,QWEN_API_KEY:'synthetic-qwen'};
 const defaults=createNaturalSpeechProvider({env:{...all,READER_BOOK_AUDIO_PROVIDER:'elevenlabs'}});
 assert.equal(defaults.resolve({voice:'natural-auto',text:'中文朗读。'}).provider,'qwen');
 assert.equal(createBookAudioProvider({env:{LEAFHOUR_VOLCENGINE_SPEECH_API_KEY:'key'}}).provider,'elevenlabs');
 assert.equal(createBookAudioProvider({env:{READER_BOOK_AUDIO_PROVIDER:providerId}}).available,false);
 const provider=createNaturalSpeechProvider({env:all,fetcher:async()=>response()});
 for(const text of ['中文朗读。','English narration.','Some English words 加中文。']){
  const expected=provider.resolve({voice:'natural-auto',text});
  assert.equal(expected.provider,providerId);
  const {provider:selected,model:actualModel,providerVoice,configFingerprint}=await provider.synthesize({turns:[{voice:'natural-auto',text}]});
  assert.deepEqual({provider:selected,model:actualModel,providerVoice,configFingerprint},expected);
 }
 assert.equal(provider.resolve({voice:'natural-seed',text:'英文 English'}).provider,providerId);
 assert.equal(provider.resolve({voice:'natural-qwen',text:'中文朗读。'}).provider,'qwen');
 const capabilities=mediaConfiguration(all).public;
 assert.deepEqual(capabilities.naturalVoices.find(item=>item.id==='natural-seed')?.languages,['zh','en']);
 assert.doesNotMatch(JSON.stringify(capabilities),/synthetic-seed-key/);
 assert.throws(()=>assertModuleEnvironment('api',env),/Forbidden credential/);
 assert.doesNotThrow(()=>assertModuleEnvironment('agent',env));
});

test('a natural Seed session persists source-bound audio and exports a restorable backup',async t=>{
 const {mkdtemp,rm}=await import('node:fs/promises');
 const {tmpdir}=await import('node:os');
 const {join}=await import('node:path');
 const {createAudioService}=await import('../server/audio-service.mjs');
 const {createAudioStore}=await import('../server/audio-store.mjs');
 const {createAudioBackup}=await import('../server/audio-backup.mjs');
 const {audioBook}=await import('./audio-fixture.mjs');
 const dir=await mkdtemp(join(tmpdir(),'leafhour-seed-fixture-'));
 const store=await createAudioStore({dataDir:dir}),book=audioBook(),getBook=async()=>book;
 const rows=[],scheduled=[],requests=[];
 const provider=createNaturalSpeechProvider({env,fetcher:async(_url,options)=>{
  requests.push(JSON.parse(options.body).text);
  assert.deepEqual(rows.map(row=>row.status),['unknown']);
  return response();
 }});
 const service=await createAudioService({env,store,getBook,speechProvider:provider,schedule:work=>scheduled.push(work),recordProviderCall:async row=>rows.push(row)});
 t.after(async()=>{await service.close();await rm(dir,{recursive:true,force:true});});
 const owner={id:'seed-test'},target={id:'restored-seed-test'};
 const input={contentVersion:'v1',chapterId:'ch1',language:'zh',variant:'literal',voice:'natural-seed',parts:[{passageId:'p1'}],idempotencyKey:'seed-selection'};
 const created=await service.createSession(owner,book.bookId,input);
 await Promise.all(scheduled);
 const result=await service.getSession(owner,book.bookId,created.id);
 assert.equal(result.status,'ready');
 assert.equal(result.clips[0].provider,providerId);
 assert.deepEqual(requests,['仔细读😀这一句。']);
 assert.deepEqual(rows.map(row=>row.status),['unknown','completed']);
 const backup=createAudioBackup({audio:service,store,getBook});
 const pack=await backup.exportAudio({owner,bookId:book.bookId,includeAudio:true});
 await backup.restoreAudio({owner:target,bookId:book.bookId,backup:pack});
 const restored=await service.getSession(target,book.bookId,created.id);
 assert.equal(restored.clips[0].configFingerprint,result.clips[0].configFingerprint);
 assert.equal(restored.clips[0].sha256,result.clips[0].sha256);
 assert.equal(requests.length,1);
});

test('the split API resolves the same Seed edition and matchable voice metadata without the Agent key',async()=>{
 const {createRemoteProviders}=await import('../apps/api/remote-providers.mjs');
 const {createAgentProviders}=await import('../apps/agent/providers.mjs');
 const publicConfig={READER_BOOK_AUDIO_PROVIDER:providerId,LEAFHOUR_AGENT_CAPABILITIES:'speech,book-speech'};
 const gateway={generator:()=>async()=>assert.fail('capabilities cannot dispatch')};
 const remote=createRemoteProviders({gateway,env:publicConfig});
 assert.equal(remote.bookAudioProvider.available,true);
 assert.equal(remote.bookAudioProvider.reconcile,null);
 assert.equal(remote.bookAudioProvider.configFingerprint,createBookAudioProvider({env}).configFingerprint);
 assert.deepEqual(remote.speechProvider.resolve({voice:'natural-auto',text:'中英 bilingual'}),
  createNaturalSpeechProvider({env}).resolve({voice:'natural-seed',text:'中英 bilingual'}));
 assert.ok(mediaConfiguration(publicConfig,{seedAvailable:remote.speechProvider.seedAvailable}).public.naturalVoices.some(item=>item.id==='natural-seed'));
 assert.equal(createRemoteProviders({gateway,env:{...publicConfig,LEAFHOUR_AGENT_CAPABILITIES:'book-speech'}}).speechProvider.seedAvailable,false);
 assert.equal(typeof createAgentProviders({env}).speech,'function');
});

test('new Seed editions keep complete legacy audio readable and retain cut streams as unknown',async t=>{
 const {mkdtemp,rm}=await import('node:fs/promises');
 const {tmpdir}=await import('node:os');
 const {join}=await import('node:path');
 const {createBookAudioService}=await import('../server/book-audio-service.mjs');
 const {createBookAudioStorage}=await import('../server/book-audio-storage.mjs');
 const {audioBook,pcmWav}=await import('./audio-fixture.mjs');
 const dir=await mkdtemp(join(tmpdir(),'leafhour-seed-edition-')),store=createBookAudioStorage({dataDir:dir});
 t.after(()=>rm(dir,{recursive:true,force:true}));
 const book={...audioBook(),visibility:'private',sourceLanguage:'en',source:{format:'txt'}},owner={id:'edition-fixture'};
 const paid=[],scheduled=[],rows=[];
 const options={store,getBook:async()=>book,schedule:work=>scheduled.push(work),recordProviderCall:async row=>rows.push(row),reserveGeneration:async(_owner,id)=>paid.push(id)};
 const produce=async(service,idempotencyKey)=>{
  const job=await service.prepare(owner,book.bookId,{contentVersion:'v1',chapterId:'ch1',scope:'window',from:{passageId:'p1',start:0},throughPassageId:'p1',idempotencyKey});
  await Promise.all(scheduled.splice(0));
  return service.getJob(owner,book.bookId,job.id,{reconcile:false});
 };
 const legacy=createBookAudioService({...options,provider:{available:true,model:'fixture',voice:'fixture',synthesize:async()=>({bytes:pcmWav(),mimeType:'audio/wav'})}});
 const previous=await produce(legacy,'legacy-edition');
 assert.equal(previous.status,'ready');
 let calls=0;
 const seeded=createBookAudioService({...options,provider:createBookAudioProvider({env,fetcher:async()=>{
  assert.equal(paid.at(-1),rows.at(-1)?.id);
  calls++;
  return response([ready,audioEvent(audio)]);
 }})});
 const unknown=await produce(seeded,'seed-edition');
 assert.equal(unknown.status,'unknown');
 assert.equal(unknown.provider,providerId);
 assert.notEqual(unknown.editionId,previous.editionId);
 assert.equal(unknown.clips[0].status,'unknown');
 assert.match(unknown.clips[0].providerRequestId,/^[a-f0-9-]{36}$/);
 assert.deepEqual(rows.map(row=>row.status),['unknown']);
 assert.equal((await produce(seeded,'seed-edition')).status,'unknown');
 assert.equal(calls,1);
 const restored=await seeded.getClip(owner,book.bookId,previous.editionId,previous.clips[0].id);
 assert.deepEqual(restored.bytes,pcmWav());
});

test('an interrupted selected Seed clip cannot dispatch again under a new request UUID or voice alias',async t=>{
 const {mkdtemp,rm}=await import('node:fs/promises');
 const {tmpdir}=await import('node:os');
 const {join}=await import('node:path');
 const {createAudioService}=await import('../server/audio-service.mjs');
 const {createAudioStore}=await import('../server/audio-store.mjs');
 const {audioBook}=await import('./audio-fixture.mjs');
 const dir=await mkdtemp(join(tmpdir(),'leafhour-seed-unknown-'));
 t.after(()=>rm(dir,{recursive:true,force:true}));
 const book=audioBook(),owner={id:'seed-owner'},scheduled=[];
 let requests=0;
 const speechProvider=createNaturalSpeechProvider({env,fetcher:async()=>{requests++;return response([ready,audioEvent(audio)]);}});
 const newService=async()=>{
  const store=await createAudioStore({dataDir:dir});
  const service=await createAudioService({env,store,getBook:async()=>book,speechProvider,schedule:work=>scheduled.push(work)});
  t.after(()=>service.close());
  return service;
 };
 const first=await newService();
 const input={contentVersion:'v1',chapterId:'ch1',language:'en',voice:'natural-auto',parts:[{passageId:'p1'}],idempotencyKey:'seed-first-uuid'};
 const created=await first.createSession(owner,book.bookId,input);
 await Promise.all(scheduled.splice(0));
 const interrupted=await first.getSession(owner,book.bookId,created.id);
 assert.equal(interrupted.status,'interrupted');
 assert.equal(interrupted.error.code,'already_submitted');
 const saved=await first.readData(owner,book.bookId);
 const providerRequestId=saved.sessions[0].clips[0].seedDispatch.providerRequestId;
 assert.match(providerRequestId,/^[a-f0-9-]{36}$/);
 assert.doesNotMatch(JSON.stringify(interrupted),new RegExp(providerRequestId));
 const restarted=await newService();
 assert.equal((await restarted.createSession(owner,book.bookId,input)).id,created.id);
 await assert.rejects(restarted.createSession(owner,book.bookId,{...input,voice:'natural-seed',idempotencyKey:'seed-second-uuid'}),{code:'already_submitted',status:409});
 assert.equal(requests,1);
});

test('a cut Seed response retains its UUID across the real split Agent and API boundary',async t=>{
 const {mkdtemp,rm}=await import('node:fs/promises');
 const {tmpdir}=await import('node:os');
 const {join}=await import('node:path');
 const {createExecutionGateway}=await import('../apps/api/execution-gateway.mjs');
 const {createAgentWorker}=await import('../apps/agent/worker.mjs');
 const {createInternalClient}=await import('../packages/adapters/internal-client.mjs');
 const {createBookAudioStorage}=await import('../server/book-audio-storage.mjs');
 const dir=await mkdtemp(join(tmpdir(),'leafhour-split-seed-receipts-')),socketPath=join(dir,'api.sock'),token='synthetic-private-split-token';
 const store=createBookAudioStorage({dataDir:join(dir,'store')});
 const gateway=await createExecutionGateway({store,socketPath,token,appendDispatch:async()=>{},pollMs:2});
 let requestId;
 const seed=createBookAudioProvider({env,fetcher:async(_url,options)=>{
  requestId=options.headers['X-Request-Id'];
  const saved=await store.read('execution/queue/v1',{jobs:[]});
  assert.equal(saved.jobs[0].providerReceipts[0].providerRequestId,requestId);
  return response([ready,audioEvent(audio)]);
 }});
 const worker=createAgentWorker({client:createInternalClient({socketPath,token}),pollMs:2,handlers:{'book-speech':seed.synthesize}});
 worker.start();
 t.after(async()=>{await worker.close();await gateway.close();await rm(dir,{recursive:true,force:true});});
 const synthesize=gateway.generator('book-speech'),ownerId='split-seed-owner';
 await assert.rejects(withExecutionAuthority({ownerId,authorize:async()=>true},()=>synthesize({bookId:'split-fixture',contentVersion:'v1',text:'Synthetic text.',requestId:'witness-cut'})),error=>{
  assert.equal(error.code,'provider_outcome_unknown');
  assert.match(requestId,/^[a-f0-9-]{36}$/);
  assert.equal(error.providerRequestId,requestId);
  return true;
 });
 const saved=await store.read('execution/queue/v1',{jobs:[]});
 const publicJob=await gateway.queue.view(saved.jobs[0].id,ownerId);
 assert.equal(publicJob.status,'needs_reconciliation');
 assert.doesNotMatch(JSON.stringify(publicJob),new RegExp(requestId));
});

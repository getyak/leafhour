import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createChatVoice,MAX_TRANSCRIPTION_BYTES} from '../server/chat-voice.mjs';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';

const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const owner={id:'asr-owner'},other={id:'asr-other'};
function wav(pcmBytes=6400){
 const bytes=Buffer.alloc(44+pcmBytes);bytes.write('RIFF');bytes.writeUInt32LE(bytes.length-8,4);bytes.write('WAVEfmt ',8);bytes.writeUInt32LE(16,16);bytes.writeUInt16LE(1,20);bytes.writeUInt16LE(1,22);bytes.writeUInt32LE(16000,24);bytes.writeUInt32LE(32000,28);bytes.writeUInt16LE(2,32);bytes.writeUInt16LE(16,34);bytes.write('data',36);bytes.writeUInt32LE(pcmBytes,40);return bytes;
}
async function setup(t,transcriber){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-asr-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const store=createIngestionStorage({dataDir:dir}),voice=createChatVoice({store,transcriber});
 const id=randomUUID(),original=Buffer.from('caff-original-recording'),sourceSha256=hash(original);
 await voice.start(owner,id,{bytes:original.length,sha256:sourceSha256,mimeType:'audio/x-caf',durationMs:200});
 return {voice,store,id,original,input:{sourceSha256,audio:wav().toString('base64')}};
}
async function complete(f){await f.voice.part(owner,f.id,{index:0,base64:f.original.toString('base64'),sha256:f.input.sourceSha256});await f.voice.complete(owner,f.id);}
const result={available:true,text:'请解释这句话。 What does it mean?',provider:'doubao',model:'volc.seedasr.sauc.duration'};

test('transcription requires the completed original and its owner/hash before calling ASR',async t=>{
 let calls=0;const f=await setup(t,async()=>{calls++;return result;});
 assert.equal(typeof f.voice.transcribe,'function');
 await assert.rejects(f.voice.transcribe(owner,f.id,f.input),{status:422});
 await complete(f);
 await assert.rejects(f.voice.transcribe(other,f.id,f.input),{status:404});
 await assert.rejects(f.voice.transcribe(null,f.id,f.input),{status:401});
 await assert.rejects(f.voice.transcribe(owner,f.id,{...f.input,sourceSha256:'0'.repeat(64)}),{status:409});
 assert.equal(calls,0);
 assert.deepEqual(await f.voice.transcribe(owner,f.id,f.input),result);
 assert.deepEqual(await f.voice.bytes(owner,f.id,0),f.original);
});

test('completed transcription survives service restart and concurrent submissions cannot bill twice',async t=>{
 let calls=0,release;const pending=new Promise(resolve=>{release=resolve;});
 const transcriber=async()=>{calls++;await pending;return result;},f=await setup(t,transcriber);await complete(f);
 assert.equal(typeof f.voice.transcribe,'function');
 const first=f.voice.transcribe(owner,f.id,f.input);
 while(calls===0)await new Promise(resolve=>setImmediate(resolve));
 const secondService=createChatVoice({store:f.store,transcriber});
 await assert.rejects(secondService.transcribe(owner,f.id,f.input),{status:409});release();
 assert.deepEqual(await first,result);
 assert.deepEqual(await secondService.transcribe(owner,f.id,f.input),result);assert.equal(calls,1);
});

test('uncertain provider attempts remain blocked after restart without losing original audio',async t=>{
 let calls=0;const transcriber=async()=>{calls++;throw Error('provider-secret-and-private-transcript');},f=await setup(t,transcriber);await complete(f);
 assert.equal(typeof f.voice.transcribe,'function');
 await assert.rejects(f.voice.transcribe(owner,f.id,f.input),error=>error.status===502&&!error.message.includes('provider-secret'));
 const restarted=createChatVoice({store:f.store,transcriber});
 await assert.rejects(restarted.transcribe(owner,f.id,f.input),{status:409});assert.equal(calls,1);
 assert.deepEqual(await restarted.bytes(owner,f.id,0),f.original);
});

test('ASR accepts only bounded mono 16k PCM WAV and does not submit malformed recordings',async t=>{
 let calls=0;const f=await setup(t,async()=>{calls++;return result;});await complete(f);
 assert.equal(typeof f.voice.transcribe,'function');
 const invalid=[Buffer.from('not wav'),wav(),wav(),wav(),wav(),wav()];
 invalid[1].writeUInt16LE(2,22);invalid[2].writeUInt32LE(44100,24);invalid[3].writeUInt16LE(3,20);invalid[4].writeUInt32LE(9000,40);invalid[5].writeUInt16LE(8,34);
 for(const bytes of invalid)await assert.rejects(f.voice.transcribe(owner,f.id,{...f.input,audio:bytes.toString('base64')}),{status:422});
 await assert.rejects(f.voice.transcribe(owner,f.id,{...f.input,audio:f.input.audio+'!!'}),{status:422});
 await assert.rejects(f.voice.transcribe(owner,f.id,{...f.input,audio:'A'.repeat(4*1024*1024+4)}),{status:413});
 assert.equal(calls,0);
});

test('ASR accepts a valid WAV at the 3 MiB limit without overflowing base64 validation',async t=>{
 const audio=wav(MAX_TRANSCRIPTION_BYTES-44),encoded=audio.toString('base64');let calls=0;
 const f=await setup(t,async input=>{calls++;assert.deepEqual(input.audio,audio.subarray(44));return result;});await complete(f);
 await assert.rejects(f.voice.transcribe(owner,f.id,{...f.input,audio:encoded.slice(0,-1)+'!'}),{status:422});
 assert.deepEqual(await f.voice.transcribe(owner,f.id,{...f.input,audio:encoded}),result);
 assert.equal(calls,1);
});

test('unconfigured ASR reports unavailable only after checking original ownership',async t=>{
 const f=await setup(t,null);await complete(f);assert.equal(typeof f.voice.transcribe,'function');
 assert.deepEqual(await f.voice.transcribe(owner,f.id,f.input),{available:false});
 await assert.rejects(f.voice.transcribe(other,f.id,f.input),{status:404});
});

test('provider errors with public-looking status cannot leak raw provider words',async t=>{
 const f=await setup(t,async()=>{throw Object.assign(Error('private-provider-error'),{status:409});});await complete(f);
 await assert.rejects(f.voice.transcribe(owner,f.id,f.input),error=>error.status===502&&!error.message.includes('private-provider-error'));
});

test('revoked authorization between durable reservation and submission never calls the provider',async t=>{
 let calls=0,checks=0;const f=await setup(t,async()=>{calls++;return result;});await complete(f);
 await assert.rejects(f.voice.transcribe(owner,f.id,f.input,{authorize:async()=>++checks===1}),{status:409});assert.equal(calls,0);
});

test('cached transcript rechecks authorization after its store operation',async t=>{
 const f=await setup(t,async()=>result);await complete(f);await f.voice.transcribe(owner,f.id,f.input);
 let checks=0;
 await assert.rejects(f.voice.transcribe(owner,f.id,f.input,{authorize:async()=>++checks===1}),{status:409});
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createHash,randomUUID} from 'node:crypto';
import {createPortal} from '../server/portal.mjs';

const owner={id:'asr-http-owner'},other={id:'asr-http-other'};
const sha=bytes=>createHash('sha256').update(bytes).digest('hex');
function wav(){const b=Buffer.alloc(48);b.write('RIFF');b.writeUInt32LE(40,4);b.write('WAVEfmt ',8);b.writeUInt32LE(16,16);b.writeUInt16LE(1,20);b.writeUInt16LE(1,22);b.writeUInt32LE(16000,24);b.writeUInt32LE(32000,28);b.writeUInt16LE(2,32);b.writeUInt16LE(16,34);b.write('data',36);b.writeUInt32LE(4,40);return b;}
async function fixture(t,voiceTranscriber){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-asr-http-'));let user=owner;
 const portal=await createPortal({dataDir:dir,catalogDir:null,env:{},authService:{userFor:async()=>user},translator:null,chatGenerator:null,companionGenerator:null,introductionGenerator:null,speechProvider:null,dialogueGenerator:null,guideGenerator:null,paddleProvider:null,voiceTranscriber});
 t.after(async()=>{await portal.chat.close();await portal.audio?.close();await portal.ingestionRunner.close();await rm(dir,{recursive:true,force:true});});
 const headers={cookie:'marginalia_session=fixture','x-reader-owner':owner.id,'content-type':'application/json',host:'localhost:3000',origin:'http://localhost:3000'};
 async function request(route,{body,method=body?'POST':'GET',requestHeaders=headers}={}){
  let status,result;const responseHeaders={};
  const req={method,headers:requestHeaders,body,socket:{remoteAddress:'127.0.0.1'}};
  // Anonymous transcription must reject before consuming even an invalid body.
  req[Symbol.asyncIterator]=async function*(){throw Error('request body must not be read');};
  try{await portal.handle({req,res:{setHeader:(key,value)=>{responseHeaders[key]=value;}},url:new URL(route,'http://localhost:3000'),send:(code,value)=>{status=code;result=value;}});}catch(error){status=error.status||500;result={error:error.message};}
  return {status,result,headers:responseHeaders};
 }
 const id=randomUUID(),route='/api/library/chat-voice/'+id,original=Buffer.from('caff-http-original'),sourceSha256=sha(original);
 const upload=async()=>{
  assert.equal((await request(route+'/start',{body:{bytes:original.length,sha256:sourceSha256,mimeType:'audio/x-caf',durationMs:200}})).status,201);
  assert.equal((await request(route+'/part',{body:{index:0,base64:original.toString('base64'),sha256:sourceSha256}})).status,200);
  assert.equal((await request(route+'/complete',{body:{}})).status,200);
 };
 return {request,upload,route,headers,input:{sourceSha256,audio:wav().toString('base64')},setUser:value=>{user=value;}};
}

test('transcription routes report configuration and preserve original/auth boundaries',async t=>{
 const f=await fixture(t,null);await f.upload();
 const capability=await f.request('/api/library/voice-transcription-capabilities');assert.equal(capability.status,200);assert.deepEqual(capability.result,{available:false});assert.equal(capability.headers['Cache-Control'],'private, no-store');
 assert.deepEqual((await f.request(f.route+'/transcription',{body:f.input})).result,{available:false});
 f.setUser(null);
 assert.equal((await f.request('/api/library/voice-transcription-capabilities',{requestHeaders:{}})).status,401);
 assert.equal((await f.request(f.route+'/transcription',{method:'POST',requestHeaders:{host:'localhost:3000',origin:'http://localhost:3000','content-type':'application/json'}})).status,401);
 f.setUser(other);assert.equal((await f.request(f.route+'/transcription',{body:f.input})).status,409);
});

test('configured transcription returns the exact final wording and caches completed work',async t=>{
 let calls=0;const f=await fixture(t,async()=>{calls++;return {text:'我想问，what is this?',provider:'doubao',model:'volc.seedasr.sauc.duration'};});await f.upload();
 assert.equal((await f.request('/api/library/voice-transcription-capabilities')).result.available,true);
 assert.equal((await f.request(f.route+'/transcription',{body:f.input,requestHeaders:{...f.headers,'x-reader-owner':undefined}})).status,409);
 const expected={available:true,text:'我想问，what is this?',provider:'doubao',model:'volc.seedasr.sauc.duration'};
 assert.deepEqual((await f.request(f.route+'/transcription',{body:f.input})).result,expected);
 assert.deepEqual((await f.request(f.route+'/transcription',{body:f.input})).result,expected);assert.equal(calls,1);
 f.setUser(other);assert.equal((await f.request(f.route+'/transcription',{body:f.input,requestHeaders:{...f.headers,'x-reader-owner':other.id}})).status,404);
});

test('account switch during recognition withholds text from the changed session',async t=>{
 let f;f=await fixture(t,async()=>{f.setUser(other);return {text:'original owner private words'};});await f.upload();
 const changed=await f.request(f.route+'/transcription',{body:f.input});assert.equal(changed.status,409);assert.equal(changed.headers['X-Reader-Session-Changed'],'1');assert.doesNotMatch(JSON.stringify(changed.result),/private words/);
 f.setUser(owner);assert.equal((await f.request(f.route+'/transcription',{body:f.input})).result.text,'original owner private words');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createHash,randomUUID} from 'node:crypto';
import {createPortal} from '../server/portal.mjs';
import {LIVE_VOICE_PRIVACY_REVISION} from '../server/account-privacy.mjs';

const owner={id:'asr-http-owner'},other={id:'asr-http-other'};
const sha=bytes=>createHash('sha256').update(bytes).digest('hex');
const livePrivacy='/api/account/live-voice-privacy';
const setLiveVoice=async(f,allowed,stateVersion)=>{
 if(stateVersion===undefined)stateVersion=(await f.request(livePrivacy)).result.stateVersion;
 return f.request(livePrivacy,{body:{revision:LIVE_VOICE_PRIVACY_REVISION,allowed,stateVersion}});
};
function wav(){const b=Buffer.alloc(48);b.write('RIFF');b.writeUInt32LE(40,4);b.write('WAVEfmt ',8);b.writeUInt32LE(16,16);b.writeUInt16LE(1,20);b.writeUInt16LE(1,22);b.writeUInt32LE(16000,24);b.writeUInt32LE(32000,28);b.writeUInt16LE(2,32);b.writeUInt16LE(16,34);b.write('data',36);b.writeUInt32LE(4,40);return b;}
async function fixture(t,voiceTranscriber,options={}){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-asr-http-'));let user=owner;
 const portal=await createPortal({dataDir:dir,catalogDir:null,env:{},authService:{userFor:async()=>user},translator:null,chatGenerator:null,companionGenerator:null,introductionGenerator:null,speechProvider:null,dialogueGenerator:null,guideGenerator:null,paddleProvider:null,voiceTranscriber,...options});
 t.after(async()=>{portal.liveVoice?.close();await portal.chat.close();await portal.audio?.close();await portal.ingestionRunner.close();await rm(dir,{recursive:true,force:true});});
 const headers={cookie:'marginalia_session=fixture','x-reader-owner':owner.id,'content-type':'application/json',host:'localhost:3000',origin:options.publicOrigin??'http://localhost:3000'};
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

test('live voice keeps one consented session, validates PCM and never exposes another session',async t=>{
 const base='/api/library/voice-transcription-live';
 let opened=0,closed=0;const audio=Buffer.alloc(6400,7),input={audio:audio.toString('base64'),final:false};
 const f=await fixture(t,null,{publicOrigin:'https://leafhour.test',liveVoiceTranscriber:()=>{opened++;return {
  append:async(pcm,isFinal)=>{assert.deepEqual(pcm,isFinal?Buffer.alloc(0):audio);return isFinal?'中文测试。':'中文';},
  cancel:()=>{closed++;},
 };}});
 assert.equal((await f.request(base,{body:{},requestHeaders:{...f.headers,origin:'https://other.test'}})).status,403);
 f.setUser(null);assert.equal((await f.request(base,{body:{}})).status,401);
 f.setUser(owner);
 assert.equal((await f.request(base,{body:{},requestHeaders:{...f.headers,'x-reader-owner':undefined}})).status,409);
 assert.equal((await f.request(base,{body:{}})).status,428);
 const privacy='/api/account/privacy',current=(await f.request(privacy)).result;
 const save=async(current,transcription)=>(await f.request(privacy,{body:{revision:current.revision,stateVersion:current.stateVersion,grants:{...current.grants,transcription}}})).result;
 assert.equal((await setLiveVoice(f,true)).status,428);
 const enabled=await save(current,true);
 assert.equal((await f.request(livePrivacy,{requestHeaders:{...f.headers,origin:undefined}})).status,403);
 assert.equal((await f.request(livePrivacy,{requestHeaders:{...f.headers,'x-reader-owner':undefined}})).status,409);
 const denied=await f.request(livePrivacy);
 assert.deepEqual(denied.result,{revision:LIVE_VOICE_PRIVACY_REVISION,allowed:false,stateVersion:enabled.stateVersion});
 assert.equal(denied.headers['Cache-Control'],'private, no-store');
 assert.equal((await f.request(base,{body:{}})).status,412);
 assert.equal(opened,0,'legacy consent does not admit live audio');
 assert.equal((await f.request(livePrivacy,{body:{revision:'stale',allowed:true,stateVersion:enabled.stateVersion}})).status,409);
 assert.equal((await f.request(livePrivacy,{body:{revision:LIVE_VOICE_PRIVACY_REVISION,allowed:true}})).status,400);
 const optedIn=(await setLiveVoice(f,true)).result;
 assert.deepEqual(optedIn,{revision:LIVE_VOICE_PRIVACY_REVISION,allowed:true,stateVersion:enabled.stateVersion+1});
 assert.equal((await f.request(privacy,{body:{revision:enabled.revision,stateVersion:enabled.stateVersion,grants:{...enabled.grants,speech:true}}})).status,409);
 const started=await f.request(base,{body:{}});
 assert.equal(started.status,200);assert.match(started.result.id,/^[a-f0-9-]{36}$/);
 assert.equal(opened,0,'starting the relay alone never opens Doubao');
 assert.equal((await f.request(base,{body:{}})).status,409);
 const route=base+'/'+started.result.id;
 assert.equal((await f.request(route+'/chunk',{body:input,requestHeaders:{...f.headers,cookie:'marginalia_session=other-session'}})).status,404);
 assert.equal((await f.request(route+'/chunk',{body:{audio:'AQ',final:false}})).status,400);
 assert.equal((await f.request(route+'/chunk',{body:{audio:'AQ==',final:false}})).status,400);
 assert.equal((await f.request(route+'/chunk',{body:{audio:'',final:false}})).status,400);
 assert.deepEqual((await f.request(route+'/chunk',{body:input})).result,{text:'中文',final:false,provider:'doubao',model:'volc.seedasr.sauc.duration'});
 assert.deepEqual((await f.request(route+'/chunk',{body:{audio:'',final:true}})).result,{text:'中文测试。',final:true,provider:'doubao',model:'volc.seedasr.sauc.duration'});
 assert.equal(opened,1);assert.equal(closed,1);
 assert.equal((await f.request(route+'/chunk',{body:input})).status,404);
 assert.equal((await f.request(route+'/cancel',{body:{}})).status,200);
 const newRoute=base+'/'+(await f.request(base,{body:{}})).result.id;
 assert.equal((await f.request(newRoute+'/chunk',{body:input})).status,200);
 const optedOut=(await setLiveVoice(f,false)).result;
 assert.equal(closed,2);
 assert.equal(optedOut.stateVersion,optedIn.stateVersion+1);
 assert.equal((await setLiveVoice(f,true,optedIn.stateVersion)).status,409);
 assert.deepEqual((await f.request(livePrivacy)).result,optedOut);
 assert.equal((await f.request(newRoute+'/chunk',{body:input})).status,412);
 assert.equal((await f.request(newRoute+'/cancel',{body:{}})).status,200);
 assert.equal((await f.request(privacy)).result.grants.transcription,true);
 await setLiveVoice(f,true);
 const lateRoute=base+'/'+(await f.request(base,{body:{}})).result.id;
 assert.equal((await f.request(lateRoute+'/chunk',{body:input})).status,200);
 const legacyRevoked=await save((await f.request(privacy)).result,false);
 assert.equal(closed,3);
 assert.equal((await f.request(lateRoute+'/chunk',{body:input})).status,428);
 const restored=await save(legacyRevoked,true);
 assert.deepEqual((await f.request(livePrivacy)).result,{revision:LIVE_VOICE_PRIVACY_REVISION,allowed:false,stateVersion:restored.stateVersion});
 assert.equal((await f.request(base,{body:{}})).status,412);
});

test('an unconfigured or nonpersistent runtime leaves the existing voice API available to clients',async t=>{
 const f=await fixture(t,async()=>({text:'original',provider:'doubao',model:'volc.seedasr.sauc.duration'}));
 assert.equal((await f.request('/api/library/voice-transcription-live',{body:{}})).status,503);
 assert.deepEqual((await f.request('/api/library/voice-transcription-capabilities')).result,{available:true});
});

test('live chunk cancellation fences simultaneous and late private text',async t=>{
 const base='/api/library/voice-transcription-live';
 const started=Promise.withResolvers(),result=Promise.withResolvers();
 const f=await fixture(t,null,{liveVoiceTranscriber:()=>({
  append:async()=>{started.resolve();return result.promise;},
  cancel:()=>{},
 })});
 const privacy='/api/account/privacy',current=(await f.request(privacy)).result;
 assert.equal((await f.request(privacy,{body:{revision:current.revision,stateVersion:current.stateVersion,grants:{...current.grants,transcription:true}}})).status,200);
 assert.equal((await setLiveVoice(f,true)).status,200);
 const route=base+'/'+(await f.request(base,{body:{}})).result.id;
 const body={audio:'AAAAAA==',final:false};
 const first=f.request(route+'/chunk',{body});
 await started.promise;
 assert.equal((await f.request(route+'/chunk',{body})).status,409);
 assert.equal((await f.request(route+'/cancel',{body:{}})).status,200);
 result.resolve('private placeholder');
 const late=await first;
 assert.equal(late.status,404);
 assert.doesNotMatch(JSON.stringify(late.result),/private placeholder/);
 assert.equal((await f.request(base,{body:{}})).status,200);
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

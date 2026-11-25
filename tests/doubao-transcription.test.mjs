import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {gzipSync,gunzipSync} from 'node:zlib';
import {WebSocket,WebSocketServer} from 'ws';

async function factory(){
 const module=await import('../server/doubao-transcription.mjs').catch(()=>null);
 assert.ok(module,'Doubao transcription provider must exist');return module.createDoubaoTranscriber;
}
function response(value,{last=false,gzip=true,sequence=true}={}){
 const payload=Buffer.from(JSON.stringify(value)),body=gzip?gzipSync(payload):payload;
 const packet=Buffer.alloc((sequence?12:8)+body.length);packet.set([0x11,0x90|(last?2:0)|(sequence?1:0),gzip?0x11:0x10,0]);let offset=4;
 if(sequence){packet.writeInt32BE(last?-2:1,offset);offset+=4;}packet.writeUInt32BE(body.length,offset);body.copy(packet,offset+4);return packet;
}
async function endpoint(t,handler){
 const server=new WebSocketServer({port:0,host:'127.0.0.1'});await once(server,'listening');
 t.after(async()=>{for(const client of server.clients)client.terminate();await new Promise(resolve=>server.close(resolve));});
 server.on('connection',handler);return 'ws://127.0.0.1:'+server.address().port;
}
const audio=Buffer.alloc(12800,7);
test('Doubao sends authenticated ASR2 binary packets and waits for final Chinese/English result',async t=>{
 const create=await factory();let headers,configuration;const chunks=[];
 const local=await endpoint(t,(socket,request)=>{headers=request.headers;socket.on('message',packet=>{
  const type=packet[1]>>4,flags=packet[1]&15;
  if(type===1){configuration=JSON.parse(gunzipSync(packet.subarray(8)));socket.send(response({result:{text:''}}));return;}
  assert.equal(type,2);assert.equal(packet[2],1);assert.equal(packet.readUInt32BE(4),packet.length-8);chunks.push(gunzipSync(packet.subarray(8)));
  if(flags&2){socket.send(response({result:{text:'intermediate should not escape'}}));setTimeout(()=>socket.send(response({result:{text:'你好。 Hello there.'}},{last:true})),10);}
 });});
 const transcribe=create({env:{DOUBAO_ASR_API_KEY:'synthetic-test-key'},connect:(url,options)=>{assert.equal(url,'wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_nostream');return new WebSocket(local,options);}});
 const value=await transcribe({audio,requestId:'11111111-1111-4111-8111-111111111111'});
 assert.deepEqual(value,{text:'你好。 Hello there.',provider:'doubao',model:'volc.seedasr.sauc.duration'});
 assert.equal(headers['x-api-key'],'synthetic-test-key');assert.equal(headers['x-api-resource-id'],'volc.seedasr.sauc.duration');assert.equal(headers['x-api-request-id'],'11111111-1111-4111-8111-111111111111');
 assert.deepEqual(configuration.audio,{format:'pcm',rate:16000,bits:16,channel:1});assert.equal(configuration.request.enable_ddc,false);assert.equal(configuration.request.enable_itn,false);assert.equal(configuration.request.model_name,'bigmodel');assert.equal(configuration.request.corpus,undefined);
 assert.deepEqual(Buffer.concat(chunks),audio);assert.equal(chunks.length,2);
});

test('unconfigured provider stays unavailable and does not reuse unrelated provider credentials',async()=>{
 const create=await factory();assert.equal(create({env:{ARK_API_KEY:'synthetic-unrelated-key',QWEN_API_KEY:'another'}}),null);
});

test('legacy ASR app ID and access token authenticate without sending its unused secret',async t=>{
 const create=await factory();let headers;
 const local=await endpoint(t,(socket,request)=>{headers=request.headers;socket.on('message',packet=>{
  if(packet[1]>>4===1)socket.send(response({result:{text:''}}));
  else if(packet[1]&2)socket.send(response({result:{text:'中文 English'}},{last:true}));
 });});
 const transcribe=create({env:{DOUBAO_ASR_APP_ID:'fixture-app',DOUBAO_ASR_ACCESS_TOKEN:'fixture-access',DOUBAO_ASR_SECRET_KEY:'unused-fixture-secret'},connect:(_url,options)=>new WebSocket(local,options)});
 assert.equal(typeof transcribe,'function');
 assert.equal((await transcribe({audio,requestId:'fixture-request'})).text,'中文 English');
 assert.equal(headers['x-api-app-key'],'fixture-app');assert.equal(headers['x-api-access-key'],'fixture-access');assert.equal(headers['x-api-key'],undefined);assert.doesNotMatch(JSON.stringify(headers),/unused-fixture-secret/);
 assert.equal(create({env:{DOUBAO_ASR_APP_ID:'fixture-app'}}),null);
});

test('provider close, error and malformed frames never expose partial text or provider details',async t=>{
 const create=await factory();
 for(const kind of ['close','error','malformed','oversized-gzip','timeout']){
  await t.test(kind,async t=>{
   const local=await endpoint(t,socket=>{socket.once('message',()=>{
    if(kind==='close'){socket.send(response({result:{text:'private partial'}}));socket.close();}
    if(kind==='error'){const bytes=Buffer.from('secret key and private transcript');const packet=Buffer.alloc(12+bytes.length);packet.set([0x11,0xf0,0x10,0]);packet.writeUInt32BE(45000001,4);packet.writeUInt32BE(bytes.length,8);bytes.copy(packet,12);socket.send(packet);}
    if(kind==='malformed')socket.send(Buffer.from([0x11,0x93,0x11,0]));
    if(kind==='oversized-gzip')socket.send(response({result:{text:'a'.repeat(2*1024*1024)}},{last:true}));
   });});
   const transcribe=create({env:{DOUBAO_ASR_API_KEY:'synthetic-test-key'},connect:(_url,options)=>new WebSocket(local,options),timeoutMs:100});
   await assert.rejects(transcribe({audio,requestId:'test-request'}),error=>error.status===502&&!/secret|private|synthetic-test-key/.test(error.message));
  });
 }
});

test('initialization must succeed before any audio is sent',async t=>{
 const create=await factory();let packets=0;
 const local=await endpoint(t,socket=>socket.on('message',()=>{packets++;}));
 const transcribe=create({env:{DOUBAO_ASR_API_KEY:'synthetic-test-key'},connect:(_url,options)=>new WebSocket(local,options),timeoutMs:50});
 await assert.rejects(transcribe({audio,requestId:'test-request'}),{status:502});assert.equal(packets,1);
});

test('live ASR returns interim Chinese before the final audio marker on one Doubao socket',async t=>{
 const {createDoubaoLiveTranscriber}=await import('../server/doubao-transcription.mjs');
 let client,config,count=0;const audioPackets=[];
 const local=await endpoint(t,(socket,request)=>{
  count++;
  assert.equal(request.headers['x-api-resource-id'],'volc.seedasr.sauc.duration');
  socket.on('message',bytes=>{
   if(bytes[1]>>4===1){config=JSON.parse(gunzipSync(bytes.subarray(8)));socket.send(response({}));return;}
   audioPackets.push({audio:gunzipSync(bytes.subarray(8)),last:!!(bytes[1]&2)});
   socket.send(response({result:{text:bytes[1]&2?'世界，你好。 Hello.':'世界，你好'}},{last:!!(bytes[1]&2)}));
  });
 });
 const live=createDoubaoLiveTranscriber({env:{DOUBAO_ASR_API_KEY:'fixture-key'},connect:(url,options)=>{
  assert.equal(url,'wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async');
  return client=new WebSocket(local,options);
 }});
 const stream=live({requestId:'fixture-id'});t.after(()=>stream.cancel());
 const firstPartial=new Promise(resolve=>client.on('message',bytes=>{
  if(JSON.parse(gunzipSync(bytes.subarray(12))).result?.text)resolve();
 }));
 assert.equal(await stream.append(audio.subarray(0,6400),false),'');
 await firstPartial;
 assert.equal(await stream.append(audio.subarray(6400),false),'世界，你好');
 assert.equal(await stream.append(Buffer.alloc(0),true),'世界，你好。 Hello.');
 assert.equal(count,1);
 assert.deepEqual(audioPackets.map(({audio,last})=>[audio.length,last]),[[6400,false],[6400,false],[0,true]]);
 assert.deepEqual(config.audio,{format:'pcm',rate:16000,bits:16,channel:1});
 assert.deepEqual(config.request,{model_name:'bigmodel',result_type:'full',enable_ddc:false,enable_itn:false,enable_punc:true});
});

test('live ASR does not send PCM when upstream rejects initialization',async t=>{
 const {createDoubaoLiveTranscriber}=await import('../server/doubao-transcription.mjs');
 let packets=0;
 const local=await endpoint(t,socket=>socket.on('message',bytes=>{
  packets++;
  assert.equal(bytes[1]>>4,1);
  socket.send(response({code:45000001}));
 }));
 const live=createDoubaoLiveTranscriber({env:{DOUBAO_ASR_API_KEY:'fixture-key'},connect:(_url,options)=>new WebSocket(local,options)});
 const stream=live({requestId:'fixture-id'});t.after(()=>stream.cancel());
 await assert.rejects(stream.append(audio.subarray(0,6400),false),{status:502});
 assert.equal(packets,1);
});

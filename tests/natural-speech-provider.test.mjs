import test from 'node:test';
import assert from 'node:assert/strict';
import {createNaturalSpeechProvider, createElevenLabsStreamingProvider} from '../server/natural-speech-provider.mjs';
import {mediaConfiguration} from '../server/media-config.mjs';
import {pcmWav} from './audio-fixture.mjs';

const mp3=Buffer.concat([Buffer.from('ID3'),Buffer.alloc(128)]);
const env={QWEN_API_KEY:'fixture-qwen',MINIMAX_API_KEY:'fixture-minimax',ELEVENLABS_API_KEY:'fixture-eleven'};
class Socket extends EventTarget {
 static instances=[];
 constructor(url){super();this.url=url;this.sent=[];Socket.instances.push(this);queueMicrotask(()=>this.dispatchEvent(new Event('open')));}
 send(value){this.sent.push(JSON.parse(value));if(this.sent.at(-1).close_socket)queueMicrotask(()=>{this.dispatchEvent(new MessageEvent('message',{data:JSON.stringify({audio:mp3.toString('base64')})}));this.dispatchEvent(new MessageEvent('message',{data:JSON.stringify({is_final:true})}));});}
 close(){this.closed=true;}
}
test('configured natural voices are advertised alongside unchanged Gemini defaults without exposing credentials',()=>{
 const c=mediaConfiguration(env).public;assert.equal(c.voices[0].id,'Sulafat');assert.equal(c.speechAvailable,true);
 assert.deepEqual(c.naturalVoices.map(v=>v.id),['natural-auto','natural-qwen','natural-minimax','natural-elevenlabs']);
 assert.equal(c.naturalVoices.find(v=>v.id==='natural-elevenlabs').model,'eleven_v4_turbo');
 assert.ok(c.naturalVoices.every(v=>c.voices.some(x=>x.id===v.id)));assert.ok(!JSON.stringify(c).includes('fixture-'));
 assert.deepEqual(mediaConfiguration({}).public.naturalVoices,[]);
});
test('router resolves language and server voice/model configuration into distinct non-secret cache identities',()=>{
 const provider=createNaturalSpeechProvider({env});
 const zh=provider.resolve({voice:'natural-auto',text:'慢慢读这一段。'}),en=provider.resolve({voice:'natural-auto',text:'Read this carefully.'});
 assert.equal(zh.provider,'qwen');assert.equal(en.provider,'elevenlabs');assert.equal(zh.providerVoice,'Cherry');assert.equal(en.model,'eleven_v4_turbo');
 assert.notEqual(zh.configFingerprint,en.configFingerprint);
 const different=createNaturalSpeechProvider({env:{...env,READER_NATURAL_QWEN_VOICE:'Serena'}}).resolve({voice:'natural-auto',text:'慢慢读这一段。'});
 assert.notEqual(different.configFingerprint,zh.configFingerprint);assert.ok(!JSON.stringify(zh).includes('fixture-'));
 assert.throws(()=>createNaturalSpeechProvider({env:{QWEN_API_KEY:'fixture'}}).resolve({voice:'natural-elevenlabs',text:'Read'}),{code:'provider_not_configured'});
 assert.equal(createNaturalSpeechProvider({env:{MINIMAX_API_KEY:'fixture'}}).resolve({voice:'natural-auto',text:'Read'}).provider,'minimax');
});
test('natural provider routes exact text to Qwen and records the actual model and voice',async()=>{
 const calls=[];const provider=createNaturalSpeechProvider({env,fetcher:async(url,options)=>{calls.push({url,options});return calls.length===1?Response.json({request_id:'q1',output:{audio:{url:'https://fixture.oss-cn-beijing.aliyuncs.com/audio.wav'}}}):new Response(pcmWav());}});
 const result=await provider.synthesize({turns:[{voice:'natural-auto',text:'慢慢读这一段。'}]});
 assert.equal(calls[0].options.redirect,'error');assert.equal(JSON.parse(calls[0].options.body).input.voice,'Cherry');assert.equal(JSON.parse(calls[0].options.body).input.text,'慢慢读这一段。');
 assert.equal(result.provider,'qwen');assert.equal(result.model,'qwen3-tts-flash');assert.equal(result.providerVoice,'Cherry');assert.deepEqual(result.bytes,pcmWav());
 await assert.rejects(provider.synthesize({turns:[{voice:'natural-qwen',text:'一'},{voice:'natural-qwen',text:'二'}]}),{code:'invalid_audio_request'});
});
test('Eleven v4 Turbo uses the official dialogue WebSocket with auth only in first message',async()=>{
 const provider=createElevenLabsStreamingProvider({env,WebSocketClass:Socket});
 const result=await provider.synthesizeTurn({text:'Read this carefully.',voiceId:'public-voice'}),socket=Socket.instances.at(-1);
 assert.match(socket.url,/\/v1\/text-to-dialogue\/stream-input\?model_id=eleven_v4_turbo/);assert.ok(!socket.url.includes('fixture-'));
 assert.deepEqual(socket.sent,[{voices:['public-voice'],xi_api_key:'fixture-eleven'},{inputs:[{text:'Read this carefully.',voice_id:'public-voice',new_turn:false}]},{close_socket:true}]);
 assert.deepEqual(result.bytes,mp3);assert.ok(socket.closed);
});
test('WebSocket cancellation closes transport and cannot return late audio',async()=>{
 class HeldSocket extends Socket {send(v){this.sent.push(JSON.parse(v));}}
 const controller=new AbortController(),provider=createElevenLabsStreamingProvider({env,WebSocketClass:HeldSocket});
 const pending=provider.synthesizeTurn({text:'Read',voiceId:'public-voice',signal:controller.signal});await new Promise(setImmediate);controller.abort();
 await assert.rejects(pending,{name:'AbortError'});assert.ok(Socket.instances.at(-1).closed);
});
test('Eleven errors stay sanitized and truncated streams never become ready audio',async()=>{
 class BadSocket extends Socket {send(v){this.sent.push(JSON.parse(v));if(this.sent.at(-1).close_socket)queueMicrotask(()=>this.dispatchEvent(new MessageEvent('message',{data:JSON.stringify({error:'fixture-eleven private response',code:'quota_exceeded'})})));}}
 await assert.rejects(createElevenLabsStreamingProvider({env,WebSocketClass:BadSocket}).synthesizeTurn({text:'Read',voiceId:'public-voice'}),e=>e.code==='insufficient_credits'&&!e.message.includes('fixture-'));
 class CutSocket extends Socket {send(v){this.sent.push(JSON.parse(v));if(this.sent.at(-1).close_socket)queueMicrotask(()=>this.dispatchEvent(new Event('close')));}}
 await assert.rejects(createElevenLabsStreamingProvider({env,WebSocketClass:CutSocket}).synthesizeTurn({text:'Read',voiceId:'public-voice'}),{code:'provider_unavailable'});
});
test('Gemini routes remain delegated and natural voice cannot be cast into legacy provider',async()=>{
 let input;const legacy={available:true,model:'legacy',synthesize:async x=>{input=x;return {bytes:pcmWav(),mimeType:'audio/wav'};}};
 const provider=createNaturalSpeechProvider({env:{},geminiProvider:legacy});const result=await provider.synthesize({turns:[{voice:'Sulafat',text:'Read'}]});assert.equal(input.turns[0].voice,'Sulafat');assert.equal(result.provider,'gemini');assert.equal(result.model,'legacy');
});
test('natural responses reject a non-audio body rather than publishing a valid digest for invalid audio',async()=>{
 let calls=0;const provider=createNaturalSpeechProvider({env,fetcher:async()=>++calls===1?Response.json({output:{audio:{url:'https://fixture.oss-cn-beijing.aliyuncs.com/audio.wav'}}}):new Response('provider error body')});
 await assert.rejects(provider.synthesize({turns:[{voice:'natural-qwen',text:'中文小样'}]}),{code:'invalid_audio'});
});

test('provider generation IDs cannot expose credential text in public session metadata',async()=>{
 let calls=0;const provider=createNaturalSpeechProvider({env,fetcher:async()=>++calls===1?Response.json({request_id:'fixture-qwen',output:{audio:{url:'https://fixture.oss-cn-beijing.aliyuncs.com/audio.wav'}}}):new Response(pcmWav())});
 const result=await provider.synthesize({turns:[{voice:'natural-qwen',text:'中文小样'}]});assert.equal(result.generationId,null);
});

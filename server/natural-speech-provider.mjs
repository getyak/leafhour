import {audioError,audioHash} from './audio-content.mjs';
import {createSpeechProvider} from './audio-provider.mjs';
import {createQwenProvider,createMiniMaxProvider,detectLanguage} from './narration-providers.mjs';
import {naturalSpeechConfiguration} from './natural-speech-config.mjs';
import {bookAudioDuration} from './book-audio-provider.mjs';
import {createSeedSpeechProvider,seedSpeechProvider} from './volcengine-seed-tts.mjs';

const maxBytes=4000000;
const mp3Valid=bytes=>bytes.length>=100&&(bytes.subarray(0,3).toString()==='ID3'||bytes[0]===0xff&&(bytes[1]&0xe0)===0xe0);
function validateNaturalAudio({bytes,mimeType}){
 if(!Buffer.isBuffer(bytes)||!bytes.length||bytes.length>maxBytes)throw audioError('自然声音文件无效。',502,'invalid_audio');
 if(mimeType==='audio/mpeg'&&mp3Valid(bytes))return;
 if(mimeType==='audio/wav'&&bytes.length>=44&&bytes.toString('ascii',0,4)==='RIFF'&&bytes.toString('ascii',8,12)==='WAVE'&&bytes.readUInt32LE(4)===bytes.length-8){
  let offset=12,format=false,data=false;while(offset+8<=bytes.length){const tag=bytes.toString('ascii',offset,offset+4),size=bytes.readUInt32LE(offset+4),start=offset+8;if(start+size>bytes.length)break;if(tag==='fmt '&&size>=16)format=true;if(tag==='data'&&size>0)data=true;offset=start+size+(size%2);}
  if(format&&data&&offset===bytes.length)return;
 }
 throw audioError('自然声音文件格式无效。',502,'invalid_audio');
}
const failure=(code='provider_unavailable')=>audioError(code==='insufficient_credits'?'ElevenLabs 额度不足。':code==='invalid_credentials'?'ElevenLabs 凭据无法使用。':'ElevenLabs 声音未能准备好，请稍后重试。',code==='insufficient_credits'?402:code==='invalid_credentials'?401:502,code);

// Official v4 Turbo transport: https://elevenlabs.io/docs/api-reference/text-to-dialogue/ttd-websocket
// Resolve only after the server's final message; closing early is an interrupted generation.
export function createElevenLabsStreamingProvider({env=process.env,WebSocketClass=globalThis.WebSocket}={}){
 const configuration=naturalSpeechConfiguration(env).elevenlabs,key=env.ELEVENLABS_API_KEY;
 return {available:!!key,provider:'elevenlabs',model:configuration.model,async synthesizeTurn({text,voiceId=configuration.voice,signal}){
  if(!key)throw audioError('ElevenLabs 尚未配置。',503,'provider_not_configured');
  if(typeof text!=='string'||!text.trim()||text.length>600||typeof voiceId!=='string'||!voiceId)throw audioError('朗读文字或声音无效。');
  if(!/^eleven_v[34](?:_[a-z0-9]+)*$/.test(configuration.model))throw audioError('当前 ElevenLabs 模型不支持对话声音连接。',503,'invalid_model');
  if(typeof WebSocketClass!=='function')throw audioError('当前运行环境不支持自然声音连接。',503,'not_configured');
  const combined=signal?AbortSignal.any([signal,AbortSignal.timeout(45000)]):AbortSignal.timeout(45000);combined.throwIfAborted();
  const url=new URL(configuration.endpoint);url.searchParams.set('model_id',configuration.model);url.searchParams.set('output_format','mp3_44100_128');
  return new Promise((resolve,reject)=>{
   let socket,done=false,total=0;const chunks=[];
   const clean=()=>{combined.removeEventListener('abort',onAbort);if(socket)for(const [name,handler] of [['open',onOpen],['message',onMessage],['error',onError],['close',onClose]])socket.removeEventListener(name,handler);try{socket?.close();}catch{}};
   const finish=(error,result)=>{if(done)return;done=true;clean();error?reject(error):resolve(result);};
   const onAbort=()=>finish(signal?.aborted?signal.reason:failure());
   const onOpen=()=>{if(combined.aborted)return onAbort();try{socket.send(JSON.stringify({voices:[voiceId],xi_api_key:key}));socket.send(JSON.stringify({inputs:[{text,voice_id:voiceId,new_turn:false}]}));socket.send(JSON.stringify({close_socket:true}));}catch{finish(failure());}};
   const onMessage=event=>{
    if(done||combined.aborted)return onAbort();
    try{
     if(typeof event.data!=='string'||event.data.length>maxBytes*2)throw failure('invalid_audio');
     const message=JSON.parse(event.data);
     if(message.error||message.type==='error'){
      const code=String(message.code||message.error?.code||'');
      return finish(failure(/quota|credit|payment/.test(code)?'insufficient_credits':/auth|credential|api_key/.test(code)?'invalid_credentials':'provider_error'));
     }
     if(message.audio){if(typeof message.audio!=='string'||! /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(message.audio))throw failure('invalid_audio');const bytes=Buffer.from(message.audio,'base64');total+=bytes.length;if(total>maxBytes)throw failure('invalid_audio');chunks.push(bytes);}
     if(message.is_final===true){const bytes=Buffer.concat(chunks);if(!mp3Valid(bytes))throw failure('invalid_audio');finish(null,{bytes,mimeType:'audio/mpeg',generationId:null});}
    }catch(error){finish(error?.status?error:failure('invalid_response'));}
   };
   const onError=()=>finish(failure());const onClose=()=>finish(failure());
   combined.addEventListener('abort',onAbort,{once:true});
   try{socket=new WebSocketClass(url.href);for(const [name,handler] of [['open',onOpen],['message',onMessage],['error',onError],['close',onClose]])socket.addEventListener(name,handler);}catch{finish(failure());}
  });
 }};
}

export function createNaturalSpeechResolver({env=process.env,seedAvailable,geminiModel}={}){
 const configuration=naturalSpeechConfiguration(env,{seedAvailable});
 return function resolve({voice,text}){
  if(!voice?.startsWith('natural-'))return {provider:'gemini',model:geminiModel};
  const automatic=configuration.seed.available?'seed':(detectLanguage(text)==='zh'?['minimax','qwen','elevenlabs']:['elevenlabs','qwen','minimax']).find(k=>configuration[k].available);
  const id=voice==='natural-auto'?automatic:voice.slice('natural-'.length);
  const selected=Object.hasOwn(configuration,id)?configuration[id]:null;
  if(!selected?.available)throw audioError('指定的自然声音服务未配置。',503,'provider_not_configured');
  const {model,voice:providerVoice}=selected;
  if(id==='seed')return {provider:seedSpeechProvider,model,providerVoice,configFingerprint:selected.configFingerprint};
  return {provider:id,model,providerVoice,configFingerprint:audioHash(['natural-speech-v1',id,model,providerVoice,selected.endpoint,id==='elevenlabs'?'mp3_44100_128':id==='minimax'?'mp3_24000':'wav',id==='qwen'?'Auto':''])};
 };
}

export function createNaturalSpeechProvider({env=process.env,fetcher=fetch,WebSocketClass=globalThis.WebSocket,geminiProvider=createSpeechProvider({env,fetcher})}={}){
 const configuration=naturalSpeechConfiguration(env);
 const providers={qwen:createQwenProvider({env,fetcher}),minimax:createMiniMaxProvider({env,fetcher}),elevenlabs:createElevenLabsStreamingProvider({env,WebSocketClass})};
 const seed=configuration.seed.available?createSeedSpeechProvider({env,fetcher,measureDuration:bookAudioDuration}):null;
 const resolve=createNaturalSpeechResolver({env,geminiModel:geminiProvider.model});
 return {available:geminiProvider.available||Object.values(configuration).some(c=>c.available),model:geminiProvider.model,cacheFingerprint:geminiProvider.cacheFingerprint,resolve,async synthesize(input){
  const {turns,signal,configFingerprint,provider,bookId,contentVersion,requestId}=input;
  if(!Array.isArray(turns)||!turns.length)throw audioError('朗读文字或声音无效。');
  const natural=turns.some(t=>t.voice?.startsWith('natural-'));
  if(!natural){const result=await geminiProvider.synthesize(input);return {...result,provider:'gemini',model:geminiProvider.model};}
  if(turns.length!==1||typeof turns[0].text!=='string'||!turns[0].text.trim()||turns[0].text.length>600||turns[0].instructions!==undefined)throw audioError('自然朗读只支持一段来源文字。');
  signal?.throwIfAborted();
  const selected=resolve(turns[0]),text=turns[0].text;
  if((provider===seedSpeechProvider||selected.provider===seedSpeechProvider)&&configFingerprint&&configFingerprint!==selected.configFingerprint)
   throw audioError('声音配置已变化，请重新选择。',409,'stale_source');
  const result=selected.provider===seedSpeechProvider
   ? await seed.synthesize({text,requestId,bookId,contentVersion,signal,configFingerprint,executionType:'speech'})
   : await providers[selected.provider].synthesizeTurn({text,voiceId:selected.providerVoice,signal});
  signal?.throwIfAborted();
  validateNaturalAudio(result);const keys=[env.QWEN_API_KEY,env.DASHSCOPE_API_KEY,env.MINIMAX_API_KEY,env.ELEVENLABS_API_KEY,env.LEAFHOUR_VOLCENGINE_SPEECH_API_KEY].filter(Boolean),id=result.generationId,generationId=typeof id==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(id)&&!keys.some(key=>id.includes(key))?id:null;return {...result,generationId,...selected};
 }};
}

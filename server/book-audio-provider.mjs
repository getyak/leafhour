import {createHash,randomUUID} from 'node:crypto';
import {createGoogleWaveNetBookAudio,googleWaveNetConfig,googleWaveNetProvider,googleWaveNetVoiceConfiguration} from './google-wavenet-book-audio.mjs';
import {recordProviderCall,recordProviderDispatch} from './provider-metering.mjs';
import {createSeedSpeechProvider,seedSpeechConfiguration,seedSpeechProvider} from './volcengine-seed-tts.mjs';

const invalid=()=>Object.assign(Error('声音文件格式或时长无效。'),{status:502,code:'invalid_audio'});
const maxBytes=4_000_000;
async function responseBytes(response,limit=maxBytes){
 if(Number(response.headers.get('content-length'))>limit)throw invalid();const parts=[];let size=0;
 if(response.body?.getReader){const reader=response.body.getReader();try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>limit){await reader.cancel();throw invalid();}parts.push(Buffer.from(value));}}finally{reader.releaseLock();}}
 else{const bytes=Buffer.from(await response.arrayBuffer());if(bytes.length>limit)throw invalid();parts.push(bytes);}return Buffer.concat(parts);
}

// Duration is measured from encoded frames/data, never inferred from text length.
export function bookAudioDuration({bytes,mimeType}){
 if(!Buffer.isBuffer(bytes)||!bytes.length||bytes.length>maxBytes)throw invalid();
 if(mimeType==='audio/wav'){
  if(bytes.length<44||bytes.toString('ascii',0,4)!=='RIFF'||bytes.toString('ascii',8,12)!=='WAVE'||bytes.readUInt32LE(4)!==bytes.length-8)throw invalid();
  let rate=0,size=0,at=12;
  while(at+8<=bytes.length){const tag=bytes.toString('ascii',at,at+4),n=bytes.readUInt32LE(at+4),start=at+8;if(start+n>bytes.length)throw invalid();if(tag==='fmt '&&n>=16){const format=bytes.readUInt16LE(start);if(![1,3].includes(format))throw invalid();rate=bytes.readUInt32LE(start+8);}if(tag==='data')size+=n;at=start+n+(n%2);}
  if(!rate||!size||at!==bytes.length)throw invalid();return size/rate;
 }
 if(mimeType!=='audio/mpeg')throw invalid();
 let at=0,seconds=0,frames=0;
 if(bytes.toString('ascii',0,3)==='ID3'){
  if(bytes.length<10||[...bytes.subarray(6,10)].some(n=>n&0x80))throw invalid();
  at=10+(bytes[6]<<21)+(bytes[7]<<14)+(bytes[8]<<7)+bytes[9]+(bytes[5]&0x10?10:0);
 }
 while(at<bytes.length){
  if(bytes.length-at===128&&bytes.toString('ascii',at,at+3)==='TAG'){at+=128;break;}
  if(at+4>bytes.length||bytes[at]!==0xff||(bytes[at+1]&0xe0)!==0xe0)throw invalid();
  const version=(bytes[at+1]>>3)&3,layer=(bytes[at+1]>>1)&3,bitrateIndex=bytes[at+2]>>4,rateIndex=(bytes[at+2]>>2)&3,padding=(bytes[at+2]>>1)&1;
  if(version===1||layer!==1||bitrateIndex===0||bitrateIndex===15||rateIndex===3)throw invalid();
  const bitrate=(version===3?[0,32,40,48,56,64,80,96,112,128,160,192,224,256,320]:[0,8,16,24,32,40,48,56,64,80,96,112,128,144,160])[bitrateIndex]*1000;
  const sampleRate=[44100,48000,32000][rateIndex]/(version===3?1:version===2?2:4),samples=version===3?1152:576,length=Math.floor((version===3?144:72)*bitrate/sampleRate)+padding;
  if(at+length>bytes.length||length<4)throw invalid();seconds+=samples/sampleRate;frames++;at+=length;
 }
 if(!frames||!Number.isFinite(seconds)||seconds<=0)throw invalid();return seconds;
}

// Long-form book narration is deliberately independent of the real-time voice.
// Official HTTP contract: https://elevenlabs.io/docs/api-reference/text-to-speech/convert
export function bookAudioConfiguration(env=process.env){
 const provider=env.READER_BOOK_AUDIO_PROVIDER||'elevenlabs';
 if(provider===googleWaveNetProvider)return {...googleWaveNetConfig,configurationForLanguage:googleWaveNetVoiceConfiguration(env)};
 if(provider===seedSpeechProvider)return seedSpeechConfiguration(env);
 if(provider!=='elevenlabs')throw Error('READER_BOOK_AUDIO_PROVIDER must be elevenlabs, google-wavenet, or '+seedSpeechProvider);
 const model=env.READER_BOOK_AUDIO_MODEL||'eleven_v4',voice=env.READER_BOOK_AUDIO_VOICE||env.READER_NATURAL_ELEVENLABS_VOICE||'JBFqnCBsd6RMkjVDRZzb',outputFormat='mp3_44100_128';
 const configFingerprint=createHash('sha256').update(JSON.stringify(['book-audio-http-v1','elevenlabs',model,voice,outputFormat,'provider-default-settings'])).digest('hex');
 return {provider:'elevenlabs',model,voice,outputFormat,configFingerprint};
}
export function createBookAudioProvider({env=process.env,fetcher=globalThis.fetch,getGoogleAccessToken}={}){
 const config=bookAudioConfiguration(env);
 if(config.provider===googleWaveNetProvider)return createGoogleWaveNetBookAudio({
  env,fetcher,getAccessToken:getGoogleAccessToken,readResponseBytes:responseBytes,measureDuration:bookAudioDuration
 });
 if(config.provider===seedSpeechProvider)return createSeedSpeechProvider({env,fetcher,measureDuration:bookAudioDuration});
 const key=env.ELEVENLABS_API_KEY,{model,voice,outputFormat,configFingerprint}=config;
 const failure=(code,status,submissionState)=>Object.assign(Error(code==='insufficient_credits'?'朗读制作额度不足。':code==='invalid_credentials'?'朗读服务凭据无法使用。':'这次声音制作未能确认，请稍后核对。'),{code,status,submissionState});
 const receipt=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(value)&&!value.includes(key)?value:null;
 async function reconcile({text,submittedAt,providerRequestId,signal}){
  const submitted=Date.parse(submittedAt);
  if(!key)throw failure('provider_not_configured',503,'rejected');
  if(typeof text!=='string'||!text.trim()||text.length>1200||!Number.isFinite(submitted)||providerRequestId!==undefined&&providerRequestId!==null&&!receipt(providerRequestId))return null;
  signal?.throwIfAborted();const combined=signal?AbortSignal.any([signal,AbortSignal.timeout(60000)]):AbortSignal.timeout(60000),after=Math.max(0,Math.floor(submitted/1000)-10),before=Math.floor(submitted/1000)+300,matches=[],seen=new Set();let cursor=null,complete=false;
  // Official history search is fuzzy. Use only a short prefix for the query,
  // then compare the complete original block and all receipt identity fields.
  for(let page=0;page<10;page++){
   const url=new URL('https://api.elevenlabs.io/v1/history');for(const [k,v] of Object.entries({source:'TTS',model_id:model,voice_id:voice,date_after_unix:after,date_before_unix:before,search:text.slice(0,80),page_size:100}))url.searchParams.set(k,String(v));if(cursor)url.searchParams.set('start_after_history_item_id',cursor);
   const response=await fetcher(url.href,{method:'GET',headers:{'xi-api-key':key,Accept:'application/json'},signal:combined});if(!response.ok)throw failure('reconciliation_unavailable',502,'unknown');
   let body;try{body=JSON.parse((await responseBytes(response,2_000_000)).toString('utf8'));}catch{throw failure('reconciliation_unavailable',502,'unknown');}
   if(!Array.isArray(body.history)||typeof body.has_more!=='boolean'||body.history.length>1000)return null;
   for(const item of body.history){
    let spoken=item?.text,selectedVoice=item?.voice_id;
    if(item?.dialogue!==undefined&&item.dialogue!==null){if(!Array.isArray(item.dialogue)||item.dialogue.length!==1)continue;const turn=item.dialogue[0];if(spoken!==null&&spoken!==undefined&&spoken!==turn?.text||selectedVoice!==null&&selectedVoice!==undefined&&selectedVoice!==turn?.voice_id)continue;spoken=turn?.text;selectedVoice=turn?.voice_id;}
    if(spoken!==text||selectedVoice!==voice||item.model_id!==model||item.source!=='TTS'||!Number.isInteger(item.date_unix)||item.date_unix<after||item.date_unix>=before||!receipt(item.history_item_id)||providerRequestId&&item.request_id!==providerRequestId)continue;
    if(!matches.some(row=>row.history_item_id===item.history_item_id))matches.push(item);if(matches.length>1)return null;
   }
   if(!body.has_more){complete=true;break;}if(!receipt(body.last_history_item_id)||seen.has(body.last_history_item_id))return null;cursor=body.last_history_item_id;seen.add(cursor);
  }
  if(!complete||matches.length!==1)return null;const match=matches[0],response=await fetcher('https://api.elevenlabs.io/v1/history/'+encodeURIComponent(match.history_item_id)+'/audio',{method:'GET',headers:{'xi-api-key':key,Accept:'audio/mpeg'},signal:combined});
  if(!response.ok)throw failure('reconciliation_unavailable',502,'unknown');const bytes=await responseBytes(response),mimeType=response.headers.get('content-type')?.split(';')[0];if(mimeType!=='audio/mpeg')throw invalid();const durationSeconds=bookAudioDuration({bytes,mimeType});
  return {bytes,mimeType,durationSeconds,generationId:receipt(match.request_id)||match.history_item_id,historyItemId:match.history_item_id,provider:'elevenlabs',model,providerVoice:voice,configFingerprint};
 }
 return {available:!!key,provider:'elevenlabs',model,voice,outputFormat,configFingerprint,reconcile,async synthesize({text,requestId,signal,configFingerprint:expectedFingerprint}){
  if(expectedFingerprint&&expectedFingerprint!==configFingerprint)throw failure('configuration_changed',409,'rejected');
  if(!key)throw failure('provider_not_configured',503,'rejected');
  if(typeof text!=='string'||!text.trim()||text.length>1200||typeof voice!=='string'||!voice||voice.length>256||typeof model!=='string'||!model||model.length>256)throw Object.assign(Error('朗读文字或声音配置无效。'),{status:400,code:'invalid_audio_request',submissionState:'rejected'});
  signal?.throwIfAborted();const combined=signal?AbortSignal.any([signal,AbortSignal.timeout(60000)]):AbortSignal.timeout(60000);
  const meter={id:typeof requestId==='string'&&/^[a-zA-Z0-9_.:@/-]{1,160}$/.test(requestId)?requestId:randomUUID(),provider:'elevenlabs',model,startedAt:new Date().toISOString()};
  try{await recordProviderDispatch(meter);}catch(error){throw Object.assign(error,{submissionState:'rejected'});}
  let response;
  try{response=await fetcher('https://api.elevenlabs.io/v1/text-to-speech/'+encodeURIComponent(voice)+'?output_format='+outputFormat,{method:'POST',headers:{'xi-api-key':key,'Content-Type':'application/json',Accept:'audio/mpeg'},body:JSON.stringify({text,model_id:model}),signal:combined});}
  catch{throw failure('provider_unknown',502,'unknown');}
  const providerRequestId=receipt(response.headers.get('request-id'));
  if(!response.ok){
   let providerStatus=null;
   if([401,403].includes(response.status))try{providerStatus=JSON.parse((await responseBytes(response,16384)).toString('utf8'))?.detail?.status;}catch{}
   // ElevenLabs also returns HTTP 401 for exhausted credits. Only the known
   // code is inspected; account details and response text never reach the UI.
   const rejected=response.status>=400&&response.status<500,code=response.status===402||[401,403].includes(response.status)&&providerStatus==='quota_exceeded'?'insufficient_credits':[401,403].includes(response.status)?'invalid_credentials':response.status===429?'rate_limited':'provider_error';
   if(rejected)await recordProviderCall({...meter,status:'failed',finishedAt:new Date().toISOString()});
   throw Object.assign(failure(code,code==='insufficient_credits'?402:response.status===429?429:502,rejected?'rejected':'unknown'),{providerRequestId});
  }
  try{
   const length=Number(response.headers.get('content-length'));if(length>maxBytes)throw invalid();
   const chunks=[];let size=0;
   if(response.body?.getReader){const reader=response.body.getReader();try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>maxBytes){await reader.cancel();throw invalid();}chunks.push(Buffer.from(value));}}finally{reader.releaseLock();}}
   else {const chunk=Buffer.from(await response.arrayBuffer());size=chunk.length;chunks.push(chunk);}
   const bytes=Buffer.concat(chunks),mimeType='audio/mpeg';if(response.headers.get('content-type')?.split(';')[0]!=='audio/mpeg')throw invalid();const durationSeconds=bookAudioDuration({bytes,mimeType});
   const generationId=providerRequestId;
   const characterHeader=response.headers.get('character-cost'),characterCost=characterHeader!==null&&/^\d+$/.test(characterHeader)&&Number.isSafeInteger(Number(characterHeader))?Number(characterHeader):null;
   await recordProviderCall({...meter,status:'completed',finishedAt:new Date().toISOString()});return {bytes,mimeType,durationSeconds,generationId,characterCost,provider:'elevenlabs',model,providerVoice:voice,configFingerprint};
  }catch(error){if(error.code==='invalid_audio')throw Object.assign(error,{submissionState:'unknown',providerRequestId});throw Object.assign(failure('provider_unknown',502,'unknown'),{providerRequestId});}
 }};
}

import {createHash,randomUUID} from 'node:crypto';
import {executionAuthority} from '../packages/domain/execution-authority.mjs';
import {recordProviderCall,recordProviderDispatch} from './provider-metering.mjs';
import {seedSpeechModel as model,seedSpeechProvider} from '../packages/contracts/execution.mjs';

export {seedSpeechProvider};
export const seedNaturalVoice='natural-seed';
const defaultVoice='multi_female_tuanzi_v3_uranus_bigtts';
// https://docs.volcengine.com/docs/doubao-voice/seed-tts-3-0-http-streaming
const endpoint='https://voice.cn-beijing.volces.com/api/v3/text-to-speech/';
const outputFormat='mp3_24000_64';
const outputSettings=Object.freeze({format:'mp3',sample_rate:24000,bit_rate:64000});
const maxAudioBytes=4_000_000,maxStreamBytes=6_000_000;
const failure=(code,status,submissionState,providerRequestId)=>Object.assign(
 Error(submissionState==='unknown'?'这次声音制作未能确认，请稍后核对。':'豆包朗读未能开始。'),
 {code,status,submissionState,...(providerRequestId?{providerRequestId}:{})}
);
const responseError=()=>failure('invalid_audio',502,'unknown');

function sourceTimings(text,words,duration){
 const characters=value=>[...value.matchAll(/[\p{L}\p{N}\p{M}]/gu)];
 const source=characters(text),timings=[];
 let index=0;
 for(const word of words){
  if(typeof word?.word!=='string')return [];
  const letters=characters(word.word);
  if(!letters.length)continue;
  const {startTime,endTime}=word;
  if(!Number.isFinite(startTime)||!Number.isFinite(endTime)||startTime<0||endTime<=startTime||
     endTime>duration+0.05||startTime<(timings.at(-1)?.startTime??0))return [];
  const matched=source.slice(index,index+letters.length);
  // Numbers and other normalized words can differ from the source. Only
  // retain a map when the spoken letters can be verified in source order.
  if(matched.length!==letters.length||matched.some((letter,i)=>letter[0].toLowerCase()!==letters[i][0].toLowerCase()))return [];
  const last=matched.at(-1);
  timings.push({start:matched[0].index,end:last.index+last[0].length,startTime,endTime});
  index+=matched.length;
 }
 return index===source.length?timings:[];
}

export function seedSpeechConfiguration(env){
 const voice=env.LEAFHOUR_VOLCENGINE_SPEECH_VOICE||defaultVoice;
 if(!/^[A-Za-z0-9_-]{1,200}$/.test(voice))throw Error('LEAFHOUR_VOLCENGINE_SPEECH_VOICE must be a Volcengine voice ID');
 const configFingerprint=createHash('sha256').update(JSON.stringify(['volcengine-seed-http-v1',endpoint,model,voice,'auto',outputSettings,false])).digest('hex');
 return {provider:seedSpeechProvider,model,voice,outputFormat,configFingerprint};
}

async function readSeedAudio(response,signal,subtitles){
 const contentType=response.headers.get('content-type')?.split(';')[0].trim().toLowerCase();
 if(contentType!=='text/plain'||!response.body||Number(response.headers.get('content-length'))>maxStreamBytes){
  void response.body?.cancel().catch(()=>{});
  throw responseError();
 }
 const reader=response.body.getReader(),decoder=new TextDecoder('utf-8',{fatal:true}),audio=[],words=[];
 let pending='',received=0,decoded=0,ready=false;
 const result=()=>({bytes:Buffer.concat(audio,decoded),words});
 const cancel=()=>{void reader.cancel().catch(()=>{});};
 function handleLine(line){
  if(!line.trim())return false;
  const event=JSON.parse(line);
  switch(event?.event){
   case 'ready':
    if(ready||typeof event.session_id!=='string'||!event.session_id)throw responseError();
    ready=true;
    return false;
   case 'audio': {
    if(!ready||typeof event.audio!=='string'||!event.audio)throw responseError();
    const bytes=Buffer.from(event.audio,'base64');
    decoded+=bytes.length;
    if(!bytes.length||decoded>maxAudioBytes||bytes.toString('base64')!==event.audio)throw responseError();
    audio.push(bytes);
    return false;
   }
   case 'alignment':
    if(!ready||!subtitles)throw responseError();
    if(Array.isArray(event.words)&&words.length+event.words.length<=2400)words.push(...event.words);
    return false;
   case 'final':
    if(!ready||!decoded||event.is_final!==true||event.reason!=='TTS_STREAM_FINAL_REASON_CLOSED')throw responseError();
    return true;
   default:
    throw responseError();
  }
 }
 signal.addEventListener('abort',cancel,{once:true});
 try{
  signal.throwIfAborted();
  for(;;){
   const {value,done}=await reader.read();
   signal.throwIfAborted();
   if(done){
    if(handleLine(pending+decoder.decode()))return result();
    throw responseError();
   }
   received+=value.byteLength;
   if(received>maxStreamBytes)throw responseError();
   const lines=decoder.decode(value,{stream:true}).split('\n');
   const tail=lines.pop();
   if(!lines.length){pending+=tail;continue;}
   lines[0]=pending+lines[0];
   pending=tail;
   for(const line of lines)if(handleLine(line))return result();
  }
 }finally{
  signal.removeEventListener('abort',cancel);
  cancel();
  reader.releaseLock();
 }
}

export function createSeedSpeechProvider({env,fetcher,measureDuration}){
 const config=seedSpeechConfiguration(env),key=env.LEAFHOUR_VOLCENGINE_SPEECH_API_KEY?.trim();
 const available=env.READER_BOOK_AUDIO_PROVIDER===seedSpeechProvider&&!!key;
 return {...config,available,async synthesize({text,requestId,signal,configFingerprint,bookId,contentVersion,language,editionId,executionType='book-speech'}){
  if(!available)throw failure('provider_not_configured',503,'rejected');
  if(configFingerprint&&configFingerprint!==config.configFingerprint)throw failure('configuration_changed',409,'rejected');
  if(typeof text!=='string'||!text.trim()||text.length>1200)throw failure('invalid_audio_request',400,'rejected');
  const subtitles=!!editionId&&/^(en|zh)(-|$)/i.test(language||'')&&
    !/[^\p{Script=Han}\p{Script=Latin}\p{Script=Common}\p{Script=Inherited}]/u.test(text);

  const timeout=AbortSignal.timeout(60000),combined=signal?AbortSignal.any([signal,timeout]):timeout;
  const authorize=async()=>{
   const authority=executionAuthority();
   if(combined.aborted)throw failure('cancelled',409,'rejected');
   try{
    if(authority?.authorize&&!(await authority.authorize({type:executionType,bookId,contentVersion})))throw failure('authority_revoked',403,'rejected');
   }catch(error){throw Object.assign(error,{submissionState:'rejected'});}
   if(combined.aborted)throw failure('cancelled',409,'rejected');
  };
  const providerRequestId=randomUUID();
  const meter={providerRequestId,id:typeof requestId==='string'&&/^[A-Za-z0-9_.:@/-]{1,160}$/.test(requestId)?requestId:providerRequestId,provider:config.provider,model:config.model,startedAt:new Date().toISOString()};
  const finish=status=>recordProviderCall({...meter,status,finishedAt:new Date().toISOString()});
  await authorize();
  try{await recordProviderDispatch(meter);}catch(error){throw Object.assign(error,{submissionState:'rejected'});}
  try{await authorize();}catch(error){
   await finish('failed');
   throw error;
  }

  let response;
  try{
   response=await fetcher(endpoint+encodeURIComponent(config.voice)+'/streaming',{
    method:'POST',redirect:'error',signal:combined,
    headers:{'X-Api-Key':key,'X-Request-Id':providerRequestId,'Content-Type':'application/json',Accept:'text/plain'},
    body:JSON.stringify({text,model_id:config.model,language_code:'auto',output_format:outputSettings,enable_subtitle:subtitles})
   });
  }catch{throw failure('provider_unknown',502,'unknown',providerRequestId);}
  if(response.status!==200){
   void response.body?.cancel().catch(()=>{});
   const rejects=[400,401,402,403,404,413,415,422,429].includes(response.status);
   if(!rejects)throw failure('provider_unknown',502,'unknown',providerRequestId);
   const code=response.status===429?'rate_limited':response.status===402?'insufficient_credits':[401,403].includes(response.status)?'invalid_credentials':'provider_error';
   await finish('failed');
   throw failure(code,response.status===429?429:response.status===402?402:502,'rejected',providerRequestId);
  }

  try{
   const {bytes,words}=await readSeedAudio(response,combined,subtitles),mimeType='audio/mpeg';
   const durationSeconds=measureDuration({bytes,mimeType});
   const timings=sourceTimings(text,words,durationSeconds);
   combined.throwIfAborted();
   await finish('completed');
   return {bytes,mimeType,durationSeconds,...(timings.length?{timings}:{}),generationId:providerRequestId,provider:config.provider,model:config.model,providerVoice:config.voice,configFingerprint:config.configFingerprint};
  }catch(error){
   throw failure(error.code==='invalid_audio'?'invalid_audio':'provider_unknown',502,'unknown',providerRequestId);
  }
 }};
}

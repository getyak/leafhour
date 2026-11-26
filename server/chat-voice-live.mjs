import {createHash,randomUUID} from 'node:crypto';
import {DOUBAO_ASR_MODEL} from './doubao-transcription.mjs';

const chunkBytes=32000,totalBytes=95*32000,maxSessions=32;
export const LIVE_VOICE_BODY_LIMIT=4*Math.ceil(chunkBytes/3)+128;
const root='/api/library/voice-transcription-live';
export function matchLiveVoiceRoute(path){
 if(path===root)return {action:'start'};
 const match=path.match(/^\/api\/library\/voice-transcription-live\/([a-f0-9-]{36})\/(chunk|cancel)$/);
 if(match)return {id:match[1],action:match[2]};
 return null;
}
const fail=(message,status)=>Object.assign(Error(message),{status});
const notFound=()=>fail('这次实时语音识别已结束，原录音仍保留。',404);
const unavailable=()=>fail('实时语音识别暂不可用。',503);
const validObject=input=>input!==null&&typeof input==='object'&&!Array.isArray(input);
function chunk(input){
 if(!validObject(input)||Object.keys(input).length!==2||typeof input.final!=='boolean'||typeof input.audio!=='string'||
    input.audio.length>4*Math.ceil(chunkBytes/3))throw fail('实时语音分段格式不正确。',400);
 const audio=Buffer.from(input.audio,'base64');
 if(audio.toString('base64')!==input.audio||audio.length>chunkBytes||audio.length%2||!input.final&&!audio.length){
  throw fail('实时语音分段格式不正确。',400);
 }
 return audio;
}
const empty=input=>{if(!validObject(input)||Object.keys(input).length)throw fail('实时语音请求格式不正确。',400);};
const sessionKey=token=>createHash('sha256').update(token).digest('hex');

/** A single hosted process owns bounded streams. Audio and text never enter storage. */
export function createChatVoiceLive({transcriber,idleMs=12000,finalMs=15000,lifetimeMs=110000}={}){
 const streams=new Map(),owners=new Map();
 let stopped=false;
 function retire(row){
  if(streams.get(row.id)!==row)return;
  streams.delete(row.id);owners.delete(row.ownerId);
  clearTimeout(row.idle);clearTimeout(row.lifetime);
  row.stream?.cancel();
 }
 function deadline(row,ms){
  clearTimeout(row.idle);
  row.idle=setTimeout(()=>retire(row),ms).unref();
 }
 function owned(ownerId,token,id){
  const row=streams.get(id);
  return row?.ownerId===ownerId&&row.sessionKey===sessionKey(token)?row:null;
 }
 function cancel(ownerId,token,id){
  const row=owned(ownerId,token,id);
  if(row)retire(row);
 }
 function cancelSession(token){
  if(!token)return;
  const key=sessionKey(token);
  for(const row of streams.values())if(row.sessionKey===key)retire(row);
 }
 function cancelOwner(ownerId){
  const row=owners.get(ownerId);
  if(row)retire(row);
 }
 function start(ownerId,token,input){
  empty(input);
  if(!transcriber||stopped)throw unavailable();
  if(owners.has(ownerId))throw fail('这次语音仍在实时识别。',409);
  if(streams.size>=maxSessions)throw unavailable();
  const id=randomUUID(),row={id,ownerId,sessionKey:sessionKey(token),bytes:0,busy:false};
  streams.set(id,row);owners.set(ownerId,row);
  deadline(row,idleMs);row.lifetime=setTimeout(()=>retire(row),lifetimeMs).unref();
  return {id};
 }
 async function append(ownerId,token,id,input){
  const row=owned(ownerId,token,id);
  if(!row)throw notFound();
  if(row.busy)throw fail('请等待上一段实时语音处理完成。',409);
  const audio=chunk(input),final=input.final;
  if(row.bytes+audio.length>totalBytes){retire(row);throw fail('这段实时录音已达到时长上限。',413);}
  if(!row.bytes&&!audio.length){retire(row);return {text:'',final:true,provider:'doubao',model:DOUBAO_ASR_MODEL};}
  row.bytes+=audio.length;row.busy=true;
  deadline(row,final?finalMs:idleMs);
  try{
   row.stream??=transcriber({requestId:row.id});
   const text=await row.stream.append(audio,final);
   if(streams.get(id)!==row)throw notFound();
   if(!final)deadline(row,idleMs);
   return {text,final,provider:'doubao',model:DOUBAO_ASR_MODEL};
  }catch(error){
   retire(row);
   throw error;
  }finally{
   if(final)retire(row);
   else row.busy=false;
  }
 }
 function close(){stopped=true;for(const row of streams.values())retire(row);}
 return {start,append,cancel,cancelOwner,cancelSession,close};
}

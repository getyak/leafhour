import {gzipSync,gunzipSync} from 'node:zlib';
import {WebSocket} from 'ws';

export const DOUBAO_ASR_MODEL='volc.seedasr.sauc.duration';
const ENDPOINT='wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_nostream';
const LIVE_ENDPOINT='wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async';
const MAX_RESPONSE_BYTES=1024*1024,CHUNK_BYTES=6400;
const failure=()=>Object.assign(Error('语音识别未能确认完成，原录音仍保留，请勿重复提交这次识别'),{status:502});

function packet(type,payload,{json=false,last=false}={}){
 const body=gzipSync(json?Buffer.from(JSON.stringify(payload)):payload),bytes=Buffer.alloc(8+body.length);
 bytes.set([0x11,(type<<4)|(last?2:0),json?0x11:0x01,0]);bytes.writeUInt32BE(body.length,4);body.copy(bytes,8);return bytes;
}

function response(bytes){
 if(bytes.length<8||bytes.length>MAX_RESPONSE_BYTES||bytes[0]>>4!==1)throw failure();
 const headerBytes=(bytes[0]&15)*4,type=bytes[1]>>4,flags=bytes[1]&15,serialization=bytes[2]>>4,compression=bytes[2]&15;
 if(headerBytes<4||headerBytes>bytes.length-4||flags>3||![0,1].includes(compression))throw failure();
 // Error messages can contain credentials or recognized words: never surface them.
 if(type===15)throw failure();
 if(type!==9||serialization!==1)throw failure();
 let offset=headerBytes;
 if(flags&1){if(bytes.length<offset+8)throw failure();offset+=4;}
 if(bytes.length<offset+4)throw failure();
 const size=bytes.readUInt32BE(offset);offset+=4;
 if(size!==bytes.length-offset)throw failure();
 const payload=compression?gunzipSync(bytes.subarray(offset),{maxOutputLength:MAX_RESPONSE_BYTES}):bytes.subarray(offset);
 const value=JSON.parse(payload.toString('utf8'));
 if(!value||typeof value!=='object'||Array.isArray(value)||value.code!==undefined&&value.code!==20000000)throw failure();
 return {value,last:!!(flags&2)||value.is_last_package===true};
}

function credentials(env){
 const apiKey=env.DOUBAO_ASR_API_KEY?.trim(),appId=env.DOUBAO_ASR_APP_ID?.trim(),accessToken=env.DOUBAO_ASR_ACCESS_TOKEN?.trim();
 if(!apiKey&&!(appId&&accessToken))return null;
 return apiKey?{'X-Api-Key':apiKey}:{'X-Api-App-Key':appId,'X-Api-Access-Key':accessToken};
}

function options(authentication,requestId,timeoutMs){
 return {headers:{...authentication,'X-Api-Resource-Id':DOUBAO_ASR_MODEL,'X-Api-Request-Id':requestId},handshakeTimeout:Math.min(timeoutMs,10000),maxPayload:MAX_RESPONSE_BYTES,perMessageDeflate:false,followRedirects:false};
}

function configuration(requestId){
 return packet(1,{user:{uid:requestId},audio:{format:'pcm',rate:16000,bits:16,channel:1},request:{model_name:'bigmodel',result_type:'full',enable_ddc:false,enable_itn:false,enable_punc:true}},{json:true});
}

/** Server-only credentials. Sends only this recording's PCM, without chat context. */
export function createDoubaoTranscriber({env=process.env,connect=(url,options)=>new WebSocket(url,options),timeoutMs=45000}={}){
 const authentication=credentials(env);
 if(!authentication)return null;
 return async({audio,requestId})=>new Promise((resolve,reject)=>{
  let socket,settled=false,initialized=false,audioSent=false;
  const finish=(error,value)=>{
   if(settled)return;settled=true;clearTimeout(timer);
   // Keep the error listener until the transport closes, including handshake errors.
   if(socket)socket.terminate();
   if(error)reject(failure());else resolve(value);
  };
  const timer=setTimeout(()=>finish(failure()),timeoutMs);
  try{
   socket=connect(ENDPOINT,options(authentication,requestId,timeoutMs));
   const send=bytes=>{if(!settled)socket.send(bytes,{binary:true},error=>{if(error)finish(error);});};
   socket.on('error',()=>finish(failure()));
   socket.on('close',()=>finish(failure()));
   socket.on('open',()=>send(configuration(requestId)));
   socket.on('message',(bytes,isBinary)=>{
    if(settled)return;
    try{
     if(!isBinary)throw failure();
     const decoded=response(Buffer.from(bytes));
     if(!initialized){
      if(decoded.last)throw failure();
      initialized=true;
      for(let offset=0;offset<audio.length;offset+=CHUNK_BYTES)send(packet(2,audio.subarray(offset,offset+CHUNK_BYTES),{last:offset+CHUNK_BYTES>=audio.length}));
      audioSent=true;
     }
     if(decoded.last){
      const text=decoded.value.result?.text;
      if(!audioSent||typeof text!=='string'||!text.trim()||Buffer.byteLength(text)>65536)throw failure();
      finish(null,{text,provider:'doubao',model:DOUBAO_ASR_MODEL});
     }
    }catch{finish(failure());}
   });
  }catch{finish(failure());}
 });
}

/** One WebSocket per live recording. Only the latest full result is retained. */
export function createDoubaoLiveTranscriber({env=process.env,connect=(url,options)=>new WebSocket(url,options)}={}){
 const authentication=credentials(env);
 if(!authentication)return null;
 return ({requestId})=>{
  let socket,disposed=false,initialized=false,finalRequested=false,text='';
  const ready=Promise.withResolvers(),finished=Promise.withResolvers();
  // A transport can fail while the client is still recording between chunks.
  ready.promise.catch(()=>{});finished.promise.catch(()=>{});
  function dispose(error,finalText){
   if(disposed)return;
   disposed=true;
   if(error){ready.reject(error);finished.reject(error);}
   else finished.resolve(finalText);
   socket?.terminate();
  }
  const cancel=()=>dispose(failure());
  function send(bytes){
   return new Promise((resolve,reject)=>{
    if(disposed){reject(failure());return;}
    socket.send(bytes,{binary:true},error=>{if(error)reject(failure());else resolve();});
   });
  }
  try{
   socket=connect(LIVE_ENDPOINT,options(authentication,requestId,10000));
   socket.on('error',cancel);
   socket.on('close',cancel);
   socket.on('open',()=>{send(configuration(requestId)).catch(cancel);});
   socket.on('message',(bytes,isBinary)=>{
    if(disposed)return;
    try{
     if(!isBinary)throw failure();
     const decoded=response(Buffer.from(bytes)),candidate=decoded.value.result?.text;
     if(!initialized){
      if(decoded.last)throw failure();
      initialized=true;ready.resolve();return;
     }
     if(candidate!==undefined){
      if(typeof candidate!=='string'||Buffer.byteLength(candidate)>65536)throw failure();
      text=candidate;
     }
     if(decoded.last){
      if(!finalRequested||typeof candidate!=='string')throw failure();
      dispose(null,candidate);
     }
    }catch{cancel();}
   });
  }catch{cancel();}
  return {cancel,async append(audio,final){
   await ready.promise;
   if(disposed||finalRequested)throw failure();
   finalRequested=final;
   // The provider expects about 200 ms per binary package. The HTTP client
   // can coalesce packets to catch up without changing provider framing.
   for(let offset=0;offset<Math.max(1,audio.length);offset+=CHUNK_BYTES){
    await send(packet(2,audio.subarray(offset,offset+CHUNK_BYTES),{last:final&&offset+CHUNK_BYTES>=audio.length}));
   }
   return final?finished.promise:text;
  }};
 };
}

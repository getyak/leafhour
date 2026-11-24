import {createHash,randomUUID} from 'node:crypto';
import {GoogleAuth} from 'google-auth-library';
import {recordProviderCall,recordProviderDispatch} from './provider-metering.mjs';
import {executionAuthority} from '../packages/domain/execution-authority.mjs';

const defaults=Object.freeze({
 vi:'vi-VN-Wavenet-A',en:'en-US-Wavenet-F',zh:'cmn-CN-Wavenet-A',ja:'ja-JP-Wavenet-A',
 ko:'ko-KR-Wavenet-A',fr:'fr-FR-Wavenet-F',de:'de-DE-Wavenet-G',es:'es-ES-Wavenet-F',
 'zh-hant':'cmn-TW-Wavenet-A','zh-tw':'cmn-TW-Wavenet-A','cmn-tw':'cmn-TW-Wavenet-A'
});
const voiceName=/^([a-z]{2,3}(?:-[A-Z][a-z]{3})?-(?:[A-Z]{2}|[0-9]{3}))-Wavenet-[A-Z]+$/;
const languageTag=/^[a-z]{2,3}(?:-[a-z0-9]{2,8})*$/;
const primary=language=>language.split('-')[0].replace(/^cmn$/,'zh');
export const googleWaveNetProvider='google-wavenet';
export const googleWaveNetConfig=Object.freeze({provider:googleWaveNetProvider,model:'wavenet',outputFormat:'mp3'});

export function googleWaveNetVoiceConfiguration(env){
 let overrides;
 try{overrides=JSON.parse(env.READER_GOOGLE_WAVENET_VOICES||'{}');}catch{throw Error('READER_GOOGLE_WAVENET_VOICES must be a JSON object');}
 if(!overrides||Array.isArray(overrides)||typeof overrides!=='object')throw Error('READER_GOOGLE_WAVENET_VOICES must be a JSON object');
 const voices=new Map(Object.entries(defaults));
 for(const [tag,name] of Object.entries(overrides)){
  const key=tag.toLowerCase(),locale=typeof name==='string'?voiceName.exec(name)?.[1]:null;
  if(!languageTag.test(key)||!locale||primary(key)!==primary(locale.toLowerCase()))throw Error('READER_GOOGLE_WAVENET_VOICES contains an invalid language or WaveNet voice');
  voices.set(key,name);
 }
 return language=>{
  const tag=typeof language==='string'?language.toLowerCase():'';
  const voice=voices.get(tag)||voices.get(primary(tag));
  if(!voice)return null;
  const configFingerprint=createHash('sha256').update(JSON.stringify(['book-audio-google-wavenet-v1',voice,'MP3'])).digest('hex');
  return {...googleWaveNetConfig,voice,configFingerprint};
 };
}

const failure=(code,status,submissionState)=>Object.assign(Error(
 code==='provider_not_configured'?'书籍朗读服务尚未配置。':
 code==='invalid_credentials'?'朗读服务凭据无法使用。':
 code==='unsupported_audio_language'?'当前正文语言尚未配置朗读声音。':
 '这次声音制作未能确认，请稍后核对。'),{code,status,submissionState});

export function createGoogleWaveNetBookAudio({env,fetcher,getAccessToken,readResponseBytes,measureDuration}){
 const project=env.READER_GOOGLE_TTS_PROJECT;
 if(project&&!/^[a-z][a-z0-9-]{4,28}[a-z0-9]$/.test(project))throw Error('READER_GOOGLE_TTS_PROJECT must be a Google Cloud project ID');
 const configurationForLanguage=googleWaveNetVoiceConfiguration(env);
 const auth=getAccessToken?null:new GoogleAuth({
  projectId:project,keyFilename:env.GOOGLE_APPLICATION_CREDENTIALS,
  scopes:['https://www.googleapis.com/auth/cloud-platform']
 });
 return {...googleWaveNetConfig,available:!!project,configurationForLanguage,async synthesize({text,language,configFingerprint,requestId,signal,bookId,contentVersion}){
  if(!project)throw failure('provider_not_configured',503,'rejected');
  const config=configurationForLanguage(language);
  if(!config)throw failure('unsupported_audio_language',409,'rejected');
  if(configFingerprint&&config.configFingerprint!==configFingerprint)throw failure('configuration_changed',409,'rejected');
  if(typeof text!=='string'||!text.trim()||text.length>1200||Buffer.byteLength(text)>5000)throw failure('invalid_audio_request',400,'rejected');
  signal?.throwIfAborted();
  const timeout=AbortSignal.timeout(60000),combined=signal?AbortSignal.any([signal,timeout]):timeout;
  let token,abort;
  try{
   const deadline=new Promise((_,reject)=>{abort=()=>reject(combined.reason);combined.addEventListener('abort',abort,{once:true});});
   token=await Promise.race([getAccessToken?getAccessToken():auth.getAccessToken(),deadline]);
  }catch{
   signal?.throwIfAborted();
   throw failure('invalid_credentials',503,'rejected');
  }finally{combined.removeEventListener('abort',abort);}
  const authorize=async()=>{
   const authority=executionAuthority();
   try{
    if(authority?.authorize&&!(await authority.authorize({type:'book-speech',bookId,contentVersion})))
     throw failure('authority_revoked',403,'rejected');
   }catch(error){throw Object.assign(error,{submissionState:'rejected'});}
  };
  if(!token||combined.aborted)throw failure('invalid_credentials',503,'rejected');
  await authorize();
  if(combined.aborted)throw failure('provider_error',502,'rejected');
  const meter={id:typeof requestId==='string'&&/^[a-zA-Z0-9_.:@/-]{1,160}$/.test(requestId)?requestId:randomUUID(),provider:config.provider,model:config.model,startedAt:new Date().toISOString()};
  try{await recordProviderDispatch(meter);}catch(error){throw Object.assign(error,{submissionState:'rejected'});}
  try{
   await authorize();
   if(combined.aborted)throw failure('provider_error',502,'rejected');
  }catch(error){
   await recordProviderCall({...meter,status:'failed',finishedAt:new Date().toISOString()});
   throw error;
  }
  let response;
  try{
   response=await fetcher('https://texttospeech.googleapis.com/v1/text:synthesize',{
    method:'POST',redirect:'error',headers:{Authorization:'Bearer '+token,'x-goog-user-project':project,'Content-Type':'application/json'},
    body:JSON.stringify({input:{text},voice:{languageCode:voiceName.exec(config.voice)[1],name:config.voice},audioConfig:{audioEncoding:'MP3'}}),signal:combined
   });
  }catch{throw failure('provider_unknown',502,'unknown');}
  if(!response.ok){
   if(response.status>=500||response.status===408)throw failure('provider_unknown',502,'unknown');
   const code=response.status===429?'rate_limited':[401,403].includes(response.status)?'invalid_credentials':'provider_error';
   await recordProviderCall({...meter,status:'failed',finishedAt:new Date().toISOString()});
   throw failure(code,response.status===429?429:502,'rejected');
  }
  try{
   const {audioContent}=JSON.parse((await readResponseBytes(response,5_350_000)).toString('utf8'));
   if(typeof audioContent!=='string')throw failure('invalid_audio',502,'unknown');
   const bytes=Buffer.from(audioContent,'base64'),mimeType='audio/mpeg';
   if(bytes.toString('base64')!==audioContent)throw failure('invalid_audio',502,'unknown');
   const durationSeconds=measureDuration({bytes,mimeType});
   await recordProviderCall({...meter,status:'completed',finishedAt:new Date().toISOString()});
   return {bytes,mimeType,durationSeconds,provider:config.provider,model:config.model,providerVoice:config.voice,configFingerprint:config.configFingerprint};
  }catch(error){
   if(error.code==='invalid_audio')throw failure('invalid_audio',502,'unknown');
   throw failure('provider_unknown',502,'unknown');
  }
 }};
}

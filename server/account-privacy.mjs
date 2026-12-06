import {digest,fail} from './document-import.mjs';
import {executionAuthority,withExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {VOLCENGINE_SPEECH_DISCLOSURE,AGENT_TRACE_DISCLOSURE} from '../app/privacy-contract.mjs';
export const AI_PRIVACY_REVISION='2026-11-10';
export const LIVE_VOICE_PRIVACY_REVISION='2026-11-25-live-voice-v1';
export const AI_PRIVACY_SCOPES=Object.freeze(['readingAI','speech','transcription']);
const empty=()=>({readingAI:false,speech:false,transcription:false});
const owner=user=>{if(!user?.id||user.is_anonymous)throw fail('请先登录自己的书房',401);return user;};
const consentRequired=scope=>Object.assign(fail('请先在网页版书房的“设置 → 数据与迁移”或新版 App 的“账号 → 隐私与 AI 服务”中选择这项权限',428),{code:'ai_consent_required',scope,revision:AI_PRIVACY_REVISION,privacyRejected:true,submissionState:'rejected'});
const transcriptionAllowed=row=>row.revision===AI_PRIVACY_REVISION&&row.grants?.transcription===true;
const readingRecordsAllowed=row=>row.revision===AI_PRIVACY_REVISION&&row.grants?.readingAI===true&&row.readingRecords===true;
const traceContentAllowed=row=>row.revision===AI_PRIVACY_REVISION&&row.grants?.readingAI===true&&row.agentTraceContent===AGENT_TRACE_DISCLOSURE;
const liveVoiceAllowed=row=>transcriptionAllowed(row)&&row.liveVoice?.revision===LIVE_VOICE_PRIVACY_REVISION&&row.liveVoice.allowed===true&&row.liveVoice.stateVersion===row.stateVersion;
export function privacyErrorDetails(error){
 if(!['ai_consent_required','account_deletion_pending'].includes(error?.code))return {};
 return {code:error.code,...(AI_PRIVACY_SCOPES.includes(error.scope)?{scope:error.scope}:{}),...(error.revision===AI_PRIVACY_REVISION?{revision:error.revision}:{})};
}
export function createAccountPrivacy({store,deletion=null,clock=Date.now,required=true,volcengineSpeech=false,agentTraceContentAvailable=false}){
 const key=user=>'privacy/ai/'+digest(owner(user).id);
 const speechDisclosure=volcengineSpeech?VOLCENGINE_SPEECH_DISCLOSURE:null;
 async function view(user){
  const row=await store.read(key(user),{}),grants=empty();
  if(row.revision===AI_PRIVACY_REVISION)for(const scope of AI_PRIVACY_SCOPES)grants[scope]=row.grants?.[scope]===true;
  if(speechDisclosure&&row.speechDisclosure!==speechDisclosure)grants.speech=false;
  return {revision:AI_PRIVACY_REVISION,stateVersion:row.stateVersion??0,grants,readingRecords:readingRecordsAllowed(row),...(agentTraceContentAvailable?{agentTraceContent:traceContentAllowed(row),agentTraceDisclosure:AGENT_TRACE_DISCLOSURE}:{}),updatedAt:row.updatedAt??null,deletion:deletion?await deletion.view(user):null,...(speechDisclosure?{speechDisclosure}:{})};
 }
 async function save(user,input){
  owner(user);
  if(!input||Object.keys(input).some(k=>!['revision','grants','stateVersion','speechDisclosure','readingRecords','agentTraceContent','agentTraceDisclosure'].includes(k))||!Object.hasOwn(input,'revision')||!Object.hasOwn(input,'grants')||!Object.hasOwn(input,'stateVersion')||!Number.isSafeInteger(input.stateVersion)||input.stateVersion<0||!input.grants||typeof input.grants!=='object'||Array.isArray(input.grants)||Object.keys(input.grants).length!==3||AI_PRIVACY_SCOPES.some(s=>typeof input.grants[s]!=='boolean'))throw fail('请分别选择三个 AI 数据授权范围',400);
  if(input.readingRecords!==undefined&&(typeof input.readingRecords!=='boolean'||input.readingRecords&&!input.grants.readingAI))throw fail('请先开启阅读 AI，再允许查阅阅读记录',400);
  if(input.agentTraceContent!==undefined&&typeof input.agentTraceContent!=='boolean')throw fail('Agent diagnostic consent must be a boolean',400);
  if(input.agentTraceContent===true&&(!agentTraceContentAvailable||input.agentTraceDisclosure!==AGENT_TRACE_DISCLOSURE))throw fail('Reload the current Langfuse Cloud disclosure',409);
  if(input.agentTraceContent===true&&!input.grants.readingAI)throw consentRequired('readingAI');
  if(input.revision!==AI_PRIVACY_REVISION)throw fail('数据说明已更新，请重新阅读后选择',409);
  if(Object.hasOwn(input,'speechDisclosure')&&input.speechDisclosure!==speechDisclosure)throw fail('语音服务说明已更新，请重新阅读后选择',409);
  if(deletion&&await deletion.view(user)&&AI_PRIVACY_SCOPES.some(s=>input.grants[s]))throw Object.assign(fail('账户正在办理删除，不能开启新的 AI 处理',403),{code:'account_deletion_pending',privacyRejected:true,submissionState:'rejected'});
  await store.mutate(key(user),{},row=>{
   if((row.stateVersion??0)!==input.stateVersion)throw fail('隐私设置已在另一处改变，请刷新后重新选择',409);
   if(input.grants.speech&&speechDisclosure){
    const priorGrant=row.revision===AI_PRIVACY_REVISION&&row.grants?.speech===true&&row.speechDisclosure===speechDisclosure;
    if(!priorGrant&&input.speechDisclosure!==speechDisclosure)throw fail('请在当前版本或网页版确认豆包语音服务说明',409);
    row.speechDisclosure=speechDisclosure;
   }else if(!input.grants.speech||row.grants?.speech!==true)delete row.speechDisclosure;
   if(liveVoiceAllowed(row)&&input.grants.transcription)row.liveVoice.stateVersion=input.stateVersion+1;
   else delete row.liveVoice;
   if(input.grants.readingAI&&(input.readingRecords??readingRecordsAllowed(row)))row.readingRecords=true;
   else delete row.readingRecords;
   if(!input.grants.readingAI||input.agentTraceContent===false)delete row.agentTraceContent;
   else if(input.agentTraceContent===true)row.agentTraceContent=AGENT_TRACE_DISCLOSURE;
   Object.assign(row,{revision:AI_PRIVACY_REVISION,stateVersion:input.stateVersion+1,grants:{...input.grants},updatedAt:new Date(clock()).toISOString()});
  });
  return view(user);
 }
 async function agentTracePermit(user,startedAt){
  if(!agentTraceContentAvailable||!user?.id||user.is_anonymous||!Number.isFinite(startedAt))return null;
  const state=await view(user);
  // A delayed privacy read must not apply a new opt-in to an existing turn.
  if(!state.agentTraceContent||state.deletion||!(Date.parse(state.updatedAt)<startedAt))return null;
  return async()=>{
   const current=await view(user);
   return current.stateVersion===state.stateVersion&&current.agentTraceContent&&!current.deletion;
  };
 }
 async function assert(user,scope){
  if(!required)return;
  if(!AI_PRIVACY_SCOPES.includes(scope))throw fail('AI 数据范围无效',400);
  const state=await view(owner(user));
  if(state.deletion)throw Object.assign(fail('账户正在办理删除，可继续导出记录，不能开始新的 AI 处理',403),{code:'account_deletion_pending',privacyRejected:true,submissionState:'rejected'});
  if(!state.grants[scope])throw consentRequired(scope);
 }
 async function liveVoiceView(user){
  const row=await store.read(key(user),{});
  return {revision:LIVE_VOICE_PRIVACY_REVISION,allowed:liveVoiceAllowed(row),stateVersion:row.stateVersion??0};
 }
 async function saveLiveVoice(user,input){
  owner(user);
  if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).length!==3||
     !Object.hasOwn(input,'revision')||!Object.hasOwn(input,'allowed')||!Object.hasOwn(input,'stateVersion')||
     typeof input.allowed!=='boolean'||!Number.isSafeInteger(input.stateVersion)||input.stateVersion<0||
     input.stateVersion===Number.MAX_SAFE_INTEGER)throw fail('请选择是否允许录音中的实时转录',400);
  if(input.revision!==LIVE_VOICE_PRIVACY_REVISION)throw fail('实时转录说明已更新，请重新阅读后选择',409);
  if(input.allowed&&deletion&&await deletion.view(user))throw Object.assign(fail('账户正在办理删除，不能开启新的 AI 处理',403),{code:'account_deletion_pending',privacyRejected:true,submissionState:'rejected'});
  return store.mutate(key(user),{},row=>{
   if((row.stateVersion??0)!==input.stateVersion)throw fail('隐私设置已在另一处改变，请刷新后重新选择',409);
   if(input.allowed&&!transcriptionAllowed(row))throw consentRequired('transcription');
   const stateVersion=input.stateVersion+1;
   row.stateVersion=stateVersion;
   if(input.allowed)row.liveVoice={revision:LIVE_VOICE_PRIVACY_REVISION,allowed:true,stateVersion};
   else delete row.liveVoice;
   return {revision:LIVE_VOICE_PRIVACY_REVISION,allowed:input.allowed,stateVersion};
  });
 }
 async function assertLiveVoice(user){
  const row=await store.read(key(user),{});
  if(deletion&&await deletion.view(user))throw Object.assign(fail('账户正在办理删除，可继续导出记录，不能开始新的 AI 处理',403),{code:'account_deletion_pending',privacyRejected:true,submissionState:'rejected'});
  if(!transcriptionAllowed(row))throw consentRequired('transcription');
  if(!liveVoiceAllowed(row))throw Object.assign(fail('请先在“账号 → 隐私与 AI 服务”中开启录音中的实时转录',412),{privacyRejected:true,submissionState:'rejected'});
 }
 function guard(fn,scope){
  if(typeof fn!=='function'||!required)return fn;
  const guarded=async function(...args){const authority=executionAuthority(),user={id:authority?.ownerId};await assert(user,scope);return withExecutionAuthority({...authority,authorize:async context=>{await assert(user,scope);return authority?.authorize?await authority.authorize(context):true;}},()=>fn.apply(this,args));};
  Object.assign(guarded,fn);return guarded;
 }
 function provider(value,methods){
  if(!value||!required)return value;
  return Object.fromEntries(Object.entries(value).map(([key,value])=>[key,methods[key]&&typeof value==='function'?guard(value,methods[key]):value]));
 }
 return {view,save,assert,agentTracePermit,liveVoiceView,saveLiveVoice,assertLiveVoice,guard,provider};
}
// Only operations which may initiate new external AI work are gated here.
// Reading cached results, recovery/cancellation and local records never imply consent.
export function aiRequestScopes(method,path,body){
 if(method!=='POST')return [];
 if(/^\/api\/library\/ingestion\/[a-f0-9-]{36}\/consent$/i.test(path)||['/api/library/pdf-upload/start','/api/library/upload'].includes(path)&&body?.consent===true)return ['readingAI'];
 if(path==='/api/library/reading-guide')return body?.action==='view'?[]:['readingAI'];
 if(/^\/api\/library\/chat-voice\/[a-f0-9-]{36}\/transcription$/i.test(path))return ['transcription'];
 if(['/api/library/chat','/api/library/discussion','/api/library/local-chat','/api/library/notebook-workspace/analyze','/api/library/book-feed/turn'].includes(path))return ['readingAI'];
 if(/^\/api\/people\/[^/]+\/generate$/.test(path))return ['readingAI'];
 const match=path.match(/^\/api\/library\/books\/[^/]+\/(.+)$/);if(!match)return [];
 const action=match[1];
 if(['chat','translate','translation-run','translation-run/resume','annotations/explain','companion/messages','introduction','gift-quote','audio/dialogues','audio/guides'].includes(action))return ['readingAI'];
 if(['audio/sessions','audio/editions/prepare'].includes(action)||/^audio\/editions\/jobs\/[^/]+\/retry-unknown$/.test(action))return ['speech'];
 return [];
}

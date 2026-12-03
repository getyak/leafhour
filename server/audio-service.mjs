import {withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {withCandidateDelivery} from '../packages/domain/execution-delivery.mjs';
import {randomUUID,createHash} from 'node:crypto';
import {validateNativeAudioSelection} from './native-audio-text.mjs';
import {prepareReading,dialogueScope,validateDialogue,clipCacheKey,audioHash,audioError,chunkAudio,audioValueEqual} from './audio-content.mjs';
import {prepareDialogueScenes,sceneCacheKey} from './audio-scenes.mjs';
import {mediaConfiguration} from './media-config.mjs';
import {geminiSpeechCacheFingerprint} from './audio-provider.mjs';
import {seedNaturalVoice} from './volcengine-seed-tts.mjs';
import {seedSpeechProvider,seedSpeechRequestId} from '../packages/contracts/execution.mjs';
import {withProviderMeter} from './provider-metering.mjs';
const defaults={narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:true};
const identity=owner=>{if(!owner?.id)throw audioError('请先进入自己的书房。',401,'authentication_required');return owner.id;};
const hidden=()=>audioError('找不到这次听读。',404,'not_found');
const seedOutcomeMessage='上次朗读的结果尚未确认。请先核对原请求，以免重复计费。';
const seedOutcomePending=()=>audioError(seedOutcomeMessage,409,'already_submitted');
const interruptSession=(s,message='上次声音请求已中断，请明确重新开始。')=>{
 const uncertainSeed=s.clips?.some(clip=>clip.seedDispatch);
 s.status='interrupted';
 s.error=uncertainSeed?{code:'already_submitted',message:seedOutcomeMessage}
  :{code:'interrupted',message};
};
const seedContentKey=(owner,bookId,version,clip)=>audioHash([version,clipCacheKey([owner.id,bookId],clip,seedNaturalVoice,clip.configFingerprint,'')]);
const transportDiagnosticCodes=new Set(['provider_timeout','connect_timeout','dns_unavailable','connection_reset','tls_unavailable','invalid_provider_configuration','transport_unavailable']);
export async function createAudioService({store,getBook,speechProvider,dialogueGenerator,recordProviderCall,schedule:background=()=>{},durable=store.durable===true,sliceDurationMs=80000,env=process.env}){
 if(!Number.isInteger(sliceDurationMs)||sliceDurationMs<1||sliceDurationMs>80000)throw audioError('声音任务时限无效。');
 let closed=false,running=0;const queue=[],controllers=new Map(),guards=new Map(),ownerActive=new Map(),dialogueActive=new Set();
 const schedule=promise=>{const tracked=Promise.resolve(promise);background(tracked);return tracked;};
 const read=async(owner,bookId)=>{const id=identity(owner),data=await store.read(id,bookId),now=Date.now();if(!data.sessions.some(s=>s.status==='generating'&&((s.lease&&s.lease.expiresAt<=now)||(!s.lease&&!s.workerState))))return data;await store.mutate(id,bookId,d=>{for(const s of d.sessions)if(s.status==='generating'&&((s.lease&&s.lease.expiresAt<=Date.now())||(!s.lease&&!s.workerState))){if(s.workerState==='in-flight'||!s.workerState)interruptSession(s,'上次准备声音已中断，请明确重新开始。');s.lease=null;}return null;});return store.read(id,bookId);};
 const validateScript=async(book,scope,candidate)=>candidate.kind==='guided-listening'?(await import('./listening-guide-content.mjs')).validateGuide(book,scope.scope||scope,candidate):validateDialogue(book,scope,candidate);
 const mutate=(owner,book,fn)=>store.mutate(identity(owner),book,fn);
 const activeGuide=(data,input)=>{
  if(input.guideJobId===undefined)return null;
  const guide=(data.guideJobs||[]).find(j=>j.id===input.guideJobId);
  if(!guide||!['preparing','ready'].includes(guide.status)||guide.status==='preparing'&&guide.stage!=='audio'||guide.dialogueId!==input.dialogueId||guide.dialogueRevision!==input.revision)throw audioError('这次导听已经停止，未继续准备声音。',409,'guide_inactive');
  return guide;
 };
 const media=mediaConfiguration(env,{seedAvailable:speechProvider?.seedAvailable}).public;
 const preferenceVoices=media.voices.filter(v=>!v.id.startsWith('natural-')).map(v=>v.id);
 const preferences=async owner=>{const prefs={...defaults,...(await store.read(identity(owner),'__preferences__')).preferences};for(const key of ['narrator','guide','questioner'])if(!preferenceVoices.includes(prefs[key]))prefs[key]=defaults[key];return prefs;};
 const capabilities=()=>({...media,speechAvailable:!!speechProvider?.available,dialogueAvailable:!durable&&typeof dialogueGenerator==='function',supported:true,local:!durable});
 async function prepare(owner,bookId,input){identity(owner);validateNativeAudioSelection(input);const book=await getBook(owner,bookId);if(input?.mode==='dialogue')return content(owner,bookId,input,await read(owner,bookId));return chunkAudio(prepareReading(book,input,{chunkingVersion:2}));}
 async function content(owner,bookId,input,data,snapshot=null,chunkingVersion=2){
  validateNativeAudioSelection(input);
  if(input.mode==='dialogue'){const d=snapshot||data.dialogues.find(d=>d.id===input.dialogueId);if(!d||d.id!==input.dialogueId||d.revision!==input.revision)throw audioError('讲稿已经更新，请重新选择。',409,'stale_dialogue');const book=await getBook(owner,bookId);if(book.contentVersion!==d.contentVersion)throw audioError('正文版本已变化。',409);const validated=await validateScript(book,d,d);if(!audioValueEqual(validated.sourceHashes,d.sourceHashes))throw audioError('讲稿依据已变化，请重新生成。',409);if(d.kind==='guided-listening')return prepareDialogueScenes(bookId,validated);return chunkAudio({bookId,contentVersion:d.contentVersion,chapterId:d.chapterId,language:'zh',variant:'interpretive',clips:d.turns.map((t,i)=>({passageId:t.sourceRefs[0].passageId,text:t.text,textHash:audioHash(t.text),sourceHash:audioHash(t.text),start:0,end:t.text.length,language:'zh',variant:'interpretive',speaker:t.speaker,turnIndex:i}))},chunkingVersion);}
  if(input.mode==='ai-response'){if(typeof input.text!=='string'||!input.text.trim()||input.text.length>4000)throw audioError('回答朗读最多 4,000 字。');const book=await getBook(owner,bookId);return chunkAudio({bookId,contentVersion:book.contentVersion,chapterId:null,language:'zh',variant:'interpretive',origin:'ai-response',clips:[{text:input.text,textHash:audioHash(input.text),sourceHash:audioHash(input.text),language:'zh',variant:'interpretive',start:0,end:input.text.length}]},chunkingVersion);}
  return chunkAudio(prepareReading(await getBook(owner,bookId),input,{chunkingVersion}),chunkingVersion);
 }
 const publicSession=s=>{const {requestHash,input,lease,workerState,authorityKey,...result}=s;return structuredClone({...result,...(result.clips?{clips:result.clips.map(({seedDispatch,...clip})=>clip)}:{}),...(input.mode==='dialogue'?{dialogueId:input.dialogueId}:{})});};
 async function current(owner,bookId,s,data){const now=await content(owner,bookId,s.input,data,s.dialogueSnapshot,s.chunkingVersion??1);if(audioHash(now.clips)!==s.contentHash)throw audioError('文字已经变化，请重新准备声音。',409,'stale_source');}
 const pump=()=>{while(!closed&&running<2&&queue.length){const job=queue.shift();running++;job().finally(()=>{running--;pump();});}};
 function enqueue(owner,bookId,id,authority={}){
  if(closed||controllers.has(id))return;
  const controller=new AbortController();controllers.set(id,controller);if(authority.authorize)guards.set(id,authority.authorize);
  let complete;const pending=new Promise(resolve=>{complete=resolve;});
  // waitUntil cannot outlive the function. Bound the promise as well as the
  // provider signal; a stalled storage response cannot extend this slice.
  const timer=durable?setTimeout(()=>{controller.abort(audioError('声音准备超时，请明确重新开始。',504,'interrupted'));complete();},sliceDurationMs):null;timer?.unref?.();
  const job=async()=>{try{await generate(owner,bookId,id);}finally{clearTimeout(timer);complete();}};job.cancel=()=>{clearTimeout(timer);complete();};
  schedule(pending);if(durable)job().catch(()=>{});else{queue.push(job);pump();}
 }
 async function generate(owner,bookId,id){
  const controller=controllers.get(id),token=randomUUID();if(!controller||closed||controller.signal.aborted)return;
  let acquired=false,submitted=false,continuing=false,seedClipId=null,seedAttempted=false;
  try{
   acquired=await mutate(owner,bookId,d=>{const s=d.sessions.find(s=>s.id===id);if(controller.signal.aborted||!s||s.status!=='generating'||s.lease&&s.lease.expiresAt>Date.now())return false;if(s.workerState==='in-flight'){interruptSession(s);return false;}s.lease={token,expiresAt:Date.now()+85000};s.workerState='queued';return true;});
   if(!acquired)return;
   let processed=0;
   while(!closed&&!controller.signal.aborted){
    await guards.get(id)?.();let data=await read(owner,bookId),s=data.sessions.find(s=>s.id===id);
    if(s?.status!=='generating'||s.lease?.token!==token)return;activeGuide(data,s.input);await current(owner,bookId,s,data);
    const i=s.clips.findIndex(c=>c.status!=='ready');if(i<0){await mutate(owner,bookId,d=>{const s=d.sessions.find(s=>s.id===id);if(s.status==='generating'&&s.lease?.token===token){activeGuide(d,s.input);s.status='ready';s.lease=null;s.workerState='complete';}return null;});return;}
    if(durable&&processed>=1){await mutate(owner,bookId,d=>{const s=d.sessions.find(s=>s.id===id);if(s.status==='generating'&&s.lease?.token===token){s.lease=null;s.workerState='queued';return true;}return false;});continuing=true;return;}
    const clip=s.clips[i];
    if(!clip.configFingerprint&&s.model==='gemini-3.8-flash-tts'&&speechProvider.model==='gemini-3.8-flash-lite-tts'){
     throw audioError('声音配置已变化，请重新选择。',409,'stale_source');
    }
    if(controller.signal.aborted)return;
    if(durable){if(typeof store.reserveGeneration!=='function')throw audioError('声音额度暂时无法核验。',503,'quota_unavailable');await store.reserveGeneration(owner.id,id+':'+clip.id);}
    await guards.get(id)?.();
    const seedKey=clip.provider===seedSpeechProvider?seedContentKey(owner,bookId,s.contentVersion,clip):null;
    submitted=await mutate(owner,bookId,d=>{
     const s=d.sessions.find(s=>s.id===id);
     if(s.status!=='generating'||s.lease?.token!==token||controller.signal.aborted)return false;
     activeGuide(d,s.input);
     if(seedKey){
      // Retain a content-scoped dispatch across cancellation, process loss, and new request IDs.
      if(d.sessions.some(session=>session.clips?.some(c=>c.seedDispatch?.key===seedKey)))throw seedOutcomePending();
      s.clips[i].seedDispatch={key:seedKey};
     }
     s.workerState='in-flight';s.lease.expiresAt=Date.now()+85000;
     return true;
    });
    if(!submitted)return;
    if(seedKey){seedClipId=clip.id;seedAttempted=false;}
    if(controller.signal.aborted)return;
    if(s.input.guideJobId!==undefined)activeGuide(await read(owner,bookId),s.input);
    await guards.get(id)?.();if(controller.signal.aborted)return;
    let onAbort;const abort=new Promise((_,reject)=>{onAbort=()=>reject(controller.signal.reason);controller.signal.addEventListener('abort',onAbort,{once:true});});
    const synthesize=()=>speechProvider.synthesize({
     requestId:id+':'+clip.id,signal:controller.signal,
     ...(clip.configFingerprint?{bookId,contentVersion:s.contentVersion,provider:clip.provider,configFingerprint:clip.configFingerprint}:{}),
     turns:clip.turns?clip.turns.map(t=>({text:t.text,voice:t.voice,...(t.style?{instructions:t.style}:{})})):[{text:clip.text,voice:clip.voice}]
    });
    const dispatch=()=>withBackendExecutionAuthority(owner,async scope=>{
     if(scope&&(scope.type&&scope.type!=='speech'||scope.bookId&&scope.bookId!==bookId||scope.contentVersion&&scope.contentVersion!==s.contentVersion))return false;
     await current(owner,bookId,s,await read(owner,bookId));return true;
    },synthesize);
    const recordSeed=async facts=>{
     await recordProviderCall?.(facts);
     const requestId=seedSpeechRequestId(facts);
     if(!requestId)return;
     await mutate(owner,bookId,d=>{
      const current=d.sessions.find(session=>session.id===id),target=current?.clips[i];
      if(facts.status==='failed'){
       if(target?.seedDispatch?.key===seedKey)delete target.seedDispatch;
       return;
      }
      if(target?.seedDispatch?.key!==seedKey)throw seedOutcomePending();
      if(current.status!=='generating'||current.lease?.token!==token||controller.signal.aborted)throw seedOutcomePending();
      target.seedDispatch.providerRequestId=requestId;
     });
    };
    let result;try{
     if(seedKey)seedAttempted=true;
     const generation=seedKey
      ? withProviderMeter({ownerId:owner.id,feature:'speech',funding:'sponsored',record:recordSeed},dispatch) : dispatch();
     result=await Promise.race([generation,abort]);
    }finally{controller.signal.removeEventListener('abort',onAbort);}
    if(closed||controller.signal.aborted)return;await guards.get(id)?.();data=await read(owner,bookId);s=data.sessions.find(s=>s.id===id);if(s?.status!=='generating'||s.lease?.token!==token)return;activeGuide(data,s.input);await current(owner,bookId,s,data);
    if(!Buffer.isBuffer(result.bytes)||!result.bytes.length||result.bytes.length>4000000||!['audio/mpeg','audio/wav'].includes(result.mimeType))throw audioError('声音格式无效。',502,'invalid_audio');
    if(clip.configFingerprint&&['provider','model','providerVoice','configFingerprint'].some(key=>result[key]!==clip[key]))throw audioError('声音配置已变化，请重新选择。',409,'stale_source');
    if(controller.signal.aborted)return;const checksum=audioHash(result.bytes),sha256=createHash('sha256').update(result.bytes).digest('hex');await store.putClip(clip.cacheKey,result.bytes);
    await withCandidateDelivery(result,()=>mutate(owner,bookId,d=>{const target=d.sessions.find(s=>s.id===id);if(target.status==='generating'&&target.lease?.token===token&&!controller.signal.aborted){activeGuide(d,target.input);Object.assign(target.clips[i],{status:'ready',mimeType:result.mimeType,bytes:result.bytes.length,checksum,sha256,generationId:result.generationId||null,...(result.provider?{provider:result.provider,model:result.model,providerVoice:result.providerVoice}:{})});delete target.clips[i].seedDispatch;target.workerState='queued';return true;}return false;}),{accept:value=>value===true});submitted=false;seedClipId=null;processed++;
   }
  }catch(error){
   if(closed)return;
   await mutate(owner,bookId,d=>{
    const s=d.sessions.find(s=>s.id===id),clip=s?.clips.find(c=>c.id===seedClipId);
    if(clip?.seedDispatch&&error?.submissionState==='rejected')delete clip.seedDispatch;
    if(s?.status!=='generating'||s.lease?.token!==token)return;
    const pendingSeed=!!clip?.seedDispatch;
    const uncertain=pendingSeed||!!seedClipId&&(error?.submissionState==='unknown'||error?.code==='provider_outcome_unknown');
    s.status=controller.signal.aborted||uncertain?'interrupted':'failed';
    s.lease=null;
    s.error={
     code:pendingSeed?'already_submitted':uncertain?'interrupted':['insufficient_credits','rate_limited','stale_source','invalid_audio','provider_unavailable','quota_unavailable','already_submitted','interrupted'].includes(error?.code)?error.code:'generation_failed',
     message:pendingSeed?seedOutcomeMessage:error?.status?error.message:'声音未能准备好，文字已保留。',
     ...(error?.code==='provider_unavailable'&&transportDiagnosticCodes.has(error.diagnosticCode)?{diagnosticCode:error.diagnosticCode}:{})
    };
   }).catch(()=>{});
  }finally{
   if(seedClipId&&!seedAttempted)await mutate(owner,bookId,d=>{
    const clip=d.sessions.find(session=>session.id===id)?.clips.find(c=>c.id===seedClipId);
    if(clip?.seedDispatch&&!clip.seedDispatch.providerRequestId)delete clip.seedDispatch;
   }).catch(()=>{});
   controllers.delete(id);
   if(ownerActive.get(owner.id)===id)ownerActive.delete(owner.id);
   if(!continuing)guards.delete(id);
  }
 }
 async function createSession(owner,bookId,input,authority={}){
  identity(owner);validateNativeAudioSelection(input);if(input?.kind==='dialogue'||input?.dialogueRevision!==undefined)input={...input,mode:'dialogue',revision:input.revision??input.dialogueRevision};if(closed)throw audioError('声音服务已关闭。',503);if(!input||typeof input.idempotencyKey!=='string'||!input.idempotencyKey||input.idempotencyKey.length>128)throw audioError('请求标识无效。');
  const data=await read(owner,bookId),requestHash=audioHash(input);if(data.sessionCancelledRequests?.some(r=>r.key===input.idempotencyKey))return {status:'cancelled',idempotencyKey:input.idempotencyKey,clips:[]};activeGuide(data,input);const old=data.sessions.find(s=>s.idempotencyKey===input.idempotencyKey);if(old){if(old.requestHash!==requestHash&&!audioValueEqual(old.input,input))throw audioError('请求标识已用于其他文字。',409);if(old.status==='generating'&&(!old.authorityKey||old.authorityKey===authority.key))enqueue(owner,bookId,old.id,authority);return publicSession(old);}
  if(data.sessionCancelledRequests?.length>=1000)throw audioError('取消请求记录较多，请在本机继续。',413,'record_limit');
  if(!speechProvider?.available)throw audioError('声音服务尚未配置。',503,'not_configured');
  const prefs=await preferences(owner),requestedVoice=input.voice||prefs.narrator;if(typeof requestedVoice==='string'&&requestedVoice.startsWith('natural-')&&((input.mode!==undefined&&input.mode!=='selection')||input.text!==undefined||!Array.isArray(input.parts)||!input.parts.length))throw audioError('自然朗读需要明确的原文或译文选区。');
  const prepared=await content(owner,bookId,input,data),sceneVersion=input.mode==='dialogue'&&data.dialogues.find(d=>d.id===input.dialogueId)?.kind==='guided-listening'?3:2;const voices=media.voices.map(v=>v.id);
  const s=await mutate(owner,bookId,d=>{
   if(d.sessionCancelledRequests?.some(r=>r.key===input.idempotencyKey))return {status:'cancelled',idempotencyKey:input.idempotencyKey,clips:[]};
   const guide=activeGuide(d,input),old=d.sessions.find(s=>s.idempotencyKey===input.idempotencyKey);if(old){if(old.requestHash!==requestHash&&!audioValueEqual(old.input,input))throw audioError('请求标识冲突。',409);if(guide)guide.sessionId=old.id;return old;}
   if(d.sessionCancelledRequests?.length>=1000)throw audioError('取消请求记录较多，请在本机继续。',413,'record_limit');
   if(!durable&&ownerActive.has(owner.id)||d.sessions.some(s=>s.status==='generating'))throw audioError('已有声音正在准备，请先取消或等它完成。',429,'already_generating');if(d.sessions.length>=1000)throw audioError('听读记录较多，请先导出。',413);
   const voice=input.voice||prefs.narrator;if(!voices.includes(voice))throw audioError('请选择可用的声音。');
   const readyClips=new Map(),unresolvedSeed=new Set();
   for(const past of d.sessions)for(const clip of past.clips){
    if(clip.seedDispatch?.key)unresolvedSeed.add(clip.seedDispatch.key);
    const prior=readyClips.get(clip.cacheKey);
    if(clip.status==='ready'&&(!prior||!prior.sha256&&clip.sha256))readyClips.set(clip.cacheKey,clip);
   }
   const canReuseFlash=speechProvider.model==='gemini-3.8-flash-lite-tts'&&(!input.mode||input.mode==='selection');
   const clips=prepared.clips.map(c=>{
    const selected=c.speaker?prefs[c.speaker]:voice,turns=c.turns?.map(t=>({...t,voice:prefs[t.speaker]}));
    if(turns&&new Set(turns.map(t=>t.voice)).size>2)throw audioError('一次最多使用两个声音。');
    const resolved=speechProvider.resolve?.({voice:selected,text:c.text}),natural=selected.startsWith('natural-');
    if(natural&&!resolved?.configFingerprint)throw audioError('自然声音配置尚未准备好。',503,'not_configured');
    const voiced={...c,...(turns?{turns}:{}),...(natural?resolved:{})};
    const fingerprint=speechProvider.cacheFingerprint||speechProvider.model;
    const key=turns?sceneCacheKey([owner.id,bookId],voiced,fingerprint)
      :clipCacheKey([owner.id,bookId],c,selected,natural?resolved.configFingerprint:fingerprint,'');
    let cached=readyClips.get(key);
    if(natural&&!cached?.sha256)cached=undefined;
    if(!cached&&resolved?.provider===seedSpeechProvider&&unresolvedSeed.has(seedContentKey(owner,bookId,prepared.contentVersion,voiced)))throw seedOutcomePending();
    if(!cached&&canReuseFlash&&!natural&&!turns){
     const prior=readyClips.get(clipCacheKey([owner.id,bookId],c,selected,geminiSpeechCacheFingerprint('gemini-3.8-flash-tts'),''));
     if(prior?.provider==='gemini'&&prior.model==='gemini-3.8-flash-tts'&&prior.sha256)cached=prior;
    }
    return {...voiced,id:randomUUID(),voice:selected,cacheKey:cached?.cacheKey||key,status:cached?'ready':'pending',
     ...(cached?{mimeType:cached.mimeType,bytes:cached.bytes,checksum:cached.checksum,generationId:cached.generationId,
      ...(cached.sha256?{sha256:cached.sha256}:{}),...(cached.provider?{provider:cached.provider,model:cached.model,providerVoice:cached.providerVoice}:{})}:{})};
   });
   const session={id:randomUUID(),...(authority.key?{authorityKey:authority.key}:{}),chunkingVersion:sceneVersion,workerState:'queued',lease:null,idempotencyKey:input.idempotencyKey,requestHash,input:structuredClone(input),...(input.mode==='dialogue'?{dialogueSnapshot:structuredClone(data.dialogues.find(x=>x.id===input.dialogueId))}:{}),contentHash:audioHash(prepared.clips),model:speechProvider.model,bookId,contentVersion:prepared.contentVersion,chapterId:prepared.chapterId,language:prepared.language,...(prepared.targetLanguage?{targetLanguage:prepared.targetLanguage}:{}),variant:prepared.variant,mode:input.mode||'selection',status:clips.every(c=>c.status==='ready')?'ready':'generating',clips,position:{clipIndex:0,seconds:0},createdAt:new Date().toISOString()};d.sessions.push(session);if(guide)guide.sessionId=session.id;if(session.status==='generating')ownerActive.set(owner.id,session.id);return session;
  });
  if(!s.id)return s;if(s.status==='generating'&&(!s.authorityKey||s.authorityKey===authority.key))enqueue(owner,bookId,s.id,authority);return publicSession(s);
 }
 async function getSession(owner,bookId,id,authority={}){await getBook(owner,bookId);const data=await read(owner,bookId),s=data.sessions.find(s=>s.id===id);if(!s)throw hidden();await current(owner,bookId,s,data);if(s.status==='generating'&&!s.lease&&authority.resume!==false&&(!s.authorityKey||s.authorityKey===authority.key))enqueue(owner,bookId,s.id,authority);return publicSession(s);}
 async function cancelSession(owner,bookId,id){await getBook(owner,bookId);const data=await read(owner,bookId);if(!data.sessions.some(s=>s.id===id))throw hidden();controllers.get(id)?.abort();if(ownerActive.get(owner.id)===id)ownerActive.delete(owner.id);return mutate(owner,bookId,d=>{const s=d.sessions.find(s=>s.id===id);if(!s)throw hidden();s.status='cancelled';s.lease=null;return publicSession(s);});}
 async function cancelRequest(owner,bookId,requestKey){
  identity(owner);await getBook(owner,bookId);
  if(typeof requestKey!=='string'||!/^[A-Za-z0-9-]{1,128}$/.test(requestKey))throw audioError('请求标识无效。');
  const session=await mutate(owner,bookId,data=>{
   const session=data.sessions.find(s=>s.idempotencyKey===requestKey);
   if(session){session.status='cancelled';session.lease=null;return session;}
   const cancelled=(data.sessionCancelledRequests??=[]);
   if(!cancelled.some(r=>r.key===requestKey)){
    if(cancelled.length>=1000)throw audioError('取消请求记录较多，请在本机继续。',413,'record_limit');
    cancelled.push({key:requestKey,createdAt:new Date().toISOString()});
   }
   return null;
  });
  if(!session)return {status:'cancelled',idempotencyKey:requestKey};
  controllers.get(session.id)?.abort();if(ownerActive.get(owner.id)===session.id)ownerActive.delete(owner.id);
  return publicSession(session);
 }
 async function getClip(owner,bookId,id){const data=await read(owner,bookId),s=data.sessions.find(s=>s.clips.some(c=>c.id===id));if(!s)throw hidden();await current(owner,bookId,s,data);const clip=s.clips.find(c=>c.id===id);if(clip.status!=='ready')throw audioError('这一段声音尚未准备好。',409);const bytes=await store.getClip(clip.cacheKey);if(audioHash(bytes)!==clip.checksum)throw audioError('声音文件校验失败，请重新生成。',409);return {bytes,mimeType:clip.mimeType};}
 async function savePreferences(owner,input){const prefs=await preferences(owner),voices=preferenceVoices;for(const key of ['narrator','guide','questioner'])if(input[key]!==undefined){if(!voices.includes(input[key]))throw audioError('声音不可用。');prefs[key]=input[key];}if(input.speed!==undefined){if(!Number.isFinite(input.speed)||input.speed<0.75||input.speed>1.5)throw audioError('播放速度无效。');prefs.speed=input.speed;}if(input.follow!==undefined){if(typeof input.follow!=='boolean')throw audioError('跟随设置无效。');prefs.follow=input.follow;}await mutate(owner,'__preferences__',d=>{d.preferences=prefs;return null;});return prefs;}
 async function savePosition(owner,bookId,input){await getSession(owner,bookId,input.sessionId);return mutate(owner,bookId,d=>{const s=d.sessions.find(s=>s.id===input.sessionId);if(!Number.isInteger(input.clipIndex)||input.clipIndex<0||input.clipIndex>=s.clips.length||!Number.isFinite(input.seconds)||input.seconds<0||input.seconds>86400)throw audioError('播放位置无效。');s.position={clipIndex:input.clipIndex,seconds:input.seconds};return s.position;});}
 async function createDialogue(owner,bookId,input){identity(owner);if(durable)throw audioError('请使用章节导听，先确认范围后再准备讲解。',503,'use_guided_listening');const book=await getBook(owner,bookId);if(book.contentVersion!==input.contentVersion)throw audioError('正文版本已变化。',409);const passages=dialogueScope(book,input);if(typeof dialogueGenerator!=='function')throw audioError('讲稿服务尚未配置。',503);const key=audioHash([owner.id,bookId]);if(dialogueActive.has(key))throw audioError('讲稿正在准备，请稍后。',429);dialogueActive.add(key);try{const candidate=await dialogueGenerator({bookId,contentVersion:book.contentVersion,passages}),valid=validateDialogue(book,input,candidate);const d={...valid,id:randomUUID(),revision:1,createdAt:new Date().toISOString()};await withCandidateDelivery(candidate,()=>mutate(owner,bookId,data=>{if(data.dialogues.length>=200)throw audioError('讲稿记录较多，请先导出。',413);data.dialogues.push(d);return null;}));return d;}finally{dialogueActive.delete(key);}}
 async function registerDialogue(owner,bookId,candidate){
  identity(owner);const book=await getBook(owner,bookId),valid=await validateScript(book,candidate,candidate),requestHash=audioHash(valid);
  return mutate(owner,bookId,data=>{if(candidate.idempotencyKey){const old=data.dialogues.find(d=>d.idempotencyKey===candidate.idempotencyKey);if(old){if(old.requestHash!==requestHash)throw audioError('讲稿请求标识已用于其他内容。',409);return old;}}if(data.dialogues.length>=200)throw audioError('讲稿记录较多，请先导出。',413);const d={...valid,id:randomUUID(),revision:1,createdAt:new Date().toISOString(),...(candidate.idempotencyKey?{idempotencyKey:candidate.idempotencyKey,requestHash}:{})};data.dialogues.push(d);return d;});
 }
 async function getDialogue(owner,bookId,id){const book=await getBook(owner,bookId),data=await read(owner,bookId),d=data.dialogues.find(d=>d.id===id);if(!d)throw hidden();if(book.contentVersion!==d.contentVersion)throw audioError('讲稿的正文版本已变化。',409);const checked=await validateScript(book,d,d);if(!audioValueEqual(checked.sourceHashes,d.sourceHashes))throw audioError('讲稿依据已变化。',409);return structuredClone(d);}
 async function editDialogue(owner,bookId,id,input){const d=await getDialogue(owner,bookId,id),book=await getBook(owner,bookId),valid=await validateScript(book,d,{...d,...input});return mutate(owner,bookId,data=>{const target=data.dialogues.find(x=>x.id===id);if(target.revision!==input.revision)throw audioError('讲稿已在别处修改，请重新打开。',409);const aiDraft=target.aiDraft||{turns:structuredClone(target.turns),origin:'ai'};Object.assign(target,valid,{revision:target.revision+1,origin:'user-edited-ai',aiDraft});return target;});}
 async function listRecords(owner,bookId){await getBook(owner,bookId);const data=await read(owner,bookId);return {sessions:data.sessions.slice().reverse().map(s=>({id:s.id,mode:s.mode,chapterId:s.chapterId,status:s.status,createdAt:s.createdAt,position:s.position,clipCount:s.clips.length,readyCount:s.clips.filter(c=>c.status==='ready').length})),dialogues:data.dialogues.slice().reverse().map(d=>({id:d.id,kind:d.kind,intent:d.intent,chapterId:d.chapterId,revision:d.revision,origin:d.origin,createdAt:d.createdAt,turnCount:d.turns.length})),guideJobs:(data.guideJobs||[]).slice().reverse().map(j=>({id:j.id,intent:j.scope.intent,chapterId:j.scope.chapterId,status:j.status,createdAt:j.createdAt,hasTranscript:!!j.candidate,verified:!!j.candidate&&j.verification?.length===j.candidate.turns.length,...(j.dialogueId?{dialogueId:j.dialogueId}:{}),...(j.sessionId?{sessionId:j.sessionId}:{})}))};}
 async function close(){closed=true;for(const c of controllers.values())c.abort();for(const job of queue)job.cancel?.();queue.length=0;}
 return {schedule,registerDialogue,capabilities,prepare,createSession,getSession,cancelSession,cancelRequest,getClip,getPreferences:preferences,savePreferences,savePosition,createDialogue,getDialogue,editDialogue,listRecords,close,store,readData:read};
}

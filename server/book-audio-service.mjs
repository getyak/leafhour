import {createHash,randomUUID} from 'node:crypto';
import {audioError} from './audio-content.mjs';
import {nativeAudioText} from './native-audio-text.mjs';
import {translationPair,validateTranslationLanguage} from './translation-languages.mjs';
import {bookAudioDuration} from './book-audio-provider.mjs';
import {googleWaveNetProvider} from './google-wavenet-book-audio.mjs';
import {withBackendExecutionAuthority,withExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {withCandidateDelivery} from '../packages/domain/execution-delivery.mjs';
import {withProviderMeter} from './provider-metering.mjs';
import {createBookAudioPortability} from './book-audio-portability.mjs';

export const bookAudioQueueKey='book-audio/queue/v1';
const ordered=v=>Array.isArray(v)?v.map(ordered):v&&typeof v==='object'?Object.fromEntries(Object.keys(v).sort().map(k=>[k,ordered(v[k])])):v;
const hash=v=>createHash('sha256').update(typeof v==='string'||Buffer.isBuffer(v)?v:JSON.stringify(ordered(v))).digest('hex');
const account=owner=>{if(typeof owner?.id!=='string'||!owner.id||owner.id.length>512||owner.is_anonymous)throw audioError('请先进入自己的书房。',401,'authentication_required');return owner.id;};
const hidden=()=>audioError('找不到这份书籍声音。',404,'not_found');
const stale=()=>audioError('朗读文字已经变化，请重新准备声音。',409,'stale_source');
const boundary=(text,n)=>!(n>0&&n<text.length&&text.charCodeAt(n)>=0xdc00&&text.charCodeAt(n)<=0xdfff&&text.charCodeAt(n-1)>=0xd800&&text.charCodeAt(n-1)<=0xdbff);
const accountKey=(owner,bookId)=>'book-audio/accounts/v1/'+hash(account(owner))+'/'+hash(bookId);
const editionKey=id=>'book-audio/editions/v1/'+id;
const assetKey=id=>'book-audio/assets/v1/'+id;
const poolKey='book-audio/pool/v1';
const blobKey=(editionId,clipId,sha256=null)=>'book-audio/blobs/v1/'+clipId+(sha256?'/'+sha256:'');
const dispatchKey=(clipId,requestId)=>'book-audio/dispatches/v1/'+clipId+'/'+hash(requestId);
const active=status=>['queued','generating'].includes(status);
const runnable=job=>active(job.status)&&(!job.retryOnly||job.retryClipIds?.length>0);
const safeError=error=>({code:['stale_source','missing_translation','insufficient_credits','rate_limited','provider_not_configured','invalid_credentials','invalid_audio','provider_meter_unavailable','checksum_mismatch'].includes(error?.code)?error.code:'provider_unknown',message:error?.code==='stale_source'?'朗读文字已经变化。':error?.code==='insufficient_credits'?'朗读制作额度不足。':'声音制作尚未确认，已保留正文和已完成声音。'});
const requestKey=value=>{if(typeof value!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(value))throw audioError('请求标识无效。');return value;};

// Segmentation always starts at the complete source passage, not the playback
// cursor. UTF-16 anchors exactly match native-plain-v1, including newlines.
function blocks(text){
 const result=[];
 for(let start=0;start<text.length;){
  let end=Math.min(start+1200,text.length);if(!boundary(text,end))end--;
  if(end<text.length){const part=text.slice(start,end),sentence=[...part.matchAll(/[。！？.!?；;\n]/g)].at(-1)?.index,space=[...part.matchAll(/\s/g)].at(-1)?.index,cut=sentence>600?sentence:space>600?space:null;if(cut!==null)end=start+cut+1;
   if(!text.slice(end).trim()){if(text.length-start<=1200)end=text.length;else {const tail=/\S+\s*$/.exec(text.slice(start));const cutAt=start+(tail?.index||0);if(cutAt<=start||text.length-cutAt>1200)throw audioError('这一段的连续空白过长，暂时不能制作声音。',413);end=cutAt;}}
  }
  if(!text.slice(start,end).trim())throw audioError('这一段没有可朗读的正文。',409,'missing_translation');result.push({start,end,text:text.slice(start,end)});start=end;
 }
 return result;
}

export function createBookAudioService({store,getBook,getCatalogBook=async()=>null,provider,schedule=()=>{},reserveGeneration=null,authorizeGeneration=async()=>{},recordProviderCall:recordWorkerCall=null,clock=Date.now,windowClips=4,leaseMs=85000,maxClipsPerTick=4}={}){
 if(!store||['read','mutate','putBlob','blob'].some(k=>typeof store[k]!=='function')||typeof getBook!=='function')throw audioError('书籍声音存储尚未配置。',503,'storage_unavailable');
 if(!Number.isInteger(windowClips)||windowClips<1||windowClips>12||!Number.isInteger(maxClipsPerTick)||maxClipsPerTick<1||maxClipsPerTick>12||!Number.isFinite(leaseMs)||leaseMs<1)throw audioError('书籍声音任务配置无效。');
 const running=new Map();
 const mutate=async(key,fallback,fn)=>structuredClone(await store.mutate(key,fallback,fn));
 const config=language=>provider?.configurationForLanguage ? provider.configurationForLanguage(language) : ({provider:provider?.provider||'configured',model:provider?.model||'unconfigured',voice:provider?.voice||'unconfigured',outputFormat:provider?.outputFormat||'provider-defined',configFingerprint:provider?.configFingerprint||hash([provider?.provider||'configured',provider?.model,provider?.voice])});
 const capabilities=()=>({available:provider?.available===true,generationAvailable:provider?.available===true,
  provider:provider?.provider||'configured',model:provider?.model||'unconfigured',...(provider?.voice?{voice:provider.voice}:{})});
 const rows=book=>(book.sections||[]).flatMap(s=>(s.paragraphs||[]).map(p=>({...p,chapterId:s.chapterId})));
 const vietnameseOriginal=rows=>{
  const sample=rows.slice(0,32).map(row=>String(row.original||'').slice(0,250)).join(' ').normalize('NFC');
  // Imports historically label unrecognized Latin scripts as en. Recognize
  // marked Vietnamese vowels without overriding a declared non-English language.
  return (sample.match(/[ơư\u1ea4-\u1eb7\u1ebf-\u1ec7\u1ed0-\u1ee3\u1ee8-\u1ef1]/giu)||[]).length>=3;
 };
 const originalLanguage=(book,providerName)=>{
  const declared=book.sourceLanguage||'en';
  return providerName===googleWaveNetProvider&&declared==='en'&&vietnameseOriginal(rows(book))?'vi':declared;
 };
 const sourceIdentity=book=>[book.bookId,book.contentVersion,book.source?.sha256||null,String(book.source?.format||'').toLowerCase(),rows(book).map(p=>[p.chapterId,p.id,p.original])];

 const editionConfiguration=identity=>Object.fromEntries(['provider','model','voice','outputFormat','configFingerprint'].map(k=>[k,identity[k]]));
 async function describe(owner,bookId,request,configuration=null,trustedBook=null,forcePrivate=false){
  account(owner);const book=trustedBook||await getBook(owner,bookId);if(!book||book.bookId!==bookId||request.contentVersion!==book.contentVersion)throw stale();
  const variant=request.variant||'original';if(!['original','literal','interpretive'].includes(variant))throw audioError('请选择原文或一种译法。');
  const targetLanguage=variant==='original'?null:validateTranslationLanguage(request.targetLanguage||book.targetLanguage||'zh');
  let catalog=null;if(variant==='original'&&book.visibility==='public'){try{catalog=await getCatalogBook(owner,bookId);}catch(error){if(error?.status!==404)throw error;}}
  const shared=!forcePrivate&&!!catalog&&catalog.visibility==='public'&&catalog.audioSharing?.permitted===true&&catalog.bookId===bookId&&hash(sourceIdentity(catalog))===hash(sourceIdentity(book));
  const purge=shared?null:await portability.purgeState(owner,bookId);if(purge?.status==='purging')throw audioError('正在清除这本书的私人声音。',409,'audio_purged');
  const source=shared?catalog:book,sourceRows=rows(source),scope=shared?'catalog:'+bookId:'account:'+hash(account(owner))+':'+bookId+(purge.epoch?':audio-generation:'+purge.epoch:'');
  const language=variant==='original'?originalLanguage(source,configuration?.provider||provider?.provider):targetLanguage;
  configuration??=config(language);
  if(!configuration)throw audioError('当前正文语言尚未配置朗读声音。',409,'unsupported_audio_language');
  const markdown=['md','markdown','text/markdown'].includes(String(source.source?.format||'').toLowerCase());
  const passages=sourceRows.map(p=>{
   const translation=variant==='original'?null:translationPair(p,targetLanguage)[variant],raw=variant==='original'?p.original:translation?.text;
   const valid=typeof raw==='string'&&!!raw.trim(),outdated=!!translation?.sourceVersion&&translation.sourceVersion!==book.contentVersion;
   return {chapterId:p.chapterId,passageId:p.id,raw:valid?raw:null,text:valid?(variant==='original'&&markdown?nativeAudioText(raw):raw):null,outdated,translationVersion:translation?[translation.sourceVersion||null,translation.version||translation.contentVersion||null,translation.updatedAt||translation.createdAt||null]:null,originalHash:hash(p.original||'')};
  });
  const identity={schemaVersion:1,segmentationVersion:'source-plain-fixed-1200-v3',scope,bookId,contentVersion:book.contentVersion,sourceHash:hash(sourceIdentity(source)),variant,targetLanguage,language,passagesHash:hash(passages.map(p=>[p.chapterId,p.passageId,p.raw,p.translationVersion,p.outdated])),...configuration};
  return {book,identity,editionId:hash(identity),shared,passages,purgeGeneration:purge?.epoch??null};
 }
 function select(descriptor,request){
  const {passages,identity}=descriptor;if(!descriptor.book.chapters?.some(c=>c.id===request.chapterId)||!['window','chapter'].includes(request.scope))throw audioError('章节或朗读范围无效。');
  const from=request.from,chapterIndex=passages.findIndex(p=>p.chapterId===request.chapterId),initial=from?passages.findIndex(p=>p.passageId===from.passageId&&p.chapterId===request.chapterId):chapterIndex;
  if(initial<0||from&&(!Number.isInteger(from.start)||from.start<0))throw audioError('朗读起点无效。');
  const through=request.throughPassageId===undefined?passages.length-1:passages.findIndex(p=>p.passageId===request.throughPassageId);
  if(through<initial||request.throughPassageId!==undefined&&request.scope!=='window')throw audioError('朗读终点无效。');
  const selected=[];let continuation=null;
  for(let i=request.scope==='chapter'?chapterIndex:initial;i<passages.length;i++){
   const p=passages[i];if(request.scope==='chapter'&&p.chapterId!==request.chapterId)break;
   if(request.scope==='window'&&i>through){continuation={chapterId:p.chapterId,passageId:p.passageId,start:0};break;}
   if(p.outdated)throw stale();
   if(!p.text?.trim()){if(request.scope==='chapter'||!selected.length)throw audioError('这份译文尚未准备好，可以改听原文。',409,'missing_translation');continuation={chapterId:p.chapterId,passageId:p.passageId,start:0};break;}
   const start=request.scope==='window'&&i===initial?(from?.start||0):0;if(start>=p.text.length||!boundary(p.text,start))throw audioError('朗读起点已经变化。',409,'selection_changed');
   for(const b of blocks(p.text)){
    if(b.end<=start)continue;
    if(request.scope==='window'&&selected.length>=windowClips){continuation={chapterId:p.chapterId,passageId:p.passageId,start:b.start};break;}
    const clip={chapterId:p.chapterId,passageId:p.passageId,...b,sourceHash:hash(p.raw),textHash:hash(b.text),textRepresentation:'native-plain-v1',language:descriptor.identity.language,variant:descriptor.identity.variant};
    clip.id=hash(['book-audio-block-v1',identity.scope,identity.bookId,clip.chapterId,clip.passageId,clip.start,clip.end,clip.textHash,identity.variant,identity.language,identity.targetLanguage,identity.segmentationVersion,editionConfiguration(identity)]);selected.push(clip);
   }
   if(continuation)break;
  }
  if(!selected.length)throw audioError('这一章没有可朗读的正文。',409,'missing_translation');return {clips:selected,continuation:request.scope==='chapter'?null:continuation};
 }
 const normalizeAsset=asset=>{if(asset?.status==='generating'&&asset.lease?.expiresAt<=clock()){asset.status=asset.submittedAt?'unknown':'pending';if(asset.submittedAt)asset.error={code:'provider_unknown',message:'上次制作结果尚未确认，未重复提交。'};asset.lease=null;}return asset;};
 async function readAsset(id){
  // Read paths never recreate a row while an owner-directed purge deletes it.
  return normalizeAsset(structuredClone(await store.read(assetKey(id),{status:'pending'})));
 }
 async function recover(editionId,clipIds=null){
  const edition=await store.read(editionKey(editionId),null);if(!edition)throw hidden();
  const selected=clipIds?new Set(clipIds):null,clips=edition.clips.filter(c=>!selected||selected.has(c.id)),hydrated=[];
  const hydrate=async clip=>({...clip,...await readAsset(clip.id)});
  for(let at=0;at<clips.length;at+=16)hydrated.push(...await Promise.all(clips.slice(at,at+16).map(hydrate)));edition.clips=hydrated;return edition;
 }
 const publicClip=clip=>{const {lease,reconciliationLease,reconciliationAllowed,requestId,retryable,unknownRetryApprovals,error,...value}=clip;return {...value,...(error?{error}:{})};};
 const derive=(job,edition)=>{
  const status=id=>edition.clips.find(c=>c.id===id)?.status;
  return job.status==='cancelled'?'cancelled':job.status==='stale'?'stale':job.status==='failed'?'failed':job.status==='queued'&&job.retryAt>clock()?'queued':job.retryClipIds?.some(id=>['pending','generating'].includes(status(id)))?'generating':job.clipIds.some(id=>status(id)==='unknown')?'unknown':job.clipIds.some(id=>status(id)==='failed')?'failed':job.clipIds.every(id=>status(id)==='ready')?'ready':'generating';
 };
 const response=(job,edition)=>({id:job.id,idempotencyKey:job.idempotencyKey,editionId:job.editionId,bookId:job.bookId,contentVersion:job.request.contentVersion,chapterId:job.request.chapterId,variant:edition.identity.variant,targetLanguage:edition.identity.targetLanguage,provider:edition.identity.provider,model:edition.identity.model,voice:edition.identity.voice,status:derive(job,edition),...(job.retryOnly&&!job.retryClipIds?.length&&job.clipIds.some(id=>edition.clips.find(c=>c.id===id)?.status!=='ready')?{generationPaused:true}:{}),...(job.retryAt?{retryAt:job.retryAt}:{}),clips:job.clipIds.map(id=>publicClip(edition.clips.find(c=>c.id===id))),continuation:job.continuation});
 async function register(owner,bookId,job){
  return mutate(bookAudioQueueKey,{jobs:[]},async index=>{
   const data=await store.read(accountKey(owner,bookId),{jobs:[]}),fresh=data.jobs.find(j=>j.id===job.id);
   index.jobs=index.jobs.filter(j=>active(j.status)&&!(j.id===job.id&&(!fresh||!runnable(fresh))));
   if(!fresh||!runnable(fresh))return null;
   const prior=index.jobs.find(j=>j.id===fresh.id),progress={status:fresh.status,nextClipId:fresh.retryClipIds?.[0]||fresh.clipIds[fresh.cursor||0]||null,priority:fresh.request.scope==='window'?0:1};
   if(prior){Object.assign(prior,progress);if(fresh.retryAt)prior.retryAt=fresh.retryAt;else delete prior.retryAt;}
   else {if(index.jobs.length>=1000)throw audioError('正在准备的书籍声音较多，请稍后重试。',429,'queue_capacity');index.jobs.push({id:fresh.id,owner:{id:account(owner)},bookId,editionId:fresh.editionId,...progress,...(fresh.retryAt?{retryAt:fresh.retryAt}:{}),createdAt:fresh.createdAt});}
   return null;
  });
 }
 async function readJob(owner,bookId,id){const data=await store.read(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]}),job=data.jobs.find(j=>j.id===id);if(!job)throw hidden();return job;}
 async function assertCurrent(owner,bookId,job){if(job.sharing==='private')await portability.assertGeneration(owner,bookId,job.privateGeneration||0);const edition=await store.read(editionKey(job.editionId),null);if(!edition)throw hidden();const current=await describe(owner,bookId,job.request,editionConfiguration(edition.identity),null,edition.sharing==='private');if(current.editionId!==job.editionId)throw stale();return current;}
 async function updateJob(owner,bookId,job,edition){
  const saved=await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},async data=>{
   const actual=data.jobs.find(j=>j.id===job.id);if(!actual)throw hidden();
   if(actual.status!=='cancelled'&&actual.status!=='stale'){
    // A poll may have read unknown before an explicit retry was activated.
    // Its old snapshot must not revoke the new in-flight paid authority.
    for(const id of actual.retryClipIds||[]){const clip=edition.clips.find(c=>c.id===id);if(clip)Object.assign(clip,await readAsset(id));}
    const status=derive(actual,edition);actual.status=status;if(status!=='queued')delete actual.retryAt;
   }
   return actual;
  });await register(owner,bookId,saved);return saved;
 }
 function wake(owner,bookId,jobId){
  const key=account(owner)+'|'+bookId+'|'+jobId;if(running.has(key))return running.get(key);
  const promise=Promise.resolve().then(()=>run(owner,bookId,jobId)).catch(()=>{}).finally(()=>running.delete(key));running.set(key,promise);schedule(promise);return promise;
 }
 async function prepare(owner,bookId,input){
  account(owner);requestKey(input?.idempotencyKey);await getBook(owner,bookId);await authorizeGeneration(owner);
  const key=accountKey(owner,bookId),data=await store.read(key,{jobs:[],cancelledRequests:[]});
  if(data.cancelledRequests.includes(input.idempotencyKey))return {status:'cancelled',idempotencyKey:input.idempotencyKey};
  const request=structuredClone({...input,variant:input.variant||'original'}),requestHash=hash(request),prior=data.jobs.find(j=>j.idempotencyKey===input.idempotencyKey);
  if(prior){if(prior.requestHash!==requestHash)throw audioError('这个请求标识已经用于其他朗读范围。',409,'idempotency_conflict');return getJob(owner,bookId,prior.id);}
  let descriptor=await describe(owner,bookId,request);
  if(descriptor.shared&&(data.restoredEditionIds||data.editionIds||[]).length){const restored=await describe(owner,bookId,request,editionConfiguration(descriptor.identity),null,true);if((data.restoredEditionIds||data.editionIds||[]).includes(restored.editionId))descriptor=restored;}
  let selection=select(descriptor,request),generationUnavailable=false;if(selection.clips.length>1000||selection.clips.reduce((n,c)=>n+c.text.length,0)>250000)throw audioError('这次朗读范围较大，请选择较短章节。',413,'scope_too_large');
  const publication=descriptor.shared?null:await portability.beginPublication(owner,bookId,descriptor.purgeGeneration,{editionIds:[descriptor.editionId],clipIds:selection.clips.map(c=>c.id)});
  try{
  await mutate(editionKey(descriptor.editionId),{id:descriptor.editionId,identity:descriptor.identity,sharing:descriptor.shared?'catalog':'private',clips:[],createdAt:new Date(clock()).toISOString()},edition=>{for(const clip of selection.clips)if(!edition.clips.some(c=>c.id===clip.id))edition.clips.push(clip);return null;});
  const edition=await recover(descriptor.editionId,selection.clips.map(c=>c.id));
  if(!provider?.available&&!edition.clips.every(c=>c.status==='ready')){
   const states=new Map(edition.clips.map(c=>[c.id,c])),firstMissing=selection.clips.findIndex(c=>states.get(c.id)?.status!=='ready');
   if(request.scope!=='window'||firstMissing<=0)throw audioError('书籍朗读服务尚未配置。',503,'provider_not_configured');
   const missing=selection.clips[firstMissing];selection={clips:selection.clips.slice(0,firstMissing),continuation:{chapterId:missing.chapterId,passageId:missing.passageId,start:missing.start}};generationUnavailable=true;
  }
  // Only a new explicit prepare may reopen a known rejected/non-dispatched
  // asset. Unknown requests stay fenced, and old failed jobs stay terminal.
  for(const clip of edition.clips)if(clip.status==='failed'&&clip.retryable){const asset=await mutate(assetKey(clip.id),null,asset=>{if(asset.status==='failed'&&asset.retryable){asset.status='pending';delete asset.error;delete asset.submittedAt;delete asset.retryable;}return asset;});Object.assign(clip,asset);}
  const result=await mutate(key,{jobs:[],cancelledRequests:[]},saved=>{
   if(saved.cancelledRequests.includes(input.idempotencyKey))return null;const prior=saved.jobs.find(j=>j.idempotencyKey===input.idempotencyKey);if(prior){if(prior.requestHash!==requestHash)throw audioError('请求标识冲突。',409,'idempotency_conflict');return prior;}
   const job={id:randomUUID(),bookId,editionId:descriptor.editionId,sharing:descriptor.shared?'catalog':'private',privateGeneration:descriptor.purgeGeneration,request,requestHash,idempotencyKey:input.idempotencyKey,clipIds:selection.clips.map(c=>c.id),cursor:0,continuation:selection.continuation,status:'generating',generationUnavailable,createdAt:new Date(clock()).toISOString()};job.status=derive(job,edition);saved.jobs.push(job);return job;
  });
  if(!result)return {status:'cancelled',idempotencyKey:input.idempotencyKey};await register(owner,bookId,result);if(!descriptor.shared)await portability.assertGeneration(owner,bookId,descriptor.purgeGeneration);if(active(result.status))wake(owner,bookId,result.id);return response(result,edition);
  }finally{if(publication)await portability.endPublication(owner,bookId,publication);}
 }
 async function getJob(owner,bookId,id,{reconcile=true}={}){
  const job=await readJob(owner,bookId,id);await assertCurrent(owner,bookId,job);const edition=await recover(job.editionId,job.clipIds),saved=await updateJob(owner,bookId,job,edition);
  if(reconcile&&saved.status==='unknown'&&provider?.available!==false&&typeof provider?.reconcile==='function')return reconcileJob(owner,bookId,id,{throttle:true});
  if(runnable(saved))wake(owner,bookId,id);return response(saved,edition);
 }
 async function retryUnknown(owner,bookId,id,input={}){
  account(owner);
  if(input?.acknowledgeDuplicateCharge!==true)throw audioError('请明确确认可能重复产生这一个片段的制作费用。',400,'duplicate_charge_acknowledgement_required');
  requestKey(input.idempotencyKey);
  if(typeof input.previousRequestId!=='string'||!input.previousRequestId||input.previousRequestId.length>256)throw audioError('原制作请求标识无效。',400,'unknown_request_mismatch');
  const job=await readJob(owner,bookId,id);await assertCurrent(owner,bookId,job);
  if(['cancelled','stale'].includes(job.status))throw audioError('这次声音准备已经取消或失效。',409,'job_not_retryable');
  if(!job.clipIds.includes(input.clipId))throw hidden();
  const edition=await store.read(editionKey(job.editionId),null);
  if(config(edition.identity.language)?.configFingerprint!==edition.identity.configFingerprint)throw audioError('这份声音的制作配置已经变化。',409,'configuration_changed');
  // Bind the complete confirmation before admitting any asset. The asset CAS
  // then records the old uncertainty and prevents a second paid attempt.
  await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{
   const current=data.jobs.find(j=>j.id===id);if(!current)throw hidden();
   if(['cancelled','stale'].includes(current.status)||data.cancelledRequests.includes(current.idempotencyKey))throw audioError('这次声音准备已经取消或失效。',409,'job_not_retryable');
   const prior=data.unknownRetryRequests?.find(r=>r.idempotencyKey===input.idempotencyKey);
   if(prior){if(prior.jobId!==id||prior.clipId!==input.clipId||prior.previousRequestId!==input.previousRequestId)throw audioError('这个确认编号已经用于其他重试。',409,'idempotency_conflict');}
   else (data.unknownRetryRequests||=[]).push({idempotencyKey:input.idempotencyKey,jobId:id,clipId:input.clipId,previousRequestId:input.previousRequestId});return null;
  });
  const publication=edition.sharing==='private'?await portability.beginPublication(owner,bookId,job.privateGeneration||0,{editionIds:[edition.id],clipIds:[input.clipId]}):null;
  try{
   const admitted=await mutate(assetKey(input.clipId),null,asset=>{
    if(!asset)throw hidden();normalizeAsset(asset);
    const prior=asset.unknownRetryApprovals?.find(a=>a.idempotencyKey===input.idempotencyKey);
    if(prior){
     if(prior.ownerHash!==hash(account(owner))||prior.jobId!==id||prior.previous.requestId!==input.previousRequestId)throw audioError('这个确认编号已经用于其他重试。',409,'idempotency_conflict');
     return {status:asset.status};
    }
    if(asset.status!=='unknown')throw audioError('只有结果尚未确认的片段可以明确重做。',409,'audio_not_unknown');
    if(asset.requestId!==input.previousRequestId)throw audioError('原制作请求已经变化，未重新提交。',409,'unknown_request_mismatch');
    if(job.status==='failed')throw audioError('这次声音准备已经结束。',409,'job_not_retryable');
    if(asset.reconciliationLease?.expiresAt>clock())throw audioError('正在核对原制作回执，请等待核对完成。',409,'reconciliation_in_progress');
    if(provider?.available!==true)throw audioError('书籍朗读服务尚未配置。',503,'provider_not_configured');
    const suffix=new RegExp('^book-audio:'+input.clipId+':([1-9][0-9]*)$').exec(asset.requestId),attempt=suffix?Number(suffix[1]):0;
    if(!Number.isSafeInteger(attempt)||attempt>=Number.MAX_SAFE_INTEGER)throw audioError('原制作请求标识无效。',409,'unknown_request_mismatch');
    const previous={status:'unknown',requestId:asset.requestId,providerRequestId:asset.providerRequestId||null,submittedAt:asset.submittedAt||null,attempt:asset.attempt||null,reconciliationAllowed:asset.reconciliationAllowed??null,error:asset.error||null,dispatchKey:dispatchKey(input.clipId,asset.requestId)};
    (asset.unknownRetryApprovals||=[]).push({idempotencyKey:input.idempotencyKey,ownerHash:hash(account(owner)),jobId:id,acknowledgeDuplicateCharge:true,approvedAt:new Date(clock()).toISOString(),previous});
    asset.attempt=Math.max(asset.attempt||0,attempt);asset.status='pending';asset.lease=null;delete asset.error;delete asset.retryable;delete asset.reconciliationLease;delete asset.reconciliationError;
    return {status:asset.status};
   });
   await assertCurrent(owner,bookId,job);
   let saved=await readJob(owner,bookId,id);
   if(['pending','generating','ready'].includes(admitted.status)&&saved.status!=='ready')saved=await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{
    const current=data.jobs.find(j=>j.id===id);if(!current)throw hidden();
    if(['cancelled','stale','failed'].includes(current.status)||data.cancelledRequests.includes(current.idempotencyKey))throw audioError('这次声音准备已经取消或结束。',409,'job_not_retryable');
    current.retryOnly=true;current.retryClipIds=[...new Set([...(current.retryClipIds||[]),input.clipId])];current.status='generating';delete current.retryAt;delete current.error;return current;
   });
   await register(owner,bookId,saved);if(edition.sharing==='private')await portability.assertGeneration(owner,bookId,job.privateGeneration||0);
   if(runnable(saved))wake(owner,bookId,id);return response(saved,await recover(job.editionId,job.clipIds));
  }finally{if(publication)await portability.endPublication(owner,bookId,publication);}
 }
 async function cancelJob(owner,bookId,id){
  account(owner);await getBook(owner,bookId);const saved=await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{const job=data.jobs.find(j=>j.id===id);if(!job)throw hidden();job.status='cancelled';return job;});await register(owner,bookId,saved);return response(saved,await recover(saved.editionId,saved.clipIds));
 }
 async function cancelRequest(owner,bookId,key){
  account(owner);requestKey(key);await getBook(owner,bookId);const saved=await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{if(!data.cancelledRequests.includes(key))data.cancelledRequests.push(key);const job=data.jobs.find(j=>j.idempotencyKey===key);if(job)job.status='cancelled';return job||null;});if(saved)await register(owner,bookId,saved);return {status:'cancelled',idempotencyKey:key};
 }
 async function authorizedEdition(owner,bookId,id,clipIds=null){
  account(owner);const edition=await store.read(editionKey(id),null);if(!edition)throw hidden();
  if(edition.identity.bookId!==bookId)throw hidden();
  if(edition.sharing!=='catalog'&&!edition.identity.scope.startsWith('account:'+hash(account(owner))+':'))throw hidden();
  const descriptor=await describe(owner,bookId,{contentVersion:edition.identity.contentVersion,variant:edition.identity.variant,targetLanguage:edition.identity.targetLanguage},editionConfiguration(edition.identity),null,edition.sharing==='private');
  if(descriptor.editionId!==id)throw stale();return recover(id,clipIds);
 }
 async function getManifest(owner,bookId,id){const edition=await authorizedEdition(owner,bookId,id);return {id:edition.id,editionId:edition.id,bookId,contentVersion:edition.identity.contentVersion,variant:edition.identity.variant,targetLanguage:edition.identity.targetLanguage,language:edition.identity.language,provider:edition.identity.provider,model:edition.identity.model,voice:edition.identity.voice,sharing:edition.sharing,status:edition.clips.some(c=>c.status==='unknown')?'unknown':edition.clips.every(c=>c.status==='ready')?'ready':edition.clips.some(c=>c.status==='failed')?'failed':'generating',clips:edition.clips.map(publicClip)};}
 async function playbackCapabilities(owner,bookId){
  const available=capabilities();if(!owner?.id||available.available&&!provider.configurationForLanguage)return available;
  account(owner);const book=await getBook(owner,bookId);
  const supported=config(originalLanguage(book,provider?.provider));
  if(provider?.configurationForLanguage&&!supported)return {...available,available:false,generationAvailable:false};
  if(available.available)return available;
  const data=await store.read(accountKey(owner,bookId),{jobs:[]});
  const current=supported?await describe(owner,bookId,{contentVersion:book.contentVersion,variant:'original'}):null;
  const candidates=new Set([current?.editionId,...(data.editionIds||[]),...data.jobs.map(j=>j.editionId)]);
  for(const id of candidates){
   if(!id)continue;const edition=await store.read(editionKey(id),null);if(!edition)continue;
   try{
    const descriptor=await describe(owner,bookId,{contentVersion:edition.identity.contentVersion,variant:edition.identity.variant,targetLanguage:edition.identity.targetLanguage},editionConfiguration(edition.identity),null,edition.sharing==='private');if(descriptor.editionId!==id)continue;
    for(let at=0;at<edition.clips.length;at+=16){const states=await Promise.all(edition.clips.slice(at,at+16).map(c=>readAsset(c.id)));if(states.some(c=>c.status==='ready'))return {...available,available:true};}
   }catch(error){if(![404,409].includes(error?.status))throw error;}
  }
  return available;
 }
 async function getClip(owner,bookId,editionId,clipId){
  const edition=await authorizedEdition(owner,bookId,editionId,[clipId]),clip=edition.clips.find(c=>c.id===clipId);if(!clip)throw hidden();if(clip.status!=='ready')throw audioError('这一段声音尚未准备好。',409,'audio_not_ready');
  if(clip.blobSha256&&clip.blobSha256!==clip.sha256)throw audioError('声音文件校验失败。',409,'checksum_mismatch');
  let bytes;try{bytes=await store.blob(blobKey(editionId,clipId,clip.blobSha256));}catch(error){if(error.code==='ENOENT'||error.status===404)throw hidden();throw error;}bytes=Buffer.from(bytes);if(bytes.length!==clip.bytes||hash(bytes)!==clip.sha256)throw audioError('声音文件校验失败。',409,'checksum_mismatch');
  await authorizedEdition(owner,bookId,editionId,[clipId]);return {bytes,mimeType:clip.mimeType,sha256:clip.sha256,durationSeconds:clip.durationSeconds};
 }
 async function poolClaim(owner,token,assetId){
  return mutate(poolKey,{leases:[]},pool=>{
   pool.leases=pool.leases.filter(l=>l.expiresAt>clock());
   const ownerHash=hash(account(owner));
   if(pool.leases.length>=2||pool.leases.some(l=>l.ownerHash===ownerHash))return false;
   pool.leases.push({token,assetId,ownerHash,expiresAt:clock()+leaseMs});return true;
  });
 }
 async function poolRelease(token){return mutate(poolKey,{leases:[]},pool=>{pool.leases=pool.leases.filter(l=>l.token!==token&&l.expiresAt>clock());return null;});}
 async function saveProgress(owner,bookId,id,cursor,status,error=null,retryAt=null){
  const saved=await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{
   const job=data.jobs.find(j=>j.id===id);if(!job)throw hidden();
   job.cursor=Math.max(job.cursor||0,cursor);
   if(job.status!=='cancelled'&&job.status!=='stale'){
    job.status=job.retryClipIds?.length&&['unknown','ready'].includes(status)?'generating':status;if(error)job.error=safeError(error);
    if(retryAt)job.retryAt=retryAt;else delete job.retryAt;
   }
   return job;
  });await register(owner,bookId,saved);return saved;
 }
 async function run(owner,bookId,id,deadline=Date.now()+80000){
  const accepted=await readJob(owner,bookId,id);
  // A durable job has its own accepted account/book/source authority. Cron and
  // another reader's request must not lend it their cookie-bound authority.
  const ownerId=account(owner),record=recordWorkerCall||((facts)=>mutate('book-audio/receipts/v1/'+hash(ownerId)+'/'+hash(facts.id),{},receipt=>{Object.assign(receipt,facts);return null;}));
  return withExecutionAuthority({ownerId,bookId,contentVersion:accepted.request.contentVersion,bookAudioJobId:id},()=>withProviderMeter({ownerId,feature:'book-audio',funding:'sponsored',record},()=>runAccepted(owner,bookId,id,deadline)));
 }
 async function sharedSubscriber(clipId,exceptId){
  const queue=await store.read(bookAudioQueueKey,{jobs:[]});
  for(const ref of queue.jobs){
   if(ref.id===exceptId||!active(ref.status))continue;
   const data=await store.read(accountKey(ref.owner,ref.bookId),{jobs:[]}),candidate=data.jobs.find(j=>j.id===ref.id);
   if(!candidate||!active(candidate.status)||!candidate.clipIds.includes(clipId))continue;
   try{await assertCurrent(ref.owner,ref.bookId,candidate);return true;}catch(error){if(![401,403,404,409].includes(error?.status))throw error;}
  }
  return false;
 }
 async function runAccepted(owner,bookId,id,deadline){
  let job=await readJob(owner,bookId,id);if(!runnable(job)){await register(owner,bookId,job);return 0;}if(job.retryAt>clock())return 0;
  let count=0,cursor=job.cursor||0,status='generating',failure=null,retryAt=null;
  try{
   await assertCurrent(owner,bookId,job);
   const edition=await store.read(editionKey(job.editionId),null);
   if(!edition)throw hidden();
   const clips=new Map(edition.clips.map(c=>[c.id,c]));
   // Only the next asset is read. A durable cursor makes a 200-block chapter
   // linear in storage calls; full hydration belongs to explicit client reads.
   const finishRetry=clipId=>mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{const current=data.jobs.find(j=>j.id===id);if(!current)throw hidden();current.retryClipIds=(current.retryClipIds||[]).filter(value=>value!==clipId);return null;});
   while(count<maxClipsPerTick&&(cursor<job.clipIds.length||job.retryClipIds?.length)&&Date.now()+60000<=deadline){
    job=await readJob(owner,bookId,id);if(!runnable(job))break;
    cursor=Math.max(cursor,job.cursor||0);
    const retryClipId=job.retryClipIds?.[0],clipId=retryClipId||job.clipIds[cursor],metadata=clips.get(clipId),asset=await readAsset(clipId);
    if(!metadata)throw hidden();
    if(asset.status==='ready'){if(retryClipId)await finishRetry(clipId);else cursor++;continue;}
    if(['unknown','failed'].includes(asset.status)){if(retryClipId)await finishRetry(clipId);status=asset.status;break;}
    if(asset.status!=='pending')break;
    await authorizeGeneration(owner);
    const token=randomUUID();if(!await poolClaim(owner,token,clipId))break;
    let claim=null,submitted=false,dispatched=false,publication=null;
    try{
     if(edition.sharing==='private')publication=await portability.beginPublication(owner,bookId,job.privateGeneration||0,{editionIds:[edition.id],clipIds:[clipId]});
     claim=await mutate(assetKey(clipId),{status:'pending'},asset=>{
      normalizeAsset(asset);
      if(asset.status!=='pending')return null;
      asset.status='generating';asset.attempt=(asset.attempt||0)+1;
      asset.requestId='book-audio:'+clipId+':'+asset.attempt;
      asset.lease={token,expiresAt:clock()+leaseMs};delete asset.submittedAt;delete asset.error;delete asset.providerRequestId;delete asset.reconciliationAllowed;delete asset.reconciliationLease;delete asset.reconciliationError;
      return {...metadata,...asset};
     });if(!claim)break;
     const authorize=async()=>{
      const fresh=await readJob(owner,bookId,id);
      if(!active(fresh.status))throw audioError('这次声音准备已经取消。',409,'cancelled');
      await assertCurrent(owner,bookId,fresh);return true;
     };
     const authorizeExecution=async scope=>{
      if(scope&&(scope.type&&scope.type!=='book-speech'||scope.bookId&&scope.bookId!==bookId||scope.contentVersion&&scope.contentVersion!==job.request.contentVersion))return false;
      await authorizeGeneration(owner);
      try{return await authorize();}catch(error){
       if(!['cancelled','stale_source','not_found'].includes(error?.code)&&![401,403,404,409].includes(error?.status))throw error;
       // The same immutable catalog block may have another authorized listener.
       // Cancellation revokes one subscription without discarding their paid work.
       if(error?.code==='stale_source'){
        const fresh=await readJob(owner,bookId,id);
        if(active(fresh.status))try{
         const book=await getBook(owner,bookId),descriptor=await describe(owner,bookId,{...fresh.request,contentVersion:book.contentVersion});
         const selected=select(descriptor,{...fresh.request,chapterId:metadata.chapterId,scope:'window',from:{passageId:metadata.passageId,start:metadata.start},throughPassageId:metadata.passageId});
         if(selected.clips.some(c=>c.id===clipId))return true;
        }catch(currentError){if(![401,403,404,409].includes(currentError?.status))throw currentError;}
       }
       return sharedSubscriber(clipId,id);
      }
     };
     await authorize();
     if(config(edition.identity.language)?.configFingerprint!==edition.identity.configFingerprint)throw Object.assign(audioError('这份声音的制作配置已经变化。',409,'configuration_changed'),{submissionState:'rejected'});
     if(reserveGeneration)await reserveGeneration(account(owner),claim.requestId,{catalogPreparation:edition.sharing==='catalog'});
     await authorize();
     // Persist the uncertainty fence before crossing the paid boundary.
     submitted=await mutate(assetKey(clipId),null,asset=>{
      if(asset.status!=='generating'||asset.lease?.token!==token)return false;
      asset.submittedAt=new Date(clock()).toISOString();return true;
     });if(!submitted)break;
     await authorize();
     const result=await withBackendExecutionAuthority(owner,authorizeExecution,async()=>{
      const key=dispatchKey(clipId,claim.requestId);
      if(publication)await portability.addPublicationTargets(owner,bookId,job.privateGeneration||0,publication,{documentKeys:[key]});
      await mutate(key,{},receipt=>{Object.assign(receipt,{kind:'book-audio-local-dispatch',ownerHash:hash(account(owner)),bookHash:hash(bookId),assetId:clipId,requestId:claim.requestId,provider:edition.identity.provider,model:edition.identity.model,configFingerprint:edition.identity.configFingerprint,textHash:metadata.textHash,sharing:edition.sharing,submittedAt:claim.submittedAt||new Date(clock()).toISOString()});return null;});
      if(publication){await portability.endPublication(owner,bookId,publication);publication=null;}
      await authorize();dispatched=true;return provider.synthesize({text:claim.text,language:edition.identity.language,configFingerprint:edition.identity.configFingerprint,requestId:claim.requestId,bookId,contentVersion:job.request.contentVersion,editionId:job.editionId,clipId});
     });
     // The immutable asset is the exact originally authorized block. Retain a
     // known completed result even if another paragraph/version changed while
     // it was made; only a current authorized manifest can expose its bytes.
     await getBook(owner,bookId);
     if(result.configFingerprint&&result.configFingerprint!==edition.identity.configFingerprint||result.model&&result.model!==edition.identity.model||result.providerVoice&&result.providerVoice!==edition.identity.voice)throw stale();
     const durationSeconds=bookAudioDuration(result),bytes=result.bytes,sha256=hash(bytes);
     const candidate=blobKey(job.editionId,clipId,sha256);
     if(edition.sharing==='private')publication=await portability.beginPublication(owner,bookId,job.privateGeneration||0,{editionIds:[edition.id],clipIds:[clipId],blobKeys:[candidate]});
     await store.putBlob(candidate,bytes);await getBook(owner,bookId);
     if(edition.sharing==='private')await portability.assertGeneration(owner,bookId,job.privateGeneration||0);
     const accepted=await withCandidateDelivery(result,()=>mutate(assetKey(clipId),null,asset=>{
      if(asset.status!=='generating'||asset.lease?.token!==token)return false;
      Object.assign(asset,{status:'ready',mimeType:result.mimeType,bytes:bytes.length,sha256,blobSha256:sha256,durationSeconds,
       ...(result.provider==='volcengine-seed-tts-3.0'&&Array.isArray(result.timings)?{timings:result.timings}:{}),
       generationId:typeof result.generationId==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(result.generationId)?result.generationId:null,generatedAt:new Date(clock()).toISOString(),lease:null});return true;
     }),{accept:value=>value===true});
     if(!accepted)break;
     if(retryClipId)await finishRetry(clipId);else cursor++;count++;
    }catch(error){
     const privacyRejected=error.privacyRejected===true&&error.submissionState==='rejected';
     const temporary=error.code==='rate_limited'&&(!dispatched||error.submissionState==='rejected');
     if(claim&&edition.sharing==='private'&&!publication&&error.code!=='audio_purged')publication=await portability.beginPublication(owner,bookId,job.privateGeneration||0,{editionIds:[edition.id],clipIds:[clipId]});
     if(claim&&error.code!=='audio_purged')await mutate(assetKey(clipId),null,asset=>{
      if(asset?.lease?.token!==token)return null;
      if(temporary||!dispatched&&error.code==='cancelled'){asset.status='pending';asset.lease=null;delete asset.submittedAt;return null;}
      asset.status=error.code==='stale_source'||error.submissionState==='rejected'||!dispatched?'failed':'unknown';asset.retryable=asset.status==='failed'&&(error.submissionState==='rejected'||!dispatched);
      if(typeof error.providerRequestId==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(error.providerRequestId))asset.providerRequestId=error.providerRequestId;
      if(privacyRejected)delete asset.submittedAt;
      asset.error=safeError(error);asset.lease=null;return null;
     });
     if(claim&&dispatched&&typeof error.providerRequestId==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(error.providerRequestId)){const key=dispatchKey(clipId,claim.requestId);await mutate(key,{},receipt=>{if(receipt.assetId===clipId&&receipt.ownerHash===hash(account(owner))&&receipt.requestId===claim.requestId)receipt.providerRequestId=error.providerRequestId;return null;});}
     if(temporary){status='queued';retryAt=Math.max(clock()+60000,Number(error.retryAt)||clock()+86400000);failure=error;break;}
     if(error.code==='stale_source'||error.code==='audio_purged')throw error;
     if(error.code!=='cancelled'){status=!dispatched||error.submissionState==='rejected'?'failed':'unknown';failure=error;}
     if(retryClipId)await finishRetry(clipId);
     break;
    }finally{try{if(publication)await portability.endPublication(owner,bookId,publication);}finally{await poolRelease(token);}}
   }
   if(cursor>=job.clipIds.length)status='ready';
  }catch(error){status=error.code==='stale_source'?'stale':'failed';failure=error;}
  await saveProgress(owner,bookId,id,cursor,status,failure,retryAt);return count;
 }
 async function tick({jobId,owner,bookId}={}){
  const queue=jobId?[{id:jobId,owner,bookId,status:'generating'}]:(await store.read(bookAudioQueueKey,{jobs:[]})).jobs.filter(j=>active(j.status)&&!(j.retryAt>clock())).sort((a,b)=>(a.priority??1)-(b.priority??1)||String(a.createdAt).localeCompare(String(b.createdAt)));
  let processed=0;const deadline=Date.now()+80000;
  for(const row of queue){
   if(!row.owner?.id||!row.bookId||Date.now()+60000>deadline)continue;
   const key=row.owner.id+'|'+row.bookId+'|'+row.id;
   if(running.has(key)){await running.get(key);continue;}
   processed+=await run(row.owner,row.bookId,row.id,deadline);
  }
  return {processed,pending:await hasPending()};
 }
 async function hasPending(){
  const jobs=(await store.read(bookAudioQueueKey,{jobs:[]})).jobs.filter(j=>active(j.status)&&!(j.retryAt>clock()));
  if(!jobs.length)return false;
  const pool=await store.read(poolKey,{leases:[]}),leases=pool.leases.filter(l=>l.expiresAt>clock());
  for(const job of jobs){
   if(!job.nextClipId)return true;
   const asset=await store.read(assetKey(job.nextClipId),{status:'pending'});
   if(['ready','unknown','failed'].includes(asset.status))return true;
   if((asset.status==='pending'||asset.lease?.expiresAt<=clock())&&leases.length<2&&!leases.some(l=>l.ownerHash===hash(job.owner.id)))return true;
  }
  return false;
 }
 async function nextWakeAt(){
  const jobs=(await store.read(bookAudioQueueKey,{jobs:[]})).jobs.filter(j=>active(j.status));if(!jobs.length)return null;
  const times=jobs.filter(j=>j.retryAt>clock()).map(j=>j.retryAt),pool=await store.read(poolKey,{leases:[]});
  times.push(...pool.leases.filter(l=>l.expiresAt>clock()).map(l=>l.expiresAt));return times.length?Math.min(...times):null;
 }
 async function reconciliationProvenance(owner,bookId,edition,clip){
  if(clip.reconciliationAllowed===false||typeof clip.requestId!=='string'||!new RegExp('^book-audio:'+clip.id+':[1-9][0-9]*$').test(clip.requestId)||!Number.isFinite(Date.parse(clip.submittedAt)))return false;
  const receipt=await store.read(dispatchKey(clip.id,clip.requestId),null);
  if(receipt){
   const valid=receipt.kind==='book-audio-local-dispatch'&&receipt.assetId===clip.id&&receipt.requestId===clip.requestId&&receipt.bookHash===hash(bookId)&&receipt.provider===edition.identity.provider&&receipt.model===edition.identity.model&&receipt.configFingerprint===edition.identity.configFingerprint&&receipt.textHash===clip.textHash&&Number.isFinite(Date.parse(receipt.submittedAt));
   if(!valid)return false;
   if(edition.sharing==='private')return receipt.sharing==='private'&&receipt.ownerHash===hash(account(owner))&&!!clip.providerRequestId&&receipt.providerRequestId===clip.providerRequestId;
   return receipt.sharing==='catalog';
  }
  // The pre-release catalog worker used the provider's durable dispatch meter.
  // It is server-owned, owner/model/time/asset-bound, and never restored from JSON.
  if(edition.sharing!=='catalog')return false;
  const legacy=await store.read('book-audio/receipts/v1/'+hash(account(owner))+'/'+hash(clip.requestId),null),start=Date.parse(legacy?.startedAt),submitted=Date.parse(clip.submittedAt);
  return !!legacy&&legacy.id===clip.requestId&&legacy.ownerId===account(owner)&&legacy.feature==='book-audio'&&legacy.provider===edition.identity.provider&&legacy.model===edition.identity.model&&['unknown','completed'].includes(legacy.status)&&Number.isFinite(start)&&start>=submitted-10000&&start<=submitted+300000;
 }
 async function reconcileJob(owner,bookId,id,{throttle=false}={}){
  let job=await readJob(owner,bookId,id);await assertCurrent(owner,bookId,job);
  if(['cancelled','stale'].includes(job.status))return response(job,await recover(job.editionId,job.clipIds));
  if(typeof provider?.reconcile!=='function')throw audioError('当前声音服务暂不支持核对历史记录。',503,'reconciliation_unavailable');
  const claimed=await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{const current=data.jobs.find(j=>j.id===id);if(throttle&&current.nextReconcileAt>clock())return false;current.nextReconcileAt=clock()+60000;return true;});
  if(!claimed)return response(job,await recover(job.editionId,job.clipIds));
  const ownerId=account(owner),record=recordWorkerCall||((facts)=>mutate('book-audio/receipts/v1/'+hash(ownerId)+'/'+hash(facts.id),{},receipt=>{Object.assign(receipt,facts);return null;}));
  return withExecutionAuthority({ownerId,bookId,contentVersion:job.request.contentVersion,bookAudioJobId:id},()=>withProviderMeter({ownerId,feature:'book-audio',funding:'sponsored',record},async()=>{
   const edition=await recover(job.editionId,job.clipIds);let recovered=0;
   if(config(edition.identity.language)?.configFingerprint!==edition.identity.configFingerprint)throw audioError('这份声音的制作配置已经变化，尚未核对旧请求。',409,'configuration_changed');
   for(const clip of edition.clips){
    // A private upload cannot borrow another account's same-text provider
    // history. Only a captured request receipt proves its original submission.
    if(clip.status!=='unknown'||!await reconciliationProvenance(owner,bookId,edition,clip))continue;const token=randomUUID();
    let publication=edition.sharing==='private'?await portability.beginPublication(owner,bookId,job.privateGeneration||0,{editionIds:[edition.id],clipIds:[clip.id]}):null;
    const asset=await mutate(assetKey(clip.id),null,asset=>{normalizeAsset(asset);if(asset?.status!=='unknown'||asset.reconciliationLease?.expiresAt>clock())return null;asset.reconciliationLease={token,expiresAt:clock()+85000};return asset;});if(!asset){if(publication)await portability.endPublication(owner,bookId,publication);continue;}
    try{
     const authorize=async scope=>{if(scope&&(scope.bookId&&scope.bookId!==bookId||scope.contentVersion&&scope.contentVersion!==job.request.contentVersion||scope.type&&scope.type!=='book-speech'))return false;const fresh=await readJob(owner,bookId,id);if(['cancelled','stale'].includes(fresh.status))return false;await assertCurrent(owner,bookId,fresh);return true;};
     if(!await authorize())break;
     const result=await withBackendExecutionAuthority(owner,authorize,()=>provider.reconcile({operation:'reconcile',text:clip.text,submittedAt:asset.submittedAt,providerRequestId:asset.providerRequestId||undefined,submissionRequestId:asset.requestId,requestId:'book-audio-reconcile:'+randomUUID(),bookId,contentVersion:job.request.contentVersion,editionId:job.editionId,clipId:clip.id}));
     if(!result)continue;await assertCurrent(owner,bookId,job);
     if(result.configFingerprint&&result.configFingerprint!==edition.identity.configFingerprint||result.model&&result.model!==edition.identity.model||result.providerVoice&&result.providerVoice!==edition.identity.voice)throw stale();
     const durationSeconds=bookAudioDuration(result),sha256=hash(result.bytes);
     if(edition.sharing==='private'&&!publication)publication=await portability.beginPublication(owner,bookId,job.privateGeneration||0,{editionIds:[edition.id],clipIds:[clip.id]});
     const candidate=blobKey(edition.id,clip.id,sha256);if(publication)await portability.addPublicationTargets(owner,bookId,job.privateGeneration||0,publication,{blobKeys:[candidate]});
     await store.putBlob(candidate,result.bytes);await assertCurrent(owner,bookId,job);
     const accepted=await withCandidateDelivery(result,()=>mutate(assetKey(clip.id),null,asset=>{if(asset?.status!=='unknown'||asset.reconciliationLease?.token!==token)return false;Object.assign(asset,{status:'ready',mimeType:result.mimeType,bytes:result.bytes.length,sha256,blobSha256:sha256,durationSeconds,generationId:typeof result.generationId==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(result.generationId)?result.generationId:null,historyItemId:typeof result.historyItemId==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(result.historyItemId)?result.historyItemId:null,reconciledAt:new Date(clock()).toISOString(),generatedAt:asset.submittedAt||new Date(clock()).toISOString(),lease:null});delete asset.error;delete asset.retryable;delete asset.reconciliationLease;return true;}),{accept:value=>value===true});if(accepted)recovered++;
    }catch(error){
     if(error.code!=='audio_purged')await mutate(assetKey(clip.id),null,asset=>{if(asset?.status==='unknown'&&asset.reconciliationLease?.token===token)asset.reconciliationError={code:'reconciliation_unavailable',message:'尚未找到并验证唯一的制作回执，未重复提交。'};return null;});
     if(error.code==='stale_source'||error.code==='audio_purged')throw error;
    }finally{
     try{const current=await store.read(assetKey(clip.id),null);if(current?.reconciliationLease?.token===token)await mutate(assetKey(clip.id),null,asset=>{if(asset?.reconciliationLease?.token===token)delete asset.reconciliationLease;return null;});}finally{if(publication)await portability.endPublication(owner,bookId,publication);}
    }
   }
   job=await readJob(owner,bookId,id);const latest=await recover(job.editionId,job.clipIds),saved=await updateJob(owner,bookId,job,latest);if(runnable(saved))wake(owner,bookId,id);return {...response(saved,latest),reconciliation:{recovered,unresolved:latest.clips.filter(c=>c.status==='unknown').length}};
  }));
 }
 const portability=createBookAudioPortability({store,mutate,hash,account,accountKey,editionKey,assetKey,blobKey,getBook,describe,select,recover,editionConfiguration,config,queueKey:bookAudioQueueKey,clock});
 return {prepare,getJob,cancelJob,cancelRequest,reconcileJob,retryUnknown,getManifest,getClip,tick,hasPending,nextWakeAt,capabilities,playbackCapabilities,store,exportBook:portability.exportBook,validateBookBackup:portability.validateBookBackup,restoreBook:portability.restoreBook,purgeBook:portability.purgeBook};
}

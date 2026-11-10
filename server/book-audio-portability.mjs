import {randomUUID} from 'node:crypto';
import {audioError,audioValueEqual} from './audio-content.mjs';
import {bookAudioDuration} from './book-audio-provider.mjs';

const maxBackupBytes=256*1024*1024;
const invalid=()=>audioError('书籍声音备份的文字、版本、范围或文件校验不一致，未恢复声音。',400,'invalid_book_audio_backup');
const purged=()=>audioError('这本书的私人声音已清除，请重新发起准备。',409,'audio_purged');
const emptyPurge=()=>({epoch:0,status:null,publishers:[],editionIds:[],clipIds:[],blobKeys:[],documentKeys:[]});
const clipFields=['chapterId','passageId','start','end','text','textHash','sourceHash','textRepresentation','language','variant'];
const only=(value,keys)=>Object.fromEntries(keys.map(k=>[k,value[k]]));

export function createBookAudioPortability(ctx){
 const {store,mutate,hash,account,accountKey,editionKey,assetKey,blobKey,getBook,describe,select,recover,editionConfiguration,config,queueKey,clock}=ctx;
 const purgeKey=(owner,bookId)=>'book-audio/purges/v1/'+hash(account(owner))+'/'+hash(bookId);
 const purgeState=(owner,bookId)=>store.read(purgeKey(owner,bookId),emptyPurge());
 async function assertGeneration(owner,bookId,epoch){const state=await purgeState(owner,bookId);if(state.epoch!==epoch||state.status==='purging')throw purged();}
 const mergeTargets=(state,targets)=>{for(const key of ['editionIds','clipIds','blobKeys','documentKeys'])state[key]=[...new Set([...(state[key]||[]),...(targets[key]||[])])];};
 async function beginPublication(owner,bookId,epoch,targets={}){
  const token=randomUUID();await mutate(purgeKey(owner,bookId),emptyPurge(),state=>{if(state.epoch!==epoch||state.status==='purging')throw purged();mergeTargets(state,targets);state.publishers.push({token,epoch,editionIds:targets.editionIds||[],clipIds:targets.clipIds||[],blobKeys:targets.blobKeys||[],documentKeys:targets.documentKeys||[]});return null;});return token;
 }
 async function addPublicationTargets(owner,bookId,epoch,token,targets){await mutate(purgeKey(owner,bookId),emptyPurge(),state=>{const publication=state.publishers.find(p=>p.token===token);if(!publication||state.epoch!==epoch||state.status==='purging')throw purged();mergeTargets(state,targets);mergeTargets(publication,targets);return null;});}
 async function cancelOwnedJobs(owner,bookId,contentVersion=null){
  await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{for(const job of data.jobs){if(['queued','generating'].includes(job.status))job.status='cancelled';if(!data.cancelledRequests.includes(job.idempotencyKey))data.cancelledRequests.push(job.idempotencyKey);}if(contentVersion){const key='import-'+hash(JSON.stringify([account(owner),bookId,contentVersion]));if(!data.cancelledRequests.includes(key))data.cancelledRequests.push(key);}return null;});
  await mutate(queueKey,{jobs:[]},queue=>{queue.jobs=queue.jobs.filter(j=>j.owner.id!==account(owner)||j.bookId!==bookId);return null;});
 }
 async function removeTargets(editionIds,clipIds,blobKeys=[],documentKeys=[]){
  for(const key of new Set([...blobKeys,...clipIds.map(id=>blobKey(null,id))]))await store.deleteBlob(key);
  for(const id of clipIds)await store.deleteDocument(assetKey(id));
  for(const id of editionIds)await store.deleteDocument(editionKey(id));
  for(const key of documentKeys)await store.deleteDocument(key);
 }
 async function endPublication(owner,bookId,token){
  const state=await purgeState(owner,bookId),publication=state.publishers.find(p=>p.token===token);if(!publication)return;
  if(state.epoch!==publication.epoch){await cancelOwnedJobs(owner,bookId);await removeTargets(publication.editionIds,publication.clipIds,publication.blobKeys,publication.documentKeys);}
  await mutate(purgeKey(owner,bookId),emptyPurge(),current=>{current.publishers=current.publishers.filter(p=>p.token!==token);return null;});
 }
 async function candidates(owner,bookId,book){
  const data=await store.read(accountKey(owner,bookId),{jobs:[],editionIds:[]}),original=await describe(owner,bookId,{contentVersion:book.contentVersion,variant:'original'});
  return [...new Set([original.editionId,...(data.editionIds||[]),...data.jobs.map(j=>j.editionId)])];
 }
 async function exportBook(owner,bookId,{includeAudio=true}={}){
  account(owner);if(typeof includeAudio!=='boolean')throw invalid();const book=await getBook(owner,bookId),editions=[],files=new Map(),skipped=[];
  for(const id of await candidates(owner,bookId,book)){
   const saved=await store.read(editionKey(id),null);if(!saved)continue;
   if(saved.sharing!=='catalog'&&!saved.identity.scope.startsWith('account:'+hash(account(owner))+':'))continue;
   let descriptor;try{descriptor=await describe(owner,bookId,{contentVersion:saved.identity.contentVersion,variant:saved.identity.variant,targetLanguage:saved.identity.targetLanguage},editionConfiguration(saved.identity),null,saved.sharing==='private');if(descriptor.editionId!==id)throw audioError('changed',409,'stale_source');}catch(error){if([404,409].includes(error?.status)){skipped.push({editionId:id,reason:'stale_source'});continue;}throw error;}
   const current=await recover(id),clips=[];
   for(const clip of current.clips){
    const unknown=clip.status==='unknown'||clip.status==='generating'&&!!clip.submittedAt,clean={id:clip.id,...only(clip,clipFields),status:clip.status==='ready'?'ready':unknown?'unknown':'pending'};
    if(unknown){if(typeof clip.requestId==='string')clean.requestId=clip.requestId;if(typeof clip.submittedAt==='string')clean.submittedAt=clip.submittedAt;if(typeof clip.providerRequestId==='string')clean.providerRequestId=clip.providerRequestId;}
    if(clip.status==='ready'){
     Object.assign(clean,only(clip,['mimeType','bytes','sha256','durationSeconds','generatedAt']));
     if(includeAudio&&!files.has(clip.sha256)){if(clip.blobSha256&&clip.blobSha256!==clip.sha256)throw invalid();const bytes=Buffer.from(await store.blob(blobKey(id,clip.id,clip.blobSha256)));if(hash(bytes)!==clip.sha256||bytes.length!==clip.bytes||Math.abs(bookAudioDuration({bytes,mimeType:clip.mimeType})-clip.durationSeconds)>0.000001)throw invalid();files.set(clip.sha256,{sha256:clip.sha256,mimeType:clip.mimeType,bytes:bytes.length,durationSeconds:clip.durationSeconds,base64:bytes.toString('base64')});}
    }
    clips.push(clean);
   }
   editions.push({id:current.id,identity:current.identity,sharing:current.sharing,clips});
  }
  const result={kind:'leafhour-book-audio-backup',schemaVersion:1,bookId,contentVersion:book.contentVersion,includeAudio,editions,audio:[...files.values()],skipped};if(Buffer.byteLength(JSON.stringify(result))>maxBackupBytes)throw audioError('书籍声音备份超过 256 MB，请分开保留下载文件或仅导出清单。',413,'backup_too_large');return result;
 }
 async function validate(owner,bookId,backup,{book:trustedBook}={}){
  account(owner);const book=trustedBook||await getBook(owner,bookId);
  if(!backup||backup.kind!=='leafhour-book-audio-backup'||backup.schemaVersion!==1||book.bookId!==bookId||backup.bookId!==bookId||backup.contentVersion!==book.contentVersion||typeof backup.includeAudio!=='boolean'||!Array.isArray(backup.editions)||backup.editions.length>1000||!Array.isArray(backup.audio)||backup.audio.length>10000||Buffer.byteLength(JSON.stringify(backup))>maxBackupBytes)throw invalid();
  const files=new Map(),references=new Set(),validated=[];
  for(const f of backup.audio){
   if(!f||!/^([a-f0-9]{64})$/.test(f.sha256)||files.has(f.sha256)||!['audio/mpeg','audio/wav'].includes(f.mimeType)||!Number.isSafeInteger(f.bytes)||f.bytes<1||f.bytes>4000000||typeof f.base64!=='string'||f.base64.length>5400000||f.base64.length%4!==0||/[^A-Za-z0-9+/=]/.test(f.base64)||!Number.isFinite(f.durationSeconds)||f.durationSeconds<=0)throw invalid();
   const bytes=Buffer.from(f.base64,'base64');if(bytes.toString('base64')!==f.base64||bytes.length!==f.bytes||hash(bytes)!==f.sha256||Math.abs(bookAudioDuration({bytes,mimeType:f.mimeType})-f.durationSeconds)>0.000001)throw invalid();files.set(f.sha256,{...f,bytes});
  }
  const ids=new Set();
  for(const incoming of backup.editions){
   const identity=incoming?.identity;
   if(!identity||!/^([a-f0-9]{64})$/.test(incoming.id)||hash(identity)!==incoming.id||ids.has(incoming.id)||!['catalog','private'].includes(incoming.sharing)||!Array.isArray(incoming.clips)||!incoming.clips.length||incoming.clips.length>10000||identity.bookId!==bookId||identity.contentVersion!==book.contentVersion||!['original','literal','interpretive'].includes(identity.variant)||identity.schemaVersion!==1||identity.segmentationVersion!=='source-plain-fixed-1200-v3'||typeof identity.scope!=='string'||identity.scope.length>768)throw invalid();ids.add(incoming.id);
   if(incoming.sharing==='catalog'&&(identity.scope!=='catalog:'+bookId||identity.variant!=='original')||incoming.sharing==='private'&&!/^account:[a-f0-9]{64}:/.test(identity.scope))throw invalid();
   const configuration=editionConfiguration(identity);for(const value of Object.values(configuration))if(typeof value!=='string'||!value||value.length>256||/[\u0000-\u001f]/.test(value))throw invalid();
   // A backup is untrusted user input, never a platform publication signature.
   const forcePrivate=true;
   const descriptor=await describe(owner,bookId,{contentVersion:book.contentVersion,variant:identity.variant,targetLanguage:identity.targetLanguage},configuration,book,forcePrivate),expected={...descriptor.identity,scope:identity.scope};
   if(!audioValueEqual(identity,expected))throw invalid();
   const clips=[],clipIds=new Set();
   for(const clip of incoming.clips){
    if(!clip||clipIds.has(clip.id)||!['ready','pending','unknown'].includes(clip.status)||!Number.isInteger(clip.start)||clip.start<0||clip.requestId!==undefined&&(typeof clip.requestId!=='string'||!/^[A-Za-z0-9_.:@/-]{1,160}$/.test(clip.requestId)))throw invalid();clipIds.add(clip.id);
    if(clip.submittedAt!==undefined&&(typeof clip.submittedAt!=='string'||!Number.isFinite(Date.parse(clip.submittedAt)))||clip.providerRequestId!==undefined&&(typeof clip.providerRequestId!=='string'||!/^[A-Za-z0-9_-]{1,256}$/.test(clip.providerRequestId)))throw invalid();
    const request={chapterId:clip.chapterId,scope:'window',from:{passageId:clip.passageId,start:clip.start},throughPassageId:clip.passageId};
    const actual=select(descriptor,request).clips.find(c=>c.start===clip.start&&c.end===clip.end),foreign=select({...descriptor,identity:expected},request).clips.find(c=>c.start===clip.start&&c.end===clip.end);
    if(!actual||!foreign||foreign.id!==clip.id||!audioValueEqual(only(clip,clipFields),only(actual,clipFields)))throw invalid();
    let file=null;if(clip.status==='ready'){
     if(!/^[a-f0-9]{64}$/.test(clip.sha256)||!['audio/mpeg','audio/wav'].includes(clip.mimeType)||!Number.isSafeInteger(clip.bytes)||clip.bytes<1||clip.bytes>4000000||!Number.isFinite(clip.durationSeconds)||clip.durationSeconds<=0)throw invalid();
     file=files.get(clip.sha256)||null;if(backup.includeAudio&&!file)throw invalid();if(file&&(file.mimeType!==clip.mimeType||file.bytes.length!==clip.bytes||Math.abs(file.durationSeconds-clip.durationSeconds)>0.000001))throw invalid();references.add(clip.sha256);
    }
    if(clip.generatedAt!==undefined&&(typeof clip.generatedAt!=='string'||!Number.isFinite(Date.parse(clip.generatedAt))))throw invalid();
    clips.push({metadata:actual,file,unknown:clip.status==='unknown',requestId:clip.requestId||null,providerRequestId:clip.providerRequestId||null,submittedAt:clip.submittedAt||null,generatedAt:clip.generatedAt||null});
   }
   validated.push({id:descriptor.editionId,identity:descriptor.identity,sharing:descriptor.shared?'catalog':'private',purgeGeneration:descriptor.purgeGeneration,clips});
  }
  if([...files.keys()].some(id=>!references.has(id)))throw invalid();
  return {editions:validated,skipped:Array.isArray(backup.skipped)?backup.skipped.filter(row=>typeof row?.editionId==='string'&&row.reason==='stale_source').map(row=>({editionId:row.editionId,reason:'stale_source'})):[]};
 }
 async function validateBookBackup(owner,bookId,backup,options){const checked=await validate(owner,bookId,backup,options);return {editions:checked.editions.length,clips:checked.editions.reduce((n,e)=>n+e.clips.length,0),skipped:checked.skipped};}
 async function restoreBook(owner,bookId,backup){
  const checked=await validate(owner,bookId,backup),privateEditions=checked.editions.filter(e=>e.sharing==='private'),state=await purgeState(owner,bookId);
  const token=privateEditions.length?await beginPublication(owner,bookId,state.epoch,{editionIds:privateEditions.map(e=>e.id),clipIds:privateEditions.flatMap(e=>e.clips.map(c=>c.metadata.id)),blobKeys:privateEditions.flatMap(e=>e.clips.filter(c=>c.file).map(c=>blobKey(e.id,c.metadata.id,c.file.sha256)))}):null;
  try{
   for(const edition of checked.editions){
    if(edition.sharing==='private')await assertGeneration(owner,bookId,edition.purgeGeneration);
    for(const {metadata,file,unknown,requestId,providerRequestId,submittedAt,generatedAt} of edition.clips){
     const existing=await store.read(assetKey(metadata.id),null);if(existing?.status==='ready'||!file&&['generating','unknown'].includes(existing?.status))continue;
     if(file)await store.putBlob(blobKey(edition.id,metadata.id,file.sha256),file.bytes);
     if(edition.sharing==='private')await assertGeneration(owner,bookId,edition.purgeGeneration);
     await mutate(assetKey(metadata.id),{status:'pending'},asset=>{if(asset.status==='ready'||!file&&['generating','unknown'].includes(asset.status))return null;if(file)Object.assign(asset,{status:'ready',mimeType:file.mimeType,bytes:file.bytes.length,sha256:file.sha256,blobSha256:file.sha256,durationSeconds:file.durationSeconds,generationId:null,generatedAt:generatedAt||new Date(clock()).toISOString(),lease:null});else if(unknown)Object.assign(asset,{status:'unknown',requestId,providerRequestId,submittedAt,reconciliationAllowed:false,lease:null,error:{code:'provider_unknown',message:'迁移前的声音请求结果尚未确认，未重复提交。'}});return null;});
    }
    await mutate(editionKey(edition.id),{id:edition.id,identity:edition.identity,sharing:edition.sharing,clips:[],createdAt:new Date(clock()).toISOString()},saved=>{for(const clip of edition.clips)if(!saved.clips.some(c=>c.id===clip.metadata.id))saved.clips.push(clip.metadata);return null;});
   }
   if(privateEditions.length)await assertGeneration(owner,bookId,state.epoch);
   await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[],editionIds:[]},data=>{data.editionIds=[...new Set([...(data.editionIds||[]),...checked.editions.map(e=>e.id)])];data.restoredEditionIds=[...new Set([...(data.restoredEditionIds||[]),...checked.editions.map(e=>e.id)])];return null;});
   return {editions:checked.editions.length,clips:checked.editions.reduce((n,e)=>n+e.clips.length,0),editionIds:checked.editions.map(e=>e.id),skipped:checked.skipped};
  }finally{if(token)await endPublication(owner,bookId,token);}
 }
 async function purgeBook(owner,bookId){
  account(owner);const book=await getBook(owner,bookId);
  if(typeof store.deleteBlob!=='function'||typeof store.deleteDocument!=='function')throw audioError('当前存储暂不支持实际清除声音文件。',503,'purge_unavailable');
  // Fence FIRST. Publication inventories persist after their writer finishes,
  // so even failed admission/registration and CAS-losing blobs stay discoverable.
  await mutate(purgeKey(owner,bookId),emptyPurge(),state=>{
   if(state.status!=='purging')state.epoch++;
   state.status='purging';state.purgedAt=new Date(clock()).toISOString();
   for(const publication of state.publishers)mergeTargets(state,publication);return null;
  });
  const data=await store.read(accountKey(owner,bookId),{jobs:[],editionIds:[]}),legacy={editionIds:[],clipIds:[],blobKeys:[]};
  for(const id of new Set([...(data.editionIds||[]),...data.jobs.map(j=>j.editionId)])){
   const edition=await store.read(editionKey(id),null);
   if(edition?.sharing==='private'&&edition.identity.scope.startsWith('account:'+hash(account(owner))+':')){
    legacy.editionIds.push(id);
    for(const c of edition.clips){legacy.clipIds.push(c.id);const asset=await store.read(assetKey(c.id),null);if(asset?.blobSha256)legacy.blobKeys.push(blobKey(id,c.id,asset.blobSha256));}
   }
  }
  const state=await mutate(purgeKey(owner,bookId),emptyPurge(),state=>{mergeTargets(state,legacy);for(const publication of state.publishers)mergeTargets(state,publication);return state;});
  await cancelOwnedJobs(owner,bookId,book.contentVersion);
  await removeTargets(state.editionIds,state.clipIds,state.blobKeys,state.documentKeys);
  const latest=await purgeState(owner,bookId);
  if(latest.publishers.length)return {status:'purging',editions:state.editionIds.length,clips:state.clipIds.length};
  await mutate(accountKey(owner,bookId),{jobs:[],cancelledRequests:[]},data=>{
   data.editionIds=(data.editionIds||[]).filter(id=>!state.editionIds.includes(id));
   data.restoredEditionIds=(data.restoredEditionIds||[]).filter(id=>!state.editionIds.includes(id));
   data.jobs=data.jobs.filter(job=>!state.editionIds.includes(job.editionId));return null;
  });
  const finished=await mutate(purgeKey(owner,bookId),emptyPurge(),state=>{if(state.publishers.length)return false;state.status='purged';state.editionIds=[];state.clipIds=[];state.blobKeys=[];state.documentKeys=[];return true;});
  return {status:finished?'purged':'purging',editions:state.editionIds.length,clips:state.clipIds.length};
 }

 return {exportBook,validateBookBackup,restoreBook,purgeBook,purgeState,assertGeneration,beginPublication,addPublicationTargets,endPublication};
}

// The player owns subscriptions and downloads; the edition owns saved audio.
// A pause cancels only this player's bounded jobs, never the completed assets.
const pending=status=>['pending','preparing','generating','queued','running'].includes(status);
const unconfirmed=job=>job.status==='unknown'||job.clips?.some(clip=>clip.status==='unknown');
const failure=(message,code)=>Object.assign(Error(message),{code});
const encode=value=>encodeURIComponent(value);
const resumeAnchorKeys=['id','chapterId','passageId','start','end','sourceHash','textRepresentation'];
const resumeAnchor=clip=>Object.fromEntries(resumeAnchorKeys.map(key=>[key,clip[key]]));
export function bookAudioResumeInput(saved,{ownerId,book}){
 if(saved?.kind!=='book-edition'||!ownerId||saved.ownerId!==ownerId||saved.bookId!==book.bookId||saved.contentVersion!==book.contentVersion||!/^[-\w]{1,128}$/.test(saved.editionId||'')||!['original','literal','interpretive'].includes(saved.variant)||saved.variant==='original'&&saved.targetLanguage!==null||saved.variant!=='original'&&!['zh','en','ja','ko','fr','de','es'].includes(saved.targetLanguage)||!saved.clip?.id||!Array.isArray(saved.clipIds)||saved.clipIds.length<1||saved.clipIds.length>16||saved.clipIds[0]!==saved.clip.id||new Set(saved.clipIds).size!==saved.clipIds.length||!Number.isFinite(saved.seconds)||saved.seconds<0||saved.seconds>86400)return null;
 return {batch:true,contentVersion:saved.contentVersion,chapterId:saved.clip.chapterId,language:saved.variant==='original'?'en':'zh',variant:saved.variant,targetLanguage:saved.targetLanguage,from:{passageId:saved.clip.passageId,start:saved.clip.start}};
}
export async function bookAudioHash(value,crypto=globalThis.crypto){
 const bytes=typeof value==='string'?new TextEncoder().encode(value):value;
 return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),n=>n.toString(16).padStart(2,'0')).join('');
}
export function bookAudioInput(input,book){
 const original=input.language==='en';
 const targetLanguage=input.targetLanguage||book.targetLanguage||book.translationTargetLanguage||book.reading?.targetLanguage||'zh';
 return {contentVersion:input.contentVersion,chapterId:input.chapterId,variant:original?'original':input.variant,...(!original?{targetLanguage}:{}),from:{...input.from},scope:'window'};
}
export async function validateBookAudioClips(job,{book,input,ensurePassages=async()=>{},current=()=>true}){
 if(!job?.id||!job.editionId||job.bookId!==book().bookId||job.contentVersion!==input.contentVersion||!Array.isArray(job.clips))throw failure('Audio source changed','stale_source');
 await ensurePassages(job.clips.map(clip=>clip.passageId));if(!current())return;
 const actual=book();if(actual.contentVersion!==input.contentVersion)throw failure('Audio source changed','stale_source');
 if(job.variant!==undefined&&job.variant!==input.variant||job.targetLanguage!==undefined&&job.targetLanguage!==(input.variant==='original'?null:input.targetLanguage))throw failure('Audio layer changed','stale_source');
 const rows=new Map(actual.sections.flatMap(section=>section.paragraphs.map(p=>[p.id,{...p,chapterId:section.chapterId}])));
 for(const clip of job.clips){
  if(clip.status==='ready'&&(!/^[a-f0-9]{64}$/.test(clip.sha256||'')||!Number.isSafeInteger(clip.bytes)||clip.bytes<=0||!/^audio\/[\w.+-]+$/.test(clip.mimeType||'')||!Number.isFinite(clip.durationSeconds)||clip.durationSeconds<=0))throw failure('Audio manifest incomplete','invalid_manifest');
  const row=rows.get(clip.passageId),translation=input.variant==='original'?null:input.targetLanguage==='zh'?row?.translations?.[input.variant]:row?.translationsByLanguage?.[input.targetLanguage]?.[input.variant];
  const raw=input.variant==='original'?row?.original:translation?.text;
  if(!row||row.chapterId!==clip.chapterId||typeof raw!=='string'||translation?.sourceVersion&&translation.sourceVersion!==input.contentVersion||!Number.isSafeInteger(clip.start)||!Number.isSafeInteger(clip.end)||clip.start<0||clip.end<=clip.start||typeof clip.text!=='string'||clip.text.length!==clip.end-clip.start||clip.textRepresentation!=='native-plain-v1'||await bookAudioHash(raw)!==clip.sourceHash)throw failure('Audio source changed','stale_source');
 }
}
export function createBookAudioPlayback({bookId,input,fetch:fetchAudio,current=()=>true,mayPrepare=()=>true,validate=async()=>{},onUpdate=()=>{},onError=()=>{},uuid=()=>globalThis.crypto.randomUUID(),clock=()=>Date.now(),setTimer=setTimeout,clearTimer=clearTimeout}){
 const base='/api/library/books/'+encode(bookId)+'/audio/editions',windows=[],blobs=new Map(),downloading=new Set(),consumers=new Map();
 let disposed=false,desired=true,generation=0,pumping=false,filling=false,position={index:0,seconds:0,speed:1},sequence=0;
 const live=()=>!disposed&&desired&&current();
 const canPrepare=()=>live()&&mayPrepare()&&!windows.some(window=>window.uncertain);
 const retryDelay=window=>window.job?.status==='queued'&&Number.isSafeInteger(window.job.retryAt)?Math.max(0,window.job.retryAt-clock()):0;
 const clips=()=>{const seen=new Set();return windows.flatMap(window=>(window.job?.clips||[]).filter(clip=>!seen.has(clip.id)&&seen.add(clip.id)).map(clip=>({...clip,editionId:window.job.editionId})));};
 const active=()=>{const first=windows.find(window=>window.job)?.job,deferred=windows.find(window=>!window.cancelled&&retryDelay(window)>0);return first?{...first,id:'edition:'+first.editionId,mode:'book-edition',variant:input.variant,language:input.variant==='original'?'en':input.targetLanguage,targetLanguage:input.targetLanguage,clips:clips(),retryAt:deferred?.job.retryAt||null,status:deferred?'queued':windows.some(window=>window.inFlight||pending(window.job?.status))?'generating':windows.some(window=>window.failed)?'interrupted':first.status}:null;};
 const report=(error,window)=>{if(live())onError(Object.assign(error,window?{reconcile:()=>reconcileWindow(window)}:{}));};
 async function json(path,data,keepalive=false){
  const response=await fetchAudio(base+path,data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data),...(keepalive?{keepalive:true}:{})});
  const result=await response.json();if(!response.ok)throw Object.assign(failure(result.error||'Audio unavailable',result.code),{status:response.status});return result;
 }
 function cancelId(id){if(id)return json('/jobs/'+encode(id)+'/cancel',{},true).catch(()=>{});}
 function cancelWindow(window){
  clearTimer(window.timer);window.timer=null;
  if(window.owned===false||window.cancelled||window.job&&!pending(window.job.status))return;
  window.cancelled=true;
  // Durable cancel-by-key closes even a submitted request whose reply was lost.
  window.cancellation=json('/requests/'+encode(window.key)+'/cancel',{},true);
  window.cancellation.catch(()=>{});void cancelId(window.job?.id);
 }
 function publish(){if(!disposed&&current()){const value=active();if(value)onUpdate(value);}}
 async function checkClip(clip){const window=windows.find(window=>window.job?.editionId===clip.editionId&&window.job.clips.some(row=>row.id===clip.id));if(!window)throw failure('Audio source changed','stale_source');await validate({...window.job,clips:[clip]},()=>!disposed&&current(),window.input);if(disposed||!current())throw failure('Audio owner changed','stale_source');}
 function retainedBlobKeys(){
  const rows=clips(),keep=new Set();let seconds=0,bytes=0;
  for(let at=Math.max(0,position.index-1);at<rows.length&&keep.size<64;at++){
   const clip=rows[at];if(at>position.index+1&&(seconds>=180*position.speed||bytes+(clip.bytes||0)>32*1024*1024))break;
   keep.add(clip.editionId+'/'+clip.id);bytes+=clip.bytes||0;if(at>=position.index)seconds+=Math.max(0,(clip.durationSeconds||0)-(at===position.index?position.seconds:0));
  }
  return keep;
 }
 function evictBlobs(){const keep=retainedBlobKeys();for(const key of blobs.keys())if(!keep.has(key)&&!downloading.has(key)&&!consumers.get(key))blobs.delete(key);}
 async function getBlob(clip){
  const key=clip.editionId+'/'+clip.id;consumers.set(key,(consumers.get(key)||0)+1);
  try{
   await checkClip(clip);
   if(!blobs.has(key)){
    downloading.add(key);
    const task=(async()=>{const response=await fetchAudio(base+'/'+encode(clip.editionId)+'/clips/'+encode(clip.id));if(!response.ok)throw failure('Audio unavailable','clip_unavailable');const blob=await response.blob();if(blob.type!==clip.mimeType||blob.size!==clip.bytes||await bookAudioHash(await blob.arrayBuffer())!==clip.sha256)throw failure('Audio checksum failed','clip_corrupt');return blob;})();
    blobs.set(key,task);task.then(()=>{downloading.delete(key);evictBlobs();},()=>{downloading.delete(key);if(blobs.get(key)===task)blobs.delete(key);});
   }
   const blob=await blobs.get(key);await checkClip(clip);return blob;
  }finally{const count=(consumers.get(key)||1)-1;if(count)consumers.set(key,count);else consumers.delete(key);evictBlobs();}
 }
 function downloadAhead(){
  const rows=clips(),keep=retainedBlobKeys();evictBlobs();
  for(let at=position.index;at<rows.length;at++){
   const clip=rows[at];if(clip.status!=='ready'||!keep.has(clip.editionId+'/'+clip.id))break;
   if(!blobs.has(clip.editionId+'/'+clip.id))void getBlob(clip).catch(report);
  }
 }
 function bufferSeconds(){
  const rows=clips();let seconds=0;
  for(let at=position.index;at<rows.length;at++){
   const clip=rows[at];if(clip.status!=='ready')break;
   const duration=at===position.index&&Number.isFinite(position.duration)?position.duration:clip.durationSeconds||0;
   seconds+=Math.max(0,duration-(at===position.index?position.seconds:0));
  }
  return seconds/position.speed;
 }
 function schedule(window){
  clearTimer(window.timer);window.timer=null;
  if(live()&&!window.cancelled&&pending(window.job?.status))window.timer=setTimer(()=>{window.timer=null;return refresh(window);},Math.min(2_147_483_647,Math.max(750,retryDelay(window))));
 }
 async function validateWindow(window,job,valid){
  await validate(job,valid,window.input);
  if(!valid())return false;
  if(windows.some(row=>row.job&&row.job.editionId!==job.editionId))throw failure('Audio edition changed','stale_source');
  if(window.job)for(const previous of window.job.clips){const next=job.clips.find(clip=>clip.id===previous.id);if(!next||['text','start','end','sourceHash','passageId','chapterId','textRepresentation'].some(key=>next[key]!==previous[key]))throw failure('Audio source changed','stale_source');}
  return true;
 }
 function recordWindow(window,job){
  window.job=job;window.uncertain=unconfirmed(job);window.failed=job.status!=='ready'&&!pending(job.status);publish();
 }
 async function reconcileWindow(window){
  const key=window.key,id=window.job?.id;
  const result=await (id?json('/jobs/'+encode(id)):json('/prepare',{...window.input,idempotencyKey:key}));
  const valid=()=>!disposed&&current()&&!window.cancelled&&key===window.key;
  if(['ready','failed','cancelled','interrupted'].includes(result.status)&&!unconfirmed(result)){
   if(id&&result.id!==id)throw failure('Audio job changed','stale_source');
   if(valid()&&await validateWindow(window,result,valid))recordWindow(window,result);
   else if(disposed&&key===window.key)window.uncertain=false;
  }
  return result;
 }
 async function accept(window,job,version){
  const valid=()=>live()&&version===generation&&!window.cancelled;
  if(!valid()||!await validateWindow(window,job,valid)){void cancelId(job.id);return;}
  recordWindow(window,job);schedule(window);downloadAhead();
  if(window.uncertain||window.failed)report(failure('Audio preparation needs review',window.uncertain?'provider_unknown':'preparation_failed'),window);else void pump();
 }
 async function refresh(window){
  if(!live()||window.cancelled)return;
  // Long deadlines use bounded timers; a timer or clock change cannot poll early.
  if(retryDelay(window)>0){schedule(window);return;}const version=generation;
  if(window.resumePending){if(canPrepare())await prepareWindow(window);return;}
  try{await accept(window,await json('/jobs/'+encode(window.job.id)),version);}catch(error){if(live()&&version===generation&&!window.cancelled){window.failed=true;report(error);}}
 }
 async function prepareWindow(window){
  window.resumePending=false;window.inFlight=true;const version=generation,operation=Symbol();window.inFlightOperation=operation;
  try{await accept(window,await json('/prepare',{...window.input,idempotencyKey:window.key}),version);}
  catch(error){if(live()&&version===generation&&!window.cancelled&&window.inFlightOperation===operation){window.failed=true;window.uncertain=error.code==='provider_unknown'||!error.status&&!error.code;report(error,window);}}
  finally{if(window.inFlightOperation===operation){window.inFlight=false;window.inFlightOperation=null;if(live()&&version===generation&&!window.cancelled){publish();void pump();}}}
 }
 function append(from){
  const window={input:{...input,chapterId:from.chapterId||input.chapterId,from:{passageId:from.passageId,start:from.start}},key:uuid()+'-'+ ++sequence,timer:null,job:null,inFlight:false,cancelled:false};windows.push(window);return window;
 }
 async function pump(){
  if(!live()||pumping)return;pumping=true;
  try{
   downloadAhead();if(bufferSeconds()<120)filling=true;
   let count=0;
   while(canPrepare()&&filling&&count++<4){
    if(bufferSeconds()>=180){filling=false;break;}
    const last=windows.at(-1);if(!last?.job?.continuation||last.inFlight||last.failed||last.cancelled||windows.some(window=>retryDelay(window)>0)||windows.filter(window=>window.inFlight||pending(window.job?.status)).length>=2)break;
    const next=append(last.job.continuation);next.inFlight=true;publish();await prepareWindow(next);
   }
  }finally{pumping=false;}
 }
 function pause(){desired=false;generation++;for(const window of windows)cancelWindow(window);}
 return {
  nextUncertain(){const window=windows.find(row=>row.uncertain);return window?()=>reconcileWindow(window):null;},
  async start(){await prepareWindow(append(input.from));},
  async restore(saved){
   desired=false;generation++;const version=generation,manifest=await json('/'+encode(saved.editionId));
   if(disposed||!current()||version!==generation)return;
   if(manifest.editionId!==saved.editionId)throw failure('Audio edition changed','stale_source');
   const selected=saved.clipIds.map(id=>manifest.clips?.find(clip=>clip.id===id));
   if(selected.some(clip=>!clip||clip.status!=='ready')||resumeAnchorKeys.some(key=>selected[0]?.[key]!==saved.clip[key])||saved.seconds>selected[0].durationSeconds)throw failure('Audio position changed','stale_source');
   const job={...manifest,clips:selected,status:'ready',continuation:saved.continuation||null};
   await validate(job,()=>!disposed&&current()&&version===generation,input);if(disposed||!current()||version!==generation)return;
   const window=append(input.from);window.job=job;window.owned=false;position={...position,index:0,seconds:saved.seconds};publish();
  },
  checkpoint(index,seconds,speed=1){
   const rows=clips(),clip=rows[index];if(!clip||clip.status!=='ready')return null;
   const selected=[];let duration=0,at=index;
   for(;at<rows.length&&selected.length<16;at++){const next=rows[at];if(next.status!=='ready'||selected.length&&duration>=180*speed)break;selected.push(next.id);duration+=next.durationSeconds||0;}
   const next=rows[at],continuation=next?{chapterId:next.chapterId,passageId:next.passageId,start:next.start}:windows.at(-1)?.job?.continuation||null;
   return {editionId:clip.editionId,variant:input.variant,targetLanguage:input.variant==='original'?null:input.targetLanguage,clip:resumeAnchor(clip),clipIds:selected,seconds:Math.max(0,Math.min(Number.isFinite(seconds)?seconds:0,clip.durationSeconds)),continuation};
  },
  // Wait for cancellation before renewing work, then let cached media resume.
  // True preserves this media intent; it does not promise successful preparation.
  async resume(){
   if(disposed||!current())return false;desired=true;const version=++generation;
   for(const window of windows){
    if(!live()||version!==generation)return false;
    if(!canPrepare())return true;
    if(window.cancelled){
     try{await window.cancellation;}catch(error){
      if(!live()||version!==generation)return false;
      desired=false;onError(Object.assign(error,{reconcile:()=>window.job?json('/jobs/'+encode(window.job.id)):json('/prepare',{...window.input,idempotencyKey:window.key})}));
      // Stop cloud work while keeping already downloaded audio usable.
      return !disposed&&current()&&version===generation;
     }
     // Cancellation may finish after pause, disposal, an owner change or a newer resume.
     if(!live()||version!==generation)return false;
     if(!canPrepare())return true;
     window.cancelled=false;window.key=uuid()+'-'+ ++sequence;if(retryDelay(window)>0){window.resumePending=true;schedule(window);}else void prepareWindow(window);
    }
    else if(window.failed){if(window.job)void refresh(window);else void prepareWindow(window);}else schedule(window);
   }
   if(!live()||version!==generation)return false;
   publish();void pump();return true;
  },
  update(index,seconds,duration,speed=1){position={index,seconds:Number.isFinite(seconds)?Math.max(0,seconds):0,duration,speed:Number.isFinite(speed)&&speed>0?speed:1};evictBlobs();if(live())void pump();},
  getBlob,pause,
  dispose(){pause();disposed=true;blobs.clear();},
 };
}

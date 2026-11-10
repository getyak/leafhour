import {createHash} from 'node:crypto';
const QUEUE='book-audio/imports/v1',empty=()=>({jobs:[]});
const digest=value=>createHash('sha256').update(JSON.stringify(value)).digest('hex');

// Imports commit this small durable intent, not a chapter's hydrated audio state.
// Handoff to the edition queue is idempotent and repairable after host loss.
export function createBookAudioImports({store,service,getBook,preferences,clock=Date.now}){
 async function capture(owner,book){
  if(!owner?.id||book?.visibility!=='private'||!(await preferences.get(owner)).autoPrepareFirstChapter)return {eligible:false};
  const chapterId=book.readingStart?.chapterId||book.chapters?.find(c=>c.kind==='body')?.id||book.chapters?.[0]?.id;
  return chapterId?{eligible:true,chapterId}:{eligible:false};
 }
 async function enqueue(owner,book){
  if(!owner?.id||book?.visibility!=='private')return {queued:false,reason:'not_private'};
  if(!(await preferences.get(owner)).autoPrepareFirstChapter)return {queued:false,reason:'consent_disabled'};
  const chapterId=book.consentCaptured===true?book.chapterId:book.readingStart?.chapterId||book.chapters?.find(c=>c.kind==='body')?.id||book.chapters?.[0]?.id;
  if(typeof chapterId!=='string'||!chapterId)return {queued:false,reason:'no_chapter'};
  const id='import-'+digest([owner.id,book.bookId,book.contentVersion]);
  if(book.consentCaptured===true&&book.id!==id)return {queued:false,reason:'source_changed'};
  await store.mutate(QUEUE,empty(),queue=>{if(queue.jobs.some(j=>j.id===id))return;if(queue.jobs.length>=200)throw Object.assign(Error('Audio import queue is full'),{status:429});queue.jobs.push({id,owner:{id:owner.id},bookId:book.bookId,contentVersion:book.contentVersion,chapterId,retryAt:0});});
  return {queued:true,id};
 }
 const remove=id=>store.mutate(QUEUE,empty(),q=>{q.jobs=q.jobs.filter(j=>j.id!==id);});
 async function tick(){
  const queue=await store.read(QUEUE,empty());const row=queue.jobs.find(j=>j.retryAt<=clock());if(!row)return;
  try{
   if(!(await preferences.get(row.owner)).autoPrepareFirstChapter){await remove(row.id);return;}
   const book=await getBook(row.owner,row.bookId);
   if(book.contentVersion!==row.contentVersion||book.visibility!=='private'){await remove(row.id);return;}
   await service.prepare(row.owner,row.bookId,{contentVersion:row.contentVersion,chapterId:row.chapterId,variant:'original',scope:'chapter',idempotencyKey:row.id});
   await remove(row.id);
  }catch(error){
   if([400,401,403,404,409,413].includes(error.status)){await remove(row.id);return;}
   await store.mutate(QUEUE,empty(),q=>{const current=q.jobs.find(j=>j.id===row.id);if(current)current.retryAt=clock()+60000;});
  }
 }
 async function nextWakeAt(){const q=await store.read(QUEUE,empty());return q.jobs.length?Math.min(...q.jobs.map(j=>j.retryAt)):null;}
 return {capture,enqueue,tick,nextWakeAt,async hasPending(){const next=await nextWakeAt();return next!==null&&next<=clock();}};
}

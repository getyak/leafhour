import {randomUUID} from 'node:crypto';
import {fail} from './document-import.mjs';
import {isKnownChineseOriginal,projectTranslation,validateTranslationLanguage} from './translation-languages.mjs';
import {hasCompleteTranslationPair} from './translation-batch.mjs';

const key='translation/continuous/v1';
const empty=()=>({jobs:[]});
const day=24*60*60*1000;
const active=job=>['running','paused'].includes(job.state)||!!job.claim;
const safeBillingStates=new Set(['not_started','released','cancelled','reversed']);
const identity=(user,bookId)=>job=>job.ownerId===user.id&&job.bookId===bookId;
const compact=({id,bookId,contentVersion,chapterId,passageId,targetLanguage,state,completed,skipped,total,reason,updatedAt})=>({id,bookId,contentVersion,chapterId,...(passageId?{passageId}:{}),targetLanguage,state,completed,skipped,total,reason,revision:id+':'+updatedAt});
const authenticate=user=>{if(!user?.id||user.is_anonymous)throw fail('请先登录自己的书房',401);};
const supported=book=>book.chapters.filter(c=>c.kind==='body'||!c.kind);
const plan=(book,chapterId,passageId)=>{
 const chapters=supported(book),start=chapters.findIndex(c=>c.id===chapterId);
 if(start<0)throw fail('找不到可翻译的正文',404);
 const tail=chapters.slice(start),sections=new Map();
 for(const section of book.sections){
  if(!sections.has(section.chapterId))sections.set(section.chapterId,[]);
  sections.get(section.chapterId).push(...section.paragraphs.filter(p=>p.kind!=='source_heading'&&p.original?.trim()));
 }
 const rows=tail.flatMap(chapter=>(sections.get(chapter.id)||[]).map(passage=>({chapterId:chapter.id,passage})));
 if(passageId===undefined)return rows;
 const first=rows.findIndex(row=>row.chapterId===chapterId&&row.passage.id===passageId);
 if(first<0)throw fail('找不到可翻译的阅读位置',404);
 return rows.slice(first);
};
const classify=(passage,target,bookLanguage,fillMissing=false)=>{
 const projected=projectTranslation(passage,target);
 if(hasCompleteTranslationPair(projected))return 'saved';
 if(isKnownChineseOriginal(passage,target,bookLanguage))return 'protected';
 if(Object.values(projected.translations).some(value=>fillMissing
  ?value?.status==='reviewed'&&!value.text?.trim()
  :value?.text?.trim()||value?.status==='reviewed'))return 'protected';
 return 'missing';
};
const usefulPair=passage=>Object.fromEntries(Object.entries(passage.translations).filter(([kind,value])=>['literal','interpretive'].includes(kind)&&typeof value?.text==='string'&&value.text.trim()).map(([kind,value])=>[kind,{text:value.text,status:value.status,sourceVersion:value.sourceVersion}]));

export function createContinuousTranslation({store,library,generate,recover=async()=>true,authorize=async()=>{},unitPrice=()=>0,now=Date.now}){
 let running=null,closed=false,timer;
 async function preview(user,bookId,input){
  authenticate(user);
  if(!library.translationAvailable)throw fail('翻译服务尚未配置',503);
  const targetLanguage=validateTranslationLanguage(input.targetLanguage),book=await library.getBook(user,bookId);
  if(input.contentVersion!==undefined&&input.contentVersion!==book.contentVersion)throw fail('原文版本已变化，请重新载入',409);
  const rows=plan(book,input.chapterId,input.passageId),missing=rows.filter(row=>classify(row.passage,targetLanguage,book.sourceLanguage,!!input.passageId)==='missing').length,price=unitPrice();
  return {bookId,contentVersion:book.contentVersion,chapterId:input.chapterId,...(input.passageId?{passageId:input.passageId}:{}),targetLanguage,total:rows.length,maxUnits:missing*price,price};
 }
 async function start(user,bookId,input){
  const quote=await preview(user,bookId,input);
  await authorize(user);
  const result=await store.mutate(key,empty(),data=>{
   const existing=data.jobs.find(identity(user,bookId));
   if(existing?.claim&&(existing.state==='stopped'||existing.contentVersion!==quote.contentVersion))throw fail('上一段译文仍在核对，请稍后查看',409);
   if(existing&&active(existing)&&existing.contentVersion===quote.contentVersion){
    if(existing.targetLanguage!==quote.targetLanguage||quote.passageId&&(existing.chapterId!==quote.chapterId||existing.passageId!==quote.passageId))throw fail('请先结束当前翻译任务',409);
    return compact(existing);
   }
   if(!Number.isSafeInteger(input.maxUnits)||input.maxUnits<quote.maxUnits)throw fail('请先确认本次翻译的阅读点上限',402);
   const live=data.jobs.filter(job=>active(job)&&job!==existing);
   if(live.some(job=>job.ownerId===user.id))throw fail('请先停止当前书房中的其他翻译任务',409);
   if(live.length>=200)throw fail('当前翻译任务较多，请稍后开始',429);
   data.jobs=data.jobs.filter(job=>(active(job)||now()-job.updatedAt<7*day)&&!identity(user,bookId)(job));
   const job={...quote,id:randomUUID(),ownerId:user.id,cursor:0,completed:0,skipped:0,used:0,state:'running',nextAt:now(),updatedAt:now()};
   data.jobs.push(job);return compact(job);
  });
  wakeSoon();return result;
 }
 async function view(user,bookId,chapterId,revision){
  authenticate(user);
  const job=(await store.read(key,empty())).jobs.find(identity(user,bookId));
  if(!job)return null;
  const result=compact(job);
  if(!chapterId||revision===result.revision)return result;
  const book=await library.getBook(user,bookId);
  if(book.contentVersion!==job.contentVersion)return {...result,state:'blocked',reason:'source_changed',pairs:[]};
  const pairs=book.sections.filter(s=>s.chapterId===chapterId).flatMap(s=>s.paragraphs).flatMap(p=>{
   const translations=usefulPair(projectTranslation(p,job.targetLanguage));
   return Object.keys(translations).length?[{id:p.id,translations}]:[];
  });
  return {...result,pairs};
 }
 async function control(user,bookId,id,action){
  authenticate(user);
  if(action==='resume')await authorize(user);
  const result=await store.mutate(key,empty(),data=>{
   const job=data.jobs.find(identity(user,bookId));
   if(!job||job.id!==id)throw fail('找不到翻译任务',404);
   const states={pause:'paused',resume:'running',stop:'stopped'};
   if((action==='pause'&&job.state==='running')||(action==='resume'&&job.state==='paused')||(action==='stop'&&!['done','stopped'].includes(job.state))){
    job.state=states[action];job.updatedAt=now();job.nextAt=now();if(job.reason!=='outcome_unknown')job.reason=null;
    if(action==='resume'){job.attempts=0;job.attemptCursor=null;}
   }
   return compact(job);
  });
  wakeSoon();return result;
 }
 const runnable=j=>(j.state==='running'||j.claim)&&j.nextAt<=now()&&(!j.claim||j.claim.until<=now());
 async function step(){
  if(!(await store.read(key,empty())).jobs.some(runnable))return false;
  const token=randomUUID(),claimed=await store.mutate(key,empty(),data=>{
   const job=data.jobs.filter(runnable).sort((a,b)=>a.nextAt-b.nextAt)[0];
   if(!job)return null;
   const orphaned=job.claim?.submitted===true;
   job.claim={token,until:now()+180000,submitted:orphaned,requestId:job.claim?.requestId};
   return {...job,orphaned};
  });
  if(!claimed)return;
  const {ownerId,bookId,id,targetLanguage,contentVersion,cursor}=claimed,user={id:ownerId};
  const write=change=>store.mutate(key,empty(),data=>{
   const job=data.jobs.find(j=>j.id===id&&j.claim?.token===token);
   return job?change(job):false;
  });
  const owns=async()=>{const job=(await store.read(key,empty())).jobs.find(j=>j.id===id);
   return job?.claim?.token===token&&job.claim.until>now()&&['running','paused','stopped'].includes(job.state);};
  const settle=(change)=>write(job=>{job.claim=null;job.updatedAt=now();job.nextAt=now();change(job);});
  const block=(reason,state='blocked')=>settle(job=>{if(job.state==='running'){job.state=state;job.reason=reason;}});
  const next=async(kind,price=0)=>settle(job=>{
   job.cursor++;job[kind]++;job.used+=price;job.reason=null;
   if(job.state==='running'&&job.cursor>=job.total)job.state='done';
  });
  const retry=()=>settle(job=>{
   if(job.state!=='running')return;
   const attempts=job.attemptCursor===cursor?(job.attempts||0)+1:1;
   job.attemptCursor=cursor;job.attempts=attempts;
   if(attempts>=3){job.state='paused';job.reason='provider_unavailable';}else{job.nextAt=now()+15000*attempts;job.reason=null;}
  });
  const reconcileLater=()=>write(job=>{job.reason='outcome_unknown';job.claim.until=now()+30000;job.nextAt=job.claim.until;job.updatedAt=now();});
  let submitted=claimed.orphaned;
  try{
   const book=await library.getBook(user,bookId);
   if(book.contentVersion!==contentVersion)return await block('source_changed');
   const entry=plan(book,claimed.chapterId,claimed.passageId)[cursor];
   if(!entry)return await settle(job=>{if(job.state==='running')job.state='done';});
   const classification=classify(entry.passage,targetLanguage,book.sourceLanguage,!!claimed.passageId);
   if(claimed.orphaned){
    const known=await recover(user,bookId,claimed.claim.requestId,claimed.price,classification==='saved');
    if(!known)return await reconcileLater();
    if(classification!=='saved')return await retry();
   }
   if(classification==='saved')return await next('completed',claimed.orphaned?claimed.price:0);
   if(classification==='protected')return await next('skipped');
   if(!await owns()||claimed.state!=='running')return await settle(()=>{});
   await authorize(user);
   if(unitPrice()!==claimed.price||claimed.used+claimed.price>claimed.maxUnits)return await block('price_changed');
   const request={id:randomUUID(),contentVersion,passageId:entry.passage.id,targetLanguage,...(claimed.passageId?{fillMissing:true}:{})};
   const submit=()=>write(job=>{if(job.state!=='running')return false;job.claim.submitted=true;job.claim.requestId=request.id;return true;});
   if(!await submit())return await settle(()=>{});
   submitted=true;
   await generate(user,bookId,request,owns);
   return await next('completed',claimed.price);
  }catch(error){
   if(error?.status===413)return await next('skipped');
   if(error?.status===402)return await block('credit_required','paused');
   if([401,403,428].includes(error?.status))return await block('permission_required','paused');
   if(error?.status===404)return await block('book_unavailable');
   if(safeBillingStates.has(error?.billingOperation?.status)||error?.code==='translation_busy'||error?.status===429||!claimed.price&&error?.status===502)return await retry();
   if(submitted)return await reconcileLater();
   return await retry();
  }
 }
 function tick(){
  if(closed||running)return running;
  running=step().finally(()=>{running=null;});return running;
 }
 let enabled=false;
 function schedule(delay){
  clearTimeout(timer);
  timer=setTimeout(async()=>{
   try{const worked=await tick();if(!closed&&timer===handle)schedule(worked===false?15000:1500);}
   catch{if(!closed&&timer===handle)schedule(15000);}
  },delay);
  const handle=timer;timer.unref?.();
 }
 function wakeSoon(){if(enabled&&!closed)schedule(0);}
 function begin(){if(enabled||closed)return;enabled=true;wakeSoon();}
 async function close(){closed=true;clearInterval(timer);await running?.catch(()=>{});}
 return {preview,start,view,pause:(...args)=>control(...args,'pause'),resume:(...args)=>control(...args,'resume'),stop:(...args)=>control(...args,'stop'),tick,begin,close};
}

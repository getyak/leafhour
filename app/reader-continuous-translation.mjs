export function translationViewNotice({book,chapterId,mode,variant,targetLanguage,job}){
 if(!book||!['zh','parallel'].includes(mode))return null;
 const passages=book.sections.filter(section=>section.chapterId===chapterId)
  .flatMap(section=>section.paragraphs).filter(passage=>passage.kind!=='source_heading'&&passage.original?.trim());
 if(!passages.length||passages.some(passage=>{
  const pair=targetLanguage==='zh'?passage.translations:passage.translationsByLanguage?.[targetLanguage];
  return pair?.[variant]?.text?.trim();
 }))return null;
 const start=book.chapters.findIndex(chapter=>chapter.id===job?.chapterId);
 const current=book.chapters.findIndex(chapter=>chapter.id===chapterId);
 return job?.state==='running'&&job.targetLanguage===targetLanguage&&start>=0&&current>=start
  ?'awaitingTranslation':'showingOriginal';
}

function mergePairs(book,index,targetLanguage,pairs){
 const byId=new Map(pairs.map(pair=>[pair.id,pair.translations]));
 let changed=false;
 for(const section of book.sections)for(const raw of section.paragraphs){
  const incoming=byId.get(raw.id),indexed=index.get(raw.id);
  if(!incoming||!indexed)continue;
  const existing=targetLanguage==='zh'?raw.translations:raw.translationsByLanguage?.[targetLanguage];
  if(Object.entries(incoming).every(([kind,value])=>existing?.[kind]?.text===value.text&&existing[kind].status===value.status))continue;
  const merged={...existing,...incoming};
  if(targetLanguage==='zh')raw.translations=indexed.translations=merged;
  else raw.translationsByLanguage=indexed.translationsByLanguage={...raw.translationsByLanguage,[targetLanguage]:merged};
  changed=true;
 }
 return changed;
}

export function mountContinuousTranslation({document,window,readerSession,selectedBookId,readerFetch,t,onUiLocaleChange,login}){
 const section=document.getElementById('continuous-translation');
 if(!section||!readerSession?.continuousTranslationAvailable)return;
 const viewNotice=document.getElementById('translation-view-notice');
 const target=document.getElementById('continuous-target'),status=document.getElementById('continuous-translation-status');
 const buttons=Object.fromEntries([...section.querySelectorAll('button')].map(button=>[button.value,button]));
 const teardown=new AbortController(),{signal}=teardown,base='/api/translation-run';
 let job=null,followJobTarget=true,busy=false,polling=false,refreshPending=false,notice=null,timer,cached=null;
 const context=()=>{const reader=window.marginaliaReader,book=reader?.getBook();return book?{chapterId:reader.getChapterId(),contentVersion:book.contentVersion}:null;};
 const current=receipt=>{const now=context();return !signal.aborted&&now?.chapterId===receipt.chapterId&&now?.contentVersion===receipt.contentVersion;};
 const label=(key,params)=>t('translation.run.'+key,params);
 function paint(){
  if(signal.aborted)return;
  const source=context(),reader=window.marginaliaReader,chapter=reader?.getBook()?.chapters.find(row=>row.id===source?.chapterId);
  if(viewNotice){
   const reading=reader?.getState();
   const messageId=translationViewNotice({book:reader?.getBook(),chapterId:source?.chapterId,
    mode:reading?.mode,variant:reading?.variant,targetLanguage:reading?.translationTarget,job});
   const viewMessage=messageId?label(messageId):'';
   if(viewNotice.textContent!==viewMessage)viewNotice.textContent=viewMessage;
   viewNotice.hidden=!viewMessage;
  }
  const active=['running','paused'].includes(job?.state);
  section.hidden=!source||(!job&&(!chapter||chapter.kind&&chapter.kind!=='body'));
  target.disabled=active||busy;
  buttons.start.hidden=active||(job?.state==='stopped'&&job?.reason==='outcome_unknown')||!chapter||Boolean(chapter.kind&&chapter.kind!=='body');
  buttons.pause.hidden=job?.state!=='running';
  buttons.resume.hidden=job?.state!=='paused';
  buttons.stop.hidden=!active;
  for(const button of Object.values(buttons))button.disabled=busy;
  buttons.start.textContent=label(readerSession.user?'start':'login');
  const count=job&&{finished:job.completed+job.skipped,total:job.total};
  const progress=job&&!['blocked'].includes(job.state)?label(job.state,count):'';
  const reason=job?.reason&&label(['credit_required','permission_required','provider_unavailable','source_changed','outcome_unknown'].includes(job.reason)?job.reason:'unavailable');
  const message=[progress,job?.skipped?label('skipped',{skipped:job.skipped}):'',reason,notice].filter(Boolean).join(' ');
  if(status.textContent!==message)status.textContent=message;
  status.hidden=!message;
 }
 async function call(path,body,background=false){
  const response=await readerFetch(base+path,{signal,promptConsent:!background,...(body?{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)}:{})});
  if(!response.ok)throw Object.assign(Error('Translation request failed'),{status:response.status});
  return response.json();
 }
 function show(result,reveal=false){
  if(!result||signal.aborted)return;
  window.marginaliaReader?.applyTranslationRun({...result,reveal,activate:result.activate??followJobTarget},mergePairs);
 }
 function schedule(delay){
  clearTimeout(timer);
  if(!signal.aborted&&readerSession.user&&!document.hidden)timer=setTimeout(refresh,delay);
 }
 async function refresh(){
  if(polling||busy){refreshPending=true;return;}
  if(signal.aborted||!readerSession.user||document.hidden)return;
  const receipt=context();if(!receipt?.chapterId)return;
  polling=true;
  try{
   const params=new URLSearchParams({chapterId:receipt.chapterId});
   if(cached?.chapterId===receipt.chapterId)params.set('revision',cached.revision);
   const updated=await call('?'+params,null,true);
   if(!current(receipt)||busy)return;
   if(updated&&job?.id!==updated.id){followJobTarget=true;target.value=updated.targetLanguage;}
   job=updated;
   if(updated?.pairs){cached={chapterId:receipt.chapterId,revision:updated.revision};show(updated);}
   paint();
  }catch{}finally{
   polling=false;
   const pending=refreshPending;refreshPending=false;
   if(pending||job)schedule(pending?0:job.state==='running'?4500:30000);
  }
 }
 async function act(event){
  const action=event.currentTarget.value,receipt=context();
  if(!receipt?.chapterId||busy)return;
  if(!readerSession.user){login();return;}
  busy=true;notice=null;paint();
  try{
   if(action==='start'){
    const request={...receipt,targetLanguage:target.value},quote=await call('/preview?'+new URLSearchParams(request));
    if(!current(receipt))return;
    if(quote.maxUnits&&!window.confirm(label('confirm',{points:quote.maxUnits/(readerSession.billing?.unitsPerPoint||1000000)})))return;
    job=await call('',{...request,maxUnits:quote.maxUnits});
    followJobTarget=true;
    if(current(receipt))show(job,true);
   }else if(job){
    job=await call('/'+action,{id:job.id});
   }
  }catch(error){if(!signal.aborted)notice=label(error.status===402?'credit_required':error.status===428?'permission_required':'unavailable');}
  finally{busy=false;cached=null;paint();schedule(0);}
 }
 target.addEventListener('change',()=>{
  const source=context();if(!source)return;
  followJobTarget=false;
  show({bookId:selectedBookId,contentVersion:source.contentVersion,targetLanguage:target.value,activate:true},true);
 },{signal});
 document.addEventListener('reader:translation',event=>{if(event.detail.reveal!==false){followJobTarget=false;if(!target.disabled)target.value='zh';}},{signal});
 for(const button of Object.values(buttons))button.addEventListener('click',act,{signal});
 for(const name of ['reader:ready','reader:chapter','visibilitychange'])document.addEventListener(name,()=>{paint();schedule(0);},{signal});
 document.addEventListener('reader:layout',()=>{if(document.getElementById('settings-dialog')?.open)paint();},{signal});
 document.addEventListener('reader:session-changed',dispose,{signal,once:true});
 const offLocale=onUiLocaleChange(paint);
 function dispose(){teardown.abort();clearTimeout(timer);offLocale();}
 paint();schedule(0);
 return {dispose};
}

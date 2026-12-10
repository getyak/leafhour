import {targetMatchesSource,translationTargetFromInput,translationTargetLabel} from './translation-target.mjs';

export function translationViewNotice({book,chapterId,mode,variant,targetLanguage,job,passageId}){
 if(!book||!['zh','parallel'].includes(mode))return null;
 const rows=book.sections.filter(section=>section.chapterId===chapterId).flatMap(section=>section.paragraphs);
 const passages=rows.filter(passage=>(!passageId||passage.id===passageId)&&passage.kind!=='source_heading'&&passage.original?.trim());
 if(!passages.length||passages.some(passage=>{
  const pair=targetLanguage==='zh'?passage.translations:passage.translationsByLanguage?.[targetLanguage];
  return pair?.[variant]?.text?.trim();
 }))return null;
 const start=book.chapters.findIndex(chapter=>chapter.id===job?.chapterId);
 const current=book.chapters.findIndex(chapter=>chapter.id===chapterId);
 const inScope=current>start||current===start&&(!job?.passageId||!passageId||rows.findIndex(p=>p.id===passageId)>=rows.findIndex(p=>p.id===job.passageId));
 return job?.state==='running'&&job.targetLanguage===targetLanguage&&start>=0&&inScope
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

export function mountContinuousTranslation({document,window,readerSession,selectedBookId,readerFetch,t,getUiLocale,onUiLocaleChange,login}){
 const section=document.getElementById('continuous-translation');
 if(!section||!readerSession?.continuousTranslationAvailable)return;
 const shortcut=document.getElementById('reader-dock-translate'),settings=document.getElementById('settings-dialog');
 const viewNotice=document.getElementById('translation-view-notice');
 const target=document.getElementById('continuous-target'),targetOptions=document.getElementById('continuous-languages'),status=document.getElementById('continuous-translation-status');
 const buttons=Object.fromEntries([...section.querySelectorAll('button')].map(button=>[button.value,button]));
 const teardown=new AbortController(),{signal}=teardown,base='/api/translation-run';
 let job=null,followJobTarget=true,busy=false,polling=false,refreshPending=false,notice=null,timer,cached=null,scrollTimer,offeredPosition=null,navigation=0;
 const reader=()=>window.marginaliaReader;
 const preferredTarget=()=>readerSession.readingPreferences?.preferences?.preferredLanguage==='zh'?'zh':getUiLocale().split('-')[0];
 let chosenTarget=preferredTarget(),targetEdited=false;
 let displayLocale=getUiLocale();
 const targetLabel=code=>translationTargetLabel(code,displayLocale);
 const inputTarget=()=>target.value===targetLabel(chosenTarget)?chosenTarget:translationTargetFromInput(target.value);
 const paintTargetOptions=()=>{
  for(const option of targetOptions?.options||[])option.value=targetLabel(option.dataset.target);
 };
 paintTargetOptions();
 target.value=targetLabel(chosenTarget);
 const context=(preferSelection=false)=>{
  const view=reader(),book=view?.getBook();
  if(!book)return null;
  const anchor=view.getAnchor?.(),selected=preferSelection&&view.isSelectionActive?.()&&view.getSelectedId();
  const section=selected&&book.sections.find(section=>section.paragraphs.some(p=>p.id===selected));
  const chapterId=section?.chapterId||anchor?.chapterId||view.getChapterId();
  const passageId=section?selected:anchor?.passageId;
  const rows=book.sections.filter(s=>s.chapterId===chapterId).flatMap(s=>s.paragraphs);
  const at=rows.findIndex(p=>p.id===passageId);
  const passage=rows.slice(Math.max(0,at)).find(p=>p.kind!=='source_heading'&&p.original?.trim());
  return {chapterId,contentVersion:book.contentVersion,passageId:passage?.id,passage};
 };
 const current=receipt=>{const now=context();return !signal.aborted&&now?.chapterId===receipt.chapterId&&now?.contentVersion===receipt.contentVersion;};
 const label=(key,params)=>t('translation.run.'+key,params);
 function paint(){
  if(signal.aborted)return;
  const source=offeredPosition||context(true),view=reader(),book=view?.getBook(),chapter=book?.chapters.find(row=>row.id===source?.chapterId);
  const targetLanguage=inputTarget(),reading=view?.getState(),active=['running','paused'].includes(job?.state);
  const body=!!source?.passageId&&!!chapter&&(!chapter.kind||chapter.kind==='body');
  const sameLanguage=book?.visibility==='public'&&targetMatchesSource(targetLanguage,book.sourceLanguage);
  if(shortcut){
   const suggested=chosenTarget;
   const pair=suggested==='zh'?source?.passage?.translations:source?.passage?.translationsByLanguage?.[suggested];
   shortcut.hidden=!body||(book.visibility==='public'&&targetMatchesSource(suggested,book.sourceLanguage))||!!pair?.[reading?.variant]?.text?.trim();
   const shortcutLabel=label(active?'manage':'shortcut');
   shortcut.setAttribute('aria-label',shortcutLabel);
   shortcut.title=shortcutLabel;
  }
  if(viewNotice){
   const messageId=translationViewNotice({book,chapterId:source?.chapterId,passageId:source?.passageId,
    mode:reading?.mode,variant:reading?.variant,targetLanguage:reading?.translationTarget,job});
   const viewMessage=messageId?label(messageId):'';
   if(viewNotice.textContent!==viewMessage)viewNotice.textContent=viewMessage;
   viewNotice.hidden=!viewMessage;
  }
  section.hidden=!source||(!job&&!body);
  target.disabled=busy;
  buttons.start.hidden=active||(job?.state==='stopped'&&job?.reason==='outcome_unknown')||!body;
  buttons.show.hidden=!body||!targetLanguage||(reading?.mode!=='en'&&reading?.translationTarget===targetLanguage);
  buttons.pause.hidden=job?.state!=='running';
  buttons.resume.hidden=job?.state!=='paused';
  buttons.stop.hidden=!active;
  for(const button of Object.values(buttons))button.disabled=busy;
  buttons.start.disabled=busy||!targetLanguage;
  buttons.start.textContent=label(readerSession.user?'start':'login');
  const count=job&&{finished:job.completed+job.skipped,total:job.total};
  const progress=job&&!['blocked'].includes(job.state)?label(job.state,count):'';
  const reason=job?.reason&&label(['credit_required','permission_required','provider_unavailable','source_changed','outcome_unknown'].includes(job.reason)?job.reason:'unavailable');
  const message=[progress,job?.skipped?label('skipped',{skipped:job.skipped}):'',reason,sameLanguage&&!active?label('sameLanguage'):'',notice?label(notice):''].filter(Boolean).join(' ');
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
  reader()?.applyTranslationRun({...result,reveal,activate:result.activate??followJobTarget},mergePairs);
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
   if(updated&&job?.id!==updated.id&&!targetEdited){followJobTarget=true;chosenTarget=updated.targetLanguage;target.value=targetLabel(chosenTarget);}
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
  const action=event.currentTarget.value,position=offeredPosition||context(true);
  if(!position?.chapterId||busy)return;
  const {chapterId,contentVersion,passageId}=position,receipt={chapterId,contentVersion,passageId};
  const selectedTarget=inputTarget();
  if(action==='show'){
   if(!selectedTarget)return;
   chosenTarget=selectedTarget;targetEdited=true;followJobTarget=false;
   show({bookId:selectedBookId,contentVersion,targetLanguage:selectedTarget,activate:true},true);
   paint();return;
  }
  const origin=navigation,modalWasOpen=settings?.open;
  const atOrigin=()=>!signal.aborted&&navigation===origin&&reader()?.getBook()?.contentVersion===contentVersion&&(!modalWasOpen||settings.open);
  if(!readerSession.user){login(passageId);return;}
  busy=true;notice=null;paint();
  try{
   if(action==='start'){
    if(!passageId||!selectedTarget)return;
    const request={...receipt,targetLanguage:selectedTarget},quote=await call('/preview?'+new URLSearchParams(request));
    if(!atOrigin())return;
    if(quote.maxUnits&&!window.confirm(label('confirm',{points:quote.maxUnits/(readerSession.billing?.unitsPerPoint||1000000)})))return;
    job=await call('',{...request,maxUnits:quote.maxUnits});
    followJobTarget=true;chosenTarget=job.targetLanguage;target.value=targetLabel(chosenTarget);
    if(atOrigin()){show(job,true);settings?.close();}else followJobTarget=false;
   }else if(job){
    job=await call('/'+action,{id:job.id});
   }
  }catch(error){if(!signal.aborted)notice=error.status===402?'credit_required':error.status===428?'permission_required':error.status===409?'conflict':'unavailable';}
  finally{busy=false;cached=null;paint();schedule(0);}
 }
 target.addEventListener('input',()=>{targetEdited=true;paint();},{signal});
 target.addEventListener('change',()=>{
  const next=inputTarget();
  if(next)chosenTarget=next;
 },{signal});
 shortcut?.addEventListener('click',()=>{
  offeredPosition=context(true);if(!offeredPosition?.passageId)return;
  document.getElementById('open-settings')?.click();
  if(!settings?.open){offeredPosition=null;return;}
  document.getElementById('settings-tab-reading')?.click();
  paint();
  (buttons.start.hidden||buttons.start.disabled?target:buttons.start).focus();
 },{signal});
 settings?.addEventListener('close',()=>{offeredPosition=null;paint();},{signal});
 document.addEventListener('reader:translation',event=>{if(event.detail.reveal!==false){followJobTarget=false;targetEdited=true;
  if(!target.disabled){chosenTarget=event.detail.targetLanguage||'zh';target.value=targetLabel(chosenTarget);}
 }},{signal});
 for(const button of Object.values(buttons))button.addEventListener('click',act,{signal});
 for(const name of ['reader:ready','reader:chapter','visibilitychange'])document.addEventListener(name,()=>{paint();schedule(0);},{signal});
 for(const name of ['reader:page','reader:jump','reader:chapter'])document.addEventListener(name,()=>{navigation++;},{signal});
 for(const name of ['reader:layout','reader:page','reader:jump','reader:selection-end'])document.addEventListener(name,paint,{signal});
 document.addEventListener('reader:selection',()=>queueMicrotask(paint),{signal});
 window.addEventListener('scroll',()=>{
  if(scrollTimer!==undefined)return;
  scrollTimer=setTimeout(()=>{scrollTimer=undefined;paint();},120);
 },{signal,passive:true});
 document.addEventListener('reader:session-changed',dispose,{signal,once:true});
 const offLocale=onUiLocaleChange(locale=>{
  const showingChoice=target.value===targetLabel(chosenTarget);
  displayLocale=locale;
  paintTargetOptions();
  if(!targetEdited&&!job)chosenTarget=preferredTarget();
  if(showingChoice)target.value=targetLabel(chosenTarget);
  paint();
 });
 function dispose(){teardown.abort();clearTimeout(timer);clearTimeout(scrollTimer);offLocale();}
 paint();schedule(0);
 return {dispose};
}

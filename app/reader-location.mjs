import {mountReadingHub,loadReadingHubStyles} from './reading-hub.mjs';
import {t,getUiLocale,onUiLocaleChange,uiReady,uiHref} from './ui-locale.mjs';
import {chapterDisplayTitle} from './book-presentation.mjs';
import {bookCoverLabel} from './book-binding.mjs';
import {overlayOpen} from './popover-controls.mjs';
import {trackActionFocus} from './action-focus.mjs';
import {isReadingDivider} from './reading-flow.mjs';

const LOCATION_DISPLAY_KEY='marginalia:reader-location-display:v1';

// Adult silent-reading baselines from Brysbaert (2019), DOI 10.1016/j.jml.2019.104047.
// Chinese uses the study's 1.5-character conversion for its 260-word estimate.
const WORDS_PER_MINUTE={de:260,en:238,es:278,fi:195,fr:214,it:285,nl:228,sv:218};
const CHINESE_CHARACTERS_PER_MINUTE=390;
const han=/\p{Script=Han}/gu;
const word=/[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/gu;
const wordCount=text=>text.match(word)?.length||0;

export function passageReadingMinutes(text,tag){
 const language=tag?.toLowerCase().split('-')[0];
 if(language==='zh'){
  const characters=text.match(han)?.length||0;
  return characters/CHINESE_CHARACTERS_PER_MINUTE+wordCount(text.replace(han,' '))/WORDS_PER_MINUTE.en;
 }
 const words=wordCount(text);
 if(!words)return 0;
 return Object.hasOwn(WORDS_PER_MINUTE,language)?words/WORDS_PER_MINUTE[language]:null;
}

export function createChapterEstimate(section,proseTimes=new WeakMap()){
 const byId=new Map(),passages=[...section.querySelectorAll('.passage')];
 let after=0;
 for(let index=passages.length-1;index>=0;index--){
  const passage=passages[index],prose=passage.querySelector('p[data-reading-layer]');
  // The first prose node is what the reader presents as primary. A parallel
  // translation, footnote or duplicate source heading adds no reading time.
  let minutes=0;
  if(!passage.classList.contains('source-chapter-heading')){
   if(prose&&!proseTimes.has(prose))proseTimes.set(prose,passageReadingMinutes(prose.textContent,prose.getAttribute('lang')));
   minutes=prose?proseTimes.get(prose):null;
  }
  byId.set(passage.dataset.id,{minutes,after,prose});
  after=minutes===null||after===null?null:minutes+after;
 }
 function remaining(anchor,referenceY){
  const entry=byId.get(anchor?.passageId);
  if(!entry||entry.after===null)return null;
  let part=anchor?.withinParagraph??0;
  // In scrolling, a parallel translation can extend much lower than the
  // primary prose. Only the prose rectangle sets how much of it is left.
  if(Number.isFinite(referenceY)&&entry.prose){
   const {top,height}=entry.prose.getBoundingClientRect();
   if(height>0)part=Math.min(1,Math.max(0,(referenceY-top)/height));
  }
  if(!Number.isFinite(part)||part<0||part>1)return null;
  if(part===1)return entry.after;
  return entry.minutes===null?null:entry.after+entry.minutes*(1-part);
 }
 function remainingAtScroll(referenceY){
  // Use the same leading edge as the reader's scroll anchor. The active
  // section's passages are in document order, so older chapters aren't scanned.
  let first=0,last=passages.length;
  while(first<last){
   const middle=(first+last)>>>1;
   if(passages[middle].getBoundingClientRect().bottom>referenceY)last=middle;
   else first=middle+1;
  }
  return remaining({passageId:passages[first]?.dataset.id},referenceY);
 }
 return {remaining,remainingAtScroll};
}

// Display only. Read the current reader and measured page label; never save a
// position, fetch a chapter, or infer a whole-book percentage from chapter size.
export function chapterScrollProgress({top,bottom,viewport,inset=0}){
 if(![top,bottom,viewport,inset].every(Number.isFinite)||bottom<=top||viewport<=inset)return null;
 const travel=bottom-top-(viewport-inset);
 return travel<=0?(bottom<=viewport?1:0):Math.max(0,Math.min(1,(inset-top)/travel));
}
export function locationChapter(book,id,locale=getUiLocale()){
 const chapter=book?.chapters?.find(c=>c.id===id);if(!chapter)return null;
 const grouped=book.source?.structure==='automatic_groups';
 if(!grouped&&chapter.kind&&chapter.kind!=='body')return {title:chapterDisplayTitle(book,chapter,locale)};
 const chapters=grouped?book.chapters:book.chapters.filter(c=>!c.kind||c.kind==='body');
 return {id:'reader.location.'+(grouped?'fragment':'chapter'),params:{number:chapters.indexOf(chapter)+1,count:chapters.length}};
}
export function chapterEndExcerpt(book,chapterId){
 const chapter=book?.chapters?.find(row=>row.id===chapterId);
 if(!chapter||chapter.kind&&chapter.kind!=='body'||book.source?.structure==='automatic_groups')return null;
 const paragraphs=(book.sections||[]).filter(section=>section.chapterId===chapterId).flatMap(section=>section.paragraphs);
 if(paragraphs.some(passage=>passage.unloaded))return null;
 const last=paragraphs.reverse().find(passage=>passage.kind!=='source_heading'&&typeof passage.original==='string'&&passage.original.trim()&&!isReadingDivider(passage.original));
 if(!last)return null;
 const text=last.original.trimEnd(),end=text.length;
 let start=Math.max(0,end-220);
 if(start){
  // Select at a word or code point boundary without changing the original text.
  const word=text.slice(start,start+24).search(/\s/u);
  if(word>=0)start+=word+1;
  const unit=text.charCodeAt(start);
  if(unit>=0xdc00&&unit<=0xdfff)start++;
 }
 return {bookId:book.bookId,contentVersion:book.contentVersion,chapterId,parts:[{passageId:last.id,language:'en',variant:'original',start,end,text:text.slice(start)}]};
}

export function mountReaderLocation({document,tools,getReader=()=>document.defaultView.marginaliaReader,onContinue,onRecap,setContinuationLabel}){
 const view=document.defaultView,trigger=document.getElementById('reading-tools-trigger'),header=document.getElementById('reading-header'),text=document.getElementById('chapter-text'),pages=document.getElementById('reading-pages'),running=document.getElementById('running-progress');
 const badge=document.createElement('span'),chapterText=document.createElement('span'),positionText=document.createElement('span');badge.id='reading-location';badge.className='reading-location';badge.hidden=true;badge.append(chapterText,positionText);trigger.append(badge);
 const described=trigger.getAttribute('aria-describedby');trigger.setAttribute('aria-describedby',[described,badge.id].filter(Boolean).join(' '));
 let disposed=false,frame=null,hub=null,pageFooterReady=false;const listeners=[];
 const display=document.getElementById('reading-location-display'),displayRow=document.getElementById('reading-location-setting');
 const proseTimes=new WeakMap();
 let estimateSection=null,estimate=null,displayMode='time';
 void loadReadingHubStyles(document).then(ready=>{
   if(!ready||disposed)return;
   hub=mountReadingHub({document,panel:document.getElementById('reading-tools-panel'),toolbar:tools.toolbar});
   if(onContinue){
     pageFooterReady=true;
     document.body.dataset.continuationReady='true';
     document.dispatchEvent(new Event('reader:continuation-ready'));
     schedule();
   }
 });
 const listen=(target,name,fn,options)=>{const owned=e=>{if(!disposed)fn(e);};target.addEventListener(name,owned,options);listeners.push(()=>target.removeEventListener(name,owned,options));};
 const write=(node,value)=>{if(node&&node.textContent!==value)node.textContent=value;};
 function readDisplay(){
  try{displayMode=view.localStorage?.getItem(LOCATION_DISPLAY_KEY)==='progress'?'progress':'time';}catch{}
  if(display)display.value=displayMode;
 }
 readDisplay();
 if(display&&displayRow){
  displayRow.hidden=false;
  listen(display,'change',()=>{
   displayMode=display.value==='progress'?'progress':'time';
   try{view.localStorage?.setItem(LOCATION_DISPLAY_KEY,displayMode);}catch{}
   schedule();
  });
  listen(view,'storage',event=>{if(event.key===LOCATION_DISPLAY_KEY||event.key===null){readDisplay();schedule();}});
 }
 function estimateLabel(section,reader,paginated){
  if(displayMode!=='time')return '';
  if(estimateSection!==section){estimateSection=section;estimate=createChapterEstimate(section,proseTimes);}
  const minutes=paginated?estimate.remaining(reader.getAnchor?.()):estimate.remainingAtScroll(document.body.classList.contains('is-focused')?24:80);
  return minutes>=1?t('reader.location.minutesLeft',{minutes:Math.ceil(minutes)}):minutes>0?t('reader.location.underMinute'):'';
 }
 function paint(){
  if(disposed)return;frame=null;
  const reader=getReader(),book=reader?.getBook(),id=reader?.getChapterId(),chapter=book?.chapters?.find(c=>c.id===id),descriptor=locationChapter(book,id);
  let position='',short='';const paginated=document.body.dataset.paginated==='true';
  if(pageFooterReady)placePageFooter(id,paginated);
  if(descriptor){
   const section=[...text.children].find(n=>n.dataset.chapterId===id),ready=!!section&&!!section.querySelector('.passage')&&!book.sections.filter(s=>s.chapterId===id).some(s=>s.paragraphs.some(p=>p.unloaded));
   if(ready&&paginated){position=document.getElementById('page-position').textContent;short=position.match(/\d+\s*\/\s*\d+\s*$/)?.[0]||position;}
   else if(ready){const bounds=section.getBoundingClientRect(),inset=document.body.classList.contains('is-focused')?24:Math.max(0,header.getBoundingClientRect().bottom),fraction=chapterScrollProgress({top:bounds.top,bottom:bounds.bottom,viewport:view.innerHeight,inset});if(fraction!==null){short=Math.round(fraction*100)+'%';position=t(book.source?.structure==='automatic_groups'?'reader.location.fragmentPercent':'reader.location.percent',{percent:Math.round(fraction*100)});}}
   const chapterLabel=descriptor.id?t(descriptor.id,descriptor.params):descriptor.title;
   const badgePosition=(ready&&estimateLabel(section,reader,paginated))||position;
   write(chapterText,chapterLabel);write(positionText,badgePosition?' · '+badgePosition:'');badge.hidden=!chapterLabel&&!badgePosition;write(running,short||position);running?.setAttribute('aria-label',position);
   const bookTrigger=document.getElementById('open-book-info'),chapterTrigger=document.getElementById('open-chapter');
   if(bookTrigger)bookTrigger.title=bookCoverLabel(book,getUiLocale()).title;
   if(chapterTrigger)chapterTrigger.title=chapterDisplayTitle(book,chapter,getUiLocale());
  }else{badge.hidden=true;write(chapterText,'');write(positionText,'');write(running,'');running?.removeAttribute('aria-label');}
 }
 function schedule(){if(!disposed&&frame===null)frame=view.requestAnimationFrame(paint);}
 for(const name of ['reader:ready','reader:chapter','reader:layout','reader:flow-extended','reader:passage-layer'])listen(document,name,()=>{estimateSection=null;schedule();});
 for(const name of ['reader:jump','reader:page','reader:focus'])listen(document,name,schedule);
 listen(view,'scroll',schedule,{passive:true});listen(view,'resize',schedule);listen(pages,'scroll',schedule,{passive:true});
 // The existing coordinator owns reveal, holds, timeout, dismissal and Escape.
 // The persistent pill is also the native keyboard and touch reveal target.
 // GET-272 uses the existing tools owner and timer. Mere hover never wakes chrome.
 const continuationCaption=(book,chapter)=>book.source?.structure==='automatic_groups'||chapter.kind&&chapter.kind!=='body'?'reader.b1.continueSection':'reader.shell.nextChapter';
 const linksByFooter=new WeakMap(),recapsByFooter=new WeakMap(),footersBySection=new WeakMap();
 const pageFooter=document.getElementById('page-chapter-footer'),pageControls=document.getElementById('page-turner');
 let placedFooter=null;
 function sectionFooter(section){
   let footer=footersBySection.get(section);
   if(!footer){footer=section.querySelector(':scope>.flow-chapter-end');if(footer)footersBySection.set(section,footer);}
   return footer;
 }
 function placePageFooter(id,paginated){
   if(!pageFooter||!pageControls)return;
   const section=paginated&&pageControls.dataset.chapterEnd==='true'?[...text.children].find(node=>node.dataset.chapterId===id):null;
   if(placedFooter?.section===section)return;
   if(placedFooter){
     const {section:previous,footer}=placedFooter;
     if(text.contains(previous))previous.append(footer);else footer.remove();
     placedFooter=null;
   }
   const footer=section&&sectionFooter(section);
   if(footer){pageFooter.append(footer);placedFooter={section,footer};}
   pageFooter.hidden=!footer;
 }
 function canRecap(reader){
   const owner=reader?.getOwner?.();
   return !!(onRecap&&owner&&owner!=='guest'&&reader.getState?.()?.mode!=='zh'&&!reader.getLookup?.());
 }
 function visibleRecap(reader,book,chapterId){
   const snapshot=canRecap(reader)&&chapterEndExcerpt(book,chapterId);
   return snapshot&&reader.isQuoteVisible?.(snapshot)?snapshot:null;
 }
 function paintRecap(footer,reader,book,chapter,before=null){
   let button=recapsByFooter.get(footer);
   const available=!!visibleRecap(reader,book,chapter.id);
   if(!available&&!button)return;
   if(!button){
     button=document.createElement('button');button.type='button';button.className='chapter-recap';
     button.setAttribute('aria-haspopup','dialog');
     setContinuationLabel(button,'reader.chapterRecap.button');
     recapsByFooter.set(footer,button);
     footer.insertBefore(button,before);
   }
   button.dataset.chapterRecap=chapter.id;
   button.hidden=!available;
 }
 function activateRecap(event){
   const button=event.target?.closest('button[data-chapter-recap]');
   if(!button||button.hidden||event.defaultPrevented)return;
   const reader=getReader();
   const snapshot=visibleRecap(reader,reader?.getBook(),button.dataset.chapterRecap);
   if(!snapshot)return;
   onRecap(snapshot,{draft:t('reader.chapterRecap.prompt'),purpose:'chapter-recap',focusOnClose:()=>{
     if(!button.isConnected||button.hidden||!button.getClientRects().length)return false;
     button.focus({preventScroll:true});return document.activeElement===button;
   }});
 }
 function paintContinuations(){
   const reader=getReader(),book=reader?.getBook();
   if(!book)return;
   const chapters=book.chapters,current=chapters.findIndex(chapter=>chapter.id===reader.getChapterId());
   const next=chapters[current+1],staticNext=document.getElementById('next-chapter');
   if(staticNext&&current>=0){
     staticNext.classList.add('chapter-continuation');
     setContinuationLabel(staticNext.firstElementChild,next?continuationCaption(book,next):'reader.shell.nextChapter');
     write(staticNext.lastElementChild,chapterDisplayTitle(book,next,getUiLocale()));
     const staticFooter=staticNext.closest('.chapter-footer');
     if(staticFooter)paintRecap(staticFooter,reader,book,chapters[current],staticNext);
   }
   for(const section of text.children){
     const footer=sectionFooter(section),index=chapters.findIndex(chapter=>chapter.id===section.dataset.chapterId);
     if(!footer||index<0)continue;
     paintRecap(footer,reader,book,chapters[index],linksByFooter.get(footer)||null);
     const following=chapters[index+1];if(!following)continue;
     let link=linksByFooter.get(footer);
     if(!link){
       link=document.createElement('a');link.className='chapter-continuation';link.dataset.chapterContinue=following.id;
       link.append(document.createElement('span'),document.createElement('strong'));
       linksByFooter.set(footer,link);footer.append(link);
     }
     const passage=following.startPassageId||book.sections.find(entry=>entry.chapterId===following.id)?.paragraphs[0]?.id;
     const query=new URLSearchParams({book:book.bookId});
     if(passage){query.set('passage',passage);query.set('contentVersion',book.contentVersion);}
     link.href=uiHref('/read?'+query);
     link.dataset.continuationLabel=continuationCaption(book,following);
     if(!link.hasAttribute('aria-busy')&&!link.dataset.continuationError)setContinuationLabel(link.firstElementChild,link.dataset.continuationLabel);
     write(link.lastElementChild,chapterDisplayTitle(book,following,getUiLocale()));
   }
 }
 let pendingContinuation=null;
 function settleContinuation(operation,failure){
   if(pendingContinuation!==operation)return;
   pendingContinuation=null;
   const {link,focus}=operation;
   focus.stop();
   link.removeAttribute('aria-busy');
   if(disposed||!link.isConnected)return;
   setContinuationLabel(link.firstElementChild,failure||link.dataset.continuationLabel);
   if(failure){
     link.dataset.continuationError='true';
     setContinuationLabel(document.getElementById('announcement'),failure);
   }
 }
 async function activateContinuation(event){
   const link=event.target?.closest('a[data-chapter-continue]');
   if(!link||event.defaultPrevented||event.button!==0||event.metaKey||event.ctrlKey||event.altKey||event.shiftKey)return;
   event.preventDefault();
   if(pendingContinuation?.link===link)return;
   if(pendingContinuation)settleContinuation(pendingContinuation);
   const focus=trackActionFocus(document,link),passage=new URL(link.href).searchParams.get('passage');
   const from=getReader()?.getChapterId(),paged=!!pageFooter?.contains(link);
   const operation={link,focus,paged};
   pendingContinuation=operation;
   const validate=()=>{
     if(disposed||pendingContinuation!==operation||!link.isConnected||getReader()?.getChapterId()!==from)return false;
     if(paged)return pageFooter.contains(link)&&document.body.dataset.paginated==='true'&&pageControls?.dataset.chapterEnd==='true';
     const bounds=link.getBoundingClientRect();
     return bounds.bottom>0&&bounds.top<view.innerHeight;
   };
   let failure;
   link.setAttribute('aria-busy','true');
   delete link.dataset.continuationError;
   setContinuationLabel(link.firstElementChild,'reader.b1.chapterLoading');
   try{
     if(await onContinue(link,id=>{failure=id;},validate))focus.restore((document.body.dataset.paginated==='true'?null:document.getElementById(passage))||document.getElementById('book-page'));
   }catch{
     failure='reader.b1.chapterFailed';
   }finally{
     settleContinuation(operation,failure);
   }
 }
 if(onContinue){
   listen(document,'click',activateContinuation);
   if(onRecap)listen(document,'click',activateRecap);
   listen(document,'reader:page',()=>{if(pendingContinuation?.paged)settleContinuation(pendingContinuation);});
   for(const event of ['reader:ready','reader:chapter','reader:flow-extended','reader:layout','reader:session-changed','reader:jump','reader:passage-layer'])listen(document,event,paintContinuations);
   paintContinuations();
 }
 const edge=document.getElementById('reader-top-edge'),session=document.getElementById('reading-session');
 let keyboard=false,edgeGesture=null;
 listen(document,'keydown',event=>{if(['Tab','Enter',' '].includes(event.key))keyboard=true;});
 listen(document,'pointerdown',event=>{
   keyboard=false;
   edgeGesture=event.button===0&&event.isPrimary!==false?{id:event.pointerId,x:event.clientX,y:event.clientY,time:event.timeStamp}:null;
 },true);
 listen(document,'pointermove',event=>{if(edgeGesture&&event.pointerId===edgeGesture.id&&Math.hypot(event.clientX-edgeGesture.x,event.clientY-edgeGesture.y)>8)edgeGesture=null;},true);
 listen(document,'pointercancel',()=>{edgeGesture=null;},true);
 listen(document,'pointerup',event=>{if(edgeGesture&&event.pointerId===edgeGesture.id)edgeGesture.complete=true;},true);
 listen(document,'click',event=>{
   const gesture=edgeGesture;edgeGesture=null;
   if(event.detail!==1||!gesture?.complete||event.timeStamp-gesture.time>500||!document.body.classList.contains('is-focused')||tools.toolbar.expanded||overlayOpen(document)||document.getSelection?.()?.toString()||event.target?.closest?.('a,button,input,textarea,select,[contenteditable],summary')||event.ctrlKey||event.metaKey||event.altKey||event.shiftKey)return;
   if(event.clientY>44&&event.clientY<view.innerHeight-44)return;
   // Only the completed click is consumed. Pointer/selection/long-press defaults remain native.
   event.preventDefault();event.stopImmediatePropagation();tools.toolbar.reveal(false);
 },true);
 if(edge)listen(edge,'click',event=>{if(!overlayOpen(document)){keyboard=event.detail!==1;tools.toolbar.reveal(keyboard);}});
 function readingScroll(){
   const active=document.activeElement,selection=document.getSelection?.();
   if(!document.body.classList.contains('is-focused')||!tools.toolbar.expanded||overlayOpen(document)||keyboard&&(header.contains(active)||session?.contains(active))||active?.closest?.('input,textarea,select,[contenteditable=true]')||selection&&!selection.isCollapsed)return;
   tools.toolbar.conceal();
 }
 listen(view,'scroll',readingScroll,{passive:true});
 listen(document,'scroll',event=>{if(event.target===document)readingScroll();},{passive:true});
 listen(pages,'scroll',readingScroll,{passive:true});
 const observer=new view.ResizeObserver(schedule);observer.observe(text);observer.observe(pages);observer.observe(header);
 const offLocale=onUiLocaleChange(()=>{paint();if(onContinue)paintContinuations();});void uiReady.then(()=>{if(!disposed)schedule();});void document.fonts?.ready.then(()=>{if(!disposed)schedule();});
 function unmount(){if(disposed)return;disposed=true;if(pendingContinuation)settleContinuation(pendingContinuation);placePageFooter(null,false);if(pageFooterReady)delete document.body.dataset.continuationReady;hub?.unmount();view.cancelAnimationFrame(frame);observer.disconnect();offLocale();for(const release of listeners)release();badge.remove();if(displayRow)displayRow.hidden=true;if(described===null)trigger.removeAttribute('aria-describedby');else trigger.setAttribute('aria-describedby',described);}
 listen(document,'reader:session-changed',unmount);listen(view,'pagehide',event=>{if(!event.persisted)unmount();});listen(view,'pageshow',schedule);schedule();return {unmount};
}

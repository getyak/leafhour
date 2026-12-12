import {overlayOpen} from './popover-controls.mjs';

// Match the visible viewport when a mobile keyboard reduces or pans it.
export function fitChatViewport({window,document,root,frame,form,input,singleQuoteEntry}){
  const viewport=window.visualViewport;if(!viewport)return;
  const keyboard=viewport.height<=500;
  const compact=singleQuoteEntry&&root.open&&!keyboard&&root.classList.contains('is-reader-chat-mobile');
  const showHeight=height=>{
    root.style.setProperty('--chat-viewport-height',height+'px');
    root.style.setProperty('--chat-viewport-top',viewport.offsetTop+viewport.height-height+'px');
  };
  root.classList.toggle('is-compact-viewport',keyboard);
  showHeight(compact?480:viewport.height);
  if(compact&&frame.scrollHeight>frame.clientHeight+1)showHeight(viewport.height);
  if(root.open&&document.activeElement===input)frame.scrollTop+=Math.max(0,form.getBoundingClientRect().bottom-Math.min(frame.getBoundingClientRect().bottom,viewport.offsetTop+viewport.height-8));
}

const chatHistoryTop=messages=>messages.getBoundingClientRect().top+messages.clientTop;
export const chatHistoryNearBottom=messages=>messages.scrollHeight-messages.scrollTop-messages.clientHeight<90;

// Align inside the log so the reader page and its own scroll position stay put.
export function alignChatHistoryRow(messages,row,offset=0){
 messages.scrollTop+=row.getBoundingClientRect().top-chatHistoryTop(messages)-offset;
}

export function captureChatHistoryScroll(messages,turnNodes,isOpen){
 const scrollTop=messages.scrollTop,nearBottom=chatHistoryNearBottom(messages);
 if(nearBottom||!isOpen||messages.clientHeight<=0)return {scrollTop,nearBottom};
 const top=chatHistoryTop(messages);
 for(const [key,{node}] of turnNodes){
  const bounds=node.getBoundingClientRect();
  if(bounds.bottom>top&&bounds.top<top+messages.clientHeight)return {scrollTop,nearBottom,key,offset:bounds.top-top};
 }
 return {scrollTop,nearBottom};
}

export function restoreChatHistoryScroll(messages,turnNodes,previous,completedAnswer){
 if(previous.nearBottom){
  if(completedAnswer)alignChatHistoryRow(messages,completedAnswer);
  else messages.scrollTop=messages.scrollHeight;
  return;
 }
 messages.scrollTop=previous.scrollTop;
 const row=turnNodes.get(previous.key)?.node;
 if(row)alignChatHistoryRow(messages,row,previous.offset);
}

export function readerInteractionBlocked(document,target){
  return overlayOpen(document,'dialog[open]:not(.library-chat-dialog)')||document.querySelector?.('.is-reader-chat-mobile')?.classList?.contains('is-reader-chat-mobile')===true||!!target?.closest?.('dialog,.reader-dock,.library-chat-launcher,.squirrel-companion-bubble,.squirrel-companion-pill');
}

export function readerConversationContext(reader,bookId){
  const book=reader?.getBook?.();
  if(!book||book.bookId!==bookId)return null;
  const passages=new Set(book.sections.flatMap(section=>section.paragraphs.map(paragraph=>paragraph.id)));
  const selected=reader.isSelectionActive?.()?reader.getSelectedId?.():null,anchor=reader.getAnchor?.()?.passageId;
  return {book,passages,passageId:passages.has(selected)?selected:passages.has(anchor)?anchor:null};
}

export function openReaderQuote({isCurrent,isSignedIn,getReader,chat,openAuth,announce,translate,makeQuote,checkVisibility=(reader,snapshot)=>!reader.isQuoteVisible||reader.isQuoteVisible(snapshot)},readExcerpt,{draft,selectionOnly=false,beforeOpen,report=announce,purpose,focusOnClose}={}){
 if(!isCurrent())return false;
 if(!isSignedIn()){
  if(selectionOnly)report(translate('reader.selection.signInFirst'));else openAuth();
  return false;
 }
 const reader=getReader(),book=reader?.getBook?.();
 let snapshot;
 try{
  snapshot=readExcerpt(reader);
  if(!snapshot||!checkVisibility(reader,snapshot)||!selectionOnly&&snapshot.parts.some(part=>!reader.isPassageVisible?.(part.passageId)))throw Error('missing');
  const quote=makeQuote(snapshot,book,purpose);
  const options=selectionOnly?{draft,selectionOnly,beforeOpen}:{draft};
  if(focusOnClose)options.focusOnClose=focusOnClose;
  if(!chat.quote?.(quote,options)){report(translate('chat.quote.busy'));return false;}
  reader.dismissTools?.();
  return true;
 }catch{
  const length=snapshot?.parts?.reduce((n,part)=>n+(part.text?.length||0),0);
  report(translate(length>2000?'chat.quote.tooLong':snapshot?'chat.quote.changed':'chat.quote.unavailable'));
  return false;
 }
}

export function openCharacterEvidenceQuote(context,snapshot,{checkVisibility,...options}){
 return openReaderQuote({...context,checkVisibility},()=>snapshot,{...options,selectionOnly:true,purpose:'character-evidence'});
}

export function openAudioQuestion(detail,{bookId,ownerId,current,quoteContext}){
 if(!current||detail?.ownerId!==ownerId||detail.bookId!==bookId||!current.passages.has(detail.passageId))return false;
 const {excerpt,draft,focusOnClose,liveSentence}=detail;
 const focus=typeof focusOnClose==='function'?{focusOnClose}:{};
 if(excerpt&&(ownerId||liveSentence)){
  if(excerpt.parts?.length!==1||excerpt.parts[0]?.passageId!==detail.passageId||(!liveSentence&&excerpt.parts[0].language!=='en'))return false;
  // The audio player may be ahead of the open page. Validate its exact
  // slice against the current edition through the existing quote contract.
  const checkVisibility=(reader,snapshot)=>reader?.getBook?.()?.contentVersion===snapshot.contentVersion;
  return openReaderQuote({...quoteContext,checkVisibility},()=>excerpt,{selectionOnly:true,...(liveSentence?{draft}:{}),...focus});
 }
 if(typeof draft!=='string'||!draft.trim()||draft.length>2000)return false;
 quoteContext.chat.open?.({bookId,passageId:detail.passageId,draft,...focus});
 return true;
}

// Suspend the current conversation while temporarily reading alone.
export function mountImmersiveConversation({chat,root,getReader,bookId,isCurrent}){
 let active=false,saved=null;
 return {isActive:()=>active,setActive(value){
  if(!isCurrent()||active===!!value)return;active=!!value;const reader=getReader();
  if(active)saved={reader,version:reader?.getBook?.()?.contentVersion,opened:!!root.open};
  const restore=saved;if(!active)saved=null;
  if(active)chat.close?.({focus:false});
  else if(restore?.opened&&!root.open&&reader===restore.reader&&reader?.getBook?.()?.bookId===bookId&&reader?.getBook?.()?.contentVersion===restore.version)chat.open?.({bookId,focus:false});
 }};
}

export {navigateReaderCitation} from './reader-citation-navigation.mjs';

// The sidebar shares a continuous page. Narrow screens and page spreads use a drawer.
// The history entry lets browser Back return to that same reading session.
const scrollRestorationLeases=new WeakMap();
export function mountReaderChatWorkspace({root,document=globalThis.document,window=globalThis.window,getReader=()=>null,onBack=()=>root?.close?.(),desktopSidebar=false,chat,bookId,isCurrent,translate,announce}={}){
 const immersive=chat?mountImmersiveConversation({chat,root,getReader,bookId,isCurrent}):null,immersiveApi={setImmersive:immersive?.setActive,isImmersive:()=>immersive?.isActive()??false};
 const body=document?.body;
 if(!root?.classList||!body?.classList||!window?.addEventListener)return {...immersiveApi,setOpen(){},setLabels(){},isMobile:()=>false,isFullPage:()=>false,dispose(){}};
 let disposed=false,opened=false,observer=null,scrollLock=null,returnAnchor=null,restoreFrame=null,historyEntry=null,scrollRestoration=null,historyReturnPending=false,historyRevision=0;
 const removers=[],inert=new Map(),originalModal=root.getAttribute('aria-modal'),originalTab=root.getAttribute('tabindex');
 const token='leafhour-chat-'+Math.random().toString(36).slice(2),historyKey='leafhourConversation';
 root.classList.add('reader-chat-workspace');
 const usesDrawer=()=>!desktopSidebar||window.innerWidth<1100||body.dataset?.paginated==='true';
 const listen=(target,type,fn,options)=>{target.addEventListener(type,fn,options);removers.push(()=>target.removeEventListener(type,fn,options));};
 function restoreInert(){
  observer?.disconnect();observer=null;
  if(scrollLock){body.style.setProperty('overflow',scrollLock.overflow);scrollLock=null;}
  for(const [node,value]of inert)node.inert=value;inert.clear();
 }
 function contain(){
  for(const [node,value]of inert)if(root.contains(node)){node.inert=value;inert.delete(node);}
  if(!scrollLock){scrollLock={overflow:body.style.getPropertyValue('overflow')};body.style.setProperty('overflow','hidden');}
  for(const node of body.children){
   if(node===root||node.contains?.(root))continue;
   // Native modal dialogs own the top layer and its focus. A privacy prompt
   // added by the active chat must remain operable; ordinary overlays remain
   // isolated. Restore only values this workspace actually captured.
   if(node.matches?.('dialog:modal')){
    if(inert.has(node)){
     const previous=inert.get(node);node.inert=previous;inert.delete(node);
     if(!previous&&!node.contains(document.activeElement)){
      const target=node.querySelector('[autofocus]')||node.querySelector('button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled]),a[href]')||node;
      target.focus?.({preventScroll:true});
     }
    }
    continue;
   }
   if(!inert.has(node)){inert.set(node,node.inert);node.inert=true;}
  }
  if(!observer&&window.MutationObserver){observer=new window.MutationObserver(records=>{
   if(records.some(record=>record.type==='childList'&&record.target===body||record.type==='attributes'&&record.target?.tagName==='DIALOG'))contain();
  });observer.observe(body,{childList:true,subtree:true,attributes:true,attributeFilter:['open']});}
 }
 function capture(){
  const reader=getReader(),book=reader?.getBook?.(),anchor=reader?.getAnchor?.();
  returnAnchor=book&&anchor?{reader,book,anchor,valid:reader.captureLayout?.()||(()=>true)}:null;
 }
 function lookupOrigin(reader){
  if(!reader.getLookup)return null;
  const previous=reader.getLookup()?.origin;
  if(previous)return previous;
  if(returnAnchor?.reader===reader&&returnAnchor.book===reader.getBook()&&returnAnchor.valid())return returnAnchor.anchor;
  return reader.getAnchor?.();
 }
 const lookup=translate?mountLookupActions({document,window,getReader,translate,isCurrent,listen,announce}):null;
 function restore(whileOpen=false){
  const saved=returnAnchor;returnAnchor=null;
  if(!saved)return;
  const apply=()=>{restoreFrame=null;if(disposed||opened!==whileOpen||getReader()!==saved.reader||saved.reader.getBook?.()!==saved.book||!saved.valid())return;(saved.reader.restoreLayoutAnchor||saved.reader.restoreAnchor)?.call(saved.reader,saved.anchor);};
  if(window.requestAnimationFrame)restoreFrame=window.requestAnimationFrame(apply);else apply();
 }
 function pushHistory(){
  if(!window.history?.pushState)return;
  // Browser restoration happens after popstate and would overwrite a citation
  // jump made while closing. The reader owns this one return, then gives it back.
  try{
   if(scrollRestoration===null){scrollRestoration=scrollRestorationLeases.get(window.history)||{previous:window.history.scrollRestoration,owners:new Set(),waiting:new Map(),pending:null};scrollRestoration.owners.add(token);scrollRestorationLeases.set(window.history,scrollRestoration);if('scrollRestoration' in window.history)window.history.scrollRestoration='manual';}
   // A close traverses history asynchronously. Reopening waits for that return
   // so its old popstate cannot close or duplicate the new destination.
   if(scrollRestoration.pending){scrollRestoration.waiting.set(token,()=>{if(opened&&!disposed)pushHistory();});return;}
   const previous=window.history.state;historyEntry={...(previous&&typeof previous==='object'?previous:{}),[historyKey]:token};window.history.pushState(historyEntry,'');
  }catch{historyEntry=null;releaseScrollRestoration();}
 }
 function releaseScrollRestoration(){
  if(scrollRestoration===null)return;
  const lease=scrollRestoration;scrollRestoration=null;lease.owners.delete(token);lease.waiting.delete(token);
  if(!lease.owners.size){if(lease.previous!==undefined)window.history.scrollRestoration=lease.previous;scrollRestorationLeases.delete(window.history);}
 }
 function finishHistoryReturn(){
  const revision=historyRevision;
  if(!opened&&!historyReturnPending&&scrollRestoration!==null)(window.setTimeout||setTimeout)(()=>{if(!opened&&!historyReturnPending&&revision===historyRevision)releaseScrollRestoration();},0);
 }
 function paint(){
  root.classList.toggle('is-reader-chat-mobile',opened&&usesDrawer());
  root.classList.toggle('is-reader-margin-note',opened);
  body.classList.toggle('has-margin-note',opened);
  if(desktopSidebar)body.classList.toggle('has-reader-chat',opened&&!usesDrawer());
  if(opened&&usesDrawer()){contain();root.setAttribute('aria-modal','true');}
  else{restoreInert();root.setAttribute('aria-modal','false');}
  document.dispatchEvent(new Event('reader:chat-layout'));
 }
 listen(window,'popstate',()=>{
  const lease=scrollRestorationLeases.get(window.history);
  if(lease?.pending){const finish=lease.pending;lease.pending=null;finish();const waiting=[...lease.waiting.values()];lease.waiting.clear();for(const start of waiting)start();return;}
  if(opened&&historyEntry&&window.history?.state?.[historyKey]!==token){historyEntry=null;onBack();}finishHistoryReturn();
 });
 function syncPresentation(){
  if(!opened||root.classList.contains('is-reader-chat-mobile')===usesDrawer())return;
  if(restoreFrame!==null)window.cancelAnimationFrame?.(restoreFrame);
  restoreFrame=null;
  const drawer=usesDrawer();
  if(drawer)capture();
  paint();
  if(!drawer)restore(true);
  // Reading controls become inert as the sidebar becomes a modal drawer.
  // Keep an active draft or an independent native prompt where it is.
  else if(!root.contains(document.activeElement)&&!document.querySelector?.('dialog:modal')){
   root.querySelector('.library-chat-close')?.focus({preventScroll:true});
  }
 }
 listen(window,'resize',syncPresentation);
 listen(document,'reader:layout',syncPresentation);
 const refreshExcerpts=()=>{if(root.open&&root.querySelector('[data-excerpt-pending]'))chat?.update?.();};
 listen(document,'reader:content',refreshExcerpts);
 listen(document,'selectionchange',()=>{if(document.getSelection?.()?.isCollapsed)refreshExcerpts();});
 for(const name of ['reader:page','reader:jump','reader:chapter','reader:session-changed'])listen(document,name,()=>{returnAnchor=null;if(restoreFrame!==null)window.cancelAnimationFrame?.(restoreFrame);restoreFrame=null;});
 listen(root,'keydown',event=>{
  if(!opened||!usesDrawer()||event.key!=='Tab')return;
  const modal=event.target?.closest?.('dialog:modal');if(modal&&modal!==root)return;
  const nodes=[...root.querySelectorAll('button,input,textarea,select,summary,a[href],[tabindex]')].filter(node=>!node.disabled&&node.getAttribute('tabindex')!=='-1'&&!node.closest?.('[hidden],[inert]')&&node.getClientRects().length);
  const first=nodes[0]||root,last=nodes.at(-1)||root;
  if(!nodes.length||!root.contains(document.activeElement)||event.shiftKey&&document.activeElement===first||!event.shiftKey&&document.activeElement===last||document.activeElement===root){event.preventDefault();(event.shiftKey?last:first).focus({preventScroll:true});}
 });
 return {...immersiveApi,
  setOpen(value,{history=true}={}){
   if(disposed||opened===!!value)return;
   if(restoreFrame!==null)window.cancelAnimationFrame?.(restoreFrame);restoreFrame=null;
   opened=!!value;historyRevision++;
   if(opened){if(usesDrawer())capture();if(history)pushHistory();}
   paint();
   if(!opened){
    restore();scrollRestoration?.waiting.delete(token);
    if(historyEntry&&window.history?.state?.[historyKey]===token){historyEntry=null;historyReturnPending=true;if(scrollRestoration)scrollRestoration.pending=()=>{historyReturnPending=false;finishHistoryReturn();};window.history.back();}
    else{historyEntry=null;finishHistoryReturn();}
   }
  },
  lookupOrigin,setLabels:()=>lookup?.paint(),isMobile:()=>opened&&usesDrawer(),isFullPage:()=>false,
  dispose(){
   if(disposed)return;disposed=true;if(restoreFrame!==null)window.cancelAnimationFrame?.(restoreFrame);
   for(const remove of removers)remove();lookup?.dispose();restoreInert();root.classList.remove('reader-chat-workspace','is-reader-chat-mobile','is-reader-margin-note');body.classList.remove('has-margin-note');if(desktopSidebar)body.classList.remove('has-reader-chat');
   releaseScrollRestoration();
   if(historyEntry&&window.history?.state?.[historyKey]===token){try{const state={...window.history.state};delete state[historyKey];window.history.replaceState(state,'');}catch{}}
   for(const [name,value]of [['aria-modal',originalModal],['tabindex',originalTab]])if(value===null||value===undefined)root.removeAttribute?.(name);else root.setAttribute(name,value);
  }
 };
}

function mountLookupActions({document,window,getReader,translate,isCurrent,listen,announce}){
 const holder=document.createElement('div'),back=document.createElement('button'),stay=document.createElement('button');
 let styles,stylesFailed=false,returning=false;
 holder.id='reader-lookup-actions';holder.hidden=true;holder.setAttribute('role','group');
 back.type=stay.type='button';back.setAttribute('aria-keyshortcuts','Escape');holder.append(back,stay);document.body.append(holder);
 function paint(){
  const body=document.body,active=isCurrent()&&getReader()?.getLookup?.();
  const wasDocked=!holder.hidden&&holder.parentElement?.id==='reader-dock';
  const toolbar=window.innerWidth<768&&body.classList.contains('has-reader-dock')&&body.dataset.readingImmersive!=='true'
   ?document.getElementById?.('reader-dock-toolbar'):null;
  const dock=toolbar?.parentElement,target=dock||body;
  if(!active||dock)stylesFailed=false;
  if(active&&!dock&&!styles&&!stylesFailed){
   const sheet=document.createElement('link');
   sheet.rel='stylesheet';sheet.href='/reader-lookup-return.css';
   sheet.addEventListener('error',()=>{
    if(styles!==sheet)return;
    styles=null;stylesFailed=true;sheet.remove();
   },{once:true});
   styles=sheet;document.head.append(sheet);
  }
  const hidden=!active;
  if(holder.hidden!==hidden)holder.hidden=hidden;
  const focused=active&&holder.contains(document.activeElement)?document.activeElement:null;
  if(holder.parentElement!==target){
   if(dock)dock.insertBefore(holder,toolbar);
   else body.append(holder);
   focused?.focus({preventScroll:true});
  }
  if(wasDocked!==!!(active&&dock))document.dispatchEvent(new Event('reader:lookup-dock'));
  back.disabled=stay.disabled=returning;
  holder.setAttribute('aria-label',translate('reader.lookup.label'));
  back.textContent=translate(active?.returnToAnswer?'reader.lookup.backToAnswer':'reader.lookup.back');
  stay.textContent=translate('reader.lookup.stay');
 }
 async function finish(useOrigin,event){
  const reader=getReader(),active=reader?.getLookup?.(),anchor=useOrigin?active?.origin:reader?.getAnchor?.();
  if(returning||!active||!anchor||!isCurrent())return;
  returning=true;paint();const initial=document.activeElement;
  try{
   const moved=await reader.goToPassage(anchor.passageId,{anchor,readingEvent:useOrigin?null:event,validate:()=>isCurrent()&&reader===getReader()&&reader.getLookup()===active});
   if(moved&&isCurrent()&&reader===getReader()&&(document.activeElement===initial||document.activeElement===document.body)){
    if(useOrigin&&active.returnToAnswer?.())return;
    document.getElementById(document.body.dataset.paginated==='true'?'book-page':anchor.passageId)?.focus({preventScroll:true});
   }
  }catch{if(isCurrent())announce?.(translate('reader.b1.chapterFailed'));}
  finally{returning=false;paint();}
 }
 listen(back,'click',event=>void finish(true,event));listen(stay,'click',event=>void finish(false,event));
 listen(document,'keydown',event=>{
  if(event.key!=='Escape'||holder.hidden||returning||event.defaultPrevented||event.isComposing||event.keyCode===229||event.repeat||event.altKey||event.ctrlKey||event.metaKey||event.shiftKey)return;
  if(event.target?.closest?.('#audio-bootstrap-status,input,textarea,select,[contenteditable]')||document.fullscreenElement||document.body.dataset.readingImmersive==='true'||document.body.classList.contains('has-margin-note')||document.getSelection?.()?.toString()||overlayOpen(document))return;
  if(['paragraph-tools','note-panel'].some(id=>document.getElementById(id)?.hidden===false)||document.getElementById('reading-tools-trigger')?.getAttribute('aria-expanded')==='true')return;
  event.preventDefault();
  void finish(true,event);
 },true);
 for(const type of ['reader:jump','reader:chapter','reader:ready','reader:failed','reader:session-changed','reader:layout','reader:dock-availability','fullscreenchange'])listen(document,type,paint);
 listen(window,'resize',paint);
 listen(window,'online',()=>{stylesFailed=false;paint();});
 paint();return {paint,dispose(){
  const wasDocked=!holder.hidden&&holder.parentElement?.id==='reader-dock';
  holder.remove();styles?.remove();
  if(wasDocked)document.dispatchEvent(new Event('reader:lookup-dock'));
 }};
}

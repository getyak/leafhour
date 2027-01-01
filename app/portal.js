import {mountLibraryFeeds} from './library-feeds.mjs';
import {mountLinkImport} from './library-link-import.mjs';
import {mountLibraryDesk} from './library-desk.mjs';
import {privacyFetch} from './account-privacy.mjs';
const prepareCreditRequest=async options=>(await import('./credit-client.mjs')).prepareCreditRequest(options);
const loadAccountShelfSync=()=>import('./account-shelf-sync.mjs');
import {mountChatBookUpload,uploadedBookHref} from './chat-book-upload.mjs';
import {mountBookImportShelf} from './book-import-shelf.mjs';
import {mountReaderChatWorkspace} from './reader-chat-workspace.mjs';
import {createBookUploadController} from './book-upload-controller.mjs';
import {t,onUiLocaleChange,onBeforeUiPopstate,getUiLocale,getUiNavigationLocale,uiHref,uiReady,requestUiRoute,adoptUiOwner} from './ui-locale.mjs';
import {uiAuthoredPath} from './ui-locale-codec.mjs';
import {authEntryReturn,safeMcpReturn} from './auth-return.mjs';
import {homeLocale,homeText} from './home-locale.mjs';
import {bookPresentation,bookResumePresentation} from './book-presentation.mjs';
import {catalogEditorialCopy} from './catalog-editorial-copy.mjs';
import {positionStorageKey} from './reading-progress.mjs';
import {deviceBookStore,prepareOfflineResources} from './offline-reading.mjs';
import {createUploadState} from './upload-state.mjs';
import {createOwnerScope,readOwnerResponse} from './owner-scope.mjs';
import {invalidatePaletteLibraries} from './palette-library.mjs';
import {mountSquirrelPosition} from './squirrel-position.mjs';
import {mountAuthDialog} from './auth-dialog.mjs';
import {safeReaderReturn,safeGiftReturn} from './reader-return.mjs';
import {createLibraryViewHistory,safeLibraryReturn,writeLibraryView,authReturnTarget} from './library-view-state.mjs';
import {chineseTrialUrl} from './catalog-sample.mjs';
import {mountLibraryArrival} from './library-arrival.mjs';
import {mountReadingArrival} from './reading-arrival.mjs';
import {mountReadingDashboard} from './reading-dashboard.mjs';
import {mountLibraryNotebook} from './library-notebook.mjs';
import {currentReadingBookmark,roomShelf,readingBookUrl,libraryShelf,manualShelfBooks,hasShelfFilters} from './library-workspace.mjs';
import {mountShelfFilters} from './library-filter-controls.mjs';
import {mountLibraryShell,roomIcons} from './library-shell.mjs';
import {mountLibraryChat} from './library-chat.mjs';
import {paintBookCover,paintBookIdentity,bookCoverLabel,bookCoverSearchText} from './book-cover-ui.mjs';
import {mountLibraryBookActions} from './library-book-actions.mjs';
import {mountShelfDrag,moveShelfBook} from './shelf-order.mjs';
import {mountIncrementalShelf} from './library-incremental.mjs';
import './site-appearance.mjs';
import {trackActionFocus} from './action-focus.mjs';
import {mountHomeNavigation,isHomeNavRoute} from './home-navigation.mjs';
import {homeEntryReady} from './home-entry-bootstrap.mjs';
await homeEntryReady;
// If the replacement is cancelled or interaction keeps this document open,
// retain its English prose and usable controllers. This route activation
// never records an explicit device or account preference.
if(location.pathname==='/'&&!document.documentElement.hasAttribute('data-ui-initial-locale'))await requestUiRoute('en');
const $=id=>document.getElementById(id);
const make=(tag,cls,text)=>{const n=document.createElement(tag);if(cls)n.className=cls;if(text!==undefined)n.textContent=text;return n;};
// Owned UI label registry (page chrome) and per-physical-node book-card label
// cache. Language commits reformat these nodes in place from cached state: no
// refresh/renderBooks/getBooks/identity/owner adoption/upload start and no
// input value changes ever happen on a language event.
const chromeLabels=new Map(),cardLabels=new Map(),ownedLinks=new Set();
const specText=spec=>typeof spec.render==='function'?spec.render():t(spec.id,spec.params);
const num=value=>new Intl.NumberFormat(getUiLocale()).format(value);
let uploadTitleId='portal.upload.title';
const applySpec=(n,spec)=>{const value=specText(spec);if(spec.attr)n.setAttribute(spec.attr,value);else{if(n.textContent!==value)n.textContent=value;n.setAttribute('lang',typeof spec.lang==='function'?spec.lang():spec.lang||getUiLocale());}};
const own=(n,spec)=>{if(!n)return n;chromeLabels.set(n,spec);applySpec(n,spec);return n;};
let cardPruneScheduled=false;
function scheduleCardPrune(){if(cardPruneScheduled)return;cardPruneScheduled=true;queueMicrotask(()=>{cardPruneScheduled=false;for(const node of [...cardLabels.keys()])if(node.isConnected===false)cardLabels.delete(node);});}
function registerCardNode(node,spec){cardLabels.set(node,spec);applySpec(node,spec);scheduleCardPrune();}
function ownedHref(node,target){
  node.href=uiHref(target,{keepPageLocale:true});
  node.setAttribute('data-ui-owned-href',target);
  // Only same-origin reader links carry the source needed by the reader's Back action.
  if(target.startsWith('/read?'))node.setAttribute('referrerpolicy','same-origin');
  ownedLinks.add(node);
  return node;
}
function mountCardLabels(card){for(const node of card.querySelectorAll('[data-ui-message],[data-ui-aria],[data-ui-drag-hint]')){const id=node.getAttribute('data-ui-message')||node.getAttribute('data-ui-aria')||node.getAttribute('data-ui-drag-hint'),attrName=node.getAttribute('data-ui-aria')?'aria-label':node.getAttribute('data-ui-drag-hint')?'data-drag-hint':null;let params=null;try{params=node.getAttribute('data-ui-message-params')?JSON.parse(node.getAttribute('data-ui-message-params')):null;}catch{params=null;}registerCardNode(node,{id,params,attr:attrName});}scheduleCardPrune();}
// Static card label stamping: kept self-contained so the real card factory can
// also run in isolated extraction fixtures without module-scope references.
const cardLabel=(node,id,params,attrName=null)=>{const value=t(id,params);if(attrName)node.setAttribute(attrName,value);else{node.textContent=value;node.setAttribute('lang',getUiLocale());}node.setAttribute(attrName?'data-ui-aria':'data-ui-message',id);if(params)node.setAttribute('data-ui-message-params',JSON.stringify(params));if(typeof registerCardNode==='function')registerCardNode(node,{id,params,attr:attrName});return node;};
own($('confirm-upload'),{id:'portal.upload.save'});
const ownerScope=createOwnerScope();
let libraryArrival=null,personalizationPending=false;
let refreshGeneration=0,pdfOnboarding=null,followedPdfId=null;
let accountStateEpoch=0;
let accountForeground=null,accountForegroundLoad=null;
let session=null,books=[],shelfControls=null,selectedCurrent=null,pendingUpload=false,pendingChat=false,pendingNotebook=false,upload=createUploadState(),shell=null,chat=null,dashboard=null,notebook=null,bookActions=null,shelfDrag=null,setupInvite=null,shelfRevision=0,orderOperation=null,homeMenu=null,squirrelPosition=null,readingWorkspace=null,readingWorkspacePromise=null,readingWorkspaceOwner=null;
let sessionActivity=null;
void import('./auth-session-activity.mjs').then(({mountSessionActivity})=>{sessionActivity=mountSessionActivity({getOwner:()=>session?.user?.id});}).catch(()=>{});
// GET-179: one pure view codec plus one explicit lifecycle adapter own the
// library URL; overlays open/close/tab only through these explicit hooks.
let viewHistory=null,bootstrapped=false,identityResolved=false,syncingOverlay=false;
let uploadProgressMessage=null;
const paintStatus=(id,text,error=false)=>{$(id).textContent=text;$(id).classList.toggle('error',error);};
// Replacing this owned slot invalidates its earlier progress descriptor.
const status=(id,text,error=false)=>{if(id==='upload-status')uploadProgressMessage=null;const target=$(id);chromeLabels.delete(target);if(text&&typeof text==='object'){own(target,text);target.classList.toggle('error',error);}else paintStatus(id,text,error);};
function showUploadProgress(update,ticket,operation){
  if(!ownerScope.isCurrent(ticket)||upload!==operation||!operation.busy)return;
  status('upload-status',t(update.id,update.params));
  $('upload-status').setAttribute('lang',getUiLocale());
  uploadProgressMessage={id:update.id,params:update.params,ticket,operation};
}
function updateUploadProgressLabel(){
  const progress=uploadProgressMessage;if(!progress)return;
  if(!ownerScope.isCurrent(progress.ticket)||upload!==progress.operation||!progress.operation.busy){uploadProgressMessage=null;return;}
  paintStatus('upload-status',t(progress.id,progress.params));
  $('upload-status').setAttribute('lang',getUiLocale());
}
const api=async(url,data,ticketOrOptions=ownerScope.capture())=>{
  const options=Object.hasOwn(ticketOrOptions||{},'owner')?{}:ticketOrOptions||{},ticket=Object.hasOwn(ticketOrOptions||{},'owner')?ticketOrOptions:ownerScope.capture();
  const maySubmit=()=>!options.signal?.aborted&&ownerScope.isCurrent(ticket)&&session?.user?.id===ticket.owner;
  const prepared=session?.billing?.enabled&&data!==undefined?await prepareCreditRequest({url,data,session,owner:ticket.owner,isCurrent:maySubmit,locale:getUiLocale()}):data;
  if(options.signal?.aborted)throw Object.assign(new Error('Request cancelled before submission'),{name:'AbortError',preSubmit:true});
  return readOwnerResponse(ownerScope,ticket,()=>{options.onDispatch?.();return privacyFetch(url,{...(options.signal?{signal:options.signal}:{}),...(options.keepalive?{keepalive:true}:{}),...(prepared===undefined?{}:{method:'POST',body:JSON.stringify(prepared)}),headers:{'Content-Type':'application/json','X-Leafhour-Client-Platform':'web',...(/\/chat$/.test(url)?{'X-Leafhour-Time-Zone':Intl.DateTimeFormat().resolvedOptions().timeZone||'UTC'}:{}),...(options.onProgress?{Accept:'application/x-ndjson'}:{}),...((url.startsWith('/api/library')||url.startsWith('/api/account')||url.startsWith('/api/book-gifts')||url==='/api/shelf-projects'||url.startsWith('/api/billing'))?{'X-Reader-Owner':ticket.owner}:{})}},{fetcher:fetch,locale:getUiLocale(),owner:ticket.owner,isCurrent:maySubmit}).catch(()=>{throw Object.assign(Error('网络暂时无法连接，请稍后重试。'),{retryable:true});});},()=>{ownerScope.adopt('guest');void adoptUiOwner(null);session={...session,user:null};clearPrivateUI();location.reload();},{onProgress:options.onProgress});
};
const isLibrary=location.pathname==='/library';$('home-view').hidden=isLibrary;$('library-view').hidden=!isLibrary;document.body.classList.toggle('library-page',isLibrary);
const entryQuery=new URLSearchParams(location.search),workspacePage=['calendar','notes','plans'].includes(entryQuery.get('workspace'))?entryQuery.get('workspace'):null,entryReturn=authEntryReturn(entryQuery),returnToReader=safeGiftReturn(entryReturn)||safeReaderReturn(entryReturn)||safeMcpReturn(entryReturn);
let returnToLibrary=!returnToReader?safeLibraryReturn(entryReturn):null;
let pendingSettings=isLibrary&&location.hash==='#agent';
let pendingAuthEntry=isLibrary&&entryQuery.get('login')==='1';
if(isLibrary&&workspacePage){$('library-view').hidden=true;document.body.classList.add('workspace-active');$('reading-workspace').hidden=false;}
if(isLibrary&&workspacePage)for(const control of document.querySelectorAll('.shelf-tabs [data-shelf]'))control.addEventListener('click',event=>{event.preventDefault();event.stopImmediatePropagation();const scope=control.dataset.shelf;location.assign(uiHref('/library'+(scope==='private'?'?scope=private':''),{keepPageLocale:true}));},true);
const openReadingWorkspace=page=>location.assign(uiHref('/library?workspace='+page,{keepPageLocale:true}));
async function ensureReadingWorkspace(){
 if(!isLibrary||!workspacePage)return;
 if(workspacePage==='plans'){
   $('library-plans').setAttribute('aria-current','page');
   $('sidebar-book-count').hidden=true;
   for(const button of document.querySelectorAll('.shelf-tabs [data-shelf]'))button.setAttribute('aria-pressed','false');
 }
 if(!readingWorkspacePromise){
  const plans=workspacePage==='plans';
  const module=plans?import('./reading-plans.mjs'):import('./reading-workspace.mjs');
  const stylesheet=new Promise((resolve,reject)=>{
    const link=document.createElement('link');link.rel='stylesheet';link.href=plans?'/reading-plans.css':'/reading-workspace.css';
    link.addEventListener('load',resolve,{once:true});link.addEventListener('error',()=>{link.remove();reject(new Error('Workspace stylesheet unavailable'));},{once:true});
    document.head.append(link);
  });
  readingWorkspacePromise=Promise.all([module,stylesheet]).then(([module])=>{
    const mount=plans?module.mountReadingPlans:module.mountReadingWorkspace;
    readingWorkspace=mount({root:$('reading-workspace'),api,getSession:()=>session,getOwner,getBooks:()=>books,openAuth,retryEntry:()=>refresh()});
    return readingWorkspace;
  }).catch(error=>{readingWorkspacePromise=null;throw error;});
 }

 const controller=await readingWorkspacePromise;if(readingWorkspaceOwner!==getOwner()||workspacePage==='plans'){readingWorkspaceOwner=getOwner();await controller.update();}
}
function workspaceBootState(error=false){
 if(!isLibrary||!workspacePage)return;
 if(readingWorkspace){if(error)readingWorkspace.failEntry();return;}
 const root=$('reading-workspace');
 let loading=root.querySelector('[data-reading-arrival]');
 if(!loading){loading=document.createElement('div');loading.dataset.readingArrival=workspacePage;root.replaceChildren(loading);}
 const arrival=mountReadingArrival(loading);arrival.setContext(workspacePage);root.setAttribute('aria-busy',String(!error));
 if(!error){root.querySelector('.workspace-load-error')?.remove();arrival.start();return;}
 arrival.finish();
 let failure=root.querySelector('.workspace-load-error');if(failure)return;
 failure=make('div','workspace-load-error');const message=own(make('p'),{id:'ws.error'}),retry=own(make('button','arrival-retry'),{id:'ws.retry'}),back=own(make('a','arrival-retry'),{id:'ws.library'});message.setAttribute('role','status');retry.type='button';ownedHref(back,'/library');
 retry.addEventListener('click',async()=>{const focus=trackActionFocus(document,retry);try{await refresh();}catch{}finally{focus.restore($('reading-workspace').querySelector('h1')||$('reading-workspace').querySelector('.workspace-load-error button'));}});
 failure.append(message,retry,back);root.append(failure);
}

const adoptPendingReturn=()=>{
  if(!isLibrary||!returnToLibrary||pendingUpload)return;
  const target=returnToLibrary;returnToLibrary=null;const nextWorkspace=new URL(target,location.origin).searchParams.get('workspace');if(nextWorkspace&&nextWorkspace!==workspacePage){location.replace(uiHref(target));return;}
  const overlay=viewHistory?.adoptReturn(target);
  if(overlay)syncOverlay(overlay);
};
const currentLibraryReturn=()=>readingWorkspace?readingWorkspace.returnTo():workspacePage?uiHref('/library?workspace='+workspacePage):viewHistory?safeLibraryReturn('/library'+writeLibraryView('',viewHistory.snapshot()))||'/library':'/library';
// Auth returns adopt the validated safe next only after identity settles, so a
// login handoff can never be erased by the owner change it triggers, and the
// adoption never calls history.back().
const returnAfterAuth=()=>{if(returnToReader&&!pendingUpload){location.replace(uiHref(returnToReader));return true;}if(!isLibrary){location.href=uiHref('/library');return true;}return false;};
const overlayMatches=(a,b)=>!!a&&!!b&&a.kind===b.kind&&(a.tab||null)===(b.tab||null);
const openOverlayFor=overlay=>{if(!viewHistory)return;if(overlayMatches(viewHistory.snapshot().overlay,overlay))return;viewHistory.openOverlay(overlay);};
const closeOverlayFor=(kind,reason='user')=>{if(viewHistory?.snapshot().overlay?.kind===kind)viewHistory.closeOverlay(reason);};
function syncOverlay(target){
  if(syncingOverlay||!isLibrary)return;syncingOverlay=true;
  try{
    const kind=target?.kind||null;
    if(kind!=='filter')shelfControls?.close();
    if(kind!=='settings'&&$('library-settings-dialog').open)$('library-settings-dialog').close();
    if(kind!=='calendar'&&$('reading-history').open)$('reading-history').close();
    if(kind!=='notebook'&&$('library-notebook')?.open)$('library-notebook').close();
    if(kind!=='upload'&&$('upload-dialog').open)$('upload-dialog').close();
    if(kind!=='trash'&&bookActions?.getOverlayKind()==='trash')bookActions.closeDialog();
    if(kind==='filter')shelfControls?.open();
    else if(kind==='settings')shell?.openSettings(target.tab);
    else if(kind==='calendar')dashboard?.openHistory();
    else if(kind==='notebook')notebook?.open();
    else if(kind==='upload'&&!$('upload-dialog').open)openUpload();
    else if(kind==='trash'&&bookActions?.getOverlayKind()!=='trash')bookActions?.trash();
  }finally{syncingOverlay=false;}
}
if(isLibrary)document.title=t('portal.title.library');
const authDialog=mountAuthDialog({dialog:$('auth-dialog'),api,getSession:()=>session,getReturnTo:()=>uiHref(authReturnTarget({pendingUpload,readerReturn:returnToReader,libraryReturn:pendingNotebook?'/library?notebook=1':returnToLibrary,current:currentLibraryReturn(),ui:getUiNavigationLocale()})),onSessionSettled:()=>refresh().catch(error=>status('library-status',{id:'ui.generic.error'},true)),onAuthenticated:async()=>{const returnToChat=pendingChat,returnToNotebook=pendingNotebook;pendingChat=false;pendingNotebook=false;if(returnAfterAuth())return;try{await refresh();adoptPendingReturn();status('library-status','');if(pendingUpload)openUpload();else if(returnToNotebook)notebook?.open();else if(returnToChat)chat?.open();}catch(error){status('library-status',{id:'portal.status.signedInFailed'},true);}}});
const openAuth=message=>authDialog.open(message&&typeof message.messageId==='string'?message:undefined);
$('auth-dialog').addEventListener('close',()=>{pendingChat=false;pendingNotebook=false;});
const ensureUser=()=>{if(session?.user)return true;openAuth();return false;};
const getOwner=()=>{const t=ownerScope.capture();return t.owner+':'+t.revision;};
window.marginaliaPaletteAdapter={getOwner:()=>session?.user?.id||null,getOwnerToken:()=>{const t=ownerScope.capture();return t.owner+':'+t.revision;}};
// GET-188 one authored-home navigation controller on the five authored home
// routes; the canonical library keeps its own shell. The palette handoff is the
// explicit document port into the one existing bootstrap instance.
if(isHomeNavRoute(location.pathname))homeMenu=mountHomeNavigation({document,getSession:()=>session,getBooks:()=>books,getOwner:()=>ownerScope.capture(),openAuth,openPalette:opener=>{document.dispatchEvent(new CustomEvent('palette:open',{detail:opener}));}});
dashboard=mountReadingDashboard({shelfOnly:true,root:$('reading-dashboard'),overviewRoot:$('reading-overview'),historyRoot:$('reading-history'),api,getSession:()=>session,getBooks:()=>books,getOwner,openAuth,refresh,onCurrentBook:book=>{selectedCurrent=book?.bookId||null;renderBooks();},onOverlay:overlay=>openOverlayFor(overlay),onClose:kind=>closeOverlayFor(kind,'user')});
if(isLibrary){notebook=mountLibraryNotebook({api,getSession:()=>session,getOwner,getBooks:()=>books,openAuth:()=>{pendingNotebook=true;openAuth();},onOpen:()=>openOverlayFor({kind:'notebook'}),onClose:()=>closeOverlayFor('notebook','user')});$('library-notebook-open').addEventListener('click',()=>{shell?.closeNavigation();openReadingWorkspace('notes');});}
const readingDesk=isLibrary&&!workspacePage?mountLibraryDesk($('library-desk')):null;
let libraryChatWorkspace=null,importShelf=null;
let taskStorage=null;try{taskStorage=localStorage;}catch{}
let linkImport;
const feeds=readingDesk?mountLibraryFeeds({
  api,ownerScope,storage:taskStorage,ensureUser,closeNavigation:()=>shell?.closeNavigation(),
  onOpen:()=>linkImport.show('feed-link-slot',null,{fresh:true}),
  onChange:()=>linkImport?.paintSubscription(),
  choose(entry){openUpload(entry);}
}):null;
linkImport=mountLinkImport({
  t,getUiLocale,onUiLocaleChange,api,ownerScope,own,status,refresh,subscriptions:feeds,
  findSaved:url=>url&&books.find(book=>book.visibility==='private'&&book.source?.url===url),
  openSaved:book=>location.assign(uiHref(readingBookUrl(book))),
  openBook:id=>location.assign(uploadedBookHref(id))
});
const bookUploads=createBookUploadController({api,getOwner:()=>session?.user?.id||null,getSession:()=>session,storage:taskStorage,onReady:()=>{void refresh().catch(()=>status('library-status',{id:'ui.generic.error'},true));}});
if(!isLibrary){const controls=$('library-filter-controls');controls.classList.add('home-shelf-filters');$('featured-books').before(controls);}
shelfControls=mountShelfFilters({root:$('library-filter-controls'),hasSections:()=>isLibrary&&!!session?.user,onOpenChange:open=>{if(!isLibrary)return;if(open)openOverlayFor({kind:'filter'});else closeOverlayFor('filter','dismiss');},onChange:action=>{shelfDrag?.reset();if(!viewHistory){renderBooks();return;}if(action.patch)viewHistory.setView(action.patch,{source:action.source||'user'});else if(action.clear)viewHistory.clearView(action.clear);else if(action.clearAll)viewHistory.clearAll();}});
if(isLibrary){
  // Keep the existing scope URL, browser history and saved search. The
  // catalog stays readable even before it has been added to this account.
  own($('shelf-sections'),{id:'portal.room.library',attr:'aria-label'});
  for(const [id,label,scope] of [['shelf-mine','shelf.mine','all'],['shelf-community','shelf.community','public'],['empty-community','shelf.pick','public']]){
    const control=own($(id),{id:label});
    control.addEventListener('click',()=>{
      shelfControls.set({scope});
      if(id==='empty-community')$('shelf-community').focus();
    });
  }
}
if(isLibrary){chat=mountLibraryChat({root:$('library-chat'),api,accountDefault:true,uploadPlacement:'menu',uploadController:bookUploads,mountUpload:mountChatBookUpload,getSession:()=>session,getBooks:()=>books,getOwner:()=>ownerScope.capture().owner,openAuth:message=>{pendingChat=true;openAuth(message);},getCurrentBook:()=>dashboard.getCurrentBook(),dismissOnOutside:()=>false,onViewChange:open=>{libraryChatWorkspace?.setOpen(open);if(open){libraryArrival?.suspend();setupInvite?.update();}else libraryArrival?.update();},positionLauncher:launcher=>{squirrelPosition=mountSquirrelPosition({launcher,labels:{ariaDescription:t('squirrel.drag.description'),title:t('squirrel.title')}});return squirrelPosition;}});shell=mountLibraryShell({getSession:()=>session,api,getBooks:()=>books,getCurrentBook:()=>dashboard.getCurrentBook(),inboxRoot:$('daily-reading-inbox'),onRestored:()=>refresh(),onProfileUpdated:(profile,userId)=>{if(session?.user?.id!==userId)return;Object.assign(session.user,profile);shell.update();},onPreferenceMemorySaved:adoptPreferenceMemory,onReadingPreferencesSaved:saved=>{if(session)session.readingPreferences=saved;void setupInvite?.refresh({changed:true,keys:['mode','preferredLanguage','theme']});},openAuth,onLogout:signOut,onHistory:()=>openReadingWorkspace('calendar'),onPlans:()=>openReadingWorkspace('plans'),onOpenChat:()=>chat.open(),onSettingsOpen:tab=>openOverlayFor({kind:'settings',tab}),onSettingsClose:()=>closeOverlayFor('settings','user'),onSettingsTab:tab=>{const current=viewHistory?.snapshot().overlay;if(current?.kind==='settings'&&current.tab!==tab)openOverlayFor({kind:'settings',tab});}});$('reading-setup-invite').hidden=true;bookActions=mountLibraryBookActions({api,getSession:()=>session,getBooks:()=>manualShelfBooks(books),getOwner,getRevision:()=>shelfRevision,setRevision:value=>{shelfRevision=value;},onReorder:saveShelfOrder,onChanged:()=>refresh(),onPinsChanged:async saved=>{const owner=getOwner();accountStateEpoch++;accountForeground?.invalidate();const {applyShelfPins}=await loadAccountShelfSync();if(owner!==getOwner())return;books=applyShelfPins(books,saved);renderBooks();},openAuth,onOverlay:overlay=>openOverlayFor(overlay),onClose:(kind,reason)=>{if(kind==='trash')closeOverlayFor('trash',reason);}});shelfDrag=mountShelfDrag({grid:$('library-books'),getBooks:()=>manualShelfBooks(books),getOwner,onReorder:saveShelfOrder,onError:error=>status('library-status',{id:'ui.generic.error'},true)});$('library-trash').addEventListener('click',()=>{shell.closeNavigation();bookActions.trash();});}else roomIcons();
if(isLibrary&&!workspacePage)libraryArrival=mountLibraryArrival({api,getOwner,getSession:()=>session,surface:chat.surface(),onOpenChat:()=>chat.open(),storage:taskStorage});
if(isLibrary)viewHistory=createLibraryViewHistory({window,getUiLocale,onBeforeUiPopstate,onChange:(snapshot,meta)=>{
  shelfControls?.apply(snapshot.view);
  renderBooks();
  if(meta.source!=='hydrate')syncOverlay(snapshot.overlay);
}});
if(isLibrary){libraryChatWorkspace=mountReaderChatWorkspace({root:$('library-chat'),onBack:()=>chat.close(),initialWidth:480,storageKey:'marginalia:ui:library-chat-width',labels:{resize:t('chat.resize')}});onUiLocaleChange(()=>libraryChatWorkspace.setLabels({resize:t('chat.resize')}));importShelf=mountBookImportShelf({root:$('library-imports'),controller:bookUploads,getBooks:()=>books});}
let shelfPublish=null;
const publishTrigger=isLibrary&&!workspacePage?$('shelf-publish'):null;
if(publishTrigger){
  own($('shelf-publish-label'),{render:()=>({'zh-Hans':'分享书架','zh-Hant':'分享書架',ja:'本棚を共有'})[getUiLocale()]||'Share shelf'});
  onUiLocaleChange(()=>shelfPublish?.relabel());
  publishTrigger.addEventListener('click',async()=>{
    const ticket=ownerScope.capture();
    if(!session?.user?.id||session.user.is_anonymous||publishTrigger.getAttribute('aria-busy')==='true')return;
    publishTrigger.setAttribute('aria-busy','true');
    try{
      const {mountShelfPublish}=await import('./shelf-publish.mjs');
      if(!ownerScope.isCurrent(ticket))return;
      shelfPublish??=mountShelfPublish({trigger:publishTrigger,api,getOwner,getBooks:()=>books,getLocale:getUiLocale,bookCoverLabel,bookCoverSearchText,paintBookCover});
      shelfPublish.open();
    }catch{
      if(ownerScope.isCurrent(ticket))status('library-status',{id:'ui.generic.error'},true);
    }finally{if(ownerScope.isCurrent(ticket))publishTrigger.removeAttribute('aria-busy');}
  });
}
const shelfList=isLibrary?mountIncrementalShelf({grid:$('library-books'),controls:$('shelf-more'),renderItem:bookCard}):null;
// Legacy lifecycle name keeps the page's owner/reset seams on one controller.
pdfOnboarding={refresh:()=>bookUploads.refresh(),reset:()=>bookUploads.syncOwner()};
window.addEventListener('pagehide',event=>{if(!event.persisted){bookUploads.dispose();readingWorkspace?.dispose();}});
function clearPrivateUI({keepAuthDialog=false,preserveView=false}={}){
  if(typeof publishTrigger!=='undefined'&&publishTrigger){
    shelfPublish?.clear();publishTrigger.hidden=true;publishTrigger.removeAttribute('aria-busy');
  }
  books=books.filter(book=>book.visibility==='public').map(source=>{const book={...source,resume:null,journey:null,translationLanguages:[],supportsParallel:false,translatedParagraphs:0,translationCoverage:'none'};for(const key of ['pinned','readingStateReady','lastReadAt','shelfPosition','addedAt','archivedAt','personalizationPending','inMyShelf'])delete book[key];return book;});
  // GET-188: the optional home resume row is removed synchronously at the
  // owner transition, before any slower reconciliation can repaint it.
  homeMenu?.clear(ownerScope.capture());
  if(typeof readingDesk!=='undefined')readingDesk?.clear();
  if(typeof feeds!=='undefined')feeds?.reset();
  $('library-resume')?.replaceChildren();if($('library-resume')){$('library-resume').hidden=true;delete $('library-resume').dataset.bookmarkKey;}
  // GET-178 owner boundary: every real account transition clears any open
  // command-palette cache and rendered private results synchronously.
  invalidatePaletteLibraries();
  if(!preserveView)viewHistory?.adoptOwner();
  libraryArrival?.clear();personalizationPending=false;
  readingWorkspace?.clear();readingWorkspaceOwner=null;notebook?.clear();bookActions?.clear();shelfDrag?.reset();shelfRevision=0;orderOperation=null;
  for(const id of ['upload-status','library-status','upload-filename'])status(id,'');
  if(typeof showImportMode==='function'){
    linkImport.clear();
    showImportMode('file');
  }
  for(const id of preserveView?['book-file']:['book-file','book-search'])$(id).value='';if(!keepAuthDialog){status('auth-status','');authDialog.reset();if($('auth-dialog').open)$('auth-dialog').close();}
  if($('upload-dialog').open)$('upload-dialog').close();$('upload-dialog').removeAttribute('aria-busy');$('confirm-upload').disabled=true;own($('confirm-upload'),{id:'portal.upload.save'});$('book-file').disabled=false;
  if($('reading-history').open)$('reading-history').close();pendingUpload=false;pendingChat=false;selectedCurrent=null;upload=createUploadState();pdfOnboarding?.reset();followedPdfId=null;if(!preserveView)shelfControls?.reset();document.querySelectorAll('[data-shelf]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.shelf==='all')));
  chat?.reset();shell?.update();setupInvite?.update();dashboard?.clear();renderBooks();
}
function landingBookCard(book){
  const cardLabel=(node,id,params,attrName=null)=>{const value=t(id,params);if(attrName)node.setAttribute(attrName,value);else{node.textContent=value;node.setAttribute('lang',getUiLocale());}node.setAttribute(attrName?'data-ui-aria':'data-ui-message',id);if(params)node.setAttribute('data-ui-message-params',JSON.stringify(params));if(typeof registerCardNode==='function')registerCardNode(node,{id,params,attr:attrName});return node;};
  // Only bundled editorial metadata is translated. Imported titles, prose and
  // unknown saved labels remain literal; no source or progress is rewritten.
  const catalog=!!catalogEditorialCopy(book,'en');
  const titleText=()=>bookCoverLabel(book,getUiLocale()).title;
  const catalogText=value=>catalog?bookPresentation(book,getUiLocale()).description||value:value;
  const contentLabel=(node,render,lang)=>{node.textContent=render();if(lang)node.setAttribute('lang',lang());if(typeof registerCardNode==='function')registerCardNode(node,{render,lang});return node;};
  const card=make('article','book-card'),art=make('a','book-art '+(book.cover||'private'));art.href='/read?book='+encodeURIComponent(book.bookId);
  const cover=make('div','book-cover'),light=make('span','book-scene-light');light.setAttribute('aria-hidden','true');
  paintBookCover(cover,book);art.append(cover,light);
  const meta=make('div','book-meta'),label=make('div','book-label');label.append(cardLabel(make('span'),book.visibility==='public'?'portal.card.public':'portal.card.private',book.visibility==='public'?null:{format:String(book.source?.format||'TEXT').toUpperCase()}));
  meta.append(label,contentLabel(make('h3'),titleText),contentLabel(make('p','book-author'),()=>bookCoverLabel(book,getUiLocale()).author||book.source.filename),book.description?contentLabel(make('p','book-description'),()=>catalogText(book.description)):cardLabel(make('p','book-description'),'books.descriptionFallback'));
  let resume=book.resume;if(!session?.user){try{const local=JSON.parse(localStorage.getItem(positionStorageKey(book.bookId))||'null');if(local?.passageId&&local.chapterLabel&&local.contentVersion===book.source.sha256)resume={chapterId:local.chapterId,label:local.chapterLabel,passageId:local.passageId};}catch{}}
  const readerTarget=readingBookUrl(book,resume);art.href=readerTarget;typeof ownedHref==='function'&&ownedHref(art,readerTarget);
  if(resume){const project=()=>bookResumePresentation(book,resume,getUiLocale(),number=>t('navigation.chapter',{number}));meta.append(contentLabel(make('p','book-resume'),()=>project().text,()=>project().lang));}
  const artLabel={attr:'aria-label',render:()=>t(resume?'portal.card.continueAria':'portal.card.readAria',{title:titleText()})};
  art.setAttribute('aria-label',artLabel.render());if(typeof registerCardNode==='function')registerCardNode(art,artLabel);
  const bottom=make('div','book-bottom'),read=cardLabel(make('a','book-read'),resume?'portal.card.continue':'portal.card.start');read.href=readerTarget;typeof ownedHref==='function'&&ownedHref(read,readerTarget);bottom.append(read);
  if(book.chineseSample){const sampleTarget=chineseTrialUrl(book);const trial=cardLabel(make('a','source-link'),'portal.card.sampleLink');trial.href=sampleTarget;typeof ownedHref==='function'&&ownedHref(trial,sampleTarget);bottom.append(trial);}
  if(book.source.url){const source=cardLabel(make('a','source-link'),'portal.card.source');source.href=book.source.url;source.target='_blank';source.rel='noopener noreferrer';bottom.append(source);}else bottom.append(cardLabel(make('span'),'portal.card.paragraphs',{count:book.paragraphs}));
  meta.append(bottom);card.append(art,meta);return card;
}
async function addToShelf(book,control){
  if(!session?.user){openAuth();return;}
  if(control.disabled||!control.isConnected)return;
  const owner=getOwner(),focus=trackActionFocus(document,control);
  control.disabled=true;
  try{
    const result=await api('/api/library/shelf/add',{bookId:book.bookId});
    if(getOwner()!==owner)return;
    if(result.bookId!==book.bookId||result.inMyShelf!==true||!Number.isSafeInteger(result.shelfRevision))throw Error();
    if(result.shelfRevision<shelfRevision){await refresh();return;}
    accountStateEpoch++;accountForeground?.invalidate();shelfRevision=result.shelfRevision;
    books=books.map(row=>row.bookId===book.bookId?{...row,inMyShelf:true}:row);
    status('library-status',{id:'shelf.added'});renderBooks();
  }catch{
    if(getOwner()!==owner)return;
    status('library-status',{id:'ui.generic.error'},true);
    control.disabled=false;
  }finally{
    if(getOwner()===owner){
      const card=[...$('library-books').children].find(row=>row.dataset.bookId===book.bookId);
      focus.restore(card?.querySelector('.book-card-link'));
    }else focus.stop();
  }
}
function bookCard(book){
  const identityLabel=(node,id)=>{const spec={attr:'aria-label',render:()=>t(id,{title:bookCoverLabel(book,getUiLocale()).title})};node.setAttribute(spec.attr,spec.render());if(typeof registerCardNode==='function')registerCardNode(node,spec);};
  const card=make('article','book-card'),link=make('a','book-card-link'),readerTarget=readingBookUrl(book);
  link.href=readerTarget;ownedHref(link,readerTarget);identityLabel(link,book.resume?'portal.card.continueAria':'portal.card.readAria');
  const art=make('div','book-art '+(book.cover||'private')),cover=make('div','book-cover');
  paintBookCover(cover,book);art.append(cover);
  const meta=make('div','book-meta'),heading=make('h3'),title=make('span','book-title-link'),author=make('p','book-author');
  paintBookIdentity(title,book);
  // A source filename is literal fallback text, not an author to relocalize.
  if(bookCoverLabel(book,getUiLocale()).author)paintBookIdentity(author,book,'author');else{author.textContent=book.source?.filename||'';author.setAttribute('lang','und');author.setAttribute('title',author.textContent);}
  heading.append(title);meta.append(heading,author);
  link.append(art,meta);card.append(link);
  const label=make('p','book-label');
  if(book.chineseSample){
    const sampleTarget=chineseTrialUrl(book),trial=cardLabel(make('a','source-link'),'portal.card.sampleShort',{count:book.chineseSample.paragraphs});
    trial.href=sampleTarget;ownedHref(trial,sampleTarget);label.append(trial);
  }else{
    if(['article','transcript'].includes(book.source?.kind))cardLabel(label,'desk.'+book.source.kind);
    else cardLabel(label,book.visibility==='public'?'portal.card.public':'portal.card.private',book.visibility==='public'?null:{format:String(book.source?.format||'TEXT').toUpperCase()});
  }
  card.append(label);bookActions?.decorate(card,book);
  if(book.visibility==='public'&&book.inMyShelf===false&&!book.pinned){
    const add=cardLabel(make('button','community-add'),'shelf.add');add.type='button';
    identityLabel(add,'shelf.addName');add.addEventListener('click',()=>void addToShelf(book,add));card.append(add);
  }else if(book.visibility==='public'&&(book.inMyShelf===true||book.pinned)&&shelfControls?.read().scope==='public'){
    card.append(cardLabel(make('span','community-added'),'shelf.added'));
  }
  const grip=make('button','book-drag-handle');grip.type='button';cardLabel(grip,'portal.drag.hint',null,'data-drag-hint');grip.setAttribute('aria-describedby','shelf-order-help');const symbol=make('span');symbol.dataset.icon='grip-vertical';symbol.setAttribute('aria-hidden','true');grip.append(symbol);card.append(grip);mountCardLabels(card);identityLabel(grip,'portal.drag.aria');grip.addEventListener('keydown',event=>{if(!['ArrowLeft','ArrowRight'].includes(event.key))return;event.preventDefault();const ids=manualShelfBooks(books).map(b=>b.bookId),index=ids.indexOf(book.bookId),target=ids[index+(event.key==='ArrowLeft'?-1:1)];if(target)saveShelfOrder(moveShelfBook(ids,book.bookId,target,event.key==='ArrowLeft'?'before':'after')).catch(error=>status('library-status',{id:'ui.generic.error'},true));});grip.addEventListener('click',event=>{if(event.detail===0)card.querySelector('.book-action-trigger').click();});shelfDrag?.decorate(card);roomIcons(card);return card;
}
async function saveShelfOrder(ids){
  if(orderOperation)return;accountStateEpoch++;accountForeground?.invalidate();shelfControls?.set({sort:'manual'});const owner=getOwner(),operation={owner},previousOrder=manualShelfBooks(books).map(book=>book.bookId),focused=document.activeElement,focusBook=focused?.closest('[data-book-id]')?.dataset.bookId,focusClass=focused?.classList.contains('book-drag-handle')?'book-drag-handle':focused?.classList.contains('book-action-trigger')?'book-action-trigger':null;orderOperation=operation;bookActions?.closeMenu();const rank=new Map(ids.map((id,index)=>[id,index]));books=books.map(b=>({...b,shelfPosition:rank.get(b.bookId)}));renderBooks();if(focusBook&&focusClass){const restored=[...document.querySelectorAll('[data-book-id]')].find(card=>card.dataset.bookId===focusBook);restored?.querySelector('.'+focusClass)?.focus({preventScroll:true});}status('library-status',{id:'portal.order.saving'});const focus=focusBook&&focusClass?trackActionFocus(document,document.activeElement):null;
  try{if(session?.user){const saved=await api('/api/library/order',{bookIds:ids,baseRevision:shelfRevision});if(owner!==getOwner())return;shelfRevision=Math.max(shelfRevision,saved.revision);accountStateEpoch++;}else{localStorage.setItem('marginalia-shelf-order:guest',JSON.stringify(ids));}if(owner===getOwner())status('library-status',{id:'portal.order.saved'});}
  catch(error){if(owner===getOwner()){try{await refresh();}catch{if(owner===getOwner()){const previousRank=new Map(previousOrder.map((id,index)=>[id,index]));books=books.map((book,index)=>({...book,shelfPosition:previousRank.get(book.bookId)??previousOrder.length+index}));renderBooks();}}if(owner===getOwner())status('library-status',{id:'portal.order.failed'},true);}}
  finally{if(orderOperation===operation)orderOperation=null;if(focus){if(owner===getOwner()){const card=[...document.querySelectorAll('[data-book-id]')].find(node=>node.dataset.bookId===focusBook);focus.restore(card?.querySelector('.'+focusClass));}else focus.stop();}}
}
function shelfEmptyHelpId({query='',language='all',form='all'}={}){
  if(query.trim())return 'portal.empty.filteredHelp';
  return language!=='all'||form!=='all'?'filter.languageEmptyHelp':'portal.empty.filteredHelp';
}
function renderHomeBooks(){
  const visible=books.filter(book=>book.visibility==='public');
  shelfControls?.update(visible);
  if(!bootstrapped&&!visible.length)return;
  const filters=shelfControls?.read()||{},matches=libraryShelf(visible,filters,{searchText:bookCoverSearchText});
  $('search-clear').hidden=!filters.query;
  if(matches.length){$('featured-books').replaceChildren(...(hasShelfFilters(filters)?matches:matches.slice(0,3)).map(landingBookCard));return;}
  const empty=make('div','home-shelf-empty'),title=own(make('h3'),{id:'portal.empty.filtered'}),help=own(make('p'),{id:shelfEmptyHelpId(filters)}),clear=own(make('button','outline'),{id:'filter.clearAll'});
  clear.type='button';clear.addEventListener('click',()=>shelfControls.clearAll());empty.append(title,help,clear);$('featured-books').replaceChildren(empty);
}
function renderReadingBookmark(inventory=books){
  const root=$('library-resume');if(!root)return;
  const book=currentReadingBookmark(inventory);
  if(!book){root.replaceChildren();delete root.dataset.bookmarkKey;root.hidden=true;return;}
  const key=getOwner()+':'+book.bookId+':'+book.resume.passageId+':'+book.source?.sha256;
  if(root.dataset.bookmarkKey!==key){
    root.replaceChildren();root.dataset.bookmarkKey=key;
    const link=make('a','resume-bookmark');const target=readingBookUrl(book);ownedHref(link,target);
    const cover=make('div','resume-cover');cover.setAttribute('aria-hidden','true');paintBookCover(cover,book);
    const copy=make('div','resume-copy'),label=cardLabel(make('p','resume-label'),'dash.today.label.resume'),title=make('h2'),chapter=make('p','resume-chapter'),action=cardLabel(make('span','resume-action'),'dash.read.continue');
    const author=make('p','desk-author');paintBookIdentity(author,book,'author');
    copy.append(label,title,author,chapter);link.append(cover,copy,action);root.append(link);mountCardLabels(root);
  }
  paintBookIdentity(root.querySelector('h2'),book);
  const chapter=root.querySelector('.resume-chapter'),project=()=>bookResumePresentation(book,book.resume,getUiLocale(),number=>t('navigation.chapter',{number}));
  registerCardNode(chapter,{render:()=>project().text,lang:()=>project().lang});chapter.hidden=!chapter.textContent;
  root.hidden=false;
}
function renderBooks(){
  if(!isLibrary){renderHomeBooks();return;}
  if(typeof publishTrigger!=='undefined'&&publishTrigger)publishTrigger.hidden=!session?.user?.id||!!session.user.is_anonymous||!bootstrapped;
  const filters=shelfControls?.read()||{query:$('book-search').value},query=filters.query.trim();
  const community=filters.scope==='public',mine=session?.user?books.filter(book=>book.inMyShelf!==false||book.pinned):books;
  const filtered=hasShelfFilters(community&&session?.user?{...filters,scope:'all'}:filters);
  const inventory=community?books.filter(book=>book.visibility==='public'):mine;
  const shelf=libraryShelf(inventory,filters,{searchText:bookCoverSearchText}),room={featured:null,books:shelf,total:shelf.length};
  const sections=$('shelf-sections');
  if(sections){
    sections.hidden=!session?.user||!bootstrapped;
    $('shelf-mine').setAttribute('aria-pressed',String(!community));
    $('shelf-community').setAttribute('aria-pressed',String(community));
    $('empty-community').hidden=community||filtered||!session?.user;
  }
  const quiet=!!session?.user&&!community&&!filtered&&!mine.length;
  const controls=$('library-filter-controls');
  if(controls)controls.hidden=quiet;
  for(const id of ['room-count','sidebar-book-count'])if($(id))$(id).hidden=quiet;
  if(quiet&&typeof publishTrigger!=='undefined'&&publishTrigger)publishTrigger.hidden=true;
  renderReadingBookmark(books);importShelf?.update();
  shelfControls?.update(inventory);shelfControls?.setPending(personalizationPending);
  if(typeof feeds!=='undefined')feeds?.update(books);
  if(typeof readingDesk!=='undefined')readingDesk?.update(mine,{inventory:books,owner:getOwner(),hidden:community||filtered||!!dashboard?.isLoading(),pending:personalizationPending||!bootstrapped});
  const anchorId=document.activeElement?.closest('[data-book-id]')?.dataset.bookId;
  $('library-books').dataset.sort=filters.sort||'recent';
  if(shelfList)shelfList.setItems(room.books,{key:JSON.stringify([getOwner(),filters]),anchorId});else $('library-books').replaceChildren();
  $('library-books').setAttribute('aria-busy','false');$('reading-dashboard').hidden=!dashboard?.isLoading();$('shelf-title').hidden=!room.books.length;own($('shelf-title'),{render:()=>room.featured?t('portal.shelf.titleMore'):t('portal.shelf.title')});$('shelf-title').classList.toggle('sr-only',!room.featured);$('library-shelf').classList.toggle('with-current',!!room.featured);$('library-shelf').hidden=dashboard?.isLoading()||!!room.featured&&!room.books.length;
  const roomLoading=!!dashboard?.isLoading(),bookCount=inventory.length;
  const currentBook=dashboard?.getCurrentBook(),todayHeading=$('reading-dashboard').querySelector('.today-heading');if(currentBook&&todayHeading)bookActions?.decorate(todayHeading,currentBook);
  const mixed=inventory.some(b=>['article','transcript'].includes(b.source?.kind));
  own($('room-title'),{render:()=>query?t('portal.room.search'):filters.scope==='private'?t('portal.room.private'):t('portal.room.library')});own($('room-count'),{render:()=>roomLoading?'':filtered?t(mixed?'desk.filtered':'portal.count.filtered',{shown:num(room.total),total:num(bookCount)}):t(mixed?'desk.count':'portal.count.books',{count:num(room.total)})});$('sidebar-book-count').textContent=num(mine.length);$('search-clear').hidden=!query;
  $('empty-shelf').hidden=!bootstrapped||roomLoading||!!room.total||quiet&&!!$('library-desk')&&!$('library-desk').hidden;const signedIn=!!session?.user;own($('empty-shelf').querySelector('h2'),{render:()=>filtered?t('portal.empty.filtered'):t('portal.empty.none')});own($('empty-shelf').querySelector('p'),{render:()=>filtered?t(shelfEmptyHelpId(filters)):signedIn?t('desk.uploadHelp'):t('desk.signInHelp')});$('empty-upload').hidden=filtered;$('empty-clear').hidden=!filtered;own($('empty-clear'),{render:()=>query?t('portal.empty.clearSearch'):t('portal.empty.clearFilters')});
  chat?.update();
}
function adoptPreferenceMemory(view){
  if(!session?.user||view.revision<Math.max(session.preferenceMemory?.revision||0,session.readingPreferences?.revision||0))return;
  // Account defaults never rewrite the reader's explicit URL or shelf view.
  session.preferenceMemory=view;session.readingPreferences={revision:view.revision,updatedAt:view.updatedAt,preferences:view.preferences};
  setupInvite?.update();shell?.update();
}
async function refresh(knownSession){
  const generation=++refreshGeneration,arrivalTicket=isLibrary?dashboard.begin():null;
  if(isLibrary){accountStateEpoch++;accountForeground?.invalidate();}
  workspaceBootState();
  // GET-188: every refresh generation clears the optional home resume rows
  // synchronously at its start; they return only after this generation's books
  // assignment and validated guest resume hydration, never from stale data.
  homeMenu?.clear(ownerScope.capture());
  try{
  const next=knownSession||await api('/api/auth/session');if(generation!==refreshGeneration)return;
  const firstIdentity=!identityResolved;identityResolved=true;
  const continueUpload=!session?.user&&next.user&&pendingUpload,continueChat=!session?.user&&next.user&&pendingChat,changed=ownerScope.adopt(next.user?.id||'guest');session=next;void sessionActivity?.update({reset:!!knownSession});void deviceBookStore().adopt(next.user?.id||'guest').catch(()=>{});if(globalThis.requestIdleCallback&&(!isLibrary||workspacePage!=='plans'))requestIdleCallback(()=>{void prepareOfflineResources();},{timeout:15000});void adoptUiOwner(next.user?.id||null);
  // GET-188: identity rows follow the settled session immediately, independent
  // of the optional library request below.
  homeMenu?.updateIdentity(ownerScope.capture());
  if(changed){clearPrivateUI({keepAuthDialog:authDialog.isSettingPasswordFor(next.user?.id),preserveView:firstIdentity});pendingUpload=!!continueUpload;pendingChat=!!continueChat;}authDialog.updateCapabilities();shell?.update();
  if(typeof feeds!=='undefined')feeds?.adopt(session.user?.id);
  own($('account-button'),{id:session?.user?'portal.account.library':'portal.account.signIn'});own($('library-description'),{id:session?.user?'portal.description.user':'portal.description.guest'});
  // Sign-in depends on identity, never on the optional shelf request below.
  if(pendingAuthEntry){pendingAuthEntry=false;if(!session?.user){const messages={cancelled:{messageId:'auth.return.cancelled'},expired:{messageId:'auth.return.expired'},unavailable:{messageId:'auth.return.unavailable'}};openAuth(messages[entryQuery.get('auth_error')]);}}
  if(isLibrary&&workspacePage==='plans'){
    bootstrapped=true;
    await ensureReadingWorkspace();
    return;
  }
  const library=await api(isLibrary?'/api/library?view=books':'/api/library');if(generation!==refreshGeneration)return;books=library.books;personalizationPending=isLibrary&&!!session.user;shelfRevision=library.shelfRevision||0;
  if(!session.user){try{const order=JSON.parse(localStorage.getItem('marginalia-shelf-order:guest')||'null');if(Array.isArray(order)&&order.length<=1000){const rank=new Map(order.filter(id=>typeof id==='string').map((id,index)=>[id,index]));if(rank.size)books=books.map((book,index)=>({...book,shelfPosition:rank.get(book.bookId)??order.length+index}));}}catch{}}
  if(!session.user)for(const book of books){try{const local=JSON.parse(localStorage.getItem(positionStorageKey(book.bookId))||'null');if(local?.passageId&&local.chapterLabel&&local.contentVersion===book.source.sha256)book.resume={label:local.chapterLabel,passageId:local.passageId,updatedAt:local.updatedAt,mode:local.mode,variant:local.variant};}catch{}}
  // GET-188: the menu rows render only after the current refresh generation,
  // books assignment and validated guest resume hydration, against the exact
  // captured owner revision.
  homeMenu?.update(ownerScope.capture());
  bootstrapped=true;await ensureReadingWorkspace();setupInvite?.update();
  $('library-retry').hidden=true;status('library-status','');renderBooks();
  pdfOnboarding.refresh();if(isLibrary){dashboard.update(arrivalTicket);renderBooks();if(personalizationPending){const ticket=ownerScope.capture();requestAnimationFrame(()=>setTimeout(()=>hydrateLibrary(generation,ticket),0));}else libraryArrival?.update();}
  bootstrapped=true;await ensureReadingWorkspace();
  if(isLibrary&&session?.user)void refreshAccountForeground().catch(()=>{});
  }catch(error){if(generation!==refreshGeneration)return;if(isLibrary){workspaceBootState(true);dashboard.fail(error,arrivalTicket);$('library-retry').hidden=false;$('library-books').setAttribute('aria-busy','false');}throw error;}
}
async function hydrateLibrary(generation,ticket){
  const stateEpoch=accountStateEpoch,orderAtStart=orderOperation;
  try{
    const result=await api('/api/library',undefined,ticket);
    const {hydrateAccountBooks}=await loadAccountShelfSync();
    if(generation!==refreshGeneration||!ownerScope.isCurrent(ticket))return;
    const active=document.activeElement,focused=active?.closest('[data-book-id]'),focusId=focused?.dataset.bookId,focusClass=active?.className?.split?.(' ').find(Boolean),visible=[...$('library-books').children].find(n=>n.getBoundingClientRect().bottom>0),anchorId=visible?.dataset.bookId,anchorTop=visible?.getBoundingClientRect().top;
    const stale=!!orderAtStart||!!orderOperation||stateEpoch!==accountStateEpoch||Number.isSafeInteger(result.shelfRevision)&&result.shelfRevision<shelfRevision;
    books=hydrateAccountBooks(books,result.books,{stale});if(!stale)shelfRevision=result.shelfRevision??shelfRevision;
    personalizationPending=books.some(book=>book.personalizationPending);dashboard.update(null);renderBooks();
    if(focusId&&focusClass){const card=[...$('library-books').children].find(n=>n.dataset.bookId===focusId);card?.querySelector('.'+CSS.escape(focusClass))?.focus({preventScroll:true});}
    if(anchorId&&window.scrollY>0){const anchor=[...$('library-books').children].find(n=>n.dataset.bookId===anchorId);if(anchor)window.scrollBy(0,anchor.getBoundingClientRect().top-anchorTop);}
    libraryArrival?.update();
  }catch(error){if(generation!==refreshGeneration||!ownerScope.isCurrent(ticket))return;status('library-status',{id:'arrival.pending'},true);$('library-retry').hidden=false;libraryArrival?.update();}
}
async function signOut(){
  const ticket=ownerScope.capture();await deviceBookStore().clear().catch(()=>{});await api('/api/auth/logout',{},ticket);session={...session,user:null};ownerScope.adopt('guest');void adoptUiOwner(null);clearPrivateUI();
  try{await refresh();}catch{status('library-status',{id:'portal.status.signedOut'},true);$('library-retry').hidden=false;}
}
$('account-button').addEventListener('click',event=>{if(event.metaKey||event.ctrlKey||event.shiftKey||event.altKey||typeof event.button==='number'&&event.button!==0)return;event.preventDefault();if(!session?.user){openAuth();return;}if(isLibrary)shell.openSettings('account');else location.href=uiHref('/library');});
document.querySelectorAll('[data-close]').forEach(b=>b.addEventListener('click',()=>$(b.dataset.close).close()));
for(const dialog of document.querySelectorAll('dialog'))dialog.addEventListener('click',event=>{if(event.target!==dialog)return;const r=dialog.getBoundingClientRect();if(event.clientX<r.left||event.clientX>r.right||event.clientY<r.top||event.clientY>r.bottom)dialog.close();});
document.addEventListener('click',event=>{for(const details of document.querySelectorAll('.book-details[open]'))if(!details.contains(event.target))details.open=false;});
function openUpload(entry){
  const dialog=$('upload-dialog');
  dialog.classList.remove('pdf-saved');
  uploadTitleId='portal.upload.title';
  $('upload-title').textContent=t(uploadTitleId);
  shell?.closeNavigation();
  pendingUpload=true;
  if(!ensureUser())return;
  pendingUpload=false;
  if(!upload.file){
    $('book-file').value='';
    $('upload-filename').textContent='';
    status('upload-status','');
    own($('confirm-upload'),{id:'portal.upload.save'});
  }
  $('confirm-upload').disabled=upload.busy||!upload.file;
  $('upload-progress-slot').append($('pdf-ingestion-jobs'));
  pdfOnboarding.refresh();
  if(!dialog.open){openOverlayFor({kind:'upload'});dialog.showModal();}
  showImportMode(entry||!upload.file?'link':'file',entry);
}
own($('room-add')?.querySelector('[data-ui]'),{id:'desk.add'});
for(const id of ['upload-button','empty-upload','room-add'])$(id).addEventListener('click',()=>openUpload());
function selectFile(file){
  if(!file)return;
  try{
    upload.select(file);
    if(!chat){location.href=uiHref('/library');return;}
    // Picking from the shelf and attaching in chat enter the same operation.
    const id=chat.upload(file);if(!id)return;
    upload.reset();$('book-file').value='';if($('upload-dialog').open)$('upload-dialog').close();chat.close();$('library-imports')?.scrollIntoView({block:'nearest',behavior:'auto'});
  }catch{status('upload-status',{id:'portal.upload.invalid'},true);}
}
$('book-file').addEventListener('change',e=>selectFile(e.target.files[0]));
$('transcript-browse').addEventListener('click',()=>$('transcript-file').click());
$('transcript-file').addEventListener('change',async event=>{
  const input=event.target,file=input.files[0],text=$('transcript-text');
  if(!file)return;
  const ticket=ownerScope.capture(),before=text.value;
  const current=()=>ownerScope.isCurrent(ticket)&&input.files[0]===file&&text.value===before;
  try{
    if(file.size>2*1024*1024)throw Error();
    const value=new TextDecoder('utf-8',{fatal:true}).decode(await file.arrayBuffer());
    if(!value.trim()||value.includes('\0'))throw Error();
    if(!current())return;
    text.value=value;
    status('transcript-import-status','');
    text.focus();
  }catch{
    if(current())status('transcript-import-status',{id:'desk.fileError'},true);
  }finally{
    if(input.files[0]===file)input.value='';
  }
});
function showImportMode(mode,entry){
  for(const button of document.querySelectorAll('#upload-dialog [data-mode]'))button.setAttribute('aria-pressed',String(button.dataset.mode===mode));
  for(const id of ['upload-intro','drop-zone','upload-filename','upload-explanation','confirm-upload','upload-status'])$(id).hidden=mode!=='file';
  $('upload-link-slot').hidden=mode!=='link';
  if(mode==='link')linkImport.show('upload-link-slot',entry);
  else linkImport.leave();
}
for(const button of document.querySelectorAll('#upload-dialog [data-mode]'))button.addEventListener('click',()=>showImportMode(button.dataset.mode));
for(const node of document.querySelectorAll('#upload-dialog [data-ui]'))own(node,{id:node.dataset.ui});
onUiLocaleChange(updateUploadProgressLabel);
const drop=$('drop-zone');drop.addEventListener('keydown',event=>{if(event.key==='Enter'||event.key===' '){event.preventDefault();$('book-file').click();}});
$('upload-dialog').addEventListener('close',()=>closeOverlayFor('upload','user'));
for(const event of ['dragenter','dragover'])drop.addEventListener(event,e=>{e.preventDefault();drop.classList.add('dragging');});
for(const event of ['dragleave','drop'])drop.addEventListener(event,e=>{e.preventDefault();drop.classList.remove('dragging');if(event==='drop')selectFile(e.dataTransfer.files[0]);});
$('confirm-upload').hidden=true;
$('confirm-upload').addEventListener('click',()=>selectFile(upload.file));
document.querySelectorAll('[data-shelf]').forEach(button=>{button.setAttribute('aria-label',button.dataset.shelf==='all'?t('portal.room.library'):t('portal.room.private'));button.addEventListener('click',()=>shelfControls?.set({scope:button.dataset.shelf}));});
$('book-search').addEventListener('input',()=>{shelfDrag?.reset();viewHistory?.setQuery($('book-search').value);renderBooks();});
// Unfinished IME text never reaches the URL: composition suspends the search
// commit and only the final composed query is scheduled.
$('book-search').addEventListener('compositionstart',()=>viewHistory?.compositionStart());
$('book-search').addEventListener('compositionend',()=>{if(viewHistory)viewHistory.compositionEnd($('book-search').value);renderBooks();});
$('search-clear').addEventListener('click',()=>{$('book-search').value='';shelfDrag?.reset();viewHistory?.setQuery('');renderBooks();$('book-search').focus();});
$('empty-clear').addEventListener('click',()=>{shelfControls?.clearAll();});
$('library-retry').addEventListener('click',async event=>{const focus=trackActionFocus(document,event.currentTarget);status('library-status',{id:'portal.retry.opening'});try{await refresh();}catch(error){status('library-status',{id:'ui.generic.error'},true);}finally{focus.restore($('library-retry').hidden?$('main'):$('library-retry'));}});
if(isLibrary)viewHistory.hydrate();
refresh().then(()=>{
  // One bounded session-ready reconciliation from the CURRENT snapshot, so a
  // stale hydrate target can never resurrect an overlay the user replaced.
  if(isLibrary){const overlay=viewHistory?.takeSessionOverlay();if(overlay)syncOverlay(overlay);}
  if(isLibrary&&pendingSettings){pendingSettings=false;shell.openSettings('account');}
  if(isLibrary&&entryQuery.get('login')==='1'&&session?.user){if(!returnAfterAuth())adoptPendingReturn();}}).catch(error=>{status('library-status',{id:'ui.generic.error'},true);$('featured-books').replaceChildren(own(make('p','muted'),{id:'portal.books.failed'}));});

function updatePortalLabels(){
  // Language commits relabel owned nodes in place only: no refresh(), no
  // renderBooks(), no identity/book reads, no owner adoption, no upload start
  // and no input value changes.
  for(const [n,spec] of chromeLabels){if(n.isConnected===false){chromeLabels.delete(n);continue;}applySpec(n,spec);}
  for(const [n,spec] of cardLabels){if(n.isConnected===false){cardLabels.delete(n);continue;}applySpec(n,spec);}
  for(const link of [...ownedLinks]){if(link.isConnected===false){ownedLinks.delete(link);continue;}link.href=uiHref(link.getAttribute('data-ui-owned-href')||'',{keepPageLocale:true});}
  if(isLibrary)document.title=t('portal.title.library');
  for(const [id,key] of [['library-retry','portal.retry.open'],['empty-upload','portal.empty.bringFirst']])$(id).textContent=t(key);
  $('shelf-order-help').textContent=t('portal.drag.help');
  $('upload-title').textContent=t(uploadTitleId);
  $('upload-intro').textContent=t('portal.upload.intro');
  $('upload-drop-label').textContent=t('portal.upload.drop');
  $('upload-limits').textContent=t('portal.upload.limits');
  $('upload-explanation').textContent=t('portal.upload.explanation');
  $('drop-zone').setAttribute('aria-label',t('portal.upload.choose'));
  $('upload-dialog').querySelector('.dialog-close')?.setAttribute('aria-label',t('portal.upload.close'));
  for(const [id,key] of [['sidebar-search-open','palette.title'],['library-calendar','nav.calendar'],['library-plans','plans.title'],['library-notebook-open','nav.notebook'],['library-chat-open','nav.chat'],['upload-button','nav.bring'],['library-trash','nav.trash'],['library-settings','shell.settings.title']]){
    const button=$(id),label=button?.querySelector?.('.sidebar-label');if(!button)continue;
    if(label)label.textContent=t(key);button.setAttribute('aria-label',t(key));button.dataset.hint=t(key);
  }
  $('library-menu')?.setAttribute('aria-label',t('nav.roomMenu'));
  $('daily-reading-inbox')?.setAttribute('aria-label',t('nav.dailyNotes'));
  $('library-shelf')?.setAttribute('aria-label',t('portal.shelf.title'));
  $('reading-overview')?.setAttribute('aria-label',t('dash.entry.other'));
  $('reading-history')?.setAttribute('aria-label',t('nav.calendar'));
  $('library-nav-dialog')?.setAttribute('aria-label',t('nav.roomMenu'));
  for(const button of document.querySelectorAll('[data-shelf]')){
    const value=t(button.dataset.shelf==='all'?'portal.room.library':'portal.room.private');
    const label=button.querySelector('.sidebar-label');if(label)label.textContent=value;
    button.setAttribute('aria-label',value);button.dataset.hint=value;
  }
  document.querySelector('.shelf-tabs')?.setAttribute('aria-label',t('portal.shelf.filters'));
  $('library-filter-controls')?.setAttribute('aria-label',t('filter.bookshelf'));
  if(isLibrary)for(const brand of document.querySelectorAll('a.brand')){
    brand.setAttribute('href',uiAuthoredPath('/',getUiLocale()));
    brand.setAttribute('aria-label',t('portal.brand.home'));
  }
  squirrelPosition?.updateLabels({ariaDescription:t('squirrel.drag.description'),title:t('squirrel.title')});
  shell?.updateLabels?.();
  updateUploadProgressLabel();
}
onUiLocaleChange(updatePortalLabels);void uiReady.then(updatePortalLabels);
function refreshAccountForeground(){
 if(!session?.user)return Promise.resolve(null);
 accountForegroundLoad??=loadAccountShelfSync().then(({createAccountShelfRefresh})=>{
  accountForeground=createAccountShelfRefresh({
   desk:typeof readingDesk!=='undefined'&&!!readingDesk,scope:ownerScope,current:()=>({generation:refreshGeneration,accountID:session?.user?.id,books,busy:orderOperation}),api,storage:taskStorage,
   begin:()=>{accountStateEpoch++;},
   apply:(snapshot,rows)=>{
    if(typeof readingDesk!=='undefined')readingDesk?.adoptNote(snapshot.recentNote,getOwner());
    accountStateEpoch++;books=rows;shelfRevision=snapshot.shelfRevision;personalizationPending=books.some(book=>book.personalizationPending);shelfDrag?.reset();dashboard.update(null);renderBooks();homeMenu?.update(ownerScope.capture());readingWorkspace?.refreshSummary?.();libraryArrival?.update();}
  });
  return accountForeground;
 });
 return accountForegroundLoad.then(controller=>controller.refresh()).catch(error=>{accountForegroundLoad=null;throw error;});
}
let ownerForegroundCheck=null;
const checkOwner=()=>{
 if(document.hidden||authDialog.hasPendingSessionChange())return;
 const ticket=ownerScope.capture();
 ownerForegroundCheck??=api('/api/auth/session',undefined,ticket).then(async current=>{
  if(!ownerScope.isCurrent(ticket)||document.hidden||authDialog.hasPendingSessionChange())return;
  if((current.user?.id||'guest')!==(session?.user?.id||'guest'))await refresh(current);
  else{void adoptUiOwner(current.user?.id||null);if(isLibrary&&current.user)await refreshAccountForeground();}
 }).finally(()=>{ownerForegroundCheck=null;});
 void ownerForegroundCheck.catch(()=>{});
};
window.addEventListener('focus',checkOwner);window.addEventListener('pageshow',checkOwner);window.addEventListener('online',checkOwner);document.addEventListener('visibilitychange',checkOwner);

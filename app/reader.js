import {prepareReaderStyles} from './reader-style-ready.mjs';
import {hasCloseReading,hasEncounteredRabbit,passageReadingCues} from './reader-close-reading-source.mjs';
import {readingChatExcerptIsVisible} from './reading-chat-quote.mjs';
import {mountReaderPresence} from './reader-presence.mjs';
import {createReadingBook,createReadingNavigation} from './reading-book.mjs';
import {appearanceDefaults,appearanceBounds,normalizeAppearance,openingReadingPreferences,preferredReadingMode} from './reading-preferences.mjs';
import {captureDOMSelection,excerptNeedsSourceComparison,paragraphSnapshot,validateExcerpt} from './share-model.mjs';
import {placeFloatingToolbar,placeFloatingMenu} from './toolbar-placement.mjs';
import {readerFetch,readerStorageKey,selectedBookId,readerSession,readerObservability,readerOffline} from './reader-api.mjs';
import {chooseReadingPosition,resolveReadingPosition,resumeSummary,acknowledgePosition,recoveredPositionNeedsChoice} from './reading-progress.mjs';
import {createReaderLocatorRuntime} from './reader-locator-runtime.mjs';
import {confirmsPendingPosition,offlinePositionChoice,createOfflinePositionRecovery,resolveReaderOpening} from './offline-position.mjs';
import {createProgressAutosave,createProgressSync} from './progress-sync.mjs';
import {createReadingActivityCheckpoint} from './reading-activity-checkpoint.mjs';
import {chineseOriginalOnly} from './source-language.mjs';
import {createNoteDrafts,bindNoteSave} from './note-drafts.mjs';
import {createReadingDraftStore} from './reading-draft-store.mjs';
import {readerLoginUrl} from './reader-return.mjs';
import {passagePresentation,visibleQuoteLanguage,applySourceLineation,quotePanelSourceNodes} from './passage-layers.mjs';
import {sourceEmphasisEligible} from './source-emphasis.mjs';
import {createChapterFlow,isReadingDivider} from './reading-flow.mjs';
import {startReadingLoad,mergeLoadedReadingRecords} from './reading-load.mjs';
import {formatNoteSaveReceipt as noteSaveReceipt,positionSaveState,formatDraftSaveReceipt as draftSaveReceipt} from './save-receipts.mjs';
import {captureListeningCaret,createNarrationSelectionToolbar,mountReaderLiveListening,selectionRangeRect} from './reader-live-listening.mjs';
import {mountReaderLoading} from './reader-loading.mjs';
import {applySourceFormat,sourceTimeLink,articleLinksNode,sourceResourcesNode,loadSourceStyles} from './source-resources.mjs';
import {mountBookIntroduction,mountChapterEntry,mountContentsDialog,readerBackTarget} from './reader-navigation.mjs';
import {bookPresentation,chapterDisplayTitle} from './book-presentation.mjs';
import {mountReaderBookActionsBootstrap} from './reader-book-actions-bootstrap.mjs';
import {mountParallelSettings,applyParallelAppearance,createParallelPair} from './parallel-reading.mjs';
import {mountReaderPagination,captureParagraphAnchor,paragraphScrollDelta,captureReadingLayerAnchor,scrollAnchorTarget,attachOriginalReadingPoint,originalSourceCharacterOffset,attachReadingLocator} from './reader-pagination.mjs';
import {mountReaderImmersion} from './reader-immersion.mjs';
import {mountReaderTools} from './reader-tools.mjs';
import {mountReaderConversation,readerInteractionBlocked} from './reader-conversation.mjs';
import {mountReaderSettings,mountReadingDefaults} from './reader-settings.mjs';
import {targetMatchesSource} from './translation-target.mjs';
import {trackActionFocus} from './action-focus.mjs';
import {createPersonalRecordRenderer} from './personal-record-editor.mjs';
import {personalRecordRevision} from './personal-records.mjs';
import {activeHighlights,highlightKey,highlightPartText,resolveSavedHighlight} from './highlights.mjs';
import {mountReaderHighlights,textRange} from './reader-highlights.mjs';
import {alternateNarrationSelection,mountReaderTouchSelection} from './reader-touch-selection.mjs';
import {getUiLinkLocale,getUiLocale,t,uiReady,bindUi,onUiLocaleChange,uiHref,getUiLocaleState,setUiLocale,retryUiLocale,onUiLocaleStateChange,createUiLabels} from './ui-locale.mjs';
import {mountNativeUiLocaleControl} from './ui-locale-controls.mjs';
await prepareReaderStyles(document);
await uiReady;

const READER_UI='reader.b1.',READER_SHELL='reader.shell.';
const readerOwner=()=>readerSession?.user?.id||readerSession?.offlineOwner||null;

const listenerDisposers=[];
let listeningCaret=null;
function listen(target,event,handler,options){const owned=e=>{if(!readerDisposed)return handler(e);};target.addEventListener(event,owned,options);listenerDisposers.push(()=>target.removeEventListener(event,owned,options));}
// Replaced views retain handlers only through their own nodes, allowing their
// DOM/closures to be collected instead of retaining them in the page registry.
function listenNode(target,event,handler){target.addEventListener(event,e=>{if(!readerDisposed&&target.isConnected!==false)return handler(e);});}
const ownerSubscribers=new Set();

const $=id=>document.getElementById(id);
const chapterText=$('chapter-text');
let readerOpening=null;
const reportReadingResume=(position,options={})=>{readerOpening={position,...options};dispatchReaderEvent('reader:resume');};
// Keep the same synchronous, non-bubbling reader events without duplicating their constructor at every layout/record seam.
const dispatchReaderEvent=(name,detail)=>document.dispatchEvent(new CustomEvent(name,{detail}));
function afterReaderPaint(callback){window.requestAnimationFrame(()=>window.requestAnimationFrame(()=>{if(window.requestIdleCallback)window.requestIdleCallback(callback,{timeout:2000});else setTimeout(callback,0);}));}
let observabilityStarted=false;
const observeReader=()=>{if(observabilityStarted)return;observabilityStarted=true;afterReaderPaint(()=>{if(readerDisposed)return;const operation=readerObservability.operationId;void import('./observability-bridge.mjs').then(module=>{if(!readerDisposed&&readerObservability.operationId===operation)module.mountReaderObservability({facade:readerObservability,operationId:operation,getOwner:readerOwner,document,window,getRoot:()=>chapterText,getViewport:()=>pagination.active?$('reading-pages'):null,isPaginated:()=>pagination.active,getStatus:()=>readerOpening,isInteracted:()=>entryInteracted});}).catch(()=>{});});};
listen(document,'reader:ready',observeReader);listen(document,'reader:failed',observeReader);
const ownedLabels=createUiLabels(),ownedLoginLinks=new Map(),bookLabels=new Map();
const loginLink=(node,params)=>{for(const [old]of ownedLoginLinks)if(old.isConnected===false)ownedLoginLinks.delete(old);ownedLoginLinks.set(node,params);return node.href=readerLoginUrl({...params,ui:getUiLinkLocale()});};
let readerDisposed=false,readerEpoch=0,excerptTimer;
// Per-mount slots retain only owned chrome and semantic parameters. Detached
// dynamic views are pruned, never walked or rebuilt on a locale commit.
function pruneLabels(){ownedLabels.prune();for(const [node]of bookLabels)if(node.isConnected===false)bookLabels.delete(node);}
function label(node,id,params,attribute){if(node.tagName==='OPTION'&&!attribute)node.setAttribute('data-ui',id);if(attribute)ownedLabels.attr(node,attribute,id,params);else ownedLabels.text(node,id,params);return node;}
function refreshLabels(){ownedLabels.refresh({pruneDetached:true});}
function bookLabel(node,render,attribute=null,hideEmpty=false){const apply=()=>{const value=render();if(attribute)node.setAttribute(attribute,value);else if(node.textContent!==value)node.textContent=value;if(hideEmpty)node.hidden=!value;};bookLabels.set(node,apply);apply();return node;}
function refreshBookPresentation(){
  if(!book)return;const presentation=bookPresentation(book,getUiLocale());
  for(const id of ['running-book-title','toc-book-title'])if($(id).textContent!==presentation.title)$(id).textContent=presentation.title;
  pruneLabels();for(const update of bookLabels.values())update();
  const chapter=currentChapter();if(chapter)document.title=chapterDisplayTitle(book,chapter,getUiLocale())+' · Leafhour';
}
const backLink=$('reader-back');
if(backLink){
  const target=readerBackTarget(document.referrer,location.origin);
  backLink.dataset.readerUiLink=target;
  if(!target.startsWith('/library'))backLink.setAttribute('data-ui-aria-label','reader.shell.back');
}
const unbindShell=bindUi(document.body);
label(chapterText,READER_SHELL+'bookText',null,'aria-label');
let syncLocaleChoice=()=>{};
const localeControls=mountNativeUiLocaleControl({root:$('reader-ui-language'),getState:getUiLocaleState,setLocale:setUiLocale,retry:retryUiLocale,subscribeState:onUiLocaleStateChange,labels:t,onState:()=>syncLocaleChoice()});
for(const [event,disabled] of [['reader:ready',false],['reader:failed',true],['reader:session-changed',true]]){
  listen(document,event,()=>{const share=$('reader-share');if(share)share.disabled=disabled;});
}
listen(document,'reader:ready',()=>readerOffline.mount({document,getBook:()=>book,t,subscribe:onUiLocaleChange}));
let readerDock=null;
const offLocale=onUiLocaleChange(()=>{refreshLabels();refreshBookPresentation();closeReading?.refresh();readerDock?.updateLabels();for(const [link,params]of ownedLoginLinks){if(link.isConnected===false)ownedLoginLinks.delete(link);else link.href=readerLoginUrl({...params,ui:getUiLinkLocale()});}for(const link of document.querySelectorAll('[data-reader-ui-link]'))link.href=uiHref(link.dataset.readerUiLink,{keepPageLocale:true});});
for(const link of document.querySelectorAll('a[href="/library"],a[href="/library?calendar=1"],[data-reader-ui-link]')){link.dataset.readerUiLink??=link.getAttribute('href');link.href=uiHref(link.dataset.readerUiLink,{keepPageLocale:true});}
const receiptFor=node=>(id,params)=>{label(node,id,params);return t(id,params);};
const arrival=mountReaderLoading($('loading'));
const el=(tag,cls,text)=>{const node=document.createElement(tag);if(cls)node.className=cls;if(text!==undefined)node.textContent=text;return node;};
const fixed=(tag,cls,id,params)=>label(el(tag,cls),id,params);
const button=(text,action)=>{const b=el('button','',text);b.type='button';if(action)listenNode(b,'click',action);return b;};
const announce=text=>{ownedLabels.forget($('announcement'));$('announcement').textContent=text;};
const announceUi=(id,params)=>label($('announcement'),id,params);
let readingBook,readingNavigation;
let book,lookup,scrollReflowAnchor,activeTranslationTarget='zh',readerPresenceReady=false,records,recordsUnavailable=false,paragraphs=[],paragraphMap=new Map(),notesMap=new Map(),termsMap=new Map(),selectedId=null,selectedQuote='',selectedQuoteLanguage='zh',selectedExcerpt=null,selectionKind='passage',panelTab='annotations',allRecords=false,overrides={};
let recordsRetryBusy=false,recordsRetryNotice='',recordsPositionUnresolved=false,recordsPending=false,loadGeneration=0,entryInteracted=false,flow=null,flowIdle=null,flowFrame=false,deferredProgress=false;
let continuous=true;try{continuous=localStorage.getItem(readerStorageKey('marginalia-continuous-v1'))!=='false';}catch{}
$('continuous-reading').checked=continuous;document.body.dataset.continuous=String(continuous);
const state={chapterId:'ch01',...openingReadingPreferences()};
const revealedTranslations=new Set();
const continuationTarget=()=>lookup?{lookup:{origin:lookup.origin}}:null;
const pagination=mountReaderPagination({document,
  onShortcuts:openReaderSettings,
  onScrollKey:event=>{
    dismissForReading();
    if(event.isTrusted){allowScrollSave=true;closeReading?.followLocation();}
  },
  isBlocked:target=>readerInteractionBlocked(document,target)||!$('note-panel').hidden,hasBoundary:direction=>!!book&&!!book.chapters[book.chapters.findIndex(c=>c.id===state.chapterId)+direction],onTurn:source=>{closeReading?.followLocation();progressActivity.interact({isTrusted:source.trusted===true});dismissTools();persist();dispatchReaderEvent('reader:page',source);},onBoundary:(direction,source)=>{progressActivity.interact({isTrusted:source.trusted===true});const chapter=book?.chapters[book.chapters.findIndex(c=>c.id===state.chapterId)+direction];if(!chapter)return false;changeChapter(chapter.id,continuationTarget()).then(changed=>{if(changed){if(direction<0)pagination.last();dispatchReaderEvent('reader:page',source);persist();}});return true;}});
let closeReading,closeReadingLoad;
async function openCloseReading(marker,id,kind){
  marker.focus({preventScroll:true});
  const intent=fontLayoutSequence;
  try{
    if(!closeReading){
      const {mountCloseReading}=await (closeReadingLoad??=import('./reader-close-reading.mjs').catch(()=>import('./reader-close-reading.mjs?retry=1')).then(async module=>{await module.loadCloseReadingStyles(document);return module;}));
      if(readerDisposed||intent!==fontLayoutSequence||!marker.isConnected||document.activeElement!==marker||document.querySelector('dialog[open]')!==marker.closest('dialog'))return;
      closeReading??=mountCloseReading({document,getBook:()=>book,getLocale:getUiLocale,getPassage:id=>paragraphMap.get(id),translate:t,
        beforeOpen:()=>{if(!$('note-panel').hidden)closePanel();dismissTools();},
        captureAnchor:anchor,restoreAnchor,textRange,pagination,onClose:queueReadingFlow,announce:announceUi,closeContents:()=>contents.close({restoreFocus:false}),
        askEvidence:(snapshot,options)=>readerConversation?.quoteCharacterEvidence(snapshot,options),
        write:(id,quote)=>{
          choosePassage(id,null,quote,'en');
          selectedQuoteLanguage='en';
          openPanel('comment');
          $('thought-text')?.focus({preventScroll:true});
        },
        ask:(id,draft)=>{choosePassage(id);readerConversation?.quoteSelection?.({draft});}});
    }
    closeReading[kind](id,marker);
  }catch{closeReadingLoad=null;if(!readerDisposed)announceUi('ui.generic.error');}
}
for(const event of ['reader:jump','reader:chapter','reader:session-changed'])listen(document,event,()=>{scrollReflowAnchor=null;closeReading?.reset();});
const settingsUI=mountReaderSettings({document});
syncLocaleChoice=()=>settingsUI.choices['reader-ui-choice']?.sync();
let readerToolsHandle=null;
const immersion=mountReaderImmersion({document,announce,beforeLayout:anchor,afterLayout:a=>{restoreAnchor(a);if(!$('paragraph-tools').hidden)positionTools();dispatchReaderEvent('reader:layout');},onToolsLayout:()=>{if(!$('paragraph-tools').hidden)positionTools();},focusReturn:()=>readerToolsHandle?.toolFocusTarget,onToolsCloseRequest:target=>readerToolsHandle?.closeRequest?.(target)});
const readerTools=readerToolsHandle=mountReaderTools({sessionRoot:$('reading-session'),immersion,document});
const continueFromFooter=(link,report,validate)=>changeChapter(link.dataset.chapterContinue,continuationTarget(),{validate,onError:error=>report(readerOffline.chapterError(error))});
void import('./reader-location.mjs').then(module=>!readerDisposed&&module.mountReaderLocation({document,tools:readerTools,setContinuationLabel:label,onContinue:continueFromFooter,onRecap:readerConversation?.quoteExcerpt})).catch(()=>{});
// GET-178 page adapter: reader appearance actions run through the existing
// appearance API so paragraph position and progress stay preserved.
window.marginaliaPaletteAdapter={getOwner:readerOwner,appearance:{setTheme:theme=>adjustAppearance({theme}),adjustFont:d=>adjustAppearance({font:state.font+d})},fullscreen:immersion.toggleFullscreen,
  prepareOverlay:readerTools.prepareOverlay,getOverlayRevision:readerTools.getOverlayRevision,
  subscribe:fn=>{if(readerDisposed)return ()=>{};ownerSubscribers.add(fn);return ()=>ownerSubscribers.delete(fn);}};
const draftKey=readerStorageKey('marginalia-focus-drafts-v2');let savedDrafts=null,legacyDrafts={};try{savedDrafts=JSON.parse(localStorage.getItem(draftKey)||'null');legacyDrafts=JSON.parse(localStorage.getItem(readerStorageKey('marginalia-focus-drafts-v1'))||'{}');}catch{}
let noteDrafts=createNoteDrafts(savedDrafts,legacyDrafts),noteDraftError=null;
const persistDrafts=()=>{try{if(noteDraftError)return false;if(noteDrafts.persist)noteDrafts.persist();else localStorage.setItem(draftKey,JSON.stringify(noteDrafts.snapshot()));dispatchReaderEvent('reader:drafts-updated');return true;}catch{return false;}};
const api=async(url,data,options={})=>{const response=await readerFetch(url,{...options,...(data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})});const body=await response.json();if(!response.ok)throw Object.assign(Error(body.error||t(READER_UI+'unknownError')),{status:response.status});return body;};
const dailyPresence=mountReaderPresence({api,getUserId:readerOwner,enabled:()=>readerPresenceReady&&!!selectedBookId&&!readerOffline.isOffline()});
const settingsDefaults=mountReadingDefaults({document,api,getState:()=>state,getSession:()=>readerSession,onSaved:saved=>{if(readerSession)readerSession.readingPreferences=saved;},onAnnounce:text=>announce(text)});
const personalRecordsUI=createPersonalRecordRenderer({document,onReflect:selectedBookId&&readerOwner()?reflect:null,getBook:()=>book,scope:readerStorageKey('marginalia-record-edit-drafts-v1'),api,onUpdate:(record,type)=>{const key=type==='question'?'questions':'comments',index=records[key].findIndex(row=>row.id===record.id);if(index>=0&&personalRecordRevision(record)>=personalRecordRevision(records[key][index]))records[key][index]=record;dispatchReaderEvent('reader:records-updated');},onJump:async(record,type,anchor)=>{closePanel();if(await changeChapter(anchor.chapterId,record.passageId)){choosePassage(record.passageId);openPanel(type);}}});
const panelComposers=new WeakMap();
let reflections;
async function reflect(source){
  if(!readerOwner()||!selectedBookId||readerDisposed)return;
  const epoch=readerEpoch;
  try{
    const module=await import('./reading-reflections.mjs');
    const snapshot=source.thread?await module.annotationReflection(source.thread,source.message):source.parts?module.selectionReflection(source):module.noteReflection({bookId:selectedBookId,kind:'comment',...source});
    if(readerDisposed||epoch!==readerEpoch)return;
    reflections??=module.mountReflections({document,api,getAccount:readerOwner,getBooks:()=>[book],getTitle:b=>bookPresentation(b,getUiLocale()).title,onNotice:(id,error)=>{
      announceUi(id);
      const host=document.querySelector('dialog[open]')||document.body;
      const receipt=fixed('p','reread-receipt',id);
      host.querySelector('.reread-receipt')?.remove();
      host.append(receipt);
      setTimeout(()=>receipt.remove(),error?5000:2000);
    }});
    const marked=await reflections.capture(snapshot);
    if(marked&&epoch===readerEpoch&&source===selectedExcerpt)dismissTools();
  }catch{if(!readerDisposed)announceUi('reflection.failed');}
}
const captureThought=selectedBookId&&readerOwner()?reflect:null;
listen(document,'reader:session-changed',()=>reflections?.clear());
const highlights=mountReaderHighlights({document,onReflect:captureThought,getSession:()=>readerSession,getRecords:()=>records,signedIn:()=>!selectedBookId||!!readerOwner(),available:()=>!recordsUnavailable,selectionMatches:snapshot=>{try{const native=captureDOMSelection(getSelection(),paragraphMap,book);return !!native&&highlightKey(native)===highlightKey(snapshot);}catch{return false;}},api,onSelect:selectHighlight,onNote:()=>openPanel('comment'),onChange:()=>{flow?.invalidatePrepared();if(!$('note-panel').hidden)renderPanel();dispatchReaderEvent('reader:records-updated');},announce,loginUrl:(link,entry)=>loginLink(link,entry||{bookId:selectedBookId,passageId:selectedId})});
const progressKey=readerStorageKey('marginalia-focus-position-v1'),localWriterId=crypto.randomUUID();let progressSequence=0,restoringProgress=true,allowScrollSave=false;
const progressActivity=createReadingActivityCheckpoint();
let positionStorage=null;try{positionStorage=localStorage;}catch{}
const positionRecovery=createOfflinePositionRecovery({storage:positionStorage,key:progressKey,bookId:selectedBookId});
let latestPositionAttempt=null,latestPositionDurable=false,confirmedPosition=null;
const positionChanged=()=>dispatchReaderEvent('reader:position-status');
const cachePosition=(position,{track=true}={})=>{const durable=positionRecovery.write(position,{protectPending:recordsPositionUnresolved});if(track){latestPositionAttempt=position;latestPositionDurable=durable;}positionChanged();refreshPositionRecovery();return durable;};
function refreshPositionRecovery(){positionRecovery.refreshBackup({document,createButton:()=>button(''),label:node=>label(node,READER_SHELL+'backupPending'),onFailure:()=>announceUi('reader.session.backupFailed')});}
function preparePositionOpening(local,remote,remoteAvailable){
 const choice=offlinePositionChoice({book,local,remote,remoteAvailable});
 if(!choice)return {local,remoteAvailable};
 positionRecovery.retain(choice);recordsPositionUnresolved=true;progressAutosave.cancel();$('progress-notice').hidden=false;announceUi(READER_UI+(choice.unmapped?'savedSourceFailed':'progressConflict'));refreshPositionRecovery();
 return {local,remoteAvailable:choice.position?false:remoteAvailable};
}
function prepareOfflineFallback(opening,local,remote){
 if(!opening.offlineFallback)return;
 if(local)positionRecovery.retain({bookId:book.bookId,local,remote});
 recordsPositionUnresolved=true;deferredProgress=false;progressAutosave.cancel();$('progress-notice').hidden=true;
 for(const id of ['progress-use-remote','progress-keep-here'])$(id).disabled=true;
 announceUi('offline.chapterMissing');refreshPositionRecovery();
}
listen(document,'reader:ready',refreshPositionRecovery);
listen(document,'reader:records-updated',()=>locatorRuntime.syncListen(records));
function acknowledgeReaderProgress(saved,submitted){
 confirmedPosition={...submitted,...saved};
 const isLatest=latestPositionAttempt?.localWriterId===submitted.localWriterId&&latestPositionAttempt?.localSequence===submitted.localSequence;
 try{
  const cached=JSON.parse(localStorage.getItem(progressKey)||'null'),next=acknowledgePosition(cached,saved,submitted);
  if(next){const durable=cachePosition({...next,chapterLabel:resumeSummary(book,next)?.label},{track:false});if(isLatest)latestPositionDurable=durable;}
 }catch{}
 positionChanged();
}
function acceptRestoredPosition(saved,submitted){
 if(latestPositionAttempt?.localWriterId===submitted.localWriterId&&latestPositionAttempt?.localSequence===submitted.localSequence)progressAutosave.cancel();
 recordsPositionUnresolved=false;
 $('progress-notice').hidden=true;
 acknowledgeReaderProgress(saved,submitted);
}
const progressSync=createProgressSync({
  send:({localSequence,localWriterId,...position})=>api('/api/progress',position,{keepalive:true,promptConsent:false}),
  beforeSend:position=>{if(position.localWriterId===localWriterId&&position.localSequence===progressSequence)cachePosition({...position,pending:true});},
  onSaved:acknowledgeReaderProgress,
  onConflict:()=>{$('progress-notice').hidden=false;announceUi(READER_UI+'progressConflict');positionChanged();},
  onFailure:error=>{announceUi(latestPositionDurable?READER_UI+'progressLocal':READER_UI+'progressMemory');positionChanged();}
});
const progressAutosave=createProgressAutosave({send:position=>saveCurrentProgress(position).catch(()=>{})});
const locatorRuntime=createReaderLocatorRuntime($,label,READER_UI,announceUi,()=>book,()=>state,()=>paragraphMap,()=>activeTranslationTarget,()=>{for(const key in overrides)delete overrides[key];},value=>{recordsPositionUnresolved=value;},progressAutosave,progressSync,progressActivity,positionRecovery,refreshPositionRecovery,cachePosition,persist,renderChapter,restoreAnchor,target=>setTranslationTarget(target),openingReadingPreferences,chineseOriginalOnly,resumeSummary,(base,mode)=>pagination.active?pagination.captureLayer(base,mode):captureReadingLayerAnchor(chapterText,base,readingThreshold(),mode,true,scrollReflowAnchor),api,readerOwner,()=>recordsUnavailable,()=>lookup=null,()=>selectedId=null);
const currentChapter=()=>book.chapters.find(c=>c.id===state.chapterId);
const activeSections=()=>book.sections.filter(s=>s.chapterId===state.chapterId);
const chapterDescriptor=chapter=>({id:book.source?.structure==='automatic_groups'?READER_UI+'fragment':'navigation.chapter',params:{number:chapter.number}});
const chapterLabel=chapter=>chapter.kind&&chapter.kind!=='body'?chapterDisplayTitle(book,chapter,getUiLocale()):t(chapterDescriptor(chapter).id,chapterDescriptor(chapter).params);
const chapterChrome=(node,chapter)=>{if(!['article','transcript'].includes(book.source?.kind)&&chapter.kind&&chapter.kind!=='body'){ownedLabels.forget(node);return bookLabel(node,()=>chapterDisplayTitle(book,chapter,getUiLocale()));}bookLabels.delete(node);const d=chapterDescriptor(chapter);return label(node,d.id,d.params);};
const contents=mountContentsDialog({document,getBook:()=>book,getChapterId:()=>state.chapterId,displayTitle:readingChapterTitle,onNavigate:changeChapter,onBeforeOpen:()=>{dismissTools();$('toc-characters').hidden=!hasEncounteredRabbit(book,(lookup?.origin||closeReading?.progressAnchor||anchor())?.passageId);}});
const chapterEntry=mountChapterEntry({document,getBook:()=>book,getChapter:()=>book&&currentChapter(),displayTitle:readingChapterTitle,onOpen:openContents});
// GET-173: the bookplate's one shared popover handle is injected into the
// real user-open lazy enhancement; the optional AI introduction and gifting
// code loads only when the reader actually opens book-info.
const bookInfo=mountBookIntroduction({document,getBook:()=>book,getChapter:()=>book&&currentChapter(),onOpen:dismissTools});
let accountSurface,accountLoad,accountRetry;
listen($('open-reader-account'),'click',async()=>{
  const trigger=$('open-reader-account');
  if(accountLoad)return;
  if(accountSurface){bookInfo.close({focus:false});accountSurface.open();return;}
  bookInfo.close({focus:false});const active=document.activeElement;
  trigger.setAttribute('aria-busy','true');
  try{
    accountLoad=accountRetry?import('./reader-account.mjs?retry=1'):import('./reader-account.mjs');const {mountReaderAccount}=await accountLoad;
    if(readerDisposed||document.activeElement!==active||trigger.closest('[inert]')||document.querySelector('dialog[open],[popover][data-popover-open]'))return;
    accountSurface=mountReaderAccount({document,trigger,session:readerSession,request:readerFetch,loginHref:()=>readerLoginUrl({bookId:selectedBookId,passageId:anchor()?.passageId,ui:getUiLinkLocale()})});
    accountSurface.open();
  }catch{accountRetry=true;if(!readerDisposed)announceUi('ui.generic.error');}
  finally{accountLoad=null;trigger.removeAttribute('aria-busy');}
});
const bookActions=mountReaderBookActionsBootstrap({document,info:bookInfo,getBook:()=>book,getReader:()=>window.marginaliaReader,api,session:readerSession,bookId:selectedBookId,getOwner:()=>readerOwner()||'guest'});
const readingThreshold=()=>{
  const focused=document.body.classList.contains('is-focused');
  const base=focused?24:80;
  return Math.max(base,(focused?$('reader-rail'):$('reading-header'))?.getBoundingClientRect().bottom+8||0);
};
function anchor(){
  if(pagination.active)return pagination.anchor();
  const threshold=readingThreshold();
  const node=[...chapterText.querySelectorAll('.passage')].find(n=>n.getBoundingClientRect().bottom>threshold);
  return node?{passageId:node.dataset.id,...captureParagraphAnchor(node.getBoundingClientRect(),threshold)}:null;
}
function restoreAnchor(a){
  if(a?.locatorVersion===2&&(!a.contentVersion||a.contentVersion===book?.contentVersion)){
    a=attachReadingLocator(chapterText,a,paragraphMap.get(a.passageId));
  }else if(a?.contentVersion&&a.contentVersion===book?.contentVersion){
    a=attachOriginalReadingPoint(chapterText,a,paragraphMap.get(a.passageId)?.original,state.mode);
  }
  if(pagination.active){pagination.restore(a);return;}
  if(!a)return;const {node,position}=scrollAnchorTarget(chapterText,a),threshold=readingThreshold();if(!node)return;
  // Make room below an end-of-chapter anchor before the browser clamps scrolling.
  while(continuous&&flow?.nextId&&scrollY+paragraphScrollDelta(node.getBoundingClientRect(),position,threshold)>document.documentElement.scrollHeight-innerHeight+.5){if(!insertFollowingChapter())break;}
  window.scrollBy(0,paragraphScrollDelta(node.getBoundingClientRect(),position,threshold));
  if(a.readingLayer?.textPoint)scrollReflowAnchor={...a,y:scrollY};
  else if(scrollReflowAnchor?.passageId===a.passageId)scrollReflowAnchor.y=scrollY;
}
function captureProgress(){
  if(!book||restoringProgress)return null;const a=lookup?.origin||closeReading?.progressAnchor||anchor();if(!a)return null;
  return {...state,...a,chapterId:paragraphMap.get(a.passageId)?.chapterId||state.chapterId,contentVersion:book.contentVersion,baseRevision:progressSync.revision,...(progressActivity.observedAt?{observedAt:progressActivity.observedAt}:{}),localWriterId,localSequence:++progressSequence,chapterLabel:resumeSummary(book,{...state,...a})?.label};
}
function saveCurrentProgress(position){
  // Measure the text only for the checkpoint being sent, outside the scroll frame.
  if(position.localSequence===progressSequence&&!lookup&&!closeReading?.progressAnchor&&(records?.locatorPositions===true||records?.sourcePositionOffsets===true)){
    const visible=reflowAnchor(true,true);
    if(visible?.passageId===position.passageId){
      if(records?.locatorPositions===true){
        const exact=locatorRuntime.exact(position,visible);
        if(exact){position=exact;cachePosition({...position,pending:true});}
      }else if(records?.sourcePositionOffsets===true&&visible.offset===position.offset&&visible.withinParagraph===position.withinParagraph){
        const sourceCharacterOffset=originalSourceCharacterOffset(chapterText,visible,paragraphMap.get(position.passageId)?.original);
        if(sourceCharacterOffset!==undefined){
          position={...position,sourceCharacterOffset};
          cachePosition({...position,pending:true});
        }
      }
    }
  }
  return progressSync.save(position);
}
function persist(){
  if(book?.reading?.offlineFallback)return;
  const position=captureProgress();if(!position)return;
  const pending=!!position.observedAt&&(!!readerOwner()||!selectedBookId);
  cachePosition({...position,pending});
  if(!pending){progressAutosave.cancel();return;}
  if(recordsUnavailable||recordsPositionUnresolved){progressAutosave.cancel();deferredProgress=true;return;}
  deferredProgress=false;progressAutosave.schedule(position);
}
const typographyFields=[['lineHeight',''],['paragraphGap','px'],['letterSpacing','em'],['wordSpacing','em'],['fontWeight','']];
// Resolve per-book choices through the same self-hosted families as the page.
// Keep the explicit sans choice; serif/Kai retain their CJK fallback glyphs.
const fonts={song:'var(--font-serif)',kai:'var(--font-hand)',sans:'var(--interface)'};
const prettyValue=(key,value)=>['letterSpacing','wordSpacing'].includes(key)?value.toFixed(2):key==='lineHeight'?Number(value.toFixed(2)).toString():String(value);
function applyAppearance(){
  const night=['night','dusk'].includes(state.theme)||(state.theme==='system'&&matchMedia('(prefers-color-scheme:dark)').matches);
  document.documentElement.dataset.theme=state.theme==='dusk'?'night':state.theme==='system'?(night?'night':'paper'):state.theme;document.documentElement.dataset.paper=state.theme;
  const page=$('book-page'),fontSize=state.font+'px',fontFamily=fonts[state.fontFamily];
  page.dataset.fontFamily=state.fontFamily;page.style.setProperty('--size',fontSize);page.style.setProperty('--book',fontFamily);page.style.setProperty('--english',state.fontFamily==='sans'?fontFamily:'var(--font-latin)');
  for(const [key,property,unit] of [['lineHeight','--reading-line',''],['paragraphGap','--paragraph-gap','px'],['letterSpacing','--reading-tracking','em'],['wordSpacing','--word-spacing','em'],['fontWeight','--reading-weight','']])page.style.setProperty(property,state[key]+unit);
  page.style.setProperty('--reading-indent',state.indent?'2em':'0');document.body.dataset.mode=state.mode;
  $('reading-purpose').value=state.readingPurpose;$('preferred-language').value=state.preferredLanguage;
  const variantSelect=$('translation-variant');
  $('view-mode').value=state.mode;variantSelect.value=state.variant;variantSelect.disabled=state.mode==='en';$('font-size').value=state.font;$('font-size-label').value=String(state.font);
  for(const b of document.querySelectorAll('[data-theme-choice]')){const active=b.dataset.themeChoice===state.theme;b.setAttribute('aria-pressed',String(active));if(active)label($('theme-label'),b.getAttribute('data-ui-aria-label'));}
  for(const b of document.querySelectorAll('[data-font-family]'))b.setAttribute('aria-pressed',String(b.dataset.fontFamily===state.fontFamily));
  for(const [key] of typographyFields){$('setting-'+key).value=prettyValue(key,state[key]);$('range-'+key).value=state[key];}
  const preview=$('typography-preview').style;
  preview.fontFamily=fontFamily;preview.fontSize=fontSize;preview.fontWeight=state.fontWeight;preview.lineHeight=state.lineHeight;
  $('first-line-indent').checked=state.indent;
  applyParallelAppearance(document,state);
  pagination.update(state);settingsUI.update(state);settingsUI.sync();
}
let fontLayoutSequence=0;
for(const event of ['pointerdown','wheel','touchstart','keydown','reader:jump','reader:chapter','reader:page','reader:session-changed'])listen(document,event,()=>{fontLayoutSequence++;},{capture:true,passive:true});
function adjustAppearance(patch){
  const a=reflowAnchor(true,true);Object.assign(state,normalizeAppearance({...state,...patch}));dispatchReaderEvent('reader:jump',{reason:'appearance'});applyAppearance();restoreAnchor(a);if(!$('paragraph-tools').hidden)positionTools();persist();dispatchReaderEvent('reader:layout');
  if(patch.fontFamily==='kai'&&document.fonts?.load){
    const sequence=++fontLayoutSequence,generation=loadGeneration,chapter=state.chapterId;
    document.fonts.load('22px "Leafhour WenKai"','永').then(()=>document.fonts.ready).then(()=>requestAnimationFrame(()=>{
      if(readerDisposed||generation!==loadGeneration||chapter!==state.chapterId||state.fontFamily!=='kai')return;
      if(sequence===fontLayoutSequence)restoreAnchor(a);
      pagination.sync();dispatchReaderEvent('reader:layout');
    })).catch(()=>{});
  }
}
for(const [key,unit] of typographyFields){
  const row=el('div','setting-row typography-row'),name=fixed('label','',READER_UI+'type.'+key),controls=el('div','settings-range'),range=el('input'),value=el('output');name.id='label-'+key;name.htmlFor='range-'+key;
  const [min,max,increment]=appearanceBounds[key];range.type='range';range.id='range-'+key;range.min=min;range.max=max;range.step=increment;range.value=state[key];range.setAttribute('aria-labelledby',name.id);
  value.id='setting-'+key;value.setAttribute('for',range.id);value.title=unit;const heading=el('div','settings-slider-heading');heading.append(name,value);
  range.addEventListener('input',()=>adjustAppearance({[key]:Number(range.value)}));controls.append(range);row.append(heading,controls);$(['lineHeight','paragraphGap'].includes(key)?'typography-controls':'typography-advanced-controls').append(row);
}
function passageView(p){return {mode:overrides[p.id]?.mode||(state.mode==='en'?'en':'zh'),variant:overrides[p.id]?.variant||state.variant};}
function prose(layer,variant,target=activeTranslationTarget){const n=el('p',layer.fallback?'untranslated-original':'',layer.text);if(layer.kind==='original')applySourceLineation(n,layer.lineBreaks,document,layer.emphasis);if(layer.kind==='translation'&&layer.preformatted)n.classList.add('translation-lineated');n.lang=layer.lang;n.dataset.readingLayer=layer.kind;if(layer.kind==='translation'){n.dataset.translationTarget=target;if(target!=='zh')n.dataset.alternateTranslation='true';}n.dataset.variant=variant;return applySourceFormat(n,layer);}
function fillPassage(node,p,{measure=false}={}){
  if(!measure&&node.contains($('note-panel')))document.body.append($('note-panel'));
  node.replaceChildren();
  const layer=!measure&&lookup?.passageId===p.id?lookup.layer:null,v=passageView(p);
  if(layer&&layer!=='original')v.variant=layer;
  const target=layer?'zh':activeTranslationTarget;
  const view=passagePresentation(p,{...v,mode:layer?layer==='original'?'en':'zh':state.mode==='parallel'?'parallel':v.mode,sourceLanguage:book.sourceLanguage,sourceEmphasis:sourceEmphasisEligible(book),targetLanguage:target});
  if(state.mode==='parallel'&&!layer){
    node.append(createParallelPair({document,layers:view.layers,variant:v.variant,prose:(layer,variant)=>prose(layer,variant,target),passageId:p.id,revealed:revealedTranslations,onReveal:change=>{const a=anchor();change();restoreAnchor(a);dispatchReaderEvent('reader:layout');}}));
  }else node.append(prose(view.layers[0],v.variant,target));
  if(book.source?.kind==='article'&&p.source?.articleLinks){
    const links=articleLinksNode(document,p.source.articleLinks,p.original,t);
    if(links)node.append(links);
  }
  const resources=sourceResourcesNode(document,p.source?.resources,globalThis.location?.href);if(resources)node.append(resources);
  if(book.source?.kind==='transcript'){
    const time=sourceTimeLink(document,book.source.url,p.source?.startSeconds,{
      captions:p.source?.headingTitle&&book.source.captions,t,getUiLocale,bind:measure?null:bookLabel
    });
    if(time)node.prepend(time);
  }
  if(p.source?.labelBefore)node.prepend(el('span','source-passage-label',p.source.labelBefore));
  if(measure)return;
  for(const text of node.querySelectorAll('p[data-reading-layer]'))highlights.paint(text,p.id);
  const cues=passageReadingCues(book,p);
  if(cues){
    const actions=el('div','close-reading-actions');
    for(const [className,key,kind] of cues){
      const marker=fixed('button',className,key);
      marker.type='button';marker.setAttribute('aria-haspopup','dialog');
      listenNode(marker,'click',event=>{event.stopPropagation();void openCloseReading(marker,p.id,kind);});
      actions.append(marker);
    }
    node.append(actions);
  }
}
function readingChapterTitle(book,chapter,locale=getUiLocale()){
  return (state.mode==='en'?null:chapter?.titleTranslations?.[activeTranslationTarget])||chapterDisplayTitle(book,chapter,locale);
}
function buildChapter(chapter,{measure=false}={}){
  const wrapper=el('section','flow-chapter');wrapper.dataset.chapterId=chapter.id;
  if(!measure)bookLabel(wrapper,()=>t(READER_UI+'chapterName',{chapter:chapter.kind&&chapter.kind!=='body'?'':chapter.number,title:readingChapterTitle(book,chapter)}),'aria-label');
  const heading=el('header','flow-heading'),name=el(chapter.id===state.chapterId?'h1':'h2','');
  if(measure){name.textContent=readingChapterTitle(book,chapter);heading.append(el('p','chapter-number',String(chapter.number)),name);}
  else heading.append(chapterChrome(el('p','chapter-number'),chapter),bookLabel(name,()=>readingChapterTitle(book,chapter)));
  wrapper.append(heading);
  for(const s of book.sections.filter(s=>s.chapterId===chapter.id)){
    const section=el('section','reading-section');if(!measure)section.id='section-'+s.number;if(book.source?.structure!=='source_chapters')section.append(el('p','section-number','§'+s.number));
    for(const raw of s.paragraphs){
      const p=paragraphMap.get(raw.id),divider=isReadingDivider(p.original),node=el('div',p.kind==='source_heading'?'passage source-chapter-heading':divider?'passage reading-divider':'passage');
      if(!measure){node.id=p.id;node.tabIndex=0;node.setAttribute('aria-describedby','reading-instructions');}
      node.dataset.id=p.id;fillPassage(node,p,{measure});section.append(node);
      if(!measure&&p.id===book.chineseSample?.endPassageId){const end=el('aside','sample-boundary');end.append(fixed('strong','',READER_UI+'sampleEnd'),fixed('p','',READER_UI+'sampleHelp',{count:book.chineseSample.paragraphs}));section.append(end);}
    }wrapper.append(section);
  }
  const ending=el('footer','flow-chapter-end'),status=el('div');
  status.append(measure?el('span','',t(READER_UI+'chapterEndNumber',{number:chapter.number})):fixed('span','',READER_UI+'chapterEndNumber',{number:chapter.number}));ending.append(status);
  if(!measure&&(!chapter.kind||chapter.kind==='body')){const mark=button(t(READER_UI+'markChapter'),()=>document.dispatchEvent(new CustomEvent('reader:mark-chapter',{detail:{chapterId:chapter.id}})));mark.dataset.markChapter=chapter.id;mark.hidden=true;status.append(mark);}
  wrapper.append(ending);return wrapper;
}
function updateChapterNavigation(navigation){
  const chapter=currentChapter(),index=book.chapters.findIndex(c=>c.id===chapter.id),bodyCount=book.chapters.filter(c=>c.kind==='body').length;
  document.title=chapterDisplayTitle(book,chapter,getUiLocale())+' · Leafhour';
  bookLabel($('chapter-fraction'),()=>chapter.kind==='body'?chapter.number+' / '+bodyCount:chapter.kind?chapterDisplayTitle(book,chapter,getUiLocale()):(index+1)+' / '+book.chapters.length);
  $('previous-chapter').disabled=index===0;$('next-chapter').disabled=index===book.chapters.length-1;
  renderToc();dispatchReaderEvent('reader:chapter',{chapterId:state.chapterId,...navigation});
}
function queueReadingFlow(){if(flowFrame)return;flowFrame=true;requestAnimationFrame(()=>{flowFrame=false;syncFlowChapter();extendReadingFlow();});}
function prepareFollowingChapter(){
  if(!readerOffline.canPrefetch())return;
  if(pagination.active||!continuous){readerOffline.prefetchNext(book,state.chapterId,readingBook?.ensure);return;}
  if(!flow?.nextId)return;
  if(flowIdle!==null){if(window.cancelIdleCallback)cancelIdleCallback(flowIdle);else clearTimeout(flowIdle);}
  const prepare=()=>{flowIdle=null;const id=flow?.nextId,owner=flow;if(!continuous||!id)return;readerOffline.prefetch(id,readingBook.ensure).then(()=>{if(flow===owner&&continuous){flow.prepareNext();queueReadingFlow();}}).catch(()=>{});};
  flowIdle=window.requestIdleCallback?requestIdleCallback(prepare,{timeout:800}):setTimeout(prepare,80);
}
function extendReadingFlow(){
  if(pagination.active||!continuous||restoringProgress||!flow?.nextId||document.hidden||document.querySelector('dialog[open]')||!$('note-panel').hidden||$('chapter-footer').contains(document.activeElement))return;
  const last=chapterText.lastElementChild;if(!last||last.getBoundingClientRect().bottom>innerHeight*2.5)return;
  insertFollowingChapter();
}
function insertFollowingChapter(){
  if(flow?.nextId&&!readingBook.isLoaded(flow.nextId)){prepareFollowingChapter();return false;}
  const next=flow?.appendNext();if(!next)return false;chapterText.append(next.node);prepareFollowingChapter();dispatchReaderEvent('reader:layout');dispatchReaderEvent('reader:flow-extended');queueReadingFlow();return true;
}
function syncFlowChapter(){
  if(pagination.active||!continuous||restoringProgress||!book||document.querySelector('dialog[open]')||!$('note-panel').hidden||document.querySelector('.experience-surface'))return;
  const id=paragraphMap.get(anchor()?.passageId)?.chapterId;if(id&&id!==state.chapterId){state.chapterId=id;updateChapterNavigation();}
}
function renderChapter(navigation){
  closeReading?.reset();
  pruneLabels();
  if(chapterText.contains($('note-panel')))document.body.append($('note-panel'));
  flow=createChapterFlow({chapters:book.chapters,render:buildChapter});const first=flow.start(state.chapterId);first.dataset.first='true';chapterText.replaceChildren(first);const chapter=currentChapter();
  chapterChrome($('chapter-number'),chapter);bookLabel($('chapter-title'),()=>readingChapterTitle(book,chapter));bookLabel($('chapter-original-title'),()=>chapter.title.en!==readingChapterTitle(book,chapter)?chapter.title.en||'':'',null,true);
  $('chapter-heading').hidden=false;$('chapter-footer').hidden=false;applyAppearance();updateChapterNavigation(navigation);prepareFollowingChapter();
}
function renderToc(){contents.render();$('open-toc').disabled=false;$('settings-chapters').disabled=false;}
function changeChapter(id,target=null,options){if(!book?.chapters.some(c=>c.id===id))return Promise.resolve(false);return readingNavigation.navigate(id,target,options);}
function commitChapter(id,target=null){
  if(!book.chapters.some(c=>c.id===id))return;
  const visit=typeof target==='object'?target:null,previous=lookup;
  persist();closePanel();dismissTools();state.chapterId=id;selectedId=null;
  lookup=visit?.lookup?{...visit.lookup,passageId:visit.passageId,overrides:previous?.overrides||{...overrides}}:null;
  const originOverrides=visit?.anchor&&visit.anchor===previous?.origin?previous.overrides:null;
  const existing=!originOverrides&&continuous&&flow?.renderedIds.includes(id);
  if(existing){
    for(const source of [previous,lookup])if(source?.layer&&$(source.passageId))fillPassage($(source.passageId),paragraphMap.get(source.passageId));
    if(previous||lookup)flow.invalidatePrepared();
    updateChapterNavigation(visit?.event);
  }else{overrides=originOverrides||{};renderChapter(visit?.event);}
  $('toc-dialog').close();
  target=(visit?visit.passageId:target)||currentChapter().startPassageId||book.sections.find(s=>s.chapterId===id)?.paragraphs[0]?.id;
  if(target)restoreAnchor(visit?.anchor||{passageId:target,offset:document.body.classList.contains('is-focused')?45:100});else window.scrollTo(0,0);
  if(visit?.part)revealPart(visit.part);
  progressActivity.interact(visit?.readingEvent);
  persist();prepareFollowingChapter();announceUi(READER_UI+(currentChapter().kind&&currentChapter().kind!=='body'?'enteredNamed':book.source?.structure==='automatic_groups'?'enteredFragment':'entered'),{number:currentChapter().number,title:currentChapter().title.zh});
}
function dismissTools({preserveSelection=false}={}){
  clearTimeout(excerptTimer);excerptTimer=undefined;
  listeningCaret=null;
  highlights.updateTools(null);
  narrationSelection.clear();
  $('paragraph-tools').hidden=true;$('paragraph-tools').dataset.excerpt='false';$('paragraph-tools').dataset.touch='false';$('touch-selection-actions').hidden=true;$('show-share').hidden=true;$('paragraph-more').hidden=true;$('more-actions').setAttribute('aria-expanded','false');
  if(!preserveSelection){clearPanelTextHighlight();selectedExcerpt=null;selectionKind='passage';for(const node of chapterText.querySelectorAll('.is-selected,.is-panel-anchor'))node.classList.remove('is-selected','is-panel-anchor');dispatchReaderEvent('reader:selection-end');}
}
function positionTools(){
  const tools=$('paragraph-tools'),id=tools.dataset.excerpt==='true'?(narrationSelection.current||selectedExcerpt)?.parts.at(-1)?.passageId||selectedId:selectedId;
  const node=document.getElementById(id);if(!node)return;
  const nodeRect=(pagination.active&&pagination.visibleRect(node))||node.getBoundingClientRect();tools.hidden=false;tools.inert=false;tools.style.visibility='hidden';tools.style.opacity='0';tools.style.maxWidth=Math.min(nodeRect.width,innerWidth-24)+'px';
  const rangeRect=tools.dataset.excerpt==='true'?selectionRangeRect(window,chapterText,narrationSelection.current||(selectionKind==='excerpt'?selectedExcerpt:null),proseForPart):null,anchorRect=rangeRect||nodeRect;
  const header=Math.max($('reader-rail')?.getBoundingClientRect().bottom||0,$('reading-header').getBoundingClientRect().bottom);
  const placement=placeFloatingToolbar({anchor:anchorRect,fallbackAnchor:rangeRect?nodeRect:anchorRect,toolbar:{width:tools.offsetWidth,height:tools.offsetHeight},viewport:{width:innerWidth,height:innerHeight},headerBottom:header,gap:rangeRect?10:24,preferBelow:tools.dataset.touch==='true'});
  tools.style.left=placement.left+'px';tools.style.top=placement.top+'px';tools.dataset.placement=placement.placement;tools.inert=!placement.visible;tools.setAttribute('aria-hidden',String(!placement.visible));tools.style.visibility=placement.visible?'visible':'hidden';tools.style.opacity=placement.visible?'1':'0';
  const menu=$('paragraph-more');if(!menu.hidden){menu.style.maxHeight='';const at=placeFloatingMenu({toolbar:tools.getBoundingClientRect(),menu:{width:menu.offsetWidth,height:menu.scrollHeight+2},viewport:{width:innerWidth,height:innerHeight},headerBottom:header});Object.assign(menu.style,{position:'absolute',left:(at.left-tools.getBoundingClientRect().left)+'px',top:(at.top-tools.getBoundingClientRect().top)+'px',right:'auto',bottom:'auto',maxHeight:at.maxHeight+'px'});}
}
function choosePassage(id,y=null,quote='',quoteLanguage=null){
  if(!paragraphMap.has(id))return;const p=paragraphMap.get(id),v=passageView(p);quoteLanguage=activeTranslationTarget!=='zh'?'en':visibleQuoteLanguage(p,{...v,mode:state.mode==='parallel'?'parallel':v.mode,translationHidden:state.mode==='parallel'&&state.parallelStyle==='reveal'&&!revealedTranslations.has(id+':'+v.variant)},quoteLanguage);const node=chapterText.querySelector('[data-id="'+id+'"]'),pin=pagination.active?anchor():{passageId:id,offset:node.getBoundingClientRect().top};dismissTools();selectedId=id;selectedQuote=quote;selectedQuoteLanguage=quoteLanguage;selectionKind='passage';node.classList.add('is-selected');
  try{selectedExcerpt=paragraphSnapshot(book,p,p.chapterId,quoteLanguage,v.variant);}catch{selectedExcerpt=null;}$('show-share').hidden=true;$('reflect-selection').hidden=!captureThought||!selectedExcerpt;$('paragraph-tools').dataset.excerpt='false';$('show-original').hidden=state.mode==='parallel'||chineseOriginalOnly(book);label($('show-original'),v.mode==='en'?READER_UI+'translation':'lo');$('show-annotations').hidden=!p.annotationIds.length&&!p.termIds.length&&!hasCloseReading(book,p);
  document.dispatchEvent(new CustomEvent('reader:selection',{detail:{passageId:id}}));positionTools();if(!$('note-panel').hidden&&!allRecords)renderPanel();restoreAnchor(pin);positionTools();
}
const narrationSelection=createNarrationSelectionToolbar({document,
  beforeShow(){dismissTools();if(!$('note-panel').hidden)closePanel();},
  didShow(passageId){
    selectedId=passageId;
    positionTools();
    dispatchReaderEvent('reader:selection',{passageId});
  }
});
function getAudioSelection(){
  if(narrationSelection.current||$('paragraph-tools').hidden&&$('note-panel').hidden)return null;
  if(selectedExcerpt)return structuredClone(selectedExcerpt);
  const p=paragraphMap.get(selectedId);if(!p)return null;
  return paragraphSnapshot(book,p,p.chapterId,selectedQuoteLanguage,passageView(p).variant);
}
function proseForPart(part){const passage=document.getElementById(part.passageId);return passage&&[...passage.querySelectorAll('p[data-reading-layer]')].find(node=>(node.dataset.readingLayer==='original'?'en':'zh')===part.language&&(part.language==='en'||node.dataset.variant===part.variant&&(node.dataset.translationTarget||'zh')===(part.targetLanguage||'zh')));}
function revealPart(part){
  const prose=proseForPart(part),rect=prose&&prose.textContent.slice(part.start,part.end)===part.text&&textRange(document,prose,part.start,part.end)?.getClientRects()[0];
  if(!rect)return false;if(pagination.active)pagination.revealRect(rect,part.passageId);else window.scrollBy(0,rect.top-160);return true;
}
async function selectHighlight(row,{passageId}={}){
  const current=readingNavigation.begin();
  try{for(const id of new Set(row.parts.map(part=>paragraphMap.get(part.passageId)?.chapterId).filter(Boolean)))await readingBook.ensure(id);}catch(error){if(current())highlights.notify(error.message,{error:true});return false;}
  if(!current())return false;closePanel();const first=row.parts[0],target=row.parts.find(part=>part.passageId===passageId)||first,p=paragraphMap.get(first.passageId);if(!p)return false;
  state.mode=first.language==='en'?'en':'zh';state.variant=first.variant;overrides={};
  if(first.language==='zh'&&activeTranslationTarget!==(first.targetLanguage||'zh'))setTranslationTarget(first.targetLanguage||'zh');
  if(!document.getElementById(p.id)||state.chapterId!==p.chapterId){if(!await changeChapter(p.chapterId,p.id,{current})||!current())return false;}overrides=Object.fromEntries(row.parts.map(part=>[part.passageId,{mode:part.language==='en'?'en':'zh',variant:part.variant}]));updateText();
  restoreAnchor({passageId:p.id,offset:document.body.classList.contains('is-focused')?45:100});choosePassage(p.id,null,row.parts.map(part=>part.text).join('\n\n'),first.language);
  selectedExcerpt=structuredClone(row);selectionKind='excerpt';$('paragraph-tools').dataset.excerpt='true';$('show-share').hidden=false;highlights.updateTools(selectedExcerpt);positionTools();
  if(revealPart(target)){persist();positionTools();}
  if(row.parts.some(part=>{const text=highlightPartText(paragraphMap.get(part.passageId),part);return text?.slice(part.start,part.end)!==part.text;}))highlights.notify('',{id:READER_UI+'highlightChanged'});
  return true;
}
function mountPanel(){
  const panel=$('note-panel'),node=chapterText.querySelector('[data-id="'+selectedId+'"]');
  const inline=!pagination.active&&(innerWidth<1320||state.mode==='parallel');panel.classList.toggle('is-inline',inline);
  if(inline&&node){if(node.nextElementSibling!==panel)node.after(panel);}else if(panel.parentNode!==document.body)document.body.append(panel);
}
function closePanel(){queueReadingFlow();
  const a=anchor();$('note-panel').hidden=true;document.body.classList.remove('has-panel');clearPanelTextHighlight();for(const node of chapterText.querySelectorAll('.is-selected,.is-panel-anchor'))node.classList.remove('is-selected','is-panel-anchor');if($('note-panel').parentNode!==document.body)document.body.append($('note-panel'));restoreAnchor(a);dispatchReaderEvent('reader:selection-end');
}
function recordNode(record,type,withAnchor=false){
  return personalRecordsUI.recordNode(record,type,withAnchor);
}
function clearPanelTextHighlight(){
  if(typeof CSS!=='undefined'&&CSS.highlights)CSS.highlights.delete('panel-reference');
  for(const mark of chapterText.querySelectorAll('.panel-reference-mark')){const parent=mark.parentNode;mark.replaceWith(...mark.childNodes);parent?.normalize();}
}
function syncPanelTextHighlight(){
  clearPanelTextHighlight();if(selectionKind!=='excerpt'||!selectedExcerpt?.parts?.length)return;
  const entries=[];for(const part of selectedExcerpt.parts){const prose=proseForPart(part);if(!prose||part.start<0||part.end>prose.textContent.length||prose.textContent.slice(part.start,part.end)!==part.text)continue;entries.push({prose,part});}
  if(typeof CSS!=='undefined'&&CSS.highlights&&typeof Highlight!=='undefined'){const ranges=[];for(const {prose,part}of entries){const range=textRange(document,prose,part.start,part.end);if(range)ranges.push(range);}if(ranges.length)CSS.highlights.set('panel-reference',new Highlight(...ranges));return;}
  for(const {prose,part}of entries){const range=textRange(document,prose,part.start,part.end);if(!range)continue;const mark=el('mark','panel-reference-mark');mark.append(range.extractContents());range.insertNode(mark);}
}
function renderPanelSource(p){
  const excerpt=selectionKind==='excerpt'&&selectedExcerpt?.parts?.length?selectedExcerpt:null,v=passageView(p),language=excerpt?.parts[0]?.language||visibleQuoteLanguage(p,v,selectedQuoteLanguage),variant=excerpt?.parts[0]?.variant||v.variant;
  label($('panel-source-label'),READER_UI+'sourceLabel.'+(excerpt?'excerpt':'passage')+'.'+(language==='en'?(book.sourceLanguage==='zh'?'zh':'en'):variant));
  // GET-186/190 quote panel: one shared helper formats each raw slice from its
  // full immutable source when the snapshot identity and slice still validate,
  // and keeps historical excerpts literal. Raw part.text, joins and snapshot
  // metadata stay exact; the accessible name describes what is presented.
  const currentText=language==='en'?p.original:p.translations[variant]?.text||t(READER_UI+'missing.'+variant);
  const parts=excerpt?excerpt.parts:[{passageId:p.id,language,variant,start:0,end:currentText.length,text:currentText}];
  const {nodes,displayText}=quotePanelSourceNodes(document,{book,snapshot:excerpt,parts,originalFor:part=>paragraphMap.get(part.passageId)?.original});
  const target=$('panel-source-text');target.replaceChildren(...nodes);
  const targetLanguage=excerpt?.parts[0]?.targetLanguage||'zh-Hans';
  target.lang=language==='en'?(book.sourceLanguage||'und'):targetLanguage.startsWith('name:')?'und':targetLanguage;label($('panel-source'),READER_UI+'returnQuote',{quote:displayText.slice(0,120)},'aria-label');
}
function returnToPanelSource(){
  const id=selectionKind==='excerpt'?selectedExcerpt?.parts?.[0]?.passageId:selectedId,node=id&&chapterText.querySelector('[data-id="'+id+'"]');if(!node)return;
  node.scrollIntoView({block:'center',behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'});node.focus({preventScroll:true});node.classList.remove('is-locating');requestAnimationFrame(()=>node.classList.add('is-locating'));setTimeout(()=>node.classList.remove('is-locating'),850);
}
function renderRecordsAccess(content){
  if(selectedBookId&&!readerOwner()){
    if(!readerSession?.emailAvailable&&!readerSession?.localAvailable&&!readerSession?.providers?.google&&!readerSession?.providers?.apple){content.append(fixed('p','empty-state',READER_UI+'loginPreparing'));return;}
    content.append(fixed('p','empty-state',READER_UI+'loginNotes'));const login=fixed('a','quiet-button',READER_UI+'loginPassage');
    const query=new URLSearchParams(location.search),note=allRecords?'records':panelTab==='question'?'question':'comment';
    const keepNote=query.has('noteId')&&query.get('passage')===selectedId&&query.get('note')===note;
    loginLink(login,{bookId:selectedBookId,passageId:selectedId,note,...(keepNote?{noteId:query.get('noteId'),contentVersion:query.get('contentVersion')}:{})});content.append(login);return;
  }
  if(recordsPending){content.append(fixed('p','empty-state',READER_UI+'recordsLoading'));return;}
  content.append(fixed('p','empty-state',READER_UI+'recordsUnavailable'));const retry=button('',recoverRecords);retry.className='records-retry';retry.disabled=recordsRetryBusy;label(retry,recordsRetryBusy?READER_UI+'recordsReading':READER_UI+'recordsRetry');content.append(retry);if(recordsRetryNotice){const notice=fixed('p','form-status',READER_UI+'recordsFailed');notice.setAttribute('role','status');content.append(notice);}
}
async function recoverRecords(event){
  if(book.reading?.offlineFallback||typeof readerOffline!=='undefined'&&readerOffline.isOffline()){announceUi(book.reading?.offlineFallback?'offline.chapterMissing':'offline.needsNetwork');return;}
  event?.stopPropagation();if(recordsRetryBusy)return;const focus=trackActionFocus(document,event?.currentTarget),recordsGeneration=recordsImportGeneration;recordsRetryBusy=true;recordsRetryNotice='';renderPanel();
  try{const fresh=await api('/api/records');if(recordsGeneration!==recordsImportGeneration||recordsImportBusy)return;if(!Array.isArray(fresh.comments)||!Array.isArray(fresh.questions))throw Error('记录格式不完整');let local=null;try{local=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
    const choice=offlinePositionChoice({book,local,remote:fresh.position,remoteAvailable:!fresh.offline});recordsPositionUnresolved=!!choice||recoveredPositionNeedsChoice(progressSync.revision,fresh.position);records=fresh;recordsUnavailable=false;if(choice)preparePositionOpening(local,fresh.position,!fresh.offline);dispatchReaderEvent('reader:records-updated');if(recordsPositionUnresolved){progressAutosave.cancel();$('progress-notice').hidden=false;announceUi(READER_UI+'progressConflict');}else{progressSync.adopt(fresh.position?.revision||0);persist();}}
  catch{recordsRetryNotice=READER_UI+'recordsFailed';}
  finally{recordsRetryBusy=false;if(!$('note-panel').hidden){renderPanel();focus.restore(recordsUnavailable?$('panel-content').querySelector('button'):recordsPositionUnresolved?$('progress-use-remote'):document.querySelector('[data-panel-tab="'+panelTab+'"]'));}else focus.stop();}
}
function renderPanel(){
  pruneLabels();
  const content=$('panel-content'),p=paragraphMap.get(selectedId);if(!p){content.replaceChildren();return;}
  label($('panel-title'),allRecords?READER_SHELL+'myRecords':panelTab==='annotations'?READER_UI+'annotationTitle':panelTab==='question'?READER_SHELL+'leaveQuestion':READER_UI+'writeThought');
  const sourcePage=p.source?.printedPage||p.source?.pdfPage;
  $('panel-anchor').hidden=!sourcePage;
  if(sourcePage)label($('panel-anchor'),READER_UI+(p.source?.printedPage?'sourcePrintedPage':'sourcePdfPage'),{page:sourcePage});
  else{ownedLabels.forget($('panel-anchor'));$('panel-anchor').textContent='';}
  for(const tab of document.querySelectorAll('[data-panel-tab]')){const active=tab.dataset.panelTab===panelTab;tab.setAttribute('aria-selected',String(active));tab.tabIndex=active?0:-1;}content.setAttribute('aria-labelledby','panel-tab-'+panelTab);
  document.querySelector('.panel-tabs').hidden=allRecords;$('panel-source').hidden=allRecords;
  if(!allRecords){renderPanelSource(p);syncPanelTextHighlight();}else clearPanelTextHighlight();
  const retained=!allRecords&&!recordsUnavailable?panelComposers.get(content):null;
  if(retained?.current()&&retained.form.parentNode===content){
    retained.refresh();for(const child of [...content.childNodes])if(child!==retained.form)child.remove();
    if(records?.offline)content.prepend(fixed('p','empty-state','offline.drafts'));
    for(const record of records[panelTab==='question'?'questions':'comments'].filter(r=>r.passageId===p.id))content.append(recordNode(record,panelTab));mountPanel();return;
  }
  content.replaceChildren();if(records?.offline)content.append(fixed('p','empty-state','offline.drafts'));
  if(allRecords){
    content.append(fixed('h2','all-records-title',READER_SHELL+'myRecords'));
    if(recordsUnavailable){renderRecordsAccess(content);mountPanel();return;}
    const marks=activeHighlights(records);for(const row of marks)content.append(highlights.recordNode(row));
    if(!marks.length&&!records.comments.length&&!records.questions.length)content.append(fixed('p','empty-state',READER_UI+'noRecords'));
    for(const record of records.comments)content.append(recordNode(record,'comment',true));for(const record of records.questions)content.append(recordNode(record,'question',true));mountPanel();return;
  }
  if(panelTab==='annotations'){
    for(const id of p.annotationIds){const n=notesMap.get(id);if(!n)continue;const block=el('section','annotation');block.append(fixed('p','attribution',READER_UI+'annotation.'+(['difficulty','paradox','example','context','cross_reference','term'].includes(n.kind)?n.kind:'note')+'.'+(n.attribution==='editorial'?'editorial':'source')),el('h3','',n.title),el('p','',n.text));content.append(block);}
    if(p.termIds.length){const details=el('details','term-definition');details.append(fixed('summary','',READER_UI+'keyTerms'));for(const id of p.termIds){const t=termsMap.get(id);if(!t)continue;const line=el('p');line.append(el('strong','',t.zh+' · '+t.en),el('br'),document.createTextNode(t.definition));details.append(line);}content.append(details);}
    if(hasCloseReading(book,p)){
      const link=el('button','annotation-source');
      link.type='button';link.setAttribute('aria-haspopup','dialog');
      link.append(fixed('span','','reader.closeReading.label'),document.createTextNode(' ↗'));
      listenNode(link,'click',()=>void openCloseReading(link,p.id,'open'));
      content.append(link);
    }else if(!p.annotationIds.length&&!p.termIds.length)content.append(fixed('p','empty-state',READER_UI+'noAnnotations'));
    mountPanel();return;
  }
  const type=panelTab==='question'?'question':'comment',key=type==='question'?'questions':'comments',draftId=type+':'+p.id;
  const scopeDrafts=noteDrafts,scopeBook=book,scopeOwner=readerSession?.user,scopeEpoch=readerEpoch;
  const currentComposer=()=>!readerDisposed&&readerEpoch===scopeEpoch&&book===scopeBook&&readerSession?.user===scopeOwner;
  if(recordsUnavailable){renderRecordsAccess(content);mountPanel();return;}
  noteDrafts.activate?.(draftId);if(noteDrafts.reconcile(draftId,records[key]))persistDrafts();
  const form=el('form','composer'),composerLabel=fixed('label','',type==='question'?READER_UI+'questionLabel':READER_UI+'thoughtLabel'),area=el('textarea');area.id='thought-text';area.maxLength=2000;label(area,type==='question'?READER_UI+'questionPlaceholder':READER_UI+'thoughtPlaceholder',null,'placeholder');composerLabel.htmlFor=area.id;area.value=noteDrafts.text(draftId);
  const save=button(''),pendingHint=el('p','form-status'),status=el('p','form-status');save.type='submit';status.setAttribute('aria-live','polite');
  const updateComposer=()=>{const pending=noteDrafts.pending(draftId),busy=noteDrafts.busy(draftId);save.disabled=busy||!noteDrafts.text(draftId).trim()&&!pending;label(save,busy?'record.saving':pending?'record.retry':type==='question'?READER_SHELL+'saveQuestion':READER_UI+'saveThought');pendingHint.hidden=!pending;label(pendingHint,pending?READER_UI+'pendingNote':READER_UI+'empty',{text:pending?pending.text.slice(0,80)+(pending.text.length>80?'…':''):''});};
  let composing=false;
  panelComposers.set(content,{form,current:()=>currentComposer()&&noteDrafts===scopeDrafts&&selectedId===p.id&&panelTab===type,refresh:()=>{const before=noteDrafts.text(draftId);if(noteDrafts.reconcile(draftId,records[key])){if(!composing&&area.value===before)area.value=noteDrafts.text(draftId);else noteDrafts.edit(draftId,area.value);persistDrafts();}updateComposer();}});
  listenNode(area,'compositionstart',()=>{composing=true;});listenNode(area,'compositionend',()=>{composing=false;noteDrafts.edit(draftId,area.value);updateComposer();persistDrafts();});
  bindNoteSave(area,save);updateComposer();form.append(composerLabel,area,pendingHint,save,status);content.append(form);
  listenNode(area,'input',()=>{noteDrafts.edit(draftId,area.value);updateComposer();status.textContent=draftSaveReceipt({durable:persistDrafts()},receiptFor(status));});
  listenNode(form,'submit',async e=>{
    e.preventDefault();if(!currentComposer()||noteDrafts.busy(draftId)||!area.value.trim()&&!noteDrafts.pending(draftId))return;
    const draftEntryId=noteDrafts.activeId?.(draftId);noteDrafts.edit(draftId,area.value);const submission=noteDrafts.begin(draftId,{bookId:book.bookId,passageId:p.id,contentVersion:book.contentVersion,quote:selectedQuote,quoteLanguage:selectedQuoteLanguage==='en'?book.sourceLanguage||'en':'zh',quoteOrigin:selectedQuoteLanguage==='en'?'original':'translation'},()=>crypto.randomUUID());const durable=persistDrafts();updateComposer();label(status,durable?'record.saving':'record.savingNotDurable');
    try{const record=await api('/api/'+key,submission);if(!currentComposer())return;if(!noteDrafts.acknowledge(draftId,record,draftEntryId))throw Error('服务尚未确认这次提交。');if(!records[key].some(r=>r.id===record.id))records[key].push(record);const cached=persistDrafts();if(form.isConnected){area.value=noteDrafts.text(draftId);status.setAttribute('role','status');status.textContent=noteSaveReceipt({confirmed:true,durable:cached,hasDraft:!!area.value},receiptFor(status));content.append(recordNode(record,type));}}
    catch(error){if(currentComposer()&&form.isConnected){status.setAttribute('role','alert');status.textContent=noteSaveReceipt({durable:persistDrafts()},receiptFor(status));}}
    finally{scopeDrafts.finish(draftId,draftEntryId);if(!currentComposer())return;if(form.isConnected)updateComposer();else if(!allRecords&&!$('note-panel').hidden&&selectedId===p.id&&panelTab===type)renderPanel();}
  });
  for(const record of records[key].filter(r=>r.passageId===p.id))content.append(recordNode(record,type));mountPanel();
}
function openPanel(tab){
  if(!selectedId)return;readerConversation?.close?.();const a=anchor();panelTab=tab;allRecords=false;$('note-panel').hidden=false;document.body.classList.add('has-panel');for(const node of chapterText.querySelectorAll('.is-selected'))node.classList.add('is-panel-anchor');renderPanel();restoreAnchor(a);dismissTools({preserveSelection:true});document.querySelector('[data-panel-tab="'+tab+'"]')?.focus({preventScroll:true});if($('note-panel').classList.contains('is-inline'))$('note-panel').scrollIntoView({block:'nearest',behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'});
}
function reflowAnchor(retainLayer,precise=state.pageLayout==='spread'){
  const closeOrigin=closeReading?.progressAnchor;
  if(closeOrigin)return closeOrigin;
  const current=anchor();
  if(!retainLayer)return current;
  return pagination.active?pagination.captureLayer(current,state.mode):captureReadingLayerAnchor(chapterText,current,readingThreshold(),state.mode,precise,scrollReflowAnchor);
}
function updateText(retainLayer=false,forcedAnchor=null){flow?.invalidatePrepared();prepareFollowingChapter();let a=forcedAnchor||reflowAnchor(retainLayer);if(typeof locatorRuntime!=='undefined')a=locatorRuntime.takeSwitch(a);closeReading?.clearLocation();for(const node of chapterText.querySelectorAll('.passage'))fillPassage(node,paragraphMap.get(node.dataset.id));applyAppearance();closeReading?.refresh();if(!$('note-panel').hidden)renderPanel();restoreAnchor(a);if(!$('paragraph-tools').hidden)positionTools();persist();dispatchReaderEvent('reader:layout');}
function indexBook(){
 paragraphs=book.sections.flatMap(s=>s.paragraphs.map(p=>({...p,section:s.number,chapterId:s.chapterId})));paragraphMap=new Map(paragraphs.map(p=>[p.id,p]));notesMap=new Map(book.annotations.map(n=>[n.id,n]));termsMap=new Map(book.glossary.map(t=>[t.id,t]));
}
function openingBook(){
 if(!selectedBookId)return api('/api/book');
 const query=new URLSearchParams({preferChapter:'1'}),requested=new URLSearchParams(location.search).get('passage');let cached;
 try{cached=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
 if(requested||cached?.passageId)query.set('passageId',requested||cached.passageId);
 if(cached?.chapterId)query.set('chapterId',cached.chapterId);
 return api('/api/reading?'+query);
}
async function boot(){
 lookup=null;
  readerOpening=null;dispatchReaderEvent('reader:opening');
  const generation=++loadGeneration,arrivalTicket=arrival.start();readerPresenceReady=false;dailyPresence.refresh();entryInteracted=false;restoringProgress=true;
  const loading=startReadingLoad({readBook:()=>openingBook(),readRecords:()=>api('/api/records')});
  try{
    book=await loading.book;if(generation!==loadGeneration)return;if(['article','transcript'].includes(book.source?.kind)||book.source?.formattedTables||book.source?.resources?.length){await loadSourceStyles(document);if(generation!==loadGeneration)return;}if(selectedBookId){try{noteDrafts=createReadingDraftStore({storage:localStorage,scope:readerStorageKey('marginalia-reading-ending-drafts-v1'),book});noteDraftError=null;}catch(error){noteDraftError=error;announceUi(READER_UI+'draftUnavailable');}}refreshBookPresentation();if(selectedBookId)state.chapterId=book.readingStart?.chapterId||book.chapters[0].id;const initialRecords=loading.peekRecords();recordsPending=initialRecords===undefined;records=initialRecords||{comments:[],questions:[],readingSessions:[],readingMilestones:[],position:null};locatorRuntime.adoptListen(records);recordsUnavailable=selectedBookId&&!readerOwner()||!initialRecords;
    readingBook=createReadingBook({book,readChapter:(id,version,options)=>api('/api/chapters/'+encodeURIComponent(id)+'?contentVersion='+encodeURIComponent(version),undefined,options),onContent:()=>{indexBook();dispatchReaderEvent('reader:content');}});indexBook();
    readingNavigation=createReadingNavigation({isLoaded:readingBook.isLoaded,ensure:readingBook.ensure,commit:commitChapter,onPending:()=>announceUi(READER_UI+'chapterLoading'),onError:error=>announceUi(readerOffline.chapterError(error))});
    let localPosition=null;try{localPosition=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
    // GET-186 entry policy: the real boot decision lives in reader-entry.mjs.
    // Valid resumes and explicit entries keep their anchors; a genuinely fresh
    // or invalid-position opening renders the chapter top (full chapter number
    // and title) instead of clipping the generated heading.
    const positionPolicy=preparePositionOpening(localPosition,records.position,!recordsUnavailable&&!records.offline);
    const openedRemote=(!recordsUnavailable&&!records.offline&&!localPosition?.pending)?((typeof locatorRuntime!=='undefined'?locatorRuntime.handoff(records):null)||records.position):records.position;
    const opening=resolveReaderOpening({book,query:new URLSearchParams(location.search),remote:openedRemote,local:positionPolicy.local,remoteAvailable:positionPolicy.remoteAvailable,hasPassage:id=>paragraphMap.has(id),chapterOf:id=>paragraphMap.get(id)?.chapterId,state,account:readerOwner()?readerSession.readingPreferences?.preferences:null,sourceOnly:chineseOriginalOnly(book)});
    if(opening.offlineFallback)prepareOfflineFallback(opening,localPosition,records.position);
    let position=opening.position;deferredProgress=!!position?.pending;const requestedEntry=opening.requestedEntry,sampleEntry=opening.sampleEntry;
    progressActivity.restore(position||opening.chosen,{force:true});
    progressSync.adopt(recordsUnavailable||records.offline?(opening.chosen?.baseRevision??opening.chosen?.revision??0):(records.position?.revision||0));
    state.chapterId=opening.chapterId;
    // Opening precedence: valid per-book saved view over the account defaults, else safe guest defaults.
    Object.assign(state,opening.preferences);
    if(sampleEntry){const query=new URLSearchParams(location.search);query.delete('sample');history.replaceState(null,'',location.pathname+'?'+query);}
    if(selectedBookId){
      const onlyOriginal=chineseOriginalOnly(book)&&!['literal','interpretive'].includes(requestedEntry?.layer);
      for(const option of $('view-mode').options){option.disabled=onlyOriginal&&!readerSession?.translationAvailable&&option.value!=='en';if(option.value==='en')label(option,book.sourceLanguage==='zh'?READER_UI+'chineseOriginal':book.sourceLanguage==='en'?READER_SHELL+'englishOriginal':'lo');if(option.value==='zh')label(option,READER_SHELL+'chineseTranslation');if(option.value==='parallel')label(option,book.sourceLanguage==='en'?READER_SHELL+'bilingual':READER_UI+'sourceAndTranslation');}
      if(onlyOriginal)state.mode='en';settingsUI.sync();
    }
    if(requestedEntry?.targetLanguage)setTranslationTarget(requestedEntry.targetLanguage);
    if(position?.layer&&position.layer!=='original'&&position.targetLanguage)setTranslationTarget(position.targetLanguage);
    await readingBook.ensure(state.chapterId);if(generation!==loadGeneration)return;
    renderChapter();arrival.finish(arrivalTicket);$('load-error').hidden=true;await document.fonts.ready;if(position){restoreAnchor(position);cachePosition({...position,contentVersion:book.contentVersion,chapterLabel:resumeSummary(book,position)?.label});}else{window.scrollTo(0,0);if(!requestedEntry&&!recordsPending&&!recordsUnavailable&&records.position&&!recordsPositionUnresolved&&!records.offline)locatorRuntime.showRemote(records.position);}restoringProgress=false;document.body.dataset.ready='true';readerPresenceReady=true;dailyPresence.refresh();document.body.dataset.readableMs=String(Math.round(performance.now()));document.body.dataset.recordsState=recordsPending?'pending':recordsUnavailable?'unavailable':'ready';dispatchReaderEvent('reader:ready');if(!recordsPending||requestedEntry||sampleEntry)reportReadingResume(position,{explicitEntry:!!requestedEntry||!!sampleEntry,hadSaved:!!(records.position||localPosition)});performance.mark('reader:readable');queueReadingFlow();if(recordsPending)loading.records.then(fresh=>adoptLoadedRecords(fresh,{generation,explicitEntry:!!requestedEntry||!!sampleEntry,initialPosition:position,hadSaved:!!(records.position||localPosition),requestedEntry}));
    if(requestedEntry){
      if(!requestedEntry.noteId||readerOwner()){
        const query=new URLSearchParams(location.search);
        for(const key of ['passage','note','noteId','action','contentVersion','layer','highlight','targetLanguage'])query.delete(key);
        history.replaceState(null,'',location.pathname+'?'+query);
      }
      if(requestedEntry.highlight&&!recordsPending)await openSavedHighlight(requestedEntry);
      else if(requestedEntry.note&&(!requestedEntry.noteId||!entryInteracted)){
        choosePassage(requestedEntry.passageId,null,paragraphMap.get(requestedEntry.passageId).original,'en');
        openPanel(requestedEntry.note==='question'?'question':'comment');
        if(requestedEntry.note==='records'){allRecords=true;renderPanel();}
        focusSavedNote(requestedEntry);
      }else if(requestedEntry.action==='translate'){choosePassage(requestedEntry.passageId,null,'','en');}
      else if(requestedEntry.action==='chat'&&readerSession?.user){readerConversation?.open();}
    }
  }catch(error){if(generation===loadGeneration){readerOpening={failure:{name:['TypeError','TimeoutError','SyntaxError','QuotaExceededError','SecurityError'].includes(error.name)?error.name:'Error',expected:error.name==='AbortError'||error.status>=400&&error.status<500}};readerPresenceReady=false;dailyPresence.refresh();arrival.finish(arrivalTicket);const notice=$('load-error');label(notice.querySelector('p'),error.code==='READER_CITATION_INVALID'?READER_UI+'citationInvalid':READER_SHELL+'loadError');let login=notice.querySelector('a');if(!readerOwner()&&selectedBookId){if(!login){login=fixed('a','quiet-button',READER_UI+'loginCitation');notice.append(login);}const query=new URLSearchParams(location.search);loginLink(login,{bookId:selectedBookId,passageId:query.get('passage'),note:query.get('note')||undefined,noteId:query.get('noteId')||undefined,contentVersion:query.has('contentVersion')?query.get('contentVersion'):undefined,layer:query.has('layer')?query.get('layer'):undefined,highlight:query.has('highlight')?query.get('highlight'):undefined,targetLanguage:query.has('targetLanguage')?query.get('targetLanguage'):undefined});}else login?.remove();notice.hidden=false;dispatchReaderEvent('reader:failed');}}
}
async function openSavedHighlight(entry){
  if(entryInteracted||readerDisposed)return;
  const row=resolveSavedHighlight(entry,records,book);
  if(row)await selectHighlight(row,{passageId:entry.passageId});
  else if(readerOwner())highlights.notify('',{id:READER_UI+'highlightChanged'});
  else if(selectedBookId)highlights.notify('',{error:true,login:true,id:'reader.highlight.loginHint',
    entry:{bookId:selectedBookId,passageId:entry.passageId,contentVersion:entry.contentVersion,layer:entry.layer,highlight:entry.highlight,targetLanguage:entry.targetLanguage}});
}
function focusSavedNote(entry){
  if(!entry?.noteId||entryInteracted||readerDisposed||recordsPending||recordsUnavailable||!readerOwner()||
     selectedId!==entry.passageId||panelTab!==entry.note||allRecords||$('note-panel').hidden)return;
  const row=$('panel-content').querySelector('[data-record-id="'+entry.noteId+'"]');
  if(!row){announceUi(READER_UI+'savedNoteUnavailable');return;}
  row.parentNode.prepend(row);
  row.tabIndex=-1;row.focus({preventScroll:true});row.scrollIntoView({block:'nearest'});
}
async function adoptLoadedRecords(fresh,{generation,explicitEntry,initialPosition=null,hadSaved=false,requestedEntry=null}){
  if(generation!==loadGeneration)return;recordsPending=false;document.body.dataset.recordsState=fresh?'ready':'unavailable';
  if(!fresh||!Array.isArray(fresh.comments)||!Array.isArray(fresh.questions)){reportReadingResume(initialPosition,{explicitEntry,hadSaved,failed:true});if(!$('note-panel').hidden)renderPanel();return;}
  records=mergeLoadedReadingRecords(fresh,records);recordsUnavailable=!!selectedBookId&&!readerOwner();if(typeof locatorRuntime!=='undefined')locatorRuntime.adoptListen(fresh);
  let pendingPosition=null;try{pendingPosition=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
  if(book.reading?.offlineFallback){prepareOfflineFallback({offlineFallback:book.reading.offlineFallback},pendingPosition,fresh.position);reportReadingResume(null,{explicitEntry:false,hadSaved,skipped:true});if(!$('note-panel').hidden)renderPanel();dispatchReaderEvent('reader:records-updated');queueReadingFlow();return;}
  const alreadySaved=pendingPosition?.pending===true&&!fresh.offline&&fresh.position?.revision>=progressSync.revision&&confirmsPendingPosition(book,pendingPosition,fresh.position);
  if(alreadySaved){progressSync.adopt(fresh.position.revision);acceptRestoredPosition(fresh.position,pendingPosition);}
  else if(pendingPosition?.pending&&offlinePositionChoice({book,local:pendingPosition,remote:fresh.position,remoteAvailable:!fresh.offline})){
    preparePositionOpening(pendingPosition,fresh.position,!fresh.offline);reportReadingResume(initialPosition,{explicitEntry,hadSaved:true,skipped:true});if(!$('note-panel').hidden){renderPanel();focusSavedNote(requestedEntry);}dispatchReaderEvent('reader:records-updated');queueReadingFlow();return;
  }
  const remoteDecision=typeof locatorRuntime!=='undefined'?locatorRuntime.remoteDecision(fresh,{explicitEntry,alreadySaved,pendingPosition,recordsPositionUnresolved}):null;const remoteInspection=remoteDecision?.inspection||{position:resolveReadingPosition(book,fresh.position),issue:null};const remote=remoteDecision?.listening||remoteInspection.position;let restoredPosition=initialPosition,skipped=false;
  if(remote&&!explicitEntry){
    if(entryInteracted)skipped=true;
    if(!entryInteracted){
      let local=null;try{local=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
      const chosen=chooseReadingPosition({book,remote,local});
      if(chosen){try{await readingBook.ensure(chosen.chapterId);}catch{reportReadingResume(null,{failed:true});recordsPositionUnresolved=true;$('progress-notice').hidden=false;announceUi(READER_UI+'savedSourceFailed');return;}if(generation!==loadGeneration)return;if(entryInteracted){reportReadingResume(null,{skipped:true});if(!alreadySaved){recordsPositionUnresolved=true;$('progress-notice').hidden=false;}return;}restoringProgress=true;if(chosen.layer&&chosen.layer!=='original'&&chosen.targetLanguage)setTranslationTarget(chosen.targetLanguage);Object.assign(state,{chapterId:chosen.chapterId},openingReadingPreferences(chosen,{sourceOnly:chineseOriginalOnly(book)}));renderChapter();restoreAnchor(chosen);restoredPosition=chosen;cachePosition({...chosen,chapterLabel:resumeSummary(book,chosen)?.label});restoringProgress=false;}
    }else if(recoveredPositionNeedsChoice(progressSync.revision,fresh.position)){
      skipped=true;
      recordsPositionUnresolved=true;progressAutosave.cancel();$('progress-notice').hidden=false;announceUi(READER_UI+'savedPositionReady');
    }
  }
  if(!entryInteracted&&restoredPosition)progressActivity.restore(restoredPosition);
  reportReadingResume(restoredPosition,{explicitEntry,hadSaved:hadSaved||!!fresh.position,skipped});
  if(!recordsPositionUnresolved&&!alreadySaved){
    progressSync.adopt(fresh.position?.revision||0);
    if(deferredProgress&&!latestPositionDurable)persist();
    if(pendingPosition?.pending)refreshReaderProgress();
  }
  if(!$('note-panel').hidden){renderPanel();focusSavedNote(requestedEntry);}dispatchReaderEvent('reader:records-updated');queueReadingFlow();
  if(requestedEntry?.highlight)await openSavedHighlight(requestedEntry);
}
for(const type of ['pointerdown','wheel','touchstart','touchmove','keydown'])listen(document,type,event=>{if(!event.isTrusted)return;entryInteracted=true;if(!document.hidden&&!restoringProgress&&!event.target?.closest?.('input,textarea,select,dialog,#note-panel,#reader-conversation,.close-reading-actions,.close-reading-return')&&(type==='wheel'||type==='touchmove'||event.target?.closest?.('#chapter-text,#book-page,#reader-contents')||type==='keydown'&&['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','PageUp','PageDown','Home','End',' '].includes(event.key))){progressActivity.interact(event);persist();}},{capture:true,passive:true});
let progressRefreshLoad=null;
function refreshReaderProgress(){
 if(readerDisposed||document.hidden||!readerOwner()||recordsPending||readerOffline.isOffline())return;
 progressRefreshLoad??=import('./reader-progress-refresh.mjs').then(({createReaderProgressRefresh})=>createReaderProgressRefresh({
  current:()=>({owner:readerOwner(),epoch:readerEpoch,recordsGeneration:recordsImportGeneration,book,records,ready:!readerDisposed&&!document.hidden&&!recordsPending&&!recordsImportBusy&&!recordsUnavailable&&!readerOffline.isOffline()}),
  sync:progressSync,read:()=>api('/api/records'),
  adopt:value=>{records=value;recordsUnavailable=false;},
  local:()=>JSON.parse(localStorage.getItem(progressKey)||'null'),
  acknowledge:acceptRestoredPosition,
  retry:position=>{if(!readerDisposed&&!document.hidden&&!recordsPositionUnresolved&&!progressAutosave.pending)return progressSync.save(position).catch(()=>{});},
  retain:value=>{positionRecovery.retain(value);refreshPositionRecovery();},
  conflict:changed=>{recordsPositionUnresolved=true;progressAutosave.cancel();$('progress-notice').hidden=false;announceUi(READER_UI+(changed?'savedSourceFailed':'savedPositionReady'));},
  updated:()=>dispatchReaderEvent('reader:records-updated')
 }));
 void progressRefreshLoad.then(controller=>controller.refresh()).catch(()=>{progressRefreshLoad=null;});
}
function refreshRetainedReaderProgress(){
 if(!readerOwner()||recordsPositionUnresolved)return;
 try{if(JSON.parse(localStorage.getItem(progressKey)||'null')?.pending===true)refreshReaderProgress();}catch{}
}
listen(document,'reader:identity-confirmed',refreshReaderProgress);
listen(document,'reader:ready',refreshRetainedReaderProgress);
listen($('continuous-reading'),'change',event=>{
  const a=closeReading?.progressAnchor||anchor();if(a&&paragraphMap.has(a.passageId))state.chapterId=paragraphMap.get(a.passageId).chapterId;continuous=event.target.checked;document.body.dataset.continuous=String(continuous);try{localStorage.setItem(readerStorageKey('marginalia-continuous-v1'),String(continuous));}catch{}
  closePanel();dismissTools();renderChapter();restoreAnchor(a);queueReadingFlow();persist();
});
// Track input rather than viewport width so hybrid devices retain mouse use.
// Older Safari supplies a MouseEvent for the compatibility click after touch.
const touchSelection=mountReaderTouchSelection({document,root:chapterText,listen,rangeForOffsets:(prose,start,end)=>textRange(document,prose,start,end)});
let passagePointerType='';
listen(document,'pointerdown',event=>{passagePointerType=event.pointerType||'';},{capture:true,passive:true});
listen(document,'touchstart',()=>{passagePointerType='touch';},{capture:true,passive:true});
function touchPassageClick(event){
  if(event.sourceCapabilities?.firesTouchEvents)return true;
  // WebKit may label the compatibility click as mouse, with a new pointer ID.
  // A genuine subsequent mouse pointerdown replaces the recorded touch source.
  if(event.detail!==0&&passagePointerType==='touch')return true;
  if(event.pointerType)return event.pointerType==='touch';
  return false;
}
listen(document,'click',e=>{
  if(e.isTrusted&&!document.hidden&&!restoringProgress&&e.target?.closest?.('#toc-list button,#previous-chapter,#next-chapter,[data-chapter-continue],[data-page-turn]'))progressActivity.interact(e);
  if(e.target.closest('#note-panel,#paragraph-tools,#audio-bootstrap-status,#audio-import-input,#reading-session,.reader-dock,dialog,.library-chat-launcher,.reading-header,.reader-rail,.focus-actions,.experience-surface,.source-evidence,.source-resource-links,.page-turner,.paper-turn-handle,.close-reading-return'))return;
  const selection=getSelection();if(selection?.toString().trim()&&(selectedExcerpt||narrationSelection.current)&&$('paragraph-tools').dataset.excerpt==='true')return;
  const node=e.target.closest('.passage');if(node){
    if(!touchPassageClick(e)&&!selection?.toString()){
      const prose=e.target.closest('p');
      if(prose?.dataset.alternateTranslation){narrationSelection.show(alternateNarrationSelection(null,paragraphMap,book,document,prose));return;}
      const layer=prose?.dataset.readingLayer,point=e.detail>0&&layer?captureListeningCaret(document,e,prose,node.dataset.id):null;
      choosePassage(node.dataset.id,e.clientY,'',layer==='original'?'en':layer==='translation'?'zh':null);
      listeningCaret=point;
    }
    return;
  }
  dismissTools();closePanel();
});
function captureExcerpt(y){
  try{const input=touchSelection.capture();if(!input.accept)return;const excerpt=captureDOMSelection(getSelection(),paragraphMap,book);if(!excerpt){if(narrationSelection.show(alternateNarrationSelection(getSelection(),paragraphMap,book,document)))return;if(getSelection()?.toString().trim()){selectedExcerpt=null;dismissTools();}return;}if(selectionKind==='excerpt'&&!$('paragraph-tools').hidden&&selectedExcerpt&&highlightKey(selectedExcerpt)===highlightKey(excerpt))return;const first=excerpt.parts[0];choosePassage(first.passageId,y,excerpt.parts.map(part=>part.text).join('\n\n'),first.language);selectedExcerpt=excerpt;$('reflect-selection').hidden=!captureThought;selectionKind='excerpt';for(const part of excerpt.parts)document.getElementById(part.passageId)?.classList.add('is-selected');$('show-share').hidden=false;$('paragraph-tools').dataset.excerpt='true';$('paragraph-tools').dataset.touch=String(input.touch);$('selection-explain').hidden=$('selection-note').hidden=!input.touch;$('selection-view-original').hidden=!excerptNeedsSourceComparison(excerpt);$('touch-selection-actions').hidden=false;highlights.updateTools(excerpt);positionTools();}
  catch(error){selectedExcerpt=null;dismissTools();announceUi(READER_UI+'selectAgain');}
}
// Native long press/handle changes report selectionchange. Touch release can
// still expose the selection from before a tap/scroll, so it must not recapture.
listen(document,'pointerup',e=>{if(e.pointerType==='touch'||e.button!==0||e.target.closest('#note-panel,#paragraph-tools,#audio-bootstrap-status,#reading-session,.reader-dock,.reader-rail,dialog,.library-chat-launcher,[popover],.experience-surface,.source-evidence,.source-resource-links,.page-turner,.paper-turn-handle,.close-reading-actions,.close-reading-return')||!book)return;captureExcerpt(e.clientY);});
listen(document,'selectionchange',()=>{clearTimeout(excerptTimer);excerptTimer=undefined;if(book&&getSelection()?.toString().trim()&&chapterText.contains(getSelection().anchorNode))excerptTimer=setTimeout(()=>{excerptTimer=undefined;captureExcerpt();},120);});
// Reading intent owns dismissal; layout restoration also emits scroll and
// must not cancel the action that caused that restoration. Native text stays
// selected so copying and extending a quote remain browser-owned operations.
const paragraphInputIsOwned=target=>!!target?.closest?.('#paragraph-tools,#note-panel,#reading-session,.reading-header,dialog,[popover],.page-turner,.paper-turn-handle,#audio-player,input,textarea,select,button,a,[contenteditable]');
const dismissForReading=()=>{if(!$('paragraph-tools').hidden||excerptTimer!==undefined)dismissTools({preserveSelection:!$('note-panel').hidden});};
listen(document,'wheel',event=>{if(!event.ctrlKey&&!event.metaKey&&(event.deltaX||event.deltaY)&&!paragraphInputIsOwned(event.target))dismissForReading();},{capture:true,passive:true});
listen(document,'pointerdown',event=>{if(event.button===0&&!paragraphInputIsOwned(event.target))dismissForReading();},{capture:true,passive:true});
listen(document,'touchmove',event=>{if(!paragraphInputIsOwned(event.target)&&getSelection()?.isCollapsed!==false)dismissForReading();},{capture:true,passive:true});
listen(document,'reader:tools-open',dismissForReading);
listen(document,'keyup',e=>{if(book&&!e.target.closest('#audio-bootstrap-status,input,textarea,select,dialog,.library-chat-launcher,[popover]')&&(e.key==='Shift'||e.shiftKey))captureExcerpt();});
listen(document,'keydown',e=>{
  if(e.defaultPrevented||e.isComposing||e.keyCode===229||readerInteractionBlocked(document,e.target))return;
  if(e.target.closest('#audio-bootstrap-status,input,textarea,select')||e.target.isContentEditable)return;
  if(e.key==='Escape'){
    if(!$('paragraph-tools').hidden){e.preventDefault();if(!$('paragraph-more').hidden){$('paragraph-more').hidden=true;$('more-actions').setAttribute('aria-expanded','false');$('more-actions').focus({preventScroll:true});return;}const restore=$('paragraph-tools').contains(document.activeElement),id=selectedId;dismissTools();if(restore)document.getElementById(id)?.focus({preventScroll:true});return;}if(!$('note-panel').hidden){closePanel();chapterText.querySelector('[data-id="'+selectedId+'"]')?.focus({preventScroll:true});return;}
    if(document.fullscreenElement||immersion.isReading?.())immersion.handleKeydown(e);else readerTools.toolbar.conceal();return;
  }
  if(!e.shiftKey&&['ArrowUp','ArrowDown','PageUp','PageDown','Home','End',' '].includes(e.key)&&!paragraphInputIsOwned(e.target))dismissForReading();
  if(e.key==='Enter'&&e.target.matches('.passage')){
    e.preventDefault();
    const alternate=e.target.querySelector(':scope > p[data-alternate-translation]');
    if(alternate){
      if(narrationSelection.show(alternateNarrationSelection(null,paragraphMap,book,document,alternate)))$('show-audio').focus();
      return;
    }
    choosePassage(e.target.dataset.id);
    $('paragraph-tools').querySelector('button:not([hidden]):not(:disabled)')?.focus();
  }
  immersion.handleKeydown(e);
});
function openContents(trigger){if(!book)return;$('open-toc').disabled=false;$('settings-chapters').disabled=false;if(!contents.open(trigger))return;const list=$('toc-list'),active=list.querySelector('[aria-current=location]');if(active){const top=active.offsetTop-list.offsetTop;if(top<list.scrollTop||top+active.offsetHeight>list.scrollTop+list.clientHeight)list.scrollTop=Math.max(0,top-list.clientHeight/3);}}
function openReaderSettings(){readerTools.prepareOverlay('settings-dialog');dismissTools();settingsUI.enhance();$('settings-dialog').showModal();}
listen($('toc-characters'),'click',event=>openCloseReading(event.currentTarget,null,'openEncountered'));
listen($('open-toc'),'click',event=>openContents(event.currentTarget));listen($('open-settings'),'click',openReaderSettings);
for(const b of document.querySelectorAll('[data-close-dialog]'))listen(b,'click',()=>$(b.dataset.closeDialog).close());
for(const dialog of document.querySelectorAll('dialog'))listen(dialog,'click',e=>{if(e.target!==dialog)return;const rect=dialog.getBoundingClientRect();if(e.clientX<rect.left||e.clientX>rect.right||e.clientY<rect.top||e.clientY>rect.bottom)dialog.close();});
listen($('page-layout'),'change',e=>{
  const {pageLayout}=normalizeAppearance({pageLayout:e.target.value});
  const a=reflowAnchor(state.mode!=='parallel',pageLayout==='spread');
  state.chapterId=paragraphMap.get(a?.passageId)?.chapterId||state.chapterId;
  state.pageLayout=pageLayout;
  dismissTools();
  closePanel();
  renderChapter();
  restoreAnchor(a);
  persist();
  dispatchReaderEvent('reader:layout');
});
function activateTranslationMode(opener){
  if(state.mode!=='en'&&selectedBookId&&readerSession?.translationAvailable){
    if(targetMatchesSource(activeTranslationTarget,book?.sourceLanguage))setTranslationTarget(activeTranslationTarget==='zh'?'en':'zh');
    if($('settings-dialog').open)$('settings-dialog').close();
  }
  dispatchReaderEvent('reader:translation-mode',{mode:state.mode,opener});
}
listen($('view-mode'),'change',e=>{
  const snapshot=locatorRuntime?.snapshot(anchor());
  state.mode=e.target.value;
  if(state.mode!=='en'&&targetMatchesSource(activeTranslationTarget,book?.sourceLanguage))setTranslationTarget(activeTranslationTarget==='zh'?'en':'zh');
  locatorRuntime?.viewSwitch(snapshot,state.mode,state.variant,activeTranslationTarget||'zh');
  overrides={};dismissTools();updateText(true);refreshTranslatedTitles();activateTranslationMode(e.target);
});
// Reaffirming a displayed preference is an explicit action too. A restored
// appearance alone never authorizes generation or book-wide prefetch.
listen(document,'click',event=>{
  const button=event.target.closest?.('#view-mode + .choice-control .choice-chip[aria-pressed="true"]');
  if(button&&!button.disabled&&button.dataset.value===state.mode)activateTranslationMode(button);
},true);
for(const [id,key] of [['reading-purpose','readingPurpose'],['preferred-language','preferredLanguage']])listen($(id),'change',event=>{
  const snapshot=locatorRuntime?.snapshot(anchor());Object.assign(state,normalizeAppearance({...state,[key]:event.target.value}));state.mode=preferredReadingMode(state,{sourceOnly:!!book&&chineseOriginalOnly(book)});locatorRuntime?.viewSwitch(snapshot,state.mode,state.variant,activeTranslationTarget||'zh');overrides={};dismissTools();updateText(true);
});
const parallelSettings=mountParallelSettings({document,onChange:adjustAppearance});
listen($('translation-variant'),'change',e=>{locatorRuntime?.variantSwitch(locatorRuntime?.snapshot(anchor()),e.target.value,activeTranslationTarget||'zh');state.variant=e.target.value;for(const value of Object.values(overrides))delete value.variant;updateText();});
for(const b of document.querySelectorAll('[data-theme-choice]'))listen(b,'click',()=>adjustAppearance({theme:b.dataset.themeChoice}));
for(const b of document.querySelectorAll('[data-font-family]'))listen(b,'click',()=>adjustAppearance({fontFamily:b.dataset.fontFamily}));
listen($('font-size'),'input',e=>adjustAppearance({font:Number(e.target.value)}));
listen($('first-line-indent'),'change',e=>adjustAppearance({indent:e.target.checked}));
listen($('reset-appearance'),'click',()=>{adjustAppearance({...appearanceDefaults,readingPurpose:state.readingPurpose,preferredLanguage:state.preferredLanguage});announceUi(READER_UI+'appearanceReset');});
listen($('settings-chapters'),'click',()=>{$('settings-dialog').close();openContents($('settings-chapters'));});
listen(matchMedia('(prefers-color-scheme:dark)'),'change',()=>applyAppearance());
listen($('show-original'),'click',()=>{if(!selectedId)return;const a=closeReading?.progressAnchor||anchor(),p=paragraphMap.get(selectedId),v=passageView(p);closeReading?.clearLocation();overrides[selectedId]={...overrides[selectedId],mode:v.mode==='en'?'zh':'en'};fillPassage(chapterText.querySelector('[data-id="'+selectedId+'"]'),p);if(!$('note-panel').hidden)renderPanel();restoreAnchor(a);label($('show-original'),v.mode==='en'?'lo':READER_UI+'translation');positionTools();dispatchReaderEvent('reader:passage-layer');});
listen($('quote-to-ai'),'click',()=>readerConversation?.quoteSelection?.());
function selectionComparisonReturn(){
  const saved=anchor(),part=selectedExcerpt?.parts[0],prose=part&&proseForPart(part);
  return ()=>{
    if(readerDisposed)return;
    if(prose?.isConnected){
      prose.tabIndex=-1;
      prose.addEventListener('blur',()=>prose.removeAttribute('tabindex'),{once:true});
      prose.focus({preventScroll:true});
    }else $('book-page').focus({preventScroll:true});
    restoreAnchor(saved);
  };
}
let selectionOriginal,selectionOriginalLoad;
listen($('selection-explain'),'click',()=>readerConversation?.quoteSelection?.({draft:t('reader.selection.explainPrompt')}));
listen($('selection-view-original'),'click',async()=>{
  const excerpt=selectedExcerpt,intent=fontLayoutSequence;
  if(!excerpt||selectionKind!=='excerpt')return;
  if(!selectionOriginal){
    try{
      const module=await (selectionOriginalLoad??=import('./reader-selection-original.mjs').catch(()=>import('./reader-selection-original.mjs?retry=1')).then(async module=>{await module.loadSelectionComparisonStyles(document);return module;}));
      if(readerDisposed||intent!==fontLayoutSequence||selectedExcerpt!==excerpt||$('paragraph-tools').hidden||document.querySelector('dialog[open]'))return;
      selectionOriginal??=module.mountReaderSelectionOriginal({document,dialog:$('selection-original'),content:$('selection-original-content'),listen,write:label,getBook:()=>book,getExcerpt:()=>selectedExcerpt,getTranslationTarget:()=>activeTranslationTarget,isVisible:snapshot=>window.marginaliaReader?.isQuoteVisible(snapshot),onOpen:()=>dismissTools({preserveSelection:true}),getReturnToReading:selectionComparisonReturn,askButton:$('selection-ask-excerpt'),recapButton:$('selection-recap'),askStatus:$('selection-ask-status'),onAsk:(excerpt,beforeOpen,report,purpose)=>readerConversation?.quoteExcerpt(excerpt,{draft:t(purpose?'reader.selection.recapPrompt':'reader.selection.explainPrompt'),beforeOpen,report,purpose})});
    }catch{selectionOriginalLoad=null;if(!readerDisposed)announceUi('ui.generic.error');return;}
  }
  try{selectionOriginal.open();}catch{announceUi(READER_UI+'selectAgain');}
});
if(captureThought){
  const mark=$('reflect-selection');
  listen(mark,'mousedown',event=>event.preventDefault());
  listen(mark,'click',()=>{if(selectedExcerpt)void reflect(selectedExcerpt);else announceUi(READER_UI+'selectAgain');});
}
listen($('selection-note'),'click',()=>openPanel('comment'));
listen($('show-annotations'),'click',()=>openPanel('annotations'));listen($('show-comment'),'click',()=>openPanel('comment'));listen($('show-question'),'click',()=>openPanel('question'));
listen($('more-actions'),'click',()=>{$('paragraph-more').hidden=!$('paragraph-more').hidden;$('more-actions').setAttribute('aria-expanded',String(!$('paragraph-more').hidden));positionTools();});
for(const b of document.querySelectorAll('[data-passage-variant]'))listen(b,'click',()=>{if(!selectedId)return;overrides[selectedId]={mode:'zh',variant:b.dataset.passageVariant};const a=closeReading?.progressAnchor||anchor();closeReading?.clearLocation();fillPassage(chapterText.querySelector('[data-id="'+selectedId+'"]'),paragraphMap.get(selectedId));if(!$('note-panel').hidden)renderPanel();restoreAnchor(a);dismissTools();dispatchReaderEvent('reader:passage-layer');});
for(const b of document.querySelectorAll('[data-panel-tab]')){
  const activate=()=>{panelTab=b.dataset.panelTab;allRecords=false;renderPanel();};
  listen(b,'click',activate);
  listen(b,'keydown',event=>{
    if(event.defaultPrevented||event.altKey||event.ctrlKey||event.metaKey||event.isComposing)return;
    const tabs=[...document.querySelectorAll('[data-panel-tab]')],index=tabs.indexOf(b),next=event.key==='ArrowRight'?(index+1)%tabs.length:event.key==='ArrowLeft'?(index+tabs.length-1)%tabs.length:event.key==='Home'?0:event.key==='End'?tabs.length-1:null;
    if(next===null)return;event.preventDefault();panelTab=tabs[next].dataset.panelTab;allRecords=false;renderPanel();tabs[next].focus({preventScroll:true});
  });
}
listen($('panel-source'),'click',returnToPanelSource);
listen($('close-panel'),'click',()=>{closePanel();chapterText.querySelector('[data-id="'+selectedId+'"]')?.focus({preventScroll:true});});
listen($('show-all-records'),'click',()=>{$('settings-dialog').close();selectedId=anchor()?.passageId||activeSections()[0].paragraphs[0].id;allRecords=true;$('note-panel').hidden=false;document.body.classList.add('has-panel');renderPanel();});
listen($('export-records'),'click',async e=>{
  e.preventDefault();const link=e.currentTarget;if(link.getAttribute('aria-busy')==='true')return;link.setAttribute('aria-busy','true');
  try{if(recordsUnavailable)throw Error('请先重新读取个人记录，再导出。');if(recordsPositionUnresolved||progressSync.paused)throw Error('请先选择从哪里继续，再导出当前阅读记录。');progressAutosave.cancel();const position=captureProgress();if(position?.observedAt){cachePosition({...position,pending:true});if(!await saveCurrentProgress(position))throw Error('阅读位置正在确认，请确认后再导出。');}const data=await api('/api/records/export'),url=URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json'})),download=document.createElement('a');download.href=url;download.download='marginalia-records.json';download.click();setTimeout(()=>URL.revokeObjectURL(url),1000);$('import-status').setAttribute('role','status');label($('import-status'),READER_UI+'exported');}
  catch(error){label($('import-status'),READER_UI+'exportFailed');$('import-status').setAttribute('role','alert');}finally{link.removeAttribute('aria-busy');}
});
let recordsImportBusy=false,recordsImportGeneration=0;
async function importReadingBackup(file){
  if(!file||recordsImportBusy)return;
  if(recordsUnavailable){label($('import-status'),READER_UI+'recordsUnavailable');$('import-status').setAttribute('role','alert');return;}
  const epoch=readerEpoch,current=()=>!readerDisposed&&readerEpoch===epoch;
  recordsImportBusy=true;recordsImportGeneration++;$('import-records').disabled=true;progressAutosave.cancel();let stage='validate';
  try{
    if(file.size>4*1024*1024)throw Error('记录包过大');
    const imported=JSON.parse(await file.text());if(!current())return;
    stage='submit';await api('/api/records/import',imported);if(!current())return;
    stage='refresh';const fresh=await api('/api/records');if(!current())return;
    if(!Array.isArray(fresh.comments)||!Array.isArray(fresh.questions))throw Error('记录格式不完整');
    records=mergeLoadedReadingRecords(fresh,records);recordsUnavailable=false;dispatchReaderEvent('reader:records-updated');
    if(imported.position&&records.position){lookup=null;state.mode=records.position.mode;state.variant=records.position.variant;overrides={};dispatchReaderEvent('reader:jump');updateText();adjustAppearance(records.position);}
    $('import-status').setAttribute('role','status');label($('import-status'),READER_UI+'imported');
  }catch(error){
    if(!current())return;
    if(stage!=='validate'){recordsUnavailable=true;progressAutosave.cancel();}
    if(stage==='validate')label($('import-status'),READER_UI+'importFailed');
    else if(stage==='submit')label($('import-status'),READER_UI+'importUnconfirmed');
    else label($('import-status'),READER_UI+'importRefreshFailed');
    $('import-status').setAttribute('role','alert');
    if(recordsUnavailable&&!$('note-panel').hidden)renderPanel();
  }finally{recordsImportBusy=false;if(current())$('import-records').disabled=false;}
}
listen($('import-records'),'click',()=>$('records-file').click());listen($('records-file'),'change',async e=>{try{await importReadingBackup(e.target.files[0]);}finally{e.target.value='';}});
listen($('previous-chapter'),'click',()=>{const n=book.chapters.findIndex(c=>c.id===state.chapterId)-1;if(book.chapters[n])changeChapter(book.chapters[n].id);});listen($('next-chapter'),'click',()=>{const n=book.chapters.findIndex(c=>c.id===state.chapterId)+1;if(book.chapters[n])changeChapter(book.chapters[n].id);});
for(const type of ['wheel','touchmove'])listen(document,type,event=>{
  if(!event.isTrusted)return;
  if(!event.ctrlKey&&!event.metaKey&&!event.target?.closest?.('dialog,[popover],#note-panel,#reader-conversation'))closeReading?.followLocation();
  allowScrollSave=true;
},{passive:true});
listen(document,'keydown',event=>{
  if(!event.isTrusted||event.target.closest('input,textarea,select')||!['ArrowUp','ArrowDown','PageUp','PageDown','Home','End',' '].includes(event.key))return;
  allowScrollSave=true;
  if(event.defaultPrevented||event.target.closest('dialog,[popover],#note-panel,#reader-conversation'))return;
  if(event.key!==' '||!event.target.closest('button,summary,a'))closeReading?.followLocation();
});
let scrollFrame=false;listen(document,'scroll',()=>{if(scrollReflowAnchor?.y!==scrollY)scrollReflowAnchor=null;if(scrollFrame)return;scrollFrame=true;requestAnimationFrame(()=>{scrollFrame=false;closeReading?.onScroll();syncFlowChapter();extendReadingFlow();if(!$('paragraph-tools').hidden)positionTools();if(allowScrollSave)persist();});},{passive:true});
async function reconcileProgress(useRemote,event){
  if(typeof locatorRuntime!=='undefined'&&locatorRuntime.recover(useRemote,event))return;
  if(book.reading?.offlineFallback||typeof readerOffline!=='undefined'&&readerOffline.isOffline()){announceUi(book.reading?.offlineFallback?'offline.chapterMissing':'offline.needsNetwork');return;}
  if(recordsImportBusy)return;
  const navigationCurrent=readingNavigation.begin(),recordsGeneration=recordsImportGeneration,current=()=>navigationCurrent()&&recordsGeneration===recordsImportGeneration&&!recordsImportBusy,trigger=event?.currentTarget,focus=trackActionFocus(document,trigger);
  const buttons=[$('progress-use-remote'),$('progress-keep-here')];buttons.forEach(b=>b.disabled=true);restoringProgress=true;progressSequence++;progressAutosave.cancel();
  try{
    const fresh=await api('/api/records');let position=resolveReadingPosition(book,fresh.position);focus.stop();if(!current())return;
    if(useRemote&&!position&&fresh.position&&typeof locatorRuntime!=='undefined'){const fallback=locatorRuntime.remoteFallback(fresh.position);if(fallback)position=fallback;}
    let local=null;try{local=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
    if(local?.pending){const durable=positionRecovery.retain({bookId:book.bookId,local,remote:fresh.position});refreshPositionRecovery();if(!durable){recordsPositionUnresolved=true;$('progress-notice').hidden=false;throw Error('Position recovery is not durable');}}
    if(useRemote){
      if(!position)throw Error('较新的位置暂时无法对应原文，请继续读这里。');
      await readingBook.ensure(position.chapterId);if(!current())return;
    }
    let latest=null;try{latest=JSON.parse(localStorage.getItem(progressKey)||'null');}catch{}
    if(latest?.pending&&JSON.stringify(latest)!==JSON.stringify(local)){positionRecovery.retain({bookId:book.bookId,local:latest,remote:fresh.position});refreshPositionRecovery();recordsPositionUnresolved=true;$('progress-notice').hidden=false;throw Error('The local reading position changed');}
    progressAutosave.cancel();progressSync.adopt(fresh.position?.revision||0);recordsPositionUnresolved=false;
    if(useRemote){
      lookup=null;closePanel();dismissTools();records=fresh;if(position.layer&&position.layer!=='original'&&position.targetLanguage)setTranslationTarget(position.targetLanguage);Object.assign(state,{chapterId:position.chapterId},openingReadingPreferences(position,{sourceOnly:chineseOriginalOnly(book)}));overrides={};selectedId=null;renderChapter();restoreAnchor(position);dispatchReaderEvent('reader:jump',{passageId:position.passageId});
      progressActivity.restore(position,{force:true});cachePosition({...position,contentVersion:book.contentVersion,chapterLabel:resumeSummary(book,position)?.label,pending:false});allowScrollSave=false;announceUi(READER_UI+'positionReturned');
    }else{
      restoringProgress=false;
      progressActivity.interact(event);
      persist();
      announceUi(READER_UI+'positionKept');
    }
    $('progress-notice').hidden=true;
  }catch(error){if(current())announceUi(READER_UI+'progressConflict');}finally{restoringProgress=false;buttons.forEach(b=>b.disabled=false);if(current())focus.restore($('progress-notice').hidden?document.getElementById(anchor()?.passageId)||$('book-page'):trigger);}
}
listen($('progress-use-remote'),'click',event=>{if(locatorRuntime.recover(true,event))return;reconcileProgress(true,event);});listen($('progress-keep-here'),'click',event=>{if(locatorRuntime.recover(false,event))return;reconcileProgress(false,event);});
const toolsResizeObserver=new ResizeObserver(()=>{if(!$('paragraph-tools').hidden)positionTools();});toolsResizeObserver.observe($('paragraph-tools'));
listen(document,'reader:layout',queueReadingFlow);for(const dialog of document.querySelectorAll('dialog'))listen(dialog,'close',queueReadingFlow);
listen(window,'resize',()=>{queueReadingFlow();if(!$('note-panel').hidden)mountPanel();if(!$('paragraph-tools').hidden)positionTools();});
listen($('retry-load'),'click',async event=>{const focus=trackActionFocus(document,event.currentTarget);$('load-error').hidden=true;$('loading').hidden=false;await boot();focus.restore($('load-error').hidden?$('book-page'):$('retry-load'));});
function refreshTranslatedTitles(){
  if(!book)return;
  refreshBookPresentation();contents.refreshLabels();chapterEntry.refresh();
}
const translationLayout=()=>({
  root:chapterText, page:$('book-page'), paged:pagination.translationGeometry(), top:readingThreshold(),
  lastChapterId:flow?.renderedIds.at(-1)||state.chapterId,
  ensure:id=>readingBook.ensure(id), measure:chapter=>buildChapter(chapter,{measure:true}),
  canPaint:()=> $('note-panel').hidden&&$('paragraph-tools').hidden&&!getSelection()?.toString(),
  fill:node=>fillPassage(node,paragraphMap.get(node.dataset.id)), reflow:()=>reflowAnchor(true,true),
  restore:place=>{pagination.sync();restoreAnchor(place);dispatchReaderEvent('reader:layout');},
  invalidate:()=>flow?.invalidatePrepared(), refreshTranslatedTitles
});
function getPageShareIntent(position){
  if(selectedExcerpt&&!$('paragraph-tools').hidden){
    validateExcerpt(book,selectedExcerpt);
    return selectedExcerpt;
  }
  const passage=paragraphMap.get(position?.passageId);
  if(!passage)return null;
  const view=passageView(passage);
  const translationHidden=state.mode==='parallel'&&state.parallelStyle==='reveal'&&!revealedTranslations.has(passage.id+':'+view.variant);
  const language=activeTranslationTarget==='zh'&&passage.kind!=='source_heading'?visibleQuoteLanguage(passage,{...view,translationHidden}):'en';
  const snapshot=paragraphSnapshot(book,passage,passage.chapterId,language,view.variant);
  const part=snapshot.parts[0];
  if(part.end>4000){
    part.text=part.text.slice(0,4000).replace(/[\uD800-\uDBFF]$/u,'');
    part.end=part.text.length;
  }
  return snapshot;
}
window.marginaliaReader={translationLayout,modeTranslationPassage:id=>paragraphMap.get(id),applyTranslationRun,formatChapterTitle:readingChapterTitle,getPageShareIntent,canOpenBookGift:()=>!!selectedBookId,openBookGift:bookActions.openGift,announceShareStatus:announceUi,getShareIntent:whole=>{if(!whole&&selectedExcerpt)return structuredClone(selectedExcerpt);const p=paragraphMap.get(selectedId);return paragraphSnapshot(book,p,p.chapterId,selectedExcerpt?.parts[0]?.language||selectedQuoteLanguage||(state.mode==='en'?'en':'zh'),selectedExcerpt?.parts[0]?.variant||state.variant);},getOwner:()=>readerOwner()||'guest',getBook:()=>book,captureLayout:()=>{const active=readingNavigation?.capture()||(()=>false),epoch=readerEpoch,chapter=state.chapterId;return ()=>!readerDisposed&&readerEpoch===epoch&&state.chapterId===chapter&&active();},restoreLayoutAnchor:a=>{if(a&&document.getElementById(a.passageId)){restoreAnchor(a);persist();}},closeNotes:()=>{if(!$('note-panel').hidden)closePanel();},retryPositionSave:()=>{if(recordsUnavailable||recordsPositionUnresolved||progressSync.paused)return Promise.resolve(null);progressAutosave.cancel();const position=captureProgress();if(!position?.observedAt)return Promise.resolve(null);cachePosition({...position,pending:true});return saveCurrentProgress(position);},getPositionSaveState:()=>positionSaveState(latestPositionAttempt,confirmedPosition||records?.position,{durable:latestPositionDurable,unresolved:recordsPositionUnresolved||progressSync.paused}),getPersonalRecords:()=>records,areRecordsAvailable:()=>!recordsUnavailable,getState:()=>({...state,translationTarget:activeTranslationTarget}),getAudioSelection,getNarrationSelection:()=>narrationSelection.snapshot(activeTranslationTarget,getAudioSelection,selectionKind==='excerpt'),getExcerpt:()=>selectedExcerpt?structuredClone(selectedExcerpt):null,isQuoteVisible:snapshot=>readingChatExcerptIsVisible(snapshot,part=>{const prose=proseForPart(part);return prose?{text:prose.textContent,visible:!!prose.getClientRects().length}:null;}),getChapterId:()=>state.chapterId,isPassageVisible:id=>{const node=document.getElementById(id);return !!node&&(pagination.active?!!pagination.visibleRect(node):node.getBoundingClientRect().bottom>0&&node.getBoundingClientRect().top<innerHeight);},getSelectedId:()=>selectedId,isSelectionActive:()=>!$('paragraph-tools').hidden||!$('note-panel').hidden,getAnchor:()=>{const base=anchor();if(!base)return null;const a={...base,chapterId:paragraphMap.get(base.passageId)?.chapterId||state.chapterId};if(records?.locatorPositions===true){const exact=locatorRuntime.visible(a);if(exact)return exact;}return a;},restoreAnchor:a=>{if(a&&document.getElementById(a.passageId)){readingNavigation.invalidate();restoreAnchor(a);persist();}},ensurePassages:async ids=>{for(const id of new Set(ids.map(id=>paragraphMap.get(id)?.chapterId).filter(Boolean)))await readingBook.ensure(id);},getLookup:()=>lookup,saveListeningPosition:detail=>locatorRuntime.saveListening(detail),goToPassage:async(id,{validate,preserveSelection,lookup:destination,anchor,part,readingEvent}={})=>{
 const selection=selectedId,p=paragraphMap.get(id);if(!p)return false;
 const reason=destination?.layer==='original'?'lookup-original':anchor&&anchor===lookup?.origin?'lookup-return':undefined;
 const event={passageId:id,reason},target=destination||anchor||readingEvent?{passageId:id,lookup:destination,anchor,part,readingEvent,event}:id;
 if(!await changeChapter(p.chapterId,target,{validate}))return false;
 if(preserveSelection)selectedId=selection;
 dispatchReaderEvent('reader:jump',event);return true;
},dismissTools};
let translationRepaintPending=false;
function refreshTranslationLayers(){
 if(!translationRepaintPending||!$('note-panel').hidden||!$('paragraph-tools').hidden||getSelection()?.toString())return;
 translationRepaintPending=false;
 updateText();
}
listen(document,'reader:selection-end',()=>queueMicrotask(refreshTranslationLayers));
listen(document,'selectionchange',()=>queueMicrotask(refreshTranslationLayers));
function setTranslationTarget(target){
 const changed=activeTranslationTarget!==target;
 if(changed)locatorRuntime.targetSwitch(anchor?.(),target);
 if(changed&&narrationSelection.current)dismissTools();
 activeTranslationTarget=target;
 for(const choice of $('view-mode').options)choice.disabled=false;
 label($('view-mode').querySelector('[value="zh"]'),'translation.run.view');
 label($('translation-settings').querySelector('label'),'translation.run.style');
 label($('view-mode').querySelector('[value="parallel"]'),READER_UI+'sourceAndTranslation');
 settingsUI.sync();
 if(changed){refreshTranslatedTitles();dispatchReaderEvent('reader:translation-target');}
}
function applyTranslationRun({bookId,contentVersion,targetLanguage,pairs=[],reveal,activate=true},mergePairs){
 if(book?.bookId!==bookId||book.contentVersion!==contentVersion)return;
 const targetChanged=activate&&activeTranslationTarget!==targetLanguage;
 if(reveal){state.mode='parallel';overrides={};dismissTools();}
 if(targetChanged||reveal)setTranslationTarget(targetLanguage);
 const changed=pairs.length&&mergePairs(book,paragraphMap,targetLanguage,pairs);
 if(changed||targetChanged||reveal){translationRepaintPending=true;refreshTranslationLayers();}
}
listen(document,'reader:translation',e=>{
 const {id,targetLanguage='zh',translations}=e.detail,p=paragraphMap.get(id);
 if(!p)return;
 const raw=book.sections.flatMap(s=>s.paragraphs).find(x=>x.id===id);
 if(targetLanguage==='zh'){p.translations=translations;if(raw)raw.translations=translations;}
 else{p.translationsByLanguage={...p.translationsByLanguage,[targetLanguage]:translations};if(raw)raw.translationsByLanguage=p.translationsByLanguage;}
 const reveal=e.detail.reveal!==false&&selectedId===id;
 if(reveal){state.mode='parallel';if(activeTranslationTarget!==targetLanguage)setTranslationTarget(targetLanguage);}
 if(document.getElementById(id))updateText();
 announceUi(reveal?'translation.savedNotice':'translation.backgroundSaved');
});
const liveListening=typeof window.SpeechSynthesisUtterance==='function'&&window.speechSynthesis&&mountReaderLiveListening({document,window,getReader:()=>window.marginaliaReader,announce,getUiLocale,onUiLocaleChange,t,uiHref,fetchShelf:readerFetch,
  getPassage:id=>paragraphMap.get(id),getViewport:()=>pagination.active?$('reading-pages').getBoundingClientRect():{top:readingThreshold()},
  getStart:()=>({caret:listeningCaret,excerpt:$('paragraph-tools').hidden?null:selectedExcerpt,textSelection:selectionKind==='excerpt'}),
  getProse:proseForPart,revealPart:part=>{if(!revealPart(part))return false;persist();return true;},
  navigate:(part,lookup,validate)=>changeChapter(part.chapterId,{passageId:part.passageId,part,lookup},{validate}),
});
if(liveListening)listenerDisposers.push(()=>liveListening.dispose());
const readerConversation=mountReaderConversation({bookId:selectedBookId,request:readerFetch,session:readerSession,getReader:()=>window.marginaliaReader,root:$('reader-conversation'),integration:readerTools.chatIntegration,openLogin:()=>readerDock?.openLogin()??false,announce});
readerTools.setChat(readerConversation);
void import('./reader-dock.mjs').then(async module=>{if(readerDisposed)return;const ready=await module.loadReaderDockStyles(document);if(readerDisposed)return;if(!ready){readerTools.toolbar.reveal(false);return;}readerDock=module.mountReaderDock({document,immersion,translate:t,conversation:readerConversation,prepareReading:dismissTools,closeNotes:closePanel,getSession:()=>readerSession,getLoginReturn:()=>new URL(readerLoginUrl({bookId:selectedBookId,passageId:window.marginaliaReader.isSelectionActive()?selectedId:anchor()?.passageId,action:'chat',ui:getUiLinkLocale()}),location.origin).searchParams.get('next'),onSettings:openReaderSettings,onListen:()=>readerTools.toolbar.conceal({restoreFocus:false}),onLayout:()=>readerConversation?.surface?.().position?.layout?.(),labels:()=>({ariaDescription:t('squirrel.drag.description'),title:t('squirrel.title')})});}).catch(()=>{if(!readerDisposed)readerTools.toolbar.reveal(false);});
$('quote-to-ai').hidden=typeof readerConversation?.quoteSelection!=='function';
boot().then(async()=>{
  if(readerDisposed)return;
  const {mountSessionActivity}=await import('./auth-session-activity.mjs');
  if(readerDisposed)return;
  const activity=mountSessionActivity({getOwner:()=>!readerDisposed&&!readerOffline.isOffline()?readerSession?.user?.id:null});
  listenerDisposers.push(()=>activity.dispose());
}).catch(()=>{});

listen(document,'reader:record-saved',e=>{const {type,record}=e.detail||{},field=type==='comment'?'comments':type==='question'?'questions':null;if(!field||!record||record.origin!=='user'||!paragraphMap.has(record.passageId)||record.bookId!==book?.bookId||record.contentVersion!==book?.contentVersion)return;if(!records[field].some(r=>r.id===record.id))records[field].push(record);if(!$('note-panel').hidden)renderPanel();dispatchReaderEvent('reader:records-updated');});
listen(document,'reader:milestone-saved',e=>{const record=e.detail?.record;if(!record||record.origin!=='user'||record.bookId!==book?.bookId||record.contentVersion!==book?.contentVersion)return;records.readingMilestones??=[];if(!records.readingMilestones.some(m=>m.id===record.id))records.readingMilestones.push(record);dispatchReaderEvent('reader:records-updated');});

function disposeReader(){if(readerDisposed)return;readerDisposed=true;reflections?.clear();readerObservability.dispose();ownerSubscribers.clear();for(const off of listenerDisposers)off();listenerDisposers.length=0;toolsResizeObserver.disconnect();readerEpoch++;loadGeneration++;progressAutosave.cancel();clearTimeout(excerptTimer);clearTimeout(flowIdle);offLocale();unbindShell();localeControls?.unmount();ownedLabels.clear();ownedLoginLinks.clear();bookLabels.clear();for(const owner of [parallelSettings,selectionOriginal,arrival,accountSurface,contents,chapterEntry,bookInfo,bookActions,readerDock,readerConversation,personalRecordsUI,highlights,settingsUI,settingsDefaults,closeReading,pagination,immersion,readerTools]){if(owner?.unmount)owner.unmount();else owner?.dispose?.();}}
listen(document,'visibilitychange',()=>{if(document.hidden)progressAutosave.flush();});
listen(window,'pagehide',event=>{progressAutosave.flush();if(!event.persisted)disposeReader();});
listen(document,'reader:session-changed',()=>{
  try{for(const subscriber of [...ownerSubscribers]){if(!ownerSubscribers.has(subscriber))continue;try{subscriber();}catch(error){globalThis.reportError?.(error);}}}
  finally{disposeReader();}
});

import {mountReaderAnswerSpeech} from './reader-answer-speech.mjs';
import {alignChatHistoryRow,captureChatHistoryScroll,chatHistoryNearBottom,fitChatViewport,restoreChatHistoryScroll} from './reader-chat-workspace.mjs';
import {creditActionLabel} from './credit-labels.mjs';
import {t,getUiLocale,onUiLocaleChange,uiHref,bindUi,createUiMessage,uiReady} from './ui-locale.mjs';
import {createLibraryChatState,CHAT_TEXT_LIMIT,chatFailureUncertain} from './library-chat-state.mjs';
import {readChatScope} from './reading-chat-scope.mjs';
import {trackActionFocus} from './action-focus.mjs';
import {normalizeReadingChatQuote} from './reading-chat-quote.mjs';
import {LIBRARY_CHAT_ID} from './library-chat-context.mjs';
import {bookCoverLabel} from './book-cover-ui.mjs';
import {chapterDisplayTitle,catalogEditorialCopy} from './book-presentation.mjs';

// GET-184: explicit owning-component labels for the injected AI trigger.
export const CHAT_TEXT={get trigger(){return t('chat.entry');},get triggerLabel(){return t('open');}};


const node=(tag,className,text)=>{const element=document.createElement(tag);if(className)element.className=className;if(text!==undefined)element.textContent=text;return element;};
const button=(text,className='library-chat-button')=>{const element=node('button',className,text);element.type='button';return element;};
const bookTitle=book=>bookCoverLabel(book,getUiLocale()).title||t('bk');
const chapterTitle=value=>typeof value==='string'?value:value?.zh||value?.en||t('currentPosition');
const readUrl=(bookId,passageId,ref={})=>'/read?book='+encodeURIComponent(bookId)+(passageId?'&passage='+encodeURIComponent(passageId):'')+(ref.contentVersion?'&contentVersion='+encodeURIComponent(ref.contentVersion):'')+(['original','literal','interpretive'].includes(ref.layer)?'&layer='+ref.layer:'');
const draftKey=(owner,book)=>'marginalia:chat-draft:'+encodeURIComponent(owner)+':'+encodeURIComponent(book);
const draftRecordKey=(owner,book)=>draftKey(owner,book)+':v2';
const quoteHeadKey=(owner,book)=>'marginalia:chat-quote:'+encodeURIComponent(owner)+':'+encodeURIComponent(book);
const quoteAckKey=(owner,book,revision)=>'marginalia:chat-quote-ack:'+encodeURIComponent(owner)+':'+encodeURIComponent(book)+':'+encodeURIComponent(revision);
const pendingKey=(owner,book)=>'marginalia:chat-pending:'+encodeURIComponent(owner)+':'+encodeURIComponent(book);
const frozenRequest=view=>view.pending?.payload||(view.retry?.uncertain?view.retry.payload:null);
const boundedLabel=quote=>quote?.purpose==='character-evidence'?'reader.character.evidenceScope':quote?.purpose?'chat.scope.recap':'chat.scope.selection';
export const chatRetryMatchesDraft=view=>{
 const old=view.retry?.payload;if(!old)return false;if(view.retry.uncertain)return true;
 return view.draft.trim()===old.text&&view.data?.context?.passageId===old.passageId&&view.data?.contentVersion===old.contentVersion&&JSON.stringify(view.quote??null)===JSON.stringify(old.quote??null)&&(view.data?.scope?.revision??0)===(old.scopeRevision??0);
};

export function mountLibraryChat({root,api,getSession,getBooks,getOwner,openAuth,accountDefault=false,getCurrentBook=()=>null,getCurrentPassage=()=>null,onNavigateToPassage=null,externalLauncher=null,positionLauncher=null,onViewChange=()=>{},dismissOnOutside=()=>true,uploadController=null,mountUpload=null,uploadOptions=null,uploadPlacement='inline',loadUpload=()=>import('./chat-book-upload.mjs'),renderMarkdown=null,loadMarkdown=()=>import('./library-chat-markdown.mjs')}){
  let markdownRenderer=renderMarkdown,decorations=renderMarkdown?.decorations,markdownLoad=null;
  const ensureMarkdown=()=>markdownRenderer&&decorations?Promise.resolve():markdownLoad||(markdownLoad=loadMarkdown().then(module=>{if(!disposed){markdownRenderer??=module.renderChatMarkdown;decorations=module.renderChatMarkdown.decorations;if(!decorations)throw Error('Missing chat presentation');}}).finally(()=>{markdownLoad=null;}));
  const state=createLibraryChatState({readQuoteHead:(owner,book)=>JSON.parse(localStorage.getItem(quoteHeadKey(owner,book))||'null'),writeQuoteHead:(owner,book,head)=>localStorage.setItem(quoteHeadKey(owner,book),JSON.stringify(head)),readQuoteAck:(owner,book,revision)=>JSON.parse(localStorage.getItem(quoteAckKey(owner,book,revision))||'null'),writeQuoteAck:(owner,book,revision,ack)=>localStorage.setItem(quoteAckKey(owner,book,revision),JSON.stringify(ack)),readDraft:(owner,book)=>JSON.parse(localStorage.getItem(draftRecordKey(owner,book))||'null')??localStorage.getItem(draftKey(owner,book))??'',writeDraft:(owner,book,draft)=>localStorage.setItem(draftRecordKey(owner,book),JSON.stringify(draft)),readPending:(owner,book)=>JSON.parse(localStorage.getItem(pendingKey(owner,book))||'null'),writePending:(owner,book,record)=>{if(record)localStorage.setItem(pendingKey(owner,book),JSON.stringify(record));else localStorage.removeItem(pendingKey(owner,book));}});
  // Owned UI text nodes carry explicit data-ui message ids and are relabeled
  // by the shared runtime binding; cached createUiMessage descriptors cover
  // parameterized/status chrome. A language commit never calls render(), never
  // mutates state or drafts, never touches input values/IME/focus, never
  // schedules work and never rerenders source or answer markdown.
  const ui=(tag,cls,id)=>{const n=node(tag,cls);n.setAttribute('data-ui',id);n.textContent=t(id);return n;};
  const uiAttr=(n,attr,id)=>{n.setAttribute('data-ui-'+attr,id);n.setAttribute(attr,t(id));return n;};
  const sourceHref=(link,target)=>{link.href=uiHref(target);link.setAttribute('data-ui-owned-href',target);links.add(link);return link;};
  const links=new Set(),rowPaints=new Map(),bookOptions=new Map();
  let reflections,identityBook=null,contextBook=null,contextItem=null;
  let disposed=false,currentView=state.view(),followedQuote=null,restingComposer=null;
  const listeners=[];
  const listen=(target,type,fn,options)=>{const owned=event=>{if(!disposed)return fn(event);};target.addEventListener(type,owned,options);listeners.push(()=>target.removeEventListener(type,owned,options));};
  const live=(target,type,fn)=>target.addEventListener(type,event=>{if(!disposed)return fn(event);});
  const unbind=bindUi(root);
  let singleQuoteEntry=false,viewOpen=false,opener=null,focusAfterClose=null,owner=null,selectedBook=null,requestedPassage=null,pollTimer=null,pollCount=0,pollStarted=0,loadInFlight=null,composing=false,focusComposer=false,historySignature='',contextSignature='',booksSignature='',targetMessageId=null;
  root.classList.add('library-chat-dialog');root.setAttribute('aria-labelledby','library-chat-title');
  root.setAttribute('aria-modal','false');
  const frame=node('div','library-chat-frame'),header=node('header','library-chat-header');
  const heading=node('div','library-chat-heading'),title=ui('h2','','dg');title.id='library-chat-title';
  const bookRow=node('div','library-chat-book-row'),bookLabel=ui('label','sr-only','rd'),chooser=node('select','library-chat-book-choice');chooser.id='library-chat-book';bookLabel.htmlFor=chooser.id;uiAttr(chooser,'aria-label','chat.chooseBook');const singleBookTitle=node('p','library-chat-book-title');bookRow.append(bookLabel,chooser,singleBookTitle);heading.append(title,bookRow);
  const menu=node('details','library-chat-menu'),menuSummary=node('summary','','···');uiAttr(menuSummary,'aria-label','moreActions');const menuItems=node('div','library-chat-menu-items');menu.append(menuSummary,menuItems);
  const closeButton=ui('button','library-chat-close','chat.back');closeButton.type='button';uiAttr(closeButton,'aria-label',accountDefault?'chat.backLibrary':'reader.shell.returnReading');uiAttr(closeButton,'title',accountDefault?'chat.backLibrary':'reader.shell.returnReading');header.append(closeButton,heading,menu);
  const speech=!accountDefault&&root.id==='reader-conversation'?mountReaderAnswerSpeech({window,document,getUiLocale,listen,
    button:ui('button','library-chat-text-button listen-answer','liveListening.answer'),header,menu,getView:()=>state.view(),
    onError:()=>statusMsg.set('liveListening.unavailable',null,true)}):null;
  // GET-184: the default launcher is the monochrome Leafhour mark — no cartoon
  // character and therefore no character-motion hooks. An optional external
  // launcher configuration skips generated launcher DOM, cartoon motion, drag
  // positioning and launcher ARIA ownership entirely; the shared reading pill
  // is never handed to this mutable launcher implementation.
  let launcher=null,trigger=null,characterPosition=null;
  if(externalLauncher){
    trigger=ui('button','library-chat-trigger','chat.entry');trigger.type='button';uiAttr(trigger,'aria-label','open');trigger.setAttribute('aria-haspopup','dialog');trigger.setAttribute('aria-controls',root.id);trigger.setAttribute('aria-expanded','false');
    externalLauncher.triggerHost?.append(trigger);
    characterPosition=externalLauncher.position||null;
  }else{
    launcher=button('','library-chat-launcher');uiAttr(launcher,'aria-label','open');launcher.setAttribute('aria-controls',root.id);launcher.setAttribute('aria-expanded','false');uiAttr(launcher,'title','dg');
    root.after(launcher);
    characterPosition=positionLauncher?positionLauncher(launcher):null;
  }
  const returnFocus=preferred=>{if(preferred?.()===true)return;if(externalLauncher){externalLauncher.focusReturn?externalLauncher.focusReturn():trigger?.focus({preventScroll:true});return;}if(opener?.isConnected&&!opener.hidden)opener.focus();else launcher.focus();};
  const legacyOpener=document.getElementById('library-chat-open');if(legacyOpener)legacyOpener.hidden=true;
  const context=node('details','library-chat-context'),contextSummary=node('summary'),contextLabel=node('span'),contextChapter=node('span','library-chat-context-chapter'),contextHint=node('span','library-chat-context-hint');
  contextLabel.append(ui('span','','chat.location'),contextChapter);contextSummary.append(contextLabel,contextHint);const contextBody=node('div','library-chat-context-body');context.append(contextSummary,contextBody);
  const messages=node('div','library-chat-messages');messages.setAttribute('role','log');uiAttr(messages,'aria-label','title');messages.setAttribute('aria-live','polite');messages.setAttribute('aria-relevant','additions text');
  const statusBar=node('div','library-chat-status-row'),status=node('p','library-chat-status');status.id='library-chat-status';status.setAttribute('role','status');const refreshButton=button('','library-chat-text-button');let billingLink=null;statusBar.append(status,refreshButton);
  const scopeRow=node('div','library-chat-scope-row'),scopeLabel=ui('label','','scope.allowed'),scopeChoice=node('select','library-chat-scope-choice');scopeChoice.id='library-chat-scope';scopeLabel.htmlFor=scopeChoice.id;
  for(const [value,id]of [['book','scope.currentBook'],['library','scope.library']]){const option=ui('option','',id);option.value=value;scopeChoice.append(option);}scopeRow.append(scopeLabel,scopeChoice);
  const form=node('form','library-chat-composer'),inputLabel=ui('label','sr-only','placeholder'),input=node('textarea');input.id='library-chat-input';inputLabel.htmlFor=input.id;input.rows=2;uiAttr(input,'placeholder','h.cmp');input.setAttribute('aria-describedby','library-chat-status library-chat-count');
  const quoteChip=node('div','library-chat-quote-chip'),quoteMeta=node('p','library-chat-quote-meta'),quoteText=node('blockquote','library-chat-quote-text'),quoteRemove=button('×','library-chat-quote-remove'),quoteStale=ui('p','library-chat-quote-stale','chat.quote.stale'),quoteLocal=ui('p','library-chat-quote-stale','chat.quote.localOnly');uiAttr(quoteRemove,'aria-label','chat.quote.remove');uiAttr(quoteRemove,'title','chat.quote.remove');quoteRemove.type='button';quoteChip.hidden=true;quoteChip.append(quoteMeta,quoteText,quoteRemove,quoteStale,quoteLocal);let quoteSignature='';
  const composerBottom=node('div','library-chat-composer-bottom'),count=node('span','library-chat-count');count.id='library-chat-count';const scopeIndicator=button('','library-chat-scope-indicator');uiAttr(scopeIndicator,'aria-label','chat.scope.change');const composerActions=node('div','library-chat-composer-actions'),price=node('span','library-chat-price'),stopButton=ui('button','library-chat-stop','st'),sendButton=node('button','library-chat-send','↑');sendButton.type='submit';composerActions.append(price,stopButton,sendButton);composerBottom.append(scopeIndicator,count,composerActions);form.append(quoteChip,inputLabel,input,composerBottom);
  const onboardingHost=node('section','preference-onboarding');onboardingHost.hidden=true;
  const uploadHost=node('div','chat-book-tasks');uploadHost.hidden=true;
  const footer=node('div','library-chat-footer'),hint=node('p','library-chat-hint');hint.id='library-chat-hint';
  const exportButton=ui('button','library-chat-text-button','export'),menuHint=node('p','library-chat-menu-hint');
  const preferenceConsent=node('label','library-chat-preference-consent'),preferenceCheckbox=node('input');preferenceCheckbox.type='checkbox';preferenceCheckbox.id='chat-preference-consent';preferenceConsent.append(preferenceCheckbox,ui('span','','memory.allowTurn'));
  const peopleConsent=node('label','library-chat-preference-consent'),peopleCheckbox=node('input');peopleCheckbox.type='checkbox';peopleCheckbox.id='chat-people-consent';peopleConsent.append(peopleCheckbox,ui('span','','chat.people.allowTurn'));
  const settings=node('details','library-chat-settings'),settingsSummary=ui('summary','','chat.settings'),explanation=node('details','library-chat-explanation'),explanationSummary=ui('summary','','chat.dataScope'),companionHost=node('section','library-chat-companion-settings');
  explanation.append(explanationSummary,hint,menuHint);settings.append(settingsSummary,scopeRow,preferenceConsent,peopleConsent,companionHost,explanation);menuItems.append(context,settings,exportButton);
  const latestButton=ui('button','library-chat-latest','chat.latest');latestButton.type='button';latestButton.hidden=true;
  frame.append(header,onboardingHost,...(uploadPlacement==='menu'?[]:[uploadHost]),messages,latestButton,statusBar,form,footer);root.replaceChildren(frame);
  const uploadHistory=uploadPlacement==='menu'?node('details','library-chat-settings library-chat-upload-history'):null;
  if(uploadHistory){uploadHistory.hidden=true;uploadHistory.append(ui('summary','','bookUpload.tasks'),uploadHost);menuItems.append(uploadHistory);}
  // Composed scope hints repaint from cached state on business renders and on
  // language commits alike; the wording itself lives in the catalogues.
  function paintHint(){
    const view=currentView,shown=frozenRequest(view)||view,scope=confirmedScope(view);if(shown.selectionOnly){hint.textContent=t(boundedLabel(shown.quote));menuHint.textContent='';return;}const base=!scope||view.scopeUnconfirmed?'sc.ns':(scope.mode==='book'?'sc.p':'sc.w');
    hint.textContent=[t(base),t('sc.mod'),...(view.retry?.uncertain?[t('sc.pn')]:[])].join(' ');menuHint.textContent=view.pending?t('sn'):t('sc.chg');
  }
  // Parameterized/status chrome keeps stable cached descriptors.
  const statusMsg=createUiMessage((text,error)=>{status.textContent=text;status.classList.toggle('has-error',!!error);if(error)restingComposer?.wake();statusBar.hidden=!text||!error&&root.classList.contains('is-reading-reply');});
  const countMsg=createUiMessage(text=>{count.textContent=text;});

  const signedIn=()=>!!getSession()?.user;
  const confirmedScope=view=>{if(!view.data?.scope)return null;try{return readChatScope(view.data.scope);}catch{return null;}};
  const activeOwner=()=>signedIn()?String(getOwner()||getSession().user.id):null;
  const uploadEnabled=!!uploadController||!!uploadOptions;
  let uploadView=null,uploadEpoch=0;
  const uploadAttach=uploadEnabled?ui('button','chat-book-attach','chat.importBook'):null;if(uploadAttach){uploadAttach.type='button';uiAttr(uploadAttach,'aria-label','nav.bring');uiAttr(uploadAttach,'title','nav.bring');uploadAttach.disabled=true;menuItems.insertBefore(uploadAttach,exportButton);}
  const handoffAuth=message=>{close({focus:false});openAuth(message);};
  const uploadConfig=()=>({root,attachment:uploadAttach,host:uploadHost,actionsHost:composerActions,controller:uploadController,api,getOwner:activeOwner,getSession,signedIn,openAuth:handoffAuth,...uploadOptions,onSelect:bookId=>{if(choose(bookId)){render();void load();}}});
  if(uploadController&&mountUpload)uploadView=mountUpload(uploadConfig());
  if(uploadHistory&&uploadController){let known=new Set(uploadController.tasks().map(task=>task.id));listeners.push(uploadController.subscribe(tasks=>{uploadHistory.hidden=!tasks.length;if(root.open&&tasks.some(task=>!known.has(task.id)&&task.stage==='receiving')){menu.open=true;uploadHistory.open=true;}known=new Set(tasks.map(task=>task.id));}));}
  function addUpload(file){
    if(disposed||!uploadEnabled)return null;
    if(uploadView)return uploadView.add(file);
    const epoch=uploadEpoch;
    return loadUpload().then(module=>{if(disposed||epoch!==uploadEpoch||owner!==activeOwner())return null;uploadView=uploadView||module.mountChatBookUpload(uploadConfig());return uploadView.add(file);}).catch(()=>null);
  }
  if(uploadEnabled){listen(root,'drop',event=>{if(!uploadView&&event.dataTransfer?.files?.length){event.preventDefault();void addUpload(event.dataTransfer.files[0]);}});listen(root,'dragover',event=>{if(!uploadView)event.preventDefault();});}

  const books=()=>uploadView?.books?.(getBooks())||(Array.isArray(getBooks())?getBooks():[]);
  const currentBookId=()=>{const current=getCurrentBook();return typeof current==='string'?current:current?.bookId;};
  const accountChat=()=>selectedBook===LIBRARY_CHAT_ID;
  const chatEndpoint=(bookId=selectedBook)=>bookId===LIBRARY_CHAT_ID?'/api/library/chat':'/api/library/books/'+encodeURIComponent(bookId)+'/chat';
  const isMarginalNote=()=>!accountDefault&&root.classList.contains('reader-chat-workspace');
  function paintComposer(view){
    const visible=signedIn()&&(!!selectedBook||uploadEnabled);
    if(!restingComposer&&decorations)restingComposer=decorations.mountRestingComposer({root,frame,form,footer,input,status,statusBar,node,ui,listen,isMarginalNote:()=>isMarginalNote()&&root.classList.contains('is-reader-chat-mobile'),getView:()=>currentView,hasScope:()=>!!confirmedScope(currentView),isComposing:()=>composing,onStop:stop,onLayout:()=>{fitViewport();updateLatest();}});
    if(restingComposer)restingComposer.paint(view,visible);else{form.hidden=!visible;footer.hidden=!visible;}
  }
  function restComposer(){restingComposer?.rest();}
  listen(document,'reader:chat-layout',()=>{if(root.open){fitViewport();paintComposer(state.view());}});
  function clearPoll(){if(pollTimer)clearTimeout(pollTimer);pollTimer=null;}
  function syncOwner(){
    const next=activeOwner();if(next===owner)return false;reflections?.clear();speech?.stop();forgetFollowedQuote();restingComposer?.reset();
    preferenceCheckbox.checked=false;peopleCheckbox.checked=false;uploadEpoch++;(uploadView?.controller||uploadController)?.syncOwner();owner=next;clearPoll();loadInFlight=null;pollCount=0;pollStarted=0;requestedPassage=null;historySignature='';selectedBook=!accountDefault&&books().some(book=>book.bookId===currentBookId())?currentBookId():LIBRARY_CHAT_ID;
    state.reset();state.setContext(owner,selectedBook);requestedPassage=state.view().retry?.payload.passageId||state.view().quote?.parts[0].passageId||null;input.value='';context.open=false;return true;
  }
  function isCurrent(captured){if(disposed)return false;if(captured===activeOwner()&&captured===owner)return true;syncOwner();render();return false;}
  function routeBack(){const b=ui('button','library-chat-button','bts');live(b,'click',()=>{close();const shelf=document.getElementById('library-view');if(shelf&&!shelf.hidden)shelf.scrollIntoView({block:'start'});else location.assign(uiHref('/library'));});return b;}
  function finishSourceNavigation(){close();}
  const navigateSource=(bookId,passageId,reference,trigger)=>reference?.contentVersion||reference?.layer?onNavigateToPassage?.(bookId,passageId,reference,trigger):onNavigateToPassage?.(bookId,passageId);
  function sourceLink(id,passageId,bookId=selectedBook,reference){const link=ui('a','library-chat-source-link',id);sourceHref(link,readUrl(bookId,passageId,reference));live(link,'click',event=>{if(event.button>0||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;if(bookId===currentBookId()&&navigateSource(bookId,passageId,reference,link)===true){event.preventDefault();finishSourceNavigation();}});return link;}
  function renderContext(view,quote){
    const item=accountChat()?null:view.data?.context;contextItem=item;contextBook=identityBook;paintContextChapter();context.hidden=!item||!!quote;const signature=JSON.stringify([owner,selectedBook,item]);if(signature===contextSignature)return;contextSignature=signature;
    if(!item){contextBody.replaceChildren();return;}
    decorations.renderContext({item,contextBody,sourceLink,node,ui,uiAttr,live});
  }
  function paintContextChapter(){
    const literal=chapterTitle(contextItem?.chapterTitle),chapters=contextBook?.chapterIndex||contextBook?.chapters||[];
    const chapter=catalogEditorialCopy(contextBook,'en')&&contextItem?.chapterId&&Array.isArray(chapters)?chapters.find(value=>value.id===contextItem.chapterId&&value.titleAttribution==='editorial_navigation'&&literal===chapterTitle(value.title)):null;
    const value=chapter?chapterDisplayTitle(contextBook,chapter,getUiLocale()):literal;if(contextChapter.textContent!==value)contextChapter.textContent=value;
  }
  function paintBookLabels(){
    for(const [option,book] of bookOptions){const value=bookTitle(book);if(option.textContent!==value)option.textContent=value;}
    const value=accountChat()?t('chat.companion'):bookTitle(identityBook);if(singleBookTitle.textContent!==value)singleBookTitle.textContent=value;
  }
  function emptyState(headingId,bodyId){const empty=node('section','library-chat-empty');empty.append(node('span','library-chat-empty-rule'),ui('h3','',headingId));if(bodyId)empty.append(ui('p','',bodyId));return empty;}
  const turnNodes=new Map(),latestTurns=new WeakMap();
  const paintFor=(row,fn)=>{let paints=rowPaints.get(row);if(!paints)rowPaints.set(row,paints=[]);paints.push(fn);fn();};
  function showEmpty(element){turnNodes.clear();rowPaints.clear();messages.replaceChildren(...(element?[element]:[]));}
  const renderActivity=(parent,turn,completed,ownerRow=parent)=>decorations.renderActivity({parent,turn,completed,ownerRow,node,ui,t,paintFor,createUiMessage});
  function updateActivity(row,turn,view){
    latestTurns.set(row,turn);
    const status=[...row.children].find(child=>child.className.includes('library-chat-turn-status'));
    if(status)status.textContent=decorations.pendingText(turn,view,t);
    decorations.updatePrefix(row,turn,node,isMarginalNote(),view.pending?.id===turn.id);
  }
  const renderRecommendations=(parent,answer)=>decorations.renderRecommendations({parent,answer,node,ui,sourceHref});
  function renderMessages(view,available){
    const sourceVersion=isMarginalNote()&&selectedBook===currentBookId()?identityBook?.contentVersion:null;
    const signature=JSON.stringify([owner,selectedBook,sourceVersion,view.data?'ready':view.phase,view.turns,view.pending?.status,view.retry,view.data?.scope?.mode,signedIn(),available.length]);
    if(signature===historySignature){decorations?.refreshExcerpts?.(messages,identityBook);return;}
    historySignature=signature;
    const scroll=captureChatHistoryScroll(messages,turnNodes,root.open);
    if(!signedIn()){
      const empty=emptyState('prompt','h.sign');const login=ui('button','library-chat-send','sts');live(login,'click',()=>handoffAuth());empty.append(login);showEmpty(empty);return;
    }
    if(!selectedBook){const empty=emptyState(uploadEnabled?'portal.empty.bringFirst':'pickBook',uploadEnabled?'portal.empty.uploadHelp':'h.nb');empty.append(routeBack());showEmpty(empty);return;}
    if(view.phase==='loading'&&!view.data&&!view.turns.length){
      if(isMarginalNote()){showEmpty();return;}
      const empty=emptyState('turningTo','s.load');empty.classList.add('is-loading');showEmpty(empty);return;
    }
    if(view.phase==='error'&&!view.data&&!view.turns.length){showEmpty(emptyState('pageNotOpen','r.h'));return;}
    const displayTurns=[...view.turns];if(view.retry?.uncertain&&!displayTurns.some(turn=>turn.id===view.retry.payload.id))displayTurns.push({...view.retry.payload,origin:'user',status:'running',answer:null});
    if(!displayTurns.length){
      if(isMarginalNote()){showEmpty();return;}
      const wide=confirmedScope(view)?.mode==='library',empty=emptyState(accountChat()?'chat.greeting':wide?'h.bk':'ex.fu',accountChat()?'chat.greetingBody':wide?'h.ch':null);
      if(accountChat()){const identity=node('span','library-chat-identity');identity.setAttribute('aria-hidden','true');empty.insertBefore(identity,empty.children[0]);showEmpty(empty);return;}
      const suggestions=node('div','library-chat-suggestions');
      for(const id of ['ex.f','ex.c',wide?'ex.r':'ex.a']){
        // A new explicit click writes the CURRENT localized suggestion text;
        // already-entered drafts are never rewritten by a language change.
        const suggestion=ui('button','library-chat-suggestion',id);suggestion.disabled=!!view.pending;
        live(suggestion,'click',()=>{if(disposed)return;state.setDraft(t(id));render();input.focus();});
        suggestions.append(suggestion);
      }
      empty.append(suggestions);showEmpty(empty);return;
    }
    const desired=[],nextNodes=new Map();let completedAnswer=null;
    for(const turn of displayTurns){
      const key=JSON.stringify([owner,selectedBook,turn.id]),rowSignature=JSON.stringify([turn,sourceVersion,turn.status==='running'?view.pending?.status:null,turn.status==='running'&&view.retry?.payload.id===turn.id?view.retry:null]);
      const cached=turnNodes.get(key);if(cached?.signature===rowSignature){const retry=[...cached.node.children].find(n=>n.className.split(' ').includes('library-chat-retry'));if(retry)retry.disabled=!!view.pending||!!view.retry?.uncertain;desired.push(cached.node);nextNodes.set(key,cached);continue;}
      if(cached?.node&&turn.status==='running'&&cached.status==='running'){updateActivity(cached.node,turn,view);desired.push(cached.node);nextNodes.set(key,{...cached,signature:rowSignature});continue;}
      const row=node('article','library-chat-turn');row.setAttribute('data-message-id',turn.id);if(turn.kind!=='companion'){const question=node('div','library-chat-question');question.append(ui('p','library-chat-attribution','mq'));if(turn.quote)decorations.renderSelectedSnapshot({quote:turn.quote,question,node,ui,sourceLink,marginal:isMarginalNote()});question.append(node('p','library-chat-text',turn.text));row.append(question);}
      if(turn.answer?.summary){
        const answer=node('div','library-chat-answer'),answerHeading=node('div','library-chat-answer-heading'+(isMarginalNote()?' sr-only':'')),copy=ui('button','library-chat-text-button library-chat-copy','cp');const answerText=markdownRenderer(document,turn.answer.summary,{plainExcerpts:!!turn.quote?.purpose,sourceBook:identityBook,excerptLink:ref=>sourceLink('reader.character.source',ref.passageId,ref.bookId,ref),sourceRefs:turn.answer.sourceRefs||[],onInternalLinkCreated:(link,url,ref)=>sourceHref(link,ref?readUrl(ref.bookId,ref.passageId,ref):url),onInternalLink:(event,ref)=>{if(disposed)return;if(ref&&ref.bookId===currentBookId()&&!event.metaKey&&!event.ctrlKey&&!event.shiftKey&&!event.altKey&&!(event.button>0)&&navigateSource(ref.bookId,ref.passageId,ref,event.currentTarget)===true){event.preventDefault();finishSourceNavigation();}}});uiAttr(copy,'aria-label','copyAnswer');live(copy,'click',()=>decorations.copyAnswer({text:turn.answer.summary,element:answerText,control:copy,answer,isDisposed:()=>disposed,t}));answerHeading.append(turn.kind==='companion'?ui('p','library-chat-attribution','cm'):node('p','library-chat-attribution','AI'));answer.append(answerHeading,answerText);

        decorations.renderEvidence({parent:answer,turn,node,ui,t,sourceLink,createUiMessage,paintFor,ownerRow:row,bookId:selectedBook,sourceVersion,navigateSource,live});renderRecommendations(answer,turn.answer);answer.append(copy);
        // The account conversation itself has no book. Only a single
        // unambiguous cited book can supply that scope for a reflection.
        const citedId=turn.answer.sourceRefs?.[0]?.bookId;
        const sourceBook=identityBook||(citedId&&turn.answer.sourceRefs.every(ref=>ref.bookId===citedId)&&available.find(book=>book.bookId===citedId));
        if(sourceBook?.contentVersion&&turn.status==='completed'){
          const mark=ui('button','library-chat-text-button library-chat-reflect','reflection.mark'),captured=owner;
          mark.type='button';
          live(mark,'mousedown',event=>event.preventDefault());
          live(mark,'click',async()=>{
            const selection=document.getSelection?.();
            const excerpt=selection&&!selection.isCollapsed&&answerText.contains(selection.anchorNode)&&answerText.contains(selection.focusNode)?selection.toString().trim():'';
            try{
              const module=await import('./reading-reflections.mjs');
              if(!isCurrent(captured)||!mark.isConnected)return;
              reflections??=module.mountReflections({document,api,getAccount:()=>getSession()?.user?.id,getBooks:books,getTitle:bookTitle,onNotice:(id,error)=>statusMsg.set(id,null,error)});
              const saved=await reflections.capture(module.answerReflection(turn,sourceBook,excerpt));
              if(isCurrent(captured)&&saved&&mark.isConnected)mark.textContent=t('reflection.marked');
            }catch{if(isCurrent(captured))statusMsg.set('reflection.failed',null,true);}
          });
          answer.append(mark);
        }
        decorations.addAnswerFold({answer,heading:answerHeading,copy,summary:turn.answer.summary,ui,live,t,marginal:isMarginalNote()});row.append(answer);if(cached?.status==='running'&&turn.status==='completed')completedAnswer=answer;
      }else{
        const pending=node('p','library-chat-turn-status');latestTurns.set(row,turn);paintFor(row,()=>{pending.textContent=decorations.pendingText(latestTurns.get(row),currentView,t);});
        if(turn.status==='running')pending.classList.add('is-pending');row.append(pending);
        if(turn.status==='failed'){
          const edit=ui('button','library-chat-text-button library-chat-retry',turn.failureCode==='no_character_evidence'?'chat.editQuestion':'chat.editRetry');edit.type='button';edit.disabled=!!view.pending||!!view.retry?.uncertain;
          live(edit,'click',()=>{const now=state.view();if(now.pending||now.retry?.uncertain)return;if(turn.selectionOnly&&!controls.quote(turn.quote,{selectionOnly:true})){statusMsg.set('chat.quote.changed',true);return;}state.setDraft(turn.text);render();input.focus();});row.append(edit);
        }renderActivity(row,turn,turn.status!=='running');if(turn.status==='running')decorations.updatePrefix(row,turn,node,isMarginalNote(),view.pending?.id===turn.id);
      }
      decorations.renderGeneratedImage(row,turn,node);
      desired.push(row);nextNodes.set(key,{signature:rowSignature,node:row,status:turn.status});
    }
    // Leave unchanged nodes in place, retaining text selection and open references.
    const retained=new Set(desired);for(const child of [...messages.children])if(!retained.has(child))child.remove();for(const key of [...rowPaints.keys()])if(!retained.has(key))rowPaints.delete(key);
    desired.forEach((row,index)=>{if(messages.children[index]!==row)messages.insertBefore(row,messages.children[index]||null);});
    turnNodes.clear();for(const [key,value] of nextNodes)turnNodes.set(key,value);
    restoreChatHistoryScroll(messages,nextNodes,scroll,root.open&&completedAnswer);
    updateLatest();
  }
  function updateLatest(){latestButton.hidden=!root.open||chatHistoryNearBottom(messages);}
  for(const event of ['wheel','touchmove','keydown'])listen(messages,event,e=>{if(event!=='keydown'||['ArrowUp','ArrowDown','PageUp','PageDown','Home','End'].includes(e.key))restComposer();});
  listen(messages,'pointerdown',event=>{if(!event.target.closest?.('button,a,summary,input,textarea,select'))restComposer();});listen(messages,'scroll',updateLatest);listen(latestButton,'click',()=>{messages.scrollTop=messages.scrollHeight;updateLatest();});
  listen(scopeIndicator,'click',()=>{menu.open=true;settings.open=true;scopeChoice.focus();});
  if(uploadAttach)listen(uploadAttach,'click',()=>{menu.open=false;});
  function forgetFollowedQuote(){followedQuote=null;}
  function applyFollowedQuote(){
    const next=followedQuote;if(!next||!root.open)return;
    if(next.owner!==owner||next.bookId!==selectedBook){forgetFollowedQuote();return;}
    const view=state.view();if(!view.canChangeQuote)return;
    followedQuote=null;if(view.selectionOnly||JSON.stringify(view.quote)===next.signature)return;
    if(!state.setQuote(next.quote))return;
    if(requestedPassage!==next.quote.parts[0].passageId)loadInFlight=null;requestedPassage=next.quote.parts[0].passageId;
    queueMicrotask(()=>{if(!disposed&&root.open&&owner===next.owner&&selectedBook===next.bookId&&requestedPassage===next.quote.parts[0].passageId&&JSON.stringify(state.view().quote)===next.signature)void load();});
  }
  function render(){
    applyFollowedQuote();
    const view=currentView=state.view(),inFlight=frozenRequest(view),{quote,selectionOnly}=inFlight||view;
    speech?.render(view);
    singleQuoteEntry=!!view.data&&selectionOnly&&quote?.parts.length===1&&!view.turns.length&&!view.pending&&!view.retry?.uncertain;
    title.setAttribute('data-ui',accountChat()?'chat.companion':'dg');title.textContent=t(accountChat()?'chat.companion':'dg');const list=books(),visibleDraft=view.pending?'':inFlight?.text??view.draft;if(input.value!==visibleDraft)input.value=visibleDraft;
    const listSignature=JSON.stringify(list.map(book=>[book.bookId,book.visibility,book.title,book.author]));if(listSignature!==booksSignature){booksSignature=listSignature;bookOptions.clear();const companion=ui('option','','chat.noBook');companion.value=LIBRARY_CHAT_ID;chooser.replaceChildren(companion,...list.map(book=>{const option=node('option','',bookTitle(book));option.value=book.bookId;bookOptions.set(option,book);return option;}));}identityBook=list.find(book=>book.bookId===selectedBook)||null;chooser.value=selectedBook||'';chooser.hidden=!accountDefault&&list.length<2;singleBookTitle.hidden=!chooser.hidden;paintBookLabels();chooser.disabled=!!view.pending||!!view.retry?.uncertain||!!view.scopePending;bookRow.hidden=!signedIn()||!selectedBook;
    const scopeHidden=selectionOnly||accountChat();
    const characterEvidence=quote?.purpose==='character-evidence';
    quoteChip.hidden=!quote&&!selectionOnly;
    quoteChip.classList.toggle('is-character-evidence',characterEvidence);
    const nextQuoteSignature=JSON.stringify(quote);
    if(nextQuoteSignature!==quoteSignature){quoteSignature=nextQuoteSignature;quoteText.textContent=quote?.parts.map(part=>part.text).join('\n\n')||'';}
    quoteRemove.hidden=!quote;quoteRemove.disabled=!view.canChangeQuote;
    quoteStale.hidden=!!inFlight||!view.quoteStale&&(!!quote||!selectionOnly);
    const quoteNotice=quote?'chat.quote.stale':'chat.quote.selectionRequired';
    quoteStale.setAttribute('data-ui',quoteNotice);quoteStale.textContent=t(quoteNotice);quoteLocal.hidden=!!inFlight||!view.quoteLocalOnly;
    if(quote){
      quoteMeta.replaceChildren(ui('span','',characterEvidence?boundedLabel(quote):({original:'lo',literal:'ll',interpretive:'li'})[quote.parts[0].layer]));
      if(quote.parts.some(part=>part.translationStatus==='draft'))quoteMeta.append(' · ',ui('span','','ds'));
      if(selectionOnly&&!characterEvidence)quoteMeta.append(' · ',ui('span','',boundedLabel(quote)));
    }else quoteMeta.replaceChildren(ui('span','','chat.scope.selection'));
    renderContext(view,quote);renderMessages(view,list);if(targetMessageId){const target=[...messages.children].find(n=>n.getAttribute('data-message-id')===targetMessageId);if(target){alignChatHistoryRow(messages,target);targetMessageId=null;}}paintComposer(view);
    input.style.setProperty('height','auto');input.style.setProperty('height',Math.min(128,Math.max(36,input.scrollHeight||36))+'px');
    const length=visibleDraft.length;count.classList.toggle('is-over-limit',length>CHAT_TEXT_LIMIT);input.setAttribute('aria-invalid',String(length>CHAT_TEXT_LIMIT));
    if(length>=1800)countMsg.set(length>CHAT_TEXT_LIMIT?'chat.count.over':'chat.count.left',{count:length>CHAT_TEXT_LIMIT?length-CHAT_TEXT_LIMIT:CHAT_TEXT_LIMIT-length});else countMsg.clear();
    peopleConsent.hidden=scopeHidden||confirmedScope(view)?.mode!=='library';peopleCheckbox.disabled=peopleConsent.hidden||!!view.pending||!!view.retry?.uncertain||!!view.scopePending;if(peopleConsent.hidden)peopleCheckbox.checked=false;
    preferenceConsent.hidden=scopeHidden;preferenceCheckbox.disabled=preferenceConsent.hidden||!!view.pending||!!view.retry?.uncertain||!!view.scopePending;if(preferenceConsent.hidden)preferenceCheckbox.checked=false;
    input.disabled=!selectedBook||!!view.pending||!!view.retry?.uncertain;sendButton.disabled=!view.canSend||!confirmedScope(view);
    price.hidden=getSession()?.billing?.enabled!==true;price.textContent=price.hidden?'':creditActionLabel('conversation',getUiLocale());
    const retrying=chatRetryMatchesDraft(view);sendButton.textContent=retrying?'↻':'↑';uiAttr(sendButton,'aria-label',view.retry?.uncertain?'cont':retrying?'ta':'sd');
    if(launcher){launcher.classList.toggle('is-waiting',!!view.pending);uiAttr(launcher,'aria-label',root.open?'close':view.pending?'op':'open');}
    stopButton.hidden=!view.pending;stopButton.disabled=view.pending?.status==='stopping';
    const readerLoading=isMarginalNote()&&view.phase==='loading';
    const passiveLoad=readerLoading&&!view.loadError&&!view.pending&&!view.retry?.uncertain;
    statusBar.classList.toggle('is-loading',passiveLoad);
    refreshButton.hidden=passiveLoad||!signedIn()||!selectedBook||(!view.loadError&&!view.retry?.uncertain&&!view.pending&&!view.scopeUnconfirmed&&!!confirmedScope(view)&&view.data?.available!==false);refreshButton.disabled=!!loadInFlight||view.pending?.status==='stopping';refreshButton.setAttribute('data-ui',view.pending||view.retry?.uncertain?'a.prog':'a.rel');refreshButton.textContent=t(refreshButton.getAttribute('data-ui'));exportButton.hidden=!view.turns.length;contextHint.setAttribute('data-ui',context.open?'x.cl':'x.op');contextHint.textContent=t(contextHint.getAttribute('data-ui'));
    const scope=confirmedScope(view);uiAttr(input,'placeholder',accountChat()?'chat.askAnything':selectionOnly?(quote?.purpose==='character-evidence'?'reader.character.askPlaceholder':'reader.selection.explainPrompt'):scope?.mode==='library'?'h.bk':'h.cmp');scopeChoice.value=view.scopePending?.mode||scope?.mode||'book';scopeChoice.disabled=scopeHidden||!scope||view.phase!=='ready'||!!view.scopePending||view.scopeUnconfirmed||!!view.pending||!!view.retry?.uncertain;scopeRow.hidden=scopeHidden;scopeIndicator.hidden=scopeHidden||readerLoading&&!scope;
    const scopeId=view.scopeUnconfirmed||!scope?'s.scope':scope.mode==='library'?'scope.library':'scope.currentBook';scopeIndicator.setAttribute('data-ui',scopeId);scopeIndicator.textContent=t(scopeId);scopeIndicator.disabled=scopeChoice.disabled;
    paintHint();
    const shortfall=view.notice?.id==='credit.funds';
    if(decorations)billingLink=decorations.updateBillingLink(billingLink,shortfall&&!price.hidden,statusBar,ui,sourceHref);
    if(!signedIn()||!selectedBook)statusMsg.clear();
    else if(view.pending)statusMsg.set(view.pending.status==='stopping'?'s.stop':'s.bg');
    else if(view.loadError)statusMsg.set(view.loadError.id,view.loadError.params,true);
    else if(view.notice&&!(view.notice.id==='cs.noAnswer'&&view.turns.at(-1)?.status==='failed'))statusMsg.set(view.notice.id,view.notice.params,shortfall);
    else if(view.data?.available===false)statusMsg.set('s.un');
    else if(view.phase==='loading')statusMsg.set('s.load');
    else if(!confirmedScope(view))statusMsg.set('s.scope');
    else statusMsg.clear();
    fitViewport();
    if(focusComposer&&root.open&&!input.disabled){focusComposer=false;restingComposer?.wake();input.focus({preventScroll:true});}
  }
  function schedulePoll(){
    clearPoll();if(disposed||!state.view().pending||!root.open)return;if(!pollStarted)pollStarted=Date.now();if(Date.now()-pollStarted>=90000)return;
    pollTimer=setTimeout(()=>{pollTimer=null;pollCount++;load({poll:true});},Math.min(1500+pollCount*400,5000));
  }
  async function load({poll=false}={}){
    if(disposed)return;syncOwner();if(disposed||!signedIn()||!selectedBook){render();return;}if(loadInFlight)return loadInFlight;
    const wasPending=!!state.view().pending,captured=owner,ticket=state.beginLoad({passageId:requestedPassage}),bookId=selectedBook,passageId=requestedPassage;
    const promise=(async()=>{
      try{const [data]=await Promise.all([Promise.resolve().then(()=>{if(!isCurrent(captured))return null;return api(chatEndpoint(bookId)+(bookId!==LIBRARY_CHAT_ID&&passageId?'?passageId='+encodeURIComponent(passageId):''));}),ensureMarkdown()]);if(!isCurrent(captured))return;if(state.resolveLoad(ticket,data)){if(!requestedPassage)requestedPassage=data.context?.passageId||null;if(wasPending&&!state.view().pending)root.dispatchEvent(new Event('reading-preferences-changed'));}}
      catch(error){if(isCurrent(captured))state.rejectLoad(ticket,error);}
      finally{if(loadInFlight===promise)loadInFlight=null;if(isCurrent(captured)){render();if(state.view().pending&&(poll||root.open))schedulePoll();}}
    })();loadInFlight=promise;render();return promise;
  }
  function recoverActiveConversation(){
    if(!root.open||loadInFlight||document.visibilityState==='hidden'||window.navigator?.onLine===false)return;
    const {pending,retry,loadError}=state.view();
    if(pending?.status==='stopping'||(!pending&&!retry?.uncertain&&!loadError))return;
    clearPoll();
    void load();
  }
  let sending=null;
  async function send(){
    if(disposed||syncOwner()||!confirmedScope(state.view())){render();return;}const request=state.beginSend({preferenceWrites:preferenceCheckbox.checked,peopleWrites:peopleCheckbox.checked});if(!request)return;speech?.begin(request.payload.id);restingComposer?.rest();preferenceCheckbox.checked=false;peopleCheckbox.checked=false;root.dispatchEvent(new Event('reading-chat-send'));clearPoll();pollCount=0;pollStarted=Date.now();const captured=owner,bookId=selectedBook;render();messages.scrollTop=messages.scrollHeight;void load({poll:true});
    const entry={id:request.payload.id,payload:request.payload,controller:new AbortController(),dispatched:getSession()?.billing?.enabled!==true};sending=entry;
    try{const turn=await api(chatEndpoint(bookId),request.payload,{signal:entry.controller.signal,onDispatch:()=>{entry.dispatched=true;},onProgress:value=>{if(isCurrent(captured)&&state.resolveProgress(request.ticket,value))render();}});if(isCurrent(captured)&&state.resolveSend(request.ticket,turn)){render();schedulePoll();if(turn.status!=='running')root.dispatchEvent(new Event('reading-preferences-changed'));}}
    catch(error){if(!isCurrent(captured))return;const uncertain=chatFailureUncertain(error);if(state.rejectSend(request.ticket,error,{uncertain})){render();if(uncertain||error.status===412)await load();}}
    finally{if(sending===entry)sending=null;if(isCurrent(captured)){render();schedulePoll();}}
  }
  async function saveScope(){
    if(disposed||syncOwner()||accountChat()){render();return;}const request=state.beginScopeChange(scopeChoice.value);if(!request){render();return;}
    const captured=owner,bookId=selectedBook,focus=trackActionFocus(document,scopeChoice);render();
    try{const scope=await api('/api/library/books/'+encodeURIComponent(bookId)+'/chat/scope',request.payload);if(isCurrent(captured)&&bookId===selectedBook&&!state.resolveScopeChange(request.ticket,scope))await load();}
    catch(error){if(isCurrent(captured)&&bookId===selectedBook&&state.rejectScopeChange(request.ticket,error))await load();}
    finally{if(isCurrent(captured)&&bookId===selectedBook){render();if(root.open)focus.restore(!scopeChoice.disabled?scopeChoice:!input.disabled?input:closeButton);else focus.stop();}else focus.stop();}
  }
  async function stop(event){
    if(disposed)return;const ticket=state.beginCancel();if(!ticket)return;const focus=trackActionFocus(document,event?.currentTarget||stopButton);clearPoll();const captured=owner,bookId=selectedBook;render();
    try{const entry=sending?.id===ticket.id?sending:null;if(entry&&!entry.dispatched){entry.controller.abort();state.resolveCancel(ticket,{...entry.payload,status:'cancelled',answer:null});return;}const turn=await api(chatEndpoint(bookId)+'/'+encodeURIComponent(ticket.id)+'/cancel',{});if(isCurrent(captured))state.resolveCancel(ticket,turn);}
    catch(error){if(isCurrent(captured)){state.rejectCancel(ticket,error);render();await load();}}
    finally{if(isCurrent(captured)){render();if(root.open)focus.restore(!input.disabled&&!form.hidden?input:stopButton.hidden?refreshButton.hidden?closeButton:refreshButton:stopButton);else focus.stop();}else focus.stop();}
  }
  function close({focus=true}={}){if(disposed||!viewOpen)return;speech?.stop();const preferred=focusAfterClose;focusAfterClose=null;forgetFollowedQuote();viewOpen=false;clearPoll();focusComposer=false;menu.open=false;if(root.open)root.close();onViewChange(false);trigger?.setAttribute('aria-expanded','false');if(launcher){launcher.setAttribute('aria-expanded','false');uiAttr(launcher,'aria-label',state.view().pending?'op':'open');}if(focus)returnFocus(preferred);}
  function choose(bookId,passageId=null){if(state.view().pending||state.view().retry?.uncertain||state.view().scopePending)return false;forgetFollowedQuote();clearPoll();loadInFlight=null;pollCount=0;pollStarted=0;selectedBook=bookId;requestedPassage=passageId;historySignature='';context.open=false;state.setContext(owner,selectedBook);requestedPassage=state.view().retry?.payload.passageId||state.view().quote?.parts[0].passageId||requestedPassage;return true;}
  async function exportChat(){
    const view=state.view(),captured=owner,bookId=selectedBook;if(!view.turns.length)return;let data;
    try{data=bookId===LIBRARY_CHAT_ID?await api('/api/library/chat/export'):{kind:'marginalia-book-chat',schemaVersion:1,exportedAt:new Date().toISOString(),bookId,title:view.data?.title,contentVersion:view.data?.contentVersion,turns:view.turns.map(({partial,...turn})=>turn)};}catch{if(isCurrent(captured))statusMsg.set('cs.loadFailed',null,true);return;}
    if(!isCurrent(captured)||bookId!==selectedBook)return;
    const url=URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json;charset=utf-8'})),link=node('a');link.href=url;link.download='Leafhour-对话-'+selectedBook+'.json';link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
  }
  listen(launcher||trigger,'click',()=>root.open?close():controls.open());
  function escape(event){
    if(event.key!=='Escape'||!root.open||event.defaultPrevented||event.isComposing||composing)return;
    const modal=event.target?.closest?.('dialog:modal');if(modal&&modal!==root)return;
    event.preventDefault();event.stopPropagation();
    const visible=n=>{if(n.hidden)return false;for(let parent=n.parentElement;parent&&parent!==root;parent=parent.parentElement)if(parent.hidden||parent.tagName==='DETAILS'&&!parent.open)return false;return true;};
    const opened=[...root.querySelectorAll('details')].filter(n=>n.open&&visible(n)&&(!menu.open||menu.contains(n))),focused=opened.filter(n=>n.contains(document.activeElement));
    const nested=focused.find(n=>!focused.some(other=>other!==n&&n.contains(other)))||opened.at(-1);
    if(nested){nested.open=false;(nested.querySelector('summary')||menuSummary).focus();return;}close();
  }
  listen(root,'keydown',escape);listen(launcher||trigger,'keydown',escape);
  listen(document,'keydown',event=>{if(!dismissOnOutside()&&!root.contains(event.target)&&(launcher||trigger)!==event.target&&!document.querySelector('dialog[open]:not(.library-chat-dialog),[popover][data-popover-open]'))escape(event);},true);
  // Capture survives stopped bubbling. A complete primary gesture owns its
  // origin; pointer exit, cancelled gestures and inside drags never dismiss.
  let gesture=null,openingRevision=0;
  const inside=target=>!!target&&(root.contains(target)||(launcher||trigger)?.contains(target));
  listen(document,'pointerdown',event=>{gesture={id:event.pointerId,inside:inside(event.target),revision:openingRevision,cancelled:event.button!==0||event.isPrimary===false};},true);
  listen(document,'pointercancel',event=>{if(gesture&&gesture.id===event.pointerId)gesture.cancelled=true;},true);
  listen(document,'click',event=>{
    const previous=gesture;gesture=null;
    if(!root.open||event.button>0)return;
    if(menu.open&&!menu.contains(event.target)){menu.open=false;settings.open=false;explanation.open=false;}
    const keyboard=event.detail===0;
    if(dismissOnOutside()&&!inside(event.target)&&(keyboard||!previous||!previous.inside&&!previous.cancelled&&previous.revision===openingRevision))close({focus:false});
  },true);
  function fitViewport(){fitChatViewport({window,document,root,frame,form,input,singleQuoteEntry});}
  if(window.visualViewport){listen(window.visualViewport,'resize',fitViewport);listen(window.visualViewport,'scroll',fitViewport);}fitViewport();
  if(window.addEventListener)listen(window,'online',recoverActiveConversation);
  listen(document,'visibilitychange',recoverActiveConversation);
  listen(input,'focus',()=>{restingComposer?.wake();fitViewport();});
  listen(closeButton,'click',close);listen(root,'cancel',event=>{event.preventDefault();close();});listen(root,'close',()=>{if(root.open||!viewOpen)return;speech?.stop();forgetFollowedQuote();viewOpen=false;clearPoll();onViewChange(false);trigger?.setAttribute('aria-expanded','false');returnFocus();});
  listen(scopeChoice,'change',saveScope);
  listen(chooser,'change',()=>{if(choose(chooser.value)){render();load();}});listen(context,'toggle',()=>{contextHint.setAttribute('data-ui',context.open?'x.cl':'x.op');contextHint.textContent=t(contextHint.getAttribute('data-ui'));});
  listen(quoteRemove,'click',()=>{forgetFollowedQuote();if(state.setQuote(null)){render();input.focus();}});
  listen(input,'input',()=>{state.setDraft(input.value);render();});listen(input,'compositionstart',()=>{composing=true;});listen(input,'compositionend',()=>{composing=false;});listen(input,'keydown',event=>{if(event.key==='Enter'&&!event.shiftKey&&!event.isComposing&&!composing&&event.keyCode!==229){event.preventDefault();send();}});
  listen(form,'submit',event=>{event.preventDefault();if(!composing)send();});listen(stopButton,'click',stop);listen(refreshButton,'click',async()=>{const focus=trackActionFocus(document,refreshButton),captured=owner,bookId=selectedBook;pollCount=0;try{await load();}finally{if(root.open&&captured===owner&&bookId===selectedBook)focus.restore(!refreshButton.hidden&&!refreshButton.disabled?refreshButton:!input.disabled&&!form.hidden?input:closeButton);else focus.stop();}});listen(exportButton,'click',()=>{exportChat();menu.open=false;menuSummary.focus();});
  function updateLabels(){
    if(disposed)return;
    paintBookLabels();paintContextChapter();
    if(trigger){trigger.textContent=CHAT_TEXT.trigger;uiAttr(trigger,'aria-label','open');}
    for(const paints of rowPaints.values())for(const paint of paints)paint();
    for(const link of [...links]){if(link.isConnected===false){links.delete(link);continue;}link.href=uiHref(link.getAttribute('data-ui-owned-href')||'');}
    price.hidden=getSession()?.billing?.enabled!==true;price.textContent=price.hidden?'':creditActionLabel('conversation',getUiLocale());
    paintHint();statusMsg.refresh();countMsg.refresh();
  }
  const offLocale=onUiLocaleChange(updateLabels);void uiReady.then(()=>{if(!disposed){bindUi(root);updateLabels();}});
  const controls={
    open({bookId,passageId,messageId,draft,focus=true,focusOnClose,focusComposerForMessage=true}={}){
      if(disposed)return;
      openingRevision++;
      if(externalLauncher?.onOpen?.()===false)return;
      targetMessageId=messageId||null;root.dispatchEvent(new Event('reading-chat-open'));
      syncOwner();if(uploadEnabled)void addUpload();const view=state.view(),canFollow=!view.draft&&!view.quote&&!view.pending&&!view.retry?.uncertain&&!view.scopePending;
      const candidate=bookId||(!accountDefault&&canFollow?currentBookId():null)||selectedBook||LIBRARY_CHAT_ID,valid=candidate===LIBRARY_CHAT_ID||books().some(book=>book.bookId===candidate)?candidate:LIBRARY_CHAT_ID;
      const currentPassage=valid===LIBRARY_CHAT_ID?null:canFollow?(passageId||getCurrentPassage()||null):requestedPassage;
      if(!view.pending&&!view.retry?.uncertain&&(selectedBook!==valid||canFollow&&currentPassage!==requestedPassage))choose(valid,currentPassage);
      if(typeof draft==='string'&&draft.length<=2000&&!state.view().draft&&!state.view().pending&&!state.view().retry?.uncertain)state.setDraft(draft);
      if(!root.open){viewOpen=true;opener=document.activeElement;focusAfterClose=typeof focusOnClose==='function'?focusOnClose:null;root.show();onViewChange(true);if(focus)closeButton.focus({preventScroll:true});else(opener===document.body?document.getElementById('book-page')||opener:opener)?.focus?.({preventScroll:true});}(launcher||trigger)?.setAttribute('aria-expanded','true');focusComposer=!!messageId&&focusComposerForMessage;render();pollCount=0;load();
    },
    quote(value,{draft,selectionOnly,beforeOpen,focusOnClose}={}){
      if(disposed||syncOwner()||!signedIn()||value?.bookId!==selectedBook||!state.setQuote(value,{selectionOnly}))return false;
      beforeOpen?.();forgetFollowedQuote();
      if(requestedPassage!==value.parts[0].passageId)loadInFlight=null;requestedPassage=value.parts[0].passageId;controls.open({bookId:selectedBook,passageId:requestedPassage,draft,focusOnClose});focusComposer=true;render();return true;
    },
    followQuote(value){
      if(disposed||!root.open||syncOwner()||!signedIn()||value?.bookId!==selectedBook)return false;
      let quote;try{quote=normalizeReadingChatQuote(value);}catch{return false;}
      const signature=JSON.stringify(quote),view=state.view();
      if(view.selectionOnly)return false;
      if(view.canChangeQuote&&JSON.stringify(view.quote)===signature){forgetFollowedQuote();return true;}
      if(followedQuote?.signature===signature&&followedQuote.owner===owner)return true;
      focusComposer=false;followedQuote={owner,bookId:selectedBook,quote,signature};render();return true;
    },
    upload:addUpload,
    surface:()=>({launcher,trigger,header,root,onboardingHost,preferenceHost:menuItems,companionPreferenceHost:companionHost,motion:null,position:characterPosition}),
    refresh:()=>root.open?load():Promise.resolve(),
    close,
    reset(){if(disposed)return;reflections?.clear();speech?.stop();forgetFollowedQuote();clearPoll();loadInFlight=null;pollCount=0;pollStarted=0;owner=null;selectedBook=null;requestedPassage=null;historySignature='';state.reset();input.value='';context.open=false;render();},
    update(){if(disposed)return;const changed=syncOwner();if(!accountChat()&&!books().some(book=>book.bookId===selectedBook)&&!state.view().pending)choose(LIBRARY_CHAT_ID);render();if(root.open&&(changed||state.view().phase==='idle'))load();},
    updateLabels,
    dispose(){
      if(disposed)return;disposed=true;reflections?.clear();speech?.stop();forgetFollowedQuote();sending?.controller.abort();uploadEpoch++;uploadView?.dispose();offLocale();unbind();for(const off of listeners.splice(0))off();if(viewOpen){viewOpen=false;onViewChange(false);}if(root.open)root.close();launcher?.remove();trigger?.remove();characterPosition?.dispose?.();clearPoll();loadInFlight=null;rowPaints.clear();links.clear();turnNodes.clear();
    }
  };
  return controls;
}

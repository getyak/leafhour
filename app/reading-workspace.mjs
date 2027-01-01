import {bindNoteSave} from './note-drafts.mjs';
import {t,getUiLocale,onUiLocaleChange,uiHref} from './ui-locale.mjs';
import {bookCoverLabel,bookCoverSearchText} from './book-cover-ui.mjs';
import {mountReflections,noteReflection,reflectionIndex,historyOf,filterReflections,reflectionsMarkdown} from './reading-reflections.mjs';
import {mountReadingArrival} from './reading-arrival.mjs';
import {calendarMonth,shiftReadingMonth,localReadingDate} from './reading-calendar.mjs';
import {createNotebookLoader,notebookMarkdown} from './library-notebook-state.mjs';
import {READING_TIME_SOURCES,READING_TIME_SOURCE_IDS,READING_TIME_MEANING_ID} from './reading-time-policy.mjs';
import {workspaceHit,readWorkspaceView,workspaceUrl,workspaceNotes,workspaceDraftKey,workspaceDayNotes,workspaceSelection,workspaceNoteRevision,workspaceAcknowledgeDraft,workspaceVisibleSelection,workspaceDatedUnderstandings,workspaceReviewRange,workspaceRangeNotes} from './reading-workspace-state.mjs';

const endpoint='/api/library/notebook-workspace';
export function mountReadingWorkspace({root,api,getSession,getOwner,getBooks,openAuth,retryEntry,document=globalThis.document,window=globalThis.window,storage=globalThis.localStorage}){
 const timeZone=Intl.DateTimeFormat().resolvedOptions().timeZone||'UTC',today=()=>localReadingDate(timeZone);
 const labels=new Map(),rowNodes=new Map(),booksById=new Map();let disposed=false,owner=getOwner(),generation=0,loadRevision=0,notes=[],meta={revision:0,topics:[],recordStates:{},relations:[],candidates:[],capabilities:{}},summary=null,loading=false,failed=false,analysis=null,detailKey=null,detailRevision=null,undo=null,shown=100,changeQueue=Promise.resolve(),pendingChange=null;
 const initial=readWorkspaceView(window.location.search);
 let readingDetail=initial.page==='notes'&&!!initial.noteKey;
 let view={...initial,page:initial.page||'calendar',date:initial.date||today(),month:initial.month||(initial.date||today()).slice(0,7)};
 const arrivalRoot=root.querySelector('[data-reading-arrival]')||document.createElement('div');arrivalRoot.dataset.readingArrival=view.page;
 const arrival=mountReadingArrival(arrivalRoot);let arrivalPending=true,hasLoaded=false,entryFailed=false;
 let viewEpoch=crypto.randomUUID();const account=()=>getSession()?.user?.id||'guest';
 const el=(tag,cls,text)=>{const node=document.createElement(tag);if(cls)node.className=cls;if(text!==undefined)node.textContent=text;return node;};
 const mark=(node,key,params,attr)=>{const render=typeof key==='function'?key:()=>t('ws.'+key,params);labels.set(node,{render,attr});if(attr)node.setAttribute(attr,render());else node.textContent=render();return node;};
 const ui=(tag,cls,key,params)=>mark(el(tag,cls),key,params);
 const button=(key,cls='rw-link',run)=>{const b=ui('button',cls,key);b.type='button';if(run)b.addEventListener('click',run);return b;};
 const number=n=>new Intl.NumberFormat(getUiLocale()).format(n||0);
 const duration=seconds=>{const value=Number.isFinite(seconds)?Math.max(0,seconds):0;return value>=3600?t('ws.hoursMinutes',{hours:number(Math.floor(value/3600)),minutes:number(Math.floor(value%3600/60))}):value>=60?t('unit.minutes',{minutes:number(Math.floor(value/60))}):value>0?t('unit.timeLess'):t('unit.timeZero');};
 const literalTitle=note=>typeof note.title==='string'?note.title:note.title?.zh||note.title?.en||note.bookId;
 const publicBook=note=>{const book=booksById.get(note.bookId);return book?.visibility==='public'&&bookCoverSearchText(book)?book:null;};
 const title=note=>{const book=publicBook(note);return book?bookCoverLabel(book,getUiLocale()).title:literalTitle(note);};
 let reflectionRows=[],index=reflectionIndex([],{},[]),reflectionError=false;
 const later=note=>index.display.recordStates[note.key]?.understandings||[];
 let indexedNotes,indexedMeta,indexedRows;
 function refreshIndex(){
  if(indexedNotes===notes&&indexedMeta===meta&&indexedRows===reflectionRows)return;
  index=reflectionIndex(notes,meta,reflectionRows);
  indexedNotes=notes;indexedMeta=meta;indexedRows=reflectionRows;
 }
 const reflections=mountReflections({
  document,api,getAccount:()=>getSession()?.user?.id,getBooks:()=>[...booksById.values()],getTitle:title,storage,
  onNotice:(id,error)=>{if(error)message(()=>t(id),true);},
  onChange:item=>{
   reflectionRows=[item,...reflectionRows.filter(row=>row.bookId!==item.bookId||row.id!==item.id)];
   paintNotes();
  },
  linkedNote:item=>{refreshIndex();return index.linkedNote(item);},
  visitNote:note=>{resetFilters();selectNote(note.key,{push:true});}
 });
 const quoteLabel=note=>note.quoteOrigin==='original'?'original':note.quoteOrigin==='translation'?'translation':'quotation';
 const noteAliases=note=>{const book=publicBook(note);return book?bookCoverSearchText(book):'';};
 const captureBooks=()=>{const current=getBooks();booksById.clear();for(const book of current)booksById.set(book.bookId,book);return current;};
 const dateLabel=date=>new Intl.DateTimeFormat(getUiLocale(),{year:'numeric',month:'long',day:'numeric',timeZone:'UTC'}).format(new Date(date+'T12:00:00Z'));
 const timestamp=value=>Number.isFinite(Date.parse(value))?new Intl.DateTimeFormat(getUiLocale(),{year:'numeric',month:'short',day:'numeric'}).format(new Date(value)):'';
 const alive=ticket=>!disposed&&ticket.generation===generation&&ticket.owner===getOwner();
 const ticket=()=>({generation,owner:getOwner()});
 const draftKey=note=>workspaceDraftKey(account(),note.key),draftMemory=new Map(),followMemory=new Map(),volatileDrafts=new Set();
 const readDraft=note=>{const key=draftKey(note);if(draftMemory.has(key)){const d=draftMemory.get(key);return d?.contentVersion===note.contentVersion?d:null;}try{const d=JSON.parse(storage?.getItem(key)||'null');return d?.contentVersion===note.contentVersion&&typeof d.text==='string'?d:null;}catch{return null;}};
 const putDraft=(note,value)=>{const key=draftKey(note);draftMemory.set(key,value);try{if(!storage)throw Error('Storage unavailable');if(value){const encoded=JSON.stringify(value);storage.setItem(key,encoded);if(storage.getItem(key)!==encoded)throw Error('Draft not retained');}else storage.removeItem(key);volatileDrafts.delete(key);return true;}catch{volatileDrafts.add(key);return false;}};
 const followKey=note=>draftKey(note)+':followup';
 const readFollow=note=>{const key=followKey(note);if(followMemory.has(key))return followMemory.get(key);try{return storage?.getItem(key)||'';}catch{return '';}};
 const putFollow=(note,text)=>{const key=followKey(note);followMemory.set(key,text);try{if(!storage)throw Error('Storage unavailable');if(text){storage.setItem(key,text);if(storage.getItem(key)!==text)throw Error('Draft not retained');}else storage.removeItem(key);volatileDrafts.delete(key);return true;}catch{volatileDrafts.add(key);return false;}};
 const pendingKey=()=>`marginalia-workspace-operation:${account()}`;
 const storePending=()=>{try{if(pendingChange)storage?.setItem(pendingKey(),JSON.stringify(pendingChange));else storage?.removeItem(pendingKey());}catch{}};
 try{pendingChange=JSON.parse(storage?.getItem(pendingKey())||'null');}catch{}
 const viewKey=()=>`marginalia-workspace-view:${account()}:${view.page}`;
 // The first row is preselected for wide layouts. It is not a mobile navigation.
 const routeView=()=>!readingDetail&&window.matchMedia('(max-width: 760px)').matches?{...view,noteKey:''}:view;
 const persist=()=>{try{storage?.setItem(viewKey(),JSON.stringify({...routeView(),scroll:window.scrollY}));}catch{}};
 try{const saved=JSON.parse(storage?.getItem(viewKey())||'null');if(saved){if(!new URLSearchParams(window.location.search).has('note'))view.noteKey=saved.noteKey||'';view.query=typeof saved.query==='string'?saved.query.slice(0,120):'';}}catch{}
 const prune=()=>{for(const node of labels.keys())if(!root.contains(node))labels.delete(node);};
 const message=(key,error=false)=>{mark(status,key);status.classList.toggle('error',error);};
 const errorMessage=error=>message(error?.status===429?'quota':error?.status===413?'reduceScope':error?.status===409?'conflict':'error',true);
 const routeUi=()=>{const values=new URLSearchParams(window.location.search).getAll('ui');return values.length===1&&['en','zh-Hans','zh-Hant','ja'].includes(values[0])?values[0]:null;};
 function updateUrl(push=false){const url=workspaceUrl(routeView(),routeUi()),state={...(window.history.state||{}),readingWorkspace:{epoch:viewEpoch,query:view.query}};window.history[push?'pushState':'replaceState'](state,'',url);persist();if(!analysisPane.hidden){renderScope();relabel();}}
 function selectNote(key,{push=false}={}){
  if(!notes.some(n=>n.key===key))return;
  const narrow=window.matchMedia('(max-width: 760px)').matches;
  if(narrow&&!readingDetail&&view.page==='notes'){
   // Keep the list query in history, without putting the reader's words in the URL.
   view.noteKey='';updateUrl();push=true;
  }
  readingDetail=true;view.page='notes';view.noteKey=key;detailKey=null;updateUrl(push);paint();
  if(narrow){
   const title=detail.querySelector('.rw-note-title');
   if(title){title.tabIndex=-1;title.focus({preventScroll:true});detail.scrollIntoView({block:'start'});}
  }
 }
 const top=el('header','rw-heading'),copy=el('div'),heading=mark(el('h1'),()=>t(view.page==='calendar'?'ws.calendarTitle':'ws.notesTitle')),intro=mark(el('p','rw-intro'),()=>t(view.page==='calendar'?'ws.calendarIntro':'ws.notesIntro'));
 heading.tabIndex=-1;copy.append(heading,intro);const nav=el('nav','rw-nav');mark(nav,()=>t('ws.calendarTitle')+' / '+t('ws.notesTitle'),null,'aria-label');
 const calendarTab=button('calendarTitle','rw-tab',()=>switchPage('calendar')),notesTab=button('notesTitle','rw-tab',()=>switchPage('notes')),back=ui('a','rw-back','library');back.href=uiHref('/library',{keepPageLocale:true});nav.append(calendarTab,notesTab,back);top.append(copy,nav);
 const status=el('p','rw-status');status.setAttribute('role','status');const retry=button('retry','rw-link',()=>void (pendingChange?retryChange():entryFailed&&retryEntry?retryEntry():load())),abandon=button('abandonChange','rw-link rw-abandon-change',()=>{if(!pendingChange?.rejected)return;pendingChange=null;storePending();abandon.hidden=true;retry.hidden=true;message('changeAbandoned');}),guest=el('section','rw-guest');guest.append(ui('p','','guest'),button('signIn','rw-primary',openAuth));
 const calendar=el('section','rw-calendar'),notebook=el('section','rw-notebook'),stats=el('div','rw-stats');
 const scopeSummary=()=>{
  const current=summary?.month===view.month?summary:null;
  return view.platform?current?.platforms?.[view.platform]:current;
 };
 const scopeNotesForCalendar=()=>view.platform?notes.filter(note=>note.clientPlatform===view.platform):notes;
 const understandingsForDay=date=>view.platform?[]:workspaceDatedUnderstandings(notes,meta,date,timeZone);
 const sourceLabel=el('label','rw-calendar-source'),sourcePicker=el('select');
 const unavailable=ui('p','rw-small rw-calendar-source-unavailable','calendarSourceUnavailable');
 unavailable.setAttribute('role','status');
 for(const [platform,label] of [['','allSources'],['web','webSource'],['ios',null],['macos',null]]){
  const choice=label?ui('option','',label):el('option','',platform==='ios'?'iOS':'macOS');
  choice.value=platform;sourcePicker.append(choice);
 }
 sourceLabel.append(ui('span','','calendarSource'),sourcePicker);
 sourcePicker.addEventListener('change',()=>{
  view.platform=sourcePicker.value;
  updateUrl();renderDates();renderDay();renderBooks();relabel();
 });
 const stat=(label,getValue)=>{const node=el('div'),key=ui('span','rw-stat-label',label),value=mark(el('strong'),()=>{const data=scopeSummary();return data?duration(getValue(data)):'—';});node.append(key,value);return node;};
 stats.append(stat('allTime',data=>data.allTime.durationSeconds),stat('monthTime',data=>data.durationSeconds),stat('dayTime',data=>data.days.find(d=>d.date===view.date)?.durationSeconds||0));
 const timeMeaning=el('details','rw-measurement');timeMeaning.append(ui('summary','','measurement'),mark(el('p'),()=>t(READING_TIME_MEANING_ID)),mark(el('p'),()=>{const data=scopeSummary();return data?READING_TIME_SOURCES.map(source=>t(READING_TIME_SOURCE_IDS[source])+' '+duration(data.allTime.sourceDurationSeconds?.[source]||0)).join(' · '):'';}));
 const calendarLayout=el('div','rw-calendar-layout'),monthPane=el('aside','rw-month'),monthNav=el('div','rw-month-nav'),monthLabel=mark(el('span'),()=>new Intl.DateTimeFormat(getUiLocale(),{year:'numeric',month:'long',timeZone:'UTC'}).format(new Date(view.month+'-01T12:00:00Z'))),prev=button('prevMonth','rw-icon',()=>changeMonth(-1)),next=button('nextMonth','rw-icon',()=>changeMonth(1));
 prev.textContent='←';next.textContent='→';mark(prev,'prevMonth',null,'aria-label');mark(next,'nextMonth',null,'aria-label');monthNav.append(prev,monthLabel,next);const days=el('div','rw-days'),dayBody=el('div','rw-day-body');monthPane.append(monthNav,button('now','rw-link',()=>{view.date=today();view.month=view.date.slice(0,7);updateUrl();void loadSummary();}),days,ui('p','rw-calendar-legend','minuteLegend'));calendarLayout.append(monthPane,dayBody);
 const perBook=el('section','rw-per-book'),bookHeading=el('div','rw-section-heading'),zeroLabel=el('label','rw-checkbox'),showZero=el('input');showZero.type='checkbox';zeroLabel.append(showZero,ui('span','','includeZero'));showZero.addEventListener('change',renderBooks);bookHeading.append(ui('h2','','perBook'),zeroLabel);const bookList=el('div','rw-book-table');perBook.append(bookHeading,bookList);calendar.append(sourceLabel,unavailable,stats,timeMeaning,calendarLayout,perBook);
 const tools=el('div','rw-tools'),search=el('input'),bookChoice=el('select'),kindChoice=el('select'),topicChoice=el('select');search.type='search';search.maxLength=120;mark(search,'search',null,'placeholder');mark(search,'search',null,'aria-label');mark(bookChoice,'book',null,'aria-label');mark(kindChoice,'allKinds',null,'aria-label');mark(topicChoice,'topics',null,'aria-label');
 const option=(value,key)=>{const node=ui('option','',key);node.value=value;return node;};kindChoice.append(option('','allKinds'),...['comment','question','highlight','annotation'].map(k=>option(k,k)));const filterToggle=button('filters','rw-filter-toggle rw-outline',()=>{
  const expanded=tools.classList.toggle('is-expanded');
  filterToggle.setAttribute('aria-expanded',String(expanded));
 });
 filterToggle.setAttribute('aria-expanded','false');
 tools.append(search,filterToggle,bookChoice,kindChoice,topicChoice);
 const modes=el('div','rw-modes'),recent=button('recent','rw-mode',()=>{view.questionsOnly=false;updateUrl();paintNotes();}),questions=button('openQuestions','rw-mode',()=>{view.questionsOnly=true;updateUrl();paintNotes();}),total=el('span','rw-count');const review=button(()=>t('reflection.title'),'rw-mode rw-reflections',reflections.review);review.setAttribute('aria-haspopup','dialog');modes.append(recent,questions,review,total);
 const analysisActions=el('details','rw-analysis-actions');analysisActions.append(ui('summary','','organize'),button('semantic','rw-link',()=>openAnalysis('search')),button('compare','rw-link',()=>openAnalysis('compare')),button('review','rw-link',()=>openAnalysis('review')));
 const toolbar=el('div','rw-toolbar');
 toolbar.append(modes,analysisActions);
 const returnToList=button('backToNotes','rw-link rw-return',()=>{
  readingDetail=false;
  const pick=rowNodes.get(view.noteKey)?.firstChild||search;
  view.noteKey='';updateUrl();paintNotes();
  pick.focus({preventScroll:true});pick.scrollIntoView({block:'nearest'});
 });
 const notesLayout=el('div','rw-notes-layout'),list=el('div','rw-note-list'),detail=el('article','rw-note-detail');notesLayout.append(list,detail);
 const topicForm=el('form','rw-topic-form'),newTopic=el('input');newTopic.maxLength=80;mark(newTopic,'topicName',null,'placeholder');mark(newTopic,'topicName',null,'aria-label');topicForm.append(ui('label','','newTopic'),newTopic,button('create','rw-outline'));topicForm.lastChild.type='submit';topicForm.addEventListener('submit',event=>{event.preventDefault();if(newTopic.value.trim()){const name=newTopic.value.trim();void change('create-topic',{name}).then(result=>{if(result&&newTopic.value.trim()===name)newTopic.value='';});}});
 const exports=el('details','rw-export');exports.append(ui('summary','','export'),button('export','rw-link',exportMarkdown),button('exportState','rw-link',()=>void exportState()));const importLabel=el('label','rw-import-label'),importFile=el('input');importLabel.append(ui('span','','importState'));importFile.type='file';importFile.accept='.json,application/json';mark(importFile,'importState',null,'aria-label');importLabel.append(importFile);exports.append(importLabel,ui('p','rw-small','restoreHelp'));importFile.addEventListener('change',()=>void importState(importFile.files?.[0]));
 notebook.append(tools,toolbar,notesLayout,topicForm,exports);
 const analysisPane=el('section','rw-scope'),scopeHeading=ui('h2','','scopeTitle'),scopeCount=el('p','rw-small'),scopeRange=el('p','rw-small'),scopeQuery=el('textarea'),scopeList=el('div','rw-scope-list'),consentLabel=el('label','rw-checkbox'),consent=el('input');consent.type='checkbox';scopeQuery.rows=2;scopeQuery.maxLength=2000;mark(scopeQuery,'questionPrompt',null,'aria-label');mark(scopeQuery,'questionPrompt',null,'placeholder');consentLabel.append(consent,ui('span','','consent'));
 const selected=new Set(),scopeRows=new Map();
 let analysisKind='search',receipt=null,checking=false;
 const scopePeriod=el('select','rw-review-period');
 scopePeriod.append(option('week','reviewWeek'),option('month','reviewMonth'));
 mark(scopePeriod,'reviewPeriod',null,'aria-label');
 scopePeriod.addEventListener('change',()=>{consent.checked=false;renderScope();});
 const scopeButtons=el('div','rw-scope-tools');
 const selectBatch=button('select24','rw-link',()=>{
  selected.clear();
  scopeNotes().filter(note=>!hasDraft(note)).slice(0,24).forEach(n=>selected.add(n.key));
  renderScope();
 });
 const clearSelection=button('clearSelection','rw-link',()=>{selected.clear();renderScope();});
 scopeButtons.append(selectBatch,clearSelection);
 const run=button('run','rw-primary',()=>void analyze());
 const cancel=button('cancel','rw-outline',()=>analysis?.abort());
 const closeScope=button('closeScope','rw-link',()=>{analysisPane.hidden=true;});
 const readiness=el('p','rw-readiness'),budget=el('p','rw-small');
 readiness.setAttribute('role','status');
 scopeQuery.addEventListener('input',()=>{consent.checked=false;updateScopeControls();});
 consent.addEventListener('change',updateScopeControls);
 analysisPane.append(scopeHeading,scopePeriod,scopeRange,scopeQuery,scopeButtons,scopeList,scopeCount,budget,consentLabel,ui('p','rw-small','funded'),readiness,run,cancel,closeScope);
 analysisPane.hidden=true;
 const receiptPanel=el('section','rw-receipt'),receiptText=el('p');
 receiptText.setAttribute('role','status');
 const checkReceipt=button('checkReceipt','rw-outline',()=>void reconcileAnalysis());
 const leaveReceipt=button('leaveReceipt','rw-link',()=>{rememberReceipt(null);consent.checked=false;updateScopeControls();});
 receiptPanel.append(receiptText,checkReceipt,leaveReceipt);receiptPanel.hidden=true;
 const results=el('section','rw-results'),savedResults=el('section','rw-saved-results');root.replaceChildren(top,status,retry,abandon,arrivalRoot,guest,calendar,notebook,receiptPanel,analysisPane,results,savedResults);root.className='reading-workspace';root.hidden=false;
 let noteLoad={loading:false,failed:[],entries:[]};
 const loader=createNotebookLoader({api,getOwner,paged:true,onUpdate:next=>{if(disposed)return;noteLoad=next;if(hasLoaded&&next.loading)return;const failedBooks=new Set(next.failed.map(book=>book.bookId)),freshKeys=new Set(next.entries.map(note=>note.key));notes=[...next.entries,...(hasLoaded?notes.filter(note=>(next.archiveFailed||failedBooks.has(note.bookId))&&!freshKeys.has(note.key)):[])];if(getSession()?.user){paintNotes();if(view.page==='calendar'){renderDates();renderDay();}}}});
 const current=()=>notes.find(n=>n.key===view.noteKey),stateFor=note=>meta.recordStates?.[note.key]||{status:'open',topicIds:[],understandings:[]};
 function switchPage(page){persist();readingDetail=false;view.page=page;updateUrl(true);paint();if(page==='calendar'&&!summary)void loadSummary();window.scrollTo({top:0,behavior:'instant'});}
 function changeMonth(delta){view.month=shiftReadingMonth(view.month,delta);view.date=view.month===today().slice(0,7)?today():view.month+'-01';updateUrl();void loadSummary();}
 function renderDates(){
  const data=scopeSummary();
  sourcePicker.value=view.platform;
  unavailable.hidden=!view.platform||summary?.month!==view.month||!!data;
  days.replaceChildren();const first=calendarMonth(view.month).find(Boolean);for(let i=0;i<7;i++){const date=new Date(first+'T12:00:00Z');date.setUTCDate(date.getUTCDate()+i-(date.getUTCDay()+6)%7);days.append(mark(el('span','rw-weekday'),()=>new Intl.DateTimeFormat(getUiLocale(),{weekday:'narrow',timeZone:'UTC'}).format(date)));}
  for(const date of calendarMonth(view.month)){if(!date){days.append(el('span'));continue;}const row=data?.days.find(d=>d.date===date),later=understandingsForDay(date),b=el('button','rw-day');b.type='button';b.dataset.date=date;b.setAttribute('aria-pressed',String(date===view.date));if(date===today())b.setAttribute('aria-current','date');b.classList.toggle('has-records',!!later.length||!!row&&(row.durationSeconds>0||row.notes>0||row.questions>0));b.append(mark(el('span','rw-day-number'),()=>number(Number(date.slice(-2)))),mark(el('small','rw-day-duration'),()=>row?.durationSeconds>0?row.durationSeconds<60?'<1':number(Math.floor(row.durationSeconds/60)):''));mark(b,()=>dateLabel(date)+' · '+(data?duration(row?.durationSeconds||0):'—'),null,'aria-label');b.addEventListener('click',()=>{view.date=date;updateUrl();renderDates();renderDay();relabel();});b.addEventListener('keydown',event=>{const offset={ArrowLeft:-1,ArrowRight:1,ArrowUp:-7,ArrowDown:7}[event.key];if(offset===undefined)return;const cells=calendarMonth(view.month).filter(Boolean),to=cells[cells.indexOf(date)+offset];if(!to)return;event.preventDefault();view.date=to;updateUrl();renderDates();renderDay();days.querySelector('[data-date="'+to+'"]').focus();});days.append(b);}
 }
 function sourceLink(note){
  const a=mark(el('a','rw-source'),()=>t(note.sourceAvailable?'ws.source':'notebook.openBook'));
  a.referrerPolicy='same-origin';a.href=uiHref(note.href,{keepPageLocale:true});a.addEventListener('click',persist);return a;
 }
 function noteTeaser(note){const box=el('article','rw-day-note'),metaLine=el('div','rw-meta');metaLine.append(ui('span','',note.kind),mark(el('span'),()=>title(note)));box.append(metaLine,el('p','',note.text||note.quote),button('viewNote','rw-link',()=>{view.query='';view.bookId='';view.kind='';view.topicId='';view.questionsOnly=false;selectNote(note.key,{push:true});}),sourceLink(note));return box;}
 function renderDay(){dayBody.replaceChildren(mark(el('h2'),()=>dateLabel(view.date)));const scopedNotes=scopeNotesForCalendar(),day=scopeSummary()?.days.find(d=>d.date===view.date),fromDay=workspaceDayNotes(scopedNotes,view.date,timeZone),later=understandingsForDay(view.date);
  if(!day?.books.length&&!fromDay.length&&!later.length){dayBody.append(ui('p','rw-empty','dayEmpty'));const question=scopedNotes.find(n=>n.kind==='question'&&stateFor(n).status!=='understood');if(question)dayBody.append(ui('h3','','continueQuestion'),noteTeaser(question));return;}
  for(const book of day?.books||[]){const line=el('div','rw-day-book'),name=mark(el('strong'),()=>title(book));line.append(name,mark(el('span'),()=>duration(book.durationSeconds)));const evidence=book.source||day.details?.find(n=>n.bookId===book.bookId);if(evidence){const a=ui('a','rw-source','source');a.referrerPolicy='same-origin';a.href=uiHref('/read?'+new URLSearchParams({book:book.bookId,...(evidence.passageId?{passage:evidence.passageId}:{})}),{keepPageLocale:true});line.append(a);}dayBody.append(line);}
  if(fromDay.length){dayBody.append(ui('h3','','dayNotes'),...fromDay.map(noteTeaser));}else for(const item of (day?.details||[]).filter(row=>row.text)){dayBody.append(el('p','rw-day-record',item.text));}
  if(later.length){dayBody.append(ui('h3','','understandings'));for(const {note,understanding}of later){const box=el('article','rw-day-note');box.append(mark(el('div','rw-meta'),()=>title(note)+' · '+timestamp(understanding.createdAt)),el('p','',understanding.text),button('viewNote','rw-link',()=>{view.query='';view.kind='';view.topicId='';view.bookId='';view.questionsOnly=false;selectNote(note.key,{push:true});}),sourceLink(note));dayBody.append(box);}}
  dayBody.append(button('review','rw-link',()=>openAnalysis('review')));prune();
 }
 function renderBooks(){bookList.replaceChildren();const data=scopeSummary();if(!data)return;const rows=(data.books||[]).filter(b=>showZero.checked||b.durationSeconds>0).sort((a,b)=>b.durationSeconds-a.durationSeconds);if(!rows.length){bookList.append(ui('p','rw-empty','noTime'));return;}const table=el('table'),head=el('tr');head.append(ui('th','','book'),ui('th','','bookMonth'),ui('th','','bookAll'));const thead=el('thead'),body=el('tbody');thead.append(head);for(const book of rows){const row=el('tr'),name=el('td'),link=mark(el('a','rw-calendar-source'),()=>title(book));link.referrerPolicy='same-origin';link.href=uiHref('/read?book='+encodeURIComponent(book.bookId),{keepPageLocale:true});name.append(link);row.append(name,mark(el('td'),()=>duration(book.monthSeconds)),mark(el('td'),()=>duration(book.durationSeconds)));body.append(row);}table.append(thead,body);bookList.append(table);prune();}
 function populateFilters(){const known=new Map([...notes.map(n=>({bookId:n.bookId,title:n.title})),...booksById.values()].map(b=>[b.bookId,b]));const allBook=option('','allBooks');bookChoice.replaceChildren(allBook,...[...known.values()].map(book=>{const o=mark(el('option'),()=>title(book));o.value=book.bookId;return o;}));bookChoice.value=view.bookId;topicChoice.replaceChildren(option('','allTopics'),...(meta.topics||[]).map(topic=>{const o=el('option','',topic.name);o.value=topic.id;return o;}));topicChoice.value=view.topicId;kindChoice.value=view.kind;}
 function noteRow(note){
  const node=el('article','rw-note-row'),choose=el('button','rw-note-pick');
  choose.type='button';node.dataset.kind=note.kind;
  const kind=note.kind==='question'?(stateFor(note).status==='understood'?'understood':'open'):note.kind;
  const byline=el('small','rw-row-meta');
  byline.append(ui('span','rw-kind',kind),mark(el('time'),()=>timestamp(note.updatedAt||note.createdAt)));
  const preview=el('strong'),hit=workspaceHit(note,view.query,later(note));
  choose.append(byline);
  if(hit){
   if(hit.field==='quote')choose.append(ui('small','rw-hit-label',quoteLabel(note)));
   if(hit.field==='later')choose.append(hit.origin==='agent'?el('small','rw-hit-label','AI'):ui('small','rw-hit-label','understandings'));
   preview.append(hit.before,el('mark','',hit.match),hit.after);
  }else preview.textContent=Array.from(note.text||note.quote).slice(0,180).join('');
  choose.append(preview);
  if(hit&&hit.field!=='text'&&note.text)choose.append(el('span','rw-hit-context',note.text));
  choose.append(mark(el('small','rw-note-book'),()=>title(note)));
  choose.addEventListener('click',()=>selectNote(note.key));
  node.append(choose);
  return node;
 }
 function reflectionRow(item){
  const node=el('article','rw-reflection-row'),pick=el('button','rw-note-pick');
  pick.type='button';pick.setAttribute('aria-haspopup','dialog');
  const ai=item.sourceKind==='answer'||item.sourceKind==='annotation';
  const hit=workspaceHit({text:item.excerpt,quote:item.quote},view.query,[...historyOf(item),{text:item.question||''}]);
  const context=item.question||(!ai&&item.excerpt);
  const byAI=hit?hit.origin==='agent'||hit.field==='text'&&ai:!context&&(item.origin==='agent'||!item.text&&ai);
  const preview=el('strong'),byline=el('small','rw-row-meta');
  byline.append(mark(el('span','rw-kind'),()=>byAI?t('reflection.answer'):t('reflection.title')),
    mark(el('time'),()=>timestamp(item.updatedAt||item.createdAt)));
  if(hit)preview.append(hit.before,el('mark','',hit.match),hit.after);
  else preview.textContent=context||item.text||t('reflection.answer');
  pick.append(byline,preview,mark(el('small','rw-note-book'),()=>title(booksById.get(item.bookId)||item)));
  pick.addEventListener('click',()=>reflections.show(item));node.append(pick);
  return node;
 }
 function resetFilters(){
  Object.assign(view,{query:'',bookId:'',kind:'',topicId:'',questionsOnly:false});
  search.value='';shown=100;updateUrl();paintNotes();search.focus();
 }
 const reflectionTitle=item=>title(booksById.get(item.bookId)||item);
 function matchingNotes(){
  refreshIndex();
  const rows=workspaceNotes(notes,view,index.display,noteAliases);
  const extra=view.query.trim()&&!view.topicId&&!view.questionsOnly?
    filterReflections(index.independent,{query:view.query,title:reflectionTitle})
      .filter(item=>(!view.bookId||item.bookId===view.bookId)&&(!view.kind||item.sourceKind===view.kind)):[];
  return {rows,extra};
 }
 function paintNotes(){
  if(disposed||!getSession()?.user)return;
  if(!analysisPane.hidden)renderScope();
  populateFilters();
  const filterCount=[view.bookId,view.kind,view.topicId].filter(Boolean).length;
  mark(filterToggle,()=>t('ws.filters')+(filterCount?' · '+number(filterCount):''));
  for(const child of [...list.children])if(!child.classList.contains('rw-note-row'))child.remove();
  const {rows,extra}=matchingNotes();
  const visible=rows.slice(0,shown),visibleKeys=new Set(visible.map(n=>n.key));
  const count=rows.length+extra.length;
  if(!current()&&!noteLoad.loading&&rows[0]){
   readingDetail=false;view.noteKey=rows[0].key;
  }
  for(const [key,node]of rowNodes)if(!visibleKeys.has(key)){node.remove();rowNodes.delete(key);}
  visible.forEach((note,index)=>{
   let node=rowNodes.get(note.key);
   const signature=JSON.stringify([note.title,note.text,note.quote,note.quoteOrigin,note.updatedAt,stateFor(note).status,view.query,view.query&&later(note)]);
   if(node&&node.dataset.signature!==signature){node.remove();rowNodes.delete(note.key);node=null;}
   if(!node){node=noteRow(note);node.dataset.signature=signature;rowNodes.set(note.key,node);}
   node.firstChild.setAttribute('aria-pressed',String(note.key===view.noteKey));
   if(list.children[index]!==node)list.insertBefore(node,list.children[index]||null);
  });
  for(const item of extra.slice(0,Math.max(0,shown-rows.length)))list.append(reflectionRow(item));
  if(!count){
   const filtering=filterCount||view.query||view.questionsOnly;
   list.replaceChildren(ui('h3','',filtering?'noMatch':'empty'));
   list.append(filtering?button(()=>t('notebook.clearFilters'),'rw-link',resetFilters):ui('p','rw-small','emptyHelp'));
   rowNodes.clear();
  }
  if(count>shown){
   const more=button(()=>t('notebook.moreCount',{count:number(Math.min(100,count-shown))}),'rw-link',()=>{shown+=100;paintNotes();});
   list.append(more);
  }
  mark(total,'count',{count:number(count)});
  recent.setAttribute('aria-pressed',String(!view.questionsOnly));
  questions.setAttribute('aria-pressed',String(view.questionsOnly));
  list.setAttribute('aria-busy',String(noteLoad.loading));
  notebook.classList.toggle('is-reading',readingDetail&&!!current());
  renderDetail();
  if(current()&&!rows.some(n=>n.key===view.noteKey)&&!hasDraft(current())&&!readingDetail)detail.hidden=true;
  prune();
 }
 function renderDetailSource(location,note){
  if(location.dataset.href===note.href)return;
  location.dataset.href=note.href;
  location.replaceChildren(sourceLink(note));
  if(!note.sourceAvailable)location.append(ui('p','rw-small','unknownSource'));
 }
 function paintHistory(note){
  refreshIndex();
  const marker=detail.querySelector('.rw-capture');
  marker.setAttribute('aria-pressed',String(index.marked.has(note.key)));
  mark(marker,()=>t(index.marked.has(note.key)?'reflection.marked':'reflection.mark'));
  const history=detail.querySelector('.rw-history');
  history.replaceChildren();
  for(const row of later(note)){
   const box=el('article','rw-followup');
   box.append(mark(el('time','rw-small'),()=>(row.origin==='agent'?'AI · ':'')+timestamp(row.createdAt)),el('p','',row.text));
   history.append(box);
  }
 }
 function renderDetail(force=false){
  const note=current();
  // The list already explains an empty result. A selected draft may remain
  // visible while its note is outside the active filters.
  detail.hidden=!note&&!rowNodes.size;
  if(!note){
   detail.replaceChildren();
   if(!detail.hidden)detail.append(ui('p','rw-empty','selectNote'));
   detailKey=null;return;
  }
  if(!force&&detailKey===note.key&&detailRevision===note.revision){
   renderDetailSource(detail.querySelector('.rw-note-source'),note);
   paintHistory(note);
   return;
  }
  detailKey=note.key;detailRevision=note.revision;detail.replaceChildren();const metaLine=el('div','rw-meta');metaLine.append(ui('span','',note.kind),mark(el('time'),()=>timestamp(note.updatedAt||note.createdAt)));detail.append(returnToList,metaLine);
  const headingLine=el('div','rw-heading-line');
  headingLine.append(mark(el('h2','rw-note-title'),()=>title(note)));
  const location=el('div','rw-note-source');
  renderDetailSource(location,note);
  headingLine.append(location);detail.append(headingLine);
  if(note.quote){
   const label=quoteLabel(note);
   const long=note.kind!=='highlight'&&(note.quote.length>180||note.quote.split('\n').length>3);
   const quote=el(long?'details':'div','rw-quote');
   if(long){
    const summary=el('summary');
    summary.append(ui('span','',label),el('span','rw-quote-preview',note.quote));
    quote.append(summary);
   }else quote.append(ui('p','rw-small',label));
   quote.append(el('blockquote',note.kind==='highlight'?'rw-excerpt':'',note.quote));
   detail.append(quote);
  }
  if(note.kind==='annotation'){
   const source=note.provenance?.source==='external-agent'?'reader.annotation.external':'reader.annotation.site';
   detail.append(mark(el('p','rw-small'),()=>t(source)),el('p','rw-followup',note.text));
  }else if(note.kind!=='highlight'){const edit=el('textarea','rw-editor');edit.rows=2;edit.maxLength=2000;mark(edit,'edit',null,'aria-label');let stored=readDraft(note);
   if(stored?.pending&&note.lastEditId===stored.pending.editId){const previous=stored.pending;stored=workspaceAcknowledgeDraft(stored,previous,note);putDraft(note,stored);undo={key:note.key,text:previous.previousText,revision:note.revision,contentVersion:note.contentVersion};}
   edit.value=stored?.text??note.text;const savedStatus=el('p','rw-small');savedStatus.setAttribute('role','status');if(stored&&stored.text!==note.text)mark(savedStatus,volatileDrafts.has(draftKey(note))?'draftVolatile':stored.baseRevision!==note.revision?'conflict':'localDraft');
   edit.addEventListener('input',()=>{if(selected.has(note.key))consent.checked=false;const before=readDraft(note);const retained=putDraft(note,{...before,text:edit.value,baseRevision:before?.baseRevision??note.revision,contentVersion:note.contentVersion});mark(savedStatus,retained?'localDraft':'draftVolatile');updateScopeControls();});
   if(stored&&stored.baseRevision!==note.revision){const recovery=el('details','rw-draft-recovery');recovery.open=true;recovery.append(ui('summary','','conflict'),ui('p','rw-small','savedVersion'),el('p','',note.text),button('useSaved','rw-outline',()=>{const old=readDraft(note);try{const archiveKey=draftKey(note)+':archive:'+crypto.randomUUID(),value=JSON.stringify({...old,archivedAt:new Date().toISOString()});storage?.setItem(archiveKey,value);if(storage?.getItem(archiveKey)!==value)throw Error('Archive unavailable');}catch{mark(savedStatus,'error');return;}putDraft(note,null);detailKey=null;renderDetail();}),ui('p','rw-small','archiveHelp'));detail.append(recovery);}
   const archives=el('details','rw-draft-archives');archives.append(ui('summary','','recoveredVersions'));try{for(let i=0;i<(storage?.length||0);i++){const key=storage.key(i);if(key?.startsWith(draftKey(note)+':archive:')){const old=JSON.parse(storage.getItem(key));archives.append(el('p','',old.text));}}}catch{}if(archives.children.length>1)detail.append(archives);
   const actions=el('div','rw-editor-actions'),save=button('save','rw-primary',()=>void saveNote(note,edit,savedStatus,save));bindNoteSave(edit,save);
   const showSave=()=>{actions.hidden=edit.value===note.text&&!readDraft(note)?.pending&&undo?.key!==note.key;};
   edit.addEventListener('input',showSave);showSave();actions.append(save);if(undo?.key===note.key)actions.append(button('undo','rw-link',()=>void undoEdit(note)));detail.append(edit,actions,savedStatus);}
  const state=stateFor(note),metaTools=el('div','rw-note-tools');if(note.kind==='question'){metaTools.append(button(state.status==='understood'?'markOpen':'markUnderstood','rw-outline',()=>void change('set-question-state',{noteKey:note.key,status:state.status==='understood'?'open':'understood'})));}const markAgain=button(()=>t('reflection.mark'),'rw-outline rw-capture',async()=>{
   markAgain.disabled=true;
   const existing=index.marked.get(note.key);
   try{
    if(existing)await reflections.unmark(existing);
    else await reflections.capture(noteReflection(note));
   }finally{markAgain.disabled=false;}
  });
  metaTools.append(markAgain);
  metaTools.append(button('compare','rw-link',()=>openAnalysis('compare')),button('semantic','rw-link',()=>openAnalysis('search')));detail.append(metaTools);
  if(meta.topics?.length){const group=el('fieldset','rw-topic-choices');group.append(ui('legend','','topics'));for(const topic of meta.topics){const label=el('label','rw-checkbox'),check=el('input');check.type='checkbox';check.checked=state.topicIds.includes(topic.id);check.addEventListener('change',()=>void change('assign-topic',{noteKey:note.key,topicId:topic.id,enabled:check.checked}));label.append(check,el('span','',topic.name));group.append(label);}detail.append(group);}
  const follow=el('section','rw-followups');follow.append(ui('h3','','understandings'));follow.append(el('div','rw-history'));const form=el('form','rw-understanding-form'),text=el('textarea');text.rows=3;text.maxLength=2000;text.value=readFollow(note);const followHelp=ui('p','rw-small',volatileDrafts.has(followKey(note))?'draftVolatile':'understandingHelp');text.addEventListener('input',()=>{if(selected.has(note.key))consent.checked=false;mark(followHelp,putFollow(note,text.value)?'understandingHelp':'draftVolatile');updateScopeControls();});mark(text,'addUnderstanding',null,'aria-label');mark(text,'addUnderstanding',null,'placeholder');form.append(text,followHelp,button('addUnderstanding','rw-outline'));form.lastChild.type='submit';form.addEventListener('submit',event=>{event.preventDefault();if(text.value.trim()){const submitted=text.value;putFollow(note,submitted);void change('add-understanding',{noteKey:note.key,text:submitted});}});follow.append(form);detail.append(follow);paintHistory(note);prune();
 }
 async function saveNote(note,edit,savedStatus,save){const at=ticket(),draft=readDraft(note)||{text:edit.value,baseRevision:note.revision,contentVersion:note.contentVersion};if(!draft.text.trim())return;if(draft.baseRevision!==note.revision&&!draft.pending){mark(savedStatus,'conflict');return;}
 const attempt=draft.pending||{text:draft.text,contentVersion:note.contentVersion,baseRevision:draft.baseRevision,editId:crypto.randomUUID(),previousText:note.text};putDraft(note,{...draft,pending:attempt});save.disabled=true;mark(savedStatus,'saving');
 try{const {previousText,...body}=attempt;const saved=await api('/api/library/books/'+encodeURIComponent(note.bookId)+'/'+(note.kind==='question'?'questions':'comments')+'/'+encodeURIComponent(note.id)+'/edit',body);if(!alive(at))return;undo={key:note.key,text:attempt.previousText,revision:saved.revision,contentVersion:note.contentVersion};Object.assign(note,{text:saved.text,revision:saved.revision,updatedAt:saved.updatedAt,lastEditId:attempt.editId});notes=notes.map(n=>n.key===note.key?note:n);putDraft(note,workspaceAcknowledgeDraft(readDraft(note),attempt,saved));detailKey=null;consent.checked=false;paintNotes();message('saved');
 }catch(error){if(alive(at)){mark(savedStatus,error?.status===409?'conflict':'error');retry.hidden=false;if(error?.status===409){const latest=readDraft(note);if(latest?.pending?.editId===attempt.editId)putDraft(note,{...latest,pending:null});}await loader.load(captureBooks(),{includeArchived:true});if(alive(at)){detailKey=null;paintNotes();}}}finally{if(alive(at))save.disabled=false;}}
 async function undoEdit(note){const previous=undo;if(!previous||previous.key!==note.key)return;const at=ticket();try{const saved=await api('/api/library/books/'+encodeURIComponent(note.bookId)+'/'+(note.kind==='question'?'questions':'comments')+'/'+encodeURIComponent(note.id)+'/edit',{text:previous.text,contentVersion:previous.contentVersion,baseRevision:previous.revision,editId:crypto.randomUUID()});if(!alive(at))return;Object.assign(note,{text:saved.text,revision:saved.revision,updatedAt:saved.updatedAt});undo=null;detailKey=null;paintNotes();message('saved');}catch(error){if(alive(at))errorMessage(error);}}
 function change(action,data){const at=ticket();const operation=changeQueue.catch(()=>{}).then(()=>alive(at)?performChange(action,data,at):null);changeQueue=operation;return operation;}
 async function reconcileMetadata(at){try{const latest=await api(endpoint);if(!alive(at))return;meta=latest;consent.checked=false;renderDetail(true);paintNotes();renderResults();}catch{}if(alive(at))retry.hidden=false;}
 async function retryChange(){const at=ticket();await reconcileMetadata(at);if(!alive(at)||!pendingChange)return;if(pendingChange.conflict){pendingChange.body.baseRevision=meta.revision;pendingChange.conflict=false;storePending();}const operation=changeQueue.catch(()=>{}).then(()=>alive(at)?sendPending(at):null);changeQueue=operation;return operation;}
 async function sendPending(at){const pending=pendingChange;if(!pending)return null;pending.rejected=false;storePending();abandon.hidden=true;try{const result=await api(endpoint,pending.body);if(!alive(at))return;meta=result;if(pending.body.action==='add-understanding'){const note=notes.find(n=>n.key===pending.body.noteKey);if(note&&readFollow(note)===pending.body.text)putFollow(note,'');}pendingChange=null;storePending();abandon.hidden=true;consent.checked=false;retry.hidden=true;renderDetail(true);paintNotes();renderResults();message('saved');return result;}catch(error){if(alive(at)){pending.rejected=Number.isInteger(error?.status)&&error.status>=400&&error.status<500&&error.status!==408;if(error?.status===409)pending.conflict=true;storePending();abandon.hidden=!pending.rejected;errorMessage(error);await reconcileMetadata(at);}return null;}}
 async function performChange(action,data,at){if(pendingChange){message('retryPending',true);retry.hidden=false;return null;}pendingChange={body:{action,id:crypto.randomUUID(),baseRevision:meta.revision,...data}};storePending();return sendPending(at);}
 function scopeNotes(){const rows=workspaceNotes(view.page==='calendar'?scopeNotesForCalendar():notes,view.page==='calendar'?{}:view,meta,noteAliases);return view.page==='calendar'&&analysisKind==='review'?workspaceRangeNotes(rows,meta,workspaceReviewRange(view.date,scopePeriod.value),timeZone,{includeUnderstandings:!view.platform}):rows;}
 function openAnalysis(kind){if(analysis||receipt){(receipt?receiptPanel:analysisPane).scrollIntoView({block:'start'});return;}if(!getSession()?.user){openAuth();return;}if(!meta.capabilities?.generation){message('unavailable');return;}analysisKind=kind;scopePeriod.hidden=kind!=='review'||view.page!=='calendar';scopePeriod.value='week';selected.clear();if((readingDetail||!window.matchMedia('(max-width: 760px)').matches)&&current()&&!hasDraft(current())&&kind!=='review'&&scopeNotes().some(n=>n.key===current().key))selected.add(current().key);scopeQuery.maxLength=kind==='review'?1800:2000;scopeQuery.value=kind==='review'?t('ws.reviewPrompt'):kind==='compare'?t('ws.comparePrompt'):view.query;consent.checked=false;mark(scopeHeading,kind==='compare'?'compare':kind==='review'?'review':'semantic');analysisPane.hidden=false;renderScope();analysisPane.scrollIntoView({block:'start',behavior:'instant'});}
 let scopeFingerprint='',displayedScopeIdentity='';
 const scopeIdentity=()=>JSON.stringify([analysisKind,view.page,view.date,scopePeriod.value,view.page==='calendar'?view.platform:'']);
 function hasDraft(note){
  const draft=readDraft(note);
  return !!(draft&&(draft.pending||draft.text!==note.text))||!!readFollow(note).trim();
 }
 function updateScopeControls(){
  if(analysisPane.hidden)return;
  const active=!!analysis;
  let draftSelected=false,bytes=new TextEncoder().encode(scopeQuery.value).length;
  for(const [key,{note,check,draftLabel}] of scopeRows){
   const draft=hasDraft(note);
   draftLabel.hidden=!draft;
   check.checked=selected.has(key);
   check.disabled=active||(!check.checked&&(draft||selected.size>=24));
   if(!check.checked)continue;
   draftSelected||=draft;
   // A lower bound only. The service includes provenance and serialized
   // metadata when enforcing the actual context budget.
   const words=[note.text,note.quote,...stateFor(note).understandings.map(row=>row.text)];
   for(const word of words)if(word)bytes+=new TextEncoder().encode(word).length;
  }
  const {attemptsRemaining,maxContextBytes=24576}=meta.capabilities||{};
  mark(scopeCount,'scopeCount',{count:number(selected.size)});
  mark(budget,()=>t('ws.materialSize',{share:new Intl.NumberFormat(getUiLocale(),{style:'percent',maximumFractionDigits:1}).format(bytes/maxContextBytes)})+
   (Number.isInteger(attemptsRemaining)?' · '+t('ws.attempts',{count:number(attemptsRemaining)}):''));
  const reason=active?'working':receipt?'checkFirst':draftSelected?'saveFirst':
   selected.size>24||bytes>maxContextBytes?'reduceScope':
   analysisKind==='compare'&&selected.size<2?'chooseTwo':
   !selected.size?'chooseNotes':!scopeQuery.value.trim()?'questionPrompt':'';
  mark(readiness,()=>reason?t('ws.'+reason):'');
  run.disabled=!!reason||!consent.checked;
  cancel.hidden=!active;
  for(const control of [scopePeriod,selectBatch,clearSelection,scopeQuery,consent,closeScope])control.disabled=active;
 }
 function renderScope(){
  displayedScopeIdentity=scopeIdentity();
  const range=analysisKind==='review'&&view.page==='calendar'?workspaceReviewRange(view.date,scopePeriod.value):null;
  scopeRange.hidden=!range;
  if(range)mark(scopeRange,'reviewRange',range);
  scopeList.replaceChildren();scopeRows.clear();
  const available=scopeNotes(),visible=workspaceVisibleSelection(selected,available);
  const fingerprint=JSON.stringify([available.map(n=>[n.key,n.revision,n.text,n.quote,stateFor(n)]),[...visible],view.bookId,view.kind,view.topicId,view.query,view.questionsOnly,view.month,displayedScopeIdentity]);
  if(fingerprint!==scopeFingerprint){consent.checked=false;scopeFingerprint=fingerprint;}
  selected.clear();for(const key of visible)selected.add(key);
  for(const note of available){
   const label=el('label','rw-scope-note'),check=el('input'),body=el('span');
   check.type='checkbox';
   check.addEventListener('change',()=>{
    if(check.checked)selected.add(note.key);else selected.delete(note.key);
    consent.checked=false;updateScopeControls();
   });
   const draftLabel=ui('small','rw-draft-label','unsaved');
   scopeRows.set(note.key,{note,check,draftLabel});
   body.append(mark(el('strong'),()=>title(note)),ui('small','rw-small',note.kind),draftLabel,el('span','',Array.from(note.text||note.quote).slice(0,180).join('')));
   label.append(check,body);scopeList.append(label);
   const material=el('details','rw-scope-material');material.append(ui('summary','','scopeMaterial'));
   if(note.text)material.append(el('p','',note.text));
   if(note.quote)material.append(ui('span','rw-small',quoteLabel(note)),el('blockquote','',note.quote));
   for(const later of stateFor(note).understandings)material.append(mark(el('time','rw-small'),()=>timestamp(later.createdAt)),el('p','',later.text));
   scopeList.append(material);
  }
  updateScopeControls();prune();
 }
 // Only the random receipt survives reload. Neither the prompt nor consent
 // is persisted, and reconciliation has no path to the generator.
 const receiptKey=()=> 'marginalia-workspace-receipt:'+account();
 function rememberReceipt(id){
  const prior=receipt;receipt=id;
  try{
   if(id)storage?.setItem(receiptKey(),id);
   else if(storage?.getItem(receiptKey())===prior)storage.removeItem(receiptKey());
  }catch{}
  receiptPanel.hidden=true;
 }
 function restoreReceipt(){
  try{
   const saved=storage?.getItem(receiptKey());
   if(!receipt&&/^[a-f0-9-]{36}$/i.test(saved||''))receipt=saved;
  }catch{}
  if(receipt&&!analysis)void reconcileAnalysis();
 }
 async function reconcileAnalysis(){
  if(!receipt||checking||analysis)return;
  const at=ticket(),id=receipt;
  checking=true;receiptPanel.hidden=false;
  checkReceipt.disabled=leaveReceipt.disabled=true;
  mark(receiptText,'checking');
  try{
   const result=await api(endpoint+'/analysis-status',{id});
   if(!alive(at)||receipt!==id)return;
   if(result.status==='complete'||result.status==='failed'){
    const latest=await api(endpoint);
    if(!alive(at)||receipt!==id)return;
    meta=latest;rememberReceipt(null);consent.checked=false;
    renderResults();paintNotes();
    const candidate=meta.candidates.find(item=>item.id===id);
    if(result.status==='complete'&&candidate){
     analysisPane.hidden=true;message(candidate.items.length?'candidate':'noEvidence');
    }else message('analysisFailed',true);
   }else mark(receiptText,result.status==='pending'?'stillWorking':'uncertain');
  }catch{if(alive(at))mark(receiptText,'uncertain');}
  finally{
   if(alive(at)){
    checking=false;checkReceipt.disabled=leaveReceipt.disabled=false;
    updateScopeControls();
   }
  }
 }
 async function analyze(){
  if(analysis||receipt||analysisPane.hidden)return;
  if(displayedScopeIdentity!==scopeIdentity()||workspaceVisibleSelection(selected,scopeNotes()).size!==selected.size){
   renderScope();message('chooseNotes',true);return;
  }
  updateScopeControls();
  if(run.disabled)return;
  const at=ticket(),controller=new AbortController();
  analysis=controller;consent.checked=false;updateScopeControls();
  const id=crypto.randomUUID();
  rememberReceipt(id);
  let reconcile=false,accepted=false;
  try{
   const scope=workspaceSelection(notes,selected);
   const range=analysisKind==='review'&&view.page==='calendar'?workspaceReviewRange(view.date,scopePeriod.value):null;
   const query=scopeQuery.value+(range?'\n'+t('ws.reviewRange',range):'');
   const body={id,kind:analysisKind,query,locale:getUiLocale(),consent:true,workspaceRevision:meta.revision,...scope};
   const candidate=await api(endpoint+'/analyze',body,{signal:controller.signal});
   accepted=true;
   if(!alive(at))return;
   const latest=await api(endpoint);
   if(!alive(at))return;
   meta=latest;rememberReceipt(null);analysisPane.hidden=true;
   renderResults();message(candidate.items.length?'candidate':'noEvidence');
   results.scrollIntoView({block:'nearest',behavior:'instant'});
  }catch(error){
   if(!alive(at))return;
   if(!accepted&&(error?.preSubmit||[400,401,403,409,413,428,429].includes(error?.status))){
    rememberReceipt(null);
    if(error.status===428||error.preSubmit)message('notSent',true);
    else errorMessage(error);
    if(error.status===409)await reconcileMetadata(at);
   }else reconcile=true;
  }finally{
   if(alive(at)){
    analysis=null;updateScopeControls();
    if(reconcile)await reconcileAnalysis();
   }
  }
 }
 function evidence(noteKey){
  const note=notes.find(n=>n.key===noteKey);
  if(!note){
   const unavailable=button('unknownSource','rw-evidence');
   unavailable.disabled=true;return unavailable;
  }
  const link=el('button','rw-evidence');
  link.type='button';
  link.append(mark(el('small'),()=>t('ws.'+note.kind)+' · '+title(note)+' · '+timestamp(note.createdAt)),
   el('span','',Array.from(note.text||note.quote).slice(0,120).join('')));
  link.addEventListener('click',()=>{
   search.value='';view.query='';view.bookId='';view.kind='';view.topicId='';view.questionsOnly=false;
   selectNote(noteKey,{push:true});
   if(!window.matchMedia('(max-width: 760px)').matches){
    const titleNode=detail.querySelector('.rw-note-title');
    titleNode.tabIndex=-1;titleNode.focus({preventScroll:true});detail.scrollIntoView({block:'start'});
   }
  });
  return link;
 }
 function historicalEvidence(candidate){const node=el('details','rw-historical'),label=ui('summary','','historical');node.append(label);for(const [key,snapshot]of Object.entries(candidate?.scope?.sourceSnapshots||{})){const box=el('article'),known=notes.find(n=>n.key===key);box.append(el('h3','',snapshot.title?literalTitle(snapshot):known?title(known):snapshot.bookId),el('time','rw-small',timestamp(snapshot.updatedAt||snapshot.createdAt)));if(snapshot.text)box.append(el('p','',snapshot.text));const quoted=snapshot.quote||snapshot.parts?.map(p=>p.text).join('\n\n');if(quoted){box.append(ui('p','rw-small',snapshot.quoteOrigin==='original'?'original':snapshot.quoteOrigin==='translation'?'translation':'quotation'),el('blockquote','',quoted));}for(const later of snapshot.workspace?.understandings||[])box.append(mark(el('time','rw-small'),()=>timestamp(later.createdAt)),el('p','',later.text));node.append(box);}return node;}
 function nextAction(item){if(!item.next)return null;const note=notes.find(n=>item.noteKeys.includes(n.key));if(item.next==='reread'){const link=ui('a','rw-source','nextReread');if(note){link.referrerPolicy='same-origin';link.href=uiHref(note.href,{keepPageLocale:true});link.addEventListener('click',persist);}else link.setAttribute('aria-disabled','true');return link;}const action=button(item.next==='write'?'nextWrite':'nextQuestion','rw-link',()=>{if(!note)return;view.query='';view.bookId='';view.kind='';view.topicId='';view.questionsOnly=false;selectNote(note.key,{push:true});const target=detail.querySelector(item.next==='write'&&note.kind!=='highlight'?'.rw-editor':'.rw-understanding-form textarea');target?.focus();target?.scrollIntoView({block:'nearest'});});action.disabled=!note;return action;}
 function provenance(candidate){return mark(el('p','rw-small'),()=>t('ws.'+(candidate?.kind==='review'?'reviewKind':candidate?.kind==='compare'?'compareKind':'searchKind'))+' · '+timestamp(candidate?.createdAt));}
 function renderResults(){results.replaceChildren();savedResults.replaceChildren();const pending=(meta.candidates||[]).filter(c=>c.status==='candidate');if(pending.length)results.append(ui('h2','','candidate'));for(const candidate of pending){const box=el('article','rw-candidate');box.append(provenance(candidate));for(const item of candidate.items){const row=el('div','rw-candidate-item');if(item.type)row.append(ui('span','rw-meta',item.type));row.append(el('p','',item.text));const refs=el('div','rw-evidence-list');refs.append(...item.noteKeys.map(evidence));row.append(refs);const action=nextAction(item);if(action)row.append(action);box.append(row);}if(!candidate.items.length)box.append(ui('p','','noEvidence'));const actions=el('div','rw-candidate-actions'),adopt=button('adopt','rw-outline',()=>void change('adopt-candidate',{candidateId:candidate.id}));adopt.disabled=!candidate.items.length;actions.append(adopt,button('dismiss','rw-link',()=>void change('dismiss-candidate',{candidateId:candidate.id})));box.append(historicalEvidence(candidate),actions);results.append(box);}if(meta.relations?.length){savedResults.append(ui('h2','','adopted'));for(const item of meta.relations){const row=el('article','rw-adopted'),candidate=meta.candidates.find(c=>c.id===item.candidateId);row.append(provenance(candidate));if(item.type)row.append(ui('span','rw-meta',item.type));row.append(el('p','',item.text));const action=nextAction(item);if(action)row.append(action);const refs=el('div','rw-evidence-list');refs.append(...item.noteKeys.map(evidence));row.append(historicalEvidence(meta.candidates.find(c=>c.id===item.candidateId)),refs,button('removeRelation','rw-link',()=>void change('remove-relation',{relationId:item.id})));savedResults.append(row);}}prune();}
 function download(contents,type,name){const url=URL.createObjectURL(new Blob([contents],{type})),a=el('a');a.href=url;a.download=name;document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);}
 function exportMarkdown(){
  const {rows,extra}=matchingNotes(),baseUrl=window.location.origin;
  const labels={
   understanding:t('ws.understandings'),annotation:t('ws.annotation'),comment:t('ws.comment'),
   question:t('ws.question'),highlight:t('ws.highlight'),quote:t('ws.quotation'),
   'quote.original':t('ws.original'),'quote.translation':t('ws.translation'),
   source:t('ws.source'),openBook:t('notebook.openBook'),sourceUnavailable:t('ws.unknownSource')
  };
  const sections=[notebookMarkdown(rows,{title:t('ws.notesTitle'),metadata:index.display,baseUrl,labels})];
  if(extra.length)sections.push(reflectionsMarkdown(extra,{baseUrl,title:reflectionTitle,book:item=>booksById.get(item.bookId)}));
  download(sections.join('\n'),'text/markdown;charset=utf-8','leafhour-notes.md');
 }
 async function exportState(){const at=ticket();try{const result=await api(endpoint+'/export');if(alive(at))download(JSON.stringify(result,null,2),'application/json','leafhour-reading-workspace.json');}catch(error){if(alive(at))errorMessage(error);}}
 async function importState(file){if(!file)return;if(file.size>2500000){message('reduceScope',true);return;}if(!window.confirm(t('ws.restoreConfirm')))return;const at=ticket();try{const backup=JSON.parse(await file.text());if(!alive(at))return;const result=await api(endpoint+'/import',{backup,baseRevision:meta.revision});if(!alive(at))return;meta=result;detailKey=null;paint();message('saved');}catch(error){if(alive(at))errorMessage(error);}finally{importFile.value='';}}
 async function loadSummary(){const at=ticket(),revision=++loadRevision;paint();try{const result=await api('/api/library/reading-summary?'+new URLSearchParams({month:view.month,timeZone}));if(!alive(at)||revision!==loadRevision)return;summary=result;paint();}catch(error){if(alive(at)&&revision===loadRevision){failed=true;errorMessage(error);retry.hidden=false;paint();}}}
 async function load(){if(disposed)return;analysis?.abort();analysis=null;checking=false;owner=getOwner();generation++;const at=ticket();failed=false;if(!getSession()?.user){loading=false;paint();return;}loading=true;message('loading');retry.hidden=true;paint();const tasks=await Promise.allSettled([api(endpoint),view.page==='calendar'?loadSummary():Promise.resolve(),loader.load(captureBooks(),{includeArchived:true}),api('/api/library/reflections')]);
  if(!alive(at))return;
  reflectionError=tasks[3].status==='rejected'||!Array.isArray(tasks[3].value?.items);
  if(!reflectionError)reflectionRows=tasks[3].value.items;
  if(tasks[0].status==='fulfilled'){if(!hasLoaded||meta.revision!==tasks[0].value.revision)detailKey=null;meta=tasks[0].value;}else{failed=true;errorMessage(tasks[0].reason);}loading=false;if(tasks[0].status==='fulfilled')hasLoaded=hasLoaded||!(notes.length===0&&(noteLoad.failed.length||noteLoad.archiveFailed));if(!hasLoaded){failed=true;if(tasks[0].status==='fulfilled')message('partial',true);}paint();if(!failed){if(reflectionError||noteLoad.failed.length||noteLoad.archiveFailed)message('partial',true);else{labels.delete(status);status.textContent='';}}retry.hidden=!reflectionError&&!pendingChange&&!failed&&!noteLoad.failed.length&&!noteLoad.archiveFailed;if(tasks[0].status==='fulfilled')restoreReceipt();}
 function paint(){if(disposed)return;intro.hidden=view.page==='notes';abandon.hidden=!pendingChange?.rejected;document.body.dataset.readingWorkspace=view.page;for(const [id,page]of [['library-calendar','calendar'],['library-notebook-open','notes']]){const item=document.getElementById(id);if(item){if(page===view.page)item.setAttribute('aria-current','page');else item.removeAttribute('aria-current');item.removeAttribute('aria-haspopup');item.removeAttribute('aria-controls');}}const signedIn=!!getSession()?.user,waiting=signedIn&&!failed&&(!hasLoaded||view.page==='calendar'&&!summary);arrival.setContext(view.page);if(waiting&&!arrivalPending){arrival.start();arrivalPending=true;}else if(!waiting&&arrivalPending){arrival.finish();arrivalPending=false;}root.setAttribute('aria-busy',String(loading||waiting));status.hidden=waiting;guest.hidden=signedIn;calendar.hidden=!signedIn||!hasLoaded||!summary||view.page!=='calendar';notebook.hidden=!signedIn||!hasLoaded||view.page!=='notes';calendarTab.setAttribute('aria-current',view.page==='calendar'?'page':'false');notesTab.setAttribute('aria-current',view.page==='notes'?'page':'false');document.title=t(view.page==='calendar'?'ws.calendarTitle':'ws.notesTitle')+' · Leafhour';if(signedIn){renderDates();renderDay();renderBooks();paintNotes();renderResults();}relabel();}
 function relabel(){prune();for(const [node,{render,attr}]of labels){if(attr)node.setAttribute(attr,render());else{const value=render();if(node.textContent!==value)node.textContent=value;}}document.title=t(view.page==='calendar'?'ws.calendarTitle':'ws.notesTitle')+' · Leafhour';back.href=uiHref('/library',{keepPageLocale:true});for(const a of root.querySelectorAll('a.rw-source,a.rw-calendar-source'))a.href=uiHref(a.getAttribute('href'),{keepPageLocale:true});}
 function clear(){indexedNotes=indexedMeta=indexedRows=null;reflectionRows=[];index=reflectionIndex([],{},[]);reflectionError=false;readingDetail=false;labels.delete(status);status.textContent='';reflections.clear();if(owner&&!owner.startsWith('guest:')&&owner!==getOwner()){view.noteKey='';view.bookId='';view.topicId='';}analysis?.abort();analysis=null;generation++;loadRevision++;owner=getOwner();hasLoaded=false;loading=false;failed=false;entryFailed=false;notes=[];summary=null;booksById.clear();meta={revision:0,topics:[],recordStates:{},relations:[],candidates:[],capabilities:{}};changeQueue=Promise.resolve();pendingChange=null;try{pendingChange=JSON.parse(storage?.getItem(pendingKey())||'null');}catch{}loader.clear();rowNodes.clear();draftMemory.clear();followMemory.clear();volatileDrafts.clear();selected.clear();scopeRows.clear();scopeList.replaceChildren();scopeQuery.value='';consent.checked=false;
 newTopic.value='';importFile.value='';exports.open=false;
 scopeFingerprint='';displayedScopeIdentity='';shown=100;
 for(const node of [bookChoice,topicChoice,days,dayBody,bookList])node.replaceChildren();
 receipt=null;checking=false;receiptPanel.hidden=true;detailKey=null;undo=null;viewEpoch=crypto.randomUUID();analysisPane.hidden=true;results.replaceChildren();savedResults.replaceChildren();detail.replaceChildren();list.replaceChildren();search.value='';view.query='';paint();}
 search.value=view.query;search.addEventListener('input',()=>{view.query=search.value;shown=100;persist();paintNotes();});for(const [control,key]of [[bookChoice,'bookId'],[kindChoice,'kind'],[topicChoice,'topicId']])control.addEventListener('change',()=>{view[key]=control.value;shown=100;updateUrl();paintNotes();});
 const pop=()=>{const next=readWorkspaceView(window.location.search);if(!next.page)return;readingDetail=!!next.noteKey;view={...view,...next,date:next.date||today(),month:next.month||(next.date||today()).slice(0,7),query:window.history.state?.readingWorkspace?.epoch===viewEpoch?window.history.state.readingWorkspace.query||'':''};search.value=view.query;detailKey=null;paint();void loadSummary();};
 const offLocale=onUiLocaleChange(relabel);window.addEventListener('popstate',pop);window.addEventListener('pagehide',persist);updateUrl();paint();
 return {update(){if(owner!==getOwner())clear();entryFailed=false;void load();},refreshSummary(){if(!disposed&&owner===getOwner()&&view.page==='calendar')void loadSummary();},failEntry(){generation++;loadRevision++;loading=false;failed=true;entryFailed=true;message('error',true);retry.hidden=false;paint();},clear,returnTo:()=>workspaceUrl(routeView(),routeUi()),dispose(){if(disposed)return;reflections.clear();persist();disposed=true;generation++;analysis?.abort();loader.dispose();arrival.dispose();offLocale();window.removeEventListener('popstate',pop);window.removeEventListener('pagehide',persist);root.replaceChildren();labels.clear();draftMemory.clear();followMemory.clear();volatileDrafts.clear();}};
}

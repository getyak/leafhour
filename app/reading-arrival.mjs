import {createPaperCompanion} from './paper-companion.mjs';
import {t,getUiLocale,onUiLocaleChange,uiReady} from './ui-locale.mjs';
import {arrivalExcerpt,libraryArrivalQuote,libraryArrivalPresentation} from './arrival-excerpt.mjs';
import {arrivalCatalog} from './arrival-catalog.mjs';
import {bookCoverLabel,bookCoverSearchText} from './book-cover-ui.mjs';
import {chapterDisplayTitle} from './book-presentation.mjs';
// Short, locally bundled excerpts. Translations retain the catalog's draft status.
const quotes=[
  libraryArrivalQuote,
  {bookId:'gutenberg-walden',title:'瓦尔登湖',author:'亨利·戴维·梭罗',chapter:'经济篇',sourceUrl:'https://www.gutenberg.org/ebooks/205',original:'I should not talk so much about myself if there were anybody else whom I knew as well.',translation:'若我同样了解另一个人，就不会说这么多自己的事。',variant:'literal',status:'draft',passageId:'2d9a76a2e3e8195c-p00013',contentVersion:'2d9a76a2e3e8195c69430516ebd33c4d0757a53ad432ff6186b7b794e6fe99f9'},
  {bookId:'gutenberg-meditations',title:'沉思录',author:'马可·奥勒留',chapter:'卷一 · 第一节',sourceUrl:'https://www.gutenberg.org/ebooks/2680',original:'Of my grandfather Verus I have learned to be gentle and meek, and to refrain from all anger and passion.',translation:'祖父维鲁斯教我待人温和、保持谦逊，不任由怒气和激情支配自己。',variant:'interpretive',status:'draft',passageId:'6977474f82a39dd8-p00055',contentVersion:'6977474f82a39dd88a4af31a59504821658174d33c177732c54357e4d680b96c'}
];
const preparedQuotes=new WeakSet(),quoteMetadata=new WeakMap();
const originalChapterTitles={'gutenberg-alice':'Down the Rabbit-Hole','gutenberg-walden':'Economy','gutenberg-meditations':'THE FIRST BOOK'};

export function arrivalQuote(bookId){
  const match=quotes.find(quote=>quote.bookId===bookId)||(Object.hasOwn(arrivalCatalog,bookId)?arrivalCatalog[bookId]:null);
  if(!match)return null;
  const quote={...match,context:match.context||'书中一句',contextId:quotes.includes(match)?'arrival.context.sentence':'arrival.context.paragraph',sourceLanguage:match.sourceLanguage||'en'};
  preparedQuotes.add(quote);quoteMetadata.set(quote,{book:{bookId:quote.bookId,visibility:'public',title:{zh:quote.title,en:quote.title},author:quote.author,sourceLanguage:quote.sourceLanguage}});return quote;
}

// Only the already-authorized reading response may supply private content.
// No storage, extra request, generated translation or unrelated-book fallback.
export function arrivalBookQuote(book,{bookId,passageId}={}){
  if(!book||typeof book.bookId!=='string'||bookId&&book.bookId!==bookId)return null;
  const text=value=>typeof value==='string'?value.trim():'';
  const title=text(book.title?.zh)||text(book.title?.en)||text(book.title);
  const rows=(book.sections||[]).flatMap(section=>(section.paragraphs||[]).map(paragraph=>({...paragraph,chapterId:section.chapterId})));
  const prepared=book.visibility==='public'?arrivalQuote(book.bookId):null,preparedRow=prepared&&rows.find(row=>row.id===prepared.passageId&&row.original?.includes(prepared.original)),savedTranslation=preparedRow?.translations?.[prepared?.variant]?.text;
  if(preparedRow&&(!passageId||passageId===prepared.passageId)&&prepared.contentVersion===book.contentVersion&&(!savedTranslation||savedTranslation.includes(prepared.translation))){quoteMetadata.set(prepared,{book,chapter:book.chapters?.find(chapter=>chapter.id===preparedRow.chapterId)});return prepared;}
  const requested=rows.find(row=>row.id===passageId),start=rows.find(row=>row.id===book.readingStart?.passageId);
  const paragraph=[requested,start,...rows].find(row=>text(row?.original).length>=20);
  const original=paragraph?text(paragraph.original):null;
  const chapter=book.chapters?.find(row=>row.id===paragraph?.chapterId);
  const quote={bookId:book.bookId,title,author:text(book.author),chapter:text(chapter?.title?.zh)||text(chapter?.title?.en)||text(chapter?.title),original:original?arrivalExcerpt(original):null,translation:null,sourceLanguage:text(book.sourceLanguage)||'und',context:'书中一段',contextId:'arrival.context.paragraph',passageId:paragraph?.id||null,contentVersion:book.contentVersion||null};quoteMetadata.set(quote,{book,chapter});return quote;
}

// Completion never waits for an animation. Tickets isolate retries from late work.
export function createArrivalLifecycle({render,schedule=setTimeout,cancel=clearTimeout,slowAfter=8000}){
  let sequence=0,pending=false,timer;
  const stopTimer=()=>{if(timer!==undefined)cancel(timer);timer=undefined;};
  return {
    get pending(){return pending;},
    start(){
      stopTimer();const ticket=++sequence;pending=true;
      render({phase:'loading',slow:false});
      timer=schedule(()=>{if(pending&&ticket===sequence)render({phase:'loading',slow:true});},slowAfter);
      return ticket;
    },
    finish(ticket){
      if(ticket!==sequence||!pending)return false;
      pending=false;stopTimer();render({phase:'hidden',slow:false});return true;
    },
    dispose(){pending=false;stopTimer();}
  };
}

export {createPaperCompanion} from './paper-companion.mjs';

const mounted=new WeakMap();
export function mountReadingArrival(root){
  if(mounted.has(root))return mounted.get(root);
  const doc=root.ownerDocument,win=doc.defaultView,library=['library','calendar','notes'].includes(root.dataset.readingArrival);
  let contextTarget=library?root.dataset.readingArrival:'reader';
  const node=(tag,className,text)=>{const element=doc.createElement(tag);element.className=className;if(text!==undefined)element.textContent=text;return element;};
  const query=new URLSearchParams(win.location.search),selectedBookId=query.get('book');
  const initialQuote=library?{...arrivalQuote('gutenberg-alice'),context:'书房拾句',contextId:'arrival.context.library'}:arrivalQuote(selectedBookId);
  root.classList.add('reading-arrival');root.classList.toggle('arrival-library',library);
  root.removeAttribute('role');
  const scene=createPaperCompanion(doc);
  const greeting=node('p','arrival-greeting'),context=node('p','arrival-context'),text=node('blockquote','arrival-quote');
  const original=node('p','arrival-original'),source=node('p','arrival-source');
  // The library's bundled welcome excerpt is authored presentation, so its
  // display follows the interface language. Requested book content stays
  // literal. Neither path restarts the arrival lifecycle or its timers.
  const model={quote:initialQuote,view:{phase:'loading',slow:false},disposed:false};
  let provenanceNode=null;
  function paintChrome(){
    const locale=getUiLocale();root.setAttribute('lang',locale);
    greeting.textContent=t(contextTarget==='calendar'?'ws.calendarTitle':contextTarget==='notes'?'ws.notesTitle':'arrival.greeting.'+(library?'library':'reader'));
    retry.textContent=t('arrival.retry');
    const view=model.view;
    status.textContent=view.phase==='hidden'?'':view.slow?t('arrival.slow',{target:t('arrival.target.'+contextTarget)}):t('arrival.status.'+contextTarget);
    const quote=model.quote,metadata=quote&&quoteMetadata.get(quote),publicBook=metadata?.book.visibility==='public'&&bookCoverSearchText(metadata.book)?metadata.book:null,identity=publicBook?bookCoverLabel(publicBook,locale):null,opening=quote?.title&&!quote.original;
    if(opening)context.textContent=t('arrival.context.opening',{title:identity?.title||quote.title});
    else context.textContent=t(quote?.contextId||'arrival.context.book');
    let translated=!!quote?.translation;
    if(library&&quote?.original){
      const presentation=libraryArrivalPresentation(locale);translated=!!presentation.original;
      text.textContent=presentation.text;text.lang=presentation.lang;
      original.hidden=!translated;original.textContent=presentation.original;
      source.lang=presentation.lang;source.textContent=presentation.source;
      if(provenanceNode)source.append(provenanceNode);
    }else if(quote?.original){
      if(preparedQuotes.has(quote)){
        const layer=query.get('layer'),explicit=layer==='original'||layer==='literal'||layer==='interpretive';
        translated=!!quote.translation&&(query.get('sample')==='zh'&&!explicit||layer===quote.variant||!explicit&&locale.startsWith('zh'));
        const value=translated?'“'+quote.translation+'”':quote.original;if(text.textContent!==value)text.textContent=value;text.lang=translated?'zh-Hans':quote.sourceLanguage||'und';original.hidden=!translated;original.textContent=translated?quote.original:'';
      }
      if(identity){const chapter=metadata.chapter?chapterDisplayTitle(publicBook,metadata.chapter,locale):locale.startsWith('zh')?quote.chapter:originalChapterTitles[quote.bookId]||quote.chapter,caption=[identity.author,identity.title,chapter].filter(Boolean).join(' · ');source.textContent=caption;source.lang=publicBook.sourceLanguage==='zh'&&!locale.startsWith('zh')?'und':locale;if(provenanceNode)source.append(provenanceNode);}
    }
    if(provenanceNode){provenanceNode.lang=locale;provenanceNode.textContent=translated?t('arrival.provenance.'+(quote.variant==='literal'?'literal':'interpretive')):t('arrival.provenance.original');}
  }
  function showQuote(quote){
    model.quote=quote||null;provenanceNode=null;
    text.hidden=!quote?.original;text.textContent=quote?.original?'“'+(quote.translation||quote.original)+'”':'';text.lang=quote?.translation?'zh':quote?.sourceLanguage||'und';
    original.hidden=!quote?.translation;original.textContent=quote?.translation?quote.original:'';original.lang=quote?.sourceLanguage||'und';
    source.hidden=!quote?.original;source.lang='und';source.textContent=quote?.original?(quote.author?quote.author+' ':'')+'《'+quote.title+'》'+(quote.chapter?' · '+quote.chapter:''):'';
    if(quote?.original){const provenance=node('span','arrival-provenance');provenanceNode=provenance;source.append(provenance);}
    paintChrome();
  }
  const status=node('p','arrival-status');status.setAttribute('role','status');status.setAttribute('aria-live','polite');
  const retry=node('button','arrival-retry');retry.type='button';retry.hidden=true;const onRetry=()=>win.location.reload();retry.addEventListener('click',onRetry);
  root.replaceChildren(scene,greeting,context,text,original,source,status,retry);showQuote(initialQuote);
  const lifecycle=createArrivalLifecycle({render:view=>{
    model.view=view;root.hidden=view.phase==='hidden';root.dataset.arrivalState=view.phase;
    retry.hidden=!view.slow||view.phase==='hidden';
    if(!model.disposed)paintChrome();
  }});
  function updateLabels(){if(!model.disposed)paintChrome();}
  const offLocale=onUiLocaleChange(updateLabels);void uiReady.then(updateLabels);
  paintChrome();
  let current;
  const controller={
    setContext(context){if(!library||!['library','calendar','notes'].includes(context))return;contextTarget=context;root.dataset.readingArrival=context;paintChrome();},
    start(){showQuote(initialQuote);current=lifecycle.start();return current;},
    setBook(book,ticket=current){if(library||ticket!==current||!lifecycle.pending)return false;const quote=arrivalBookQuote(book,{bookId:selectedBookId,passageId:query.get('passage')});if(!quote)return false;showQuote(quote);return true;},
    finish(ticket=current){return lifecycle.finish(ticket);},
    updateLabels,
    dispose(){if(model.disposed)return;model.disposed=true;offLocale();lifecycle.dispose();retry.removeEventListener('click',onRetry);mounted.delete(root);}
  };
  mounted.set(root,controller);controller.start();return controller;
}

// Independent of reader-api's session request: the companion appears during auth too.
if(typeof document!=='undefined'){
  for(const root of document.querySelectorAll('[data-reading-arrival]'))mountReadingArrival(root);
  const pause=()=>document.documentElement.classList.toggle('arrival-paused',document.hidden);
  document.addEventListener('visibilitychange',pause);window.addEventListener('pagehide',()=>document.documentElement.classList.add('arrival-paused'));window.addEventListener('pageshow',pause);pause();
}

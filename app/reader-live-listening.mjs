import {bookCoverLabel,paintBookCover,paintBookIdentity} from './book-cover-ui.mjs';
import {readingBookUrl} from './library-workspace.mjs';
import {textRange} from './paragraph-anchor.mjs';
import {passagePresentation,sourceLineatedNodes} from './passage-layers.mjs';
import {createLocalSpeech,sentenceSlices} from './live-speech.mjs';

export function captureListeningCaret(document,event,prose,passageId){
  const caret=document.caretPositionFromPoint?.(event.clientX,event.clientY);
  const fallback=caret?null:document.caretRangeFromPoint?.(event.clientX,event.clientY);
  const node=caret?.offsetNode||fallback?.startContainer,offset=caret?.offset??fallback?.startOffset;
  if(!node||!prose.contains(node))return null;
  const range=document.createRange();
  range.selectNodeContents(prose);range.setEnd(node,offset);
  return {passageId,offset:range.toString().length,layer:prose.dataset.readingLayer};
}
export function selectionRangeRect(window,chapterText,excerpt,getProse){
  const selection=window.getSelection();
  if(!selection||selection.isCollapsed||selection.rangeCount!==1){
    const rects=excerpt?.parts.flatMap(part=>{
      const textPart=excerpt.targetLanguage?{...part,targetLanguage:excerpt.targetLanguage}:part;
      const prose=getProse(textPart);
      if(!prose||prose.textContent.slice(part.start,part.end)!==part.text)return [];
      const range=textRange(prose.ownerDocument,prose,part.start,part.end);
      return [...(range?.getClientRects()||[])];
    })||[];
    return rects.find(rect=>rect.bottom>80&&rect.top<window.innerHeight-60)||rects[0]||null;
  }
  const range=selection.getRangeAt(0),node=range.commonAncestorContainer;
  if(!chapterText.contains(node.nodeType===3?node.parentElement:node))return null;
  const rect=range.getBoundingClientRect();
  return rect.width||rect.height?rect:null;
}
// Alternate translations have narration actions but are not quote snapshots.
export function createNarrationSelectionToolbar({document,beforeShow,didShow}){
  let selection=null,restore=null;
  function clear(){selection=null;restore?.();restore=null;}
  return {
    get current(){return selection;},
    clear,
    show(candidate){
      if(!candidate)return false;
      if(selection&&JSON.stringify(selection)===JSON.stringify(candidate))return true;
      clear();
      beforeShow();
      selection=candidate;
      const tools=document.getElementById('paragraph-tools');
      const actions=tools.querySelectorAll(':scope > :not(#show-audio,#more-actions,#paragraph-more),#paragraph-more > :not(#listen-from-here)');
      const display=Array.from(actions,({style})=>[style,style.getPropertyValue('display'),style.getPropertyPriority('display')]);
      for(const [style] of display)style.setProperty('display','none','important');
      restore=()=>{for(const [style,value,priority] of display)style.setProperty('display',value,priority);};
      tools.dataset.excerpt=String(candidate.excerpt);
      for(const part of candidate.parts)document.getElementById(part.passageId)?.classList.add('is-selected');
      didShow(candidate.parts[0].passageId);
      return true;
    },
    snapshot(target,getQuote,isExcerpt){
      if(selection)return selection.targetLanguage===target?structuredClone(selection):null;
      try{
        const quote=getQuote();
        return quote?{...quote,excerpt:isExcerpt}:null;
      }catch{return null;}
    }
  };
}
const quotePart=part=>({...part,language:part.layer==='original'?'en':'zh'});

export function mountReaderLiveListening({document,window,getReader,fetchShelf,announce,getUiLocale,onUiLocaleChange,t,uiHref,
  getPassage,getViewport,getStart,getProse,revealPart,navigate}) {
  function listeningText(id,{layer,variant,targetLanguage}){
    const paragraph=getPassage(id),reader=getReader();
    if(!paragraph||paragraph.unloaded)return null;
    const {layers:[prose]}=passagePresentation(paragraph,{mode:layer==='translation'?'zh':'en',variant,
      sourceLanguage:reader.getBook().sourceLanguage,targetLanguage});
    return prose?.text?.trim()?{passageId:id,chapterId:paragraph.chapterId,layer:prose.kind,locale:prose.lang,variant,
      targetLanguage:prose.kind==='translation'?targetLanguage:undefined,text:prose.text}:null;
  }
  function listeningStart(fromSelection){
    const {caret,excerpt,textSelection}=getStart();
    const selected=fromSelection&&excerpt?.parts?.[0],point=fromSelection&&caret;
    const id=selected?.passageId||point?.passageId||getReader().getAnchor()?.passageId;
    const nodes=[...(document.getElementById(id)?.querySelectorAll('p[data-reading-layer]')||[])].filter(node=>node.getClientRects().length);
    const layer=point?.layer||(selected&&(selected.language==='en'?'original':'translation'));
    const prose=nodes.find(node=>node.dataset.readingLayer===layer)||nodes[0];
    if(!prose)return null;
    const result=listeningText(id,{layer:prose.dataset.readingLayer,variant:prose.dataset.variant,targetLanguage:prose.dataset.translationTarget});
    if(!result||result.text!==prose.textContent)return null;
    let offset=point?.offset??(selected&&textSelection?selected.start:null);
    if(offset==null&&!fromSelection){
      const bounds=getViewport();
      offset=sentenceSlices(result.text,result.locale).find(part=>[...(textRange(document,prose,part.start,part.end)?.getClientRects()||[])].some(rect=>
        rect.bottom>bounds.top&&(bounds.left===undefined||rect.right>bounds.left&&rect.left<bounds.right)))?.start;
    }
    return {...result,offset:Math.min(offset??0,result.text.length-1)};
  }
  const stylesheet=document.createElement('link');
  stylesheet.rel='stylesheet';
  stylesheet.href='/reader-live-listening.css';
  document.head?.append(stylesheet);
  const bar=document.createElement('section'),shelf=document.createElement('dialog');
  bar.className='live-listening-bar';
  bar.id='reader-live-listening';
  bar.setAttribute('aria-label',t('liveListening.player'));
  bar.hidden=true;
  const elements=[];
  function control(id,action,parent=bar){
    const button=document.createElement('button');
    button.type='button';
    if(id){button.textContent=t(id);elements.push([button,id]);}
    button.addEventListener('click',action);
    parent.append(button);
    return button;
  }
  const toggle=control(null,()=>desired?pause():resume());
  toggle.className='live-listening-toggle';
  const context=document.createElement('span'),title=document.createElement('strong'),line=document.createElement('span');
  context.className='live-listening-context';
  context.append(title,line);
  bar.append(context);
  const source=control('liveListening.return',()=>void returnToSentence());
  const ask=control('liveListening.ask',askSentence);
  source.className='live-listening-source';
  ask.className='live-listening-ask';
  const close=control(null,closePlayer);
  close.textContent='×';
  close.className='live-listening-close';
  document.body.append(bar,shelf);

  shelf.className='live-listening-shelf';
  const shelfHeader=document.createElement('header'),shelfTitle=document.createElement('h1'),full=document.createElement('a');
  shelfTitle.id='live-listening-shelf-title';
  shelf.setAttribute('aria-labelledby',shelfTitle.id);
  const cards=document.createElement('ul'),shelfStatus=document.createElement('p');
  cards.className='live-listening-shelf-books';
  shelfStatus.setAttribute('role','status');
  shelfHeader.append(shelfTitle,full);
  shelf.append(shelfHeader,shelfStatus,cards);
  let shelfRequest=null,shelfTrigger=null;
  let edition=null,position=null,spoken=null,desired=false,phase='paused',generation=0,following=true;
  const output=createLocalSpeech(window,{
    onStart:active=>{
      if(active!==position||!desired||!ownsBook())return;
      spoken=active;
      phase='playing';
      paint();
      if(following&&!document.hidden&&!shelf.open&&!document.querySelector('dialog[open]'))void reveal(active,{onlyIfHidden:true});
    },
    onPause:active=>{if(active===position&&desired){phase='waiting';paint();}},
    onEnd:active=>{if(active===position&&desired&&ownsBook())void next();},
    onError:()=>{pause();phase='error';paint();announce(t('liveListening.unavailable'));},
  });
  const listeners=[];
  function listen(target,type,action,options){
    target?.addEventListener(type,action,options);
    if(target)listeners.push(()=>target.removeEventListener(type,action,options));
  }
  function ownsBook(){
    const reader=getReader(),book=reader?.getBook();
    return edition&&book&&book.bookId===edition.bookId&&book.contentVersion===edition.contentVersion&&reader.getOwner()===edition.owner;
  }
  function sentenceRange(active){
    const prose=getProse(quotePart(active));
    if(!prose||prose.textContent.slice(active.start,active.end)!==active.text)return null;
    return textRange(document,prose,active.start,active.end);
  }
  function highlight(){
    const registry=window.CSS?.highlights;
    if(!registry||typeof window.Highlight!=='function')return;
    const current=phase==='playing'&&spoken&&ownsBook()&&!shelf.open&&sentenceRange(spoken);
    if(current)registry.set('leafhour-speaking',new window.Highlight(current));
    else registry.delete('leafhour-speaking');
  }
  function displaySentence(sentence){
    if(!sentence)return '';
    const prose=getProse(quotePart(sentence));
    if(!prose?.querySelector('.source-syntax'))return sentence.text;
    const fragments=sourceLineatedNodes(prose,sentence.text,sentence.start,document);
    return fragments.filter(node=>!node.classList?.contains('source-syntax')).map(node=>node.textContent).join('');
  }
  function paint(){
    const current=spoken||position;
    bar.hidden=!current;
    toggle.textContent=desired?'Ⅱ':'▶';
    toggle.setAttribute('aria-label',t(desired?'audio.pause':'audio.play'));
    close.setAttribute('aria-label',t('liveListening.close'));
    toggle.disabled=!current||phase==='ended';
    ask.disabled=!spoken||!ownsBook()||spoken.targetLanguage&&spoken.targetLanguage!=='zh';
    source.disabled=!current;
    title.textContent=edition?bookCoverLabel(edition.book,getUiLocale()).title:'';
    line.textContent=phase==='error'?t('liveListening.unavailable'):phase==='ended'?t('liveListening.finished'):displaySentence(current);
    if(current?.locale)line.lang=current.locale;
    highlight();
  }
  function pause(){
    generation++;
    desired=false;
    phase='paused';
    output.cancel();
    paint();
  }
  function closePlayer(){
    const returnFocus=bar.contains(document.activeElement);
    pause();
    edition=position=spoken=null;
    paint();
    if(shelf.open){shelf.close();return;}
    if(returnFocus)document.getElementById('book-page')?.focus({preventScroll:true});
  }
  function publishAudioOwner(){
    document.dispatchEvent(new CustomEvent('leafhour:audio-takeover',{detail:'source'}));
  }
  function playCurrent(){
    if(!position||!ownsBook()||!desired)return;
    phase='waiting';
    paint();
    try{getReader()?.saveListeningPosition?.({passageId:position.passageId,layer:position.layer==='original'?'original':position.variant,targetLanguage:position.targetLanguage,layerOffset:position.start});}catch{}
    output.speak(displaySentence(position)||position.text,position.locale,position);
  }
  function start({fromSelection=false}={}){
    const reader=getReader(),book=reader?.getBook();
    if(!book)return;
    const start=listeningStart(fromSelection);
    const slices=start&&sentenceSlices(start.text,start.locale);
    const index=slices?.findIndex(part=>part.end>start.offset);
    if(!start||index<0||!slices?.length){announce(t('liveListening.noText'));return;}
    pause();
    edition={book,bookId:book.bookId,contentVersion:book.contentVersion,owner:reader.getOwner(),
      rows:book.sections.flatMap(section=>section.paragraphs.map(row=>({id:row.id,chapterId:section.chapterId}))),
      layer:start.layer,variant:start.variant,targetLanguage:start.targetLanguage};
    const row=edition.rows.findIndex(item=>item.id===start.passageId);
    if(row<0)return;
    position={...start,...slices[index],row};
    spoken=null;
    following=true;
    desired=true;
    reader.dismissTools();
    publishAudioOwner();
    playCurrent();
    toggle.focus({preventScroll:true});
  }
  function resume(){
    if(!ownsBook()||!position)return;
    // The last acknowledged sentence remains resumable if the browser paused
    // or failed before starting its successor.
    if(phase==='error'&&spoken)position=spoken;
    desired=true;
    publishAudioOwner();
    playCurrent();
  }
  async function next(){
    const reader=getReader(),ticket=++generation,active=position;
    const current=()=>desired&&generation===ticket&&ownsBook();
    try{
      for(let row=active.row;row<edition.rows.length;row++){
        const id=edition.rows[row].id;
        await reader.ensurePassages([id]);
        if(!current())return;
        const passage=listeningText(id,edition);
        if(!passage)continue;
        const sentence=sentenceSlices(passage.text,passage.locale).find(part=>row!==active.row||part.start>=active.end);
        if(!sentence)continue;
        position={...passage,...sentence,row};
        playCurrent();
        return;
      }
      desired=false;
      phase='ended';
      paint();
    }catch{
      if(current()){pause();phase='error';paint();announce(t('liveListening.unavailable'));}
    }
  }
  async function reveal(active,{onlyIfHidden=false}={}){
    const valid=()=>ownsBook()&&(active===spoken||active===position)&&!shelf.open;
    if(!valid())return false;
    if(onlyIfHidden){
      const rect=sentenceRange(active)?.getClientRects()[0];
      const bounds=document.body.dataset.paginated==='true'?document.getElementById('reading-pages').getBoundingClientRect():{top:70,bottom:window.innerHeight-120};
      if(rect&&rect.top>=bounds.top&&rect.bottom<=bounds.bottom&&(bounds.left===undefined||rect.left>=bounds.left&&rect.right<=bounds.right))return true;
    }
    try{
      const part=quotePart(active);
      if(getProse(part)?.getClientRects().length&&revealPart(part))return true;
      const lookup=active.targetLanguage&&active.targetLanguage!=='zh'?{origin:getReader().getAnchor?.()}:{layer:active.layer==='original'?'original':active.variant};
      return await navigate(part,lookup,valid)&&valid()&&revealPart(part);
    }catch{return false;}
    finally{if(valid())highlight();}
  }
  async function returnToSentence(){
    const active=spoken||position;
    if(!active)return;
    following=true;
    if(shelf.open)shelf.close();
    const readingPage=document.getElementById('book-page');
    readingPage?.focus({preventScroll:true});
    // Closing a modal may restore focus and scroll synchronously.
    if(!await reveal(active))announce(t('liveListening.noText'));
  }
  function askSentence(){
    if(!spoken||!ownsBook())return;
    const reader=getReader(),active=spoken;
    pause();
    if(shelf.open)shelf.close();
    const detail={bookId:edition.bookId,ownerId:edition.owner==='guest'?null:edition.owner,passageId:active.passageId,
      draft:t('liveListening.askPrompt'),excerpt:{bookId:edition.bookId,contentVersion:edition.contentVersion,
        chapterId:active.chapterId,parts:[{passageId:active.passageId,language:active.layer==='original'?'en':'zh',
          variant:active.variant,targetLanguage:active.targetLanguage,start:active.start,end:active.end,text:active.text}]},
      liveSentence:true,focusOnClose:()=>{toggle.focus({preventScroll:true});return document.activeElement===toggle;}};
    if(reader.getBook().contentVersion===edition.contentVersion)document.dispatchEvent(new CustomEvent('reader:audio-question',{detail}));
  }
  async function openShelf(trigger){
    if(shelf.open)return;
    shelfTrigger=trigger;
    full.href=trigger.href;
    shelf.append(bar);
    shelf.showModal();
    full.focus({preventScroll:true});
    highlight();
    cards.replaceChildren();
    shelfStatus.textContent=t('reader.shell.loading');
    const request=new AbortController();
    shelfRequest=request;
    try{
      const response=await fetchShelf('/api/library?view=books',{signal:request.signal});
      if(!response.ok)throw Error('Shelf unavailable');
      const {books,user}=await response.json();
      if((user?.id||'guest')!==edition?.owner)throw Error('Shelf account changed');
      if(request.signal.aborted||!shelf.open||!ownsBook())return;
      shelfStatus.textContent='';
      const rows=[books.find(book=>book.bookId===edition.bookId)||edition.book,...books.filter(book=>book.bookId!==edition.bookId)];
      for(const book of rows){
        const card=document.createElement('li'),link=document.createElement('a'),cover=document.createElement('span'),name=document.createElement('span');
        link.href=uiHref(readingBookUrl(book));
        if(book.bookId===edition.bookId){
          link.addEventListener('click',event=>{if(plainClick(event)){event.preventDefault();void returnToSentence();}});
        }
        cover.className='live-listening-cover';
        cover.setAttribute('aria-hidden','true');
        // Private imports have a local typographic cover on this shelf.
        paintBookCover(cover,book.visibility==='private'?{...book,source:undefined}:book);
        paintBookIdentity(name,book);
        link.append(cover,name);card.append(link);cards.append(card);
      }
    }catch{
      if(!request.signal.aborted&&shelf.open)shelfStatus.textContent=t('ui.generic.error');
    }
  }
  const plainClick=event=>!event.defaultPrevented&&event.button===0&&!event.metaKey&&!event.ctrlKey&&!event.shiftKey&&!event.altKey;
  listen(document,'click',event=>{
    const link=event.target?.closest?.('a[href]');
    if(!position||!ownsBook()||!link?.matches('.reader-navigation a')||!plainClick(event))return;
    const url=new URL(link.href);
    if(url.origin!==window.location.origin||url.pathname!=='/library'||[...url.searchParams.keys()].some(key=>key!=='ui'))return;
    event.preventDefault();
    void openShelf(link);
  });
  listen(shelf,'close',()=>{
    if(shelf.open)return;
    shelfRequest?.abort();shelfRequest=null;
    cards.replaceChildren();document.body.append(bar);
    highlight();
    if(document.activeElement===document.body)shelfTrigger?.focus({preventScroll:true});
    shelfTrigger=null;
  });
  listen(document,'leafhour:audio-takeover',event=>{if(event.detail!=='source'&&desired)pause();});
  for(const event of ['reader:layout','reader:chapter','reader:page','reader:chat-layout'])listen(document,event,()=>highlight());
  listen(document,'visibilitychange',()=>{if(!document.hidden){highlight();if(following&&desired&&spoken)void reveal(spoken,{onlyIfHidden:true});}});
  for(const event of ['wheel','touchmove','keydown'])listen(document,event,input=>{
    if(!input.target.closest?.('.live-listening-bar')&&(event!=='keydown'||['ArrowDown','ArrowUp','ArrowLeft','ArrowRight','PageDown','PageUp','Home','End',' '].includes(input.key)))following=false;
  },{passive:true});
  listen(document,'reader:session-changed',()=>{if(shelf.open)shelf.close();closePlayer();});
  listen(window,'pagehide',()=>pause());
  for(const [id,fromSelection] of [['listen-current-sentence',false],['listen-selected-sentence',true]]){
    const button=document.getElementById(id);
    if(!button)continue;
    button.hidden=!output.available;
    listen(button,'click',()=>start({fromSelection}));
  }
  const updateLabels=()=>{
    for(const [button,id] of elements)button.textContent=t(id);
    shelfTitle.textContent=t('nav.library');
    full.textContent=t('liveListening.fullLibrary');
    bar.setAttribute('aria-label',t('liveListening.player'));
    paint();
  };
  const offLocale=onUiLocaleChange(updateLabels);updateLabels();
  return {dispose(){pause();shelfRequest?.abort();offLocale();for(const release of listeners)release();bar.remove();shelf.remove();stylesheet.remove();}};
}

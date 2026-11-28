import {mountReaderCharacterContext} from './reader-character-context.mjs';
import {mountReaderIllustration} from './reader-illustration.mjs';
import {hasCloseReading,uniqueQuoteRange,watchQuote} from './reader-close-reading-source.mjs';
const watchNote={
  en:{title:'Why is Alice only surprised when she sees the watch?',body:'The Rabbit’s voice seems ordinary to Alice at first. It is the familiar gesture of taking a watch from a pocket that makes her realise she has never seen a rabbit do this. Then she gets up and follows it.'},
  'zh-Hans':{title:'她为什么直到看到怀表才觉得奇怪？',body:'兔子开口时，爱丽丝还觉得理所当然。直到它从背心口袋掏出怀表，这个太像人的动作才让她意识到，自己从没见过这样的兔子。她这才起身追了上去。'},
  'zh-Hant':{title:'她為什麼直到看到懷錶才覺得奇怪？',body:'兔子開口時，愛麗絲還覺得理所當然。直到牠從背心口袋掏出懷錶，這個太像人的動作才讓她意識到，自己從沒見過這樣的兔子。她這才起身追了上去。'},
  ja:{title:'なぜアリスは懐中時計を見て初めて驚いたのか？',body:'ウサギが口をきいても、アリスは初めのうち当然のように受け止めます。ところが、チョッキのポケットから懐中時計を出すという人間らしい仕草を見て、こんなウサギは見たことがないと気づき、立ち上がって追いかけます。'},
};

export function closeReadingFor(book,passage,locale){
  if(!hasCloseReading(book,passage))return null;
  return {...(watchNote[locale]||watchNote.en),quote:watchQuote};
}

const ui='reader.closeReading.';
const variants=['literal','interpretive'];

export function loadCloseReadingStyles(document){
  const link=document.createElement('link');
  link.rel='stylesheet';
  link.href='/reader-close-reading.css';
  return new Promise((resolve,reject)=>{
    link.addEventListener('load',resolve,{once:true});
    link.addEventListener('error',()=>{link.remove();reject(Error('Close reading styles unavailable'));},{once:true});
    document.head.append(link);
  });
}

export function mountCloseReading({document,getBook,getLocale,getPassage,translate,beforeOpen,captureAnchor,restoreAnchor,textRange,pagination,ask,onClose,announce,closeContents,askEvidence}){
  const view=document.defaultView;
  const illustration=mountReaderIllustration({document,getBook,getPassage,translate});
  let activeId,location,dialog,returnButton;
  const character=mountReaderCharacterContext({document,getReader:()=>view.marginaliaReader,getBook,getPassage,
    getOrigin:()=>location?.anchor,translate,beforeOpen,onClose,announce,closeContents,askEvidence});
  const getNote=passage=>closeReadingFor(getBook(),passage,getLocale());
  const make=(tag,className,text)=>{
    const node=document.createElement(tag);
    node.className=className;
    if(text)node.textContent=text;
    if(tag==='button')node.type='button';
    return node;
  };
  const marker=id=>document.getElementById(id)?.querySelector('.close-reading-marker');

  function clearLocation(){
    location?.clear?.();
    location=null;
    if(returnButton)returnButton.hidden=true;
  }

  function close({focus=true}={}){
    if(!dialog?.open)return;
    dialog.close();
    if(focus){
      dialog.querySelector('details').open=false;
      marker(activeId)?.focus({preventScroll:true});
    }
    activeId=null;
  }

  function findSource(id,quote){
    const source=document.getElementById(id)?.querySelector('p[data-reading-layer="original"]');
    const offsets=source?.getClientRects().length&&uniqueQuoteRange(source.textContent,quote);
    return offsets?textRange(document,source,offsets.start,offsets.end):null;
  }

  function locateSource(id,quote){
    const node=document.getElementById(id);
    if(!node)return null;
    const range=findSource(id,quote),rect=range?.getClientRects()[0]||node.getClientRects()[0];
    if(!rect)return null;
    const highlights=view.CSS?.highlights,key='close-reading-source';
    if(range&&highlights&&view.Highlight)highlights.set(key,new view.Highlight(range));
    else node.classList.add('close-reading-source');
    if(pagination.active)pagination.revealRect(rect,id);
    else view.scrollBy({top:rect.top-Math.min(190,view.innerHeight*.27),behavior:'instant'});
    return ()=>{highlights?.delete(key);node.classList.remove('close-reading-source');};
  }

  function createSurface(){
    dialog=make('dialog','reader-close-reading');
    dialog.id='reader-close-reading';
    dialog.setAttribute('aria-labelledby','reader-close-reading-title');
    dialog.addEventListener('cancel',event=>{event.preventDefault();close();});
    dialog.addEventListener('close',onClose);
    returnButton=make('button','close-reading-return');
    returnButton.hidden=true;
    returnButton.addEventListener('click',()=>{
      if(!location)return;
      const {id,anchor}=location;
      clearLocation();
      restoreAnchor(anchor);
      open(id);
    });
    document.body.append(dialog,returnButton);
  }

  function render(note,passage){
    const previousFocus=dialog.contains(document.activeElement)?document.activeElement.getAttribute('data-close-reading-focus'):null;
    const compareOpen=dialog.querySelector('details')?.open||false;
    const scrollTop=dialog.scrollTop;
    const closeButton=make('button','close-reading-dismiss','×');
    closeButton.setAttribute('aria-label',translate('reader.shell.close'));
    closeButton.dataset.closeReadingFocus='close';
    closeButton.autofocus=true;
    closeButton.addEventListener('click',()=>close());
    const title=make('h2','close-reading-title',note.title);
    title.id='reader-close-reading-title';
    const header=make('header','close-reading-head');
    header.append(make('span','close-reading-kicker',translate(ui+'label')),closeButton);
    const citation=make('figure','close-reading-citation');
    const quote=make('blockquote','',note.quote);
    quote.lang='en';
    citation.append(make('figcaption','',translate('share.artifact.originalEn')),quote);
    const source=make('button','close-reading-text-button',translate(ui+(findSource(passage.id,note.quote)?'locate':'passage')));
    source.dataset.closeReadingFocus='source';
    source.addEventListener('click',()=>{
      const id=activeId,anchor=captureAnchor();
      close({focus:false});
      location={id,anchor};
      const clear=locateSource(id,note.quote);
      if(!clear){clearLocation();marker(id)?.focus({preventScroll:true});return;}
      location.clear=clear;
      location.scrollTop=view.scrollY;
      returnButton.textContent=translate(ui+'back');
      returnButton.hidden=false;
      returnButton.focus({preventScroll:true});
    });
    citation.append(source);

    const compare=make('details','close-reading-compare');
    compare.open=compareOpen;
    const summary=make('summary','',translate(ui+'compare'));
    summary.dataset.closeReadingFocus='compare';
    compare.append(summary);
    for(const variant of variants){
      const translation=passage.translations?.[variant],draft=translation?.status==='draft'?translate('share.artifact.draftSuffix'):'';
      const block=make('section','close-reading-translation');
      const text=make('p',translation?.text?'':'close-reading-unavailable',translation?.text||translate(ui+'unavailable'));
      if(translation?.text)text.lang='zh-Hans';
      block.append(make('h3','',translate('share.artifact.'+variant)+draft),text);
      compare.append(block);
    }

    const question=make('button','close-reading-ask',translate(ui+'ask'));
    question.dataset.closeReadingFocus='ask';
    question.addEventListener('click',()=>{
      const id=activeId;
      close({focus:false});
      marker(id)?.focus({preventScroll:true});
      ask(id,note.title);
    });
    dialog.replaceChildren(header,title,make('p','close-reading-body',note.body),citation,compare,question);
    if(dialog.open){
      dialog.scrollTop=scrollTop;
      (dialog.querySelector('[data-close-reading-focus="'+previousFocus+'"]')||closeButton).focus({preventScroll:true});
    }else dialog.scrollTop=0;
  }

  function open(id){
    const passage=getPassage(id),note=getNote(passage);
    if(!note||!marker(id)?.getClientRects().length||dialog?.open)return;
    beforeOpen();
    clearLocation();
    if(!dialog)createSurface();
    activeId=id;
    render(note,passage);
    dialog.showModal();
  }

  function refresh(){
    illustration.refresh();character.refresh();
    if(dialog?.open){
      const passage=getPassage(activeId),note=getNote(passage);
      if(note)render(note,passage);else close();
    }
    if(location)returnButton.textContent=translate(ui+'back');
  }

  return {
    open,openIllustration:illustration.open,openCharacter:character.open,openEncountered:character.openEncountered,refresh,clearLocation,
    onScroll(){if(location&&!pagination.active&&Math.abs(view.scrollY-location.scrollTop)>1)clearLocation();},
    get progressAnchor(){return location?.anchor;},
    reset(){illustration.reset();character.reset();close({focus:false});clearLocation();},
    dispose(){this.reset();character.dispose();dialog?.remove();returnButton?.remove();},
  };
}

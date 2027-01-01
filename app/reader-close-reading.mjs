import {mountReaderCharacterContext} from './reader-character-context.mjs';
import {mountReaderIllustration} from './reader-illustration.mjs';
import {hasCloseReading,uniqueQuoteRange,watchQuote} from './reader-close-reading-source.mjs';
const watchNote={
  en:{title:'Why the watch?',body:'I’d have jumped when the Rabbit spoke. Alice stays put. A few lines down, she takes stock of two things, and the pocket comes first.'},
  'zh-Hans':{title:'怎么偏偏是怀表？',body:'换了我，兔子一开口就跳起来了。爱丽丝还坐着。我光记得那块怀表，重读才发现，她先想到的居然是兔子的背心口袋。'},
  'zh-Hant':{title:'怎麼偏偏是懷錶？',body:'換了我，兔子一開口就跳起來了。愛麗絲還坐著。我光記得那塊懷錶，重讀才發現，她先想到的居然是兔子的背心口袋。'},
  ja:{title:'なぜ懐中時計で？',body:'私ならウサギがしゃべったところで飛び上がる。アリスはまだ座っている。少し先で、見たことがないと彼女が思ったものを順に拾うと、時計の前にチョッキのポケットが来る。'},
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

export function mountCloseReading({document,getBook,getLocale,getPassage,translate,beforeOpen,captureAnchor,restoreAnchor,textRange,pagination,ask,write,onClose,announce,closeContents,askEvidence}){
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
    if(!location)return;
    location.clear?.();
    location=null;
    if(returnButton){
      returnButton.hidden=true;
      document.getElementById('open-book-info').after(returnButton);
    }
  }

  function followLocation(){
    if(!location)return;
    if(!location.inline){clearLocation();return;}
    const node=document.getElementById(location.id);
    const rect=node&&(pagination.active?pagination.visibleRect(node):node.getBoundingClientRect());
    if(!rect||rect.bottom<=0||rect.top>=view.innerHeight){clearLocation();return;}
    // A long passage may require scrolling to reach its tools. Let progress
    // follow the reader without losing the original return position.
    location.moved=true;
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
    returnButton.addEventListener('click',event=>{
      event.stopPropagation();
      if(!location)return;
      const {id,anchor}=location;
      clearLocation();
      restoreAnchor(anchor);
      open(id);
    });
    document.body.append(dialog);
    document.getElementById('open-book-info').after(returnButton);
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
      returnButton.textContent=translate(ui+'back');
      returnButton.hidden=false;
      // Fullscreen and immersion have no running head. Keep the control in
      // the existing passage tools, outside the selectable book text.
      if(!returnButton.getClientRects().length){
        const cue=marker(id);
        location.inline=true;
        cue.after(returnButton);
        cue.hidden=true;
        location.clear=()=>{cue.hidden=false;clear();};
      }
      location.scrollTop=view.scrollY;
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
    const pencil=make('button','close-reading-ask',translate('reader.selection.note'));
    pencil.dataset.closeReadingFocus='write';
    pencil.addEventListener('click',()=>{
      const id=activeId;
      close({focus:false});
      write(id,note.quote);
    });
    const actions=make('footer','close-reading-footer');
    actions.append(pencil,question);
    dialog.replaceChildren(header,title,make('p','close-reading-body',note.body),citation,compare,actions);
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
    open,openIllustration:illustration.open,openCharacter:character.open,openEncountered:character.openEncountered,refresh,clearLocation,followLocation,
    onScroll(){if(location&&!pagination.active&&Math.abs(view.scrollY-location.scrollTop)>1)followLocation();},
    get progressAnchor(){return location?.moved?undefined:location?.anchor;},
    reset(){illustration.reset();character.reset();close({focus:false});clearLocation();},
    dispose(){this.reset();character.dispose();dialog?.remove();returnButton?.remove();},
  };
}

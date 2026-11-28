import {navigateReaderCitation} from './reader-citation-navigation.mjs';
import {rabbitReadingContext,rabbitSourcePassages,uniqueQuoteRange,watchQuote} from './reader-close-reading-source.mjs';

const ui='reader.character.';
export function mountReaderCharacterContext({document,getReader,getBook,getPassage,getOrigin,translate,beforeOpen,onClose,announce,closeContents,askEvidence}){
  let dialog,active,pending;
  function make(tag,className,text){
    const node=document.createElement(tag);
    node.className=className;
    if(text)node.textContent=text;
    if(tag==='button')node.type='button';
    return node;
  }
  function close(focus=true){
    if(!dialog?.open)return;
    const previous=active;
    active=null;
    dialog.close();
    const visibleDialog=document.querySelector('dialog[open]');
    if(focus&&(!visibleDialog||visibleDialog===previous?.parent)){
      const cue=previous?.trigger?.isConnected?previous.trigger:document.getElementById(previous?.passageId)?.querySelector('.reader-character-cue');
      (cue||document.getElementById('book-page'))?.focus({preventScroll:true});
    }
  }
  function create(){
    dialog=make('dialog','reader-close-reading reader-character-context');
    dialog.setAttribute('aria-labelledby','reader-character-title');
    dialog.addEventListener('cancel',event=>{event.preventDefault();close();});
    dialog.addEventListener('close',onClose);
    document.body.append(dialog);
  }
  function dismissForAction(parent){
    close(false);
    if(parent)closeContents();
  }

  function askAboutEvidence(status){
    const card=active,{book,facts,reader,parent}=card;
    const chapter=book.sections.find(section=>section.paragraphs.some(passage=>passage.id===facts[0].passageId));
    const parts=facts.map(({passageId,start,end,quote})=>({passageId,start,end,text:quote,language:'en',variant:'original'}));
    const snapshot={bookId:book.bookId,contentVersion:book.contentVersion,chapterId:chapter?.chapterId,parts};
    askEvidence(snapshot,{
      checkVisibility:(current,excerpt)=>current===reader&&active===card&&dialog.open&&excerpt.parts.every(part=>{
        const node=dialog.querySelector('[data-character-evidence="'+part.passageId+'"]');
        return node?.getClientRects().length&&node.textContent===part.text;
      }),
      beforeOpen:()=>dismissForAction(parent),
      report:message=>{status.textContent=message;status.hidden=false;}
    });
  }
  function cite(fact){
    const {reader,book,origin,parent}=active;
    dismissForAction(parent);
    navigateReaderCitation({targetBook:book.bookId,bookId:book.bookId,passageId:fact.passageId,
      reference:{layer:'original',quote:fact.quote,contentVersion:book.contentVersion},
      getReader,document,lookupOrigin:()=>origin,
      isCurrent:()=>reader===getReader()&&book===getBook(),onError:key=>announce(key||'ui.generic.error')});
  }
  function render(){
    const focusKey=dialog.contains(document.activeElement)?document.activeElement.dataset.characterFocus:null;
    const header=make('header','close-reading-head'),dismiss=make('button','close-reading-dismiss','×');
    dismiss.autofocus=true;
    dismiss.dataset.characterFocus='close';
    dismiss.setAttribute('aria-label',translate('reader.shell.close'));
    dismiss.addEventListener('click',()=>close());
    header.append(make('span','close-reading-kicker',translate(ui+(active.parent?'priorScope':'scope'))),dismiss);
    const title=make('h2','close-reading-title',translate(ui+'rabbit'));
    title.id='reader-character-title';
    const entries=make('ol','reader-character-facts');
    for(const fact of active.facts){
      const item=make('li','reader-character-fact');
      const label=make('h3','',translate(ui+fact.key+'Title'));
      const description=make('p','',translate(ui+fact.key+'Body'));
      const source=make('button','reader-character-source');
      source.dataset.characterFocus=fact.key;
      const quote=make('span','',fact.quote);
      quote.lang='en';
      quote.dataset.characterEvidence=fact.passageId;
      source.append(make('span','sr-only',translate(ui+'source')),quote);
      source.addEventListener('click',()=>cite(fact));
      item.append(label,description,source);
      entries.append(item);
    }
    dialog.replaceChildren(header,title,entries);
    if(askEvidence){
      const actions=make('footer','reader-character-actions'),button=make('button','close-reading-ask',translate(ui+'ask'));
      const status=make('p','reader-character-ask-status');
      status.hidden=true;
      status.setAttribute('role','status');
      button.dataset.characterFocus='ask';
      button.addEventListener('click',()=>askAboutEvidence(status));
      actions.append(button,status);
      dialog.append(actions);
    }
    if(dialog.open)(dialog.querySelector('[data-character-focus="'+focusKey+'"]')||dismiss).focus({preventScroll:true});
  }

  function show(card){
    beforeOpen();
    if(!dialog)create();
    active=card;
    render();
    dialog.showModal();
  }

  function getOpening(trigger){
    const reader=getReader(),book=getBook();
    if(dialog?.open||!trigger?.isConnected||!reader||!book)return null;
    const origin=reader.getLookup()?.origin||getOrigin()||reader.getAnchor();
    return origin&&{reader,book,origin,trigger};
  }

  function labelIndex(trigger,state){
    trigger.querySelector('.toc-title-main').textContent=translate(ui+state);
  }

  function finishRequest(job,label='index'){
    if(pending!==job)return;
    pending=null;
    job.parent.removeEventListener('close',job.cancel);
    job.trigger.removeEventListener('blur',job.cancel);
    job.trigger.removeAttribute('aria-busy');
    labelIndex(job.trigger,label);
  }

  async function openEncountered(_id,trigger){
    const opening=getOpening(trigger),parent=trigger.closest('#toc-dialog[open]');
    if(!opening||!parent||pending)return;
    const {reader,book,origin}=opening;
    // A navigation anchor may represent the middle of a paragraph. Only
    // completed preceding paragraphs qualify without an exact text endpoint.
    const limit={passageId:origin.passageId};
    const sourceIds=rabbitSourcePassages(book,limit);
    if(!sourceIds.length)return;
    const owner=reader.getOwner(),isLayoutCurrent=reader.captureLayout();
    const job={parent,trigger,cancel:()=>finishRequest(job)};
    const isCurrent=()=>pending===job&&parent.open&&trigger.isConnected&&document.activeElement===trigger&&reader===getReader()&&book===getBook()&&owner===reader.getOwner()&&isLayoutCurrent();
    pending=job;
    parent.addEventListener('close',job.cancel,{once:true});
    trigger.addEventListener('blur',job.cancel,{once:true});
    trigger.setAttribute('aria-busy','true');
    labelIndex(trigger,'loading');
    try{
      await reader.ensurePassages(sourceIds);
      if(!isCurrent())return;
      const facts=rabbitReadingContext(book,limit);
      if(facts.length!==sourceIds.length)throw Error('Character evidence unavailable');
      finishRequest(job);
      show({...opening,parent,facts});
    }catch{
      if(isCurrent())finishRequest(job,'retry');
    }finally{finishRequest(job);}
  }

  return {
    open(id,trigger){
      const opening=getOpening(trigger),passage=getPassage(id);
      if(!opening||!passage||document.querySelector('dialog[open]'))return;
      const through=uniqueQuoteRange(passage.original,watchQuote)?.end??passage.original?.length;
      const facts=rabbitReadingContext(opening.book,{passageId:id,end:through});
      if(facts.length)show({...opening,passageId:id,facts});
    },
    openEncountered,
    refresh(){if(dialog?.open)render();if(pending)labelIndex(pending.trigger,'loading');},
    reset(){if(pending)finishRequest(pending);close(false);},
    dispose(){this.reset();dialog?.remove();},
  };
}

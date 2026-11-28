import {navigateReaderCitation} from './reader-citation-navigation.mjs';
import {rabbitReadingContext,uniqueQuoteRange,watchQuote} from './reader-close-reading-source.mjs';

const ui='reader.character.';
export function mountReaderCharacterContext({document,getReader,getBook,getPassage,getOrigin,translate,beforeOpen,onClose,announce}){
  let dialog,active;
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
    if(focus&&!document.querySelector('dialog[open]')){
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
  function cite(fact){
    const {reader,book,origin}=active;
    close(false);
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
    header.append(make('span','close-reading-kicker',translate(ui+'scope')),dismiss);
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
      source.append(make('span','sr-only',translate(ui+'source')),quote);
      source.addEventListener('click',()=>cite(fact));
      item.append(label,description,source);
      entries.append(item);
    }
    dialog.replaceChildren(header,title,entries);
    if(dialog.open)(dialog.querySelector('[data-character-focus="'+focusKey+'"]')||dismiss).focus({preventScroll:true});
  }

  return {
    open(id,trigger){
      const reader=getReader(),book=getBook(),passage=getPassage(id);
      if(dialog?.open||!trigger?.isConnected||!reader||!passage||document.querySelector('dialog[open]'))return;
      const through=uniqueQuoteRange(passage.original,watchQuote)?.end??passage.original?.length;
      const facts=rabbitReadingContext(book,{passageId:id,end:through});
      const origin=reader.getLookup()?.origin||getOrigin()||reader.getAnchor();
      if(!facts.length||!origin)return;
      beforeOpen();
      if(!dialog)create();
      active={trigger,passageId:id,reader,book,origin,facts};
      render();
      dialog.showModal();
    },
    refresh(){if(dialog?.open)render();},
    reset(){close(false);},
    dispose(){close(false);dialog?.remove();},
  };
}

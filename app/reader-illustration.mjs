import {hasCloseReading,watchQuote} from './reader-close-reading-source.mjs';

const imagePath='/book-assets/alice-white-rabbit.webp';
// John Tenniel, c. 1865. This public-domain scan is from Commons, SHA-1
// b498ec52e6008a5878a363d44aa490886c306d8d, resized without cropping.
const imageSource='https://commons.wikimedia.org/wiki/File:Alice-white-rabbit.jpg';

export function mountReaderIllustration({document,getBook,getPassage,translate}){
  let active=null;

  function reset(){
    if(!active)return;
    const {dialog}=active;
    active=null;
    dialog.remove();
  }

  function refresh(){
    if(!active)return;
    if(!hasCloseReading(getBook(),getPassage(active.passageId))){reset();return;}
    for(const [node,key,property='textContent'] of active.labels)node[property]=translate(key);
  }

  function open(passageId,trigger){
    if(active||!trigger.isConnected||document.querySelector('dialog[open]'))return;
    const book=getBook(),passage=getPassage(passageId);
    if(!hasCloseReading(book,passage))return;

    const make=(tag,className='')=>{
      const node=document.createElement(tag);
      node.className=className;
      return node;
    };
    const dialog=make('dialog','reader-illustration'),header=make('header','reader-illustration-header');
    const title=make('h2'),close=make('button'),composition=make('div','reader-illustration-content');
    const plate=make('figure','reader-illustration-plate'),image=make('img'),caption=make('figcaption');
    const byline=make('span'),source=make('a'),failure=make('p','reader-illustration-failure');
    const quotation=make('blockquote','reader-illustration-quote');

    title.id='reader-illustration-title';
    close.type='button';
    close.autofocus=true;
    dialog.setAttribute('aria-labelledby',title.id);
    dialog.append(header,composition);
    header.append(title,close);
    composition.append(plate,quotation);
    plate.append(image,failure,caption);
    caption.append(byline,source);
    source.href=imageSource;
    source.target='_blank';
    source.rel='noreferrer';
    failure.hidden=true;
    failure.setAttribute('role','status');
    quotation.lang=book.sourceLanguage||'en';
    quotation.textContent=watchQuote;
    image.width=536;
    image.height=820;
    image.decoding='async';
    image.addEventListener('error',()=>{image.hidden=true;failure.hidden=false;},{once:true});

    const labels=[[title,'reader.illustration.title'],[close,'reader.shell.close'],
      [byline,'reader.illustration.byline'],[source,'reader.illustration.source'],
      [failure,'reader.illustration.unavailable'],[image,'reader.illustration.alt','alt']];
    close.addEventListener('click',()=>dialog.close());
    dialog.addEventListener('close',()=>{
      if(active?.dialog!==dialog)return;
      active=null;
      dialog.remove();
      const cue=trigger.isConnected?trigger:document.getElementById(passageId)?.querySelector('.reader-illustration-cue');
      if(!document.querySelector('dialog[open]'))(cue||document.getElementById('book-page'))?.focus({preventScroll:true});
    },{once:true});
    dialog.addEventListener('click',event=>{
      if(event.target!==dialog)return;
      const bounds=dialog.getBoundingClientRect();
      if(event.clientX<bounds.left||event.clientX>bounds.right||event.clientY<bounds.top||event.clientY>bounds.bottom)dialog.close();
    });

    active={dialog,passageId,labels};
    refresh();
    document.body.append(dialog);
    try{
      dialog.showModal();
      image.src=imagePath;
    }catch(error){reset();throw error;}
  }

  return {open,refresh,reset};
}

import {deskSelection,readingBookUrl,shelfMedium} from './library-workspace.mjs';
import {bookPresentation} from './book-presentation.mjs';
import {paintBookCover,paintBookIdentity} from './book-cover-ui.mjs';
import {t,getUiLocale,onUiLocaleChange,uiHref} from './ui-locale.mjs';

// This surface only projects the current shelf snapshot. Never request records,
// generate copy or treat a catalog timestamp as the reader's own activity.
export function mountLibraryDesk(root){
  const doc=root.ownerDocument;
  const starter=root.querySelector('#library-starter');
  const additions=root.querySelector('#library-additions');
  const node=(tag,cls)=>{
    const el=doc.createElement(tag);
    el.className=cls;
    return el;
  };
  let key='',labels=[];
  const localized=(el,read)=>{
    const paint=()=>{el.textContent=read();};
    labels.push(paint);
    paint();
    return el;
  };
  const linkFor=(book,cls)=>{
    const link=node('a',cls);
    link.referrerPolicy='same-origin';
    const target=readingBookUrl(book);
    const paint=()=>{link.href=uiHref(target);};
    labels.push(paint);
    paint();
    return link;
  };
  const coverFor=book=>{
    const cover=node('div','resume-cover');
    cover.setAttribute('aria-hidden','true');
    paintBookCover(cover,book);
    return cover;
  };
  function start(book,reason){
    const link=linkFor(book,'resume-bookmark');
    const copy=node('div','resume-copy'),title=node('h2','desk-title'),author=node('p','desk-author');
    paintBookIdentity(title,book);
    paintBookIdentity(author,book,'author');
    copy.append(localized(node('p','resume-label'),()=>t('desk.'+reason)),title,author);
    if(reason==='catalog')copy.append(localized(node('p','resume-chapter'),()=>bookPresentation(book,getUiLocale()).description));
    link.append(coverFor(book),copy,localized(node('span','resume-action'),()=>t('desk.open')));
    starter.append(link);
  }
  function recent(books){
    additions.append(localized(node('h2','desk-recent-label'),()=>t('desk.recent')));
    for(const book of books){
      const link=linkFor(book,'desk-row'),copy=node('div','desk-row-copy'),title=node('strong','desk-row-title');
      paintBookIdentity(title,book);
      copy.append(title,localized(node('span','desk-row-source'),()=>{
        const medium=shelfMedium(book);
        const source=bookPresentation(book,getUiLocale()).author;
        return [source,medium==='book'&&book.visibility==='private'?book.source?.format?.toUpperCase():t('filter.medium.'+medium)].filter(Boolean).join(' · ');
      }));
      link.append(coverFor(book),copy);
      additions.append(link);
    }
  }
  function clear(){
    labels=[];
    key='';
    starter.replaceChildren();
    additions.replaceChildren();
    starter.hidden=additions.hidden=root.hidden=true;
  }
  function update(books,{owner,hidden,pending}){
    if(pending)return clear();
    const {featured,reason,recent:rows}=deskSelection(books);
    if(!featured)return clear();
    const signature=b=>[b.bookId,b.source?.sha256,b.title,b.author,b.resume?.passageId,b.coverImage];
    const next=JSON.stringify([owner,reason,signature(featured),rows.map(signature)]);
    if(key!==next){
      clear();
      key=next;
      root.dataset.focus=reason;
      if(reason!=='resume')start(featured,reason);
      if(rows.length)recent(rows);
      starter.hidden=reason==='resume';
      additions.hidden=!rows.length;
      root.classList.toggle('has-additions',!!rows.length);
    }
    root.hidden=hidden;
  }
  onUiLocaleChange(()=>labels.forEach(paint=>paint()));
  return {update,clear};
}

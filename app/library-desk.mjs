import {currentReadingBookmark,deskSelection,readingBookUrl,shelfMedium} from './library-workspace.mjs';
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
  let key='',labels=[],note=null,noteOwner=null;
  const localized=(el,read)=>{
    const paint=()=>{el.textContent=read();};
    labels.push(paint);
    paint();
    return el;
  };
  const linkFor=(book,cls,target=readingBookUrl(book))=>{
    const link=node('a',cls);
    link.referrerPolicy='same-origin';
    const paint=()=>{link.href=uiHref(target,{keepPageLocale:true});};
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
  function noteUrl(row){
    const query=new URLSearchParams({book:row.bookId,passage:row.passageId,contentVersion:row.contentVersion,note:row.kind,noteId:row.id});
    return '/read?'+query;
  }
  function start(book,reason){
    const link=linkFor(book,'resume-bookmark',reason==='lastNote'?noteUrl(note):undefined);
    const copy=node('div','resume-copy'),title=node('h2','desk-title'),author=node('p','desk-author');
    paintBookIdentity(title,book);
    paintBookIdentity(author,book,'author');
    copy.append(localized(node('p','resume-label'),()=>t('desk.'+reason)),title,author);
    if(reason==='catalog')copy.append(localized(node('p','resume-chapter'),()=>bookPresentation(book,getUiLocale()).description));
    if(reason==='lastNote')copy.append(localized(node('p','desk-note-text'),()=>note.text));
    link.append(coverFor(book),copy,localized(node('span','resume-action'),()=>t(reason==='lastNote'?'ws.source':'desk.open')));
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
  function margin(book){
    const link=linkFor(book,'desk-note-link',noteUrl(note)),title=node('p','desk-row-title');
    paintBookIdentity(title,book);
    link.append(localized(node('h2','desk-recent-label'),()=>t('desk.lastNote')),title,
      localized(node('p','desk-note-text'),()=>note.text),localized(node('span','desk-note-return'),()=>t('ws.source')));
    additions.append(link);
  }
  function reset(){
    labels=[];
    key='';
    starter.replaceChildren();
    additions.replaceChildren();
    starter.hidden=additions.hidden=root.hidden=true;
  }
  function adoptNote(row,owner){note=row;noteOwner=owner;}
  function clear(){adoptNote(null,null);reset();}
  function update(books,{inventory=books,owner,hidden,pending}){
    if(pending)return reset();
    const noted=note&&owner===noteOwner&&inventory.find(b=>b.bookId===note.bookId&&b.contentVersion===note.contentVersion);
    const resume=currentReadingBookmark(inventory);
    const fallback=!books.length&&inventory.find(b=>b.bookId==='gutenberg-walden');
    const pick=deskSelection(books);
    const featured=resume||noted||pick.featured||fallback;
    if(!featured)return reset();
    const reason=resume?'resume':noted?'lastNote':pick.reason;
    const sideNote=resume&&noted;
    const rows=noted?[]:pick.recent;
    const signature=b=>[b.bookId,b.source?.sha256,b.title,b.author,b.resume?.passageId,b.coverImage];
    const next=JSON.stringify([owner,reason,signature(featured),rows.map(signature),noted&&note]);
    if(key!==next){
      reset();
      key=next;
      root.dataset.focus=reason;
      if(reason!=='resume')start(featured,reason);
      if(sideNote)margin(sideNote);else if(rows.length)recent(rows);
      starter.hidden=reason==='resume';
      additions.hidden=!rows.length&&!sideNote;
      root.classList.toggle('has-additions',!additions.hidden);
    }
    root.hidden=hidden;
  }
  onUiLocaleChange(()=>labels.forEach(paint=>paint()));
  return {update,clear,adoptNote};
}

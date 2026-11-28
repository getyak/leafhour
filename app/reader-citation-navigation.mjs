const citationPassage=(book,id)=>book.sections.flatMap(section=>section.paragraphs).find(p=>p.id===id);
function matchingQuote(passage,{layer,quote}){
 const value=layer==='original'?passage?.original:passage?.translations?.[layer]?.text;
 return typeof value==='string'&&typeof quote==='string'&&quote.trim()?value.indexOf(quote):-1;
}

export function navigateReaderCitation({targetBook,passageId,reference,bookId,getReader,workspace,chat,document,isCurrent,onError,lookupOrigin=workspace?.lookupOrigin}){
 const reader=getReader(),book=reader?.getBook?.(),{layer,quote,contentVersion}=reference;
 if(!isCurrent()||targetBook!==bookId||book?.bookId!==bookId)return false;
 const passage=citationPassage(book,passageId);
 const reject=()=>{if(!reader.getLookup||!layer)return false;onError('reader.b1.citationInvalid');return true;};
 if(!passage||contentVersion&&contentVersion!==book.contentVersion||layer&&!['original','literal','interpretive'].includes(layer))return reject();
 const origin=lookupOrigin?.(reader),version=book.contentVersion,owner=reader.getOwner?.();
 const current=()=>isCurrent()&&reader===getReader()&&reader.getOwner?.()===owner&&reader.getBook?.()?.contentVersion===version;
 const part=layer?{passageId,language:layer==='original'?'en':'zh',variant:layer,text:quote}:null;
 if(part){
  if(typeof quote!=='string'||!quote.trim()||quote.length>12000)return reject();
  const start=matchingQuote(passage,reference);
  if(!passage.unloaded&&start<0)return reject();
  if(!origin&&(start<0||reader.isQuoteVisible?.({parts:[{...part,start,end:start+quote.length}]})!==true))return false;
 }
 chat?.close();reader.dismissTools?.();
 const focusAtStart=document.activeElement,abort=new AbortController();
 let movedWhileLoading=false;
 const markMovement=event=>{
  if(event.type==='reader:page'||event.isTrusted&&event.target?.closest&&!event.target.closest('dialog,[popover],#reader-conversation,input,textarea,select')&&
    (event.type!=='keydown'||['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','PageUp','PageDown','Home','End',' '].includes(event.key)))movedWhileLoading=true;
 };
 for(const type of ['reader:page','wheel','touchmove','keydown'])document.addEventListener?.(type,markMovement,{capture:true,passive:true,signal:abort.signal});
 const validate=()=>{
  if(!current()||movedWhileLoading)return false;
  if(part){
   const start=matchingQuote(citationPassage(reader.getBook(),passageId),reference);
   if(start<0){onError('reader.b1.citationInvalid');return false;}
   Object.assign(part,{start,end:start+quote.length});
  }
  return true;
 };
 Promise.resolve(reader.goToPassage(passageId,{validate,...(origin?{lookup:{origin,layer},part}:{})})).then(changed=>{
  const returningFocus=document.activeElement===focusAtStart||document.activeElement===document.body&&focusAtStart?.isConnected===false;
  if(changed&&current()&&!movedWhileLoading&&returningFocus)document.getElementById?.(document.body?.dataset.paginated==='true'?'book-page':passageId)?.focus({preventScroll:true});
 }).catch(()=>{if(current())onError();}).finally(()=>abort.abort());
 return true;
}

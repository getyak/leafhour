const pendingVisits=new WeakMap();
const citationPassage=(book,id)=>book.sections.flatMap(section=>section.paragraphs).find(p=>p.id===id);
function matchingQuote(passage,{layer,quote,start,end}){
 const value=layer==='original'?passage?.original:passage?.translations?.[layer]?.text;
 if(typeof value!=='string'||typeof quote!=='string'||!quote.trim())return -1;
 if(start===undefined&&end===undefined)return value.indexOf(quote);
 return Number.isSafeInteger(start)&&start>=0&&end===start+quote.length&&value.slice(start,end)===quote?start:-1;
}


function restoreAnswerFocus(dialog,document,trigger,messageId){
 const answer=[...dialog.querySelectorAll('[data-message-id]')].find(row=>row.getAttribute('data-message-id')===messageId);
 const href=trigger.getAttribute('href');
 const target=trigger.isConnected?trigger:href&&answer&&[...answer.querySelectorAll('a[href]')].find(link=>link.getAttribute('href')===href);
 if(target){
  const disclosure=target.closest('details');
  if(disclosure)disclosure.open=true;
  target.focus();
 }
 if(answer&&document.activeElement!==target){
  answer.tabIndex=-1;
  answer.focus();
 }
}
export function navigateReaderCitation({targetBook,passageId,reference,bookId,getReader,workspace,chat,document,isCurrent,onError,lookupOrigin=workspace?.lookupOrigin,trigger}){
 const reader=getReader(),book=reader?.getBook?.(),{layer,quote,contentVersion}=reference,precise=reference.start!==undefined||reference.end!==undefined;
 if(!isCurrent()||targetBook!==bookId||book?.bookId!==bookId)return false;
 pendingVisits.get(document)?.abort();
 const passage=citationPassage(book,passageId);
 const reject=()=>{if(!reader.getLookup||!layer)return false;onError('reader.b1.citationInvalid');return true;};
 if(!passage||contentVersion&&contentVersion!==book.contentVersion||layer&&!['original','literal','interpretive'].includes(layer))return reject();
 const origin=lookupOrigin?.(reader),version=book.contentVersion,owner=reader.getOwner?.();
 const current=()=>isCurrent()&&reader===getReader()&&reader.getOwner?.()===owner&&reader.getBook?.()?.contentVersion===version;
 const part=layer?{passageId,language:layer==='original'?'en':'zh',variant:layer,text:quote}:null;
 if(part){
  if(typeof quote!=='string'||!quote.trim()||quote.length>12000||precise&&!origin)return reject();
  const start=matchingQuote(passage,reference);
  if(!passage.unloaded&&start<0)return reject();
  if(!origin&&(start<0||reader.isQuoteVisible?.({parts:[{...part,start,end:start+quote.length}]})!==true))return false;
 }
 const deferred=precise&&passage.unloaded,dialog=document.getElementById?.('reader-conversation'),abort=new AbortController();
 const messageId=trigger?.closest?.('[data-message-id]')?.getAttribute('data-message-id');
 let returnToAnswer=reader.getLookup?.()?.returnToAnswer;
 if(messageId&&dialog?.open&&dialog.contains(trigger)&&chat?.open){
  returnToAnswer=()=>{
   if(!current()||dialog.open)return false;
   chat.open({bookId,messageId,focusComposerForMessage:false});
   if(dialog.open)restoreAnswerFocus(dialog,document,trigger,messageId);
   return dialog.open;
  };
 }
 let focusAtStart,pending=deferred?new AbortController():null;
 if(pending){
  pendingVisits.set(document,pending);
  const cancel=()=>pending?.abort(),options={once:true,signal:pending.signal};
  dialog?.addEventListener?.('reading-chat-open',cancel,options);
  for(const type of ['reader:chapter','reader:jump','reader:ready','reader:session-changed'])document.addEventListener?.(type,cancel,options);
 }
 const releasePending=()=>{
  if(pending&&pendingVisits.get(document)===pending)pendingVisits.delete(document);
  pending?.abort();pending=null;
 };
 const close=()=>{chat?.close();reader.dismissTools?.();focusAtStart=document.activeElement;};
 if(!deferred)close();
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
 const visit=()=>reader.goToPassage(passageId,{validate,...(origin?{lookup:{origin,layer,returnToAnswer},part}:{})});
 const activeRequest=()=>current()&&!movedWhileLoading&&(!pending||!pending.signal.aborted&&dialog?.open!==false);
 const navigation=deferred?Promise.resolve(reader.ensurePassages?.([passageId])).then(()=>{
  if(!activeRequest()||!validate())return false;
  releasePending();close();
  return visit();
 }):Promise.resolve(visit());
 navigation.then(changed=>{
  const returningFocus=document.activeElement===focusAtStart||document.activeElement===document.body&&focusAtStart?.isConnected===false;
  if(changed&&current()&&!movedWhileLoading&&returningFocus)document.getElementById?.(document.body?.dataset.paginated==='true'?'book-page':passageId)?.focus({preventScroll:true});
 }).catch(()=>{if(activeRequest())onError();}).finally(()=>{releasePending();abort.abort();});
 return true;
}

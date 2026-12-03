import {normalizeReadingChatQuote} from './reading-chat-quote.mjs';

// Protocol identifiers for the account conversation. These are not a book or
// source passage and must never be passed to the library's book services.
export const LIBRARY_CHAT_ID='leafhour-library-chat';
export const LIBRARY_CHAT_VERSION='library-chat-v1';
export const LIBRARY_CHAT_PASSAGE='conversation';

export const CHAT_TEXT_LIMIT=2000;
export const validChatPreview=value=>Number.isSafeInteger(value?.sequence)&&value.sequence>0&&typeof value.text==='string'&&value.text.length<=12000&&value.text.isWellFormed();
export const chatRequestPayload=turn=>({id:turn.id,passageId:turn.passageId,text:turn.text,...(turn.preferenceWrites===true?{preferenceWrites:true}:{}),...(turn.peopleWrites===true?{peopleWrites:true}:{}),...(turn.quote!==undefined?{quote:normalizeReadingChatQuote(turn.quote)}:{}),...(turn.selectionOnly===true?{selectionOnly:true}:{}),contentVersion:turn.contentVersion,...(turn.scopeRevision!==undefined?{scopeRevision:turn.scopeRevision}:{})});
export function readPendingChatRequest(saved,owner,bookId){
    const p=saved?.payload;
    if(saved?.schemaVersion!==1||saved.owner!==owner||saved.bookId!==bookId
       ||typeof saved.draftText!=='string'||saved.draftText.length>CHAT_TEXT_LIMIT||!saved.draftText.isWellFormed()
       ||!validRevision(p?.id)||typeof p.text!=='string'||!p.text.trim()||p.text.length>CHAT_TEXT_LIMIT||!p.text.isWellFormed()
       ||saved.draftText.trim()!==p.text||typeof p.passageId!=='string'||!p.passageId||p.passageId.length>128
       ||typeof p.contentVersion!=='string'||!p.contentVersion||p.contentVersion.length>256
       ||p.preferenceWrites!==undefined&&typeof p.preferenceWrites!=='boolean'
       ||p.peopleWrites!==undefined&&typeof p.peopleWrites!=='boolean'
       ||p.scopeRevision!==undefined&&(!Number.isSafeInteger(p.scopeRevision)||p.scopeRevision<0))return null;
    try{
      if(p.selectionOnly!==undefined&&(p.selectionOnly!==true||p.quote===undefined||p.peopleWrites===true||p.preferenceWrites===true))return null;
      if(p.quote===undefined&&saved.quoteRevision!==undefined)return null;
      if(p.quote!==undefined&&(!validRevision(saved.quoteRevision)||p.quote.bookId!==bookId||p.quote.parts?.[0]?.passageId!==p.passageId||p.quote.contentVersion!==p.contentVersion))return null;
      const partial=saved.partial?.text&&validChatPreview(saved.partial)?{sequence:saved.partial.sequence,text:saved.partial.text}:undefined;
      return {payload:chatRequestPayload(p),draftText:saved.draftText,quoteRevision:saved.quoteRevision||null,uncertain:true,checked:false,partial};
    }catch{return null;}
}
export const validRevision=value=>typeof value==='string'&&/^[A-Za-z0-9][A-Za-z0-9_-]{0,119}$/.test(value);
export function matchesChatRequest(turn,payload){
    try{return !!turn&&!!turn.selectionOnly===!!payload.selectionOnly&&!!turn.peopleWrites===!!payload.peopleWrites&&!!turn.preferenceWrites===!!payload.preferenceWrites&&turn.id===payload.id&&turn.text===payload.text&&turn.passageId===payload.passageId&&turn.contentVersion===payload.contentVersion&&(turn.scopeRevision??0)===(payload.scopeRevision??0)&&JSON.stringify(turn.quote===undefined?null:normalizeReadingChatQuote(turn.quote))===JSON.stringify(payload.quote??null);}catch{return false;}
}

export function interruptedChatTurn(request,createdAt){
 return {...request.payload,origin:'user',createdAt,status:'running',answer:null,...(request.partial?{partial:request.partial}:{})};
}

import {normalizeChatGuideContext} from './chat-guide-context.mjs';
import {normalizeResolvedChatReactions} from './chat-reactions.mjs';
import {normalizeReadingChatQuote} from './reading-chat-quote.mjs';
import {normalizeChatReplyReference} from './portable-chat.mjs';
export const READING_CONVERSATION_REQUEST_FIELDS=Object.freeze(['guideContext','id','text','passageId','contentVersion','scopeRevision','quote','selectionOnly','replyTo','reactions','preferenceWrites','peopleWrites','voice']);
function historicalQuote(quote,bounded){
 const {purpose,...source}=normalizeReadingChatQuote(quote,{bounded,allowRecap:true});
 return source;
}
export function encodeReadingChatInput(job,{inputLabel='读者这次说：',bounded=false}={}){
 if(job.selectionOnly===true){
  const selectedQuote=normalizeReadingChatQuote(job.quote);
  const scope=selectedQuote.purpose==='chapter-recap'?'chapter-through-selection':selectedQuote.purpose??'selected-excerpt';
  return JSON.stringify({scope,selectedQuote})+'\n\n'+inputLabel+'\n'+job.text;
 }
 const payload={...(job.guideContext?{readingGuideContext:normalizeChatGuideContext(job.guideContext)}:{}),...(job.reactions?.length?{readerReactions:normalizeResolvedChatReactions(job.reactions)}:{}),location:job.book===null?{scope:'library',currentBook:null}:{bookId:job.book.bookId,contentVersion:job.book.contentVersion,title:job.book.title,passageId:job.passageId,...(job.chapterId?{chapterId:job.chapterId}:{}),...(job.chapterTitle?{chapterTitle:job.chapterTitle}:{})},history:[],...(job.quote!==undefined?{selectedQuote:normalizeReadingChatQuote(job.quote,{bounded,allowRecap:false,allowAlternateTargets:job.kind==='annotation'})}:{}),...(job.replyTo!==undefined?{replyTo:normalizeChatReplyReference(job.replyTo)}:{})};
 const encode=()=>JSON.stringify(payload)+'\n\n'+inputLabel+'\n'+job.text;
 const groups=[];
 for(const message of (job.history||[]).filter(m=>['user','assistant'].includes(m.role)&&typeof m.content==='string')){
  const row={role:message.role,content:message.content,...(message.role==='user'&&message.guideContext?{readingGuideContext:normalizeChatGuideContext(message.guideContext)}:{}),...(message.role==='user'&&message.quote!==undefined?{selectedQuote:historicalQuote(message.quote,bounded)}:{}),...(message.role==='user'&&message.replyTo!==undefined?{replyTo:normalizeChatReplyReference(message.replyTo)}:{})};
  if(row.role==='assistant'&&groups.at(-1)?.length===1&&groups.at(-1)[0].role==='user')groups.at(-1).push(row);else groups.push([row]);
 }
 if(bounded){
  const size=()=>new TextEncoder().encode(encode()).length;
  if(size()>24576)throw Object.assign(Error('Conversation input budget exhausted'),{status:413});
  groups.splice(0,Math.max(0,groups.length-6));payload.history=groups.flat();
  while(size()>24576&&groups.length){groups.shift();payload.history=groups.flat();}
 }
 payload.history=groups.flat();
 return encode();
}

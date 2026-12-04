import {normalizeChatGuideTarget,chatGuideTarget} from '../app/chat-guide-context.mjs';
import {hasUncertainGenerationCommit} from './generation-commit.mjs';
import {normalizeChatReactionTargets} from '../app/chat-reactions.mjs';
import {normalizeChatReplyTarget} from '../app/portable-chat.mjs';
import {isExtractiveReadingQuote} from '../app/reading-chat-quote.mjs';
import {LOCAL_CHAT_ID,normalizeLocalChatInput} from './local-reader-chat.mjs';
import {translationDirection,projectTranslation} from './translation-languages.mjs';
import {createHash} from 'node:crypto';
import {fail} from './document-import.mjs';
import {hasCompleteTranslationPair} from './translation-batch.mjs';
import {withProviderMeter} from './provider-metering.mjs';
import {LIBRARY_CHAT_ID,LIBRARY_CHAT_VERSION,LIBRARY_CHAT_PASSAGE} from '../app/library-chat-context.mjs';
import {READING_CONVERSATION_REQUEST_FIELDS} from '../app/reading-chat-input.mjs';
const allowed={translation:['id','passageId','contentVersion','sourceLanguage','targetLanguage','fillMissing'],conversation:READING_CONVERSATION_REQUEST_FIELDS,annotation:['id','threadId','quote','highlightId','text','responseLocale']};
const stable=value=>value===null||typeof value!=='object'?value:Array.isArray(value)?value.map(stable):Object.fromEntries(Object.keys(value).sort().map(k=>[k,stable(value[k])]));
const hash=value=>createHash('sha256').update(JSON.stringify(stable(value))).digest('hex');
const paragraphs=book=>book.sections.flatMap(s=>s.paragraphs);
const operationId=(user,action,bookId,id)=>'credit-'+hash([user.id,action,bookId,id]);
function cleanInput(input,action){
 if(!input||typeof input!=='object'||Array.isArray(input)||!allowed[action]||Object.keys(input).some(k=>k!=='billing'&&!allowed[action].includes(k)))throw fail('收费请求格式不正确',400);
 if(action==='translation'&&input.fillMissing!==undefined&&input.fillMissing!==true)throw fail('收费请求格式不正确',400);
 if(action==='conversation'&&(input.selectionOnly!==undefined&&input.selectionOnly!==true||isExtractiveReadingQuote(input.quote)&&input.selectionOnly!==true))throw fail('收费请求格式不正确',400);
 if(action==='conversation'&&input.peopleWrites!==undefined&&typeof input.peopleWrites!=='boolean')throw fail('收费请求格式不正确',400);
 if(action==='conversation'&&input.preferenceWrites!==undefined&&typeof input.preferenceWrites!=='boolean')throw fail('收费请求格式不正确',400);
 const {billing,...body}=input;return {...body,...(action==='conversation'&&body.guideContext!==undefined?{guideContext:normalizeChatGuideTarget(body.guideContext)}:{}),...(action==='conversation'&&body.reactions!==undefined?{reactions:normalizeChatReactionTargets(body.reactions)}:{}),...(action==='conversation'&&body.replyTo!==undefined?{replyTo:normalizeChatReplyTarget(body.replyTo)}:{})};
}
export function createCreditGate({billing,library,chat,record,clock=Date.now}={}){
 const enabled=()=>billing?.enabled===true;
 const translationUnit=async(user,book,id)=>
  paragraphs(book).find(row=>row.id===id)??await library.translationUnit?.(user,book,id);
 const localConversation=(action,bookId)=>action==='conversation'&&bookId===LOCAL_CHAT_ID;
 const libraryConversation=(action,bookId)=>action==='conversation'&&bookId===LIBRARY_CHAT_ID;
 const bodyFor=(input,action,bookId)=>{
  if(localConversation(action,bookId))return normalizeLocalChatInput(input);
  const body=cleanInput(input,action);if(!libraryConversation(action,bookId))return body;
  const normalized={...body,contentVersion:body.contentVersion??LIBRARY_CHAT_VERSION,passageId:body.passageId??LIBRARY_CHAT_PASSAGE,scopeRevision:body.scopeRevision??0};
  if(normalized.contentVersion!==LIBRARY_CHAT_VERSION||normalized.passageId!==LIBRARY_CHAT_PASSAGE||normalized.guideContext!==undefined||normalized.quote!==undefined||normalized.selectionOnly!==undefined||normalized.peopleWrites===true||normalized.preferenceWrites===true||normalized.scopeRevision!==undefined&&normalized.scopeRevision!==0)throw fail('书房对话只允许按需查阅资料，不接受书籍锚点或修改授权',400);
  return normalized;
 };
 async function scopeFor(user,{action,bookId,input}){
  if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
  const body=bodyFor(input,action,bookId);
  if(localConversation(action,bookId))return {body,book:null,scope:{bookId:LOCAL_CHAT_ID,contentVersion:body.contentVersion,passageId:body.passageId,requestId:body.id,requestHash:hash(body),contextPolicy:'local-device-v1'}};
  if(libraryConversation(action,bookId)){
   if(typeof body.id!=='string'||!body.id||body.id.length>128)throw fail('请为这次请求保留唯一标识',400);
   return {body,book:null,scope:{bookId:LIBRARY_CHAT_ID,contentVersion:LIBRARY_CHAT_VERSION,passageId:LIBRARY_CHAT_PASSAGE,requestId:body.id,requestHash:hash(body),contextPolicy:LIBRARY_CHAT_VERSION}};
  }
  const book=await library.getBook(user,bookId),rows=paragraphs(book);
  let sourceQuote=body.quote;
  if(action==='annotation'&&!sourceQuote&&body.threadId&&chat?.annotations){const view=await chat.annotations.view(user,bookId);sourceQuote=view.archive.threads.find(t=>t.id===body.threadId&&!t.deletedAt)?.quote;}
  const passageId=body.passageId||sourceQuote?.parts?.[0]?.passageId;
  const source=rows.find(p=>p.id===passageId)??(action==='translation'?await library.translationUnit?.(user,book,passageId):null);if(!source)throw fail('找不到这段原文',404);
  const expected=body.contentVersion||sourceQuote?.contentVersion;
  if(expected&&expected!==book.contentVersion)throw fail('原文版本已变化，请重新请求',409);
  if(typeof body.id!=='string'||!body.id||body.id.length>128)throw fail('请为这次请求保留唯一标识',400);
  const direction=action==='translation'?translationDirection(source,body,book.sourceLanguage):null;
  if(direction){
   const i=rows.indexOf(source),context=(i<0?[source]:rows.slice(Math.max(0,i-1),i+2)).map(p=>({id:p.id,original:p.original}));
   if([...source.original].length>4000||Buffer.byteLength(JSON.stringify(context))>24576)throw fail('这一段或邻近上下文超过单段处理范围，原文仍可阅读',413);
  }
  return {body,book,scope:{bookId:book.bookId,contentVersion:book.contentVersion,passageId,requestId:body.id,requestHash:hash(body),contextPolicy:action==='translation'&&body.fillMissing?'reading-fill-v1':'reading-v1',...(direction&&(body.sourceLanguage!==undefined||body.targetLanguage!==undefined)?direction:{}),...(action==='conversation'?{}:{costLimitMicrousd:action==='translation'?15000:120000})}};
 }
 async function cache(user,action,bookId,body){
  if(action==='translation'){const book=await library.getBook(user,bookId),p=projectTranslation(await translationUnit(user,book,body.passageId),body.targetLanguage??'zh');return hasCompleteTranslationPair(p)?p:null;}
  if(localConversation(action,bookId))return chat.local.findTurn(user,body.id);
  if(action==='conversation'&&chat){if(chat.findTurn)return chat.findTurn(user,libraryConversation(action,bookId)?null:bookId,body.id);if(libraryConversation(action,bookId)&&chat.findLibraryTurn)return chat.findLibraryTurn(user,body.id);return (await (libraryConversation(action,bookId)?chat.viewLibrary(user):chat.view(user,bookId))).turns.find(t=>t.id===body.id)||null;}
  if(action==='annotation'&&chat){const view=await chat.annotations.view(user,bookId),request=view.requests.find(r=>r.id===body.id);return request?{request,thread:view.archive.threads.find(t=>t.id===request.threadId)||null}:null;}
  return null;
 }
 async function saved(user,action,bookId,scope){
  if(localConversation(action,bookId)&&scope.contextPolicy==='local-device-v1')return chat.local.findTurn(user,scope.requestId);
  if(libraryConversation(action,bookId)&&scope.contextPolicy===LIBRARY_CHAT_VERSION)return chat.findLibraryTurn?chat.findLibraryTurn(user,scope.requestId):(await chat.viewLibrary(user)).turns.find(t=>t.id===scope.requestId)||null;
  const current=await library.getBook(user,bookId);if(current.contentVersion!==scope.contentVersion)throw fail('原文版本已变化，本次结果不能结算',409);
  if(action==='translation'){const p=projectTranslation(await translationUnit(user,current,scope.passageId),scope.targetLanguage??'zh');return hasCompleteTranslationPair(p)?p:null;}
  if(action==='conversation'&&chat&&chat.findTurn)return chat.findTurn(user,bookId,scope.requestId);
  if(action==='conversation'&&chat)return (await chat.view(user,bookId)).turns.find(t=>t.id===scope.requestId)||null;
  if(action==='annotation'&&chat){const view=await chat.annotations.view(user,bookId),request=view.requests.find(t=>t.id===scope.requestId);return request?{request,thread:view.archive.threads.find(t=>t.id===request.threadId)||null}:null;}
  return null;
 }
 const sameLocal=(cached,body)=>cached.requestHash===hash(body);
 const statusOf=(action,value)=>action==='annotation'?value?.request?.status:value?.status;
 function completed(action,value,scope,id){
  if(action==='translation'){
   if(value?.id!==scope.passageId||!hasCompleteTranslationPair(value))return false;
   const variants=['literal','interpretive'];
   const generated=k=>value.translations[k].sourceVersion===scope.contentVersion&&(value.translations[k].targetLanguage===(scope.targetLanguage??'zh')||value.translations[k].targetLanguage===undefined&&(scope.targetLanguage??'zh')==='zh')&&(!scope.sourceLanguage||value.translations[k].sourceLanguage===scope.sourceLanguage||value.translations[k].sourceLanguage===undefined&&(scope.targetLanguage??'zh')==='zh')&&value.translations[k].generationReceipt?.operationId===id&&value.translations[k].generationReceipt?.requestId===scope.requestId;
   return scope.contextPolicy==='reading-fill-v1'?variants.some(generated):variants.every(generated);
  }
  if(action==='conversation')return value?.id===scope.requestId&&value.contentVersion===scope.contentVersion&&value.passageId===scope.passageId&&value.status==='completed'&&value.answer;
  return value?.request?.id===scope.requestId&&value.request.status==='completed'&&!value.thread?.deletedAt&&value.thread?.quote?.contentVersion===scope.contentVersion&&value.thread.quote.parts?.some(p=>p.passageId===scope.passageId);
 }
 const receipt=(user,action,scope,id)=>({ownerId:user.id,bookId:scope.bookId,contentVersion:scope.contentVersion,passageId:scope.passageId,resultId:scope.requestId,kind:action,operationId:id});
 async function reconcile(user,op,previous){
  if(!op||['released','cancelled','reversed'].includes(op.status))return;
  const action=op.action;
  if(['failed','cancelled'].includes(statusOf(action,previous))){if(op.status==='settled')await billing.reverse({ownerId:user.id,operationId:op.id,reason:'undeliverable'});else await billing.cancel({ownerId:user.id,operationId:op.id});return;}
  if(!completed(action,previous,op.scope,op.id))return;
  const settled=await billing.complete({ownerId:user.id,operationId:op.id,receipt:receipt(user,action,op.scope,op.id)});
  if(settled.status==='settled')await billing.ackPublished({ownerId:user.id,operationId:op.id});
 }
 async function quote(user,request){
  if(!enabled())throw fail('此实例尚未开启付费服务',503);
  const {scope}=await scopeFor(user,request);return billing.quote({ownerId:user.id,action:request.action,scope});
 }
 async function run({user,action,bookId,input,execute,signal}){
  if(billing?.usagePolicy==='beta'){
   if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
   const body=bodyFor(input,action,bookId);
   // Generation services still authorize and deduplicate the source-bound request.
   // No financial operation is created: beta calls cannot be charged later.
   if(typeof record!=='function')throw fail('用量统计暂不可用，请稍后重试',503);
   return withProviderMeter({ownerId:user?.id,feature:action,funding:'beta',record},()=>execute(body));
  }
  if(!enabled())return execute(input);
  const body=bodyFor(input,action,bookId);
  const cached=await cache(user,action,bookId,body);
  if(cached){
   if(localConversation(action,bookId)&&(!sameLocal(cached,body)))throw fail('重复提交标识与原本机请求不一致',409);
   if(action==='conversation'&&(cached.text!==body.text||cached.passageId!==body.passageId||cached.contentVersion!==body.contentVersion||(cached.scopeRevision??0)!==(body.scopeRevision??0)||!!cached.selectionOnly!==!!body.selectionOnly||!!cached.peopleWrites!==!!body.peopleWrites||!!cached.preferenceWrites!==!!body.preferenceWrites||hash(cached.voice??null)!==hash(body.voice??null)||hash(cached.reactionTargets??[])!==hash(body.reactions??[])||hash(cached.quote??null)!==hash(body.quote??null)||hash(cached.guideContext?chatGuideTarget(cached.guideContext):null)!==hash(body.guideContext??null)||hash(cached.replyTo?normalizeChatReplyTarget(cached.replyTo):null)!==hash(body.replyTo??null)))throw fail('重复提交标识与原请求不一致',409);
   const op=body.id&&user?.id?await billing.operation({ownerId:user.id,operationId:operationId(user,action,bookId,body.id)}):null;
   if(op){
    if(op.scope.requestHash!==hash(body))throw fail('重复提交标识与原请求不一致',409);
    const previous=await saved(user,action,bookId,op.scope);
    await reconcile(user,op,previous);return previous||cached;
   }
   // Existing terminals are read as receipts. A failed/cancelled request must
   // never enter the generation path simply because a fresh quote was supplied.
   if(action!=='translation')return cached;
   return execute(body);
  }
  const meta=input.billing;
  if(!meta||typeof meta.quoteId!=='string'||typeof meta.idempotencyKey!=='string'||Object.keys(meta).some(k=>!['quoteId','idempotencyKey'].includes(k)))throw fail('请先查看本次阅读点数并确认使用',402);
  const {scope}=await scopeFor(user,{action,bookId,input:body});
  const opId=operationId(user,action,bookId,body.id);let result;
  let operation;
  try{operation=await billing.run({ownerId:user.id,quoteId:meta.quoteId,operationId:opId,idempotencyKey:meta.idempotencyKey,scope,signal,execute:async({operationId:id})=>{
   const generate=()=>execute(body,{operationId:id,requestId:scope.requestId});
   try{result=typeof record==='function'?await withProviderMeter({ownerId:user.id,operationId:id,feature:action,funding:'credits',...(action==='conversation'?{}:{maxCostUsd:action==='translation'?.015:.12}),record},generate):await generate();}
   catch(error){
    if(!hasUncertainGenerationCommit(error,id))throw error;
    // The commit acknowledgement may be lost after publication. Validate the
    // persisted source-bound financial receipt before releasing or retrying.
    let committed;try{committed=await saved(user,action,bookId,scope);}catch{throw error;}
    if(!completed(action,committed,scope,id))throw error;
    result=committed;
   }
   const ok=completed(action,result,scope,id);
   if(!ok)throw fail('这次处理未完成，没有扣除阅读点',502);
   return {receipt:receipt(user,action,scope,id)};
  }});}catch(error){
   // A transport or persistence failure is ambiguous until the trusted ledger
   // confirms its terminal state. Only that tiny receipt can authorize a fresh
   // explicit request ID in the browser; running work keeps its original ID.
   try{const op=await billing.operation({ownerId:user.id,operationId:opId,consistent:true});
    if(op&&['released','cancelled','reversed'].includes(op.status)&&error&&typeof error==='object'){
     Object.defineProperty(error,'billingOperation',{value:{id:op.id,status:op.status},enumerable:true,configurable:true});
     // An explicit empty result is useful to the reader after the hold is released.
     if(op.status==='released'&&op.scope.requestHash===scope.requestHash&&action==='conversation'&&body.quote?.purpose==='character-evidence'){
      const previous=await saved(user,action,bookId,scope);
      if(previous?.status==='failed'&&previous.failureCode==='no_character_evidence'&&previous.answer===null&&previous.selectionOnly===true&&previous.id===scope.requestId&&previous.contentVersion===scope.contentVersion&&previous.passageId===scope.passageId&&(previous.scopeRevision??0)===(body.scopeRevision??0)&&previous.text===body.text&&hash(previous.quote??null)===hash(body.quote))return previous;
     }
    }
    else if(op===null&&error&&typeof error==='object'&&(error.code==='stale_quote'&&error.status===409||error.code==='insufficient_credits'&&error.status===402))Object.defineProperty(error,'billingOperation',{value:{id:opId,status:'not_started'},enumerable:true,configurable:true});
   }catch{}
   throw error;
  }
  if(result){if(operation.status==='settled'&&billing.ackPublished)await billing.ackPublished({ownerId:user.id,operationId:opId});return result;}
  const previous=await saved(user,action,bookId,scope);
  if(previous){await reconcile(user,operation,previous);return previous;}
  if(operation.status==='settled')operation=await billing.reverse({ownerId:user.id,operationId:opId,reason:'undeliverable'});
  const pending=fail('结果仍在核对，请稍后查看本次任务',409);
  if(['released','cancelled','reversed'].includes(operation.status))pending.billingOperation={id:operation.id,status:operation.status};
  throw pending;
 }
 async function cancel(user,action,bookId,requestId){
  if(!enabled()||!user?.id)return;
  const id=operationId(user,action,bookId,requestId),op=await billing.operation({ownerId:user.id,operationId:id});
  if(op&&['reserved','running'].includes(op.status))await billing.cancel({ownerId:user.id,operationId:id});
 }
 async function recover(user){
  if(!enabled()||!user?.id)return;
  const recovery=await billing.recover({ownerId:user.id}),operations=recovery?.operations||[];
  for(const op of operations){
   try{const previous=await saved(user,op.action,op.scope.bookId,op.scope);await reconcile(user,op,previous);
    if(!previous&&op.status==='settled')await billing.reverse({ownerId:user.id,operationId:op.id,reason:'undeliverable'});
    if(!previous&&op.status==='result_saved')await billing.cancel({ownerId:user.id,operationId:op.id});
    const startedAt=Date.parse(op.startedAt||op.createdAt),expired=Number.isFinite(startedAt)&&clock()-startedAt>=15*60000;
    if(expired&&!completed(op.action,previous,op.scope,op.id)){
     if(op.status==='reserved')await billing.cancel({ownerId:user.id,operationId:op.id,expectedStatus:'reserved'});
     // The translation caller also fences its final save with the same 15-minute
     // authority. Native chat/annotation view() supplies their terminal lease.
     if(op.status==='running'&&op.action==='translation')await billing.cancel({ownerId:user.id,operationId:op.id,expectedStatus:'running'});
     // Account history has its own authority. A lost record cannot supply the
     // chat lease terminal, so an expired orphan hold must also be released.
     if(op.status==='running'&&!previous&&(libraryConversation(op.action,op.scope.bookId)&&op.scope.contextPolicy===LIBRARY_CHAT_VERSION||localConversation(op.action,op.scope.bookId)&&op.scope.contextPolicy==='local-device-v1'))await billing.cancel({ownerId:user.id,operationId:op.id,expectedStatus:'running'});
    }
   }catch(error){
    if([403,404,409].includes(error.status)){if(op.status==='settled')await billing.reverse({ownerId:user.id,operationId:op.id,reason:'source_or_authorization_changed'});else await billing.cancel({ownerId:user.id,operationId:op.id});}
    else throw error;
   }
  }
  return recovery;
 }
 const operationFor=(user,action,bookId,requestId)=>billing.operation({ownerId:user.id,operationId:operationId(user,action,bookId,requestId),consistent:true});
 return {quote,run,cancel,recover,enabled,operationFor};
}

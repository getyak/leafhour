import {normalizeChatGuideContext} from './chat-guide-context.mjs';
import {normalizeChatReactionTargets,normalizeResolvedChatReactions} from './chat-reactions.mjs';
import {characterEvidenceAnswer,isExtractiveReadingQuote,chapterRecapAnswer,chapterRecapSource,validateHistoricalReadingChatQuote} from './reading-chat-quote.mjs';
const fail=(message,status=400)=>{throw Object.assign(Error(message),{status});};
const id=v=>typeof v==='string'&&/^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/.test(v);
const text=(v,n)=>typeof v==='string'&&v.trim()&&v.length<=n&&v.isWellFormed();
const date=v=>typeof v==='string'&&v.length<=64&&Number.isFinite(Date.parse(v));
const plain=v=>v&&typeof v==='object'&&!Array.isArray(v);
// Requests identify a saved message. Client preview text never supplies its content.
export function normalizeChatReplyTarget(value){
 if(!plain(value)||Object.keys(value).some(k=>!['turnId','role','text'].includes(k))||!id(value.turnId)||!['user','assistant'].includes(value.role))fail('引用消息格式不正确');
 return {turnId:value.turnId,role:value.role};
}
export function normalizeChatReplyReference(value){
 const target=normalizeChatReplyTarget(value);if(!text(value.text,Number.MAX_SAFE_INTEGER))fail('引用消息内容不完整');
 return {...target,text:value.text};
}
// The caller finds the source inside the captured owner's conversation. A
// reference is data; it never widens book, tool or write permissions.
export function resolveChatReplyReference(target,turn,contentVersion){
 if(!turn)fail('找不到所引用的消息，请重新选择',404);
 if(turn.contentVersion!==contentVersion)fail('所引用消息属于其他原文版本，请重新选择',409);
 const content=target.role==='user'&&turn.kind!=='companion'?turn.text:target.role==='assistant'&&turn.status==='completed'?turn.answer?.summary:null;
 if(!text(content,Number.MAX_SAFE_INTEGER))fail('这条消息尚不可引用，请重新选择',409);
 return {...target,text:content};
}
export function normalizeChatVoiceReceipt(value){
 const keys=['id','mimeType','bytes','sha256','durationMs'];
 if(!plain(value)||Object.keys(value).some(k=>!keys.includes(k))||!id(value.id)||!['audio/x-caf','audio/mp4','audio/wav'].includes(value.mimeType)||!Number.isSafeInteger(value.bytes)||value.bytes<1||typeof value.sha256!=='string'||!/^[a-f0-9]{64}$/.test(value.sha256)||!Number.isSafeInteger(value.durationMs)||value.durationMs<1)fail('备份语音信息无法核对');
 return Object.fromEntries(keys.map(k=>[k,value[k]]));
}
export function normalizeChatImageReceipt(value){
 const keys=['id','title','prompt','model','mimeType','bytes','sha256','width','height','url'];
 if(!plain(value)||Object.keys(value).some(k=>!keys.includes(k))||typeof value.id!=='string'||!(/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/).test(value.id)||!text(value.title,120)||!text(value.prompt,4000)||!text(value.model,200)||value.mimeType!=='image/png'||!Number.isSafeInteger(value.bytes)||value.bytes<1||value.bytes>12*1024*1024||typeof value.sha256!=='string'||!/^[a-f0-9]{64}$/.test(value.sha256)||![value.width,value.height].every(n=>Number.isSafeInteger(n)&&n>=1&&n<=4096)||value.width*value.height>12e6||value.url!=='/api/library/chat-images/'+value.id)fail('备份图片信息无法核对');
 return Object.fromEntries(keys.map(k=>[k,value[k]]));
}
function imageReceipts(value){
 if(!Array.isArray(value)||value.length>1)fail('备份图片数量不正确');
 return value.map(normalizeChatImageReceipt);
}
function recommendations(value,sources){
 return value.map(row=>{
  if(!plain(row)||!text(row.title,500)||typeof row.owned!=='boolean'||!['library','catalog','openlibrary'].includes(row.source)||row.author!==undefined&&(typeof row.author!=='string'||row.author.length>500||!row.author.isWellFormed()))fail('备份推荐书目格式不正确');
  const out={title:row.title,author:row.author||'',owned:row.owned,source:row.source,url:row.url};
  if(row.source==='openlibrary'){
   if(row.owned||typeof row.url!=='string'||!/^https:\/\/openlibrary\.org\/works\/OL\d+W$/.test(row.url))fail('备份推荐书目来源链接不正确');
  }else{
   const book=sources.get(row.bookId);if(!book||row.url!=='/read?book='+encodeURIComponent(row.bookId)||row.owned!==(book.visibility==='private')||row.source!==(row.owned?'library':'catalog'))fail('备份推荐书目无法对应书房来源');
   out.bookId=row.bookId;out.visibility=book.visibility;
  }
  return out;
 });
}
function personCitations(value){
 if(!Array.isArray(value)||new TextEncoder().encode(JSON.stringify(value)).length>96000)fail('人物引用超过备份范围');
 return value.map(ref=>{if(!plain(ref)||Object.keys(ref).some(k=>!['personId','revision','sourceId','title','url','quote','digest'].includes(k))||!id(ref.personId)||!id(ref.sourceId)||!Number.isSafeInteger(ref.revision)||ref.revision<1||!text(ref.title,2000)||typeof ref.url!=='string'||ref.url.length>2048||ref.quote!==undefined&&!text(ref.quote,6000)||ref.digest!==undefined&&!/^[a-f0-9]{64}$/.test(ref.digest))fail('人物引用格式不正确');let url;try{url=new URL(ref.url);}catch{fail('人物引用链接不正确');}if(!['https:','http:'].includes(url.protocol)||url.username||url.password)fail('人物引用链接不正确');return {...ref};});
}
// Only trusted stored history uses this adapter. Incoming archives stay strict.
export function exportChatTurn(turn,book){
 const a=turn?.answer;
 if(turn?.status!=='completed'||turn.kind==='companion'||!plain(a)||Object.keys(a).length!==3||!['origin','summary','sourceRefs'].every(k=>Object.hasOwn(a,k))||a.origin!=='ai'||!text(a.summary,Number.MAX_SAFE_INTEGER)||!Array.isArray(a.sourceRefs)||a.sourceRefs.length>100||a.sourceRefs.some(r=>!plain(r)||Object.keys(r).length!==2||!['passageId','quote'].every(k=>Object.hasOwn(r,k))))return turn;
 if(turn.contentVersion!==book.contentVersion)fail('历史回答版本无法对应当前原文');
 const sourceRefs=a.sourceRefs.map(r=>{
  const section=book.sections.find(s=>s.paragraphs.some(p=>p.id===r.passageId)),p=section?.paragraphs.find(p=>p.id===r.passageId);
  if(!p||!text(r.quote,12000)||!p.original.includes(r.quote))fail('历史回答引用无法对应来源原文');
  return {bookId:book.bookId,contentVersion:book.contentVersion,chapterId:section.chapterId,passageId:r.passageId,layer:'original',quote:r.quote,url:'/read?book='+encodeURIComponent(book.bookId)+'&passage='+encodeURIComponent(r.passageId)};
 });
 return {...turn,answer:{kind:'conversation',origin:'ai',summary:a.summary,sourceRefs,recommendations:[]}};
}
export function valueEqual(a,b){if(a===b)return true;if(!a||!b||typeof a!=='object'||typeof b!=='object'||Array.isArray(a)!==Array.isArray(b))return false;const ka=Object.keys(a),kb=Object.keys(b);return ka.length===kb.length&&ka.every(k=>Object.hasOwn(b,k)&&valueEqual(a[k],b[k]));}
export function portableChatTurns(chat,book,books=[book],{recordedCitations=false}={}){
 if(!plain(chat)||chat.kind!=='marginalia-reader-chat'||chat.schemaVersion!==1||chat.bookId!==book.bookId||!Array.isArray(chat.turns))fail('备份对话格式不正确');
 const sources=new Map(books.map(b=>[b.bookId,b])),ids=new Set(),passages=new Set(book.sections.flatMap(s=>s.paragraphs.map(p=>p.id)));
 const turns=chat.turns.map(t=>{
  const companion=t?.kind==='companion';
  if(!plain(t)||!id(t.id)||ids.has(t.id)||!passages.has(t.passageId)||t.contentVersion!==book.contentVersion||!date(t.createdAt)||t.origin!==(companion?'ai':'user')||!companion&&!text(t.text,Number.MAX_SAFE_INTEGER)||companion&&t.text!==null||!['running','completed','failed','cancelled'].includes(t.status))fail('备份对话的归属、版本或锚点不正确');
  const guideContext=t.guideContext===undefined?undefined:normalizeChatGuideContext(t.guideContext);if(guideContext&&(companion||guideContext.bookId!==book.bookId||guideContext.contentVersion!==book.contentVersion))fail('备份阅读前导引用不属于当前书籍版本');
  const quote=t.quote===undefined?undefined:validateHistoricalReadingChatQuote(t.quote,book,{bounded:t.selectionOnly===true});if(quote&&(companion||quote.parts[0].passageId!==t.passageId))fail('备份摘录的提问归属不正确');
  if(t.selectionOnly!==undefined&&(t.selectionOnly!==true||!quote||t.guideContext!==undefined||t.replyTo!==undefined||t.reactions!==undefined||t.voice!==undefined||t.peopleWrites===true||t.preferenceWrites===true||t.images?.length))fail('备份选文问答的范围不正确');
  const noCharacterEvidence=t.status==='failed'&&quote?.purpose==='character-evidence'&&t.failureCode==='no_character_evidence';
  if(t.scopeRevision!==undefined&&(!Number.isSafeInteger(t.scopeRevision)||t.scopeRevision<0))fail('备份对话范围版本不正确');ids.add(t.id);let answer=null;
  if(t.status==='completed'){
   const a=t.answer;if(!plain(a)||a.kind!==(companion?'companion':'conversation')||a.origin!=='ai'||!text(a.summary,companion?12000:Number.MAX_SAFE_INTEGER)||!Array.isArray(a.sourceRefs)||a.sourceRefs.length>100||!Array.isArray(a.recommendations)||a.recommendations.length>20)fail('备份 AI 回答不完整');
   if(t.selectionOnly&&(a.recommendations.length||a.personSources!==undefined||a.images!==undefined))fail('备份选文问答包含额外资料');
   const extractive=isExtractiveReadingQuote(quote);
   const chapter=quote?.purpose==='chapter-recap'?chapterRecapSource(book,quote):null;
   const recap=chapter&&new Map(chapter.map(({paragraph,end})=>[paragraph.id,paragraph.original.slice(0,end)]));
   if(extractive&&!a.sourceRefs.length)fail('备份回答缺少原文引用');
   const refs=a.sourceRefs.map(r=>{
    if(t.selectionOnly){
     const inScope=text(r?.quote,12000)&&r.bookId===book.bookId&&(recap?r.layer==='original'&&recap.get(r.passageId)?.includes(r.quote):quote.parts.some(part=>part.passageId===r.passageId&&part.layer===r.layer&&part.text.includes(r.quote)));
     if(!inScope)fail('备份问答的引用超出所选范围');
    }
    const source=sources.get(r?.bookId),section=source?.sections.find(s=>s.paragraphs.some(p=>p.id===r.passageId)),p=section?.paragraphs.find(p=>p.id===r.passageId),layer=r?.layer;
    // A selected-record export includes the citation metadata saved with the answer.
    // ZIP validation uses the source books to verify each reference.
    if(!source&&recordedCitations){
     if(!id(r?.bookId)||!id(r.chapterId)||!id(r.passageId)||!text(r.contentVersion,256)||!['original','literal','interpretive'].includes(layer)||!text(r.quote,12000))fail('已保存的对话引用不完整');
     return {bookId:r.bookId,chapterId:r.chapterId,contentVersion:r.contentVersion,passageId:r.passageId,quote:r.quote,layer};
    }
    if(!source||source.contentVersion!==(r.contentVersion??(companion?t.contentVersion:null))||!section||section.chapterId!==(r.chapterId??(companion?section?.chapterId:null))||!['original','literal','interpretive'].includes(layer)||!text(r.quote,12000)||!(layer==='original'?p.original:p.translations?.[layer]?.text||'').includes(r.quote))fail('备份对话引用无法对应来源原文');
    const chapterTitle=extractive?source.chapters.find(c=>c.id===section.chapterId)?.title:r.chapterTitle;
    return {bookId:r.bookId,chapterId:section.chapterId,...(chapterTitle!==undefined?{chapterTitle:structuredClone(chapterTitle)}:{}),contentVersion:source.contentVersion,passageId:r.passageId,quote:r.quote,layer,url:(()=>{const base='/read?book='+encodeURIComponent(r.bookId)+'&passage='+encodeURIComponent(r.passageId),typed=base+'&contentVersion='+encodeURIComponent(source.contentVersion)+'&layer='+layer;return r.url===typed?typed:base;})(),...(layer!=='original'?{translationStatus:p.translations[layer].status}:{})};
   });
   if(companion&&new TextEncoder().encode(JSON.stringify(a)).length>96000)fail('备份 AI 回答超过容量限制');answer={kind:a.kind,origin:'ai',...(chapter?chapterRecapAnswer(chapter,refs):extractive?characterEvidenceAnswer(quote,refs):{summary:a.summary,sourceRefs:refs}),recommendations:recordedCitations?[]:recommendations(a.recommendations,sources),...(a.personSources!==undefined?{personSources:personCitations(a.personSources)}:{}),...(a.images!==undefined?{images:imageReceipts(a.images)}:{})};
  }else if(t.answer!==null&&t.answer!==undefined)fail('未完成对话不能携带回答');
  return {...(t.readingRecordsUsed===true?{readingRecordsUsed:true}:{}),...(t.reactions!==undefined?{reactions:normalizeResolvedChatReactions(t.reactions),reactionTargets:normalizeChatReactionTargets(t.reactionTargets)}:{}),id:t.id,...(t.images!==undefined?{images:imageReceipts(t.images)}:{}),passageId:t.passageId,contentVersion:t.contentVersion,...(t.scopeRevision!==undefined?{scopeRevision:t.scopeRevision}:{}),text:companion?null:t.text,...(guideContext?{guideContext}:{}),...(t.voice!==undefined?{voice:normalizeChatVoiceReceipt(t.voice)}:{}),...(quote?{quote}:{}),...(t.selectionOnly?{selectionOnly:true}:{}),...(t.replyTo!==undefined?{replyTo:normalizeChatReplyReference(t.replyTo)}:{}),origin:companion?'ai':'user',...(companion?{kind:'companion'}:{}),createdAt:t.createdAt,status:t.status==='running'?'failed':t.status,...(noCharacterEvidence?{failureCode:'no_character_evidence'}:{}),answer,activity:[],...(t.evidenceIncomplete===true||Array.isArray(t.activity)&&t.activity.some(item=>item?.status==='failed'||item?.partialFailure===true)?{evidenceIncomplete:true}:{}),...(t.status==='running'?{error:'导入前的回答已中断，未恢复生成。'}:t.error?{error:String(t.error).slice(0,2000)}:{})};
 });
 const byId=new Map(turns.map(t=>[t.id,t]));
 for(const turn of turns)if(turn.reactions){
  const targets=turn.reactions.map(({turnId,role,emoji})=>({turnId,role,emoji}));
  if(!valueEqual(targets,turn.reactionTargets))fail('备份消息表情归属不一致');
  for(const ref of turn.reactions){const source=byId.get(ref.turnId),content=ref.role==='user'&&source?.kind!=='companion'?source?.text:ref.role==='assistant'&&source?.status==='completed'?source.answer?.summary:null;if(source===turn||source?.contentVersion!==turn.contentVersion||content!==ref.text)fail('备份消息表情无法对应原对话');}
 }
 for(const turn of turns)if(turn.replyTo){
  const ref=turn.replyTo,source=byId.get(ref.turnId),content=ref.role==='user'&&source?.kind!=='companion'?source?.text:ref.role==='assistant'&&source?.status==='completed'?source.answer?.summary:null;
  if(turn.kind==='companion'||source===turn||source?.contentVersion!==turn.contentVersion||content!==ref.text)fail('备份引用消息无法对应原对话');
 }
 return turns;
}

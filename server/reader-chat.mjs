import {withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {chatImageIntent} from './chat-image-intent.mjs';
import {withCandidateDelivery} from '../packages/domain/execution-delivery.mjs';
import {agentTraceDelivery} from './agent-tracing.mjs';
import {normalizeChatGuideTarget,chatGuideTarget} from '../app/chat-guide-context.mjs';
import {normalizeChatReactionTargets,resolveChatReactions} from '../app/chat-reactions.mjs';
import {createLocalReaderChatService} from './local-reader-chat.mjs';
import {chatRuntimeTimeout} from './chat-context.mjs';
import {characterEvidenceAnswer,isExtractiveReadingQuote,chapterRecapAnswer,chapterRecapSource,chapterRecapText,normalizeReadingChatQuote,validateCurrentReadingChatQuote} from '../app/reading-chat-quote.mjs';
import {encodeReadingChatInput} from '../app/reading-chat-input.mjs';
import {LIBRARY_CHAT_ID,LIBRARY_CHAT_VERSION,LIBRARY_CHAT_PASSAGE} from '../app/library-chat-context.mjs';
import {mkdir,readFile,writeFile,rename,stat,unlink,rmdir,readdir} from 'node:fs/promises';
import path from 'node:path';
import {randomUUID,createHash} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {sourceIndex,invalid} from './experience-validation.mjs';
import {portableChatTurns,valueEqual,exportChatTurn,normalizeChatVoiceReceipt,normalizeChatImageReceipt,normalizeChatReplyTarget,resolveChatReplyReference} from '../app/portable-chat.mjs';

import {createReaderCompanionService} from './reader-companion.mjs';
import {createLibraryDiscussion} from './library-discussion.mjs';
import {createReaderAnnotationsService} from './reader-annotations.mjs';
import {createReadingAgentTools} from './reading-agent-tools.mjs';
import {reflectionCommand} from './reading-agent-tools.mjs';
import {requestsReadingPlanWrite} from './reading-plans.mjs';
import {safeReadingActivity as safeActivity} from './reading-agent-evidence.mjs';
import {createLibraryChatHistory} from './library-chat-history.mjs';
import {readChatScope,changeChatScope,checkChatScopeRevision} from '../app/reading-chat-scope.mjs';

const ACTIVE_BYTES=8*1024*1024; // Storage page size only; archived turns remain context and exports.
const MAX_TURNS=100,RUN_MS=90000,HOUR_MS=3600000,DAY_MS=86400000,CANCEL_POLL_MS=500;
const FAILED='这次回答未通过生成或来源核验，你的提问已保留。';
const NO_CHARACTER_EVIDENCE='这几处原文里没有找到可核对的答案。';
const FAILURE_CODES=new Set(['generation_failed','pricing_unavailable','save_failed','result_invalid','context_changed','interrupted','no_character_evidence']);
const EXPIRED='上次回答已中断或超时，你的提问已保留。';
const digest=value=>createHash('sha256').update(value).digest('hex');
const bytes=value=>Buffer.byteLength(JSON.stringify(value));
const text=(value,max)=>typeof value==='string'&&value.trim().length>0&&value.length<=max&&value.isWellFormed();
const safeId=value=>typeof value==='string'&&/^[A-Za-z0-9][A-Za-z0-9_-]{0,119}$/.test(value);
const identity=user=>{if(!text(user?.id,256)||user.is_anonymous)throw invalid('请先进入自己的书房',401);return user;};
const answerSummary=turn=>isExtractiveReadingQuote(turn.quote)?chapterRecapText((turn.answer?.sourceRefs||[]).slice(0,4)):turn.answer?.summary;
const publicTurn=turn=>structuredClone({...(turn.readingRecordsUsed===true?{readingRecordsUsed:true}:{}),...(turn.reactionTargets?{reactionTargets:turn.reactionTargets,reactions:turn.reactions}:{}),id:turn.id,...(turn.images?.length?{images:turn.images}:{}),passageId:turn.passageId,contentVersion:turn.contentVersion,...(turn.scopeRevision!==undefined?{scopeRevision:turn.scopeRevision}:{}),text:turn.text,...(turn.voice?{voice:turn.voice}:{}),...(turn.peopleWrites===true?{peopleWrites:true}:{}),...(turn.preferenceWrites===true?{preferenceWrites:true}:{}),...(turn.quote!==undefined?{quote:turn.quote}:{}),...(turn.selectionOnly===true?{selectionOnly:true}:{}),...(turn.replyTo?{replyTo:turn.replyTo}:{}),...(turn.guideContext?{guideContext:turn.guideContext}:{}),origin:turn.kind==='companion'?'ai':'user',...(turn.kind==='companion'?{kind:'companion'}:{}),createdAt:turn.createdAt,status:turn.status,answer:turn.answer&&isExtractiveReadingQuote(turn.quote)?{...turn.answer,summary:answerSummary(turn),sourceRefs:turn.answer.sourceRefs.slice(0,4)}:turn.answer,activity:safeActivity(turn.activity),...(turn.evidenceIncomplete===true?{evidenceIncomplete:true}:{}),...(turn.activityTruncated===true?{activityTruncated:true}:{}),...(turn.error?{error:turn.error}:{}),...(turn.status==='failed'&&FAILURE_CODES.has(turn.failureCode)?{failureCode:turn.failureCode}:{})});
const empty=bookId=>bookId===null?{kind:'leafhour-library-chat',schemaVersion:1,scope:'library',conversationId:LIBRARY_CHAT_ID,turns:[]}:{kind:'marginalia-reader-chat',schemaVersion:1,bookId,turns:[]};

function contextFor(book,index,passageId,position){
  if(passageId!==undefined&&!index.byId.has(passageId))throw invalid('这段原文不存在');
  const front=new Set(book.chapters.filter(c=>['frontmatter','front_matter','title'].includes(c.kind)).map(c=>c.id));
  const firstBody=book.chapters.find(c=>c.kind==='body')||book.chapters.find(c=>!front.has(c.id));
  const readable=p=>p&&p.kind!=='source_heading'&&!front.has(p.chapterId);
  const preferred=[index.byId.get(book.readingStart?.passageId),index.byId.get(firstBody?.startPassageId),...index.rows].find(p=>readable(p)&&(!firstBody||p.chapterId===firstBody.id));
  const selected=index.byId.get(passageId)||index.byId.get(position?.passageId)||preferred||index.rows.find(readable)||index.rows[0];
  if(!selected)throw invalid('这本书还没有可提问的正文',409);
  const translation=variant=>text(selected.translations?.[variant]?.text,1000000)?selected.translations[variant]:null;
  const literal=translation('literal'),interpretive=translation('interpretive');
  return {passageId:selected.id,chapterId:selected.chapterId,chapterTitle:book.chapters.find(c=>c.id===selected.chapterId)?.title||null,original:selected.original,literal:literal?.text||null,interpretive:interpretive?.text||null,translationStatus:{literal:literal?.status||'missing',interpretive:interpretive?.status||'missing'}};
}

function conversationHistory(turns,scope={mode:'book'},contentVersion,bounded=false){
  const pairs=turns.filter(t=>!t.readingRecordsUsed&&!t.activity?.some(item=>item.recordSource)&&t.status==='completed'&&typeof answerSummary(t)==='string'&&(!contentVersion||t.contentVersion===contentVersion)&&(scope.mode==='library'||t.scope==='book')).map(t=>t.kind==='companion'?[{role:'assistant',content:answerSummary(t)}]:[{role:'user',content:t.text,...(t.guideContext?{guideContext:t.guideContext}:{}),...(t.quote?{quote:t.quote}:{}),...(t.replyTo?{replyTo:t.replyTo}:{})},{role:'assistant',content:answerSummary(t)}]);
  if(bounded){pairs.splice(0,Math.max(0,pairs.length-6));while(pairs.length&&bytes(pairs.flat())>24576)pairs.shift();}
  return pairs.flat();
}

export async function createReaderChatService({statisticsOnly=false,library,readingPlans,people=null,dataDir,dataStore=null,generator=null,clock=Date.now,onError=()=>{},companionGenerator=null,discussionGenerator=null,searchWeb,annotationGenerator=null,onCompanionOutcome=()=>{},validateVoice=null,exportVoice=null,restoreVoice=null,resolveGuide=null,generateImage=null,exportImage=null,restoreImage=null,conversationTimeoutMs=chatRuntimeTimeout()+30000}){
  if(!library?.getBook||!library?.records||!library?.addComment||!dataDir)throw new TypeError('Reader chat requires a library and data directory');
  let closed=false;const queues=new Map(),active=new Map();
  const ownerDir=user=>path.join(dataDir,'users',digest(identity(user).id),'chat');
  const filename=(user,bookId)=>path.join(ownerDir(user),bookId===null?'account-conversation.json':digest(bookId)+'.json');
  const budgetFile=dataStore?'limits/reader-chat':path.join(dataDir,'limits','reader-chat.json');
  const emptyBudget=()=>({requests:[],active:{}});
  const read=async(file,fallback)=>{if(dataStore)return dataStore.read(file,fallback);try{return JSON.parse(await readFile(file,'utf8'));}catch(error){if(error.code==='ENOENT')return structuredClone(fallback);throw error;}};

  // Local atomic renames alone do not prevent two Node processes from both
  // claiming a running turn. The short exclusive lock guards each read/write.
  const removeEmpty=async dir=>{try{await rmdir(dir);}catch(error){if(!['ENOENT','ENOTEMPTY','EEXIST'].includes(error.code))throw error;}};
  async function recoverLock(dir){
    try{
      if(Date.now()-(await stat(dir)).mtimeMs<=30000)return;
      const owners=await readdir(dir);
      if(!owners.length){await removeEmpty(dir);return;}
      if(owners.length!==1||!/^\d+-[a-f0-9-]+$/.test(owners[0]))return;
      const pid=Number(owners[0].split('-')[0]);let alive=Number.isSafeInteger(pid)&&pid>0;
      if(alive)try{process.kill(pid,0);}catch(error){if(error.code==='ESRCH')alive=false;}
      if(alive)return;
      // Only the process that removes this specific dead owner's file may
      // remove the directory. A second reaper cannot remove a new owner's lock.
      try{await unlink(path.join(dir,owners[0]));}catch(error){if(error.code==='ENOENT')return;throw error;}
      await removeEmpty(dir);
    }catch(error){if(error.code!=='ENOENT')throw error;}
  }
  async function lock(file){
    const dir=file+'.lock',owner=path.join(dir,process.pid+'-'+randomUUID()),started=Date.now();
    await mkdir(path.dirname(file),{recursive:true,mode:0o700});
    for(;;){
      try{
        await mkdir(dir,{mode:0o700});
        try{await writeFile(owner,'',{flag:'wx',mode:0o600});}catch(error){if(error.code==='ENOENT')continue;await removeEmpty(dir);throw error;}
        return async()=>{await unlink(owner).catch(error=>{if(error.code!=='ENOENT')throw error;});await removeEmpty(dir);};
      }catch(error){if(error.code!=='EEXIST')throw error;await recoverLock(dir);}
      if(Date.now()-started>5000)throw invalid('记录正在保存，请稍后重试',503);
      await delay(10);
    }
  }
  async function mutate(file,fallback,operation){
    if(dataStore)return dataStore.mutate(file,fallback,operation);
    const prior=queues.get(file)||Promise.resolve();
    const work=prior.catch(()=>{}).then(async()=>{
      const release=await lock(file);let pending;
      try{const data=await read(file,fallback),result=await operation(data);pending=file+'.'+randomUUID()+'.pending';await writeFile(pending,JSON.stringify(data),{mode:0o600});await rename(pending,file);pending=null;return structuredClone(result);}
      finally{if(pending)await unlink(pending).catch(()=>{});await release();}
    });
    queues.set(file,work);try{return await work;}finally{if(queues.get(file)===work)queues.delete(file);}
  }
  function expire(data,now){
    for(const turn of data.turns)if(turn.status==='running'&&(!Number.isFinite(turn.expiresAt)||turn.expiresAt<=now))Object.assign(turn,{status:'failed',answer:null,error:EXPIRED,failureCode:'interrupted'});
  }
  const mutateBook=(user,bookId,operation)=>{const now=clock();return mutate(filename(user,bookId),empty(bookId),data=>{expire(data,now);return operation(data);});};
  const libraryHistory=createLibraryChatHistory({read,mutate,ownerDir,publicTurn});
  const bookHistories=new Map();
  const historyFor=bookId=>{if(bookId===null)return libraryHistory;if(!bookHistories.has(bookId))bookHistories.set(bookId,createLibraryChatHistory({read,mutate,ownerDir,publicTurn,bookId}));return bookHistories.get(bookId);};
  async function archiveLibraryWindow(user,bookId=null){
    const history=historyFor(bookId);
    const turns=await mutateBook(user,bookId,data=>{let count=Math.max(0,data.turns.length-MAX_TURNS+1);while(count<data.turns.length&&bytes(data.turns.slice(count))>ACTIVE_BYTES)count++;return data.turns.slice(0,count).filter(t=>t.status!=='running').map(turn=>({...publicTurn(turn),...(bookId!==null&&turn.scope?{scope:turn.scope}:{})}));});
    if(!turns.length)return;
    await history.archive(user,turns);
    await mutateBook(user,bookId,data=>{
      const archived=new Map(turns.map(t=>[t.id,t]));
      for(const turn of data.turns)if(archived.has(turn.id)&&!valueEqual(publicTurn(turn),publicTurn(archived.get(turn.id))))throw invalid('对话归档与已有记录不一致，未覆盖记录',409);
      data.turns=data.turns.filter(t=>!archived.has(t.id));return null;
    });
  }
  function watchRun(user,bookId,id,runId,controller){
    let stopped=false,timer;
    const stop=()=>{stopped=true;clearTimeout(timer);controller.signal.removeEventListener('abort',stop);};
    const schedule=()=>{timer=setTimeout(check,CANCEL_POLL_MS);timer.unref?.();};
    async function check(){
      if(stopped||controller.signal.aborted)return;
      try{
        // Cancellation can be handled by another process or hosted instance.
        // Read the shared authority while generating, without extending its lease.
        const data=await read(filename(user,bookId),empty(bookId));
        if(stopped||controller.signal.aborted)return;
        const turn=data.turns.find(t=>t.id===id);
        if(closed||!turn||turn.runId!==runId||turn.status!=='running'||!Number.isFinite(turn.expiresAt)||turn.expiresAt<=clock()){controller.abort();return;}
      }catch{if(!stopped)controller.abort();return;}
      if(!stopped)schedule();
    }
    controller.signal.addEventListener('abort',stop,{once:true});
    schedule();return stop;
  }
  async function bookFor(user,bookId){identity(user);if(!text(bookId,128))throw invalid('找不到这本书',404);return library.getBook(user,bookId);}
  async function view(user,bookId,{passageId}={}){
    const book=await bookFor(user,bookId),index=sourceIndex(book),records=await library.records(user,bookId),context=contextFor(book,index,passageId,records.position);
    const saved=await mutateBook(user,bookId,data=>({scope:readChatScope(data.scope),turns:data.turns.filter(t=>t.kind!=='companion'||t.status==='completed'&&t.answer).map(publicTurn)}));
    return {available:!closed&&typeof generator==='function',bookId,title:book.title,contentVersion:book.contentVersion,context,...saved};
  }
  async function viewLibrary(user){
    identity(user);
    const turns=await mutateBook(user,null,data=>data.turns.map(publicTurn));
    return {available:!closed&&typeof generator==='function',bookId:LIBRARY_CHAT_ID,conversationId:LIBRARY_CHAT_ID,contentVersion:LIBRARY_CHAT_VERSION,scope:{mode:'library',revision:0},context:{scope:'library',currentBook:null,passageId:LIBRARY_CHAT_PASSAGE},turns};
  }
  async function findTurn(user,bookId,id){
    if(bookId!==null)await bookFor(user,bookId);else identity(user);
    if(!safeId(id))throw invalid('提问标识不正确');
    return mutateBook(user,bookId,async data=>{const turn=data.turns.find(t=>t.id===id);return turn?publicTurn(turn):historyFor(bookId).find(user,id);});
  }
  async function findLibraryTurn(user,id){
    identity(user);if(!safeId(id))throw invalid('提问标识不正确');
    return mutateBook(user,null,async data=>{const turn=data.turns.find(t=>t.id===id);return turn?publicTurn(turn):libraryHistory.find(user,id);});
  }
  async function configureScope(user,bookId,input){
    await bookFor(user,bookId);
    return mutateBook(user,bookId,data=>{data.scope=changeChatScope(readChatScope(data.scope),input,{running:data.turns.some(t=>t.status==='running')});return data.scope;});
  }
  async function quota(user,runId,{kind='conversation'}={}){
    const now=clock();
    const requestsFile=kind==='discussion'?'discussion-requests.json':'requests.json';
    await mutate(path.join(ownerDir(user),requestsFile),{requests:[]},data=>{
      data.requests=data.requests.filter(r=>Number.isFinite(r.at)&&r.at>now-HOUR_MS);
      if(data.requests.some(r=>r.id===runId))return null;
      if((!statisticsOnly||kind==='discussion')&&data.requests.length>=10)throw invalid(kind==='discussion'?'这一小时的讨论点请求次数已用完，请稍后继续':'这一小时的提问次数已用完，请稍后继续',429);
      if(!statisticsOnly&&kind==='companion'){const prior=data.requests.filter(r=>r.kind==='companion');if(prior.length>=3||prior.some(r=>now-r.at<300000))throw invalid('陪读稍后再来，先继续阅读',429);}
      data.requests.push({id:runId,at:now,kind});return null;
    });
  }
  async function reserveGlobal(nonce){
    const now=clock();
    return mutate(budgetFile,emptyBudget(),data=>{
      data.requests=data.requests.filter(r=>Number.isFinite(r.at)&&r.at>now-DAY_MS);
      for(const [key,lease]of Object.entries(data.active))if(!Number.isFinite(lease.expiresAt)||lease.expiresAt<=now)delete data.active[key];
      if(data.active[nonce]?.nonce===nonce)return {nonce};
      if(Object.keys(data.active).length>=2)throw invalid('阅读对话正在处理其他提问，请稍后再试',429);
      if(!statisticsOnly&&(data.requests.filter(r=>r.at>now-HOUR_MS).length>=100||data.requests.length>=500))throw invalid('阅读对话的共享请求额度已用完，请稍后继续',429);
      data.requests.push({nonce,at:now});data.active[nonce]={nonce,expiresAt:now+RUN_MS};return {nonce};
    });
  }
  async function releaseGlobal(ticket){
    await mutate(budgetFile,emptyBudget(),data=>{if(data.active[ticket.nonce]?.nonce===ticket.nonce)delete data.active[ticket.nonce];return null;});
  }
  async function finish(user,bookId,id,runId,changes){
    return mutateBook(user,bookId,data=>{const turn=data.turns.find(t=>t.id===id);if(!turn)throw invalid('找不到这次提问',404);if(turn.status==='running'&&turn.runId===runId)Object.assign(turn,changes);return publicTurn(turn);});
  }
  async function sendSubject(user,bookId,input,{onProgress,authorizePeople,authorizeImage,authorizeReadingRecords,readingRecordTimeZone,clientPlatform,operationId}={}){
    const libraryChat=bookId===null;
    const book=libraryChat?(identity(user),null):await bookFor(user,bookId);
    if(!input||Object.keys(input).some(k=>!['id','text','passageId','contentVersion','scopeRevision','quote','selectionOnly','replyTo','guideContext','reactions','preferenceWrites','peopleWrites','voice','billing'].includes(k))||!safeId(input.id)||!text(input.text,Number.MAX_SAFE_INTEGER)||!text(input.contentVersion,256)||!text(input.passageId,128))throw invalid('请提交有效消息');
    if(input.selectionOnly!==undefined&&(input.selectionOnly!==true||!book||input.quote===undefined||input.replyTo!==undefined||input.guideContext!==undefined||input.reactions!==undefined||input.voice!==undefined||input.peopleWrites===true||input.preferenceWrites===true))throw invalid('选文问答只能使用当前选文和本次问题');
    // Normalize without current-source validation: exact terminal retries are
    // historical receipts and survive later account translation edits.
    if(input.peopleWrites!==undefined&&typeof input.peopleWrites!=='boolean')throw invalid('人物资料授权格式不正确');
    if(input.preferenceWrites!==undefined&&typeof input.preferenceWrites!=='boolean')throw invalid('阅读偏好授权格式不正确');
    input={...input,...(input.guideContext!==undefined?{guideContext:normalizeChatGuideTarget(input.guideContext)}:{}),...(input.reactions!==undefined?{reactions:normalizeChatReactionTargets(input.reactions)}:{}),...(input.quote!==undefined?{quote:normalizeReadingChatQuote(input.quote,{bounded:input.selectionOnly===true})}:{}),...(input.replyTo!==undefined?{replyTo:normalizeChatReplyTarget(input.replyTo)}:{})};
    if(libraryChat&&(input.contentVersion!==LIBRARY_CHAT_VERSION||input.passageId!==LIBRARY_CHAT_PASSAGE||input.guideContext!==undefined||input.quote!==undefined||input.peopleWrites===true||input.preferenceWrites===true))throw invalid('书房对话只允许按需查阅资料，不接受书籍锚点或修改授权');
    const index=book?sourceIndex(book):null,contentVersion=book?.contentVersion||LIBRARY_CHAT_VERSION;
    const runId=randomUUID(),now=clock();
    const claimed=await mutateBook(user,bookId,async data=>{
      const old=data.turns.find(t=>t.id===input.id)||await historyFor(bookId).find(user,input.id);
      if(old){if(!!old.selectionOnly!==!!input.selectionOnly||!!old.peopleWrites!==!!input.peopleWrites||!!old.preferenceWrites!==!!input.preferenceWrites||old.passageId!==input.passageId||old.text!==input.text||old.contentVersion!==input.contentVersion||(old.scopeRevision??0)!==(input.scopeRevision??0)||!valueEqual(old.quote??null,input.quote??null)||!valueEqual(old.guideContext?chatGuideTarget(old.guideContext):null,input.guideContext??null)||!valueEqual(old.voice??null,input.voice??null)||!valueEqual(old.reactionTargets??[],input.reactions??[])||!valueEqual(old.replyTo?normalizeChatReplyTarget(old.replyTo):null,input.replyTo??null))throw invalid('重复提交标识与原提问或查阅范围不一致',409);if(old.status==='running')throw invalid('这次提问正在回答，请稍后查看',409);return {created:false,turn:publicTurn(old)};}
      if(book&&!index.byId.has(input.passageId))throw invalid('这段原文不存在');
      if(input.contentVersion!==contentVersion)throw invalid('原文版本已变化，请重新打开这一段',input.quote?422:409);
      if(input.quote!==undefined){try{validateCurrentReadingChatQuote(input.quote,book,{bounded:input.selectionOnly===true});if(input.quote.parts[0].passageId!==input.passageId)throw Error('context');}catch{throw invalid('所选文字已变化，请移除或重新选择后再提问。',422);}}
      const scope=libraryChat?{mode:'library',revision:0}:readChatScope(data.scope);checkChatScopeRevision(scope,input);
      const targetOf=async id=>{
        const target=data.turns.find(t=>t.id===id)||await historyFor(bookId).find(user,id);
        if(target?.readingRecordsUsed||target?.activity?.some(item=>item.recordSource))throw invalid('请直接重新提问，阅读记录会按当前权限查询',409);
        return target;
      };
      const replyTo=input.replyTo?resolveChatReplyReference(input.replyTo,await targetOf(input.replyTo.turnId),contentVersion):undefined;
      const reactions=input.reactions?.length?await resolveChatReactions(input.reactions,targetOf,contentVersion):undefined;
      const guideContext=input.guideContext?(typeof resolveGuide==='function'?await resolveGuide(user,input.guideContext,{bookId,contentVersion,sourceKind:'cloud'}):(()=>{throw invalid('阅读前导引用暂不可核验',503);})()):undefined;
      const selected=index?.byId.get(input.passageId),location={book:book?{bookId:book.bookId,contentVersion:book.contentVersion,...(input.selectionOnly?{}:{title:book.title})}:null,...(book?{passageId:input.passageId,chapterId:selected.chapterId,...(input.selectionOnly?{}:{chapterTitle:book.chapters.find(c=>c.id===selected.chapterId)?.title||null})}:{}),text:input.text,...(guideContext?{guideContext}:{}),...(reactions?.length?{reactions}:{}),...(input.voice?{voice:input.voice}:{}),...(input.quote?{quote:input.quote}:{}),...(input.selectionOnly?{selectionOnly:true}:{}),...(replyTo?{replyTo}:{})};
      // Preflight the actual shared encoder before claim/comment/quota/pause.
      encodeReadingChatInput(location);

      if(closed||typeof generator!=='function')throw invalid('阅读对话服务尚未配置',503);
      if(data.turns.some(t=>t.status==='running'&&t.kind!=='companion'))throw invalid(libraryChat?'还有一条消息正在回答':'这本书还有一条提问正在回答',409);
      if(data.turns.length>=MAX_TURNS||bytes(data.turns)>ACTIVE_BYTES)return {archiveNeeded:true};
      if(input.voice!==undefined){if(typeof validateVoice!=='function')throw invalid('语音服务尚未配置',503);input={...input,voice:await validateVoice(user,input.voice)};}
      const turn={...(input.reactions?.length?{reactionTargets:input.reactions}:{}),...(input.peopleWrites===true?{peopleWrites:true}:{}),...(input.preferenceWrites===true?{preferenceWrites:true}:{}),id:input.id,passageId:input.passageId,contentVersion:input.contentVersion,text:input.text,...(guideContext?{guideContext}:{}),...(reactions?.length?{reactions}:{}),...(input.voice?{voice:input.voice}:{}),...(input.quote?{quote:input.quote}:{}),...(input.selectionOnly?{selectionOnly:true}:{}),...(replyTo?{replyTo}:{}),origin:'user',createdAt:new Date(now).toISOString(),status:'running',answer:null,activity:[],runId,expiresAt:now+conversationTimeoutMs,scope:input.selectionOnly?'book':scope.mode,scopeRevision:scope.revision};
      const archived=input.selectionOnly?[]:await historyFor(bookId).all(user);
      const activeIds=new Set(data.turns.map(t=>t.id));
      const history=input.selectionOnly?[]:conversationHistory([...archived.filter(t=>!activeIds.has(t.id)),...data.turns],scope,contentVersion);
      const paused=data.turns.filter(t=>t.kind==='companion'&&t.status==='running').map(t=>{t.status='cancelled';t.answer=null;return t.id;});
      const previousTurn=[...archived,...data.turns].findLast(t=>t.kind!=='companion');
      const previousImage=!!(previousTurn?.images||previousTurn?.answer?.images)?.length;
      data.turns.push(turn);return {created:true,turn:publicTurn(turn),history,scope,paused,location,imageRequested:!input.selectionOnly&&chatImageIntent(input.text,{previousImage})};
    });
    if(claimed.archiveNeeded){await archiveLibraryWindow(user,bookId);return sendSubject(user,bookId,input,{onProgress,authorizePeople,authorizeImage,authorizeReadingRecords,readingRecordTimeZone,clientPlatform,operationId});}
    if(!claimed.created)return claimed.turn;
    for(const run of active.values())if(run.user.id===user.id&&run.bookId===bookId&&claimed.paused.includes(run.id))run.controller.abort();
    const controller=new AbortController(),key=runId;
    const running={controller,user,bookId,id:input.id,runId};active.set(key,running);
    const traceDelivery=operationId?Promise.withResolvers():null;
    let timer,ticket=null,stopWatching=()=>{},phase='record-question',traceOutcome;
    try{
      if(closed)return await finish(user,bookId,input.id,runId,{status:'cancelled',answer:null});
      if(book)try{await library.addComment(user,bookId,{id:'chat-'+input.id,passageId:input.passageId,text:input.text,origin:'user',contentVersion:input.contentVersion,clientPlatform},'questions');}
      catch(error){
        // The claimed chat turn is the canonical original. A full redundant
        // notebook mirror must not impose a second dialogue storage quota.
        if(error?.status!==413||error?.code!=='PERSONAL_RECORD_CAPACITY')throw error;
      }
      // Ordinary chat has no product frequency quota; the durable running turn
      // still serializes each conversation and cancellation remains authoritative.
      // Cancellation may have been persisted by another process while the
      // original question was entering the library or waiting for its quota.
      const current=await mutateBook(user,bookId,data=>publicTurn(data.turns.find(t=>t.id===input.id)));
      if(current.status!=='running'||controller.signal.aborted)return current;
      const abort=new Promise((resolve,reject)=>{
        controller.signal.addEventListener('abort',()=>reject(invalid('回答已取消或超时',408)),{once:true});
      });
      timer=setTimeout(()=>controller.abort(),Math.max(0,now+conversationTimeoutMs-clock()));timer.unref?.();
      stopWatching=watchRun(user,bookId,input.id,runId,controller);
      const onActivity=async activity=>{
        if(controller.signal.aborted)return;
        await mutateBook(user,bookId,data=>{
          const turn=data.turns.find(t=>t.id===input.id);
          if(controller.signal.aborted||!turn||turn.runId!==runId||turn.status!=='running'||turn.expiresAt<=clock())return null;
          const item=safeActivity([activity])[0];if(!item)return null;
          if(item.status==='failed'||item.partialFailure===true)turn.evidenceIncomplete=true;
          if(item.status==='completed'&&(item.recordSource||item.tool==='reader_recall_shelf'||item.tool?.endsWith('_reflection')||item.tool==='reader_recall_reflections'))turn.readingRecordsUsed=true;
          const activities=turn.activity||[];
          const prior=activities.findLastIndex(a=>item.callId?a.callId===item.callId:!a.callId&&a.tool===item.tool&&a.status==='running');
          if(prior>=0)activities[prior]=item;else activities.push(item);
          if(activities.length>48)turn.activityTruncated=true;
          turn.activity=activities.slice(-48);return null;
        });
      };
      const readingRecordAccess=!!(!input.selectionOnly&&authorizeReadingRecords&&await authorizeReadingRecords());
      const tools=createReadingAgentTools({library,user,people,searchWeb,generateImage:generateImage&&claimed.imageRequested?((args,options)=>generateImage(user,input.id,args,{...options,onSaved:async image=>{await mutateBook(user,bookId,data=>{const turn=data.turns.find(t=>t.id===input.id);if(turn?.runId===runId)turn.images=[normalizeChatImageReceipt(image)];return null;});},authorize:async()=>{controller.signal.throwIfAborted();if(authorizeImage&&await authorizeImage()===false)return false;const current=await read(filename(user,bookId),empty(bookId));const turn=current.turns.find(t=>t.id===input.id);if(!turn||turn.runId!==runId||turn.status!=='running'||turn.expiresAt<=clock())return false;if(book)await bookFor(user,bookId);return !controller.signal.aborted;}})):null,allowPersonWrites:input.peopleWrites===true,authorizePeople,currentBook:book,bookId,passageId:book?input.passageId:undefined,scope:input.selectionOnly?'book':claimed.scope.mode,excerpt:input.selectionOnly?input.quote:null,readOnly:libraryChat||input.selectionOnly===true,allowPreferenceWrites:input.preferenceWrites===true,reflectionAccess:input.selectionOnly?null:reflectionCommand(input.text,input.id),readingRecordAccess,authorizeReadingRecords,readingRecordTimeZone,readingRecordNow:now,readingPlans,allowPlanWrites:libraryChat&&requestsReadingPlanWrite(input.text),signal:controller.signal,onActivity});
      const characterEvidence=input.quote?.purpose==='character-evidence';
      let readEvidence=false,attemptedCitation=false;
      const agentTools=characterEvidence?{...tools,async execute(name,...args){
        if(name==='reader_cite')attemptedCitation=true;
        const result=await tools.execute(name,...args);
        if(name==='reader_get_context'&&!result.error&&result.passages?.length)readEvidence=true;
        return result;
      }}:tools;
      let sequence=0;
      const extractive=isExtractiveReadingQuote(input.quote);
      const progress=!extractive&&typeof onProgress==='function'?async value=>{
        if(controller.signal.aborted||!Number.isSafeInteger(value?.sequence)||value.sequence<=sequence||typeof value.text!=='string'||!value.text.isWellFormed())return;
        // watchRun checks shared cancellation every 500ms. Token delivery must
        // not add a cloud-storage read per chunk or persist provisional text.
        sequence=value.sequence;await onProgress({type:'progress',id:input.id,sequence,text:value.text});
      }:undefined;
      const job={kind:'conversation',...claimed.location,history:claimed.history,readingRecordAccess:!!authorizeReadingRecords&&!input.selectionOnly,runId,requestId:input.id,...(operationId?{operationId}:{}),signal:controller.signal,tools:agentTools,...(progress?{onProgress:progress}:{})};
      // The delivery promise is local to this process and must stay out of provider jobs.
      if(traceDelivery)Object.defineProperty(job,agentTraceDelivery,{value:{startedAt:now,promise:traceDelivery.promise}});
      phase='generation';
      const candidate=await Promise.race([
        Promise.resolve().then(()=>withBackendExecutionAuthority(user,async()=>{await tools.assertReadingRecords();return !controller.signal.aborted;},()=>generator(job))),abort
      ]);
      phase='verify-source';
      if(candidate?.kind!=='conversation'||!text(candidate.summary,Number.MAX_SAFE_INTEGER))throw invalid('回答内容无效');
      await tools.verify();
      const refs=tools.sources();
      const noCharacterEvidence=characterEvidence&&!refs.length&&readEvidence&&!attemptedCitation;
      if(extractive&&!refs.length&&!noCharacterEvidence)throw invalid('回答需要可核对的原文引用');
      if(bytes(refs)>32000)throw invalid('回答引用过长');
      const result=input.quote?.purpose==='chapter-recap'?chapterRecapAnswer(chapterRecapSource(book,input.quote),refs):
        extractive?characterEvidenceAnswer(input.quote,refs):{summary:candidate.summary,sourceRefs:refs};
      const answer={kind:'conversation',...result,recommendations:tools.recommendations(),...(tools.readingPlans().length?{readingPlans:tools.readingPlans()}:{}),...(tools.images?.().length?{images:tools.images()}:{}),...(tools.peopleSources?.().length?{personSources:tools.peopleSources()}:{}),origin:'ai'};
      phase='verify-version';if(book){const fresh=await bookFor(user,bookId);
      if(fresh.contentVersion!==book.contentVersion||sourceIndex(fresh).byId.get(input.passageId)?.original!==index.byId.get(input.passageId)?.original)throw invalid('原文版本已变化',409);
      if(input.quote)validateCurrentReadingChatQuote(input.quote,fresh,{bounded:input.selectionOnly===true});}
      if(controller.signal.aborted)throw invalid('回答已取消',408);
      phase='save-answer';
      if(noCharacterEvidence)return await finish(user,bookId,input.id,runId,{status:'failed',answer:null,error:NO_CHARACTER_EVIDENCE,failureCode:'no_character_evidence'});
      const saved=await withCandidateDelivery(candidate,()=>finish(user,bookId,input.id,runId,{status:'completed',answer}),{accept:value=>value?.status==='completed'});
      traceOutcome={status:saved.status,output:saved.answer?.summary};
      return saved;
    }catch(error){
      if(!controller.signal.aborted&&error?.status!==429)try{onError(error,{phase,requestId:input.id});}catch{}
      const code=Object.getOwnPropertyDescriptor(error||{},'code')?.value;
      const failureCode=phase==='save-answer'?'save_failed':code==='PRICING_REFERENCE_UNAVAILABLE'?'pricing_unavailable':phase==='verify-source'?'result_invalid':phase==='verify-version'?'context_changed':'generation_failed';
      const turn=await finish(user,bookId,input.id,runId,{status:'failed',answer:null,error:FAILED,failureCode});
      traceOutcome={status:turn.status};
      if(error?.status===429)throw error;
      return turn;
    }finally{
      traceDelivery?.resolve(traceOutcome??{status:controller.signal.aborted?'cancelled':'failed'});
      stopWatching();clearTimeout(timer);controller.abort();active.delete(key);if(ticket)await releaseGlobal(ticket).catch(()=>{});
    }
  }
  const send=(user,bookId,input,options)=>{if(bookId===null)return Promise.reject(invalid('找不到这本书',404));return sendSubject(user,bookId,input,options);};
  const sendLibrary=(user,input,options)=>sendSubject(user,null,{...input,passageId:input?.passageId??LIBRARY_CHAT_PASSAGE,contentVersion:input?.contentVersion??LIBRARY_CHAT_VERSION,scopeRevision:input?.scopeRevision??0},options);
  async function cancel(user,bookId,id){
    await bookFor(user,bookId);return cancelSubject(user,bookId,id);
  }
  async function cancelSubject(user,bookId,id){
    identity(user);if(!safeId(id))throw invalid('提问标识不正确');
    const turn=await mutateBook(user,bookId,async data=>{const turn=data.turns.find(t=>t.id===id);if(!turn){const archived=await historyFor(bookId).find(user,id);if(archived)return archived;throw invalid('找不到这次提问',404);}if(turn.status==='running'){turn.status='cancelled';turn.answer=null;}return publicTurn(turn);});
    for(const run of active.values())if(run.user.id===user.id&&run.bookId===bookId&&run.id===id)run.controller.abort();
    return turn;
  }
  async function close(){
    closed=true;
    // The annotation child closes first with its own active map; parent close
    // then finishes conversation runs and queues as before.
    await annotations.close().catch(()=>{});
    await local.close();
    unregisterGrantRevocation?.();
    unregisterSourceMutation?.();
    await Promise.all([...active.values()].map(async run=>{await finish(run.user,run.bookId,run.id,run.runId,{status:'cancelled',answer:null});run.controller.abort();}));
    await Promise.allSettled([...queues.values()]);
  }
  async function withVoiceAssets(user,payload){
    const voices=new Map(payload.turns.filter(t=>t.voice).map(t=>[t.voice.id,t.voice]));
    let result=payload;
    if(voices.size){
      if(typeof exportVoice!=='function')throw invalid('语音导出服务尚未配置，请保留原记录',503);
      const voiceAssets=[];for(const receipt of voices.values()){
        const asset=await exportVoice(user,receipt);
        if(!valueEqual(asset?.receipt,receipt)||!Array.isArray(asset?.parts))throw invalid('语音导出无法核对',409);
        voiceAssets.push(asset);
      }
      result={...result,voiceAssets};
    }
    const images=historyImages(payload.turns);
    if(images.size){
      if(typeof exportImage!=='function')throw invalid('图片导出服务尚未配置，请保留原记录',503);
      const imageAssets=[];for(const receipt of images.values()){
        const asset=await exportImage(user,receipt);
        if(!valueEqual(asset?.receipt,receipt)||!Array.isArray(asset?.parts))throw invalid('图片导出无法核对',409);
        imageAssets.push(asset);
      }
      result={...result,imageAssets};
    }
    return result;
  }
  function historyImages(turns){
    const images=new Map();
    for(const turn of turns)for(const value of [...(turn.images||[]),...(turn.answer?.images||[])]){
      const receipt=normalizeChatImageReceipt(value),previous=images.get(receipt.id);
      if(previous&&!valueEqual(previous,receipt))throw invalid('图片回执与对话不一致',409);
      images.set(receipt.id,receipt);
    }
    return images;
  }
  async function validateVoiceAssets(user,history,turns){
    const voices=new Map(turns.filter(t=>t.voice).map(t=>[t.voice.id,t.voice]));
    if(history.voiceAssets!==undefined&&!Array.isArray(history.voiceAssets))throw invalid('语音备份格式不正确');
    const assets=history.voiceAssets||[],seen=new Set();
    if(voices.size||assets.length){
      if(typeof restoreVoice!=='function')throw invalid('语音恢复服务尚未配置，原记录未覆盖',503);
      for(const asset of assets){
        const receipt=normalizeChatVoiceReceipt(asset?.receipt);
        if(seen.has(receipt.id)||!valueEqual(voices.get(receipt.id),receipt))throw invalid('语音备份与对话不一致',409);
        seen.add(receipt.id);const checked=await restoreVoice(user,asset,{validateOnly:true});
        if(!valueEqual(checked,receipt))throw invalid('语音备份校验失败',409);
      }
      if(seen.size!==voices.size)throw invalid('语音备份缺少原始音频，原记录未覆盖',409);
    }
    const images=historyImages(turns),imageSeen=new Set();
    if(history.imageAssets!==undefined&&!Array.isArray(history.imageAssets))throw invalid('图片备份格式不正确');
    const imageAssets=history.imageAssets||[];
    if(images.size||imageAssets.length){
      if(typeof restoreImage!=='function')throw invalid('图片恢复服务尚未配置，原记录未覆盖',503);
      for(const asset of imageAssets){
        const receipt=normalizeChatImageReceipt(asset?.receipt);
        if(imageSeen.has(receipt.id)||!valueEqual(images.get(receipt.id),receipt))throw invalid('图片备份与对话不一致',409);
        imageSeen.add(receipt.id);const checked=await restoreImage(user,asset,{validateOnly:true});
        if(!valueEqual(checked,receipt))throw invalid('图片备份校验失败',409);
      }
      if(imageSeen.size!==images.size)throw invalid('图片备份缺少原始图片，原记录未覆盖',409);
    }
    return assets;
  }
  async function exportHistory(user,bookId){
    const book=await bookFor(user,bookId),data=await read(filename(user,bookId),empty(bookId));
    const archived=await historyFor(bookId).all(user),activeIds=new Set(data.turns.map(t=>t.id));
    return withVoiceAssets(user,{...empty(bookId),turns:[...archived.filter(t=>!activeIds.has(t.id)),...data.turns].filter(t=>t.kind!=='companion'||t.status==='completed'&&t.answer).map(t=>exportChatTurn(publicTurn(t),book))});
  }
  async function exportLibraryHistory(user){
    identity(user);const activeTurns=await mutateBook(user,null,data=>data.turns.map(publicTurn)),turns=await libraryHistory.all(user);
    const archived=new Map(turns.map(t=>[t.id,t]));
    for(const turn of activeTurns){const old=archived.get(turn.id);if(old){if(!valueEqual(old,turn))throw invalid('对话归档与已有记录不一致，未覆盖记录',409);}else turns.push(turn);}
    return withVoiceAssets(user,{...empty(null),contentVersion:LIBRARY_CHAT_VERSION,exportedAt:new Date(clock()).toISOString(),turns});
  }
  function mergeHistory(data,turns,book,books,storedBook){
    for(const incoming of turns){const existing=data.turns.find(t=>t.id===incoming.id);
      if(existing){if(!!existing.selectionOnly!==!!incoming.selectionOnly||existing.passageId!==incoming.passageId||existing.contentVersion!==incoming.contentVersion||existing.text!==incoming.text||!valueEqual(existing.quote??null,incoming.quote??null)||!valueEqual(existing.guideContext??null,incoming.guideContext??null)||!valueEqual(existing.voice??null,incoming.voice??null)||!valueEqual(existing.replyTo??null,incoming.replyTo??null)||!valueEqual(existing.reactions??[],incoming.reactions??[])||(existing.kind==='companion')!==(incoming.kind==='companion')||incoming.status==='completed'&&(existing.status!=='completed'||!valueEqual(portableChatTurns({...empty(book.bookId),turns:[{...exportChatTurn(publicTurn(existing),storedBook),replyTo:undefined,reactions:undefined,reactionTargets:undefined}]},book,books)[0].answer,incoming.answer)))throw invalid('备份对话标识与已有历史冲突，未覆盖记录',409);}
    }
    const missing=turns.filter(t=>!data.turns.some(old=>old.id===t.id));
    // Imported history cannot silently become context for the narrower book scope.
    return missing.map(t=>({...t,scope:'library'}));
  }
  async function validateHistory(user,book,history,books){
    identity(user);const turns=portableChatTurns(history,book,books),data=await read(filename(user,book.bookId),empty(book.bookId)),archived=await historyFor(book.bookId).all(user);data.turns=[...archived,...data.turns];const storedBook=data.turns.length?await bookFor(user,book.bookId):book;mergeHistory(data,turns,book,books,storedBook);await validateVoiceAssets(user,history,turns);return turns;
  }
  async function restoreHistory(user,book,history,books){
    const turns=await validateHistory(user,book,history,books),storedBook=await bookFor(user,book.bookId);
    for(const asset of history.voiceAssets||[]){const restored=await restoreVoice(user,asset,{validateOnly:false});if(!valueEqual(restored,asset.receipt))throw invalid('语音恢复校验失败',409);}
    for(const asset of history.imageAssets||[]){const restored=await restoreImage(user,asset,{validateOnly:false});if(!valueEqual(restored,asset.receipt))throw invalid('图片恢复校验失败',409);}
    const archived=await historyFor(book.bookId).all(user);
    return mutateBook(user,book.bookId,data=>{const added=mergeHistory({turns:[...archived,...data.turns]},turns,book,books,storedBook);data.turns.push(...added);return {restored:added.length};});
  }
  const local=createLocalReaderChatService({read,mutate,ownerDir,identity,generator,clock,timeoutMs:conversationTimeoutMs,onError,validateVoice,resolveGuide});
  const discussion=createLibraryDiscussion({library,identity,generator:discussionGenerator,quota,reserveGlobal,releaseGlobal,getClosed:()=>closed});
  const companion=createReaderCompanionService({bookFor,mutateBook,clock,generator:companionGenerator,quota,reserveGlobal,releaseGlobal,watchRun,active,publicTurn,conversationHistory:(turns,scope,version)=>conversationHistory(turns,scope,version,true),cancel,getClosed:()=>closed,onOutcome:onCompanionOutcome});
  // GET-195: the child chat.annotations service reuses these exact closures for
  // identity, paths, transactions and quotas; it keeps its own active map.
  const annotations=createReaderAnnotationsService({library,bookFor,identity,dataDir,read,mutate,quota,reserveGlobal,releaseGlobal,clock,generator:annotationGenerator,onError,getClosed:()=>closed});
  const unregisterSourceMutation=typeof library.registerSourceMutation==='function'?library.registerSourceMutation((user,bookId,event)=>annotations.fence(user,bookId,event)):null;
  // GET-195: a revoked external grant must touch the same annotations wrapper
  // before the revocation is acknowledged, so a held external put CAS retries,
  // re-authorizes and fails instead of writing after the ACK.
  const unregisterGrantRevocation=typeof library.registerGrantRevocation==='function'?library.registerGrantRevocation((ownerId,grantId)=>annotations.grantRevoked(ownerId,grantId)):null;
  return {get available(){return !closed&&typeof generator==='function';},view,viewLibrary,findTurn,findLibraryTurn,configureScope,send,sendLibrary,cancel,cancelLibrary:(user,id)=>cancelSubject(user,null,id),close,companion,discussion,annotations,exportHistory,exportLibraryHistory,validateHistory,restoreHistory,local};
}

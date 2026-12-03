export const chatFailureUncertain=error=>error?.preSubmit!==true&&!['not_started','released','cancelled','reversed'].includes(error?.billingOperation?.status)&&(!error?.status||error.status===409||error.status>=500);
import {READING_CHAT_SCOPES,readChatScope} from './reading-chat-scope.mjs';
import {normalizeReadingChatQuote} from './reading-chat-quote.mjs';
import {CHAT_TEXT_LIMIT,chatRequestPayload as payloadFor,readPendingChatRequest,matchesChatRequest as matches,validChatPreview,validRevision,interruptedChatTurn} from './library-chat-context.mjs';
export {CHAT_TEXT_LIMIT} from './library-chat-context.mjs';
const draftText=value=>typeof value==='string'?value:typeof value?.text==='string'?value.text:'';
const quoteState=(quote=null,quoteRevision=null,selectionOnly=false)=>({quote,quoteRevision,selectionOnly});
const bindDraftToQuote=(draft,head)=>draft?.selectionOnly&&(!head.selectionOnly||head.quoteRevision!==draft.quoteRevision)?quoteState(null,draft.quoteRevision,true):head;

// Async tickets are scoped to both the account and the selected book. Stopping a
// run changes its operation ticket before a late send response can be applied.
export function createLibraryChatState({readDraft=()=>'',writeDraft=()=>{},readPending=()=>null,writePending=()=>{},readQuoteHead=()=>null,writeQuoteHead=()=>{},readQuoteAck=()=>null,writeQuoteAck=()=>{},makeQuoteRevision=()=>crypto.randomUUID(),makeId=()=>crypto.randomUUID()}={}){
  let epoch=0,loadSequence=0,operation=0,scopeOperation=0,streamSequence=0,unsavedQuote=null,quoteRejectedRevision=null;
  const freshState=()=>({owner:null,bookId:null,draft:'',...quoteState(),data:null,turns:[],phase:'idle',loadError:null,pending:null,retry:null,notice:'',scopePending:null,scopeUnconfirmed:false});
  let state=freshState();
  const current=ticket=>!!ticket&&ticket.epoch===epoch&&ticket.owner===state.owner&&ticket.bookId===state.bookId;
  const ticket=extra=>({epoch,owner:state.owner,bookId:state.bookId,...extra});
  const saveDraft=(text,selectionOnly,quoteRevision)=>writeDraft(state.owner,state.bookId,selectionOnly&&text?{text,selectionOnly:true,quoteRevision}:text);
  const persist=()=>{
    if(!state.owner||!state.bookId)return false;
    if(state.selectionOnly&&state.draft){
      const saved=readQuote(state.owner,state.bookId);
      // Another tab may have accepted this quote while this composer stayed open.
      // Link the draft to a current restricted head before writing its question.
      if((!saved.selectionOnly||saved.quoteRevision!==state.quoteRevision)&&!setQuote(state.quote,{selectionOnly:true}))return false;
    }
    try{saveDraft(state.draft,state.selectionOnly,state.quoteRevision);return true;}catch{return false;}
  };
  const persistPending=record=>{if(state.owner&&state.bookId&&typeof record?.draftText==='string')try{writePending(state.owner,state.bookId,{schemaVersion:1,owner:state.owner,bookId:state.bookId,payload:payloadFor(record.payload),draftText:record.draftText,...(record.quoteRevision?{quoteRevision:record.quoteRevision}:{}),...(record.partial?{partial:record.partial}:{})});}catch{}};
  const clearPending=payload=>{if(state.owner&&state.bookId)try{const saved=readPending(state.owner,state.bookId);if(!saved||saved.payload?.id===payload.id)writePending(state.owner,state.bookId,null);}catch{}};
  function restoredPending(owner,bookId){
    try{return readPendingChatRequest(readPending(owner,bookId),owner,bookId);}catch{return null;}
  }
  const acknowledged=new Set();
  function readQuote(owner,bookId,fallback=quoteState()){
    try{
      const head=readQuoteHead(owner,bookId);
      if(unsavedQuote?.owner===owner&&unsavedQuote.bookId===bookId){
        // A failed write did not make an old readable head a newer intent.
        if(!unsavedQuote.priorKnown||!head||head.revision===unsavedQuote.priorRevision)return fallback;
        unsavedQuote=null; // A different persisted revision belongs to another explicit edit.
      }
      if(!head)return fallback;
      if(head.schemaVersion!==1||head.owner!==owner||head.bookId!==bookId||!validRevision(head.revision)||Object.keys(head).some(k=>!['schemaVersion','owner','bookId','revision','quote','selectionOnly'].includes(k))||head.selectionOnly!==undefined&&head.selectionOnly!==true)return quoteState();
      const ack=readQuoteAck(owner,bookId,head.revision),done=ack?.schemaVersion===1&&ack.owner===owner&&ack.bookId===bookId&&ack.revision===head.revision||acknowledged.has(owner+'\0'+bookId+'\0'+head.revision);
      const quote=head.quote===null?null:normalizeReadingChatQuote(head.quote);
      if(quote&&quote.bookId!==bookId)return quoteState();
      return quoteState(done?null:quote,head.revision,!done&&head.selectionOnly===true);
    }catch{return fallback;}
  }
  function acknowledgeQuote(tracked){
    const revision=tracked?.quoteRevision;if(!revision)return true;
    const owner=state.owner,bookId=state.bookId;let saved=true;
    // Never rewrite/delete the shared head. A concurrent tab owns its revision.
    try{writeQuoteAck(owner,bookId,revision,{schemaVersion:1,owner,bookId,revision});}catch{saved=false;}
    acknowledged.add(owner+'\0'+bookId+'\0'+revision);
    const fallback=state.quoteRevision===revision?quoteState(null,revision):state;
    Object.assign(state,readQuote(owner,bookId,fallback));return saved;
  }
  const canChangeQuote=()=>!!state.owner&&!!state.bookId&&!state.pending&&!state.retry?.uncertain&&!state.scopePending;
  function quoteReady(){
    if(!state.quote)return !state.selectionOnly;const part=state.quote.parts[0],context=state.data?.context;
    if(state.quoteRevision===quoteRejectedRevision||state.quote.bookId!==state.bookId||state.quote.contentVersion!==state.data?.contentVersion||part.passageId!==context?.passageId)return false;
    // Current GET includes the first source/translation; never certify unseen parts.
    if(Object.hasOwn(context,part.layer)){
      const source=context[part.layer];if(typeof source!=='string'||source.slice(part.start,part.end)!==part.text||part.layer!=='original'&&context.translationStatus?.[part.layer]!==part.translationStatus)return false;
    }
    return true;
  }
  function clearExactDraft(snapshot,revision){
    if(typeof snapshot!=='string')return true;
    // A different tab may have saved a later draft while this request ran.
    let saved,latest,readable=false,same=false;
    try{
      saved=readDraft(state.owner,state.bookId);
      latest=draftText(saved);readable=true;
      same=latest===snapshot&&(!saved?.selectionOnly||saved.quoteRevision===revision);
    }catch{}
    if(state.draft!==snapshot)return !readable||same?persist():true;
    if(readable&&!same){
      state.draft=latest;
      if(saved?.selectionOnly)Object.assign(state,bindDraftToQuote(saved,readQuote(state.owner,state.bookId)));
      return true;
    }
    state.draft='';return persist();
  }
  const restore=(text,selectionOnly)=>{if(!state.draft&&(!selectionOnly||state.selectionOnly)){state.draft=text;persist();}};
  const putTurn=turn=>{const index=state.turns.findIndex(t=>t.id===turn.id);state.turns=index<0?[...state.turns,turn]:state.turns.map((t,i)=>i===index?turn:t);};
  const validText=()=>!!state.draft.trim()&&state.draft.length<=CHAT_TEXT_LIMIT;
  const canSend=()=>!!state.owner&&!!state.bookId&&state.phase==='ready'&&state.data?.available===true&&!!state.data.context?.passageId&&!state.pending&&!state.scopePending&&!state.scopeUnconfirmed&&(state.retry?.uncertain?state.retry.checked&&state.data.context.passageId===state.retry.payload.passageId:quoteReady()&&validText());
  function finish(turn){
    const pending=state.pending,tracked=pending?.id===turn.id?pending:state.retry?.payload.id===turn.id?state.retry:null;
    const preview=turn.status==='running'&&state.turns.find(t=>t.id===turn.id)?.partial;
    putTurn(preview?{...turn,partial:preview}:turn);
    if(turn.status==='running'){
      state.pending={...(pending||{}),id:turn.id,text:turn.text,payload:payloadFor(turn),draftText:tracked?.draftText??null,quoteRevision:tracked?.quoteRevision||null,partial:tracked?.partial,status:'running'};persistPending(state.pending);return;
    }
    state.pending=null;
    if(turn.status==='completed'){
      const draftCleared=clearExactDraft(tracked?.draftText,tracked?.quoteRevision);
      const keepRestrictedDraft=state.selectionOnly&&state.draft||turn.selectionOnly&&!draftCleared;
      const quoteSaved=keepRestrictedDraft||acknowledgeQuote(tracked);
      if(draftCleared&&quoteSaved)clearPending(payloadFor(turn));state.retry=null;state.notice='';
    }else{
      clearPending(payloadFor(turn));
      const head=readQuote(state.owner,state.bookId,state);
      Object.assign(state,bindDraftToQuote(state.draft?state:null,head));
      restore(turn.text,turn.selectionOnly);state.retry={payload:payloadFor(turn),draftText:tracked?.draftText??turn.text,quoteRevision:tracked?.quoteRevision||null,uncertain:false,checked:true};state.notice={id:turn.status==='cancelled'?'chat.stopped':'cs.noAnswer'};
    }
  }
  function setQuote(value,{selectionOnly=false,release=false}={}){
    if(!canChangeQuote())return false;
    const before=readQuote(state.owner,state.bookId,state);
    const bounded=!release&&(selectionOnly||state.selectionOnly||before.selectionOnly);
    let quote;try{quote=value===null?null:normalizeReadingChatQuote(value);}catch{return false;}
    if(quote&&quote.bookId!==state.bookId)return false;
    let priorKnown=false,priorRevision=null;try{priorRevision=readQuoteHead(state.owner,state.bookId)?.revision||null;priorKnown=true;}catch{}
    const revision=makeQuoteRevision();if(!validRevision(revision))return false;
    if(bounded&&state.draft)try{saveDraft(state.draft,true,revision);}catch{return false;}
    try{writeQuoteHead(state.owner,state.bookId,{schemaVersion:1,owner:state.owner,bookId:state.bookId,revision,quote,...(bounded?{selectionOnly:true}:{})});unsavedQuote=null;}
    catch{
      if(bounded){
        if(state.draft)Object.assign(state,quoteState(null,revision,true));
        return false;
      }
      if(release)return false;
      unsavedQuote={owner:state.owner,bookId:state.bookId,revision,priorKnown,priorRevision};
    }
    quoteRejectedRevision=null;Object.assign(state,quoteState(quote,revision,bounded));return true;
  }
  return {
    view:()=>({...state,quote:state.quote?structuredClone(state.quote):null,canChangeQuote:canChangeQuote(),quoteLocalOnly:!!unsavedQuote,quoteStale:!!state.quote&&!!state.data&&!quoteReady(),canSend:canSend()}),
    setQuote,
    setContext(owner,bookId){
      owner=owner||null;bookId=bookId||null;if(owner===state.owner&&bookId===state.bookId)return false;
      epoch++;operation++;unsavedQuote=null;quoteRejectedRevision=null;let saved;if(owner&&bookId)try{saved=readDraft(owner,bookId);}catch{}
      const retry=owner&&bookId?restoredPending(owner,bookId):null;
      const head=owner&&bookId?readQuote(owner,bookId):quoteState();
      // A concurrent receipt can retire the quote head, but never the draft's restriction.
      state={...freshState(),owner,bookId,draft:draftText(saved),...bindDraftToQuote(saved,head),retry,turns:retry?.partial?[interruptedChatTurn(retry)]:[],notice:retry?{id:'c.notice.checking'}:null};return true;
    },
    reset(){epoch++;operation++;unsavedQuote=null;quoteRejectedRevision=null;state=freshState();},
    setDraft(text){
      state.draft=String(text);
      if(persist()&&!state.draft&&state.selectionOnly&&!state.quote)setQuote(null,{release:true});
    },
    beginLoad({passageId}={}){if(!state.owner||!state.bookId)return null;loadSequence++;state.loadError='';if(passageId&&state.data?.context?.passageId!==passageId)state.data=null;state.phase='loading';return ticket({loadSequence});},
    resolveLoad(request,data){
      if(!current(request)||request.loadSequence!==loadSequence)return false;
      if(!data||data.bookId!==state.bookId||!Array.isArray(data.turns)){state.phase=state.data?'ready':'error';state.loadError={id:'c.error.loadFailed'};return false;}
      if(data.scope!==undefined)try{readChatScope(data.scope);}catch{state.scopeUnconfirmed=true;state.phase='error';state.loadError={id:'c.error.scopeUnconfirmed'};return false;}
      const scopeWasUnconfirmed=state.scopeUnconfirmed;if(data.scope!==undefined&&!state.scopePending)state.scopeUnconfirmed=false;
      const previous=state.turns;state.data=data;state.phase='ready';state.loadError='';
      if(scopeWasUnconfirmed&&!state.scopeUnconfirmed)state.notice={id:'cs.scopeReloaded'};
      state.turns=data.turns.map(turn=>{const local=previous.find(t=>t.id===turn.id);return turn.status==='running'&&local?(local.status!=='running'?local:{...turn,...(local.partial?{partial:local.partial}:{})}):turn;});
      const target=state.pending?.id||state.retry?.payload.id,recovered=target&&state.turns.find(t=>t.id===target);
      if(recovered&&state.pending?.status!=='stopping'){
        const tracked=state.pending?.payload||state.retry?.payload;
        if(tracked&&!matches(recovered,tracked)){state.turns=previous;state.phase='error';state.loadError={id:'chat.quote.receiptMismatch'};return false;}finish(recovered);
      }
      else if(!state.pending&&state.retry?.uncertain){const changed=state.retry.payload.contentVersion!==data.contentVersion,unavailable=data.available===false;state.retry={...state.retry,uncertain:!changed&&!unavailable,checked:true};if(changed||unavailable)clearPending(state.retry.payload);state.notice={id:unavailable?'cs.unavailable':changed?'cs.versionUpdated':'cs.noAnswerContinue'};}
      if(!state.pending){const running=state.turns.find(t=>t.status==='running'&&t.kind!=='companion');if(running)finish(running);}
      const waitingId=state.pending?.id||(state.retry?.uncertain&&state.retry.payload.contentVersion===data.contentVersion?state.retry.payload.id:null);
      if(waitingId&&!state.turns.some(t=>t.id===waitingId)){const local=previous.find(t=>t.id===waitingId);if(local)state.turns.push(local);}
      return true;
    },
    rejectLoad(request,error){if(!current(request)||request.loadSequence!==loadSequence)return false;state.phase=state.data?'ready':'error';state.loadError={id:'cs.loadFailed'};return true;},
    beginScopeChange(mode){
      if(!READING_CHAT_SCOPES.includes(mode)||!state.data?.scope||state.phase!=='ready'||state.selectionOnly||state.pending||state.retry?.uncertain||state.scopePending||state.scopeUnconfirmed)return null;
      const scope=readChatScope(state.data.scope),request=ticket({scopeOperation:++scopeOperation});
      state.scopePending={...request,mode,baseRevision:scope.revision,previousMode:scope.mode};state.notice={id:'cs.savingScope'};
      return {ticket:request,payload:{mode,baseRevision:scope.revision}};
    },
    resolveScopeChange(request,value){
      if(!current(request)||request.scopeOperation!==state.scopePending?.scopeOperation)return false;
      const pending=state.scopePending;state.scopePending=null;let scope;try{scope=readChatScope(value);}catch{}
      if(!scope||scope.mode!==pending.mode||scope.revision!==pending.baseRevision+(pending.mode===pending.previousMode?0:1)){state.scopeUnconfirmed=true;state.notice={id:'cs.scopeUncertain'};return false;}
      loadSequence++;state.phase='ready';state.loadError='';state.scopeUnconfirmed=false;state.data={...state.data,scope};state.notice={id:'cs.scopeSaved'};return true;
    },
    rejectScopeChange(request,error){
      if(!current(request)||request.scopeOperation!==state.scopePending?.scopeOperation)return false;
      state.scopePending=null;state.scopeUnconfirmed=true;state.notice={id:'cs.scopeReread'};return true;
    },
    beginSend({preferenceWrites=false,peopleWrites=false}={}){
      if(typeof peopleWrites!=='boolean'||typeof preferenceWrites!=='boolean'||!canSend())return null;
      const text=state.draft.trim(),old=state.retry;
      const payload=old?.uncertain&&old.checked?{...old.payload}:{...(state.selectionOnly?{selectionOnly:true}:{...(peopleWrites?{peopleWrites:true}:{}),...(preferenceWrites?{preferenceWrites:true}:{})}),id:makeId(),passageId:state.data.context.passageId,text,...(state.quote?{quote:structuredClone(state.quote)}:{}),contentVersion:state.data.contentVersion,...(state.data.scope?{scopeRevision:state.data.scope.revision}:{})};
      const request=ticket({operation:++operation,id:payload.id});state.pending={id:payload.id,text:payload.text,payload,draftText:old?.uncertain?old.draftText:state.draft,quoteRevision:old?.uncertain?old.quoteRevision:state.quote?state.quoteRevision:null,partial:old?.uncertain?old.partial:undefined,status:'running'};state.retry=null;state.notice='';persistPending(state.pending);
      streamSequence=0;putTurn(interruptedChatTurn(state.pending,new Date().toISOString()));
      // Save the original id before dispatch so reloading cannot create a paid duplicate.
      return {ticket:request,payload};
    },
    resolveProgress(request,value){
      if(!current(request)||request.operation!==operation||request.id!==state.pending?.id||state.pending.status!=='running'||value?.id!==request.id||!validChatPreview(value))return false;
      const turn=state.turns.find(t=>t.id===request.id);if(!turn||turn.status!=='running'||value.sequence<=streamSequence)return false;
      streamSequence=value.sequence;putTurn({...turn,partial:{sequence:value.sequence,text:value.text}});return true;
    },
    resolveSend(request,turn){
      if(!current(request)||request.operation!==operation||request.id!==state.pending?.id||state.pending.status==='stopping'||!matches(turn,state.pending.payload))return false;
      // A concurrent GET may have snapshotted the book before this POST claimed
      // its turn. A confirmed terminal receipt supersedes that older read.
      if(turn.status!=='running'){loadSequence++;state.phase=state.data?'ready':'idle';state.loadError='';}
      finish(turn);return true;
    },
    rejectSend(request,error,{uncertain=false}={}){
      if(!current(request)||request.operation!==operation||request.id!==state.pending?.id)return false;
      if(error?.status===412)state.scopeUnconfirmed=true;
      const pending=state.pending,local=state.turns.find(t=>t.id===pending.id);if(error?.status===422&&pending.payload.quote&&state.quoteRevision===pending.quoteRevision)quoteRejectedRevision=pending.quoteRevision;state.pending=null;restore(pending.text,pending.payload.selectionOnly);state.retry={payload:pending.payload,draftText:pending.draftText,quoteRevision:pending.quoteRevision,partial:uncertain?local?.partial:undefined,uncertain,checked:!uncertain};if(uncertain)persistPending(state.retry);else clearPending(pending.payload);
      putTurn({...local,status:uncertain?'running':'failed',...(!uncertain&&error?.preSubmit===true?{failureCode:'not_submitted'}:!uncertain&&error?.status>=400&&error.status<500?{failureCode:'request_rejected'}:{}),error:error?.message});
      state.notice={id:uncertain?'cs.interrupted':error?.status===402?'credit.funds':error?.status===422?'chat.quote.changed':'cs.noAnswer'};return true;
    },
    beginCancel(){if(!state.pending||state.pending.status==='stopping')return null;loadSequence++;state.phase=state.data?'ready':'idle';const request=ticket({operation:++operation,id:state.pending.id});state.pending={...state.pending,status:'stopping'};return request;},
    resolveCancel(request,turn){if(!current(request)||request.operation!==operation||request.id!==state.pending?.id||!matches(turn,state.pending.payload)||!['completed','failed','cancelled'].includes(turn.status))return false;finish(turn);return true;},
    rejectCancel(request,error){if(!current(request)||request.operation!==operation||request.id!==state.pending?.id)return false;const pending=state.pending,local=state.turns.find(t=>t.id===pending.id);if(error?.status===422&&pending.payload.quote&&state.quoteRevision===pending.quoteRevision)quoteRejectedRevision=pending.quoteRevision;state.pending=null;restore(pending.text,pending.payload.selectionOnly);state.retry={payload:pending.payload,draftText:pending.draftText,quoteRevision:pending.quoteRevision,partial:local?.partial,uncertain:true,checked:false};persistPending(state.retry);state.notice={id:'cs.stopUncertain'};state.loadError=error?.message||'';return true;}
  };
}

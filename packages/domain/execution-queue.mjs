import {randomUUID,randomBytes} from 'node:crypto';
import {EXECUTION_PROTOCOL,EXECUTION_TYPES,executionError as fail,exactObject,identifier,digest,validateLease,bookSpeechRejectionStatus,seedSpeechRequestId} from '../contracts/execution.mjs';
const KEY='execution/queue/v1',fresh=()=>({protocol:EXECUTION_PROTOCOL,paused:false,jobs:[]});
const terminal=new Set(['candidate_ready','succeeded','failed','cancelled','needs_reconciliation']);
export function createExecutionQueue({store,clock=Date.now,leaseMs=30000,appendDispatch=async()=>{throw Error('unconfigured');}}={}){
 if(!store?.read||!store?.mutate)throw Error('Execution persistence required');
 const change=fn=>store.mutate(KEY,fresh(),fn),read=()=>store.read(KEY,fresh());
 const stage=async(kind,id,value)=>{const bytes=Buffer.from(JSON.stringify(value));if(bytes.length<=65536)return {value};if(!store.putBlob||!store.blob)throw fail('execution_asset_storage_unavailable',503);const sha256=digest(value),file='execution/'+kind+'/'+digest(id)+'/'+sha256;await store.putBlob(file,bytes);return {ref:{file,sha256}};};
 const hydrate=async(value,ref)=>{if(!ref)return value;const bytes=await store.blob(ref.file),parsed=JSON.parse(bytes);if(digest(parsed)!==ref.sha256)throw fail('execution_asset_mismatch',503);return parsed;};
 const event=(job,kind,details={})=>{job.events.push({sequence:job.events.length+1,kind,at:clock(),...details});job.updatedAt=clock();};
 const check=(job,lease,{finished=false}={})=>{validateLease(lease);if(!job)throw fail('job_not_found',404);if(job.status==='cancelled')throw fail('cancelled');if(job.token!==lease.token||job.fence!==lease.fence||job.workerId!==lease.workerId||(!finished&&(terminal.has(job.status)||job.leaseUntil<=clock())))throw fail('lease_lost');return job;};
 const find=(q,id)=>q.jobs.find(job=>job.id===id);
 const owned=(q,id,ownerId)=>{const job=find(q,id);if(!job||job.ownerId!==ownerId)throw fail('job_not_found',404);return job;};
 const publicView=job=>({id:job.id,type:job.type,status:job.status,createdAt:job.createdAt,updatedAt:job.updatedAt,...(job.progress?{progress:job.progress}:{}),...(['candidate_ready','succeeded'].includes(job.status)?{result:job.result,commitReceiptId:job.commitReceiptId}:{}),...(job.error?{error:job.error}:{}),lastSequence:job.events.length});
 return {
  async admit(input){exactObject(input,['ownerId','type','idempotencyKey','payload','scope']);identifier(input.ownerId);identifier(input.idempotencyKey);if(!EXECUTION_TYPES.includes(input.type))throw fail('unsupported_execution_type',503);const hash=digest({type:input.type,payload:input.payload,scope:input.scope}),staged=await stage('inputs',[input.ownerId,input.type,input.idempotencyKey],input.payload);return change(q=>{const old=q.jobs.find(j=>j.ownerId===input.ownerId&&j.type===input.type&&j.idempotencyKey===input.idempotencyKey);if(old){if(old.inputDigest!==hash)throw fail('input_conflict');return publicView(old);}const job={id:randomUUID(),ownerId:input.ownerId,type:input.type,idempotencyKey:input.idempotencyKey,inputDigest:hash,...(staged.ref?{payloadRef:staged.ref}:{payload:staged.value}),scope:input.scope||{},status:'queued',createdAt:clock(),updatedAt:clock(),fence:0,dispatches:[],events:[]};event(job,'queued');q.jobs.push(job);return publicView(job);});},
  async claim(workerId,types=EXECUTION_TYPES){identifier(workerId);const snapshot=await read();if(snapshot.paused||!snapshot.jobs.some(job=>job.status==='queued'&&types.includes(job.type)||['leased','running'].includes(job.status)&&job.leaseUntil<=clock()))return null;return change(q=>{for(const job of q.jobs){if(['leased','running'].includes(job.status)&&job.leaseUntil<=clock()){job.status=job.dispatches.length?'needs_reconciliation':'queued';delete job.token;event(job,job.status);}}if(q.paused||q.jobs.some(job=>['leased','running'].includes(job.status)&&job.leaseUntil>clock()))return null;const priority=type=>['chat','annotation'].includes(type)?0:['companion','introduction','reading-guide','notebook','gift-quote'].includes(type)?2:1;const job=q.jobs.filter(j=>j.status==='queued'&&types.includes(j.type)).sort((a,b)=>priority(a.type)-priority(b.type)||a.createdAt-b.createdAt)[0];if(!job)return null;job.status='leased';job.workerId=workerId;job.token=randomBytes(32).toString('hex');job.fence++;job.leaseUntil=clock()+leaseMs;event(job,'leased');return {id:job.id,token:job.token,fence:job.fence,workerId};});},
  async authorize(lease){const q=await read();return structuredClone(check(find(q,lease.id),lease));},
  async context(lease){const job=await this.authorize(lease);return {protocol:EXECUTION_PROTOCOL,type:job.type,payload:await hydrate(job.payload,job.payloadRef),scope:job.scope,inputDigest:job.inputDigest};},
  async heartbeat(lease){return change(q=>{const job=check(find(q,lease.id),lease);job.leaseUntil=clock()+leaseMs;return {status:job.status,leaseUntil:job.leaseUntil};});},
  async dispatch(lease,input){exactObject(input,['stepId','provider','model','inputDigest']);for(const k of ['stepId','provider','model'])identifier(input[k]);if(!/^[a-f0-9]{64}$/.test(input.inputDigest))throw fail('invalid_dispatch_digest',400);
   const intent=await change(q=>{const job=check(find(q,lease.id),lease);if(job.dispatches.some(d=>d.stepId===input.stepId))throw fail('dispatch_already_issued');const intent={id:randomUUID(),jobId:job.id,fence:job.fence,...input,at:clock(),status:'intent',providerIdempotencyKey:digest([job.id,input.stepId])};job.dispatches.push(intent);job.status='running';event(job,'dispatch_intent',{dispatchId:intent.id});return structuredClone(intent);});
   // Persist intent first. A failed/uncertain append is never permission to retry.
   try{await appendDispatch(intent);}catch{throw fail('dispatch_ledger_unavailable',503);}
   return change(q=>{const job=check(find(q,lease.id),lease),saved=job.dispatches.find(d=>d.id===intent.id);saved.status='permitted';event(job,'dispatch_permitted',{dispatchId:intent.id});return {dispatchId:intent.id,providerIdempotencyKey:intent.providerIdempotencyKey};});
  },
  async providerReceipt(lease,facts){return change(q=>{const job=check(find(q,lease.id),lease);job.providerReceipts??=[];const at=job.providerReceipts.findIndex(row=>row.id===facts.id);if(at<0)job.providerReceipts.push(facts);else job.providerReceipts[at]=facts;return {ok:true};});},
  async unknownSeedSpeechRequest(id,ownerId){
   const job=owned(await read(),id,ownerId);
   if(!['speech','book-speech'].includes(job.type))return null;
   const ids=(job.providerReceipts||[]).filter(receipt=>receipt.status==='unknown').map(seedSpeechRequestId).filter(Boolean);
   return ids.length===1?ids[0]:null;
  },
  async progress(lease,value){exactObject(value,['sequence','text']);if(!Number.isSafeInteger(value.sequence)||value.sequence<1||typeof value.text!=='string'||!value.text.isWellFormed())throw fail('invalid_progress',400);return change(q=>{const job=check(find(q,lease.id),lease);if((job.progress?.sequence||0)>=value.sequence)return false;job.progress=value;event(job,'progress',{progress:{sequence:value.sequence}});return true;});},
  async complete(lease,result){const resultDigest=digest(result),staged=await stage('results',lease.id,result);return change(q=>{const job=find(q,lease.id);if(['candidate_ready','succeeded'].includes(job?.status)){check(job,lease,{finished:true});if(job.resultDigest!==resultDigest)throw fail('result_conflict');return publicView(job);}check(job,lease);if(staged.ref)job.resultRef=staged.ref;else job.result=staged.value;job.resultDigest=resultDigest;job.commitReceiptId=digest([job.id,resultDigest]);job.status='candidate_ready';event(job,'candidate_ready',{commitReceiptId:job.commitReceiptId});return publicView(job);});},
  async fail(lease,code='execution_failed'){return change(q=>{
   const job=check(find(q,lease.id),lease);
   // The book-speech adapter records each actual provider dispatch. An outer
   // invocation alone, or a durably rejected provider request, is retryable.
   const rejected=job.type==='book-speech'&&bookSpeechRejectionStatus(code)&&job.dispatches.every(dispatch=>
    dispatch.stepId==='invocation'||job.providerReceipts?.some(receipt=>dispatch.stepId==='provider-'+receipt.id&&receipt.status==='failed'));
   job.status=job.dispatches.length&&!rejected?'needs_reconciliation':'failed';
   job.error=identifier(code);event(job,job.status);return publicView(job);
  });},
  async cancel(id,ownerId){return change(async q=>{const job=owned(q,id,ownerId);if(['candidate_ready','succeeded'].includes(job.status)&&store.executionReceipt){const receipt=await store.executionReceipt(id);if(receipt?.ownerId===ownerId&&receipt.receiptId===job.commitReceiptId){job.status='succeeded';return publicView(job);}}if(!terminal.has(job.status)||job.status==='candidate_ready'){job.status='cancelled';event(job,'cancelled',{providerOutcome:job.dispatches.length?'unknown':'not_dispatched'});}return publicView(job);});},
  async view(id,ownerId){const job=owned(await read(),id,ownerId),view=publicView(job);if(['candidate_ready','succeeded'].includes(job.status))view.result=await hydrate(job.result,job.resultRef);if(job.status==='candidate_ready'&&store.executionReceipt){const receipt=await store.executionReceipt(id);if(receipt?.ownerId===ownerId&&receipt.receiptId===job.commitReceiptId&&receipt.resultDigest===job.resultDigest)view.status='succeeded';}return view;},
  async events(id,ownerId,after=0){return structuredClone(owned(await read(),id,ownerId).events.filter(e=>e.sequence>after));},
  async orphaned(){return change(q=>{for(const job of q.jobs)if(!terminal.has(job.status)){job.status=job.dispatches.length?'needs_reconciliation':'failed';job.error='api_context_lost';delete job.token;event(job,job.status);}return true;});},
  async control(paused){if(typeof paused==='boolean')await change(q=>{q.paused=paused;});const q=await read();return {paused:q.paused,inflight:q.jobs.filter(j=>['leased','running'].includes(j.status)&&j.leaseUntil>clock()).length,queued:q.jobs.filter(j=>j.status==='queued').length,needsReconciliation:q.jobs.filter(j=>j.status==='needs_reconciliation').length};}
 };
}

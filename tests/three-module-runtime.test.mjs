import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';
import {createExecutionQueue} from '../packages/domain/execution-queue.mjs';

async function setup(t){const dir=await mkdtemp(path.join(tmpdir(),'leafhour-modules-'));t.after(()=>rm(dir,{recursive:true,force:true}));let now=1000;const store=createIngestionStorage({dataDir:dir});const ledger=[];const queue=createExecutionQueue({store,clock:()=>now,leaseMs:100,appendDispatch:async entry=>ledger.push(entry)});return {queue,store,ledger,dir,advance:ms=>now+=ms};}
const input={ownerId:'synthetic-owner',type:'chat',idempotencyKey:'request-one',payload:{text:'Synthetic public example'},scope:{bookId:'public-example',contentVersion:'v1'}};

test('admission is durable and same key cannot change input',async t=>{const {queue,store}=await setup(t);const job=await queue.admit(input);assert.equal((await queue.admit(input)).id,job.id);await assert.rejects(queue.admit({...input,payload:{text:'changed'}}),{code:'input_conflict'});const restarted=createExecutionQueue({store});assert.equal((await restarted.view(job.id,'synthetic-owner')).status,'queued');await assert.rejects(restarted.view(job.id,'other-owner'),{status:404});});
test('lease fencing rejects old output and can reclaim only before dispatch',async t=>{const {queue,advance}=await setup(t);const job=await queue.admit(input);const first=await queue.claim('worker-a');advance(101);const second=await queue.claim('worker-b');assert.equal(second.id,job.id);assert.ok(second.fence>first.fence);await assert.rejects(queue.complete(first,{summary:'old'}),{code:'lease_lost'});assert.equal((await queue.complete(second,{summary:'new'})).status,'candidate_ready');assert.equal((await queue.complete(second,{summary:'new'})).status,'candidate_ready');await assert.rejects(queue.complete(second,{summary:'different'}),{code:'result_conflict'});});
test('dispatch requires an independent durable receipt and never auto retries uncertainty',async t=>{const {queue,ledger,advance}=await setup(t);const job=await queue.admit(input);const lease=await queue.claim('worker');await queue.dispatch(lease,{stepId:'main-1',provider:'fake',model:'synthetic',inputDigest:'a'.repeat(64)});assert.equal(ledger.length,1);assert.equal(Object.hasOwn(ledger[0],'payload'),false);advance(101);assert.equal(await queue.claim('worker-b'),null);assert.equal((await queue.view(job.id,input.ownerId)).status,'needs_reconciliation');await assert.rejects(queue.dispatch(lease,{stepId:'main-2',provider:'fake',model:'synthetic',inputDigest:'a'.repeat(64)}),{code:'lease_lost'});});
test('failed ledger does not grant dispatch and cancellation rejects result',async t=>{const {store}=await setup(t);const queue=createExecutionQueue({store,appendDispatch:async()=>{throw Error('offline');}});const job=await queue.admit(input);const lease=await queue.claim('worker');await assert.rejects(queue.dispatch(lease,{stepId:'main',provider:'fake',model:'synthetic',inputDigest:'b'.repeat(64)}),{code:'dispatch_ledger_unavailable'});await queue.cancel(job.id,input.ownerId);await assert.rejects(queue.complete(lease,{summary:'late'}),{code:'cancelled'});assert.equal((await queue.view(job.id,input.ownerId)).status,'cancelled');});
test('progress survives restart and sequence is monotonic; expired capabilities stop reading',async t=>{const {queue,advance}=await setup(t);const job=await queue.admit(input);const lease=await queue.claim('worker');await queue.progress(lease,{sequence:1,text:'draft'});await queue.progress(lease,{sequence:1,text:'duplicate'});assert.equal((await queue.view(job.id,input.ownerId)).progress.text,'draft');assert.equal((await queue.events(job.id,input.ownerId,0)).filter(e=>e.kind==='progress').length,1);advance(101);await assert.rejects(queue.authorize(lease),{code:'lease_lost'});});

import {createExecutionGateway,withExecutionAuthority} from '../apps/api/execution-gateway.mjs';
import {createAgentWorker} from '../apps/agent/worker.mjs';
import {createInternalClient} from '../packages/adapters/internal-client.mjs';

test('independent Agent returns a real result through API-authoritative scoped closures',async t=>{
 const {store,dir:stateDir}=await setup({after:()=>{}});const dir=await mkdtemp(path.join(tmpdir(),'leafhour-socket-'));t.after(()=>rm(dir,{recursive:true,force:true}));const socketPath=path.join(dir,'api.sock');let calls=0,records=0;
 const gateway=await createExecutionGateway({store,socketPath,token:'synthetic-shared-token',appendDispatch:async()=>{},pollMs:5});
 const client=createInternalClient({socketPath,token:'synthetic-shared-token'});const worker=createAgentWorker({client,pollMs:5,handlers:{chat:async job=>{await job.tools.execute('reader_get_context',{});await job.onProgress({sequence:1,text:'provisional'});return {kind:'conversation',summary:'Actual fake-provider result',sourceRefs:job.tools.sources(),origin:'ai'};}}});worker.start();t.after(async()=>{await worker.close();await gateway.close();await rm(stateDir,{recursive:true,force:true});});
 const signal=new AbortController();const result=await withExecutionAuthority({ownerId:'synthetic-owner',authorize:async()=>true},()=>gateway.generator('chat')({requestId:'transport-example',text:'question',signal:signal.signal,tools:{definitions:[{name:'reader_get_context',parameters:{type:'object',properties:{}}}],execute:async name=>{assert.equal(name,'reader_get_context');calls++;return {original:'public example'};},sources:()=>[{quote:'public example'}],recommendations:()=>[],verify:async()=>{}},onProgress:async()=>records++}));
 assert.equal(result.summary,'Actual fake-provider result');assert.equal(calls,1);assert.equal(records,1);assert.deepEqual(result.sourceRefs,[{quote:'public example'}]);assert.equal(Object.hasOwn(worker.lastContext||{},'ownerId'),false);
});
test('UDS rejects identity mismatch and tool calls absent from task definitions',async t=>{
 const {store,dir:stateDir}=await setup({after:()=>{}});const dir=await mkdtemp(path.join(tmpdir(),'leafhour-socket-'));t.after(()=>rm(dir,{recursive:true,force:true}));const socketPath=path.join(dir,'api.sock');const gateway=await createExecutionGateway({store,socketPath,token:'synthetic-token',appendDispatch:async()=>{}});t.after(async()=>{await gateway.close();await rm(stateDir,{recursive:true,force:true});});const wrong=createInternalClient({socketPath,token:'other-token'});await assert.rejects(wrong.call('claim',{workerId:'other',types:['chat']}),{status:401});
 const wait=withExecutionAuthority({ownerId:'synthetic-owner',authorize:async()=>true},()=>gateway.generator('chat')({requestId:'scoped',tools:{definitions:[],execute:async()=>assert.fail('must not run')}}));wait.catch(()=>{});const client=createInternalClient({socketPath,token:'synthetic-token'});let lease;for(let i=0;i<20&&!lease;i++){lease=await client.call('claim',{workerId:'worker',types:['chat']});if(!lease)await new Promise(r=>setTimeout(r,5));}await assert.rejects(client.call('tool',{lease,name:'shell',args:{}}),{status:403});await client.call('fail',{lease,code:'test_finished'});await assert.rejects(wait);
});

import {startApi} from '../apps/api/server.mjs';
import {assertModuleEnvironment} from '../packages/contracts/runtime-config.mjs';
test('API keeps current first-paint identity/language and JSON routes while Agent is offline',async t=>{
 const {store,dir:stateDir}=await setup({after:()=>{}});const dir=await mkdtemp(path.join(tmpdir(),'leafhour-api-'));const tokenFile=path.join(dir,'token');const {writeFile}=await import('node:fs/promises');await writeFile(tokenFile,'synthetic-identity-at-least-24-chars');let preferenceOwner;
 const api=await startApi({env:{LEAFHOUR_API_PORT:'0',LEAFHOUR_AGENT_TOKEN_FILE:tokenFile,LEAFHOUR_INTERNAL_SOCKET:path.join(dir,'gateway.sock'),LEAFHOUR_DATA_DIR:dir,READER_PUBLIC_ORIGIN:'https://leafhour.invalid'},store,auth:{userFor:async()=>({id:'synthetic-owner'})},preferences:{get:async user=>{preferenceOwner=user.id;return {revision:1,updatedAt:new Date().toISOString(),uiLocale:'ja'};}},readTemplate:async()=>'<html><head></head><body><main>Example</main></body></html>',portalFactory:async()=>({handle:async({url,send})=>{if(url.pathname==='/api/library'){send(200,{books:[]});return true;}return false;}})});t.after(async()=>{await api.close();await rm(stateDir,{recursive:true,force:true});await rm(dir,{recursive:true,force:true});});const origin='http://127.0.0.1:'+api.server.address().port;
 const first=await fetch(origin+'/library',{headers:{cookie:'marginalia_session='+'a'.repeat(43)}});assert.equal(first.status,200);assert.equal(preferenceOwner,'synthetic-owner');assert.match(await first.text(),/lang="ja"/);assert.deepEqual(await (await fetch(origin+'/api/library')).json(),{books:[]});assert.equal((await fetch(origin+'/internal/v1/claim',{method:'POST'})).status,404);
});
test('module identities reject credential bleed before any listener starts',()=>{assert.throws(()=>assertModuleEnvironment('api',{DEEPSEEK_API_KEY:'fake'}),/Forbidden credential/);assert.throws(()=>assertModuleEnvironment('agent',{SUPABASE_SECRET_KEY:'fake'}),/Forbidden credential/);assert.throws(()=>assertModuleEnvironment('web',{GEMINI_API_KEY:'fake'}),/Forbidden credential/);});

test('candidate control is scoped to its API socket, without pausing another API',async t=>{const {store,dir}=await setup(t);const first=await createExecutionGateway({store,socketPath:path.join(dir,'first.sock'),token:'synthetic-token'}),second=await createExecutionGateway({store,socketPath:path.join(dir,'second.sock'),token:'synthetic-token'});t.after(async()=>{await first.close();await second.close();});await first.control(true);assert.equal((await first.control()).paused,true);assert.equal((await second.control()).paused,false);await first.control(false);assert.equal((await first.control()).paused,false);});

test('web search runs inside the current Agent execution without a nested queue deadlock',async t=>{
 const {store,dir:stateDir}=await setup({after:()=>{}});const gateway=await createExecutionGateway({store,socketPath:path.join(stateDir,'nested.sock'),token:'synthetic-token',appendDispatch:async()=>{},pollMs:5});const client=createInternalClient({socketPath:path.join(stateDir,'nested.sock'),token:'synthetic-token'});let searches=0;let sources=[];
 const worker=createAgentWorker({client,pollMs:5,handlers:{chat:async job=>{const result=await job.tools.execute('reader_search_web',{query:'public synthetic example'},{reserveRequest:()=>({maxTokens:1024})});return {kind:'conversation',summary:result.answer,sourceRefs:job.tools.sources(),origin:'ai'};},'web-search':async job=>{assert.equal(job.query,'public synthetic example');searches++;return {answer:'Agent search result',sources:[{url:'https://example.invalid/public'}]};}}});worker.start();t.after(async()=>{await worker.close();await gateway.close();await rm(stateDir,{recursive:true,force:true});});
 const result=await withExecutionAuthority({ownerId:'synthetic-owner',authorize:async()=>true},()=>gateway.generator('chat')({requestId:'nested-search',tools:{definitions:[{name:'reader_search_web',parameters:{type:'object',properties:{query:{type:'string',minLength:1,maxLength:2000}},required:['query'],additionalProperties:false}}],execute:async()=>{const {executionAuthority}=await import('../apps/api/execution-gateway.mjs');const result=executionAuthority().webResult;sources=result.sources;return result;},sources:()=>sources,recommendations:()=>[]}}));assert.equal(result.summary,'Agent search result');assert.equal(searches,1);assert.equal((await store.read('execution/queue/v1',null)).jobs.length,1);
});

test('real local extraction executes in Agent with bounded binary transport and no provider dispatch',async t=>{
 const {store,dir:stateDir}=await setup({after:()=>{}});const gateway=await createExecutionGateway({store,socketPath:path.join(stateDir,'extract.sock'),token:'synthetic-token',appendDispatch:async()=>assert.fail('Local extraction must not dispatch a provider'),pollMs:5});const {createAgentProviders}=await import('../apps/agent/providers.mjs');const providers=createAgentProviders({env:{}});const client=createInternalClient({socketPath:path.join(stateDir,'extract.sock'),token:'synthetic-token'});const worker=createAgentWorker({client,handlers:{'document-extract':providers['document-extract']},pollMs:5});worker.start();t.after(async()=>{await worker.close();await gateway.close();await rm(stateDir,{recursive:true,force:true});});const result=await withExecutionAuthority({ownerId:'synthetic-owner',authorize:async()=>true},()=>gateway.generator('document-extract')({filename:'synthetic-public.txt',bytes:Buffer.from('A synthetic public chapter.\n\nOriginal source remains unchanged.')}));assert.equal(result.format,'txt');assert.ok(JSON.stringify(result).includes('Original source remains unchanged.'));assert.equal((await store.read('execution/queue/v1',null)).jobs[0].dispatches.length,0);
});

test('an independently started Agent process returns its real result via the API socket',async t=>{
 const {store,dir:stateDir}=await setup({after:()=>{}});const socketPath=path.join(stateDir,'process.sock'),gateway=await createExecutionGateway({store,socketPath,token:'synthetic-token',appendDispatch:async()=>{},pollMs:5});const {spawn}=await import('node:child_process');const {once}=await import('node:events');const {pathToFileURL}=await import('node:url');const workerUrl=pathToFileURL(path.resolve('apps/agent/worker.mjs')).href,clientUrl=pathToFileURL(path.resolve('packages/adapters/internal-client.mjs')).href;
 const source=`import {createAgentWorker} from ${JSON.stringify(workerUrl)};import {createInternalClient} from ${JSON.stringify(clientUrl)};const worker=createAgentWorker({client:createInternalClient({socketPath:${JSON.stringify(socketPath)},token:'synthetic-token'}),pollMs:5,handlers:{chat:async()=>({kind:'conversation',summary:'Synthetic result',pid:process.pid,origin:'ai'})}});worker.start();process.once('SIGTERM',async()=>{await worker.close();process.exit(0);});`;
 const child=spawn(process.execPath,['--input-type=module','-e',source],{stdio:['ignore','ignore','pipe']});let errors='';child.stderr.on('data',data=>{errors+=data;});t.after(async()=>{child.kill('SIGTERM');await Promise.race([once(child,'exit'),new Promise(resolve=>setTimeout(()=>{child.kill('SIGKILL');resolve();},2000))]);await gateway.close();await rm(stateDir,{recursive:true,force:true});});const result=await withExecutionAuthority({ownerId:'synthetic-owner',authorize:async()=>true},()=>gateway.generator('chat')({requestId:'process-example',text:'Synthetic request'}));assert.equal(errors,'');assert.equal(result.summary,'Synthetic result');assert.equal(result.pid,child.pid);assert.notEqual(result.pid,process.pid);
});

test('large inputs and generated assets use private content-checked references, leaving the queue transaction inspectable',async t=>{const {queue,store}=await setup(t),payload={text:'synthetic'.repeat(20000)};const job=await queue.admit({...input,payload}),lease=await queue.claim('worker');assert.deepEqual((await queue.context(lease)).payload,payload);const metadata=(await store.read('execution/queue/v1',null)).jobs[0];assert.equal(metadata.payload,undefined);assert.ok(metadata.payloadRef.sha256);await queue.complete(lease,payload);const saved=(await store.read('execution/queue/v1',null)).jobs[0];assert.equal(saved.result,undefined);assert.ok(saved.resultRef.sha256);assert.deepEqual((await queue.view(job.id,input.ownerId)).result,payload);});

test('one shared lease runs at a time and explicit chat is chosen ahead of queued automatic work',async t=>{const {queue}=await setup(t);await queue.admit({...input,type:'companion',idempotencyKey:'automatic-one'});const explicit=await queue.admit({...input,type:'chat',idempotencyKey:'explicit-one'});const first=await queue.claim('worker-a');assert.equal(first.id,explicit.id);assert.equal(await queue.claim('worker-b'),null);});

test('task argument schemas preserve existing nullable, enum and constant contracts',async()=>{const {validToolArguments}=await import('../packages/contracts/execution.mjs');const schema={type:'object',properties:{schemaVersion:{const:1},locale:{type:'string',enum:['en','ja']},portrait:{anyOf:[{type:'null'},{type:'object',properties:{url:{type:'string'}},required:['url'],additionalProperties:false}]}},required:['schemaVersion','locale','portrait'],additionalProperties:false};assert.equal(validToolArguments({schemaVersion:1,locale:'ja',portrait:null},schema),true);assert.equal(validToolArguments({schemaVersion:2,locale:'ja',portrait:null},schema),false);assert.equal(validToolArguments({schemaVersion:1,locale:'unknown',portrait:null},schema),false);assert.equal(validToolArguments({schemaVersion:1,locale:'en',portrait:{url:'https://example.invalid'}},schema),true);});

test('a late heartbeat failure from a completed lease cannot abort the next task',async t=>{
 const firstHeartbeat=Promise.withResolvers(),secondStarted=Promise.withResolvers(),finishSecond=Promise.withResolvers(),secondCompleted=Promise.withResolvers();
 let claims=0,secondSignal;
 const client={async call(method,{lease}={}){
  if(method==='claim')return ++claims<=2?{id:String(claims)}:null;
  if(method==='context')return {protocol:1,type:'document-extract',payload:{id:lease.id}};
  if(method==='heartbeat'&&lease.id==='1'){firstHeartbeat.resolve();return new Promise((_,reject)=>{client.rejectOldHeartbeat=reject;});}
  if(method==='complete'&&lease.id==='2')secondCompleted.resolve();
  return {};
 }};
 const worker=createAgentWorker({client,pollMs:1,heartbeatMs:1,handlers:{'document-extract':async job=>{
  if(job.id==='1')await firstHeartbeat.promise;
  else{secondSignal=job.signal;secondStarted.resolve();await finishSecond.promise;}
  return {text:'synthetic result'};
 }}});
 t.after(async()=>{finishSecond.resolve();await worker.close();});worker.start();
 await secondStarted.promise;client.rejectOldHeartbeat(Error('old lease connection lost'));await new Promise(resolve=>setImmediate(resolve));
 assert.equal(secondSignal.aborted,false);finishSecond.resolve();await secondCompleted.promise;
 assert.equal(worker.status().lastError,null);
});

test('split book-speech keeps proven WaveNet rejections distinct from ambiguous submissions',async t=>{
 const {store,dir}=await setup(t);
 const socketPath=path.join(dir,'tts.sock'),token='synthetic-shared-wave-token';
 const gateway=await createExecutionGateway({store,socketPath,token,appendDispatch:async()=>{},pollMs:5});
 const {createBookAudioProvider}=await import('../server/book-audio-provider.mjs');
 let requests=0;
 const provider=createBookAudioProvider({
  env:{READER_BOOK_AUDIO_PROVIDER:'google-wavenet',READER_GOOGLE_TTS_PROJECT:'sample-project'},
  getGoogleAccessToken:async()=> 'fixture-token',
  fetcher:async()=>{requests++;if(requests===1)return new Response('',{status:429});throw Error('synthetic lost reply');}
 });
 const worker=createAgentWorker({client:createInternalClient({socketPath,token}),pollMs:5,handlers:{'book-speech':provider.synthesize}});
 worker.start();t.after(async()=>{await worker.close();await gateway.close();});
 const dispatch=(requestId,configFingerprint)=>withExecutionAuthority({ownerId:input.ownerId,authorize:async()=>true},
  ()=>gateway.generator('book-speech')({text:'Trăm năm trong cõi người ta.',language:'vi',requestId,configFingerprint}));
 await assert.rejects(dispatch('drifted','old-config'),{code:'configuration_changed',submissionState:'rejected'});
 assert.equal(requests,0);
 const {configFingerprint}=provider.configurationForLanguage('vi');
 await assert.rejects(dispatch('rate-limited',configFingerprint),{code:'rate_limited',status:429,submissionState:'rejected'});
 await assert.rejects(dispatch('unknown',configFingerprint),{code:'provider_outcome_unknown'});
 assert.equal(requests,2);
 assert.equal((await gateway.control()).needsReconciliation,1);
});

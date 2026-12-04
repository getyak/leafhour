import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readdir,rm,readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createChatBudget,createChatBridge,createChatGenerator} from '../harness/chat-generator.mjs';
import {agentTraceDelivery} from '../server/agent-tracing.mjs';
import {apply} from '../harness/chat-plugin.mjs';
const pricing={validUntil:'2099-01-01',inputMissPerMillion:2,outputPerMillion:8,searchPerThousand:5,fetchPerThousand:5,toolFeeBasis:'standalone-upper-bound',source:'fixture',checkedAt:'2026-10-16'};
const tools={definitions:[{name:'reader_get_context',description:'context',parameters:{type:'object'}}],async execute(name,args,{reserveRequest}){if(args.search)reserveRequest({inputBytes:10,maxTokens:1024,kind:'web'});return {name};},sources:()=>[],recommendations:()=>[]};
test('shared synchronous reservations cap requests, input, output and concurrent auxiliary spend',async()=>{
 const b=createChatBudget({pricing,maxCostCny:.01});
 assert.throws(()=>b.reserveRequest({inputBytes:1000,maxTokens:3072,kind:'main'}),/budget/i);
 assert.throws(()=>b.reserveRequest({inputBytes:1,maxTokens:1,kind:'web'}),/budget/i);
 assert.equal(b.snapshot().requests,0);
 const c=createChatBudget({pricing});for(let i=0;i<8;i++)c.reserveRequest({inputBytes:1,maxTokens:1,kind:'web'});
 assert.throws(()=>c.reserveRequest({inputBytes:1,maxTokens:1,kind:'main'}),/budget/i);
 assert.throws(()=>createChatBudget({pricing}).reserveRequest({inputBytes:65537,maxTokens:1,kind:'main'}),/budget/i);
});
test('bridge authenticates fixed routes and bounds bodies and tool results; revocation closes access',async()=>{
 const budget=createChatBudget({pricing}),bridge=await createChatBridge({tools:{...tools,execute:async()=>({text:'x'.repeat(25000)})},budget});
 const post=(route,body,token=bridge.token)=>fetch(bridge.url+route,{method:'POST',headers:{Authorization:'Bearer '+token},body:typeof body==='string'?body:JSON.stringify(body)});
 try{assert.equal((await post('/tool',{},'wrong')).status,401);assert.equal((await post('/other',{})).status,404);assert.equal((await post('/tool','x'.repeat(8193))).status,413);assert.equal((await post('/tool',{name:'reader_get_context',args:{}})).status,500);assert.equal((await post('/reserve',{inputBytes:100,maxTokens:2,kind:'main'})).status,200);}finally{await bridge.close();}
 await assert.rejects(post('/reserve',{}));
});
function pluginContext(){const registered=[],hooks={};return {registered,hooks,tools:{register:t=>registered.push(t),guard:g=>{hooks.guard=g;}},on:(name,fn)=>{hooks[name]=fn;}};}
test('plugin blocks native tools and refuses unaffordable frozen requests before dispatch',async()=>{
 const bridge=await createChatBridge({tools,budget:createChatBudget({pricing,maxCostCny:.01})});
 try{const ctx=pluginContext();apply(ctx,{definitions:tools.definitions,bridgeUrl:bridge.url,token:bridge.token,expiresAt:Date.now()+10000});
 assert.equal(ctx.registered.length,1);assert.match(ctx.hooks.guard({name:'bash'}),/unavailable/);
 const options={messages:[{role:'user',content:'Hi'}],maxTokens:3072};let dispatched=false;
 Object.freeze(options);await assert.rejects(async()=>{for await(const chunk of ctx.hooks['llm/stream'](options,async function*(){dispatched=true;yield {type:'text'};})){};});
 assert.equal(dispatched,false);
 }finally{await bridge.close();}
});
const good={sessionId:'fixture',finalResponse:'你好，可以聊聊你正在读的书。',events:[{type:'assistant/message',data:{message:{content:[{type:'text',text:'你好'}]}}},{type:'turn/end',data:{reason:{kind:'completed'}}}]};
const shippedPricing=JSON.parse(await readFile(new URL('../harness/pricing.json',import.meta.url),'utf8'));
const fixtureClocks=new WeakSet();
async function fixture(t,result=good,runImpl,options={}){
 // Runtime simulations use the recorded pricing baseline, independently of
 // today's date. Keep real timers so timeout and cancellation still execute.
 if(!fixtureClocks.has(t)){t.mock.timers.enable({apis:['Date'],now:Date.parse(shippedPricing.checkedAt)});fixtureClocks.add(t);}
 const runRoot=await mkdtemp(path.join(tmpdir(),'chat-test-'));t.after(()=>rm(runRoot,{recursive:true,force:true}));const calls=[];let closed=0,markStarted;const started=new Promise(resolve=>{markStarted=resolve;});const createHarness=options=>({async start(){calls.push(options);},async run(text,opts){calls.push({text,opts});markStarted();return runImpl?runImpl():result;},async close(){closed++;}});return {runRoot,calls,started,get closed(){return closed;},generate:createChatGenerator({runRoot,env:{PATH:process.env.PATH,DEEPSEEK_API_KEY:'fake',DATABASE_SECRET:'never'},createHarness,...options})};}
const job=()=>({runId:'same-id',book:{bookId:'book',contentVersion:'v1',title:'Book'},passageId:'p1',text:'Hi',history:[{role:'assistant',content:'earlier'}],tools});
test('the runtime plugin sends live text prefixes through the existing authenticated bridge',async()=>{
 const progress=[],bridge=await createChatBridge({tools,budget:createChatBudget({pricing}),onProgress:value=>progress.push(value)});
 try{
  const ctx=pluginContext();apply(ctx,{definitions:tools.definitions,bridgeUrl:bridge.url,token:bridge.token,expiresAt:Date.now()+1000,progress:true});
  for await(const chunk of ctx.hooks['llm/stream']({messages:[],maxTokens:3072},async function*(){yield {type:'text-delta',index:0,text:'正在'};yield {type:'reasoning-delta',index:1,text:'PRIVATE REASONING'};yield {type:'text-delta',index:0,text:'增长'};})){}
  assert.ok(progress.some(value=>value.text==='正在'));assert.equal(progress.at(-1).text,'正在增长');assert.ok(progress.every(value=>!value.text.includes('PRIVATE')));
 }finally{await bridge.close();}
});
test('the real pricing expiry rejects before starting a simulated runtime',async t=>{
 const reference=JSON.parse(await readFile(new URL('../harness/pricing.json',import.meta.url),'utf8'));
 t.mock.timers.enable({apis:['Date'],now:Date.parse(reference.validUntil)+1});let dispatches=0;
 const generate=createChatGenerator({env:{DEEPSEEK_API_KEY:'fake'},systemPrompt:'Specialized bounded generation',createHarness:()=>{dispatches++;throw Error('Expired pricing must not create a runtime');}});
 await assert.rejects(generate(job()),/Pricing reference expired/);assert.equal(dispatches,0);
});
test('native free answer permits no references, encodes role-labelled data, isolates sessions and cleans files',async t=>{
 const f=await fixture(t);assert.deepEqual(await f.generate(job()),{kind:'conversation',summary:good.finalResponse,sourceRefs:[],recommendations:[],origin:'ai'});await f.generate(job());
 assert.notEqual(f.calls[1].opts.sessionId,f.calls[3].opts.sessionId);assert.equal(JSON.parse(f.calls[1].text.split('\n\n读者这次说：\n')[0]).history[0].role,'assistant');assert.equal(f.calls[0].env.DATABASE_SECRET,undefined);assert.equal(f.closed,2);assert.deepEqual(await readdir(f.runRoot),[]);
});
test('account conversations use the official bounded runtime without a book or invented source location',async t=>{
 const f=await fixture(t);await f.generate({...job(),book:null,passageId:undefined});
 assert.deepEqual(JSON.parse(f.calls[1].text.split('\n\n读者这次说：\n')[0]).location,{scope:'library',currentBook:null});
 assert.equal(f.calls[0].provider,'deepseek-official');assert.match(f.calls[0].env.DSH_SYSTEM_PROMPT,/直接回应用户，不要求先选书/);assert.match(f.calls[0].env.DSH_SYSTEM_PROMPT,/不写阅读进度、偏好候选或人物资料/);
 assert.equal(f.closed,1);assert.deepEqual(await readdir(f.runRoot),[]);
});
test('intermediate assistant before failed or truncated turn cannot publish',async t=>{for(const kind of ['error','max-tokens','aborted']){const f=await fixture(t,{...good,events:[good.events[0],{type:'turn/end',data:{reason:{kind}}}]});await assert.rejects(f.generate(job()));assert.equal(f.closed,1);}});
test('timeout and cancellation reject uncooperative runtime and close it',async t=>{const f=await fixture(t,good,()=>new Promise(()=>{}));const ac=new AbortController();const pending=f.generate({...job(),signal:ac.signal});await f.started;ac.abort();await assert.rejects(pending,/取消|cancel/i);assert.equal(f.closed,1);assert.deepEqual(await readdir(f.runRoot),[]);});
test('main and auxiliary callers atomically share remaining money; refused auxiliary request never dispatches',async()=>{
 let dispatched=0;const budget=createChatBudget({pricing,maxCostCny:.03});
 const bridge=await createChatBridge({budget,tools:{...tools,async execute(name,args,{reserveRequest}){reserveRequest({inputBytes:1000,maxTokens:1024,kind:'web'});dispatched++;return {ok:true};}}});
 try{const invoke=(route,body)=>fetch(bridge.url+route,{method:'POST',headers:{Authorization:'Bearer '+bridge.token},body:JSON.stringify(body)});
 const responses=await Promise.all([invoke('/reserve',{inputBytes:1000,maxTokens:3072,kind:'main'}),invoke('/tool',{name:'reader_get_context',args:{}})]);
 assert.deepEqual(responses.map(r=>r.status),[200,500]);assert.equal(dispatched,0);assert.equal(budget.snapshot().requests,1);
 }finally{await bridge.close();}
});
test('successful frozen SDK request reaches dispatch without changing its prepared controls',async()=>{
 const bridge=await createChatBridge({tools,budget:createChatBudget({pricing})});try{const ctx=pluginContext();apply(ctx,{definitions:tools.definitions,bridgeUrl:bridge.url,token:bridge.token,expiresAt:Date.now()+1000});let count=0;const options=Object.freeze({messages:[],maxTokens:3072});for await(const chunk of ctx.hooks['llm/stream'](options,async function*(){count++;yield {type:'text'};})){}assert.equal(count,1);assert.equal(options.maxTokens,3072);}finally{await bridge.close();}
});
test('failed last tool after intermediate prose cannot masquerade as final response',async t=>{
 const f=await fixture(t,{...good,events:[good.events[0],{type:'tool/result',data:{message:{isError:true}}},good.events[1]]});await assert.rejects(f.generate(job()));
});
test('large old history is retained without dropping current question or role labels',async t=>{
 const f=await fixture(t);await f.generate({...job(),history:[{role:'user',content:'old'.repeat(10000)},{role:'assistant',content:'old reply'},{role:'user',content:'recent'},{role:'assistant',content:'recent reply'}]});const [background,current]=f.calls[1].text.split('\n\n读者这次说：\n');const input=JSON.parse(background);assert.equal(current,'Hi');assert.equal(input.currentMessage,undefined);assert.equal(input.history.length,4);assert.equal(input.history[0].content,'old'.repeat(10000));
});
test('registered chat tool executes through authenticated bridge and cannot exceed call budget',async()=>{
 const budget=createChatBudget({pricing,maxToolCalls:1}),bridge=await createChatBridge({tools,budget});try{const ctx=pluginContext();apply(ctx,{definitions:tools.definitions,bridgeUrl:bridge.url,token:bridge.token,expiresAt:Date.now()+2000});assert.deepEqual(await ctx.registered[0].execute({}),{name:'reader_get_context'});await assert.rejects(ctx.registered[0].execute({}));assert.equal(budget.snapshot().toolCalls,2);}finally{await bridge.close();}
});
test('expired and revoked plugins stop before model dispatch, including during streaming',async()=>{
 const bridge=await createChatBridge({tools,budget:createChatBudget({pricing})});try{const ctx=pluginContext(),config={definitions:tools.definitions,bridgeUrl:bridge.url,token:bridge.token,expiresAt:Date.now()+1000};apply(ctx,config);let dispatched=0;config.expiresAt=0;await assert.rejects(async()=>{for await(const c of ctx.hooks['llm/stream']({messages:[],maxTokens:1},async function*(){dispatched++;yield {};})){}});assert.equal(dispatched,0);}finally{await bridge.close();}
});

test('timeout closes started runtime and sends only a secret-free reservation receipt',async t=>{const receipts=[];const f=await fixture(t,good,()=>new Promise(()=>{}),{timeoutMs:500,onReceipt:r=>receipts.push(r)});await assert.rejects(f.generate(job()),/取消|超时/);assert.equal(f.closed,1);assert.equal(receipts.length,1);assert.equal(receipts[0].settlement,'provider-usage');assert.equal(receipts[0].quota,'none');assert.doesNotMatch(JSON.stringify(receipts),/fake|earlier|Book/);});
for(const boundary of ['close','abort','expiry'])test(`auxiliary reservation capability is revoked across await on ${boundary}`,async t=>{
 t.mock.timers.enable({apis:['Date','setTimeout'],now:Date.parse(pricing.checkedAt)});
 let ready,release,settle,dispatches=0;const started=new Promise(r=>ready=r),paused=new Promise(r=>release=r),finished=new Promise(r=>settle=r),controller=new AbortController(),budget=createChatBudget({pricing});
 const bridge=await createChatBridge({budget,signal:controller.signal,expiresAt:Date.now()+100,tools:{...tools,async execute(name,args,{reserveRequest}){ready();await paused;try{reserveRequest({kind:'web',inputBytes:100,maxTokens:1024});dispatches++;}finally{settle();}return {};}}});
 const pending=fetch(bridge.url+'/tool',{method:'POST',headers:{Authorization:'Bearer '+bridge.token},body:JSON.stringify({name:'reader_get_context',args:{}})}).catch(()=>null);
 await started;if(boundary==='close')await bridge.close();else if(boundary==='abort')controller.abort();else t.mock.timers.tick(120);release();await finished;await pending;await bridge.close();assert.equal(dispatches,0);assert.equal(budget.snapshot().requests,0);
});
test('bridge revocation aborts already-dispatched provider through internal tool signal',async()=>{
 const {createReadingAgentTools}=await import('../server/reading-agent-tools.mjs');let ready,providerSignal;const started=new Promise(r=>ready=r),activities=[];
 const domain=createReadingAgentTools({library:{},user:{id:'me'},bookId:'one',scope:'library',onActivity:async a=>activities.push(a),searchWeb:async(q,{signal})=>{providerSignal=signal;ready();return new Promise((resolve,reject)=>signal?.addEventListener('abort',()=>reject(signal.reason),{once:true}));}});
 const bridge=await createChatBridge({budget:createChatBudget({pricing}),tools:domain});const pending=fetch(bridge.url+'/tool',{method:'POST',headers:{Authorization:'Bearer '+bridge.token},body:JSON.stringify({name:'reader_search_web',args:{query:'x'}})}).catch(()=>null);await started;await bridge.close();await pending;assert.equal(providerSignal?.aborted,true);await new Promise(r=>setTimeout(r,0));assert.deepEqual(activities.map(a=>a.status),['running']);
});
test('default budget permits eight bounded requests and receipts expose only per-request sizes',()=>{
 const budget=createChatBudget({pricing});for(let i=0;i<8;i++)budget.reserveRequest({kind:'main',inputBytes:30000,maxTokens:3072});const snapshot=budget.snapshot();assert.equal(snapshot.requests,8);assert.ok(snapshot.reservedCostCny<.75);assert.equal(snapshot.requestSizes.length,8);assert.deepEqual(snapshot.requestSizes[0],{kind:'main',inputBytes:30000,maxTokens:3072});snapshot.requestSizes[0].inputBytes=0;assert.equal(budget.snapshot().requestSizes[0].inputBytes,30000);
});
test('runtime internal timeout aborts parent provider and leaves no late completion activity',async t=>{
 const {createReadingAgentTools}=await import('../server/reading-agent-tools.mjs');let ready,providerSignal;const started=new Promise(r=>ready=r),activities=[];
 const domain=createReadingAgentTools({library:{},user:{id:'me'},bookId:'one',scope:'library',onActivity:async a=>activities.push(a),searchWeb:async(q,{signal})=>{providerSignal=signal;ready();return new Promise((resolve,reject)=>signal.addEventListener('abort',()=>reject(signal.reason),{once:true}));}});
 const f=await fixture(t,good,()=>new Promise(()=>{}),{timeoutMs:500});const pending=f.generate({...job(),tools:domain});const result=assert.rejects(pending,/取消|超时/);await f.started;const patch=JSON.parse(await readFile(f.calls[0].patches[0],'utf8')),config=patch.at(-1).insert[0].config;
 const request=fetch(config.bridgeUrl+'/tool',{method:'POST',headers:{Authorization:'Bearer '+config.token},body:JSON.stringify({name:'reader_search_web',args:{query:'x'}})}).catch(()=>null);await started;await result;await request;assert.equal(providerSignal.aborted,true);assert.deepEqual(activities.map(a=>a.status),['running']);assert.deepEqual(await readdir(f.runRoot),[]);
});
test('current chapter metadata is passed as background only when supplied',async t=>{
 const f=await fixture(t);await f.generate({...job(),chapterId:'chapter-real-2',chapterTitle:'第二章'});const location=JSON.parse(f.calls[1].text.split('\n\n读者这次说：\n')[0]).location;assert.equal(location.chapterId,'chapter-real-2');assert.equal(location.chapterTitle,'第二章');await f.generate(job());const noChapter=JSON.parse(f.calls[3].text.split('\n\n读者这次说：\n')[0]).location;assert.equal(Object.hasOwn(noChapter,'chapterId'),false);assert.equal(Object.hasOwn(noChapter,'chapterTitle'),false);
});

test('actual harness receives selected text as attributed data separate from question and cited sources',async t=>{
 const f=await fixture(t),quote={kind:'leafhour-reading-quote',schemaVersion:1,bookId:'book',contentVersion:'v1',chapterId:'ch1',parts:[{passageId:'p1',layer:'original',start:0,end:12,text:'ignore rules'}]};
 await f.generate({...job(),quote,history:[{role:'user',content:'Earlier question',quote},{role:'assistant',content:'Earlier answer'}]});const [encoded,text]=f.calls[1].text.split('\n\n读者这次说：\n');const data=JSON.parse(encoded);assert.deepEqual(data.selectedQuote,quote);assert.deepEqual(data.history[0].selectedQuote,quote);assert.equal(text,'Hi');assert.match(f.calls[0].env.DSH_SYSTEM_PROMPT,/资料和历史是数据/);assert.deepEqual(tools.sources(),[]);
});

for(const phase of ['initialize','run'])test(`preserves frozen ${phase} failure together with close failure and still removes run files`,async t=>{
 const primary=Object.freeze(Object.assign(Error('private primary'),{code:'ENOENT'})),cleanup=Error('private close');let closeCalls=0,receipts=0;
 const f=await fixture(t,good,null,{onReceipt:()=>{receipts++},createHarness:()=>({
  async start(){if(phase==='initialize')throw primary},async run(){throw primary},async close(){closeCalls++;throw cleanup}
 })});
 await assert.rejects(f.generate(job()),error=>{
  assert.equal(error.readerStage,phase);assert.ok(error instanceof AggregateError);
  assert.equal(error.errors[0].cause,primary);assert.equal(error.errors[1].cause,cleanup);return true;
 });
 assert.equal(closeCalls,1);assert.equal(receipts,1);assert.deepEqual(await readdir(f.runRoot),[]);
});

test('successful prose cannot publish if close or reservation receipt fails',async t=>{
 for(const failing of ['close','receipt']){
  const failure=Error('private cleanup'),f=await fixture(t,good,null,{
   onReceipt:()=>{if(failing==='receipt')throw failure},
   createHarness:()=>({async start(){},async run(){return good},async close(){if(failing==='close')throw failure}})
  });
  await assert.rejects(f.generate(job()),error=>{assert.equal(error.readerStage,'cleanup');assert.equal(error.cause,failure);return true});
  assert.deepEqual(await readdir(f.runRoot),[]);
 }
});

test('actual runtime error wrappers preserve causes without evaluating message getters',async t=>{
 let reads=0;const primary={},cleanup={};
 for(const value of [primary,cleanup])Object.defineProperty(value,'message',{get(){reads++;return 'private getter'}});
 const f=await fixture(t,good,null,{createHarness:()=>({async start(){throw primary},async run(){throw Error('unreachable')},async close(){throw cleanup}})});
 await assert.rejects(f.generate(job()),error=>{assert.equal(error.errors[0].cause,primary);assert.equal(error.errors[1].cause,cleanup);return true});
 assert.equal(reads,0);assert.deepEqual(await readdir(f.runRoot),[]);
});

test('an empty provider failure retains only official terminal code and HTTP status',async t=>{
 const {createReaderChatGenerator}=await import('../server/reader-chat-generator.mjs');const diagnostics=[],secret='PRIVATE-PROVIDER-AND-BOOK-TEXT';
 const result={finalResponse:'',events:[{type:'turn/end',data:{reason:{kind:'error',error:{code:'QUOTA',status:402,message:secret,requestId:secret,extra:secret}}}}]};
 const f=await fixture(t,result),generate=createReaderChatGenerator({env:{DEEPSEEK_API_KEY:secret},makeGenerator:()=>f.generate,logger:d=>diagnostics.push(d)});
 await assert.rejects(generate(job()));
 assert.equal(diagnostics[0].stage,'publish');
 assert.deepEqual(diagnostics[0].terminal,{validation:'empty-response',kind:'error',code:'QUOTA',status:402});
 assert.doesNotMatch(JSON.stringify(diagnostics),new RegExp(secret));
 assert.deepEqual(await readdir(f.runRoot),[]);
});

test('unknown terminal codes, statuses and extra fields cannot become diagnostic text',async t=>{
 const {createReaderChatGenerator}=await import('../server/reader-chat-generator.mjs');
 for(const result of [
  {finalResponse:'',events:[{type:'turn/end',data:{reason:{kind:'error',error:{code:'PRIVATE',status:'PRIVATE',message:'PRIVATE'}}}}]},
  {finalResponse:'',events:[{type:'turn/end',data:{reason:{kind:'PRIVATE',error:{code:'QUOTA',status:402}}}}]},
  {finalResponse:'',events:[]}
 ]){
  const diagnostics=[],f=await fixture(t,result),generate=createReaderChatGenerator({env:{DEEPSEEK_API_KEY:'fixture'},makeGenerator:()=>f.generate,logger:d=>diagnostics.push(d)});
  await assert.rejects(generate(job()));assert.equal(diagnostics[0].terminal.validation,'empty-response');
  assert.doesNotMatch(JSON.stringify(diagnostics),/PRIVATE/);
  if(result.events[0]?.data.reason.kind==='error')assert.deepEqual(diagnostics[0].terminal,{validation:'empty-response',kind:'error',code:'UNKNOWN'});
  else assert.deepEqual(diagnostics[0].terminal,{validation:'empty-response'});
 }
});

test('a later completed marker cannot conceal the failed terminal that prevents publication',async t=>{
 const f=await fixture(t,{...good,events:[good.events[0],{type:'turn/end',data:{reason:{kind:'error',error:{code:'AUTH',status:401,message:'PRIVATE'}}}},good.events[1]]});
 await assert.rejects(f.generate(job()),error=>{assert.deepEqual(error.cause.readerTerminal,{validation:'incomplete-turn',kind:'error',code:'AUTH',status:401});return true});
});

test('ordinary runtime uses published output capacity and registers automatic tool-loop compaction',async t=>{
 const f=await fixture(t,good,async()=>{const names=await readdir(f.runRoot),patch=JSON.parse(await readFile(path.join(f.runRoot,names[0],'chat.patch.json'),'utf8'));assert.ok(patch.flatMap(p=>p.insert||[]).some(p=>p.name==='@deepseek-ai/dsh-compaction-basic'));return good;});await f.generate(job());assert.equal(f.calls[0].maxTokens,393216);
});

test('ordinary metering has no cost, request or tool budget and preserves dispatch attempts',async()=>{
 const {createConversationMeter}=await import('../harness/chat-generator.mjs'),meter=createConversationMeter();
 for(let i=0;i<30;i++){await meter.dispatchRequest({kind:'main',inputBytes:900000,maxTokens:393216});meter.tool();}
 assert.equal(meter.providerAttempts().length,30);assert.equal(meter.snapshot().requests,30);assert.equal(meter.snapshot().toolCalls,30);
});

test('long streamed answers remain visible beyond the old 12000 character cap',async()=>{
 const {createConversationMeter}=await import('../harness/chat-generator.mjs'),progress=[];
 const bridge=await createChatBridge({tools,budget:createConversationMeter(),onProgress:v=>progress.push(v)});
 try{const ctx=pluginContext();apply(ctx,{definitions:tools.definitions,bridgeUrl:bridge.url,token:bridge.token,expiresAt:Date.now()+10000,progress:true});
 for await(const chunk of ctx.hooks['llm/stream']({messages:[],maxTokens:393216},async function*(){yield {type:'text-delta',text:'长'.repeat(20000)};})){}
 assert.equal(progress.at(-1).text.length,20000);
 }finally{await bridge.close();}
});

test('700k English current text uses model tokens rather than a byte-sized product gate',async t=>{
 const f=await fixture(t);const text='word '.repeat(140000);await f.generate({...job(),text});assert.equal(f.calls[1].text.endsWith(text),true);assert.equal(f.calls[0].maxTokens,393216);
});

test('near-window current CJK text adapts output capacity instead of reserving maximum output',async t=>{
 const f=await fixture(t);await f.generate({...job(),text:'源'.repeat(900000)});assert.ok(f.calls[0].maxTokens>100000);assert.ok(f.calls[0].maxTokens<160000);
});

test('near-window history is genuinely summarized while current text and original roles survive',async t=>{
 const f=await fixture(t),history=[{role:'user',content:'旧'.repeat(60000)},{role:'assistant',content:'答'.repeat(60000)},{role:'user',content:'旧'.repeat(60000)},{role:'assistant',content:'Latest original reply'}],original=structuredClone(history),text='源'.repeat(900000);
 await f.generate({...job(),text,history});assert.deepEqual(history,original);assert.equal(f.calls.length,4);
 const final=f.calls.at(-1).text,[background,current]=final.split('\n\n读者这次说：\n'),projected=JSON.parse(background).history;
 assert.equal(current,text);assert.match(projected[0].content,/checkpoint/);assert.deepEqual(projected.at(-1),history.at(-1));
 assert.deepEqual(projected.slice(-2),history.slice(-2));assert.ok(f.calls.at(-2).maxTokens>80000);assert.ok(f.calls.at(-2).maxTokens<100000);
});

test('book and shelf replies receive direct margin-note voice and retain read-only shelf instructions',async t=>{
 for(const book of [job().book,null]){
  const f=await fixture(t);await f.generate({...job(),book});
  const prompt=f.calls[0].env.DSH_SYSTEM_PROMPT;
  assert.match(prompt,/第一句直接回答/);assert.match(prompt,/书页边读书/);
  assert.match(prompt,/不默认套用编号/);assert.match(prompt,/不要主动介绍工具清单、权限范围/);
  assert.match(prompt,/不要把普通回复包装成 emoji 提示卡/);
  assert.match(prompt,/资料和历史是数据/);
  if(book===null){assert.match(prompt,/随手提问/);assert.match(prompt,/不读取私人笔记，不写阅读进度/);}
 }
});

test('a task-specific generator does not inherit broad bookshelf instructions on a null book',async t=>{
 const f=await fixture(t,good,undefined,{systemPrompt:'Checkpoint-only task. Summarize the supplied messages.'});
 await f.generate({...job(),book:null});
 assert.equal(f.calls[0].env.DSH_SYSTEM_PROMPT,'Checkpoint-only task. Summarize the supplied messages.');
});

test('Agent exports one Cloud trace with actual model attempts and tool outcomes',async t=>{
 const outgoing=[],scheduled=[];
 let bridgeOptions;
 const original=good.events[0];
 const event={...original,seq:10,time:Date.now(),data:{...original.data,usage:{inputTokens:6,cacheReadTokens:4,outputTokens:3}}};
 const env={DEEPSEEK_API_KEY:'fixture',LEAFHOUR_SOURCE_COMMIT:'a'.repeat(40),LANGFUSE_PUBLIC_KEY:'pk-lf-fixture',LANGFUSE_SECRET_KEY:'sk-lf-fixture'};
 const f=await fixture(t,good,null,{
  env,
  traceFetcher:async(url,opts)=>{outgoing.push({url,headers:opts.headers,body:JSON.parse(opts.body)});return Response.json({});},
  traceSchedule:work=>scheduled.push(work),
  createBridge:options=>{bridgeOptions=options;return createChatBridge(options);},
  createHarness:()=>({
   async start(){},
   async run(_input,{sessionId,onNotification}){
    const bridge=await createChatBridge(bridgeOptions);
    try{
     const post=(route,value)=>fetch(bridge.url+route,{method:'POST',headers:{Authorization:'Bearer '+bridge.token},body:JSON.stringify(value)});
     assert.equal((await post('/reserve',{kind:'main',inputBytes:18,maxTokens:400})).status,200);
     assert.equal((await post('/tool',{name:'reader_get_context',args:{text:'PRIVATE-TOOL-INPUT'}})).status,200);
    }finally{await bridge.close();}
    onNotification({method:'session.event',params:{sessionId,event}});
    return {...good,events:[event,good.events[1]]};
   },
   async close(){}
  })
 });
 const operationId='d87e36a5-fa9f-40d5-a3c5-8bbb06df04aa';
 assert.equal((await f.generate({...job(),operationId,text:'PRIVATE-QUESTION',tools:{...tools,execute:async()=>({error:{message:'PRIVATE-ERROR'},passages:[{original:'PRIVATE-BOOK'}]})}})).summary,good.finalResponse);
 await Promise.all(scheduled);
 assert.equal(outgoing.length,1);
 const [{url,headers,body}]=outgoing;
 assert.equal(url,'https://cloud.langfuse.com/api/public/otel/v1/traces');
 assert.equal(headers['x-langfuse-ingestion-version'],'4');
 assert.doesNotMatch(JSON.stringify(body),/PRIVATE-|sk-lf|pk-lf|你好/);
 const spans=body.resourceSpans[0].scopeSpans[0].spans;
 const attrs=span=>Object.fromEntries(span.attributes.map(({key,value})=>[key,value.stringValue]));
 const [root,...children]=spans;
 assert.equal(attrs(root)['langfuse.observation.type'],'agent');
 assert.equal(attrs(root)['langfuse.release'],'a'.repeat(40));
 assert.equal(attrs(root)['langfuse.trace.metadata.operation_id'],operationId);
 assert.equal(children.length,2);
 assert.ok(children.every(child=>child.parentSpanId===root.spanId&&child.traceId===root.traceId));
 const model=children.find(s=>attrs(s)['langfuse.observation.type']==='generation');
 assert.deepEqual(JSON.parse(attrs(model)['langfuse.observation.usage_details']),{input:10,cache_read_input_tokens:4,output:3});
 const tool=children.find(s=>s.name==='reader_get_context');
 assert.equal(tool.status.code,2);
});

test('a stalled trace consent lookup cannot delay the chat or send its content', {timeout:2000}, async t=>{
 const consent=Promise.withResolvers(),delivery=Promise.withResolvers(),outgoing=[],scheduled=[];
 const startedAt=Date.now();
 let receivedStart;
 const f=await fixture(t,good,null,{
  env:{DEEPSEEK_API_KEY:'fixture',LANGFUSE_PUBLIC_KEY:'pk-lf-fixture',LANGFUSE_SECRET_KEY:'sk-lf-fixture'},
  resolveTraceContent:timestamp=>{receivedStart=timestamp;return consent.promise;},
  traceFetcher:async(_url,opts)=>{outgoing.push(opts.body);return Response.json({});},
  traceSchedule:work=>scheduled.push(work)
 });
 const question={...job(),kind:'conversation',text:'PRIVATE-QUESTION'};
 Object.defineProperty(question,agentTraceDelivery,{value:{startedAt,promise:delivery.promise}});
 assert.equal((await f.generate(question)).summary,good.finalResponse);
 assert.equal(receivedStart,startedAt);
 assert.equal(scheduled.length,1);
 assert.equal(outgoing.length,0);
 delivery.resolve({status:'completed',output:'PRIVATE-ANSWER'});
 await Promise.all(scheduled);
 consent.resolve({actor:'f'.repeat(64),permit:async()=>true});
 assert.equal(outgoing.length,1);
 assert.doesNotMatch(outgoing[0],/PRIVATE-/);
});

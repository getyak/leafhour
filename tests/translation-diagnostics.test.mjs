import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {createBetaUsageStore} from '../server/beta-usage-store.mjs';
import {createPortal} from '../server/portal.mjs';
import {createLockedJsonStore} from '../server/locked-json-store.mjs';
import {createTranslator} from '../server/translation.mjs';
import {withProviderMeter} from '../server/provider-metering.mjs';

const usage={prompt_tokens:150,completion_tokens:30,prompt_cache_hit_tokens:50,prompt_cache_miss_tokens:100};
const reportedUsage={inputTokens:100,outputTokens:30,cacheReadTokens:50,cacheWriteTokens:null};
const unknownUsage={inputTokens:null,outputTokens:null,cacheReadTokens:null,cacheWriteTokens:null};
const success=generated=>Response.json({usage,choices:[{message:{content:generated}}]});
const user={id:'synthetic-usage-admin',email:'private-reader@example.invalid'};
const meter=record=>({ownerId:user.id,feature:'translation',funding:'beta',record});
const source='PRIVATE paragraph under test.';
const sourceDocument={filename:'PRIVATE fixture.txt',bytes:Buffer.from(source)};
const env={DEEPSEEK_API_KEY:'test-provider-key',READER_BILLING_ADMIN_USER_IDS:user.id};

test('translation records bounded failure reasons and preserves usage from a malformed provider envelope',async t=>{
 const rows=[];
 const translate=createTranslator(env),run=options=>withProviderMeter(meter(row=>rows.push(row)),()=>translate({passageId:'synthetic-passage'},options));
 const client=new AbortController(),timeout=new AbortController();
 t.mock.method(AbortSignal,'timeout',()=>timeout.signal);
 const cases=[
  [()=>new Response('PRIVATE provider body',{status:429}),undefined,'failed','rate_limited'],
  [()=>new Response('PRIVATE provider body',{status:503}),undefined,'failed','unavailable'],
  [()=>new Response('PRIVATE provider body',{status:401}),undefined,'failed','http_error'],
  [()=>{throw Error('PRIVATE transport detail');},undefined,'failed','network'],
  [()=>new Response('PRIVATE invalid JSON'),undefined,'failed','invalid_response'],
  [()=>Response.json({usage,choices:[{}]}),undefined,'failed','invalid_response',reportedUsage],
  [()=>success('PRIVATE invalid translation content'),undefined,'completed',undefined,reportedUsage],
  [(_url,{signal})=>{client.abort(Error('PRIVATE client abort'));throw signal.reason;},{signal:client.signal},'cancelled','client_aborted'],
  [(_url,{signal})=>{timeout.abort(new DOMException('PRIVATE provider timeout','TimeoutError'));throw signal.reason;},undefined,'failed','timeout'],
 ];
 for(const [respond,options,status,failureReason,expectedUsage=unknownUsage] of cases){
  const fetch=t.mock.method(globalThis,'fetch',respond);
  try{await assert.rejects(run(options));}finally{fetch.mock.restore();}
  const [dispatch,terminal]=rows.splice(0);
  assert.equal(dispatch.status,'unknown');assert.equal(dispatch.failureReason,undefined);
  assert.equal(terminal.id,dispatch.id);
  assert.equal(terminal.status,status);assert.equal(terminal.failureReason,failureReason);
  assert.deepEqual(terminal.usage,expectedUsage);
  assert.doesNotMatch(JSON.stringify(terminal),/PRIVATE|test-provider-key/);
 }
});

test('beta admin statistics separate provider receipt and delivery outcomes using only bounded metadata',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-translation-diagnostics-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const work=[],store=createLockedJsonStore({dataDir:dir});
 const dataStore={...store,putBlob:async()=>{}};
 const portal=await createPortal({dataDir:dir,env,dataStore,sendCode:null,catalogDir:null,disableBackground:true,schedule:job=>work.push(job)});
 const {library,billing}=portal;
 const book=await library.importDocument(user,sourceDocument),passageId=book.sections[0].paragraphs[0].id;
 const run=options=>withProviderMeter(meter(billing.recordProviderCall),()=>library.translate(user,book.bookId,passageId,options));
 let response;
 t.mock.method(globalThis,'fetch',async()=>response());
 response=()=>new Response('PRIVATE detail',{status:429});
 await assert.rejects(run(),{status:502});
 response=()=>success('PRIVATE invalid result');
 await assert.rejects(run(),{status:502});
 response=()=>success('{"literal":"PRIVATE incomplete"}');
 await assert.rejects(run(),{status:502});
 assert.deepEqual((await library.getBook(user,book.bookId)).sections[0].paragraphs[0].translations,{});
 response=()=>success('{"literal":"PRIVATE literal","interpretive":"PRIVATE interpretive"}');
 assert.equal((await run()).translations.literal.text,'PRIVATE literal');
 response=()=>assert.fail('a saved retry must never dispatch');
 assert.equal((await run()).translations.interpretive.text,'PRIVATE interpretive');
 const controller=new AbortController();controller.abort();
 await assert.rejects(run({signal:controller.signal}),{name:'AbortError'});
 await Promise.all(work);
 const range={ownerId:user.id,from:new Date(Date.now()-3600000).toISOString(),to:new Date(Date.now()+3600000).toISOString()};
 const summary=await billing.summary(range);
 assert.equal(summary.calls,4);assert.equal(summary.unknownCostCalls>=1,true);
 assert.deepEqual({...summary.translationProviderOutcomes},{rate_limited:1,completed:3});
 assert.deepEqual({...summary.translationDelivery?.outcomes},{provider_failed:1,format_rejected:2,saved:1,cached:1,cancelled:1});
 await assert.rejects(billing.summary({...range,ownerId:'other-owner'}),{status:403});
 const delivery=await store.read('usage/beta/v1/test/translation-delivery',null);
 assert.ok(delivery);
 assert.doesNotMatch(JSON.stringify(delivery),new RegExp('PRIVATE|test-provider-key|'+[user.id,user.email,book.bookId,passageId].join('|')));
});

test('translation storage errors and unconfirmed commits are distinct from provider failure',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-translation-diagnostic-save-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const store=createLockedJsonStore({dataDir:dir}),outcomes=[];
 let loseAcknowledgement=false;
 const dataStore={...store,putBlob:async()=>{},mutate:async(key,fallback,mutate,options)=>{
  if(!key.includes('/translations/'))return store.mutate(key,fallback,mutate);
  if(loseAcknowledgement)await store.mutate(key,fallback,async value=>{await mutate(value);await options.beforeCommit();});
  throw Error('PRIVATE storage detail');
 }};
 const library=await createLibraryService({dataDir:dir,catalogDir:null,dataStore,onTranslationDelivery:outcome=>outcomes.push(outcome),translator:async()=>({literal:'PRIVATE literal',interpretive:'PRIVATE interpretive'})});
 const book=await library.importDocument(user,sourceDocument),passageId=book.sections[0].paragraphs[0].id;
 await assert.rejects(library.translate(user,book.bookId,passageId));
 assert.deepEqual((await library.getBook(user,book.bookId)).sections[0].paragraphs[0].translations,{});
 loseAcknowledgement=true;
 await assert.rejects(library.translate(user,book.bookId,passageId));
 assert.equal((await library.getBook(user,book.bookId)).sections[0].paragraphs[0].translations.literal.text,'PRIVATE literal');
 assert.deepEqual(outcomes,['save_failed','save_unconfirmed']);
});

test('beta diagnostics bound delivery retention and keep legacy provider receipts readable',async()=>{
 const first='2026-11-01T01:23:00.000Z',later='2026-11-08T01:01:00.000Z';
 let now=Date.parse(first);
 const store=createBetaUsageStore({clock:()=>now}),run=(action,input)=>store.command(action,{mode:'test',...input});
 const legacy={id:'legacy',ownerId:user.id,provider:'deepseek',model:'deepseek-flash',feature:'translation',funding:'beta',status:'failed',startedAt:first,finishedAt:first,costStatus:'unknown',costMicrousd:null};
 await run('providerCall',legacy);
 const rejectedReason=await run('providerCall',{...legacy,id:'other',failureReason:'PRIVATE error text'});
 assert.equal(rejectedReason.failureReason,undefined);
 await run('translationDelivery',{outcome:'provider_failed'});
 now=Date.parse(later);
 await run('translationDelivery',{outcome:'saved'});
 await assert.rejects(run('translationDelivery',{outcome:'PRIVATE error text'}),{status:400});
 const report=await run('summary',{from:first,to:'2026-11-08T01:59:00.000Z'});
 assert.deepEqual({...report.translationProviderOutcomes},{failed:2});
 assert.deepEqual({...report.translationDelivery?.outcomes},{saved:1});
 assert.equal(report.translationDelivery?.from,'2026-11-01T01:00:00.000Z');
 assert.equal(report.translationDelivery?.to,'2026-11-08T02:00:00.000Z');
 assert.equal(report.translationDelivery?.retainedSince,'2026-11-01T02:00:00.000Z');
});

test('an unavailable delivery document leaves provider usage statistics readable',async()=>{
 const dataStore={read:async(key,fallback)=>{
  if(key.endsWith('/translation-delivery'))throw Error('PRIVATE storage detail');
  return fallback;
 }};
 const report=await createBetaUsageStore({dataStore}).command('summary',{mode:'test',from:'2026-11-20T01:00:00.000Z',to:'2026-11-20T02:00:00.000Z'});
 assert.equal(report.calls,0);
 assert.equal(report.translationDelivery,null);
});

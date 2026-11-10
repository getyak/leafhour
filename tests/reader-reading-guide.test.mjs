import test from 'node:test';
import assert from 'node:assert/strict';
import {createReaderGuideController,readerGuideTarget,validReadingGuide} from '../app/reader-reading-guide.mjs';
import {PRIVACY_REVISION} from '../app/privacy-contract.mjs';
const target={ownerId:'owner-a',bookId:'book-a',contentVersion:'v1',sourceKind:'cloud',locale:'en'};
const guide={kind:'leafhour-reading-guide',schemaVersion:1,languageCheckVersion:1,origin:'ai',status:'draft',scope:'opening-sample',...target,opening:'A bounded welcome.',method:'Read at your own pace.',readingQuestion:'What draws you in?'};
test('first opening reads then prepares, a refreshed reader uses the saved result without generating',async()=>{
 const calls=[],storage=new Map(),cache={getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v)};
 const create=()=>createReaderGuideController({getTarget:()=>target,storage:cache,api:async(_,body)=>{calls.push(body.action);return body.action==='view'?{state:'missing'}:{state:'ready',guide};}});
 const first=create();await first.prepare();assert.deepEqual(calls,['view','ensure']);first.dispose();const reopened=create();await reopened.prepare();assert.equal(reopened.view().guide.opening,guide.opening);assert.deepEqual(calls,['view','ensure']);
});
test('unknown attempts and offline recovery only check existing results; safe failures require an explicit retry',async()=>{
 const actions=[];let state='unknown';const c=createReaderGuideController({getTarget:()=>target,api:async(_,body)=>{actions.push(body.action);return {state};}});
 await c.prepare();await c.retry();assert.deepEqual(actions,['view','view']);state='failed';await c.prepare();assert.deepEqual(actions,['view','view','view']);await c.retry();assert.deepEqual(actions,['view','view','view','view','retry']);
});
test('in-flight generation polls read-only and stale account/book completion never publishes or caches',async()=>{
 let current=target,release,poll;const states=[],writes=[];
 const c=createReaderGuideController({getTarget:()=>current,onChange:v=>states.push(v),storage:{getItem:()=>null,setItem:(...v)=>writes.push(v)},schedule:fn=>{poll=fn;return 1;},unschedule:()=>{},api:async()=>({state:'preparing'})});
 await c.prepare();assert.equal(c.view().state,'preparing');assert.equal(typeof poll,'function');c.dispose();
 const late=createReaderGuideController({getTarget:()=>current,onChange:v=>states.push(v),storage:{getItem:()=>null,setItem:(...v)=>writes.push(v)},api:()=>new Promise(r=>release=r)});
 const pending=late.prepare();current={...target,ownerId:'other-owner',bookId:'book-b'};release({state:'ready',guide});await pending;assert.equal(writes.length,0);assert.equal(states.some(v=>v.state==='ready'),false);
 assert.equal(readerGuideTarget({reader:{getBook:()=>({bookId:'other',contentVersion:'v'})},ownerId:'a',bookId:'book-a'}),null);
});

test('cached account data stays hidden when the current cookie identity cannot be confirmed',async()=>{
 const values=[];let calls=0;const c=createReaderGuideController({getTarget:()=>target,storage:{getItem:()=>JSON.stringify(guide)},verifyOwner:async()=>{calls++;return false;},onChange:v=>values.push(v),api:async()=>{throw Error('must not run');}});
 await c.prepare();assert.equal(calls,1);assert.equal(c.view().state,'unknown');assert.equal(values.some(v=>v.guide),false);
});

test('a legacy local guide is rechecked read-only before display and wrong-language failures require explicit retry',async()=>{
 const {languageCheckVersion,...legacy}=guide;
 assert.equal(validReadingGuide(legacy,target),false);
 const actions=[],writes=[],c=createReaderGuideController({getTarget:()=>target,storage:{getItem:()=>JSON.stringify(legacy),setItem:(...args)=>writes.push(args)},api:async(_,body)=>{actions.push(body.action);return {state:'failed',guide:null};}});
 await c.prepare();assert.deepEqual(actions,['view']);assert.equal(c.view().state,'failed');assert.equal(c.view().guide,null);assert.equal(writes.length,0);
 await c.retry();assert.deepEqual(actions,['view','view','retry']);c.dispose();
 const correct=createReaderGuideController({getTarget:()=>target,storage:{getItem:()=>JSON.stringify(legacy),setItem:()=>{}},api:async(_,body)=>{assert.equal(body.action,'view');return {state:'ready',guide};}});
 await correct.prepare();assert.equal(correct.view().guide,guide);correct.dispose();
});

test('a legacy local guide with a missing remote row never triggers automatic replacement',async()=>{
 const {languageCheckVersion,...legacy}=guide,actions=[];
 const c=createReaderGuideController({getTarget:()=>target,storage:{getItem:()=>JSON.stringify(legacy)},api:async(_,body)=>{actions.push(body.action);return {state:'missing'};}});
 await c.prepare();assert.deepEqual(actions,['view']);assert.equal(c.view().state,'missing');
 await c.retry();assert.deepEqual(actions,['view','view','retry']);c.dispose();
});

test('automatic guide preparation defers consent and exposes an explicit recoverable preparation action',async()=>{
 const actions=[],policies=[];let allowed=false;
 const c=createReaderGuideController({getTarget:()=>target,api:async(_,body,options)=>{
  actions.push(body.action);policies.push(options?.promptConsent);
  if(body.action==='view')return {state:'missing'};
  if(!allowed)throw Object.assign(Error('Permission required'),{status:428,code:'ai_consent_required',scope:'readingAI',revision:PRIVACY_REVISION});
  return {state:'ready',guide};
 }});
 await c.prepare();assert.equal(c.view().state,'consent-required');assert.deepEqual(actions,['view','ensure']);assert.deepEqual(policies,[false,false]);
 allowed=true;await c.retry();assert.equal(c.view().state,'ready');assert.deepEqual(actions,['view','ensure','view','ensure']);assert.deepEqual(policies,[false,false,false,true]);
});

test('an absent or stale consent revision remains unconfirmed and cannot offer a new generation retry',async()=>{
 for(const revision of [undefined,'outdated-policy']){
  const actions=[],c=createReaderGuideController({getTarget:()=>target,api:async(_,body)=>{
   actions.push(body.action);
   if(body.action==='view'&&actions.length===1)return {state:'missing'};
   throw Object.assign(Error('Unconfirmed permission'),{status:428,code:'ai_consent_required',scope:'readingAI',revision});
  }});
  await c.prepare();assert.equal(c.view().state,'unknown');
  await c.retry();assert.deepEqual(actions,['view','ensure','view']);
  assert.equal(c.view().state,'unknown');c.dispose();
 }
});

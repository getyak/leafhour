import test from 'node:test';
import assert from 'node:assert/strict';
import {parseHTML} from 'linkedom';
import {mountAccountPrivacy,privacyFetch} from '../app/account-privacy.mjs';
test('refused request retries only after explicit scoped consent, preserving sibling grants',async()=>{
 const calls=[];const fetcher=async(url,options)=>{calls.push([url,options]);if(url==='/api/auth/session')return Response.json({user:{id:'a'}});if(url==='/api/account/privacy'&&!options?.method)return Response.json({revision:'2026-11-10',stateVersion:0,grants:{readingAI:false,speech:false,transcription:true}});if(url==='/api/account/privacy')return Response.json({});return calls.filter(c=>c[0]===url).length===1?Response.json({code:'ai_consent_required',scope:'speech',revision:'2026-11-10'},{status:428}):Response.json({ok:true});};
 const response=await privacyFetch('/api/audio',{}, {fetcher,owner:'a',isCurrent:()=>true,prompt:async()=>true});assert.equal(response.status,200);const saved=JSON.parse(calls.find(c=>c[0]==='/api/account/privacy'&&c[1]?.method).at(1).body);assert.deepEqual(saved.grants,{readingAI:false,speech:true,transcription:true});
});
test('decline and changed owner never save or replay',async()=>{for(const changed of [false,true]){let count=0;const fetcher=async url=>{count++;if(url==='/api/account/privacy')return Response.json({revision:'2026-11-10',stateVersion:0,grants:{}});return url==='/api/auth/session'?Response.json({user:{id:changed?'b':'a'}}):Response.json({code:'ai_consent_required',scope:'speech',revision:'2026-11-10'},{status:428});};const r=await privacyFetch('/api/audio',{}, {fetcher,owner:'a',isCurrent:()=>true,prompt:async()=>false});assert.equal(r.status,428);assert.equal(count,changed?2:4);}});
test('uncertain server failure is never automatically replayed',async()=>{let calls=0,prompts=0;const response=await privacyFetch('/api/audio',{}, {owner:'a',fetcher:async()=>{calls++;return Response.json({error:'failed'},{status:503});},prompt:async()=>{prompts++;return true;}});assert.equal(response.status,503);assert.equal(calls,1);assert.equal(prompts,0);});
test('failed consent persistence never starts the AI request again',async()=>{let work=0;const response=await privacyFetch('/api/audio',{}, {owner:'a',prompt:async()=>true,fetcher:async(url,options)=>{if(url==='/api/auth/session')return Response.json({user:{id:'a'}});if(url==='/api/account/privacy')return options?.method?Response.json({error:'failed'},{status:500}):Response.json({revision:'2026-11-10',stateVersion:0,grants:{}});work++;return Response.json({code:'ai_consent_required',scope:'readingAI',revision:'2026-11-10'},{status:428});}});assert.equal(response.status,428);assert.equal(work,1);});
test('stale state conflict never replays or retries consent with stale sibling grants',async()=>{let work=0,writes=0;const r=await privacyFetch('/api/audio',{}, {owner:'a',prompt:async()=>true,fetcher:async(url,options)=>{if(url==='/api/auth/session')return Response.json({user:{id:'a'}});if(url==='/api/account/privacy'){if(options?.method){writes++;assert.equal(JSON.parse(options.body).stateVersion,0);return Response.json({code:'privacy_state_conflict'},{status:409});}return Response.json({revision:'2026-11-10',stateVersion:0,grants:{speech:false,readingAI:true,transcription:false}});}work++;return Response.json({code:'ai_consent_required',scope:'speech',revision:'2026-11-10'},{status:428});}});assert.equal(r.status,428);assert.equal(work,1);assert.equal(writes,1);});
test('already granted current scope replays without a full grant write',async()=>{let work=0;const r=await privacyFetch('/api/audio',{}, {owner:'a',prompt:async()=>assert.fail('no extra prompt'),fetcher:async(url,options)=>{if(url==='/api/auth/session')return Response.json({user:{id:'a'}});if(url==='/api/account/privacy'){assert.equal(options?.method,undefined);return Response.json({revision:'2026-11-10',stateVersion:2,grants:{speech:true,readingAI:false,transcription:false}});}return ++work===1?Response.json({code:'ai_consent_required',scope:'speech',revision:'2026-11-10'},{status:428}):Response.json({ok:true});}});assert.equal(r.status,200);assert.equal(work,2);});

test('the browser saves reading records separately and disables the choice when Reading AI is off',async()=>{
 const {document,window}=parseHTML('<html><body><main></main></body></html>');
 let state={revision:'2026-11-10',stateVersion:0,grants:{readingAI:true,speech:true,transcription:false},readingRecords:false};
 const writes=[];
 const settings=mountAccountPrivacy({root:document.querySelector('main'),document,getSession:()=>({user:{id:'owner'}}),
  api:async(_path,value)=>{if(value){writes.push(value);state={...state,...value,stateVersion:state.stateVersion+1};}return state;}});
 settings.update();
 await new Promise(resolve=>setImmediate(resolve));
 const readingRecords=document.querySelector('#account-privacy-readingRecords'),readingAI=document.querySelector('#account-privacy-readingAI');
 assert.equal(readingRecords.checked,false);
 readingRecords.checked=true;readingRecords.dispatchEvent(new window.Event('change'));
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(writes[0].readingRecords,true);assert.equal(writes[0].grants.speech,true);
 readingAI.checked=false;readingAI.dispatchEvent(new window.Event('change'));
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(writes[1].readingRecords,false);assert.equal(readingRecords.disabled,true);
});

test('registered readers see an off-by-default Langfuse switch only when available',async()=>{
 const {AGENT_TRACE_DISCLOSURE}=await import('../app/privacy-contract.mjs');
 const {document,window}=parseHTML('<html><body><main></main></body></html>');
 let state={revision:'2026-11-10',stateVersion:0,grants:{readingAI:true,speech:false,transcription:false}};
 const writes=[];
 const settings=mountAccountPrivacy({root:document.querySelector('main'),document,getSession:()=>({user:{id:'reader'}}),
  api:async(_path,value)=>{if(value){writes.push(value);state={...state,...value,stateVersion:state.stateVersion+1};}return state;}});
 settings.update();
 await new Promise(resolve=>setImmediate(resolve));
 const trace=document.querySelector('#account-privacy-agentTraceContent');
 assert.ok(trace.closest('[hidden]'));
 state={...state,agentTraceContent:false,agentTraceDisclosure:AGENT_TRACE_DISCLOSURE};
 await settings.refresh();
 assert.equal(trace.closest('[hidden]'),null);
 assert.equal(trace.checked,false);
 trace.checked=true;
 trace.dispatchEvent(new window.Event('change'));
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(writes.at(-1).agentTraceDisclosure,AGENT_TRACE_DISCLOSURE);
 assert.equal(writes.at(-1).agentTraceContent,true);
 assert.equal(writes.at(-1).grants.readingAI,true);
});

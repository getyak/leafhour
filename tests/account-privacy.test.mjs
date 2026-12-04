import test from 'node:test';
import assert from 'node:assert/strict';
import {createAccountPrivacy,AI_PRIVACY_REVISION,aiRequestScopes,privacyErrorDetails} from '../server/account-privacy.mjs';
import {withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {VOLCENGINE_SPEECH_DISCLOSURE} from '../app/privacy-contract.mjs';
const fixture=()=>{const rows=new Map();return {rows,read:async(k,d)=>structuredClone(rows.get(k)??d),mutate:async(k,d,fn)=>{const row=structuredClone(rows.get(k)??d),out=await fn(row);rows.set(k,row);return out;}};};
const user={id:'alice'},grants={readingAI:true,speech:false,transcription:false};
test('enabling Volcengine refreshes only the speech disclosure and rejects undisclosed grants',async()=>{
 const store=fixture(),legacy=createAccountPrivacy({store});
 const allowed={...grants,speech:true,transcription:true};
 await legacy.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:0,grants:allowed});
 const active=createAccountPrivacy({store,volcengineSpeech:true});
 const current=await active.view(user);
 assert.deepEqual(current.grants,{...allowed,speech:false});
 assert.equal(current.speechDisclosure,VOLCENGINE_SPEECH_DISCLOSURE);
 await assert.rejects(active.assert(user,'speech'),{code:'ai_consent_required'});
 await assert.rejects(active.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:1,grants:allowed}),{status:409});
 await active.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:1,grants:allowed,speechDisclosure:current.speechDisclosure});
 await active.assert(user,'speech');
 // A legacy client may retain or revoke consent. It cannot re-grant after revocation.
 await active.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:2,grants:allowed});
 await active.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:3,grants:{...allowed,speech:false}});
 await assert.rejects(active.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:4,grants:allowed}),{status:409});
 assert.deepEqual((await active.view(user)).grants,{...allowed,speech:false});
});
test('AI consent is current-version owner scoped and each grant stays independent',async()=>{
 const store=fixture(),p=createAccountPrivacy({store});
 assert.deepEqual((await p.view(user)).grants,{readingAI:false,speech:false,transcription:false});assert.equal(store.rows.size,0);
 await assert.rejects(p.assert(user,'readingAI'),e=>e.status===428&&e.code==='ai_consent_required');
 await assert.rejects(p.save(user,{revision:'old',stateVersion:0,grants}),e=>e.status===409);
 await assert.rejects(p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants:{...grants,speech:'yes'}}),e=>e.status===400);
 await assert.rejects(p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants,ownerId:'bob'}),e=>e.status===400);
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants});await p.assert(user,'readingAI');
 await assert.rejects(p.assert(user,'speech'),e=>e.status===428);await assert.rejects(p.assert({id:'bob'},'readingAI'),e=>e.status===428);
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants:{...grants,readingAI:false}});await assert.rejects(p.assert(user,'readingAI'),e=>e.status===428);
 await assert.rejects(p.view(null),e=>e.status===401);
});
test('dispatch checks again after revoke and after a persisted deletion request',async()=>{
 const store=fixture();let pending=null,calls=0;
 const p=createAccountPrivacy({store,deletion:{view:async()=>pending}}),generate=p.guard(async()=>++calls,'readingAI');
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants});
 assert.equal(await withBackendExecutionAuthority(user,async()=>true,()=>generate({})),1);
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants:{...grants,readingAI:false}});
 await assert.rejects(withBackendExecutionAuthority(user,async()=>true,()=>generate({})),e=>e.code==='ai_consent_required');
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:(await p.view(user)).stateVersion,grants});pending={status:'requested'};
 await assert.rejects(withBackendExecutionAuthority(user,async()=>true,()=>generate({})),e=>e.code==='account_deletion_pending');
 assert.equal(calls,1);await assert.rejects(generate({user:{id:'alice'}}),e=>e.status===401);
});
test('AI route gate covers automatic work without blocking recovery, reading or exports',()=>{
 for(const p of ['/api/library/chat','/api/library/local-chat','/api/library/books/book/chat','/api/library/books/book/translate','/api/library/books/book/companion/messages','/api/library/notebook-workspace/analyze','/api/library/books/book/introduction','/api/library/book-feed/turn'])assert.deepEqual(aiRequestScopes('POST',p,{}),['readingAI'],p);
 assert.deepEqual(aiRequestScopes('POST','/api/library/reading-guide',{action:'ensure'}),['readingAI']);assert.deepEqual(aiRequestScopes('POST','/api/library/reading-guide',{action:'view'}),[]);
 assert.deepEqual(aiRequestScopes('POST','/api/library/chat-voice/00000000-0000-4000-8000-000000000001/transcription',{}),['transcription']);
 assert.deepEqual(aiRequestScopes('POST','/api/library/books/book/audio/sessions',{}),['speech']);assert.deepEqual(aiRequestScopes('POST','/api/library/books/book/audio/dialogues',{}),['readingAI']);
 for(const p of ['/api/library/books/book/chat/turn/cancel','/api/library/books/book/audio/editions/jobs/id/reconcile','/api/library/books/book/audio/position','/api/library/books/book/progress','/api/library/chat-voice/id/start'])assert.deepEqual(aiRequestScopes('POST',p,{}),[],p);
 assert.deepEqual(aiRequestScopes('GET','/api/library/books/book/chat',{}),[]);
});
test('only closed privacy error fields reach clients',()=>{
 assert.deepEqual(privacyErrorDetails({code:'ai_consent_required',scope:'speech',revision:AI_PRIVACY_REVISION,secret:'x'}),{code:'ai_consent_required',scope:'speech',revision:AI_PRIVACY_REVISION});assert.deepEqual(privacyErrorDetails({code:'secret'}),{});
});
test('stale device cannot restore another device’s revoked permission',async()=>{
 const p=createAccountPrivacy({store:fixture()});
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:0,grants});
 const old=await p.view(user);assert.equal(old.stateVersion,1);
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:1,grants:{...grants,readingAI:false}});
 await assert.rejects(p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:old.stateVersion,grants:{...old.grants,speech:true}}),e=>e.status===409);
 assert.deepEqual((await p.view(user)).grants,{readingAI:false,speech:false,transcription:false});
});
test('queued executor authority rechecks current consent when dispatch occurs later',async()=>{
 const {executionAuthority}=await import('../packages/domain/execution-authority.mjs');const p=createAccountPrivacy({store:fixture()});
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:0,grants});let queuedAuthority;
 const enqueue=p.guard(async()=>{queuedAuthority=executionAuthority();return 'queued';},'readingAI');
 await withBackendExecutionAuthority(user,async()=>true,()=>enqueue());
 await p.save(user,{revision:AI_PRIVACY_REVISION,stateVersion:1,grants:{...grants,readingAI:false}});
 await assert.rejects(queuedAuthority.authorize(),e=>e.code==='ai_consent_required');
});

test('Langfuse content requires its own current consent for each account and can be withdrawn',async()=>{
 let now=Date.parse('2026-12-04T00:00:00Z');
 const p=createAccountPrivacy({store:fixture(),clock:()=>now,agentTraceContentAvailable:true});
 const state=await p.view(user);
 const grant={revision:state.revision,grants,stateVersion:state.stateVersion};
 assert.equal(state.agentTraceContent,false);
 assert.equal(await p.agentTracePermit(user,now),null);
 await assert.rejects(p.save(user,{...grant,agentTraceContent:true}),{status:409});
 await p.save(user,{...grant,agentTraceContent:true,agentTraceDisclosure:state.agentTraceDisclosure});
 assert.equal(await p.agentTracePermit(user,now-1),null);
 assert.equal(await p.agentTracePermit(user,now),null);
 const permit=await p.agentTracePermit(user,++now);
 assert.equal(await permit(),true);
 assert.equal(await p.agentTracePermit({id:'other'},now),null);
 await p.save(user,{revision:state.revision,grants,stateVersion:1,agentTraceContent:false});
 assert.equal(await permit(),false);
 assert.equal(await p.agentTracePermit(user,++now),null);
});

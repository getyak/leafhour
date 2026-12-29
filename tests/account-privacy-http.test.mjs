import test from 'node:test';import assert from 'node:assert/strict';import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';import {createServer} from 'node:http';
import {createPortal} from '../server/portal.mjs';import {createHostedHandler} from '../api/[...path].js';import {authFixture} from './auth-fixture.mjs';import {createHostedAuth} from '../deploy/hosted-auth.mjs';
test('hosted consent/deletion endpoints bind writes to the signed-in owner and block AI before invocation',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'privacy-http-')),fixture=authFixture(),store=fixture.store(),auth=createHostedAuth({...fixture,store});let calls=0;
 const portal=await createPortal({dataDir:dir,publicOrigin:fixture.env.READER_PUBLIC_ORIGIN,dataStore:store,authService:auth,catalogDir:null,translator:null,chatGenerator:null,companionGenerator:null,readingGuideGenerator:async()=>{calls++;throw Error('synthetic');},env:fixture.env});
 const handler=createHostedHandler({env:fixture.env,storeFactory:()=>store,authFactory:()=>auth,portalFactory:async()=>portal});const server=createServer((req,res)=>void handler(req,res));await new Promise(r=>server.listen(0,'127.0.0.1',r));
 t.after(async()=>{await portal.chat.close();server.closeAllConnections();await new Promise(r=>server.close(r));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port,session=await auth.signInPassword(fixture.user.email,'synthetic-password'),headers={Cookie:'marginalia_session='+session.token,Origin:fixture.env.READER_PUBLIC_ORIGIN,'X-Reader-Owner':fixture.user.id,'Content-Type':'application/json'};
 const call=(route,body,extra={})=>fetch(base+route,{headers:{...headers,...extra},...(body===undefined?{}:{method:'POST',body:JSON.stringify(body)})});
 let r=await call('/api/account/privacy');assert.equal(r.status,200);assert.equal((await r.json()).grants.readingAI,false);
 assert.equal((await call('/api/account/privacy',{revision:'2026-11-10',stateVersion:0,grants:{readingAI:true,speech:false,transcription:false}},{'X-Reader-Owner':'other'})).status,409);
 r=await call('/api/library/reading-guide',{bookId:'book',action:'ensure'});assert.equal(r.status,428);const error=await r.json();assert.equal(error.code,'ai_consent_required');assert.equal(error.scope,'readingAI');assert.equal(calls,0);
 r=await call('/api/account/privacy',{revision:'2026-11-10',stateVersion:0,grants:{readingAI:true,speech:false,transcription:false}});assert.equal(r.status,200);
 r=await call('/api/account/deletion',{confirm:true});assert.equal(r.status,202);const receipt=await r.json();assert.equal(receipt.status,'requested');assert.equal(Date.parse(receipt.completeBy)-Date.parse(receipt.requestedAt),30*86400000);assert.equal(receipt.ownerId,undefined);
 r=await call('/api/account/deletion',{confirm:true});assert.deepEqual(await r.json(),receipt);
 r=await call('/api/library/chat',{id:'x',question:'x'});assert.equal(r.status,403);assert.equal((await r.json()).code,'account_deletion_pending');assert.equal(calls,0);
 assert.equal((await call('/api/account/export/manifest')).status,200);
 assert.equal((await call('/api/account/privacy',undefined,{Cookie:'','X-Reader-Owner':''})).status,401);
 assert.equal((await call('/api/account/privacy',{revision:'2026-11-10',stateVersion:0,grants:{readingAI:false,speech:false,transcription:false}},{'X-Reader-Owner':''})).status,409);
});

test('signed-in host only supplies reading log tools after a distinct opt-in and fences revocation',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'reading-records-http-')),fixture=authFixture(),blobs=new Map();
 const store={...fixture.store(),putBlob:async(key,bytes)=>{blobs.set(key,Buffer.from(bytes));},blob:async key=>blobs.get(key)};
 const auth=createHostedAuth({...fixture,store});
 const toolCalls=[];
 let revokeDuringAnswer;
 const generator=async job=>{
  const available=job.tools.definitions.map(item=>item.name);
  assert.ok(!job.history.some(message=>message.content==='private answer from records'));
  assert.ok(!JSON.stringify(job.history).includes('private reflection'));
  if(job.text==='/remember private reflection'){
   const receipt=await job.tools.execute('reader_save_reflection',{bookId:book.bookId,contentVersion:book.contentVersion,text:'private reflection'});
   assert.equal(receipt.origin,'agent');
   return {kind:'conversation',summary:'private reflection written'};
  }
  if(job.text==='/recall my earlier view'){
   assert.ok(!available.includes('reader_save_reflection'));
   const result=await job.tools.execute('reader_recall_shelf',{query:'private reflection'});
   assert.equal(result.results[0].text,'private reflection');
   return {kind:'conversation',summary:'private reflection found'};
  }
  assert.ok(!available.includes('reader_recall_shelf'));
  if(job.text==='read with permission'||job.text==='revoke during answer'){
   assert.ok(available.includes('reader_list_reading_history'));
   assert.equal((await job.tools.execute('reader_get_reading_stats',{ownerId:'other'})).error.code,'INVALID_ARGUMENTS');
   const result=await job.tools.execute('reader_list_reading_history',{period:'today'});
   assert.equal(result.timeZone,'Asia/Singapore');
   assert.equal(result.books.length,1);
   assert.equal(result.books[0].evidence[0],'saved_position');
   assert.equal((await job.tools.execute('reader_search_web',{query:'private-title'})).error.code,'SCOPE_DENIED');
   toolCalls.push(result);
   if(job.text==='revoke during answer')await revokeDuringAnswer();
   return {kind:'conversation',summary:'private answer from records'};
  }
  assert.ok(!available.includes('reader_list_reading_history'));
  assert.equal((await job.tools.execute('reader_list_reading_history',{})).error.code,'SCOPE_DENIED');
  return {kind:'conversation',summary:'no permission'};
 };
 const portal=await createPortal({dataDir:dir,publicOrigin:fixture.env.READER_PUBLIC_ORIGIN,dataStore:store,authService:auth,catalogDir:null,translator:null,chatGenerator:generator,companionGenerator:null,env:fixture.env});
 const handler=createHostedHandler({env:fixture.env,storeFactory:()=>store,authFactory:()=>auth,portalFactory:async()=>portal});const server=createServer((req,res)=>void handler(req,res));
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 t.after(async()=>{await portal.chat.close();server.closeAllConnections();await new Promise(r=>server.close(r));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port,session=await auth.signInPassword(fixture.user.email,'synthetic-password');
 const headers={Cookie:'marginalia_session='+session.token,Origin:fixture.env.READER_PUBLIC_ORIGIN,'X-Reader-Owner':fixture.user.id,'Content-Type':'application/json','X-Leafhour-Time-Zone':'Asia/Singapore'};
 const post=(route,body,more={})=>fetch(base+route,{method:'POST',body:JSON.stringify(body),headers:{...headers,...more}});
 const chat=async(id,text)=>{const response=await post('/api/library/chat',{id,text});assert.equal(response.status,200);return response.json();};
 const grants={readingAI:true,speech:false,transcription:false};
 const save=async(stateVersion,choice,more)=>post('/api/account/privacy',{revision:'2026-11-10',stateVersion,grants,...choice},more);
 const book=await portal.library.importDocument(session.user,{filename:'synthetic-title.txt',bytes:Buffer.from('A document for account authorization only.')});
 await portal.library.saveProgress(session.user,book.bookId,{chapterId:book.chapters[0].id,passageId:book.sections[0].paragraphs[0].id,mode:'en',variant:'literal',offset:0});
 assert.equal((await (await save(0,{})).json()).readingRecords,false);
 assert.equal((await chat('without-scope','permission off')).answer.summary,'no permission');
 assert.equal((await save(1,{readingRecords:true},{'X-Reader-Owner':'other'})).status,409);
 assert.equal((await (await save(1,{readingRecords:true})).json()).readingRecords,true);
 const recorded=await chat('save-reflection','/remember private reflection');
 assert.equal(recorded.status,'completed');
 assert.equal(recorded.readingRecordsUsed,true);
 const found=await chat('find-reflection','/recall my earlier view');
 assert.equal(found.answer.summary,'private reflection found');
 assert.equal(found.readingRecordsUsed,true);
 assert.ok(!JSON.stringify(found.activity).includes('private reflection'));
 const result=await chat('read-records','read with permission');
 assert.equal(result.status,'completed');
 assert.ok(result.activity.some(row=>row.recordSource==='reading_history'&&row.recordSourceUrl.startsWith('/library?workspace=calendar')));
 assert.equal(result.readingRecordsUsed,true);
 revokeDuringAnswer=async()=>{assert.equal((await (await save(2,{readingRecords:false})).json()).readingRecords,false);};
 const revoked=await chat('fenced-records','revoke during answer');
 assert.equal(revoked.status,'failed');assert.equal(revoked.answer,null);
 assert.equal((await chat('after-records','permission off')).answer.summary,'no permission');
 assert.equal(toolCalls.length,2);
});

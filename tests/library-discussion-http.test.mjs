import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createHostedHandler} from '../api/[...path].js';
import {createHostedAuth} from '../deploy/hosted-auth.mjs';
import {createPortal} from '../server/portal.mjs';
import {authFixture} from './auth-fixture.mjs';

test('discussion uses the latest verified reading position and fences account permissions without writing a chat turn',async t=>{
  const dataDir=await mkdtemp(path.join(tmpdir(),'leafhour-discussion-http-'));
  const fixture=authFixture(),blobs=new Map(),contexts=[];
  const store={...fixture.store(),putBlob:async(key,bytes)=>{blobs.set(key,Buffer.from(bytes));},blob:async key=>blobs.get(key)};
  const auth=createHostedAuth({...fixture,store});
  let revoke;
  const questions=['What changes when the lamp goes out?','What does the empty street contribute to the opening?'];
  const portal=await createPortal({dataDir,publicOrigin:fixture.env.READER_PUBLIC_ORIGIN,dataStore:store,authService:auth,
    catalogDir:null,translator:null,chatGenerator:null,companionGenerator:null,env:fixture.env,
    discussionGenerator:async job=>{
      await job.authorizeDispatch();
      contexts.push(job.context);
      if(revoke)await revoke();
      return questions;
    }
  });
  const handler=createHostedHandler({env:fixture.env,storeFactory:()=>store,authFactory:()=>auth,portalFactory:async()=>portal});
  const server=createServer((req,res)=>void handler(req,res));
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{
    await portal.chat.close();
    server.closeAllConnections();
    await new Promise(resolve=>server.close(resolve));
    await rm(dataDir,{recursive:true,force:true});
  });

  const session=await auth.signInPassword(fixture.user.email,'synthetic-password'),user=session.user;
  const base='http://127.0.0.1:'+server.address().port;
  const headers={Cookie:'marginalia_session='+session.token,Origin:fixture.env.READER_PUBLIC_ORIGIN,
    'X-Reader-Owner':user.id,'Content-Type':'application/json'};
  const post=(route,body,more={})=>fetch(base+route,{method:'POST',body:JSON.stringify(body),headers:{...headers,...more}});
  const request=more=>post('/api/library/discussion',{language:'en',timeZone:'UTC'},more);
  const save=(stateVersion,readingRecords)=>post('/api/account/privacy',{revision:'2026-11-10',stateVersion,
    grants:{readingAI:true,speech:false,transcription:false},readingRecords});
  assert.equal((await request()).status,428);
  assert.equal((await request({'X-Reader-Owner':'different-owner'})).status,409);
  assert.equal((await save(0,false)).status,200);
  assert.deepEqual(await (await request()).json(),{context:null,questions:[]});
  assert.equal(contexts.length,0);
  assert.equal((await save(1,true)).status,200);

  const book=await portal.library.importDocument(user,{filename:'Lantern.txt',
    bytes:Buffer.from('The street was empty.\n\nThe lamp went out.\n\nAn unread future passage.')});
  const chapter=book.chapters[0];
  const anchor={chapterId:chapter.id,passageId:book.sections[0].paragraphs[1].id};
  const startedAt=new Date(Date.now()-120000).toISOString(),endedAt=new Date(Date.now()-60000).toISOString();
  await portal.library.saveReadingSession(user,book.bookId,{...anchor,id:'fixture-session',source:'reader_focus',
    bookId:book.bookId,contentVersion:book.contentVersion,status:'finished',sequence:1,startedAt,endedAt,
    timeZone:'UTC',start:anchor,end:anchor,segments:[{startedAt,endedAt}]});
  const first=await request();
  assert.equal(first.status,200);
  assert.match(first.headers.get('Cache-Control'),/no-store/);
  const receipt=await first.json();
  assert.equal(receipt.context.bookId,book.bookId);
  assert.deepEqual(receipt.questions,questions);
  assert.deepEqual(contexts[0].passages,['The street was empty.','The lamp went out.']);
  assert.deepEqual(contexts[0].recentReading,{sessionSeconds:60});
  assert.deepEqual(Object.keys(receipt.context).sort(),['bookId','chapter','readAt','title']);

  const next=await portal.library.importDocument(user,{filename:'Next.txt',bytes:Buffer.from('A new position on another book.')});
  await portal.library.saveProgress(user,next.bookId,{chapterId:next.chapters[0].id,
    passageId:next.sections[0].paragraphs[0].id,mode:'en',variant:'literal',offset:0});
  assert.equal((await (await request()).json()).context.bookId,next.bookId);
  assert.deepEqual(contexts[1].recentReading,{savedPosition:true});

  revoke=async()=>{assert.equal((await save(2,false)).status,200);};
  assert.equal((await request()).status,403);
  assert.equal(contexts.length,3);
  assert.deepEqual(await (await request()).json(),{context:null,questions:[]});
  const chat=await fetch(base+'/api/library/chat',{headers});
  assert.deepEqual((await chat.json()).turns,[]);
});

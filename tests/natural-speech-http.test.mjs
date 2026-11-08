import test from 'node:test';import assert from 'node:assert/strict';import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';import {createHash} from 'node:crypto';
import {createReaderServer} from '../server/server.mjs';import {createNaturalSpeechProvider} from '../server/natural-speech-provider.mjs';import {pcmWav} from './audio-fixture.mjs';
test('natural narration uses authenticated existing prepare/session/clip routes with exact source, digest and provider provenance',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'natural-http-')),env={QWEN_API_KEY:'fixture-natural'},bytes=pcmWav();let submitted=0;
 const provider=createNaturalSpeechProvider({env,fetcher:async(url,options)=>{if(options?.method==='POST'){submitted++;return Response.json({output:{audio:{url:'https://fixture.oss-cn-beijing.aliyuncs.com/sample.wav'}}});}return new Response(bytes);}});
 const server=await createReaderServer({recordsPath:path.join(dir,'records.json'),translator:null,sendCode:null,speechProvider:provider,dialogueGenerator:null,env});await new Promise(r=>server.listen(0,'127.0.0.1',r));
 t.after(async()=>{await new Promise(r=>server.close(r));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port,identity=await server.portal.auth.localSession(),headers={Cookie:'marginalia_session='+identity.token,'X-Reader-Owner':identity.user.id,Origin:base,'Content-Type':'application/json'},book=await server.portal.library.getBook(identity.user,'gutenberg-alice'),p=book.sections[0].paragraphs[0],root=base+'/api/library/books/'+book.bookId+'/audio/';
 const input={chapterId:book.sections[0].chapterId,contentVersion:book.contentVersion,language:'en',voice:'natural-qwen',nativePlainText:false,parts:[{passageId:p.id,start:0,end:8}],idempotencyKey:'natural-http'};
 const post=(action,payload=input,h=headers)=>fetch(root+action,{method:'POST',headers:h,body:JSON.stringify(payload)});
 const capabilities=await(await fetch(root+'capabilities',{headers})).json();assert.deepEqual(capabilities.naturalVoices.map(v=>v.id),['natural-auto','natural-qwen']);
 assert.equal((await post('sessions',input,{'Content-Type':'application/json',Origin:base})).status,401);
 assert.equal((await post('sessions',input,{...headers,'X-Reader-Owner':'other'})).status,409);
 assert.equal((await post('sessions',{...input,contentVersion:'stale'})).status,409);
 assert.equal((await post('sessions',{...input,mode:'ai-response',text:'arbitrary'})).status,400);assert.equal(submitted,0);
 const prepared=await(await post('prepare')).json();assert.equal(prepared.clips[0].text,p.original.slice(0,8));
 let session=await(await post('sessions')).json();for(let n=0;n<80&&session.status==='generating';n++){await new Promise(r=>setTimeout(r,10));session=await(await fetch(root+'sessions/'+session.id,{headers})).json();}
 assert.equal(session.status,'ready');assert.equal(session.clips[0].text,prepared.clips[0].text);assert.equal(session.clips[0].voice,'natural-qwen');assert.equal(session.clips[0].provider,'qwen');assert.equal(session.clips[0].model,'qwen3-tts-flash');assert.equal(session.clips[0].sha256,createHash('sha256').update(bytes).digest('hex'));
 assert.equal((await fetch(root+'clips/'+session.clips[0].id)).status,401);const response=await fetch(root+'clips/'+session.clips[0].id,{headers});assert.deepEqual(Buffer.from(await response.arrayBuffer()),bytes);assert.match(response.headers.get('cache-control'),/private/);assert.equal(submitted,1);
 await post('requests/cancelled-natural/cancel',{});assert.equal((await(await post('sessions',{...input,idempotencyKey:'cancelled-natural'})).json()).status,'cancelled');assert.equal(submitted,1);
 const exported=await(await fetch(root+'export?audio=1',{headers})).json();assert.equal(exported.sessions[0].clips[0].sha256,session.clips[0].sha256);assert.equal((await post('validate',exported)).status,200);
});
test('default portal speech provider advertises configured natural voices without Gemini credentials',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'natural-default-'));const {createPortal}=await import('../server/portal.mjs');const portal=await createPortal({dataDir:dir,env:{MINIMAX_API_KEY:'fixture-minimax'},dialogueGenerator:null,guideGenerator:null});
 t.after(async()=>{await portal.audio.close();await rm(dir,{recursive:true,force:true});});const capabilities=portal.audio.capabilities();assert.equal(capabilities.speechAvailable,true);assert.equal(capabilities.naturalVoices[1].provider,'minimax');
});

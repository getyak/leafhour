import test from 'node:test';import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {createReaderServer} from '../server/server.mjs';import {pcmWav} from './audio-fixture.mjs';
test('web/native book edition routes share authenticated persisted audio and first-chapter preferences',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-http-'));let calls=0;
 const provider={available:true,provider:'fixture',model:'book-model',voice:'book-voice',configFingerprint:'fixed-book-config',synthesize:async()=>{calls++;return {bytes:pcmWav(),mimeType:'audio/wav'};}};
 const server=await createReaderServer({recordsPath:path.join(dir,'records.json'),translator:null,sendCode:null,bookAudioProvider:provider,env:{}});
 await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(async()=>{await server.portal.ingestionRunner.close();await new Promise(r=>server.close(r));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port,session=await server.portal.auth.localSession();
 const headers={Cookie:'marginalia_session='+session.token,'X-Reader-Owner':session.user.id,Origin:base,'Content-Type':'application/json'};
 const book=await server.portal.library.getBook(session.user,'gutenberg-alice'),root=base+'/api/library/books/'+book.bookId+'/audio/';
 const cap=await(await fetch(root+'capabilities')).json();assert.equal(cap.bookAudio.available,true);
 const preference=base+'/api/account/book-audio-preferences';assert.equal((await fetch(preference)).status,401);
 assert.deepEqual(await(await fetch(preference,{headers})).json(),{autoPrepareFirstChapter:false});
 assert.equal((await fetch(preference,{method:'POST',headers:{...headers,'X-Reader-Owner':'other'},body:JSON.stringify({autoPrepareFirstChapter:true})})).status,409);
 assert.deepEqual(await(await fetch(preference,{method:'POST',headers,body:JSON.stringify({autoPrepareFirstChapter:true})})).json(),{autoPrepareFirstChapter:true});
 const input={contentVersion:book.contentVersion,chapterId:'ch01',variant:'original',scope:'window',idempotencyKey:'http-standard'};
 assert.equal((await fetch(root+'editions/prepare',{method:'POST',headers:{Origin:base,'Content-Type':'application/json'},body:JSON.stringify(input)})).status,401);
 let job=await(await fetch(root+'editions/prepare',{method:'POST',headers,body:JSON.stringify(input)})).json();
 for(let n=0;n<30&&job.status!=='ready';n++){await server.portal.bookAudio.tick();job=await(await fetch(root+'editions/jobs/'+job.id,{headers})).json();}
 assert.equal(job.status,'ready');const count=calls,clipPath=root+'editions/'+job.editionId+'/clips/'+job.clips[0].id;
 assert.equal((await fetch(clipPath)).status,401);const clip=await fetch(clipPath,{headers});assert.equal(clip.status,200);assert.deepEqual(Buffer.from(await clip.arrayBuffer()),pcmWav());
 const replay=await(await fetch(root+'editions/prepare',{method:'POST',headers,body:JSON.stringify({...input,idempotencyKey:'second-playback'})})).json();assert.equal(replay.status,'ready');assert.equal(calls,count);
 const receipt=await(await fetch(root+'editions/requests/late-request/cancel',{method:'POST',headers,body:'{}'})).json();assert.deepEqual(receipt,{status:'cancelled',idempotencyKey:'late-request'});
});

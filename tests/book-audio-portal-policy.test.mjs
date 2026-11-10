import test from 'node:test';import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {createPortal} from '../server/portal.mjs';import {pcmWav} from './audio-fixture.mjs';
test('a public host without durable audio storage cannot fall back to paid local generation',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-disabled-'));const provider={available:true,model:'fixture',voice:'fixture',synthesize:async()=>{throw Error('must not generate');}};
 const portal=await createPortal({dataDir:dir,publicOrigin:'https://reader.example',allowLocal:false,bookAudioProvider:provider,env:{},sendCode:null,translator:null,chatGenerator:null,companionGenerator:null});
 t.after(async()=>{await portal.ingestionRunner.close();await portal.chat.close();await rm(dir,{recursive:true,force:true});});assert.equal(portal.bookAudio,null);
});
test('beta statistics do not disable book edition safety quotas on the real portal path',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-beta-'));let calls=0;
 const provider={available:true,provider:'fixture',model:'fixture',voice:'fixture',configFingerprint:'fixture',synthesize:async()=>{calls++;return {bytes:pcmWav(),mimeType:'audio/wav'};}};
 const portal=await createPortal({dataDir:dir,bookAudioProvider:provider,env:{},sendCode:null,translator:null,chatGenerator:null,companionGenerator:null});
 t.after(async()=>{await portal.ingestionRunner.close();await portal.chat.close();await rm(dir,{recursive:true,force:true});});
 const owner={id:'policy-fixture'},book=await portal.library.importDocument(owner,{filename:'private-policy.txt',bytes:Buffer.from(Array.from({length:31},(_,i)=>'Private synthetic paragraph '+i+'.').join('\n\n'))});let job=await portal.bookAudio.prepare(owner,book.bookId,{contentVersion:book.contentVersion,chapterId:'ch01',scope:'chapter',variant:'original',idempotencyKey:'full-first-chapter'});
 for(let n=0;n<30&&calls<=20&&job.status!=='queued';n++){await portal.bookAudio.tick({owner,bookId:book.bookId,jobId:job.id});job=await portal.bookAudio.getJob(owner,book.bookId,job.id);}
 assert.equal(calls,20);assert.equal(job.status,'queued');assert.ok(job.retryAt>Date.now());
});

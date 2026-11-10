import test from 'node:test';import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';import {createReaderChatService} from '../server/reader-chat.mjs';
import {createLibraryPortability} from '../server/library-portability.mjs';import {createIngestionStorage} from '../server/ingestion-storage.mjs';
import {createBookAudioService} from '../server/book-audio-service.mjs';import {createBookAudioStorage} from '../server/book-audio-storage.mjs';import {pcmWav} from './audio-fixture.mjs';
test('an explicit audio backup carries paid audio to a new owner and instance without generation',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-library-portable-')),services=[];t.after(async()=>{await Promise.all(services.map(s=>s.close()));await rm(dir,{recursive:true,force:true});});
 const make=async(name,available)=>{const dataDir=path.join(dir,name),library=await createLibraryService({dataDir,catalogDir:null}),chat=await createReaderChatService({library,dataDir,generator:null});services.push(chat);let calls=0;
  const audio=createBookAudioService({store:createBookAudioStorage({dataDir:path.join(dataDir,'audio')}),getBook:library.getBook,provider:{available,provider:'fixture',model:'fixture',voice:'fixture',configFingerprint:'fixture',synthesize:async()=>{calls++;assert.equal(available,true);return {bytes:pcmWav(),mimeType:'audio/wav'};}}});
  return {library,audio,portability:createLibraryPortability({library,chat,store:createIngestionStorage({dataDir:path.join(dataDir,'portability')}),getBookAudio:()=>audio}),calls:()=>calls};};
 const a=await make('source',true),owner={id:'portable-a'},other={id:'portable-b'},book=await a.library.importDocument(owner,{filename:'one.txt',bytes:Buffer.from('An exact private first chapter.')}),input={contentVersion:book.contentVersion,chapterId:book.chapters[0].id,variant:'original',scope:'chapter',idempotencyKey:'first'};
 let job=await a.audio.prepare(owner,book.bookId,input);for(let n=0;n<10&&job.status!=='ready';n++){await a.audio.tick({owner,bookId:book.bookId,jobId:job.id});job=await a.audio.getJob(owner,book.bookId,job.id);}assert.equal(job.status,'ready');
 const contentOnly=await a.portability.exportLibrary(owner);assert.equal(contentOnly.books[0].bookEditions,undefined);
 const backup=await a.portability.exportLibrary(owner,{includeAudio:true});assert.equal(backup.books[0].bookEditions.audio.length,1);
 const b=await make('target',false);await b.portability.restoreLibrary(other,backup);const restored=await b.audio.prepare(other,book.bookId,{...input,idempotencyKey:'restored'});assert.equal(restored.status,'ready');assert.equal(b.calls(),0);
 const bad=structuredClone(backup);bad.books[0].bookEditions.audio[0].sha256='0'.repeat(64);const c=await make('reject',false);await assert.rejects(c.portability.restoreLibrary(other,bad));assert.equal((await c.library.list(other)).length,0);
});

test('default content backup never reads audio and restores in a text-only instance',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-content-only-')),services=[];t.after(async()=>{await Promise.all(services.map(s=>s.close()));await rm(dir,{recursive:true,force:true});});
 const make=async(name,audio)=>{const dataDir=path.join(dir,name),library=await createLibraryService({dataDir,catalogDir:null}),chat=await createReaderChatService({library,dataDir,generator:null});services.push(chat);return {library,portability:createLibraryPortability({library,chat,store:createIngestionStorage({dataDir:path.join(dataDir,'portability')}),getBookAudio:()=>audio})};};
 const owner={id:'one'},target={id:'two'},source=await make('source',{exportBook:async()=>{throw Error('Audio bytes must not be read during content backup');}});
 const book=await source.library.importDocument(owner,{filename:'text.txt',bytes:Buffer.from('Content remains portable without audio.')});
 const backup=await source.portability.exportLibrary(owner);assert.equal(backup.books[0].bookEditions,undefined);
 const part=await source.portability.exportPart(owner,book.bookId);assert.equal(JSON.parse(Buffer.from(part.data,'base64')).bookEditions,undefined);
 const textOnly=await make('target',null);await textOnly.portability.restoreLibrary(target,backup);assert.equal((await textOnly.library.list(target)).length,1);
});

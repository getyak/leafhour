import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {createBookAudioImports} from '../server/book-audio-imports.mjs';

const owner={id:'outbox-owner'},input={filename:'new.txt',bytes:Buffer.from('A readable first chapter.\n\nAnother paragraph.')};
async function directory(t){const dir=await mkdtemp(path.join(tmpdir(),'leafhour-audio-outbox-'));t.after(()=>rm(dir,{recursive:true,force:true}));return dir;}
test('visible first import atomically keeps its captured intent when durable enqueue fails and a later authorized open repairs it',async t=>{
 const dir=await directory(t);let now=1000,calls=0,fail=true;const args={dataDir:dir,catalogDir:null,bookAudioImportClock:()=>now,captureBookAudioImport:async(_owner,book)=>({eligible:true,chapterId:book.chapters[0].id}),onBookImported:async(user,intent)=>{calls++;assert.equal(user.id,owner.id);assert.equal(intent.consentCaptured,true);if(fail)throw Error('queue temporarily unavailable');return {queued:true,id:intent.id};}};
 const first=await createLibraryService(args),book=await first.importDocument(owner,input);assert.equal(calls,1);assert.equal(book.sections[0].paragraphs[0].original,'A readable first chapter.');fail=false;now=62000;const restored=await createLibraryService(args);await restored.getBook(owner,book.bookId);assert.equal(calls,2);await restored.getBook(owner,book.bookId);assert.equal(calls,2);
});
test('enabling consent later does not arm existing unmarked books and new shelf markers stay private',async t=>{
 const dir=await directory(t);let allowed=false,calls=0;const library=await createLibraryService({dataDir:dir,catalogDir:null,captureBookAudioImport:async(_owner,book)=>({eligible:allowed,chapterId:book.chapters[0].id}),onBookImported:async(_owner,intent)=>{calls++;return {queued:true,id:intent.id};}}),book=await library.importDocument(owner,input);allowed=true;await library.list(owner);await library.getBook(owner,book.bookId);await library.importDocument(owner,input);assert.equal(calls,0);assert.ok(!JSON.stringify(await library.list(owner)).includes('_bookAudioImport'));assert.ok(!JSON.stringify(await library.getBook(owner,book.bookId)).includes('_bookAudioImport'));
});
test('a source publication survives process loss before the callback and list repairs at most two captured intents',async t=>{
 const dir=await directory(t);const captureBookAudioImport=async(_owner,book)=>({eligible:true,chapterId:book.chapters[0].id}),first=await createLibraryService({dataDir:dir,catalogDir:null,captureBookAudioImport});for(let i=0;i<4;i++)await first.importDocument(owner,{filename:'book-'+i+'.txt',bytes:Buffer.from('First chapter '+i+'.')});let calls=0;const reopened=await createLibraryService({dataDir:dir,catalogDir:null,captureBookAudioImport,onBookImported:async(_owner,intent)=>{calls++;return {queued:true,id:intent.id};}});const rows=await reopened.list(owner);assert.equal(calls,2);assert.equal(rows.length,4);assert.ok(rows.every(row=>!Object.hasOwn(row,'_bookAudioImport')));await reopened.list(owner);assert.equal(calls,4);
});
test('a disabled-consent handoff clears only that captured intent and callback recursion does not repeat it',async t=>{
 const dir=await directory(t);let now=1000,calls=0,library;const args={dataDir:dir,catalogDir:null,bookAudioImportClock:()=>now,captureBookAudioImport:async(_owner,book)=>({eligible:true,chapterId:book.chapters[0].id}),onBookImported:async(user,intent)=>{calls++;await library.getBook(user,intent.bookId);return {queued:false,reason:'consent_disabled'};}};library=await createLibraryService(args);const book=await library.importDocument(owner,input);assert.equal(calls,1);now=100000;await library.getBook(owner,book.bookId);assert.equal(calls,1);
});
test('consent capture failure leaves text readable without inventing an armed intent',async t=>{
 const dir=await directory(t);let calls=0;const library=await createLibraryService({dataDir:dir,catalogDir:null,captureBookAudioImport:async()=>{throw Error('preferences unavailable');},onBookImported:async()=>{calls++;}}),book=await library.importDocument(owner,input);assert.equal(book.visibility,'private');await library.getBook(owner,book.bookId);await library.list(owner);assert.equal(calls,0);
});
test('the import bridge captures consent and accepts a bounded durable intent descriptor',async()=>{
 const rows=new Map(),store={read:async(k,d)=>structuredClone(rows.get(k)??d),mutate:async(k,d,fn)=>{const row=structuredClone(rows.get(k)??d),result=await fn(row);rows.set(k,row);return result;}},imports=createBookAudioImports({store,preferences:{get:async()=>({autoPrepareFirstChapter:true})},service:{prepare:async()=>{}},getBook:async()=>null}),book={bookId:'private-one',visibility:'private',contentVersion:'v1',chapters:[{id:'first'}]};assert.deepEqual(await imports.capture(owner,book),{eligible:true,chapterId:'first'});const original=await imports.enqueue(owner,book);assert.equal((await imports.enqueue(owner,{id:original.id,bookId:book.bookId,contentVersion:'v1',visibility:'private',chapterId:'first',consentCaptured:true})).id,original.id);assert.equal(rows.get('book-audio/imports/v1').jobs.length,1);
});

test('a stalled queue handoff cannot hold the readable import and remains repairable on the next open',async t=>{
 const dir=await directory(t);let now=1000,timeout;const captureBookAudioImport=async(_owner,book)=>({eligible:true,chapterId:book.chapters[0].id}),first=await createLibraryService({dataDir:dir,catalogDir:null,bookAudioImportClock:()=>now,bookAudioImportHandoffMs:20,captureBookAudioImport,onBookImported:async()=>new Promise(()=>{})});
 let book;try{book=await Promise.race([first.importDocument(owner,input),new Promise((_,reject)=>{timeout=setTimeout(()=>reject(Error('audio handoff blocked text')),5000);})]);}finally{clearTimeout(timeout);}assert.equal(book.sections[0].paragraphs[0].original,'A readable first chapter.');now=62000;let calls=0;const reopened=await createLibraryService({dataDir:dir,catalogDir:null,bookAudioImportClock:()=>now,captureBookAudioImport,onBookImported:async(_owner,intent)=>{calls++;return {queued:true,id:intent.id};}});await reopened.getBook(owner,book.bookId);assert.equal(calls,1);
});

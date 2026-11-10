import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createBookAudioStorage} from '../server/book-audio-storage.mjs';

test('independent local storage instances preserve leases through atomic JSON updates and blob restarts',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-book-audio-storage-'));t.after(()=>rm(dir,{recursive:true,force:true}));const a=createBookAudioStorage({dataDir:dir}),b=createBookAudioStorage({dataDir:dir});
 await Promise.all(Array.from({length:20},(_,n)=>(n%2?a:b).mutate('one-shared-asset',{count:0},row=>++row.count)));assert.equal((await a.read('one-shared-asset',{})).count,20);await a.putBlob('one-audio-blob',Buffer.from('preserved bytes'));assert.equal((await b.blob('one-audio-blob')).toString(),'preserved bytes');
});

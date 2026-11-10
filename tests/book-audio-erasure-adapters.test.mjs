import test from 'node:test';import assert from 'node:assert/strict';
import {mkdtemp,rm,readdir} from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {createLockedJsonStore} from '../server/locked-json-store.mjs';import {createHostedStore} from '../deploy/hosted-store.mjs';
test('local document erasure removes the private file while retaining per-key mutation locking',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-erase-'));t.after(()=>rm(dir,{recursive:true,force:true}));const store=createLockedJsonStore({dataDir:dir});
 await store.mutate('private-audio',{},r=>{r.text='Private words';});await store.deleteDocument('private-audio');await store.deleteDocument('private-audio');assert.deepEqual(await store.read('private-audio',{}),{});assert.deepEqual(await readdir(dir),[]);
});
test('hosted erasure targets exact authenticated document and blob keys',async()=>{
 const deleted=[];const store=createHostedStore({env:{SUPABASE_URL:'https://synthetic.invalid',SUPABASE_SECRET_KEY:'fixture'},fetcher:async(url,options={})=>{
  const p=new URL(url);if(options.method==='DELETE'){deleted.push({path:p.pathname,query:p.searchParams.get('key'),body:options.body?JSON.parse(options.body):null});return Response.json([]);}
  if(p.pathname==='/rest/v1/reader_documents')return Response.json([{value:{private:true},version:1}]);
  return new Response(Buffer.from('private audio'),{headers:{'Content-Type':'application/octet-stream'}});
 }});
 await store.deleteDocument('book-audio/accounts/private');await store.deleteBlob('book-audio/blobs/private');
 assert.equal(deleted[0].query,'eq.book-audio/accounts/private');assert.equal(deleted[1].path,'/storage/v1/object/reader-originals');assert.equal(deleted[1].body.prefixes.length,1);assert.match(deleted[1].body.prefixes[0],/^originals\/[a-f0-9]{64}$/);
});

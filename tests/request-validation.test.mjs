import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createReaderServer} from '../server/server.mjs';

// JSON.parse accepts null, scalars and arrays. Every route reads named fields,
// so those bodies must answer as malformed requests instead of crashing the
// handler into a 500 and a system-error report.
const invalidBodies=['null','[]','"text"','1','true'];

async function hosted(t){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-body-shape-'));
 const server=await createReaderServer({bookPath:path.join(dir,'absent.json'),recordsPath:path.join(dir,'records.json'),portalDataDir:path.join(dir,'portal'),allowLocal:false,publicOrigin:'https://reader.example',env:{},sendCode:null,translator:null,chatGenerator:null});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port;
 return {base,post:(route,body,contentType='application/json')=>fetch(base+route,{method:'POST',headers:{'Content-Type':contentType,Origin:'https://reader.example'},body})};
}

test('unauthenticated auth routes answer 400 for a JSON body that is not an object',async t=>{
 const {post}=await hosted(t);
 for(const body of invalidBodies){
  for(const route of ['/api/auth/code','/api/auth/verify','/api/auth/oauth','/api/auth/password','/api/auth/password/setup','/api/auth/local']){
   const response=await post(route,body);
   assert.equal(response.status,400,route+' with '+body);
   assert.equal((await response.json()).error,'请求格式不正确',route+' with '+body);
  }
 }
 // An object still reaches its own validation, so the guard rejects nothing real.
 const empty=await post('/api/auth/code','{}');
 assert.equal(empty.status,400);assert.equal((await empty.json()).messageId,'auth.error.emailInvalid');
});

test('the legacy single-book API answers 400 for a JSON body that is not an object',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-body-shape-legacy-'));
 const server=await createReaderServer({bookPath:path.join(dir,'absent.json'),recordsPath:path.join(dir,'records.json'),portalDataDir:path.join(dir,'portal'),env:{},sendCode:null,translator:null,chatGenerator:null});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port;
 for(const body of invalidBodies){
  for(const route of ['/api/highlights','/api/progress','/api/records/import']){
   const response=await fetch(base+route,{method:'POST',headers:{'Content-Type':'application/json',Origin:base},body});
   assert.equal(response.status,400,route+' with '+body);
   assert.equal((await response.json()).error,'记录包不是有效JSON',route+' with '+body);
  }
 }
});

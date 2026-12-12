import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createHostedHandler} from '../api/[...path].js';
import {createPortal} from '../server/portal.mjs';
import {createReaderServer} from '../server/server.mjs';
import {createLockedJsonStore} from '../server/locked-json-store.mjs';
import {createAccountDeletion} from '../server/account-deletion.mjs';
import {createShelfProjects} from '../server/shelf-projects.mjs';
import {authFixture} from './auth-fixture.mjs';

const route='/api/shelf-projects';
const alice={id:'synthetic-alice',email:'private@example.test'},bob={id:'synthetic-bob'};
const ids=['gutenberg-walden','gutenberg-alice'];
const input={title:'窗前的一小时',byline:'小叶',ids};
function service(store,publicBookIds=ids){
  return createShelfProjects({store,publicBookIds,accountDeletion:createAccountDeletion({store})});
}
async function temporary(t){
  const dir=await mkdtemp(path.join(tmpdir(),'leafhour-shelf-projects-'));
  t.after(()=>rm(dir,{force:true,recursive:true}));
  return dir;
}

test('projects accept only explicit public IDs and bounded Unicode text, never account data',async t=>{
  const dataDir=await temporary(t),store=createLockedJsonStore({dataDir});
  const catalog=Array.from({length:25},(_,i)=>'public-'+i);
  const shelf=service(store,catalog),title='📖'.repeat(64),byline='𠮷'.repeat(40);
  const selection={title,byline,ids:catalog.slice(0,24).reverse()};
  for(const invalid of [null,[],{...selection,title:'   '},{...selection,title:title+'a'},{...selection,byline:byline+'a'},
    {...selection,title:'\ud800'},{...selection,title:'a\nB'},{...selection,byline:'a\u202eB'},
    {...selection,ids:[]},{...selection,ids:catalog},{...selection,ids:[catalog[1],catalog[1]]},
    {...selection,ids:[catalog[0],'private']},{...selection,ids:[{}]},{...selection,ownerId:bob.id},
    {...selection,notes:[]},{...selection,revision:1},{...selection,revoke:true},{...selection,id:'x'}]){
    await assert.rejects(shelf.save(alice,invalid),{status:400});
  }
  for(const user of [null,{id:'guest'},{...alice,is_anonymous:true}]){
    await assert.rejects(shelf.list(user),{status:401});
    await assert.rejects(shelf.save(user,selection),{status:401});
  }
  assert.deepEqual(await shelf.list(alice),{projects:[]});
  const {project}=await shelf.save(alice,selection);
  assert.match(project.id,/^[a-zA-Z0-9_-]{22,64}$/);
  assert.deepEqual(project,{...selection,id:project.id,revision:1});
  assert.deepEqual(await service(createLockedJsonStore({dataDir}),catalog).get(project.id),{project:{...selection,id:project.id}});
  await assert.rejects(service(store,catalog.slice(1)).get(project.id),{status:404});
  assert.deepEqual(await shelf.save(alice,{id:project.id,revision:1,revoke:true}),{revoked:true});
  await assert.rejects(service(store,catalog).get(project.id),{status:404});
});

test('malformed labels are never projected and a failed write cannot acknowledge publication',async()=>{
  const fixture=authFixture(),store=fixture.store(),shelf=service(store);
  const {project}=await shelf.save(alice,input);
  const index=[...fixture.rows.values()].find(record=>Array.isArray(record.value.projects));
  index.value.projects[0].byline={email:alice.email};
  await assert.rejects(shelf.get(project.id),{status:404});
  const failure=new Error('storage failed');
  const unavailable=service({...store,mutate:async()=>{throw failure;}});
  await assert.rejects(unavailable.save(alice,input),error=>error===failure);
});

for(const mode of ['locked JSON','hosted CAS']){
  test(mode+' serializes cross-instance updates, isolates accounts and closes deleted links',async t=>{
    const dataDir=await temporary(t),fixture=authFixture();
    const connect=()=>mode==='hosted CAS'?fixture.store():createLockedJsonStore({dataDir});
    const a=service(connect()),b=service(connect());
    const {project}=await a.save(alice,input),other=(await b.save(bob,input)).project;
    assert.notEqual(project.id,other.id);
    assert.deepEqual(await b.list(alice),{projects:[project]});
    assert.deepEqual(await a.list(bob),{projects:[other]});
    for(const request of [project,{id:project.id,revision:1,revoke:true}]){
      await assert.rejects(b.save(bob,request),{status:404});
    }
    const versions=await Promise.allSettled([a.save(alice,{...project,title:'A'}),b.save(alice,{...project,title:'B'})]);
    assert.equal(versions.filter(v=>v.status==='fulfilled').length,1);
    assert.equal(versions.find(v=>v.status==='rejected').reason.status,409);
    const {project:latest}=versions.find(v=>v.status==='fulfilled').value;
    assert.equal(latest.revision,2);
    await assert.rejects(b.save(alice,{id:project.id,revision:1,revoke:true}),{status:409});
    assert.equal((await service(connect()).get(project.id)).project.title,latest.title);
    // Even if cleanup is interrupted after a deletion receipt, a retained
    // document can no longer be served or modified.
    await createAccountDeletion({store:connect()}).request(alice,{confirm:true});
    await assert.rejects(b.get(project.id),{status:404});
    await assert.rejects(b.save(alice,input),{status:403});
    assert.deepEqual(await a.list(alice),{projects:[]});
    await a.revokeAll(alice);
    assert.equal((await b.get(other.id)).project.id,other.id);
  });
}

async function listen(t,server){
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
  return 'http://127.0.0.1:'+server.address().port;
}
test('local owner can explicitly share and revoke from a self-hosted installation',async t=>{
  const dir=await temporary(t);
  const server=await createReaderServer({recordsPath:path.join(dir,'records.json'),env:{},translator:null,sendCode:null});
  const base=await listen(t,server),{token,user}=await server.portal.auth.localSession();
  const headers={Origin:base,Cookie:'marginalia_session='+token,'X-Reader-Owner':user.id,'Content-Type':'application/json'};
  const post=body=>fetch(base+route,{headers,method:'POST',body:JSON.stringify(body)});
  const created=await post(input);
  assert.equal(created.status,201);
  const {project}=await created.json(),link=base+route+'/'+project.id;
  assert.deepEqual(await (await fetch(link)).json(),{project:{id:project.id,...input}});
  assert.deepEqual(await (await post({id:project.id,revision:1,revoke:true})).json(),{revoked:true});
  assert.equal((await fetch(link)).status,404);
});

test('hosted HTTP protects owner edits and grants anonymous GET only the published projection',async t=>{
  const dir=await temporary(t),fixture=authFixture(),store=fixture.store();
  const origin=fixture.env.READER_PUBLIC_ORIGIN,foreign='https://blog.example.test';
  let checks=0;
  const auth={userFor:async token=>{checks++;return token==='alice'?alice:token==='bob'?bob:token==='anon'?{...alice,is_anonymous:true}:null;}};
  const portal=await createPortal({dataDir:dir,publicOrigin:origin,allowLocal:false,dataStore:store,authService:auth,
    disableBackground:true,env:{},translator:null,sendCode:null});
  t.after(()=>portal.chat.close());
  const handler=createHostedHandler({env:fixture.env,storeFactory:()=>store,authFactory:()=>auth,portalFactory:async()=>portal});
  const base=await listen(t,createServer(handler));
  async function call({url=route,token='alice',owner=alice.id,from=origin,body}={}){
    const headers={Origin:from,...(token?{Cookie:'marginalia_session='+token}:{}),...(owner?{'X-Reader-Owner':owner}:{})};
    const response=await fetch(base+url,body===undefined?{headers}:{
      headers:{...headers,'Content-Type':'application/json'},method:'POST',body:JSON.stringify(body)});
    assert.match(response.headers.get('cache-control'),/no-store/);
    return response;
  }
  assert.equal((await call({token:null,owner:null})).status,401);
  assert.equal((await call({token:'anon',body:input})).status,401);
  for(const options of [{owner:bob.id},{body:input,owner:null},{body:input,token:'bob'}]){
    const rejected=await call(options);
    assert.equal(rejected.status,409);
    assert.equal(rejected.headers.get('x-reader-session-changed'),'1');
  }
  for(const options of [{from:foreign},{body:input,from:foreign}]){
    const rejected=await call(options);
    assert.equal(rejected.status,403);
    assert.equal(rejected.headers.has('access-control-allow-origin'),false);
  }
  assert.deepEqual(await (await call()).json(),{projects:[]});
  assert.equal((await call({body:{...input,ids:['private-alice']}})).status,400);
  const created=await call({body:input});
  assert.equal(created.status,201);
  const {project}=await created.json(),url=route+'/'+project.id;
  const second=(await (await call({body:{...input,byline:''}})).json()).project;
  assert.deepEqual(await (await call()).json(),{projects:[second,project]});
  assert.deepEqual(await (await call({token:'bob',owner:bob.id})).json(),{projects:[]});
  const next={...input,ids:[...ids].reverse(),title:'修订版',byline:''};
  const update=await call({body:{...project,...next}});
  assert.equal(update.status,200);
  assert.deepEqual(await update.json(),{project:{id:project.id,revision:2,...next}});
  const before=checks;
  for(const token of [null,'bob']){
    const response=await call({url,token,from:foreign,owner:null});
    assert.equal(response.status,200);
    assert.equal(response.headers.get('access-control-allow-origin'),'*');
    assert.equal(response.headers.has('access-control-allow-credentials'),false);
    assert.deepEqual(await response.json(),{project:{id:project.id,...next}});
  }
  assert.equal(checks,before);
  for(const path of [route+'/',route+'/invalid',url+'/extra',route+'/'+'x'.repeat(65)]){
    assert.equal((await call({url:path,from:foreign})).status,404);
  }
  assert.equal((await call({url,body:input,from:foreign})).status,405);
  const revoke=await call({body:{id:project.id,revision:2,revoke:true}});
  assert.deepEqual(await revoke.json(),{revoked:true});
  assert.equal((await call({url,from:foreign})).status,404);
  assert.equal((await call({body:{...project,revision:2}})).status,404);
  assert.equal((await call({url:'/api/account/deletion',body:{confirm:true}})).status,202);
  assert.equal((await call({url:route+'/'+second.id,token:null,from:foreign})).status,404);
  assert.equal((await call({body:input})).status,403);
});

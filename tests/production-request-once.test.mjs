import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';
import {oneWriteDispatcher,fenceProductionFetch} from '../tools/production-request-once.mjs';

const endpoint='https://api.vercel.com/v13/deployments?teamId=team_synthetic';
const request={origin:'https://api.vercel.com',path:'/v13/deployments?teamId=team_synthetic',method:'POST'};
function fixture(t){const root=mkdtempSync(join(tmpdir(),'leafhour-dispatch-'));t.after(()=>rmSync(root,{recursive:true,force:true}));return join(root,'dispatch.json');}

test('fsynced dispatch marker exists before delegate, with no headers or body stored',t=>{
 const marker=fixture(t),delegate={dispatch(options){const receipt=JSON.parse(readFileSync(marker));assert.equal(receipt.phase,'dispatch-unknown');assert.equal(receipt.url,endpoint);assert.ok(!('headers'in receipt));assert.ok(!('body'in receipt));return true;}};
 const guarded=oneWriteDispatcher({url:endpoint,marker,delegate});
 assert.equal(guarded.dispatch({...request,headers:{authorization:'synthetic-secret'},body:'synthetic-body'},{}),true);
 assert.ok(!readFileSync(marker,'utf8').includes('synthetic-secret'));
});

test('network exception, HTTP/auth replay and a new process cannot dispatch twice',t=>{
 for(const scenario of ['network loss','500','401','421','retry-after']){
  const marker=fixture(t);let dispatched=0;
  const delegate={dispatch(){dispatched++;throw Error(scenario);}};
  const guarded=oneWriteDispatcher({url:endpoint,marker,delegate});
  assert.throws(()=>guarded.dispatch(request,{}),new RegExp(scenario));
  for(let i=0;i<4;i++)assert.throws(()=>guarded.dispatch(request,{}),/already dispatched/);
  const restarted=oneWriteDispatcher({url:endpoint,marker,delegate});
  assert.throws(()=>restarted.dispatch(request,{}),/already dispatched/);
  assert.equal(dispatched,1);
 }
});

test('wrong host, team, path or method is rejected before arming',t=>{
 for(const changed of [{origin:'https://other.invalid'},{origin:'https://other.invalid',path:endpoint},{path:endpoint},{origin:'https://api.vercel.com/unexpected'},{origin:'https://user:synthetic@api.vercel.com'},{path:'/v13/deployments?teamId=other'},{path:'/v13/projects'},{method:'GET'},{path:request.path+'&extra=1'}]){
  const marker=fixture(t);let dispatched=0;
  const guard=oneWriteDispatcher({url:endpoint,marker,delegate:{dispatch(){dispatched++;}}});
  assert.throws(()=>guard.dispatch({...request,...changed},{}),/destination/);
  assert.equal(dispatched,0);assert.throws(()=>readFileSync(marker),{code:'ENOENT'});
 }
});

test('durable marker blocks dispatch in a separate Node process',t=>{
 const marker=fixture(t);
 oneWriteDispatcher({url:endpoint,marker,delegate:{dispatch(){return true;}}}).dispatch(request,{});
 const moduleUrl=new URL('../tools/production-request-once.mjs',import.meta.url).href;
 const code=`import {oneWriteDispatcher} from ${JSON.stringify(moduleUrl)};try{oneWriteDispatcher({url:${JSON.stringify(endpoint)},marker:process.argv[1],delegate:{dispatch(){throw Error('unexpected network');}}}).dispatch(${JSON.stringify(request)},{});process.exitCode=1;}catch(error){if(!error.message.includes('already dispatched'))throw error;}`;
 const child=spawnSync(process.execPath,['--input-type=module','-e',code,marker],{encoding:'utf8',timeout:10000});
 assert.equal(child.status,0,child.stderr);
});

test('fetch fence forces redirect rejection and preserves the caller transport',async t=>{
 const marker=fixture(t);let reads=0,writes=0;const caller={dispatch(){writes++;return true;}};
 const fetch=async(input,options)=>{if(options.method==='POST'){assert.equal(options.redirect,'error');options.dispatcher.dispatch(request,{});return {status:307};}reads++;return {status:200};};
 const fenced=fenceProductionFetch({url:endpoint,marker,fetch,getDispatcher:()=>{throw Error('must retain caller dispatcher');}});
 await fenced('https://api.vercel.com/v2/user',{method:'GET'});
 await fenced(endpoint,{method:'POST',redirect:'follow',dispatcher:caller});
 await assert.rejects(()=>fenced(endpoint,{method:'POST',dispatcher:caller}),/already dispatched/);
 await assert.rejects(()=>fenced('https://api.vercel.com/auth/token',{method:'POST'}),/outside/);
 assert.equal(reads,1);assert.equal(writes,1);
});

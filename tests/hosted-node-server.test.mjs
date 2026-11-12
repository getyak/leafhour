import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile} from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {startHostedServer} from '../apps/hosted/server.mjs';

const sha='a'.repeat(40);
test('the loopback front door preserves existing public person-link routes',async()=>{
 const legacy=JSON.parse(await readFile(new URL('../vercel.json',import.meta.url),'utf8'));
 const proxy=await readFile(new URL('../apps/web/Caddyfile',import.meta.url),'utf8');
 const paths=proxy.match(/@dynamic path ([^\n]+)/)[1].split(/\s+/);
 for(const rule of legacy.rewrites.filter(rule=>rule.destination==='/people'))assert.ok(paths.includes(rule.source.replace(':id','*')),rule.source+' must still reach the domain handler');
});
async function fixture(t,overrides={}){
 const dir=await mkdtemp(path.join(os.tmpdir(),'leafhour-hosted-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const received=[];let composition;
 const app=await startHostedServer({env:{READER_PUBLIC_ORIGIN:'https://leafhour.example',LEAFHOUR_DATA_DIR:dir,LEAFHOUR_SOURCE_COMMIT:sha,LEAFHOUR_API_PORT:'0'},storeFactory:()=>({}),authFactory:()=>({}),portalFactory:async options=>{composition=options;return {handle:async({url,send})=>{received.push(url.pathname);if(url.pathname==='/api/fail')throw Error('synthetic-private-key');if(url.pathname==='/api/private')throw Object.assign(Error('Please sign in'),{status:401});if(url.pathname==='/api/library')return send(200,{books:[]}),true;if(url.pathname==='/asset.css')return send(200,Buffer.from('body {color: green}'),'text/css'),true;return false;},chat:{close:async()=>{}},ingestionRunner:{close:async()=>{}}};},entryFactory:()=>async(req,res)=>{res.end('language-aware entry: '+req.url);},...overrides});
 t.after(()=>app.close());return {...app,received,get composition(){return composition;}};
}
function request(app,url,host){return new Promise((resolve,reject)=>{const req=http.request({hostname:'127.0.0.1',port:app.server.address().port,path:url,headers:host?{Host:host}:{},method:'GET'},res=>{let text='';res.on('data',b=>text+=b);res.on('end',()=>resolve({status:res.statusCode,text,headers:res.headers}));});req.on('error',reject);req.end();});}

test('hosted runtime preserves the production domain composition and loopback boundary',async t=>{
 const app=await fixture(t);assert.equal(app.server.address().address,'127.0.0.1');
 assert.equal(app.composition.allowLocal,false);assert.equal(app.composition.hostedMcp,true);assert.equal(app.composition.publicOrigin,'https://leafhour.example');
 assert.equal((await request(app,'/api/library','leafhour.example')).status,200);
 assert.equal((await request(app,'/api/library','attacker.example')).status,403);
 for(const url of ['/.env','/.git/config','/internal/control','/node_modules/package.json'])assert.equal((await request(app,url)).status,404);
 assert.deepEqual(app.received,['/api/library']);
});
test('health is commit-bound, dynamic entries keep queries, and failures never expose raw errors',async t=>{
 const app=await fixture(t);
 assert.deepEqual(JSON.parse((await request(app,'/version')).text),{module:'hosted',sourceCommit:sha,protocol:1});
 assert.equal(JSON.parse((await request(app,'/healthz')).text).readable,true);
 assert.equal((await request(app,'/read?book=alice&lang=ja')).text,'language-aware entry: /read?book=alice&lang=ja');
 assert.equal((await request(app,'/api/private')).status,401);
 const failed=await request(app,'/api/fail');assert.equal(failed.status,500);assert.ok(!failed.text.includes('synthetic-private-key'));
 assert.equal((await request(app,'/unhandled')).status,404);
});
test('background work survives request completion, rejects safely, and shutdown is idempotent',async t=>{
 const app=await fixture(t);let finish;let completed=false;
 app.composition.schedule(new Promise(resolve=>{finish=()=>{completed=true;resolve();};}));
 assert.equal((await request(app,'/healthz')).status,200);assert.equal(completed,false);finish();
 app.composition.schedule(Promise.reject(Error('synthetic-private-provider-error')));
 await app.close();await app.close();assert.equal(completed,true);assert.equal(app.server.listening,false);
});
test('domain HTML and assets retain their content type and MCP receives the immutable release identity',async t=>{
 const app=await fixture(t);const asset=await request(app,'/asset.css');
 assert.equal(asset.status,200);assert.match(asset.headers['content-type'],/^text\/css/);assert.equal(asset.text,'body {color: green}');
 assert.equal(app.composition.env.VERCEL_GIT_COMMIT_SHA,sha);
});
test('startup rejects ambiguous production identity before constructing services',async()=>{
 let constructed=false;
 for(const origin of ['http://leafhour.example','https://leafhour.example/path','https://user:pass@leafhour.example','https://leafhour.example?x=1']){
  await assert.rejects(startHostedServer({env:{READER_PUBLIC_ORIGIN:origin,LEAFHOUR_DATA_DIR:'/private-data',LEAFHOUR_SOURCE_COMMIT:sha},storeFactory:()=>{constructed=true;}}),/origin/i);
 }
 await assert.rejects(startHostedServer({env:{READER_PUBLIC_ORIGIN:'https://leafhour.example',LEAFHOUR_DATA_DIR:'relative',LEAFHOUR_SOURCE_COMMIT:sha}}),/absolute/i);
 await assert.rejects(startHostedServer({env:{READER_PUBLIC_ORIGIN:'https://leafhour.example',LEAFHOUR_DATA_DIR:'/private-data',LEAFHOUR_SOURCE_COMMIT:'floating-main'}}),/commit/i);
 assert.equal(constructed,false);
});
test('a candidate blocks domain work until explicitly activated',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'leafhour-candidate-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const app=await fixture(t,{env:{READER_PUBLIC_ORIGIN:'https://leafhour.example',LEAFHOUR_DATA_DIR:dir,LEAFHOUR_SOURCE_COMMIT:sha,LEAFHOUR_API_PORT:'0',LEAFHOUR_CANDIDATE_READONLY:'1'}});
 assert.equal(JSON.parse((await request(app,'/healthz')).text).candidateReadOnly,true);
 assert.equal((await request(app,'/api/library')).status,503);
 assert.equal((await request(app,'/api/library/books/alice')).status,503);
 assert.equal((await request(app,'/api/library/ingestion')).status,503);
 assert.equal((await request(app,'/api/library/books/alice/book-audio')).status,503);
 assert.deepEqual(app.received,[]);
});
test('limiting errors preserve retry hints and shutdown closes the active audio service once',async t=>{
 let closed=0;
 const app=await fixture(t,{portalFactory:async()=>({handle:async()=>{throw Object.assign(Error('Wait before retrying'),{status:429,retryAfter:90});},audio:{close:async()=>{closed++;}}})});
 const response=await request(app,'/api/limited');assert.equal(response.status,429);assert.equal(response.headers['retry-after'],'90');assert.equal(JSON.parse(response.text).retryAfter,90);
 await app.close();await app.close();assert.equal(closed,1);
});

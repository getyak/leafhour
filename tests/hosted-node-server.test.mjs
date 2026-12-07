import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile,mkdir,chmod,readdir,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {startHostedServer} from '../apps/hosted/server.mjs';
import {createPortal} from '../server/portal.mjs';
import {promoteMacRelease} from '../server/macos-release-channel.mjs';
import {createHostedHandler} from '../api/[...path].js';
import {acceptanceEnvironment} from '../apps/hosted/auth-acceptance-policy.mjs';

const sha='a'.repeat(40);
const acceptanceEnv=dir=>({READER_PUBLIC_ORIGIN:'https://acceptance.leafhour.com',LEAFHOUR_DATA_DIR:path.join(dir,'leafhour-auth-acceptance'),LEAFHOUR_SOURCE_COMMIT:sha,LEAFHOUR_API_PORT:'0',LEAFHOUR_AUTH_ACCEPTANCE:'1',SUPABASE_URL:'https://data.leafhour.com',SUPABASE_INTERNAL_URL:'http://127.0.0.1:18430'});
test('auth acceptance rejects production or shared resources before constructing a service',async()=>{
 const env=acceptanceEnv('/var/lib');let constructed=false;
 for(const override of [{READER_PUBLIC_ORIGIN:'https://leafhour.com'},{LEAFHOUR_CANDIDATE_READONLY:'1'},
  {LEAFHOUR_DATA_DIR:'/var/lib/leafhour/data'},{LEAFHOUR_API_PORT:'18331'},
  {READER_ADDITIONAL_WEB_ORIGINS:'https://leafhour.com'},{LEAFHOUR_AUTH_ACCEPTANCE:'true'},
  {SUPABASE_URL:'https://source.example.supabase.co'},{SUPABASE_INTERNAL_URL:undefined}]){
  await assert.rejects(startHostedServer({env:{...env,...override},storeFactory:()=>{constructed=true;return {};}}));
 }
 assert.equal(constructed,false);
 const sanitized=acceptanceEnvironment({...env,ARK_API_KEY:'must-not-reach-portal',CREEM_API_KEY:'must-not-reach-billing',SENTRY_DSN:'must-not-send-telemetry'}, {publicOrigin:env.READER_PUBLIC_ORIGIN,candidateReadOnly:false,port:0});
 assert.equal(sanitized.ARK_API_KEY,undefined);assert.equal(sanitized.CREEM_API_KEY,undefined);assert.equal(sanitized.SENTRY_DSN,undefined);
 assert.equal(sanitized.READER_BILLING_ENABLED,'false');
});

test('auth acceptance blocks business, worker and future auth writes before portal dispatch',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'leafhour-auth-gate-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const app=await fixture(t,{env:acceptanceEnv(dir)});
 assert.equal(app.composition.disableBackground,true);assert.equal(app.composition.catalogDir,null);assert.equal(app.composition.paddleProvider,null);
 for(const url of ['/api/library','/api/library/books/alice','/api/people','/api/internal/ingestion/wake','/api/webhooks/creem',
  '/api/auth/password/setup','/api/auth/new-future-operation','/mcp','/oauth/authorize','/.well-known/oauth-authorization-server','/read?book=alice']){
  for(const method of ['GET','POST']){
   const result=await new Promise((resolve,reject)=>{const r=http.request({host:'127.0.0.1',port:app.server.address().port,path:url,method},res=>{res.resume();res.on('end',()=>resolve(res.statusCode));});r.on('error',reject);r.end();});
   assert.equal(result,503,method+' '+url);
  }
 }
 assert.deepEqual(app.received,[]);
 const health=await request(app,'/healthz');assert.equal(JSON.parse(health.text).authAcceptance,true);assert.match(health.headers['x-robots-tag'],/noindex/);
 assert.equal((await request(app,'/api/auth/session')).status,404);assert.deepEqual(app.received,['/api/auth/session']);
 assert.equal((await request(app,'/asset.css')).status,200);
});

test('disabled background composition creates neither audio workers nor an executable ingestion runner',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'leafhour-auth-background-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 let scheduled=0;
 const portal=await createPortal({dataDir:dir,catalogDir:null,publicOrigin:'https://acceptance.leafhour.com',allowLocal:false,
  authService:{userFor:async()=>null},disableBackground:true,env:{READER_BILLING_ENABLED:'false'},schedule:()=>{scheduled++;}});
 t.after(async()=>{await portal.chat?.close?.();await portal.ingestionRunner.close();});
 assert.equal(portal.audio,null);assert.equal(portal.ingestionRunner.authorized('Bearer anything'),false);
 assert.throws(()=>portal.ingestionRunner.tick(),e=>e.status===503);assert.equal(scheduled,0);
});
test('the loopback front door preserves existing public person-link routes',async()=>{
 const legacy=JSON.parse(await readFile(new URL('../vercel.json',import.meta.url),'utf8'));
 const proxy=await readFile(new URL('../apps/web/Caddyfile',import.meta.url),'utf8');
 const paths=proxy.match(/@dynamic path ([^\n]+)/)[1].split(/\s+/);
 for(const rule of legacy.rewrites.filter(rule=>rule.destination==='/people'))assert.ok(paths.includes(rule.source.replace(':id','*')),rule.source+' must still reach the domain handler');
});
test('the static evaluation page has a noindex header on both public paths',async()=>{
 const proxy=await readFile(new URL('../apps/web/Caddyfile',import.meta.url),'utf8');
 assert.match(proxy,/^\s*@evaluationPage path \/evals \/evals\.html$/m);
 assert.match(proxy,/^\s*header @evaluationPage X-Robots-Tag "noindex, nofollow, noarchive"$/m);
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
test('Mac channel changes update both legacy clients and downloads without a Web deployment',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'leafhour-mac-update-'));
 t.after(()=>rm(dir,{recursive:true,force:true}));
 const web=path.join(dir,'public');
 await mkdir(web);
 await writeFile(path.join(web,'release.json'),JSON.stringify({sourceCommit:sha,macOSVersion:'0.10.0'}));
 const app=await fixture(t,{env:{READER_PUBLIC_ORIGIN:'https://leafhour.example',LEAFHOUR_DATA_DIR:dir,
  LEAFHOUR_WEB_ROOT:web,LEAFHOUR_SOURCE_COMMIT:sha,LEAFHOUR_API_PORT:'0'}});
 assert.deepEqual(JSON.parse((await request(app,'/release.json')).text),{sourceCommit:sha,macOSVersion:'0.10.0'});
 assert.match((await request(app,'/downloads/macos')).headers.location,/macos-v0\.10\.0\/Leafhour\.dmg$/);

 const record={version:'0.11.0',build:12,sha256:'b'.repeat(64),sourceCommit:'c'.repeat(40)};
 await promoteMacRelease(dir,record);
 const manifest=await request(app,'/release.json');
 assert.deepEqual(JSON.parse(manifest.text),{sourceCommit:sha,macOSVersion:'0.11.0'});
 assert.match(manifest.headers['cache-control'],/no-store/);
 const download=await request(app,'/downloads/macos');
 assert.equal(download.status,302);
 assert.equal(download.headers.location,'https://github.com/getyak/leafhour/releases/download/macos-v0.11.0/Leafhour.dmg');
 assert.deepEqual(JSON.parse((await request(app,'/api/public/macos-release')).text),{...record,downloadURL:download.headers.location});
 await writeFile(path.join(dir,'macos-release.json'),'{');
 assert.equal(JSON.parse((await request(app,'/release.json')).text).macOSVersion,'0.11.0');
 const proxy=await readFile(new URL('../apps/web/Caddyfile',import.meta.url),'utf8');
 const paths=proxy.match(/@dynamic path ([^\n]+)/)[1].split(/\s+/);
 assert.ok(['/release.json','/downloads/macos','/api/*'].every(route=>paths.includes(route)));
 assert.deepEqual(app.received,[]);
});

test('only the hosted gift preview can be framed by the same origin',async t=>{
 const app=await fixture(t,{portalFactory:async()=>({handle:async({url,send})=>{
  if(url.pathname!=='/gift-preview')return false;
  send(200,'Synthetic gift preview','text/html');return true;
 }})});
 const preview=await request(app,'/gift-preview?example=1');
 assert.equal(preview.status,200);
 assert.match(preview.headers['content-security-policy'],/frame-ancestors 'self'/);
 assert.doesNotMatch(preview.headers['content-security-policy'],/frame-ancestors 'none'/);
 for(const route of ['/library','/gift-preview/','/gift/'+'A'.repeat(43)]){
  const response=await request(app,route);
  assert.match(response.headers['content-security-policy'],/frame-ancestors 'none'/);
 }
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
test('the VPS reuses the Vercel book, records and account preference keys without moving data',async t=>{
 const rows=new Map(),objects=new Map(),keys=[];
 const store={read:async(key,fallback)=>{keys.push(key);return structuredClone(rows.has(key)?rows.get(key):fallback);},mutate:async(key,fallback,operation,{beforeCommit}={})=>{keys.push(key);const value=structuredClone(rows.has(key)?rows.get(key):fallback),result=await operation(value);await beforeCommit?.();rows.set(key,value);return structuredClone(result);},putBlob:async(key,bytes)=>{objects.set(key,Buffer.from(bytes));},blob:async key=>Buffer.from(objects.get(key))};
 const env={READER_PUBLIC_ORIGIN:'https://leafhour.example',SUPABASE_SECRET_KEY:'synthetic-fixture-only'};
 let previous;
 const handler=createHostedHandler({env,storeFactory:()=>store,authFactory:()=>({}),observabilityFactory:()=>({}),background:()=>{},portalFactory:async options=>{previous=await createPortal({...options,catalogDir:null});return {handle:async()=>true};}});
 await handler({url:'/api/library',headers:{},method:'GET'},{setHeader(){},end(){}});
 t.after(async()=>{await previous.chat.close();await previous.audio?.close();await previous.ingestionRunner.close();});
 const owner={id:'synthetic-host-migration-owner'},book=await previous.library.importDocument(owner,{filename:'fixture.txt',bytes:Buffer.from('A synthetic source retained across backend hosts.')});
 await previous.library.addComment(owner,book.bookId,{id:'retained-note',passageId:book.sections[0].paragraphs[0].id,text:'A synthetic retained note.'});
 await previous.library.saveProgress(owner,book.bookId,{chapterId:book.sections[0].chapterId,passageId:book.sections[0].paragraphs[0].id,offset:0,mode:'en',variant:'literal'});
 await previous.uiPreferences.save(owner,{uiLocale:'ja',baseRevision:0});
 await previous.profile.save(owner,{displayName:'Synthetic reader'});
 await previous.chat.viewLibrary(owner);
 const history=rows.get([...rows.keys()].find(key=>key.endsWith('/account-conversation.json')));
 history.turns.push({id:'retained-question',text:'A synthetic retained question.',status:'failed',createdAt:new Date().toISOString()});
 const ownerHash=createHash('sha256').update(owner.id).digest('hex');
 assert.ok(rows.has('hosted/library/users/'+ownerHash+'/index.json'));
 assert.ok(rows.has('hosted/library/users/'+ownerHash+'/chat/account-conversation.json'));
 const workDir=await mkdtemp(path.join(os.tmpdir(),'leafhour-private-work-'));
 const cwd=process.cwd(),sealed=path.join(workDir,'readonly-release');await mkdir(sealed);await chmod(sealed,0o555);process.chdir(sealed);
 t.after(async()=>{process.chdir(cwd);await chmod(sealed,0o755);await rm(workDir,{recursive:true,force:true});});
 const app=await fixture(t,{env:{...env,LEAFHOUR_DATA_DIR:workDir,LEAFHOUR_SOURCE_COMMIT:sha,LEAFHOUR_API_PORT:'0'},storeFactory:()=>store,portalFactory:options=>createPortal({...options,catalogDir:null})});
 assert.deepEqual((await app.portal.library.list(owner)).map(row=>row.bookId),[book.bookId]);
 assert.equal((await app.portal.library.records(owner,book.bookId)).comments[0].text,'A synthetic retained note.');
 assert.equal((await app.portal.library.records(owner,book.bookId)).position.passageId,book.sections[0].paragraphs[0].id);
 assert.equal((await app.portal.uiPreferences.get(owner)).uiLocale,'ja');
 assert.equal((await app.portal.profile.get(owner)).displayName,'Synthetic reader');
 assert.equal((await app.portal.chat.viewLibrary(owner)).turns[0].text,'A synthetic retained question.');
 await app.portal.uiPreferences.save(owner,{uiLocale:'en',baseRevision:1});
 assert.equal((await previous.uiPreferences.get(owner)).uiLocale,'en');
 const other=await fixture(t,{env:{...env,LEAFHOUR_DATA_DIR:path.join(workDir,'another-state-root'),LEAFHOUR_SOURCE_COMMIT:sha,LEAFHOUR_API_PORT:'0'},storeFactory:()=>store,portalFactory:options=>createPortal({...options,catalogDir:null})});
 assert.deepEqual((await other.portal.library.list(owner)).map(row=>row.bookId),[book.bookId]);
 assert.equal((await other.portal.uiPreferences.get(owner)).uiLocale,'en');
 assert.deepEqual(await readdir(sealed),[]);
 assert.ok(keys.some(key=>key.startsWith('hosted/library/users/')));
 assert.ok(!keys.some(key=>path.isAbsolute(key)));
});

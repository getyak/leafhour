import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {createServer, request} from 'node:http';
import {createHostedAuth} from '../deploy/hosted-auth.mjs';
import {createPortal} from '../server/portal.mjs';
import {authFixture} from './auth-fixture.mjs';

const prefix = '/api/auth/pairing/';
const ios = {'X-Leafhour-Client-Platform':'ios'};
const mac = {...ios,'X-Leafhour-Native-Platform':'macos'};
const opaque = () => randomBytes(32).toString('base64url');
const cookie = response => response.headers.get('set-cookie')?.split(';')[0];

async function setup(t) {
  const fixture = authFixture();
  let now = Date.now();
  const auth = createHostedAuth({...fixture,store:fixture.store(),clock:()=>now});
  const origin = fixture.env.READER_PUBLIC_ORIGIN;
  const portal = await createPortal({dataDir:'pairing-auth-http-fixture',publicOrigin:origin,allowLocal:false,dataStore:fixture.store(),authService:auth,catalogDir:null});
  const server = createServer(async (req,res) => {
    const send = (status,body) => {res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(body));};
    try {
      if (!await portal.handle({req,res,url:new URL(req.url,origin),send})) send(404,{});
    } catch (error) {
      send(error.status||500,{error:error.message});
    }
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(()=>new Promise(resolve=>{server.close(resolve);server.closeAllConnections();}));
  const base = 'http://127.0.0.1:'+server.address().port;
  const post = (path,body,headers={}) => fetch(base+path,{method:'POST',headers:{Origin:origin,'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const pair = (action,body,headers) => post(prefix+action,body,headers);
  const session = headers => new Promise((resolve,reject)=>{
    request(base+'/api/auth/session',{headers:{Host:new URL(origin).host,...headers}},res=>{
      const chunks=[];
      res.on('data',chunk=>chunks.push(chunk));
      res.on('end',()=>resolve(new Response(Buffer.concat(chunks),{status:res.statusCode,headers:res.headers})));
      res.on('error',reject);
    }).on('error',reject).end();
  });
  const login = async headers => {
    const response = await post('/api/auth/password',{email:fixture.user.email,password:'fixture-password',...(headers?.['X-Leafhour-Client-Platform']==='ios'?{client:'ios'}:{})},headers);
    assert.equal(response.status,200);
    return {Cookie:cookie(response),'X-Reader-Owner':fixture.user.id,...headers};
  };
  const start = async (target='web') => {
    const response = await pair('start',{target},target==='macos'?mac:undefined);
    assert.equal(response.status,200);
    assert.match(response.headers.get('cache-control'),/no-store/);
    assert.equal(response.headers.get('referrer-policy'),'no-referrer');
    const {id,verifier,confirmationCode,expiresIn,pollInterval} = await response.json();
    assert.match(id,/^[\w-]{43}$/);
    assert.match(verifier,/^[\w-]{43}$/);
    assert.match(confirmationCode,/^\d{6}$/);
    assert.equal(expiresIn,180);
    assert.equal(pollInterval,2);
    return {id,verifier,confirmationCode};
  };
  return {fixture,pair,session,start,login,post,advance:ms=>now+=ms};
}

test('a signed-in iPhone approves one browser session, with independent logout',async t=>{
  const f = await setup(t), phone = await f.login(ios);
  assert.deepEqual((await (await f.session()).json()).pairing,{version:1});
  const {id,verifier,confirmationCode} = await f.start();
  assert.deepEqual(await (await f.pair('poll',{id,verifier})).json(),{status:'pending'});
  assert.equal((await f.pair('inspect',{id},ios)).status,401);
  assert.equal((await f.pair('inspect',{id},phone)).status,200);
  const inspected = await (await f.pair('inspect',{id},phone)).json();
  assert.deepEqual(inspected,{target:'web',confirmationCode,expiresIn:180});
  assert.equal((await f.pair('approve',{id,confirmationCode:confirmationCode==='000000'?'000001':'000000'},phone)).status,403);
  assert.equal((await f.pair('approve',{id,confirmationCode:confirmationCode+'\n'},phone)).status,403);
  const approved = await f.pair('approve',{id,confirmationCode},phone);
  assert.deepEqual(await approved.json(),{status:'approved'});
  assert.equal(cookie(approved),undefined);
  assert.equal((await f.pair('poll',{id,verifier:opaque()})).status,410);
  const results = await Promise.all([f.pair('poll',{id,verifier}),f.pair('poll',{id,verifier})]);
  for (const redeemed of results) {
    assert.equal(redeemed.status,200);
    assert.match(redeemed.headers.get('set-cookie'),/HttpOnly; SameSite=Strict.*Secure/);
    assert.equal((await redeemed.json()).user.id,f.fixture.user.id);
  }
  const browser = {Cookie:cookie(results[0])};
  assert.equal(cookie(results[1]),browser.Cookie,'a retry recovers the same session');
  assert.notEqual(browser.Cookie,phone.Cookie);
  assert.equal((await (await f.session(browser)).json()).user.id,f.fixture.user.id);
  assert.equal((await f.post('/api/auth/logout',{},browser)).status,200);
  assert.equal((await (await f.session(browser)).json()).user,null);
  assert.equal((await (await f.session(phone)).json()).user.id,f.fixture.user.id);
  assert.equal((await f.pair('poll',{id,verifier})).status,410,'a retry cannot resurrect a revoked session');
});

test('Mac pairing rejects foreign, cancelled, expired and changed-account requests',async t=>{
  const f = await setup(t), phone = await f.login(ios), target = await f.login(mac);
  assert.equal((await f.pair('start',{target:'macos'},{...mac,Origin:'https://foreign.example'})).status,403);
  assert.equal((await f.pair('start',{target:'macos'},mac)).status,200);
  assert.equal((await f.pair('start',{target:'macos'})).status,403);
  assert.equal((await f.pair('start',{target:'macos'},target)).status,409);
  const cancelled = await f.start('macos'), {id,confirmationCode,verifier} = cancelled;
  assert.equal((await f.pair('inspect',{id},target)).status,403);
  assert.equal((await f.pair('inspect',{id},{...phone,'X-Reader-Owner':'wrong'})).status,409);
  assert.equal((await f.pair('cancel',{id,verifier:opaque()},mac)).status,410);
  assert.equal((await f.pair('cancel',{id,verifier},mac)).status,200);
  assert.equal((await f.pair('approve',{id,confirmationCode},phone)).status,410);
  const timed = await f.start('macos');
  f.advance(180001);
  assert.equal((await f.pair('inspect',{id:timed.id},phone)).status,410);
});

test('a transferred Mac session follows the authorizing phone session lifecycle',async t=>{
  const f = await setup(t), phone = await f.login(ios);
  const {id,verifier,confirmationCode} = await f.start('macos');
  assert.equal((await f.pair('approve',{id,confirmationCode},phone)).status,200);
  const redeemed = await f.pair('poll',{id,verifier},mac);
  assert.equal(redeemed.status,200);
  const desktop = {Cookie:cookie(redeemed)};
  assert.equal((await (await f.session(desktop)).json()).user.id,f.fixture.user.id);
  await f.post('/api/auth/logout',{},phone);
  assert.equal((await (await f.session(desktop)).json()).user,null);
});

test('a cancellation can win after phone approval and before the computer redeems',async t=>{
  const f = await setup(t), phone = await f.login(ios);
  const {id,verifier,confirmationCode} = await f.start();
  assert.equal((await f.pair('approve',{id,confirmationCode},phone)).status,200);
  assert.deepEqual(await (await f.pair('cancel',{id,verifier})).json(),{cancelled:true});
  const cancelled = await f.pair('poll',{id,verifier});
  assert.equal(cancelled.status,410);
  assert.equal(cookie(cancelled),undefined);
});

test('a browser that signed in by another method cannot replace that session with an approved QR code',async t=>{
  const f = await setup(t), phone = await f.login(ios), browser = await f.login();
  const {id,verifier,confirmationCode} = await f.start();
  assert.equal((await f.pair('approve',{id,confirmationCode},phone)).status,200);
  const switched = await f.pair('poll',{id,verifier},browser);
  assert.equal(switched.status,409);
  assert.equal(cookie(switched),undefined);
  const original = await f.pair('poll',{id,verifier});
  assert.equal(original.status,200);
  assert.notEqual(cookie(original),browser.Cookie);
});

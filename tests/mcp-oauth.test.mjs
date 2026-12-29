import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createMcpOAuth} from '../server/mcp-oauth.mjs';

const origin='https://reader.example.com',resource=origin+'/api/mcp',owner={id:'synthetic-owner'},other={id:'synthetic-other'};
function fixture(){
 let now=Date.now();const rows=new Map(),grants=new Map();
 const store={read:async(k,f)=>structuredClone(rows.get(k)??f),mutate:async(k,f,fn)=>{const value=structuredClone(rows.get(k)??f),result=await fn(value);rows.set(k,value);return result;}};
 const library={getBook:async(u,id)=>{if(u.id!==owner.id||id!=='own-book')throw Object.assign(Error('Not found'),{status:404});return {bookId:id};},createMcpGrant:async(u,id)=>{await library.getBook(u,id);const grant={id:'grant-'+grants.size,token:'synthetic-grant-'+grants.size,expiresAt:new Date(now+3600000).toISOString()};grants.set(grant.token,{ownerId:u.id,bookId:id,...grant});return grant;},authorize:async(token,id,scope)=>{const g=grants.get(token);if(!g||g.revoked||g.bookId!==id||scope!=='content')throw Object.assign(Error('Denied'),{status:403});return {id:g.ownerId};}};
 return {oauth:createMcpOAuth({origin,store,library,clock:()=>now}),rows,grants,advance:ms=>now+=ms};
}
const verifier='v'.repeat(43),challenge=createHash('sha256').update(verifier).digest('base64url');
async function start(f,patch={}){
 const client=await f.oauth.register({client_name:'Synthetic client',redirect_uris:['https://client.example/callback'],token_endpoint_auth_method:'none',grant_types:['authorization_code'],response_types:['code']});
 const request=await f.oauth.begin(new URLSearchParams({client_id:client.client_id,redirect_uri:client.redirect_uris[0],response_type:'code',scope:'content',resource,state:'opaque-state',code_challenge:challenge,code_challenge_method:'S256',...patch}));
 return {client,request};
}
async function approve(f,patch={},scopes){const flow=await start(f,patch),view=await f.oauth.consent(flow.request,owner,'browser-session'),location=await f.oauth.approve({request:flow.request,csrf:view.csrf,bookId:'own-book',allow:true,...(scopes?{scopes}:{})},owner,'browser-session');return {...flow,location:new URL(location)};}
const exchange=(f,flow,patch={})=>f.oauth.exchange(new URLSearchParams({grant_type:'authorization_code',client_id:flow.client.client_id,redirect_uri:flow.client.redirect_uris[0],resource,code:flow.location.searchParams.get('code'),code_verifier:verifier,...patch}));

test('OAuth discovery advertises one resource, PKCE and public client registration',()=>{const f=fixture();assert.equal(f.oauth.resourceMetadata().resource,resource);assert.deepEqual(f.oauth.serverMetadata().code_challenge_methods_supported,['S256']);assert.equal(f.oauth.serverMetadata().authorization_response_iss_parameter_supported,true);});
test('browser consent issues a one-use code and scoped expiring token without persisting raw credentials',async()=>{const f=fixture(),flow=await approve(f);assert.equal(flow.location.origin,'https://client.example');assert.equal(flow.location.searchParams.get('state'),'opaque-state');assert.equal(flow.location.searchParams.get('iss'),origin);const token=await exchange(f,flow),identity=await f.oauth.authenticate(token.access_token);assert.equal(identity.ownerId,owner.id);assert.equal(identity.bookId,'own-book');assert.equal(token.resource,resource);assert.equal(token.expires_in,3600);assert.ok(!JSON.stringify([...f.rows]).includes(token.access_token));assert.ok(!JSON.stringify([...f.rows]).includes('browser-session'));await assert.rejects(exchange(f,flow),e=>e.oauthError==='invalid_grant');});
test('foreign books, switched accounts, a different browser and CSRF never authorize',async()=>{const f=fixture(),flow=await start(f),view=await f.oauth.consent(flow.request,owner,'session');for(const [u,session,csrf,bookId]of [[other,'session',view.csrf,'own-book'],[owner,'other',view.csrf,'own-book'],[owner,'session','wrong','own-book'],[owner,'session',view.csrf,'foreign-book']])await assert.rejects(f.oauth.approve({request:flow.request,csrf,bookId,allow:true},u,session));assert.equal(f.grants.size,0);});
test('PKCE, client, redirect and audience are bound at token exchange',async()=>{for(const patch of [{code_verifier:'x'.repeat(43)},{client_id:'other'},{redirect_uri:'https://evil.example/callback'},{resource:origin+'/elsewhere'}]){const f=fixture(),flow=await approve(f);await assert.rejects(exchange(f,flow,patch));assert.equal(f.grants.size,0);}});
test('missing, revoked and expired authorization fails closed',async()=>{const f=fixture();await assert.rejects(f.oauth.authenticate(null));const flow=await approve(f),token=await exchange(f,flow);f.grants.get(token.access_token).revoked=true;await assert.rejects(f.oauth.authenticate(token.access_token));const second=await approve(f),next=await exchange(f,second);f.advance(3600001);await assert.rejects(f.oauth.authenticate(next.access_token));});
test('unsafe redirects, duplicate fields, elevated scopes and wrong resources are rejected',async()=>{const f=fixture();for(const uri of ['http://evil.example/callback','https://user:pass@evil.example/callback','https://client.example/callback#fragment'])await assert.rejects(f.oauth.register({redirect_uris:[uri]}));for(const patch of [{scope:'notes'},{resource:'https://evil.example'},{code_challenge_method:'plain'},{redirect_uri:'https://evil.example/callback'}])await assert.rejects(start(f,patch));const flow=await start(f);await assert.rejects(f.oauth.begin(new URLSearchParams('client_id=a&client_id=b')));f.advance(600001);await assert.rejects(f.oauth.consent(flow.request,owner,'session'));});
test('denial redirects only to the registered callback and never creates a grant',async()=>{const f=fixture(),flow=await start(f),view=await f.oauth.consent(flow.request,owner,'session'),url=new URL(await f.oauth.approve({request:flow.request,csrf:view.csrf,allow:false},owner,'session'));assert.equal(url.searchParams.get('error'),'access_denied');assert.equal(url.searchParams.get('iss'),origin);assert.equal(f.grants.size,0);});
test('shared persistent rate limits work across OAuth service instances',async()=>{const f=fixture();for(let i=0;i<60;i++)await f.oauth.rate('test',60);await assert.rejects(f.oauth.rate('test',60),e=>e.status===429&&e.retryAfter>0);f.advance(60001);await f.oauth.rate('test',60);});

test('ChatGPT ui_locales is a bounded presentation hint and cannot expand authority',async()=>{const f=fixture();const flow=await start(f,{ui_locales:'en-US zh-Hans'});const view=await f.oauth.consent(flow.request,owner,'session');assert.equal(view.clientName,'Synthetic client');assert.ok(!JSON.stringify([...f.rows]).includes('ui_locales'));for(const value of ['https://evil.example','en-US;scope=notes','en-US '.repeat(9)])await assert.rejects(start(f,{ui_locales:value}));});

const annotationScopes=['content','annotations','highlight:write','annotation:write'];
test('requested annotation scopes require explicit browser consent and never expand old connections',async()=>{
 const f=fixture(),scope=annotationScopes.join(' ');
 assert.deepEqual(f.oauth.resourceMetadata().scopes_supported,[...annotationScopes,'reflection:read','reflection:write']);
 const flow=await approve(f,{scope},annotationScopes),token=await exchange(f,flow);
 assert.equal(token.scope,scope);assert.equal((await f.oauth.authenticate(token.access_token)).scope,scope);
 const readOnly=await approve(f,{scope}),readToken=await exchange(f,readOnly);assert.equal(readToken.scope,'content');
 const old=await start(f),view=await f.oauth.consent(old.request,owner,'session');
 await assert.rejects(f.oauth.approve({request:old.request,csrf:view.csrf,bookId:'own-book',allow:true,scopes:annotationScopes},owner,'session'));
 assert.equal((await f.oauth.consent(old.request,owner,'session')).requestedScopes.join(' '),'content');
});
test('consent rejects private data scopes, duplicate scopes and malformed scope selections',async()=>{
 for(const scopes of [['content','notes'],['content','content'],[],['annotation:write'],'content annotations']){
  const f=fixture(),flow=await start(f,{scope:annotationScopes.join(' ')}),view=await f.oauth.consent(flow.request,owner,'session');
  await assert.rejects(f.oauth.approve({request:flow.request,csrf:view.csrf,bookId:'own-book',allow:true,scopes},owner,'session'));
  assert.equal(f.grants.size,0);
 }
});

test('application metadata is account-scoped, credential-free and presentation-only',async()=>{
 const f=fixture(),flow=await approve(f),token=await exchange(f,flow);
 const before=JSON.stringify([...f.rows]),rows=await f.oauth.applications(owner);
 assert.equal(rows.length,1);assert.equal(rows[0].clientName,'Synthetic client');
 assert.deepEqual(Object.keys(rows[0]).sort(),['clientName','expiresAt','grantId']);
 assert.equal(Date.parse(rows[0].expiresAt)>Date.now(),true);
 assert.equal(JSON.stringify([...f.rows]),before,'Listing applications never mutates OAuth data');
 assert.deepEqual(await f.oauth.applications(other),[]);
 await assert.rejects(f.oauth.applications(null),error=>error.status===401);
 assert.ok(!JSON.stringify(rows).includes(token.access_token));assert.ok(!JSON.stringify(rows).includes(flow.client.client_id));
 const data=f.rows.get('mcp/oauth-v1');data.clients=[];
 assert.equal((await f.oauth.applications(owner))[0].clientName,null,'Unknown old clients are not assigned an invented name');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {createHostedAuth} from '../deploy/hosted-auth.mjs';
import {authFixture} from './auth-fixture.mjs';

const oldIssuer='https://old-auth.example.com/auth/v1';
const jwt=iss=>['fixture',Buffer.from(JSON.stringify({iss})).toString('base64url'),'fixture'].join('.');

test('concurrent uses of a migrated fresh access token refresh once against the new provider',async()=>{
 let refreshes=0;
 const f=authFixture({onProvider:({url,options,providerSession})=>{
  if(url.searchParams.get('grant_type')==='refresh_token'){
   refreshes++;return Response.json({...providerSession(),access_token:jwt('https://auth.example.com/auth/v1')});
  }
  if(url.pathname.endsWith('/user'))assert.notEqual(options.headers.Authorization,'Bearer '+jwt(oldIssuer));
 }});
 f.env.SUPABASE_MIGRATED_AUTH_ISSUER=oldIssuer;
 const auth=createHostedAuth({...f,store:f.store()}),session=await auth.signInPassword('reader@example.com','fixture-password');
 const row=[...f.rows.values()].find(r=>r.value.user).value;
 row.access=jwt(oldIssuer);assert.ok(row.accessExpiresAt>Date.now()+60000);
 assert.deepEqual((await Promise.all([auth.userFor(session.token),auth.userFor(session.token)])).map(u=>u?.id),['user-a','user-a']);
 assert.equal(refreshes,1);
});

test('migrated JWT claims never replace provider identity verification',async()=>{
 const f=authFixture({onProvider:({url,providerSession})=>url.searchParams.get('grant_type')==='refresh_token'
  ?Response.json({...providerSession(),user:{id:'another-user',email:'other@example.com'}}):undefined});
 f.env.SUPABASE_MIGRATED_AUTH_ISSUER=oldIssuer;
 const auth=createHostedAuth({...f,store:f.store()}),session=await auth.signInPassword('reader@example.com','fixture-password');
 const row=[...f.rows.values()].find(r=>r.value.user).value;row.access=jwt(oldIssuer);
 assert.equal(await auth.userFor(session.token),null);
 assert.equal(row.user.id,'user-a');
});

test('migration issuer must be a distinct exact HTTPS auth endpoint',()=>{
 const f=authFixture();
 for(const issuer of ['http://old.example.com/auth/v1','https://old.example.com/auth/v1?secret=x','https://auth.example.com/auth/v1','https://user:pass@old.example.com/auth/v1'])
  assert.throws(()=>createHostedAuth({...f,store:f.store(),env:{...f.env,SUPABASE_MIGRATED_AUTH_ISSUER:issuer}}));
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {startHostedServer} from '../apps/hosted/server.mjs';
import {contentSecurityPolicy} from '../server/content-security.mjs';
import {createPortal} from '../server/portal.mjs';

const pages=['shelf.html','shelf-embed.html'];
const assets=['shelf-links.mjs','shelf-publish.mjs','shelf-publish.css','public-shelf.mjs','public-shelf.css','public-shelf-catalog.mjs'];
const ancestor=policy=>policy.split(';').map(part=>part.trim()).filter(part=>part.startsWith('frame-ancestors '));

test('only the explicit anonymous shelf embed allows HTTPS parents',()=>{
  const normal=contentSecurityPolicy('/shelf.html',{});
  assert.equal(contentSecurityPolicy('/shelf-embed.html',{}),normal.replace("frame-ancestors 'none'","frame-ancestors https: 'self'"));
  for(const pathname of ['/shelf.html','/shelf-embed','/shelf-embed.html/','/SHELF-EMBED.html','/shelf-publish.mjs',
    '/api/shelf-projects','/','/read','/library','/_ui/library','/billing','/gift/example']){
    assert.deepEqual(ancestor(contentSecurityPolicy(pathname,{})),["frame-ancestors 'none'"],pathname);
  }
  assert.deepEqual(ancestor(contentSecurityPolicy('/gift-preview',{})),["frame-ancestors 'self'"]);
});

test('the Linux front door routes shelf documents through the CSP handler before the static fallback',async()=>{
  const proxy=await readFile(new URL('../apps/web/Caddyfile',import.meta.url),'utf8');
  const dynamic=proxy.match(/@dynamic path ([^\n]+)/)[1].split(/\s+/);
  for(const pathname of ['/shelf','/shelf.html','/shelf-embed','/shelf-embed.html','/api/*'])assert.ok(dynamic.includes(pathname),pathname);
  assert.match(proxy,/reverse_proxy @dynamic[\s\S]*try_files/);
  assert.match(proxy,/^\s*header \/shelf-embed\.html -X-Frame-Options$/m);
});

test('shelf software is included in the public release allowlist',async()=>{
  const approved=new Set(JSON.parse(await readFile(new URL('../release-files.json',import.meta.url),'utf8')));
  for(const file of [...pages,...assets])assert.ok(approved.has('app/'+file),file);
  assert.ok(approved.has('server/shelf-projects.mjs'));
});

test('hosted shelf pages and assets serve exact bytes without resolving a session',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'leafhour-shelf-routing-'));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  let sessionChecks=0;
  const auth={userFor:async()=>{sessionChecks++;return null;}};
  const env={READER_PUBLIC_ORIGIN:'https://leafhour.example',LEAFHOUR_DATA_DIR:dir,LEAFHOUR_SOURCE_COMMIT:'b'.repeat(40),LEAFHOUR_API_PORT:'0'};
  const {server,close}=await startHostedServer({
    env,storeFactory:()=>({}),authFactory:()=>auth,entryFactory:()=>()=>assert.fail('unexpected account entry'),
    portalFactory:()=>createPortal({dataDir:dir,publicOrigin:env.READER_PUBLIC_ORIGIN,allowLocal:false,
      authService:auth,disableBackground:true,catalogDir:null,env:{},translator:null,sendCode:null}),
  });
  t.after(close);
  // Reproduce a restrictive XFO default installed before the portal handler.
  server.prependListener('request',(_,res)=>res.setHeader('X-Frame-Options','SAMEORIGIN'));
  const base='http://127.0.0.1:'+server.address().port;
  for(const page of pages){
    const embed=page==='shelf-embed.html';
    for(const method of ['GET','HEAD']){
      const res=await fetch(base+'/'+page+'?id='+'A'.repeat(32),{method,headers:{cookie:'marginalia_session=synthetic'}});
      assert.equal(res.status,200);
      assert.match(res.headers.get('content-type'),/^text\/html/);
      assert.equal(res.headers.get('x-frame-options'),embed?null:'SAMEORIGIN');
      assert.deepEqual(ancestor(res.headers.get('content-security-policy')),[embed?"frame-ancestors https: 'self'":"frame-ancestors 'none'"]);
      assert.equal(res.headers.get('referrer-policy'),'no-referrer');
      assert.match(res.headers.get('x-robots-tag'),/noindex/);
      assert.equal(res.headers.has('set-cookie'),false);
      assert.equal(await res.text(),method==='HEAD'?'':await readFile(new URL('../app/'+page,import.meta.url),'utf8'));
    }
    assert.equal((await fetch(base+'/'+page,{method:'POST'})).status,405);
  }
  const mime={mjs:'text/javascript',css:'text/css',woff2:'font/woff2',webp:'image/webp',svg:'image/svg+xml'};
  for(const file of [...assets,'book-binding.mjs','book-binding.css','book-cover-artwork.mjs','book-cover-labels.mjs',
    'ui-locale-codec.mjs','typography.css','interface-tokens.css','brand-assets/leafhour-mark.svg',
    'fonts/newsreader/newsreader-var.woff2','book-covers/alice-320.webp']){
    const res=await fetch(base+'/'+file+'?v=1');
    assert.equal(res.status,200,file);
    assert.equal(res.headers.get('content-type').split(';')[0],mime[path.extname(file).slice(1)],file);
    assert.deepEqual(Buffer.from(await res.arrayBuffer()),await readFile(new URL('../app/'+file,import.meta.url)),file);
  }
  assert.equal(sessionChecks,0);
  for(const path of ['/shelf-embed','/shelf-embed.html/','/server/shelf-projects.mjs','/shelf-private.mjs']){
    const res=await fetch(base+path);
    assert.equal(res.status,404,path);
    assert.deepEqual(ancestor(res.headers.get('content-security-policy')),["frame-ancestors 'none'"]);
  }
});

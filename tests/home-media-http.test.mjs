import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createReaderServer} from '../server/server.mjs';

test('the homepage film supports Safari probes, seeking and revalidation without exposing other media',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-home-film-'));
 const server=await createReaderServer({bookPath:path.join(dir,'missing.json'),recordsPath:path.join(dir,'records.json'),allowLocal:false,env:{},translator:null,sendCode:null});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port;
 const filename='/brand-assets/product/leafhour.mp4',movie=base+filename;
 const bytes=await readFile(new URL('../app'+filename,import.meta.url));
 assert.equal(bytes.toString('ascii',4,8),'ftyp');
 const head=await fetch(movie,{method:'HEAD',headers:{Range:'bytes=0-1'}});
 assert.equal(head.status,200);
 assert.equal(head.headers.get('content-type'),'video/mp4');
 assert.equal(head.headers.get('accept-ranges'),'bytes');
 assert.equal(Number(head.headers.get('content-length')),bytes.length);
 assert.equal((await head.arrayBuffer()).byteLength,0);
 const tag=head.headers.get('etag');
 assert.match(tag,/^"[a-f0-9]{64}"$/);
 assert.match(head.headers.get('cache-control'),/no-cache/);
 for(const [range,start,end] of [['bytes=0-1',0,1],['bytes=32-127',32,127],['bytes=-16',bytes.length-16,bytes.length-1]]){
  const part=await fetch(movie,{headers:{Range:range,'If-Range':tag}});
  assert.equal(part.status,206);
  assert.equal(part.headers.get('content-type'),'video/mp4');
  assert.equal(part.headers.get('content-range'),`bytes ${start}-${end}/${bytes.length}`);
  assert.equal(part.headers.get('etag'),tag);
  assert.deepEqual(Buffer.from(await part.arrayBuffer()),bytes.subarray(start,end+1));
 }
 const stale=await fetch(movie,{headers:{Range:'bytes=0-1','If-Range':'"old"'}});
 assert.equal(stale.status,200);
 assert.deepEqual(Buffer.from(await stale.arrayBuffer()),bytes);
 const current=await fetch(movie,{headers:{'If-None-Match':'W/'+tag}});
 assert.equal(current.status,304);
 assert.equal(current.headers.get('etag'),tag);
 const invalid=await fetch(movie,{headers:{Range:'bytes='+bytes.length+'-'}});
 assert.equal(invalid.status,416);
 assert.equal(invalid.headers.get('content-range'),'bytes */'+bytes.length);
 assert.equal((await fetch(movie,{method:'POST'})).status,405);
 assert.equal((await fetch(base+'/brand-assets/product/private.mp4')).status,404);
 const card=await fetch(base+'/brand-assets/leafhour-social.jpg');
 assert.equal(card.status,200);
 assert.equal(card.headers.get('content-type'),'image/jpeg');
 assert.deepEqual(Buffer.from(await card.arrayBuffer()),await readFile(new URL('../app/brand-assets/leafhour-social.jpg',import.meta.url)));
 for(const locale of ['en','zh-Hans','zh-Hant','ja']){
  const track=await fetch(base+'/brand-assets/product/leafhour.'+locale+'.vtt');
  assert.equal(track.status,200,locale);
  assert.match(track.headers.get('content-type'),/^text\/vtt\b/);
  assert.match(await track.text(),/^WEBVTT\s+[\s\S]*-->/);
 }
 for(const file of ['product/leafhour.webp','riverbank.webp','riverbank-800.webp','riverbank-night.webp','riverbank-night-800.webp']){
  const url=base+'/brand-assets/'+file;
  const picture=await fetch(url);
  assert.equal(picture.status,200,file);
  assert.equal(picture.headers.get('content-type'),'image/webp');
  assert.equal(Buffer.from(await picture.arrayBuffer()).toString('ascii',8,12),'WEBP');
  assert.equal((await fetch(url,{headers:{'If-None-Match':picture.headers.get('etag')}})).status,304);
 }
});

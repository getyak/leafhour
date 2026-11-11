import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createReaderServer} from '../server/server.mjs';
import {homeDocument} from '../app/home-locale.mjs';

test('anonymous homepage audio serves the saved public bytes with audio MIME and no generation',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-home-audio-'));
 let generated=0;
 const server=await createReaderServer({bookPath:path.join(dir,'missing.json'),recordsPath:path.join(dir,'records.json'),allowLocal:false,env:{},translator:null,sendCode:null,bookAudioProvider:{available:true,synthesize:async()=>{generated++;throw Error('Preview must not synthesize');}}});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port,route='/brand-assets/audio/alice-opening.mp3';
 const expected=JSON.parse(await readFile(new URL('../app/brand-assets/audio/alice-opening.json',import.meta.url),'utf8'));
 const book=await server.portal.library.getBook(null,expected.source.bookId);
 const section=book.sections.find(section=>section.paragraphs.some(p=>p.id===expected.source.passageId));
 assert.equal(book.contentVersion,expected.source.contentVersion);
 assert.equal(section.chapterId,expected.source.chapterId);
 assert.equal(section.paragraphs.find(p=>p.id===expected.source.passageId).original,expected.transcript);
 assert.equal(expected.audio.sha256,'d79288ebdd7b3265190fcfee4e9a252ac05d98dbeee3eaa07780b494bc6610a3','the promoted recording keeps its audited identity');
 assert.equal(expected.cues.map(cue=>cue.text).join(''),expected.transcript,'timed phrases preserve every character of the original');
 assert.equal(expected.cues[0].start,0);
 assert.equal(expected.timing.audioSha256,expected.audio.sha256);
 for(const [index,cue] of expected.cues.entries()){
  assert.ok(cue.start>=0&&cue.start<expected.audio.durationSeconds);
  if(index)assert.ok(cue.start>expected.cues[index-1].start);
 }
 const source=await readFile(new URL('../app/home.html',import.meta.url),'utf8');
 for(const locale of ['en','zh-Hans','zh-Hant','ja']){
  const html=homeDocument(source,locale),start=html.indexOf('<section class="story-listening"'),listening=html.slice(start,html.indexOf('</section>',start));
  assert.equal(/<blockquote\b[^>]*>([\s\S]*?)<\/blockquote>/.exec(listening)?.[1],expected.transcript,locale+' keeps the recording transcript');
  assert.ok([...listening.matchAll(/<a\b[^>]*href="([^"]+)"/g)].some(([,href])=>{
   const url=new URL(href.replaceAll('&amp;','&'),'http://localhost');
   return url.pathname==='/read'&&url.searchParams.get('book')===expected.source.bookId&&url.searchParams.get('passage')===expected.source.passageId&&url.searchParams.get('layer')==='original';
  }),locale+' links to the narrated original passage');
 }
 const response=await fetch(base+route);
 assert.equal(response.status,200);
 assert.equal(response.headers.get('content-type'),'audio/mpeg');
 const bytes=Buffer.from(await response.arrayBuffer());
 assert.equal(bytes.length,expected.audio.bytes);
 assert.equal(createHash('sha256').update(bytes).digest('hex'),expected.audio.sha256);
 assert.equal(response.headers.get('accept-ranges'),'bytes');
 for(const [range,start,end]of [['bytes=0-1',0,1],['bytes=100-',100,bytes.length-1],['bytes=-16',bytes.length-16,bytes.length-1],['bytes=0-999999999999999999999',0,bytes.length-1],['bytes=-999999999999999999999',0,bytes.length-1]]){
  const part=await fetch(base+route,{headers:{Range:range}});
  assert.equal(part.status,206,range);
  assert.equal(part.headers.get('content-type'),'audio/mpeg');
  assert.equal(part.headers.get('content-range'),`bytes ${start}-${end}/${bytes.length}`);
  assert.equal(Number(part.headers.get('content-length')),end-start+1);
  assert.deepEqual(Buffer.from(await part.arrayBuffer()),bytes.subarray(start,end+1));
 }
 for(const range of [`bytes=${bytes.length}-`,'bytes=9-3','bytes=-0','bytes=999999999999999999999-']){
  const invalid=await fetch(base+route,{headers:{Range:range}});
  assert.equal(invalid.status,416,range);assert.equal(invalid.headers.get('content-range'),'bytes */'+bytes.length);
  assert.equal((await invalid.arrayBuffer()).byteLength,0);
 }
 for(const headers of [{Range:'items=0-1'},{Range:'bytes=0-1,4-5'},{Range:'bytes=0-1','If-Range':'"unverified-previous-file"'}]){
  const full=await fetch(base+route,{headers});assert.equal(full.status,200);assert.deepEqual(Buffer.from(await full.arrayBuffer()),bytes);
 }
 const head=await fetch(base+route,{method:'HEAD'});
 assert.equal(head.status,200);assert.equal(head.headers.get('content-type'),'audio/mpeg');
 assert.equal(Number(head.headers.get('content-length')),bytes.length);assert.equal((await head.arrayBuffer()).byteLength,0);
 const rangedHead=await fetch(base+route,{method:'HEAD',headers:{Range:'bytes=0-1'}});
 assert.equal(rangedHead.status,200);assert.equal(Number(rangedHead.headers.get('content-length')),bytes.length);
 assert.equal((await rangedHead.arrayBuffer()).byteLength,0);
 const manifest=await (await fetch(base+'/brand-assets/audio/alice-opening.json')).json();
 assert.deepEqual(manifest,expected);
 assert.equal((await fetch(base+route,{method:'POST'})).status,405);
 assert.equal((await fetch(base+'/brand-assets/audio/private.mp3')).status,404);
 assert.equal(generated,0);
});

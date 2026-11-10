import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createReaderServer} from '../server/server.mjs';
import {chapterDisplayTitle} from '../app/book-presentation.mjs';
test('self-hosted browser graphs can fetch public editorial presentation without exposing private paths',async()=>{
 const root=await mkdtemp(path.join(tmpdir(),'leafhour-presentation-http-'));
 const server=await createReaderServer({recordsPath:path.join(root,'records.json'),portalDataDir:path.join(root,'portal'),env:{},allowLocal:false,chatGenerator:null,companionGenerator:null});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 try{
  const origin='http://127.0.0.1:'+server.address().port;
  for(const file of ['book-presentation.mjs','catalog-editorial-copy.mjs','home-reading-example.mjs']){
   const response=await fetch(origin+'/'+file);
   assert.equal(response.status,200,file);assert.match(response.headers.get('content-type'),/javascript/);
   assert.match(await response.text(),/export /);
  }
  assert.equal((await fetch(origin+'/.env')).status,404);
  const books=await server.portal.library.list(null),alice=books.find(book=>book.bookId==='gutenberg-alice');
  const firstChapter=alice.chapterIndex.find(chapter=>chapter.kind==='body');
  assert.equal(firstChapter.titleAttribution,'editorial_navigation');
  assert.equal(chapterDisplayTitle(alice,firstChapter,'en'),'Down the Rabbit-Hole');
 }finally{await new Promise(resolve=>server.close(resolve));await rm(root,{recursive:true,force:true});}
});

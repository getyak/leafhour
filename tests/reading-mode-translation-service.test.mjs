import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';

test('on-device viewport requests can save two passages in parallel and keep directory titles separate',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'reading-mode-translation-'));
 t.after(()=>rm(dir,{recursive:true,force:true}));
 const reader={id:'viewport-reader'},other={id:'other-reader'};
 const held=new Map(),started=Promise.withResolvers(),calls=[];
 const library=await createLibraryService({dataDir:dir,catalogDir:null,translator:async input=>{
  calls.push(input);
  if(input.kind==='chapter_title')return {literal:'Premier chapitre',interpretive:'Première partie'};
  const reply=Promise.withResolvers();
  held.set(input.passageId,reply);
  if(held.size===2)started.resolve();
  return reply.promise;
 }});
 const book=await library.importDocument(reader,{filename:'sample.txt',bytes:Buffer.from('First paragraph.\n\nSecond paragraph.\n\nThird paragraph.')});
 const [first,second,third]=book.sections.flatMap(section=>section.paragraphs);
 const request={expectedContentVersion:book.contentVersion,targetLanguage:'fr',fillMissing:true};
 const firstRequest=library.translate(reader,book.bookId,first.id,request);
 const secondRequest=library.translate(reader,book.bookId,second.id,request);
 await started.promise;
 try{
  await assert.rejects(library.translate(reader,book.bookId,third.id,request),{status:429});
  await assert.rejects(library.translate(reader,book.bookId,first.id,request),{code:'translation_busy'});
 }finally{
  held.get(second.id).resolve({literal:'Deuxième paragraphe',interpretive:'Second paragraphe'});
  held.get(first.id).resolve({literal:'Premier paragraphe',interpretive:'Le premier paragraphe'});
  await Promise.all([firstRequest,secondRequest]);
 }

 const chapter=book.chapters[0],titleID='chapter-title:'+chapter.id;
 await assert.rejects(library.translate(other,book.bookId,titleID,request),{status:404});
 await assert.rejects(library.translate(reader,book.bookId,titleID,{...request,expectedContentVersion:'another-edition'}),{status:409});
 assert.equal(calls.length,2);
 const title=await library.translate(reader,book.bookId,titleID,request);
 assert.equal(title.id,titleID);
 assert.deepEqual(calls.at(-1).passages,[{id:titleID,original:chapter.title.en||chapter.title.zh}]);
 const manifest=await library.readingManifest(reader,book.bookId);
 assert.equal(manifest.chapters[0].titleTranslations.fr,'Première partie');
 assert.deepEqual(manifest.chapters[0].title,chapter.title);
 const loaded=await library.readingChapter(reader,book.bookId,chapter.id,book.contentVersion,{targetLanguage:'fr'});
 assert.deepEqual(loaded.sections.flatMap(section=>section.paragraphs).map(row=>row.id),[first.id,second.id,third.id]);
 assert.deepEqual(loaded.sections.flatMap(section=>section.paragraphs).slice(0,2).map(row=>row.translations.literal.text),['Premier paragraphe','Deuxième paragraphe']);
 assert.equal((await library.translate(reader,book.bookId,titleID,request)).translations.literal.text,'Premier chapitre');
 assert.equal(calls.length,3,'reading the cached title does not call the provider again');
});

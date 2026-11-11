import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {zipSync,strToU8} from 'fflate';
import {inferSourceLanguage,chineseOriginalOnly} from '../app/source-language.mjs';
import {createLibraryService} from '../server/library-service.mjs';
import {digest} from '../server/document-import.mjs';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';
import {createBookAudioService} from '../server/book-audio-service.mjs';
import {createChapterReadStore} from '../server/chapter-read-store.mjs';
import {pcmWav} from './audio-fixture.mjs';

const japanese='ある日の事でございます。御釈迦様は極楽の蓮池のふちを、一人でぶらぶら御歩きになっていらっしゃいました。';
for(const [label,text,want]of [
 ['Japanese with Han',japanese,'ja'],['Hiragana','こんにちは。これはおはなしです。','ja'],
 ['Katakana','オーディオブック・テスト','ja'],['half-width Katakana','ｵｰﾃﾞｨｵﾌﾞｯｸ','ja'],
 ['Chinese','天地玄黄，宇宙洪荒。','zh'],['Chinese punctuation','你好。「天地」与、世界。','zh'],
 ['Chinese with Latin terms','AI 辅助阅读与学习。','zh'],['English','A quiet morning beside the lake.','en'],['empty sample','','en'],
])test('source inference preserves '+label,()=>assert.equal(inferSourceLanguage(text),want));

test('Japanese original remains eligible for translation instead of being treated as Chinese-only',()=>{
 const book={sourceLanguage:inferSourceLanguage(japanese),sections:[{paragraphs:[{original:japanese}]}]};
 assert.equal(chineseOriginalOnly(book),false);
});

const owner={id:'language-fixture-owner'};
async function libraryFixture(t){
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-source-language-')),dataDir=path.join(dir,'library'),work=[];
 t.after(async()=>{await Promise.all(work);await rm(dir,{recursive:true,force:true});});
 return {dir,dataDir,work,library:await createLibraryService({dataDir,catalogDir:null})};
}
function japaneseEpub(){
 const files={mimetype:'application/epub+zip','META-INF/container.xml':'<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
  'OPS/book.opf':'<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>蜘蛛の糸</dc:title><dc:language>ja</dc:language></metadata><manifest><item id="body" href="body.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="body"/></spine></package>',
  'OPS/body.xhtml':'<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>蜘蛛の糸</h1><p>'+japanese+'</p></body></html>'};
 return Buffer.from(zipSync(Object.fromEntries(Object.entries(files).map(([name,text])=>[name,strToU8(text)])),{level:0}));
}

test('Japanese EPUB import and library responses carry the original language into saved audio clips',async t=>{
 const f=await libraryFixture(t),book=await f.library.importDocument(owner,{filename:'japanese.epub',bytes:japaneseEpub()});
 assert.equal(book.sourceLanguage,'ja');
 assert.equal((await f.library.getBook(owner,book.bookId)).sourceLanguage,'ja');
 assert.equal((await f.library.readingView(owner,book.bookId)).sourceLanguage,'ja');
 assert.equal((await f.library.list(owner))[0].sourceLanguage,'ja');
 assert.equal((await f.library.list(owner,{metadataOnly:true}))[0].sourceLanguage,'ja');
 const audio=createBookAudioService({store:createIngestionStorage({dataDir:path.join(f.dir,'audio')}),getBook:(user,id)=>f.library.getBook(user,id),schedule:promise=>f.work.push(promise),
  provider:{available:true,provider:'fixture',model:'fixture',voice:'fixture',configFingerprint:'source-language-fixture',synthesize:async()=>({bytes:pcmWav(),mimeType:'audio/wav'})}});
 const job=await audio.prepare(owner,book.bookId,{contentVersion:book.contentVersion,chapterId:book.chapters[0].id,variant:'original',scope:'chapter',idempotencyKey:'japanese-original'});
 assert.ok(job.clips.length>0);assert.ok(job.clips.every(clip=>clip.language==='ja'));
 assert.equal((await audio.getManifest(owner,book.bookId,job.editionId)).language,'ja');
});

test('old private Japanese metadata is corrected on reading and normal listing without changing saved source or identities',async t=>{
 const f=await libraryFixture(t),book=await f.library.importDocument(owner,{filename:'old-japanese.txt',bytes:Buffer.from(japanese)}),file=path.join(f.dataDir,'users',digest(owner.id),'books',digest(book.bookId)+'.json'),indexFile=path.join(f.dataDir,'users',digest(owner.id),'index.json');
 const stored=JSON.parse(await readFile(file,'utf8'));stored.sourceLanguage='zh';await writeFile(file,JSON.stringify(stored));
 const index=JSON.parse(await readFile(indexFile,'utf8'));index.books[0].sourceLanguage='zh';await writeFile(indexFile,JSON.stringify(index));
 const before=await readFile(file,'utf8'),indexBefore=await readFile(indexFile,'utf8'),fresh=await createLibraryService({dataDir:f.dataDir,catalogDir:null});
 const read=await fresh.getBook(owner,book.bookId);assert.equal(read.sourceLanguage,'ja');assert.equal((await fresh.readingView(owner,book.bookId)).sourceLanguage,'ja');
 assert.equal((await fresh.list(owner))[0].sourceLanguage,'ja');
 assert.deepEqual(read.sections,stored.sections);assert.deepEqual(read.chapters,stored.chapters);assert.equal(read.contentVersion,stored.contentVersion);assert.equal(read.bookId,stored.bookId);
 assert.equal(await readFile(file,'utf8'),before);assert.equal(await readFile(indexFile,'utf8'),indexBefore);
});

for(const large of [false,true])test(`old persisted Japanese ${large?'partial':'complete'} reading snapshot corrects its language without rewriting cached source`,async t=>{
 const f=await libraryFixture(t),source=large?(japanese+'\n\n').repeat(2200):japanese;
 const imported=await f.library.importDocument(owner,{filename:'cached-japanese.txt',bytes:Buffer.from(source)});
 const canonicalFile=path.join(f.dataDir,'users',digest(owner.id),'books',digest(imported.bookId)+'.json');
 const legacyBook={...await f.library.getBook(owner,imported.bookId),sourceLanguage:'zh'};
 const legacy=createChapterReadStore({dataDir:f.dataDir,loadBook:async()=>legacyBook,catalogFingerprint:()=>null});
 await legacy.writing(canonicalFile,async()=>{});
 const old=await legacy.manifest(owner,imported.bookId);
 const base=path.join(f.dataDir,'users',digest(owner.id),'reading',digest(imported.bookId));
 const paths=[canonicalFile,path.join(base,'manifest.json'),...Object.values(old.chapters).map(hash=>path.join(base,'chapters',hash+'.json')),
  ...(old.aggregate?[path.join(base,'complete',old.aggregate+'.json')]:[])];
 const storedPaths=paths.map((file,index)=>index===0?file:path.join(f.dataDir,'chapter-store',digest(file)+'.json'));
 assert.equal(JSON.parse(await readFile(storedPaths[1],'utf8')).snapshot.book.sourceLanguage,'zh','Fixture stores the original legacy metadata even if returned metadata is corrected');
 const before=await Promise.all(storedPaths.map(file=>readFile(file,'utf8')));
 const fresh=await createLibraryService({dataDir:f.dataDir,catalogDir:null});
 assert.equal((await fresh.getBook(owner,imported.bookId)).sourceLanguage,'ja');
 const manifest=await fresh.readingManifest(owner,imported.bookId),view=await fresh.readingView(owner,imported.bookId);
 assert.equal(manifest.sourceLanguage,'ja');assert.equal(view.sourceLanguage,'ja');
 assert.equal(manifest.readingCache.snapshotId,old.id);assert.equal(view.readingCache.snapshotId,old.id);
 assert.deepEqual(manifest.readingCache.chapters,{...old.chapters});assert.deepEqual(view.readingCache.chapters,{...old.chapters});
 assert.equal(view.contentVersion,imported.contentVersion);assert.equal(view.bookId,imported.bookId);
 assert.equal(Boolean(view.reading?.partial),large);
 assert.deepEqual(await Promise.all(storedPaths.map(file=>readFile(file,'utf8'))),before,'Metadata correction must leave canonical and immutable source/cache bytes intact');
});

for(const variant of ['Chinese punctuation','public catalog','missing original sample'])test('cached language correction preserves '+variant,async t=>{
 const f=await libraryFixture(t),source=variant==='Chinese punctuation'?'你好。「天地」与、世界。':japanese;
 const imported=await f.library.importDocument(owner,{filename:'negative-language.txt',bytes:Buffer.from(source)});
 const book={...await f.library.getBook(owner,imported.bookId),sourceLanguage:'zh',visibility:variant==='public catalog'?'public':'private'};
 const options={dataDir:f.dataDir,loadBook:async()=>book,catalogFingerprint:()=>variant==='public catalog'?'synthetic-public-fingerprint':null};
 const cache=createChapterReadStore(options);
 await cache.writing(path.join(f.dataDir,'users',digest(owner.id),'books',digest(book.bookId)+'.json'),async()=>{});
 await cache.manifest(owner,book.bookId);
 const key=path.join(f.dataDir,'users',digest(owner.id),'reading',digest(book.bookId),'manifest.json');
 const file=path.join(f.dataDir,'chapter-store',digest(key)+'.json');
 if(variant==='missing original sample'){
  const row=JSON.parse(await readFile(file,'utf8'));row.snapshot.introductionSections=[];await writeFile(file,JSON.stringify(row));
 }
 const before=await readFile(file,'utf8'),fresh=createChapterReadStore({...options,loadBook:async()=>{throw Error('A valid persisted cache must not rebuild');}});
 const snapshot=await fresh.manifest(owner,book.bookId);
 assert.equal(snapshot.book.sourceLanguage,'zh');assert.equal((await fresh.complete(owner,book.bookId,snapshot)).sourceLanguage,'zh');
 assert.equal(await readFile(file,'utf8'),before);
});

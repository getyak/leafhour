import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {articleUrl,createArticleReader,extractWebArticle} from '../server/web-article.mjs';
import {createLibraryService} from '../server/library-service.mjs';

const url='https://publisher.example/essays/local-reading';
const paragraph='A good reading system makes the scope of every operation clear. Independent snapshots can preserve personal notes when the publisher edits the original. These design choices affect how a reader can recover an earlier source.';
function document(text=paragraph){
 return '<html><head><title>Local reading</title><meta name="author" content="Test Author"><meta property="article:published_time" content="2026-09-01"></head><body><nav>Navigation menu</nav><main><article><h1>Local reading</h1><p>'+text+'</p><h2>Source snapshots</h2><p>'+text+'</p><p>The final sentence remains independently addressable.</p></article></main></body></html>';
}

test('extracts source metadata, headings and independent paragraphs without retaining page markup',()=>{
 const item=extractWebArticle(document(),new URL(url));
 assert.equal(item.url,url);assert.equal(item.title,'Local reading');assert.equal(item.author,'Test Author');
 assert.equal(item.extracted.publicationDate,'2026-09-01');
 const {text,blocks}=item.extracted.pages[0];
 assert.deepEqual(blocks.map(block=>block.headingTitle||null),[null,'Source snapshots',null,null]);
 for(const block of blocks)assert.equal(text.slice(block.textOffset,block.textOffset+block.text.length),block.text);
 assert.ok(!text.includes('<article')&&!text.includes('Navigation menu'));
 assert.throws(()=>extractWebArticle(document().replace('</head>','<script type="application/ld+json">{"isAccessibleForFree":false}</script></head>'),new URL(url)),{status:422});
});

test('normalizes public links and validates each fetch boundary',async()=>{
 assert.equal(articleUrl(url+'?utm_source=feed#quote').href,url);
 assert.throws(()=>articleUrl('file:///example'),{status:400});
 assert.throws(()=>articleUrl('https://username:secret@publisher.example/'),{status:400});
 const addresses=[{address:'93.184.215.14',family:4}];
 const calls=[];
 const reader=createArticleReader({resolve:async()=>addresses,fetchSource:async(target,options)=>{
  calls.push(target.href);
  assert.deepEqual(options.addresses,addresses);
  if(calls.length===1)return new Response(null,{status:301,headers:{location:url}});
  return new Response(document(),{headers:{'content-type':'text/html; charset=utf-8'}});
 }});
 assert.equal((await reader('https://publisher.example/redirect')).url,url);
 assert.deepEqual(calls,['https://publisher.example/redirect',url]);
 const nonPublic=createArticleReader({resolve:async()=>[{address:'127.0.0.1',family:4}],fetchSource:()=>assert.fail('must reject before requesting')});
 await assert.rejects(nonPublic(url),{status:400});
 const nonArticle=createArticleReader({resolve:async()=>addresses,fetchSource:async()=>new Response('{}',{headers:{'content-type':'application/json'}})});
 await assert.rejects(nonArticle(url),{status:422});
});

test('article import preserves the original version and does not restore an archived article',async t=>{
 const dataDir=await mkdtemp(path.join(tmpdir(),'leafhour-article-'));t.after(()=>rm(dataDir,{recursive:true,force:true}));
 const user={id:'local-article-owner'},other={id:'local-article-other'};
 const library=await createLibraryService({dataDir,catalogDir:null,coverGenerator:()=>assert.fail('no cover generation'),onBookImported:()=>assert.fail('no audio generation')});
 const article=extractWebArticle(document(),new URL(url));
 const [first,second]=await Promise.all([library.importArticle(user,article),library.importArticle(user,article)]);
 assert.equal(first.bookId,second.bookId);assert.deepEqual([first.status,second.status].sort(),['existing','imported']);
 const book=await library.getBook(user,first.bookId);
 assert.equal(book.source.kind,'article');assert.equal(book.source.url,url);
 assert.equal(book.sections[1].paragraphs.length,3);
 assert.equal((await library.readingManifest(user,book.bookId)).source.kind,'article');
 assert.equal((await library.getOriginal(user,book.bookId)).bytes.toString(),article.bytes.toString());
 await library.addComment(user,book.bookId,{id:'article-note',passageId:book.sections[0].paragraphs[0].id,text:'My source note'});
 const updated=extractWebArticle(document(paragraph+' New material.'),new URL(url));
 assert.equal((await library.importArticle(user,updated)).status,'existing');
 assert.equal((await library.getBook(user,book.bookId)).contentVersion,book.contentVersion);
 assert.equal((await library.records(user,book.bookId)).comments.length,1);
 await assert.rejects(library.getBook(other,book.bookId),{status:404});
 await library.archiveBook(user,book.bookId,{baseRevision:0});
 assert.equal((await library.importArticle(user,article)).status,'archived');
 assert.equal((await library.list(user)).length,0);
});

test('a publisher body keeps minified table rows, code and references while discarding surrounding widgets',async t=>{
 const html=document().replace('<article>', '<article><header>Reading time</header><div class="post-content">').replace('</article>',
   '<h2 id="table">Notes<a hidden>#</a></h2><div class="toc">Contents</div><p aria-hidden="true">Hidden</p>'+
   '<table><thead><tr><th>Left<th>Right<tbody><tr><td>One<td>Two<tr><td>Three<td>Four</table>'+
   '<pre class="mermaid">flowchart TD\n A --> B</pre><pre><code>key:\n  name: value</code></pre>'+
   '<p><a href="/ref?utm_source=x#part">Citation</a><a href="javascript:bad()">unsafe</a></p>'+
   '<p><img alt="Diagram" src="/img.png"><img alt="" src="/track"></p></div><footer>Next post</footer></article>');
 const article=extractWebArticle(html,new URL(url));
 const {text,blocks}=article.extracted.pages[0];
 assert.doesNotMatch(text,/Contents|Reading time|Hidden|flowchart|Next post|Notes#/);
 assert.match(text,/Left \| Right\n\nOne \| Two\n\nThree \| Four\n\nkey:\n  name: value/);
 for(const block of blocks)assert.equal(text.slice(block.textOffset,block.textOffset+block.text.length),block.text);
 const dataDir=await mkdtemp(path.join(tmpdir(),'article-refs-'));t.after(()=>rm(dataDir,{recursive:true,force:true}));
 const user={id:'local-article-owner'},library=await createLibraryService({dataDir,catalogDir:null});
 const {bookId}=await library.importArticle(user,article);
 const book=await library.getBook(user,bookId);
 const rows=book.sections.flatMap(s=>s.paragraphs);
 assert.equal(rows.find(p=>p.original.startsWith('key:')).source.presentation,'preformatted');
 assert.deepEqual(rows.flatMap(p=>p.source.articleLinks||[]).map(link=>[link.kind,link.url]),[
   ['diagram',url+'#table'],['link','https://publisher.example/ref#part'],['image','https://publisher.example/img.png']
 ]);
});

test('hard breaks, multi-paragraph quotations and nested list items remain readable',()=>{
 const html=document().replace('</article>','<blockquote><p>Published on Friday</p><p>Second thought</p></blockquote>'+
   '<p><strong>Part one</strong><br>Part two<br><em>Part three</em></p>'+
   '<ul><li>Main point<ul><li>Detail one</li><li>Detail two</li></ul></li></ul></article>');
 const page=extractWebArticle(html,new URL(url)).extracted.pages[0];
 assert.match(page.text,/Published on Friday\n\nSecond thought/);
 assert.match(page.text,/Part one\nPart two\nPart three/);
 assert.match(page.text,/Main point\nDetail one\nDetail two/);
 for(const block of page.blocks)assert.equal(page.text.slice(block.textOffset,block.textOffset+block.text.length),block.text);
});

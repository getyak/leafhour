import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {homeDocument} from '../app/home-locale.mjs';
import {sampleForLocale,sampleSource,sampleSourceUrl} from '../app/home-sample.mjs';
const source=readFileSync(new URL('../app/home.html',import.meta.url),'utf8');

test('English website demonstrates a Chinese original with an English interpretation, even without JavaScript',()=>{
 const html=homeDocument(source,'en'),entry=sampleForLocale('en');
 assert.equal(entry.code,'en');assert.equal(sampleSource(entry).bookId,'gutenberg-tao-te-ching-zh');
 assert.match(html,/<p class="sample-original" lang="zh-Hant">道可道，非常道。名可名，非常名。<\/p>/);
 assert.ok(html.includes(entry.text));assert.match(html,/sample-footer[\s\S]*?book=gutenberg-tao-te-ching-zh/);
 assert.doesNotMatch(html,/src="\/brand-assets\/product\/(?:web-reader|web-translation|ios-listening)/);
 assert.match(html,/English interpretation/);assert.match(html,/AI draft/);
 assert.match(html,/<div id="featured-books" class="book-grid"><a[^>]*book=gutenberg-tao-te-ching-zh/);
 assert.match(html,/English editions with opening audio/);
 for(const [,href]of html.matchAll(/<a\b[^>]*href="(\/read\?[^"]+)"/g)){
  const url=new URL(href.replaceAll('&amp;','&'),'http://localhost');
  if(url.searchParams.has('layer'))assert.ok(url.searchParams.get('passage'),'an explicit layer is a passage citation, never a book-only entry');
 }
});
test('excerpt actions preserve the exact source passage and decorative examples have no keyboard links',()=>{
 for(const locale of ['en','ja','zh-Hans','zh-Hant']){
  const entry=sampleForLocale(locale),url=new URL(sampleSourceUrl(entry),'http://localhost');
  assert.equal(url.searchParams.get('passage'),sampleSource(entry).passageId);
  const html=homeDocument(source,locale);
  const sample=html.match(/<section class="story-reading" id="how">([\s\S]*?)<\/section>/)[1];
  const citations=[...sample.matchAll(/<a\b[^>]*href="([^"]+)"/g)];
  assert.equal(citations.length,1);
  const citation=new URL(citations[0][1].replaceAll('&amp;','&'),'http://localhost');
  assert.equal(citation.searchParams.get('book'),sampleSource(entry).bookId);
  assert.equal(citation.searchParams.get('passage'),sampleSource(entry).passageId);
  assert.equal(citation.searchParams.get('ui'),locale);
 }
 const html=homeDocument(source,'en'),figure=html.match(/<figure class="platform-illustration" aria-hidden="true">([\s\S]*?)<\/figure>/)?.[1];
 assert.ok(figure);assert.doesNotMatch(figure,/<a\b|<button\b/);
});
test('Japanese and Chinese websites keep the actual English source and demonstrate their own target language',()=>{
 for(const locale of ['ja','zh-Hans','zh-Hant']){
  const entry=sampleForLocale(locale),html=homeDocument(source,locale);
  assert.equal(sampleSource(entry).lang,'en');assert.equal(sampleSource(entry).bookId,'gutenberg-alice');
  assert.ok(html.includes(entry.text));assert.ok(html.includes('lang="'+locale+'">'+entry.text));
 }
 const japanese=homeDocument(source,'ja');
 assert.doesNotMatch(japanese,/src="\/brand-assets\/product\/(?:web-reader|web-translation|ios-listening)/);
});
test('public homepage localization does not rewrite original catalog books or sample translations',()=>{
 const data=readFileSync(new URL('../catalog/world/tao-te-ching-zh.json',import.meta.url),'utf8');
 const book=JSON.parse(data),original=book.chapters[0].paragraphs[0];
 assert.ok(original.startsWith(sampleSource(sampleForLocale('en')).text));
 for(const locale of ['en','ja','zh-Hans','zh-Hant'])homeDocument(source,locale);
 assert.equal(readFileSync(new URL('../catalog/world/tao-te-ching-zh.json',import.meta.url),'utf8'),data);
});

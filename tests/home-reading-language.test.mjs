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
 assert.doesNotMatch(html.split('<section class="experience-platforms"')[0],/src="\/brand-assets\/product\/(?:web-reader|web-translation|ios-listening)/);
 assert.match(html,/English interpretation/);assert.match(html,/AI draft/);
 assert.match(html,/<div id="featured-books" class="book-grid"><a[^>]*book=gutenberg-tao-te-ching-zh/);
 assert.match(html,/English editions with opening audio/);
 for(const [,href]of html.matchAll(/<a\b[^>]*href="(\/read\?[^"]+)"/g)){
  const url=new URL(href.replaceAll('&amp;','&'),'http://localhost');
  if(url.searchParams.has('layer'))assert.ok(url.searchParams.get('passage'),'an explicit layer is a passage citation, never a book-only entry');
 }
});
test('excerpt actions preserve the exact source passage in each locale',()=>{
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
});
test('Japanese and Chinese websites keep the actual English source and demonstrate their own target language',()=>{
 for(const locale of ['ja','zh-Hans','zh-Hant']){
  const entry=sampleForLocale(locale),html=homeDocument(source,locale);
  assert.equal(sampleSource(entry).lang,'en');assert.equal(sampleSource(entry).bookId,'gutenberg-alice');
  assert.ok(html.includes(entry.text));assert.ok(html.includes('lang="'+locale+'">'+entry.text));
 }
 const japanese=homeDocument(source,'ja');
 assert.doesNotMatch(japanese.split('<section class="experience-platforms"')[0],/src="\/brand-assets\/product\/(?:web-reader|web-translation|ios-listening)/);
});
test('public homepage localization does not rewrite original catalog books or sample translations',()=>{
 const data=readFileSync(new URL('../catalog/world/tao-te-ching-zh.json',import.meta.url),'utf8');
 const book=JSON.parse(data),original=book.chapters[0].paragraphs[0];
 assert.ok(original.startsWith(sampleSource(sampleForLocale('en')).text));
 for(const locale of ['en','ja','zh-Hans','zh-Hant'])homeDocument(source,locale);
 assert.equal(readFileSync(new URL('../catalog/world/tao-te-ching-zh.json',import.meta.url),'utf8'),data);
});

test('platform previews keep the actual captures and a localized link to the Alice excerpt',()=>{
 for(const locale of ['en','ja','zh-Hans','zh-Hant']){
  const html=homeDocument(source,locale);
  const platforms=html.match(/<section class="experience-platforms"[\s\S]*?<\/section>/)[0];
  assert.equal([...platforms.matchAll(/name="home-platform"/g)].length,3);
  assert.equal([...platforms.matchAll(/\bchecked\b/g)].length,1);
  for(const [platform,asset] of [
   ['web','web-translation.webp'],['ios','ios-listening.webp'],['macos','reading-room-900.webp']
  ]){
   assert.ok(platforms.includes('for="preview-'+platform+'"'));
   assert.ok(platforms.includes('platform-preview-'+platform+'"'));
   const image='/brand-assets/product/'+asset;
   const suffix=platform==='macos'?'\\?v=[a-f0-9]{12}':'';
   const urlPattern=image.replace(/\./g,'\\.')+suffix;
   assert.match(platforms,new RegExp('href="'+urlPattern+'"'));
   assert.match(platforms,new RegExp('src="'+urlPattern+'"'));
   assert.ok(readFileSync(new URL('../app'+image,import.meta.url)).length>0);
  }
  assert.ok(platforms.includes('href="/'+({'zh-Hans':'zh-hans','zh-Hant':'zh-hant'}[locale]||locale)+'/beta#macos"'));
  assert.ok(platforms.includes('book=gutenberg-alice&amp;passage=01b38ea4c710a84b-p00008&amp;layer=original&amp;ui='+locale));
 }
});

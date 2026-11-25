import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {publicBookPresentationData,generatedPublicBookPresentationSource,outputPath} from '../scripts/ios/generate-public-book-presentation.mjs';

test('native public display table matches all reviewed Web catalog editions and baselines',async()=>{
 const data=await publicBookPresentationData();
 const catalog=JSON.parse(await readFile(new URL('../catalog/manifest.json',import.meta.url),'utf8'));
 assert.deepEqual(Object.keys(data),catalog.map(entry=>entry.id));
 const kieu=data['wikisource-truyen-kieu'];
 assert.equal(kieu.originalTitle,'Truyện Kiều');
 assert.equal(kieu.labels['zh-Hans'].title,'金云翘传');
 assert.deepEqual(kieu.chapters,[]);
 assert.equal(await readFile(outputPath,'utf8'),await generatedPublicBookPresentationSource());
 for(const entry of Object.values(data)){
  assert.deepEqual(Object.keys(entry.labels),['zh-Hans','en','ja']);
  for(const label of Object.values(entry.labels))for(const field of ['title','author','description','scopeNote'])assert.ok(label[field].trim());
 }
 assert.equal(data['gutenberg-alice'].labels.en.title,'Alice’s Adventures in Wonderland');
 assert.equal(data['gutenberg-alice'].labels.ja.title,'不思議の国のアリス');
 const chapter=data['gutenberg-alice'].chapters.find(row=>row.id==='ch01');
 assert.deepEqual(chapter,{id:'ch01',title:'掉进兔子洞',originalTitle:'Down the Rabbit-Hole',structure:'source_chapters',number:1,kind:'body'});
 assert.equal(Object.values(data).filter(row=>row.chapters.length).length,3);
 assert.ok(!JSON.stringify(data).includes('Alice was beginning to get very tired'));
});

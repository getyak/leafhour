import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {sampleForLocale,sampleSource} from '../app/home-sample.mjs';
import {fixture} from './annotation-dom-fixture.mjs';
import {closeReadingFor,mountCloseReading} from '../app/reader-close-reading.mjs';
import {hasEncounteredRabbit,passageReadingCues,rabbitReadingContext,rabbitSourcePassages,uniqueQuoteRange,watchQuote} from '../app/reader-close-reading-source.mjs';

test('the editorial note resolves to one exact passage in the public Alice edition',async t=>{
  const dataDir=await mkdtemp(path.join(tmpdir(),'leafhour-close-reading-'));
  t.after(()=>rm(dataDir,{recursive:true,force:true}));
  const library=await createLibraryService({dataDir});
  const book=await library.getBook(null,'gutenberg-alice');
  const passages=book.sections.flatMap(section=>section.paragraphs.map(passage=>({...passage,chapterId:section.chapterId})));
  const sample=sampleSource(sampleForLocale('zh-Hans'));
  assert.ok(passages.find(p=>p.id===sample.passageId).original.includes(sample.text));
  const matches=passages.filter(passage=>closeReadingFor(book,passage,'en'));
  assert.deepEqual(matches.map(passage=>passage.id),['01b38ea4c710a84b-p00010']);
  const [passage]=matches;
  const note=closeReadingFor(book,passage,'zh-Hans');
  const {start,end}=uniqueQuoteRange(passage.original,note.quote);
  assert.equal(passage.original.slice(start,end),'took a watch out of its waistcoat-pocket');
  assert.notEqual(passage.translations.literal.text,passage.translations.interpretive.text);
  assert.match(note.title,/怀表/);
  await t.test('immersive readers can scroll to the inline return without pinning progress',()=>{
    const {document,win}=fixture('<body><button id="open-book-info"></button><section id="'+passage.id+'"><button class="close-reading-marker"></button></section></body>');
    const anchor={passageId:passage.id,offset:42};
    let restored;
    const reader=mountCloseReading({document,getBook:()=>book,getLocale:()=>'zh-Hans',getPassage:()=>passage,
      translate:key=>key,beforeOpen(){},onClose(){},pagination:{active:false},
      captureAnchor:()=>anchor,restoreAnchor:value=>{restored=value;}});
    reader.open(passage.id);
    const back=document.querySelector('.close-reading-return'),cue=document.querySelector('.close-reading-marker');
    back.getClientRects=()=>[];
    const locate=()=>document.querySelector('.close-reading-text-button').dispatchEvent(new Event('click'));
    locate();
    assert.equal(reader.progressAnchor,anchor);assert.ok(cue.hidden);
    win.scrollY+=160;reader.onScroll();
    assert.equal(reader.progressAnchor,undefined);assert.equal(back.hidden,false);
    back.dispatchEvent(new Event('click'));
    assert.equal(restored,anchor);assert.equal(cue.hidden,false);assert.ok(document.querySelector('dialog').open);
    locate();
    document.getElementById(passage.id).getBoundingClientRect=()=>({top:-400,bottom:-1});
    win.scrollY+=400;reader.onScroll();
    assert.ok(back.hidden);assert.equal(cue.hidden,false);
  });
  for(const locale of ['zh-Hant','ja','en'])assert.notEqual(closeReadingFor(book,passage,locale).title,note.title);
  assert.equal(closeReadingFor({...book,visibility:'private'},passage,'en'),null);
  assert.equal(closeReadingFor({...book,contentVersion:'different'},passage,'en'),null);
  assert.equal(closeReadingFor(book,{...passage,chapterId:'ch02'},'en'),null);
  assert.equal(closeReadingFor(book,{...passage,original:note.quote+' '+passage.original},'en'),null);
  assert.equal(closeReadingFor(book,{...passage,original:'Revised paragraph'},'en'),null);
});

test('the White Rabbit facts stop at the exact original character boundary',async t=>{
  const dataDir=await mkdtemp(path.join(tmpdir(),'leafhour-character-context-'));
  t.after(()=>rm(dataDir,{recursive:true,force:true}));
  const library=await createLibraryService({dataDir});
  const book=await library.getBook(null,'gutenberg-alice');
  const chapter=book.sections.find(section=>section.chapterId==='ch01');
  const lookup=id=>chapter.paragraphs.find(passage=>passage.id.endsWith(id));
  const first=lookup('p00009'),watch=lookup('p00010');
  const firstRange=uniqueQuoteRange(first.original,'a White Rabbit with pink eyes ran close by her.');
  const watchRange=uniqueQuoteRange(watch.original,watchQuote);
  const facts=(passage,end)=>rabbitReadingContext(book,{passageId:passage.id,end});
  assert.deepEqual(facts(first,firstRange.end-1),[]);
  assert.deepEqual(facts(first,firstRange.end).map(fact=>fact.key),['first']);
  assert.deepEqual(facts(watch,watchRange.end-1).map(fact=>fact.key),['first']);
  assert.deepEqual(facts(watch,watchRange.end).map(fact=>fact.key),['first','watch']);
  assert.deepEqual(facts(watch,watch.original.length+1),[]);
  assert.deepEqual(facts({id:'no-such-passage'},3),[]);
  for(const fact of facts(watch,watchRange.end)){
    const source=chapter.paragraphs.find(passage=>passage.id===fact.passageId);
    assert.equal(source.original.slice(fact.start,fact.end),fact.quote);
  }
  const later=book.sections.find(section=>section.chapterId==='ch02').paragraphs[2];
  assert.deepEqual(facts(later,later.original.length).map(fact=>fact.key),['first','watch']);
  assert.equal(hasEncounteredRabbit(book,first.id),false);
  assert.equal(hasEncounteredRabbit(book,watch.id),true);
  assert.equal(hasEncounteredRabbit(book,later.id),true);
  assert.deepEqual(rabbitSourcePassages(book,{passageId:first.id}),[]);
  assert.deepEqual(rabbitSourcePassages(book,{passageId:watch.id}),[first.id]);
  assert.deepEqual(rabbitSourcePassages(book,{passageId:later.id}),[first.id,watch.id]);
  assert.deepEqual(rabbitReadingContext(book,{passageId:watch.id}).map(fact=>fact.key),['first']);
  const placeholders=structuredClone(book);
  for(const p of placeholders.sections.find(section=>section.chapterId==='ch01').paragraphs){delete p.original;p.unloaded=true;}
  assert.deepEqual(rabbitSourcePassages(placeholders,{passageId:later.id}),[first.id,watch.id]);
  assert.deepEqual(rabbitReadingContext(placeholders,{passageId:later.id}),[]);
  assert.deepEqual(rabbitReadingContext({...book,contentVersion:'another-edition'},{passageId:watch.id,end:watchRange.end}),[]);
  assert.deepEqual(rabbitReadingContext({...book,visibility:'private'},{passageId:watch.id,end:watchRange.end}),[]);
  assert.deepEqual(passageReadingCues(book,{...first,chapterId:'ch01'}).map(cue=>cue[2]),['openCharacter']);
  assert.deepEqual(passageReadingCues(book,{...watch,chapterId:'ch01'}).map(cue=>cue[2]),['openIllustration','open','openCharacter']);
  assert.equal(passageReadingCues(book,{...watch,chapterId:'ch01',original:'No source here'}),null);
});

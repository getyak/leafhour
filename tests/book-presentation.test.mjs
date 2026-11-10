import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {bookPresentation,chapterDisplayTitle} from '../app/book-presentation.mjs';

const entry=JSON.parse(readFileSync(new URL('../catalog/manifest.json',import.meta.url),'utf8')).find(row=>row.id==='gutenberg-alice');
const alice=()=>({bookId:entry.id,visibility:'public',contentVersion:'source-version',title:{zh:entry.title,en:entry.originalTitle},author:entry.author,description:entry.description,source:{scopeNote:entry.scopeNote},sections:[{paragraphs:[{id:'p1',original:'A real opening sentence.'}]}]});

test('public editorial descriptions localize while personal overrides and validated AI introductions stay literal',()=>{
 const book=alice(),snapshot=JSON.stringify(book),english=bookPresentation(book,'en');
 assert.equal(english.title,'Alice’s Adventures in Wonderland');assert.ok(english.description.trim());assert.ok(english.scopeNote.trim());assert.doesNotMatch(english.description+'\n'+english.scopeNote,/\p{Script=Han}/u);assert.equal(JSON.stringify(book),snapshot);
 const personal={...book,description:'我自己的简介 {ui.language.label}',source:{scopeNote:'我保存的版本说明'}};
 assert.equal(bookPresentation(personal,'en').description,personal.description);assert.equal(bookPresentation(personal,'en').scopeNote,personal.source.scopeNote);
 const ai={...book,description:'',introduction:{kind:'leafhour-book-introduction',schemaVersion:1,origin:'ai',status:'draft',model:'deepseek-flash',scope:'opening-sample',contentVersion:book.contentVersion,text:'Saved AI draft 保留原样',createdAt:'2026-11-10T00:00:00Z',sourcePassageIds:['p1']}};
 assert.equal(bookPresentation(ai,'ja').description,'Saved AI draft 保留原样');
 const privateBook={...book,visibility:'private'};assert.equal(bookPresentation(privateBook,'en').title,entry.title);assert.equal(bookPresentation(privateBook,'en').description,entry.description);assert.equal(bookPresentation(privateBook,'en').scopeNote,entry.scopeNote);
});

test('editorial chapter labels follow UI language while authored Chinese and imported headings retain their exact text',()=>{
 const book=alice(),chapter={id:'ch01',number:1,kind:'body',titleAttribution:'editorial_navigation',title:{zh:'掉进兔子洞',en:'Down the Rabbit-Hole'}};
 assert.equal(chapterDisplayTitle(book,chapter,'en'),'Down the Rabbit-Hole');assert.equal(chapterDisplayTitle(book,chapter,'ja'),'Down the Rabbit-Hole');assert.equal(chapterDisplayTitle(book,chapter,'zh-Hans'),'掉进兔子洞');
 const original={...chapter,titleAttribution:'source',title:{zh:'第一回　宴桃園豪傑三結義',en:'An unrelated editorial alias'}};
 assert.equal(chapterDisplayTitle({...book,sourceLanguage:'zh'},original,'en'),'第一回　宴桃園豪傑三結義');
 assert.equal(chapterDisplayTitle({...book,visibility:'private'},chapter,'en'),'掉进兔子洞');
 const imported={...chapter,titleAttribution:'source',title:{zh:'An original chapter — unchanged',en:''}};
 assert.equal(chapterDisplayTitle({...book,visibility:'private'},imported,'ja'),'An original chapter — unchanged');
});

test('recognized automatic navigation labels localize without renaming original chapter content',()=>{
 const book={...alice(),visibility:'private',source:{structure:'automatic_groups'}},chapter={number:2,title:{zh:'阅读片段 2',en:''}},before=JSON.stringify(chapter);
 assert.equal(chapterDisplayTitle(book,chapter,'en'),'Reading fragment 2');assert.equal(chapterDisplayTitle(book,chapter,'ja'),'読書区分 2');assert.equal(JSON.stringify(chapter),before);
 assert.equal(chapterDisplayTitle(book,{...chapter,title:{zh:'阅读片段 2 — 作者原题',en:''}},'en'),'阅读片段 2 — 作者原题');
});

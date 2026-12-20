import test from 'node:test';
import assert from 'node:assert/strict';
import {originalSelectionParts,mountReaderSelectionOriginal} from '../app/reader-selection-original.mjs';
import {fixture} from './annotation-dom-fixture.mjs';

const book={bookId:'b',contentVersion:'v1',sourceLanguage:'en',chapters:[{id:'c',number:1}],sections:[{chapterId:'c',number:1,paragraphs:[{id:'p1',original:'First 🌱 sentence. Second sentence.',translations:{interpretive:{text:'第一句。第二句。'}}},{id:'p2',original:'Literal **user Markdown** stays literal.',translations:{interpretive:{text:'另一段。'}}}]}]};
const snapshot=parts=>({bookId:'b',contentVersion:'v1',chapterId:'c',parts});
test('source inspection preserves an exact original slice and immutable snapshot',()=>{
 const source=book.sections[0].paragraphs[0].original,start=source.indexOf('🌱'),end=source.indexOf(' Second');
 const quote=snapshot([{passageId:'p1',language:'en',variant:'interpretive',start,end,text:source.slice(start,end)}]),before=structuredClone(quote);
 assert.deepEqual(originalSelectionParts(book,quote),[{passageId:'p1',language:'en',start,end,text:source.slice(start,end),wholePassage:false}]);
 assert.deepEqual(quote,before);
});
test('translated multi-passage selection uses full original context without invented offsets',()=>{
 const quote=snapshot([{passageId:'p1',language:'zh',variant:'interpretive',start:0,end:3,text:'第一句'},{passageId:'p2',language:'zh',variant:'interpretive',start:0,end:4,text:'另一段。'}]);
 const parts=originalSelectionParts(book,quote);
 assert.deepEqual(parts.map(part=>[part.passageId,part.start,part.end,part.wholePassage]),[['p1',0,book.sections[0].paragraphs[0].original.length,true],['p2',0,book.sections[0].paragraphs[1].original.length,true]]);
 assert.equal(parts[1].text,'Literal **user Markdown** stays literal.');
});
test('source inspection refuses wrong book, version and altered text',()=>{
 const quote=snapshot([{passageId:'p1',language:'en',variant:'interpretive',start:0,end:5,text:'First'}]);
 for(const patch of [{bookId:'other'},{contentVersion:'v2'},{parts:[{...quote.parts[0],text:'wrong'}]}])assert.throws(()=>originalSelectionParts(book,{...quote,...patch}));
});
test('mounted source view uses public emphasis, keeps private Markdown literal, and closes on ownership changes',()=>{
 for(const visibility of ['public','private']){
  const {document}=fixture('<body><dialog id="source"></dialog><div id="content"></div></body>'),dialog=document.getElementById('source'),content=document.getElementById('content');
  const current=structuredClone(book);current.visibility=visibility;current.source={format:'txt'};current.sections[0].paragraphs[0].original='A _bold_ sentence.';
  const text=current.sections[0].paragraphs[0].original,quote=snapshot([{passageId:'p1',language:'en',start:0,end:text.length,text}]);let opened=0,visible=true;
  const view=mountReaderSelectionOriginal({document,dialog,content,listen:(node,event,handler)=>node.addEventListener(event,handler),write:(node,id)=>{node.textContent=id;},getBook:()=>current,getExcerpt:()=>quote,isVisible:()=>visible,onOpen:()=>opened++});
  view.open();assert.equal(dialog.open,true);assert.equal(opened,1);assert.equal(content.querySelector('blockquote').textContent,text);assert.equal(content.querySelectorAll('em').length,visibility==='public'?1:0);assert.equal(content.querySelectorAll('.source-syntax').length,visibility==='public'?2:0);
  document.dispatchEvent(new Event('reader:session-changed'));assert.equal(dialog.open,false);assert.equal(content.textContent,'');
  visible=false;assert.throws(()=>view.open());assert.equal(dialog.open,false);view.dispose();
 }
});

test('comparison shows the exact original selection and the two independent saved paragraph translations',()=>{
 const {document}=fixture('<body><dialog id="source"></dialog><div id="content"></div></body>');
 const dialog=document.getElementById('source'),content=document.getElementById('content'),current=structuredClone(book);
 current.sections[0].paragraphs[0].translations={literal:{text:'第一句（直译）。第二句。',status:'draft'},interpretive:{text:'先读这一句，然后是下一句。',status:'reviewed'}};
 const quote=snapshot([{passageId:'p1',language:'en',variant:'interpretive',start:0,end:5,text:'First'}]);
 let returned=0;
 const view=mountReaderSelectionOriginal({document,dialog,content,listen:(node,event,handler)=>node.addEventListener(event,handler),write:(node,id)=>{node.textContent=id;},getBook:()=>current,getExcerpt:()=>quote,isVisible:()=>true,onOpen:()=>{},getReturnToReading:()=>()=>returned++});
 view.open();
 assert.equal(content.querySelector('blockquote').textContent,'First');
 assert.deepEqual(content.querySelectorAll('[data-translation-variant]').map(node=>[node.dataset.translationVariant,node.textContent]),[['literal','第一句（直译）。第二句。'],['interpretive','先读这一句，然后是下一句。']]);
 const [label,draft]=content.querySelectorAll('h3')[0].children;
 assert.equal(draft.textContent,'share.artifact.draftSuffix');
 label.textContent='Literal reading';
 assert.equal(content.querySelector('h3').textContent,'Literal readingshare.artifact.draftSuffix');
 dialog.close();assert.equal(returned,1);
 view.open();document.dispatchEvent(new Event('reader:jump'));
 assert.equal(returned,1);assert.equal(content.textContent,'');
});

test('comparison keeps a translated excerpt exact and describes unavailable variants without fallback text',()=>{
 const {document}=fixture('<body><dialog id="source"></dialog><div id="content"></div></body>');
 const dialog=document.getElementById('source'),content=document.getElementById('content'),current=structuredClone(book);
 const quote=snapshot([{passageId:'p1',language:'zh',variant:'interpretive',start:0,end:3,text:'第一句'}]);
 const view=mountReaderSelectionOriginal({document,dialog,content,listen:(node,event,handler)=>node.addEventListener(event,handler),write:(node,id)=>{node.textContent=id;},getBook:()=>current,getExcerpt:()=>quote,isVisible:()=>true,onOpen:()=>{}});
 view.open();
 assert.deepEqual(content.querySelectorAll('blockquote').map(node=>node.textContent),['第一句',current.sections[0].paragraphs[0].original]);
 assert.equal(content.querySelectorAll('[data-translation-variant]').length,1);
 assert.ok(content.textContent.includes('reader.selection.noTranslation'));
});

test('translated selections offer source comparison while original selections stay quiet',async()=>{
 const {excerptNeedsSourceComparison}=await import('../app/share-model.mjs');
 const original=snapshot([{passageId:'p1',language:'en',variant:'interpretive',start:0,end:5,text:'First'}]);
 const translated=snapshot([{passageId:'p1',language:'zh',variant:'interpretive',start:0,end:3,text:'第一句'}]);
 assert.equal(excerptNeedsSourceComparison(original),false);
 assert.equal(excerptNeedsSourceComparison(translated),true);
 assert.equal(excerptNeedsSourceComparison({...original,parts:[...original.parts,...translated.parts]}),true);
 assert.equal(excerptNeedsSourceComparison(null),false);
 assert.equal(excerptNeedsSourceComparison({}),false);
});
test('excerpt toolbar keeps one translation entry and hides paragraph switches while selecting',async()=>{
 const {readFile}=await import('node:fs/promises');
 const css=await readFile(new URL('../app/reader-annotations.css',import.meta.url),'utf8');
 assert.match(css,/\.paragraph-tools\[data-excerpt=true\]>:is\(#show-xray,#show-original,#show-annotations,#translate-passage\)\{display:none!important\}/);
 const source=await readFile(new URL('../app/reader.js',import.meta.url),'utf8');
 assert.match(source,/\$\('selection-view-original'\)\.hidden=!excerptNeedsSourceComparison\(excerpt\)/);
 assert.ok(source.includes("import {captureDOMSelection,excerptNeedsSourceComparison,paragraphSnapshot,validateExcerpt} from './share-model.mjs';"));
 const html=await readFile(new URL('../app/index.html',import.meta.url),'utf8');
 assert.equal((html.match(/id="selection-view-original"/g)||[]).length,1,'one compare-source entry');
});

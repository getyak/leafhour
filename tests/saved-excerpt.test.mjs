import test from 'node:test';
import assert from 'node:assert/strict';
import {normalizeHighlight, resolveSavedHighlight, saveHighlight} from '../app/highlights.mjs';

const book={bookId:'a',contentVersion:'v1',sections:[{chapterId:'ch',paragraphs:[{
 id:'p',original:'😀原文',translations:{literal:{text:'😀同じ訳'}},
 translationsByLanguage:{ja:{literal:{text:'😀同じ訳'}},en:{literal:{text:'😀saved'}}}
}]}]};
const input=(id,targetLanguage,text='同じ訳')=>({id,bookId:'a',contentVersion:'v1',chapterId:'ch',parts:[{
 passageId:'p',language:'zh',variant:'literal',start:2,end:2+text.length,text,...(targetLanguage?{targetLanguage}:{})
}]});
const entry={highlight:'ja',passageId:'p',contentVersion:'v1',layer:'literal',targetLanguage:'ja'};

test('another translation target is exact-checked, persisted and deduplicated separately from legacy Chinese',()=>{
 const rows=[];
 const legacy=saveHighlight(rows,input('legacy'),book);
 const japanese=saveHighlight(rows,input('ja','ja'),book);
 assert.equal(japanese.parts[0].targetLanguage,'ja');
 assert.equal(saveHighlight(rows,input('ja-retry','ja'),book).id,japanese.id);
 assert.equal(saveHighlight(rows,input('zh','zh'),book).id,legacy.id);
 assert.equal(rows.length,2);
 assert.throws(()=>normalizeHighlight(input('stale','en'),book));
 assert.throws(()=>normalizeHighlight(input('invalid','invented'),book));
});

test('a saved selection opens only inside its own live record and source identity',()=>{
 const rows=[saveHighlight([],input('ja','ja'),book)];
 const records={bookId:'a',highlights:rows};
 assert.equal(resolveSavedHighlight(entry,records,book)?.id,'ja');
 assert.equal(resolveSavedHighlight({...entry,layer:'original'},records,book),null);
 assert.equal(resolveSavedHighlight(entry,{...records,bookId:'other'},book),null);
 rows[0].deletedAt='2026-12-01T12:00:00Z';
 assert.equal(resolveSavedHighlight(entry,records,book),null);
});

test('annotation keeps alternate target identity even when two translations contain the same words',async()=>{
 const {readingChatQuoteFromExcerpt,normalizeReadingChatQuote,validateCurrentReadingChatQuote,annotationQuoteOptions}=await import('../app/reading-chat-quote.mjs');
 const fixture=structuredClone(book);
 for(const pair of [fixture.sections[0].paragraphs[0].translations,fixture.sections[0].paragraphs[0].translationsByLanguage.ja])pair.literal.status='draft';
 const saved=saveHighlight([],input('ja','ja'),fixture);
 const quote=readingChatQuoteFromExcerpt(saved,fixture,undefined,annotationQuoteOptions);
 assert.equal(quote.parts[0].targetLanguage,'ja');
 assert.throws(()=>normalizeReadingChatQuote(quote));
 assert.deepEqual(validateCurrentReadingChatQuote(quote,fixture,annotationQuoteOptions),quote);
 fixture.sections[0].paragraphs[0].translationsByLanguage.ja.literal.text='😀changed';
 assert.throws(()=>validateCurrentReadingChatQuote(quote,fixture,annotationQuoteOptions),{status:409});
});

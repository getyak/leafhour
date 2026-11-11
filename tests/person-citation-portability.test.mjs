import test from 'node:test';
import assert from 'node:assert/strict';
import {portableChatTurns} from '../app/portable-chat.mjs';
test('all person citations in a valid stored answer survive backup, including more than twenty four',()=>{
 const book={bookId:'one',contentVersion:'v1',sections:[{chapterId:'c1',paragraphs:[{id:'p1',original:'Source'}]}]};
 const refs=Array.from({length:25},(_,n)=>({personId:'writer',revision:1,sourceId:'source-'+n,title:'Source',url:'https://example.org/source/'+n}));
 const turn={id:'question',origin:'user',text:'Explain this writer.',passageId:'p1',contentVersion:'v1',createdAt:'2026-10-28T00:00:00Z',status:'completed',answer:{kind:'conversation',origin:'ai',summary:'A reading response.',sourceRefs:[],recommendations:[],personSources:refs}};
 assert.deepEqual(portableChatTurns({kind:"marginalia-reader-chat",schemaVersion:1,bookId:"one",turns:[turn]},book)[0].answer.personSources,refs);
});

test('versioned text-layer links and incomplete-evidence qualification survive portable restoration',()=>{
 const book={bookId:'one',contentVersion:'v1',sections:[{chapterId:'c1',paragraphs:[{id:'p1',original:'Source',translations:{literal:{text:'译文',status:'draft'}}}]}]};
 const url='/read?book=one&passage=p1&contentVersion=v1&layer=literal';
 const turn={id:'question',origin:'user',text:'Explain.',passageId:'p1',contentVersion:'v1',createdAt:'2026-11-11T00:00:00Z',status:'completed',evidenceIncomplete:true,answer:{kind:'conversation',origin:'ai',summary:'[Translation]('+url+')',sourceRefs:[{bookId:'one',chapterId:'c1',passageId:'p1',contentVersion:'v1',layer:'literal',quote:'译文',url}],recommendations:[]}};
 const restored=portableChatTurns({kind:'marginalia-reader-chat',schemaVersion:1,bookId:'one',turns:[turn]},book)[0];
 assert.equal(restored.evidenceIncomplete,true);assert.equal(restored.answer.sourceRefs[0].url,url);assert.equal(restored.answer.summary,turn.answer.summary);
 const legacy={...turn,evidenceIncomplete:undefined,activity:[{tool:'reader_search',status:'failed'}]};
 assert.equal(portableChatTurns({kind:'marginalia-reader-chat',schemaVersion:1,bookId:'one',turns:[legacy]},book)[0].evidenceIncomplete,true,'older failed receipts retain qualification before their activity log is omitted');
 assert.equal(portableChatTurns({kind:'marginalia-reader-chat',schemaVersion:1,bookId:'one',turns:[{...legacy,activity:{}}]},book)[0].evidenceIncomplete,undefined,'non-array legacy activity is ignored without a TypeError');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {translationDirection} from '../server/translation-languages.mjs';
import {createContinuousTranslation} from '../server/continuous-translation.mjs';

const owner={id:'first-owner'};
const book={bookId:'book-a',contentVersion:'v1',sourceLanguage:'vi',chapters:[
 {id:'first',kind:'body'},{id:'current',kind:'body'},{id:'following',kind:'body'},
],sections:[
 {chapterId:'first',paragraphs:[{id:'previous',original:'Một dòng.'}]},
 {chapterId:'current',paragraphs:[{id:'p1',original:'Trăm năm.'},{id:'p2',original:'Hai dòng.'}]},
 {chapterId:'following',paragraphs:[{id:'p3',original:'Ba dòng.'}]},
]};
function fixture({charged=false,beforeGenerate=async()=>{},recover,now}={}){
 const source=structuredClone(book), data=new Map(),calls=[];
 const store={
  async read(key,fallback){return structuredClone(data.get(key)??fallback);},
  async mutate(key,fallback,change){const row=structuredClone(data.get(key)??fallback);const result=change(row);data.set(key,row);return structuredClone(result);},
 };
 const library={translationAvailable:true,async getBook(){return structuredClone(source);}};
 const generate=async(_owner,_id,input,authorize)=>{
  assert.equal(await authorize(),true);
  await beforeGenerate(input);
  assert.equal(await authorize(),true);
  const passage=source.sections.flatMap(s=>s.paragraphs).find(p=>p.id===input.passageId);
  calls.push(input.passageId);
  passage.translationsByLanguage={ja:{literal:{text:'逐語訳'},interpretive:{text:'意訳'}}};
 };
 const service=()=>createContinuousTranslation({store,library,generate,recover,now,unitPrice:()=>charged?1_000_000:0});
 return {service,calls,source};
}
const request={chapterId:'current',contentVersion:'v1',targetLanguage:'ja',maxUnits:0};

test('source hints accept Vietnamese and omitted source stays automatic',()=>{
 assert.deepEqual(translationDirection({original:'Trăm năm.'},{sourceLanguage:'vi',targetLanguage:'zh'}),{sourceLanguage:'vi',targetLanguage:'zh'});
 assert.deepEqual(translationDirection({original:'Trăm năm.'},{targetLanguage:'zh'}),{sourceLanguage:'auto',targetLanguage:'zh'});
});

test('mixed books skip known Chinese originals within a Chinese translation job',async()=>{
 const f=fixture({charged:true}),service=f.service();
 f.source.sourceLanguage='zh';
 f.source.sections[1].paragraphs[0].original='这是已经用中文写成的一段正文。';
 f.source.sections[1].paragraphs[1].original='An English passage in the same book.';
 f.source.sections[2].paragraphs[0].original='这里继续保留中文原句。';
 const input={...request,targetLanguage:'zh',maxUnits:1_000_000};

 const quote=await service.preview(owner,'book-a',input);
 assert.equal(quote.total,3);
 assert.equal(quote.maxUnits,1_000_000);
 await service.start(owner,'book-a',input);
 for(let i=0;i<3;i++)await service.tick();

 const result=await service.view(owner,'book-a');
 assert.equal(result.state,'done');
 assert.equal(result.completed,1);
 assert.equal(result.skipped,2);
 assert.deepEqual(f.calls,['p2']);
});

test('a durable task resumes across service instances, keeps chapter order and ignores prior chapters',async()=>{
 const f=fixture(), first=f.service();
 const started=await first.start(owner,'book-a',request);
 assert.equal((await first.start(owner,'book-a',request)).id,started.id);
 assert.equal(await first.view({id:'other-owner'},'book-a'),null);
 await first.tick();
 await first.pause(owner,'book-a',started.id);
 const restarted=f.service();
 await restarted.tick();
 assert.deepEqual(f.calls,['p1']);
 await restarted.resume(owner,'book-a',started.id);
 await restarted.tick();
 await restarted.tick();
 const status=await restarted.view(owner,'book-a','following');
 assert.equal(status.state,'done');
 assert.equal(status.completed,3);
 assert.equal(status.pairs[0].translations.literal.text,'逐語訳');
 assert.deepEqual(f.calls,['p1','p2','p3']);
});

test('a metered task rejects an unapproved ceiling and refuses a changed source',async()=>{
 const f=fixture({charged:true}),service=f.service();
 const quote=await service.preview(owner,'book-a',request);
 assert.equal(quote.maxUnits,3_000_000);
 await assert.rejects(service.start(owner,'book-a',request),{status:402});
 await service.start(owner,'book-a',{...request,maxUnits:quote.maxUnits});
 f.source.contentVersion='v2';
 await service.tick();
 assert.equal((await service.view(owner,'book-a')).state,'blocked');
 assert.deepEqual(f.calls,[]);
});

test('stopping an in-flight passage lets it settle and a new task can continue without repeating it',async()=>{
 const entered=Promise.withResolvers(),finish=Promise.withResolvers();
 const f=fixture({beforeGenerate:async input=>{if(input.passageId==='p1'){entered.resolve();await finish.promise;}}});
 const first=f.service();
 const job=await first.start(owner,'book-a',request);
 const processing=first.tick();
 await entered.promise;
 await first.stop(owner,'book-a',job.id);
 finish.resolve();
 await processing;
 assert.deepEqual(f.calls,['p1']);
 assert.equal((await first.view(owner,'book-a')).state,'stopped');
 const replacement=await first.start(owner,'book-a',request);
 assert.notEqual(replacement.id,job.id);
 await first.tick();
 await first.tick();
 await first.tick();
 assert.deepEqual(f.calls,['p1','p2','p3']);
});

test('a paused task occupies the account slot until explicitly stopped',async()=>{
 const f=fixture(),service=f.service();
 const job=await service.start(owner,'book-a',request);
 await service.pause(owner,'book-a',job.id);
 await assert.rejects(service.start(owner,'book-b',request),{status:409});
 await service.stop(owner,'book-a',job.id);
 assert.equal((await service.start(owner,'book-b',request)).state,'running');
});

test('an uncertain metered attempt never sends a replacement before ledger reconciliation',async()=>{
 let clock=1000,terminal=false,previousRequestId,attempts=0;
 const f=fixture({charged:true,now:()=>clock,beforeGenerate:async input=>{
  if(++attempts===1){previousRequestId=input.id;throw Error('lost acknowledgement');}
 },recover:async(_user,_book,requestId,price,saved)=>{
  assert.equal(requestId,previousRequestId);
  assert.equal(price,1_000_000);
  assert.equal(saved,false);
  return terminal;
 }});
 const service=f.service();
 await service.start(owner,'book-a',{...request,maxUnits:3_000_000});
 await service.tick();
 assert.equal((await service.view(owner,'book-a')).reason,'outcome_unknown');
 clock+=30000;
 await service.tick();
 assert.equal(attempts,1);
 terminal=true;
 clock+=30000;
 await service.tick();
 clock+=15000;
 await service.tick();
 assert.equal(attempts,2);
 assert.deepEqual(f.calls,['p1']);
});

test('a translated reading view explains when its current chapter still shows the original',async()=>{
 const {translationViewNotice}=await import('../app/reader-continuous-translation.mjs');
 const source={chapters:[{id:'one'},{id:'two'}],sections:[
  {chapterId:'one',paragraphs:[{original:'Trăm năm.',translationsByLanguage:{en:{literal:{text:'One hundred years.'}}}}]},
  {chapterId:'two',paragraphs:[{original:'Taiwan.',translations:{interpretive:{text:'台湾。'}}}]},
 ]};
 const view={book:source,chapterId:'one',mode:'zh',variant:'interpretive',targetLanguage:'zh'};
 assert.equal(translationViewNotice(view),'showingOriginal');
 assert.equal(translationViewNotice({...view,mode:'parallel',job:{state:'running',chapterId:'one',targetLanguage:'zh'}}),'awaitingTranslation');
 assert.equal(translationViewNotice({...view,job:{state:'running',chapterId:'two',targetLanguage:'zh'}}),'showingOriginal');
 assert.equal(translationViewNotice({...view,job:{state:'running',chapterId:'one',targetLanguage:'en'}}),'showingOriginal');
 assert.equal(translationViewNotice({...view,variant:'literal',targetLanguage:'en'}),null);
 assert.equal(translationViewNotice({...view,chapterId:'two'}),null);
 assert.equal(translationViewNotice({...view,mode:'en'}),null);
});

test('an anchored run resumes from the selected passage and keeps its quoted scope',async()=>{
 const f=fixture({charged:true}),first=f.service(),selected={...request,passageId:'p2',maxUnits:2_000_000};
 assert.equal((await first.preview(owner,'book-a',selected)).maxUnits,2_000_000);
 await assert.rejects(first.preview(owner,'book-a',{...selected,passageId:'previous'}),{status:404});
 const started=await first.start(owner,'book-a',selected);
 assert.equal(started.passageId,'p2');
 assert.equal((await first.start(owner,'book-a',selected)).id,started.id);
 await assert.rejects(first.start(owner,'book-a',{...selected,passageId:'p1'}),{status:409});
 await first.tick();
 const restarted=f.service();
 await restarted.tick();
 assert.deepEqual(f.calls,['p2','p3']);
 assert.equal((await restarted.view(owner,'book-a')).state,'done');
});

test('a translated passage lower in the same chapter cannot hide an earlier missing passage',async()=>{
 const {translationViewNotice}=await import('../app/reader-continuous-translation.mjs');
 const source=structuredClone(book),[earlier,later]=source.sections[1].paragraphs;
 later.translations={interpretive:{text:'已有译文'}};
 const view={book:source,chapterId:'current',mode:'parallel',variant:'interpretive',targetLanguage:'zh',job:{state:'running',chapterId:'current',passageId:later.id,targetLanguage:'zh'}};
 assert.equal(translationViewNotice({...view,passageId:earlier.id}),'showingOriginal');
 assert.equal(translationViewNotice({...view,passageId:later.id}),null);
});

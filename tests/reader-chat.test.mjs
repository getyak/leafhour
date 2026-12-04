import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,readFile,rm,utimes} from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import {createHash} from 'node:crypto';
import {spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';
import {createLibraryService} from '../server/library-service.mjs';
import {agentTraceDelivery} from '../server/agent-tracing.mjs';

const module = await import('../server/reader-chat.mjs').catch(error => {
  if (error.code === 'ERR_MODULE_NOT_FOUND') return {};
  throw error;
});
const alice={id:'chat-reader-a'},bob={id:'chat-reader-b'},charlie={id:'chat-reader-c'};
const hash=value=>createHash('sha256').update(value).digest('hex');
const paragraph=(id,original)=>({id,original,translations:{},annotationIds:[],termIds:[]});
const bookFixture=()=>({
  bookId:'chat-book',contentVersion:'edition-1',visibility:'private',title:{zh:'阅读样本',en:'Reading fixture'},author:'Test author',
  source:{format:'txt',sha256:'edition-1'},
  chapters:[{id:'front',kind:'front_matter',number:0,title:{zh:'扉页'}},{id:'ch1',kind:'body',number:1,title:{zh:'第一章'}},{id:'ch2',kind:'body',number:2,title:{zh:'第二章'}}],
  sections:[
    {number:0,chapterId:'front',paragraphs:[paragraph('front-p','A title page.')]},
    {number:1,chapterId:'ch1',paragraphs:[{...paragraph('p1','First source sentence.'),translations:{literal:{text:'第一句。',status:'draft',origin:'ai'},interpretive:{text:'开头提出这个意思。',status:'reviewed',origin:'ai'}}},paragraph('p2','Second source sentence.')]},
    {number:2,chapterId:'ch1',paragraphs:[paragraph('p3','Third source sentence.')]},
    {number:3,chapterId:'ch2',paragraphs:[paragraph('p4','Another chapter begins.'),paragraph('p5','A separate final sentence.')]}
  ],annotations:[{text:'PRIVATE OUTSIDE CONTEXT'}],glossary:[{text:'PRIVATE GLOSSARY'}],privateMetadata:'DO NOT SEND THIS'
});
const validAnswer=(passageId='p1',quote='First source sentence.',summary='这里解释当前原文的意思。')=>({kind:'conversation',summary});
const input=(patch={})=>({id:'question-1',passageId:'p1',text:'  这里为什么这样说？  ',contentVersion:'edition-1',...patch});
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
const status=n=>error=>error.status===n;
const sharedStore=({replay=false}={})=>{
  const values=new Map(),queues=new Map();
  return {
    async read(file,fallback){return structuredClone(values.has(file)?values.get(file):fallback);},
    async mutate(file,fallback,operation){
      const prior=queues.get(file)||Promise.resolve();
      const work=prior.catch(()=>{}).then(async()=>{const data=await this.read(file,fallback);if(replay)await operation(structuredClone(data));const result=await operation(data);values.set(file,structuredClone(data));return structuredClone(result);});
      queues.set(file,work);try{return await work;}finally{if(queues.get(file)===work)queues.delete(file);}
    }
  };
};
async function within(promise,ms,message){
  let timer;try{return await Promise.race([promise,new Promise((resolve,reject)=>{timer=setTimeout(()=>reject(new Error(message)),ms);})]);}finally{clearTimeout(timer);}
}

async function fixture(t,{generator=async job=>{await job.tools.execute('reader_get_context',{});await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:job.passageId,layer:'original',quote:job.passageId==='p1'?'First source sentence.':'Second source sentence.'});return validAnswer();},clock=Date.now,dataStore=null,book=bookFixture()}={}){
  assert.equal(typeof module.createReaderChatService,'function','Reading chat domain service is not implemented');
  const dataDir=await mkdtemp(path.join(os.tmpdir(),'marginalia-chat-'));
  const library=await createLibraryService({dataDir,catalogDir:null});
  const services=[];
  const seed=async(user,content=book)=>{const file=path.join(dataDir,'users',hash(user.id),'books',hash(content.bookId)+'.json');await mkdir(path.dirname(file),{recursive:true});await writeFile(file,JSON.stringify(content));};
  await seed(alice);
  const create=async(options={})=>{const service=await module.createReaderChatService({library,dataDir,generator,clock,dataStore,...options});services.push(service);return service;};
  const service=await create();
  t.after(async()=>{for(const s of services)await s.close();await rm(dataDir,{recursive:true,force:true});});
  return {dataDir,library,service,create,seed,book};
}

test('chat opens on body text, resumes the saved anchor, and keeps independent translation states',async t=>{
  const {service,library}=await fixture(t);
  const first=await service.view(alice,'chat-book');
  assert.equal(first.available,true);assert.deepEqual(first.title,{zh:'阅读样本',en:'Reading fixture'});
  assert.deepEqual(first.context,{passageId:'p1',chapterId:'ch1',chapterTitle:{zh:'第一章'},original:'First source sentence.',literal:'第一句。',interpretive:'开头提出这个意思。',translationStatus:{literal:'draft',interpretive:'reviewed'}});
  assert.deepEqual(first.turns,[]);
  await library.saveProgress(alice,'chat-book',{passageId:'p4',chapterId:'ch2',offset:0,mode:'en',variant:'literal'});
  assert.equal((await service.view(alice,'chat-book')).context.passageId,'p4');
  const selected=await service.view(alice,'chat-book',{passageId:'p2'});
  assert.equal(selected.context.passageId,'p2');assert.equal(selected.context.literal,null);assert.equal(selected.context.interpretive,null);
  assert.deepEqual(selected.context.translationStatus,{literal:'missing',interpretive:'missing'});
  await assert.rejects(service.view(alice,'chat-book',{passageId:'invented'}),status(400));
});

test('default chat context skips the catalog source heading using the actual reading start',async t=>{
  const book=bookFixture();book.sections[1].paragraphs[0].kind='source_heading';book.chapters[1].startPassageId='p2';book.readingStart={chapterId:'ch1',passageId:'p2'};
  const {service}=await fixture(t,{book});assert.equal((await service.view(alice,'chat-book')).context.passageId,'p2');
  assert.equal((await service.view(alice,'chat-book',{passageId:'p1'})).context.passageId,'p1');
});

test('every chat operation rejects guests and anonymous identities before opening a book',async t=>{
  const {service}=await fixture(t);
  for(const user of [null,{}, {id:''},{id:'  '},{id:'anonymous',is_anonymous:true}]){
    await assert.rejects(service.view(user,'chat-book'),status(401));
    await assert.rejects(service.send(user,'chat-book',input()),status(401));
    await assert.rejects(service.cancel(user,'chat-book','question-1'),status(401));
  }
});

test('existing authenticated local sessions can use the same isolated chat service',async t=>{
  const {service,seed}=await fixture(t);const local={id:'local-owner',kind:'local'};await seed(local);
  assert.equal((await service.send(local,'chat-book',input())).status,'completed');
});

test('private access and chat history stay within the authenticated account',async t=>{
  const {service,seed,library,dataDir}=await fixture(t);
  await assert.rejects(service.view(bob,'chat-book'),status(404));
  await assert.rejects(service.send(bob,'chat-book',input()),status(404));
  await assert.rejects(service.cancel(bob,'chat-book','question-1'),status(404));
  await service.send(alice,'chat-book',input());await seed(bob);
  assert.deepEqual((await service.view(bob,'chat-book')).turns,[]);
  await service.send(bob,'chat-book',input({text:'另一位读者的原话'}));
  assert.equal((await service.view(alice,'chat-book')).turns[0].text,'  这里为什么这样说？  ');
  assert.equal((await library.records(bob,'chat-book')).questions[0].text,'另一位读者的原话');
  const saved=JSON.parse(await readFile(path.join(dataDir,'users',hash(alice.id),'chat',hash('chat-book')+'.json'),'utf8'));
  assert.equal(saved.turns[0].text,'  这里为什么这样说？  ');
});

test('the original question is durable and exportable before generation starts, with AI attribution separate',async t=>{
  let service,library,calls=0;
  const setup=await fixture(t,{generator:async job=>{
    calls++;assert.equal(job.kind,'conversation');assert.ok(job.runId);assert.ok(job.signal instanceof AbortSignal);
    const view=await service.view(alice,'chat-book');assert.equal(view.turns[0].status,'running');assert.equal(view.turns[0].answer,null);
    const records=await library.records(alice,'chat-book');assert.equal(records.questions[0].id,'chat-question-1');assert.equal(records.questions[0].origin,'user');assert.equal(records.questions[0].text,'  这里为什么这样说？  ');
    return validAnswer();
  }});({service,library}=setup);
  const turn=await service.send(alice,'chat-book',input());
  assert.equal(calls,1);assert.equal(turn.origin,'user');assert.equal(turn.text,'  这里为什么这样说？  ');assert.equal(turn.status,'completed');
  assert.equal(turn.answer.summary,'这里解释当前原文的意思。');assert.deepEqual(turn.answer.sourceRefs,[]);assert.equal(turn.answer.origin,'ai');
  assert.ok(Number.isFinite(Date.parse(turn.createdAt)));assert.equal(turn.contentVersion,'edition-1');
  assert.equal((await library.records(alice,'chat-book')).questions.length,1);
});

test('unconfigured generation remains readable and never creates a phantom question',async t=>{
  const {service,library}=await fixture(t,{generator:null});assert.equal(service.available,false);
  assert.equal((await service.view(alice,'chat-book')).available,false);
  await assert.rejects(service.send(alice,'chat-book',input()),status(503));
  assert.deepEqual((await library.records(alice,'chat-book')).questions,[]);
});

test('public-domain text is still readable by guests while personal chat requires a session',async t=>{
  const {dataDir,create}=await fixture(t),catalogDir=path.join(dataDir,'catalog');
  await mkdir(catalogDir);await writeFile(path.join(catalogDir,'public.txt'),'A public reading example.\n\nAnother public paragraph.');
  await writeFile(path.join(catalogDir,'manifest.json'),JSON.stringify([{id:'public-chat',file:'public.txt',title:'Public fixture',originalTitle:'Public fixture',author:'Test fixture',sourceUrl:'https://example.invalid/public'}]));
  const library=await createLibraryService({dataDir,catalogDir}),service=await create({library});
  const book=await library.getBook(null,'public-chat');assert.equal(book.visibility,'public');
  await assert.rejects(service.view(null,'public-chat'),status(401));
  await assert.rejects(service.send(null,'public-chat',input()),status(401));
  assert.equal((await service.view(alice,'public-chat')).turns.length,0);
});

test('idempotent finished submissions return the existing answer and reject changed question or anchor',async t=>{
  let calls=0;const {service,create}=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});
  const first=await service.send(alice,'chat-book',input());assert.deepEqual(await service.send(alice,'chat-book',input()),first);
  const offline=await create({generator:null});assert.deepEqual(await offline.send(alice,'chat-book',input()),first);
  for(const patch of [{text:'different'},{passageId:'p2'},{contentVersion:'old-edition'}])await assert.rejects(service.send(alice,'chat-book',input(patch)),status(409));
  assert.equal(calls,1);
});

test('a second service cannot launch a duplicate or another turn while a book is running',async t=>{
  const entered=deferred(),finish=deferred();let calls=0;
  const {service,create}=await fixture(t,{generator:async()=>{calls++;entered.resolve();await finish.promise;return validAnswer();}});
  const pending=service.send(alice,'chat-book',input());await entered.promise;const other=await create();
  await assert.rejects(other.send(alice,'chat-book',input()),status(409));
  await assert.rejects(other.send(alice,'chat-book',input({id:'question-2'})),status(409));
  finish.resolve();assert.equal((await pending).status,'completed');assert.equal(calls,1);
});

test('new conversations receive metadata, chapter location and real account tools rather than book dumps',async t=>{
  let job;const {service}=await fixture(t,{generator:async value=>{job=value;const context=await job.tools.execute('reader_get_context',{});assert.equal(context.passageId,'p2');await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p2',layer:'original',quote:'Second source sentence.'});return {kind:'conversation',summary:'我喜欢这里的转折。',sourceRefs:[{passageId:'invented'}]};}});
  const turn=await service.send(alice,'chat-book',input({passageId:'p2'}));
  assert.equal(turn.status,'completed');assert.deepEqual(Object.keys(job.book).sort(),['bookId','contentVersion','title']);assert.equal(job.chapterId,'ch1');assert.deepEqual(job.chapterTitle,{zh:'第一章'});assert.equal(job.text,input().text);assert.deepEqual(job.history,[]);
  assert.equal(turn.answer.sourceRefs[0].passageId,'p2');assert.equal(turn.answer.sourceRefs[0].bookId,'chat-book');assert.ok(turn.activity.some(a=>a.status==='completed'));assert.equal(job.signal.aborted,true);
});

test('long source paragraphs stay behind paged tools without preventing a greeting',async t=>{
  const book=bookFixture();book.sections[1].paragraphs[0].original='界'.repeat(40000);
  const {service}=await fixture(t,{book,generator:async()=>({kind:'conversation',summary:'你好！'})});
  assert.equal((await service.send(alice,'chat-book',input())).status,'completed');
});

test('follow-ups retain all complete cross-passage role pairs and unchanged current question',async t=>{
  const jobs=[];const {service}=await fixture(t,{generator:async job=>{jobs.push(job);return {kind:'conversation',summary:'回答 '+job.text};}});
  for(let i=0;i<8;i++)await service.send(alice,'chat-book',input({id:'q'+i,passageId:i%2?'p2':'p1',text:'问题 '+i}));
  assert.equal(jobs[7].text,'问题 7');assert.equal(jobs[7].history.length,14);assert.deepEqual(jobs[7].history.slice(0,2),[{role:'user',content:'问题 0'},{role:'assistant',content:'回答 问题 0'}]);assert.equal(jobs[7].history.at(-1).content,'回答 问题 6');
});

test('native Unicode answers have no echo schema and candidate references never become evidence',async t=>{
  const {service}=await fixture(t,{generator:async()=>({kind:'conversation',summary:'界'.repeat(12000),sourceRefs:[{bookId:'fake',quote:'invented'}]})});
  const turn=await service.send(alice,'chat-book',input());assert.equal(turn.status,'completed');assert.equal(turn.answer.summary.length,12000);assert.deepEqual(turn.answer.sourceRefs,[]);
  for(const summary of ['', '  ', '\ud800']){const other=await fixture(t,{generator:async()=>({kind:'conversation',summary})});assert.equal((await other.service.send(alice,'chat-book',input())).status,'failed');}
});

test('actual activity is visible during pending generation and cancelled runs cannot revive it',async t=>{
  const entered=deferred(),finish=deferred();let captured;
  const {service}=await fixture(t,{generator:async job=>{captured=job;await job.tools.execute('reader_read_chapter',{bookId:'chat-book',chapterId:'ch2'});entered.resolve();await finish.promise;return {kind:'conversation',summary:'完成'};}});
  const pending=service.send(alice,'chat-book',input());await entered.promise;
  const during=(await service.view(alice,'chat-book')).turns[0];assert.equal(during.status,'running');assert.ok(during.activity.some(a=>a.chapterId==='ch2'&&a.status==='completed'));
  await service.cancel(alice,'chat-book','question-1');finish.resolve();await pending;
  await assert.rejects(captured.tools.execute('reader_get_context',{}));assert.equal((await service.view(alice,'chat-book')).turns[0].status,'cancelled');
});

test('concurrent chapter receipts retain their call identity, ordered targets and safe result metadata after reload',async t=>{
 const {service}=await fixture(t,{generator:async job=>{
  await Promise.all(['ch1','ch2'].map(chapterId=>job.tools.execute('reader_read_chapter',{bookId:'chat-book',chapterId})));
  return validAnswer();
 }});
 await service.send(alice,'chat-book',input());
 const turn=(await service.view(alice,'chat-book')).turns[0];
 assert.deepEqual(turn.activity.map(a=>[a.chapterId,a.chapterTitle,a.resultKind,a.resultCount,a.status]),[['ch1','第一章','passages',3,'completed'],['ch2','第二章','passages',2,'completed']]);
 assert.equal(new Set(turn.activity.map(a=>a.callId)).size,2);assert.ok(turn.activity.every(a=>a.callId&&a.bookTitle==='阅读样本'&&a.contentVersion==='edition-1'));
 assert.equal(JSON.stringify(turn.activity).includes('PRIVATE'),false);
});

test('failed lookup qualification survives a bounded recent activity window',async t=>{
 const {service}=await fixture(t,{dataStore:sharedStore(),generator:async job=>{
  await job.tools.execute('reader_read_chapter',{bookId:'chat-book',chapterId:'unavailable'});
  for(let n=0;n<48;n++)await job.tools.execute('reader_get_outline',{bookId:'chat-book'});
  return validAnswer();
 }});
 await service.send(alice,'chat-book',input());const turn=(await service.view(alice,'chat-book')).turns[0];
 assert.equal(turn.activity.length,48);assert.equal(turn.evidenceIncomplete,true);assert.equal(turn.activityTruncated,true);assert.ok(turn.activity.every(a=>a.status==='completed'));
});

test('cancellation from another service defeats a late model answer durably',async t=>{
  const entered=deferred(),finish=deferred();const {service,create}=await fixture(t,{generator:async()=>{entered.resolve();await finish.promise;return validAnswer();}});
  const pending=service.send(alice,'chat-book',input());await entered.promise;const other=await create();
  assert.equal((await other.cancel(alice,'chat-book','question-1')).status,'cancelled');finish.resolve();
  assert.equal((await pending).status,'cancelled');const stored=(await other.view(alice,'chat-book')).turns[0];assert.equal(stored.status,'cancelled');assert.equal(stored.answer,null);
  await assert.rejects(other.cancel(alice,'chat-book','missing'),status(404));
});

for(const persistence of ['local files','shared dataStore'])test('cancelling from another service promptly aborts the generating signal with '+persistence,async t=>{
  const entered=deferred(),aborted=deferred();let signal;
  const {service,create}=await fixture(t,{dataStore:persistence==='shared dataStore'?sharedStore():null,generator:async job=>{
    signal=job.signal;entered.resolve();await new Promise(resolve=>job.signal.addEventListener('abort',()=>{aborted.resolve();resolve();},{once:true}));return validAnswer();
  }});
  const pending=service.send(alice,'chat-book',input());await entered.promise;const other=await create();
  assert.equal((await other.cancel(alice,'chat-book','question-1')).status,'cancelled');
  await within(aborted.promise,2000,'The executing service kept generating after another service persisted cancellation');
  assert.equal(signal.aborted,true);assert.equal((await pending).status,'cancelled');
  const stored=(await service.view(alice,'chat-book')).turns[0];assert.equal(stored.status,'cancelled');assert.equal(stored.answer,null);
});

test('successful generation stops cancellation polling instead of reading storage after completion',async t=>{
  const dataStore=sharedStore(),read=dataStore.read;let reads=0,signal;
  dataStore.read=async function(...args){reads++;return read.apply(this,args);};
  const {service}=await fixture(t,{dataStore,generator:async job=>{signal=job.signal;return validAnswer();}});
  assert.equal((await service.send(alice,'chat-book',input())).status,'completed');const settledReads=reads;
  await delay(1100);assert.equal(reads,settledReads);assert.equal(signal.aborted,true);
});

test('generator failure retains the original exportable question with a safe error',async t=>{
  const {service,library}=await fixture(t,{generator:async()=>{throw new Error('SECRET PROVIDER TOKEN /private/path');}});
  const turn=await service.send(alice,'chat-book',input());assert.equal(turn.status,'failed');assert.equal(turn.answer,null);
  assert.ok(!JSON.stringify(turn).includes('SECRET'));assert.ok(!JSON.stringify(turn).includes('/private/path'));
  assert.equal((await library.records(alice,'chat-book')).questions[0].text,'  这里为什么这样说？  ');
});

test('completed conversations survive restart and expired running leases release the book without accepting late answers',async t=>{
  let now=Date.parse('2026-10-15T08:00:00Z');const entered=deferred(),finish=deferred();let calls=0;
  const {service,create}=await fixture(t,{clock:()=>now,generator:async()=>{if(++calls===1)return validAnswer();entered.resolve();await finish.promise;return validAnswer();}});
  await service.send(alice,'chat-book',input());const restarted=await create();assert.equal((await restarted.view(alice,'chat-book')).turns[0].status,'completed');
  const pending=service.send(alice,'chat-book',input({id:'interrupted'}));await entered.promise;now+=300001;
  assert.equal((await restarted.view(alice,'chat-book')).turns[1].status,'failed');finish.resolve();assert.equal((await pending).status,'failed');
  const fresh=await create({generator:async()=>validAnswer()});assert.equal((await fresh.send(alice,'chat-book',input({id:'after-expiry'}))).status,'completed');
});

test('closing the service aborts its own in-flight generation and retains a cancelled question',async t=>{
  const entered=deferred();let signal;const {service}=await fixture(t,{generator:async job=>{signal=job.signal;entered.resolve();await new Promise((resolve,reject)=>job.signal.addEventListener('abort',()=>reject(new Error('abort')),{once:true}));}});
  const pending=service.send(alice,'chat-book',input());await entered.promise;await service.close();
  assert.equal(signal.aborted,true);assert.equal((await pending).status,'cancelled');assert.equal((await service.view(alice,'chat-book')).turns[0].status,'cancelled');
});

test('conversation quotas do not block other owners or more than ten turns per hour',async t=>{
 let calls=0;const {service,create,seed}=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});await seed(bob);await seed(charlie);
 for(let i=0;i<12;i++)assert.equal((await service.send(alice,'chat-book',input({id:'unlimited-'+i}))).status,'completed');
 const restarted=await create();for(const user of [alice,bob,charlie])assert.equal((await restarted.send(user,'chat-book',input({id:'after-restart'}))).status,'completed');assert.equal(calls,15);
});

test('invalid IDs, question sizes, anchors and versions never invoke the generator',async t=>{
  let calls=0;const {service}=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});
  for(const patch of [{id:'../escape'},{id:'x'.repeat(121)},{id:''},{text:''},{text:' '},{text:'\ud800'},{passageId:'missing'},{contentVersion:undefined}])await assert.rejects(service.send(alice,'chat-book',input(patch)),status(400));
  await assert.rejects(service.send(alice,'chat-book',input({contentVersion:'old'})),status(409));
  await assert.rejects(service.cancel(alice,'chat-book','../escape'),status(400));assert.equal(calls,0);
});

test('a full conversation archives originals and continues without a turn cap',async t=>{
  let calls=0;const {dataDir,service}=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});
  const file=path.join(dataDir,'users',hash(alice.id),'chat',hash('chat-book')+'.json');await mkdir(path.dirname(file),{recursive:true});
  const turns=Array.from({length:100},(_,i)=>({id:'saved-'+i,passageId:'p1',contentVersion:'edition-1',text:'保留的提问 '+i,origin:'user',createdAt:'2026-10-15T08:00:00.000Z',status:'completed',answer:{summary:'保留的回答',origin:'ai',sourceRefs:[{passageId:'p1',quote:'First source sentence.'}]}}));
  await writeFile(file,JSON.stringify({kind:'marginalia-reader-chat',schemaVersion:1,bookId:'chat-book',turns}));
  assert.equal((await service.send(alice,'chat-book',input())).status,'completed');assert.equal(calls,1);
  const retained=(await service.view(alice,'chat-book')).turns;assert.equal(retained.length,100);assert.equal(retained[0].text,'保留的提问 1');assert.equal((await service.exportHistory(alice,'chat-book')).turns[0].text,'保留的提问 0');assert.equal((await service.send(alice,'chat-book',input({id:'saved-0',text:'保留的提问 0'}))).status,'completed');assert.equal(calls,1);
});

test('a changed source during generation cannot publish an answer against the old edition',async t=>{
  const entered=deferred(),finish=deferred();let delivery;
  const {service,seed,book}=await fixture(t,{generator:async job=>{delivery=job[agentTraceDelivery].promise;entered.resolve();await finish.promise;return validAnswer();}});
  const pending=service.send(alice,'chat-book',input(),{operationId:'c9efb68b-dd04-4d68-af7b-e1c494a1ae39'});await entered.promise;
  const changed=structuredClone(book);changed.sections[1].paragraphs[0].original='A corrected original with the same stable paragraph ID.';await seed(alice,changed);
  finish.resolve();const turn=await pending;assert.equal(turn.status,'failed');assert.equal(turn.answer,null);assert.equal(turn.passageId,'p1');
  assert.deepEqual(await delivery,{status:'failed'});
});

test('trace delivery confirms the saved answer without serializing its promise into provider jobs',async t=>{
 const operationId='c9efb68b-dd04-4d68-af7b-e1c494a1ae39';
 let delivery;
 const {service}=await fixture(t,{generator:async job=>{
  assert.equal(job.operationId,operationId);
  assert.equal(Object.getOwnPropertyDescriptor(job,agentTraceDelivery).enumerable,false);
  ({promise:delivery}=job[agentTraceDelivery]);
  return validAnswer();
 }});
 const turn=await service.send(alice,'chat-book',input(),{operationId});
 assert.equal(turn.status,'completed');
 assert.deepEqual(await delivery,{status:'completed',output:turn.answer.summary});
});

test('a process interrupted before writing its lock owner does not leave chat locked forever',async t=>{
  const {dataDir,service}=await fixture(t),file=path.join(dataDir,'users',hash(alice.id),'chat',hash('chat-book')+'.json.lock');
  await mkdir(file,{recursive:true});const old=new Date(Date.now()-40000);await utimes(file,old,old);
  assert.equal((await service.send(alice,'chat-book',input())).status,'completed');
});

test('CAS retries cannot repeat generation or duplicate the original question',async t=>{
  const values=new Map(),versions=new Map();let retried=false,calls=0;
  const dataStore={
    async read(file,fallback){return structuredClone(values.has(file)?values.get(file):fallback);},
    async mutate(file,fallback,operation){for(;;){const version=versions.get(file)||0,data=await this.read(file,fallback);if(!retried){retried=true;await operation(structuredClone(data));}const result=await operation(data);await Promise.resolve();if((versions.get(file)||0)!==version)continue;values.set(file,structuredClone(data));versions.set(file,version+1);return structuredClone(result);}}
  };
  const {service,library,create}=await fixture(t,{dataStore,generator:async()=>{calls++;return validAnswer();}});
  await service.send(alice,'chat-book',input());const other=await create();assert.equal((await other.send(alice,'chat-book',input())).status,'completed');
  assert.equal(calls,1);assert.equal((await library.records(alice,'chat-book')).questions.length,1);assert.equal((await other.view(alice,'chat-book')).turns.length,1);assert.equal(retried,true);
});

test('separate Node processes atomically claim one model run for the same owner and book',{timeout:12000},async t=>{
  const {dataDir}=await fixture(t);const serviceUrl=new URL('../server/reader-chat.mjs',import.meta.url).href,libraryUrl=new URL('../server/library-service.mjs',import.meta.url).href;
  const staleLock=path.join(dataDir,'users',hash(alice.id),'chat',hash('chat-book')+'.json.lock');await mkdir(staleLock,{recursive:true});const old=new Date(Date.now()-40000);await utimes(staleLock,old,old);
  const script=`import {appendFile} from 'node:fs/promises';import {setTimeout as delay} from 'node:timers/promises';import {createReaderChatService} from ${JSON.stringify(serviceUrl)};import {createLibraryService} from ${JSON.stringify(libraryUrl)};const dataDir=process.env.CHAT_TEST_DIR;const library=await createLibraryService({dataDir,catalogDir:null});const service=await createReaderChatService({library,dataDir,generator:async()=>{await appendFile(dataDir+'/model-calls','called\\n');await delay(700);return ${JSON.stringify(validAnswer())};}});try{const turn=await service.send(${JSON.stringify(alice)},'chat-book',${JSON.stringify(input())});console.log(JSON.stringify({status:turn.status}));}catch(error){console.log(JSON.stringify({status:error.status}));}finally{await service.close();}`;
  const run=()=>new Promise((resolve,reject)=>{const child=spawn(process.execPath,['--input-type=module','--eval',script],{env:{...process.env,CHAT_TEST_DIR:dataDir}});let out='',err='';child.stdout.on('data',b=>out+=b);child.stderr.on('data',b=>err+=b);child.on('error',reject);child.on('close',code=>code===0?resolve(JSON.parse(out)):reject(new Error(err)));});
  const results=await Promise.all([run(),run()]);assert.deepEqual(results.map(r=>r.status).sort((a,b)=>String(a).localeCompare(String(b))),[409,'completed']);
  assert.equal((await readFile(path.join(dataDir,'model-calls'),'utf8')).trim(),'called');
});

test('a recording failure reports its stage without exposing the private question in diagnostic context',async t=>{
  const {create,library}=await fixture(t),diagnostics=[];
  const service=await create({library:{...library,addComment:async()=>{throw Error('private storage error');}},onError:(error,context)=>diagnostics.push(context)});
  const result=await service.send(alice,'chat-book',input());assert.equal(result.status,'failed');assert.deepEqual(diagnostics,[{phase:'record-question',requestId:'question-1'}]);assert.doesNotMatch(JSON.stringify(diagnostics),/这里|private storage/);
});
test('a cross-book source is registered under its actual book',async t=>{
  const other=bookFixture();other.bookId='second-book';other.sections[1].paragraphs[0].original='A real second-book source.';
  const entered=deferred(),finish=deferred();let captured;
  const {service,seed}=await fixture(t,{generator:async job=>{captured=job;await job.tools.execute('reader_read_chapter',{bookId:'second-book',chapterId:'ch1'});await job.tools.execute('reader_cite',{bookId:'second-book',passageId:'p1',layer:'original',quote:'A real second-book source.'});entered.resolve();await finish.promise;return {kind:'conversation',summary:'跨书比较'};}});
  await seed(alice,other);await service.configureScope(alice,'chat-book',{mode:'library',baseRevision:0});const pending=service.send(alice,'chat-book',input({scopeRevision:1}));await entered.promise;finish.resolve();const turn=await pending;
  assert.equal(turn.status,'completed');assert.equal(turn.answer.sourceRefs[0].bookId,'second-book');assert.equal(turn.answer.sourceRefs[0].url,'/read?book=second-book&passage=p1&contentVersion=edition-1&layer=original');assert.ok(turn.activity.some(a=>a.bookId==='second-book'&&a.status==='completed'));assert.equal(captured.signal.aborted,true);
});
test('history retains complete original pairs beyond the old byte window',async t=>{
 const jobs=[];const {service}=await fixture(t,{generator:async job=>{jobs.push(job);return {kind:'conversation',summary:'中'.repeat(4000)};}});
 for(let i=0;i<4;i++)await service.send(alice,'chat-book',input({id:'large-'+i,text:'提问 '+i}));
 assert.ok(Buffer.byteLength(JSON.stringify(jobs[3].history))>24576);assert.equal(jobs[3].history[0].role,'user');assert.equal(jobs[3].history.at(-1).role,'assistant');assert.equal(jobs[3].text,'提问 3');assert.equal(jobs[3].history.length,6);
});

const selectedQuote=(layer='original',text=layer==='original'?'First':layer==='literal'?'第一句。':'开头提出这个意思。')=>({kind:'leafhour-reading-quote',schemaVersion:1,bookId:'chat-book',contentVersion:'edition-1',chapterId:'ch1',parts:[{passageId:'p1',layer,start:0,end:text.length,text,...(layer==='original'?{}:{translationStatus:layer==='literal'?'draft':'reviewed'})}]});
test('selected source and both translations remain attributed data through real chat history and archive',async t=>{
 const jobs=[],f=await fixture(t,{generator:async job=>{jobs.push(job);return validAnswer();}});
 for(const [i,layer]of ['original','literal','interpretive'].entries()){
  const quote=selectedQuote(layer),turn=await f.service.send(alice,'chat-book',input({id:'quote-'+i,quote}));assert.equal(turn.status,'completed');assert.deepEqual(turn.quote,quote);assert.deepEqual(jobs[i].quote,quote);assert.deepEqual(turn.answer.sourceRefs,[]);
 }
 assert.deepEqual(jobs[1].history[0].quote,selectedQuote());const archive=await f.service.exportHistory(alice,'chat-book');assert.deepEqual(archive.turns.map(t=>t.quote),['original','literal','interpretive'].map(layer=>selectedQuote(layer)));
});
test('invalid quotations do not claim a turn, save a question, cancel companion or invoke generator',async t=>{
 let calls=0;const f=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});
 const file=path.join(f.dataDir,'users',hash(alice.id),'chat',hash('chat-book')+'.json');await f.service.view(alice,'chat-book');const data=JSON.parse(await readFile(file,'utf8'));data.turns.push({id:'active-companion',kind:'companion',origin:'ai',text:null,passageId:'p1',contentVersion:'edition-1',status:'running',expiresAt:Date.now()+60000,answer:null});await writeFile(file,JSON.stringify(data));
 for(const quote of [{...selectedQuote(),bookId:'foreign'},selectedQuote('literal','forged'),{...selectedQuote('literal'),parts:[{...selectedQuote('literal').parts[0],translationStatus:'reviewed'}]}])await assert.rejects(f.service.send(alice,'chat-book',input({quote})),error=>[400,409,422].includes(error.status));
 const after=JSON.parse(await readFile(file,'utf8'));assert.equal(after.turns.length,1);assert.equal(after.turns[0].status,'running');assert.equal((await f.library.records(alice,'chat-book')).questions.length,0);assert.equal(calls,0);
});
test('exact terminal quote replay survives edited translation while changed quote conflicts without generation',async t=>{
 let calls=0;const f=await fixture(t,{generator:async()=>{calls++;return validAnswer();}}),payload=input({quote:selectedQuote('literal')});const first=await f.service.send(alice,'chat-book',payload);const changed=bookFixture();changed.sections[1].paragraphs[0].translations.literal.text='后来的翻译。';await f.seed(alice,changed);
 assert.deepEqual(await f.service.send(alice,'chat-book',payload),first);await assert.rejects(f.service.send(alice,'chat-book',{...payload,quote:selectedQuote()}),status(409));assert.equal(calls,1);
 const archive=await f.service.exportHistory(alice,'chat-book');assert.deepEqual((await f.service.validateHistory(alice,changed,archive,[changed]))[0].quote,payload.quote);
 const conflicting=structuredClone(archive);conflicting.turns[0].quote.parts[0].text='不同的。';conflicting.turns[0].quote.parts[0].end=4;await assert.rejects(f.service.validateHistory(alice,changed,conflicting,[changed]),status(409));
});
test('a quoted translation changed during generation fails truthfully and preserves the stored question snapshot',async t=>{
 let f;f=await fixture(t,{generator:async()=>{const changed=bookFixture();changed.sections[1].paragraphs[0].translations.literal.status='reviewed';await f.seed(alice,changed);return validAnswer();}});const payload=input({quote:selectedQuote('literal')}),turn=await f.service.send(alice,'chat-book',payload);assert.equal(turn.status,'failed');assert.equal(turn.answer,null);assert.deepEqual(turn.quote,payload.quote);assert.equal(turn.text,payload.text);
});
test('large encoded metadata passes intact to runtime capacity handling',async t=>{
 let calls=0;const f=await fixture(t,{generator:async()=>{calls++;return validAnswer();}}),getBook=f.library.getBook.bind(f.library);f.library.getBook=async(...args)=>({...await getBook(...args),title:{en:'\u0001'.repeat(5000)}});
 assert.equal((await f.service.send(alice,'chat-book',input({quote:selectedQuote()}))).status,'completed');assert.equal(calls,1);
});

test('new stale quote is a definite 422 before claim, while exact historical retry and real conflicts keep their semantics',async t=>{
 let calls=0;const f=await fixture(t,{generator:async()=>{calls++;return validAnswer();}}),payload=input({quote:selectedQuote('literal')});const first=await f.service.send(alice,'chat-book',payload),changed=bookFixture();changed.sections[1].paragraphs[0].translations.literal.text='新的翻译。';await f.seed(alice,changed);await assert.rejects(f.service.send(alice,'chat-book',{...payload,id:'new-stale'}),status(422));assert.deepEqual(await f.service.send(alice,'chat-book',payload),first);await assert.rejects(f.service.send(alice,'chat-book',{...payload,text:'Different question'}),status(409));assert.equal(calls,1);assert.equal((await f.library.records(alice,'chat-book')).questions.length,1);
});

test('only per-turn preference authorization reaches the actual Agent tools and retries cannot escalate it',async t=>{
 const outcomes=[];
 const {service,library}=await fixture(t,{generator:async job=>{
  const view=await job.tools.execute('get_preferences');
  outcomes.push(await job.tools.execute('update_preference',{baseRevision:view.revision,key:'theme',value:'night',inferred:false}));
  return validAnswer();
 }});
 await service.send(alice,'chat-book',input({id:'memory-no-consent'}));assert.ok(outcomes[0].error);assert.equal((await library.getPreferenceMemory(alice)).revision,0);
 await service.send(alice,'chat-book',input({id:'memory-with-consent',preferenceWrites:true}));assert.equal(outcomes[1].preferences.theme,'night');
 await assert.rejects(service.send(alice,'chat-book',input({id:'memory-no-consent',preferenceWrites:true})),e=>e.status===409);
});

test('generation and price failures publish only a safe stage and the original identity',async t=>{
 for(const [error,code] of [[Error('private provider output'),'generation_failed'],[Object.assign(Error('private price details'),{code:'PRICING_REFERENCE_UNAVAILABLE'}),'pricing_unavailable']]){
  const {service}=await fixture(t,{generator:async()=>{throw error;}});
  const result=await service.send(alice,'chat-book',input());assert.equal(result.status,'failed');assert.equal(result.failureCode,code);assert.equal(result.id,'question-1');assert.equal(result.answer,null);assert.doesNotMatch(JSON.stringify(result),/private provider|private price/);
 }
});
test('failed persistence never publishes a completed answer and records save recovery',async t=>{
 const store=sharedStore(),mutate=store.mutate;let injected=false;
 store.mutate=async function(file,fallback,operation){return mutate.call(this,file,fallback,async data=>{const out=await operation(data);if(!injected&&out?.status==='completed'){injected=true;throw Error('synthetic failed final save');}return out;});};
 const {service}=await fixture(t,{dataStore:store,generator:async()=>validAnswer()});
 const result=await service.send(alice,'chat-book',input());assert.equal(result.status,'failed');assert.equal(result.failureCode,'save_failed');assert.equal(result.answer,null);assert.equal((await service.view(alice,'chat-book')).turns[0].status,'failed');
});

test('voice history exports original assets and validates every asset before restoration writes',async t=>{
 const f=await fixture(t),voice={id:'voice-fixture',mimeType:'audio/mp4',bytes:8,sha256:'a'.repeat(64),durationMs:1000},writes=[];
 const media={validateVoice:async()=>voice,exportVoice:async(user,receipt)=>({receipt,parts:['YXVkaW8=']}),restoreVoice:async(user,asset,{validateOnly})=>{if(asset.parts[0]!=='YXVkaW8=')throw Object.assign(Error('Invalid audio checksum'),{status:422});if(!validateOnly)writes.push(user.id);return asset.receipt;}};
 const service=await f.create(media);await service.send(alice,'chat-book',input({voice}));
 const backup=await service.exportHistory(alice,'chat-book');assert.deepEqual(backup.voiceAssets,[{receipt:voice,parts:['YXVkaW8=']}]);
 await f.seed(bob);const corrupt=structuredClone(backup);corrupt.voiceAssets[0].parts[0]='corrupt';
 await assert.rejects(service.validateHistory(bob,f.book,corrupt,[f.book]),status(422));assert.deepEqual(writes,[]);assert.deepEqual((await service.view(bob,'chat-book')).turns,[]);
 assert.equal((await service.restoreHistory(bob,f.book,backup,[f.book])).restored,1);assert.deepEqual(writes,[bob.id]);assert.deepEqual((await service.view(bob,'chat-book')).turns[0].voice,voice);
});

test('paid image receipts survive later answer failure, retry and portable restore',async t=>{
 const id='12345678-1234-4234-8234-123456789abc',image={id,title:'场景插画',prompt:'An imagined reading scene.',model:'isolated-image-fixture',mimeType:'image/png',bytes:8,sha256:'b'.repeat(64),width:2,height:2,url:'/api/library/chat-images/'+id};
 const f=await fixture(t);let calls=0;
 const service=await f.create({
  generator:async job=>{const result=await job.tools.execute('reader_generate_image',{prompt:image.prompt,title:image.title});assert.ok(result.image);throw Error('Text failed after the paid image completed');},
  generateImage:async(user,turn,args,{onSaved,authorize})=>{assert.equal(await authorize(),true);calls++;await onSaved(image);return image;},
  exportImage:async(user,receipt)=>({receipt,parts:['verified-png']}),
  restoreImage:async(user,asset)=>asset.receipt
 });
 const request=input({text:'请把这段场景画出来。'}),failed=await service.send(alice,'chat-book',request,{authorizeImage:async()=>true});
 assert.equal(failed.status,'failed');assert.equal(failed.answer,null);assert.deepEqual(failed.images,[image]);
 assert.deepEqual((await service.send(alice,'chat-book',request)).images,[image]);assert.equal(calls,1);
 const backup=await service.exportHistory(alice,'chat-book');assert.deepEqual(backup.imageAssets,[{receipt:image,parts:['verified-png']}]);
 await f.seed(bob);await service.restoreHistory(bob,f.book,backup,[f.book]);assert.deepEqual((await service.view(bob,'chat-book')).turns[0].images,[image]);
});

test('image provider authorization includes the current authenticated session',async t=>{
 const f=await fixture(t);let calls=0;
 const service=await f.create({generator:async job=>{const result=await job.tools.execute('reader_generate_image',{prompt:'A riverbank scene.',title:'Riverbank'});assert.ok(result.error);return validAnswer();},generateImage:async(user,turn,args,{authorize})=>{if(!await authorize())throw Error('Revoked session');calls++;}});
 await service.send(alice,'chat-book',input({text:'请生成一张场景插画'}),{authorizeImage:async()=>false});assert.equal(calls,0);
});

test('illustrated chat exports every image and validates originals before restoring history without generation',async t=>{
 const id='12345678-1234-4234-8234-123456789abc',image={id,title:'场景插画',prompt:'An imagined reading scene.',model:'isolated-image-fixture',mimeType:'image/png',bytes:8,sha256:'b'.repeat(64),width:2,height:2,url:'/api/library/chat-images/'+id};
 const writes=[];let generations=0;
 const f=await fixture(t),service=await f.create({
  generator:async job=>{await job.tools.execute('reader_generate_image',{prompt:image.prompt,title:image.title});return validAnswer();},
  generateImage:async()=>{generations++;return image;},
  exportImage:async(user,receipt)=>({receipt,parts:['verified-png']}),
  restoreImage:async(user,asset,{validateOnly})=>{if(asset.parts[0]!=='verified-png')throw Object.assign(Error('Invalid PNG checksum'),{status:422});if(!validateOnly)writes.push(user.id);return asset.receipt;}
 });
 const turn=await service.send(alice,'chat-book',input({text:'请把这段场景画出来。'}));assert.deepEqual(turn.answer.images,[image]);
 const backup=await service.exportHistory(alice,'chat-book');assert.deepEqual(backup.imageAssets,[{receipt:image,parts:['verified-png']}]);
 await f.seed(bob);
 for(const mutate of [value=>{delete value.imageAssets;},value=>{value.imageAssets[0].parts[0]='corrupt';},value=>{value.imageAssets.push(value.imageAssets[0]);}]){
  const damaged=structuredClone(backup);mutate(damaged);await assert.rejects(service.restoreHistory(bob,f.book,damaged,[f.book]));
  assert.deepEqual(writes,[]);assert.deepEqual((await service.view(bob,'chat-book')).turns,[]);
 }
 assert.equal((await service.restoreHistory(bob,f.book,backup,[f.book])).restored,1);
 assert.deepEqual(writes,[bob.id]);assert.deepEqual((await service.view(bob,'chat-book')).turns[0].answer.images,[image]);assert.equal(generations,1);
 const missingService=await f.create();await assert.rejects(missingService.exportHistory(alice,'chat-book'),status(503));
});

test('a full redundant questions mirror does not block canonical conversation history',async t=>{
 let calls=0;const f=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});
 f.library.addComment=async()=>{throw Object.assign(Error('Personal record capacity reached'),{status:413,code:'PERSONAL_RECORD_CAPACITY'});};
 const turn=await f.service.send(alice,'chat-book',input());assert.equal(turn.status,'completed');assert.equal(calls,1);
 assert.equal((await f.service.exportHistory(alice,'chat-book')).turns[0].text,input().text);
});

test('book archives retain trusted book scope while imported library history stays outside narrowed context',async t=>{
 const jobs=[];const f=await fixture(t,{generator:async job=>{jobs.push(job);return validAnswer();}});
 for(let i=0;i<102;i++)await f.service.send(alice,'chat-book',input({id:'archive-scope-'+i,text:'Book question '+i}));
 assert.equal(jobs[101].history[0].content,'Book question 0');assert.equal(jobs[101].history.length,202);
 const exported=await f.service.exportHistory(alice,'chat-book');await f.seed(bob);await f.service.restoreHistory(bob,f.book,exported,[f.book]);
 await f.service.send(bob,'chat-book',input({id:'after-import',text:'New book question'}));assert.deepEqual(jobs.at(-1).history,[]);
});

test('message replies resolve the saved speaker text, retain structured history, and survive export/restore',async t=>{
 const jobs=[];let calls=0;const f=await fixture(t,{generator:async job=>{jobs.push(job);calls++;return validAnswer();}});
 const original=await f.service.send(alice,'chat-book',input({id:'reply-source',text:'Original reader question'}));
 const reply={...input({id:'reply-user',text:'Why?',replyTo:{turnId:original.id,role:'user',text:'FORGED CONTENT'}})};
 const result=await f.service.send(alice,'chat-book',reply);
 assert.equal(result.status,'completed');assert.equal(result.text,'Why?');assert.deepEqual(result.replyTo,{turnId:'reply-source',role:'user',text:'Original reader question'});assert.deepEqual(jobs[1].replyTo,result.replyTo);
 const toAssistant=await f.service.send(alice,'chat-book',input({id:'reply-assistant',replyTo:{turnId:original.id,role:'assistant'}}));
 assert.deepEqual(toAssistant.replyTo,{turnId:'reply-source',role:'assistant',text:'这里解释当前原文的意思。'});
 assert.deepEqual(jobs[2].history.find(m=>m.content==='Why?').replyTo,result.replyTo);
 assert.deepEqual(await f.service.send(alice,'chat-book',{...reply,replyTo:{turnId:original.id,role:'user',text:'Another forgery'}}),result);assert.equal(calls,3);
 await assert.rejects(f.service.send(alice,'chat-book',{...reply,replyTo:{turnId:original.id,role:'assistant'}}),{status:409});
 const exported=await f.service.exportHistory(alice,'chat-book');assert.deepEqual(exported.turns[1].replyTo,result.replyTo);
 await f.seed(bob);await f.service.restoreHistory(bob,f.book,exported,[f.book]);assert.deepEqual((await f.service.findTurn(bob,'chat-book','reply-user')).replyTo,result.replyTo);
 const forged=structuredClone(exported);forged.turns[1].replyTo.text='Invented archive reference';await assert.rejects(f.service.validateHistory(bob,f.book,forged,[f.book]));
});

test('message replies reject missing, foreign, stale or unfinished assistant targets before saving or generating',async t=>{
 let calls=0;const f=await fixture(t,{generator:async()=>{calls++;return validAnswer();}});await f.seed(bob);
 await f.service.send(bob,'chat-book',input({id:'foreign-message'}));
 for(const replyTo of [{turnId:'foreign-message',role:'user'},{turnId:'missing',role:'assistant'},{turnId:'missing',role:'system'},{turnId:'missing',role:'user',bookId:'other'}])await assert.rejects(f.service.send(alice,'chat-book',input({id:'rejected-reply',replyTo})));
 assert.equal(calls,1);assert.deepEqual((await f.service.view(alice,'chat-book')).turns,[]);
 const failedService=await f.create({generator:async()=>{throw Error('Synthetic failure');}});const failed=await failedService.send(alice,'chat-book',input({id:'failed-source'}));assert.equal(failed.status,'failed');
 await assert.rejects(f.service.send(alice,'chat-book',input({id:'unfinished-reply',replyTo:{turnId:'failed-source',role:'assistant'}})),{status:409});
 const userReply=await f.service.send(alice,'chat-book',input({id:'failed-user-reply',replyTo:{turnId:'failed-source',role:'user'}}));assert.equal(userReply.replyTo.text,input().text);
 await f.seed(alice,{...f.book,contentVersion:'edition-2'});await assert.rejects(f.service.send(alice,'chat-book',input({id:'stale-reply',contentVersion:'edition-2',replyTo:{turnId:'failed-source',role:'user'}})),{status:409});
});

test('message replies resolve archived receipts and restored references remain idempotent',async t=>{
 const f=await fixture(t,{generator:async()=>validAnswer()});
 for(let i=0;i<101;i++)await f.service.send(alice,'chat-book',input({id:'archived-'+i,text:'Question '+i}));
 assert.equal((await f.service.view(alice,'chat-book')).turns.some(t=>t.id==='archived-0'),false);
 const request=input({id:'reply-archived',replyTo:{turnId:'archived-0',role:'user'}}),reply=await f.service.send(alice,'chat-book',request);assert.deepEqual(reply.replyTo,{turnId:'archived-0',role:'user',text:'Question 0'});
 const exported=await f.service.exportHistory(alice,'chat-book');await f.seed(bob);assert.equal((await f.service.restoreHistory(bob,f.book,exported,[f.book])).restored,102);assert.equal((await f.service.restoreHistory(bob,f.book,exported,[f.book])).restored,0);
 const restoredReply=await f.service.send(bob,'chat-book',request);assert.deepEqual(restoredReply.replyTo,reply.replyTo);
});

test('message reactions resolve from this owner and conversation, survive retry/export and reach the next explicit send',async t=>{
 const jobs=[],f=await fixture(t,{generator:async job=>{jobs.push(job);return validAnswer();}});
 await f.service.send(alice,'chat-book',input({id:'react-source'}));
 const reaction={turnId:'react-source',role:'assistant',emoji:'💡'},request=input({id:'react-followup',text:'Continue',reactions:[reaction]});
 const saved=await f.service.send(alice,'chat-book',request);
 assert.deepEqual(jobs[1].reactions,[{...reaction,text:'这里解释当前原文的意思。'}]);
 assert.deepEqual(await f.service.send(alice,'chat-book',request),saved);assert.equal(jobs.length,2);
 await assert.rejects(f.service.send(alice,'chat-book',{...request,reactions:[{...reaction,emoji:'🤔'}]}),{status:409});
 await assert.rejects(f.service.send(alice,'chat-book',input({id:'react-missing',reactions:[{...reaction,turnId:'not-owned'}]})),{status:404});
 await f.seed(bob);await assert.rejects(f.service.send(bob,'chat-book',input({id:'react-cross-owner',reactions:[reaction]})),{status:404});
 const archive=await f.service.exportHistory(alice,'chat-book');assert.deepEqual(archive.turns.at(-1).reactions,saved.reactions);
 await f.service.restoreHistory(bob,f.book,archive,[f.book]);assert.deepEqual((await f.service.findTurn(bob,'chat-book','react-followup')).reactions,saved.reactions);
 assert.equal((await f.service.restoreHistory(bob,f.book,archive,[f.book])).restored,0);
});

test('book-chat questions retain explicit client provenance in the notebook mirror',async t=>{
 const {service,library}=await fixture(t);
 await service.send(alice,'chat-book',input({id:'platform-web'}),{clientPlatform:'web'});
 await service.send(alice,'chat-book',input({id:'platform-ios'}),{clientPlatform:'ios'});
 await service.send(alice,'chat-book',input({id:'platform-mac'}),{clientPlatform:'macos'});
 const records=await library.records(alice,'chat-book');
 assert.equal(records.questions.find(row=>row.id==='chat-platform-web').clientPlatform,'web');
 assert.equal(records.questions.find(row=>row.id==='chat-platform-ios').clientPlatform,'ios');
 assert.equal(records.questions.find(row=>row.id==='chat-platform-mac').clientPlatform,'macos');
});

test('an excerpt-only question has no previous turns or additional book tools in the model job',async t=>{
 let boundedJob;
 const quote={kind:'leafhour-reading-quote',schemaVersion:1,bookId:'chat-book',contentVersion:'edition-1',chapterId:'ch1',parts:[{passageId:'p1',layer:'original',start:0,end:5,text:'First'}]};
 const {service,book}=await fixture(t,{generator:async job=>{
  if(job.requestId==='bounded-question'){
   boundedJob={selectionOnly:job.selectionOnly,history:job.history,bookTitle:job.book.title,chapterTitle:job.chapterTitle,quote:job.quote,definitions:job.tools.definitions.map(d=>d.name),context:await job.tools.execute('reader_get_context'),wholePage:await job.tools.execute('reader_read_chapter',{bookId:'chat-book',chapterId:'ch1'})};
   await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p1',quote:'First'});
  }
  return validAnswer();
 }});
 await service.send(alice,'chat-book',input({id:'earlier-question',text:'EARLIER CONVERSATION'}));
 const question=input({id:'bounded-question',selectionOnly:true,quote});
 const turn=await service.send(alice,'chat-book',question);
 assert.equal(turn.status,'completed');assert.equal(turn.selectionOnly,true);assert.deepEqual(boundedJob.history,[]);
 assert.deepEqual(boundedJob.definitions,['reader_get_context','reader_cite']);
 assert.equal(boundedJob.context.passages[0].original,'First');assert.ok(boundedJob.wholePage.error);
 assert.equal(turn.answer.sourceRefs[0].quote,'First');
 assert.equal(boundedJob.bookTitle,undefined);assert.equal(boundedJob.chapterTitle,undefined);
 const backup=await service.exportHistory(alice,'chat-book'),saved=backup.turns.find(row=>row.id===turn.id);
 assert.equal(saved.selectionOnly,true);assert.deepEqual(saved.quote,quote);
 const checked=await service.validateHistory(alice,book,backup,[book]);assert.equal(checked.find(row=>row.id===turn.id).selectionOnly,true);
 delete saved.selectionOnly;
 await assert.rejects(service.validateHistory(alice,book,backup,[book]),status(409));
 await assert.rejects(service.send(alice,'chat-book',input({id:'new-bad-question',selectionOnly:true})),status(400));
 await assert.rejects(service.send(alice,'chat-book',input({id:'bounded-question',quote})),status(409));
});

test('chapter recap uses a separate grounded prompt and validates the reference boundary on restore',async t=>{
 let generated,releaseCount=0;
 const quote={kind:'leafhour-reading-quote',schemaVersion:1,purpose:'chapter-recap',bookId:'chat-book',contentVersion:'edition-1',chapterId:'ch1',parts:[{passageId:'p2',layer:'original',start:0,end:6,text:'Second'}]};
 const {service,book}=await fixture(t,{generator:async job=>{
  if(job.requestId==='recap-unreferenced')return validAnswer();
  const context=await job.tools.execute('reader_get_context');
  generated={history:job.history,quote:job.quote,context,progress:job.onProgress};
  await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p2',quote:'Second'});
  await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p1',quote:'First source sentence.'});
  return {...validAnswer(),summary:'An event later in the story leaks through model memory.'};
 }});
 const payload=input({id:'recap-selected',passageId:'p2',text:'Recap the chapter through this point.',selectionOnly:true,quote});
 await assert.rejects(service.send(alice,'chat-book',{...payload,selectionOnly:undefined}),status(400));
 const turn=await service.send(alice,'chat-book',payload,{onProgress:async()=>{releaseCount++;}});
 assert.equal(turn.status,'completed');
 assert.equal(releaseCount,0);
 assert.deepEqual(generated.history,[]);
 assert.deepEqual(generated.quote,quote);
 assert.equal(generated.progress,undefined);
 assert.deepEqual(generated.context.passages.map(row=>row.original),['First source sentence.','Second']);
 assert.deepEqual(turn.answer.sourceRefs.map(row=>row.passageId),['p1','p2']);
 assert.equal(turn.answer.summary,'First source sentence.\n\nSecond');
 const pending=await service.send(alice,'chat-book',{...payload,id:'recap-unreferenced'});
 assert.equal(pending.status,'failed');
 const backup=await service.exportHistory(alice,'chat-book');
 assert.ok((await service.validateHistory(alice,book,backup,[book])).some(row=>row.quote?.purpose==='chapter-recap'));
 const altered=backup.turns.find(row=>row.id===turn.id);
 altered.answer.summary='Invented future events never belong in the exported recap.';
 altered.answer.sourceRefs[0].chapterTitle='Unverified future events.';
 const restored=await service.validateHistory(alice,book,backup,[book]);
 assert.equal(restored.find(row=>row.id===turn.id).answer.summary,turn.answer.summary);
 assert.deepEqual(restored.find(row=>row.id===turn.id).answer.sourceRefs[0].chapterTitle,turn.answer.sourceRefs[0].chapterTitle);
 altered.answer.sourceRefs[1].quote='source sentence.';
 await assert.rejects(service.validateHistory(alice,book,backup,[book]),status(400));
});

test('character questions only publish exact evidence that had been shown in the card',async t=>{
 const quote={kind:'leafhour-reading-quote',schemaVersion:1,purpose:'character-evidence',bookId:'chat-book',contentVersion:'edition-1',chapterId:'ch1',parts:[
  {passageId:'p1',layer:'original',start:0,end:5,text:'First'},
  {passageId:'p2',layer:'original',start:0,end:6,text:'Second'}
 ]};
 let releases=0;
 const {service,book}=await fixture(t,{generator:async job=>{
  assert.deepEqual(job.history,[]);
  assert.equal(job.onProgress,undefined);
  const context=await job.tools.execute('reader_get_context');
  assert.deepEqual(context.passages.map(({original})=>original),['First','Second']);
  const candidate={...validAnswer(),summary:'A model could recall events from much later.'};
  if(job.requestId==='character-no-evidence')return candidate;
  if(job.requestId==='character-malformed-citation'){
   assert.equal((await job.tools.execute('reader_cite')).error.code,'INVALID_ARGUMENTS');
   return candidate;
  }
  if(job.requestId==='character-foreign-citation'){
   assert.equal((await job.tools.execute('reader_cite',{bookId:'another-book',passageId:'p1',layer:'original',quote:'First'})).error.code,'SCOPE_DENIED');
   return candidate;
  }
  assert.equal((await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p1',layer:'original',quote:'source sentence.'})).error.code,'UNREAD_SOURCE');
  if(job.requestId==='character-invalid-citation')return candidate;
  await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p2',layer:'original',quote:'Second'});
  await job.tools.execute('reader_cite',{bookId:'chat-book',passageId:'p1',layer:'original',quote:'First'});
  return candidate;
 }});
 const payload=input({id:'character-evidence',passageId:'p1',text:'What does the text say about this character?',selectionOnly:true,quote});
 const turn=await service.send(alice,'chat-book',payload,{onProgress:async()=>{releases++;}});
 assert.equal(turn.status,'completed',turn.error);
 assert.equal(releases,0);
 assert.equal(turn.answer.summary,'First\n\nSecond');
 assert.deepEqual(turn.answer.sourceRefs.map(ref=>ref.passageId),['p1','p2']);
 const noEvidence=await service.send(alice,'chat-book',{...payload,id:'character-no-evidence'});
 assert.equal(noEvidence.status,'failed');
 assert.equal(noEvidence.answer,null);
 assert.equal(noEvidence.failureCode,'no_character_evidence');
 for(const id of ['character-invalid-citation','character-malformed-citation','character-foreign-citation']){
  const invalidCitation=await service.send(alice,'chat-book',{...payload,id});
  assert.equal(invalidCitation.failureCode,'result_invalid',id);
 }
 const backup=await service.exportHistory(alice,'chat-book');
 const saved=backup.turns.find(row=>row.id===turn.id);
 saved.answer.summary='An unsupported later event.';
 const restored=await service.validateHistory(alice,book,backup,[book]);
 assert.equal(restored.find(row=>row.id===turn.id).answer.summary,turn.answer.summary);
 assert.equal(restored.find(row=>row.id===noEvidence.id).failureCode,'no_character_evidence');
 saved.answer.sourceRefs[0].quote='source sentence.';
 await assert.rejects(service.validateHistory(alice,book,backup,[book]),status(400));
 saved.quote.parts[0]={passageId:'p1',layer:'original',start:0,end:16,text:'source sentence.'};
 await assert.rejects(service.validateHistory(alice,book,backup,[book]),status(409));
 saved.status='failed';
 saved.answer=null;
 await assert.rejects(service.validateHistory(alice,book,backup,[book]),status(409));
});

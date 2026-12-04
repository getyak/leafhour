import test from 'node:test';
import {createChatBudget} from '../harness/chat-generator.mjs';
import assert from 'node:assert/strict';
import {createReadingAgentTools} from '../server/reading-agent-tools.mjs';
import {createWebSearch,searchOpenLibrary} from '../server/reading-agent-search.mjs';
import {safeChatUrl} from '../app/library-chat-markdown.mjs';
// Existing Agent capability checks explicitly opt into library scope; default-book denial is covered in reading-chat-scope.test.mjs.
const book=(id='one',text='First passage.')=>({bookId:id,title:'Book '+id,author:'Author',visibility:'private',contentVersion:'v1',source:{filename:'secret'},chapters:[{id:'c1',title:'Chapter',startPassageId:'p1'}],sections:[{chapterId:'c1',paragraphs:[{id:'p1',original:text,translations:{literal:{text:'直译匹配',status:'draft'},interpretive:{text:'意译匹配',status:'ready'}}},{id:'p2',original:'Second passage.',translations:{}}]}]});
function setup(books=[book()]){const data=new Map(books.map(b=>[b.bookId,b])),user={id:'me'};let lists=0;const library={getBook:async(u,id)=>{assert.equal(u,user);if(!data.has(id))throw Error('private secret');return structuredClone(data.get(id));},list:async u=>{assert.equal(u,user);lists++;return [...data.values()];}};return {data,library,user,tools:createReadingAgentTools({scope:'library',library,user,bookId:'one',passageId:'p1',searchBooks:async()=>[],searchWeb:async()=>({sources:[]})}),lists:()=>lists};}

test('reading receipts identify the delivered book, chapter, passage and partial result without copying source payloads',async()=>{
 const s=setup(),activity=[],tools=createReadingAgentTools({...s,scope:'book',bookId:'one',passageId:'p1',onActivity:async item=>activity.push(item)});
 await tools.execute('reader_get_context');
 const [started,finished]=activity;assert.ok(started.callId);assert.equal(finished.callId,started.callId);
 assert.equal(finished.bookTitle,'Book one');assert.equal(finished.chapterTitle,'Chapter');assert.equal(finished.passageId,'p1');assert.equal(finished.contentVersion,'v1');
 assert.equal(finished.resultKind,'passages');assert.equal(finished.resultCount,1);assert.equal(finished.hasMore,true);
 assert.equal(JSON.stringify(activity).includes('First passage.'),false);assert.equal(JSON.stringify(activity).includes('secret'),false);
});

test('search receipts distinguish an empty result, a returned page and partial external failure',async()=>{
 const s=setup(),activity=[],tools=createReadingAgentTools({...s,scope:'library',bookId:'one',onActivity:async item=>activity.push(item),searchBooks:async()=>{throw Error('PROVIDER_SECRET');}});
 await tools.execute('reader_search',{query:'not present'});await tools.execute('reader_search',{query:'匹配',limit:1});await tools.execute('reader_recommend_books',{query:'not present'});
 const completed=activity.filter(a=>a.status==='completed');
 assert.deepEqual(completed.map(a=>[a.query,a.resultKind,a.resultCount]),[['not present','matches',0],['匹配','matches',1],['not present','books',0]]);
 assert.equal(completed[1].hasMore,true);assert.equal(completed[2].partialFailure,true);assert.equal(JSON.stringify(activity).includes('PROVIDER_SECRET'),false);
});

test('failed reads do not add inaccessible titles or provider messages to evidence',async()=>{
 const s=setup(),activity=[],tools=createReadingAgentTools({...s,scope:'library',bookId:'one',onActivity:async item=>activity.push(item)});
 await tools.execute('reader_read_chapter',{bookId:'inaccessible',chapterId:'c1'});
 const failed=activity.at(-1);assert.equal(failed.status,'failed');assert.ok(failed.callId);assert.equal(failed.bookTitle,undefined);assert.equal(failed.resultCount,undefined);assert.equal(JSON.stringify(activity).includes('private secret'),false);
});

test('different cited layers of one passage have distinct registered versioned links',async()=>{
 const {tools}=setup();await tools.execute('reader_get_context');
 const original=await tools.execute('reader_cite',{bookId:'one',passageId:'p1',layer:'original',quote:'First'}),literal=await tools.execute('reader_cite',{bookId:'one',passageId:'p1',layer:'literal',quote:'直译'});
 assert.notEqual(original.url,literal.url);
 for(const ref of [original,literal]){const url=new URL(ref.url,'https://reader.test');assert.equal(url.searchParams.get('layer'),ref.layer);assert.equal(url.searchParams.get('contentVersion'),'v1');assert.equal(safeChatUrl(ref.url,{sourceRefs:[original,literal]}),ref.url);}
 const base='/read?book=one&passage=p1';assert.equal(safeChatUrl(base,{sourceRefs:[{...original,url:base},{...literal,url:base}]}),null,'ambiguous historical links must not pick the first text layer');
});
test('identity injection and inaccessible books fail safely; list metadata cannot leak records',async()=>{const {tools}=setup();assert.equal(tools.definitions.length,12);for(const d of tools.definitions)assert.equal(d.parameters.additionalProperties,false);assert.ok((await tools.execute('reader_list_books',{userId:'other'})).error);assert.deepEqual(await tools.execute('reader_get_outline',{bookId:'other'}),await tools.execute('reader_get_outline',{bookId:'missing'}));const result=await tools.execute('reader_list_books',{});assert.equal(result.books[0].title,'Book one');assert.equal(JSON.stringify(result).includes('secret'),false);});
test('cross-book exact citations require read visibility and verify cited layers and versions',async()=>{const {tools,data,lists}=setup([book(),book('two')]);assert.ok((await tools.execute('reader_cite',{bookId:'two',passageId:'p1',quote:'First',layer:'original'})).error);await tools.execute('reader_read_chapter',{bookId:'two',chapterId:'c1'});const ref=await tools.execute('reader_cite',{bookId:'two',passageId:'p1',quote:'直译',layer:'literal'});assert.match(ref.url,/book=two/);assert.equal(ref.layer,'literal');const refs=tools.sources();refs[0].quote='tamper';assert.equal(tools.sources()[0].quote,'直译');await tools.verify();assert.equal(lists(),0);data.get('two').sections[0].paragraphs[0].translations.literal.text='changed';await assert.rejects(tools.verify());});
test('search independently finds literal and interpretive layers and paginates',async()=>{const {tools}=setup();const a=await tools.execute('reader_search',{query:'匹配',limit:1});assert.equal(a.results[0].layer,'literal');assert.equal(a.nextOffset,1);const b=await tools.execute('reader_search',{query:'匹配',offset:a.nextOffset,limit:1});assert.equal(b.results[0].layer,'interpretive');assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'First',layer:'original'})).error);});
test('long Unicode layers continue without hidden-tail citation or dropping a translation',async()=>{const b=book();b.sections[0].paragraphs[0].translations.interpretive.text='中😀'.repeat(12000)+'TAIL';const {tools}=setup([b]);let page=await tools.execute('reader_get_context',{});assert.ok(page.nextCursor);assert.ok(Buffer.byteLength(JSON.stringify(page))<=24576);assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'TAIL',layer:'interpretive'})).error);await tools.execute('reader_get_context',{});assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'TAIL',layer:'interpretive'})).error);let n=0;while(page.nextCursor){page=await tools.execute('reader_read_chapter',page.nextCursor);assert.ok(Buffer.byteLength(JSON.stringify(page))<=24576);assert.ok(++n<100);}assert.equal((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'TAIL',layer:'interpretive'})).quote,'TAIL');});
test('external errors are visible and sanitized; cancellation stops activity',async()=>{const s=setup();const controller=new AbortController();const tools=createReadingAgentTools({scope:'library',...s,bookId:'one',signal:controller.signal,searchBooks:async()=>{throw Error('SECRET');},searchWeb:async()=>{throw Error('SECRET');}});const r=await tools.execute('reader_recommend_books',{query:'x'});assert.equal(r.external.status,'failed');assert.equal(JSON.stringify(r).includes('SECRET'),false);assert.ok((await tools.execute('reader_search_web',{query:'x'})).error);controller.abort();await assert.rejects(tools.execute('reader_get_context',{}),{name:'AbortError'});});
test('web budget rejection and asynchronous reserve prevent paid dispatch',async()=>{const old=globalThis.fetch;let calls=0;globalThis.fetch=async()=>{calls++;throw Error('unexpected');};try{const search=createWebSearch({env:{DEEPSEEK_API_KEY:'test'}});await assert.rejects(search('query',{reserveRequest:()=>{throw Error('budget');}}));await assert.rejects(search('query',{reserveRequest:async()=>{throw Error('budget');}}));await assert.rejects(search('query',{}));assert.equal(calls,0);}finally{globalThis.fetch=old;}});
test('Open Library uses fixed host and refuses redirects and invalid work keys',async()=>{const old=globalThis.fetch;globalThis.fetch=async(url,options)=>{assert.equal(new URL(url).hostname,'openlibrary.org');assert.equal(options.redirect,'error');return new Response(JSON.stringify({docs:[{key:'/works/OL123W',title:'Real',author_name:['A']},{key:'https://evil',title:'Fake'}]}));};try{const result=await searchOpenLibrary('book',{limit:3});assert.equal(result.length,1);assert.equal(result[0].url,'https://openlibrary.org/works/OL123W');}finally{globalThis.fetch=old;}});
test('context activity identifies actual successfully read book and chapter',async()=>{const s=setup(),activity=[];const tools=createReadingAgentTools({scope:'library',...s,bookId:'one',onActivity:async a=>activity.push(a)});await tools.execute('reader_get_context',{});assert.equal(activity.at(-1).bookId,'one');assert.equal(activity.at(-1).chapterId,'c1');assert.equal(activity.at(-1).status,'completed');});
test('version change and access revocation invalidate only accessed books',async()=>{const s=setup([book(),book('unrelated')]);await s.tools.verify();s.data.get('unrelated').contentVersion='v2';await s.tools.execute('reader_read_chapter',{bookId:'one',chapterId:'c1'});await s.tools.verify();s.data.get('one').contentVersion='v2';await assert.rejects(s.tools.verify());const revoked=setup();await revoked.tools.execute('reader_get_context',{});revoked.data.delete('one');await assert.rejects(revoked.tools.verify());});
test('real isolated library denies another account and preserves paragraph paging',async t=>{const {mkdtemp,rm}=await import('node:fs/promises'),{tmpdir}=await import('node:os'),{createLibraryService}=await import('../server/library-service.mjs');const dir=await mkdtemp(tmpdir()+'/reading-tools-');t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:dir,catalogDir:null}),user={id:'a'},other={id:'b'};const own=await library.importDocument(user,{filename:'own.txt',bytes:Buffer.from('First.\n\nSecond.\n\nThird.')}),privateBook=await library.importDocument(other,{filename:'private.txt',bytes:Buffer.from('Private.')});const tools=createReadingAgentTools({scope:'library',library,user,bookId:own.bookId});const denied=await tools.execute('reader_get_outline',{bookId:privateBook.bookId});assert.deepEqual(denied,await tools.execute('reader_get_outline',{bookId:'missing'}));const first=await tools.execute('reader_read_chapter',{bookId:own.bookId,chapterId:own.chapters[0].id,limit:1});assert.equal(first.passages[0].original,'First.');const second=await tools.execute('reader_read_chapter',{bookId:own.bookId,chapterId:own.chapters[0].id,offset:first.nextOffset,limit:1});assert.equal(second.passages[0].original,'Second.');assert.equal(second.passages[0].translationStatus.literal,'missing');});
test('cancelling an in-flight provider rejects without waiting for a late result',async()=>{const s=setup(),c=new AbortController();let started;const ready=new Promise(r=>started=r);const tools=createReadingAgentTools({scope:'library',...s,bookId:'one',signal:c.signal,searchWeb:async()=>{started();return new Promise(()=>{});}});const pending=tools.execute('reader_search_web',{query:'x'});await ready;c.abort();await assert.rejects(Promise.race([pending,new Promise((_,reject)=>setTimeout(()=>reject(Error('cancellation timeout')),100))]),{name:'AbortError'});});
test('real imported bilingual titles remain readable and discoverable in either language',async t=>{const {mkdtemp,rm}=await import('node:fs/promises'),{tmpdir}=await import('node:os'),{createLibraryService}=await import('../server/library-service.mjs');const dir=await mkdtemp(tmpdir()+'/reading-tools-titles-');t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:dir,catalogDir:null}),user={id:'titles'};const imported=await library.importDocument(user,{filename:'ExampleNovel.txt',bytes:Buffer.from('First paragraph.')});assert.equal(typeof imported.title,'object');const tools=createReadingAgentTools({scope:'library',library,user,bookId:imported.bookId,searchBooks:async()=>[]});assert.equal((await tools.execute('reader_list_books',{})).books[0].title,'ExampleNovel');assert.equal((await tools.execute('reader_list_books',{query:'ExampleNovel'})).books.length,1);assert.equal((await tools.execute('reader_recommend_books',{query:'ExampleNovel'})).local.length,1);const context=await tools.execute('reader_get_context',{});assert.equal(context.title,'ExampleNovel');assert.equal(JSON.stringify(context).includes('filename'),false);
const bilingual=book();bilingual.title={zh:'百年孤独',en:'One Hundred Years of Solitude'};const s=setup([bilingual]);for(const query of ['百年孤独','One Hundred Years']){const listed=await s.tools.execute('reader_list_books',{query});assert.equal(listed.books[0].title,'百年孤独');assert.equal(JSON.stringify(listed).includes('secret'),false);const recommended=await s.tools.execute('reader_recommend_books',{query});assert.equal(recommended.local[0].title,'百年孤独');}});
test('runtime signal cancels default in-flight web fetch without completed activity',async()=>{
 const old=globalThis.fetch,controller=new AbortController(),activity=[];let ready,fetchSignal;const started=new Promise(r=>ready=r);
 globalThis.fetch=async(url,options)=>{fetchSignal=options.signal;ready();return new Promise((resolve,reject)=>options.signal?.addEventListener('abort',()=>reject(options.signal.reason),{once:true}));};
 try{const tools=createReadingAgentTools({scope:'library',library:{},user:{id:'me'},bookId:'one',env:{DEEPSEEK_API_KEY:'fixture'},onActivity:async a=>activity.push(a)});const pending=tools.execute('reader_search_web',{query:'x'},{signal:controller.signal,reserveRequest:()=>({})});await started;controller.abort();await assert.rejects(Promise.race([pending,new Promise((_,reject)=>setTimeout(()=>reject(Error('cancellation timeout')),100))]),{name:'AbortError'});assert.equal(fetchSignal.aborted,true);assert.deepEqual(activity.map(a=>a.status),['running']);}finally{globalThis.fetch=old;}
});
test('runtime abort during awaited activity prevents subsequent provider dispatch',async()=>{
 let release,ready,dispatches=0;const paused=new Promise(r=>release=r),started=new Promise(r=>ready=r),controller=new AbortController();const tools=createReadingAgentTools({scope:'library',library:{},user:{id:'me'},bookId:'one',onActivity:async()=>{ready();await paused;},searchWeb:async()=>{dispatches++;return {sources:[]};}});
 const pending=tools.execute('reader_search_web',{query:'x'},{signal:controller.signal});await started;controller.abort();release();await assert.rejects(pending,{name:'AbortError'});assert.equal(dispatches,0);
});
test('synchronous abort from an activity consumes its concurrent rejection',async()=>{
 const controller=new AbortController();const tools=createReadingAgentTools({scope:'library',library:{},user:{id:'me'},bookId:'one',onActivity:()=>{controller.abort();return Promise.reject(Error('late activity failure'));}});await assert.rejects(tools.execute('reader_search_web',{query:'x'},{signal:controller.signal}),{name:'AbortError'});await new Promise(r=>setTimeout(r,0));
});
test('partial translated paragraph exposes only a continuation cursor then allows its exact tail citation',async()=>{
 const b=book();b.sections[0].paragraphs[1].translations={literal:{text:'译😀'.repeat(6000)+'真实尾部',status:'draft'}};
 const {tools}=setup([b]);let page=await tools.execute('reader_read_chapter',{bookId:'one',chapterId:'c1'});assert.ok(page.nextCursor);assert.equal(page.nextOffset,null);
 assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p2',layer:'literal',quote:'真实尾部'})).error);
 while(page.nextCursor){page=await tools.execute('reader_read_chapter',page.nextCursor);if(page.nextCursor)assert.equal(page.nextOffset,null);}
 assert.equal((await tools.execute('reader_cite',{bookId:'one',passageId:'p2',layer:'literal',quote:'真实尾部'})).quote,'真实尾部');
});
test('continuation offsets apply only to selected paragraph and preserve the following paragraph',async()=>{const {tools}=setup([book('one','x'.repeat(9000)+'UNSEEN_TAIL')]);const first=await tools.execute('reader_read_chapter',{bookId:'one',chapterId:'c1'});assert.ok(first.nextCursor);assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'UNSEEN_TAIL'})).error);const continued=await tools.execute('reader_read_chapter',first.nextCursor);assert.equal(continued.error,undefined);assert.equal(continued.passages[1].original,'Second passage.');assert.equal((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'UNSEEN_TAIL'})).quote,'UNSEEN_TAIL');});
test('failed page delivery cannot register unseen text or a failed citation',async()=>{const s=setup();let rejectCompletion=true;const tools=createReadingAgentTools({scope:'library',...s,bookId:'one',onActivity:async a=>{if(rejectCompletion&&a.status==='completed')throw Error('delivery failed');}});assert.ok((await tools.execute('reader_get_context',{})).error);rejectCompletion=false;assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'First'})).error);await tools.execute('reader_get_context',{});rejectCompletion=true;assert.ok((await tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'First'})).error);assert.deepEqual(tools.sources(),[]);});
test('hard result limits never publish staged page ranges or source references',async()=>{const s=setup();s.data.get('one').chapters[0].title='大'.repeat(9000);assert.ok((await s.tools.execute('reader_read_chapter',{bookId:'one',chapterId:'c1'})).error);assert.ok((await s.tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'First'})).error);s.data.get('one').chapters[0].title='Chapter';await s.tools.execute('reader_get_context',{});s.data.get('one').chapters[0].title='大'.repeat(9000);assert.ok((await s.tools.execute('reader_cite',{bookId:'one',passageId:'p1',quote:'First'})).error);assert.deepEqual(s.tools.sources(),[]);});

test('the pinned auxiliary request admits exactly one charged search and no hidden retry',async()=>{
 const previous=globalThis.fetch,requests=[],reservations=[];
 globalThis.fetch=async(url,options)=>{requests.push({url:String(url),body:JSON.parse(options.body)});throw Error('fixture stopped before external transport');};
 try{
  const search=createWebSearch({env:{DEEPSEEK_API_KEY:'isolated-fixture'}});
  await assert.rejects(search('one isolated query',{reserveRequest:r=>{reservations.push(r);return {maxTokens:r.maxTokens};}}));
  assert.equal(requests.length,1);assert.equal(reservations.length,1);
  assert.equal(reservations[0].kind,'web');assert.equal(reservations[0].maxTokens,1024);
  assert.equal(requests[0].body.model,'deepseek-flash');assert.equal(requests[0].body.max_tokens,1024);
  assert.deepEqual(requests[0].body.tools,[{type:'web_search_20250305',name:'web_search',max_uses:1}]);
 }finally{globalThis.fetch=previous;}
});
test('an unaffordable legacy standalone tool fee rejects before any auxiliary HTTP dispatch',async()=>{
 const previous=globalThis.fetch;let calls=0;
 globalThis.fetch=async()=>{calls++;throw Error('must not dispatch');};
 try{
  const pricing={checkedAt:'2026-10-30T00:00:00Z',validUntil:'2026-11-03T00:00:00Z',inputMissPerMillion:2,outputPerMillion:8,searchPerThousand:5,fetchPerThousand:5,toolFeeBasis:'standalone-upper-bound'};
  const budget=createChatBudget({pricing,maxCostCny:.01,clock:()=>Date.parse('2026-11-01T00:00:00Z')});
  await assert.rejects(createWebSearch({env:{DEEPSEEK_API_KEY:'isolated-fixture'}})('one isolated query',{reserveRequest:budget.reserveRequest}),/budget/i);
  assert.equal(calls,0);assert.equal(budget.snapshot().requests,0);assert.equal(budget.snapshot().reservedCostCny,0);
 }finally{globalThis.fetch=previous;}
});

test('excerpt-only tools register the exact delivered Unicode range and reject other evidence',async()=>{
 const original='旁白 🌱选句。接下来会发生的事。';
 const s=setup([book('one',original),book('two','Other book.')]);
 const selected='🌱选句。',start=original.indexOf(selected);
 const excerpt={kind:'leafhour-reading-quote',schemaVersion:1,bookId:'one',contentVersion:'v1',chapterId:'c1',parts:[{passageId:'p1',layer:'original',start,end:start+selected.length,text:selected}]};
 const scoped=createReadingAgentTools({...s,scope:'book',bookId:'one',passageId:'p1',excerpt});
 assert.deepEqual(scoped.definitions.map(definition=>definition.name),['reader_get_context','reader_cite']);
 const delivered=await scoped.execute('reader_get_context');
 assert.equal(delivered.passages[0].original,selected);
 assert.equal(delivered.passages[0].visibleRanges.original.charEnd,Array.from('旁白 '+selected).length);
 assert.doesNotMatch(JSON.stringify(delivered),/旁白|接下来|直译匹配|Second passage/);
 for(const [name,params] of [['reader_read_chapter',{bookId:'one',chapterId:'c1'}],['reader_search',{query:'接下来'}],['reader_get_outline',{bookId:'one'}],['reader_list_books',{}],['get_preferences',{}]])assert.ok((await scoped.execute(name,params)).error,name);
 const citation=await scoped.execute('reader_cite',{bookId:'one',passageId:'p1',layer:'original',quote:selected});
 assert.equal(citation.quote,selected);assert.equal(citation.chapterTitle,undefined);
 assert.equal(scoped.sources()[0].chapterTitle,'Chapter');
 assert.ok((await scoped.execute('reader_cite',{bookId:'one',passageId:'p1',layer:'original',quote:'接下来'})).error);
 assert.ok((await scoped.execute('reader_cite',{bookId:'one',passageId:'p1',layer:'literal',quote:'直译匹配'})).error);
 await scoped.verify();
});

test('a chapter recap pages only original evidence through the exact selected endpoint',async()=>{
 const earlier='中😀'.repeat(2300),b=book('one',earlier);
 b.sections[0].paragraphs.push({id:'p3',original:'The rabbit took a watch. Later it revealed FUTURE-TAIL.',translations:{literal:{text:'TRANSLATED-TAIL',status:'draft'}}},{id:'p4',original:'FUTURE-PARAGRAPH'});
 b.chapters.push({id:'c2',title:'FUTURE-CHAPTER-TITLE'});
 b.sections.push({chapterId:'c2',paragraphs:[{id:'p5',original:'FUTURE-CHAPTER'}]});
 const s=setup([b]),selected='took a watch.',start=b.sections[0].paragraphs[2].original.indexOf(selected);
 const excerpt={kind:'leafhour-reading-quote',schemaVersion:1,purpose:'chapter-recap',bookId:'one',chapterId:'c1',contentVersion:'v1',parts:[{passageId:'p3',layer:'original',start,end:start+selected.length,text:selected}]};
 const tools=createReadingAgentTools({...s,scope:'book',bookId:'one',excerpt});
 assert.deepEqual(tools.definitions.map(tool=>tool.name),['reader_get_context','reader_read_chapter','reader_cite']);
 for(const args of [{chapterId:'c2'},{chapterId:'c1',passageId:'p4',layer:'original',charOffset:0},{chapterId:'c1',passageId:'p3',layer:'literal',charOffset:0},{chapterId:'c1',passageId:'p3',layer:'original',charOffset:40}]){
   assert.ok((await tools.execute('reader_read_chapter',{bookId:'one',...args})).error);
 }
 const requested={bookId:'one',passageId:'p3',quote:selected,layer:'original'};
 assert.equal((await tools.execute('reader_cite',requested)).error.code,'UNREAD_SOURCE');
 let page=await tools.execute('reader_get_context'),visited=[],steps=0;
 do{
   assert.ok(++steps<20);
   assert.doesNotMatch(JSON.stringify(page),/FUTURE|TRANSLATED|chapterTitle/);
   visited.push(...page.passages);
   if(page.nextCursor)page=await tools.execute('reader_read_chapter',page.nextCursor);
   else if(page.nextOffset!==null)page=await tools.execute('reader_read_chapter',{bookId:'one',chapterId:'c1',offset:page.nextOffset});
   else break;
 }while(true);
 assert.equal(visited.filter(p=>p.passageId==='p1').map(p=>p.original).join(''),earlier);
 assert.equal(visited.at(-1).original,'The rabbit took a watch.');
 assert.equal(visited.at(-1).visibleRanges.original.totalChars,'The rabbit took a watch.'.length);
 assert.equal((await tools.execute('reader_cite',requested)).quote,selected);
 assert.equal((await tools.execute('reader_cite',{...requested,quote:'Later'})).error.code,'UNREAD_SOURCE');
 assert.ok((await tools.execute('reader_get_outline',{bookId:'one'})).error);
 assert.ok((await tools.execute('reader_search',{query:'FUTURE'})).error);
 await tools.verify();
});

test('task profiles bind bounded prompts and the exact tools supplied for each reading task',async()=>{
 const {readingAgentTask,readingTaskPrompt}=await import('../server/reading-agent-task.mjs');
 const selected=readingAgentTask({selectionOnly:true,quote:{purpose:'selection'}});
 const recap=readingAgentTask({selectionOnly:true,quote:{purpose:'chapter-recap'}});
 const character=readingAgentTask({selectionOnly:true,quote:{purpose:'character-evidence'}});
 assert.equal(selected.id,'selection');
 assert.deepEqual(selected.tools,['reader_get_context','reader_cite']);
 assert.deepEqual(character.tools,selected.tools);
 assert.deepEqual(recap.tools,['reader_get_context','reader_read_chapter','reader_cite']);
 assert.equal(readingAgentTask({book:null,quote:{purpose:'chapter-recap'}}).id,'shelf');
 assert.equal(readingAgentTask({book:{bookId:'one'},quote:{purpose:'chapter-recap'}}).id,'book');
 assert.match(readingTaskPrompt(recap),/Leafhour.*chapter-recap.*v1/);
 assert.doesNotMatch(readingTaskPrompt(recap),/reader_generate_image|查阅当前账号可读的书房/);
});

test('cross-chapter evidence exposes only delivered ranges to the native citation tool',async()=>{
 const source=book(),p=source.sections[0].paragraphs[0];
 p.original='PRIVATE_TAIL '.repeat(40)+'freedom is described here.';
 const {tools}=setup([source]);
 const chapterId=source.chapters[0].id;
 const result=await tools.execute('reader_get_evidence',{bookId:source.bookId,chapterIds:[chapterId],query:'freedom'});
 assert.equal(result.groups[0].status,'found');
 const args={bookId:source.bookId,passageId:p.id,layer:'original'};
 assert.equal((await tools.execute('reader_cite',{...args,quote:'freedom is described here.'})).passageId,p.id);
 assert.equal((await tools.execute('reader_cite',{...args,quote:'PRIVATE_TAIL '.repeat(20)})).error.code,'UNREAD_SOURCE');
});

test('book tools always bind the current book and selected passages never receive account records',async()=>{
 const reads=[];
 const library={accountReading:async(_user,tool,args)=>{reads.push([tool,args]);return {status:'ok'};}};
 const user={id:'owner'}, options={library,user,bookId:'current',scope:'library',readingRecordAccess:true,authorizeReadingRecords:async()=>true,searchWeb:null};
 const tools=createReadingAgentTools(options);
 assert.ok(tools.definitions.some(tool=>tool.name==='reader_get_reading_stats'));
 assert.ok(!tools.definitions.some(tool=>tool.name==='reader_list_reading_history'));
 assert.equal((await tools.execute('reader_get_reading_stats',{bookId:'other'})).error.code,'SCOPE_DENIED');
 assert.deepEqual(await tools.execute('reader_get_book_progress'),{status:'ok'});
 assert.deepEqual(reads,[['reader_get_book_progress',{bookId:'current'}]]);
 const scoped=createReadingAgentTools({...options,scope:'book',excerpt:{kind:'leafhour-reading-quote',schemaVersion:1,bookId:'current',contentVersion:'v1',chapterId:'chapter',parts:[{passageId:'p1',layer:'original',start:0,end:3,text:'abc'}]}});
 assert.ok(!scoped.definitions.some(tool=>tool.name==='reader_get_book_progress'));
 assert.equal((await scoped.execute('reader_get_book_progress')).error.code,'SCOPE_DENIED');
});

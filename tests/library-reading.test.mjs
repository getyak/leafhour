import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {createReaderServer} from '../server/server.mjs';
import {createHostedStore} from '../deploy/hosted-store.mjs';
import {digest} from '../server/document-import.mjs';
import {MAX_BOOK_BYTES} from '../server/book-capacity.mjs';
const owner={id:'reading-owner'},other={id:'other-reader'};
const intervals=[{startedAt:'2026-10-14T12:00:00Z',endedAt:'2026-10-14T12:10:00Z'},{startedAt:'2026-10-14T12:20:00Z',endedAt:'2026-10-14T12:30:00Z'}];
function sessionFor(book,patch={}){const p=book.sections[0].paragraphs;return {id:'session-1',bookId:book.bookId,contentVersion:book.contentVersion,source:'reader_focus',status:'paused',sequence:1,startedAt:'2026-10-14T12:00:00Z',endedAt:'2026-10-14T12:30:00Z',timeZone:'Asia/Singapore',start:{chapterId:book.sections[0].chapterId,passageId:p[0].id},end:{chapterId:book.sections[0].chapterId,passageId:p.at(-1).id},segments:intervals,...patch};}
async function local(t){const dir=await mkdtemp(path.join(tmpdir(),'page-by-page-reading-'));t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:path.join(dir,'source'),catalogDir:null,translator:null}),book=await library.importDocument(owner,{filename:'read.txt',bytes:Buffer.from('This is a real passage.\n\nThis is a second real passage.')});return {dir,library,book};}
function hostedFixture(){const rows=new Map(),blobs=new Map();return {env:{SUPABASE_URL:'https://store.example.com',SUPABASE_SECRET_KEY:'test-only-secret'},fetcher:async(url,options={})=>{const u=new URL(url);if(u.pathname==='/rest/v1/reader_documents'){const key=u.searchParams.get('key').slice(3);return Response.json(rows.has(key)?[structuredClone(rows.get(key))]:[]);}if(u.pathname==='/rest/v1/rpc/reader_document_cas'){const input=JSON.parse(options.body),old=rows.get(input.document_key),ok=(old?.version||0)===input.expected_version;if(ok)rows.set(input.document_key,{version:input.expected_version+1,value:structuredClone(input.document_value)});return Response.json(ok);}if(u.pathname.startsWith('/storage/v1/object/reader-originals/')){if(options.method==='POST'){blobs.set(u.pathname,Buffer.from(options.body));return Response.json({});}return new Response(blobs.get(u.pathname)||null,{status:blobs.has(u.pathname)?200:404});}throw Error('Unexpected hosted fixture route');}};}

test('actual intervals survive a fresh service and appear on the reader-local calendar',async t=>{
  const {dir,library,book}=await local(t);const saved=await library.saveReadingSession(owner,book.bookId,sessionFor(book));assert.equal(saved.durationSeconds,1200);assert.equal(saved.source,'reader_focus');
  const fresh=await createLibraryService({dataDir:path.join(dir,'source'),catalogDir:null,translator:null});const records=await fresh.records(owner,book.bookId);assert.equal(records.schemaVersion,3);assert.equal(records.readingSessions.length,1);
  const calendar=await fresh.readingActivity(owner,{month:'2026-10',timeZone:'Asia/Singapore'}),day=calendar.days.find(d=>d.date==='2026-10-14');assert.equal(day.durationSeconds,1200);assert.equal(day.books[0].bookId,book.bookId);assert.equal(day.details[0].passageId,book.sections[0].paragraphs.at(-1).id);
  assert.equal((await fresh.list(owner))[0].journey.status,'reading');assert.equal((await fresh.readingActivity(other,{month:'2026-10',timeZone:'Asia/Singapore'})).durationSeconds,0);await assert.rejects(fresh.saveReadingSession(other,book.bookId,sessionFor(book)),e=>e.status===404);
});
test('stale checkpoints, conflicting IDs and replayed read marks cannot erase a finished session',async t=>{
  const {library,book}=await local(t);const first=sessionFor(book);await library.saveReadingSession(owner,book.bookId,first);await library.saveReadingSession(owner,book.bookId,{...first,status:'finished',sequence:3});const stale=await library.saveReadingSession(owner,book.bookId,{...first,status:'active',sequence:2});assert.equal(stale.status,'finished');assert.equal(stale.sequence,3);
  await assert.rejects(library.saveReadingSession(owner,book.bookId,{...first,startedAt:'2026-10-14T11:59:00Z',sequence:4}),e=>e.status===409);
  const mark={id:'chapter-read-1',type:'chapter_read',chapterId:book.chapters[0].id};await library.recordReadingMilestone(owner,book.bookId,mark);await library.recordReadingMilestone(owner,book.bookId,mark);assert.equal((await library.records(owner,book.bookId)).readingMilestones.length,1);await assert.rejects(library.recordReadingMilestone(owner,book.bookId,{...mark,type:'chapter_reopened'}),e=>e.status===409);
});
test('daily goal and explicit whole-book status survive refresh without inferring completion from position',async t=>{
  const {library,book}=await local(t);await library.setReadingGoal(owner,book.bookId,{minutes:10});await assert.rejects(library.setReadingGoal(owner,book.bookId,{minutes:0}),e=>e.status===400);await library.recordReadingMilestone(owner,book.bookId,{id:'done',type:'book_finished'});let row=(await library.list(owner))[0];assert.equal(row.journey.dailyGoalMinutes,10);assert.equal(row.journey.status,'finished');await library.recordReadingMilestone(owner,book.bookId,{id:'again',type:'book_reopened'});row=(await library.list(owner))[0];assert.equal(row.journey.status,'reading');
});
test('private book summaries validate a saved position against real passages, never a fabricated projection',async t=>{
  const {dir,library,book}=await local(t);await library.saveProgress(owner,book.bookId,{chapterId:book.chapters[0].id,passageId:book.sections[0].paragraphs[0].id,offset:100,mode:'en',variant:'literal'});const file=path.join(dir,'source','users',digest(owner.id),'records',digest(book.bookId)+'.json'),records=JSON.parse(await readFile(file,'utf8'));records.position.passageId='a-removed-passage';await writeFile(file,JSON.stringify(records));assert.equal((await library.list(owner))[0].resume,null);
});
test('account progress retains a source scalar offset and validates it against the actual edition',async t=>{
 const {dir,library}=await local(t);
 const book=await library.importDocument(owner,{filename:'unicode.txt',bytes:Buffer.from('甲🚆乙')});
 const section=book.sections[0],p=section.paragraphs[0];
 const position={contentVersion:book.contentVersion,chapterId:section.chapterId,passageId:p.id,offset:0,withinParagraph:.5,mode:'en',variant:'literal'};
 const saved=await library.saveProgress(owner,book.bookId,{...position,sourceCharacterOffset:2,baseRevision:0});
 assert.equal(saved.sourceCharacterOffset,2);
 assert.equal((await library.records(owner,book.bookId)).position.sourceCharacterOffset,2);
 assert.equal((await library.list(owner)).find(row=>row.bookId===book.bookId).resume.sourceCharacterOffset,2);
 for(const value of [4,-1,1.25,'2'])await assert.rejects(
  library.saveProgress(owner,book.bookId,{...position,sourceCharacterOffset:value,baseRevision:1}),
  error=>error.status===400
 );
 await assert.rejects(library.saveProgress(owner,book.bookId,{...position,contentVersion:undefined,sourceCharacterOffset:2,baseRevision:1}),error=>error.status===400);
 assert.equal((await library.records(owner,book.bookId)).position.revision,1);
 const backup=await library.exportLibrary(owner),entry=backup.books.find(row=>row.book.bookId===book.bookId);
 const fresh=await createLibraryService({dataDir:path.join(dir,'valid-offset'),catalogDir:null,translator:null});
 await fresh.restoreLibrary(other,backup);
 assert.equal((await fresh.records(other,book.bookId)).position.sourceCharacterOffset,2);
 entry.records.position.sourceCharacterOffset=4;
 await assert.rejects(fresh.restoreLibrary(other,backup),error=>error.status===400);
 assert.equal((await fresh.records(other,book.bookId)).position.sourceCharacterOffset,2);
});
test('native reading checkpoints preserve the Web appearance fields they omit',async t=>{
 const {library,book}=await local(t),section=book.sections[0];
 const passage=section.paragraphs[0],next=section.paragraphs[1];
 const position={contentVersion:book.contentVersion,chapterId:section.chapterId,passageId:passage.id,offset:20,mode:'en',variant:'interpretive'};
 const appearance={font:28,theme:'night',indent:true,pageLayout:'spread',lineHeight:2.2};
 const web=await library.saveProgress(owner,book.bookId,{...position,...appearance,baseRevision:0});
 const native=await library.saveProgress(owner,book.bookId,{
  ...position,passageId:next.id,offset:0,withinParagraph:.5,sourceCharacterOffset:4,variant:'literal',baseRevision:web.revision
 });
 assert.equal(native.passageId,next.id);
 assert.equal(native.sourceCharacterOffset,4);
 assert.equal(native.variant,'literal');
 for(const [field,value]of Object.entries(appearance))assert.equal(native[field],value);
 const themed=await library.saveProgress(owner,book.bookId,{...position,theme:'warm',baseRevision:native.revision});
 assert.equal(themed.theme,'warm');
 assert.equal(themed.font,28);
 await assert.rejects(library.saveProgress(owner,book.bookId,{...position,font:200,baseRevision:themed.revision}),error=>error.status===400);
 await assert.rejects(library.saveProgress(owner,book.bookId,{...position,font:24,baseRevision:web.revision}),error=>error.status===409);
 assert.deepEqual((await library.records(owner,book.bookId)).position,themed);
});
test('independent hosted instances preserve concurrent sessions, a thought and a chapter mark',async()=>{
  const fixture=hostedFixture(),make=()=>createLibraryService({dataDir:'reading-hosted',catalogDir:null,translator:null,dataStore:createHostedStore(fixture)}),a=await make(),b=await make(),book=await a.importDocument(owner,{filename:'cloud.txt',bytes:Buffer.from('A first passage.\n\nA second passage.')});
  await Promise.all([a.saveReadingSession(owner,book.bookId,sessionFor(book,{id:'device-a'})),b.saveReadingSession(owner,book.bookId,sessionFor(book,{id:'device-b'})),a.addComment(owner,book.bookId,{id:'thought',passageId:book.sections[0].paragraphs[0].id,text:'This is my own understanding.'}),b.recordReadingMilestone(owner,book.bookId,{id:'chapter',type:'chapter_read',chapterId:book.chapters[0].id})]);
  const fresh=await make(),records=await fresh.records(owner,book.bookId);assert.equal(records.readingSessions.length,2);assert.equal(records.comments.length,1);assert.equal(records.readingMilestones.length,1);assert.equal((await fresh.readingActivity(owner,{month:'2026-10',timeZone:'UTC'})).durationSeconds,1200,'the two overlapping devices do not double reading time');
});
test('a clean-instance restore keeps calendar, goals, read marks and exact anchors; old backup never clears new marks',async t=>{
  const {dir,library,book}=await local(t);await library.saveReadingSession(owner,book.bookId,sessionFor(book,{status:'finished'}));await library.recordReadingMilestone(owner,book.bookId,{id:'chapter',type:'chapter_read',chapterId:book.chapters[0].id});await library.setReadingGoal(owner,book.bookId,{minutes:20});const backup=await library.exportLibrary(owner),fresh=await createLibraryService({dataDir:path.join(dir,'fresh'),catalogDir:null,translator:null});await fresh.restoreLibrary(other,backup);
  const original=await library.readingActivity(owner,{month:'2026-10',timeZone:'UTC'}),restored=await fresh.readingActivity(other,{month:'2026-10',timeZone:'UTC'});assert.deepEqual(restored,original);assert.equal((await fresh.list(other))[0].journey.dailyGoalMinutes,20);assert.equal((await fresh.records(other,book.bookId)).readingMilestones[0].chapterId,book.chapters[0].id);
  assert.equal((await fresh.records(other,book.bookId)).readingSessions[0].recordedAt,(await library.records(owner,book.bookId)).readingSessions[0].recordedAt);
  const old=structuredClone(backup);old.books[0].records.schemaVersion=2;old.books[0].records.readingSessions=[];delete old.books[0].records.readingMilestones;delete old.books[0].records.readingGoal;await fresh.restoreLibrary(other,old);assert.equal((await fresh.records(other,book.bookId)).readingMilestones.length,1);assert.equal((await fresh.list(other))[0].journey.dailyGoalMinutes,20);
});
test('an invalid activity record in a later book refuses the complete restore before writing the first book',async t=>{
  const {dir,library,book}=await local(t);await library.saveReadingSession(owner,book.bookId,sessionFor(book));const second=await library.importDocument(owner,{filename:'second.txt',bytes:Buffer.from('Another real original.')});await library.saveReadingSession(owner,second.bookId,sessionFor(second));const backup=await library.exportLibrary(owner);backup.books[1].records.readingSessions[0].durationSeconds=9999;const fresh=await createLibraryService({dataDir:path.join(dir,'bad-target'),catalogDir:null,translator:null});await assert.rejects(fresh.restoreLibrary(other,backup),e=>e.status===400);assert.equal((await fresh.list(other)).length,0);
});
test('actual activity HTTP routes are private and guarded; authorized Agent reads never create activity',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'page-by-page-http-'));const server=await createReaderServer({bookPath:path.join(dir,'absent-book.json'),recordsPath:path.join(dir,'records.json'),sendCode:null,translator:null});await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(async()=>{await new Promise(r=>server.close(r));await rm(dir,{recursive:true,force:true});});const base='http://127.0.0.1:'+server.address().port,login=await server.portal.auth.localSession(),user=login.user,headers={Cookie:'marginalia_session='+login.token,'X-Reader-Owner':user.id},post=(url,data,extra={})=>fetch(base+url,{method:'POST',headers:{...headers,Origin:base,'Content-Type':'application/json',...extra},body:JSON.stringify(data)}),book=await server.portal.library.importDocument(user,{filename:'book.txt',bytes:Buffer.from('A first source.\n\nA final source.')});
  assert.equal((await fetch(base+'/api/library/activity?month=2026-10&timeZone=UTC')).status,401);assert.equal((await post('/api/library/books/'+book.bookId+'/reading-sessions',sessionFor(book),{Origin:'https://outside.example'})).status,403);assert.equal((await post('/api/library/books/'+book.bookId+'/reading-sessions',sessionFor(book),{'X-Reader-Owner':'other'})).status,409);
  const recordsURL=base+'/api/library/books/'+book.bookId+'/records';
  assert.equal((await (await fetch(recordsURL,{headers})).json()).sourcePositionOffsets,true);
  assert.equal((await (await fetch(recordsURL+'/export',{headers})).json()).sourcePositionOffsets,undefined);
  const saved=await post('/api/library/books/'+book.bookId+'/reading-sessions',sessionFor(book));assert.equal(saved.status,201);assert.equal((await saved.json()).durationSeconds,1200);const calendar=await fetch(base+'/api/library/activity?month=2026-10&timeZone=UTC',{headers});assert.equal(calendar.status,200);assert.equal((await calendar.json()).durationSeconds,1200);assert.equal((await fetch(base+'/api/library/activity?month=2026-99&timeZone=UTC',{headers})).status,400);
  const allowed=await server.portal.library.createGrant(user,{bookId:book.bookId,scopes:['activity']}),denied=await server.portal.library.createGrant(user,{bookId:book.bookId,scopes:['content']}),agentUrl=base+'/api/agent/activity?bookId='+book.bookId;assert.equal((await fetch(agentUrl,{headers:{Authorization:'Bearer '+denied.token}})).status,403);const before=(await server.portal.library.records(user,book.bookId)).readingSessions.length,read=await fetch(agentUrl,{headers:{Authorization:'Bearer '+allowed.token}});assert.equal(read.status,200);assert.equal((await read.json()).readingSessions[0].source,'reader_focus');assert.equal((await fetch(agentUrl,{method:'POST',headers:{Origin:base,Authorization:'Bearer '+allowed.token,'Content-Type':'application/json'},body:JSON.stringify({bookId:book.bookId})})).status,405);assert.equal((await server.portal.library.records(user,book.bookId)).readingSessions.length,before);
});
test('an oversized cloud record backup is rejected before importing a book or index entry',async()=>{
  const sourceFixture=hostedFixture(),sourceStore=createHostedStore(sourceFixture),source=await createLibraryService({dataDir:'source-cloud',catalogDir:null,translator:null,dataStore:sourceStore}),book=await source.importDocument(owner,{filename:'small.txt',bytes:Buffer.from('A small book, with a substantial history.')});
  const records={kind:'marginalia-personal-records',schemaVersion:3,bookId:book.bookId,contentVersion:book.contentVersion,comments:Array.from({length:1800},(_,i)=>({id:'note-'+i,bookId:book.bookId,contentVersion:book.contentVersion,passageId:book.sections[0].paragraphs[0].id,text:'x'.repeat(2000),origin:'user',createdAt:'2026-10-14T12:00:00Z'})),questions:[],readingSessions:[],readingMilestones:[],position:null};
  const targetFixture=hostedFixture(),target=await createLibraryService({dataDir:'fresh-cloud',catalogDir:null,translator:null,dataStore:createHostedStore(targetFixture)});await assert.rejects(target.restoreLibrary(other,{kind:'marginalia-library',schemaVersion:1,books:[{book,records}]}),e=>e.status===413);assert.equal((await target.list(other)).length,0);
});

test('cloud notes, questions and position updates preserve a history at its readable budget',async()=>{
  for(const type of ['comments','questions']){
    const fixture=hostedFixture(),store=createHostedStore(fixture),library=await createLibraryService({dataDir:'near-capacity-'+type,catalogDir:null,translator:null,dataStore:store}),book=await library.importDocument(owner,{filename:'history.txt',bytes:Buffer.from('A real paragraph for a substantial synthetic history.')}),file=path.join('near-capacity-'+type,'users',digest(owner.id),'records',digest(book.bookId)+'.json');
    const history=await library.records(owner,book.bookId),row={passageId:book.sections[0].paragraphs[0].id,text:'甲'.repeat(2000),origin:'user',createdAt:'2026-10-14T12:00:00Z'};
    const initial=Buffer.byteLength(JSON.stringify(history)),unit=Buffer.byteLength(JSON.stringify({...row,id:'history-0000'}))+1,count=Math.floor((3495000-initial)/unit);
    history.comments=Array.from({length:count},(_,i)=>({...row,id:'history-'+String(i).padStart(4,'0')}));
    for(const note of history.comments.slice(-3)){const remaining=3499980-Buffer.byteLength(JSON.stringify(history));if(remaining>11)note.quote='x'.repeat(Math.min(4000,remaining-11));}
    assert.equal(Buffer.byteLength(JSON.stringify(history)),3499980);
    await store.mutate(file,{},data=>Object.assign(data,history));
    await assert.rejects(library.addComment(owner,book.bookId,{id:'beyond-readable-budget',passageId:row.passageId,text:'乙'.repeat(2000),quote:'丙'.repeat(4000)},type),error=>error.status===413);
    await assert.rejects(library.saveProgress(owner,book.bookId,{chapterId:book.chapters[0].id,passageId:row.passageId,offset:0,mode:'en',variant:'literal'}),error=>error.status===413);
    assert.deepEqual(await library.records(owner,book.bookId),history,'a refused write must preserve all existing source-linked records');
    const part=await library.exportBookPart(owner,book.bookId);assert.ok(part.nextOffset,'the existing substantial history remains exportable');
  }
});

test('concurrent near-capacity translations reserve the book before either provider request',async()=>{
  const fixture=hostedFixture(),store=createHostedStore(fixture),root='translation-budget',base=await createLibraryService({dataDir:root,catalogDir:null,translator:null,dataStore:store}),book=await base.importDocument(owner,{filename:'English.txt',bytes:Buffer.from('A first original paragraph.\n\nA second original paragraph.')}),rows=book.sections.flatMap(s=>s.paragraphs);
  const file=path.join(root,'users',digest(owner.id),'books',digest(book.bookId)+'.json');
  await store.mutate(file,{},data=>{data.padding='';data.padding='x'.repeat(MAX_BOOK_BYTES-Buffer.byteLength(JSON.stringify(data))-180000);});
  let calls=0,started,release;const entered=new Promise(r=>{started=r;}),hold=new Promise(r=>{release=r;});
  const translate=async()=>{calls++;started();await hold;return {literal:'甲'+'\0'.repeat(11999),interpretive:'乙'+'\0'.repeat(11999),model:'synthetic-only'};};
  const a=await createLibraryService({dataDir:root,catalogDir:null,translator:translate,dataStore:createHostedStore(fixture)}),b=await createLibraryService({dataDir:root,catalogDir:null,translator:translate,dataStore:createHostedStore(fixture)});
  const first=a.translate(owner,book.bookId,rows[0].id);await entered;
  await assert.rejects(b.translate(owner,book.bookId,rows[1].id),e=>e.status===409);assert.equal(calls,1);release();await first;
  await assert.rejects(b.translate(owner,book.bookId,rows[1].id),e=>e.status===413);assert.equal(calls,1,'remaining capacity is rejected before a new paid request');
  const actual=await base.getBook(owner,book.bookId);assert.ok(Buffer.byteLength(JSON.stringify(actual))<=MAX_BOOK_BYTES);const passages=actual.sections.flatMap(s=>s.paragraphs);
  assert.deepEqual(passages.map(p=>[p.id,p.original]),rows.map(p=>[p.id,p.original]));assert.equal(passages.filter(p=>p.translations.literal).length,1);
});

test('local near-capacity translations claim the book before invoking a provider',async t=>{
 const {dir,library,book}=await local(t),dataDir=path.join(dir,'source'),file=path.join(dataDir,'users',digest(owner.id),'books',digest(book.bookId)+'.json');book.padding='';book.padding='x'.repeat(MAX_BOOK_BYTES-Buffer.byteLength(JSON.stringify(book))-180000);await writeFile(file,JSON.stringify(book));let entered,release,calls=0;const ready=new Promise(r=>{entered=r;}),hold=new Promise(r=>{release=r;});const translator=async()=>{calls++;entered();await hold;return {literal:'甲'+'\0'.repeat(11999),interpretive:'乙'+'\0'.repeat(11999)};};const a=await createLibraryService({dataDir,catalogDir:null,translator}),b=await createLibraryService({dataDir,catalogDir:null,translator}),p=book.sections[0].paragraphs,first=a.translate(owner,book.bookId,p[0].id);await ready;await assert.rejects(b.translate(owner,book.bookId,p[1].id),e=>e.status===409);release();await first;await assert.rejects(b.translate(owner,book.bookId,p[1].id),e=>e.status===413);assert.equal(calls,1);assert.equal((await library.getBook(owner,book.bookId)).sections[0].paragraphs[0].original,p[0].original);
});

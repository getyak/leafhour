import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {createReaderServer} from '../server/server.mjs';
const owner={id:'get147-synthetic-owner'},restoredOwner={id:'get147-clean-target'};
async function setup(t){const dir=await mkdtemp(path.join(tmpdir(),'get147-service-'));t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:path.join(dir,'source'),catalogDir:null,translator:null}),book=await library.importDocument(owner,{filename:'get147-test.txt',bytes:Buffer.from('Synthetic source for exact reading time.\n\nA second anchor for recovery.')});return {dir,library,book};}
function row(book,source,start,end){const iso=minute=>new Date(Date.parse('2026-10-14T12:00:00Z')+minute*60000).toISOString(),anchor={chapterId:book.sections[0].chapterId,passageId:book.sections[0].paragraphs[0].id};return {id:source,source,bookId:book.bookId,contentVersion:book.contentVersion,status:'finished',sequence:1,startedAt:iso(start),endedAt:iso(end),timeZone:'UTC',start:anchor,end:anchor,segments:[{startedAt:iso(start),endedAt:iso(end)}]};}
test('real library keeps three sources and exact idempotency through a clean restore and rejects source conflicts',async t=>{
 const {dir,library,book}=await setup(t);for(const [source,a,b]of [['reader_focus',0,10],['reader_estimate',5,15],['manual',10,20]])await library.saveReadingSession(owner,book.bookId,row(book,source,a,b));
 const manual=row(book,'manual',10,20),first=await library.saveReadingSession(owner,book.bookId,manual);assert.equal(first.durationSeconds,600);assert.deepEqual(await library.saveReadingSession(owner,book.bookId,manual),first);
 await assert.rejects(library.saveReadingSession(owner,book.bookId,{...row(book,'manual',10,25)}),{status:409});
 const before=await library.readingActivity(owner,{month:'2026-10',timeZone:'UTC'});assert.equal(before.durationSeconds,1200);assert.deepEqual(before.sourceDurationSeconds,{reader_focus:600,reader_estimate:600,manual:600});
 const backup=await library.exportLibrary(owner),fresh=await createLibraryService({dataDir:path.join(dir,'clean'),catalogDir:null,translator:null});await fresh.restoreLibrary(restoredOwner,backup);await fresh.restoreLibrary(restoredOwner,backup);
 assert.deepEqual(await fresh.readingActivity(restoredOwner,{month:'2026-10',timeZone:'UTC'}),before);const result=await fresh.records(restoredOwner,book.bookId);assert.equal(result.readingSessions.length,3);assert.deepEqual(new Set(result.readingSessions.map(s=>s.source)),new Set(['reader_focus','reader_estimate','manual']));assert.equal(result.position,null);assert.equal(result.readingMilestones.length,0);
 const conflict=structuredClone(backup);conflict.books[0].records.readingSessions.find(s=>s.source==='manual').source='reader_estimate';await assert.rejects(fresh.restoreLibrary(restoredOwner,conflict),{status:409});assert.deepEqual(await fresh.records(restoredOwner,book.bookId),result);
 await assert.rejects(library.saveReadingSession(restoredOwner,book.bookId,manual),{status:404});assert.equal((await library.readingActivity(restoredOwner,{month:'2026-10',timeZone:'UTC'})).durationSeconds,0);
});
test('a bad manual source in the later book aborts the complete backup before any book is restored',async t=>{
 const {dir,library,book}=await setup(t);await library.saveReadingSession(owner,book.bookId,row(book,'manual',0,10));const second=await library.importDocument(owner,{filename:'second.txt',bytes:Buffer.from('Another independent synthetic source.')});await library.saveReadingSession(owner,second.bookId,row(second,'reader_estimate',0,10));const backup=await library.exportLibrary(owner);backup.books[1].records.readingSessions[0].source='agent';const fresh=await createLibraryService({dataDir:path.join(dir,'reject'),catalogDir:null,translator:null});await assert.rejects(fresh.restoreLibrary(restoredOwner,backup),{status:400});assert.deepEqual(await fresh.list(restoredOwner),[]);
});
test('actual HTTP serves the timing modules and restricts source writes to the authenticated current owner',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'get147-http-')),server=await createReaderServer({bookPath:path.join(dir,'absent.json'),recordsPath:path.join(dir,'records.json'),sendCode:null,translator:null});await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(async()=>{await new Promise(r=>server.close(r));await rm(dir,{recursive:true,force:true});});const base='http://127.0.0.1:'+server.address().port;
 for(const name of ['reading-time-policy.mjs','reading-manual.mjs','reading-manual-ui.mjs']){const response=await fetch(base+'/'+name);assert.equal(response.status,200,name+' must load in a real reader');assert.match(response.headers.get('content-type'),/javascript/);}
 const login=await server.portal.auth.localSession(),book=await server.portal.library.importDocument(login.user,{filename:'http-synthetic.txt',bytes:Buffer.from('Synthetic source for isolated source-labelled time.')}),url=base+'/api/library/books/'+book.bookId+'/reading-sessions',headers={'Content-Type':'application/json',Origin:base,Cookie:'marginalia_session='+login.token,'X-Reader-Owner':login.user.id};
 const post=(value,extra={})=>fetch(url,{method:'POST',headers:{...headers,...extra},body:JSON.stringify(value)});assert.equal((await fetch(url,{method:'POST',headers:{Origin:base,'Content-Type':'application/json'},body:JSON.stringify(row(book,'manual',0,10))})).status,401);
 for(const [source,a,b]of [['reader_focus',0,10],['reader_estimate',5,15],['manual',10,20]]){const response=await post(row(book,source,a,b));assert.equal(response.status,201);assert.equal((await response.json()).source,source);}
 const before=await server.portal.library.records(login.user,book.bookId);assert.equal((await post(row(book,'agent',0,10))).status,400);assert.equal((await post(row(book,'manual',10,20),{'X-Reader-Owner':'different-owner'})).status,409);assert.equal((await post(row(book,'manual',10,20),{Origin:'https://unrelated.example'})).status,403);assert.deepEqual(await server.portal.library.records(login.user,book.bookId),before);
 const grant=await server.portal.library.createGrant(login.user,{bookId:book.bookId,scopes:['content']}),read=await fetch(base+'/api/agent/chapter?bookId='+book.bookId+'&chapterId='+book.chapters[0].id,{headers:{Authorization:'Bearer '+grant.token}});assert.equal(read.status,200);assert.deepEqual(await server.portal.library.records(login.user,book.bookId),before,'Agent chapter/content read never writes user time');
});

test('account reading history, statistics, and progress use different evidence from one current owner',async t=>{
 const {library,book}=await setup(t),now=Date.parse('2026-10-15T12:00:00Z');
 const other=await library.importDocument(owner,{filename:'another.txt',bytes:Buffer.from('A second synthetic volume.')});
 const resumeOnly=await library.importDocument(owner,{filename:'resume.txt',bytes:Buffer.from('Position without a timer.')});
 await library.importDocument(owner,{filename:'unused.txt',bytes:Buffer.from('A shelf entry is not reading evidence.')});
 await library.saveReadingSession(owner,book.bookId,{...row(book,'reader_focus',0,10),clientPlatform:'ios'});
 await library.saveReadingSession(owner,other.bookId,{...row(other,'reader_estimate',5,15),clientPlatform:'macos'});
 const anchor={chapterId:resumeOnly.chapters[0].id,passageId:resumeOnly.sections[0].paragraphs[0].id};
 await library.saveProgress(owner,resumeOnly.bookId,{...anchor,contentVersion:resumeOnly.contentVersion,mode:'en',variant:'literal',offset:0,observedAt:'2026-10-14T12:20:00Z'});
 await library.addComment(owner,book.bookId,{id:'test-note',passageId:book.sections[0].paragraphs[0].id,text:'PRIVATE_NOTE_SENTINEL'});
 await library.recordReadingMilestone(owner,book.bookId,{id:'finished',type:'book_finished',createdAt:'2026-10-14T12:25:00Z'});
 await library.recordReadingMilestone(owner,book.bookId,{id:'reopened',type:'book_reopened',createdAt:'2026-10-14T12:26:00Z'});
 await library.setReadingGoal(owner,book.bookId,{minutes:25});
 const shelf=await library.shelfState(owner);
 await library.archiveBook(owner,book.bookId,{baseRevision:shelf.revision});
 const options={now,timeZone:'Asia/Singapore'},date={startDate:'2026-10-14',endDate:'2026-10-14'};
 const read=(tool,args={},user=owner)=>library.accountReading(user,tool,args,options);
 const summary=await read('reader_get_reading_stats',{...date,group:'book'});
 assert.equal(summary.durationSeconds,900);
 assert.equal(summary.timedDays,1);assert.equal(summary.timedBooks,2);
 assert.deepEqual(summary.bySource,{reader_focus:600,reader_estimate:600,manual:0});
 assert.equal(summary.rows.reduce((sum,b)=>sum+b.durationSeconds,0),1200);
 assert.doesNotMatch(JSON.stringify(summary),/PRIVATE_NOTE_SENTINEL|segments|comments/);
 const history=await read('reader_list_reading_history',{...date,limit:1});
 assert.equal(history.totalBooks,3);assert.ok(history.nextCursor);
 assert.equal(history.books[0].archived,true);
 assert.equal(history.books[0].markedFinishedAt,'2026-10-14T12:25:00.000Z');
 const next=await read('reader_list_reading_history',{...date,limit:1,cursor:history.nextCursor});
 assert.equal(next.books[0].bookId,resumeOnly.bookId);
 assert.deepEqual(next.books[0].evidence,['saved_position']);
 const finished=await read('reader_list_reading_history',{...date,filter:'marked_finished'});
 assert.deepEqual(finished.books.map(row=>row.bookId),[book.bookId]);
 const progress=await read('reader_get_book_progress',{bookId:book.bookId});
 assert.equal(progress.completion,'in_progress');assert.equal(progress.resumeStatus,'none');assert.equal(progress.finishedAt,null);
 assert.deepEqual(progress.dailyGoal,{source:'user',minutes:25});
 const resume=await read('reader_get_book_progress',{bookId:resumeOnly.bookId});
 assert.equal(resume.resume.passageId,anchor.passageId);assert.match(resume.sourceUrl,/^\/read\?book=/);
 assert.deepEqual(resume.dailyGoal,{source:'default',minutes:15});
 assert.equal((await read('reader_get_reading_stats',{},restoredOwner)).durationSeconds,0);
 await assert.rejects(read('reader_get_book_progress',{bookId:book.bookId},restoredOwner),{readingRecordsCode:'NOT_FOUND'});
 await assert.rejects(read('reader_list_reading_history',{...date,cursor:history.nextCursor,query:'unrelated'}),{readingRecordsCode:'STALE_CURSOR'});
 await assert.rejects(read('reader_list_reading_history',{startDate:'2026-02-30',endDate:'2026-03-01'}),{readingRecordsCode:'INVALID_ARGUMENTS'});
});

test('local dates split midnight and DST correctly and missing data never looks like successful zero',async()=>{
 const {accountReadingRange,accountReadingResult}=await import('../server/account-reading-tools.mjs');
 const now=Date.parse('2026-12-07T06:00:00.000Z');
 const lastWeek=accountReadingRange({period:'last_week'},'Asia/Singapore',now);
 assert.equal(lastWeek.startDate,'2026-11-30');assert.equal(lastWeek.endDate,'2026-12-06');
 assert.equal(new Date(lastWeek.start).toISOString(),'2026-11-29T16:00:00.000Z');
 assert.equal(new Date(lastWeek.end).toISOString(),'2026-12-06T16:00:00.000Z');
 const dst=accountReadingRange({startDate:'2026-11-01',endDate:'2026-11-01'},'America/New_York',now);
 assert.equal(dst.end-dst.start,25*3600*1000);
 const partial=accountReadingResult('reader_get_reading_stats',[],{},{now,timeZone:'UTC',missingBooks:1});
 assert.equal(partial.status,'partial');assert.equal(partial.durationSeconds,null);assert.equal(partial.timedDays,null);
});

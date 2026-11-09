import test from 'node:test';
import assert from 'node:assert/strict';
import {readingBook,readingRecords,focusSession} from './reading-fixtures.mjs';
import {buildReadingSummary} from '../server/reading-summary.mjs';
test('summary unions global time while preserving overlapping per-book totals, timezone days and historical months',()=>{
 const a=readingRecords(),b=readingRecords();b.bookId='second';a.readingSessions=[focusSession(),focusSession({id:'old',startedAt:'2026-09-30T15:55:00Z',endedAt:'2026-09-30T16:05:00Z',segments:[{startedAt:'2026-09-30T15:55:00Z',endedAt:'2026-09-30T16:05:00Z'}]})];b.readingSessions=[focusSession({bookId:'second',source:'manual'})];
 const result=buildReadingSummary([{book:readingBook,records:a},{book:{...readingBook,bookId:'second'},records:b}],{month:'2026-10',timeZone:'Asia/Singapore'});
 assert.equal(result.durationSeconds,660);assert.equal(result.allTime.durationSeconds,960);assert.equal(result.allTime.readingDays,3);assert.equal(result.books[0].durationSeconds,960);assert.equal(result.books[1].durationSeconds,360);
});
test('empty and malformed/foreign/agent sessions never create time',()=>{
 const records=readingRecords();records.readingSessions=[focusSession({source:'agent'}),focusSession({contentVersion:'foreign'}),focusSession({segments:[{startedAt:'nonsense',endedAt:'2026-10-14T13:00:00Z'}]})];
 const result=buildReadingSummary([{book:readingBook,records}],{month:'2026-10',timeZone:'UTC'});assert.equal(result.allTime.durationSeconds,0);assert.equal(result.durationSeconds,0);
});
test('a real empty account summary does not initialize catalog chapter snapshots',async t=>{
 const {mkdtemp,mkdir,writeFile,readdir,readFile,rm}=await import('node:fs/promises'),{tmpdir}=await import('node:os'),path=(await import('node:path')).default,{createLibraryService}=await import('../server/library-service.mjs');const root=await mkdtemp(path.join(tmpdir(),'summary-no-hydration-'));t.after(()=>rm(root,{recursive:true,force:true}));const catalogDir=path.join(root,'catalog'),dataDir=path.join(root,'data');await mkdir(catalogDir);const manifest=[];for(let i=0;i<3;i++){const file='fixture-'+i+'.json';manifest.push({id:'summary-public-'+i,file,format:'structured',title:'Synthetic title '+i,author:'Synthetic author',sourceUrl:'https://example.com/fixture'});await writeFile(path.join(catalogDir,file),JSON.stringify({schemaVersion:1,license:'Synthetic fixture',chapters:[{title:'Opening',kind:'body',paragraphs:['Synthetic source words.']}]}));}await writeFile(path.join(catalogDir,'manifest.json'),JSON.stringify(manifest));const library=await createLibraryService({dataDir,catalogDir}),owner={id:'empty-summary-owner'},query={month:'2026-10',timeZone:'UTC'},empty=await library.readingSummary(owner,query);assert.equal(empty.durationSeconds,0);assert.equal(empty.books.length,3);assert.ok(empty.books.every(book=>book.durationSeconds===0));assert.deepEqual((await readdir(dataDir,{recursive:true})).filter(file=>file.endsWith('.json')),[]);
 const book=await library.getBook(owner,manifest[0].id),passage=book.sections[0].paragraphs[0],anchor={chapterId:book.sections[0].chapterId,passageId:passage.id};await library.saveReadingSession(owner,book.bookId,focusSession({bookId:book.bookId,contentVersion:book.contentVersion,start:anchor,end:anchor}));await library.archiveBook(owner,book.bookId,{baseRevision:0});const recorded=await library.readingSummary(owner,query);assert.equal(recorded.durationSeconds,360);assert.equal(recorded.books.find(row=>row.bookId===book.bookId).monthSeconds,360);assert.ok(recorded.books.filter(row=>row.bookId!==book.bookId).every(row=>row.monthSeconds===0));for(const file of (await readdir(dataDir,{recursive:true})).filter(file=>file.endsWith('.json'))){const value=JSON.parse(await readFile(path.join(dataDir,file),'utf8'));if(value.book?.bookId)assert.equal(value.book.bookId,book.bookId);}
});
test('client platform projections preserve legacy data in all and union real intervals',()=>{
 const records=readingRecords();records.readingSessions=[focusSession({id:'web',clientPlatform:'web'}),focusSession({id:'ios',clientPlatform:'ios'}),focusSession({id:'legacy'})];
 const result=buildReadingSummary([{book:readingBook,records}],{month:'2026-10',timeZone:'UTC'});
 const day=result.days.find(x=>x.date==='2026-10-14');
 assert.equal(day.durationSeconds,360);assert.equal(day.intervals.length,2);
 assert.equal(result.platforms.web.days.find(x=>x.date===day.date).durationSeconds,360);
 assert.equal(result.platforms.ios.days.find(x=>x.date===day.date).durationSeconds,360);
 assert.equal(result.platformCoverage.complete,false);
 assert.equal(result.allTime.durationSeconds,360,'overlapping platforms and legacy cannot be added');
 const unknown=buildReadingSummary([{book:readingBook,records:{...readingRecords(),readingSessions:[focusSession()]}}],{month:'2026-10',timeZone:'UTC'});
 assert.equal(unknown.durationSeconds,360);assert.equal(unknown.platforms.web.durationSeconds,0);assert.equal(unknown.platforms.ios.durationSeconds,0);
});

test('new chapter marks retain explicit platform and do not become unknown historical records',async()=>{
 const {normalizeReadingMilestone}=await import('../app/reading-session-record.mjs');
 const record=normalizeReadingMilestone({id:'chapter-platform',type:'chapter_read',chapterId:'ch01',createdAt:'2026-10-14T12:00:00Z',clientPlatform:'web'},readingBook);
 assert.equal(record.clientPlatform,'web');
 const result=buildReadingSummary([{book:readingBook,records:{...readingRecords(),readingMilestones:[record]}}],{month:'2026-10',timeZone:'UTC'});
 assert.equal(result.platformCoverage.complete,true);
 assert.equal(result.platforms.web.days.find(day=>day.date==='2026-10-14').chapterMarks,1);
 assert.equal(result.platforms.ios.days.find(day=>day.date==='2026-10-14').chapterMarks,0);
 assert.throws(()=>normalizeReadingMilestone({...record,clientPlatform:'guessed'},readingBook));
});

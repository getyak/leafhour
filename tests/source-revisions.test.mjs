import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import {createLibraryService} from '../server/library-service.mjs';
import {createBookIntroductionService} from '../server/book-introduction.mjs';
import {validateLibraryBackup} from '../app/library-backup.mjs';

const owner={id:'revision-owner'};
async function fixture(t){const dir=await mkdtemp(path.join(os.tmpdir(),'source-revisions-'));t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:dir,catalogDir:null}),book=await library.importDocument(owner,{filename:'source.txt',bytes:Buffer.from('First source paragraph.\n\nKeep this exact source.\n\nDuplicated source.\n\nDuplicated source.')}),ps=book.sections.flatMap(s=>s.paragraphs);return {library,book,ps,dir};}
const correction=(book,p,text)=>({baseContentVersion:book.contentVersion,operation:'correct',changes:[{passageId:p.id,before:p.original,replacement:[text],reason:'Fix source transcription',evidence:{sha256:book.source.sha256,href:book.source.filename}}]});

test('proofreading creates an immutable linked revision with stable paragraph IDs and original bytes',async t=>{
 const {library,book,ps}=await fixture(t);assert.equal(typeof library.createSourceRevision,'function','source revision domain method must be implemented');
 const before=await library.exportLibrary(owner),input=correction(book,ps[0],'Corrected first source paragraph.'),result=await library.createSourceRevision(owner,book.bookId,input),revision=result.book;
 assert.notEqual(revision.bookId,book.bookId);assert.notEqual(revision.contentVersion,book.contentVersion);assert.equal(revision.source.sha256,book.source.sha256);assert.equal(revision.source.revision.parentBookId,book.bookId);assert.equal(revision.sections[0].paragraphs[0].id,ps[0].id);assert.equal(revision.sections[0].paragraphs[0].original,'Corrected first source paragraph.');assert.equal(revision.source.review,'extracted_unreviewed');
 assert.deepEqual(await library.getBook(owner,book.bookId),before.books[0].book);assert.deepEqual((await library.getOriginal(owner,revision.bookId)).bytes,(await library.getOriginal(owner,book.bookId)).bytes);
 const duplicate=await library.createSourceRevision(owner,book.bookId,input);assert.equal(duplicate.book.bookId,revision.bookId);assert.equal((await library.list(owner)).length,2);
});
test('source revisions discard the old introduction while preserving its original book and notes',async t=>{
 for(const operation of ['correct','reextract'])await t.test(operation,async t=>{
  const {library,book,ps,dir}=await fixture(t);
  await library.addComment(owner,book.bookId,{id:'intro-source-note',passageId:ps[1].id,text:'Keep this original thought.'});
  await createBookIntroductionService({library,generator:async()=>({text:'根据旧版开头取样的 AI 简介初稿。'})}).generate(owner,book.bookId,{contentVersion:book.contentVersion});
  const original=await library.getBook(owner,book.bookId),records=await library.records(owner,book.bookId);
  const input=operation==='correct'?correction(book,ps[0],'Corrected introduction source.'):{baseContentVersion:book.contentVersion,operation};
  const revision=(await library.createSourceRevision(owner,book.bookId,input)).book;
  assert.equal(Object.hasOwn(revision,'introduction'),false);assert.notEqual(revision.contentVersion,original.introduction.contentVersion);
  assert.deepEqual(await library.getBook(owner,book.bookId),original);assert.deepEqual(await library.records(owner,book.bookId),records);
  assert.equal((await library.records(owner,revision.bookId)).comments[0].text,'Keep this original thought.');
  const backup=await library.exportLibrary(owner);assert.doesNotThrow(()=>validateLibraryBackup(backup));
  const restored=await createLibraryService({dataDir:path.join(dir,'introduction-restore'),catalogDir:null});await restored.restoreLibrary(owner,backup);
  assert.deepEqual((await restored.getBook(owner,book.bookId)).introduction,original.introduction);
  assert.equal(Object.hasOwn(await restored.getBook(owner,revision.bookId),'introduction'),false);
  assert.deepEqual(await restored.records(owner,book.bookId),records);
 });
});
test('only unique exact anchors migrate notes; changed and repeated source text stays pending and private',async t=>{
 const {library,book,ps}=await fixture(t);for(const [index,p]of ps.entries())await library.addComment(owner,book.bookId,{id:'note-'+index,passageId:p.id,text:'Private thought '+index});
 assert.equal(typeof library.createSourceRevision,'function','source revision domain method must be implemented');const revision=(await library.createSourceRevision(owner,book.bookId,correction(book,ps[0],'Changed source.'))).book,records=await library.records(owner,revision.bookId);
 assert.deepEqual(records.comments.map(n=>n.id),['note-1']);assert.deepEqual(records.pendingAnchors.map(n=>n.record.id).sort(),['note-0','note-2','note-3']);assert.equal(JSON.stringify(revision).includes('Private thought'),false);assert.equal((await library.records(owner,book.bookId)).comments.length,4);
 const pending=records.pendingAnchors[0],resolved=await library.resolveSourceAnchor(owner,revision.bookId,{pendingId:pending.id,passageId:ps[0].id,contentVersion:revision.contentVersion});assert.equal(resolved.state,'resolved');assert.equal((await library.records(owner,revision.bookId)).comments.length,2);await library.resolveSourceAnchor(owner,revision.bookId,{pendingId:pending.id,passageId:ps[0].id,contentVersion:revision.contentVersion});assert.equal((await library.records(owner,revision.bookId)).comments.length,2);
 const backup=await library.exportLibrary(owner);assert.doesNotThrow(()=>validateLibraryBackup(backup));
});
test('source correction carries the original device and translation variant through note relocation and backup',async t=>{
 const {library,book,ps,dir}=await fixture(t);
 const mac={id:'mac-revise',passageId:ps[0].id,text:'A Mac notebook thought.',clientPlatform:'macos',quote:'An interpretive excerpt.',quoteOrigin:'translation',quoteLanguage:'zh',quoteVariant:'interpretive'};
 const web={id:'web-revise',passageId:ps[1].id,text:'A Web notebook thought.',clientPlatform:'web',quote:'A literal excerpt.',quoteOrigin:'translation',quoteLanguage:'zh',quoteVariant:'literal'};
 await library.addComment(owner,book.bookId,mac);
 await library.addComment(owner,book.bookId,web);
 const {book:revision}=await library.createSourceRevision(owner,book.bookId,correction(book,ps[0],'Changed source.'));
 const current=await library.records(owner,revision.bookId);
 const sourceMetadata=({clientPlatform,quote,quoteOrigin,quoteLanguage,quoteVariant})=>({clientPlatform,quote,quoteOrigin,quoteLanguage,quoteVariant});
 assert.deepEqual(sourceMetadata(current.comments.find(note=>note.id===web.id)),sourceMetadata(web));
 const pending=current.pendingAnchors.find(row=>row.record.id===mac.id);
 assert.deepEqual(sourceMetadata(pending.record),sourceMetadata(mac));

 const restored=await createLibraryService({dataDir:path.join(dir,'device-provenance-restore'),catalogDir:null});
 const backup=await library.exportLibrary(owner);
 const legacy=structuredClone(backup);
 const earlier=legacy.books.find(entry=>entry.book.bookId===revision.bookId).records.pendingAnchors[0].record;
 delete earlier.clientPlatform;
 delete earlier.quoteVariant;
 await restored.restoreLibrary(owner,legacy);
 await restored.restoreLibrary(owner,backup);
 await restored.resolveSourceAnchor(owner,revision.bookId,{pendingId:pending.id,passageId:ps[0].id,contentVersion:revision.contentVersion});
 await restored.restoreLibrary(owner,legacy);
 const notebook=await restored.notebookPage(owner);
 const entry=notebook.entries.find(entry=>entry.book.bookId===revision.bookId);
 assert.deepEqual(sourceMetadata(entry.records.comments.find(note=>note.id===mac.id)),sourceMetadata(mac));
 assert.equal((await restored.records(owner,revision.bookId)).pendingAnchors[0].state,'resolved');
});

test('revision rejects stale edits, unavailable evidence and other-owner access without creating a book',async t=>{
 const {library,book,ps}=await fixture(t);assert.equal(typeof library.createSourceRevision,'function','source revision domain method must be implemented');const input=correction(book,ps[0],'Changed source.');
 for(const bad of [{...input,baseContentVersion:'stale'},{...input,changes:[{...input.changes[0],before:'wrong source'}]},{...input,changes:[{...input.changes[0],evidence:{sha256:'0'.repeat(64),href:'source.txt'}}]},{...input,changes:[{...input.changes[0],visuallyChecked:true}]}])await assert.rejects(library.createSourceRevision(owner,book.bookId,bad),e=>[400,409,422].includes(e.status));
 await assert.rejects(library.createSourceRevision({id:'other'},book.bookId,input),{status:404});assert.equal((await library.list(owner)).length,1);
});
test('split/re-extracted anchors and pending personal notes survive clean restore and service restart',async t=>{
 const {library,book,ps,dir}=await fixture(t);await library.addComment(owner,book.bookId,{id:'split-note',passageId:ps[0].id,text:'Keep my thought'});assert.equal(typeof library.createSourceRevision,'function','source revision domain method must be implemented');const input=correction(book,ps[0],'unused');input.changes[0].replacement=['First split.','Second split.'];const revision=(await library.createSourceRevision(owner,book.bookId,input)).book;assert.equal(revision.sections[0].paragraphs.length,5);assert.notEqual(revision.sections[0].paragraphs[0].id,ps[0].id);
 const backup=await library.exportLibrary(owner),target=await createLibraryService({dataDir:path.join(dir,'clean'),catalogDir:null});await target.restoreLibrary(owner,backup);const reopened=await createLibraryService({dataDir:path.join(dir,'clean'),catalogDir:null});assert.deepEqual(await reopened.records(owner,revision.bookId),await library.records(owner,revision.bookId));await target.restoreLibrary(owner,backup);assert.equal((await target.records(owner,revision.bookId)).pendingAnchors.length,1);assert.equal((await target.records(owner,book.bookId)).comments[0].text,'Keep my thought');
 const extracted=(await library.createSourceRevision(owner,book.bookId,{baseContentVersion:book.contentVersion,operation:'reextract'})).book;assert.equal(extracted.source.review,'extracted_unreviewed');assert.equal((await library.records(owner,book.bookId)).comments.length,1);
});

test('reextract preserves allocated IDs for unchanged unique paragraphs despite a prior split',async t=>{const {library,book,ps}=await fixture(t),input=correction(book,ps[0],'unused');input.changes[0].replacement=['Split A.','Split B.'];const a=(await library.createSourceRevision(owner,book.bookId,input)).book,untouched=a.sections[0].paragraphs.find(p=>p.original==='Keep this exact source.');const b=(await library.createSourceRevision(owner,a.bookId,{baseContentVersion:a.contentVersion,operation:'reextract'})).book;assert.equal(b.sections[0].paragraphs.find(p=>p.original==='Keep this exact source.').id,untouched.id);});
test('unresolved anchors carry across a second revision instead of disappearing from the current work',async t=>{const {library,book,ps}=await fixture(t);await library.addComment(owner,book.bookId,{id:'carry-note',passageId:ps[0].id,text:'Must remain pending'});const a=(await library.createSourceRevision(owner,book.bookId,correction(book,ps[0],'Changed A.'))).book,b=(await library.createSourceRevision(owner,a.bookId,correction(a,a.sections[0].paragraphs[1],'Changed B.'))).book;assert.equal((await library.records(owner,b.bookId)).pendingAnchors[0].record.text,'Must remain pending');});
test('cloud JSON key reordering does not invalidate an unchanged pending-anchor restore',async t=>{const {library,book,ps}=await fixture(t);await library.addComment(owner,book.bookId,{id:'jsonb-note',passageId:ps[0].id,text:'A stable private note'});await library.createSourceRevision(owner,book.bookId,correction(book,ps[0],'Changed source.'));const backup=await library.exportLibrary(owner),reorder=v=>Array.isArray(v)?v.map(reorder):v&&typeof v==='object'?Object.fromEntries(Object.entries(v).reverse().map(([k,x])=>[k,reorder(x)])):v;await assert.doesNotReject(library.restoreLibrary(owner,reorder(backup)));});
test('reordered proof fields and chapter fields are the same idempotent revision',async t=>{const {library,book,ps}=await fixture(t),input=correction(book,ps[0],'Changed source.');input.chapterTitles=[{id:book.chapters[0].id,title:'A corrected chapter'}];const a=await library.createSourceRevision(owner,book.bookId,input),other=structuredClone(input);other.changes[0].evidence={href:'source.txt',sha256:book.source.sha256};other.chapterTitles=[{title:'A corrected chapter',id:book.chapters[0].id}];const b=await library.createSourceRevision(owner,book.bookId,other);assert.equal(b.book.bookId,a.book.bookId);});
test('reextract of a legacy source reuses preallocated IDs instead of positional extractor IDs',async t=>{const {library}=await fixture(t),book=await library.importExtracted(owner,{filename:'legacy.txt',bytes:Buffer.from('Preallocated one.\n\nPreallocated two.'),extracted:{format:'txt',review:'extracted_unreviewed',pages:[{page:null,blocks:[{id:'allocated-one',text:'Preallocated one.'},{id:'allocated-two',text:'Preallocated two.'}]}]}}),revision=(await library.createSourceRevision(owner,book.bookId,{operation:'reextract',baseContentVersion:book.contentVersion})).book;assert.deepEqual(revision.sections.flatMap(s=>s.paragraphs.map(p=>p.id)),['allocated-one','allocated-two']);});

test('PDF corrections require actual page evidence and keep independent printed labels',async t=>{const {library}=await fixture(t),{textPdf}=await import('./pdf-fixture.mjs'),book=await library.importDocument(owner,{filename:'one.pdf',bytes:textPdf()}),p=book.sections[0].paragraphs[0],input={baseContentVersion:book.contentVersion,operation:'correct',changes:[{passageId:p.id,before:p.original,replacement:[p.original.replace('conversation','dialogue')],reason:'Compared with source image',printedPage:'iii',pdfPage:1,evidence:{sha256:book.source.sha256,page:1},visuallyChecked:true}]};const out=(await library.createSourceRevision(owner,book.bookId,input)).book,passage=out.sections[0].paragraphs[0];assert.equal(passage.source.printedPage,'iii');assert.equal(passage.source.pdfPage,1);assert.equal(passage.source.review,'visually_checked');assert.deepEqual(passage.source.corrections.at(-1).evidence,{sha256:book.source.sha256,page:1,pages:[1]});await assert.rejects(library.createSourceRevision(owner,book.bookId,{...input,changes:[{...input.changes[0],pdfPage:2,evidence:{sha256:book.source.sha256,page:2}}]}),{status:400});});

test('old AI citation provenance stays byte-identical after source correction and can be restored',async t=>{const {library,book,ps,dir}=await fixture(t),{createReaderChatService}=await import('../server/reader-chat.mjs'),chat=await createReaderChatService({library,dataDir:dir,generator:async job=>{await job.tools.execute('reader_get_context',{});await job.tools.execute('reader_cite',{bookId:book.bookId,passageId:ps[0].id,quote:ps[0].original,layer:'original'});return {kind:'conversation',summary:'Synthetic explanation.'};}});t.after(()=>chat.close());await chat.send(owner,book.bookId,{id:'old-quote',passageId:ps[0].id,text:'Why?',contentVersion:book.contentVersion});const before=await chat.exportHistory(owner,book.bookId);const revision=(await library.createSourceRevision(owner,book.bookId,correction(book,ps[0],'New version of source.'))).book;assert.deepEqual(await chat.exportHistory(owner,book.bookId),before);assert.equal((await chat.exportHistory(owner,revision.bookId)).turns.length,0);const target=await createLibraryService({dataDir:path.join(dir,'chat-clean'),catalogDir:null});await target.restoreLibrary(owner,await library.exportLibrary(owner));const freshChat=await createReaderChatService({library:target,dataDir:path.join(dir,'chat-clean')});t.after(()=>freshChat.close());await freshChat.restoreHistory(owner,book,before,(await target.exportLibrary(owner)).books.map(e=>e.book));const restored=await freshChat.exportHistory(owner,book.bookId);assert.deepEqual(restored.turns.map(({activity,...turn})=>turn),before.turns.map(({activity,...turn})=>turn));});

test('invalid pending snapshots and forged migration receipts are rejected before any restore writes',async t=>{const {library,book,ps,dir}=await fixture(t);await library.addComment(owner,book.bookId,{id:'strict-note',passageId:ps[0].id,text:'Strict original note'});await library.createSourceRevision(owner,book.bookId,correction(book,ps[0],'Changed source.'));const backup=await library.exportLibrary(owner),entry=backup.books.find(e=>e.records.pendingAnchors?.length),fresh=await createLibraryService({dataDir:path.join(dir,'strict'),catalogDir:null});for(const change of [r=>{r.pendingAnchors[0].source.bookId='other-book';},r=>{r.sourceRevisionMigration.parentBookId='forged-book';},r=>{r.pendingAnchors[0].state='resolved';r.pendingAnchors[0].passageId='missing';}]){const bad=structuredClone(backup);change(bad.books.find(e=>e.book.bookId===entry.book.bookId).records);await assert.rejects(fresh.restoreLibrary(owner,bad),{status:400});assert.equal((await fresh.list(owner)).length,0);}});


test('cross-page PDF paragraphs cannot be visually approved with evidence for just one page',async t=>{const {library}=await fixture(t),{PDFDocument}=await import('pdf-lib'),doc=await PDFDocument.create();doc.addPage();doc.addPage();const bytes=Buffer.from(await doc.save()),book=await library.importExtracted(owner,{filename:'spread.pdf',bytes,extracted:{format:'pdf',review:'extracted_unreviewed',pages:[{page:1,blocks:[{id:'spread',text:'A paragraph spanning two pages.'}]}]}}),backup=await library.exportLibrary(owner),entry=backup.books.find(e=>e.book.bookId===book.bookId);entry.book.sections[0].paragraphs[0].source.pdfPages=[1,2];const {dir}=await fixture(t),target=await createLibraryService({dataDir:path.join(dir,'spread'),catalogDir:null});await target.restoreLibrary(owner,{...backup,books:[entry]});await target.restoreOriginal(owner,book.bookId,bytes);const input={baseContentVersion:book.contentVersion,operation:'correct',changes:[{passageId:'spread',before:'A paragraph spanning two pages.',reason:'Review spread',evidence:{sha256:book.source.sha256,page:1},visuallyChecked:true}]};await assert.rejects(target.createSourceRevision(owner,book.bookId,input),/全部.*页面|跨页/);input.changes[0].evidence.pages=[1,2];assert.equal((await target.createSourceRevision(owner,book.bookId,input)).book.sections[0].paragraphs[0].source.review,'visually_checked');});

test('PDF source evidence contains a bounded rendered PNG with image and original digests',async t=>{const {library}=await fixture(t),{textPdf}=await import('./pdf-fixture.mjs'),{createHash}=await import('node:crypto'),b=await library.importDocument(owner,{filename:'image.pdf',bytes:textPdf('Visible rendered source evidence.')}),p=b.sections[0].paragraphs[0],e=await library.sourceEvidence(owner,b.bookId,{passageId:p.id});assert.equal(e.image?.mimeType,'image/png');const bytes=Buffer.from(e.image.data,'base64');assert.deepEqual([...bytes.subarray(0,8)],[137,80,78,71,13,10,26,10]);assert.ok(bytes.length<=2*1024*1024);assert.equal(createHash('sha256').update(bytes).digest('hex'),e.image.sha256);assert.equal(e.sha256,b.source.sha256);assert.equal(e.page,1);assert.ok(e.image.width*e.image.height<=1000000);await assert.rejects(library.sourceEvidence(owner,b.bookId,{passageId:p.id,page:2}),{status:400});});

test('a blank render cannot become proof of nonempty extracted source text',async t=>{const {library}=await fixture(t),{PDFDocument}=await import('pdf-lib'),doc=await PDFDocument.create();doc.addPage();const b=await library.importExtracted(owner,{filename:'blank-proof.pdf',bytes:Buffer.from(await doc.save()),extracted:{format:'pdf',review:'extracted_unreviewed',pages:[{page:1,text:'A text layer is not proof that the visible page rendered.'}]}});await assert.rejects(library.sourceEvidence(owner,b.bookId,{passageId:b.sections[0].paragraphs[0].id}),e=>e.status===422&&/空白|图像/.test(e.message));});

test('new source revisions invalidate every target translation while the parent retains its exact pairs',async t=>{
 for(const kind of ['paragraph','chapter-title','reextract'])await t.test(kind,async t=>{
  const {book,ps,dir}=await fixture(t),library=await createLibraryService({dataDir:dir,catalogDir:null,translator:async context=>({literal:context.targetLanguage+' literal',interpretive:context.targetLanguage+' interpretive'})});
  await library.translate(owner,book.bookId,ps[0].id,{targetLanguage:'ja'});await library.translate(owner,book.bookId,ps[1].id);
  const parent=await library.getBook(owner,book.bookId);
  const input=kind==='paragraph'?correction(book,ps[0],'Corrected source with different provenance.'):kind==='chapter-title'?{baseContentVersion:book.contentVersion,operation:'correct',chapterTitles:[{id:book.chapters[0].id,title:'Corrected chapter title'}]}:{baseContentVersion:book.contentVersion,operation:'reextract'};
  const revision=(await library.createSourceRevision(owner,book.bookId,input)).book;
  for(const p of revision.sections.flatMap(s=>s.paragraphs)){assert.deepEqual(p.translations,{});assert.equal(p.translationsByLanguage,undefined);}
  assert.deepEqual(await library.getBook(owner,book.bookId),parent);
  validateLibraryBackup(await library.exportLibrary(owner));
 });
});

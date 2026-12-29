import test from 'node:test';
import assert from 'node:assert/strict';
import {createReadingDraftStore} from '../app/reading-draft-store.mjs';
import {readingBook} from './reading-fixtures.mjs';
import {createNoteDrafts} from '../app/note-drafts.mjs';

test('explicit conflict refresh may retire a frozen edit request while preserving newer words and durable drafts',()=>{
  const drafts=createNoteDrafts();drafts.edit('comment:p1','First edit.');drafts.begin('comment:p1',{passageId:'p1',editId:'e1',baseRevision:0},()=> 'note');
  assert.throws(()=>drafts.discardPending('comment:p1'),/保存/);drafts.edit('comment:p1','Newer local words.');drafts.finish('comment:p1');
  drafts.discardPending('comment:p1');assert.equal(drafts.pending('comment:p1'),null);assert.equal(drafts.text('comment:p1'),'Newer local words.');
  const data=new Map(),storage={get length(){return data.size;},key:i=>[...data.keys()][i],getItem:key=>data.get(key)??null,setItem:(key,value)=>data.set(key,value)};
  let n=0;const open=()=>createReadingDraftStore({storage,scope:'edit-owner-book-note',book:readingBook,newId:()=> 'draft-'+(++n)});
  const first=open();first.edit('comment:p1','Retained words.');const submitted=first.begin('comment:p1',{passageId:'p1',contentVersion:readingBook.contentVersion,baseRevision:0,editId:'frozen'},()=> 'note');first.persist();first.finish('comment:p1');
  const second=open();assert.deepEqual(second.pending('comment:p1'),submitted);second.discardPending('comment:p1');second.persist();
  assert.equal(open().pending('comment:p1'),null);assert.equal(open().text('comment:p1'),'Retained words.');
});
import {createLibraryService} from '../server/library-service.mjs';
import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';
const key='comment:p1',quote={passageId:'p1',quote:'Original quote.',quoteLanguage:'en',quoteOrigin:'original'};
test('acknowledging a submitted note preserves text typed while it was saving',()=>{
  const drafts=createNoteDrafts();drafts.edit(key,'First thought');const submitted=drafts.begin(key,quote,()=> 'id-1');drafts.edit(key,'Next thought');
  drafts.acknowledge(key,submitted);assert.equal(drafts.text(key),'Next thought');assert.equal(drafts.pending(key),null);
});
test('an acknowledged unchanged draft clears without affecting another paragraph',()=>{
  const drafts=createNoteDrafts();drafts.edit(key,'Thought');drafts.edit('question:p2','Another paragraph');const submitted=drafts.begin(key,quote,()=> 'id-1');
  assert.equal(drafts.acknowledge(key,submitted),true);assert.equal(drafts.text(key),'');assert.equal(drafts.text('question:p2'),'Another paragraph');
});
test('a retry after reload sends exactly the original submission and preserves the new draft',()=>{
  const drafts=createNoteDrafts();drafts.edit(key,'First thought');const submitted=drafts.begin(key,quote,()=> 'id-1');drafts.finish(key);drafts.edit(key,'Next thought');
  const restored=createNoteDrafts(JSON.parse(JSON.stringify(drafts.snapshot())));const retry=restored.begin(key,{...quote,quote:'Changed selection.'},()=> 'id-2');assert.deepEqual(retry,submitted);
  restored.acknowledge(key,retry);restored.finish(key);assert.equal(restored.text(key),'Next thought');const next=restored.begin(key,quote,()=> 'id-2');assert.equal(next.id,'id-2');assert.equal(next.text,'Next thought');
});
test('reopening a composer cannot start another request while the first is still saving',()=>{
  const drafts=createNoteDrafts();drafts.edit(key,'Thought');const submitted=drafts.begin(key,quote,()=> 'id-1');assert.equal(drafts.busy(key),true);assert.throws(()=>drafts.begin(key,quote,()=> 'id-2'));
  drafts.finish(key);assert.equal(drafts.busy(key),false);assert.deepEqual(drafts.begin(key,quote,()=> 'id-2'),submitted);
});
test('a saved record reconciles a lost confirmation without duplicating or discarding new text',()=>{
  const drafts=createNoteDrafts();drafts.edit(key,'First');const submitted=drafts.begin(key,quote,()=> 'id-1');drafts.edit(key,'Next');
  const restored=createNoteDrafts(drafts.snapshot());assert.equal(restored.reconcile(key,[{...submitted,text:'different'}]),false);assert.equal(restored.reconcile(key,[submitted]),true);assert.equal(restored.text(key),'Next');assert.equal(restored.pending(key),null);
});
test('only the exact authored note can confirm a submitted draft',()=>{
  const drafts=createNoteDrafts();
  drafts.edit(key,'A saved thought');
  const input=drafts.begin(key,{...quote,bookId:'one',contentVersion:'edition-a'},()=> 'saved-note');
  const receipt={...input,origin:'user'};
  for(const wrong of [
    {bookId:'two'}, {contentVersion:'edition-b'}, {quote:"Different source words."},
    {quote:undefined}, {quoteOrigin:'translation'}, {origin:'ai'}, {deletedAt:'2026-12-03T00:00:00Z'}
  ]){
    assert.equal(drafts.acknowledge(key,{...receipt,...wrong}),false);
    assert.deepEqual(drafts.pending(key),input);
    assert.equal(drafts.text(key),input.text);
  }
  drafts.finish(key);
  drafts.edit(key,'New draft text');
  assert.equal(drafts.reconcile(key,[{...receipt,contentVersion:'edition-b'}]),false);
  assert.equal(drafts.reconcile(key,[{...receipt,quote:'Wrong quote'},receipt]),true);
  assert.equal(drafts.pending(key),null);
  assert.equal(drafts.text(key),'New draft text');
});
test('old plain text drafts migrate while malformed cached pending submissions are ignored',()=>{
  const drafts=createNoteDrafts(null,{[key]:'Old draft'});assert.equal(drafts.text(key),'Old draft');const restored=createNoteDrafts({version:1,entries:{[key]:{text:'Current',pending:{id:1,text:'bad'}}}});assert.equal(restored.text(key),'Current');assert.equal(restored.pending(key),null);
});
test('an edit confirms the same command and revision even when its receipt includes the earlier quotation',()=>{
  const drafts=createNoteDrafts();
  drafts.edit(key,'Revised note');
  const pending=drafts.begin(key,{passageId:'p1',contentVersion:'edition-a',editId:'change-1',baseRevision:3},()=> 'note-with-source');
  drafts.finish(key);
  const receipt={...pending,...quote,origin:'user',lastEditId:'change-1',revision:4};
  assert.equal(drafts.reconcile(key,[{...receipt,lastEditId:'change-2'},{...receipt,revision:5}]),false);
  assert.deepEqual(drafts.pending(key),pending);
  assert.equal(drafts.reconcile(key,[receipt]),true);
  assert.equal(drafts.pending(key),null);
});

test('an oversized paragraph quote cannot drop the retry identity after a committed response is lost',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'marginalia-long-quote-'));t.after(()=>rm(dir,{recursive:true,force:true}));const library=await createLibraryService({dataDir:dir}),user={id:'quote-fixture'},original='word '.repeat(900),book=await library.importDocument(user,{filename:'long-quote.txt',bytes:Buffer.from(original)}),p=book.sections[0].paragraphs[0],draftId='comment:'+p.id;
  const drafts=createNoteDrafts();drafts.edit(draftId,'My thought');const submitted=drafts.begin(draftId,{passageId:p.id,quote:original,quoteLanguage:'en',quoteOrigin:'original'},()=> 'stable-note');await library.addComment(user,book.bookId,submitted);
  const oldCache=drafts.snapshot();oldCache.entries[draftId].pending.quote=original;
  const restored=createNoteDrafts(JSON.parse(JSON.stringify(oldCache))),retry=restored.begin(draftId,{passageId:p.id},()=> 'duplicate-note');assert.equal(retry.id,submitted.id);assert.equal(Object.hasOwn(retry,'quote'),false);await library.addComment(user,book.bookId,retry);assert.equal((await library.records(user,book.bookId)).comments.length,1);
});

test('the save shortcut ignores normal line breaks, composition, repetition and disabled saves',async()=>{
 const {bindNoteSave}=await import('../app/note-drafts.mjs');
 let saves=0;
 const area=new EventTarget(),save={click(){saves++;},setAttribute(){}};
 const press=(props={})=>area.dispatchEvent(Object.assign(new Event('keydown',{cancelable:true}),{key:'Enter',...props}));
 bindNoteSave(area,save);
 assert.ok(press());
 assert.ok(press({metaKey:true,isComposing:true}));
 area.dispatchEvent(new Event('compositionstart'));
 assert.ok(press({ctrlKey:true}));
 area.dispatchEvent(new Event('compositionend'));
 press({metaKey:true,repeat:true});save.disabled=true;press({metaKey:true});
 assert.equal(saves,0);
 save.disabled=false;
 assert.equal(press({metaKey:true}),false);press({ctrlKey:true});
 assert.equal(saves,2);
});

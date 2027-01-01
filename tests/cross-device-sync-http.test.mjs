import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createReaderServer} from '../server/server.mjs';

test('account shelf HTTP is owner scoped and two independent reading streams union their intervals',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-cross-device-http-')),owner={id:'00000000-0000-4000-8000-000000000911',email:'synthetic@example.test'},token='a'.repeat(43);
 const server=await createReaderServer({portalDataDir:path.join(dir,'portal'),recordsPath:path.join(dir,'records.json'),bookPath:path.join(dir,'absent.json'),sendCode:null,translator:null,env:{},authService:{userFor:async value=>value===token?owner:null}});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port,headers={Origin:base,Cookie:'marginalia_session='+token,'X-Reader-Owner':owner.id,'Content-Type':'application/json'};
 const book=await server.portal.library.importDocument(owner,{filename:'synthetic.txt',bytes:Buffer.from('An isolated cross-device original.')}),anchor={chapterId:book.chapters[0].id,passageId:book.sections[0].paragraphs[0].id},bookPath='/api/library/books/'+book.bookId;
 assert.equal((await fetch(base+'/api/library?view=account')).status,401);
 assert.equal((await fetch(base+'/api/library?view=account',{headers:{...headers,'X-Reader-Owner':'another-owner'}})).status,409);
 let response=await fetch(base+'/api/library?view=account',{headers}),snapshot=await response.json();assert.equal(response.status,200);assert.equal(snapshot.kind,'leafhour-account-shelf-v1');assert.equal(snapshot.user.id,owner.id);
 const words='This note belongs only to the reader.';
 await server.portal.library.addComment(owner,book.bookId,{id:'desk-comment',passageId:anchor.passageId,contentVersion:book.contentVersion,text:words},'comments');
 const deskPath=base+'/api/library?view=account&desk=1';
 assert.equal((await fetch(deskPath,{headers:{Cookie:headers.Cookie}})).status,409);
 const deskResponse=await fetch(deskPath,{headers}),desk=await deskResponse.json();
 assert.match(deskResponse.headers.get('cache-control'),/no-store/);
 assert.equal(desk.recentNote.text,words);
 assert.equal(desk.recentNote.passageId,anchor.passageId);
 assert.equal(desk.recentNote.contentVersion,book.contentVersion);
 assert.equal(JSON.stringify(desk.books).includes(words),false);
 assert.equal((await (await fetch(base+'/api/library?view=account',{headers})).text()).includes(words),false);
 response=await fetch(base+'/api/library/pins',{method:'POST',headers,body:JSON.stringify({bookIds:[book.bookId],pinned:true,baseRevision:snapshot.shelfRevision})});assert.equal(response.status,200);assert.deepEqual((await response.json()).pinned,[book.bookId]);
 const start=Date.now()-180000,stamp=offset=>new Date(start+offset*1000).toISOString();
 for(const [id,a,b]of [['synthetic-web-reading',0,60],['synthetic-ios-reading',30,90]]){
  const input={id,bookId:book.bookId,contentVersion:book.contentVersion,source:'reader_estimate',sequence:1,status:'finished',startedAt:stamp(a),endedAt:stamp(b),timeZone:'UTC',start:anchor,end:anchor,segments:[{startedAt:stamp(a),endedAt:stamp(b)}]};
  response=await fetch(base+bookPath+'/reading-sessions',{method:'POST',headers,body:JSON.stringify(input)});assert.equal(response.status,201);const saved=await response.json();assert.equal(saved.id,id);assert.equal(saved.durationSeconds,60);
  response=await fetch(base+bookPath+'/reading-sessions',{method:'POST',headers,body:JSON.stringify(input)});assert.equal(response.status,201);assert.equal((await response.json()).id,id);
 }
 response=await fetch(base+'/api/library/reading-summary?month='+stamp(0).slice(0,7)+'&timeZone=UTC',{headers});assert.equal(response.status,200);assert.equal((await response.json()).allTime.durationSeconds,90);
 snapshot=await(await fetch(base+'/api/library?view=account',{headers})).json();const row=snapshot.books.find(item=>item.bookId===book.bookId);assert.equal(row.lastReadAt,stamp(90));assert.equal(row.pinned,true);assert.equal(row.readingStateReady,true);
});

test('Mac records sync with their device provenance while earlier iOS-labelled sessions retain it',async t=>{
 const directory=await mkdtemp(path.join(tmpdir(),'leafhour-mac-record-origin-'));
 const server=await createReaderServer({
  env:{},allowLocal:true,portalDataDir:path.join(directory,'portal'),recordsPath:path.join(directory,'records.json')
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(directory,{recursive:true,force:true});});
 const url='http://127.0.0.1:'+server.address().port;
 const login=await server.portal.auth.localSession();
 const book=await server.portal.library.importDocument(login.user,{filename:'synthetic.txt',bytes:Buffer.from('Synthetic original for three devices.')});
 const source={chapterId:book.chapters[0].id,passageId:book.sections[0].paragraphs[0].id};
 const nativeHeaders={Origin:url,Cookie:'marginalia_session='+login.token,'X-Reader-Owner':login.user.id,
  'Content-Type':'application/json','X-Leafhour-Client-Platform':'ios'};
 const macHeaders={...nativeHeaders,'X-Leafhour-Native-Platform':'macos'};
 const route=url+'/api/library/books/'+book.bookId;
 const post=async(name,body,headers=nativeHeaders)=>{
  const response=await fetch(route+'/'+name,{method:'POST',headers,body:JSON.stringify(body)});
  assert.equal(response.status,201);
  return response.json();
 };
 const startedAt='2026-11-27T10:00:00.000Z',firstEnd='2026-11-27T10:01:00.000Z',nextEnd='2026-11-27T10:02:00.000Z';
 const sample={bookId:book.bookId,contentVersion:book.contentVersion,clientPlatform:'ios',source:'reader_estimate',
  sequence:1,status:'active',timeZone:'UTC',startedAt,endedAt:firstEnd,start:source,end:source,segments:[{startedAt,endedAt:firstEnd}]};
 assert.equal((await post('reading-sessions',{...sample,id:'previous-native'})).clientPlatform,'ios');
 const completed={...sample,sequence:2,status:'finished',endedAt:nextEnd,segments:[{startedAt,endedAt:nextEnd}]};
 assert.equal((await post('reading-sessions',{...completed,id:'previous-native'},macHeaders)).clientPlatform,'ios');
 assert.equal((await post('reading-sessions',{...sample,id:'new-mac'},macHeaders)).clientPlatform,'macos');
 assert.equal((await post('reading-sessions',{...completed,id:'new-mac'},macHeaders)).clientPlatform,'macos');
 const note=await post('comments',{id:'new-mac-note',passageId:source.passageId,contentVersion:book.contentVersion,text:'A note from the Mac.'},macHeaders);
 assert.equal(note.clientPlatform,'macos');
 let cursor=null,mirrored;
 do{
  const query=new URLSearchParams(cursor?{cursor}:{});
  const response=await fetch(url+'/api/library/notebook?'+query,{headers:nativeHeaders});
  assert.equal(response.status,200);
  const notebook=await response.json();
  mirrored=notebook.entries.find(entry=>entry.book.bookId===book.bookId)?.records.comments.find(row=>row.id===note.id);
  cursor=notebook.nextCursor;
 }while(!mirrored&&cursor);
 assert.equal(mirrored?.clientPlatform,'macos');
 const summary=await fetch(url+'/api/library/reading-summary?month=2026-11&timeZone=UTC',{headers:nativeHeaders}).then(r=>r.json());
 assert.equal(summary.platforms.macos.allTime.durationSeconds,120);
 assert.equal(summary.platforms.ios.allTime.durationSeconds,120);
 assert.equal(summary.platforms.web.allTime.durationSeconds,0);
 assert.equal(summary.allTime.durationSeconds,120);
 assert.equal(summary.platformCoverage.complete,true);
});

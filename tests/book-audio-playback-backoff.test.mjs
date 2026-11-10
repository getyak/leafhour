import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createBookAudioPlayback} from '../app/book-audio-playback.mjs';

const base='/api/library/books/synthetic-book/audio/editions';
const hash=value=>createHash('sha256').update(value).digest('hex');
function queuedPlayer(t,{retryAt=61_000,continuation=null,status='queued'}={}){
 let now=1_000,sequence=0;const calls=[],updates=[],timers=new Map();
 const job={id:'j1',editionId:'edition',bookId:'synthetic-book',contentVersion:'a'.repeat(64),chapterId:'ch01',variant:'original',targetLanguage:null,status,retryAt,
  clips:[{id:'pending',chapterId:'ch01',passageId:'p1',text:'First paragraph.',start:0,end:16,sourceHash:hash('First paragraph.'),textRepresentation:'native-plain-v1',status:'pending',durationSeconds:30,mimeType:'audio/mpeg',bytes:10,sha256:hash('unit media')}],continuation};
 const player=createBookAudioPlayback({bookId:'synthetic-book',input:{variant:'original',chapterId:'ch01',from:{passageId:'p1',start:0}},clock:()=>now,
  uuid:()=>String(++sequence),setTimer:(fn,ms)=>{const id=++sequence;timers.set(id,{fn,ms,at:now+ms});return id;},clearTimer:id=>timers.delete(id),
  onUpdate:value=>updates.push(value),fetch:async(url,options={})=>{calls.push({url,options});return url.includes('/clips/')?new Response(new Blob(['unit media'],{type:'audio/mpeg'})):Response.json(url.endsWith('/cancel')?{}:job);},
 });
 t.after(()=>player.dispose());
 async function advance(ms){const end=now+ms;for(let count=0;count<10_000;count++){
  const next=[...timers].filter(([,timer])=>timer.at<=end).sort((a,b)=>a[1].at-b[1].at)[0];
  if(!next){now=end;return;}now=next[1].at;timers.delete(next[0]);await next[1].fn();
 }assert.fail('timer did not yield');}
 return {player,calls,updates,timers,job,advance};
}

test('queued audio waits for the server deadline before querying the existing job',async t=>{
 const f=queuedPlayer(t);await f.player.start();
 assert.equal(f.updates.at(-1).status,'queued');assert.equal(f.updates.at(-1).retryAt,61_000);
 await f.advance(59_999);assert.equal(f.calls.filter(call=>call.url===base+'/jobs/j1').length,0);
 f.job.status='generating';await f.advance(1);
 assert.equal(f.calls.filter(call=>call.url===base+'/jobs/j1').length,1);assert.equal(f.updates.at(-1).status,'generating');assert.equal([...f.timers.values()][0].ms,750);
});

test('a deferred frontier does not prepare speculative continuation windows',async t=>{
 const f=queuedPlayer(t,{continuation:{chapterId:'ch02',passageId:'p2',start:0}});await f.player.start();
 f.player.update(0,0,undefined,2);await Promise.resolve();
 assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);
});

test('the due status response adopts completed saved audio without another prepare request',async t=>{
 const f=queuedPlayer(t);await f.player.start();f.job.status='ready';f.job.clips[0].status='ready';
 await f.advance(60_000);const clip=f.updates.at(-1).clips[0],blob=await f.player.getBlob(clip);
 assert.equal(f.updates.at(-1).status,'ready');assert.equal(await blob.text(),'unit media');assert.equal(f.timers.size,0);
 assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);assert.equal(f.calls.filter(call=>call.url===base+'/jobs/j1').length,1);
 assert.equal(f.calls.filter(call=>call.url.includes('/clips/')).length,1);
});

test('a retry deadline beyond the JS timer limit is rechecked locally without an early request',async t=>{
 const f=queuedPlayer(t,{retryAt:2_147_489_647});await f.player.start();
 assert.equal([...f.timers.values()][0].ms,2_147_483_647);
 await f.advance(2_147_483_647);assert.equal(f.calls.length,1);assert.equal([...f.timers.values()][0].ms,5_000);
 await f.advance(4_999);assert.equal(f.calls.length,1);await f.advance(1);assert.equal(f.calls.length,2);
});

for(const retryAt of [undefined,null,'61000',NaN,Infinity,-1,999])test('invalid or expired retryAt '+String(retryAt)+' keeps normal bounded status polling',async t=>{
 const f=queuedPlayer(t,{retryAt});f.job.retryAt=retryAt;await f.player.start();
 await f.advance(749);assert.equal(f.calls.length,1);await f.advance(1);assert.equal(f.calls.filter(call=>call.url===base+'/jobs/j1').length,1);
});

for(const action of ['pause','dispose'])test(action+' clears deferred timers and prevents a previously captured callback from polling',async t=>{
 const f=queuedPlayer(t);await f.player.start();const callback=[...f.timers.values()][0].fn;
 f.player[action]();assert.equal(f.timers.size,0);await callback();await f.advance(120_000);
 assert.equal(f.calls.filter(call=>call.url===base+'/jobs/j1').length,0);
 assert.equal(f.calls.filter(call=>call.url.endsWith('/cancel')).length,2,'cancel only this player request and job');
});

test('explicit resume of a canceled queued window respects its original retry deadline before preparing again',async t=>{
 const f=queuedPlayer(t);await f.player.start();f.player.pause();await f.player.resume();
 assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);
 await f.advance(59_999);assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);
 await f.advance(1);assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,2);
 assert.equal(f.calls.filter(call=>call.url===base+'/jobs/j1').length,0,'does not poll the canceled job');
});

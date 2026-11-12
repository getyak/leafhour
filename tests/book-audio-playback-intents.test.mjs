import test from 'node:test';
import assert from 'node:assert/strict';
import {createBookAudioPlayback} from '../app/book-audio-playback.mjs';

const base='/api/library/books/synthetic-book/audio/editions';
function cancellationPlayer(t){
 let resolve,reject;const cancellation=new Promise((yes,no)=>{resolve=yes;reject=no;});
 const calls=[],errors=[],timers=new Map(),pollWaiters=[];let ownerCurrent=true,prepares=0,sequence=0;
 const player=createBookAudioPlayback({bookId:'synthetic-book',input:{variant:'original',chapterId:'ch01',from:{passageId:'p1',start:0}},
  current:()=>ownerCurrent,uuid:()=>String(++sequence),onError:error=>errors.push(error),
  setTimer:(fn,ms)=>{const id=++sequence;timers.set(id,{fn,ms});for(const complete of pollWaiters.splice(0))complete();return id;},clearTimer:id=>timers.delete(id),
  fetch:async(url,options={})=>{
   calls.push({url,options});
   if(url===base+'/prepare')return Response.json({id:'j'+ ++prepares,editionId:'edition',status:'generating',clips:[],continuation:null});
   if(url.startsWith(base+'/requests/')&&url.endsWith('/cancel'))return cancellation;
   if(url.startsWith(base+'/jobs/')&&url.endsWith('/cancel'))return Response.json({});
   assert.fail('Unexpected synthetic request');
  },
 });
 t.after(()=>{player.dispose();resolve(Response.json({}));});
 return {player,calls,errors,timers,resolve:()=>resolve(Response.json({})),reject:()=>reject(Error('Synthetic cancellation failure')),
  waitForPoll:()=>timers.size?Promise.resolve():new Promise(resolve=>pollWaiters.push(resolve)),
  get prepares(){return prepares;},invalidate(action){if(action==='owner-change')ownerCurrent=false;else player[action]();}};
}

for(const action of ['pause','dispose','owner-change'])for(const outcome of ['resolve','reject']){
 test(action+' invalidates a resume awaiting cancellation, including a late '+outcome,async t=>{
  const f=cancellationPlayer(t);await f.player.start();f.player.pause();
  const resumed=f.player.resume();assert.equal(f.prepares,1);
  f.invalidate(action);f[outcome]();assert.equal(await resumed,false);
  assert.equal(f.prepares,1,'a stale resume must not submit another preparation');
  assert.equal(f.timers.size,0);assert.equal(f.errors.length,0,'a stale cancellation must not report an error into the current interface');
 });
}

test('only the latest overlapping resume prepares after their shared cancellation',{timeout:3000},async t=>{
 const f=cancellationPlayer(t);await f.player.start();f.player.pause();assert.equal(f.timers.size,0,'pause clears the old poll before the next event is observed');
 const older=f.player.resume(),latest=f.player.resume();assert.equal(f.prepares,1);
 const scheduled=f.waitForPoll();f.resolve();assert.deepEqual(await Promise.all([older,latest]),[false,true]);
 assert.equal(f.prepares,2,'one original prepare and one current resume');
 await scheduled;assert.equal(f.timers.size,1);assert.equal(f.errors.length,0);
});

test('a cancellation failure for the current resume remains visible without preparing again',async t=>{
 const f=cancellationPlayer(t);await f.player.start();f.player.pause();const resumed=f.player.resume();
 f.reject();assert.equal(await resumed,true,'the current media intent survives while cloud preparation stops');
 assert.equal(f.prepares,1);assert.equal(f.timers.size,0);assert.equal(f.errors.length,1);
 assert.equal(f.errors[0].message,'Synthetic cancellation failure');
});

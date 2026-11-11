import test from 'node:test';import assert from 'node:assert/strict';import {createPlaybackState,createReadyClipBuffer} from '../app/audio-state.mjs';
test('late fetches and ended events cannot change a replacement listening session',()=>{const state=createPlaybackState(),a=state.begin({owner:'a',book:'one',session:'first'});assert.equal(state.accept(a,{id:'a'}),true);const b=state.begin({owner:'a',book:'two',session:'second'});assert.equal(state.accept(a,{id:'late'}),false);assert.equal(state.accept(b,{id:'b'}),true);state.stop('cancelled');assert.equal(state.accept(b,{id:'late'}),false);});
test('manual scrolling pauses following and explicit return enables it',()=>{const state=createPlaybackState();state.begin({owner:'a',book:'b'});assert.equal(state.following,true);state.setFollowing(false);assert.equal(state.following,false);state.setFollowing(true);assert.equal(state.following,true);});
test('manual following choice survives clip changes and resets only for a new session',()=>{const state=createPlaybackState();state.begin({owner:'a',book:'b',session:'one',clip:0});state.setFollowing(false);state.begin({owner:'a',book:'b',session:'one',clip:1});assert.equal(state.following,false);state.begin({owner:'a',book:'b',session:'two',clip:0});assert.equal(state.following,true);});


test('ready clip lookahead keeps one bounded download and aborts a replacement',async()=>{
 const buffer=createReadyClipBuffer({maximumBytes:4});let firstSignal,secondCalls=0;
 buffer.warm('owner1:book1:s1:clip1',4,signal=>{firstSignal=signal;return new Promise(()=>{});});
 await Promise.resolve();assert.equal(firstSignal.aborted,false);
 buffer.warm('owner1:book2:s2:clip2',4,async()=>{secondCalls++;return new Blob(['next']);});
 assert.equal(firstSignal.aborted,true);buffer.warm('owner1:book2:s2:clip2',4,async()=>{throw Error('Duplicate lookahead');});
 assert.equal(await (await buffer.take('owner1:book2:s2:clip2')).text(),'next');assert.equal(secondCalls,1);
 assert.equal(buffer.take('owner1:book1:s1:clip1'),null);
});

test('adopted lookahead retains its request while future work can be cleared',async()=>{
 const buffer=createReadyClipBuffer();let signal,finish;
 buffer.warm('one',4,value=>{signal=value;return new Promise(resolve=>finish=resolve);});await Promise.resolve();
 const adopted=buffer.take('one');buffer.clear();assert.equal(signal.aborted,false);
 finish(new Blob(['next']));assert.equal(await (await adopted).text(),'next');
});

test('pause or scope clearing rejects a late ignored-abort response',async()=>{
 const buffer=createReadyClipBuffer();let finish,signal;
 buffer.warm('one',4,value=>{signal=value;return new Promise(resolve=>finish=resolve);});await Promise.resolve();
 buffer.clear();assert.equal(signal.aborted,true);finish(new Blob(['next']));await new Promise(resolve=>setImmediate(resolve));
 assert.equal(buffer.take('one'),null);
});

test('lookahead rejects unknown or oversized metadata and oversized returned blobs',async()=>{
 const buffer=createReadyClipBuffer({maximumBytes:4});let calls=0;
 for(const bytes of [undefined,0,5,Infinity])buffer.warm('one',bytes,()=>{calls++;});
 await Promise.resolve();assert.equal(calls,0);
 buffer.warm('one',4,async()=>new Blob(['oversized']));assert.equal(await buffer.take('one'),null);
});

test('an optional download failure settles without blocking normal foreground loading',async()=>{
 const buffer=createReadyClipBuffer();buffer.warm('one',4,async()=>{throw Error('Offline');});
 assert.equal(await buffer.take('one'),null);assert.equal(buffer.take('one'),null);
});

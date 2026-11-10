import test from 'node:test';
import assert from 'node:assert/strict';
import {createAudioStore} from '../server/audio-store.mjs';
import {audioHash} from '../server/audio-content.mjs';
test('pre-dispatch audio quota reports a recoverable actual window boundary',async()=>{
 const now=Date.now(),rows={requests:Array.from({length:20},(_,i)=>({owner:audioHash('quota-user'),id:'prior-'+i,time:now-1000}))};
 const store=await createAudioStore({dataStore:{read:async()=>rows,mutate:async(_k,_f,fn)=>fn(rows),putBlob:async()=>{},blob:async()=>Buffer.from('')}});
 await assert.rejects(store.reserveGeneration('quota-user','new'),error=>error.code==='rate_limited'&&error.retryAt>=now+3590000&&error.retryAt<=now+3601000);
 assert.equal(rows.requests.length,20);
});
test('trusted catalog sponsorship shares global caps without consuming one listener personal allowance',async()=>{
 const now=Date.now(),rows={requests:Array.from({length:20},(_,i)=>({owner:audioHash('catalog-listener'),id:'old-'+i,time:now-1000}))};
 const store=await createAudioStore({dataStore:{read:async()=>rows,mutate:async(_k,_f,fn)=>fn(rows),putBlob:async()=>{},blob:async()=>Buffer.from('')}});
 await store.reserveGeneration('catalog-listener','catalog-first',{catalogPreparation:true});assert.equal(rows.requests.at(-1).funding,'catalog');
 await assert.rejects(store.reserveGeneration('catalog-listener','private-first'),{code:'rate_limited'});
 while(rows.requests.length<100)rows.requests.push({owner:audioHash('another'),id:'global-'+rows.requests.length,time:now-1000});
 await assert.rejects(store.reserveGeneration('catalog-listener','catalog-at-global-cap',{catalogPreparation:true}),{code:'rate_limited'});assert.equal(rows.requests.length,100);
});

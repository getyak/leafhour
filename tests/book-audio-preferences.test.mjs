import test from 'node:test';import assert from 'node:assert/strict';
import {createBookAudioPreferences} from '../server/book-audio-preferences.mjs';
test('private chapter preparation needs account opt-in and stays isolated',async()=>{
 const rows=new Map(),store={read:async(k,f)=>structuredClone(rows.get(k)??f),mutate:async(k,f,fn)=>{const r=structuredClone(rows.get(k)??f),v=fn(r);rows.set(k,r);return v;}};
 const prefs=createBookAudioPreferences({store}),a={id:'account-a'},b={id:'account-b'};
 assert.deepEqual(await prefs.get(a),{autoPrepareFirstChapter:false});await prefs.set(a,{autoPrepareFirstChapter:true});
 assert.equal((await prefs.get(a)).autoPrepareFirstChapter,true);assert.equal((await prefs.get(b)).autoPrepareFirstChapter,false);
 await assert.rejects(prefs.set(a,{autoPrepareFirstChapter:'yes'}));await assert.rejects(prefs.set(a,{autoPrepareFirstChapter:true,ownerId:'account-b'}));
 await prefs.set(a,{autoPrepareFirstChapter:false});assert.equal((await prefs.get(a)).autoPrepareFirstChapter,false);await assert.rejects(prefs.get(null),{status:401});
});

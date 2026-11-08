import test from 'node:test';import assert from 'node:assert/strict';import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';import {createHash} from 'node:crypto';
import {createAudioService} from '../server/audio-service.mjs';import {createAudioStore} from '../server/audio-store.mjs';import {audioBook} from './audio-fixture.mjs';
const owner={id:'native-owner'},other={id:'other-owner'},env={QWEN_API_KEY:'fixture'};
const native={contentVersion:'v1',chapterId:'ch1',language:'en',nativePlainText:true,voice:'natural-qwen',parts:[{passageId:'p1',start:0,end:13}]};
async function fixture(t){const dir=await mkdtemp(path.join(tmpdir(),'natural-audio-')),store=await createAudioStore({dataDir:dir}),book=audioBook(),calls=[],scheduled=[],services=[];book.sections[0].paragraphs[0].original='**Read** [carefully](https://example.com).';book.sections[0].paragraphs[0].translations.literal.text='**认真**读。';let fingerprint=createHash('sha256').update('configuration-one').digest('hex');const provider={available:true,model:'legacy',resolve:({voice})=>voice?.startsWith('natural-')?{provider:'qwen',model:'qwen3-tts-flash',providerVoice:'Cherry',configFingerprint:fingerprint}:null,synthesize:async input=>{calls.push(input);return {bytes:Buffer.from('native-audio'),mimeType:'audio/mpeg',provider:'qwen',model:'qwen3-tts-flash',providerVoice:'Cherry',configFingerprint:fingerprint};}};const instance=async(options={})=>{const audio=await createAudioService({store,getBook:async()=>structuredClone(book),speechProvider:provider,env,schedule:p=>scheduled.push(p),...options});services.push(audio);return audio;};const audio=await instance();t.after(async()=>{await Promise.all(services.map(s=>s.close()));await Promise.allSettled(scheduled);await rm(dir,{recursive:true,force:true});});return {audio,instance,provider,book,calls,changeConfiguration:()=>{fingerprint=createHash('sha256').update('configuration-two').digest('hex');}};}
async function settled(audio,id){for(let i=0;i<100;i++){const s=await audio.getSession(owner,'audio-book',id);if(s.status!=='generating')return s;await new Promise(r=>setTimeout(r,10));}throw Error('never settled');}
test('native plain text derives original and translation only from exact server selections',async t=>{
 const {audio}=await fixture(t),p=await audio.prepare(owner,'audio-book',native);
 assert.equal(p.clips.map(c=>c.text).join(''),'Read carefull');assert.equal(p.clips[0].textRepresentation,'native-plain-v1');assert.equal(p.clips[0].start,0);assert.equal(p.clips[0].end,13);
 const translation=await audio.prepare(owner,'audio-book',{...native,language:'zh',variant:'literal',parts:[{passageId:'p1',start:0,end:5}]});assert.equal(translation.clips[0].text,'**认真*');assert.equal(translation.clips[0].textRepresentation,undefined);
});
test('native source-rendered selections reject raw text and all implicit or generated scopes',async t=>{
 const {audio}=await fixture(t);
 for(const input of [{...native,text:'untrusted'},{...native,mode:'chapter'},{...native,mode:'ai-response',text:'untrusted'},{...native,mode:'dialogue',dialogueId:'id',revision:1},{...native,parts:undefined},{...native,nativePlainText:'yes'}])await assert.rejects(audio.prepare(owner,'audio-book',input),{code:'invalid_audio_request'});
 await assert.rejects(audio.prepare(owner,'audio-book',{...native,parts:[{passageId:'p1',start:0,end:999}]}),{code:'selection_changed'});
 await assert.rejects(audio.prepare(owner,'audio-book',{...native,parts:[{passageId:'p3'}]}),{code:'invalid_audio_request'});
});
test('native sessions retain source identity, raw byte digest and provider metadata and reuse matching audio',async t=>{
 const {audio,calls,changeConfiguration}=await fixture(t),s=await audio.createSession(owner,'audio-book',{...native,idempotencyKey:'native-one'}),ready=await settled(audio,s.id);
 assert.equal(ready.status,'ready');assert.equal(calls[0].turns[0].text,'Read carefull');const c=ready.clips[0];assert.equal(c.provider,'qwen');assert.equal(c.model,'qwen3-tts-flash');assert.equal(c.sha256,createHash('sha256').update(Buffer.from('native-audio')).digest('hex'));
 const cached=await audio.createSession(owner,'audio-book',{...native,idempotencyKey:'native-two'});assert.equal(cached.status,'ready');assert.equal(cached.clips[0].sha256,c.sha256);assert.equal(cached.clips[0].provider,'qwen');assert.equal(calls.length,1);
 changeConfiguration();const changed=await audio.createSession(owner,'audio-book',{...native,idempotencyKey:'native-three'});assert.notEqual(changed.clips[0].cacheKey,c.cacheKey);await settled(audio,changed.id);assert.equal(calls.length,2);
 await assert.rejects(audio.getSession(other,'audio-book',s.id),{status:404});await assert.rejects(audio.getClip(other,'audio-book',c.id),{status:404});
});
test('rendering-equivalent source edits, version changes and owner changes never serve stale native audio',async t=>{
 const {audio,book}=await fixture(t),s=await audio.createSession(owner,'audio-book',{...native,idempotencyKey:'native-source'}),ready=await settled(audio,s.id);book.sections[0].paragraphs[0].original='__Read__ [carefully](https://example.com).';
 await assert.rejects(audio.getClip(owner,'audio-book',ready.clips[0].id),{code:'stale_source'});book.contentVersion='v2';await assert.rejects(audio.prepare(owner,'audio-book',native),{code:'stale_source'});
});
test('natural narration cannot activate existing arbitrary AI response path',async t=>{
 const {audio,calls}=await fixture(t);await assert.rejects(audio.createSession(owner,'audio-book',{mode:'ai-response',voice:'natural-qwen',text:'Untrusted client text',idempotencyKey:'unsafe'}),{code:'invalid_audio_request'});assert.equal(calls.length,0);
});
test('cancellation during preparation and after provider submission cannot publish natural clips',async t=>{
 const {audio,instance,calls}=await fixture(t);let release,submitted;
 const provider={available:true,model:'legacy',resolve:()=>({provider:'qwen',model:'qwen3-tts-flash',providerVoice:'Cherry',configFingerprint:'c'}),synthesize:input=>{submitted=input;return new Promise(r=>release=r);}};
 const concurrent=await instance({speechProvider:provider}),s=await concurrent.createSession(owner,'audio-book',{...native,idempotencyKey:'cancel-natural'});while(!release)await new Promise(setImmediate);await concurrent.cancelRequest(owner,'audio-book','cancel-natural');assert.equal(submitted.signal.aborted,true);release({bytes:Buffer.from('late'),mimeType:'audio/mpeg'});await new Promise(setImmediate);assert.ok((await concurrent.getSession(owner,'audio-book',s.id)).clips.every(c=>c.status!=='ready'));
 let unblock;const pending=new Promise(r=>unblock=r);let reads=0;const preparing=await instance({getBook:async()=>{if(++reads===1)await pending;return audioBook();}});const create=preparing.createSession(owner,'audio-book',{...native,idempotencyKey:'cancel-before'});await new Promise(setImmediate);await audio.cancelRequest(owner,'audio-book','cancel-before');unblock();assert.equal((await create).status,'cancelled');assert.equal(calls.length,0);
});
test('natural audio backups restore source-bound metadata and recompute raw digest without billing',async t=>{
 const {createAudioBackup}=await import('../server/audio-backup.mjs');const {audio,instance,book,calls}=await fixture(t),s=await audio.createSession(owner,'audio-book',{...native,idempotencyKey:'native-backup'});await settled(audio,s.id);
 const backup=createAudioBackup({audio,store:audio.store,getBook:async()=>book}),pack=await backup.exportAudio({owner,bookId:'audio-book',includeAudio:true});
 const restored=await instance(),target={id:'migration-owner'},restore=createAudioBackup({audio:restored,store:restored.store,getBook:async()=>book});await restore.restoreAudio({owner:target,bookId:'audio-book',backup:pack});
 const session=await restored.getSession(target,'audio-book',s.id);assert.equal(session.clips[0].provider,'qwen');assert.equal(session.clips[0].model,'qwen3-tts-flash');assert.equal(session.clips[0].sha256,pack.sessions[0].clips[0].sha256);assert.notEqual(session.clips[0].cacheKey,pack.sessions[0].clips[0].cacheKey);assert.equal(calls.length,1);
 const tampered=structuredClone(pack);tampered.sessions[0].clips[0].sha256='a'.repeat(64);await assert.rejects(restore.restoreAudio({owner:target,bookId:'audio-book',backup:tampered}),{code:'invalid_audio_request'});
});
test('invalid requested voice is a client error and never starts provider work',async t=>{
 const {audio,calls}=await fixture(t);await assert.rejects(audio.createSession(owner,'audio-book',{...native,voice:42,idempotencyKey:'invalid-voice'}),{code:'invalid_audio_request'});assert.equal(calls.length,0);
});

import test from 'node:test';import assert from 'node:assert/strict';import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import path from 'node:path';
import {audioBoundaryFixture,flush,locale} from './audio-boundary-fixture.mjs';import {createAudioStore} from '../server/audio-store.mjs';import {createAudioService} from '../server/audio-service.mjs';import {createAudioBackup,validateAudioBackup} from '../server/audio-backup.mjs';import {audioBook} from './audio-fixture.mjs';
const legacy=[{id:'Sulafat',label:'温暖'},{id:'Charon',label:'清晰'},{id:'Puck',label:'轻快'},{id:'Kore',label:'沉稳'}],natural=[{id:'natural-auto',label:'自然自动',provider:'auto',model:'language-routed',languages:['en','zh','ja']},{id:'natural-qwen',label:'自然朗读 · Qwen',provider:'qwen',model:'qwen3-tts-flash',languages:['en','zh','ja']},{id:'natural-minimax',label:'自然朗读 · MiniMax',provider:'minimax',model:'speech-2.8-hd',languages:['en','zh','ja']},{id:'natural-elevenlabs',label:'自然朗读 · ElevenLabs',provider:'elevenlabs',languages:['en','zh','ja']}];
for(const persisted of [false,true])test('web narrator exposes explicit source voices while role controls and preview keep Gemini'+(persisted?' and stale stored preferences':''),async t=>{
 await locale.requestUiRoute('en');const f=await audioBoundaryFixture({request:url=>url.endsWith('/capabilities')?Response.json({local:true,speechAvailable:true,voices:[...legacy,...natural],naturalVoices:natural}):url.endsWith('/preferences')?Response.json({narrator:persisted?'natural-auto':'Sulafat',guide:persisted?'natural-qwen':'Charon',questioner:persisted?'natural-auto':'Puck',speed:1,follow:true}):undefined});t.after(()=>f.close());await flush();f.$('open-voice-settings').click();await flush();const dialog=f.$('audio-dialog'),roleSelects=dialog.querySelectorAll('select').filter(s=>s.options.some(o=>o.value==='Sulafat'));
 assert.equal(roleSelects.length,3);assert.deepEqual(roleSelects[0].options.map(o=>o.value),[...legacy.map(v=>v.id),'natural-qwen','natural-minimax']);for(const select of roleSelects.slice(1))assert.deepEqual(select.options.map(o=>o.value),legacy.map(v=>v.id));assert.deepEqual(roleSelects.map(s=>s.value),['Sulafat','Charon','Puck']);
 const preview=dialog.querySelectorAll('button').find(b=>b.textContent===locale.t('audio.preview'));assert.ok(preview);preview.click();await flush();const submitted=f.calls.find(c=>c.url.endsWith('/sessions'));assert.ok(submitted);const input=JSON.parse(submitted.options.body);assert.equal(input.mode,'ai-response');assert.equal(input.voice,'Sulafat');
});
const sourceVoiceKey=owner=>'leafhour-source-narration-voice-v1|'+owner;
async function sourceFixture(t,{markers={},voices=natural,bookAudio=true,request}={}){
 const sessions=new Map();let sequence=0;
 const f=await audioBoundaryFixture({markers,request:(url,options)=>{
  const override=request?.(url,options);if(override!==undefined)return override;
  if(url.endsWith('/capabilities'))return Response.json({local:true,speechAvailable:true,bookAudio:{available:bookAudio},voices:[...legacy,...voices],naturalVoices:voices});
  if(url.endsWith('/preferences'))return Response.json({narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:false});
  if(url.endsWith('/records'))return Response.json({sessions:[],guideJobs:[],dialogues:[{id:'dialogue-source',chapterId:'ch01',revision:1,turnCount:1,origin:'ai'}]});
  if(url.endsWith('/dialogues/dialogue-source'))return Response.json({id:'dialogue-source',revision:1,origin:'ai',turns:[{speaker:'guide',text:'A saved explanation.',sourceRefs:[]}]});
  if(url.endsWith('/prepare/narration')||url.endsWith('/prepare')){const input=JSON.parse(options.body);return Response.json({input:{contentVersion:f.book.contentVersion,chapterId:'ch01',language:input.language,variant:'literal',parts:[{passageId:'p1',start:0,end:12}]},clips:[{passageId:'p1',text:'Source text.',start:0,end:12}],continuation:null});}
  if(url.endsWith('/sessions')){const input=JSON.parse(options.body),id='source-'+ ++sequence,value={id,mode:input.mode||'selection',status:'ready',language:input.language||'en',clips:input.parts?.length?[{id:'clip-'+id,passageId:'p1',start:0,end:12,text:'Source text.',voice:input.voice,status:'ready'}]:[],position:{clipIndex:0,seconds:0}};sessions.set(id,value);return Response.json(value);}
  if(/\/sessions\/source-\d+$/.test(url))return Response.json(sessions.get(url.split('/').at(-1)));
  if(url.includes('/clips/'))return new Response(new Blob(['synthetic media']));
 }});f.book.sections[0].paragraphs[0].original='Source text.';t.after(()=>f.close());await flush();return f;
}
async function voicesPanel(f){f.$('open-voice-settings').click();await flush();return f.$('audio-dialog').querySelector('select');}
function choose(select,value){select.value=value;select.onchange();select.dispatchEvent(new Event('change'));}
test('advertised Seed narrates selected source by default while a chosen voice takes precedence',async t=>{
 const seed={id:'natural-seed',label:'Seed TTS 3.0',provider:'volcengine-seed-tts-3.0',model:'doubao-seed-tts-3.0',languages:['en','zh']};
 for(const chosen of [null,'natural-qwen']){
  const markers=chosen?{[sourceVoiceKey('owner-a')]:chosen}:{};
  const f=await sourceFixture(t,{markers,voices:[...natural,seed]});
  f.select({chapterId:'ch01',parts:[{passageId:'p1',language:'en',start:0,end:12,text:'Source text.'}]});
  f.$('show-audio').click();await flush();
  const input=JSON.parse(f.calls.find(c=>c.url.endsWith('/sessions')).options.body);
  assert.equal(input.voice,chosen||seed.id);
  assert.deepEqual(input.parts,[{passageId:'p1',start:0,end:12}]);
  assert.equal(input.text,undefined);
 }
});
for(const code of ['en','ja','zh-Hans'])test('source voice selection stays local, hides arbitrary preview and labels providers without Chinese leakage in '+code,async t=>{
 await locale.requestUiRoute(code);t.after(()=>locale.requestUiRoute('en'));const f=await sourceFixture(t),narrator=await voicesPanel(f);
 assert.equal(narrator.value,'book-standard');assert.deepEqual(narrator.options.slice(-2).map(o=>o.textContent),['Qwen','MiniMax']);choose(narrator,'natural-minimax');
 assert.equal(f.storage.get(sourceVoiceKey('owner-a')),'natural-minimax');assert.equal(f.calls.filter(c=>c.url.endsWith('/preferences')&&c.options.method==='POST').length,0);
 const preview=f.$('audio-dialog').querySelectorAll('button').find(b=>b.textContent===locale.t('audio.preview'));assert.equal(preview.hidden,true);preview.click();await flush();assert.equal(f.calls.some(c=>c.url.endsWith('/sessions')),false);
 assert.equal(f.$('audio-dialog').querySelector('.audio-policy').textContent,locale.t('audio.narrateHint'));assert.ok(!f.$('settings-listening-summary').textContent.includes('自然'));
 f.$('audio-dialog').close();f.$('listen-chapter').click();await flush();assert.equal(f.media.paused,false);assert.equal(f.$('audio-now-meta').textContent,locale.t('audio.controls.identity',{layer:locale.t('audio.original'),state:locale.t('audio.controls.preparing'),voice:'MiniMax'}));
});
for(const action of ['listen-chapter','show-audio'])test('explicit natural voice is used only for the prepared source parts of '+action,async t=>{
 const f=await sourceFixture(t),narrator=await voicesPanel(f);choose(narrator,'natural-qwen');f.$('audio-dialog').close();
 if(action==='show-audio')f.select({chapterId:'ch01',parts:[{passageId:'p1',language:'en',start:0,end:12,text:'Source text.'}]});f.$(action).click();await flush();
 const calls=f.calls.filter(c=>c.url.endsWith('/sessions'));assert.equal(calls.length,1);const input=JSON.parse(calls[0].options.body);assert.equal(input.voice,'natural-qwen');assert.deepEqual(input.parts,[{passageId:'p1',start:0,end:12}]);assert.equal(input.text,undefined);assert.ok(input.mode===undefined||input.mode==='selection');assert.equal(f.calls.some(c=>c.url.includes('/editions/prepare')),false);
});
test('natural source choice survives another book for the same account but is not adopted by another account',async t=>{
 const f=await sourceFixture(t),narrator=await voicesPanel(f);choose(narrator,'natural-minimax');f.$('audio-dialog').close();f.setBook({...f.book,bookId:'second-book'});await flush();assert.equal((await voicesPanel(f)).value,'natural-minimax');
 f.$('audio-dialog').close();f.session.user={id:'owner-b'};f.document.dispatchEvent(new Event('reader:session-changed'));f.document.dispatchEvent(new Event('reader:ready'));await flush();assert.equal((await voicesPanel(f)).value,'Sulafat');assert.equal(f.storage.get(sourceVoiceKey('owner-a')),'natural-minimax');assert.equal(f.storage.has(sourceVoiceKey('owner-b')),false);
});
test('unavailable or unsupported saved source choice never silently switches provider',async t=>{
 const f=await sourceFixture(t,{markers:{[sourceVoiceKey('owner-a')]:'natural-minimax'},voices:natural.filter(v=>v.id!=='natural-minimax')});f.$('listen-chapter').click();await flush();assert.equal(f.calls.some(c=>c.url.endsWith('/sessions')||c.url.includes('/editions/prepare')),false);assert.equal(f.storage.get(sourceVoiceKey('owner-a')),'natural-minimax');
 const g=await sourceFixture(t,{markers:{[sourceVoiceKey('owner-a')]:'natural-qwen'}});g.book.sourceLanguage='bn';const select=await voicesPanel(g);assert.equal(select.options.some(o=>o.value==='natural-qwen'),false);g.$('audio-dialog').close();g.$('listen-chapter').click();await flush();assert.equal(g.calls.some(c=>c.url.endsWith('/sessions')||c.url.includes('/editions/prepare')),false);
});
test('a failed explicitly selected source provider cannot start a fallback generation',async t=>{
 const f=await sourceFixture(t,{markers:{[sourceVoiceKey('owner-a')]:'natural-qwen'},request:url=>url.endsWith('/sessions')?Response.json({code:'insufficient_credits',error:'Provider detail'},{status:402}):undefined});f.$('listen-chapter').click();await flush();
 const requests=f.calls.filter(c=>c.url.endsWith('/sessions'));assert.equal(requests.length,1);assert.equal(JSON.parse(requests[0].options.body).voice,'natural-qwen');assert.equal(f.calls.some(c=>c.url.includes('/editions/prepare')),false);assert.equal(f.$('audio-player-status').textContent,locale.t('audio.failure'));assert.equal(f.counts.play,0);assert.equal(f.storage.get(sourceVoiceKey('owner-a')),'natural-qwen');
});
test('source language and translation layer independently filter configured natural voices',async t=>{
 const f=await sourceFixture(t,{voices:[{...natural[1],languages:['ja']},{...natural[2],languages:['zh']}]});f.book.sourceLanguage='ja';let select=await voicesPanel(f);assert.equal(select.options.some(o=>o.value==='natural-qwen'),true);assert.equal(select.options.some(o=>o.value==='natural-minimax'),false);f.$('audio-dialog').close();
 f.reader.getState=()=>({mode:'zh',variant:'literal',chapterId:'ch01'});select=await voicesPanel(f);assert.equal(select.options.some(o=>o.value==='natural-qwen'),false);assert.equal(select.options.some(o=>o.value==='natural-minimax'),true);choose(select,'natural-minimax');f.$('audio-dialog').close();f.$('listen-chapter').click();await flush();const input=JSON.parse(f.calls.find(c=>c.url.endsWith('/sessions')).options.body);assert.equal(input.voice,'natural-minimax');assert.equal(input.language,'zh');
});
test('a natural narration choice cannot change dialogue casting or Gemini preview requests',async t=>{
 const f=await sourceFixture(t),narrator=await voicesPanel(f);choose(narrator,'natural-qwen');const selects=f.$('audio-dialog').querySelectorAll('select');choose(selects[2],'Puck');await flush();
 const saved=JSON.parse(f.calls.find(c=>c.url.endsWith('/preferences')&&c.options.method==='POST').options.body);assert.deepEqual(saved,{narrator:'Sulafat',guide:'Puck',questioner:'Puck',speed:1,follow:false});assert.equal(f.storage.get(sourceVoiceKey('owner-a')),'natural-qwen');
 f.$('audio-dialog').close();f.$('settings-listening-records').click();await flush();f.$('audio-dialog').querySelector('.audio-choice').click();await flush();const listen=f.$('audio-dialog').querySelectorAll('button').find(b=>b.textContent===locale.t('audio.listenDialogue'));assert.ok(listen);listen.click();await flush();
 const dialogue=JSON.parse(f.calls.find(c=>c.url.endsWith('/sessions')).options.body);assert.equal(dialogue.mode,'dialogue');assert.equal(dialogue.voice,'Sulafat');assert.equal(f.storage.get(sourceVoiceKey('owner-a')),'natural-qwen');
 f.$('audio-close').click();await flush();const next=await voicesPanel(f);choose(next,'Kore');assert.equal(f.storage.has(sourceVoiceKey('owner-a')),false);const preview=f.$('audio-dialog').querySelectorAll('button').find(b=>b.textContent===locale.t('audio.preview'));assert.equal(preview.hidden,false);preview.click();await flush();const response=JSON.parse(f.calls.filter(c=>c.url.endsWith('/sessions')).at(-1).options.body);assert.equal(response.mode,'ai-response');assert.equal(response.voice,'Kore');assert.equal(f.calls.filter(c=>c.url.endsWith('/sessions')).length,2);
});
async function serviceFixture(t){const dir=await mkdtemp(path.join(tmpdir(),'natural-web-')),store=await createAudioStore({dataDir:dir}),book=audioBook(),owner={id:'web-owner'},audio=await createAudioService({store,getBook:async()=>book,speechProvider:{available:true,model:'fixture'},env:{QWEN_API_KEY:'fixture'}});t.after(async()=>{await audio.close();await rm(dir,{recursive:true,force:true});});return {audio,store,book,owner,backup:createAudioBackup({audio,store,getBook:async()=>book})};}
test('persistent role preferences reject natural voices without modifying existing defaults or native capabilities',async t=>{
 const {audio,owner}=await serviceFixture(t);for(const key of ['narrator','guide','questioner'])await assert.rejects(audio.savePreferences(owner,{[key]:'natural-qwen'}),{code:'invalid_audio_request'});
 assert.deepEqual(await audio.getPreferences(owner),{narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:true});assert.ok(audio.capabilities().naturalVoices.some(v=>v.id==='natural-qwen'));
 await audio.savePreferences(owner,{narrator:'Kore',guide:'Puck',questioner:'Charon'});assert.equal((await audio.getPreferences(owner)).narrator,'Kore');
});
test('stale stored natural role preferences read as legacy defaults before dialogue or preview can use them',async t=>{
 const {audio,store,owner}=await serviceFixture(t);await store.mutate(owner.id,'__preferences__',d=>{d.preferences={narrator:'natural-auto',guide:'natural-qwen',questioner:'natural-qwen',speed:1.25,follow:false};});
 assert.deepEqual(await audio.getPreferences(owner),{narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1.25,follow:false});
});
test('backup validation and restore reject natural persistent role preferences before any writes',async t=>{
 const {audio,owner,book,store,backup}=await serviceFixture(t),pack=await backup.exportAudio({owner,bookId:book.bookId,includeAudio:true}),target={id:'target-owner'};
 for(const key of ['narrator','guide','questioner']){const invalid=structuredClone(pack);invalid.preferences[key]='natural-qwen';assert.throws(()=>validateAudioBackup(book,invalid),{code:'invalid_audio_request'});await assert.rejects(backup.restoreAudio({owner:target,bookId:book.bookId,backup:invalid}),{code:'invalid_audio_request'});}
 assert.deepEqual((await store.read(target.id,book.bookId)).sessions,[]);assert.deepEqual(await audio.getPreferences(target),{narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:true});
});

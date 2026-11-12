import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createBookAudioPlayback} from '../app/book-audio-playback.mjs';
import {audioBoundaryFixture,flush as flushBoundary,deferred,locale} from './audio-boundary-fixture.mjs';

const flush=async()=>{for(let i=0;i<8;i++)await flushBoundary();};
async function eventually(check){const until=Date.now()+3000;while(!check()){if(Date.now()>until)assert.fail('browser audio did not reach its expected state');await new Promise(resolve=>setTimeout(resolve,2));}}
const playing=f=>eventually(()=>f.counts.play>0&&!f.media.paused);
const failed=f=>eventually(()=>f.$('audio-player-status')?.textContent===locale.t('audio.failure'));
const hash=value=>createHash('sha256').update(value).digest('hex');
const base='/api/library/books/synthetic-book/audio/editions';
function clip(id,passageId,text,{chapterId='ch01',durationSeconds=30,status='ready'}={}){
 return {id,chapterId,passageId,start:0,end:text.length,text,sourceHash:hash(text),textRepresentation:'native-plain-v1',status,durationSeconds,mimeType:'audio/mpeg',bytes:10,sha256:hash('unit media')};
}
async function editionFixture(t,{request,markers={},clips,continuation={chapterId:'ch02',passageId:'p3',start:0},status='ready',retryAt,duration=30}={}){
 let sequence=0;const jobs=new Map();
 const f=await audioBoundaryFixture({markers,request:async(url,options)=>{
  const override=await request?.(url,options);if(override!==undefined)return override;
  if(url.endsWith('/capabilities'))return Response.json({local:true,speechAvailable:true,bookAudio:{available:true,model:'eleven_v4',voice:'standard'},voices:[{id:'Puck',label:'Puck'}]});
  if(url.endsWith('/preferences'))return Response.json({narrator:'Puck',speed:1,follow:false});
  if(url===base+'/prepare'){
   const input=JSON.parse(options.body),next=input.chapterId==='ch02',id='j'+ ++sequence;
   const value={id,editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status,...(retryAt===undefined?{}:{retryAt}),clips:next?[clip('c3','p3','Next chapter.',{chapterId:'ch02',durationSeconds:duration})]:clips||[clip('c1','p1','First paragraph.',{durationSeconds:duration}),clip('c2','p2','Second paragraph.',{durationSeconds:duration})],continuation:next?null:continuation};
   jobs.set(id,value);return Response.json(value);
  }
  if(url.startsWith(base+'/jobs/')&&!url.endsWith('/cancel'))return Response.json(jobs.get(url.split('/').at(-1)));
  if(url.includes('/clips/'))return new Response(new Blob(['unit media'],{type:'audio/mpeg'}));
  if(url.endsWith('/prepare/narration'))return Response.json({input:{chapterId:'ch01',parts:[{passageId:'p1'}]},continuation:null});
  if(url.endsWith('/sessions'))return Response.json({id:'legacy',status:'ready',mode:'selection',clips:[]});
  if(url.endsWith('/sessions/legacy'))return Response.json({id:'legacy',status:'ready',mode:'selection',clips:[]});
 }});
 f.book.sections[0].paragraphs=[{id:'p1',original:'First paragraph.'},{id:'p2',original:'Second paragraph.'}];
 f.book.chapters.push({id:'ch02',number:2,title:{en:'Next',zh:'下一章'}});
 f.book.sections.push({chapterId:'ch02',number:2,paragraphs:[{id:'p3',original:'Next chapter.'}]});
 t.after(()=>f.close());await flush();return {f,jobs};
}

test('queued standard narration shows a localized recoverable waiting state and the pause action',async t=>{
 const {f}=await editionFixture(t,{status:'queued',retryAt:Date.now()+3_600_000,clips:[clip('c1','p1','First paragraph.',{status:'pending'})]});
 f.$('listen-chapter').click();await eventually(()=>f.$('audio-player-status')?.textContent===locale.t('audio.queued'));
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.queued'));
 assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));assert.equal(f.counts.play,0);
 assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);
 for(const language of ['ja','zh-Hans','en']){await locale.requestUiRoute(language);assert.equal(f.$('audio-player-status').textContent,locale.t('audio.queued'));}
 f.$('audio-toggle').click();await flush();assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.play'));
 assert.equal([...f.timers.values()].some(timer=>timer.ms>750),false);
});

test('queued narration waits for the prepare response before replacing its preparing state',async t=>{
 const response=deferred(),retryAt=Date.now()+3_600_000;
 const {f}=await editionFixture(t,{request:url=>url===base+'/prepare'?response.promise:undefined});
 f.$('listen-chapter').click();await eventually(()=>f.calls.some(call=>call.url===base+'/prepare'));
 // The old fixed flush can drain while preparation is still genuinely pending.
 await flush();
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.preparing'));
 assert.equal(f.counts.play,0);assert.equal(f.media.getAttribute('src'),null);
 assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);
 assert.equal([...f.timers.values()].some(timer=>timer.ms>750),false);
 response.resolve(Response.json({id:'delayed-queued',editionId:'e',bookId:'synthetic-book',contentVersion:f.book.contentVersion,status:'queued',retryAt,clips:[clip('c1','p1','First paragraph.',{status:'pending'})],continuation:null}));
 await eventually(()=>f.$('audio-player-status')?.textContent===locale.t('audio.queued'));
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.queued'));
 assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));
 assert.equal(f.counts.play,0);assert.equal(f.calls.filter(call=>call.url===base+'/prepare').length,1);
 assert.equal([...f.timers.values()].some(timer=>timer.ms>750),true);
});

test('queued upcoming audio preserves the current cached clip and shows waiting only once it is needed',async t=>{
 const {f}=await editionFixture(t,{status:'queued',retryAt:Date.now()+3_600_000,continuation:null,clips:[clip('c1','p1','First paragraph.'),clip('c2','p2','Second paragraph.',{status:'pending'})]});
 f.$('listen-chapter').click();await playing(f);
 const source=f.media.src;assert.equal(f.$('audio-player-status').textContent,'');assert.equal(f.counts.play,1);
 f.media.currentTime=15;f.media.dispatchEvent(new Event('timeupdate'));await flush();assert.equal(f.media.src,source);assert.equal(f.media.paused,false);
 f.media.onended();await flush();assert.equal(f.$('audio-player-status').textContent,locale.t('audio.queued'));assert.equal(f.counts.play,1);
});

test('a later queued manifest keeps the playing clip and its progress intact',async t=>{
 const {f,jobs}=await editionFixture(t,{status:'generating',continuation:null,clips:[clip('c1','p1','First paragraph.'),clip('c2','p2','Second paragraph.',{status:'pending'})]});
 f.$('listen-chapter').click();await playing(f);f.media.currentTime=17;const source=f.media.src;
 jobs.get('j1').status='queued';jobs.get('j1').retryAt=Date.now()+3_600_000;
 await [...f.timers.values()].find(timer=>timer.ms===750).fn();await flush();
 assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17);assert.equal(f.media.paused,false);assert.equal(f.counts.play,1);
 assert.equal(f.$('audio-player-status').textContent,'');assert.equal([...f.timers.values()].some(timer=>timer.ms>750),true);
});

test('a queued successor keeps the listening intent alive after the last ready clip ends',async t=>{
 const {f}=await editionFixture(t,{clips:[clip('c1','p1','First paragraph.')],request:(url,options)=>url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02'?Response.json({id:'j2',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'queued',retryAt:Date.now()+3_600_000,clips:[],continuation:null}):undefined});
 f.$('listen-chapter').click();await playing(f);await flush();f.media.onended();await flush();
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.queued'));
 assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));assert.equal(f.counts.play,1);
});

test('persistent reading downloads the next clip and prepares the next chapter before the current clip ends',async t=>{
 const {f}=await editionFixture(t);f.$('listen-chapter').click();await playing(f);await eventually(()=>f.calls.some(c=>c.url===base+'/e/clips/c3'));
 assert.equal(f.media.paused,false);
 assert.equal(f.calls.filter(c=>c.url.endsWith('/sessions')).length,0);
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,2);
 assert.ok(f.calls.some(c=>c.url===base+'/e/clips/c2'));
 assert.ok(f.calls.some(c=>c.url===base+'/e/clips/c3'));
 const prior=f.calls.length;f.media.onended();await flush();assert.equal(f.media.paused,false);
 assert.equal(f.calls.slice(prior).filter(c=>c.url.includes('/clips/')).length,0,'adopts already downloaded audio');
 f.media.onended();await flush();assert.equal(f.media.paused,false);
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,2,'cross-chapter playback adopts prepared successor');
});

test('lookahead uses remaining playable seconds divided by the local playback speed',async t=>{
 const {f}=await editionFixture(t,{duration:150});f.$('listen-chapter').click();await playing(f);
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,1);
 f.media.duration=150;f.media.currentTime=70;f.media.dispatchEvent(new Event('timeupdate'));await flush();
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,1,'230 seconds is sufficient at 1×');
 f.$('audio-speed').value='2';f.$('audio-speed').onchange({target:f.$('audio-speed')});await flush();
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,2,'115 seconds at 2× triggers bounded preparation');
});

test('pausing cancels owned lookahead including a late prepare response without restarting sound',async t=>{
 const gate=deferred();let prepares=0;const {f}=await editionFixture(t,{request:url=>url===base+'/prepare'&&++prepares===2?gate.promise:undefined});
 f.$('listen-chapter').click();await playing(f);await eventually(()=>prepares===2);assert.equal(prepares,2);f.$('audio-toggle').click();await flush();
 const input=JSON.parse(f.calls.filter(c=>c.url===base+'/prepare')[1].options.body);
 assert.ok(f.calls.some(c=>c.url===base+'/requests/'+input.idempotencyKey+'/cancel'));
 gate.resolve(Response.json({id:'late',editionId:'e',bookId:'synthetic-book',contentVersion:f.book.contentVersion,status:'generating',clips:[],continuation:null}));await flush();
 assert.ok(f.calls.some(c=>c.url===base+'/jobs/late/cancel'));assert.equal(f.media.paused,true);assert.equal(f.counts.play,1);
});

for(const action of ['stop','account','navigation'])test(action+' invalidates pending persistent lookahead and prevents late playback',async t=>{
 const gate=deferred();let prepares=0;const {f}=await editionFixture(t,{request:url=>url===base+'/prepare'&&++prepares===2?gate.promise:undefined});
 f.$('listen-chapter').click();await playing(f);await eventually(()=>prepares===2);
 if(action==='stop')f.$('audio-close').click();
 else if(action==='account'){f.session.user={id:'other-owner'};f.document.dispatchEvent(new Event('reader:session-changed'));}
 else f.document.dispatchEvent(new Event('reader:jump'));
 await flush();gate.resolve(Response.json({id:'late',editionId:'e',bookId:'synthetic-book',contentVersion:f.book.contentVersion,status:'generating',clips:[],continuation:null}));await flush();
 assert.equal(f.media.paused,true);assert.ok(f.calls.some(c=>c.url===base+'/jobs/late/cancel'));assert.equal(f.counts.play,1);assert.equal(f.calls.some(c=>/^\/api\/audio\/sessions\/edition(?::|%3A)/.test(c.url)),false);
});

test('translated reading preserves its variant and target language instead of requesting original or translation generation',async t=>{
 const {f}=await editionFixture(t,{continuation:null,clips:[{...clip('ct','p1','日本語の訳文'),sourceHash:hash('日本語の訳文')}]});
 f.book.translationTargetLanguage='ja';f.book.sections[0].paragraphs[0].translationsByLanguage={ja:{interpretive:{text:'日本語の訳文',targetLanguage:'ja',sourceVersion:f.book.contentVersion}}};
 f.reader.getState=()=>({chapterId:'ch01',mode:'zh',variant:'interpretive',targetLanguage:'ja'});
 f.$('listen-chapter').click();await flush();
 const input=JSON.parse(f.calls.find(c=>c.url===base+'/prepare').options.body);
 assert.equal(input.variant,'interpretive');assert.equal(input.targetLanguage,'ja');assert.equal(f.media.paused,false);
 assert.equal(f.calls.some(c=>/translat/.test(c.url)),false);
});

test('source mismatch in a persistent clip refuses playback',async t=>{
 const {f}=await editionFixture(t,{continuation:null,clips:[{...clip('bad','p1','Different source.'),sourceHash:hash('Different source.')} ]});
 f.$('listen-chapter').click();await failed(f);assert.ok(f.calls.some(c=>c.url===base+'/prepare'));assert.equal(f.counts.play,0);assert.equal(f.calls.some(c=>c.url.includes('/clips/bad')),false);
});

test('exhausting a batch waits for an already requested successor instead of ending the listening intent',async t=>{
 const gate=deferred();let prepares=0;const {f}=await editionFixture(t,{clips:[clip('c1','p1','First paragraph.')],request:url=>url===base+'/prepare'&&++prepares===2?gate.promise:undefined});
 f.$('listen-chapter').click();await playing(f);f.media.onended();await flush();
 gate.resolve(Response.json({id:'j2',editionId:'e',bookId:'synthetic-book',contentVersion:f.book.contentVersion,status:'ready',clips:[clip('c3','p3','Next chapter.',{chapterId:'ch02'})],continuation:null}));await flush();
 assert.equal(f.counts.play,2);assert.equal(f.media.paused,false);assert.equal(prepares,2);
});

test('a source edit after download invalidates the saved next clip before playback',async t=>{
 const {f}=await editionFixture(t,{continuation:null});f.$('listen-chapter').click();await playing(f);await eventually(()=>f.calls.some(c=>c.url===base+'/e/clips/c2'));assert.ok(f.calls.some(c=>c.url===base+'/e/clips/c2'));
 f.book.sections[0].paragraphs[1].original='Edited second paragraph.';f.media.onended();await flush();
 assert.equal(f.counts.play,1);assert.equal(f.media.paused,true);
});

test('a bad downloaded checksum is never played',async t=>{
 const {f}=await editionFixture(t,{continuation:null,clips:[{...clip('bad','p1','First paragraph.'),sha256:'0'.repeat(64)}]});f.$('listen-chapter').click();await failed(f);
 assert.ok(f.calls.some(c=>c.url===base+'/e/clips/bad'));assert.equal(f.counts.play,0);
});

for(const voice of ['Puck','natural-qwen'])test('explicit '+voice+' selection retains source narration and choosing the standard voice returns to the saved edition',async t=>{
 const {f}=await editionFixture(t,{continuation:null,request:url=>url.endsWith('/capabilities')?Response.json({local:true,speechAvailable:true,bookAudio:{available:true},voices:[{id:'Puck',label:'Puck'},{id:'natural-qwen',label:'自然朗读 · Qwen',provider:'qwen',languages:['en','zh','ja']}] }):undefined});f.$('open-voice-settings').click();await flush();
 const narrator=f.$('audio-dialog').querySelector('select');assert.equal(narrator.value,'book-standard');
 narrator.value=voice;narrator.onchange();f.$('audio-dialog').close();f.$('listen-chapter').click();await flush();
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,0);assert.equal(f.calls.filter(c=>c.url.endsWith('/sessions')).length,1);
 assert.equal(JSON.parse(f.calls.find(c=>c.url.endsWith('/sessions')).options.body).voice,voice);
 f.$('open-voice-settings').click();await flush();const standard=f.$('audio-dialog').querySelector('select');standard.value='book-standard';standard.onchange();f.$('audio-dialog').close();f.$('listen-chapter').click();await flush();
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,1);assert.equal(f.media.paused,false);
 assert.equal(f.storage.has('leafhour-source-narration-voice-v1|owner-a'),false);
});

for(const field of ['sha256','bytes','mimeType'])test('a ready manifest without '+field+' is rejected before downloading',async t=>{
 const unverified=clip('unverified','p1','First paragraph.');delete unverified[field];
 const {f}=await editionFixture(t,{continuation:null,clips:[unverified]});f.$('listen-chapter').click();await failed(f);
 assert.equal(f.counts.play,0);assert.equal(f.calls.some(c=>c.url===base+'/e/clips/unverified'),false);
});

test('pausing a generating window cancels its job; explicit resume continues only after cancellation and adopts saved clips',async t=>{
 const cancellation=deferred(),resumed=deferred();let prepares=0,cancellationConfirmed=false;
 t.after(()=>{cancellation.resolve(Response.json({}));resumed.resolve();});
 const {f,jobs}=await editionFixture(t,{status:'generating',continuation:null,clips:[clip('c1','p1','First paragraph.',{status:'pending'})],request:async url=>{
  if(url.startsWith(base+'/requests/')&&url.endsWith('/cancel'))return cancellation.promise;
  if(url===base+'/prepare'&&++prepares===2){assert.equal(cancellationConfirmed,true,'resume must await durable cancellation');await resumed.promise;}
 }});
 const polling=()=>[...f.timers.values()].find(timer=>timer.ms===750);
 f.$('listen-chapter').click();await eventually(()=>polling());assert.equal(f.counts.play,0);
 f.$('audio-toggle').click();await eventually(()=>f.calls.some(c=>c.url===base+'/jobs/j1/cancel'));
 assert.equal(polling(),undefined);
 f.$('audio-toggle').click();await flush();
 assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));
 assert.equal(prepares,1,'pending cancellation cannot start another preparation');assert.equal(f.counts.play,0);
 cancellationConfirmed=true;cancellation.resolve(Response.json({}));await eventually(()=>prepares===2);
 // A fixed event-loop flush cannot stand in for this still-pending response.
 await flush();assert.equal(polling(),undefined);assert.equal(f.counts.play,0);
 resumed.resolve();await eventually(()=>polling());
 const latest=jobs.get('j2');assert.ok(latest);latest.status='ready';latest.clips[0].status='ready';
 await polling().fn();await playing(f);
 assert.equal(f.media.paused,false);assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,2);
});

test('a pending clip download completed after pause stays silent and is reused on explicit resume',async t=>{
 const gate=deferred();let downloads=0;const {f}=await editionFixture(t,{continuation:null,clips:[clip('c1','p1','First paragraph.')],request:url=>url===base+'/e/clips/c1'&&++downloads===1?gate.promise:undefined});f.$('listen-chapter').click();await flush();
 f.$('audio-toggle').click();await flush();gate.resolve(new Response(new Blob(['unit media'],{type:'audio/mpeg'})));await flush();assert.equal(f.counts.play,0);
 f.$('audio-toggle').click();await flush();assert.equal(f.counts.play,1);assert.equal(downloads,1);
});

for(const action of ['pagehide','close','dispose','newer-resume'])test('stale UI resume cannot play after '+action+' while cancellation is pending',async t=>{
 const cancellation=deferred();t.after(()=>cancellation.resolve(Response.json({})));
 const {f}=await editionFixture(t,{request:(url,options)=>{
  if(url.startsWith(base+'/requests/')&&url.endsWith('/cancel'))return cancellation.promise;
  if(url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02')return Response.json({id:'next',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'generating',clips:[clip('c3','p3','Next chapter.',{chapterId:'ch02',status:'pending'})],continuation:null});
 }});
 f.$('listen-chapter').click();await playing(f);await eventually(()=>[...f.timers.values()].some(timer=>timer.ms===750));
 const media=f.media;media.currentTime=12.5;await f.$('audio-toggle').onclick();
 assert.equal(media.paused,true);const resumes=[f.$('audio-toggle').onclick()];
 if(action==='pagehide')f.event('pagehide',{persisted:true});
 else if(action==='close')await f.$('audio-close').onclick();
 else if(action==='dispose')f.close();
 else resumes.push(f.$('audio-toggle').onclick());
 assert.equal(f.counts.play,1);assert.equal(media.paused,true);
 cancellation.resolve(Response.json({}));await Promise.all(resumes);
 if(action==='newer-resume'){
  await playing(f);assert.equal(f.counts.play,2,'only the latest valid UI resume may play');
  assert.equal(media.currentTime,12.5,'valid resume keeps the cached position');
 }else{
  assert.equal(f.counts.play,1,'the stale continuation must never call media.play');assert.equal(media.paused,true);
 }
});

test('a current cancellation failure still allows downloaded audio to resume without another preparation',async t=>{
 const cancellation=deferred();t.after(()=>cancellation.resolve(Response.json({})));
 const {f}=await editionFixture(t,{request:(url,options)=>{
  if(url.startsWith(base+'/requests/')&&url.endsWith('/cancel'))return cancellation.promise;
  if(url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02')return Response.json({id:'next',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'generating',clips:[clip('c3','p3','Next chapter.',{chapterId:'ch02',status:'pending'})],continuation:null});
 }});
 f.$('listen-chapter').click();await playing(f);await eventually(()=>[...f.timers.values()].some(timer=>timer.ms===750));
 const media=f.media,source=media.src;media.currentTime=12.5;await f.$('audio-toggle').onclick();
 const resumed=f.$('audio-toggle').onclick();cancellation.reject(Error('Synthetic cancellation unavailable'));await resumed;
 assert.equal(media.paused,false);assert.equal(f.counts.play,2);
 assert.equal(media.src,source);assert.equal(media.currentTime,12.5);
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.nextPreparationFailed'));
 assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,2,'no cloud preparation after cancellation failed');
 assert.equal([...f.timers.values()].some(timer=>timer.ms===750),false);
});

test('a failed lookahead preserves current playback and explicitly retries its original request at the waiting position',async t=>{
 let successors=0;const {f}=await editionFixture(t,{request:(url,options)=>url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02'&&++successors===1?Response.json({error:'Temporary fixture failure'},{status:503}):undefined});
 f.$('listen-chapter').click();await playing(f);assert.equal(f.media.paused,false);assert.equal(f.counts.play,1);
 f.media.onended();await flush();f.media.onended();await flush();assert.equal(f.media.paused,true);
 f.$('audio-toggle').click();await flush();assert.equal(f.counts.play,3);assert.equal(f.media.paused,false);
 const requests=f.calls.filter(c=>c.url===base+'/prepare').map(c=>JSON.parse(c.options.body));assert.equal(requests[1].idempotencyKey,requests[2].idempotencyKey);assert.equal(successors,2);
});

test('a lookahead failure while cached audio plays reports only upcoming audio and preserves pause and resume',async t=>{
 const gate=deferred();let successors=0;const {f}=await editionFixture(t,{request:(url,options)=>url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02'&&++successors===1?gate.promise:undefined});
 f.$('listen-chapter').click();await playing(f);f.media.currentTime=17.6;const source=f.media.src;
 gate.resolve(Response.json({error:'Temporary successor failure'},{status:503}));await flush();
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.nextPreparationFailed'));
 assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17.6);assert.equal(f.media.paused,false);assert.equal(f.counts.play,1);
 assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));
 for(const language of ['ja','zh-Hant','zh-Hans','en']){await locale.requestUiRoute(language);assert.equal(f.$('audio-player-status').textContent,locale.t('audio.nextPreparationFailed'));}
 assert.equal(successors,1,'a status update or locale change never retries preparation');
 await f.$('audio-toggle').onclick();assert.equal(f.media.paused,true);assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17.6);
 assert.equal(f.$('audio-player-status').textContent,locale.t('audio.nextPreparationFailed'));
 await f.$('audio-toggle').onclick();assert.equal(f.media.paused,false);assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17.6);assert.equal(f.counts.play,2);
 assert.equal(f.calls.filter(call=>call.url===base+'/e/clips/c1').length,1,'resume uses the existing cached clip');
 assert.equal(f.calls.some(call=>call.url.endsWith('/sessions')),false,'never changes the selected speech provider');
});

test('a failed first standard window with no usable media retains the failure message and explicit retry',async t=>{
 let attempts=0;const {f}=await editionFixture(t,{continuation:null,request:url=>url===base+'/prepare'&&++attempts===1?Response.json({error:'Temporary initial failure'},{status:503}):undefined});
 f.$('listen-chapter').click();await failed(f);
 assert.equal(f.counts.play,0);assert.equal(f.media.getAttribute('src'),null);assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.play'));
 f.$('audio-toggle').click();await playing(f);assert.equal(attempts,2);
 const requests=f.calls.filter(call=>call.url===base+'/prepare').map(call=>JSON.parse(call.options.body));assert.equal(requests[0].idempotencyKey,requests[1].idempotencyKey);
});

test('resuming cached audio keeps a renewed successor failure visible while sound resumes',async t=>{
 const gate=deferred();let successors=0;const {f}=await editionFixture(t,{request:(url,options)=>{
  if(url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02')return ++successors===1?gate.promise:Response.json({error:'Still unavailable'},{status:503});
 }});
 f.$('listen-chapter').click();await playing(f);gate.resolve(Response.json({error:'Unavailable'},{status:503}));await flush();
 f.media.currentTime=17.6;const source=f.media.src;await f.$('audio-toggle').onclick();assert.equal(f.media.paused,true);
 await f.$('audio-toggle').onclick();assert.equal(f.media.paused,false);assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17.6);
 await eventually(()=>f.$('audio-player-status').textContent===locale.t('audio.nextPreparationFailed'));assert.equal(successors,2);
});

test('cached playback resumes while renewed upcoming narration is still pending',async t=>{
 const initial=deferred(),pending=deferred();t.after(()=>{initial.resolve(Response.json({error:'Synthetic first work closed'},{status:503}));pending.resolve(Response.json({error:'Synthetic pending work closed'},{status:503}));});
 let successors=0;const {f}=await editionFixture(t,{request:(url,options)=>{
  if(url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02')return ++successors===1?initial.promise:pending.promise;
 }});
 f.$('listen-chapter').click();await playing(f);await eventually(()=>successors===1);
 initial.resolve(Response.json({error:'Temporary successor failure'},{status:503}));
 await eventually(()=>f.$('audio-player-status').textContent===locale.t('audio.nextPreparationFailed'));
 const source=f.media.src;f.media.currentTime=17.6;
 await f.$('audio-toggle').onclick();assert.equal(f.media.paused,true);
 const resumed=f.$('audio-toggle').onclick();
 await eventually(()=>successors===2);
 await playing(f);await resumed;
 assert.equal(f.counts.play,2);assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17.6);
 assert.equal(f.calls.filter(call=>call.url===base+'/e/clips/c1').length,1,'cached resume does not download the current clip again');
 assert.equal(f.calls.some(call=>call.url.endsWith('/sessions')),false,'the selected speech provider is preserved');
 pending.resolve(Response.json({error:'Successor is still unavailable'},{status:503}));
 await eventually(()=>f.$('audio-player-status').textContent===locale.t('audio.nextPreparationFailed'));
 assert.equal(f.media.paused,false);assert.equal(f.counts.play,2);assert.equal(f.media.src,source);assert.equal(f.media.currentTime,17.6);
 await f.$('audio-toggle').onclick();assert.equal(f.media.paused,true);
});

for(const newerState of ['pending','ready'])test('an old upcoming failure cannot replace a newer '+newerState+' resume',async t=>{
 const first=deferred(),old=deferred(),newer=deferred();
 const failed=()=>({ok:false,status:503,json:async()=>({error:'Synthetic upcoming failure'})});
 t.after(()=>{for(const gate of [first,old,newer])gate.resolve(failed());});
 let successors=0;const {f}=await editionFixture(t,{request:(url,options)=>{
  if(url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02')return [first,old,newer][successors++].promise;
 }});
 f.$('listen-chapter').click();await playing(f);await eventually(()=>successors===1);
 first.resolve(failed());await eventually(()=>f.$('audio-player-status').textContent===locale.t('audio.nextPreparationFailed'));
 await f.$('audio-toggle').onclick();await f.$('audio-toggle').onclick();await eventually(()=>successors===2);
 await f.$('audio-toggle').onclick();await f.$('audio-toggle').onclick();await eventually(()=>successors===3);
 const source=f.media.src;const ready=()=>({ok:true,json:async()=>({id:'newer-ready',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'ready',clips:[clip('c3','p3','Next chapter.',{chapterId:'ch02'})],continuation:null})});
 if(newerState==='ready'){newer.resolve(ready());await eventually(()=>f.calls.some(call=>call.url===base+'/e/clips/c3'));}
 old.resolve(failed());
 // This rejection uses only settled JavaScript promises, without native digest or I/O.
 await flushBoundary();
 assert.equal(f.$('audio-player-status').textContent,'','a superseded failure must not be published');
 assert.equal(f.media.paused,false);assert.equal(f.media.src,source);assert.equal(f.counts.play,3);
 if(newerState==='pending'){newer.resolve(ready());await eventually(()=>f.calls.some(call=>call.url===base+'/e/clips/c3'));}
 assert.equal(successors,3,'no duplicate retry was launched by stale completion');
});

test('canonical clip questions cite the real passage without treating plain text offsets as raw source offsets',async t=>{
 const {f}=await editionFixture(t,{continuation:null,clips:[{...clip('offset','p1','**First** paragraph.'),text:'paragraph.\n',start:6,end:17}]});
 f.book.source={format:'md'};f.book.sections[0].paragraphs[0].original='**First** paragraph.';let question;f.document.addEventListener('reader:audio-question',event=>question=event.detail);
 f.$('listen-chapter').click();await flush();f.$('audio-ask').click();await flush();
 assert.ok(question);assert.ok(question.draft.includes('p1：**First** paragraph.'),'whole real source anchor, not a fake raw slice');
});

test('automatic first-chapter consent is account scoped, initially off, and does not generate audio by itself',async t=>{
 const calls=[];const {f}=await editionFixture(t,{request:(url,options)=>{if(url==='/api/account/book-audio-preferences'){calls.push(options);return Response.json({autoPrepareFirstChapter:options.method==='POST'?JSON.parse(options.body).autoPrepareFirstChapter:false});}}});
 f.$('open-voice-settings').click();await flush();
 const field=f.$('audio-dialog').querySelector('[data-book-audio-consent]');assert.ok(field);assert.equal(field.checked,false);assert.equal(field.disabled,false);
 field.checked=true;await field.onchange();await flush();assert.equal(field.checked,true);
 assert.equal(calls.length,2);assert.equal(calls[1].method,'POST');assert.deepEqual(JSON.parse(calls[1].body),{autoPrepareFirstChapter:true});
 assert.equal(f.calls.some(c=>c.url===base+'/prepare'),false);
});

test('a translation into English remains labeled as its translation layer',async t=>{
 const text='Existing English translation.';const {f}=await editionFixture(t,{continuation:null,clips:[clip('ct','p1',text)]});
 f.book.translationTargetLanguage='en';f.book.sections[0].paragraphs[0].translationsByLanguage={en:{literal:{text,targetLanguage:'en',sourceVersion:f.book.contentVersion}}};
 f.reader.getState=()=>({chapterId:'ch01',mode:'zh',variant:'literal',targetLanguage:'en'});
 f.$('listen-chapter').click();await playing(f);assert.equal(f.$('audio-now-title').textContent,'真实章名');assert.ok(f.$('audio-now-meta').textContent.startsWith(locale.t('audio.literalName')));
});

test('the book target language is sent even when the reader state has no language override',async t=>{
 const text='保存済みの直訳';const {f}=await editionFixture(t,{continuation:null,clips:[{...clip('ct','p1',text),text,end:text.length}]});
 f.book.targetLanguage='ja';f.book.sections[0].paragraphs[0].translationsByLanguage={ja:{literal:{text,targetLanguage:'ja',sourceVersion:f.book.contentVersion}}};
 f.reader.getState=()=>({chapterId:'ch01',mode:'zh',variant:'literal'});f.$('listen-chapter').click();await playing(f);
 assert.equal(JSON.parse(f.calls.find(c=>c.url===base+'/prepare').options.body).targetLanguage,'ja');
});

test('a successor cannot switch to another edition after preparation began',async t=>{
 const {f}=await editionFixture(t,{request:(url,options)=>url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch02'?Response.json({id:'changed-job',editionId:'changed-edition',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'ready',clips:[clip('c3','p3','Next chapter.',{chapterId:'ch02'})],continuation:null}):undefined});
 f.$('listen-chapter').click();await playing(f);await flush();
 assert.equal(f.calls.some(c=>c.url===base+'/changed-edition/clips/c3'),false);
});

test('manual navigation cancels lookahead even immediately after an automatic follow jump',async t=>{
 const gate=deferred();let prepares=0;const {f}=await editionFixture(t,{request:url=>url.endsWith('/preferences')?Response.json({narrator:'Puck',speed:1,follow:true}):url===base+'/prepare'&&++prepares===2?gate.promise:undefined});
 f.reader.goToPassage=async()=>f.document.dispatchEvent(new Event('reader:jump'));
 f.$('listen-chapter').click();await playing(f);assert.equal(f.media.paused,false,'automatic follow jump preserves playback');
 f.document.dispatchEvent(new Event('reader:jump'));await flush();assert.equal(f.media.paused,true,'a separate navigation invalidates the owned job');
 gate.resolve(Response.json({id:'late',editionId:'e',bookId:'synthetic-book',contentVersion:f.book.contentVersion,status:'generating',clips:[],continuation:null}));await flush();
 assert.ok(f.calls.some(c=>c.url===base+'/jobs/late/cancel'));
});

test('the independent saved-book provider remains selectable when legacy realtime speech is unavailable',async t=>{
 const {f}=await editionFixture(t,{request:url=>url.endsWith('/capabilities')?Response.json({local:true,speechAvailable:false,bookAudio:{available:true,model:'eleven_v4',voice:'standard'},voices:[]}):undefined});
 f.$('open-voice-settings').click();await flush();const narrator=f.$('audio-dialog').querySelector('select');
 assert.equal(narrator.value,'book-standard');assert.equal(narrator.disabled,false);
 const preview=[...f.$('audio-dialog').querySelectorAll('button')].find(button=>button.textContent===locale.t('audio.preview'));assert.ok(preview);assert.equal(preview.hidden,true);assert.equal(preview.disabled,true);
});

test('an unknown provider result stops lookahead and explicit recovery only checks the existing job',async t=>{
 const {f}=await editionFixture(t,{status:'unknown',clips:[clip('c1','p1','First paragraph.',{status:'unknown'})]});
 f.$('listen-chapter').click();await flush();assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,1);assert.equal(f.counts.play,0);
 f.$('audio-toggle').click();await flush();assert.equal(f.calls.filter(c=>c.url===base+'/prepare').length,1);assert.ok(f.calls.some(c=>c.url===base+'/jobs/j1'));
});

test('starting a new short reading window resets the previous edition clip cursor',async t=>{
 let starts=0;const {f}=await editionFixture(t,{request:(url,options)=>url===base+'/prepare'&&JSON.parse(options.body).chapterId==='ch01'&&++starts===2?Response.json({id:'fresh',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'ready',clips:[clip('c1','p1','First paragraph.')],continuation:null}):undefined});
 f.$('listen-chapter').click();await playing(f);f.media.onended();await flush();f.media.onended();await flush();assert.equal(f.$('audio-quote').textContent,'Next chapter.');assert.doesNotMatch(f.$('audio-now-meta').textContent,/3 \/ 3/);
 f.$('audio-close').click();await flush();const prior=f.counts.play;f.$('listen-chapter').click();await flush();
 assert.equal(f.counts.play,prior+1);assert.equal(f.media.paused,false);assert.equal(f.$('audio-quote').textContent,'First paragraph.');
});

test('the standard voice setting has no preview action that starts continuous chapter preparation',async t=>{
 const {f}=await editionFixture(t);f.$('open-voice-settings').click();await flush();
 const preview=[...f.$('audio-dialog').querySelectorAll('button')].find(button=>button.textContent===locale.t('audio.preview'));
 assert.ok(!preview||preview.hidden||preview.disabled);preview?.click();await flush();assert.equal(f.calls.some(c=>c.url===base+'/prepare'),false);
});

test('standard reading stores an account/source/edition-bound exact clip position',async t=>{
 const {f}=await editionFixture(t);f.$('listen-chapter').click();await playing(f);f.media.onended();await flush();
 f.media.currentTime=12.25;f.media.dispatchEvent(new Event('timeupdate'));await flush();
 const saved=JSON.parse(f.storage.get('marginalia-audio-position-v1'));
 assert.equal(saved.kind,'book-edition');assert.equal(saved.ownerId,'owner-a');assert.equal(saved.bookId,'synthetic-book');assert.equal(saved.contentVersion,f.book.contentVersion);assert.equal(saved.editionId,'e');assert.equal(saved.variant,'original');assert.equal(saved.clip.id,'c2');assert.equal(saved.seconds,12.25);
});

const resumeMarker=(overrides={})=>({kind:'book-edition',sessionId:'edition:e',ownerId:'owner-a',bookId:'synthetic-book',contentVersion:'a'.repeat(64),editionId:'e',variant:'original',targetLanguage:null,clip:{id:'c2',chapterId:'ch01',passageId:'p2',start:0,end:17,sourceHash:hash('Second paragraph.'),textRepresentation:'native-plain-v1'},clipIds:['c2','c3'],seconds:12.25,continuation:null,...overrides});
const savedManifest=()=>({id:'e',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),variant:'original',targetLanguage:null,status:'ready',clips:[clip('c1','p1','First paragraph.'),clip('c2','p2','Second paragraph.'),clip('c3','p3','Next chapter.',{chapterId:'ch02'})]});

test('re-entry restores an existing exact clip/time from its manifest without generation or automatic playback',async t=>{
 const {f}=await editionFixture(t,{markers:{'marginalia-audio-position-v1':JSON.stringify(resumeMarker())},request:url=>url===base+'/e'?Response.json(savedManifest()):undefined});await flush();
 assert.ok(f.calls.some(c=>c.url===base+'/e'));assert.equal(f.calls.some(c=>c.url===base+'/prepare'),false);assert.equal(f.calls.some(c=>c.url.startsWith('/api/audio/sessions/edition')),false);assert.equal(f.calls.some(c=>c.url.includes('/clips/')),false);assert.equal(f.counts.play,0);
 f.$('audio-toggle').click();await playing(f);f.media.onloadedmetadata();assert.equal(f.media.currentTime,12.25);assert.equal(f.calls.some(c=>c.url===base+'/prepare'),false);assert.ok(f.calls.some(c=>c.url===base+'/e/clips/c2'));
});

for(const [name,changes]of [['owner',{ownerId:'another-owner'}],['book',{bookId:'another-book'}],['source',{contentVersion:'b'.repeat(64)}],['layer',{variant:'literal',targetLanguage:null}]])test('restoration rejects an invalid '+name+' binding before requesting edition assets',async t=>{
 const {f}=await editionFixture(t,{markers:{'marginalia-audio-position-v1':JSON.stringify(resumeMarker(changes))}});await flush();assert.equal(f.calls.some(c=>c.url.startsWith(base)),false);assert.equal(f.calls.some(c=>c.url.startsWith('/api/audio/sessions/edition')),false);assert.equal(f.counts.play,0);
});

test('restoration refuses a changed clip anchor even when the edition identifier matches',async t=>{
 const {f}=await editionFixture(t,{markers:{'marginalia-audio-position-v1':JSON.stringify(resumeMarker({clip:{...resumeMarker().clip,start:1}}))},request:url=>url===base+'/e'?Response.json(savedManifest()):undefined});await flush();
 assert.equal(f.calls.some(c=>c.url===base+'/e'),true);assert.equal(f.calls.some(c=>c.url.includes('/clips/')),false);assert.equal(f.counts.play,0);
});

test('played blobs are evicted behind the bounded playback queue and a backward seek only refetches stored bytes',async()=>{
 const rows=Array.from({length:20},(_,i)=>({...clip('c'+i,'p'+i,'Text '+i),editionId:'e'})),downloads=new Map();let snapshot;
 const queue=createBookAudioPlayback({bookId:'synthetic-book',input:{contentVersion:'a'.repeat(64),chapterId:'ch01',variant:'original',scope:'window',from:{passageId:'p0',start:0}},onUpdate:value=>snapshot=value,fetch:async url=>{if(url.endsWith('/prepare'))return Response.json({id:'j1',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'ready',clips:rows,continuation:null});const id=url.split('/').at(-1);downloads.set(id,(downloads.get(id)||0)+1);return new Response(new Blob(['unit media'],{type:'audio/mpeg'}));}});
 try{await queue.start();for(let i=0;i<=12;i++){queue.update(i,0,30,1);await queue.getBlob(snapshot.clips[i]);}await flush();const behind=downloads.get('c0');const recent=downloads.get('c11');await queue.getBlob(snapshot.clips[11]);assert.equal(downloads.get('c11'),recent);await queue.getBlob(snapshot.clips[0]);assert.equal(downloads.get('c0'),behind+1);}
 finally{queue.dispose();}
});

test('closing standard playback checkpoints the current media time before disposing its queue',async t=>{
 const {f}=await editionFixture(t);f.$('listen-chapter').click();await playing(f);f.media.currentTime=17.5;f.$('audio-close').click();await flush();
 assert.equal(JSON.parse(f.storage.get('marginalia-audio-position-v1')).seconds,17.5);
});

test('eviction does not replace an in-flight clip promise after the playback cursor advances',async()=>{
 const rows=Array.from({length:20},(_,i)=>({...clip('c'+i,'p'+i,'Text '+i),editionId:'e'})),gate=deferred(),downloads=new Map();let snapshot;
 const queue=createBookAudioPlayback({bookId:'synthetic-book',input:{contentVersion:'a'.repeat(64),chapterId:'ch01',variant:'original',scope:'window',from:{passageId:'p0',start:0}},onUpdate:value=>snapshot=value,fetch:async url=>{if(url.endsWith('/prepare'))return Response.json({id:'j1',editionId:'e',bookId:'synthetic-book',contentVersion:'a'.repeat(64),status:'ready',clips:rows,continuation:null});const id=url.split('/').at(-1);downloads.set(id,(downloads.get(id)||0)+1);if(id==='c0')return gate.promise;return new Response(new Blob(['unit media'],{type:'audio/mpeg'}));}});
 try{await queue.start();await eventually(()=>downloads.get('c0')===1);const current=queue.getBlob(snapshot.clips[0]);queue.update(12,0,30,1);const same=queue.getBlob(snapshot.clips[0]);await flush();assert.equal(downloads.get('c0'),1);gate.resolve(new Response(new Blob(['unit media'],{type:'audio/mpeg'})));await Promise.all([current,same]);assert.equal(downloads.get('c0'),1);}
 finally{queue.dispose();}
});

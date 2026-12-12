import test from 'node:test';
import assert from 'node:assert/strict';
import {audioBoundaryFixture,flush,locale} from './audio-boundary-fixture.mjs';

const session={id:'saved',chapterId:'ch01',contentVersion:'a'.repeat(64),mode:'selection',language:'en',status:'ready',clips:[{id:'c1',passageId:'p1',text:'First paragraph.',voice:'Puck',status:'ready'}]};
async function restored(t, saved=session){
 const f=await audioBoundaryFixture({markers:{'marginalia-audio-position-v1':JSON.stringify({sessionId:'saved',clipIndex:0,seconds:17})},request:url=>url.endsWith('/sessions/saved')?Response.json(saved):url.includes('/clips/')?new Response(new Blob(['unit media'])):undefined});
 t.after(()=>f.close());await flush();return f;
}
test('restored audio has a stable chapter identity and no fictitious clock or queue fraction',async t=>{
 const f=await restored(t);
 assert.equal(f.counts.play,0);assert.equal(f.media.getAttribute('src'),null);
 assert.equal(f.$('audio-now-title').textContent,'真实章名');
 assert.equal(f.$('audio-player').dataset.expanded,'false');
 assert.equal(f.$('audio-player-line')?.hidden,true);
 assert.doesNotMatch(f.$('audio-now-meta').textContent,/1\s*\/\s*1|正在读|Reading/);
 assert.equal(f.$('audio-immersive-toggle').hidden,true);
});
test('collapse keeps the same output, while explicit end stops it and saves progress',async t=>{
 const f=await restored(t);f.$('audio-toggle').click();await flush();f.media.dispatchEvent(new Event('playing'));
 f.media.currentTime=23;const source=f.media.src,calls=f.calls.length;
 f.$('audio-expand').click();f.$('audio-collapse').click();
 assert.equal(f.media.src,source);assert.equal(f.media.paused,false);assert.equal(f.calls.length,calls);
 assert.equal(f.$('audio-immersive-toggle').hidden,false);
 f.$('audio-immersive-toggle').click();assert.equal(f.media.paused,true);
 f.$('audio-close').click();await flush();assert.equal(f.$('audio-player').hidden,true);
 assert.equal(JSON.parse(f.storage.get('marginalia-audio-position-v1')).seconds,23);
});
test('actual output and buffering have separate labels; time belongs only to a loaded clip',async t=>{
 const f=await restored(t);f.$('audio-toggle').click();await flush();f.media.dispatchEvent(new Event('playing'));
 assert.equal(f.$('audio-state').textContent,locale.t('audio.controls.playing'));
 f.media.dispatchEvent(new Event('waiting'));assert.equal(f.$('audio-state').textContent,locale.t('audio.controls.buffering'));
 f.$('audio-expand').click();
 const speed=f.$('audio-speed');speed.value='1';speed.onchange({target:speed});
 f.media.duration=120;f.media.currentTime=30;f.media.dispatchEvent(new Event('timeupdate'));
 const clock=f.$('audio-clock');
 assert.equal(clock.tagName,'BUTTON');
 assert.equal(clock.textContent,locale.t('audio.clipTimePosition',{current:'0:30',total:'2:00'}));
 assert.equal(f.$('audio-player-line').hidden,false);
 clock.click();
 assert.equal(clock.textContent,locale.t('audio.clipTimeRemaining',{remaining:'1:30'}));
 speed.value='1.5';speed.onchange({target:speed});
 assert.equal(clock.textContent,locale.t('audio.clipTimeRemaining',{remaining:'1:00'}));
 clock.click();
 assert.equal(clock.textContent,locale.t('audio.clipTimePosition',{current:'0:30',total:'2:00'}));
 assert.equal(f.media.currentTime,30);assert.equal(f.media.paused,false);
 f.media.duration=NaN;f.media.dispatchEvent(new Event('durationchange'));assert.equal(f.$('audio-player-line').hidden,true);
});
test('return to the actual spoken passage preserves playback and collapses controls',async t=>{
 const f=await restored(t);let jumped;
 f.reader.goToPassage=async id=>{jumped=id;f.document.dispatchEvent(new Event('reader:jump'));};
 f.$('audio-toggle').click();await flush();f.$('audio-expand').click();const source=f.media.src;
 f.$('audio-source').click();await flush();
 assert.equal(jumped,'p1');assert.equal(f.media.src,source);assert.equal(f.media.paused,false);assert.equal(f.$('audio-player').dataset.expanded,'false');
});
test('the expanded player offers a question beside the spoken passage return',async t=>{
 const f=await restored(t),questions=[];
 f.document.addEventListener('reader:audio-question',event=>questions.push(event.detail));
 f.$('audio-toggle').click();await flush();f.$('audio-expand').click();
 const source=f.media.src;f.media.currentTime=23;
 assert.equal(f.$('audio-ask').parentElement,f.$('audio-passage-actions'));
 assert.equal(f.$('audio-source').parentElement,f.$('audio-passage-actions'));
 assert.equal(f.$('audio-more').open,false);
 f.$('audio-ask').click();await flush();
 assert.equal(f.$('audio-player').dataset.expanded,'false');
 assert.equal(f.$('audio-details').hidden,true);
 assert.equal(f.$('audio-player-status').textContent,'');
 assert.equal(f.media.paused,true);
 assert.equal(f.media.src,source);
 assert.equal(f.media.currentTime,23);
 assert.equal(questions[0]?.passageId,'p1');
 assert.equal(questions[0].focusOnClose(),true);
 assert.equal(f.document.activeElement,f.$('audio-toggle'));
 f.$('audio-close').click();await flush();
 assert.equal(questions[0].focusOnClose(),false);
});
test('voice preferences never claim to replace current output or trigger an audition',async t=>{
 const f=await restored(t);f.$('open-voice-settings').click();await flush();
 const dialog=f.$('audio-dialog'),before=f.calls.filter(c=>/sessions$|prepare/.test(c.url)).length;
 assert.ok(dialog.textContent.includes(locale.t('audio.controls.nextVoice')));
 const preview=[...dialog.querySelectorAll('button')].find(b=>b.textContent===locale.t('audio.preview'));
 assert.equal(preview.hidden,true);
 const identity=f.$('audio-now-meta').textContent,select=dialog.querySelector('select');select.onchange();await flush();
 assert.equal(f.calls.filter(c=>/sessions$|prepare/.test(c.url)).length,before);
 assert.equal(f.$('audio-now-meta').textContent,identity);
});
test('a more menu survives media ticks and waiting output can be paused without creating another session',async t=>{
 const f=await restored(t);f.$('audio-toggle').click();await flush();f.media.dispatchEvent(new Event('playing'));f.$('audio-expand').click();
 f.$('audio-more').open=true;f.media.dispatchEvent(new Event('timeupdate'));assert.equal(f.$('audio-more').open,true);
 f.media.dispatchEvent(new Event('waiting'));const before=f.calls.filter(c=>/sessions$|prepare/.test(c.url)).length;
 f.$('audio-immersive-toggle').click();await flush();assert.equal(f.media.paused,true);
 assert.equal(f.calls.filter(c=>/sessions$|prepare/.test(c.url)).length,before);
});
test('ending a silent restore preserves the saved seconds before any media was loaded',async t=>{
 const f=await restored(t);f.$('audio-close').click();await flush();assert.equal(JSON.parse(f.storage.get('marginalia-audio-position-v1')).seconds,17);
});
test('media ticks preserve quote text nodes and do not republish the same live status',async t=>{
 const f=await restored(t);f.$('audio-toggle').click();await flush();f.media.dispatchEvent(new Event('playing'));
 const quote=f.$('audio-quote').childNodes[0],status=f.$('audio-state').childNodes[0];
 f.media.dispatchEvent(new Event('timeupdate'));assert.equal(f.$('audio-quote').childNodes[0]===quote,true);assert.equal(f.$('audio-state').childNodes[0]===status,true);
});
test('large transcript shows the exact clip without seeking, playing, or resetting its scroll on media ticks',async t=>{
 const text='a'.repeat(219)+'🐇 and the words at the end.';
 const f=await restored(t,{...session,clips:[{...session.clips[0],text},{...session.clips[0],id:'c2',text:'The next clip.'}]});
 f.$('audio-toggle').click();await flush();
 f.$('audio-toggle').click();f.media.currentTime=17;f.$('audio-expand').click();
 const quote=f.$('audio-quote'),toggle=f.$('audio-transcript'),source=f.media.src,calls=f.calls.length;
 assert.equal(quote.textContent,'a'.repeat(219)+'…');
 assert.equal(quote.getAttribute('lang'),'en');
 assert.equal(toggle.getAttribute('aria-pressed'),'false');
 toggle.click();
 assert.equal(quote.textContent,text);
 assert.equal(toggle.getAttribute('aria-pressed'),'true');
 assert.equal(quote.tabIndex,0);
 assert.equal(f.media.src,source);assert.equal(f.media.paused,true);assert.equal(f.media.currentTime,17);
 assert.equal(f.calls.length,calls);
 quote.scrollTop=30;
 f.media.dispatchEvent(new Event('loadedmetadata'));
 assert.equal(quote.scrollTop,30);
 f.$('audio-next').click();await flush();
 assert.equal(quote.textContent,'The next clip.');
 assert.equal(quote.scrollTop,0);
 assert.equal(toggle.getAttribute('aria-pressed'),'true');
 toggle.click();
 assert.equal(toggle.getAttribute('aria-pressed'),'false');
});
test('the transcript announces the book language for original reading clips',async t=>{
 const f=await restored(t,{...session,clips:[{...session.clips[0],language:'en',text:'河岸边的原文。'},{...session.clips[0],id:'c2',language:'zh',text:'一段译文。'}]});
 f.book.sourceLanguage='zh';
 f.$('audio-toggle').click();await flush();
 assert.equal(f.$('audio-quote').getAttribute('lang'),'zh-Hans');
 f.book.sourceLanguage='ja';
 f.$('audio-expand').click();
 f.media.dispatchEvent(new Event('loadedmetadata'));
 assert.equal(f.$('audio-quote').getAttribute('lang'),'ja');
 f.$('audio-next').click();await flush();
 assert.equal(f.$('audio-quote').getAttribute('lang'),'zh');
});

test('a rejected browser play command is a known output failure with a retry action',async t=>{
 const f=await restored(t);f.media.play=()=>Promise.reject(Error('blocked'));f.$('audio-toggle').click();await flush();
 assert.equal(f.$('audio-state').textContent,locale.t('audio.controls.failed'));assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.play'));
});
test('unknown restored audio stays fenced after end and reopening, including direct chapter entry',async t=>{
 const f=await audioBoundaryFixture({markers:{'marginalia-audio-position-v1':JSON.stringify({sessionId:'unknown'})},request:url=>url.endsWith('/sessions/unknown')?Response.json({...session,id:'unknown',status:'unknown',clips:[{...session.clips[0],status:'unknown'}]}):undefined});t.after(()=>f.close());await flush();
 assert.equal(f.$('audio-state').textContent,locale.t('audio.controls.unknown'));assert.equal(f.$('audio-next').disabled,true);
 f.$('audio-close').click();await flush();f.$('listen-options').click();await flush();assert.equal(f.$('audio-dialog-title').textContent,locale.t('audio.controls.unknown'));
 f.$('listen-chapter').click();await flush();assert.equal(f.calls.some(c=>c.options.method==='POST'&&/prepare|sessions$/.test(c.url)),false);
});
test('next-time voice preferences cannot change a continuous legacy session at its next batch',async t=>{
 let batch=0,created=0;const voices=[];
 const f=await audioBoundaryFixture({request:(url,options)=>{
  if(url.endsWith('/capabilities'))return Response.json({local:true,speechAvailable:true,voices:[{id:'Puck',label:'Puck'},{id:'Kore',label:'Kore'}]});
  if(url.endsWith('/prepare/narration'))return Response.json({input:{...JSON.parse(options.body),parts:[{passageId:batch?'p2':'p1',start:0,end:5}]},continuation:batch++?null:{passageId:'p2',start:0}});
  if(url.endsWith('/sessions')){voices.push(JSON.parse(options.body).voice);return Response.json({...session,id:'s'+ ++created});}
  if(/\/sessions\/s\d$/.test(url))return Response.json({...session,id:url.split('/').at(-1)});
  if(url.includes('/clips/'))return new Response(new Blob(['media']));
 }});t.after(()=>f.close());await flush();f.$('listen-chapter').click();await flush();assert.equal(f.media.paused,false);
 f.$('open-voice-settings').click();await flush();const select=f.$('audio-dialog').querySelector('select');select.value='Kore';select.onchange();f.$('audio-dialog').close();f.media.onended();await flush();assert.deepEqual(voices,['Puck','Puck']);
});
test('legacy pending media displays preparation and can revoke its play intent without output',async t=>{
 const f=await audioBoundaryFixture({markers:{'marginalia-audio-position-v1':JSON.stringify({sessionId:'pending'})},request:url=>url.endsWith('/sessions/pending')?Response.json({...session,id:'pending',status:'generating',clips:[{...session.clips[0],status:'pending'}]}):undefined});t.after(()=>f.close());await flush();
 f.$('audio-toggle').click();await flush();assert.equal(f.$('audio-state').textContent,locale.t('audio.controls.preparing'));assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.pause'));
 f.$('audio-toggle').click();await flush();assert.equal(f.$('audio-toggle').getAttribute('aria-label'),locale.t('audio.play'));assert.equal(f.counts.play,0);
});

test('the reading tray collapses overlapping audio details without restarting playback or stealing focus',async t=>{
 const f=await restored(t);
 f.$('audio-toggle').click();await flush();f.media.dispatchEvent(new Event('playing'));
 f.media.currentTime=23;
 const player=f.$('audio-player'),panel=f.$('reading-tools-panel'),trigger=f.$('reading-tools-trigger');
 const source=f.media.src,calls=f.calls.length,{play,pause}=f.counts;
 player.getBoundingClientRect=()=>({left:15,right:305,top:115,bottom:504});
 panel.getBoundingClientRect=()=>({left:11,right:307,top:17,bottom:259});
 trigger.getBoundingClientRect=()=>({left:69,right:307,top:268,bottom:320});
 f.$('audio-expand').click();trigger.focus();
 f.$('reading-session').dataset.expanded='true';
 f.document.dispatchEvent(new Event('reader:tools-open'));
 assert.equal(player.dataset.expanded,'false');
 assert.equal(f.$('audio-details').hidden,true);
 assert.equal(f.document.activeElement,trigger);
 assert.equal(f.media.src,source);assert.equal(f.media.currentTime,23);
 assert.equal(f.media.paused,false);assert.equal(f.calls.length,calls);
 assert.equal(f.counts.pause,pause);assert.equal(f.counts.play,play);
});

test('separate tools and audio can coexist until resizing leaves too little space',async t=>{
 const f=await restored(t);
 const player=f.$('audio-player'),panel=f.$('reading-tools-panel'),trigger=f.$('reading-tools-trigger');
 f.$('audio-expand').click();
 player.getBoundingClientRect=()=>({left:15,right:305,top:115,bottom:504});
 panel.getBoundingClientRect=trigger.getBoundingClientRect=()=>({left:780,right:1130,top:17,bottom:320});
 f.$('reading-session').dataset.expanded='true';
 f.document.dispatchEvent(new Event('reader:tools-open'));
 assert.equal(player.dataset.expanded,'true');
 panel.getBoundingClientRect=()=>({left:11,right:307,top:17,bottom:259});
 f.event('resize');
 assert.equal(player.dataset.expanded,'false');
});

test('explicitly reopening audio details asks the tray to yield once, not on playback updates',async t=>{
 const f=await restored(t);
 let handoffs=0;
 f.document.addEventListener('reader:audio-expand',()=>handoffs++);
 f.$('reading-session').dataset.expanded='true';
 f.$('audio-expand').click();f.media.dispatchEvent(new Event('pause'));
 assert.equal(handoffs,1);
 assert.equal(f.$('audio-player').dataset.expanded,'true');
});

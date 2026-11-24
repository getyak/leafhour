import test from 'node:test';
import assert from 'node:assert/strict';
import {createBookAudioProvider,bookAudioDuration} from '../server/book-audio-provider.mjs';
import {pcmWav} from './audio-fixture.mjs';
import {withProviderMeter} from '../server/provider-metering.mjs';
import {withExecutionAuthority} from '../packages/domain/execution-authority.mjs';

function mp3(){const frame=Buffer.alloc(417);frame.set([0xff,0xfb,0x90,0x00]);return Buffer.concat([frame,frame]);}
test('standard narration uses independently configured v4 HTTP TTS and returns measured duration',async()=>{
 let request;const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'fixture-key',READER_NATURAL_ELEVENLABS_MODEL:'eleven_v4_turbo',READER_NATURAL_ELEVENLABS_VOICE:'natural-voice'},fetcher:async(url,options)=>{request={url,options};return new Response(mp3(),{headers:{'content-type':'audio/mpeg','request-id':'receipt-123'}});}});
 const result=await provider.synthesize({text:'a'.repeat(1200),requestId:'stable-request'});assert.equal(request.url,'https://api.elevenlabs.io/v1/text-to-speech/natural-voice?output_format=mp3_44100_128');assert.equal(request.options.headers['xi-api-key'],'fixture-key');assert.deepEqual(JSON.parse(request.options.body),{text:'a'.repeat(1200),model_id:'eleven_v4'});assert.equal(result.generationId,'receipt-123');assert.equal(result.model,'eleven_v4');assert.equal(result.mimeType,'audio/mpeg');assert.ok(Math.abs(result.durationSeconds-2304/44100)<0.000001);assert.equal(provider.model,'eleven_v4');assert.ok(!JSON.stringify(provider).includes('fixture-key'));
});
test('explicit book voice and model create a distinct fingerprint without touching realtime defaults',async()=>{
 const a=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'}}),b=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key',READER_BOOK_AUDIO_MODEL:'eleven_v4_custom',READER_BOOK_AUDIO_VOICE:'other'}});assert.equal(a.voice,'JBFqnCBsd6RMkjVDRZzb');assert.equal(b.model,'eleven_v4_custom');assert.notEqual(a.configFingerprint,b.configFingerprint);await assert.rejects(a.synthesize({text:'a'.repeat(1201)}),e=>e.status===400);
});
test('provider rejection is distinguishable from an unknown network outcome and never leaks response bodies',async()=>{
 const rejected=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'private-key'},fetcher:async()=>new Response('private-key detailed provider body',{status:402})});await assert.rejects(rejected.synthesize({text:'Read this.'}),e=>e.code==='insufficient_credits'&&e.submissionState==='rejected'&&!e.message.includes('private-key'));
 const unknown=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'private-key'},fetcher:async()=>{throw Error('private-key network');}});await assert.rejects(unknown.synthesize({text:'Read this.'}),e=>e.submissionState==='unknown'&&!e.message.includes('private-key'));
});
test('a real quota_exceeded 401 is reported as insufficient credits without exposing provider details',async()=>{
 const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'private-key'},fetcher:async()=>Response.json({detail:{status:'quota_exceeded',message:'private-key account details'}},{status:401})});
 await assert.rejects(provider.synthesize({text:'Read this.'}),e=>e.code==='insufficient_credits'&&e.status===402&&e.submissionState==='rejected'&&!e.message.includes('private-key'));
 const permissions=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'private-key'},fetcher:async()=>Response.json({detail:{status:'missing_permissions',message:'private-key permissions'}},{status:401})});
 await assert.rejects(permissions.synthesize({text:'Read this.'}),e=>e.code==='invalid_credentials'&&!e.message.includes('private-key'));
});
test('truncated or non-audio responses are rejected, and real PCM duration comes from the data chunk',async()=>{
 assert.equal(bookAudioDuration({bytes:pcmWav(),mimeType:'audio/wav'}),0.1);assert.throws(()=>bookAudioDuration({bytes:mp3().subarray(0,500),mimeType:'audio/mpeg'}),e=>e.code==='invalid_audio');
 const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'},fetcher:async()=>new Response('not an mp3',{headers:{'content-type':'audio/mpeg'}})});await assert.rejects(provider.synthesize({text:'Read this.'}),e=>e.code==='invalid_audio'&&e.submissionState==='unknown');
});

test('book generation records dispatch before provider work and a completed receipt afterward',async()=>{
 const rows=[];let called=false;const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'},fetcher:async()=>{called=true;assert.equal(rows[0].status,'unknown');return new Response(mp3(),{headers:{'content-type':'audio/mpeg','request-id':'receipt-abc','character-cost':'12'}});}});
 const result=await withProviderMeter({ownerId:'owner',feature:'book-audio',funding:'sponsored',record:async row=>rows.push(row)},()=>provider.synthesize({text:'A sentence.',requestId:'book-audio:asset-1'}));assert.equal(called,true);assert.deepEqual(rows.map(r=>[r.id,r.status]),[['book-audio:asset-1','unknown'],['book-audio:asset-1','completed']]);assert.equal(result.characterCost,12);
});

test('unavailable metering stops a paid request before dispatch',async()=>{
 let calls=0;const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'},fetcher:async()=>{calls++;return new Response(mp3());}});
 await assert.rejects(withProviderMeter({ownerId:'owner',feature:'book-audio',funding:'sponsored',record:async()=>{throw Error('offline');}},()=>provider.synthesize({text:'A sentence.',requestId:'meter-rejected'})),e=>e.code==='provider_meter_unavailable'&&e.submissionState==='rejected');assert.equal(calls,0);
});

test('reconciliation downloads exactly one matching v4 single-turn history item using GET only',async()=>{
 const calls=[],text='x'.repeat(1200),submittedAt='2026-11-10T01:00:00.000Z',date=Math.floor(Date.parse(submittedAt)/1000),provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'},fetcher:async(url,options)=>{calls.push({url,method:options.method});if(url.includes('/audio'))return new Response(mp3(),{headers:{'content-type':'audio/mpeg'}});const parsed=new URL(url);assert.equal(parsed.searchParams.get('search'),'x'.repeat(80));assert.equal(parsed.searchParams.get('source'),'TTS');assert.equal(parsed.searchParams.get('voice_id'),'JBFqnCBsd6RMkjVDRZzb');assert.equal(Number(parsed.searchParams.get('date_after_unix')),date-10);return Response.json({history:[{history_item_id:'history-one',request_id:'provider-one',text:null,voice_id:null,dialogue:[{text,voice_id:'JBFqnCBsd6RMkjVDRZzb'}],model_id:'eleven_v4',source:'TTS',date_unix:date+12,state:'created',content_type:'audio/mpeg'}],has_more:false});}});
 const result=await provider.reconcile({text,submittedAt,requestId:'original-domain-request'});assert.deepEqual(result.bytes,mp3());assert.equal(result.generationId,'provider-one');assert.equal(result.historyItemId,'history-one');assert.equal(result.model,'eleven_v4');assert.deepEqual(calls.map(c=>c.method),['GET','GET']);assert.equal(calls[1].url,'https://api.elevenlabs.io/v1/history/history-one/audio');
});

test('absent, ambiguous, mismatching or multi-turn provider history never submits TTS or guesses a receipt',async()=>{
 const date=1800000000,text='Exact text.',base={history_item_id:'history-one',request_id:'provider-one',text,voice_id:'JBFqnCBsd6RMkjVDRZzb',model_id:'eleven_v4',source:'TTS',date_unix:date,content_type:'audio/mpeg'};
 for(const history of [[],[base,{...base,history_item_id:'history-two'}],[{...base,voice_id:'other'}],[{...base,model_id:'eleven_v4_turbo'}],[{...base,text:'Different'}],[{...base,source:'STS'}],[{...base,date_unix:date+500}],[{...base,text:null,voice_id:null,dialogue:[{text,voice_id:base.voice_id},{text:'extra',voice_id:base.voice_id}]}]]){
  let calls=0;const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'},fetcher:async(_url,options)=>{calls++;assert.equal(options.method,'GET');return Response.json({history,has_more:false});}});assert.equal(await provider.reconcile({text,submittedAt:new Date(date*1000).toISOString(),requestId:'domain'}),null);assert.equal(calls,1);
 }
});

test('reconciliation requires complete pagination before accepting a unique match and honors a captured provider request ID',async()=>{
 const text='Exact text.',date=1800000000,base={history_item_id:'one',request_id:'server-receipt',text,voice_id:'JBFqnCBsd6RMkjVDRZzb',model_id:'eleven_v4',source:'TTS',date_unix:date,content_type:'audio/mpeg'};let calls=0;
 const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'key'},fetcher:async(url)=>{calls++;if(url.includes('/audio'))return new Response(mp3(),{headers:{'content-type':'audio/mpeg'}});return Response.json(calls===1?{history:[base],has_more:true,last_history_item_id:'one'}:{history:[{...base,history_item_id:'two',request_id:'different-receipt'}],has_more:false});}});
 const result=await provider.reconcile({text,submittedAt:new Date(date*1000).toISOString(),requestId:'domain',providerRequestId:'server-receipt'});assert.equal(result.generationId,'server-receipt');assert.equal(calls,3);
});

test('a known provider request header survives a broken response body for later reconciliation',async()=>{
 const provider=createBookAudioProvider({env:{ELEVENLABS_API_KEY:'secret-key'},fetcher:async()=>new Response('broken audio',{headers:{'content-type':'audio/mpeg','request-id':'known-header'}})});await assert.rejects(provider.synthesize({text:'Read this.'}),e=>e.submissionState==='unknown'&&e.providerRequestId==='known-header');
});

test('Google WaveNet sends the exact text with a configured Vietnamese voice and measured MP3',async()=>{
 const env={READER_BOOK_AUDIO_PROVIDER:'google-wavenet',READER_GOOGLE_TTS_PROJECT:'sample-project',READER_GOOGLE_WAVENET_VOICES:'{"vi":"vi-VN-Wavenet-C"}'};
 const rows=[], requests=[];
 const provider=createBookAudioProvider({env,getGoogleAccessToken:async()=> 'fixture-token',fetcher:async(url,options)=>{
  assert.equal(rows[0].status,'unknown');
  requests.push({url,options});
  return Response.json({audioContent:mp3().toString('base64')});
 }});
 const config=provider.configurationForLanguage('vi-VN');
 assert.equal(config.voice,'vi-VN-Wavenet-C');
 assert.equal(provider.configurationForLanguage('ja').voice,'ja-JP-Wavenet-A');
 assert.equal(provider.configurationForLanguage('xx'),null);
 const text='Trăm năm trong cõi người ta,\nChữ tài chữ mệnh khéo là ghét nhau.';
 const value=await withProviderMeter({ownerId:'owner',feature:'book-audio',funding:'sponsored',record:async row=>rows.push(row)},
  ()=>provider.synthesize({text,language:'vi-VN',configFingerprint:config.configFingerprint,requestId:'google-stable'}));
 assert.equal(requests[0].url,'https://texttospeech.googleapis.com/v1/text:synthesize');
 assert.equal(requests[0].options.headers.Authorization,'Bearer fixture-token');
 assert.equal(requests[0].options.headers['x-goog-user-project'],'sample-project');
 assert.deepEqual(JSON.parse(requests[0].options.body),{input:{text},voice:{languageCode:'vi-VN',name:'vi-VN-Wavenet-C'},audioConfig:{audioEncoding:'MP3'}});
 assert.deepEqual(value.bytes,mp3());
 assert.equal(value.configFingerprint,config.configFingerprint);
 assert.equal(value.providerVoice,config.voice);
 assert.deepEqual(rows.map(row=>row.status),['unknown','completed']);
});

test('WaveNet rejects mismatched language, stale voice configuration and missing ADC before dispatch',async()=>{
 let syntheses=0,tokens=0;
 const env={READER_BOOK_AUDIO_PROVIDER:'google-wavenet',READER_GOOGLE_TTS_PROJECT:'sample-project'};
 const provider=createBookAudioProvider({env,getGoogleAccessToken:async()=>{tokens++;throw Error('secret details');},fetcher:async()=>{syntheses++;}});
 await assert.rejects(provider.synthesize({text:'test',language:'xx'}),e=>e.code==='unsupported_audio_language'&&e.submissionState==='rejected');
 await assert.rejects(provider.synthesize({text:'test',language:'vi',configFingerprint:'old'}),e=>e.code==='configuration_changed'&&e.submissionState==='rejected');
 await assert.rejects(provider.synthesize({text:'test',language:'vi'}),e=>e.code==='invalid_credentials'&&!e.message.includes('secret'));
 assert.equal(tokens,1);assert.equal(syntheses,0);
 assert.throws(()=>createBookAudioProvider({env:{...env,READER_GOOGLE_WAVENET_VOICES:'{"vi":"en-US-Wavenet-F"}'}}),/invalid language/);
});

test('WaveNet checks consent again when an ADC refresh finishes',async()=>{
 let grant=true,requests=0,finishToken,tokenStarted;
 const started=new Promise(resolve=>{tokenStarted=resolve;});
 const provider=createBookAudioProvider({
  env:{READER_BOOK_AUDIO_PROVIDER:'google-wavenet',READER_GOOGLE_TTS_PROJECT:'sample-project'},
  getGoogleAccessToken:()=>new Promise(resolve=>{finishToken=resolve;tokenStarted();}),
  fetcher:async()=>{requests++;return Response.json({audioContent:mp3().toString('base64')});}
 });
 const result=withExecutionAuthority({ownerId:'owner',authorize:async()=>grant},
  ()=>provider.synthesize({text:'Private reading text.',language:'en'}));
 await started;
 grant=false;finishToken('fixture-token');
 await assert.rejects(result,{code:'authority_revoked',submissionState:'rejected'});
 assert.equal(requests,0);
});

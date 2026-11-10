import test from 'node:test';
import assert from 'node:assert/strict';
import {createRemoteProviders} from '../apps/api/remote-providers.mjs';
import {configuredCapabilities} from '../packages/contracts/runtime-config.mjs';

test('book narration is an explicit remote capability with public configuration and no provider key in API',async()=>{
 const env={LEAFHOUR_AGENT_CAPABILITIES:'book-speech',READER_BOOK_AUDIO_MODEL:'eleven_v4',READER_BOOK_AUDIO_VOICE:'voice-test'};
 assert.deepEqual(configuredCapabilities(env),['book-speech']);
 const calls=[];const providers=createRemoteProviders({env,gateway:{generator:type=>async input=>{calls.push({type,input});return {bytes:Buffer.from('audio')};}}});
 assert.equal(providers.bookAudioProvider.available,true);assert.equal(providers.bookAudioProvider.model,'eleven_v4');
 const result=await providers.bookAudioProvider.synthesize({text:'Read this source.',requestId:'job-1'});
 assert.equal(calls[0].type,'book-speech');assert.equal(calls[0].input.text,'Read this source.');assert.equal(result.bytes.toString(),'audio');
 assert.equal(createRemoteProviders({env:{},gateway:{generator:()=>{throw Error('not configured');}}}).bookAudioProvider.available,false);
});

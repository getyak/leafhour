import test from 'node:test';
import assert from 'node:assert/strict';
import {mediaConfiguration} from '../server/media-config.mjs';

const geminiIDs=['Sulafat','Charon','Puck','Kore'];
test('native Gemini choices require the configured Gemini service, independently of other speech providers',()=>{
 for(const env of [{},{QWEN_API_KEY:'synthetic-qwen'},{MINIMAX_API_KEY:'synthetic-minimax'}]){
  const value=mediaConfiguration(env).public;
  assert.deepEqual(value.naturalVoices.filter(v=>v.provider==='gemini'),[]);
 }
 const value=mediaConfiguration({GEMINI_API_KEY:'synthetic-gemini',QWEN_API_KEY:'synthetic-qwen',READER_SPEECH_MODEL:'google/gemini-synthetic-tts'}).public;
 const voices=value.naturalVoices.filter(v=>v.provider==='gemini');
 const withoutGemini=mediaConfiguration({QWEN_API_KEY:'synthetic-qwen'}).public;
 assert.deepEqual(value.naturalVoices.filter(v=>v.provider!=='gemini'),withoutGemini.naturalVoices,'Existing choices and their order must remain exact');
 assert.deepEqual(value.voices,withoutGemini.voices,'The Web voice catalog and its defaults remain exact');
 assert.deepEqual(voices.map(v=>v.id),geminiIDs);
 for(const voice of voices){assert.equal(voice.model,value.speechModel);assert.equal(voice.label,'Gemini · '+voice.id);assert.equal(voice.usesBookAudioEdition,undefined);}
 assert.equal(value.naturalVoices[0].id,'natural-auto');
 assert.equal(value.voices[0].id,'Sulafat');
 assert.equal(new Set(value.voices.map(v=>v.id)).size,value.voices.length,'Gemini must not appear twice in the Web selector');
 assert.ok(!JSON.stringify(value).includes('synthetic-gemini'));
 assert.ok(!JSON.stringify(value).includes('synthetic-qwen'));
});

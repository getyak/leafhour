import {seedSpeechConfiguration,seedSpeechProvider} from './volcengine-seed-tts.mjs';

// Provider voice IDs and endpoints are server configuration, never client casting.
export function naturalSpeechConfiguration(env=process.env,{seedAvailable=!!env.LEAFHOUR_VOLCENGINE_SPEECH_API_KEY?.trim()}={}){
 const seed=env.READER_BOOK_AUDIO_PROVIDER===seedSpeechProvider&&seedAvailable
  ? {available:true,...seedSpeechConfiguration(env)} : {available:false};
 return {
  qwen:{available:!!(env.QWEN_API_KEY||env.DASHSCOPE_API_KEY),model:env.READER_NARRATION_QWEN_MODEL||'qwen3-tts-flash',voice:env.READER_NATURAL_QWEN_VOICE||'Cherry',endpoint:env.QWEN_TTS_ENDPOINT||'https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation'},
  minimax:{available:!!env.MINIMAX_API_KEY,model:env.READER_NARRATION_MINIMAX_MODEL||'speech-2.8-hd',voice:env.READER_NATURAL_MINIMAX_VOICE||'Chinese (Mandarin)_Warm_Bestie',endpoint:env.MINIMAX_API_BASE||'https://api.minimax.io/v1'},
  elevenlabs:{available:!!env.ELEVENLABS_API_KEY,model:env.READER_NATURAL_ELEVENLABS_MODEL||'eleven_v4_turbo',voice:env.READER_NATURAL_ELEVENLABS_VOICE||'JBFqnCBsd6RMkjVDRZzb',endpoint:'wss://api.elevenlabs.io/v1/text-to-dialogue/stream-input'},
  seed
 };
}
// Capability language lists follow the configured provider models. These are
// language codes, not credentials or provider voice identifiers.
// https://platform.minimax.io/docs/api-reference/speech-t2a-http
// https://www.alibabacloud.com/help/en/model-studio/tts-model/
// https://elevenlabs.io/docs/overview/models
const languages = {
 seed:['zh','en'],
 qwen:'zh en fr de it es pt ru ja ko'.split(' '),
 minimax:'zh yue en ar ru es fr pt de tr nl uk vi id ja it ko th pl ro el cs fi hi bg da he ms fa sk sv hr fil hu no sl ca nn ta af'.split(' '),
 elevenlabs:'af am ar hy as ast az be bn bs bg my yue ca ceb hr cs da nl en et fil fi fr ff gl ka de el gu ha he hi hu is id it ja jv kam kn kk ko ky lo lv ln lt lg lb mk ms ml mt zh mi mr mn ne no oc or ps fa pl pt pa ro ru sr sn sd sk sl so ckb es sw sv tg ta te th tr uk ur uz vi cy wo zu'.split(' ')
};
const voiceNames = {
 qwen:{Cherry:'Cherry',Serena:'Serena',Ethan:'Ethan'},
 minimax:{'Chinese (Mandarin)_Warm_Bestie':'Warm Bestie','Chinese (Mandarin)_Gentleman':'Gentleman','Chinese (Mandarin)_News_Anchor':'News Anchor'}
};
export function naturalVoices(env=process.env,options){
 const configuration=naturalSpeechConfiguration(env,options),ids=Object.keys(configuration).filter(k=>configuration[k].available);
 if(!ids.length)return [];
 const supported=provider=>provider==='minimax'&&/^speech-0[12]-/.test(configuration[provider].model)
  ? languages[provider].filter(code=>!['fa','fil','ta'].includes(code)) : languages[provider];
 // Non-Chinese automatic routing uses the first configured provider below.
 // Advertise only that route's language set, rather than the providers' union.
 const automaticProvider=['seed','elevenlabs','qwen','minimax'].find(provider=>configuration[provider].available);
 return [{id:'natural-auto',label:'自然朗读 · 自动选择',provider:'auto',model:'language-routed',languages:supported(automaticProvider)},
  ...ids.map(provider=>({id:'natural-'+provider,label:{qwen:'自然朗读 · Qwen',minimax:'自然朗读 · MiniMax',elevenlabs:'自然朗读 · ElevenLabs',seed:'自然朗读 · 豆包'}[provider],
   provider:configuration[provider].provider||provider,model:configuration[provider].model,voiceName:voiceNames[provider]?.[configuration[provider].voice],languages:supported(provider)}))];
}

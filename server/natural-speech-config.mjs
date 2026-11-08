// Provider voice IDs and endpoints are server configuration, never client casting.
export function naturalSpeechConfiguration(env=process.env){
 return {
  qwen:{available:!!(env.QWEN_API_KEY||env.DASHSCOPE_API_KEY),model:env.READER_NARRATION_QWEN_MODEL||'qwen3-tts-flash',voice:env.READER_NATURAL_QWEN_VOICE||'Cherry',endpoint:env.QWEN_TTS_ENDPOINT||'https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation'},
  minimax:{available:!!env.MINIMAX_API_KEY,model:env.READER_NARRATION_MINIMAX_MODEL||'speech-2.8-hd',voice:env.READER_NATURAL_MINIMAX_VOICE||'Chinese (Mandarin)_Warm_Bestie',endpoint:env.MINIMAX_API_BASE||'https://api.minimax.io/v1'},
  elevenlabs:{available:!!env.ELEVENLABS_API_KEY,model:env.READER_NATURAL_ELEVENLABS_MODEL||'eleven_v4_turbo',voice:env.READER_NATURAL_ELEVENLABS_VOICE||'JBFqnCBsd6RMkjVDRZzb',endpoint:'wss://api.elevenlabs.io/v1/text-to-dialogue/stream-input'}
 };
}
export function naturalVoices(env=process.env){
 const configuration=naturalSpeechConfiguration(env),ids=Object.keys(configuration).filter(k=>configuration[k].available);
 if(!ids.length)return [];
 return [{id:'natural-auto',label:'自然朗读 · 自动选择',provider:'auto',model:'language-routed'},...ids.map(provider=>({id:'natural-'+provider,label:{qwen:'自然朗读 · Qwen',minimax:'自然朗读 · MiniMax',elevenlabs:'自然朗读 · ElevenLabs'}[provider],provider,model:configuration[provider].model}))];
}

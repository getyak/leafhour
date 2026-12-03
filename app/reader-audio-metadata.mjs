// Read-only capabilities/preferences. The eager owner and mounted controller
// share this one promise and the already-created reader API/session instance.
export function readAudioMetadata({readerFetch,readerStorageKey,readerSession,storage,valid}){
 const check=()=>{if(!valid())throw Error('Stale audio metadata');};
 const get=async action=>{check();const response=await readerFetch('/api/audio/'+action);check();const value=await response.json();check();if(!response.ok)throw Error('Audio metadata unavailable');return value;};
 return (async()=>{
  const capabilities=await get('capabilities');check();
  let prefs={narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:true};
  try{prefs={...prefs,...JSON.parse(storage.getItem(readerStorageKey('marginalia-audio-preferences-v1'))||'{}')};}catch{}
  let error=false;if(!readerSession||readerSession.user)try{prefs={...prefs,...await get('preferences')};}catch{check();error=true;}
  check();return {capabilities,prefs,error,sourceVoice:readSourceNarrationVoice({ownerId:readerSession?.user?.id,storage})};
 })().catch(error=>{check();return {capabilities:{speechAvailable:false,dialogueAvailable:false,local:true,voices:[]},prefs:{narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:true},error:true,capabilitiesFailed:true};});
}

// Explicit source narration is account-local and never part of role preferences.
const sourceVoiceNames={'natural-qwen':'Qwen','natural-minimax':'MiniMax','natural-seed':'Seed TTS 3.0'};
export function sourceNarrationPreferenceKey(ownerId){return ownerId?'leafhour-source-narration-voice-v1|'+ownerId:null;}
export function sourceNarrationVoiceName(id){return Object.hasOwn(sourceVoiceNames,id)?sourceVoiceNames[id]:undefined;}
export function readSourceNarrationVoice({ownerId,storage}){
 const key=sourceNarrationPreferenceKey(ownerId);if(!key)return null;
 try{const id=storage.getItem(key);return sourceNarrationVoiceName(id)?id:null;}catch{return null;}
}
export function sourceNarrationVoices({capabilities,book,input}){
 const original=String(book.sourceLanguage||'en').toLowerCase().split(/[-_]/)[0];
 const languages=(input.parts?.length?input.parts:[input]).map(part=>(part.language||input.language||'en')==='en'?original:input.targetLanguage||'zh');
 return (capabilities?.voices||[]).filter(voice=>sourceNarrationVoiceName(voice.id)&&Array.isArray(voice.languages)&&languages.every(language=>voice.languages.includes(language)));
}

// Only exact built-in server identity/text pairs are UI. Customized capability
// prose stays literal even when its voice ID matches a built-in voice.
const builtinVoiceUi={
 Sulafat:{label:'温暖',description:'平静地读，适合长一些的段落'},
 Charon:{label:'清晰',description:'条理清楚，适合讲解'},
 Puck:{label:'轻快',description:'语气轻松，适合对话'},
 Kore:{label:'沉稳',description:'声音坚定，节奏从容'}
};
export function audioVoiceUi(voice,field='label'){
 const value=voice?.[field];
 return (field==='label'||field==='description')&&Object.hasOwn(builtinVoiceUi,voice?.id)&&builtinVoiceUi[voice.id][field]===value
  ?Object.freeze({id:'audio.voice.'+voice.id+'.'+field,params:Object.freeze({})}):value;
}

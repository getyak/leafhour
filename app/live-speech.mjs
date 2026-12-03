const terminal = /[.!?。！？…][\p{Pe}\p{Pf}"'»]*$/u;
const immediate = /[!?。！？][\p{Pe}\p{Pf}"'»]*$/u;
const ambiguousPeriod=/(?:\b(?:Mr|Mrs|Ms|Dr|Prof|St|Jr|Sr|vs|etc)|\b[A-Z]|\d)\.$/i;

export function sentenceSlices(text, language) {
  let segmenter;
  try { segmenter = new Intl.Segmenter(language, {granularity:'sentence'}); }
  catch { segmenter = new Intl.Segmenter(undefined, {granularity:'sentence'}); }
  return Array.from(segmenter.segment(text)).flatMap(({segment,index})=>{
    const value=segment.trim();
    const start=index+segment.length-segment.trimStart().length;
    return value?[{start,end:start+value.length,text:value}]:[];
  });
}

export function localVoice(synthesis, language) {
  const voices=synthesis?.getVoices().filter(voice=>voice.localService===true)||[];
  const tag=language?.toLowerCase(), family=tag?.split('-')[0];
  const matching=voices.filter(voice=>voice.lang.toLowerCase().split('-')[0]===family);
  return matching.find(voice=>voice.lang.toLowerCase()===tag)
    ||matching.find(voice=>voice.default)||matching[0]
    ||((!tag||tag==='und')?(voices.find(voice=>voice.default)||voices[0]):null);
}

export function createLocalSpeech(window, {onStart=()=>{},onPause=()=>{},onEnd=()=>{},onError=()=>{}}={}) {
  const synthesis=window.speechSynthesis;
  let active=null;
  function cancel(){
    if(!active)return;
    active=null;
    synthesis.cancel();
  }
  return {
    get available(){return !!synthesis&&typeof window.SpeechSynthesisUtterance==='function';},
    speak(text, language, metadata){
      cancel();
      const voice=localVoice(synthesis,language);
      if(!voice||typeof window.SpeechSynthesisUtterance!=='function'){onError('voice');return false;}
      try {
        const utterance=new window.SpeechSynthesisUtterance(text);
        utterance.lang=voice.lang;
        utterance.voice=voice;
        active=utterance;
        utterance.onstart=utterance.onresume=()=>{if(active===utterance)onStart(metadata);};
        utterance.onpause=()=>{if(active===utterance)onPause(metadata);};
        utterance.onend=()=>{if(active===utterance){active=null;onEnd(metadata);}};
        utterance.onerror=event=>{if(active===utterance){active=null;onError(event.error);}};
        synthesis.speak(utterance);
      }catch { active=null;onError('unavailable');return false; }
      return true;
    },
    cancel,
  };
}

export function createAnswerSentenceBuffer(){
  let prefix='',offset=0;
  return (text,{complete=false,language}={})=>{
    // Progress frames are cumulative. If a terminal answer changes material
    // already queued, stop that audio and leave the corrected text visible.
    if(!text.startsWith(prefix.slice(0,offset)))return null;
    prefix=text;
    const sentences=[],base=offset;
    for(const part of sentenceSlices(text.slice(base),language)){
      const end=base+part.end;
      if(!complete&&!terminal.test(part.text)){
        // A heading or fenced Markdown line must not block subsequent prose.
        if(end<text.length&&/^\s*(?:#{1,6} |`{3}|~{3})/.test(part.text)){offset=end;continue;}
        break;
      }
      if(!complete&&end===text.length&&!immediate.test(part.text)&&ambiguousPeriod.test(part.text))break;
      sentences.push(part.text);
      offset=end;
    }
    return sentences;
  };
}

export function answerSpeechLanguage(text, fallback) {
  if (/[\p{Script=Hiragana}\p{Script=Katakana}]/u.test(text))return 'ja';
  if (/\p{Script=Hangul}/u.test(text))return 'ko';
  const han=text.match(/\p{Script=Han}/gu)?.length||0;
  const latin=text.match(/\p{Script=Latin}/gu)?.length||0;
  if(han>=latin/3&&han>0)return fallback?.startsWith('zh')?fallback:'zh';
  return latin&&/^(?:zh|ja|ko)(?:-|$)/i.test(fallback)?'en':fallback;
}

export function answerSpeechText(text) {
  return text.replace(/!?(?:\[([^\]]+)\])\([^)]+\)/g,'$1')
    .replace(/https?:\/\/[^\s<]+/g,'')
    .replace(/^[ \t]*(?:#{1,6}|>|[*+-])[ \t]+/gm,'')
    .replace(/[\x60*_~]/g,'').trim();
}

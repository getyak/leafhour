import {answerSpeechLanguage,answerSpeechText,createAnswerSentenceBuffer,createLocalSpeech} from './live-speech.mjs';

// The stream remains owned by the chat. This only consumes responses from the
// explicitly enabled turn and never initiates provider work.
export function createReaderAnswerSpeech({window,document,onChange,onError,getUiLocale}) {
  let enabled=false,turn=null;
  const output=createLocalSpeech(window,{onEnd:()=>pump(),onError:()=>{stop();onError();}});
  function stop(){
    turn=null;
    enabled=false;
    output.cancel();
    onChange(false);
  }
  function enable(id=null){
    enabled=true;
    onChange(true);
    if(id)begin(id);
  }
  function begin(id){
    output.cancel();
    turn=enabled?{id,read:createAnswerSentenceBuffer(),queue:[],speaking:false,complete:false}:null;
  }
  function pump(){
    if(!turn)return;
    turn.speaking=false;
    const sentence=turn.queue.shift();
    if(!sentence){
      if(turn.complete)stop();
      return;
    }
    const lang=answerSpeechLanguage(sentence,getUiLocale());
    document.dispatchEvent(new CustomEvent('leafhour:audio-takeover',{detail:'answer'}));
    turn.speaking=true;
    output.speak(sentence,lang);
  }
  function accept(id,text,complete=false){
    if(!enabled||!turn||turn.id!==id||turn.complete)return;
    if(typeof text!=='string'){stop();return;}
    const fresh=turn.read(text,{complete,language:answerSpeechLanguage(text,getUiLocale())});
    if(fresh===null){stop();return;}
    turn.complete=complete;
    turn.queue.push(...fresh.map(answerSpeechText).filter(Boolean));
    if(!turn.speaking)pump();
  }
  return {get enabled(){return enabled;},get available(){return output.available;},enable,begin,accept,stop};
}

export function mountReaderAnswerSpeech({window,document,getUiLocale,listen,button,header,menu,getView,onError}){
  let id=null;
  const speech=createReaderAnswerSpeech({window,document,getUiLocale,onError,onChange:enabled=>{
    button.setAttribute('aria-pressed',String(enabled));
    if(!enabled)id=null;
  }});
  button.type='button';
  button.hidden=!speech.available;
  button.setAttribute('aria-pressed','false');
  header.insertBefore(button,menu);

  function render(view){
    if(!id||!speech.enabled)return;
    const turn=view.turns.find(turn=>turn.id===id);
    if(turn?.status==='completed'&&turn.answer?.summary)speech.accept(id,turn.answer.summary,true);
    else if(turn?.status==='running'&&view.pending?.id===id&&view.pending.status==='running'){
      if(turn.partial?.text)speech.accept(id,turn.partial.text);
    }else speech.stop();
  }
  listen(button,'click',()=>{
    if(speech.enabled){speech.stop();return;}
    const view=getView();
    const pending=view.pending?.status==='running'?view.pending.id:null;
    const latest=!view.draft.trim()?view.turns.findLast(turn=>turn.status==='completed'&&turn.kind!=='companion'&&turn.answer?.summary):null;
    id=pending||latest?.id||null;
    speech.enable(id);
    render(view);
  });
  listen(document,'leafhour:audio-takeover',event=>{if(event.detail!=='answer'&&speech.enabled)speech.stop();});
  listen(window,'pagehide',()=>{if(speech.enabled)speech.stop();});
  return {render,stop:speech.stop,begin(turn){if(speech.enabled){id=turn;speech.begin(id);}}};
}

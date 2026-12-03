import {createNarrationSelectionToolbar} from '../app/reader-live-listening.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {answerSpeechLanguage,answerSpeechText,createAnswerSentenceBuffer,createLocalSpeech,sentenceSlices} from '../app/live-speech.mjs';
import {createReaderAnswerSpeech} from '../app/reader-answer-speech.mjs';

function fixture(){
  const voices=[{lang:'en-US',localService:true,default:true},{lang:'zh-CN',localService:true},{lang:'fr',localService:false}];
  const output=[];
  let cancels=0;
  const window={SpeechSynthesisUtterance:class {constructor(text){this.text=text;}},speechSynthesis:{
    getVoices:()=>voices,speak:utterance=>output.push(utterance),cancel:()=>{cancels++;},
  }};
  return {window,output,voices,get cancels(){return cancels;}};
}

test('book sentences preserve exact UTF-16 source offsets across whitespace, emoji and punctuation',()=>{
  const text='  知道了。  🐇等一等！\n末句';
  const sentences=sentenceSlices(text,'zh');
  assert.deepEqual(sentences.map(part=>part.text),['知道了。','🐇等一等！','末句']);
  for(const part of sentences)assert.equal(text.slice(part.start,part.end),part.text);
});

test('cumulative speech emits complete sentences once and cancels when the spoken prefix changes',()=>{
  const accept=createAnswerSentenceBuffer();
  assert.deepEqual(accept('The answer begins'),[]);
  assert.deepEqual(accept('The answer begins here. Second'),['The answer begins here.']);
  assert.deepEqual(accept('The answer begins here. Second'),[]);
  assert.deepEqual(accept('The answer begins here. Second sentence.'),['Second sentence.']);
  assert.deepEqual(accept('The answer begins here. Second sentence. Tail',{complete:true}),['Tail']);
  assert.equal(accept('The result changed',{complete:true}),null);
  const decimals=createAnswerSentenceBuffer();
  assert.deepEqual(decimals('It costs 3.'),[]);
  assert.deepEqual(decimals('It costs 3.14 exactly.'),['It costs 3.14 exactly.']);
});

test('local speech only accepts local voices and ignores native callbacks from a cancelled utterance',()=>{
  const f=fixture(),events=[];
  const output=createLocalSpeech(f.window,{
    onStart:id=>events.push(['start',id]),onEnd:id=>events.push(['end',id]),onError:id=>events.push(['error',id]),
  });
  assert.equal(output.speak('private','fr',0),false);
  assert.deepEqual(f.output,[]);
  assert.deepEqual(events,[['error','voice']]);
  assert.equal(output.speak('Hello','en',1),true);
  assert.equal(f.output[0].voice,f.voices[0]);
  output.cancel();
  f.output[0].onstart();
  f.output[0].onend();
  assert.deepEqual(events,[['error','voice']]);
  assert.equal(output.speak('下一句','zh-Hans',2),true);
  f.output[1].onstart();f.output[1].onend();
  assert.deepEqual(events,[['error','voice'],['start',2],['end',2]]);
});

test('answer speech is explicit, serial, independent of progress duplication, and stops with the selected turn',()=>{
  const f=fixture(),document=new EventTarget(),changes=[],owners=[];
  document.addEventListener('leafhour:audio-takeover',event=>owners.push(event.detail));
  const reader=createReaderAnswerSpeech({window:f.window,document,onChange:value=>changes.push(value),onError:assert.fail,getUiLocale:()=>'en'});
  reader.begin('first');
  reader.accept('first','First sentence.');
  assert.equal(f.output.length,0);
  reader.enable('first');reader.accept('stale','Wrong answer.');
  reader.accept('first','First sentence.');
  reader.accept('first','First sentence. Another sentence!');
  reader.accept('first','First sentence. Another sentence!');
  assert.deepEqual(f.output.map(utterance=>utterance.text),['First sentence.']);
  f.output[0].onend();
  assert.deepEqual(f.output.map(utterance=>utterance.text),['First sentence.','Another sentence!']);
  reader.stop();f.output[1].onend();
  reader.accept('first','First sentence. Another sentence! Tail',true);
  assert.deepEqual(owners,['answer','answer']);
  assert.deepEqual(changes,[true,false]);
  assert.equal(f.cancels,1);
});

test('speech keeps readable Markdown labels without reading syntax or link destinations',()=>{
  assert.equal(answerSpeechText('**Start** with [this idea](https://example.com).'),'Start with this idea.');
  assert.equal(answerSpeechLanguage('先看这个第一步。','en'),'zh');
  assert.equal(answerSpeechLanguage('First, look at the passage.','zh-Hans'),'en');
});

test('alternate narration exposes only its independent selection until dismissal',()=>{
 const actions=[],marked=[],events=[];
 const style={value:'inline-flex',priority:'',
  getPropertyValue(){return this.value;},getPropertyPriority(){return this.priority;},
  setProperty(_property,value,priority){this.value=value;this.priority=priority;}
 };
 const tools={dataset:{},querySelectorAll(selector){actions.push(selector);return [{style}];}};
 const passage={classList:{add(value){marked.push(value);}}};
 const document={getElementById:id=>id==='paragraph-tools'?tools:passage};
 const toolbar=createNarrationSelectionToolbar({document,beforeShow:()=>events.push('before'),didShow:id=>events.push(id)});
 const selection={excerpt:true,targetLanguage:'en',parts:[{passageId:'p1',start:2,end:5,text:'sun'}]};
 assert.equal(toolbar.show(selection),true);
 assert.equal(toolbar.show(structuredClone(selection)),true);
 assert.deepEqual(events,['before','p1']);
 assert.deepEqual(marked,['is-selected']);
 assert.match(actions[0],/#show-audio.*#listen-from-here/);
 assert.equal(style.value,'none');
 assert.equal(tools.dataset.excerpt,'true');
 assert.deepEqual(toolbar.snapshot('en',()=>assert.fail('alternate narration used the quote'),false),selection);
 assert.equal(toolbar.snapshot('zh',()=>assert.fail('stale target used the quote'),false),null);
 toolbar.clear();
 assert.equal(style.value,'inline-flex');
 assert.deepEqual(toolbar.snapshot('en',()=>({parts:[]}),false),{parts:[],excerpt:false});
});

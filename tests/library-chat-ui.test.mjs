import test from 'node:test';
import assert from 'node:assert/strict';
import {mountLibraryChat,chatRetryMatchesDraft} from '../app/library-chat.mjs';
import {mountChatBookUpload} from '../app/chat-book-upload.mjs';
import {createBookUploadController} from '../app/book-upload-controller.mjs';
import {requestUiRoute,t as uiText} from '../app/ui-locale.mjs';
import {renderChatMarkdown,safeChatUrl} from '../app/library-chat-markdown.mjs';

// Minimal DOM contract for event/state regressions; layout is verified in a browser.
class Element extends EventTarget {
  constructor(tag,doc){super();this.tagName=tag.toUpperCase();this.doc=doc;this.children=[];this.attrs={};this.style={setProperty(k,v){this[k]=v;}};this.value='';this.open=false;this.isConnected=true;this.scrollHeight=1000;this.clientHeight=300;this.scrollTop=700;this.className='';this.classList={contains:s=>this.className.split(' ').includes(s),add:(s)=>this.className+=' '+s,toggle:(s,on)=>{const names=new Set(this.className.split(' ').filter(Boolean));if(on)names.add(s);else names.delete(s);this.className=[...names].join(' ');}};}
  get textContent(){return this.textNode?.textContent||'';}
  set textContent(value){if(this.textNode)this.textNode.parentNode=null;this.textNode={nodeType:3,textContent:String(value??''),parentNode:this,get isConnected(){return !!this.parentNode?.isConnected;},appendData(value){this.textContent+=value;}};}
  get firstChild(){return this.textNode||this.children[0]||null;}
  append(...nodes){for(let n of nodes){if(typeof n==='string')n=this.doc.createTextNode(n);n.parentElement=this;this.children.push(n);}}
  replaceChildren(...nodes){this.replacements=(this.replacements||0)+1;this.children=[];this.append(...nodes);}
  remove(){if(this.parentElement){const p=this.parentElement;p.children=p.children.filter(n=>n!==this);this.parentElement=null;}}
  insertBefore(n,before){n.remove();const index=before?this.children.indexOf(before):this.children.length;this.children.splice(index,0,n);n.parentElement=this;}
  after(n){this.parentElement.append(n);}
  setAttribute(k,v){this.attrs[k]=String(v);}
  getAttribute(k){return this.attrs[k];}
  removeAttribute(k){delete this.attrs[k];}
  contains(n){return n===this||this.children.some(c=>c.contains(n));}
  focus(){this.doc.activeElement=this;}
  show(){this.open=true;this.mode='nonmodal';this.focus();}
  showModal(){this.open=true;this.mode='modal';}
  close(){this.open=false;this.dispatchEvent(new Event('close'));}
  click(){this.dispatchEvent(new Event('click',{cancelable:true}));}
  getBoundingClientRect(){return {top:0};}
  get clientTop(){return this._clientTop||0;}
  set clientTop(value){this._clientTop=value;}
  querySelector(selector){return selector==='summary'?this.children.find(n=>n.tagName==='SUMMARY')||null:null;}
  querySelectorAll(selector){const visit=n=>[...n.children.flatMap(visit),n];const all=visit(this).slice(0,-1);if(selector==='details')return all.filter(n=>n.tagName==='DETAILS');const keys=selector.split(',').map(part=>part.trim().replace(/^\[|\]$/g,''));return all.filter(n=>keys.some(key=>n.getAttribute&&n.getAttribute(key)!==undefined));}
}
const flush=async()=>{for(let i=0;i<12;i++)await Promise.resolve();};
function setup(t,{handler,storageEntries,billing=false,accountDefault=false,navigate,onViewChange,uploadController,uploadOptions,loadUpload,uploadPlacement,renderMarkdown=renderChatMarkdown,loadMarkdown,books=[{bookId:'one',contentVersion:'v1',title:{zh:'书名'}}]}={}){
 const doc=new EventTarget();doc.createElement=tag=>new Element(tag,doc);doc.createTextNode=text=>{const n=new Element('#text',doc);n.textContent=text;return n;};doc.body=doc.createElement('body');const all=()=>{const visit=n=>[n,...n.children.flatMap(visit)];return visit(doc.body);};doc.getElementById=id=>all().find(n=>n.id===id);doc.querySelectorAll=()=>[];
 const previous={document:globalThis.document,localStorage:globalThis.localStorage,window:globalThis.window};const storage=new Map(storageEntries);globalThis.document=doc;globalThis.localStorage={getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)};const viewport=new EventTarget();viewport.height=800;viewport.offsetTop=0;const browser=Object.assign(new EventTarget(),{matchMedia:()=>({matches:false}),visualViewport:viewport});globalThis.window=browser;doc.visibilityState='visible';t.after(()=>Object.assign(globalThis,previous));
 const root=doc.createElement('dialog');root.id='chat';doc.body.append(root);const external=doc.createElement('button');doc.body.append(external);external.focus();let owner='alice',passage='p1',turns=[],bookReads=0;const calls=[];
 const api=async(url,payload,options)=>{calls.push({url,payload});if(handler)return handler(url,payload,{turns,setTurns:v=>turns=v,options});if(payload){const turn={...payload,status:'running',answer:null};turns=[...turns,turn];return turn;}return {bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:new URL(url,'http://local').searchParams.get('passageId')||'p1',chapterTitle:'章节',original:'Source'},turns};};
 const chat=mountLibraryChat({root,api,accountDefault,uploadController,mountUpload:uploadController?mountChatBookUpload:null,uploadOptions,loadUpload,uploadPlacement,renderMarkdown,loadMarkdown,getSession:()=>owner?{user:{id:owner},...(billing?{billing:{enabled:true}}:{})}:null,getOwner:()=>owner,getBooks:()=>{bookReads++;return books;},openAuth(){},getCurrentBook:()=> 'one',getCurrentPassage:()=>passage,onNavigateToPassage:navigate||(()=>true),onViewChange});t.after(()=>chat.close());t.after(()=>chat.dispose?.());
 return {root,chat,doc,browser,calls,external,viewport,all,bookReads:()=>bookReads,find:cls=>all().find(n=>n.className.split(' ').includes(cls)),input:()=>doc.getElementById('library-chat-input'),setTurns:v=>turns=v,setOwner:v=>owner=v,setPassage:v=>passage=v,complete:()=>{turns=turns.map(turn=>turn.status==='completed'?turn:({...turn,status:'completed',answer:{summary:'真实回答',sourceRefs:[]}}));}};
}
function type(el,text){el.value=text;el.dispatchEvent(new Event('input'));}
function assertSourceNavigation(call,reference,trigger){
 assert.deepEqual(call.slice(0,3),reference);
 assert.equal(call.length,4);
 assert.ok(call[3]===trigger,'the original source control is available to restore focus');
}


test('the reader shows one loading status above a usable draft and reveals retry only on failure',async t=>{
 let fail;
 const loading=new Promise((_,reject)=>{fail=reject;});
 const s=setup(t,{handler:()=>loading});
 s.root.classList.add('reader-chat-workspace');s.chat.open();await flush();
 const status=s.find('library-chat-status-row'),messages=s.find('library-chat-messages'),scope=s.find('library-chat-scope-indicator');
 assert.equal(status.hidden,false);assert.equal(status.children[1].hidden,true);assert.equal(messages.children.length,0);assert.equal(scope.hidden,true);
 type(s.input(),'A draft while history loads');
 fail(Error('Offline'));await flush();
 assert.equal(status.children[1].hidden,false);assert.equal(s.input().value,'A draft while history loads');
});

test('public book identities and confirmed editorial context relabel without replacing chat state or composing input',async t=>{
 await requestUiRoute('en');t.after(()=>requestUiRoute('en'));
 const chapter={id:'c1',number:1,kind:'body',titleAttribution:'editorial_navigation',title:{zh:'第一章 · 兔子洞',en:'Down the Rabbit-Hole'}},books=[
  {bookId:'gutenberg-alice',visibility:'public',title:{zh:'爱丽丝梦游仙境'},chapterIndex:[chapter]},
  {bookId:'gutenberg-meditations',visibility:'private',title:{zh:'私人书名'},chapterIndex:[chapter]},
  {bookId:'unknown-public',visibility:'public',title:{zh:'未知目录原名'},chapterIndex:[chapter]},
  {bookId:'gutenberg-walden',title:{zh:'身份未确认的原名'}},
 ];
 const source={passageId:'p1',chapterId:'c1',chapterTitle:chapter.title,original:'中文原文必须保留'},turn={id:'kept',status:'completed',text:'用户原话不改',answer:{summary:'AI 中文回答不改',sourceRefs:[]}};
 const s=setup(t,{books,handler:async url=>({bookId:decodeURIComponent(new URL(url,'https://synthetic.invalid').pathname.split('/')[4]),available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:source,turns:[turn]})});
 s.chat.open({bookId:'gutenberg-alice'});await flush();const chooser=s.find('library-chat-book-choice'),options=[...chooser.children],context=s.find('library-chat-context'),body=s.find('library-chat-context-body'),row=s.find('library-chat-turn'),answer=s.find('library-chat-markdown'),input=s.input(),messages=s.find('library-chat-messages');
 assert.equal(options[1].textContent,'Alice’s Adventures in Wonderland');assert.equal(s.find('library-chat-context-chapter').textContent,'Down the Rabbit-Hole');
 type(input,'編集中の質問');input.focus();input.selectionStart=2;input.selectionEnd=5;input.dispatchEvent(new Event('compositionstart'));context.open=true;messages.scrollTop=123;
 const calls=s.calls.length,reads=s.bookReads(),sourceNodes=[...body.children],answerText=plain(answer),literalText=options.slice(2).map(option=>option.firstChild),chapterText=s.find('library-chat-context-chapter').firstChild;
 for(const code of ['ja','en']){await requestUiRoute(code);assert.deepEqual(chooser.children,options);assert.equal(options[1].textContent,code==='ja'?'不思議の国のアリス':'Alice’s Adventures in Wonderland');assert.deepEqual(options.slice(2).map(option=>option.textContent),['私人书名','未知目录原名','身份未确认的原名']);assert.deepEqual(options.slice(2).map(option=>option.firstChild),literalText);assert.ok(literalText.every(text=>text.isConnected));assert.equal(s.find('library-chat-context-chapter').textContent,'Down the Rabbit-Hole');assert.equal(s.find('library-chat-context-chapter').firstChild,chapterText);assert.ok(chapterText.isConnected);assert.equal(s.find('library-chat-turn'),row);assert.equal(s.find('library-chat-markdown'),answer);assert.deepEqual(body.children,sourceNodes);assert.ok(plain(body).includes(source.original));assert.equal(plain(answer),answerText);assert.equal(input.value,'編集中の質問');assert.equal(input.selectionStart,2);assert.equal(input.selectionEnd,5);assert.equal(s.doc.activeElement,input);assert.equal(messages.scrollTop,123);assert.equal(context.open,true);assert.equal(s.calls.length,calls);assert.equal(s.bookReads(),reads);}
 const enter=new Event('keydown',{cancelable:true});Object.defineProperty(enter,'key',{value:'Enter'});input.dispatchEvent(enter);await flush();assert.equal(s.calls.length,calls,'the in-progress composition still prevents sending');input.dispatchEvent(new Event('compositionend'));
 chooser.value='gutenberg-meditations';chooser.dispatchEvent(new Event('change'));await flush();assert.equal(s.find('library-chat-context-chapter').textContent,'第一章 · 兔子洞','private source headings remain literal');const privateChapter=s.find('library-chat-context-chapter').firstChild,privateTitle=s.find('library-chat-book-title').firstChild;await requestUiRoute('ja');assert.equal(s.find('library-chat-context-chapter').firstChild,privateChapter);assert.equal(s.find('library-chat-book-title').firstChild,privateTitle);assert.ok(privateChapter.isConnected&&privateTitle.isConnected);
 chooser.value='unknown-public';chooser.dispatchEvent(new Event('change'));await flush();assert.equal(s.find('library-chat-context-chapter').textContent,'第一章 · 兔子洞','an unknown public ID does not authorize editorial projection');
 assert.equal(source.chapterTitle,chapter.title);assert.equal(turn.answer.summary,'AI 中文回答不改');
});

test('desktop notes retain a visible composer while reading an answer and after responsive layout changes',async t=>{
 const s=setup(t);s.root.classList.add('reader-chat-workspace');s.setTurns([{id:'desktop-answer',status:'completed',text:'Why?',answer:{summary:'A direct answer.',sourceRefs:[]}}]);s.chat.open();await flush();
 const form=s.find('library-chat-composer');assert.equal(form.hidden,false);s.find('library-chat-messages').dispatchEvent(new Event('wheel'));assert.equal(form.hidden,false);
 s.root.classList.add('is-reader-chat-mobile');s.doc.dispatchEvent(new Event('reader:chat-layout'));assert.equal(form.hidden,true);
 s.root.classList.toggle('is-reader-chat-mobile',false);s.doc.dispatchEvent(new Event('reader:chat-layout'));assert.equal(form.hidden,false);
});

test('a first mobile selected question leaves more of the page visible until it is sent',async t=>{
 const s=setup(t);
 s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');
 const frame=s.find('library-chat-frame');frame.scrollHeight=frame.clientHeight=394;
 s.chat.open();await flush();
 assert.equal(s.root.style['--chat-viewport-height'],'800px');
 assert.equal(s.chat.quote(uiQuote(),{selectionOnly:true}),true);await flush();
 assert.equal(s.root.style['--chat-viewport-height'],'480px');
 assert.equal(s.root.style['--chat-viewport-top'],'320px');
 const input=s.input();
 s.viewport.height=420;s.viewport.offsetTop=15;s.viewport.dispatchEvent(new Event('resize'));
 assert.equal(s.root.style['--chat-viewport-height'],'420px');
 assert.equal(s.root.style['--chat-viewport-top'],'15px');
 s.viewport.height=800;s.viewport.offsetTop=0;s.viewport.dispatchEvent(new Event('resize'));
 frame.scrollHeight=460;type(input,'A long draft. '.repeat(30));
 assert.equal(s.root.style['--chat-viewport-height'],'800px');
 frame.scrollHeight=394;type(input,'What is happening here?');
 assert.equal(s.root.style['--chat-viewport-height'],'480px');
 s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 assert.equal(s.input(),input);
 assert.equal(s.root.style['--chat-viewport-height'],'800px');
 assert.equal(s.root.style['--chat-viewport-top'],'0px');
 assert.equal(s.calls.filter(call=>call.payload).length,1);
});

test('loading a book’s existing question history keeps the mobile layout at full height',async t=>{
 let release;const loading=new Promise(resolve=>{release=resolve;});
 const s=setup(t,{handler:()=>loading});
 s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');
 const frame=s.find('library-chat-frame');frame.scrollHeight=frame.clientHeight=394;
 s.chat.open();await flush();
 assert.equal(s.chat.quote(uiQuote(),{selectionOnly:true}),true);await flush();
 assert.equal(s.root.style['--chat-viewport-height'],'800px');
 release({bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:'p1',original:'Source'},
  turns:[{id:'previous-question',status:'completed',text:'A previous question',answer:{summary:'Previous answer',sourceRefs:[]}}]});
 await flush();
 assert.equal(s.root.style['--chat-viewport-height'],'800px');
 assert.equal(s.calls.filter(call=>call.payload).length,0);
});

test('reader reply rests the composer and wakes it without replacing reply or draft nodes',async t=>{
 const s=setup(t);s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');
 s.setTurns([{id:'rested',status:'completed',text:'Why?',answer:{summary:'A direct answer.',sourceRefs:[]}}]);
 s.chat.open();await flush();const row=s.find('library-chat-turn'),input=s.input(),form=s.find('library-chat-composer');
 assert.equal(form.hidden,true);assert.equal(s.find('library-chat-wake').hidden,false);
 s.find('library-chat-wake').click();assert.equal(form.hidden,false);assert.equal(s.doc.activeElement,input);
 type(input,'A retained draft');s.find('library-chat-messages').dispatchEvent(new Event('wheel'));
 assert.equal(input.value,'A retained draft');assert.equal(form.hidden,false,'an unsent draft stays available');
 assert.equal(s.find('library-chat-turn'),row);assert.equal(s.calls.filter(c=>c.payload).length,0);
 type(input,'');s.external.focus();s.find('library-chat-messages').dispatchEvent(new Event('wheel'));
 assert.equal(form.hidden,true);s.find('library-chat-wake').click();assert.equal(s.doc.activeElement,input);
 s.chat.close();s.chat.open();await flush();assert.equal(s.find('library-chat-turn'),row);
});

test('reader history folds repeated source and long reply depth while keeping the first answer and exact copy',async t=>{
 const s=setup(t);s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');
 const summary='The answer starts here.\n\n'+Array.from({length:8},(_,i)=>`${i+1}. Detailed point ${i+1}`).join('\n');
 s.setTurns([{id:'depth',status:'completed',text:'Why?',quote:uiQuote(),answer:{summary,sourceRefs:[]}}]);s.chat.open();await flush();
 const source=s.find('library-chat-selected-snapshot');assert.equal(source.tagName,'DETAILS');assert.equal(source.open,false);
 const body=s.find('library-chat-markdown'),fold=s.find('library-chat-answer-toggle');
 assert.equal(body.children[0].hidden,false);assert.equal(body.children[1].hidden,true);assert.equal(fold.getAttribute('aria-expanded'),'false');
 fold.click();assert.equal(body.children[1].hidden,false);assert.equal(fold.getAttribute('aria-expanded'),'true');
 source.open=true;await s.chat.refresh();assert.equal(s.find('library-chat-selected-snapshot'),source);assert.equal(source.open,true);assert.equal(body.children[1].hidden,false);
});

test('resting reader stop restores the cancelled draft and keyboard focus',async t=>{
 const cancelled=deferred();let running;
 const old={id:'old',status:'completed',text:'Earlier?',answer:{summary:'An earlier answer.',sourceRefs:[]}};
 const s=setup(t,{handler:async(url,payload)=>{if(url.endsWith('/cancel'))return cancelled.promise;if(payload){running={...payload,status:'running',answer:null};return running;}return response(running?[old,running]:[old]);}});
 s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');s.chat.open();await flush();s.find('library-chat-wake').click();
 type(s.input(),'A cancellable question');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 // This minimal DOM does not dispatch native blur when disabling the input.
 s.external.focus();s.find('library-chat-messages').dispatchEvent(new Event('wheel'));
 assert.equal(s.find('library-chat-composer').hidden,true);const stop=s.find('library-chat-resting-stop');assert.equal(stop.hidden,false);
 stop.focus();stop.click();s.doc.activeElement=s.doc.body;cancelled.resolve({...running,status:'cancelled'});await flush();
 assert.equal(s.find('library-chat-composer').hidden,false);assert.equal(s.input().value,'A cancellable question');assert.equal(s.doc.activeElement,s.input());
});

test('folded reader copy keeps raw Markdown and reveals every block before a denied-clipboard selection',async t=>{
 const s=setup(t);s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');
 const summary='Opening **answer**.\n\n'+Array.from({length:8},(_,i)=>`${i+1}. Exact *point* ${i+1}`).join('\n');
 s.setTurns([{id:'copy-fold',status:'completed',text:'Explain?',answer:{summary,sourceRefs:[]}}]);s.chat.open();await flush();
 const descriptor=Object.getOwnPropertyDescriptor(globalThis,'navigator');let copied;
 Object.defineProperty(globalThis,'navigator',{configurable:true,value:{clipboard:{writeText:async text=>{copied=text;}}}});
 t.after(()=>descriptor?Object.defineProperty(globalThis,'navigator',descriptor):delete globalThis.navigator);
 s.find('library-chat-copy').click();await flush();assert.equal(copied,summary);assert.equal(s.find('library-chat-markdown').children[1].hidden,true);
 let selected;s.doc.createRange=()=>({selectNodeContents:element=>selected=element});window.getSelection=()=>({removeAllRanges(){},addRange(){}});
 navigator.clipboard.writeText=async()=>{throw Error('Permission denied');};s.find('library-chat-copy').click();await flush();
 assert.equal(selected,s.find('library-chat-markdown'));assert.equal(selected.children[1].hidden,false);assert.equal(s.find('library-chat-answer-toggle').getAttribute('aria-expanded'),'true');
});

test('global library chat keeps its composer even when it uses workspace containment',async t=>{
 const s=setup(t,{accountDefault:true,handler:async()=>({...response([{id:'global',status:'completed',text:'Hi',answer:{summary:'Hello.',sourceRefs:[]}}]),bookId:'leafhour-library-chat'})});
 s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');s.chat.open();await flush();assert.equal(s.find('library-chat-composer').hidden,false);
 s.input().focus();s.input().blur=()=>{s.doc.activeElement=s.doc.body;};type(s.input(),'A global draft');s.find('library-chat-messages').dispatchEvent(new Event('wheel'));assert.equal(s.doc.activeElement,s.input());
});

test('resting reader exposes asynchronous export errors without another render',async t=>{
 const s=setup(t,{books:[],handler:async(url)=>{if(url.endsWith('/export'))throw Error('Offline');return {...response([{id:'failed-export',status:'completed',text:'Hi',answer:{summary:'Hello.',sourceRefs:[]}}]),bookId:'leafhour-library-chat'};}});
 s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');s.chat.open();await flush();assert.equal(s.find('library-chat-composer').hidden,true);
 s.all().find(n=>n.getAttribute('data-ui')==='export').click();await flush();
 assert.equal(s.find('library-chat-status-row').hidden,false);assert.equal(s.find('library-chat-status').classList.contains('has-error'),true);assert.equal(s.find('library-chat-composer').hidden,false);
 s.find('library-chat-messages').dispatchEvent(new Event('wheel'));assert.equal(s.find('library-chat-status-row').hidden,false);assert.equal(s.find('library-chat-composer').hidden,false);
});

test('live reply grows in one selectable container before completion and only final answers offer copy',async t=>{
 let progress,release,payload;
 const held=new Promise(r=>release=r);t.after(()=>release?.());
 const s=setup(t,{handler:async(url,data,{options})=>{
  if(data){payload=data;progress=options.onProgress;await held;return {...data,status:'completed',answer:{summary:'生成中的完整回答。',sourceRefs:[]}};}
  return {bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:'p1',original:'Source'},turns:[]};
 }});
 s.chat.open();await flush();type(s.input(),'A streaming question');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 assert.equal(typeof progress,'function');progress({type:'progress',id:payload.id,sequence:1,text:'生成中'});await flush();
 const element=s.find('library-chat-stream-text'),row=s.find('library-chat-turn');assert.ok(element);assert.equal(element.textContent,'生成中');assert.equal(s.find('library-chat-copy'),undefined);
 progress({type:'progress',id:payload.id,sequence:2,text:'生成中的完整'});await flush();assert.equal(s.find('library-chat-stream-text'),element);assert.equal(s.find('library-chat-turn'),row);assert.equal(element.textContent,'生成中的完整');
 release();await flush();assert.ok(s.find('library-chat-copy'));assert.equal(s.find('library-chat-stream-text'),undefined);
});

test('retry labeling follows the immutable question and preserves uncertain recovery',()=>{
 const payload={text:'Original question',passageId:'p1',contentVersion:'v1',scopeRevision:0};
 const view={draft:'Original question',retry:{payload,uncertain:false},data:{context:{passageId:'p1'},contentVersion:'v1',scope:{revision:0}}};
 assert.equal(chatRetryMatchesDraft(view),true);
 assert.equal(chatRetryMatchesDraft({...view,draft:'A different question'}),false);
 assert.equal(chatRetryMatchesDraft({...view,quote:{parts:[{text:'New selection'}]}}),false);
 assert.equal(chatRetryMatchesDraft({...view,retry:{payload,uncertain:true},draft:'New draft kept locally'}),true);
});

test('context version changes are local and keep the physical draft and confirmed scope',async t=>{
 const s=setup(t);s.chat.open();await flush();type(s.input(),'A question still being composed');
 const input=s.input(),choice=s.find('library-chat-layer-choice'),context=s.find('library-chat-context');
 assert.equal(choice.value,'original');choice.value='literal';choice.dispatchEvent(new Event('change'));
 assert.equal(s.input(),input);assert.equal(input.value,'A question still being composed');assert.equal(s.calls.filter(c=>c.payload).length,0);
 assert.equal(context.open,false);assert.equal(s.find('library-chat-scope-indicator').textContent,uiText('scope.currentBook'));
 s.find('library-chat-scope-indicator').click();assert.equal(s.find('library-chat-menu').open,true);assert.equal(s.find('library-chat-settings').open,true);assert.equal(s.doc.activeElement,s.find('library-chat-scope-choice'));
});

test('answer evidence has one quiet entry and preserves references, failures and locale state',async t=>{
 await requestUiRoute('zh-Hans');t.after(()=>requestUiRoute('en'));
 const s=setup(t);assert.equal(s.root.open,false);
 s.setTurns([{id:'evidence',passageId:'p1',status:'completed',text:'这一句呢？',activity:[{tool:'reader_get_context',status:'completed'},{tool:'reader_search_web',status:'failed'}],answer:{summary:'仅依据当前原句。',sourceRefs:[{bookId:'one',passageId:'p1',quote:'Source',layer:'literal',translationStatus:'draft'}]}}]);
 s.chat.open();await flush();
 const evidence=s.find('library-chat-evidence'),references=s.find('library-chat-references'),activity=s.find('library-chat-activity-details'),context=s.find('library-chat-context');
 assert.ok(evidence);assert.equal(evidence.open,false);assert.equal(references.parentElement,evidence);assert.equal(activity.parentElement,evidence);
 assert.equal(context.parentElement,s.find('library-chat-menu-items'));assert.equal(context.open,false);
 assert.equal(!!s.find('library-chat-evidence-warning'),false);assert.ok(plain(activity).includes(uiText('fl')));
 type(s.input(),'保留草稿');evidence.open=true;references.open=true;activity.open=true;const input=s.input();input.focus();
 await requestUiRoute('ja');assert.equal(s.find('library-chat-evidence'),evidence);assert.equal(evidence.open,true);assert.equal(references.open,true);assert.equal(activity.open,true);assert.equal(s.input(),input);assert.equal(input.value,'保留草稿');assert.equal(s.doc.activeElement,input);
 assert.equal(s.calls.filter(c=>c.payload).length,0);assert.ok(plain(references).includes('Source'));assert.ok(plain(references).includes(uiText('ds')));
 s.chat.close();s.chat.open();await flush();assert.equal(input.value,'保留草稿');assert.equal(s.find('library-chat-evidence'),evidence);
});

test('answers without evidence have no empty disclosure',async t=>{
 const s=setup(t);s.setTurns([{id:'plain',status:'completed',text:'Question',answer:{summary:'Answer',sourceRefs:[]}}]);s.chat.open();await flush();assert.equal(s.find('library-chat-evidence'),undefined);
});

test('one quiet disclosure reveals ordered lookup objects, empty results and directly reachable quotations',async t=>{
 await requestUiRoute('zh-Hans');t.after(()=>requestUiRoute('en'));
 const navigations=[],ref={bookId:'one',chapterId:'c1',chapterTitle:'Chapter One',contentVersion:'v1',passageId:'p1',quote:'An exact source sentence.',layer:'original'};
 const s=setup(t,{navigate:(...args)=>{navigations.push(args);return true;}});
 s.setTurns([{id:'specific-evidence',text:'Explain?',status:'completed',activity:[
  {callId:'a',tool:'reader_read_chapter',status:'completed',bookTitle:'Book One',chapterTitle:'Chapter One',resultKind:'passages',resultCount:2,hasMore:true},
  {callId:'b',tool:'reader_search',status:'completed',query:'infinite play',resultKind:'matches',resultCount:0},
  {callId:'c',tool:'reader_search_web',status:'failed',query:'public context'},
 ],answer:{summary:'A sourced answer.',sourceRefs:[ref]}}]);s.chat.open();await flush();
 const evidence=s.find('library-chat-evidence');assert.equal(evidence.open,false);evidence.open=true;
 assert.equal(s.find('library-chat-references').tagName,'SECTION');assert.equal(s.find('library-chat-activity-details').tagName,'SECTION');
 const detail=plain(evidence);for(const text of ['Book One','Chapter One','infinite play','public context','An exact source sentence.','已返回 2 段','未找到匹配内容','还有后续内容'])assert.ok(detail.includes(text),text);
 const source=s.all().find(n=>n.className==='library-chat-source-link'&&n.parentElement?.tagName==='BLOCKQUOTE');assert.ok(source);
 const url=new URL(source.href,'https://leafhour.example');assert.equal(url.searchParams.get('contentVersion'),'v1');assert.equal(url.searchParams.get('layer'),'original');
 type(s.input(),'Retained draft');const click=new Event('click',{cancelable:true});source.dispatchEvent(click);assert.equal(click.defaultPrevented,true);assertSourceNavigation(navigations.at(-1),['one','p1',ref],source);
 s.chat.open();await flush();assert.equal(s.input().value,'Retained draft');assert.equal(s.calls.filter(c=>c.payload).length,0);
});

test('a scoped original answer exposes its verified quote directly while preserving the source in the audit',async t=>{
 const moves=[],s=setup(t,{navigate:(...args)=>{moves.push(args);s.chat.close();return true;}});
 s.root.classList.add('reader-chat-workspace');
 const quote=uiQuote(),ref={bookId:'one',passageId:'p1',contentVersion:'v1',layer:'original',quote:'urc'};
 s.setTurns([{id:'direct-source',status:'completed',selectionOnly:true,text:'Explain this.',quote,answer:{summary:'Here is the meaning.',sourceRefs:[ref]}}]);
 s.chat.open();await flush();
 const direct=s.find('library-chat-passage-action'),audit=s.find('library-chat-evidence');
 assert.equal(direct.parentElement,s.find('library-chat-answer'));
 assert.equal(direct.tagName,'BUTTON');
 assert.equal(direct.textContent,uiText('chat.viewOriginalCitation'));
 assert.equal(audit.open,false);
 assert.ok(plain(audit).includes(ref.quote));
 assert.equal(audit.children.flatMap(item=>item.children).some(item=>item.children.some(child=>child.tagName==='A')),false);
 direct.click();
 assert.equal(moves.length,1);
 assertSourceNavigation(moves[0],['one','p1',{...ref,start:2,end:5}],direct);
 assert.equal(s.root.open,false);
 assert.equal(s.calls.filter(call=>call.payload).length,0);
});

test('a scoped answer without verified sources can return to the submitted original range',async t=>{
 const moves=[],s=setup(t,{navigate:(...args)=>{moves.push(args);return true;}});
 s.root.classList.add('reader-chat-workspace');
 const quote=uiQuote();quote.parts[0]={...quote.parts[0],start:8,end:14};
 s.setTurns([{id:'direct-selection',status:'completed',selectionOnly:true,text:'Explain this.',quote,answer:{summary:'Here is the meaning.',sourceRefs:[]}}]);
 s.chat.open();await flush();
 const direct=s.find('library-chat-passage-action');
 assert.equal(direct.textContent,uiText('chat.returnToOriginalSelection'));
 assert.equal(s.find('library-chat-evidence'),undefined);
 direct.click();
 assert.equal(moves.length,1);
 assertSourceNavigation(moves[0],['one','p1',{bookId:'one',passageId:'p1',contentVersion:'v1',layer:'original',quote:'Source',start:8,end:14}],direct);
});

test('legacy editions and nonunique or unattributed citations stay in the full evidence disclosure',async t=>{
 const s=setup(t);
 s.root.classList.add('reader-chat-workspace');
 const ref={bookId:'one',passageId:'p1',contentVersion:'v1',layer:'original',quote:'Source'};
 const current=uiQuote(),legacy={...current,contentVersion:'v0'},duplicate={...current,parts:[{...current.parts[0],end:13,text:'Source Source'}]};
 s.setTurns([
  {id:'old',status:'completed',selectionOnly:true,text:'Old.',quote:legacy,answer:{summary:'Old.',sourceRefs:[{...ref,contentVersion:'v0'}]}},
  {id:'duplicate',status:'completed',selectionOnly:true,text:'Repeated.',quote:duplicate,answer:{summary:'Repeated.',sourceRefs:[ref]}},
  {id:'unattributed',status:'completed',selectionOnly:true,text:'Unattributed.',quote:current,answer:{summary:'Unattributed.',sourceRefs:[{...ref,bookId:undefined}]}},
 ]);
 s.chat.open();await flush();
 assert.equal(s.find('library-chat-passage-action'),undefined);
 const evidence=s.all().filter(n=>n.className==='library-chat-evidence');
 assert.equal(evidence.length,3);
 assert.ok(evidence.every(item=>item.open===false&&plain(item).includes('Source')));
});

test('partial failures stay inside collapsed evidence and legacy receipts do not invent targets',async t=>{
 const s=setup(t);s.setTurns([{id:'partial-evidence',text:'Find books',status:'completed',activity:[{tool:'reader_recommend_books',status:'completed',query:'a query',resultKind:'books',resultCount:1,partialFailure:true},{tool:'reader_get_context',status:'completed'}],answer:{summary:'A limited answer.',sourceRefs:[]}}]);s.chat.open();await flush();
 assert.equal(s.find('library-chat-evidence').open,false);assert.equal(!!s.find('library-chat-evidence-warning'),false);assert.ok(plain(s.find('library-chat-activity-details')).includes('a query'));
 assert.equal(s.find('library-chat-references'),undefined);
});

test('truncated and imported activity does not add generic warning prose or empty disclosures',async t=>{
 const s=setup(t);s.setTurns([{id:'truncated',text:'Find context',status:'completed',evidenceIncomplete:true,activityTruncated:true,activity:[{tool:'reader_get_outline',status:'completed'}],answer:{summary:'A limited answer.',sourceRefs:[]}}]);s.chat.open();await flush();
 assert.equal(!!s.find('library-chat-evidence-warning'),false);assert.ok(plain(s.find('library-chat-activity-details')).includes(uiText('chat.activity.recent',{count:1})));
 s.setTurns([{id:'archived',text:'Find context',status:'completed',evidenceIncomplete:true,activity:[],answer:{summary:'An imported limited answer.',sourceRefs:[]}}]);s.chat.close();s.chat.open();await flush();
 assert.equal(!!s.find('library-chat-evidence-warning'),false);assert.equal(s.find('library-chat-evidence'),undefined,'an imported status does not create an empty disclosure');
});

test('folding a long answer keeps source access without generic warning prose',async t=>{
 const s=setup(t);s.setTurns([{id:'long',status:'completed',text:'Question',activity:[{tool:'reader_search_web',status:'failed'}],answer:{summary:'Long answer. '.repeat(110),sourceRefs:[{passageId:'p1',quote:'Source'}]}}]);s.chat.open();await flush();
 s.find('library-chat-answer-toggle').click();assert.equal(s.find('library-chat-markdown').hidden,true);assert.notEqual(s.find('library-chat-evidence').hidden,true);assert.equal(!!s.find('library-chat-evidence-warning'),false);
});

test('Escape unwinds nested settings before collapsing the chat',async t=>{
 const s=setup(t);s.chat.open();await flush();s.find('library-chat-scope-indicator').click();
 const key=()=>{const e=new Event('keydown',{cancelable:true});Object.assign(e,{key:'Escape'});s.root.dispatchEvent(e);};
 key();assert.equal(s.find('library-chat-settings').open,false);assert.equal(s.root.open,true);
 key();assert.equal(s.find('library-chat-menu').open,false);assert.equal(s.root.open,true);
 key();assert.equal(s.root.open,false);
});

test('Escape closes the focused passage disclosure before an open sibling setting',async t=>{
 const s=setup(t);s.chat.open();await flush();s.find('library-chat-scope-indicator').click();const context=s.find('library-chat-context'),settings=s.find('library-chat-settings');context.open=true;context.querySelector('summary').focus();
 const e=new Event('keydown',{cancelable:true});Object.assign(e,{key:'Escape'});s.root.dispatchEvent(e);
 assert.equal(context.open,false);assert.equal(settings.open,true);assert.equal(s.doc.activeElement,context.querySelector('summary'));assert.equal(s.root.open,true);
});

test('closed More descendants do not consume Escape after reopening the conversation',async t=>{
 const s=setup(t);s.chat.open();await flush();s.find('library-chat-scope-indicator').click();s.chat.close();s.chat.open();await flush();
 assert.equal(s.find('library-chat-menu').open,false);const e=new Event('keydown',{cancelable:true});Object.assign(e,{key:'Escape'});s.root.dispatchEvent(e);assert.equal(s.root.open,false);
});

test('a context hidden by a selected quotation does not consume Escape',async t=>{
 const s=setup(t);s.chat.open();await flush();const context=s.find('library-chat-context');context.open=true;context.hidden=true;
 const e=new Event('keydown',{cancelable:true});Object.assign(e,{key:'Escape'});s.root.dispatchEvent(e);assert.equal(s.root.open,false);
});

test('a retained pending activity relabels the latest tool after a locale change',async t=>{
 await requestUiRoute('en');t.after(async()=>{await requestUiRoute('en');});
 const s=setup(t);s.chat.open();await flush();type(s.input(),'Read the chapter');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 const pending=s.find('library-chat-turn-status'),payload=s.calls.find(c=>c.payload).payload;
 s.setTurns([{...payload,status:'running',activity:[{tool:'reader_read_chapter',label:'Stored label',status:'running'}]}]);s.chat.close();s.chat.open();await flush();await requestUiRoute('ja');
 assert.equal(s.find('library-chat-turn-status'),pending);assert.equal(pending.textContent,uiText('chat.activity.chapter')+' · '+uiText('chat.activity.running'));
});

test('source navigation closes the modal margin and retains its unsent question',async t=>{
 const s=setup(t);s.root.classList.add('reader-chat-workspace');s.root.classList.add('is-reader-chat-mobile');s.chat.open();await flush();type(s.input(),'Keep this draft');
 const event=new Event('click',{cancelable:true});s.find('library-chat-source-link').dispatchEvent(event);
 assert.equal(event.defaultPrevented,true);assert.equal(s.root.open,false);s.chat.open();await flush();assert.equal(s.input().value,'Keep this draft');assert.equal(s.calls.filter(c=>c.payload).length,0);
});

test('a failed turn owns its recovery notice without a repeated global no-answer banner',async t=>{
 const s=setup(t,{handler:async(url,payload)=>payload?({...payload,status:'failed',answer:null}):{bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:'p1',original:'Source'},turns:[]}});
 s.chat.open();await flush();type(s.input(),'A failed question');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 assert.equal(s.find('library-chat-turn-status').textContent,uiText('cs.noAnswer'));assert.equal(s.find('library-chat-status-row').hidden,true);
 type(s.input(),'A new question');assert.equal(s.find('library-chat-send').getAttribute('aria-label'),uiText('sd'));
 const before=s.calls.filter(c=>c.payload).length;s.find('library-chat-retry').click();assert.equal(s.input().value,'A failed question');assert.equal(s.calls.filter(c=>c.payload).length,before,'editing a failed question cannot silently dispatch generation');
});

test('a new pending question keeps a failed historical turn and its open process details',async t=>{
 const s=setup(t);s.setTurns([{id:'old-failure',text:'An earlier question',passageId:'p1',contentVersion:'v1',status:'failed',activity:[{tool:'reader_search',status:'failed'}]}]);s.chat.open();await flush();
 const old=s.find('library-chat-turn'),details=s.find('library-chat-activity-details'),retry=s.find('library-chat-retry');details.open=true;
 type(s.input(),'A fresh question');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 assert.ok(s.find('library-chat-turn')===old);assert.ok(s.find('library-chat-activity-details')===details);assert.equal(details.open,true);assert.equal(retry.disabled,true);
});

test('long answers stay open until explicitly folded without changing their stored prose',async t=>{
 const s=setup(t),prose='A bounded historical explanation. '.repeat(50);s.setTurns([{id:'long-answer',text:'Explain this passage',status:'completed',answer:{summary:prose,sourceRefs:[]}}]);s.chat.open();await flush();
 const fold=s.find('library-chat-answer-toggle'),body=s.find('library-chat-markdown');assert.equal(fold.getAttribute('aria-expanded'),'true');assert.notEqual(body.hidden,true);
 fold.click();assert.equal(body.hidden,true);assert.equal(fold.getAttribute('aria-expanded'),'false');fold.click();assert.equal(body.hidden,false);assert.ok(plain(body).includes(prose.trim()));assert.equal(s.calls.filter(c=>c.payload).length,0);
});

test('workspace lifecycle reports each actual view transition once and preserves the draft',async t=>{
 const changes=[],s=setup(t,{onViewChange:open=>changes.push(open)});s.chat.open();await flush();type(s.input(),'Keep this question.');s.chat.open();s.chat.close();s.chat.close();assert.deepEqual(changes,[true,false]);
 s.chat.open();s.root.close();assert.deepEqual(changes,[true,false,true,false]);s.chat.open();s.chat.dispose();assert.deepEqual(changes,[true,false,true,false,true,false]);assert.equal(s.input().value,'Keep this question.');
});
test('scope stays adjustable in More without occupying the composer',async t=>{
 const s=setup(t);s.chat.open();await flush();const menu=s.find('library-chat-menu-items'),scope=s.find('library-chat-scope-choice'),composer=s.find('library-chat-composer');
 assert.equal(menu.contains(scope),true);assert.equal(composer.contains(scope),false);assert.equal(composer.contains(s.find('library-chat-hint')),false);assert.equal(scope.value,'book');assert.equal(scope.disabled,false);assert.equal(s.chat.surface().preferenceHost,menu);
});

test('companion opens as an AI-only message, locates inside IM and preserves the existing draft',async t=>{
  const s=setup(t);s.chat.open();await flush();type(s.input(),'尚未发出的原话');s.chat.close();
  s.setTurns([{id:'squirrel-one',kind:'companion',origin:'ai',text:null,status:'completed',passageId:'p2',answer:{summary:'这里让我想到前面读到的一段。',sourceRefs:[]}}]);
  s.chat.open({messageId:'squirrel-one',passageId:'p2'});await flush();
  assert.equal(s.input().value,'尚未发出的原话');assert.equal(s.find('library-chat-question'),undefined);assert.equal(s.find('library-chat-attribution').textContent,'AI · Companion');
  assert.equal(s.find('library-chat-turn').getAttribute('data-message-id'),'squirrel-one');assert.equal(s.chat.surface().launcher,s.find('library-chat-launcher'));
});

test('opening is nonmodal and collapse preserves the draft and returns focus',async t=>{const s=setup(t);s.chat.open();await flush();assert.equal(s.root.mode,'nonmodal');assert.notEqual(s.doc.activeElement,s.input());type(s.input(),'留下的问题');s.chat.close();assert.equal(s.doc.activeElement,s.external);s.setPassage('p2');s.chat.open();await flush();assert.equal(s.input().value,'留下的问题');assert.ok(s.calls.at(-1).url.includes('p1'));assert.equal(s.calls.filter(c=>c.payload).length,0);});
test('keyboard viewport shrink reveals the active composer by scrolling only its frame',async t=>{
 const s=setup(t);s.chat.open();await flush();s.input().focus();const frame=s.find('library-chat-frame');frame.scrollTop=0;
 frame.getBoundingClientRect=()=>({bottom:384});s.find('library-chat-composer').getBoundingClientRect=()=>({bottom:510});
 s.viewport.height=400;s.viewport.dispatchEvent(new Event('resize'));assert.equal(frame.scrollTop,126);
 s.external.focus();s.viewport.dispatchEvent(new Event('resize'));assert.equal(frame.scrollTop,126,'resizing must not move an unfocused conversation');
});
test('typing preserves messages, source content, and book options DOM',async t=>{const s=setup(t);s.chat.open();await flush();const log=s.find('library-chat-messages'),chooser=s.find('library-chat-book-choice'),context=s.find('library-chat-context-body');const counts=[log.replacements,chooser.replacements,context.replacements];type(s.input(),'新问题');assert.deepEqual([log.replacements,chooser.replacements,context.replacements],counts);});
test('composition Enter never sends; collapsed running request resumes without a duplicate send',async t=>{const s=setup(t);s.chat.open();await flush();type(s.input(),'我的问题');s.input().dispatchEvent(new Event('compositionstart'));const enter=new Event('keydown',{cancelable:true});Object.assign(enter,{key:'Enter'});s.input().dispatchEvent(enter);await flush();assert.equal(s.calls.filter(c=>c.payload).length,0);s.input().dispatchEvent(new Event('compositionend'));s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();const sent=s.calls.find(c=>c.payload);assert.ok(sent.payload.id);s.chat.close();s.complete();s.chat.open();await flush();assert.equal(s.calls.filter(c=>c.payload).length,1);assert.equal(s.input().disabled,false);});
test('account change clears visible private text; current passage refreshes only without a draft',async t=>{const s=setup(t);s.chat.open();await flush();s.chat.close();s.setPassage('p2');s.chat.open();await flush();assert.ok(s.calls.at(-1).url.includes('p2'));type(s.input(),'私人草稿');s.setOwner('bob');s.chat.update();await flush();assert.equal(s.input().value,'');});
test('Escape outside the conversation does not collapse it and source navigation can stay in page',async t=>{const s=setup(t);s.chat.open();await flush();s.external.focus();const key=new Event('keydown',{cancelable:true});Object.assign(key,{key:'Escape'});s.doc.dispatchEvent(key);assert.equal(s.root.open,true);const source=s.find('library-chat-source-link');const click=new Event('click',{cancelable:true});source.dispatchEvent(click);assert.equal(click.defaultPrevented,true);assert.equal(s.root.open,false);});
test('Escape inside the conversation collapses it and single book has a static title',async t=>{const s=setup(t);s.chat.open();await flush();assert.equal(s.find('library-chat-book-choice').hidden,true);assert.equal(s.find('library-chat-book-title').textContent,'书名');const key=new Event('keydown',{cancelable:true});Object.assign(key,{key:'Escape'});s.root.dispatchEvent(key);assert.equal(s.root.open,false);assert.equal(key.defaultPrevented,true);});
test('new answer preserves a reader position near the top of message history',async t=>{const s=setup(t);s.chat.open();await flush();type(s.input(),'我的问题');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();const messages=s.find('library-chat-messages');messages.scrollTop=20;s.complete();s.find('library-chat-text-button');s.chat.close();s.chat.open();await flush();assert.equal(messages.scrollTop,20);});

test('full context disclosure remains available in More without a duplicate composer description',async t=>{const s=setup(t);s.chat.open();await flush();const hint=s.doc.getElementById('library-chat-hint');assert.ok(s.input().getAttribute('aria-describedby').split(' ').includes('library-chat-status'));assert.equal(s.find('library-chat-menu-items').contains(hint),true);assert.equal(hint.className.split(' ').includes('sr-only'),false);assert.ok(hint.textContent.length>0);assert.ok(s.find('library-chat-menu-hint').textContent.length>0);assert.ok(!hint.textContent.includes('相邻段'));});

test('visual viewport resize enables a scrollable compact layout independently of screen width',async t=>{const s=setup(t);s.chat.open();await flush();assert.equal(s.root.className.includes('is-compact-viewport'),false);s.viewport.height=300;s.viewport.offsetTop=45;s.viewport.dispatchEvent(new Event('resize'));assert.equal(s.root.style['--chat-viewport-height'],'300px');assert.equal(s.root.style['--chat-viewport-top'],'45px');assert.equal(s.root.className.includes('is-compact-viewport'),true);s.viewport.offsetTop=75;s.viewport.dispatchEvent(new Event('scroll'));assert.equal(s.root.style['--chat-viewport-top'],'75px');s.viewport.height=800;s.viewport.offsetTop=0;s.viewport.dispatchEvent(new Event('resize'));assert.equal(s.root.className.includes('is-compact-viewport'),false);assert.equal(s.root.open,true);assert.equal(s.calls.filter(c=>c.payload).length,0);});

test('completed turn nodes and expanded citations survive refresh and another answer',async t=>{const s=setup(t);s.setTurns([{id:'previous',passageId:'p1',status:'completed',text:'旧问题',answer:{summary:'旧回答',sourceRefs:[{passageId:'p1',quote:'Source'}]}}]);s.chat.open();await flush();const row=s.find('library-chat-turn'),reference=s.find('library-chat-references');reference.open=true;s.chat.open();await flush();assert.equal(s.find('library-chat-turn'),row);assert.equal(s.find('library-chat-references'),reference);type(s.input(),'新问题');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();assert.equal(s.find('library-chat-turn'),row);s.complete();s.chat.open();await flush();assert.equal(s.find('library-chat-turn'),row);assert.equal(s.find('library-chat-references'),reference);assert.equal(reference.open,true);assert.equal(s.find('library-chat-messages').children.length,2);});

const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
const response=turns=>({bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:'p1',chapterTitle:'章节',original:'Source'},turns});

test('returning online fetches the saved answer once without resending the question',async t=>{
 let online=true,saved;
 const s=setup(t,{handler:async (_url,payload)=>{
  if(payload){
   saved={...payload,status:'completed',answer:{summary:'The server already finished this answer.',sourceRefs:[]}};
   online=false;
   throw new TypeError('Connection lost after dispatch');
  }
  if(!online)throw new TypeError('Offline');
  return response(saved?[saved]:[]);
 }});
 s.chat.open();await flush();
 type(s.input(),'What happens next?');
 s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();await flush();
 assert.ok(saved);
 assert.equal(s.find('library-chat-markdown'),undefined);
 assert.equal(s.input().disabled,true);
 const before=s.calls.length;

 online=true;
 s.doc.visibilityState='hidden';
 s.browser.dispatchEvent(new Event('online'));
 await flush();
 assert.equal(s.calls.length,before,'a hidden conversation does not fetch');
 s.doc.visibilityState='visible';
 s.doc.dispatchEvent(new Event('visibilitychange'));
 s.browser.dispatchEvent(new Event('online'));
 await flush();
 assert.equal(s.calls.length,before+1,'foreground and reconnect share a single lookup');
 assert.equal(s.calls.filter(call=>call.payload).length,1);
 assert.match(plain(s.find('library-chat-markdown')),/server already finished/);
 assert.equal(s.input().value,'');
 assert.equal(s.input().disabled,false);

 s.browser.dispatchEvent(new Event('online'));
 await flush();
 assert.equal(s.calls.length,before+1,'a completed conversation needs no further recovery lookup');
});
const plain=n=>String(n.textContent||'')+n.children.map(plain).join('');

test('scope is visible near send and saving it preserves newer typing without dispatching generation',async t=>{
  let scope={mode:'book',revision:0};const ack=deferred();
  const s=setup(t,{handler:async(url,payload)=>{if(url.endsWith('/scope')){scope={mode:payload.mode,revision:1};await ack.promise;return scope;}if(payload)throw Error('Scope selection must not generate');return {...response([]),scope};}});
  s.chat.open();await flush();const choice=s.find('library-chat-scope-choice'),hint=s.find('library-chat-hint');assert.ok(choice);assert.equal(choice.value,'book');assert.equal(hint.className.includes('sr-only'),false);assert.match(plain(hint),/AI receives your question.*reading position.*relevant conversation history/i);assert.match(plain(hint),/private notes are not read automatically/i);
  type(s.input(),'Original unsent question.');choice.value='library';choice.dispatchEvent(new Event('change'));await flush();assert.equal(s.find('library-chat-send').disabled,true);type(s.input(),'New typing during scope save.');ack.resolve();await flush();
  assert.equal(choice.value,'library');assert.equal(s.input().value,'New typing during scope save.');assert.equal(s.calls.filter(c=>c.payload&&c.url.endsWith('/chat')).length,0);assert.deepEqual(s.calls.find(c=>c.url.endsWith('/scope')).payload,{mode:'library',baseRevision:0});
  s.chat.close();s.chat.open();await flush();assert.equal(choice.value,'library');assert.match(plain(hint),/web|search/i);
});

test('a stale permission rejection refreshes scope but requires an explicit new send',async t=>{
  let scope={mode:'book',revision:0},generations=0;const posted=[];
  const s=setup(t,{handler:async(url,payload,{setTurns})=>{if(!payload)return {...response([]),scope};posted.push(payload);if(payload.scopeRevision===0){scope={mode:'library',revision:1};throw Object.assign(Error('Confirm changed scope'),{status:412});}generations++;const turn={...payload,status:'completed',answer:{summary:'Synthetic answer.',sourceRefs:[]}};setTurns([turn]);return turn;}});
  s.chat.open();await flush();type(s.input(),'Keep the current question.');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
  assert.equal(posted.length,1);assert.equal(generations,0);assert.equal(s.input().value,'Keep the current question.');assert.equal(s.find('library-chat-scope-choice').value,'library');
  s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();assert.equal(posted.length,2);assert.equal(generations,1);assert.notEqual(posted[0].id,posted[1].id);assert.equal(posted[1].scopeRevision,1);
});

test('a late scope acknowledgement cannot change another account draft or selection',async t=>{
  const ack=deferred();const s=setup(t,{handler:async(url,payload)=>url.endsWith('/scope')?ack.promise:{...response([]),scope:{mode:'book',revision:0}}});s.chat.open();await flush();
  const choice=s.find('library-chat-scope-choice');choice.value='library';choice.dispatchEvent(new Event('change'));await flush();s.setOwner('bob');s.chat.update();await flush();type(s.input(),'Bob draft.');ack.resolve({mode:'library',revision:1});await flush();assert.equal(choice.value,'book');assert.equal(s.input().value,'Bob draft.');
});

test('missing server scope metadata cannot be presented as an enforced default or dispatched by keyboard',async t=>{
  let posts=0;const s=setup(t,{handler:async(_url,payload)=>{if(payload){posts++;throw Error('No scope authority');}const data=response([]);delete data.scope;return data;}});s.chat.open();await flush();type(s.input(),'Keep this unsent question.');assert.equal(s.find('library-chat-send').disabled,true);s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();assert.equal(posts,0);assert.equal(s.input().value,'Keep this unsent question.');assert.match(plain(s.find('library-chat-hint')),/not confirmed/i);
});
test('pending POST is polled immediately, early empty GET retains local question, terminal GET wins over late POST',async t=>{
  const post=deferred();let posted=false,getCount=0,receipt;
  const s=setup(t,{handler:async(url,payload)=>{if(payload){posted=true;receipt={...payload,status:'running',answer:null};return post.promise;}getCount++;return response(posted&&getCount>2?[{...receipt,status:'completed',answer:{summary:'已完成',sourceRefs:[]}}]:[]);}});
  s.chat.open();await flush();type(s.input(),'我的问题');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
  assert.ok(getCount>=2,'GET starts before pending POST resolves');assert.ok(s.find('library-chat-question'));assert.equal(s.input().disabled,true);
  s.chat.close();s.chat.open();await flush();assert.equal(s.input().disabled,false);assert.ok(s.find('library-chat-answer'));
  post.resolve(receipt);await flush();assert.equal(s.input().disabled,false);assert.ok(plain(s.find('library-chat-answer')).includes('已完成'),'terminal GET answer summary stays literal historical content');
});
test('cancel receipt defeats a delayed POST and pending tool activity updates preserve row DOM',async t=>{
  const post=deferred();let receipt,activity=[];
  const s=setup(t,{handler:async(url,payload)=>{if(url.endsWith('/cancel'))return {...receipt,status:'cancelled',activity};if(payload){receipt={...payload,status:'running',answer:null};return post.promise;}return response(receipt?[{...receipt,activity}]:[]);}});
  s.chat.open();await flush();type(s.input(),'我的问题');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();const row=s.find('library-chat-turn');
  activity=[{tool:'reader_read_chapter',label:'正在阅读章节',status:'running',chapterId:'ch2'}];s.chat.close();s.chat.open();await flush();assert.equal(s.find('library-chat-turn'),row);assert.ok(plain(row).includes(uiText('chat.activity.chapter')));
  s.find('library-chat-stop').click();await flush();post.resolve({...receipt,status:'completed',answer:{summary:'迟到回答'}});await flush();assert.equal(s.find('library-chat-answer'),undefined);assert.equal(s.input().disabled,false);assert.ok(!s.find('library-chat-activity'),'cancelled tools cannot look active');
});
test('Markdown renders real headings tables quotes and code safely with only registered internal links',async t=>{
  const navigated=[];const s=setup(t,{navigate:(...args)=>{navigated.push(args);return true;}});
  s.setTurns([{id:'md',status:'completed',text:'比较章节',answer:{summary:'## 两章的联系\n\n| 章节 | 观点 |\n| --- | --- |\n| 第一章 | **开始** |\n| 第二章 | *变化* |\n\n> 一段引用\n\n```js\n<img src=x onerror=alert(1)>\n```\n\n[原文](/read?book=two&passage=p4) [伪造](/read?book=secret&passage=p5) [坏链接](javascript:alert(1)) [网站](https://example.org/a) `inline`',sourceRefs:[{bookId:'two',passageId:'p4',quote:'真实引用',layer:'literal',translationStatus:'draft',url:'/read?book=two&passage=p4'}],recommendations:[{bookId:'two',title:'已有书',owned:true,url:'/read?book=two',source:'library'},{bookId:'public',title:'公版',owned:false,url:'/read?book=public',source:'catalog'},{title:'外部',owned:false,url:'https://openlibrary.org/works/OL1W',source:'openlibrary'}]}}]);
  s.chat.open();await flush();const tags=s.all().map(n=>n.tagName);for(const tag of ['H2','TABLE','BLOCKQUOTE','PRE','CODE','STRONG','EM'])assert.ok(tags.includes(tag),tag);assert.ok(!tags.includes('IMG'));
  const links=s.all().filter(n=>n.tagName==='A');assert.ok(!links.some(n=>String(n.href).includes('secret')||String(n.href).startsWith('javascript:')));assert.ok(links.some(n=>n.href==='/read?book=two&passage=p4&layer=literal'));await requestUiRoute('zh-Hans');t.after(async()=>{await requestUiRoute('en');});assert.ok(plain(s.find('library-chat-references')).includes('直译 · 草稿'),'citation layer and draft labels stay literal under the Chinese UI');assert.ok(plain(s.find('library-chat-recommendations')).includes('可直接阅读'));assert.ok(plain(s.find('library-chat-recommendations')).includes('外部书目'));await requestUiRoute('en');assert.ok(plain(s.find('library-chat-recommendations')).includes('Ready to read'));assert.ok(plain(s.find('library-chat-recommendations')).includes('External book'));
  links.find(n=>n.href==='/read?book=two&passage=p4&layer=literal').click();assert.equal(navigated.length,0,'other-book links use normal navigation');
});
test('automatic progress reads continue beyond twelve polls throughout the run lease',async t=>{
 t.mock.timers.enable({apis:['setTimeout','Date'],now:1000});
 const post=deferred();let receipt,reads=0;
 const s=setup(t,{handler:async(url,payload)=>{if(payload){receipt={...payload,status:'running',answer:null};return post.promise;}reads++;return response(receipt?[receipt]:[]);}});
 s.chat.open();await flush();type(s.input(),'长任务');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 for(let i=0;i<17;i++){t.mock.timers.tick(5000);await flush();}
 assert.ok(reads>14,'progress must not freeze at the old twelve-poll cutoff');assert.equal(s.input().disabled,true);
 post.resolve({...receipt,status:'completed',answer:{summary:'完成',sourceRefs:[]}});await flush();assert.equal(s.input().disabled,false);
});

test('unsafe URLs and same-origin absolute navigation cannot bypass the citation allowlist',()=>{
 for(const value of ['javascript:alert(1)','data:text/html,x','https://name:password@example.org/','//example.org/','/read?book=secret','https://reader.example/read?book=secret&passage=p1','https://reader.example/library'])assert.equal(safeChatUrl(value,{origin:'https://reader.example'}),null,value);
 assert.equal(safeChatUrl('https://example.org/article',{origin:'https://reader.example'}),'https://example.org/article');
});

test('an explicit successful reload restores the composer when its retry disappears',async t=>{
 let first=true;const next=deferred();const s=setup(t,{handler:async()=>{if(first){first=false;throw Error('503');}return next.promise;}});
 s.chat.open();await flush();const retry=s.all().find(n=>n.textContent==='Reload');retry.focus();retry.click();s.doc.activeElement=s.doc.body;
 next.resolve(response([]));await flush();assert.equal(retry.hidden,true);assert.equal(s.doc.activeElement===s.input(),true);
});

test('a completed explicit stop restores the cancelled question and composer focus',async t=>{
 const cancelled=deferred();let running;const s=setup(t,{handler:async(url,payload)=>{if(url.endsWith('/cancel'))return cancelled.promise;if(payload){running={...payload,status:'running',answer:null};return running;}return response(running?[running]:[]);}});
 s.chat.open();await flush();type(s.input(),'保留的问题');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 const stop=s.find('library-chat-stop');stop.focus();stop.click();s.doc.activeElement=s.doc.body;cancelled.resolve({...running,status:'cancelled'});await flush();
 assert.equal(stop.hidden,true);assert.equal(s.input().value,'保留的问题');assert.equal(s.doc.activeElement===s.input(),true);
});

test('reload completion does not take focus after the reader chose another control',async t=>{
 let first=true;const next=deferred();const s=setup(t,{handler:async()=>{if(first){first=false;throw Error('503');}return next.promise;}});
 s.chat.open();await flush();const retry=s.all().find(n=>n.textContent==='Reload');retry.focus();retry.click();s.external.focus();
 const moved=new Event('focusin');Object.defineProperty(moved,'target',{value:s.external});s.doc.dispatchEvent(moved);s.doc.activeElement=s.doc.body;
 next.resolve(response([]));await flush();assert.equal(s.doc.activeElement===s.doc.body,true);
});
test('completed POST survives a delayed pre-claim empty GET in the view and exported conversation',async t=>{
 const post=deferred(),earlyGet=deferred();let reads=0,receipt;
 const s=setup(t,{handler:async(url,payload)=>{if(payload){receipt={...payload,status:'running',answer:null};return post.promise;}reads++;return reads===1?response([]):earlyGet.promise;}});
 const create=URL.createObjectURL,revoke=URL.revokeObjectURL;let exported;
 URL.createObjectURL=blob=>{exported=blob;return 'blob:chat-export';};URL.revokeObjectURL=()=>{};t.after(()=>{URL.createObjectURL=create;URL.revokeObjectURL=revoke;});
 s.chat.open();await flush();type(s.input(),'先完成这个问题');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();assert.equal(reads,2);
 post.resolve({...receipt,status:'completed',answer:{summary:'已经保存的完整回答',sourceRefs:[]}});await flush();assert.ok(s.find('library-chat-answer'));assert.equal(s.input().disabled,false);
 earlyGet.resolve(response([]));await flush();assert.ok(s.find('library-chat-answer'),'old empty snapshot cannot erase completed POST');assert.ok(plain(s.find('library-chat-answer')).includes('已经保存的完整回答'));
 const exportButton=s.all().find(n=>n.tagName==='BUTTON'&&n.textContent==='Export this conversation');exportButton.click();const data=JSON.parse(await exported.text());assert.equal(data.turns.length,1);assert.equal(data.turns[0].answer.summary,'已经保存的完整回答');
 type(s.input(),'下一个问题');assert.equal(s.find('library-chat-send').disabled,false);assert.equal(s.input().value,'下一个问题');
});
test('a newly completed long answer opens at its beginning without moving the page or resetting reopened history',async t=>{
 const post=deferred();let receipt;
 const s=setup(t,{handler:async(url,payload)=>{if(payload){receipt={...payload,status:'running',answer:null};return post.promise;}return response(receipt?[receipt]:[]);}});
 s.chat.open();await flush();type(s.input(),'你最喜欢哪一句？');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 const messages=s.find('library-chat-messages');messages.scrollTop=700;messages.clientHeight=300;messages.clientTop=0;messages.getBoundingClientRect=()=>({top:100});
 Object.defineProperty(messages,'scrollHeight',{get:()=>s.find('library-chat-answer')?1800:1000});
 const create=s.doc.createElement;s.doc.createElement=tag=>{const element=create(tag);element.getBoundingClientRect=()=>({top:element.className==='library-chat-answer'?100+420-messages.scrollTop:100});element.scrollIntoView=()=>assert.fail('completion may scroll only the message container');return element;};
 const longAnswer=Array.from({length:20},(_,i)=>'第 '+i+' 段：这一句值得从开头慢慢读。').join('\n\n');
 receipt={...receipt,status:'completed',answer:{summary:longAnswer,sourceRefs:[]}};post.resolve(receipt);await flush();
 assert.equal(messages.scrollTop,420,'align the new AI answer beginning, not its long tail');
 messages.scrollTop=180;s.chat.close();s.chat.open();await flush();assert.equal(messages.scrollTop,180,'reopening existing completed history preserves its position');
});
test('the visible turn keeps its offset when another device adds earlier history',async t=>{
 const s=setup(t),messages=s.find('library-chat-messages');
 const turn=id=>({id,text:'Synthetic question '+id,status:'completed',answer:{summary:'Synthetic reply '+id,sourceRefs:[]}});
 const original=Array.from({length:8},(_,index)=>turn('history-'+index));
 messages.getBoundingClientRect=()=>({top:100});
 Object.defineProperty(messages,'scrollHeight',{get:()=>messages.children.length*220});
 const create=s.doc.createElement;
 s.doc.createElement=tag=>{
  const element=create(tag);
  element.getBoundingClientRect=()=>{
   const top=100+messages.children.indexOf(element)*220-messages.scrollTop;
   return {top,bottom:top+220};
  };
  return element;
 };
 s.setTurns(original);
 s.chat.open();
 await flush();
 const anchor=messages.children[3];
 messages.scrollTop=684;
 const previous=anchor.getBoundingClientRect().top;
 s.setTurns([original[0],turn('other-device'),...original.slice(1)]);
 await s.chat.refresh();
 assert.equal(messages.children[4],anchor);
 assert.equal(anchor.getBoundingClientRect().top,previous);
 assert.equal(messages.scrollTop,904);
});
test('pending turn has one stable status for neutral thinking and real tool activity',async t=>{
 await requestUiRoute('zh-Hans');t.after(async()=>{await requestUiRoute('en');});
 const s=setup(t);s.chat.open();await flush();type(s.input(),'读这一章');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 const row=s.find('library-chat-turn'),pending=s.find('library-chat-turn-status');assert.equal(plain(row).split('正在思考…').length-1,1);
 const receipt=s.calls.find(c=>c.payload).payload;
 for(const activity of [[{tool:'reader_read_chapter',label:'正在阅读章节',status:'running',bookId:'one',chapterId:'ch1'}],[{tool:'reader_read_chapter',label:'正在阅读章节',status:'completed',bookId:'one',chapterId:'ch1'}]]){
  s.setTurns([{...receipt,status:'running',answer:null,activity}]);s.chat.close();s.chat.open();await flush();
  assert.ok(s.find('library-chat-turn-status')===pending,'status DOM remains stable across activities');
  const visibleStatuses=row.children.filter(n=>n.className.includes('library-chat-turn-status')||n.className==='library-chat-activity');assert.equal(visibleStatuses.length,1,'one visual status per pending turn');
  assert.equal(plain(pending),activity[0].status==='running'?uiText('chat.activity.chapter')+' · '+uiText('chat.activity.running'):'正在思考…');
 }
});

test('the scope selector narrows library back to this book with the domain enum and an acknowledged receipt',async t=>{
  let scope={mode:'library',revision:1},posted=null,receipt=null;
  const s=setup(t,{handler:async(url,payload)=>{if(url.endsWith('/scope')){posted=payload;scope={mode:payload.mode,revision:payload.baseRevision+1};receipt=scope;return scope;}if(payload)throw Error('Scope selection must not generate');return {...response([]),scope};}});
  s.chat.open();await flush();
  const choice=s.find('library-chat-scope-choice');
  assert.deepEqual(choice.children.map(option=>option.value),['book','library'],'the selector carries the exact domain enums');
  assert.equal(choice.value,'library');
  choice.value='book';choice.dispatchEvent(new Event('change'));await flush();
  assert.deepEqual(posted,{mode:'book',baseRevision:1},'shrinking the scope posts the domain enum and the current revision');
  assert.equal(choice.value,'book');assert.equal(s.find('library-chat-scope-choice').value,'book');
  assert.equal(receipt.mode,'book');assert.equal(s.calls.filter(c=>c.payload&&c.url.endsWith('/chat')).length,0,'a scope save never generates an answer');
  assert.match(plain(s.find('library-chat-hint')),/book|original|translation/i);
});


test('completed chapter activity and companion attribution relabel on retained turns',async t=>{
 await requestUiRoute('en');const s=setup(t);s.setTurns([{id:'daily',kind:'companion',origin:'ai',status:'completed',answer:{summary:'Literal AI answer',sourceRefs:[]},activity:[{tool:'reader_read_chapter',status:'completed',bookId:'one',chapterId:'c1',label:'Literal activity'}]}]);s.chat.open();await flush();
 const row=s.find('library-chat-turn'),answer=s.find('library-chat-answer'),activity=s.find('library-chat-activity-details'),summary=activity.children[0],attribution=s.find('library-chat-attribution');
 assert.equal(summary.textContent,uiText('chat.activity.summary',{count:1}));
 for(const code of ['ja','zh-Hant','zh-Hans','en']){await requestUiRoute(code);assert.equal(s.find('library-chat-turn'),row);assert.equal(s.find('library-chat-answer'),answer);assert.equal(summary.textContent,uiText('chat.activity.summary',{count:1}));assert.equal(attribution.textContent,uiText('cm'));assert.ok(plain(answer).includes('Literal AI answer'));}
});

test('disposing a chat removes owned root and viewport listeners before remount',async t=>{
 const s=setup(t);s.chat.open();await flush();const old=s.chat.surface().launcher,oldInput=s.input();s.chat.dispose();const before=s.calls.length;s.root.close();old.click();s.viewport.height=230;s.viewport.dispatchEvent(new Event('resize'));oldInput.dispatchEvent(new Event('input'));await flush();assert.equal(s.root.open,false);assert.equal(s.calls.length,before);assert.equal(old.parentElement,null);
 const fresh=mountLibraryChat({root:s.root,api:async()=>response([]),getSession:()=>({user:{id:'alice'}}),getOwner:()=> 'alice',getBooks:()=>[{bookId:'one',title:{en:'Book'}}],openAuth(){}});t.after(()=>fresh.dispose());const focus=s.doc.createElement('button');s.doc.body.append(focus);focus.focus();fresh.open();await flush();fresh.close();assert.ok(s.doc.activeElement===focus);assert.equal(s.all().filter(n=>n.className.split(' ').includes('library-chat-launcher')).length,1);
});


test('disposal before a queued chat load prevents the request and retained controls are inert',async t=>{
 const s=setup(t);s.chat.open();s.chat.dispose();const calls=s.calls.length;await flush();assert.equal(s.calls.length,calls);await s.chat.refresh();s.chat.reset();s.chat.close();await flush();assert.equal(s.calls.length,calls);assert.equal(s.root.open,false);
});

test('queued close from disposed dialog cannot affect a fresh open or unopened controller',async t=>{
 await requestUiRoute('en');const s=setup(t),queued=[],oldSet=globalThis.setTimeout,oldClear=globalThis.clearTimeout,timers=new Map();let serial=0;
 globalThis.setTimeout=fn=>{timers.set(++serial,fn);return serial;};globalThis.clearTimeout=id=>timers.delete(id);s.root.close=function(){this.open=false;queued.push(()=>this.dispatchEvent(new Event('close')));};let fresh;
 try{s.chat.open();await flush();s.chat.dispose();let returned=0;const host=s.doc.createElement('div');s.doc.body.append(host);fresh=mountLibraryChat({root:s.root,renderMarkdown:renderChatMarkdown,api:async()=>response([{id:'pending',text:'Literal pending',status:'running'}]),getCurrentBook:()=> 'one',getSession:()=>({user:{id:'alice'}}),getOwner:()=> 'alice',getBooks:()=>[{bookId:'one',title:{en:'Book'}}],openAuth(){},externalLauncher:{triggerHost:host,onOpen(){},focusReturn(){returned++;}}});
 const focus=s.doc.createElement('button');s.doc.body.append(focus);focus.focus();queued.shift()();assert.equal(returned,0);assert.ok(s.doc.activeElement===focus);
 fresh.open();await flush();const polls=timers.size,focused=s.doc.activeElement;assert.ok(polls>0);s.root.dispatchEvent(new Event('close'));assert.equal(timers.size,polls);assert.ok(s.doc.activeElement===focused);assert.equal(returned,0);
 fresh.close();assert.equal(returned,1);queued.shift()();assert.equal(returned,1);
 }finally{fresh?.dispose();s.chat.dispose();globalThis.setTimeout=oldSet;globalThis.clearTimeout=oldClear;}
});


test('the global empty-library entry localizes its optional context without requiring storage',async t=>{
 await requestUiRoute('en');const s=setup(t,{accountDefault:true,books:[],handler:async()=>({bookId:'leafhour-library-chat',contentVersion:'library-chat-v1',available:true,scope:{mode:'library',revision:0},context:{passageId:'conversation'},turns:[]})});
 globalThis.localStorage={getItem(){throw Error('denied');},setItem(){throw Error('denied');},removeItem(){throw Error('denied');}};
 s.chat.open();await flush();assert.equal(s.input().disabled,false);await requestUiRoute('ja');const choice=s.find('library-chat-book-choice');assert.equal(choice.children[0].textContent,uiText('chat.noBook'));s.find('library-chat-close').click();assert.equal(s.root.open,false);assert.equal(s.doc.activeElement,s.external);assert.equal(s.calls.filter(c=>c.payload).length,0);
});
test('review chat R2 registered inline citations and recommendations retain locale and click semantics',async t=>{
 await requestUiRoute('en');t.after(async()=>{await requestUiRoute('en');});const navigated=[];
 const s=setup(t,{navigate:(...args)=>{navigated.push(args);return true;}});
 const sourceRefs=[{bookId:'one',passageId:'p1',url:'/read?book=one&passage=p1',quote:'Literal source'},{bookId:'two',passageId:'p4',url:'/read?book=two&passage=p4',quote:'Literal other source'}];
 const answer={summary:'[here](/read?book=one&passage=p1) [there](/read?book=two&passage=p4) [outside](https://example.org/a?signature=literal) [forged](/read?book=secret)',sourceRefs,recommendations:[{bookId:'two',title:'Literal title',owned:true,url:'/read?book=two'},{title:'Literal external',url:'https://example.org/book?signature=literal'}]},snapshot=JSON.stringify(answer);
 s.setTurns([{id:'locale-links',status:'completed',text:'Literal question',answer}]);s.chat.open();await flush();
 const markdown=s.find('library-chat-markdown'),visit=n=>[n,...n.children.flatMap(visit)],inline=visit(markdown).filter(n=>n.tagName==='A'),cards=s.all().filter(n=>n.className==='library-chat-recommendation'),refs=s.find('library-chat-references'),row=s.find('library-chat-turn');
 assert.equal(inline.length,3);assert.equal(inline[0].href,sourceRefs[0].url);assert.equal(inline[1].href,sourceRefs[1].url);assert.equal(cards[0].href,'/read?book=two');
 const calls=s.calls.length;type(s.input(),'Unsent literal draft');s.input().focus();refs.open=true;
 for(const locale of ['ja','zh-Hant','en']){await requestUiRoute(locale);assert.equal(inline[0].href,sourceRefs[0].url);assert.equal(inline[1].href,sourceRefs[1].url);assert.equal(cards[0].href,'/read?book=two');assert.equal(inline[2].href,'https://example.org/a?signature=literal');assert.equal(cards[1].href,'https://example.org/book?signature=literal');assert.equal(s.find('library-chat-markdown'),markdown);assert.equal(s.find('library-chat-turn'),row);assert.equal(refs.open,true);assert.equal(s.doc.activeElement,s.input());assert.equal(s.input().value,'Unsent literal draft');}
 assert.equal(s.calls.length,calls);assert.equal(JSON.stringify(answer),snapshot);
 const modified=new Event('click',{cancelable:true});Object.assign(modified,{metaKey:true});inline[0].dispatchEvent(modified);assert.equal(modified.defaultPrevented,false);assert.deepEqual(navigated,[]);
 const other=new Event('click',{cancelable:true});inline[1].dispatchEvent(other);assert.equal(other.defaultPrevented,false);assert.deepEqual(navigated,[]);
 const current=new Event('click',{cancelable:true});inline[0].dispatchEvent(current);assert.equal(current.defaultPrevented,true);assert.deepEqual(navigated,[['one','p1']]);assert.equal(s.root.open,false);
});

test('review chat R2 pure Markdown registers only validated internal links before owner formatting',t=>{
 const s=setup(t),sourceRefs=[{bookId:'one',passageId:'p1',url:'/read?book=one&passage=p1'}],registered=[];
 const prose='[safe](/read?book=one&passage=p1) [query](/read?book=one&passage=p1&ui=ja) [api](/api/book) [external](https://example.org/a?signature=literal)';
 const result=renderChatMarkdown(s.doc,prose,{sourceRefs,onInternalLinkCreated:(link,url)=>{registered.push(url);link.href=url+'&ui=ja';}}),visit=n=>[n,...n.children.flatMap(visit)],links=visit(result).filter(n=>n.tagName==='A');
 assert.deepEqual(registered,[sourceRefs[0].url]);assert.equal(links.length,2);assert.equal(links[0].href,sourceRefs[0].url+'&ui=ja');assert.equal(links[1].href,'https://example.org/a?signature=literal');assert.ok(plain(result).includes('[query]'));assert.ok(plain(result).includes('[api]'));
 const unowned=renderChatMarkdown(s.doc,'[safe]('+sourceRefs[0].url+')',{sourceRefs});assert.equal(visit(unowned).find(n=>n.tagName==='A').href,sourceRefs[0].url);
});

test('verified source typography preserves exact text and rejects stale or ambiguous excerpts',t=>{
 const s=setup(t),original='Then _she opened_ the door. <tag> The end.';
 const sourceBook={bookId:'one',contentVersion:'v1',visibility:'public',sourceLanguage:'en',source:{format:'txt'},sections:[{paragraphs:[{id:'p1',original}]}]};
 const expected='she opened_ the door. <tag>',start=original.indexOf(expected),ref={bookId:'one',passageId:'p1',contentVersion:'v1',layer:'original',quote:expected};
 const quote=(value,book=sourceBook)=>renderChatMarkdown(s.doc,'',{plainExcerpts:true,sourceBook:book,sourceRefs:[value]}).children[0];
 for(const source of [ref,{...ref,start,end:start+expected.length}]){
   const rendered=quote(source),quoteText=rendered.children[0];
   assert.equal(plain(rendered),expected);
   assert.equal(quoteText.getAttribute('lang'),'en');
   assert.equal(plain(quoteText.children.find(node=>node.tagName==='EM')),'she opened');
   const marker=quoteText.children.find(node=>node.className==='source-syntax');
   assert.equal(marker.hidden,true);
   assert.equal(marker.getAttribute('aria-hidden'),'true');
   assert.ok(quoteText.children.every(node=>node.tagName!=='TAG'));
 }
 const overlapping={...sourceBook,sections:[{paragraphs:[{id:'p1',original:original+' '+original}]}]};
 for(const literal of [quote({...ref,contentVersion:'v0'}),quote({...ref,start:0,end:expected.length}),quote(ref,overlapping),quote(ref,{...sourceBook,visibility:'private'})]){
   assert.equal(plain(literal),expected);
   assert.ok(literal.children[0].children.every(node=>node.tagName!=='EM'));
 }
});

test('chapter hydration formats only the pending excerpt and leaves its row and link in place',async t=>{
 const book={bookId:'one',contentVersion:'v1',title:{en:'Book'},visibility:'public',source:{format:'txt'},sections:[{paragraphs:[{id:'p1',unloaded:true}]}]};
 const s=setup(t,{books:[book]});
 const raw='Then _she opened_ the door.',ref={bookId:'one',passageId:'p1',contentVersion:'v1',layer:'original',quote:raw};
 s.setTurns([{id:'recap',status:'completed',text:'Review.',quote:{...uiQuote(),purpose:'chapter-recap'},selectionOnly:true,answer:{summary:raw,sourceRefs:[ref]}}]);
 s.chat.open();await flush();
 const quote=s.find('library-chat-markdown').children[0],pending=quote.children[0],link=quote.children[1];
 assert.equal(plain(pending),raw);
 assert.equal(pending.getAttribute('data-excerpt-pending'),'');
 book.sections=[{paragraphs:[{id:'p1',original:raw}]}];
 s.doc.getSelection=()=>({isCollapsed:false,containsNode:node=>node===pending});
 s.chat.update();
 assert.equal(pending.getAttribute('data-excerpt-pending'),'');
 s.doc.getSelection=()=>null;s.chat.update();
 assert.equal(s.find('library-chat-markdown').children[0],quote);
 assert.equal(quote.children[1],link);
 assert.equal(pending.getAttribute('data-excerpt-pending'),undefined);
 assert.equal(plain(pending.children.find(node=>node.tagName==='EM')),'she opened');
 assert.equal(plain(pending),raw);
});

test('verified excerpt answers link directly from each quoted passage',async t=>{
 const navigated=[],s=setup(t,{navigate:(...args)=>{navigated.push(args);return true;}});
 const sourceRefs=['p1','p2'].map(passageId=>({bookId:'one',passageId,contentVersion:'v1',layer:'original',quote:'Literal '+passageId}));
 s.setTurns([{id:'grounded',status:'completed',text:'Show the evidence.',quote:{...uiQuote(),purpose:'character-evidence'},selectionOnly:true,
   answer:{summary:'Ignored model text',sourceRefs},activity:[{tool:'reader_cite',status:'completed'}]}]);
 s.chat.open();
 await flush();
 const answer=s.find('library-chat-markdown');
 assert.deepEqual(answer.children.map(node=>node.tagName),['BLOCKQUOTE','BLOCKQUOTE']);
 const links=answer.children.map((quote,index)=>{
   assert.equal(plain(quote.children[0]),sourceRefs[index].quote);
   assert.equal(quote.children[1].getAttribute('lang'),undefined);
   return quote.children[1];
 });
 assert.equal(s.find('library-chat-evidence'),undefined);
 assert.equal(s.find('library-chat-activity-details').open,false);
 assert.equal(links[1].href,'/read?book=one&passage=p2&contentVersion=v1&layer=original');
 const modified=new Event('click',{cancelable:true});
 Object.assign(modified,{metaKey:true});
 links[1].dispatchEvent(modified);
 assert.equal(modified.defaultPrevented,false);
 assert.deepEqual(navigated,[]);
 links[1].click();
 assert.equal(navigated.length,1);
 assertSourceNavigation(navigated[0],['one','p2',sourceRefs[1]],links[1]);
 assert.equal(s.root.open,false);
});

test('review chat R3 missing context translation relabels in place while real prose stays literal',async t=>{
 await requestUiRoute('en');t.after(async()=>{await requestUiRoute('en');});const translated=uiText('t.nr');
 const context={passageId:'p1',chapterTitle:'Literal chapter',original:'Original author prose',literal:null,interpretive:translated};
 const s=setup(t,{handler:async()=>({...response([]),context})});s.chat.open();await flush();
 const body=s.find('library-chat-context-body'),choice=s.find('library-chat-layer-choice'),sourceHost=body.children[2],replacements=body.replacements,calls=s.calls.length;
 const choose=key=>{choice.value=key;choice.dispatchEvent(new Event('change'));return sourceHost.children[0].children[1];};
 assert.equal(choose('original').textContent,context.original);assert.equal(choose('interpretive').textContent,translated);
 const missing=choose('literal');type(s.input(),'Unsent question');s.input().focus();s.input().selectionStart=3;s.input().selectionEnd=8;
 assert.equal(missing.textContent,translated);
 for(const locale of ['ja','zh-Hant','zh-Hans','en']){await requestUiRoute(locale);assert.equal(missing.textContent,uiText('t.nr'));assert.equal(sourceHost.children[0].children[1],missing);assert.equal(body.replacements,replacements);assert.equal(s.doc.activeElement,s.input());assert.equal(s.input().selectionStart,3);assert.equal(s.input().selectionEnd,8);assert.equal(s.input().value,'Unsent question');}
 assert.equal(choose('original').textContent,context.original);const actual=choose('interpretive');assert.equal(actual.textContent,translated);assert.equal(actual.getAttribute('data-ui'),undefined);
 assert.equal(s.calls.length,calls);
});

test('native queued close followed by disposal consumes the visible lifecycle exactly once',async t=>{
 const changes=[],s=setup(t,{onViewChange:value=>changes.push(value)}),queued=[];s.chat.open();await flush();s.root.close=function(){this.open=false;queued.push(()=>this.dispatchEvent(new Event('close')));};s.root.close();s.chat.dispose();s.chat.dispose();queued.forEach(fn=>fn());assert.deepEqual(changes,[true,false]);
});

test('a per-opening focus return takes effect once with a normal fallback',async t=>{
 const s=setup(t),play=s.doc.createElement('button');s.doc.body.append(play);
 s.chat.open({focusOnClose:()=>{play.focus();return true;}});await flush();
 s.chat.close();
 assert.equal(s.doc.activeElement,play);
 s.external.focus();
 s.chat.open({focusOnClose:()=>false});await flush();
 s.chat.close();
 assert.equal(s.doc.activeElement,s.external);
 s.chat.open();await flush();s.chat.close();
 assert.equal(s.doc.activeElement,s.external);
});

test('explicit quotation uses a removable chip, keeps the own question and never auto-sends',async t=>{
 const s=setup(t);s.chat.open();await flush();type(s.input(),'My question');const quote={kind:'leafhour-reading-quote',schemaVersion:1,bookId:'one',contentVersion:'v1',chapterId:'ch1',parts:[{passageId:'p1',layer:'original',start:0,end:6,text:'Source'}]};
 assert.equal(s.chat.quote(quote),true);await flush();assert.equal(s.input().value,'My question');assert.equal(plain(s.find('library-chat-quote-text')),'Source');assert.equal(s.calls.filter(c=>c.payload).length,0);s.chat.close();s.chat.open();await flush();assert.equal(plain(s.find('library-chat-quote-text')),'Source');s.find('library-chat-quote-remove').click();assert.equal(s.find('library-chat-quote-chip').hidden,true);assert.equal(s.input().value,'My question');
});

const uiQuote=(passageId='p1')=>({kind:'leafhour-reading-quote',schemaVersion:1,bookId:'one',contentVersion:'v1',chapterId:'ch1',parts:[{passageId,layer:'original',start:0,end:6,text:'Source'}]});
test('following a new reader quote keeps draft, reader focus and historical snapshots without sending',async t=>{
 const s=setup(t);s.setTurns([{id:'old',status:'completed',text:'Old question',quote:uiQuote('p1'),answer:{summary:'Old answer',sourceRefs:[]}}]);s.chat.open();await flush();type(s.input(),'Keep my unsent question.');s.external.focus();
 assert.equal(typeof s.chat.followQuote,'function');assert.equal(s.chat.followQuote(uiQuote('p2')),true);assert.equal(s.chat.followQuote(uiQuote('p2')),true);await flush();
 assert.equal(s.input().value,'Keep my unsent question.');assert.equal(s.doc.activeElement,s.external);assert.ok(s.calls.some(call=>call.url.includes('passageId=p2')));assert.equal(s.calls.filter(call=>call.payload).length,0);
 const old=s.find('library-chat-selected-snapshot').children.find(n=>n.className==='library-chat-source-link');assert.match(old.href,/passage=p1/,'historical attribution is not retargeted');
 s.chat.close();const calls=s.calls.length;assert.equal(s.chat.followQuote(uiQuote('p3')),false);await flush();assert.equal(s.root.open,false);assert.equal(s.calls.length,calls);
});
test('the latest followed quote waits for an in-flight answer and never mutates its frozen request',async t=>{
 let submitted;const s=setup(t,{handler:async(url,payload,{turns,setTurns})=>{if(payload){submitted=structuredClone(payload);const turn={...payload,status:'running',answer:null};setTurns([turn]);return turn;}const id=new URL(url,'http://local').searchParams.get('passageId')||'p1';return {bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:id,original:'Source'},turns};}});
 s.chat.open();await flush();s.chat.quote(uiQuote('p1'));await flush();type(s.input(),'Explain this.');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 assert.equal(typeof s.chat.followQuote,'function');assert.equal(s.chat.followQuote(uiQuote('p2')),true);assert.equal(s.chat.followQuote(uiQuote('p3')),true);assert.equal(submitted.quote.parts[0].passageId,'p1');
 s.complete();await s.chat.refresh();await flush();assert.ok(s.calls.some(call=>call.url.includes('passageId=p3')));assert.equal(s.calls.some(call=>call.url.includes('passageId=p2')),false);assert.equal(submitted.quote.parts[0].passageId,'p1');assert.equal(s.calls.filter(call=>call.payload).length,1);
});
test('native dialog closure discards a queued selection before completion and reopening',async t=>{
 const s=setup(t);s.chat.open();await flush();s.chat.quote(uiQuote('p1'));await flush();type(s.input(),'Explain this.');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 s.chat.followQuote(uiQuote('p2'));s.root.close();s.complete();s.chat.open();await flush();
 assert.equal(s.calls.some(call=>call.url.includes('passageId=p2')),false);assert.equal(s.calls.filter(call=>call.payload).length,1);
});
test('a historical selected quote returns to its own source while preserving the current draft',async t=>{
 const navigated=[],quote=uiQuote('p2'),s=setup(t,{navigate:(...args)=>{navigated.push(args);return true;}});
 s.setTurns([{id:'quoted-answer',status:'completed',text:'Explain this.',quote,answer:{summary:'An answer about the selected source.',sourceRefs:[]}}]);
 s.chat.open();await flush();type(s.input(),'Keep this unsent question.');
 const snapshot=s.find('library-chat-selected-snapshot'),link=snapshot.children.find(node=>node.className==='library-chat-source-link');
 assert.ok(link,'historical quote has a source-return action');assert.match(link.href,/book=one/);assert.match(link.href,/passage=p2/);
 const click=new Event('click',{cancelable:true});link.dispatchEvent(click);assert.equal(click.defaultPrevented,true);
 assert.deepEqual(navigated,[['one','p2']]);assert.equal(s.input().value,'Keep this unsent question.');assert.equal(plain(snapshot).includes('Source'),true);
 assert.equal(s.calls.filter(call=>call.payload).length,0,'source return does not send a question');
});
test('modified historical source links retain normal browser navigation',async t=>{
 const s=setup(t,{navigate:()=>assert.fail('modifier navigation belongs to browser')});s.setTurns([{id:'quote',status:'completed',text:'Question',quote:uiQuote(),answer:{summary:'Answer',sourceRefs:[]}}]);
 s.chat.open();await flush();const link=s.find('library-chat-selected-snapshot').children.find(node=>node.className==='library-chat-source-link');assert.ok(link);
 const event=new Event('click',{cancelable:true});Object.defineProperty(event,'metaKey',{value:true});link.dispatchEvent(event);assert.equal(event.defaultPrevented,false);
});
test('explicit quote on a newer passage fences an older in-flight context read immediately',async t=>{
 let release;const old=new Promise(resolve=>{release=resolve;});const s=setup(t,{handler:async url=>{const passageId=new URL(url,'http://local').searchParams.get('passageId');if(passageId==='p1')await old;return {bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId,original:'Source'},turns:[]};}});s.chat.open();await flush();type(s.input(),'Question');assert.equal(s.chat.quote(uiQuote('p2')),true);await flush();assert.ok(s.calls.some(call=>call.url.includes('passageId=p2')));release();await flush();assert.equal(s.find('library-chat-send').disabled,false);assert.equal(s.find('library-chat-quote-stale').hidden,true);
});
test('a definite preclaim quote rejection preserves editable question and enables removal without uncertain recovery',async t=>{
 const s=setup(t,{handler:async(url,payload)=>{if(payload)throw Object.assign(Error('Selection changed'),{status:422});return {bookId:'one',available:true,contentVersion:'v1',scope:{mode:'book',revision:0},context:{passageId:'p1',original:'Source'},turns:[]};}});s.chat.open();await flush();s.chat.quote(uiQuote());type(s.input(),'Keep my question');await flush();s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();assert.equal(s.input().disabled,false);assert.equal(s.find('library-chat-quote-remove').disabled,false);assert.equal(s.find('library-chat-send').disabled,true);assert.equal(s.find('library-chat-quote-stale').hidden,false);assert.equal(s.input().value,'Keep my question');assert.doesNotMatch(plain(s.find('library-chat-status')),/c\.notice\./);s.find('library-chat-quote-remove').click();assert.equal(s.find('library-chat-send').disabled,false);
});


test('upload cards retain draft, composing input, focus and card identity across progress and locale changes',async t=>{
 let complete,progress;const controller=createBookUploadController({getOwner:()=> 'alice',getSession:()=>({user:{id:'alice'}}),api:async()=>({jobs:[]}),uploadPdf:o=>{progress=o.onProgress;return new Promise(r=>complete=r);}});t.after(()=>controller.dispose());
 const s=setup(t,{uploadController:controller});s.chat.open();await flush();type(s.input(),'Keep this draft.');s.input().focus();s.input().dispatchEvent(new Event('compositionstart'));s.chat.upload({name:'私有书.pdf',size:20});const card=s.find('chat-book-task');assert.ok(card);assert.equal(s.doc.activeElement,s.input());
 progress({id:'pdf.upload.saved',params:{percent:50}});assert.equal(s.find('chat-book-task'),card);assert.equal(s.input().value,'Keep this draft.');assert.equal(s.doc.activeElement,s.input());await requestUiRoute('ja');assert.equal(s.find('chat-book-task'),card);assert.equal(s.input().value,'Keep this draft.');await requestUiRoute('en');complete({id:'job',state:'done',bookId:'new'});await flush();assert.equal(s.find('chat-book-task'),card);assert.equal(s.input().value,'Keep this draft.');assert.equal(s.calls.filter(c=>c.payload).length,0);
});
test('empty-library imports disclose recognition scope before a source-bound explicit choice',async t=>{
 await requestUiRoute('en');
 const files=[],actions=[],controller=createBookUploadController({getOwner:()=> 'alice',getSession:()=>({user:{id:'alice'}}),api:async(path,body)=>{if(body){actions.push({path,body});return {id:'j',state:'running'};}return {jobs:[]};},uploadPdf:async o=>{files.push(o.file);return {id:'j',state:'awaiting_consent',sourceHash:'h',ocrAvailable:true,totalPages:123,recognitionPages:44};}});t.after(()=>controller.dispose());const s=setup(t,{books:[],uploadController:controller});s.chat.open();await flush();
 assert.equal(s.find('library-chat-composer').hidden,false);assert.equal(s.find('chat-book-attach').disabled,false);type(s.input(),'Keep my draft');s.input().focus();
 const event=new Event('drop',{cancelable:true});event.dataTransfer={files:[{name:'first.pdf',size:20}],types:['Files']};s.root.dispatchEvent(event);await flush();
 assert.equal(files.length,1);const card=s.find('chat-book-task'),disclosure=s.find('book-upload-consent'),consent=s.find('chat-book-consent');assert.ok(card);assert.equal(disclosure.hidden,false);assert.equal(consent.hidden,false);assert.equal(consent.getAttribute('aria-describedby'),disclosure.id);
 const text=plain(disclosure);assert.match(text,/44.*123/);assert.match(text,/official PaddleOCR/);assert.match(text,/notes and conversations are excluded/);assert.match(text,/quota/);assert.match(text,/retention and deletion periods are unconfirmed/);assert.deepEqual(actions,[]);
 const privacy=disclosure.children.find(n=>n.tagName==='DETAILS');assert.equal(privacy.open,false);privacy.open=true;await requestUiRoute('ja');assert.equal(s.find('book-upload-consent'),disclosure);assert.equal(privacy.open,true);assert.match(plain(disclosure),/ノートや会話は送信しません/);assert.equal(s.input().value,'Keep my draft');assert.equal(s.doc.activeElement,s.input());assert.deepEqual(actions,[]);await requestUiRoute('en');
 consent.click();await flush();assert.deepEqual(actions,[{path:'/api/library/ingestion/j/consent',body:{confirm:true,sourceHash:'h'}}]);assert.equal(disclosure.hidden,true);assert.equal(s.find('chat-book-task'),card);assert.equal(s.input().value,'Keep my draft');assert.equal(s.calls.filter(c=>c.payload).length,0);assert.equal(s.calls[0].url,'/api/library/chat');
});

test('closing while upload code loads retains the chosen file and draft without reopening or focusing chat',async t=>{
 let resolve,mounts=0,adds=0,refreshes=0;const loading=new Promise(r=>resolve=r),s=setup(t,{uploadOptions:{},loadUpload:()=>loading});s.chat.open();await flush();type(s.input(),'Retain this draft.');s.input().focus();const input=s.input(),pending=s.chat.upload({name:'later.pdf',size:20});s.chat.close();const focus=s.doc.activeElement;resolve({mountChatBookUpload:()=>{mounts++;return {add:file=>{if(file)adds++;return file?'id':null;},controller:{tasks:()=>[],refresh:()=>{refreshes++;}},dispose(){}};}});await pending;await flush();assert.equal(mounts,1);assert.equal(adds,1);assert.equal(refreshes,0);assert.equal(s.root.open,false);assert.equal(input.value,'Retain this draft.');assert.equal(s.doc.activeElement,focus);
});
test('owner switch while upload code loads discards the old file without mounting or starting work',async t=>{
 let resolve,mounts=0;const loading=new Promise(r=>resolve=r),s=setup(t,{uploadOptions:{},loadUpload:()=>loading});s.chat.open();await flush();const pending=s.chat.upload({name:'private.pdf',size:20});s.setOwner('bob');s.chat.update();type(s.input(),'Bob draft.');resolve({mountChatBookUpload:()=>{mounts++;return {add:()=>assert.fail('old file'),controller:{tasks:()=>[]},dispose(){}};}});await pending;await flush();assert.equal(mounts,0);assert.equal(s.input().value,'Bob draft.');
});
test('disposing while upload code loads prevents its UI, requests and selected file work',async t=>{
 let resolve;const loading=new Promise(r=>resolve=r),s=setup(t,{uploadOptions:{},loadUpload:()=>loading});s.chat.open();const pending=s.chat.upload({name:'private.pdf',size:20});s.chat.dispose();resolve({mountChatBookUpload:()=>assert.fail('disposed lazy upload cannot mount')});await pending;await flush();assert.equal(s.find('chat-book-task'),undefined);
});

test('chat history waits for its on-demand renderer while data loads in parallel and disposal fences late rendering',async t=>{
 let resolve;const loading=new Promise(r=>resolve=r),s=setup(t,{renderMarkdown:null,loadMarkdown:()=>loading});s.setTurns([{id:'answer',status:'completed',text:'Question',answer:{summary:'## Answer',sourceRefs:[]}}]);s.chat.open();await flush();assert.ok(s.calls.some(call=>call.url.includes('/chat')),'history request starts before renderer settles');assert.equal(s.find('library-chat-answer'),undefined);type(s.input(),'Retain draft.');s.chat.close();resolve({renderChatMarkdown});await flush();assert.equal(s.input().value,'Retain draft.');assert.equal(s.root.open,false);assert.ok(s.find('library-chat-answer'));
 let later;const stopped=setup(t,{renderMarkdown:null,loadMarkdown:()=>new Promise(r=>later=r)});stopped.chat.open();await flush();stopped.chat.dispose();later({renderChatMarkdown:()=>assert.fail('late disposed answer render')});await flush();assert.equal(stopped.root.open,false);
});

test('Stop during price confirmation prevents later paid dispatch',async t=>{
 let release,dispatched=0,cancelled=0;const waiting=new Promise(resolve=>release=resolve);
 const s=setup(t,{billing:true,handler:async(url,payload,{options})=>{
  if(!payload)return response([]);
  if(url.endsWith('/cancel')){cancelled++;throw Object.assign(Error('No native request yet'),{status:404});}
  await waiting;if(options?.signal?.aborted)throw Object.assign(Error('Cancelled before dispatch'),{name:'AbortError'});
  options?.onDispatch?.();dispatched++;return {...payload,status:'running',answer:null};
 }});
 s.chat.open();await flush();type(s.input(),'Read this source with me.');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 s.find('library-chat-stop').click();await flush();release();await flush();
 assert.equal(dispatched,0);assert.equal(cancelled,0);assert.equal(s.input().disabled,false);assert.equal(s.input().value,'Read this source with me.');
});

function outsideEvent(doc,type,target,props={}){const event=new Event(type,{cancelable:true});Object.defineProperty(event,'target',{value:target});Object.assign(event,props);doc.dispatchEvent(event);return event;}
test('outside click dismisses chat without stealing focus or losing its draft',async t=>{
 const s=setup(t);s.chat.open();await flush();type(s.input(),'Keep my draft.');s.input().focus();
 outsideEvent(s.doc,'pointerdown',s.external,{button:0});s.external.focus();outsideEvent(s.doc,'click',s.external,{button:0});
 assert.equal(s.root.open,false);assert.equal(s.doc.activeElement,s.external);s.chat.open();await flush();assert.equal(s.input().value,'Keep my draft.');
});
test('pointer exit, inside-to-outside drag and opener clicks do not dismiss the conversation',async t=>{
 const s=setup(t);s.chat.open();await flush();
 outsideEvent(s.doc,'pointerleave',s.root);assert.equal(s.root.open,true);
 outsideEvent(s.doc,'pointerdown',s.input(),{button:0});outsideEvent(s.doc,'click',s.external,{button:0});assert.equal(s.root.open,true);
 const launcher=s.find('library-chat-launcher');outsideEvent(s.doc,'pointerdown',launcher,{button:0});outsideEvent(s.doc,'click',launcher,{button:0});assert.equal(s.root.open,true);
});
test('an outside handoff click that opens chat is not dismissed by its own bubbling event',async t=>{
 const s=setup(t);outsideEvent(s.doc,'pointerdown',s.external,{button:0});s.chat.open();outsideEvent(s.doc,'click',s.external,{button:0});assert.equal(s.root.open,true);await flush();
 outsideEvent(s.doc,'pointerdown',s.external,{button:0});s.chat.open({messageId:'new-companion'});outsideEvent(s.doc,'click',s.external,{button:0});assert.equal(s.root.open,true);
});
test('More closes on a composer click and Escape dismisses the nearest open surface first',async t=>{
 const s=setup(t);s.chat.open();await flush();const menu=s.find('library-chat-menu');menu.open=true;
 outsideEvent(s.doc,'click',s.input(),{button:0});assert.equal(menu.open,false);assert.equal(s.root.open,true);
 menu.open=true;const key=new Event('keydown',{cancelable:true});Object.assign(key,{key:'Escape'});s.root.dispatchEvent(key);assert.equal(menu.open,false);assert.equal(s.root.open,true);
});
test('outside dismissal leaves a running question recoverable without a second POST',async t=>{
 const s=setup(t);s.chat.open();await flush();type(s.input(),'Explain this passage.');s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 outsideEvent(s.doc,'pointerdown',s.external,{button:0});outsideEvent(s.doc,'click',s.external,{button:0});assert.equal(s.root.open,false);
 s.complete();s.chat.open();await flush();assert.equal(s.calls.filter(c=>c.payload).length,1);assert.ok(s.find('library-chat-answer'));
});

// Library history must never consume the message area; active attachments still reveal their status.
test('library upload history belongs to a collapsed menu section',async t=>{
 const controller=createBookUploadController({getOwner:()=> 'alice',getSession:()=>({user:{id:'alice'}}),api:async()=>({jobs:[{id:'job',filename:'ready.txt',state:'done',bookId:'ready',createdAt:new Date().toISOString()}]})});t.after(()=>controller.dispose());await controller.refresh();
 const s=setup(t,{uploadController:controller,uploadPlacement:'menu'});s.chat.open();await flush();const tasks=s.find('chat-book-tasks'),history=s.find('library-chat-upload-history');assert.ok(history);assert.equal(history.contains(tasks),true);assert.equal(s.find('library-chat-menu-items').contains(tasks),true);assert.equal(history.open,false);assert.equal(s.find('library-chat-messages').contains(tasks),false);
});

test('a shelf upload started while chat is closed cannot open its menu on the next conversation visit',async t=>{
 let release;const waiting=new Promise(r=>release=r),controller=createBookUploadController({getOwner:()=> 'alice',getSession:()=>({user:{id:'alice'}}),api:async()=>({jobs:[]}),uploadPdf:()=>waiting});t.after(()=>{controller.dispose();release({id:'cancelled',state:'cancelled'});});const s=setup(t,{uploadController:controller,uploadPlacement:'menu'});controller.start({name:'shelf.pdf',size:100});assert.equal(s.find('library-chat-menu').open,false);assert.equal(s.find('library-chat-upload-history').open,false);s.chat.open();await flush();assert.equal(s.find('library-chat-menu').open,false);assert.equal(s.find('library-chat-messages').contains(s.find('chat-book-tasks')),false);
});

test('a failed cancel is not hidden behind the saving label in upload history',async t=>{
 const controller=createBookUploadController({getOwner:()=> 'alice',getSession:()=>({user:{id:'alice'}}),uploadPdf:async()=>({id:'saving-job',state:'publishing'}),api:async()=>{throw Error('request failed');}});t.after(()=>controller.dispose());const id=controller.start({name:'saving.pdf',size:100});await flush();const s=setup(t,{uploadController:controller,uploadPlacement:'menu'});s.chat.open();await flush();await controller.cancel(id);assert.equal(controller.tasks()[0].error,true);assert.equal(s.find('chat-book-stage').textContent,uiText('bookUpload.error'));
});

test('the global companion accepts a question with zero books and uses only the account conversation',async t=>{
 const s=setup(t,{accountDefault:true,books:[],handler:async(url,payload)=>payload?({...payload,status:'completed',answer:{summary:'Hello from the companion.',sourceRefs:[]}}):({bookId:'leafhour-library-chat',contentVersion:'library-chat-v1',available:true,scope:{mode:'library',revision:0},context:{scope:'library',currentBook:null,passageId:'conversation'},turns:[]})});
 s.chat.open();await flush();assert.equal(s.input().disabled,false);assert.equal(s.find('library-chat-composer').hidden,false);assert.equal(s.find('library-chat-context').hidden,true);assert.equal(s.find('library-chat-scope-row').hidden,true);assert.ok(s.find('library-chat-identity'));assert.equal(s.find('library-chat-suggestions'),undefined);assert.equal(s.find('library-chat-book-choice').value,'leafhour-library-chat');
 type(s.input(),'Can we talk about an idea?');assert.equal(s.find('library-chat-send').disabled,false);s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 const sent=s.calls.find(call=>call.payload);assert.equal(sent.url,'/api/library/chat');assert.equal(sent.payload.passageId,'conversation');assert.equal(sent.payload.contentVersion,'library-chat-v1');assert.equal(s.calls.some(call=>call.url.includes('/books/')),false);assert.ok(s.find('library-chat-answer'));
});

test('book context is optional and explicit, with separate companion and book drafts',async t=>{
 const s=setup(t,{accountDefault:true,handler:async url=>url==='/api/library/chat'?({bookId:'leafhour-library-chat',contentVersion:'library-chat-v1',available:true,scope:{mode:'library',revision:0},context:{scope:'library',currentBook:null,passageId:'conversation'},turns:[]}):({bookId:'one',contentVersion:'v1',available:true,scope:{mode:'book',revision:0},context:{passageId:'p1',original:'Source'},turns:[]})});
 s.chat.open();await flush();assert.equal(s.calls[0].url,'/api/library/chat');assert.equal(s.find('library-chat-suggestions'),undefined);type(s.input(),'A companion draft');const chooser=s.find('library-chat-book-choice');chooser.value='one';chooser.dispatchEvent(new Event('change'));await flush();assert.equal(s.input().value,'');assert.ok(s.calls.at(-1).url.includes('/books/one/chat'));assert.deepEqual(s.find('library-chat-suggestions').children.map(button=>button.textContent),['ex.f','ex.c','ex.a'].map(id=>uiText(id)));type(s.input(),'A book draft');chooser.value='leafhour-library-chat';chooser.dispatchEvent(new Event('change'));await flush();assert.equal(s.find('library-chat-suggestions'),undefined);assert.equal(s.input().value,'A companion draft');s.chat.close();s.chat.open();await flush();assert.equal(chooser.value,'leafhour-library-chat');assert.equal(s.input().value,'A companion draft');s.setOwner('bob');s.chat.update();await flush();assert.equal(s.input().value,'');assert.equal(chooser.value,'leafhour-library-chat');assert.equal(s.calls.filter(call=>call.payload).length,0);
});

test('signed-out upload hands focus and containment back before opening authentication',async t=>{
 const changes=[];let s,authenticated=false;
 const controller=createBookUploadController({getOwner:()=>null,getSession:()=>null,api:async()=>({jobs:[]})});t.after(()=>controller.dispose());
 s=setup(t,{uploadController:controller,onViewChange:opened=>changes.push(opened)});s.setOwner(null);
 // The uploader receives this same auth callback through the mounted chat seam.
 const fresh=mountLibraryChat({root:s.root,api:async()=>response([]),getSession:()=>null,getOwner:()=>null,getBooks:()=>[],uploadController:controller,mountUpload:mountChatBookUpload,renderMarkdown:renderChatMarkdown,onViewChange:opened=>changes.push(opened),openAuth(){assert.equal(s.root.open,false);assert.equal(changes.at(-1),false);authenticated=true;}});s.chat.dispose();t.after(()=>fresh.dispose());
 fresh.open();await flush();const attach=s.find('chat-book-attach');assert.ok(attach);attach.click();await flush();assert.equal(authenticated,true);assert.equal(s.root.open,false);
});


test('uncertain recap recovery presents the same frozen source scope and question that retry sends',async t=>{
 await requestUiRoute('en');
 const current={kind:'leafhour-reading-quote',schemaVersion:1,bookId:'one',contentVersion:'v1',chapterId:'c1',parts:[{passageId:'p1',layer:'original',start:0,end:6,text:'Source'}]};
 const recap={...current,purpose:'chapter-recap',parts:[{...current.parts[0],end:3,text:'Sou'}]};
 const payload={id:'recover-recap',passageId:'p1',contentVersion:'v1',scopeRevision:0,text:'Recap to the old place',quote:recap,selectionOnly:true};
 const newer='A newer question that will stay in the draft';
 const json=object=>JSON.stringify({schemaVersion:1,owner:'alice',bookId:'one',...object});
 const s=setup(t,{handler:async (url,body)=>body?{...body,status:'completed',answer:{summary:'Earlier events',sourceRefs:[]}}:response([]),storageEntries:[
  ['marginalia:chat-draft:alice:one:v2',JSON.stringify({text:newer,selectionOnly:true,quoteRevision:'new-quote'})],
  ['marginalia:chat-quote:alice:one',json({revision:'new-quote',quote:current,selectionOnly:true})],
  ['marginalia:chat-pending:alice:one',json({payload,draftText:payload.text,quoteRevision:'old-quote'})],
 ]});
 s.chat.open();await flush();
 assert.equal(s.input().value,payload.text);
 assert.equal(s.find('library-chat-quote-text').textContent,'Sou');
 const meta=s.find('library-chat-quote-meta');
 assert.ok(meta.children.some(node=>node.textContent===uiText('chat.scope.recap')));
 assert.equal(s.find('library-chat-send').disabled,false);
 s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 assert.deepEqual(s.calls.find(call=>call.payload?.id===payload.id)?.payload,payload);
 assert.equal(s.input().value,newer);
});

test('a paid 402 offers billing in a separate tab while the question stays in the composer',async t=>{
 const s=setup(t,{billing:true,handler:async(_url,payload)=>{
  if(payload)throw Object.assign(Error('not enough points'),{status:402,billingOperation:{status:'not_started'}});
  return response([]);
 }});
 s.chat.open();await flush();
 assert.equal(s.find('library-chat-billing'),undefined);
 type(s.input(),'Explain this source.');
 s.find('library-chat-composer').dispatchEvent(new Event('submit',{cancelable:true}));await flush();
 const link=s.find('library-chat-billing');
 assert.equal(link.hidden,false);
 assert.equal(link.target,'_blank');
 assert.equal(link.rel,'noopener');
 assert.equal(new URL(link.href,'https://leafhour.invalid').pathname,'/billing');
 assert.equal(s.input().value,'Explain this source.');
 assert.equal(s.root.open,true);
 assert.equal(s.calls.filter(call=>call.payload).length,1);
});

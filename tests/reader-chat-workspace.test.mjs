import test from 'node:test';
import assert from 'node:assert/strict';
import {mountReaderChatWorkspace,navigateReaderCitation} from '../app/reader-chat-workspace.mjs';
import {mountReaderConversation} from '../app/reader-conversation.mjs';

class Element extends EventTarget{
 constructor(doc){super();this.doc=doc;this.children=[];this.dataset={};this.attrs=new Map();this.values=new Map();this.inert=false;this.hidden=false;this.isConnected=true;this.style={setProperty:(k,v)=>this.values.set(k,v),getPropertyValue:k=>this.values.get(k)||'',removeProperty:k=>this.values.delete(k)};const classes=new Set();this.classList={add:k=>classes.add(k),remove:k=>classes.delete(k),contains:k=>classes.has(k),toggle:(k,v)=>v?classes.add(k):classes.delete(k)};}
 append(...nodes){for(const n of nodes){n.remove();n.parentElement=this;this.children.push(n);}}
 insertBefore(node,reference){node.remove();node.parentElement=this;this.children.splice(this.children.indexOf(reference),0,node);}
 prepend(n){n.parentElement=this;this.children.unshift(n);}
 remove(){if(this.parentElement)this.parentElement.children=this.parentElement.children.filter(n=>n!==this);this.parentElement=null;}
 setAttribute(k,v){this.attrs.set(k,String(v));}getAttribute(k){return this.attrs.get(k)??null;}removeAttribute(k){this.attrs.delete(k);}
 contains(n){return this===n||this.children.some(c=>c.contains(n));}
 querySelectorAll(){return [];}querySelector(){return null;}
 focus(){this.doc.activeElement=this;}setPointerCapture(id){this.capture=id;}releasePointerCapture(){this.capture=null;}hasPointerCapture(id){return this.capture===id;}
 getBoundingClientRect(){return {width:440,left:1000,top:0,bottom:1000,height:1000};}
}
function fixture(width=1440,stored){
 const document=new EventTarget();document.createElement=()=>new Element(document);document.body=new Element(document);document.head=new Element(document);document.documentElement=new Element(document);document.activeElement=document.body;
 const root=new Element(document),book=new Element(document),header=new Element(document);header.inert=true;root.setAttribute('aria-modal','false');document.body.append(book,header,root);
 const window=new EventTarget(),frames=new Map();let id=0,currentBook={bookId:'one',contentVersion:'v1'};Object.assign(window,{innerWidth:width,requestAnimationFrame:fn=>{frames.set(++id,fn);return id;},cancelAnimationFrame:id=>frames.delete(id)});
 const observers=[];window.MutationObserver=class{constructor(callback){this.callback=callback;observers.push(this);}observe(target,options){this.target=target;this.options=options;this.active=true;}disconnect(){this.active=false;}};
 const writes=[],restored=[];const storage={getItem:()=>stored??null,setItem:(k,v)=>writes.push([k,v])};
 const reader={getBook:()=>currentBook,getAnchor:()=>({passageId:'p12',offset:104}),restoreAnchor:a=>restored.push(a)};
 const workspace=mountReaderChatWorkspace({root,document,window,storage,desktopSidebar:true,getReader:()=>reader,labels:{resize:'Resize AI workspace'}});
 const flush=()=>{for(let n=0;frames.size&&n<10;n++){const pending=[...frames.values()];frames.clear();pending.forEach(fn=>fn());}};
 const key=(node,key,shiftKey=false)=>{const event=new Event('keydown',{cancelable:true});Object.assign(event,{key,shiftKey});node.dispatchEvent(event);return event;};
 const notify=records=>{for(const observer of observers)if(observer.active)observer.callback(records);};
 return {workspace,root,book,header,document,window,reader,storage,writes,restored,flush,key,notify,observers,changeBook:()=>{currentBook={bookId:'two',contentVersion:'v1'};}};
}
test('restoring AI after immersion recreates narrow-screen Back history',()=>{
 const f=fixture(),previousDocument=globalThis.document,previousStorage=globalThis.localStorage;f.workspace.dispose();globalThis.document=f.document;
 const source={bookId:'one',contentVersion:'v1',sections:[{paragraphs:[{id:'p12'}]}]};f.reader.getBook=()=>source;
 const writes=[];globalThis.localStorage={getItem:()=> 'false',setItem:(...args)=>writes.push(args)};
 const stack=[{reader:true}];let index=0,hooks;
 f.window.history={get state(){return stack[index];},pushState(value){stack.splice(++index);stack[index]=value;},back(){index--;f.window.dispatchEvent(new Event('popstate'));}};
 let chat;
 try{
  chat=mountReaderConversation({bookId:'one',session:{user:{id:'test-owner'}},getReader:()=>f.reader,root:f.root,window:f.window,mountChat:options=>{hooks=options;return {update(){},open(){f.root.open=true;hooks.onViewChange(true);},close(){f.root.open=false;hooks.onViewChange(false);}};}});
  chat.open();assert.equal(index,1);writes.length=0;chat.setImmersive(true);assert.equal(index,0);f.window.innerWidth=390;chat.setImmersive(false);assert.equal(index,1);assert.deepEqual(writes,[]);
  f.window.history.back();assert.equal(index,0);assert.equal(f.root.open,false);
 }finally{chat?.dispose();globalThis.document=previousDocument;globalThis.localStorage=previousStorage;}
});
test('desktop keeps the reader interactive while narrow screens contain the drawer',()=>{
 for(const width of [320,390,1100,1440]){const f=fixture(width),desktop=width>=1100;f.workspace.setOpen(true);assert.equal(f.root.getAttribute('aria-modal'),String(!desktop));assert.equal(f.root.classList.contains('is-reader-margin-note'),true);assert.equal(f.book.inert,!desktop);assert.equal(f.header.inert,true);assert.equal(f.document.body.style.getPropertyValue('overflow'),desktop?'':'hidden');assert.equal(f.document.body.classList.contains('has-reader-chat'),desktop);f.workspace.setOpen(false);f.flush();assert.deepEqual(f.restored,desktop?[]:[{passageId:'p12',offset:104}]);assert.equal(f.book.inert,false);assert.equal(f.header.inert,true);f.workspace.dispose();}
});
test('opening and closing a desktop sidebar do not restore or realign the reading anchor',()=>{
 const f=fixture();f.workspace.setOpen(true);f.flush();assert.deepEqual(f.restored,[]);
 f.workspace.setOpen(false);f.flush();assert.deepEqual(f.restored,[]);f.workspace.dispose();
});
test('desktop page spreads use the drawer so the current spread is never recomposed',()=>{
 const f=fixture();f.document.body.dataset.paginated='true';f.workspace.setOpen(true);
 assert.equal(f.root.getAttribute('aria-modal'),'true');assert.equal(f.document.body.classList.contains('has-reader-chat'),false);
 f.workspace.setOpen(false);f.workspace.dispose();
});
test('crossing the drawer breakpoint releases and reacquires only its own isolation',()=>{
 const f=fixture(390);f.workspace.setOpen(true);assert.equal(f.book.inert,true);
 f.window.innerWidth=1440;f.window.dispatchEvent(new Event('resize'));assert.equal(f.book.inert,false);assert.equal(f.header.inert,true);assert.equal(f.root.getAttribute('aria-modal'),'false');assert.equal(f.document.body.style.getPropertyValue('overflow'),'');
 f.window.innerWidth=390;f.window.dispatchEvent(new Event('resize'));assert.equal(f.book.inert,true);assert.equal(f.root.getAttribute('aria-modal'),'true');f.workspace.dispose();
});
test('a sidebar becoming a modal drawer keeps focus out of the inert book and preserves an active editor or native prompt',()=>{
 const f=fixture(),close=new Element(f.document),input=new Element(f.document),prompt=nativeDialog(f,{open:true});
 f.root.append(close,input);
 f.root.querySelector=selector=>selector==='.library-chat-close'?close:null;
 f.workspace.setOpen(true);
 const resize=width=>{f.window.innerWidth=width;f.window.dispatchEvent(new Event('resize'));};
 f.book.focus();resize(390);
 assert.equal(f.document.activeElement,close);
 resize(1400);input.focus();resize(390);
 assert.equal(f.document.activeElement,input);
 resize(1400);f.document.body.append(prompt);f.document.querySelector=selector=>selector==='dialog:modal'?prompt:null;
 prompt.focus();resize(390);
 assert.equal(f.document.activeElement,prompt);
 f.workspace.dispose();
});
test('closing restores the captured reader position and retains prior overflow ownership',()=>{
 const f=fixture();f.document.body.style.setProperty('overflow','auto');f.workspace.setOpen(true);f.window.innerWidth=390;f.window.dispatchEvent(new Event('resize'));assert.equal(f.document.body.style.getPropertyValue('overflow'),'hidden');f.workspace.setOpen(false);assert.equal(f.document.body.style.getPropertyValue('overflow'),'auto');f.flush();assert.equal(f.restored.length,1);f.workspace.dispose();
});
test('a changed book or navigation ticket defeats the queued reading return',()=>{
 for(const kind of ['book','ticket','chapter']){const f=fixture(kind==='chapter'?390:1440);let valid=true;f.reader.captureLayout=()=>()=>valid;f.workspace.setOpen(true);if(kind==='book')f.changeBook();if(kind==='chapter')f.document.dispatchEvent(new Event('reader:chapter'));f.workspace.setOpen(false);if(kind==='ticket')valid=false;f.flush();assert.deepEqual(f.restored,[],kind);f.workspace.dispose();}
});
test('browser Back closes the destination once and preserves the surrounding history state',()=>{
 const f=fixture(),stack=[{libraryView:'shelf'}];let index=0,pushes=0,backs=0,closes=0,workspace;
 f.window.history={get state(){return stack[index];},pushState(state){stack.splice(++index);stack[index]=state;pushes++;},replaceState(state){stack[index]=state;},back(){backs++;if(index>0)index--;f.window.dispatchEvent(new Event('popstate'));}};
 f.workspace.dispose();workspace=mountReaderChatWorkspace({root:f.root,document:f.document,window:f.window,getReader:()=>f.reader,onBack:()=>{closes++;workspace.setOpen(false);}});
 workspace.setOpen(true);assert.equal(pushes,1);assert.equal(f.window.history.state.libraryView,'shelf');f.window.history.back();assert.equal(closes,1);assert.equal(backs,1);assert.equal(workspace.isFullPage(),false);assert.deepEqual(f.window.history.state,{libraryView:'shelf'});f.flush();assert.equal(f.restored.length,1);
 workspace.setOpen(true);workspace.setOpen(false);assert.equal(backs,2);assert.equal(closes,1);workspace.dispose();
});
test('reopening before the return frame prevents an obsolete anchor restore',()=>{
 const f=fixture(390);f.workspace.setOpen(true);f.workspace.setOpen(false);f.reader.getAnchor=()=>({passageId:'p19',offset:7});f.workspace.setOpen(true);f.flush();assert.deepEqual(f.restored,[]);f.workspace.setOpen(false);f.flush();assert.deepEqual(f.restored,[{passageId:'p19',offset:7}]);f.workspace.dispose();
});
test('only the narrow drawer traps keyboard focus',()=>{
 for(const width of [390,1440]){const f=fixture(width),first=new Element(f.document),last=new Element(f.document);f.root.append(first,last);for(const n of [first,last]){n.getClientRects=()=>[{}];n.closest=()=>null;}f.root.querySelectorAll=()=>[first,last];f.workspace.setOpen(true);last.focus();assert.equal(f.key(f.root,'Tab').defaultPrevented,width<1100);assert.equal(f.document.activeElement,width<1100?first:last);first.focus();assert.equal(f.key(f.root,'Tab',true).defaultPrevented,width<1100);assert.equal(f.document.activeElement,width<1100?last:first);f.workspace.dispose();}
});
test('disposal releases only its inert and scroll ownership',()=>{
 const f=fixture();f.document.body.style.setProperty('overflow','auto');f.workspace.setOpen(true);f.workspace.dispose();assert.equal(f.book.inert,false);assert.equal(f.header.inert,true);assert.equal(f.root.getAttribute('aria-modal'),'false');assert.equal(f.document.body.style.getPropertyValue('overflow'),'auto');assert.equal(f.root.classList.contains('reader-chat-workspace'),false);
});

function nativeDialog(f,{open=false,inert=false}={}){const dialog=new Element(f.document);dialog.tagName='DIALOG';dialog.nativeModal=open;dialog.inert=inert;dialog.matches=selector=>selector==='dialog:modal'&&dialog.nativeModal;return dialog;}
test('a newly opened native consent dialog remains interactive above the contained chat',()=>{
 for(const width of [390,1440]){
  const f=fixture(width);f.workspace.setOpen(true);const consent=nativeDialog(f,{open:true});f.document.body.append(consent);
  f.notify([{type:'childList',target:f.document.body}]);
  assert.equal(consent.inert,false);assert.equal(f.book.inert,width<1100);assert.equal(f.header.inert,true);
  f.workspace.setOpen(false);assert.equal(consent.inert,false);f.workspace.dispose();
 }
});
test('an existing dialog releases only workspace-owned inert while modal and is contained again on close',()=>{
 const f=fixture(390),consent=nativeDialog(f);f.document.body.append(consent);f.workspace.setOpen(true);assert.equal(consent.inert,true);
 consent.nativeModal=true;f.notify([{type:'attributes',attributeName:'open',target:consent}]);assert.equal(consent.inert,false);
 consent.nativeModal=false;f.notify([{type:'attributes',attributeName:'open',target:consent}]);assert.equal(consent.inert,true);
 consent.nativeModal=true;f.notify([{type:'attributes',attributeName:'open',target:consent}]);assert.equal(consent.inert,false);
 f.workspace.setOpen(false);assert.equal(consent.inert,false);assert.equal(f.header.inert,true);f.workspace.dispose();
});
test('nonmodal overlays and previously explicit inert remain protected',()=>{
 const f=fixture(390),nonmodal=nativeDialog(f),alreadyInert=nativeDialog(f,{open:true,inert:true});f.document.body.append(nonmodal,alreadyInert);f.workspace.setOpen(true);
 f.notify([{type:'childList',target:f.document.body}]);assert.equal(nonmodal.inert,true);assert.equal(alreadyInert.inert,true);
 f.workspace.dispose();assert.equal(nonmodal.inert,false);assert.equal(alreadyInert.inert,true);
});

test('an explicit source jump cancels the queued close restore even without a reader layout ticket',()=>{
 const f=fixture();f.workspace.setOpen(true);f.workspace.setOpen(false);f.document.dispatchEvent(new Event('reader:jump'));f.flush();assert.deepEqual(f.restored,[]);f.workspace.dispose();
});

test('a citation return holds browser scroll restoration until after popstate, then restores its previous mode',()=>{
 for(const previous of ['auto','manual']){
  const f=fixture(),tasks=[];let state={},nativeRestores=0;
  f.window.setTimeout=fn=>tasks.push(fn);
  f.window.history={scrollRestoration:previous,get state(){return state;},pushState(next){state=next;},replaceState(next){state=next;},back(){state={};f.window.dispatchEvent(new Event('popstate'));if(this.scrollRestoration==='auto')nativeRestores++;}};
  f.workspace.setOpen(true);assert.equal(f.window.history.scrollRestoration,'manual');f.workspace.setOpen(false);f.document.dispatchEvent(new Event('reader:jump'));f.flush();assert.equal(nativeRestores,0);assert.deepEqual(f.restored,[]);assert.equal(f.window.history.scrollRestoration,'manual');tasks.splice(0).forEach(fn=>fn());assert.equal(f.window.history.scrollRestoration,previous);f.workspace.dispose();
 }
});

test('a new conversation inherits the original history mode while the previous workspace release is pending',()=>{
 const f=fixture(),tasks=[];let state={};
 f.window.setTimeout=fn=>tasks.push(fn);f.window.history={scrollRestoration:'auto',get state(){return state;},pushState(next){state=next;},replaceState(next){state=next;},back(){state={};f.window.dispatchEvent(new Event('popstate'));}};
 const other=new Element(f.document);f.document.body.append(other);const second=mountReaderChatWorkspace({root:other,document:f.document,window:f.window,getReader:()=>f.reader});
 f.workspace.setOpen(true);f.workspace.setOpen(false);second.setOpen(true);tasks.splice(0).forEach(fn=>fn());assert.equal(f.window.history.scrollRestoration,'manual','an old close cannot release the new conversation');second.setOpen(false);tasks.splice(0).forEach(fn=>fn());assert.equal(f.window.history.scrollRestoration,'auto');second.dispose();f.workspace.dispose();
});

test('reopening waits for an asynchronous history return and does not let its old popstate close the new destination',()=>{
 const f=fixture(),tasks=[],returns=[],stack=[{reader:true}];let index=0,pushes=0;
 f.window.setTimeout=fn=>tasks.push(fn);f.window.history={scrollRestoration:'auto',get state(){return stack[index];},pushState(next){stack.splice(++index);stack[index]=next;pushes++;},replaceState(next){stack[index]=next;},back(){const target=index-1;returns.push(()=>{index=target;f.window.dispatchEvent(new Event('popstate'));});}};
 f.workspace.setOpen(true);f.workspace.setOpen(false);f.workspace.setOpen(true);assert.equal(pushes,1);assert.equal(f.workspace.isFullPage(),false);returns.shift()();assert.equal(pushes,2);assert.equal(index,1);assert.equal(f.workspace.isFullPage(),false);tasks.splice(0).forEach(fn=>fn());assert.equal(f.window.history.scrollRestoration,'manual');f.workspace.setOpen(false);returns.shift()();tasks.splice(0).forEach(fn=>fn());assert.equal(index,0);assert.equal(f.window.history.scrollRestoration,'auto');assert.equal(f.workspace.isFullPage(),false);f.workspace.dispose();
});

test('an older release timer cannot release a later close before its own history return',()=>{
 const f=fixture(),tasks=[],returns=[];let state={};
 f.window.setTimeout=fn=>tasks.push(fn);f.window.history={scrollRestoration:'auto',get state(){return state;},pushState(next){state=next;},replaceState(next){state=next;},back(){returns.push(()=>{state={};f.window.dispatchEvent(new Event('popstate'));});}};
 f.workspace.setOpen(true);f.workspace.setOpen(false);returns.shift()();f.workspace.setOpen(true);f.workspace.setOpen(false);tasks.splice(0).forEach(fn=>fn());assert.equal(f.window.history.scrollRestoration,'manual');returns.shift()();tasks.splice(0).forEach(fn=>fn());assert.equal(f.window.history.scrollRestoration,'auto');f.workspace.dispose();
});


test('closing desktop notes preserves a later chapter navigation instead of the opening position',()=>{
 const f=fixture();f.workspace.setOpen(true);f.flush();f.document.dispatchEvent(new Event('reader:chapter'));
 f.reader.getAnchor=()=>({passageId:'chapter2-p1',offset:37});f.workspace.setOpen(false);f.flush();assert.deepEqual(f.restored,[]);f.workspace.dispose();
});
test('automatic expansion does not insert a browser Back destination',()=>{
 const f=fixture();let pushes=0;f.window.history={state:{reader:true},pushState(){pushes++;}};f.workspace.setOpen(true,{history:false});assert.equal(pushes,0);f.workspace.setOpen(false);f.workspace.dispose();
});

test('reference hydration verifies the actual text and keeps the narrow drawer origin on subsequent lookups',async()=>{
 const f=fixture(390);f.workspace.dispose();
 const original={passageId:'p12',offset:-45,withinParagraph:.4},first={id:'p21',unloaded:true},next={id:'p35',original:'A second quotation.'};
 let anchor=original,active=null,pending,trigger=f.document.body;
 const book={bookId:'one',contentVersion:'v1',sections:[{paragraphs:[first,next]}]};
 f.document.getElementById=id=>({focus(){trigger=id;}});
 Object.assign(f.reader,{getBook:()=>book,getOwner:()=> 'owner',getAnchor:()=>anchor,getLookup:()=>active,
  goToPassage(id,details){return new Promise(resolve=>{pending=()=>{const valid=details.validate();if(valid){if(details.anchor)anchor=details.anchor;active=details.lookup??null;f.document.dispatchEvent(new Event('reader:jump'));}resolve(valid);};});}});
 const workspace=mountReaderChatWorkspace({root:f.root,document:f.document,window:f.window,getReader:()=>f.reader,desktopSidebar:true,isCurrent:()=>true,translate:id=>id});
 const errors=[],navigate=(passageId,quote)=>navigateReaderCitation({targetBook:'one',bookId:'one',passageId,reference:{layer:'original',contentVersion:'v1',quote},getReader:()=>f.reader,workspace,chat:{close:()=>workspace.setOpen(false,{history:false})},document:f.document,isCurrent:()=>true,onError:id=>errors.push(id)});
 workspace.setOpen(true,{history:false});anchor={passageId:'p14',offset:84};assert.equal(navigate('p21','sample'),true);
 Object.assign(first,{unloaded:false,original:'This has a sample.'});pending();await Promise.resolve();
 assert.deepEqual(active.origin,original);assert.equal(trigger,'p21');
 assert.equal(navigate('p35','second'),true);pending();await Promise.resolve();
 assert.deepEqual(active.origin,original);
 const group=f.document.body.children.find(x=>x.id==='reader-lookup-actions');
 assert.equal(group.hidden,false);group.children[0].dispatchEvent(new Event('click'));pending();await Promise.resolve();await Promise.resolve();
 assert.deepEqual(anchor,original);assert.equal(group.hidden,true);assert.equal(trigger,'p12');assert.deepEqual(errors,[]);
 workspace.dispose();
});

test('a conversation citation can return to the same answer or stay in the text',async()=>{
 const f=fixture(390);f.workspace.dispose();
 const {document,window,root,reader}=f;
 const book={bookId:'one',contentVersion:'v1',sections:[{paragraphs:[{id:'citation',original:'The exact source.'}]}]};
 let lookup=null,anchor={passageId:'reading',offset:42};
 const reply=document.createElement('article'),trigger=document.createElement('a'),openings=[];
 reply.setAttribute('data-message-id','answer-17');
 trigger.closest=selector=>selector==='[data-message-id]'?reply:null;
 reply.append(trigger);root.append(reply);
 document.getElementById=id=>id==='reader-conversation'?root:null;
 Object.assign(reader,{getBook:()=>book,getOwner:()=> 'owner',getAnchor:()=>anchor,getLookup:()=>lookup,
  async goToPassage(id,{validate,anchor:restored,lookup:next}){
   if(!validate())return false;
   lookup=next||null;anchor=restored||{passageId:id};
   document.dispatchEvent(new Event('reader:jump'));
   return true;
  }});
 const workspace=mountReaderChatWorkspace({root,document,window,getReader:()=>reader,translate:id=>id,isCurrent:()=>true});
 const chat={open(options){openings.push(options);root.open=true;workspace.setOpen(true,{history:false});},
  close(){root.open=false;workspace.setOpen(false,{history:false});document.body.focus();}};
 const visit=()=>{
  root.open=true;workspace.setOpen(true,{history:false});trigger.focus();
  assert.equal(navigateReaderCitation({targetBook:'one',bookId:'one',passageId:'citation',trigger,
   reference:{layer:'original',contentVersion:'v1',quote:'exact source'},getReader:()=>reader,workspace,chat,document,isCurrent:()=>true,onError:assert.fail}),true);
 };
 visit();await Promise.resolve();
 const holder=document.body.children.find(node=>node.id==='reader-lookup-actions');
 assert.equal(holder.children[0].textContent,'reader.lookup.backToAnswer');
 holder.children[0].focus();
 holder.children[0].dispatchEvent(new Event('click'));
 await Promise.resolve();
 assert.deepEqual(anchor,{passageId:'reading',offset:42});
 assert.equal(root.open,true);
 assert.equal(openings[0].messageId,'answer-17');
 assert.equal(document.activeElement,trigger);

 visit();await Promise.resolve();
 holder.children[1].dispatchEvent(new Event('click'));
 await Promise.resolve();
 assert.equal(root.open,false);
 assert.equal(openings.length,1);
 assert.equal(anchor.passageId,'citation');
 workspace.dispose();
});

test('returning to a selected source resolves the exact occurrence and rejects a mismatched range',async()=>{
 const f=fixture(),errors=[],targets=[];
 Object.assign(f.reader,{getBook:()=>({bookId:'one',contentVersion:'v1',sections:[{paragraphs:[{id:'p12',original:'Same. Then Same.'}]}]}),getLookup:()=>null,
  goToPassage:async(id,{part,validate})=>{if(!validate())return false;targets.push({id,start:part.start,end:part.end});return true;}});
 const navigate=(start,end,lookupOrigin)=>navigateReaderCitation({targetBook:'one',bookId:'one',passageId:'p12',reference:{layer:'original',contentVersion:'v1',quote:'Same',start,end},getReader:()=>f.reader,workspace:f.workspace,lookupOrigin,document:f.document,isCurrent:()=>true,onError:id=>errors.push(id)});
 assert.equal(navigate(11,15),true);await Promise.resolve();
 assert.deepEqual(targets,[{id:'p12',start:11,end:15}]);
 assert.equal(navigate(3,7),true);
 assert.deepEqual(errors,['reader.b1.citationInvalid']);
 assert.equal(navigate(11,15,()=>null),true);
 assert.deepEqual(errors,['reader.b1.citationInvalid','reader.b1.citationInvalid']);
 assert.equal(targets.length,1);
 f.workspace.dispose();
});

test('verifying an unloaded exact range keeps the conversation open when the text no longer matches',async()=>{
 const f=fixture(),errors=[],row={id:'p12',unloaded:true};let closed=0,release;
 Object.assign(f.reader,{getBook:()=>({bookId:'one',contentVersion:'v1',sections:[{paragraphs:[row]}]}),getLookup:()=>null,
  ensurePassages:()=>new Promise(resolve=>{release=resolve;}),goToPassage:()=>assert.fail('invalid source must never navigate')});
 const reference={layer:'original',contentVersion:'v1',quote:'Second',start:8,end:14};
 assert.equal(navigateReaderCitation({targetBook:'one',bookId:'one',passageId:'p12',reference,getReader:()=>f.reader,workspace:f.workspace,chat:{close(){closed++;}},document:f.document,isCurrent:()=>true,onError:id=>errors.push(id)}),true);
 assert.equal(closed,0);Object.assign(row,{unloaded:false,original:'It was different.'});release();
 await Promise.resolve();await Promise.resolve();
 assert.equal(closed,0);assert.deepEqual(errors,['reader.b1.citationInvalid']);
 f.workspace.dispose();
});

test('delayed exact lookups are superseded by a newer citation, a reopened conversation, or chapter navigation',async()=>{
 const f=fixture(),moves=[],errors=[],loads=new Map();let closed=0;
 const ids=['older','reopened','latest','moved','superseded'],paragraphs=ids.map(id=>({id,unloaded:true}));
 paragraphs.push({id:'invalid',original:'The passage has different text.'});
 f.document.getElementById=id=>id==='reader-conversation'?f.root:null;
 f.root.open=true;
 Object.assign(f.reader,{getBook:()=>({bookId:'one',contentVersion:'v1',sections:[{paragraphs}]}),getLookup:()=>null,
  ensurePassages:([id])=>new Promise(resolve=>loads.set(id,resolve)),goToPassage:async(id,{validate})=>{if(!validate())return false;moves.push(id);return true;}});
 function request(passageId){
  return navigateReaderCitation({targetBook:'one',bookId:'one',passageId,reference:{layer:'original',contentVersion:'v1',quote:'Exact',start:0,end:5},getReader:()=>f.reader,workspace:f.workspace,chat:{close(){closed++;f.root.open=false;}},document:f.document,isCurrent:()=>true,onError:id=>errors.push(id)});
 }
 async function complete(id){
  Object.assign(paragraphs.find(row=>row.id===id),{unloaded:false,original:'Exact original.'});
  loads.get(id)();await new Promise(setImmediate);
 }
 assert.equal(request('older'),true);
 f.root.open=false;f.root.dispatchEvent(new Event('reading-chat-open'));f.root.open=true;
 assert.equal(request('reopened'),true);
 assert.equal(request('latest'),true);
 await complete('older');await complete('reopened');
 assert.equal(f.root.open,true);assert.equal(closed,0);
 await complete('latest');
 assert.deepEqual(moves,['latest']);assert.equal(closed,1);
 f.root.open=true;
 assert.equal(request('moved'),true);
 f.document.dispatchEvent(new Event('reader:chapter'));
 await complete('moved');
 assert.deepEqual(moves,['latest']);assert.equal(closed,1);assert.deepEqual(errors,[]);
 assert.equal(request('superseded'),true);
 assert.equal(request('invalid'),true);
 await complete('superseded');
 assert.equal(f.root.open,true);assert.equal(closed,1);
 assert.deepEqual(errors,['reader.b1.citationInvalid']);
 f.workspace.dispose();
});

test('stale same-edition translations are consumed and later reading movement defeats deferred navigation',async()=>{
 const f=fixture();const passage={id:'p12',translations:{literal:{text:'新版'}},unloaded:false};
 const errors=[];let finish,moves=0;
 Object.assign(f.reader,{getBook:()=>({bookId:'one',contentVersion:'v1',sections:[{paragraphs:[passage]}]}),getLookup:()=>null,goToPassage:(id,{validate})=>new Promise(resolve=>{finish=()=>{const valid=validate();if(valid)moves++;resolve(valid);};})});
 const navigate=()=>navigateReaderCitation({targetBook:'one',bookId:'one',passageId:'p12',reference:{layer:'literal',contentVersion:'v1',quote:'旧版'},getReader:()=>f.reader,workspace:f.workspace,chat:{close(){}},document:f.document,isCurrent:()=>true,onError:id=>errors.push(id)});
 assert.equal(navigate(),true);assert.equal(finish,undefined);assert.deepEqual(errors,['reader.b1.citationInvalid']);
 passage.unloaded=true;assert.equal(navigate(),true);passage.unloaded=false;finish();await Promise.resolve();
 assert.equal(moves,0);assert.deepEqual(errors,['reader.b1.citationInvalid','reader.b1.citationInvalid']);
 passage.unloaded=true;assert.equal(navigate(),true);f.document.dispatchEvent(new Event('reader:page'));passage.translations.literal.text='旧版';finish();await Promise.resolve();
 assert.equal(moves,0);f.workspace.dispose();
});

test('chapter hydration updates the open conversation only while its workspace owns the handler',()=>{
 const f=fixture();f.workspace.dispose();
 f.root.querySelector=selector=>selector==='[data-excerpt-pending]'?{}:null;
 f.document.getSelection=()=>({isCollapsed:true});
 let updated=0;
 const workspace=mountReaderChatWorkspace({root:f.root,document:f.document,window:f.window,getReader:()=>f.reader,chat:{update(){updated++;}},isCurrent:()=>true});
 const hydrated=()=>f.document.dispatchEvent(new Event('reader:content'));
 hydrated();assert.equal(updated,0);
 f.root.open=true;hydrated();assert.equal(updated,1);
 f.document.dispatchEvent(new Event('selectionchange'));assert.equal(updated,2);
 workspace.dispose();hydrated();assert.equal(updated,2);
});

test('Escape returns from an active source visit only after other reader overlays release it',async()=>{
 const f=fixture(390);f.workspace.dispose();
 const {document,window,reader}=f,origin={passageId:'p0',offset:78},focus=document.createElement('p'),note=document.createElement('aside');
 let lookup={origin},overlay=null,selection='',jumps=[];
 note.hidden=true;
 document.getElementById=id=>id==='p0'?focus:id==='note-panel'?note:null;
 document.querySelector=()=>overlay;
 document.getSelection=()=>selection;
 reader.getLookup=()=>lookup;
 reader.goToPassage=async(id,options)=>{assert.equal(options.validate(),true);jumps.push([id,options.anchor]);lookup=null;return true;};
 const workspace=mountReaderChatWorkspace({root:f.root,document,window,getReader:()=>reader,translate:id=>id,isCurrent:()=>true});
 const holder=document.body.children.find(n=>n.id==='reader-lookup-actions');
 assert.equal(holder.children[0].getAttribute('aria-keyshortcuts'),'Escape');
 overlay=f.root;assert.equal(f.key(document,'Escape').defaultPrevented,false);overlay=null;
 selection='selected text';assert.equal(f.key(document,'Escape').defaultPrevented,false);selection='';
 note.hidden=false;assert.equal(f.key(document,'Escape').defaultPrevented,false);note.hidden=true;
 document.body.dataset.readingImmersive='true';
 assert.equal(f.key(document,'Escape').defaultPrevented,false);
 document.body.dataset.readingImmersive='false';
 document.body.classList.add('has-margin-note');
 assert.equal(f.key(document,'Escape').defaultPrevented,false);
 document.body.classList.remove('has-margin-note');
 const repeat=Object.assign(new Event('keydown',{cancelable:true}),{key:'Escape',repeat:true});
 document.dispatchEvent(repeat);assert.equal(repeat.defaultPrevented,false);
 assert.deepEqual(jumps,[]);
 assert.equal(f.key(document,'Escape').defaultPrevented,true);
 await Promise.resolve();
 assert.deepEqual(jumps,[['p0',origin]]);
 assert.equal(document.activeElement,focus);
 assert.equal(holder.hidden,true);
 assert.equal(f.key(document,'Escape').defaultPrevented,false);
 workspace.dispose();
});

test('one set of lookup controls follows the available narrow reader dock and preserves focus',()=>{
 const f=fixture(390);
 f.workspace.dispose();
 const {document,window,reader}=f;
 const dock=new Element(document),toolbar=new Element(document);
 dock.id='reader-dock';toolbar.id='reader-dock-toolbar';dock.append(toolbar);document.body.append(dock);
 document.getElementById=id=>id==='reader-dock-toolbar'?toolbar:null;
 let active=null;
 reader.getLookup=()=>active;
 let changed=0;
 document.addEventListener('reader:lookup-dock',()=>changed++);
 const workspace=mountReaderChatWorkspace({root:f.root,document,window,getReader:()=>reader,translate:id=>id,isCurrent:()=>true});
 const holder=document.body.children.find(node=>node.id==='reader-lookup-actions');
 active={origin:{passageId:'p12'}};
 document.body.classList.add('has-reader-dock');
 document.dispatchEvent(new Event('reader:dock-availability'));
 assert.deepEqual(dock.children,[holder,toolbar]);
 assert.equal(holder.hidden,false);
 assert.equal(document.head.children.length,0,'the dock supplies the styles');
 assert.equal(changed,1);

 holder.children[0].focus();
 window.innerWidth=1440;window.dispatchEvent(new Event('resize'));
 assert.equal(holder.parentElement,document.body);
 assert.equal(document.activeElement,holder.children[0]);
 assert.equal(document.head.children.length,1,'an undocked visit has fallback styles');
 const failed=document.head.children[0];failed.dispatchEvent(new Event('error'));
 assert.equal(document.head.children.length,0);
 window.dispatchEvent(new Event('online'));
 assert.equal(document.head.children.length,1);
 assert.notEqual(document.head.children[0],failed,'the failed fallback stylesheet can be retried');
 assert.equal(changed,2);

 window.innerWidth=390;window.dispatchEvent(new Event('resize'));
 assert.equal(holder.parentElement,dock);assert.equal(changed,3);
 workspace.setOpen(true,{history:false});
 assert.equal(holder.parentElement,dock);
 assert.equal(changed,3,'reopening the drawer keeps the same dock reservation');
 workspace.setOpen(false,{history:false});

 document.body.dataset.readingImmersive='true';
 document.dispatchEvent(new Event('reader:layout'));
 assert.equal(holder.parentElement,document.body);assert.equal(changed,4);
 document.body.dataset.readingImmersive='false';
 document.dispatchEvent(new Event('reader:layout'));
 assert.equal(holder.parentElement,dock);assert.equal(changed,5);
 active=null;document.dispatchEvent(new Event('reader:jump'));
 assert.equal(holder.hidden,true);assert.equal(changed,6);
 workspace.dispose();
 assert.equal(holder.parentElement,null);
 assert.equal(changed,6);
});

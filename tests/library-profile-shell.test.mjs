import test from 'node:test';
import assert from 'node:assert/strict';

class Element extends EventTarget{
  constructor(tag,id){super();this.tagName=tag;this.id=id;this.isConnected=true;this.children=[];this.attributes={};this.dataset={};this.value='';this.textContent='';this.className='';this.classList={toggle(){},add(){},remove(){}};}
  append(...nodes){for(const node of nodes){if(node.parentElement)node.parentElement.children=node.parentElement.children.filter(child=>child!==node);node.parentElement=this;this.children.push(node);}}
  replaceChildren(...nodes){this.children=[];this.append(...nodes);}
  get options(){return this.children.filter(child=>child.tagName==='option');}
  insertBefore(node,before){this.append(node);this.children=this.children.filter(child=>child!==node);this.children.splice(this.children.indexOf(before),0,node);}
  insertAdjacentElement(position,node){assert.equal(position,'afterend');const siblings=this.parentElement.children;node.parentElement=this.parentElement;siblings.splice(siblings.indexOf(this)+1,0,node);}
  setAttribute(key,value){this.attributes[key]=String(value);}getAttribute(key){return this.attributes[key];}hasAttribute(key){return key in this.attributes;}
  querySelectorAll(selector){const all=this.children.flatMap(child=>[child,...child.querySelectorAll(selector)]);return all.filter(child=>selector==='input'?child.tagName==='input':selector==='[data-icon]'?!!child.dataset.icon:selector==='button[data-hint]'?child.tagName==='button'&&!!child.dataset.hint:false);}
  contains(node){return node===this||this.children.some(child=>child.contains(node));}
  focus(){document.activeElement=this;}
  showModal(){this.open=true;}close(){this.open=false;this.dispatchEvent(new Event('close'));}
}
function fixture(user){
  const doc=new EventTarget(),body=new Element('body'),nodes=new Map();doc.body=body;doc.documentElement=new Element('html');doc.createElement=tag=>{const node=new Element(tag);node.ownerDocument=doc;return node;};doc.createTextNode=text=>{const n=new Element('#text');n.textContent=text;return n;};doc.querySelectorAll=()=>[];
  const add=(id,parent=body)=>{const node=new Element('button',id);nodes.set(id,node);parent.append(node);return node;};
  const header=add('library-sidebar'),footer=new Element('div');header.append(footer);add('library-settings',footer);
  for(const id of ['sidebar-toggle','sidebar-search-open','library-calendar','library-chat-open','book-search'])add(id,header);
  for(const id of ['library-nav-dialog','library-settings-dialog','library-menu','main'])add(id);
  const seek=(root,id)=>root.id===id?root:root.children.map(child=>seek(child,id)).find(Boolean);
  doc.getElementById=id=>nodes.get(id)||seek(body,id);globalThis.document=doc;globalThis.window={addEventListener(){}};globalThis.CustomEvent=class extends Event{constructor(type,options){super(type);this.detail=options?.detail;}};
  const media=new EventTarget();media.matches=false;globalThis.matchMedia=()=>media;globalThis.localStorage={getItem:()=>null,setItem(){}};
  let session={user},logins=0;return {doc,nodes,footer,media,get:id=>doc.getElementById(id),getSession:()=>session,openAuth:()=>logins++,counts:()=>({logins}),switch(user){session={user};}};
}

test('sidebar account shows the real identity beneath settings and opens editable account settings',async()=>{
  const f=fixture({id:'a',displayName:'林读者',email:'lin@example.com',avatarUrl:'https://example.com/me.png'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
  const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});
  const button=f.get('library-account');assert.ok(button,'the sidebar must include a personal account button');assert.equal(f.footer.children.indexOf(button),f.footer.children.indexOf(f.get('library-settings'))+1);
  assert.match(button.getAttribute('aria-label'),/林读者/);assert.match(button.getAttribute('aria-label'),/Account/);
  const texts=button.children.flatMap(child=>[child.textContent,...child.children.map(n=>n.textContent)]).join(' ');assert.match(texts,/林读者/);assert.match(texts,/lin@example.com/);
  button.dispatchEvent(new Event('click'));assert.equal(f.get('library-settings-dialog').open,true);assert.equal(f.get('profile-email').value,'lin@example.com');assert.equal(f.get('profile-email').readOnly,true);
  f.get('sidebar-toggle').dispatchEvent(new Event('click'));assert.equal(f.doc.body.dataset.sidebarCollapsed,'true');assert.match(button.dataset.hint,/林读者/);
  f.switch(null);shell.update();assert.match(button.getAttribute('aria-label'),/Sign in/);button.dispatchEvent(new Event('click'));assert.equal(f.counts().logins,1);
});

test('a failed logout restores its retry target without taking focus from another control',async()=>{
  const f=fixture({id:'a',displayName:'Reader',email:'reader@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
  let reject;
  mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:()=>new Promise((_,no)=>{reject=no;}),onHistory(){},onOpenChat(){},api:async()=>({})});
  f.get('library-account').dispatchEvent(new Event('click'));
  const all=root=>[root,...root.children.flatMap(all)],logout=all(f.get('library-settings-dialog')).find(node=>node.textContent==='Sign out');
  logout.focus();logout.dispatchEvent(new Event('click'));
  const confirmAction=f.get('settings-confirm-action');assert.ok(confirmAction,'signing out asks for one clear confirmation first');assert.ok(!logout.disabled,'nothing runs before the confirmation');
  confirmAction.dispatchEvent(new Event('click'));f.doc.activeElement=f.doc.body;
  reject(Error('暂未退出'));await new Promise(setImmediate);
  assert.equal(logout.disabled,false);assert.equal(f.doc.activeElement===logout,true);
  logout.dispatchEvent(new Event('click'));f.get('settings-confirm-action').dispatchEvent(new Event('click'));const name=f.get('profile-display-name');name.focus();
  reject(Error('仍未退出'));await new Promise(setImmediate);
  assert.equal(f.doc.activeElement===name,true);
});

test('direct data settings entry returns keyboard focus to settings instead of an unfocusable body',async()=>{
 const f=fixture({id:'a',email:'reader@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');f.doc.activeElement=f.doc.body;
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});shell.openSettings('data');f.get('library-settings-dialog').close();assert.equal(f.doc.activeElement,f.get('library-settings'));
});

test('direct settings entry positions the selected tab after the dialog can lay out',async()=>{
 const f=fixture({id:'tab-position'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
 const positions=[],original=f.doc.createElement;
 f.doc.createElement=tag=>{const element=original(tag);element.scrollIntoView=()=>positions.push({id:element.id,open:!!f.get('library-settings-dialog').open});return element;};
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});
 for(const name of ['appearance','data','about']){
  positions.length=0;shell.openSettings(name);
  assert.ok(positions.some(row=>row.id==='settings-tab-'+name&&row.open),'the selected tab must be positioned while its modal has layout');
  f.get('library-settings-dialog').close();
 }
});

test('export choices use native-backed switches and preserve their value through locale updates',async()=>{
 const {requestUiRoute}=await import('../app/ui-locale.mjs');await requestUiRoute('en');
 const f=fixture({id:'export-switch'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let calls=0;
 mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>{calls++;return {};}});
 const all=root=>[root,...root.children.flatMap(all)],host=all(f.get('settings-panel-data')).find(n=>n.className==='account-tools');
 const switches=all(host).filter(n=>n.className==='settings-switch');assert.equal(switches.length,2);
 const input=switches[0].children.find(n=>n.type==='checkbox'),label=all(switches[0]).find(n=>n.className==='settings-switch-label');
 input.checked=true;input.dispatchEvent(new Event('change'));const before=calls;
 try{
  for(const [locale,text]of [['ja','原本ファイルを含める'],['zh-Hans','包含原文件'],['en','Include original files']]){
   await requestUiRoute(locale);assert.equal(label.textContent,text);assert.ok(all(switches[0]).includes(input));assert.equal(input.checked,true);assert.equal(calls,before,'editing export options must not start an export or refresh');
  }
 }finally{await requestUiRoute('en');}
});

test('closing settings returns focus to the visible navigation button when the mobile sidebar is hidden',async()=>{
 const f=fixture({id:'a',email:'reader@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
 f.doc.activeElement=f.doc.body;f.get('library-settings').getClientRects=()=>[];f.get('library-menu').getClientRects=()=>[{}];
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});
 shell.openSettings('account');f.get('library-settings-dialog').close();assert.equal(f.doc.activeElement,f.get('library-menu'));
});

test('shell account labels use a cached account during locale changes without reading the session',async()=>{
 const {requestUiRoute}=await import('../app/ui-locale.mjs');await requestUiRoute('en');const f=fixture({id:'a',displayName:'阅读',email:'literal@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let reads=0;
 const shell=mountLibraryShell({getSession(){reads++;return f.getSession();},openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});await Promise.resolve();const before=reads;
 for(const code of ['ja','zh-Hant','zh-Hans','en']){await requestUiRoute(code);assert.equal(reads,before);shell.updateLabels();assert.equal(reads,before);}
});

test('sidebar locale refresh uses the last real sidebar state without replaying layout or session work',async()=>{
 const {requestUiRoute,t}=await import('../app/ui-locale.mjs');await requestUiRoute('en');
 const f=fixture({id:'sidebar-locale',email:'literal@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let reads=0,calls=0,mediaReads=0,expandedWrites=0;
 const shell=mountLibraryShell({getSession(){reads++;return f.getSession();},openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>{calls++;return {};}});await new Promise(setImmediate);
 const toggle=f.get('sidebar-toggle'),setAttribute=toggle.setAttribute.bind(toggle);toggle.setAttribute=(name,value)=>{if(name==='aria-expanded')expandedWrites++;setAttribute(name,value);};
 let compact=false;Object.defineProperty(f.media,'matches',{get(){mediaReads++;return compact;}});
 try{
  for(const state of ['expanded','collapsed','compact']){
   if(state==='collapsed')toggle.dispatchEvent(new Event('click'));
   if(state==='compact'){compact=true;f.media.dispatchEvent(new Event('change'));}
   const before={reads,calls,mediaReads,expandedWrites,collapsed:f.doc.body.dataset.sidebarCollapsed,expanded:toggle.getAttribute('aria-expanded')},focus=f.get('book-search');focus.focus();
   for(const code of ['ja','zh-Hant','zh-Hans','en']){await requestUiRoute(code);assert.equal(toggle.getAttribute('aria-label'),t(state==='compact'?'shell.sidebar.closeNav':state==='collapsed'?'shell.sidebar.expand':'shell.sidebar.collapse'));assert.equal(toggle.dataset.hint,t(state==='expanded'?'shell.sidebar.collapse':'shell.sidebar.expand'));assert.deepEqual({reads,calls,mediaReads,expandedWrites,collapsed:f.doc.body.dataset.sidebarCollapsed,expanded:toggle.getAttribute('aria-expanded')},before);assert.equal(f.doc.activeElement,focus);assert.equal(f.get('sidebar-toggle'),toggle);}
  }
 }finally{await requestUiRoute('en');}
});

test('settings privacy link follows the authored locale at creation and in place on later commits',async()=>{
 const {requestUiRoute}=await import('../app/ui-locale.mjs');await requestUiRoute('ja');const f=fixture({id:'privacy-owner'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
 mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});
 const all=root=>[root,...root.children.flatMap(all)],privacy=all(f.get('library-settings-dialog')).find(n=>n.tagName==='a'&&/(?:^|\/)privacy(?:[?#]|$)/.test(n.href));
 try{assert.equal(privacy.href,'/ja/privacy');for(const [code,path]of [['zh-Hant','/zh-hant/privacy'],['zh-Hans','/zh-hans/privacy'],['en','/privacy'],['ja','/ja/privacy']]){await requestUiRoute(code);assert.equal(privacy.href,path);assert.equal(all(f.get('library-settings-dialog')).includes(privacy),true);}}
 finally{await requestUiRoute('en');}
});

for(const outcome of ['failure','success'])test('retained logout '+outcome+' relabels in place without replaying logout or account updates',async()=>{
 const {requestUiRoute,t}=await import('../app/ui-locale.mjs');await requestUiRoute('en');const f=fixture({id:'logout-locale',email:'literal@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let finish,logouts=0,reads=0,calls=0;
 const shell=mountLibraryShell({getSession(){reads++;return f.getSession();},openAuth:f.openAuth,onLogout:()=>{logouts++;return new Promise((resolve,reject)=>{finish=()=>{if(outcome==='success'){f.switch(null);resolve();}else reject(Error('opaque remote failure'));};});},onHistory(){},onOpenChat(){},api:async()=>{calls++;return {};}});shell.openSettings('account');await new Promise(setImmediate);
 const all=root=>[root,...root.children.flatMap(all)],logout=all(f.get('library-settings-dialog')).find(n=>n.textContent===t('shell.account.logout')),status=all(f.get('library-settings-dialog')).find(n=>n.className==='settings-status');logout.focus();logout.dispatchEvent(new Event('click'));f.get('settings-confirm-action').dispatchEvent(new Event('click'));
 try{const pending={reads,calls};await requestUiRoute('ja');assert.equal(logout.disabled,true);assert.equal(logout.textContent,t('shell.account.loggingOut'));assert.equal(f.doc.activeElement,logout);assert.deepEqual({reads,calls},pending);assert.equal(logouts,1);finish();await new Promise(setImmediate);assert.equal(status.textContent,t(outcome==='success'?'shell.account.loggedOut':'ui.generic.error'));
  const before={reads,calls},focus=f.doc.activeElement;for(const code of ['zh-Hant','zh-Hans','en','ja']){await requestUiRoute(code);assert.equal(status.textContent,t(outcome==='success'?'shell.account.loggedOut':'ui.generic.error'));assert.equal(all(f.get('library-settings-dialog')).includes(status),true);assert.equal(f.doc.activeElement,focus);assert.equal(logout.disabled,false);assert.equal(logouts,1);assert.deepEqual({reads,calls},before);}
  f.switch({id:'next-owner'});shell.update();assert.equal(status.textContent,'');await requestUiRoute('en');assert.equal(status.textContent,'');
 }finally{await requestUiRoute('en');}
});

// ---- GET-201 settings shell ----
test('the settings header states the selected tab in one contextual line',async()=>{
 const {t}=await import('../app/ui-locale.mjs');const f=fixture({id:'a',email:'reader@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});
 shell.openSettings('data');
 const description=f.get('settings-description');
 assert.ok(description,'the header carries exactly one description line');assert.equal(description.textContent,t('shell.settings.tabDescription.data'));
 shell.openSettings('daily-reading');assert.equal(description.textContent,t('shell.settings.tabDescription.daily-reading'));
 assert.equal(f.get('settings-panel-data').hidden,true);
 assert.equal(f.get('settings-panel-daily-reading').hidden,false);
});

test('appearance keeps native theme radios as value owners and one labelled language group',async()=>{
 const {getSiteAppearance}=await import('../app/site-appearance.mjs');const f=fixture({id:'a',email:'reader@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>({})});shell.openSettings('appearance');
 const all=root=>[root,...root.children.flatMap(all)],dialog=f.get('library-settings-dialog');
 const radios=all(dialog).filter(n=>n.tagName==='input'&&n.type==='radio'&&n.name==='site-appearance');
 assert.deepEqual(radios.map(r=>r.value),['system','paper','night']);
 assert.equal(all(dialog).filter(n=>n.tagName==='input'&&n.type==='radio'&&!String(n.name||'').startsWith('site-appearance')).length>=4,true,'the language choices keep their own radio group');
 assert.equal(radios.some(r=>r.checked),true,'the current device preference is visible');
 const cards=all(dialog).filter(n=>String(n.className).split(' ').includes('appearance-card'));
 assert.equal(cards.length,3);
 assert.equal(cards.every(card=>all(card).some(n=>String(n.className).includes('theme-preview'))),true,'each choice shows a real page preview');
 assert.equal(all(dialog).filter(n=>String(n.className).includes('settings-group')).length>=2,true,'theme and language are separate groups');
 assert.equal(all(dialog).some(n=>String(n.className).includes('ui-locale-choices')),true,'the shared language group mounts once');
 const night=radios.find(r=>r.value==='night');night.checked=true;night.dispatchEvent(new Event('change'));
 assert.equal(getSiteAppearance(),'night','one native change event moves the device preference');
 // preview headings are readable copy: they relabel in place on a language commit
 const {requestUiRoute,t}=await import('../app/ui-locale.mjs');
 await requestUiRoute('en');
 const headings=()=>all(dialog).filter(n=>String(n.className).split(' ').includes('preview-heading'));
 assert.equal(headings().length,2,'single-tone previews carry a heading; the system split stays decorative');
 for(const node of headings())assert.equal(node.textContent,t('shell.appearance.'+(node.textContent===t('shell.appearance.paper')?'paper':'night')));
 const before=headings().map(node=>node.textContent);
 await requestUiRoute('ja');
 const after=headings().map(node=>node.textContent);
 assert.notDeepEqual(after,before,'preview headings follow the language commit');
 await requestUiRoute('en');
});

test('the logout confirmation is bound to the account it was opened for',async()=>{
 const f=fixture({id:'account-a',email:'a@example.invalid'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let logouts=0;
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{logouts++;},onHistory(){},onOpenChat(){},api:async()=>({})});
 shell.openSettings('account');
 const all=root=>[root,...root.children.flatMap(all)],logout=all(f.get('library-settings-dialog')).find(node=>node.textContent==='Sign out');
 logout.dispatchEvent(new Event('click'));
 f.switch({id:'account-b'}); // session changed while the confirmation waits
 f.get('settings-confirm-action').dispatchEvent(new Event('click'));
 assert.equal(logouts,0,'an old confirmation never signs the new account out');
 logout.dispatchEvent(new Event('click'));
 f.get('settings-confirm-action').dispatchEvent(new Event('click'));
 assert.equal(logouts,1,'the matching confirmation still signs out exactly once');
});


for(const change of ['ABA','clear','parent-close'])test('logout confirmation is withdrawn after '+change,async()=>{
 const {requestUiRoute,t}=await import('../app/ui-locale.mjs');await requestUiRoute('en');const f=fixture({id:'A'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let logouts=0;
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>logouts++,onHistory(){},onOpenChat(){},api:async()=>({})});shell.openSettings('account');
 const all=root=>[root,...root.children.flatMap(all)],logout=all(f.get('library-settings-dialog')).find(n=>n.textContent===t('shell.account.logout'));logout.dispatchEvent(new Event('click'));
 const action=f.get('settings-confirm-action');
 if(change==='ABA'){f.switch({id:'B'});shell.update();f.switch({id:'A'});shell.update();}
 if(change==='clear')shell.clear();if(change==='parent-close')f.get('library-settings-dialog').close();
 action.dispatchEvent(new Event('click'));assert.equal(logouts,0);
});


test('reading preferences lead with the main form while source controls stay in a closed disclosure',async()=>{
 const {requestUiRoute,t}=await import('../app/ui-locale.mjs');await requestUiRoute('en');
 const {initialPreferenceMemory}=await import('../app/preference-memory-codec.mjs');
 const f=fixture({id:'preferences-owner'}),{mountLibraryShell}=await import('../app/library-shell.mjs');
 const memory=initialPreferenceMemory();memory.sources.mode={source:'settings',at:'2026-10-23T00:00:00Z'};
 f.getSession().preferenceMemory={revision:1,preferences:{mode:'parallel'},memory};
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async()=>f.getSession().preferenceMemory});
 shell.openSettings('reading-habits');await new Promise(setImmediate);
 const all=root=>[root,...root.children.flatMap(all)],panel=f.get('settings-panel-reading-habits'),form=panel.children.find(n=>n.tagName==='form'),details=panel.children.find(n=>n.tagName==='details');
 assert.ok(form,'the ordinary settings remain directly available');assert.ok(details,'source management has a separate disclosure');
 assert.equal(panel.children.indexOf(form)<panel.children.indexOf(details),true,'the main form comes first');assert.equal(!!details.open,false,'advanced management starts closed');
 assert.equal(details.children[0].tagName,'summary');assert.equal(details.children[0].textContent,'Reading topics and preference management');
 assert.ok(all(details).some(n=>n.id==='memory-setting-mode'),'the original source control is retained');
 assert.ok(all(details).some(n=>n.tagName==='button'&&n.textContent===t('memory.delete')),'source deletion remains available inside');
 const summary=details.children[0];details.open=true;
 try{for(const code of ['zh-Hans','zh-Hant','ja','en']){await requestUiRoute(code);assert.equal(details.children[0],summary);assert.equal(summary.textContent,t('shell.preferences.advanced'));assert.equal(details.open,true,'language changes preserve the disclosure state');}}
 finally{await requestUiRoute('en');}
});

test('privacy settings clear old owner grants while a new account loads',async()=>{
 const f=fixture({id:'a'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let release;
 const shell=mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async url=>{if(url==='/api/account/privacy')return f.getSession().user.id==='a'?{revision:'2026-11-10',stateVersion:0,grants:{readingAI:true,speech:false,transcription:false},deletion:null}:new Promise(resolve=>{release=resolve;});return {};}});
 await new Promise(resolve=>setTimeout(resolve,0));assert.equal(f.get('account-privacy-readingAI').checked,true);
 f.switch({id:'b'});shell.update();assert.equal(f.get('account-privacy-readingAI').checked,false);assert.equal(f.get('account-privacy-readingAI').disabled,true);
 release({revision:'2026-11-10',stateVersion:0,grants:{readingAI:false,speech:true,transcription:false},deletion:null});await new Promise(resolve=>setTimeout(resolve,0));assert.equal(f.get('account-privacy-readingAI').checked,false);assert.equal(f.get('account-privacy-speech').checked,true);
});

test('stale privacy save reloads revoked sibling grants without retrying the stale write',async()=>{
 const f=fixture({id:'a'}),{mountLibraryShell}=await import('../app/library-shell.mjs');let writes=0,version=0;
 mountLibraryShell({getSession:f.getSession,openAuth:f.openAuth,onLogout:async()=>{},onHistory(){},onOpenChat(){},api:async(url,data)=>{if(url!=='/api/account/privacy')return {};if(data){writes++;assert.equal(data.stateVersion,0);version=1;throw Object.assign(Error('conflict'),{status:409});}return {revision:'2026-11-10',stateVersion:version,grants:{readingAI:version===0,speech:false,transcription:false},deletion:null};}});
 await new Promise(resolve=>setTimeout(resolve,0));const input=f.get('account-privacy-speech');input.checked=true;input.dispatchEvent(new Event('change'));await new Promise(resolve=>setTimeout(resolve,0));assert.equal(writes,1);assert.equal(input.checked,false);assert.equal(f.get('account-privacy-readingAI').checked,false);assert.equal(input.disabled,false);
});

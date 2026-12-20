import test from 'node:test';
import assert from 'node:assert/strict';
import {mountLibraryFeeds} from '../app/library-feeds.mjs';
import {requestUiRoute,t as uiText} from '../app/ui-locale.mjs';
import {setTimeout as delay} from 'node:timers/promises';

const waitFor=async(predicate,description)=>{const deadline=Date.now()+5000;while(!predicate()){assert.ok(Date.now()<deadline,'Timed out waiting for '+description);await delay(5);}};

test.beforeEach(()=>requestUiRoute('zh-Hans'));
test.afterEach(()=>requestUiRoute('en'));

class Node extends EventTarget{
  constructor(tag){super();this.tagName=tag;this.children=[];this.attrs={};this.dataset={};this.className='';this.hidden=false;this.disabled=false;this.open=false;this.parentElement=null;}
  get textContent(){return this._text??'';}
  set textContent(value){this._text=String(value);}
  append(...nodes){for(const node of nodes){node.parentElement=this;this.children.push(node);}}
  replaceChildren(...nodes){this.children=[];this.append(...nodes);}
  setAttribute(k,v){this.attrs[k]=String(v);}
  getAttribute(k){return k in this.attrs?this.attrs[k]:null;}
  removeAttribute(k){delete this.attrs[k];}
  all(predicate){const out=[];const walk=node=>{for(const child of node.children){if(predicate(child))out.push(child);walk(child);}};walk(this);return out;}
  querySelectorAll(selector){
    if(selector.includes('[data-ui]'))return [];
    if(selector==='details[open]')return this.all(node=>node.tagName==='details'&&node.open);
    return [];
  }
  querySelector(selector){
    if(selector.startsWith('.'))return this.all(node=>node.className.split(' ').includes(selector.slice(1)))[0]||null;
    return this.all(node=>node.tagName===selector)[0]||null;
  }
  showModal(){this.open=true;}
  close(){this.open=false;}
  dispatchClick(){if(!this.disabled)this.dispatchEvent(new Event('click'));}
}
const el=(tag,text)=>{const node=new Node(tag);if(text!==undefined)node.textContent=text;return node;};
const feedFor=(url,entries=[])=>({url,title:new URL(url).hostname,entries});
const KEY='leafhour:reading-feeds:alice';

function makeStorage(){
  const data=new Map();
  return {
    fail:false,
    getItem(key){return data.has(key)?data.get(key):null;},
    setItem(key,value){if(this.fail)throw Error('quota');data.set(key,String(value));},
    removeItem(key){data.delete(key);},
    urls(){return JSON.parse(data.get(KEY)||'[]').map(feed=>feed.url);},
    raw(){return data.get(KEY)??null;}
  };
}

function makeTab(storage){
  const doc={createElement:tag=>el(tag)};
  const ids={};
  const add=id=>{const node=el('div');node.id=id;ids[id]=node;return node;};
  const trigger=add('feed-open'),label=el('span');label.className='sidebar-label';trigger.append(label);
  const latest=add('feed-latest');latest.append(el('strong'));
  const dialog=add('feed-dialog'),list=add('feed-list'),status=add('feed-status');
  add('upload-button');
  doc.getElementById=id=>ids[id]||null;
  const listeners=[];
  const window={addEventListener(type,fn){if(type==='storage')listeners.push(fn);},removeEventListener(){}};
  const tab={doc,ids,list,dialog,status,storage,ownerScope:{capture:()=>({owner:'alice',revision:1}),isCurrent:()=>true}};
  tab.api=async(url,body)=>{
    if(url!=='/api/library/feeds/read')throw Error('unexpected '+url);
    return feedFor(body.url);
  };
  tab.act=fn=>{const before=globalThis.document;globalThis.document=doc;try{return fn();}finally{globalThis.document=before;}};
  tab.deliver=()=>tab.act(()=>{for(const fn of [...listeners])fn({key:KEY,newValue:storage.getItem(KEY)});});
  tab.mount=()=>tab.act(()=>mountLibraryFeeds({
    api:(url,body)=>tab.api(url,body),ownerScope:tab.ownerScope,storage,window,document:doc,
    ensureUser:()=>true,closeNavigation(){},choose(){},onOpen(){},onChange(){}
  }));
  tab.openDialog=()=>tab.act(()=>trigger.dispatchClick());
  tab.group=url=>tab.list.children.find(group=>group.dataset.url===url);
  tab.action=(url,index)=>tab.group(url).children.find(node=>node.className==='feed-actions').children[index];
  return tab;
}

test('two tabs keep each other\'s subscriptions when adding and removing feeds',async()=>{
  const storage=makeStorage();
  const a=makeTab(storage),b=makeTab(storage);
  const feedsA=a.mount(),feedsB=b.mount();
  a.act(()=>feedsA.adopt('alice'));
  b.act(()=>feedsB.adopt('alice'));
  b.openDialog();

  const first='https://alice.example/feed.xml',second='https://books.example/rss';
  await a.act(()=>feedsA.subscribe(first,feedFor(first)));
  assert.deepEqual(storage.urls(),[first]);
  // The other tab hears the storage event and repaints its open list.
  b.deliver();
  assert.ok(b.group(first),'second tab shows the feed added by the first');
  assert.equal(b.status.textContent,'');

  // The second tab writes its own feed from storage instead of a stale list.
  await b.act(()=>feedsB.subscribe(second,feedFor(second)));
  assert.deepEqual(storage.urls().sort(),[first,second].sort());

  // Removing the first feed from the second tab keeps the other subscription.
  await b.act(async()=>{
    b.action(first,2).dispatchClick();
    await Promise.resolve();
  });
  assert.deepEqual(storage.urls(),[second]);
  assert.equal(b.group(first),undefined);
  a.deliver();
  a.openDialog();
  assert.equal(a.group(first),undefined);
  assert.ok(a.group(second),'first tab shows the remaining subscription');
});

test('a refresh in one tab keeps feeds added or removed by another tab',async()=>{
  const storage=makeStorage();
  const a=makeTab(storage),b=makeTab(storage);
  const feedsA=a.mount(),feedsB=b.mount();
  a.act(()=>feedsA.adopt('alice'));
  b.act(()=>feedsB.adopt('alice'));
  const existing='https://alice.example/feed.xml',added='https://books.example/rss';
  await a.act(()=>feedsA.subscribe(existing,feedFor(existing)));
  b.deliver();

  // Tab A adds a subscription; tab B refreshes the original before processing
  // the storage event. The refresh must not overwrite the newest list.
  await a.act(()=>feedsA.subscribe(added,feedFor(added)));
  b.openDialog();
  await b.act(async()=>{b.action(existing,1).dispatchClick();await Promise.resolve();});
  assert.deepEqual(storage.urls().sort(),[existing,added].sort());

  // A refresh that finishes after another tab removed the feed must not
  // bring the removed subscription back.
  const slow='https://slow.example/feed.xml';
  let release;
  const gate=new Promise(resolve=>{release=resolve;});
  b.api=async(url,body)=>{
    if(url!=='/api/library/feeds/read')throw Error('unexpected '+url);
    if(body.url===slow)await gate;
    return feedFor(body.url);
  };
  await a.act(()=>feedsA.subscribe(slow,feedFor(slow)));
  b.deliver();
  b.openDialog();
  b.act(()=>b.action(slow,1).dispatchClick());
  await waitFor(()=>b.action(slow,1).disabled===true&&b.status.textContent===uiText('feeds.working'),'refresh to start');
  const remaining=JSON.parse(storage.raw()).filter(feed=>feed.url!==slow);
  storage.setItem(KEY,JSON.stringify(remaining));
  b.deliver();
  assert.equal(b.group(slow),undefined);
  release();
  await waitFor(()=>b.status.textContent==='','refresh to finish');
  assert.deepEqual(storage.urls().sort(),[existing,added].sort());
  assert.equal(b.status.textContent,'');
});

test('a storage write failure reports an unsaved subscription without changing feeds',async()=>{
  const storage=makeStorage();
  const a=makeTab(storage);
  const feeds=a.mount();
  a.act(()=>feeds.adopt('alice'));
  storage.fail=true;
  const url='https://alice.example/feed.xml';
  const result=await a.act(()=>feeds.subscribe(url,feedFor(url)));
  assert.equal(result,null);
  assert.equal(a.status.textContent,uiText('feeds.unsaved'));
  assert.equal(feeds.has(url),false);
});

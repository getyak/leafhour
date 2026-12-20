import {readingBookUrl} from './library-workspace.mjs';
import {t,onUiLocaleChange,bindUi,uiHref,getUiLocale} from './ui-locale.mjs';

const safeUrl=value=>{
  try{
    const url=new URL(value);
    return url.protocol==='https:'&&!url.username&&!url.password&&!url.port;
  }catch{return false;}
};
export function validFeed(feed){
  return safeUrl(feed?.url)&&typeof feed.title==='string'&&Array.isArray(feed.entries)&&
    feed.entries.every(row=>safeUrl(row?.url)&&typeof row.title==='string');
}
const refreshInterval=15*60*1000;
export function youtubeLink(value){
  try{
    const url=new URL(value);
    if(!safeUrl(value))return null;
    const id=url.hostname==='youtu.be'?url.pathname.slice(1).replace(/\/$/,''):
      ['www.youtube.com','youtube.com','m.youtube.com'].includes(url.hostname)&&
      (url.pathname==='/watch'?url.searchParams.get('v'):url.pathname.match(/^\/(?:shorts|live|embed)\/([\w-]{11})\/?$/)?.[1]);
    return id&&/^[\w-]{11}$/.test(id)?'https://www.youtube.com/watch?v='+id:null;
  }catch{return null;}
}
const keyFor=value=>youtubeLink(value)||value;
const kindFor=url=>/^(?:(?:www\.|m\.)?(?:youtube|bilibili)\.com|youtu\.be)$/.test(new URL(url).hostname)?'transcript':'article';

export function mountLibraryFeeds({api,ownerScope,storage,ensureUser,closeNavigation,choose,onOpen,onChange,window=globalThis.window,document=globalThis.document}){
  const $=id=>document.getElementById(id);
  const trigger=$('feed-open'),latest=$('feed-latest'),dialog=$('feed-dialog'),list=$('feed-list');
  let known=new Map(),key='',feeds=[],pending=new Set(),failed=new Set(),message='',selected='';
  bindUi(dialog);
  bindUi(latest);
  trigger.hidden=false;
  $('upload-button').hidden=true;
  const node=(tag,text)=>{
    const el=document.createElement(tag);
    el.textContent=text;
    return el;
  };
  function button(label,action){
    const el=node('button',t(label));
    el.type='button';
    el.addEventListener('click',action);
    return el;
  }
  function paint(){
    trigger.dataset.hint=trigger.querySelector('.sidebar-label').textContent=t('feeds.title');
    trigger.setAttribute('aria-label',t('feeds.title'));
    const newest=feeds.map(feed=>({feed,entry:feed.entries.find(entry=>!known.has(keyFor(entry.url)))}))
      .filter(row=>row.entry)
      .sort((a,b)=>(Date.parse(b.entry.publishedAt)||0)-(Date.parse(a.entry.publishedAt)||0))[0];
    latest.hidden=!newest;
    latest.querySelector('strong').textContent=newest?newest.feed.title+' · '+newest.entry.title:'';
    latest.onclick=()=>open(newest?.feed.url);
    $('feed-status').textContent=message?t(message):feeds.some(feed=>pending.has(feed.url))?t('feeds.working'):'';
    onChange?.();
    if(!dialog.open)return;
    const expanded=new Set([...list.querySelectorAll('details[open]')].map(el=>el.dataset.url));
    list.replaceChildren();
    const dateFormat=new Intl.DateTimeFormat(getUiLocale(),{month:'short',day:'numeric'});
    for(const feed of feeds){
      const group=document.createElement('details'),heading=node('summary',feed.title),actions=node('div','');
      group.dataset.url=feed.url;
      group.open=expanded.has(feed.url)||selected===feed.url;
      actions.className='feed-actions';
      const refresh=button('feeds.refresh',()=>load(feed.url,feed));
      refresh.disabled=pending.has(feed.url);
      const remove=button('feeds.remove',()=>{
        const stored=readStored()??feeds;
        if(writeFeeds(stored.filter(row=>row.url!==feed.url)))failed.delete(feed.url);
        paint();
      });
      actions.append(node('span',new URL(feed.url).hostname),refresh,remove);
      group.append(heading,actions);
      if(failed.has(feed.url))group.append(node('p',t('feeds.failed')));
      if(!feed.entries.length)group.append(node('p',t('feeds.empty')));
      for(const entry of feed.entries){
        const row=node('div',''),link=node('a',entry.title+' ↗'),kind=kindFor(entry.url);
        link.href=entry.url;
        link.target='_blank';
        link.rel='noopener noreferrer';
        row.className='feed-entry';
        if(Number.isFinite(Date.parse(entry.publishedAt))){
          const time=node('time',dateFormat.format(new Date(entry.publishedAt)));
          time.dateTime=entry.publishedAt;
          time.title=new Date(entry.publishedAt).toLocaleString(getUiLocale());
          row.append(time);
        }
        const saved=known.get(keyFor(entry.url));
        row.append(link,button(saved?saved.resume?.passageId?'dash.read.continue':'desk.open':kind==='article'?'feeds.choose':youtubeLink(entry.url)?'youtube.preview':'feeds.paste',()=>{
          dialog.close();
          if(saved)location.assign(uiHref(readingBookUrl(saved)));
          else choose(entry);
        }));
        group.append(row);
      }
      list.append(group);
    }
    selected='';
  }
  function parseStored(raw){
    try{
      const parsed=raw?JSON.parse(raw):[];
      return Array.isArray(parsed)?parsed.filter(validFeed):null;
    }catch{return null;}
  }
  // Storage is the shared source of truth: another tab may have added or
  // removed a subscription since this tab last painted.
  function readStored(){
    if(!key)return [];
    try{return parseStored(storage.getItem(key));}
    catch{return null;}
  }
  function writeFeeds(next){
    try{
      if(next.length)storage.setItem(key,JSON.stringify(next));
      else storage.removeItem(key);
      feeds=next;
      message='';
      return true;
    }catch{
      message='feeds.unsaved';
      return false;
    }
  }
  function storeChanged(event){
    if(!key||event.key!==key)return;
    const next=parseStored(event.newValue);
    if(next===null){message='feeds.unsaved';paint();return;}
    feeds=next;
    for(const url of [...failed])if(!next.some(feed=>feed.url===url))failed.delete(url);
    paint();
  }
  async function load(url,prior,preview){
    if(!key||pending.has(url))return;
    const ticket=ownerScope.capture();
    pending.add(url);
    message='';
    paint();
    try{
      const feed=preview||await api('/api/library/feeds/read',{url},ticket);
      if(!ownerScope.isCurrent(ticket))return;
      if(!validFeed(feed))throw Error();
      const stored=readStored();
      if(stored===null){message='feeds.unsaved';return null;}
      // A subscription removed in another tab must not come back when this
      // tab's refresh or subscribe request finishes.
      if(prior&&!stored.some(row=>row.url===prior.url))return;
      const snapshot={...feed,checked:Date.now()};
      const next=stored.filter(row=>row.url!==feed.url);
      const index=prior?stored.findIndex(row=>row.url===prior.url):-1;
      next.splice(index<0?0:index,0,snapshot);
      if(writeFeeds(next)){
        failed.delete(url);
        if(!prior)selected=feed.url;
        return feed.url;
      }
      return null;
    }catch(error){
      if(ownerScope.isCurrent(ticket)){
        if(prior)failed.add(url);
        else throw error;
      }
    }finally{
      if(ownerScope.isCurrent(ticket)){
        pending.delete(url);
        paint();
      }
    }
  }
  function open(url){
    closeNavigation();
    if(!ensureUser()||!key)return;
    const stored=readStored();
    if(stored!==null)feeds=stored;
    selected=url||feeds[0]?.url;
    onOpen?.();
    dialog.showModal();
    paint();
  }
  trigger.addEventListener('click',()=>open());
  onUiLocaleChange(paint);
  window?.addEventListener?.('storage',storeChanged);
  function reset(){
    key=message=selected='';
    pending=new Set();
    failed=new Set();
    feeds=[];
    known.clear();
    if(dialog.open)dialog.close();
    list.replaceChildren();
    paint();
  }
  function adopt(id){
    if(!id||key)return;
    key='leafhour:reading-feeds:'+id;
    try{feeds=JSON.parse(storage.getItem(key)||'[]').filter(validFeed);}
    catch{message='feeds.unsaved';}
    paint();
    const ticket=ownerScope.capture();
    // Refresh sequentially, without blocking the shelf. Never resurrect a
    // removed subscription or finish work under a different account.
    void (async()=>{
      for(const feed of feeds){
        if(!ownerScope.isCurrent(ticket))break;
        if(feeds.includes(feed)&&Date.now()-feed.checked>refreshInterval)await load(feed.url,feed);
      }
    })();
  }
  paint();
  function update(books){
    known=new Map(books.filter(book=>book.visibility==='private'&&book.source?.url).map(book=>[keyFor(book.source.url),book]));
    if(feeds.length)paint();
  }
  return {
    reset,adopt,update,
    has:url=>feeds.some(feed=>feed.url===url),
    subscribe:(url,preview)=>load(url,null,preview)
  };
}

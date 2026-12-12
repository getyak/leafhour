import {books} from './public-shelf-catalog.mjs';
import {publicShelfLinks} from './shelf-links.mjs';
import {bookCoverLabel,paintBookCover} from './book-binding.mjs';
import {browserUiLocale,isUiLocale} from './ui-locale-codec.mjs';

// The public surface has no session, account, storage or analytics dependencies.
const copy={
  en:{
    name:'Shared shelf',language:'Language',loading:'Opening the shelf…',retry:'Try again',
    missing:'This link is invalid or the shelf is no longer shared.',failed:'Couldn’t open this shelf. Check your connection and try again.',
    count:n=>n===1?'1 book':n+' books',open:'Open shelf',previous:'Previous books',next:'Next books',
    copy:'Copy link',embed:'Copy embed code',share:'Share',close:'Close',
    copied:'Link copied.',embedded:'Embed code copied.',fallback:'System sharing unavailable. Link copied.',
    manual:'Copy the shelf link below.',manualEmbed:'Copy the embed code below.'
  },
  'zh-Hans':{
    name:'共享书架',language:'语言',loading:'正在打开书架…',retry:'重试',
    missing:'链接无效，或这个书架已停止分享。',failed:'暂时无法打开书架，请检查网络后重试。',
    count:n=>n+' 本书',open:'打开书架',previous:'上一组书',next:'下一组书',
    copy:'复制链接',embed:'复制嵌入码',share:'分享',close:'关闭',
    copied:'已复制书架链接。',embedded:'已复制嵌入代码。',fallback:'系统分享不可用，已复制链接。',
    manual:'请手动复制下方的书架链接。',manualEmbed:'请手动复制下方的嵌入代码。'
  },
  'zh-Hant':{
    name:'共享書架',language:'語言',loading:'正在開啟書架…',retry:'重試',
    missing:'連結無效，或這個書架已停止分享。',failed:'暫時無法開啟書架，請檢查網路後再試。',
    count:n=>n+' 本書',open:'開啟書架',previous:'上一組書',next:'下一組書',
    copy:'複製連結',embed:'複製嵌入碼',share:'分享',close:'關閉',
    copied:'已複製書架連結。',embedded:'已複製嵌入程式碼。',fallback:'無法使用系統分享，已複製連結。',
    manual:'請手動複製下方的書架連結。',manualEmbed:'請手動複製下方的嵌入程式碼。'
  },
  ja:{
    name:'共有の本棚',language:'言語',loading:'本棚を開いています…',retry:'もう一度試す',
    missing:'リンクが無効か、本棚の共有が終了しています。',failed:'本棚を開けませんでした。接続を確認して、もう一度お試しください。',
    count:n=>n+'冊',open:'本棚を開く',previous:'前の本',next:'次の本',
    copy:'リンクをコピー',embed:'埋め込みコードをコピー',share:'共有',close:'閉じる',
    copied:'リンクをコピーしました。',embedded:'埋め込みコードをコピーしました。',fallback:'システム共有が使えないため、リンクをコピーしました。',
    manual:'下のリンクをコピーしてください。',manualEmbed:'下の埋め込みコードをコピーしてください。'
  }
};

const catalog=new Map(books.map(book=>[book.id,book]));
const validText=(value,max)=>typeof value==='string'&&[...value].length<=max&&
  !/[\p{Cc}\p{Cs}\p{Zl}\p{Zp}\u202a-\u202e\u2066-\u2069]/u.test(value);

export function shelfId(search){
  return /^\?id=([A-Za-z0-9_-]{22,64})$/.exec(search)?.[1]||null;
}

// All display data for a book must come from the local public catalog.
// Reject a withdrawn edition as a whole rather than showing a partial list.
export function publicProject(data,id){
  if(typeof id!=='string'||shelfId('?id='+id)!==id)return null;
  const row=data?.project;
  if(!row||row.id!==id||!validText(row.title,64)||!row.title.trim()||!validText(row.byline,40))return null;
  if(!Array.isArray(row.ids)||!row.ids.length||row.ids.length>24||new Set(row.ids).size!==row.ids.length)return null;
  const selection=[];
  for(const key of row.ids){
    const book=catalog.get(key);
    if(!book||!/^\/book-covers\/[a-z0-9-]+-(?:320|640)\.webp\?v=[a-f0-9]{12}$/.test(book.cover))return null;
    selection.push(book);
  }
  return {title:row.title.trim(),byline:row.byline.trim(),books:selection};
}

function bookItem(doc,book,locale,embed){
  const item=doc.createElement('li'),link=doc.createElement('a');
  const edition={bookId:book.id,visibility:'public',author:book.author,title:{zh:book.title,en:book.originalTitle}};
  const label=bookCoverLabel(edition,locale);
  const cover=doc.createElement('div'),title=doc.createElement('h2'),author=doc.createElement('p');
  cover.className='cover';cover.setAttribute('aria-hidden','true');
  paintBookCover(cover,edition,{locale});
  link.href='/read?book='+encodeURIComponent(book.id);
  link.rel='noopener noreferrer';link.setAttribute('referrerpolicy','no-referrer');
  if(embed)link.target='_blank';
  title.textContent=label.title;author.textContent=label.author;
  if(embed)link.title=[label.title,label.author].filter(Boolean).join(' · ');
  link.append(cover,title,author);item.append(link);
  return item;
}

function mountSharing(get,nav,links,project,strings,signal){
  const field=get('copy-value'),manual=get('manual'),feedback=get('feedback');
  let generation=0,trigger;
  function reset(){
    generation++;
    manual.hidden=true;field.value='';feedback.textContent='';
  }
  function dismiss(){reset();trigger?.focus({preventScroll:true});}
  async function perform(action,event){
    if(!project())return;
    reset();
    const current=generation;
    trigger=event.currentTarget;
    const value=action==='embed'?links.iframe:links.url;
    if(action==='share'&&nav.share){
      try{await nav.share({title:project().title,url:links.url});return;}
      catch(error){if(error?.name==='AbortError'||generation!==current)return;}
    }
    try{
      await nav.clipboard.writeText(value);
      if(current===generation)feedback.textContent=strings()[action==='embed'?'embedded':action==='share'?'fallback':'copied'];
    }catch{
      if(current!==generation)return;
      feedback.textContent=strings()[action==='embed'?'manualEmbed':'manual'];
      field.value=value;manual.hidden=false;field.focus();field.select?.();
    }
  }
  for(const [id,action] of [['copy-link','copy'],['copy-embed','embed'],['share','share']]){
    get(id).addEventListener('click',event=>perform(action,event),{signal});
  }
  get('close').addEventListener('click',dismiss,{signal});
  manual.addEventListener('keydown',event=>{
    if(event.key==='Escape'&&!event.isComposing){event.preventDefault();dismiss();}
  },{signal});
  signal.addEventListener('abort',reset,{once:true});
  return reset;
}

function mountPaging(win,get,signal){
  const rail=get('books'),paging=get('paging'),previous=get('previous'),next=get('next');
  function sync(){
    const max=rail.scrollWidth-rail.clientWidth;
    paging.hidden=max<2;
    previous.disabled=rail.scrollLeft<2;
    next.disabled=rail.scrollLeft>=max-2;
  }
  function step(direction){
    const [first,second]=rail.children;
    if(!second)return;
    const width=second.offsetLeft-first.offsetLeft;
    if(!(width>0))return;
    const page=Math.max(1,Math.floor(rail.clientWidth/width));
    rail.scrollBy({left:direction*page*width,behavior:'instant'});
  }
  previous.addEventListener('click',()=>step(-1),{signal});
  next.addEventListener('click',()=>step(1),{signal});
  rail.addEventListener('scroll',sync,{passive:true,signal});
  win.addEventListener('resize',sync,{signal});
  return sync;
}

export function mountPublicShelf({document:doc,window:win,location, navigator:nav,request}){
  const get=id=>doc.getElementById(id);
  const embed=doc.body.dataset.shelfView==='embed';
  const id=shelfId(location.search),links=publicShelfLinks(location.origin,id);
  const life=new AbortController(),{signal}=life;
  let locale=browserUiLocale(nav.languages?.length?nav.languages:nav.language);
  const strings=()=>copy[locale];
  let project=null,state='loading',pending=null;
  const refreshPaging=embed?mountPaging(win,get,signal):null;
  const resetSharing=embed?null:mountSharing(get,nav,links,()=>project,strings,signal);

  function paint(){
    const text=strings();
    doc.documentElement.lang=locale;
    for(const node of doc.querySelectorAll('[data-label]'))node.textContent=text[node.dataset.label];
    for(const node of doc.querySelectorAll('[data-aria]'))node.setAttribute('aria-label',text[node.dataset.aria]);
    doc.title=(project?.title||text.name)+' · Leafhour';
    get('notice').hidden=!!project;
    get('message').textContent=project?'':text[state];
    get('retry').hidden=state!=='failed';
    get('shelf').hidden=!project;
    get('shelf-title').textContent=project?.title||'';
    get('byline').textContent=project?.byline||'';
    get('byline').hidden=!project?.byline;
    get('count').textContent=project?text.count(project.books.length):'';
    if(embed){
      get('open-shelf').hidden=!project;
      if(project)get('open-shelf').href=links.url;
      else get('open-shelf').removeAttribute('href');
    }
    const list=get('books');
    list.replaceChildren(...(project?.books||[]).map(book=>bookItem(doc,book,locale,embed)));
    list.scrollLeft=0;
    refreshPaging?.();
  }

  async function refresh(){
    pending?.abort();
    const active=new AbortController();pending=active;
    project=null;resetSharing?.();
    state=links?'loading':'missing';paint();
    if(!links)return;
    const timeout=setTimeout(()=>active.abort(),12000);
    try{
      const response=await request('/api/shelf-projects/'+id,{
        method:'GET',credentials:'omit',cache:'no-store',redirect:'error',referrerPolicy:'no-referrer',signal:active.signal
      });
      if(response.status!==404&&!response.ok)throw Error('Shelf unavailable');
      const result=response.status===404?null:publicProject(await response.json(),id);
      if(active!==pending)return;
      project=result;state=result?'ready':'missing';
    }catch{
      if(active!==pending)return;
      state='failed';
    }finally{clearTimeout(timeout);}
    paint();
  }

  if(!embed){
    const language=get('language');
    Array.from(language.options).find(option=>option.value===locale).selected=true;
    language.addEventListener('change',()=>{
      if(!isUiLocale(language.value))return;
      locale=language.value;resetSharing();paint();
    },{signal});
  }
  get('retry').addEventListener('click',async()=>{
    await refresh();
    if(project)get('shelf-title').focus();
    else if(state==='failed')get('retry').focus();
  },{signal});
  // A restored page must revalidate the link after an edit or revocation.
  win.addEventListener('pagehide',()=>{
    pending?.abort();pending=null;
    project=null;state='loading';resetSharing?.();paint();
  },{signal});
  win.addEventListener('pageshow',event=>{if(event.persisted)void refresh();},{signal});
  return {ready:refresh(),dispose(){pending?.abort();pending=null;life.abort();}};
}

if(typeof document!=='undefined'&&document.body?.hasAttribute('data-shelf-view')){
  mountPublicShelf({document,window,location,navigator,request:window.fetch.bind(window)});
}

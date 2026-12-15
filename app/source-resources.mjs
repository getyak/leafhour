// Resource controls live outside reading-layer text, preserving quote offsets.
export function sourceResourceHref(value,base){
 if(typeof value!=='string'||!/^\/book-assets\/[a-z0-9][a-z0-9_.-]*\.(?:png|jpe?g|gif|webp)$/.test(value))return null;
 try{const origin=new URL(base);if(!['https:','http:'].includes(origin.protocol)||origin.username||origin.password)return null;return new URL(value,origin).href;}catch{return null;}
}
export function sourceResourcesNode(document,resources,base){
 if(!Array.isArray(resources)||!resources.length)return null;
 const node=document.createElement('div');node.className='source-resource-links';
 for(const resource of resources){
  const href=sourceResourceHref(resource?.url,base);if(!href||typeof resource.title!=='string'||!resource.title.trim())continue;
  const link=document.createElement('a');link.href=href;link.textContent=resource.title;link.target='_blank';link.rel='noopener noreferrer';node.append(link);
 }
 return node.children.length?node:null;
}
export function applySourceFormat(node,layer){
 if(layer.kind==='original'&&layer.preformatted){node.classList.add('source-preformatted');node.tabIndex=0;}
 return node;
}

const styles=new WeakMap();
export function loadSourceStyles(document){
 if(styles.has(document))return styles.get(document);
 const link=document.createElement('link');link.rel='stylesheet';link.href='/source-resources.css';
 const pending=new Promise((resolve,reject)=>{
  const finish=error=>{clearTimeout(timer);link.onload=link.onerror=null;if(error){styles.delete(document);link.remove();reject(Error('Source styles could not load'));}else resolve();};
  const timer=setTimeout(()=>finish(true),15000);link.onload=()=>finish(false);link.onerror=()=>finish(true);
 });
 styles.set(document,pending);document.head.append(link);return pending;
}

export function sourceTimeLink(document,value,seconds,{captions,t,getUiLocale,bind}={}){
  if(!Number.isSafeInteger(seconds)||seconds<0)return null;
  let url;
  try{url=new URL(value);}catch{return null;}
  const youtube=url.hostname==='www.youtube.com';
  if(url.protocol!=='https:'||url.username||url.password||url.port||
    !(youtube?url.pathname==='/watch':url.hostname==='www.bilibili.com'&&url.pathname.startsWith('/video/')))return null;
  url.searchParams.set('t',String(seconds)+(youtube?'s':''));
  const wrapper=document.createElement('div'),link=document.createElement('a');
  wrapper.className='source-resource-links source-time';
  const stamp=String(Math.floor(seconds/60)).padStart(2,'0')+':'+String(seconds%60).padStart(2,'0')+' ↗';
  if(youtube&&captions?.platform==='youtube'){
    const render=()=>{
      let language=captions.language;
      try{language=new Intl.DisplayNames([getUiLocale()],{type:'language'}).of(language)||language;}catch{}
      return ['YouTube',language,t(captions.automatic?'youtube.auto':'youtube.provided'),stamp].join(' · ');
    };
    if(bind)bind(link,render);
    else link.textContent=render();
  }else link.textContent=(youtube?'YouTube':'Bilibili')+' · '+stamp;
  link.href=url.href;
  link.target='_blank';
  link.rel='noopener noreferrer';
  wrapper.append(link);
  return wrapper;
}

export function articleLinksNode(document,links,original,t){
  if(!Array.isArray(links))return null;
  const node=document.createElement('div');
  node.className='source-resource-links source-article';
  for(const item of links){
    let url;
    try{url=new URL(item.url);}catch{continue;}
    if(url.protocol!=='https:'||url.username||url.password||url.port||typeof item.title!=='string')continue;
    const title=item.kind==='diagram'?t('reader.article.diagram'):item.title;
    if(!title)continue;
    const link=document.createElement('a');
    link.href=url.href;
    link.textContent=(title===original?url.hostname:title)+' ↗';
    link.title=url.hostname;
    link.target='_blank';
    link.rel='noopener noreferrer';
    node.append(link);
  }
  return node.children.length?node:null;
}

import {parseHTML} from 'linkedom';
import {DOMParser} from '@xmldom/xmldom';
import {articleUrl,createPublicReader} from './web-article.mjs';

const invalid=()=>Object.assign(Error('Provide a public RSS or Atom feed.'),{status:422});
const children=(node,name)=>Array.from(node?.childNodes||[]).filter(el=>el.nodeType===1&&el.localName===name);
const first=(node,name)=>children(node,name)[0];
function label(node){
  let text=String(node?.textContent||'');
  if(node?.localName==='title'&&(/<\/?(?:a|b|i|em|strong|span|br|img|script|style|div|p|sup|sub|code)(?:\s|\/?>)/i.test(text)||/&(?:#\d+|#x[\da-f]+|amp|nbsp|quot|lt|gt);/i.test(text))){
    const {document}=parseHTML('<html><body></body></html>');
    document.body.innerHTML=text.replace(/<(?!\/?[a-z!])/gi,'&lt;');
    for(const n of document.body.querySelectorAll('script,style,[hidden],[aria-hidden="true"]'))n.remove();
    for(const n of document.body.querySelectorAll('br'))n.replaceWith(' ');
    text=document.body.textContent;
  }
  return Array.from(text.replace(/\s+/g,' ').trim().slice(0,481)).slice(0,240).join('');
}

export function parseReadingFeed(xml,url){
  if(/<!DOCTYPE|<!ENTITY/i.test(xml))throw invalid();
  let root;
  try{
    root=new DOMParser({onError:()=>{throw invalid();}}).parseFromString(xml,'application/xml').documentElement;
  }catch{throw invalid();}
  const atom=root?.localName==='feed';
  const channel=atom?root:root?.localName==='rss'?first(root,'channel'):null;
  if(!channel)throw invalid();
  const entries=[],seen=new Set();
  for(const row of children(channel,atom?'entry':'item')){
    const title=label(first(row,'title'));
    const link=children(row,'link').find(el=>!el.getAttribute('rel')||el.getAttribute('rel')==='alternate');
    const target=atom?link?.getAttribute('href'):link?.textContent;
    if(!title||!target?.trim())continue;
    let href;
    try{href=articleUrl(new URL(target.trim(),url).href).href;}catch{continue;}
    if(seen.has(href))continue;
    seen.add(href);
    const date=Date.parse(label(atom?first(row,'published')||first(row,'updated'):first(row,'pubDate')));
    entries.push({url:href,title,publishedAt:Number.isFinite(date)?new Date(date).toISOString():null});
  }
  entries.sort((a,b)=>(b.publishedAt||'').localeCompare(a.publishedAt||''));
  return {title:label(first(channel,'title'))||url.hostname,url:url.href,entries:entries.slice(0,20)};
}

export function createFeedReader(options){
  const read=createPublicReader(options,{
    accept:'application/rss+xml,application/atom+xml,application/xml,text/xml',
    types:/^(?:application\/(?:rss\+xml|atom\+xml|xml)|text\/xml)(?:;|$)/i,
    parse:parseReadingFeed
  });
  return async value=>{
    const url=articleUrl(value);
    const channel=['www.youtube.com','youtube.com'].includes(url.hostname)&&url.pathname.match(/^\/channel\/(UC[\w-]{22})\/?$/)?.[1];
    return read(channel?'https://www.youtube.com/feeds/videos.xml?channel_id='+channel:url.href);
  };
}

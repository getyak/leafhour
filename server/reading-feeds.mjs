import {lookup} from 'node:dns/promises';
import {parseHTML} from 'linkedom';
import {DOMParser} from '@xmldom/xmldom';
import {publicVideoAddresses} from './youtube-captions.mjs';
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

const feedTypes=/^(?:application\/(?:rss\+xml|atom\+xml|xml)|text\/xml)(?:;|$)/i;
const feedAccept='application/rss+xml,application/atom+xml,application/xml,text/xml';
const youtubeHosts=new Set(['www.youtube.com','youtube.com','m.youtube.com']);

export function channelFeedUrl(id){
  if(typeof id!=='string'||!/^UC[\w-]{22}$/.test(id))throw invalid();
  return 'https://www.youtube.com/feeds/videos.xml?channel_id='+id;
}

function publicLink(value){
  const url=articleUrl(value);
  if(!youtubeHosts.has(url.hostname))return url.href;
  const channel=url.pathname.match(/^\/channel\/(UC[\w-]{22})(?:\/(?:videos|shorts|streams|featured|playlists|community|about))?\/?$/)?.[1];
  if(channel)return channelFeedUrl(channel);
  if(url.pathname==='/feeds/videos.xml'&&url.searchParams.has('channel_id'))return channelFeedUrl(url.searchParams.get('channel_id'));
  return url.href;
}

// Reuse the fixed-host YouTube address filter on channel refresh as well
// as video preview. Other publishers keep the strict per-hop DNS policy.
function feedTransport(options){
  const {resolve=lookup,...transport}=options||{};
  return {...transport,resolve:(host,config)=>host==='www.youtube.com'?
    publicVideoAddresses(host,resolve):resolve(host,config)};
}

export function createFeedReader(options){
  const read=createPublicReader(feedTransport(options),{accept:feedAccept,types:feedTypes,parse:parseReadingFeed,timeoutMs:35000});
  return async value=>read(publicLink(value));
}

// Inspect the document the reader chose. Do not fetch a publisher's links
// (or persist a subscription) until the reader picks a source explicitly.
export function discoverPage(html,url){
  const {document}=parseHTML(html);
  const choices=new Map();
  const title=label(document.querySelector('title'))||url.hostname;
  for(const el of document.querySelectorAll('link[href],a[href]')){
    const isLink=el.localName==='link';
    const type=(el.getAttribute('type')||'').split(';')[0].trim();
    const name=label(el)||el.getAttribute('title')?.trim()||'';
    const href=el.getAttribute('href')?.trim();
    if(!href)continue;
    if(isLink&&(!/(?:^|\s)alternate(?:\s|$)/i.test(el.getAttribute('rel')||'')||
      !/^application\/(?:rss|atom)\+xml$/i.test(type)))continue;
    if(!isLink&&!/\b(?:RSS|Atom)\b/i.test(name+' '+(el.getAttribute('title')||'')))continue;
    let feed;
    try{feed=articleUrl(new URL(href,url).href);}catch{continue;}
    if(!isLink&&(feed.origin!==url.origin||!/(?:\.xml|\.rss|\.atom|\/(?:feed|rss|atom)\/?)$/i.test(feed.pathname)))continue;
    if(feed.href===url.href||choices.has(feed.href))continue;
    choices.set(feed.href,{url:feed.href,title:(name||feed.hostname).slice(0,150)});
  }
  return {kind:'page',url:url.href,title,feeds:[...choices.values()]};
}

export function createLinkReader(options){
  const read=createPublicReader(feedTransport(options),{
    accept:feedAccept+',text/html,application/xhtml+xml',timeoutMs:35000,
    types:/^(?:application\/(?:rss\+xml|atom\+xml|xml|xhtml\+xml)|text\/(?:xml|html))(?:;|$)/i,
    parse(text,url,type){
      if(feedTypes.test(type)){
        const feed=parseReadingFeed(text,url);
        return {kind:'feed',url:feed.url,title:feed.title,feed};
      }
      if(youtubeHosts.has(url.hostname))throw invalid();
      return discoverPage(text,url);
    }
  });
  return async value=>read(publicLink(value));
}

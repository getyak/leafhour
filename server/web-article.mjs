import {lookup} from 'node:dns/promises';
import {isIP} from 'node:net';
import {Readability} from '@mozilla/readability';
import {parseHTML} from 'linkedom';
import {boundedBody,fetchPinnedSource,isPublicAddress} from './people-sources.mjs';
import {personUrlHasCredentials} from '../app/person-model.mjs';

const invalid=(message,status=422)=>Object.assign(Error(message),{status});
const articleTypes=/^(?:text\/html|application\/xhtml\+xml)(?:;|$)/i;
const redirects=new Set([301,302,303,307,308]);
const headings=/^H[1-6]$/;
const bodyBlocks=new Set(['P','LI','FIGCAPTION','TR','DT','DD']);
const normalize=value=>String(value||'').replace(/[\u0000-\u001f\u007f-\u009f\s]+/g,' ').trim();
const bounded=(value,size)=>Array.from(normalize(value)).slice(0,size).join('');

export function articleUrl(value){
  if(typeof value!=='string'||!value.isWellFormed()||value.trim().length>2048)throw invalid('Provide a complete public HTTPS article link.',400);
  let url;
  try{url=new URL(value.trim());}catch{throw invalid('Provide a complete public HTTPS article link.',400);}
  if(url.protocol!=='https:'||url.username||url.password||url.port||isIP(url.hostname.replace(/^\[|\]$/g,''))||!url.hostname.includes('.')||personUrlHasCredentials(url.href)){
    throw invalid('Use a public HTTPS article link without credentials.',400);
  }
  url.hash='';
  for(const name of [...url.searchParams.keys()])if(/^(utm_|fbclid$|gclid$|mc_cid$|mc_eid$)/i.test(name))url.searchParams.delete(name);
  return url;
}

function pageMeta(document,selector){
  return document.querySelector(selector)?.getAttribute('content')||'';
}

// Keep destinations separate from quote text. Never request embedded media.
function reference(href,url,title,kind='link'){
  if(!href?.trim()||(!title?.trim()&&kind!=='diagram'))return null;
  try{
    const resolved=new URL(href,url);
    const target=articleUrl(resolved.href);
    target.hash=resolved.hash;
    return {url:target.href,title:bounded(title,120),kind};
  }catch{return null;}
}

// Preserve authored line breaks and nested list boundaries. Normalize only
// within lines so adjacent labels do not become a single word or date.
function proseText(node){
  if(!node.querySelector('br,p,li'))return normalize(node.textContent);
  return node.innerText.split('\n').map(normalize).filter(Boolean).join('\n');
}

function textBlocks(root,title,url){
  const parts=[],pending=[];
  let section=url.href;
  function attach(ref){
    if(!ref)return;
    const links=parts.length?(parts.at(-1).articleLinks??=[]):pending;
    if(!links.some(item=>item.url===ref.url&&item.kind===ref.kind))links.push(ref);
  }
  function add(text,node,metadata){
    if(text)parts.push({text,...metadata,...(pending.length?{articleLinks:pending.splice(0)}:{})});
    if(!node)return;
    for(const item of node.querySelectorAll('a[href],img[alt]')){
      if(item.tagName==='IMG')attach(reference(item.getAttribute('src'),url,item.getAttribute('alt'),'image'));
      else attach(reference(item.getAttribute('href'),url,normalize(item.textContent)));
    }
  }
  function visit(node){
    if(node.nodeType===3){add(normalize(node.textContent));return;}
    const tag=node.tagName;
    if(!tag||['SCRIPT','STYLE','NAV','FORM','ASIDE','NOSCRIPT','TEMPLATE'].includes(tag))return;
    if(headings.test(tag)){
      const header=normalize(node.textContent);
      section=node.id?url.href+'#'+encodeURIComponent(node.id):url.href;
      if(header&&!(tag==='H1'&&header===title))add(header,node,{headingTitle:bounded(header,120)});
      return;
    }
    if(tag==='IMG'){attach(reference(node.getAttribute('src'),url,node.getAttribute('alt'),'image'));return;}
    if(node.matches('pre.mermaid,div.mermaid')||tag==='PRE'&&node.querySelector('code.language-mermaid')){
      attach(reference(section,url,'','diagram'));
      return;
    }
    if(tag==='TABLE'){
      // With optional HTML end tags linkedom can nest tbody inside the
      // last header cell. Move it out before reading each row exactly once.
      for(const group of node.querySelectorAll('tbody,tfoot')){
        if(group.parentElement?.matches('th,td')&&group.closest('table')===node)node.append(group);
      }
      for(const row of node.querySelectorAll('caption,tr')){
        if(row.closest('table')!==node)continue;
        const cells=Array.from(row.children).filter(cell=>cell.matches('th,td'));
        add(cells.length?cells.map(cell=>normalize(cell.innerText)).join(' | '):normalize(row.innerText),row);
      }
      return;
    }
    if(tag==='PRE'){
      const code=node.textContent.replace(/\r\n?/g,'\n').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/g,'').trimEnd();
      add(code,null,{presentation:'preformatted'});
      return;
    }
    if((bodyBlocks.has(tag)&&!node.querySelector('pre,table,div.mermaid'))||
      !node.querySelector('p,h1,h2,h3,h4,h5,h6,pre,blockquote,li,figcaption,table,tr,dt,dd,div.mermaid')){
      add(proseText(node),node);
    }else{
      for(const child of node.childNodes)visit(child);
    }
  }
  visit(root);
  let text='';
  const blocks=parts.map(part=>{
    if(text)text+='\n\n';
    const prefix=part.headingTitle?'## ':'',textOffset=text.length+prefix.length;
    text+=prefix+part.text;
    return {...part,textOffset,type:part.headingTitle?'text_heading':'paragraph'};
  });
  return {text,blocks};
}

export function extractWebArticle(html,url){
  const {document}=parseHTML(html);
  // These documents are inert. Never retain HTML, scripts, forms or embeds
  // as reader content. A declared subscription boundary stays in place.
  for(const schema of document.querySelectorAll('script[type="application/ld+json"]')){
    if(/"isAccessibleForFree"\s*:\s*(?:false|"false")/i.test(schema.textContent))throw invalid('This article requires a subscription or sign-in.');
  }
  const creditedAuthors=[...new Set(Array.from(document.querySelectorAll('#byline a,[rel~="author"],[itemprop="author"] [itemprop="name"]'),node=>normalize(node.textContent)).filter(Boolean))];
  const byline=pageMeta(document,'meta[name="author"]')||creditedAuthors.join(', ');
  const published=pageMeta(document,'meta[property="article:published_time"]')||document.querySelector('time[itemprop="datePublished"]')?.getAttribute('datetime');
  const canonical=document.querySelector('link[rel="canonical"]')?.getAttribute('href');
  if(canonical){
    try{
      const candidate=articleUrl(new URL(canonical,url).href);
      if(candidate.origin===url.origin&&(candidate.pathname!=='/'||url.pathname==='/'))url=candidate;
    }catch{}
  }
  // Use the publisher's article boundary only when it is unambiguous.
  // Keep a copy before Readability mutates the document and prunes tables.
  for(const node of document.querySelectorAll('nav,form,button,[hidden],[aria-hidden="true"],[role="navigation"],.toc,.post-comments,.post-footer,.reading-stamp,.share-buttons,.copy-code,style,script,noscript,template,iframe,object,embed'))node.remove();
  const bodies=document.querySelectorAll('article .post-content,article .entry-content,[itemprop="articleBody"]');
  const body=bodies.length===1&&bodies[0].querySelectorAll('p').length>=2?bodies[0].cloneNode(true):null;
  const headlines=document.querySelectorAll('article h1');
  const headline=headlines.length===1?normalize(headlines[0].textContent):'';
  const article=new Readability(document,{serializer:element=>element,maxElemsToParse:25000,charThreshold:120}).parse();
  const title=bounded(headline&&article?.title?.startsWith(headline)?headline:article?.title,240);
  if(!title||!article?.content||normalize(article.textContent).length<120)throw invalid('No readable article was found. Try the publisher’s article page.');
  let page=body&&textBlocks(body,title,url);
  if(!page||normalize(page.text).length<120)page=textBlocks(article.content,title,url);
  if(!page.blocks.length||normalize(page.text).length<120)throw invalid('No readable article was found. Try the publisher’s article page.');
  const publicationDate=[article.publishedTime,published].find(value=>typeof value==='string'&&/^\d{4}-\d{2}-\d{2}(?:$|T)/.test(value)&&Number.isFinite(Date.parse(value)));
  return {
    title,author:bounded(byline||article.byline,200),url:url.href,
    bytes:Buffer.from(page.text),
    extracted:{format:'md',processor:'text-structure-v1',review:'extracted_unreviewed',pages:[{page:null,...page}],...(publicationDate?{publicationDate:publicationDate.slice(0,10)}: {})}
  };
}

export function createArticleReader(options){
  return createPublicReader(options,{accept:'text/html,application/xhtml+xml',types:articleTypes,parse:extractWebArticle});
}

// The compressed wire body and the decoded document each have the same
// ceiling. Stop reading as soon as either crosses it, including chunked feeds.
function publicDocumentBody(response){
  const max=2*1024*1024;
  const encoding=response.headers.get('content-encoding')?.trim().toLowerCase();
  if(!encoding||encoding==='identity')return boundedBody(response,max);
  if(encoding!=='gzip'||!response.body||Number(response.headers.get('content-length'))>max){
    response.body?.cancel().catch(()=>{});
    throw invalid('Unsupported or oversized document.');
  }
  let size=0;
  const wire=new TransformStream({transform(chunk,controller){
    size+=chunk.byteLength;
    if(size>max)throw invalid('The compressed document is too large.');
    controller.enqueue(chunk);
  }});
  const body=response.body.pipeThrough(wire).pipeThrough(new DecompressionStream('gzip'));
  return boundedBody({headers:response.headers,body},max);
}

// Resolve and pin each hop independently for articles and subscription feeds.
export function createPublicReader({resolve=lookup,fetchSource=fetchPinnedSource}={},{accept,types,parse,timeoutMs=15000}){
  return async function readSource(value){
    const signal=AbortSignal.timeout(timeoutMs);
    const expired=new Promise((_,reject)=>signal.addEventListener('abort',()=>reject(invalid('The article source timed out.',504)),{once:true}));
    expired.catch(()=>{});
    let url=articleUrl(value);
    try{
      for(let hop=0;hop<=3;hop++){
        const rows=await Promise.race([resolve(url.hostname,{all:true,verbatim:true}),expired]);
        if(!rows.length||rows.some(row=>!isPublicAddress(row.address)))throw invalid('The article must be available on the public web.',400);
        const addresses=[...rows].sort((a,b)=>a.family-b.family);
        const response=await Promise.race([fetchSource(url,{addresses,signal,accept,gzip:true}),expired]);
        if(redirects.has(response.status)){
          await response.body?.cancel();
          const location=response.headers.get('location');
          if(hop===3||!location)throw invalid('Use the article’s final URL.');
          url=articleUrl(new URL(location,url).href);
          continue;
        }
        if(!response.ok||!types.test(response.headers.get('content-type')||'')){
          await response.body?.cancel();
          throw invalid('The link must open a publicly readable article page.');
        }
        const html=await Promise.race([publicDocumentBody(response),expired]);
        return parse(html,url,response.headers.get('content-type'));
      }
    }catch(error){
      if(error.status)throw error;
      throw invalid('The article source could not be read.',502);
    }
  };
}

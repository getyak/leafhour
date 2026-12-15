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
const bodyBlocks=new Set(['P','PRE','BLOCKQUOTE','LI','FIGCAPTION','TR','DT','DD']);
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

function textBlocks(root,title){
  const parts=[];
  function add(text,headingTitle){
    if(text)parts.push({text,...(headingTitle?{headingTitle}: {})});
  }
  function visit(node){
    if(node.nodeType===3){add(normalize(node.textContent));return;}
    const tag=node.tagName;
    if(!tag||['SCRIPT','STYLE','NAV','FORM','ASIDE','NOSCRIPT','TEMPLATE'].includes(tag))return;
    if(headings.test(tag)){
      const header=normalize(node.textContent);
      if(header&&!(tag==='H1'&&header===title))add(header,bounded(header,120));
      return;
    }
    if(bodyBlocks.has(tag)){
      if(tag==='PRE'){
        add(node.textContent.replace(/\r\n?/g,'\n').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/g,'').trimEnd());
      }else if(tag==='TR'){
        add(Array.from(node.children,cell=>normalize(cell.textContent)).filter(Boolean).join(' | '));
      }else{
        add(normalize(node.textContent));
      }
      return;
    }
    if(!node.querySelector('p,h1,h2,h3,h4,h5,h6,pre,blockquote,li,figcaption,tr,dt,dd')){
      add(normalize(node.textContent));
    }else{
      for(const child of node.childNodes)visit(child);
    }
  }
  visit(root);
  let text='';
  const blocks=parts.map(({text:original,headingTitle})=>{
    if(text)text+='\n\n';
    const prefix=headingTitle?'## ':'',textOffset=text.length+prefix.length;
    text+=prefix+original;
    return {text:original,textOffset,type:headingTitle?'text_heading':'paragraph',...(headingTitle?{headingTitle}: {})};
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
  const article=new Readability(document,{serializer:element=>element,maxElemsToParse:25000,charThreshold:120}).parse();
  const title=bounded(article?.title,240);
  if(!title||!article?.content||normalize(article.textContent).length<120)throw invalid('No readable article was found. Try the publisher’s article page.');
  const page=textBlocks(article.content,title);
  if(!page.blocks.length)throw invalid('No readable article was found. Try the publisher’s article page.');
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

// Resolve and pin each hop independently for articles and subscription feeds.
export function createPublicReader({resolve=lookup,fetchSource=fetchPinnedSource}={},{accept,types,parse}){
  return async function readSource(value){
    const signal=AbortSignal.timeout(15000);
    const expired=new Promise((_,reject)=>signal.addEventListener('abort',()=>reject(invalid('The article source timed out.',504)),{once:true}));
    expired.catch(()=>{});
    let url=articleUrl(value);
    try{
      for(let hop=0;hop<=3;hop++){
        const rows=await Promise.race([resolve(url.hostname,{all:true,verbatim:true}),expired]);
        if(!rows.length||rows.some(row=>!isPublicAddress(row.address)))throw invalid('The article must be available on the public web.',400);
        const addresses=[...rows].sort((a,b)=>a.family-b.family);
        const response=await Promise.race([fetchSource(url,{addresses,signal,accept}),expired]);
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
        const html=await Promise.race([boundedBody(response,2*1024*1024),expired]);
        return parse(html,url);
      }
    }catch(error){
      if(error.status)throw error;
      throw invalid('The article source could not be read.',502);
    }
  };
}

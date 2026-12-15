import {execFile} from 'node:child_process';
import {lookup} from 'node:dns/promises';
import {isAbsolute} from 'node:path';
import {promisify} from 'node:util';
import {normalizeCoverRaster} from './imported-cover.mjs';
import {fetchPinnedSource,isPublicAddress} from './people-sources.mjs';
import {articleUrl} from './web-article.mjs';
import {videoIdentity,transcriptSource} from './transcript.mjs';

const execute=promisify(execFile);
const unavailable=(status=502)=>Object.assign(Error('YouTube captions are unavailable.'),{status});
const clean=(value,max)=>typeof value==='string'?Array.from(value.replace(/[\u0000-\u001f\s]+/g,' ').trim()).slice(0,max).join(''):'';

function youtube(value){
  const video=videoIdentity(value);
  if(video.author!=='YouTube')throw unavailable(422);
  return {url:video.url,id:new URL(video.url).searchParams.get('v')};
}

// Only a canonical video URL or channel handle reaches the extractor.
// No browser profile, cookies, service secrets, plugins, player JS or media.
async function metadata(binary,url,signal,channelOnly=false){
  if(!binary)throw unavailable(503);
  try{
    const {stdout}=await execute(binary,[
      '--ignore-config','--no-plugin-dirs','--no-js-runtimes','--no-remote-components',
      '--no-cache-dir','--skip-download','--no-warnings',
      ...(channelOnly?['--flat-playlist','--playlist-items','0','--print','playlist:%(.{channel_id})j']:[
        '--no-playlist','--ignore-no-formats-error','--extractor-args','youtube:skip=hls,dash',
        '--print','%(.{id,title,language,channel,channel_id,duration,availability,subtitles,automatic_captions,chapters})j'
      ]),
      '--',url
    ],{signal,timeout:45000,maxBuffer:4*1024*1024,windowsHide:true,
      env:{PATH:process.env.PATH,LANG:'en_US.UTF-8',PYTHONUTF8:'1'}});
    return JSON.parse(stdout);
  }catch(error){
    // Child diagnostics can include signed URLs. Do not log or return them.
    throw unavailable(error.code==='ENOENT'||error.code==='EACCES'?503:error.killed?504:502);
  }
}

export async function publicVideoAddresses(host,resolve=lookup){
  if(!['www.youtube.com','i.ytimg.com'].includes(host))throw unavailable();
  const rows=(await resolve(host,{all:true,verbatim:true})).filter(row=>isPublicAddress(row.address));
  if(!rows.length)throw unavailable();
  return rows;
}

async function fetchResource(url,accept,max,signal){
  const timeout=AbortSignal.any([signal,AbortSignal.timeout(20000)]);
  // These two fixed HTTPS hosts may have mixed DNS answers. Pass only
  // vetted addresses to the pinned transport, never the original list.
  const rows=await publicVideoAddresses(url.hostname);
  const response=await fetchPinnedSource(url,{addresses:rows.sort((a,b)=>a.family-b.family),signal:timeout,accept});
  if(response.status!==200||response.headers.get('content-type')?.split(';')[0]!==accept||
      Number(response.headers.get('content-length'))>max||!response.body){
    await response.body?.cancel();
    const status=response.status;
    throw Object.assign(unavailable(status===429?429:502),{retryable:status>=500&&status<=599});
  }
  const chunks=[];
  let bytes=0;
  for await(const chunk of response.body){
    bytes+=chunk.length;
    if(bytes>max)throw unavailable();
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

async function resource(url,accept,max,signal){
  try{return await fetchResource(url,accept,max,signal);}
  catch(error){
    // A transient transport error can be retried before any shelf write.
    // Never retry a denial, throttling, invalid response or cancellation.
    if(signal.aborted||accept!=='text/vtt'||!(error.retryable||
      ['ECONNRESET','EAI_AGAIN','ETIMEDOUT'].includes(error.code)))throw error;
    return fetchResource(url,accept,max,signal);
  }
}

function tracksFor(info){
  const tracks=[];
  for(const automatic of [false,true]){
    const groups=automatic?info.automatic_captions:info.subtitles;
    for(const [key,formats] of Object.entries(groups||{})){
      if(!Array.isArray(formats)||!/^[a-zA-Z]{2,3}(?:-[\w]{1,12})*$/.test(key)||key.length>50)continue;
      let url;
      try{url=new URL(formats.find(f=>f?.ext==='vtt')?.url);}catch{continue;}
      const params=url.searchParams;
      if(url.origin!=='https://www.youtube.com'||url.username||url.password||url.pathname!=='/api/timedtext'||
        params.get('v')!==info.id||params.has('tlang'))continue;
      const language=key.replace(/-orig$/,'');
      if(!language||tracks.some(t=>t.automatic===automatic&&t.language===language))continue;
      tracks.push({key:(automatic?'asr:':'sub:')+language,language,automatic,url});
    }
  }
  const original=info.language||tracks.find(t=>t.automatic)?.language;
  const rank=t=>(t.language===original?0:2)+(t.automatic?1:0);
  return tracks.sort((a,b)=>rank(a)-rank(b));
}

function chaptersFor(info){
  const chapters=[];
  for(const chapter of Array.isArray(info.chapters)?info.chapters:[]){
    const start=chapter?.start_time,title=clean(chapter?.title,108);
    if(!Number.isFinite(start)||start<0||!title||start>=info.duration||
      Math.floor(start)<=(chapters.at(-1)?.start??-1))continue;
    chapters.push({start:Math.floor(start),title});
  }
  return chapters;
}

export function createYouTubeReader({env=process.env,local=false,inspect=metadata,read=resource}={}){
  const path=env.LEAFHOUR_YT_DLP;
  const binary=path&&isAbsolute(path)?path:local&&!path?'yt-dlp':null;
  // Short-lived signed tracks stay in memory only, scoped to the current
  // owner. A restart or expired preview simply resolves the metadata again.
  const cache=new Map();
  async function resolve(owner,value,signal){
    const {id,url}=youtube(value),key=owner+'|'+id;
    for(const [k,row] of cache)if(row.expires<=Date.now())cache.delete(k);
    if(cache.has(key))return cache.get(key).video;
    const info=await inspect(binary,url,signal);
    const title=clean(info?.title,200).slice(0,200).replace(/[\uD800-\uDBFF]$/,'');
    if(!title||info.id!==id||info.availability!=='public')throw unavailable(422);
    const channel=clean(info.channel,150);
    const channelId=typeof info.channel_id==='string'&&/^UC[\w-]{22}$/.test(info.channel_id)?info.channel_id:null;
    const duration=Number.isFinite(info.duration)&&info.duration>0?Math.floor(info.duration):null;
    const tracks=tracksFor(info),chapters=chaptersFor(info);
    let cover=null;
    try{
      const image=await read(new URL('https://i.ytimg.com/vi/'+id+'/mqdefault.jpg'),'image/jpeg',512*1024,signal);
      cover=await normalizeCoverRaster(image);
    }catch{/* An absent thumbnail must not prevent reading captions. */}
    signal.throwIfAborted();
    const video={url,title,channel,channelId,duration,tracks,chapters,cover};
    if(cache.size>=32)cache.delete(cache.keys().next().value);
    cache.set(key,{video,expires:Date.now()+120000});
    return video;
  }
  return {
    async channel(value,signal){
      const url=articleUrl(value);
      if(!['www.youtube.com','youtube.com','m.youtube.com'].includes(url.hostname))throw unavailable(422);
      let path;
      try{path=decodeURIComponent(url.pathname);}catch{throw unavailable(422);}
      const handle=path.match(/^\/@([\p{L}\p{N}\p{M}_.·-]+)(?:\/(?:videos|shorts|streams|featured|playlists|community|about))?\/?$/u)?.[1];
      if(!handle)throw unavailable(422);
      const info=await inspect(binary,'https://www.youtube.com/@'+encodeURIComponent(handle),signal,true);
      if(typeof info?.channel_id!=='string'||!/^UC[\w-]{22}$/.test(info.channel_id))throw unavailable(422);
      return info.channel_id;
    },
    async preview(owner,value,signal=new AbortController().signal){
      const {url,title,channel,channelId,duration,tracks,chapters,cover}=await resolve(owner,value,signal);
      return {url,title,channel,channelId,duration,chapters:chapters.length,
        thumbnail:cover?'data:image/webp;base64,'+cover.toString('base64'):null,
        tracks:tracks.map(({key,language,automatic})=>({key,language,automatic}))};
    },
    async import(owner,value,selection,signal=new AbortController().signal){
      if(typeof selection!=='string'||!/^(?:sub|asr):[a-zA-Z]{2,3}(?:-[\w]{1,12})*$/.test(selection)||selection.length>54)throw unavailable(422);
      const video=await resolve(owner,value,signal);
      const track=video.tracks.find(t=>t.key===selection);
      if(!track)throw unavailable(422);
      let text;
      try{
        const bytes=await read(track.url,'text/vtt',2*1024*1024,signal);
        text=new TextDecoder('utf-8',{fatal:true}).decode(bytes);
        if(!/^WEBVTT(?:\s|$)/.test(text))throw unavailable();
      }catch(error){
        cache.delete(owner+'|'+youtube(value).id);
        throw unavailable(error.status===429?429:502);
      }
      const source=transcriptSource({url:video.url,title:video.title,text},{chapters:video.chapters,flow:true});
      if(video.channel)source.author=video.channel;
      source.captions={platform:'youtube',language:track.language,automatic:track.automatic,chapterSource:video.chapters.length?'youtube':'interval'};
      source.thumbnail=video.cover;
      return source;
    }
  };
}

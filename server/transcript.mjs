import {MAX_BOOK_BYTES} from './book-capacity.mjs';
import {articleUrl} from './web-article.mjs';

const invalid=()=>Object.assign(Error('Provide a video URL, title and readable text, WebVTT or SRT captions.'),{status:422});

function videoIdentity(value){
  const url=articleUrl(value);
  const {hostname,pathname:path}=url;
  const youtube=['www.youtube.com','youtube.com','m.youtube.com'].includes(hostname);
  const id=hostname==='youtu.be'?path.match(/^\/([^/]+)\/?$/)?.[1]:
    youtube&&(path==='/watch'?url.searchParams.get('v'):path.match(/^\/(?:shorts|live|embed)\/([^/]+)\/?$/)?.[1]);
  if(id&&/^[\w-]{11}$/.test(id))return {url:'https://www.youtube.com/watch?v='+id,author:'YouTube'};
  const bv=path.match(/^\/video\/(BV[a-zA-Z0-9]{10}|av\d{1,16})\/?$/)?.[1];
  if(bv&&['bilibili.com','www.bilibili.com','m.bilibili.com'].includes(hostname)){
    const page=url.searchParams.get('p');
    if(page!==null&&!/^[1-9]\d{0,4}$/.test(page))throw invalid();
    return {url:'https://www.bilibili.com/video/'+bv+'/'+(Number(page)>1?'?p='+page:''),author:'哔哩哔哩'};
  }
  throw invalid();
}

function millis(value){
  const match=value?.match(/^(?:(\d{1,4}):)?([0-5]\d):([0-5]\d)[,.](\d{3})$/);
  if(!match)throw invalid();
  return (((Number(match[1])||0)*60+Number(match[2]))*60+Number(match[3]))*1000+Number(match[4]);
}

function paragraphs(input){
  // A single space is a legal WebVTT payload line (not a cue separator).
  const vtt=/^WEBVTT(?:\s|$)/.test(input);
  const groups=input.split(vtt?/\n{2,}/:/\n(?:[ \t]*\n)+/);
  if(!vtt&&!/(?:^|\n)\d+:[\d:,.]+\s+-->/.test(input)){
    // Each serialized paragraph needs at least 200 bytes for the source
    // and anchor fields alone. Reject impossible snapshots before allocating.
    if(groups.length*200>MAX_BOOK_BYTES)throw invalid();
    return groups.map(text=>({text:text.trim()}));
  }
  const result=[];
  const rolling=vtt&&/<(?:\d+:)?\d\d:\d\d\.\d{3}><c[.>]/.test(input);
  let previous=-1,until=-1,carried='';
  for(const group of groups){
    if(/^(?:WEBVTT|NOTE|STYLE|REGION)(?:\s|$)/.test(group))continue;
    const lines=group.split('\n');
    if(!lines[0].includes('-->'))lines.shift();
    const [from,arrow,to]=(lines.shift()||'').trim().split(/\s+/);
    const start=millis(from),end=millis(to);
    if(arrow!=='-->'||start<previous||end<=start)throw invalid();
    previous=start;
    const cleaned=lines.map(line=>line.replace(/<\/?(?:[bui]|c(?:\.[^<>\s]+)*|v|lang|ruby|rt)(?: [^<>]*)?>|<[\d:.]+>/gi,'')
      .replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&amp;','&').replaceAll('&nbsp;',' ').trim()).filter(Boolean);
    // Only remove a carried display line from contiguous rolling captions.
    // A line with its own word times can be a genuine repeated utterance.
    const gap=start-until;
    if(rolling&&Math.abs(gap)<=100&&cleaned[0]===carried&&
      (cleaned.length>1||end-start<=100)&&!lines[0].includes('<c>'))cleaned.shift();
    until=end;
    if(!cleaned.length)continue;
    carried=cleaned.at(-1);
    const text=cleaned.join(rolling?' ':'\n');
    const row=result.at(-1);
    const duration=row?start-row.startSeconds*1000:0;
    if(row&&gap<4000&&duration<24000&&row.text.length+text.length<450&&
      !(duration>12000&&/[.?!。？！]$/.test(row.text)))row.text+=(rolling?' ':'\n')+text;
    else result.push({startSeconds:Math.floor(start/1000),text});
  }
  return result;
}

export function transcriptSource({url,title,text}){
  const identity=videoIdentity(url);
  if(typeof title!=='string'||!title.trim()||title.length>200||/[\u0000-\u001f]/.test(title)||
    typeof text!=='string'||!text.trim()||text.includes('\0')||!text.isWellFormed()||!title.isWellFormed())throw invalid();
  const blocks=paragraphs(text.replace(/\r\n?/g,'\n').trim());
  if(!blocks.length)throw invalid();
  let body='',chapter=-Infinity;
  for(const block of blocks){
    if(body)body+='\n\n';
    const at=block.startSeconds;
    if(at!=null){
      const label=String(Math.floor(at/60)).padStart(2,'0')+':'+String(at%60).padStart(2,'0');
      if(at-chapter>=300){
        chapter=at;
        block.headingTitle=label;
        body+='## ';
      }
      body+=label+'\n\n';
    }
    block.textOffset=body.length;
    block.type='paragraph';
    body+=block.text;
  }
  return {...identity,kind:'transcript',title:title.trim(),bytes:Buffer.from(body),
    extracted:{format:'md',processor:'text-structure-v1',review:'extracted_unreviewed',pages:[{page:null,text:body,blocks}]}};
}

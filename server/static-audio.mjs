import {createHash} from 'node:crypto';

// Only these public presentations are handled here. Never infer a public path
// from a request extension or reuse this cache for a reader's own recordings.
export const homeMediaTypes=new Map([
 ['/brand-assets/leafhour-social.jpg','image/jpeg'],
 ['/brand-assets/product/leafhour.mp4','video/mp4'],
 ['/brand-assets/product/leafhour.webp','image/webp'],
 ...['en','zh-Hans','zh-Hant','ja'].map(locale=>['/brand-assets/product/leafhour.'+locale+'.vtt','text/vtt; charset=utf-8']),
 ['/brand-assets/riverbank.webp','image/webp'],
 ['/brand-assets/riverbank-night.webp','image/webp'],
 ['/brand-assets/riverbank-night-800.webp','image/webp'],
 ['/brand-assets/riverbank-800.webp','image/webp'],
]);

export function sendHomeMedia(req,res,bytes,type){
 // Stable URLs can acquire new artwork. Validate against the complete file,
 // including when a player seeks or resumes a partially downloaded movie.
 const tag='"'+createHash('sha256').update(bytes).digest('hex')+'"';
 res.setHeader('Cache-Control','public, no-cache');
 res.setHeader('ETag',tag);
 const matches=req.headers['if-none-match']?.split(',').some(value=>value.trim().replace(/^W\//,'')===tag||value.trim()==='*');
 if(matches){res.writeHead(304);res.end();return;}
 if(type==='video/mp4'){sendRangedMedia(req,res,bytes,type,tag);return;}
 res.writeHead(200,{'Content-Type':type,'Content-Length':bytes.length});
 res.end(req.method==='HEAD'?undefined:bytes);
}

export function sendStaticAudio(req,res,bytes){
 sendRangedMedia(req,res,bytes,'audio/mpeg');
}

// Safari probes media with bytes=0-1. The preview and self-hosted portal
// share this single-range response. See RFC 9110 sections 14.1–14.4.
function sendRangedMedia(req,res,bytes,type,tag){
 const headers={'Content-Type':type,'Accept-Ranges':'bytes'};
 let status=200,start=0,end=bytes.length-1;
 // HEAD ignores Range. Only a matching strong tag can validate If-Range.
 const validator=req.headers['if-range'];
 const range=req.method==='GET'&&(!validator||validator===tag)?req.headers.range:null;
 const match=typeof range==='string'?/^bytes=(\d*)-(\d*)$/i.exec(range.trim()):null;
 // Unknown units, malformed/multipart ranges, and empty files use the normal
 // complete response. Do not pretend to provide multipart/byteranges.
 if(match&&(match[1]||match[2])&&bytes.length){
  const total=BigInt(bytes.length);
  let first,last;
  if(!match[1]){
   const suffix=BigInt(match[2]);first=suffix>=total?0n:total-suffix;last=total-1n;
   if(suffix===0n)first=total;
  }else{first=BigInt(match[1]);last=match[2]?BigInt(match[2]):total-1n;}
  if(first>=total||last<first){
   res.writeHead(416,{...headers,'Content-Range':'bytes */'+bytes.length,'Content-Length':0});res.end();return;
  }
  start=Number(first);end=Number(last>=total?total-1n:last);status=206;
  headers['Content-Range']=`bytes ${start}-${end}/${bytes.length}`;
 }
 headers['Content-Length']=Math.max(0,end-start+1);
 res.writeHead(status,headers);res.end(req.method==='HEAD'?undefined:bytes.subarray(start,end+1));
}

// A fixed public recording, not a filesystem or account-audio route. Safari
// probes media with bytes=0-1; the preview and self-hosted portal share this
// single-range response. See RFC 9110 sections 14.1–14.4.
export function sendStaticAudio(req,res,bytes){
 const headers={'Content-Type':'audio/mpeg','Accept-Ranges':'bytes'};
 let status=200,start=0,end=bytes.length-1;
 // HEAD ignores Range. No validators are issued here, so an If-Range value
 // cannot be confirmed; return the complete representation in that case.
 const range=req.method==='GET'&&!req.headers['if-range']?req.headers.range:null;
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

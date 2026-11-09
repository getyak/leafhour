import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createHash,randomFillSync,randomUUID} from 'node:crypto';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createCanvas} from '@napi-rs/canvas';
import {createPortal} from '../server/portal.mjs';
import {createChatImages} from '../server/chat-images.mjs';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';

const owner={id:'image-http-owner'},other={id:'image-http-other'};
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');

test('owned images over the buffered response limit stream complete private bytes through HTTP',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-image-http-'));
 const portal=await createPortal({dataDir:dir,catalogDir:null,env:{},authService:{userFor:async token=>token==='owner'?owner:token==='other'?other:null},translator:null,chatGenerator:null,companionGenerator:null,introductionGenerator:null,speechProvider:null,dialogueGenerator:null,guideGenerator:null,paddleProvider:null,voiceTranscriber:null});
 let server,backpressure=false;const writeSizes=[];
 t.after(async()=>{if(server){server.closeAllConnections();await new Promise(resolve=>server.close(resolve));}await portal.chat.close();await portal.audio?.close();await portal.ingestionRunner.close();await rm(dir,{recursive:true,force:true});});

 const canvas=createCanvas(1536,1024),context=canvas.getContext('2d'),pixels=context.createImageData(1536,1024);
 randomFillSync(pixels.data);context.putImageData(pixels,0,0);const original=canvas.toBuffer('image/png');
 assert.ok(original.length>4.5*1024*1024,'fixture must exceed the hosted buffered response limit');
 const id=randomUUID(),receipt={id,title:'Isolated HTTP fixture',prompt:'An isolated image download fixture.',model:'isolated-fixture',mimeType:'image/png',bytes:original.length,sha256:hash(original),width:1536,height:1024,url:'/api/library/chat-images/'+id};
 const store=createIngestionStorage({dataDir:path.join(dir,'ingestion')}),images=createChatImages({store,env:{},fetchImpl:async()=>{throw Error('Image generation must not be called');}});
 const parts=[];for(let offset=0;offset<original.length;offset+=192*1024)parts.push(original.subarray(offset,offset+192*1024).toString('base64'));
 await images.restoreImage(owner,{receipt,parts},{validateOnly:false});

 server=createServer(async(req,res)=>{
  const write=res.write;
  res.write=function(chunk,...args){writeSizes.push(Buffer.byteLength(chunk));const ready=write.call(this,chunk,...args);if(!ready)backpressure=true;return ready;};
  const send=(status,body)=>{res.statusCode=status;res.setHeader('Content-Type','application/json');res.end(JSON.stringify(body));};
  try{await portal.handle({req,res,url:new URL(req.url,'http://fixture.invalid'),send});}catch(error){send(error.status||500,{error:error.message});}
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const base='http://127.0.0.1:'+server.address().port;
 const response=await fetch(base+receipt.url,{headers:{cookie:'marginalia_session=owner','x-reader-owner':owner.id}});
 assert.equal(response.status,200);
 assert.equal(response.headers.get('content-type'),'image/png');
 assert.equal(response.headers.get('content-length'),null);
 assert.equal(response.headers.get('transfer-encoding'),'chunked');
 const cacheControl=response.headers.get('cache-control').split(',').map(value=>value.trim());
 assert.ok(cacheControl.includes('private'));assert.ok(cacheControl.includes('no-store'));
 assert.equal(response.headers.get('x-content-type-options'),'nosniff');
 const downloaded=Buffer.from(await response.arrayBuffer());
 assert.equal(downloaded.length,original.length);assert.equal(hash(downloaded),receipt.sha256);assert.deepEqual(downloaded,original);
 assert.ok(writeSizes.length>1,'image bytes must be written incrementally');
 assert.ok(writeSizes.every(size=>size>0&&size<=64*1024),'each write must stay within the streaming chunk size');
 assert.equal(writeSizes.reduce((total,size)=>total+size,0),original.length);
 assert.equal(backpressure,true,'the complete response must survive socket backpressure');

 const denied=await fetch(base+receipt.url,{headers:{cookie:'marginalia_session=other','x-reader-owner':other.id}});
 assert.equal(denied.status,404);assert.doesNotMatch(await denied.text(),/Isolated HTTP fixture/);
 const anonymous=await fetch(base+receipt.url);assert.equal(anonymous.status,401);await anonymous.arrayBuffer();
});

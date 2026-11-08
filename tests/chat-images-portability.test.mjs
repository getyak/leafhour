import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {createCanvas} from '@napi-rs/canvas';
import {createChatImages} from '../server/chat-images.mjs';
import {portableChatTurns} from '../app/portable-chat.mjs';

const owner={id:'image-owner'},other={id:'other-image-owner'};
const sha=value=>createHash('sha256').update(value).digest('hex');
const picture=()=>{const canvas=createCanvas(4,3);canvas.getContext('2d').fillRect(0,0,4,3);return canvas.toBuffer('image/png');};
function setup({configured=true}={}){
 const rows=new Map(),blobs=new Map();let calls=0;
 const service=createChatImages({env:configured?{ARK_API_KEY:'isolated-placeholder'}:{},store:{
  read:async(key,fallback)=>structuredClone(rows.get(key)??fallback),
  mutate:async(key,fallback,operation)=>{const row=structuredClone(rows.get(key)??fallback),result=await operation(row);rows.set(key,row);return result;},
  putBlob:async(key,value)=>blobs.set(key,Buffer.from(value)),blob:async key=>Buffer.from(blobs.get(key))
 },fetchImpl:async()=>{calls++;return Response.json({data:[{b64_json:picture().toString('base64')}]});}});
 return {service,calls:()=>calls,rows,blobs};
}
const input={prompt:'A quiet imaginary reading scene.',title:'Reading scene'};
test('image originals export and restore byte-for-byte without invoking generation',async()=>{
 const source=setup(),destination=setup({configured:false}),receipt=await source.service.generate(owner,'turn-original',input);
 const asset=await source.service.exportImage(owner,receipt);
 assert.deepEqual(await destination.service.restoreImage(owner,asset,{validateOnly:true}),receipt);
 await assert.rejects(destination.service.bytes(owner,receipt.id),{status:404});
 assert.deepEqual(await destination.service.restoreImage(owner,asset,{validateOnly:false}),receipt);
 assert.deepEqual(await destination.service.bytes(owner,receipt.id),await source.service.bytes(owner,receipt.id));
 assert.equal(destination.calls(),0);assert.equal(destination.service.available,false);assert.equal(source.calls(),1);
 assert.deepEqual(await destination.service.exportImage(owner,receipt),asset);
 await assert.rejects(destination.service.bytes(other,receipt.id),{status:404});
 await assert.rejects(source.service.exportImage(other,receipt),{status:404});
});
test('image backup verifies the receipt, PNG signature, dimensions, chunks and checksum before writes',async()=>{
 const source=setup(),receipt=await source.service.generate(owner,'turn-validation',input),asset=await source.service.exportImage(owner,receipt);
 const mutations=[
  value=>{value.receipt.url='https://untrusted.example/image.png';},
  value=>{value.receipt.width=5;},
  value=>{value.receipt.sha256='a'.repeat(64);},
  value=>{value.parts[0]='not-base64';},
  value=>{value.parts.push(value.parts[0]);},
  value=>{const bytes=Buffer.concat([Buffer.from(value.parts[0],'base64'),Buffer.from('unexpected trailing content')]);value.parts=[bytes.toString('base64')];value.receipt.bytes=bytes.length;value.receipt.sha256=sha(bytes);},
  value=>{const bytes=Buffer.from('This is not a PNG');value.parts=[bytes.toString('base64')];value.receipt.bytes=bytes.length;value.receipt.sha256=sha(bytes);}
 ];
 for(const mutate of mutations){const destination=setup(),damaged=structuredClone(asset);mutate(damaged);
  await assert.rejects(destination.service.restoreImage(owner,damaged,{validateOnly:true}));
  assert.equal(destination.rows.size,0);assert.equal(destination.blobs.size,0);assert.equal(destination.calls(),0);
 }
});
test('restoring an image cannot replace a conflicting existing receipt or bytes',async()=>{
 const source=setup(),receipt=await source.service.generate(owner,'turn-conflict',input),asset=await source.service.exportImage(owner,receipt);
 const conflict=structuredClone(asset);conflict.receipt.title='Another illustration';
 await assert.rejects(source.service.restoreImage(owner,conflict,{validateOnly:false}),{status:409});
 assert.deepEqual(await source.service.exportImage(owner,receipt),asset);assert.equal(source.calls(),1);
});
test('portable completed answers retain original image metadata and reject forged links or excess images',()=>{
 const id=randomUUID(),bytes=picture(),image={id,...input,model:'isolated-fixture',mimeType:'image/png',bytes:bytes.length,sha256:sha(bytes),width:4,height:3,url:'/api/library/chat-images/'+id};
 const book={bookId:'sample',contentVersion:'v1',sections:[{chapterId:'ch1',paragraphs:[{id:'p1',original:'Read.'}]}]};
 const history={kind:'marginalia-reader-chat',schemaVersion:1,bookId:'sample',turns:[{id:'turn-1',passageId:'p1',contentVersion:'v1',createdAt:'2026-11-08T00:00:00.000Z',text:'Draw the scene',origin:'user',status:'completed',answer:{kind:'conversation',summary:'AI scene illustration.',origin:'ai',sourceRefs:[],recommendations:[],images:[image]}}]};
 assert.deepEqual(portableChatTurns(history,book)[0].answer.images,[image]);
 for(const invalid of [[{...image,url:'https://untrusted.example/image.png'}],[image,image],{...image}]){
  const changed=structuredClone(history);changed.turns[0].answer.images=invalid;assert.throws(()=>portableChatTurns(changed,book));
 }
});

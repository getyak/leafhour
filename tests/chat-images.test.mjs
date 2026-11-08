import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createCanvas} from '@napi-rs/canvas';
import {randomFillSync} from 'node:crypto';
import {createChatImages} from '../server/chat-images.mjs';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';
import {createReadingAgentTools} from '../server/reading-agent-tools.mjs';

async function fixture(t,fetchImpl,wrapStore=store=>store){const dir=await mkdtemp(path.join(tmpdir(),'leafhour-images-'));t.after(()=>rm(dir,{recursive:true,force:true}));return createChatImages({store:wrapStore(createIngestionStorage({dataDir:dir})),env:{ARK_API_KEY:'isolated-secret'},fetchImpl});}
const owner={id:'image-owner'},other={id:'image-other'},args={title:'河岸上的白兔',prompt:'爱丽丝坐在河岸，看到一只拿着怀表的白兔，午后的树荫，水彩插画。'};
const png=()=>createCanvas(64,48).toBuffer('image/png');
test('a realistic 2K image decodes without overflowing the base64 validator',async t=>{
 const canvas=createCanvas(2048,1024),context=canvas.getContext('2d'),pixels=context.createImageData(2048,1024);
 randomFillSync(pixels.data);context.putImageData(pixels,0,0);const input=canvas.toBuffer('image/png');
 assert.ok(input.length>4*1024*1024);
 const service=await fixture(t,async()=>Response.json({data:[{b64_json:input.toString('base64')}]}));
 const result=await service.generate(owner,'large-image',args);
 assert.equal(result.width,2048);assert.equal(result.height,1024);
 assert.equal((await service.bytes(owner,result.id)).length,result.bytes);
});
test('scene tool saves one owned image and repeated calls never dispatch again',async t=>{
 let calls=0;const service=await fixture(t,async(url,options)=>{calls++;assert.equal(url,'https://ark.cn-beijing.volces.com/api/v3/images/generations');const body=JSON.parse(options.body);assert.equal(body.prompt,args.prompt);assert.equal(body.response_format,'b64_json');return Response.json({data:[{b64_json:png().toString('base64')}]});});
 const result=await service.generate(owner,'turn-one',args);
 assert.equal(result.title,args.title);assert.equal(result.width,64);assert.equal(result.height,48);assert.ok((await service.bytes(owner,result.id)).equals(png()));
 assert.deepEqual(await service.generate(owner,'turn-one',args),result);assert.equal(calls,1);
 await assert.rejects(service.generate(owner,'turn-one',{...args,prompt:'Different scene'}),{status:409});
 await assert.rejects(service.bytes(other,result.id),{status:404});await assert.rejects(service.bytes(null,result.id),{status:401});
});
test('uncertain dispatch and cancellation preserve the fence without retrying or exposing provider secrets',async t=>{
 let calls=0;const service=await fixture(t,async()=>{calls++;throw Error('isolated-secret raw provider message');});
 await assert.rejects(service.generate(owner,'uncertain',args),error=>!error.message.includes('isolated-secret'));
 await assert.rejects(service.generate(owner,'uncertain',args),{status:409});assert.equal(calls,1);
 const controller=new AbortController();controller.abort();await assert.rejects(service.generate(owner,'cancelled',args,{signal:controller.signal}));assert.equal(calls,1);
});
test('reading agents only receive the image tool through the interactive capability and retain its actual receipt',async()=>{
 const base={library:{},user:owner,bookId:'book',scope:'book'};
 const unavailable=createReadingAgentTools(base);assert.ok(!unavailable.definitions.some(d=>d.name==='reader_generate_image'));
 let passed;const receipt={id:'actual',url:'/api/library/chat-images/actual',title:args.title};
 const tools=createReadingAgentTools({...base,generateImage:async value=>{passed=value;return receipt;}});
 assert.ok(tools.definitions.some(d=>d.name==='reader_generate_image'));
 assert.deepEqual((await tools.execute('reader_generate_image',args)).image,receipt);assert.deepEqual(passed,args);assert.deepEqual(tools.images(),[receipt]);
 assert.ok((await tools.execute('reader_generate_image',{...args,ownerId:'other'})).error);
});

test('cached image receipt is withheld if authorization changes while loading it',async t=>{
 let calls=0;const service=await fixture(t,async()=>{calls++;return Response.json({data:[{b64_json:png().toString('base64')}]});});
 await service.generate(owner,'cached-switch',args);let checks=0;
 await assert.rejects(service.generate(owner,'cached-switch',args,{authorize:async()=>++checks===1}),{status:409});assert.equal(calls,1);
});
test('cached receipt rechecks cancellation and authorization after linking the paid result',async t=>{
 let calls=0,authorized=true;const controller=new AbortController();
 const service=await fixture(t,async()=>{calls++;return Response.json({data:[{b64_json:png().toString('base64')}]});});
 await service.generate(owner,'cached-link',args);
 await assert.rejects(service.generate(owner,'cached-link',args,{authorize:async()=>authorized,onSaved:async()=>{authorized=false;}}),{status:409});
 await assert.rejects(service.generate(owner,'cached-link',args,{signal:controller.signal,onSaved:async()=>{controller.abort();}}),{name:'AbortError'});assert.equal(calls,1);
});

test('account change while storing a generated image withholds receipt and preserves paid result',async t=>{
 let authorized=true,calls=0;
 const service=await fixture(t,async()=>{calls++;return Response.json({data:[{b64_json:png().toString('base64')}]});},store=>({...store,putBlob:async(...values)=>{await store.putBlob(...values);authorized=false;}}));
 await assert.rejects(service.generate(owner,'save-switch',args,{authorize:async()=>authorized}));
 const recovered=await service.generate(owner,'save-switch',args,{authorize:async()=>true});assert.equal(recovered.title,args.title);assert.equal(calls,1);
});

test('cancellation while storing a generated image does not deliver a receipt or repeat the provider',async t=>{
 const controller=new AbortController();let calls=0;
 const service=await fixture(t,async()=>{calls++;return Response.json({data:[{b64_json:png().toString('base64')}]});},store=>({...store,putBlob:async(...values)=>{await store.putBlob(...values);controller.abort();}}));
 await assert.rejects(service.generate(owner,'save-cancel',args,{signal:controller.signal}),{name:'AbortError'});
 const recovered=await service.generate(owner,'save-cancel',args);assert.equal(recovered.title,args.title);assert.equal(calls,1);
});

import {createHash,randomUUID} from 'node:crypto';
import {normalizeChatImageReceipt,valueEqual} from '../app/portable-chat.mjs';

const hash=value=>createHash('sha256').update(value).digest('hex');
const fail=(message,status=503)=>Object.assign(Error(message),{status});
export const CHAT_IMAGE_MODEL='doubao-seedream-5-0-pro-260628';
export const CHAT_IMAGE_MAX_BYTES=12*1024*1024;
const PART_BYTES=192*1024,PNG_SIGNATURE=Buffer.from([137,80,78,71,13,10,26,10]),PNG_END=Buffer.from([0,0,0,0,73,69,78,68,174,66,96,130]);
const validId=id=>typeof id==='string'&&/^[a-f0-9-]{36}$/.test(id);

/** One explicit scene illustration per conversation turn, with a durable dispatch fence. */
export function createChatImages({store,env=process.env,fetchImpl=fetch}){
 const key=env.ARK_API_KEY?.trim(),model=env.ARK_IMAGE_MODEL||CHAT_IMAGE_MODEL;
 const base=(env.ARK_BASE_URL||'https://ark.cn-beijing.volces.com/api/v3').replace(/\/$/,'');
 const root=user=>{if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);return 'chat-images/'+hash(user.id)+'/';};
 const target=(user,id)=>{if(!validId(id))throw fail('找不到这张图片',404);return root(user)+id;};
 const receipt=row=>({id:row.id,title:row.title,prompt:row.prompt,model:row.model,mimeType:'image/png',bytes:row.bytes,sha256:row.sha256,width:row.width,height:row.height,url:'/api/library/chat-images/'+row.id});
 async function generate(user,turnId,{prompt,title},{signal,authorize=async()=>true,onSaved=async()=>{}}={}){
  root(user);if(!key)throw fail('生图服务尚未配置');
  if(typeof turnId!=='string'||!turnId||typeof prompt!=='string'||!prompt.trim()||prompt.length>4000||!prompt.isWellFormed()||typeof title!=='string'||!title.trim()||title.length>120||!title.isWellFormed())throw fail('生图场景描述不完整',422);
  signal?.throwIfAborted();if(!await authorize())throw fail('账户或对话已变化',409);
  const fingerprint=hash(JSON.stringify({prompt,title,model})),attempt=root(user)+'turn-'+hash(turnId),id=randomUUID();
  const claim=await store.mutate(attempt,{},row=>{
   if(row.id){if(row.fingerprint!==fingerprint)throw fail('本条消息已提交过另一幅图片，请另发一条消息',409);return {dispatch:false,id:row.id,status:row.status};}
   Object.assign(row,{id,fingerprint,status:'submitted'});return {dispatch:true,id,status:'submitted'};
  });
  if(!claim.dispatch){const cached=await store.read(target(user,claim.id),null);signal?.throwIfAborted();if(!await authorize())throw fail('账户或对话已变化',409);if(cached?.status==='completed'){await onSaved(receipt(cached));signal?.throwIfAborted();if(!await authorize())throw fail('账户或对话已变化',409);return receipt(cached);}throw fail('这次生图已提交，结果尚未核对；请勿重复生成',409);}
  try{
   signal?.throwIfAborted();if(!await authorize())throw fail('账户或对话已变化',409);
   const response=await fetchImpl(base+'/images/generations',{method:'POST',headers:{Authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify({model,prompt,size:'2K',response_format:'b64_json',output_format:'png',stream:false,watermark:true}),signal:signal?AbortSignal.any([signal,AbortSignal.timeout(90000)]):AbortSignal.timeout(90000)});
   await store.mutate(attempt,null,saved=>{saved.providerHttpStatus=response.status;return null;});
   if(!response.ok){await response.body?.cancel();throw fail('图片暂时未能生成');}
   let length=0;const chunks=[];for await(const chunk of response.body){length+=chunk.length;if(length>18*1024*1024)throw fail('生成的图片过大');chunks.push(chunk);}
   const value=JSON.parse(Buffer.concat(chunks)),encoded=value.data?.[0]?.b64_json;
   if(typeof encoded!=='string'||encoded.length>16*1024*1024||!encoded.length||!/^[A-Za-z0-9+/]*={0,2}$/.test(encoded))throw fail('生成的图片格式无法核对');
   const input=Buffer.from(encoded,'base64');if(input.toString('base64')!==encoded)throw fail('生成的图片格式无法核对');if(input.length>CHAT_IMAGE_MAX_BYTES)throw fail('生成的图片过大');
   const {loadImage,createCanvas}=await import('@napi-rs/canvas');
   const image=await loadImage(input);if(image.width<1||image.height<1||image.width>4096||image.height>4096||image.width*image.height>12e6)throw fail('生成的图片尺寸无法核对');
   const canvas=createCanvas(image.width,image.height);canvas.getContext('2d').drawImage(image,0,0);const bytes=canvas.toBuffer('image/png');
   if(bytes.length>CHAT_IMAGE_MAX_BYTES)throw fail('生成的图片过大');
   signal?.throwIfAborted();if(!await authorize())throw fail('账户或对话已变化',409);
   const row={id,title,prompt,model,width:image.width,height:image.height,bytes:bytes.length,sha256:hash(bytes),status:'completed'};
   await store.putBlob(target(user,id)+'/image',bytes);
   await store.mutate(target(user,id),{},saved=>{Object.assign(saved,row);return null;});
   await store.mutate(attempt,null,saved=>{saved.status='completed';return null;});
   await onSaved(receipt(row));
   signal?.throwIfAborted();if(!await authorize())throw fail('账户或对话已变化',409);
   return receipt(row);
  }catch(error){if(signal?.aborted)signal.throwIfAborted();throw fail('这次生图未完成，已保留请求状态，请勿自动重复生成');}
 }
 async function bytes(user,id){const row=await store.read(target(user,id),null);if(row?.status!=='completed')throw fail('找不到这张图片',404);const content=await store.blob(row.blobKey||target(user,id)+'/image');if(content.length!==row.bytes||hash(content)!==row.sha256)throw fail('图片校验失败',422);return content;}
 async function checkedPNG(content,input){
  if(content.length!==input.bytes||hash(content)!==input.sha256||content.length<45||!content.subarray(0,8).equals(PNG_SIGNATURE)||!content.subarray(-12).equals(PNG_END)||content.readUInt32BE(8)!==13||content.subarray(12,16).toString()!=='IHDR'||content.readUInt32BE(16)!==input.width||content.readUInt32BE(20)!==input.height)throw fail('备份图片原件校验失败',422);
  try{const {loadImage}=await import('@napi-rs/canvas');const decoded=await loadImage(content);if(decoded.width!==input.width||decoded.height!==input.height)throw Error('size');}catch{throw fail('备份图片 PNG 无法完整解码',422);}
 }
 async function exportImage(user,input){
  const normalized=normalizeChatImageReceipt(input),row=await store.read(target(user,normalized.id),null);
  if(row?.status!=='completed')throw fail('找不到这张图片',404);
  if(!valueEqual(receipt(row),normalized))throw fail('图片回执与原件不一致',409);
  const content=await bytes(user,normalized.id);await checkedPNG(content,normalized);
  const parts=[];for(let at=0;at<content.length;at+=PART_BYTES)parts.push(content.subarray(at,at+PART_BYTES).toString('base64'));
  return {receipt:normalized,parts};
 }
 async function restoreImage(user,asset,{validateOnly=true}={}){
  root(user);const input=normalizeChatImageReceipt(asset?.receipt),key=target(user,input.id);
  if(!asset||Object.keys(asset).some(field=>!['receipt','parts'].includes(field))||!Array.isArray(asset.parts)||asset.parts.length!==Math.ceil(input.bytes/PART_BYTES))throw fail('备份图片分段无效',422);
  const buffers=[];for(let index=0;index<asset.parts.length;index++){
   const encoded=asset.parts[index];if(typeof encoded!=='string'||encoded.length>Math.ceil(PART_BYTES/3)*4||!(/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/).test(encoded))throw fail('备份图片分段无效',422);
   const content=Buffer.from(encoded,'base64');if(content.length!==Math.min(PART_BYTES,input.bytes-index*PART_BYTES)||content.toString('base64')!==encoded)throw fail('备份图片大小不完整',422);buffers.push(content);
  }
  const content=Buffer.concat(buffers);await checkedPNG(content,input);
  const checkExisting=row=>{if(row?.id&&!valueEqual(receipt(row),input))throw fail('备份图片与已有原件冲突，未覆盖',409);};
  checkExisting(await store.read(key,null));
  if(validateOnly)return input;
  // Content-addressed bytes make an optimistic transaction retry harmless even
  // if another restore claims this id concurrently with different originals.
  const blobKey=key+'/image-'+input.sha256;await store.putBlob(blobKey,content);
  await store.mutate(key,{},row=>{checkExisting(row);Object.assign(row,input,{status:'completed',blobKey});return null;});
  return input;
 }
 return {available:!!key,generate,bytes,exportImage,restoreImage};
}

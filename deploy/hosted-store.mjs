import {executionDeliveryContext} from '../packages/domain/execution-delivery.mjs';
import {digest,fail,MAX_FILE_BYTES} from '../server/document-import.mjs';
import {randomUUID} from 'node:crypto';
import {gzipSync,gunzipSync} from 'node:zlib';
import {documentByteLimit,documentLimitMessage} from '../app/import-limits.mjs';

export const BLOB_CHUNK_BYTES=8*1024*1024;
const BLOB_MAGIC=Buffer.from('\0LEAFHOUR_CHUNKS_V1\n');
async function boundedMap(rows,fn){const result=[];for(let n=0;n<rows.length;n+=6)result.push(...await Promise.all(rows.slice(n,n+6).map(fn)));return result;}

export function createHostedStore({env=process.env,fetcher=fetch}={}){
  const publicBase=env.SUPABASE_URL?.replace(/\/$/,''),secret=env.SUPABASE_SECRET_KEY;
  if(!publicBase?.startsWith('https://')||!secret)throw fail('云端书房尚未配置',503);
  if(env.SUPABASE_INTERNAL_URL!==undefined&&env.SUPABASE_INTERNAL_URL!=='http://127.0.0.1:18430')throw fail('内部数据服务地址无效',503);
  const base=env.SUPABASE_INTERNAL_URL||publicBase;
  const headers={apikey:secret,...(secret.startsWith('eyJ')?{Authorization:'Bearer '+secret}:{})};
  async function request(route,options={}){
    const response=await fetcher(base+route,{...options,...(env.SUPABASE_INTERNAL_URL?{redirect:'error'}:{}),headers:{...headers,...options.headers},signal:AbortSignal.timeout(45000)});
    if(!response.ok){
      await response.arrayBuffer();
      const error=fail('云端书房暂时无法完成操作，请重试',response.status===404?404:503);
      // Preserve the upstream classification for internal retry decisions without
      // changing the public status or exposing the storage response body.
      Object.defineProperty(error,'upstreamStatus',{value:response.status});
      throw error;
    }
    return response;
  }
  const json=async(route,options)=> (await request(route,options)).json();
  const keyOf=file=>String(file).replaceAll('\\','/');
  async function snapshot(file,fallback){const rows=await json('/rest/v1/reader_documents?key=eq.'+encodeURIComponent(keyOf(file))+'&select=value,version');if(!rows[0])return {data:structuredClone(fallback),version:0};let data=rows[0].value;if(data?.kind==='leafhour-json-blob-v1'){if(typeof data.file!=='string'||!data.file.startsWith('json/'+digest(keyOf(file))+'/'))throw fail('书籍内容引用无效',409);const bytes=await blob(data.file);if(digest(bytes)!==data.sha256)throw fail('书籍内容校验失败',409);data=JSON.parse(gunzipSync(bytes,{maxOutputLength:100*1024*1024}));}return {data,version:rows[0].version};}
  async function mutate(file,fallback,operation,{beforeCommit}={}){
    for(let attempt=0;attempt<12;attempt++){
      const {data,version}=await snapshot(file,fallback),result=await operation(data);
      let value=data;const encoded=Buffer.from(JSON.stringify(data));if(encoded.length>3500000&&keyOf(file)!=='execution/queue/v1'){const packed=gzipSync(encoded),target='json/'+digest(keyOf(file))+'/'+randomUUID();await putBlob(target,packed);value={kind:'leafhour-json-blob-v1',file:target,sha256:digest(packed)};}
      // Dispatching this CAS is the commit point. Cancellation before it must
      // not publish staged generation; after dispatch its receipt is recoverable.
      await beforeCommit?.();
      const delivery=executionDeliveryContext(),receipt=delivery?.accept(result)?delivery:null;
      await receipt?.validate?.();
      const body={document_key:keyOf(file),expected_version:version,document_value:value,...(receipt?{execution_job_id:receipt.jobId,execution_receipt_id:receipt.receiptId,execution_owner_id:receipt.ownerId,execution_result_digest:receipt.resultDigest}:{})};
      let saved;
      try{saved=await json('/rest/v1/rpc/'+(receipt?'reader_document_cas_delivery':'reader_document_cas'),{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});}
      catch(error){
        // A lost HTTP response is reconciled from the transaction's unique
        // receipt. Never rerun the provider or overwrite a later domain edit.
        if(!receipt)throw error;
        const committed=await executionReceipt(receipt.jobId).catch(()=>null);
        if(!committed||committed.receiptId!==receipt.receiptId||committed.resultDigest!==receipt.resultDigest||committed.ownerId!==receipt.ownerId||committed.documentKey!==keyOf(file))throw error;
        return result;
      }
      if(saved)return result;
    }
    throw fail('书房正在另一处更新，请重试',409);
  }
  const objectPath=file=>'originals/'+digest(keyOf(file));
  const objectRoute=key=>'/storage/v1/object/reader-originals/'+key;
  const readObject=async key=>Buffer.from(await (await request(objectRoute(key))).arrayBuffer());
  const writeObject=(key,bytes)=>request(objectRoute(key),{method:'POST',headers:{'Content-Type':'application/octet-stream','x-upsert':'true'},body:bytes});
  const manifestOf=bytes=>{if(bytes.length>65536||!bytes.subarray(0,BLOB_MAGIC.length).equals(BLOB_MAGIC))return null;try{const m=JSON.parse(bytes.subarray(BLOB_MAGIC.length));return m.kind==='leafhour-blob-chunks-v1'?m:null;}catch{throw fail('原文件分块信息无效',409);}};
  async function blob(file){const bytes=await readObject(objectPath(file)),m=manifestOf(bytes);if(!m)return bytes;if(!Number.isSafeInteger(m.size)||m.size>MAX_FILE_BYTES||!Array.isArray(m.parts)||m.parts.length>128)throw fail('原文件分块信息无效',409);const parts=await boundedMap(m.parts,async p=>{const b=await readObject(p.key);if(b.length!==p.size||digest(b)!==p.sha256)throw fail('原文件分块校验失败',409);return b;});const out=Buffer.concat(parts);if(out.length!==m.size||digest(out)!==m.sha256)throw fail('原文件校验失败',409);return out;}
  async function blobInfo(file){try{const r=await request(objectRoute(objectPath(file)),{method:'HEAD'});let size=Number(r.headers.get('content-length'));if(size<65536){const m=manifestOf(await readObject(objectPath(file)));if(m)size=m.size;}if(!Number.isSafeInteger(size)||size<1||size>MAX_FILE_BYTES)throw fail('原文件信息无法核验',409);return {size};}catch(e){if(e.status===404)return null;throw e;}}
  const writeManifest=(file,manifest)=>writeObject(objectPath(file),Buffer.concat([BLOB_MAGIC,Buffer.from(JSON.stringify(manifest))]));
  async function adoptBlob(file,parts,{size,sha256}){if(!Number.isSafeInteger(size)||size<1||size>MAX_FILE_BYTES||parts.length>128)throw fail('原文件分块信息无效',409);await writeManifest(file,{kind:'leafhour-blob-chunks-v1',size,sha256,parts:parts.map(p=>({key:p.key??objectPath(p.target),size:p.size,sha256:p.sha256}))});}
  async function putBlob(file,bytes){if(bytes.length>MAX_FILE_BYTES)throw fail('文件超过 256 MB',413);const key=objectPath(file);if(bytes.length<=BLOB_CHUNK_BYTES){await writeObject(key,bytes);return {parts:[{target:file,size:bytes.length,sha256:digest(bytes)}]};}const slices=[];for(let offset=0;offset<bytes.length;offset+=BLOB_CHUNK_BYTES)slices.push(bytes.subarray(offset,offset+BLOB_CHUNK_BYTES));const parts=await boundedMap(slices,async b=>{const partKey=key+'/parts/'+digest(b);await writeObject(partKey,b);return {key:partKey,size:b.length,sha256:digest(b)};});await writeManifest(file,{kind:'leafhour-blob-chunks-v1',size:bytes.length,sha256:digest(bytes),parts});return {parts};}
  async function putSingleBlob(file,bytes){if(!Buffer.isBuffer(bytes)||bytes.length<1||bytes.length>20*1024*1024)throw fail('这一批扫描文件超过 20 MB，请减小页面图片后重试',413);await writeObject(objectPath(file),bytes);}

  async function deleteBlob(file){
    const key=objectPath(file);let bytes;
    try{bytes=await readObject(key);}catch(error){if(error.status===404)return;throw error;}
    const manifest=manifestOf(bytes),prefixes=[key];
    if(manifest){
      if(!Array.isArray(manifest.parts)||manifest.parts.some(p=>typeof p.key!=='string'||!p.key.startsWith(key+'/parts/')||!/^[a-f0-9]{64}$/.test(p.key.slice((key+'/parts/').length))))throw fail('文件删除范围无法核验',409);
      prefixes.unshift(...manifest.parts.map(p=>p.key));
    }
    await request('/storage/v1/object/reader-originals',{method:'DELETE',headers:{'Content-Type':'application/json'},body:JSON.stringify({prefixes})});
  }
  async function deleteDocument(file){
    const rows=await json('/rest/v1/reader_documents?key=eq.'+encodeURIComponent(keyOf(file))+'&select=value');
    const value=rows[0]?.value;
    if(value?.kind==='leafhour-json-blob-v1'){
      if(typeof value.file!=='string'||!value.file.startsWith('json/'+digest(keyOf(file))+'/'))throw fail('书籍内容引用无效',409);
      await deleteBlob(value.file);
    }
    await request('/rest/v1/reader_documents?key=eq.'+encodeURIComponent(keyOf(file)),{method:'DELETE'});
  }

  async function downloadLayout(file,expected={}){
    const head=await request(objectRoute(objectPath(file)),{method:'HEAD'}),size=Number(head.headers.get('content-length'));
    const m=size<65536?manifestOf(await readObject(objectPath(file))):null;
    // Bind the trusted server-generated manifest to the authorized book before
    // signing any part. User file bytes that imitate a manifest cannot substitute
    // another source. Full byte/hash verification remains in the downloader.
    if(m){
      const validParts=Array.isArray(m.parts)&&m.parts.length>0&&m.parts.length<=128&&m.parts.every(p=>p&&typeof p.key==='string'&&/^originals\/[a-f0-9]{64}(?:\/parts\/[a-f0-9]{64})?$/.test(p.key)&&Number.isSafeInteger(p.size)&&p.size>0&&typeof p.sha256==='string'&&/^[a-f0-9]{64}$/.test(p.sha256));
      const validSize=Number.isSafeInteger(m.size)&&m.size>0&&m.size<=MAX_FILE_BYTES;
      const sourceMatches=(expected.size===undefined||m.size===expected.size)&&(expected.sha256===undefined||m.sha256===expected.sha256);
      if(!validParts||!validSize||typeof m.sha256!=='string'||!/^[a-f0-9]{64}$/.test(m.sha256)||m.parts.reduce((n,p)=>n+p.size,0)!==m.size||!sourceMatches)throw fail('原文件分块信息无法核验',409);
    }
    else if(!Number.isSafeInteger(size)||size<1||size>MAX_FILE_BYTES||expected.size!==undefined&&size!==expected.size)throw fail('原文件大小无法核验',409);
    return {size:m?.size||size,parts:m?.parts||[{key:objectPath(file),size,sha256:null}]};
  }
  async function blobReferences(file,expected={}){const {parts}=await downloadLayout(file,expected);return parts.map(p=>{const sha256=p.sha256??expected.sha256;if(typeof sha256!=='string'||!/^[a-f0-9]{64}$/.test(sha256))throw fail('原文件引用无法核验',409);return {...p,sha256};});}
  async function blobDownloads(file,expected={}){const layout=await downloadLayout(file,expected);
    return boundedMap(layout.parts,async part=>{const signed=await json('/storage/v1/object/sign/reader-originals/'+part.key,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({expiresIn:3600})});const target=new URL(signed.signedURL.startsWith('/object/')?'/storage/v1'+signed.signedURL:signed.signedURL,publicBase+'/storage/v1/');if(target.origin!==new URL(publicBase).origin||!target.pathname.startsWith('/storage/v1/object/sign/'))throw fail('原文件地址无效',503);return {url:target.href,sha256:part.sha256||null,size:part.size};});
  }
  const rangeLayoutLimit=64,rangeLayoutTtlMs=300_000;
  const rangeLayouts=new Map(),pendingRangeLayouts=new Map();
  async function rangeLayout(file,sha256){
    const key=JSON.stringify([keyOf(file),sha256===undefined,sha256]);
    const cached=rangeLayouts.get(key);
    if(cached?.until>Date.now())return cached.layout;
    rangeLayouts.delete(key);
    const pending=pendingRangeLayouts.get(key);
    if(pending)return pending;
    if(pendingRangeLayouts.size>=rangeLayoutLimit)return downloadLayout(file,{sha256});

    const lookup=downloadLayout(file,{sha256});
    pendingRangeLayouts.set(key,lookup);
    try{
      const layout=await lookup;
      if(rangeLayouts.size>=rangeLayoutLimit)rangeLayouts.delete(rangeLayouts.keys().next().value);
      rangeLayouts.set(key,{layout,until:Date.now()+rangeLayoutTtlMs});
      return layout;
    }finally{
      pendingRangeLayouts.delete(key);
    }
  }
  async function blobRange(file,{offset,length,sha256}){
    if(!Number.isSafeInteger(offset)||offset<0||!Number.isSafeInteger(length)||length<1||length>1048576)throw fail('原文件分段位置无效');
    const {size,parts}=await rangeLayout(file,sha256);
    if(offset>=size||offset+length>size)throw fail('原文件分段超出范围');
    const chunks=[];let base=0;
    for(const part of parts){const start=Math.max(0,offset-base),end=Math.min(part.size,offset+length-base);base+=part.size;if(start>=end)continue;
      const response=await request(objectRoute(part.key),{headers:{Range:'bytes='+start+'-'+(end-1)}}),expected=end-start;
      if(response.status!==206||response.headers.get('content-range')!=='bytes '+start+'-'+(end-1)+'/'+part.size||Number(response.headers.get('content-length'))!==expected){await response.body?.cancel();throw fail('原文件分段响应无法核验',409);}
      const buffer=Buffer.alloc(expected),reader=response.body.getReader();let received=0;
      try{while(true){const {value,done}=await reader.read();if(done)break;if(received+value.length>expected)throw fail('原文件分段大小不正确',409);buffer.set(value,received);received+=value.length;}}finally{await reader.cancel().catch(()=>{});reader.releaseLock();}
      if(received!==expected)throw fail('原文件分段未完整取回',503);chunks.push(buffer);
    }
    const bytes=Buffer.concat(chunks);if(bytes.length!==length)throw fail('原文件分段不完整',409);return {bytes,offset,total:size};
  }
  async function signedBlob(file,{expiresIn=60}={}){
    if(!Number.isInteger(expiresIn)||expiresIn<60||expiresIn>3600)throw fail('下载链接有效期无效',400);
    const signed=await json('/storage/v1/object/sign/reader-originals/'+objectPath(file),{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({expiresIn})});
    if(typeof signed.signedURL!=='string')throw fail('原文件下载地址未准备好',503);
    const target=new URL(signed.signedURL.startsWith('/object/')?'/storage/v1'+signed.signedURL:signed.signedURL,publicBase+'/storage/v1/');
    if(target.origin!==new URL(publicBase).origin||!target.pathname.startsWith('/storage/v1/object/sign/'))throw fail('原文件下载地址无效',503);
    return target.href;
  }
  const uploadedBlob=file=>readObject(objectPath(file));
  async function uploadedBlobInfo(file){try{const response=await request(objectRoute(objectPath(file)),{method:'HEAD'});const size=Number(response.headers.get('content-length'));if(!Number.isSafeInteger(size)||size<1||size>MAX_FILE_BYTES)throw fail('上传分块信息无法核验',409);return {size};}catch(error){if(error.status===404)return null;throw error;}}
  async function signedUpload(file){
    const key=objectPath(file),signed=await json('/storage/v1/object/upload/sign/reader-originals/'+key,{method:'POST',headers:{'Content-Type':'application/json','x-upsert':'false'},body:'{}'});
    if(typeof signed.url!=='string')throw fail('上传地址未准备好',503);
    const target=new URL(signed.url.startsWith('/object/')?'/storage/v1'+signed.url:signed.url,publicBase+'/storage/v1/');
    if(target.origin!==new URL(publicBase).origin||target.pathname!=='/storage/v1/object/upload/sign/reader-originals/'+key)throw fail('上传地址无效',503);
    return {url:target.href,method:'PUT',headers:{'Content-Type':'application/octet-stream','x-upsert':'false'}};
  }
  async function beginUpload(user,input){
    if(!user?.id)throw fail('请先进入自己的书房',401);
    if(typeof input.filename!=='string'||input.filename.length>240||!/^.+\.(pdf|epub|txt|md|markdown)$/i.test(input.filename)||!Number.isSafeInteger(input.bytes)||input.bytes<1||input.bytes>documentByteLimit(input.filename))throw fail(documentLimitMessage);
    await mutate('limits/uploads/'+digest(user.id),{requests:[]},data=>{data.requests=data.requests.filter(time=>Date.now()-time<86400000);if(data.requests.length>=20||data.requests.filter(time=>Date.now()-time<3600000).length>=6)throw fail('这段时间上传较多，请稍后再试',429);data.requests.push(Date.now());});
    const id=randomUUID(),key='uploads/'+digest(user.id)+'/'+id,document='uploads/'+digest(user.id)+'/'+id;
    await mutate(document,{},data=>Object.assign(data,{key,filename:input.filename,bytes:input.bytes,expiresAt:Date.now()+3600000}));
    const signed=await json('/storage/v1/object/upload/sign/reader-originals/'+key,{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});
    if(typeof signed.url!=='string')throw fail('上传地址未准备好',503);
    const target=new URL(signed.url.startsWith('/object/')?'/storage/v1'+signed.url:signed.url,publicBase+'/storage/v1/');
    if(target.origin!==new URL(publicBase).origin||!target.pathname.startsWith('/storage/v1/object/upload/sign/'))throw fail('上传地址无效',503);
    return {id,url:target.href};
  }
  async function completeUpload(user,id,library,{ingestion,duplicatePolicy,operationId}={}){
    if(!user?.id)throw fail('请先进入自己的书房',401);if(typeof id!=='string'||!/^[-a-z0-9]{36}$/.test(id))throw fail('上传标识无效');
    const document='uploads/'+digest(user.id)+'/'+id,{data}=await snapshot(document,null);
    if(!data||data.expiresAt<=Date.now())throw fail('上传已过期，请重新选择文件',410);
    if(ingestion&&data.ingestionId)return ingestion.view(user,data.ingestionId);
    if(data.bookId)return library.getBook(user,data.bookId);
    const bytes=Buffer.from(await (await request(objectRoute(data.key))).arrayBuffer());
    if(bytes.length!==data.bytes||bytes.length>MAX_FILE_BYTES)throw fail('上传文件不完整，请重新上传',422);
    if(ingestion){const job=await ingestion.prepareDocument(user,{filename:data.filename,bytes});await mutate(document,{},row=>{row.ingestionId=job.id;});return job;}
    const book=await library.importDocument(user,{filename:data.filename,bytes,duplicatePolicy,operationId});
    await mutate(document,{},row=>{row.bookId=book.bookId;});
    // Staging copies expire; the verified original is in its separate hash-addressed object.
    await request('/storage/v1/object/reader-originals',{method:'DELETE',headers:{'Content-Type':'application/json'},body:JSON.stringify({prefixes:[data.key]})}).catch(()=>{});
    return book;
  }
  async function reserveTranslation(user,bookId,passageId,{parallel=false}={}){
    const id=randomUUID(),key=digest(user.id+'|'+bookId+'|'+passageId),owner=digest(user.id),book=digest(user.id+'|'+bookId),now=Date.now();
    await mutate('limits/translation',{requests:[],active:{}},data=>{
      data.requests=data.requests.filter(r=>now-r.time<86400000);for(const [key,row]of Object.entries(data.active))if(row.expiresAt<=now)delete data.active[key];
      const busy=message=>Object.assign(fail(message,409),{code:'translation_busy'});
      if(data.active[key])throw busy('这一段正在翻译，请稍后查看');
      if(Object.values(data.active).some(row=>row.book===book&&(!parallel||row.parallel!==true))){
        throw busy('这本书正在保存另一段译文，请稍后再试；当前段落尚未提交翻译。');
      }
      if(Object.keys(data.active).length>=2)throw fail('翻译服务正在处理其他段落，请稍后再试',429);
      // Explicit following windows are bounded by source scope, cancellation and
      // the unchanged platform capacity; a personal ten-request cap would stop
      // even one valid twelve-passage window before it could finish.
      const hour=data.requests.filter(r=>now-r.time<3600000);if(hour.length>=100||data.requests.length>=500)throw fail('翻译服务的可用容量暂时用完，请稍后重试；原文和已保存译文仍可阅读',429);
      data.requests.push({owner,time:now});data.active[key]={id,book,expiresAt:now+180000,...(parallel?{parallel:true}:{})};
    });return {key,id};
  }
  async function releaseTranslation(ticket){await mutate('limits/translation',{requests:[],active:{}},data=>{if(data.active[ticket.key]?.id===ticket.id)delete data.active[ticket.key];});}
  const configureIngestionWake=(origin,token)=>json('/rest/v1/rpc/reader_configure_ingestion_wake',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({wake_origin:origin,derived_token:token})});
  async function executionReceipt(jobId){if(!/^[a-f0-9-]{36}$/.test(jobId))throw fail('Invalid execution receipt',400);const rows=await json('/rest/v1/reader_execution_deliveries?job_id=eq.'+jobId+'&select=job_id,receipt_id,owner_id,result_digest,document_key');return rows[0]?{jobId:rows[0].job_id,receiptId:rows[0].receipt_id,ownerId:rows[0].owner_id,resultDigest:rows[0].result_digest,documentKey:rows[0].document_key}:null;}
  return {executionReceipt,configureIngestionWake,deleteBlob,deleteDocument,read:async(file,fallback)=>(await snapshot(file,fallback)).data,mutate,putBlob,putSingleBlob,adoptBlob,blob,blobInfo,signedBlob,blobDownloads,blobReferences,blobRange,uploadedBlob,uploadedBlobInfo,signedUpload,beginUpload,completeUpload,reserveTranslation,releaseTranslation};
}

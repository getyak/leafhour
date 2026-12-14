// Mechanical pricing renewal: re-observe the official DeepSeek pricing pages
// and, only when both pages are byte-identical to the recorded verification
// receipt (same sha256 and byte length), roll the 7-day validity window
// forward. A byte-identical source proves the published rates did not move,
// so no rate is ever edited here. Any source drift stops the renewal with
// exit code 3 and leaves every file untouched for human review.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {pathToFileURL} from 'node:url';
import path from 'node:path';

export const RENEWAL_SOURCES=Object.freeze({
 CNY:'https://api-docs.deepseek.com/zh-cn/quick_start/pricing/',
 USD:'https://api-docs.deepseek.com/quick_start/pricing/'
});
const DAY=86400000;
export const MAX_VALIDITY_MS=7*DAY;
export const RENEW_WHEN_REMAINING_MS=5*DAY;

const iso=ms=>new Date(ms).toISOString();
const dayStamp=ms=>iso(ms).slice(0,10);

async function fetchSource(fetcher,source){
 const response=await fetcher(source,{signal:AbortSignal.timeout(30000),redirect:'error'});
 if(!response.ok)throw Object.assign(Error('Official pricing source is unavailable'),{code:'PRICING_SOURCE_UNAVAILABLE',source,status:response.status});
 const bytes=Buffer.from(await response.arrayBuffer());
 return {sha256:createHash('sha256').update(bytes).digest('hex'),bytes:bytes.length};
}

function rollWindow(text,{checkedAt,validUntil,version}){
 let out=text;
 out=out.replace(/checkedAt:'[^']+'/,`checkedAt:'${checkedAt}'`);
 out=out.replace(/"checkedAt":\s*"[^"]+"/,`"checkedAt": "${checkedAt}"`);
 out=out.replace(/validUntil:'[^']+'/,`validUntil:'${validUntil}'`);
 out=out.replace(/"validUntil":\s*"[^"]+"/,`"validUntil": "${validUntil}"`);
 out=out.replace(/version:'deepseek-flash-usd-[^']+'/,`version:'${version}'`);
 out=out.replace(/"version":\s*"deepseek-flash-cny-[^"]+"/,`"version": "${version.replace('-usd-','-cny-')}"`);
 out=out.replace(/Verified against the official pricing page on \d{4}-\d{2}-\d{2}\./,`Verified against the official pricing page on ${dayStamp(Date.parse(checkedAt))}.`);
 return out;
}

export async function renewPricing({root=new URL('..',import.meta.url),fetcher=fetch,now=Date.now(),force=false}={}){
 const base=typeof root==='string'?pathToFileURL(root.endsWith(path.sep)?root:root+path.sep):root;
 const read=async rel=>readFile(new URL(rel,base),'utf8');
 const receipt=JSON.parse(await read('harness/pricing-verification.json'));
 const legacy=JSON.parse(await read('harness/pricing.json'));
 const remainingMs=Date.parse(legacy.validUntil)-now;
 if(!force&&remainingMs>RENEW_WHEN_REMAINING_MS)return {status:'fresh',validUntil:legacy.validUntil,remainingHours:remainingMs/3600000};
 const observed={};
 for(const [currency,source] of Object.entries(RENEWAL_SOURCES)){
  const recorded=receipt.sources?.find(row=>row.currency===currency);
  if(!recorded||recorded.source!==source)throw Object.assign(Error('Pricing source receipt is missing'),{code:'PRICING_RECEIPT_INVALID',currency});
  observed[currency]=await fetchSource(fetcher,source);
  if(observed[currency].sha256!==recorded.sha256||observed[currency].bytes!==recorded.bytes){
   return {status:'source-changed',currency,source,recorded:{sha256:recorded.sha256,bytes:recorded.bytes},observed:observed[currency],validUntil:legacy.validUntil,remainingHours:remainingMs/3600000};
  }
 }
 const checkedAt=iso(now),validUntil=iso(now+MAX_VALIDITY_MS),version=`deepseek-flash-usd-${dayStamp(now)}`;
 const files={
  'server/provider-pricing.mjs':rollWindow(await read('server/provider-pricing.mjs'),{checkedAt,validUntil,version}),
  'harness/pricing.json':rollWindow(await read('harness/pricing.json'),{checkedAt,validUntil,version})
 };
 const nextReceipt={...receipt,observedAt:checkedAt,reviewer:'Automated renewal: both official pricing pages are byte-identical to the previous receipt (sha256 and byte length match), so the model version, token rates and standalone tool fees are unchanged.'};
 files['harness/pricing-verification.json']=JSON.stringify(nextReceipt,null,2)+'\n';
 for(const [rel,text] of Object.entries(files))await writeFile(new URL(rel,base),text);
 return {status:'renewed',checkedAt,validUntil,version,previousValidUntil:legacy.validUntil,sources:Object.entries(observed).map(([currency,row])=>({currency,...row}))};
}

if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){
 try{
  const result=await renewPricing({force:process.argv.includes('--force')});
  console.log(JSON.stringify(result,null,2));
  if(result.status==='source-changed')process.exit(3);
 }catch(error){
  console.error(JSON.stringify({status:'error',code:error.code||'RENEWAL_FAILED',message:error.message,source:error.source||null},null,2));
  process.exit(1);
 }
}

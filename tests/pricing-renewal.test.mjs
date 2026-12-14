import assert from 'node:assert/strict';
import {mkdtemp,mkdir,readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import {renewPricing,RENEWAL_SOURCES} from '../tools/renew-pricing.mjs';

const NOW=Date.parse('2026-12-14T09:44:47.000Z');
const PAGES={CNY:Buffer.from('<html>cny pricing</html>'),USD:Buffer.from('<html>usd pricing</html>')};
const digest=bytes=>({sha256:createHash('sha256').update(bytes).digest('hex'),bytes:bytes.length});

async function fixture(validUntil){
 const dir=await mkdtemp(path.join(os.tmpdir(),'leafhour-pricing-renewal-'));
 await mkdir(path.join(dir,'harness'));
 await mkdir(path.join(dir,'server'));
 const receipt={schemaVersion:1,model:'deepseek-flash',modelVersion:'DeepSeek-V4.1-Flash-1017',observedAt:'2026-12-12T04:04:50.083Z',reviewer:'fixture',sources:Object.entries(RENEWAL_SOURCES).map(([currency,source])=>({currency,source,...digest(PAGES[currency])})),verifiedRates:{CNY:{peakInputMiss:2,peakOutput:8,searchPerThousand:5,fetchPerThousand:5},USD:{peakInputMiss:.3,peakCacheRead:.006,peakOutput:1.2,offpeakInputMiss:.15,offpeakCacheRead:.003,offpeakOutput:.6,searchPerThousand:.75,fetchPerThousand:.75}}};
 const legacy={model:'deepseek-flash',currency:'CNY',inputMissPerMillion:2,outputPerMillion:8,source:RENEWAL_SOURCES.CNY,checkedAt:'2026-12-12T04:04:50.083Z',validUntil,version:'deepseek-flash-cny-2026-12-12',modelVersion:'DeepSeek-V4.1-Flash-1017',searchPerThousand:5,fetchPerThousand:5,toolFeeBasis:'standalone-upper-bound'};
 await writeFile(path.join(dir,'harness/pricing-verification.json'),JSON.stringify(receipt,null,2));
 await writeFile(path.join(dir,'harness/pricing.json'),JSON.stringify(legacy,null,2));
 await writeFile(path.join(dir,'server/provider-pricing.mjs'),`// Verified against the official pricing page on 2026-12-12.\nexport const DEEPSEEK_PRICING=Object.freeze({\n version:'deepseek-flash-usd-2026-12-12',model:'deepseek-flash',currency:'USD',\n checkedAt:'2026-12-12T04:04:50.083Z',validUntil:'${validUntil}'\n});\n`);
 return dir;
}
const fetcherFor=pages=>async source=>({ok:true,status:200,arrayBuffer:async()=>pages[source===RENEWAL_SOURCES.CNY?'CNY':'USD']});

test('renewal rolls the window only when both sources are byte-identical',async()=>{
 const root=await fixture('2026-12-19T04:04:50.083Z');
 const result=await renewPricing({root,fetcher:fetcherFor(PAGES),now:NOW});
 assert.equal(result.status,'renewed');
 assert.equal(result.checkedAt,'2026-12-14T09:44:47.000Z');
 assert.equal(result.validUntil,'2026-12-21T09:44:47.000Z');
 const legacy=JSON.parse(await readFile(path.join(root,'harness/pricing.json'),'utf8'));
 assert.equal(legacy.validUntil,result.validUntil);
 assert.equal(legacy.version,'deepseek-flash-cny-2026-12-14');
 assert.equal(legacy.inputMissPerMillion,2);
 const receipt=JSON.parse(await readFile(path.join(root,'harness/pricing-verification.json'),'utf8'));
 assert.equal(receipt.observedAt,result.checkedAt);
 assert.deepEqual(receipt.verifiedRates.USD.peakInputMiss,.3);
 const server=await readFile(path.join(root,'server/provider-pricing.mjs'),'utf8');
 assert.match(server,/version:'deepseek-flash-usd-2026-12-14'/);
 assert.match(server,/Verified against the official pricing page on 2026-12-14\./);
});

test('renewal stops without writing when a source drifted',async()=>{
 const root=await fixture('2026-12-19T04:04:50.083Z');
 const drifted={...PAGES,USD:Buffer.from('<html>usd pricing changed</html>')};
 const result=await renewPricing({root,fetcher:fetcherFor(drifted),now:NOW});
 assert.equal(result.status,'source-changed');
 assert.equal(result.currency,'USD');
 const legacy=JSON.parse(await readFile(path.join(root,'harness/pricing.json'),'utf8'));
 assert.equal(legacy.validUntil,'2026-12-19T04:04:50.083Z');
});

test('renewal is a no-op while the window is still fresh',async()=>{
 const root=await fixture('2026-12-21T09:44:47.000Z');
 let fetched=false;
 const result=await renewPricing({root,fetcher:async()=>{fetched=true;throw Error('must not fetch');},now:NOW});
 assert.equal(result.status,'fresh');
 assert.equal(fetched,false);
});

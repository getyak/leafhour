import test from 'node:test';import assert from 'node:assert/strict';
const module=await import('../server/audio-estimate.mjs').catch(()=>({}));
test('speech preview discloses a bounded approximate reference before generation',()=>{assert.equal(typeof module.estimateAudio,'function');const result=module.estimateAudio([{language:'zh',text:'读'.repeat(240)}],'gemini-3.8-flash-tts',new Date('2026-10-17'));assert.equal(result.seconds,60);assert.equal(result.approximate,true);assert.equal(result.usdRange.currency,'USD');assert.ok(result.usdRange.low>0);assert.ok(result.usdRange.high>result.usdRange.low);assert.match(result.usdRange.source,/ai\.google\.dev/);});
test('an unknown model or expired tariff never gets an invented dollar estimate',()=>{assert.equal(typeof module.estimateAudio,'function');for(const [model,date]of [['other',new Date('2026-10-17')],['gemini-3.8-flash-tts',new Date('2027-01-01')]])assert.equal(module.estimateAudio([{language:'en',text:'read'}],model,date).usdRange,null);});
test('Flash-Lite uses its own dated audio tariff while preserving the full model reference',()=>{
 const clips=[{language:'zh',text:'读'.repeat(240)}],date=new Date('2026-11-11');
 const lite=module.estimateAudio(clips,'gemini-3.8-flash-lite-tts',date),full=module.estimateAudio(clips,'gemini-3.8-flash-tts',date);
 assert.equal(lite.seconds,60);assert.equal(lite.approximate,true);
 assert.equal(lite.usdRange.checkedAt,'2026-11-11');assert.equal(full.usdRange.checkedAt,'2026-10-17');
 assert.equal(lite.usdRange.low,60*.7*25*6/1e6+240/4*.5/1e6);
 assert.equal(lite.usdRange.high,60*1.5*25*6/1e6+240*.5/1e6);
 assert.equal(full.usdRange.high,60*1.5*25*9/1e6+240*.5/1e6);
});
test('Flash-Lite estimates stop outside the verified rate window and never infer rates for lookalike models',()=>{
 const clips=[{language:'en',text:'Read.'}];
 for(const [model,date]of [['gemini-3.8-flash-lite-tts','2026-11-10'],['gemini-3.8-flash-lite-tts','2027-01-01'],['gemini-3.8-flash-lite-tts-next','2026-11-11'],['constructor','2026-11-11']])assert.equal(module.estimateAudio(clips,model,new Date(date)).usdRange,null);
});

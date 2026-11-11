// Dated reference rates only. Never treat an estimate as a bill.
// Audio token conversion: https://ai.google.dev/gemini-api/docs/pricing
const source='https://ai.google.dev/gemini-api/docs/pricing';
const tariffs=new Map([
 ['gemini-3.8-flash-tts',{audio:9,checkedAt:'2026-10-17'}],
 ['gemini-3.8-flash-lite-tts',{audio:6,checkedAt:'2026-11-11'}]
]);
export function estimateAudio(clips,model,now=new Date()){
 const characters=clips.reduce((n,c)=>n+c.text.length,0),seconds=Math.ceil(clips.reduce((n,c)=>n+c.text.length/(c.language==='zh'?4:14),0));
 const tariff=tariffs.get(model),known=tariff&&now>=new Date(tariff.checkedAt+'T00:00:00Z')&&now<new Date('2027-01-01T00:00:00Z');
 const usdRange=known?{currency:'USD',low:seconds*.7*25*tariff.audio/1e6+characters/4*.5/1e6,high:seconds*1.5*25*tariff.audio/1e6+characters*.5/1e6,source,checkedAt:tariff.checkedAt,expiresAt:'2026-12-31'}:null;
 return {seconds,approximate:true,usdRange};
}

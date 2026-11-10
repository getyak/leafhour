// Shared bounded input contract; no library or persistence implementation.
const fail=(message,status=400)=>Object.assign(Error(message),{status});
const object=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
const only=(x,keys)=>object(x)&&Object.keys(x).every(k=>keys.includes(k));
const text=(x,max)=>typeof x==='string'&&x.isWellFormed()&&x.trim().length>0&&[...x].length<=max;
const id=x=>text(x,256)&&!/[\u0000-\u001f]/u.test(x);
const bytes=x=>Buffer.byteLength(JSON.stringify(x));
export function normalizeReadingGuideContext(value){
 if(!only(value,['title','author','chapters','passages'])||!text(value.title,500)||typeof value.author!=='string'||!value.author.isWellFormed()||[...value.author].length>500||!Array.isArray(value.chapters)||value.chapters.length>24||!Array.isArray(value.passages)||value.passages.length>6||!value.passages.length||bytes(value)>18000)throw fail('阅读前导的开篇取样不完整或超过范围');
 if(value.chapters.some(c=>!only(c,['id','title'])||!id(c.id)||typeof c.title!=='string'||!c.title.isWellFormed()||[...c.title].length>200)||value.passages.some(p=>!only(p,['id','chapterId','original'])||!id(p.id)||!id(p.chapterId)||!text(p.original,6000))||value.passages.reduce((n,p)=>n+[...p.original].length,0)>6000||new Set(value.passages.map(p=>p.id)).size!==value.passages.length)throw fail('阅读前导只使用当前书的目录与有限原文');
 return structuredClone(value);
}

// This is a conservative wrong-direction check, not a language detector.
// Literal source quotations retain their original script and are excluded.
export function readingGuideLanguageMismatch(guide,locale,context){
 const originals=[context?.title,context?.author,...(context?.chapters||[]).map(c=>c.title),...(context?.passages||[]).map(p=>p.original)].filter(v=>typeof v==='string');
 const quotations=[/『([^』]+)』/gu,/「([^」]+)」/gu,/《([^》]+)》/gu,/〈([^〉]+)〉/gu,/“([^”]+)”/gu,/"([^"\n]+)"/gu,/‘([^’]+)’/gu,/'([^'\n]+)'/gu,/`([^`\n]+)`/gu,/^>\s?(.+)$/gmu];
 return ['opening','method','readingQuestion'].some(field=>{
  let prose=typeof guide?.[field]==='string'?guide[field]:'';
  for(const pattern of quotations)prose=prose.replace(pattern,(whole,quote)=>originals.some(original=>original.includes(quote.trim()))?' ':whole);
  const han=(prose.match(/\p{Script=Han}/gu)||[]).length,kana=(prose.match(/[\p{Script=Hiragana}\p{Script=Katakana}]/gu)||[]).length,latin=(prose.match(/\p{Script=Latin}/gu)||[]).length,words=(prose.match(/\p{Script=Latin}+(?:['’-]\p{Script=Latin}+)*/gu)||[]).length;
  if(locale==='en')return han+kana>=12&&(han+kana)>latin*.5;
  if(locale==='ja')return kana===0&&(han>=16||words>=12&&han<4);
  if(locale==='zh-Hans'||locale==='zh-Hant')return (kana>=12&&kana>han)||(words>=14&&han<3&&kana===0);
  return false;
 });
}

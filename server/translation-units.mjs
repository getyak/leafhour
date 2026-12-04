import {translationPair,translationPayload} from './translation-languages.mjs';

const titlePrefix='chapter-title:';

export function chapterTitleUnit(book,id,overlay={}){
 if(typeof id!=='string'||!id.startsWith(titlePrefix))return null;
 const chapter=book.chapters.find(row=>titlePrefix+row.id===id);
 const original=originalTitle(chapter);
 if(!original||[...original].length>1000)return null;
 const saved=Object.hasOwn(overlay,id)&&overlay[id]?.contentVersion===book.contentVersion?overlay[id]:{};
 return {id,chapterId:chapter.id,kind:'chapter_title',original,...translationPayload(saved)};
}

function originalTitle(chapter){
 if(!chapter)return null;
 const title=chapter.title;
 const value=typeof title==='string'?title:title?.en||title?.zh;
 return typeof value==='string'&&value.trim()?value:null;
}

export function translatedChapterMetadata(book,overlay={}){
 return book.chapters.map(chapter=>{
  const id=titlePrefix+chapter.id,original=originalTitle(chapter);
  if(!original)return chapter;
  const unit=Object.hasOwn(overlay,id)&&overlay[id]?.contentVersion===book.contentVersion?overlay[id]:null;
  const defaults=book.visibility==='public'&&typeof chapter.title==='object'
   ?Object.fromEntries(Object.entries(chapter.title).filter(([,value])=>typeof value==='string'&&value.trim())):{};
  const titles={...defaults,...chapter.titleTranslations};
  for(const language of new Set(['zh',...Object.keys(unit?.translationsByLanguage||{})])){
   const pair=translationPair(unit,language),text=pair.interpretive?.text||pair.literal?.text;
   if(typeof text==='string'&&text.trim())titles[language]=text;
  }
  return {...chapter,titleOriginal:original,...(Object.keys(titles).length?{titleTranslations:titles}:{})};
 });
}

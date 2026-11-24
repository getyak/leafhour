export const isTranslationSourceHint=value=>typeof value==='string'&&value.length<=63&&(value==='auto'||/^[a-z]{2,3}(?:-[a-z0-9]{2,8})*$/i.test(value));
// A small Japanese/Chinese/Latin heuristic, not a claim that multilingual books have one language.
export function inferSourceLanguage(text){
  // Kana distinguishes Japanese from shared Han characters. Script (rather than
  // Script_Extensions) keeps Chinese punctuation from becoming Japanese evidence.
  if(/[\p{Script=Hiragana}\p{Script=Katakana}]/u.test(text))return 'ja';
  const han=(text.match(/\p{Script=Han}/gu)||[]).length,latinWords=(text.match(/[A-Za-z]+/g)||[]).length;
  return han>0&&han>=latinWords?'zh':'en';
}
export function chineseOriginalOnly(book){return book.sourceLanguage==='zh'&&!book.reading?.hasTranslations&&!book.sections.some(s=>s.paragraphs.some(p=>Object.keys(p.translations||{}).length));}

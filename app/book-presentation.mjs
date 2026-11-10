import {bookCoverLabel} from './book-cover-ui.mjs';
import {introductionFor} from './book-introduction.mjs';
import {catalogEditorialCopy} from './catalog-editorial-copy.mjs';

const text=value=>typeof value==='string'?value:'';

// These labels are a projection over metadata. Originals, saved translations,
// personal introductions and the edition's stable anchors remain untouched.
export function bookPresentation(book,locale='en'){
  const identity=bookCoverLabel(book,locale),introduction=introductionFor(book),copy=catalogEditorialCopy(book,locale);
  const description=introduction.source==='provided'&&introduction.text===copy?.sourceDescription?copy.description:introduction.text;
  const sourceTitle=text(book?.title?.en)||text(book?.title?.zh),scopeNote=text(book?.source?.scopeNote);
  return {title:identity.title,originalTitle:sourceTitle!==identity.title?sourceTitle:'',author:identity.author,description,scopeNote:copy&&scopeNote===copy.sourceScopeNote?copy.scopeNote:scopeNote};
}

export function chapterDisplayTitle(book,chapter,locale='en'){
  if(!chapter)return '';
  const title=text(chapter.title?.zh)||text(chapter.title?.en);
  if(book?.source?.structure==='automatic_groups'&&!chapter.title?.en&&(title==='开始阅读'||title==='阅读片段 '+chapter.number)){
    const labels={en:['Start reading','Reading fragment '],ja:['読み始める','読書区分 '],'zh-Hans':['开始阅读','阅读片段 '],'zh-Hant':['開始閱讀','閱讀片段 ']},pair=labels[locale]||labels.en;
    return title==='开始阅读'?pair[0]:pair[1]+chapter.number;
  }
  if(book?.visibility==='public'&&chapter.titleAttribution==='editorial_navigation')return text((locale==='en'||locale==='ja')?chapter.title?.en:chapter.title?.zh)||title;
  // Imported headings and source-attributed public headings are book content,
  // including genuine Chinese titles in an English interface.
  return title;
}

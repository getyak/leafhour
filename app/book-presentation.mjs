import {bookCoverLabel} from './book-cover-ui.mjs';
import {introductionFor} from './book-introduction.mjs';
import {catalogEditorialCopy} from './catalog-editorial-copy.mjs';
export {catalogEditorialCopy};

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

// A saved label is data, including custom labels on otherwise familiar books.
// Project only this public edition's identifiable editorial/navigation labels.
export function bookResumePresentation(book,resume,locale='en',chapterPrefix=number=>'Chapter '+number){
  const label=typeof resume?.label==='string'?resume.label:'',fallback={text:label,lang:'und'};
  if(!label||!catalogEditorialCopy(book,'en'))return fallback;
  const chapters=Array.isArray(book.chapterIndex)?book.chapterIndex:Array.isArray(book.chapters)?book.chapters:[];
  const sourceTitle=chapter=>text(chapter.title?.zh)||text(chapter.title?.en);
  const generatedLabel=chapter=>'第 '+chapter.number+' 章 · '+sourceTitle(chapter);
  const generated=chapter=>chapter.kind==='body'&&!/^第 .+ [章卷]$/.test(sourceTitle(chapter));
  const matches=chapter=>label===sourceTitle(chapter)||generated(chapter)&&label===generatedLabel(chapter)||chapter.titleAttribution==='editorial_navigation'&&label===chapter.title?.en;
  const candidates=resume.chapterId?chapters.filter(chapter=>chapter.id===resume.chapterId):chapters.filter(matches),chapter=candidates.length===1?candidates[0]:null;
  if(!chapter||!matches(chapter))return fallback;
  const editorial=chapter.titleAttribution==='editorial_navigation',source=chapter.titleAttribution==='source';
  if(!editorial&&!source)return fallback;
  const language=book.sourceLanguage==='zh'?'zh-Hans':text(book.sourceLanguage)||'und';
  if(source&&label===sourceTitle(chapter))return {text:label,lang:language};
  const title=chapterDisplayTitle(book,chapter,locale);
  if(!title)return fallback;
  const value=chapter.kind==='body'&&!/^第 .+ [章卷]$/.test(title)?chapterPrefix(chapter.number)+' · '+title:title;
  return {text:value,lang:editorial?locale:language.split('-')[0]===locale.split('-')[0]?language:'und'};
}

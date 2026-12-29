// Small receipts derived from authorized tool results, never raw provider data.
const recordSources=new Set(['reading_history','reading_stats','book_progress']);
const recordSourceUrl=value=>typeof value==='string'&&value.length<=500&&/^\/(?:read\?book=|library\?workspace=calendar(?:&|$))/.test(value)&&!/[\x00-\x20\\]/.test(value);
const kinds=new Set(['passages','matches','chapters','books','sources','citation']);
const label=value=>{
 const raw=typeof value==='string'?value:typeof value?.zh==='string'?value.zh:typeof value?.en==='string'?value.en:'';
 let text=raw.replace(/[\u0000-\u001f\u007f]/g,' ').trim().slice(0,200);
 if(/[\ud800-\udbff]$/.test(text))text=text.slice(0,-1);
 return text;
};

export function readingActivityDetails(tool,args,result,books){
 const details={...(args.query&&!tool.startsWith('reader_recall_')?{query:label(args.query)}:{})};
 if(!result||result.error)return details;
 const bookId=result.bookId||args.bookId,book=books.get(bookId);
 if(book){details.bookTitle=label(book.title);const chapterId=result.chapterId||args.chapterId;const title=result.chapterTitle||book.chapters?.find(c=>c.id===chapterId)?.title;if(title)details.chapterTitle=label(title);}
 for(const key of ['bookId','chapterId','contentVersion','passageId'])if(typeof result[key]==='string')details[key]=result[key];
 if(recordSources.has(result.sourceKind)&&recordSourceUrl(result.sourceUrl)){
  details.recordSource=result.sourceKind;details.recordSourceUrl=result.sourceUrl;
  details.recordFrom=result.startDate;details.recordTo=result.endDate;details.recordTimeZone=result.timeZone;
  if(result.title)details.bookTitle=label(result.title);
  if(result.status==='partial')details.partialFailure=true;
 }
 let rows;
 if(['reader_get_context','reader_read_chapter'].includes(tool)){details.resultKind='passages';rows=result.passages;}
 if(tool==='reader_search'){details.resultKind='matches';rows=result.results;}
 if(tool==='reader_get_evidence'){details.resultKind='passages';rows=result.groups?.flatMap(group=>group.evidence);}
 if(tool==='reader_get_outline'){details.resultKind='chapters';rows=result.chapters;}
 if(tool==='reader_list_books'){details.resultKind='books';rows=result.books;}
 if(tool==='reader_search_web'){details.resultKind='sources';rows=result.sources;}
 if(tool==='reader_recommend_books'){
  details.resultKind='books';rows=[...(result.local||[]),...(result.external?.books||[])];
  if(result.external?.status==='failed')details.partialFailure=true;
 }
 if(tool==='reader_cite'){details.resultKind='citation';rows=[result];}
 if(Array.isArray(rows))details.resultCount=rows.length;
 if(details.resultKind)details.hasMore=result.nextCursor!=null||result.nextOffset!=null||result.groups?.some(group=>group.hasMore)===true;
 return details;
}

export function safeReadingActivity(value){
 return (Array.isArray(value)?value:[]).slice(-48).filter(item=>item&&typeof item==='object').map(item=>{
  const out={};
  for(const key of ['tool','label','status','bookId','chapterId','callId','bookTitle','chapterTitle','passageId','contentVersion','query']){
   if(typeof item[key]==='string'&&item[key].length<=200&&item[key].isWellFormed())out[key]=item[key];
  }
  if(recordSources.has(item.recordSource)&&recordSourceUrl(item.recordSourceUrl)){
   out.recordSource=item.recordSource;
   out.recordSourceUrl=item.recordSourceUrl;
   for(const key of ['recordFrom','recordTo'])if(item[key]===null||typeof item[key]==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(item[key]))out[key]=item[key];
   if(typeof item.recordTimeZone==='string'&&/^[A-Za-z0-9_+/:.-]{1,100}$/.test(item.recordTimeZone))out.recordTimeZone=item.recordTimeZone;
  }
  if(kinds.has(item.resultKind))out.resultKind=item.resultKind;
  if(Number.isSafeInteger(item.resultCount)&&item.resultCount>=0&&item.resultCount<=1000000)out.resultCount=item.resultCount;
  for(const key of ['hasMore','partialFailure'])if(typeof item[key]==='boolean')out[key]=item[key];
  return out;
 });
}

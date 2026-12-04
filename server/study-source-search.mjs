import {readingDateFormatter} from './reading-activity.mjs';
import {readingTimestamp,validReadingTimeZone} from '../app/reading-session-record.mjs';

const normalize=value=>String(value??'').normalize('NFKC').toLocaleLowerCase().trim();
const title=book=>typeof book.title==='string'?book.title:book.title?.zh||book.title?.en||book.bookId;
const fail=message=>{throw Object.assign(Error(message),{status:400});};

export async function searchStudyQuestions(library,user,{keywords,days=30,limit=20},{timeZone='UTC',now=Date.now(),signal}={}){
  const terms=[...new Set((keywords??[]).map(normalize).filter(Boolean))];
  if(!terms.length||!Number.isInteger(days)||days<1||days>90||!Number.isInteger(limit)||limit<1||limit>20)
    fail('请提供检索词和有效的阅读时间范围');
  timeZone=validReadingTimeZone(timeZone)?timeZone:'UTC';
  const endDate=readingDateFormatter(timeZone)(now);
  const startDate=new Date(Date.parse(endDate+'T00:00:00Z')-(days-1)*86400000).toISOString().slice(0,10);
  const books=[];
  let readingCursor, complete=true;
  do {
    signal?.throwIfAborted();
    const result=await library.accountReading(user,'reader_list_reading_history',
      {startDate,endDate,limit:80,...(readingCursor?{cursor:readingCursor}:{})},{timeZone,now,signal});
    books.push(...result.books);
    if(result.status!=='ok')complete=false;
    readingCursor=result.nextCursor;
  } while(readingCursor&&books.length<240);
  if(readingCursor)complete=false;

  const bookIds=books.map(book=>book.bookId),matches=[];
  let noteCursor=null;
  if(bookIds.length)do {
    signal?.throwIfAborted();
    const page=await library.notebookPage(user,{bookIds,cursor:noteCursor});
    if(page.failed.length)complete=false;
    for(const {book,records} of page.entries)
      for(const note of records.questions){
        if(note.contentVersion!==book.contentVersion||!note.passageId||!Number.isFinite(readingTimestamp(note.createdAt)))continue;
        const searchable=normalize(note.text+' '+(note.quote||''));
        const matchedTerms=terms.filter(term=>searchable.includes(term));
        if(matchedTerms.length)matches.push({
          noteKey:JSON.stringify([book.bookId,'question',note.id]),bookId:book.bookId,title:title(book),passageId:note.passageId,
          contentVersion:book.contentVersion,question:note.text,askedAt:note.createdAt,matchedTerms
        });
      }
    noteCursor=page.nextCursor;
  }while(noteCursor);
  matches.sort((a,b)=>b.matchedTerms.length-a.matchedTerms.length||Date.parse(b.askedAt)-Date.parse(a.askedAt)||a.noteKey.localeCompare(b.noteKey));
  const questions=[];
  let bytes=0;
  for(const match of matches.slice(0,limit)){
    const size=Buffer.byteLength(JSON.stringify(match));
    if(bytes+size>12000)break;
    questions.push(match);bytes+=size;
  }
  return {range:{startDate,endDate,timeZone},complete,readBookCount:books.length,totalMatches:matches.length,
    truncated:questions.length<matches.length,questions};
}

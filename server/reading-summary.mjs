import {buildReadingCalendar} from './reading-activity.mjs';
import {readingTimestamp,readingIntervalSeconds,mergeReadingIntervals,READING_RECORD_PLATFORMS} from '../app/reading-session-record.mjs';
import {READING_TIME_SOURCES,isReadingTimeSource} from '../app/reading-time-policy.mjs';
const sources=()=>Object.fromEntries(READING_TIME_SOURCES.map(source=>[source,[]]));
const totals=rows=>Object.fromEntries(READING_TIME_SOURCES.map(source=>[source,readingIntervalSeconds(rows[source])]));
// Validate historical records defensively; never turn stored duration claims into time.
export function validatedReadingSessions(book,records){
 const anchors=new Map((book.sections||[]).flatMap(section=>section.paragraphs.map(p=>[p.id,section.chapterId])));
 const validAnchor=a=>a&&anchors.get(a.passageId)===a.chapterId;
 return (Array.isArray(records.readingSessions)?records.readingSessions:[]).flatMap(session=>{
  if(!session||!isReadingTimeSource(session.source)||session.bookId!==book.bookId||session.contentVersion!==book.contentVersion||!Array.isArray(session.segments)||!validAnchor(session.start)||!validAnchor(session.end))return [];
  const start=readingTimestamp(session.startedAt),end=readingTimestamp(session.endedAt);
  if(!Number.isFinite(start)||!Number.isFinite(end)||end<start||end-start>86400000)return [];
  const segments=session.segments.filter(segment=>{const a=readingTimestamp(segment?.startedAt),b=readingTimestamp(segment?.endedAt);return Number.isFinite(a)&&Number.isFinite(b)&&b>a&&a>=start&&b<=end;});
  return [{...session,segments}];
 });
}
function clean({book,records}){
 const readingSessions=validatedReadingSessions(book,records);
 const anchors=new Set((book.sections||[]).flatMap(section=>section.paragraphs.map(p=>p.id)));
 const notes=field=>(records[field]||[]).filter(n=>!n.deletedAt&&n.origin==='user'&&typeof n.text==='string'&&anchors.has(n.passageId));
 return {book,records:{...records,readingSessions,comments:notes('comments'),questions:notes('questions')}};
}
function summary(entries,query){
 const safe=entries.filter(({book,records})=>book?.bookId===records?.bookId).map(clean),calendar=buildReadingCalendar(safe,{...query,includeIntervals:true});
 const intervals=[],bySource=sources(),days=new Set(),format=new Intl.DateTimeFormat('en-CA',{timeZone:query.timeZone,year:'numeric',month:'2-digit',day:'2-digit'});
 const date=stamp=>format.format(stamp);
 const books=safe.map(({book,records})=>{
  const rows=[],source=sources();for(const session of records.readingSessions)for(const segment of session.segments){const pair=[Date.parse(segment.startedAt),Date.parse(segment.endedAt)];rows.push(pair);intervals.push(pair);source[session.source].push(pair);bySource[session.source].push(pair);}
  const monthSeconds=calendar.days.reduce((sum,day)=>sum+(day.books.find(b=>b.bookId===book.bookId)?.durationSeconds||0),0);
  return {bookId:book.bookId,title:book.title,author:book.author||'',durationSeconds:readingIntervalSeconds(rows),monthSeconds,sourceDurationSeconds:totals(source)};
 });
 for(const [start,end]of mergeReadingIntervals(intervals)){let cursor=start;while(cursor<end){const key=date(cursor);days.add(key);if(date(end-1)===key)break;let low=cursor+1,high=end;while(low<high){const mid=Math.floor((low+high)/2);if(date(mid)===key)low=mid+1;else high=mid;}cursor=low;}}
 return {...calendar,allTime:{durationSeconds:readingIntervalSeconds(intervals),readingDays:days.size,sourceDurationSeconds:totals(bySource)},books};
}

// Platform is provenance, separate from focus/estimate/manual time meanings.
// Historical records without provenance stay in All; never guess from storage.
export function buildReadingSummary(entries,query){
 const result=summary(entries,query);
 const fields=['readingSessions','comments','questions','readingMilestones'];
 result.platforms=Object.fromEntries(READING_RECORD_PLATFORMS.map(platform=>[platform,summary(entries.map(({book,records})=>({book,records:{...records,...Object.fromEntries(fields.map(field=>[field,(records[field]||[]).filter(row=>row.clientPlatform===platform)]))}})),query)]));
 result.platformCoverage={complete:entries.every(({records})=>fields.every(field=>(records[field]||[]).every(row=>READING_RECORD_PLATFORMS.includes(row.clientPlatform))))};
 return result;
}

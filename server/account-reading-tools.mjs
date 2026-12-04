import {createHash} from 'node:crypto';
import {readingDateFormatter, readingJourney, splitReadingIntervalByDay} from './reading-activity.mjs';
import {validatedReadingSessions} from './reading-summary.mjs';
import {readingTimestamp, readingIntervalSeconds, validReadingTimeZone} from '../app/reading-session-record.mjs';
import {READING_TIME_SOURCES} from '../app/reading-time-policy.mjs';
import {workspaceUrl} from '../app/reading-workspace-state.mjs';

const DAY = 86400000;
const statuses = ['chapter_read', 'chapter_reopened', 'book_finished', 'book_reopened'];
const bad = (code, message) => Object.assign(new Error(message), {readingRecordsCode:code});
const hasDate = value => typeof value==='string' && value.slice(0,4)!=='0000' && /^\d{4}-\d{2}-\d{2}$/.test(value) && Number.isFinite(readingTimestamp(value+'T00:00:00Z'));
const iso = time => Number.isFinite(time) ? new Date(time).toISOString() : null;
const todayShift = (value, days) => new Date(Date.parse(value+'T00:00:00Z')+days*DAY).toISOString().slice(0,10);

function utcBoundary(date, format) {
  const utc = Date.parse(date+'T00:00:00Z');
  let low = utc-2*DAY, high = utc+2*DAY;
  while (low < high) {
    const mid = Math.floor((low+high)/2);
    if (format(mid) < date) low = mid+1;
    else high = mid;
  }
  return low;
}

export function accountReadingRange(input, timeZone, now) {
  const zone = validReadingTimeZone(timeZone) ? timeZone : 'UTC';
  const date = readingDateFormatter(zone);
  const today = date(now);
  let {startDate, endDate} = input;
  const period = input.period ?? (startDate !== undefined || endDate !== undefined ? 'custom' : 'all');
  if (period === 'custom') {
    if (!hasDate(startDate) || !hasDate(endDate) || startDate > endDate || endDate > today)
      throw bad('INVALID_ARGUMENTS','请提供有效的起止日期，结束日期不能晚于今天');
  } else {
    if (startDate !== undefined || endDate !== undefined)
      throw bad('INVALID_ARGUMENTS','请使用预设期间，或同时提供起止日期');
    endDate = today;
    if (period === 'today') startDate = today;
    if (period === 'yesterday') startDate = endDate = todayShift(today,-1);
    if (period === 'last_7_days') startDate = todayShift(today,-6);
    if (period === 'this_month') startDate = today.slice(0,7)+'-01';
    if (period === 'last_month') {
      endDate = todayShift(today.slice(0,7)+'-01',-1);
      startDate = endDate.slice(0,7)+'-01';
    }
    if (period === 'this_year') startDate = today.slice(0,4)+'-01-01';
    if (period === 'last_year') {
      endDate = todayShift(today.slice(0,4)+'-01-01',-1);
      startDate = endDate.slice(0,4)+'-01-01';
    }
    if (period === 'this_week' || period === 'last_week') {
      const weekday = (new Date(today+'T00:00:00Z').getUTCDay()+6)%7;
      startDate = todayShift(today,-weekday-(period === 'last_week' ? 7 : 0));
      if (period === 'last_week') endDate = todayShift(startDate,6);
    }
  }
  return {
    period, timeZone:zone, startDate:startDate ?? null, endDate:endDate ?? null,
    start:startDate ? utcBoundary(startDate,date) : -Infinity,
    end:endDate ? Math.min(now,utcBoundary(todayShift(endDate,1),date)) : now,
    date
  };
}

function timeOf(value, now) {
  const time = readingTimestamp(value);
  return time <= now ? time : NaN;
}

const asText = value => Array.from(typeof value === 'string' ? value : value?.zh || value?.en || '').slice(0,220).join('');
const rowsOf = value => Array.isArray(value) ? value : [];
const metadata = book => ({bookId:book.bookId,title:asText(book.title),author:asText(book.author)});
const matches = (book, query) => !query || [asText(book.title),asText(book.title?.en),asText(book.author)].some(value=>value.toLowerCase().includes(query.toLowerCase()));
const within = (time, range) => time >= range.start && time <= range.end && (!range.endDate || range.date(time) <= range.endDate);
const readUrl = (bookId,passageId) => '/read?'+new URLSearchParams({book:bookId,passage:passageId});

function readingFacts({book,records,archived}, now) {
  const position = records.position;
  const chapter = book.chapters.find(row=>row.id===position?.chapterId);
  const resume = position?.contentVersion===book.contentVersion &&
    book.sections.some(section=>section.chapterId===chapter?.id && section.paragraphs.some(p=>p.id===position.passageId))
    ? {chapterId:chapter.id,chapterTitle:asText(chapter.title),passageId:position.passageId,
       savedAt:iso(timeOf(position.observedAt ?? position.updatedAt,now)),url:readUrl(book.bookId,position.passageId)}
    : null;
  const marks = rowsOf(records.readingMilestones).filter(mark=>mark?.bookId===book.bookId && mark.origin==='user' &&
    mark.contentVersion===book.contentVersion && statuses.includes(mark.type) && Number.isFinite(timeOf(mark.createdAt,now)) &&
    (!mark.type.startsWith('chapter_') || book.chapters.some(chapter=>chapter.id===mark.chapterId)));
  const sessions = validatedReadingSessions(book,records);
  return {book,metadata:metadata(book),archived,resume,position,marks,sessions,goal:records.readingGoal};
}

function intervalsInRange(sessions, range) {
  return sessions.flatMap(session=>session.segments.flatMap(segment=>{
    const start = Math.max(readingTimestamp(segment.startedAt),range.start);
    const end = Math.min(readingTimestamp(segment.endedAt),range.end);
    return end > start ? [{source:session.source,pair:[start,end]}] : [];
  }));
}

function seconds(rows) {
  return {
    durationSeconds:readingIntervalSeconds(rows.map(row=>row.pair)),
    bySource:Object.fromEntries(READING_TIME_SOURCES.map(source=>[
      source, readingIntervalSeconds(rows.filter(row=>row.source===source).map(row=>row.pair))
    ]))
  };
}

function page(rows, args, scope) {
  const snapshot = createHash('sha256').update(JSON.stringify([scope,rows])).digest('hex');
  let offset = 0;
  if (args.cursor) {
    const [token,index,...rest] = args.cursor.split('.');
    offset = Number(index);
    if (rest.length || token!==snapshot || !/^\d+$/.test(index) || !Number.isSafeInteger(offset) || offset<=0 || offset>=rows.length)
      throw bad('STALE_CURSOR','阅读记录已变化，请从第一页重新查询');
  }
  const limit = args.limit ?? 10;
  const next = offset+limit;
  return {rows:rows.slice(offset,next),nextCursor:next<rows.length ? snapshot+'.'+next : null};
}

export function accountReadingResult(action, entries, args, {timeZone, now, missingBooks=0}) {
  const bookId = args.bookId;
  const facts = entries.map(entry=>readingFacts(entry,now));
  const state = missingBooks ? 'partial' : 'ok';
  const common = {status:state,coverage:'account_synced',...(missingBooks?{unavailableBookCount:missingBooks}:{}),asOf:iso(now)};
  if (action==='reader_get_book_progress') {
    const fact = facts[0];
    if (!fact) throw bad(missingBooks?'UNAVAILABLE':'NOT_FOUND','当前账户无法读取这本书的进度');
    const {book,resume,position,marks,goal,archived} = fact;
    const journey = readingJourney(book,{readingMilestones:marks});
    const goalSet = Number.isInteger(goal?.minutes) && goal.minutes>=5 && goal.minutes<=120;
    return {...common,...fact.metadata,archived,contentVersion:book.contentVersion,resume,
      resumeStatus:resume?'saved':position?'source_changed':'none',
      completion:journey.finishedAt?'marked_finished':resume||marks.length||fact.sessions.some(s=>s.segments.length)?'in_progress':'no_record',
      finishedAt:journey.finishedAt,markedChapters:journey.completedChapters,totalChapters:journey.totalChapters,
      dailyGoal:{minutes:goalSet?goal.minutes:journey.dailyGoalMinutes,source:goalSet?'user':'default'},
      sourceKind:'book_progress',sourceUrl:resume?.url ?? workspaceUrl({page:'calendar',bookId:book.bookId})};
  }
  if (bookId && !facts.length && !missingBooks) throw bad('NOT_FOUND','当前账户无法读取这本书的记录');

  const range = accountReadingRange(args,timeZone,now);
  const {period,startDate,endDate} = range;
  const sourceUrl = workspaceUrl({page:'calendar',month:startDate?.slice(0,7),date:startDate===endDate?startDate:undefined,bookId});
  const context = {...common,period,startDate,endDate,timeZone:range.timeZone,sourceUrl,...(bookId?{bookId}:{})};
  if (action==='reader_list_reading_history') {
    const rows = facts.filter(fact=>matches(fact.book,args.query)).flatMap(fact=>{
      const timed = intervalsInRange(fact.sessions,range);
      const positions = fact.resume && within(readingTimestamp(fact.resume.savedAt),range);
      const marks = fact.marks.filter(mark=>within(readingTimestamp(mark.createdAt),range));
      const finished = marks.filter(mark=>mark.type==='book_finished').map(mark=>readingTimestamp(mark.createdAt));
      const evidence = [
        ...(timed.length?['recorded_time']:[]),...(positions?['saved_position']:[]),
        ...(marks.some(mark=>mark.type==='book_finished'||mark.type==='chapter_read')?['reader_mark']:[])
      ];
      if (!evidence.length || args.filter==='marked_finished'&&!finished.length) return [];
      const latest = args.filter==='marked_finished' ? finished : [
        ...timed.map(row=>row.pair[1]),...(positions?[readingTimestamp(fact.resume.savedAt)]:[]),
        ...marks.filter(mark=>mark.type==='book_finished'||mark.type==='chapter_read').map(mark=>readingTimestamp(mark.createdAt))
      ];
      return [{...fact.metadata,archived:fact.archived,evidence,lastRecordAt:iso(latest.reduce((a,b)=>Math.max(a,b),-Infinity)),
        markedFinishedAt:iso(finished.reduce((a,b)=>Math.max(a,b),-Infinity))}];
    }).sort((a,b)=>b.lastRecordAt.localeCompare(a.lastRecordAt)||a.bookId.localeCompare(b.bookId));
    const result = page(rows,args,[period,startDate,endDate,range.timeZone,args.query,args.filter,missingBooks]);
    return {...context,sourceKind:'reading_history',totalBooks:rows.length||!missingBooks?rows.length:null,books:result.rows,nextCursor:result.nextCursor};
  }

  const days = new Map(), all = [], books = [];
  for (const fact of facts) {
    const timed = intervalsInRange(fact.sessions,range);
    if (!timed.length) continue;
    for (const row of timed) all.push(row);
    books.push({...fact.metadata,...seconds(timed)});
  }
  for (const row of all)
    splitReadingIntervalByDay(...row.pair,range.date,(date,pair)=>{
      const day = days.get(date) ?? [];
      day.push({source:row.source,pair});
      days.set(date,day);
    });
  const group = args.group ?? 'total';
  const rows = group==='day'
    ? Array.from(days,([date,items])=>({date,...seconds(items)})).sort((a,b)=>a.date.localeCompare(b.date))
    : group==='book' ? books.sort((a,b)=>b.durationSeconds-a.durationSeconds||a.bookId.localeCompare(b.bookId)) : [];
  const result = page(rows,args,[period,startDate,endDate,range.timeZone,bookId,group,missingBooks]);
  const emptyPartial=!all.length&&missingBooks>0;
  const totals=emptyPartial?{durationSeconds:null,bySource:null}:seconds(all);
  return {...context,sourceKind:'reading_stats',...totals,timedDays:emptyPartial?null:days.size,timedBooks:emptyPartial?null:books.length,
    group,rows:result.rows,nextCursor:result.nextCursor};
}

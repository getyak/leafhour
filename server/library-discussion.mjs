import {randomUUID} from 'node:crypto';
import {withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {sourceIndex,invalid} from './experience-validation.mjs';

const plain=value=>typeof value==='string'?value.trim():'';
const label=(value,language)=>plain(value)||plain(value?.[language])||plain(value?.en)||plain(value?.zh);
const clip=(value,max)=>Array.from(plain(value)).slice(0,max).join('');

export function createLibraryDiscussion({library,identity,generator,quota,reserveGlobal,releaseGlobal,getClosed}){
  return async function discussion(user,input,{authorizeRecords,authorizeAI,signal}={}){
    identity(user);
    if(!['en','zh'].includes(input?.language)||typeof input?.timeZone!=='string'||Object.keys(input).some(key=>!['language','timeZone'].includes(key)))throw invalid('Invalid discussion request',400);
    const empty={context:null,questions:[]};
    if(!generator||getClosed()||!await authorizeRecords?.())return empty;
    const runSignal=AbortSignal.any([AbortSignal.timeout(25000),...(signal?[signal]:[])]);
    const authorize=async()=>{
      runSignal.throwIfAborted();
      if(getClosed()||!await authorizeRecords())throw invalid('Reading records are unavailable',403);
      await authorizeAI();
      runSignal.throwIfAborted();
      return true;
    };
    runSignal.throwIfAborted();
    const lastRead=await library.discussionAnchor(user,{timeZone:input.timeZone});
    if(!lastRead?.chapterId||!lastRead.passageId)return empty;
    const book=await library.getBook(user,lastRead.bookId);
    if(lastRead.contentVersion&&lastRead.contentVersion!==book.contentVersion)return empty;
    const index=sourceIndex(book),chapter=book.chapters.find(row=>row.id===lastRead.chapterId);
    const end=index.byId.get(lastRead.passageId);
    if(!chapter||end?.chapterId!==chapter.id)return empty;
    const passages=index.rows.slice(0,index.rows.indexOf(end)+1)
      .filter(row=>row.chapterId===chapter.id&&row.kind!=='source_heading'&&plain(row.original))
      .slice(-3).map(row=>clip(row.original,400));
    if(!passages.length)return empty;
    const context={bookId:book.bookId,title:clip(label(book.title,input.language),240),
      chapter:clip(label(chapter.title,input.language),180),readAt:lastRead.at};
    const runId=randomUUID();
    await quota(user,runId,{kind:'discussion'});
    const ticket=await reserveGlobal(runId);
    try{
      await authorize();
      const recentReading=Number.isFinite(lastRead.durationSeconds)?{sessionSeconds:lastRead.durationSeconds}:{savedPosition:true};
      const result=await withBackendExecutionAuthority(user,authorize,()=>generator({runId,signal:runSignal,
        authorizeDispatch:authorize,context:{language:input.language,title:context.title,chapter:context.chapter,recentReading,passages}}));
      await authorize();
      if((await library.getBook(user,book.bookId)).contentVersion!==book.contentVersion)return empty;
      await authorize();
      if(!Array.isArray(result)||result.length<2||result.length>3||result.some(question=>typeof question!=='string'
        ||!question.isWellFormed()||!question.trim()||Array.from(question).length>200||/[\p{Cc}\p{Cf}]/u.test(question))){
        throw invalid('Discussion suggestions are unavailable',502);
      }
      const questions=[...new Set(result.map(plain))];
      if(questions.length<2)throw invalid('Discussion suggestions are unavailable',502);
      return {context,questions};
    }finally{await releaseGlobal(ticket).catch(()=>{});}
  };
}

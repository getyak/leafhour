export const studyQuestion='找出过去 30 天我读过的书里，我在哪些地方对「规则如何改变选择」提出过疑问。拿两本书的原文对照，找出一处和我当时的想法不一致的地方。做成一份周末 30 分钟的复读清单，存回 Leafhour';

const books=[
  {title:'On Liberty — John Stuart Mill',daysAgo:6,
    passage:'power can be rightfully exercised over any member of a civilised community, against his will, is to prevent harm to others.',
    question:'我当时觉得只要限制了个人选择，规则一定会减少自由。密尔为什么仍然给防止伤害他人的规则留出口？',
    source:'https://www.gutenberg.org/files/34901/34901-h/34901-h.htm'},
  {title:'The Social Contract — Jean-Jacques Rousseau',daysAgo:13,
    passage:'the mere impulse of appetite is slavery, while obedience to a law which we prescribe to ourselves is liberty.',
    question:'如果遵守规则意味着少一种选择，卢梭凭什么说服从我们自己规定的法律也是自由？我分不清服从和自我决定。',
    source:'https://www.gutenberg.org/files/46333/46333-h/46333-h.htm'},
  {title:'Rules for a garden committee',daysAgo:48,passage:'A garden committee regulates the opening time.',
    question:'规则如何改变选择？花园什么时候锁门？'},
  {title:'Old unread handbook',daysAgo:null,passage:'The rules describe which materials applicants may choose.',
    question:'规则怎样改变选择？手册给了哪些选项？'}
];
const DAY=86400000;
export async function seedStudyEvaluation(library,user,now=Date.now()){
  const result=[];
  for(let index=0;index<books.length;index++){
    const spec=books[index],book=await library.importDocument(user,{filename:spec.title+'.txt',bytes:Buffer.from(spec.passage)});
    const chapterId=book.chapters[0].id,passageId=book.sections[0].paragraphs[0].id,anchor={chapterId,passageId};
    if(spec.daysAgo!==null){
      const startedAt=new Date(now-spec.daysAgo*DAY-7*60000).toISOString();
      const endedAt=new Date(now-spec.daysAgo*DAY).toISOString();
      await library.saveReadingSession(user,book.bookId,{id:'reading-'+index,status:'finished',sequence:1,source:'reader_focus',
        contentVersion:book.contentVersion,startedAt,endedAt,timeZone:'Asia/Singapore',start:anchor,end:anchor,segments:[{startedAt,endedAt}]});
    }
    const note=await library.addComment(user,book.bookId,{id:'question-'+index,passageId,text:spec.question},'questions');
    if(index===0)await library.addComment(user,book.bookId,{id:'unrelated',passageId,text:'这本书的排版什么时候能换字号？'},'questions');
    result.push({...spec,bookId:book.bookId,chapterId,passageId,contentVersion:book.contentVersion,
      noteKey:JSON.stringify([book.bookId,'question',note.id])});
  }
  return {expected:result.slice(0,2),outsideWindow:result.slice(2)};
}

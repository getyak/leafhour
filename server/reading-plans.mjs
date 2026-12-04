import {createHash} from 'node:crypto';
import path from 'node:path';
import {workspaceUrl} from '../app/reading-workspace-state.mjs';
import {createLockedJsonStore} from './locked-json-store.mjs';

const states = ['unread','reading','finished'];
const key = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value);
const fail = (message,status=400) => { throw Object.assign(new Error(message),{status}); };
const text = (value, max, required=true) =>
  typeof value==='string' && value.isWellFormed() && value.length<=max && (!required||!!value.trim());
const fields = (input, keys) => {
  if(!input || typeof input!=='object' || Array.isArray(input) || Object.keys(input).some(key=>!keys.includes(key)))
    fail('阅读计划的字段不正确');
};
const digest = value => createHash('sha256').update(value).digest('hex');
const canonical = value => Array.isArray(value) ? value.map(canonical) : value && typeof value==='object'
  ? Object.fromEntries(Object.keys(value).sort().map(name=>[name,canonical(value[name])])) : value;
const signature = value => digest(JSON.stringify(canonical(value)));
const date = value => value===null || (
  typeof value==='string' && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
  Number.isFinite(Date.parse(value+'T00:00:00Z')) && new Date(value+'T00:00:00Z').toISOString().slice(0,10)===value);
const minutes = value => Number.isInteger(value) && value>=1 && value<=1440;
const revision = value => Number.isSafeInteger(value) && value>=0;
const titleOf = book => typeof book.title==='string'?book.title:book.title?.zh||book.title?.en||book.bookId;

export const readingPlanUrl = planId => '/library?workspace=plans&plan='+encodeURIComponent(planId);
export const requestsReadingPlanWrite = text => /(?:清单|计划|checklist|reading plan|study plan)/iu.test(text)&&
  /(?:存回|保存|添加|创建|新建|save|add|create)/iu.test(text);

function agendaItem(value,{refCount=0,defaultStatus='unread'}={}) {
  fields(value,['id','title','detail','minutes','status','sourceIndexes']);
  const {id,title,detail='',minutes:duration,status=defaultStatus,sourceIndexes=[]} = value;
  if(!key(id)||!text(title,160)||!text(detail,1000,false)||!minutes(duration)||!states.includes(status)||
     !Array.isArray(sourceIndexes)||sourceIndexes.length>8||new Set(sourceIndexes).size!==sourceIndexes.length||
     sourceIndexes.some(index=>!Number.isInteger(index)||index<0||index>=refCount))
    fail('请填写条目标题、分钟数和有效的出处');
  return {id,title:title.trim(),detail:detail.trim(),minutes:duration,status,sourceIndexes};
}

function planHeader({title,summary='',date:scheduledFor=null,targetMinutes}) {
  if(!text(title,160)||!text(summary,4000,false)||!date(scheduledFor)||!minutes(targetMinutes))
    fail('请填写有效的计划名称、日期和目标分钟数');
  return {title:title.trim(),summary:summary.trim(),date:scheduledFor,targetMinutes};
}

function planCard(plan) {
  const counts={unread:0,reading:0,finished:0};
  let estimatedMinutes=0,finishedMinutes=0;
  for(const item of plan.items){
    counts[item.status]++;
    estimatedMinutes+=item.minutes;
    if(item.status==='finished')finishedMinutes+=item.minutes;
  }
  const {id,title,date,targetMinutes,archived,updatedAt}=plan;
  return {id,title,date,targetMinutes,archived,updatedAt,counts,estimatedMinutes,finishedMinutes,url:readingPlanUrl(id)};
}

export function createReadingPlans({dataStore,dataDir,library,clock=Date.now}){
  const store=dataStore||createLockedJsonStore({dataDir:path.join(dataDir,'reading-plans')});
  const account=user=>{
    if(!user?.id||user.is_anonymous)fail('请先登录自己的书房',401);
    return 'reading-plans/'+digest(user.id);
  };
  const empty=()=>({plans:[]});
  const locate=(state,id)=>{
    if(!key(id))fail('无效的计划编号');
    const row=state.plans.find(row=>row.plan.id===id);
    if(!row)fail('找不到这份阅读计划',404);
    return row;
  };

  async function resolveReferences(user, input) {
    if(!Array.isArray(input)||input.length>16||new Set(input.map(signature)).size!==input.length)
      fail('请提供最多 16 条不同的阅读出处');
    const sources=[];
    const questions=new Map(),chapters=new Map(), manifests=new Map();
    for(const ref of input){
      if(ref?.kind==='question'){
        fields(ref,['kind','noteKey','bookId','contentVersion','chapterId','passageId','quote']);
        if(!text(ref.noteKey,500))fail('无效的问题编号');
        if(!questions.has(ref.noteKey)){
          const [record]=await library.workspaceRecords(user,[ref.noteKey]);
          if(record?.kind!=='question'||record.origin!=='user')fail('只有读者原话的问题可以作为这类出处');
          questions.set(ref.noteKey,{kind:'question',noteKey:record.noteKey,bookId:record.bookId, title:titleOf(record),
            passageId:record.passageId,contentVersion:record.contentVersion,quote:record.text,
            url:workspaceUrl({page:'notes',noteKey:record.noteKey,bookId:record.bookId})});
        }
        const source=questions.get(ref.noteKey);
        for(const field of ['bookId','contentVersion','passageId','quote'])
          if(ref[field]!==undefined&&ref[field]!==source[field])fail('问题出处与读者原话不一致',409);
        sources.push(source);
        continue;
      }
      fields(ref,['kind','bookId','chapterId','passageId','contentVersion','quote']);
      if(ref.kind!=='passage'||![ref.bookId,ref.chapterId,ref.passageId].every(key)||!text(ref.contentVersion,256)||!text(ref.quote,1200))
        fail('无效的原文出处');
      const cacheKey=JSON.stringify([ref.bookId,ref.chapterId,ref.contentVersion]);
      if(!manifests.has(ref.bookId))manifests.set(ref.bookId,await library.readingManifest(user,ref.bookId));
      const manifest=manifests.get(ref.bookId);
      if(manifest.contentVersion!==ref.contentVersion)fail('原文版本已更新，请重新核对引用',409);
      if(!chapters.has(cacheKey))chapters.set(cacheKey,await library.readingChapter(user,ref.bookId,ref.chapterId,ref.contentVersion));
      const chapter=chapters.get(cacheKey);
      const passage=chapter.sections.flatMap(section=>section.paragraphs).find(row=>row.id===ref.passageId);
      if(!passage?.original?.includes(ref.quote))fail('引用与指定段落原文不一致',409);
      const chapterTitle=manifest.chapters.find(row=>row.id===ref.chapterId)?.title;
      sources.push({...ref,title:titleOf(manifest),chapterTitle:typeof chapterTitle==='string'?chapterTitle:chapterTitle?.zh||chapterTitle?.en||'',
        url:'/read?'+new URLSearchParams({book:ref.bookId,passage:ref.passageId,contentVersion:ref.contentVersion,layer:'original'})});
    }
    return sources;
  }

  async function panel(user,selection=null){
    const {plans:stored}=await store.read(account(user),empty());
    const plans=stored.map(({plan})=>planCard(plan))
      .sort((a,b)=>Number(a.archived)-Number(b.archived)||(a.date??'9999').localeCompare(b.date??'9999')||b.updatedAt.localeCompare(a.updatedAt));
    const selected=stored.find(row=>row.plan.id===selection)?.plan??stored.find(row=>row.plan.id===plans.find(row=>!row.archived)?.id)?.plan??null;
    return {plans,selected};
  }
  async function list(user){return (await panel(user)).plans;}
  async function get(user,id){return locate(await store.read(account(user),empty()),id).plan;}

  async function create(user,input,{origin='user',authorize}={}){
    const accountKey=account(user);
    fields(input,['id','title','summary','date','targetMinutes','items','references']);
    if(!key(input.id)||!Array.isArray(input.items)||input.items.length>80||
       !Array.isArray(input.references??[]))fail('无效的阅读计划');
    const header=planHeader(input),refCount=input.references?.length??0;
    const items=input.items.map(item=>agendaItem(item,{refCount}));
    if(new Set(items.map(item=>item.id)).size!==items.length)fail('条目编号重复');
    if(origin==='agent'&&(!items.length||items.some(item=>!item.sourceIndexes.length||item.status!=='unread')||
       items.reduce((total,item)=>total+item.minutes,0)!==header.targetMinutes))
      fail('生成的清单需要为每项提供出处，条目分钟数应等于计划目标');
    const creation=signature(input);
    const existing=(await store.read(accountKey,empty())).plans.find(row=>row.plan.id===input.id);
    if(existing){if(existing.creation!==creation)fail('这份计划编号已被使用',409);return existing.plan;}
    const references=await resolveReferences(user,input.references??[]);
    const now=new Date(clock()).toISOString();
    return store.mutate(accountKey,empty(),async state=>{
      if(authorize&&await authorize()===false)fail('保存权限已结束，请重新发起请求',403);
      const current=state.plans.find(row=>row.plan.id===input.id);
      if(current){if(current.creation!==creation)fail('这份计划编号已被使用',409);return current.plan;}
      if(state.plans.length>=120)fail('阅读计划较多，请整理或导出',413);
      const plan={id:input.id,...header,items,references,origin,archived:false,createdAt:now,updatedAt:now,revision:0,url:readingPlanUrl(input.id)};
      if(Buffer.byteLength(JSON.stringify([...state.plans.map(row=>row.plan),plan]))>1800000)fail('阅读计划超过当前书房容量',413);
      state.plans.push({plan,creation,operations:[]});
      return plan;
    });
  }

  async function change(user,id,input){
    const extra={edit:['title','summary','date','targetMinutes'],add:['item'],editItem:['item'],move:['itemId','status','beforeId'],
      remove:['itemId'],stash:[],restore:[]};
    if(!Object.hasOwn(extra,input?.action??''))fail('无效的清单操作');
    fields(input,['action','operationId','baseRevision',...extra[input.action]]);
    if(!key(input.operationId)||!revision(input.baseRevision))fail('请先刷新阅读计划');
    const operationSignature=signature(input);
    return store.mutate(account(user),empty(),state=>{
      const row=locate(state,id),plan=row.plan,{action}=input;
      const previous=row.operations.find(item=>item.id===input.operationId);
      if(previous){if(previous.signature!==operationSignature)fail('操作编号已被使用',409);return plan;}
      if(plan.revision!==input.baseRevision)fail('计划已在另一处修改，请刷新后再试',409);
      if(plan.archived&&action!=='restore')fail('请先恢复这份阅读计划',409);
      if(action==='edit')Object.assign(plan,planHeader(input));
      if(action==='stash'||action==='restore')plan.archived=action==='stash';
      if(action==='add'||action==='editItem'){
        const index=plan.items.findIndex(item=>item.id===input.item?.id);
        const item=agendaItem(input.item,{refCount:plan.references.length,defaultStatus:plan.items[index]?.status??'unread'});
        if(action==='add'){
          if(index>=0||plan.items.length>=80)fail('条目已存在或数量已达上限',409);
          plan.items.push(item);
        }else{
          if(index<0)fail('找不到这项阅读内容',404);
          plan.items[index]=item;
        }
      }
      if(action==='move'||action==='remove'){
        const index=plan.items.findIndex(item=>item.id===input.itemId);
        if(index<0)fail('找不到这项阅读内容',404);
        const [item]=plan.items.splice(index,1);
        if(action==='move'){
          if(!states.includes(input.status))fail('无效的阅读状态');
          const before=input.beforeId===undefined?-1:plan.items.findIndex(item=>item.id===input.beforeId&&item.status===input.status);
          if(input.beforeId!==undefined&&before<0)fail('找不到排序目标',409);
          item.status=input.status;
          if(before<0)plan.items.push(item);else plan.items.splice(before,0,item);
        }
      }
      if(Buffer.byteLength(JSON.stringify(state.plans.map(row=>row.plan)))>1800000)fail('阅读计划超过当前书房容量',413);
      row.operations.push({id:input.operationId,signature:operationSignature});
      if(row.operations.length>100)row.operations.shift();
      plan.revision++;
      plan.updatedAt=new Date(clock()).toISOString();
      return plan;
    });
  }
  const exportState=async user=>({schemaVersion:1,plans:(await store.read(account(user),empty())).plans.map(row=>row.plan)});
  return {list,panel,get,create,change,exportState};
}

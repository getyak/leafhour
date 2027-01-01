// Reflections are private documents. Nothing here depends on a highlight,
// inbox message or annotation continuing to exist.
import {createHash} from 'node:crypto';
import path from 'node:path';
import {z} from 'zod';
import {createLockedJsonStore} from './locked-json-store.mjs';

const fail=(message,status=400)=>{throw Object.assign(Error(message),{status});};
const digest=value=>createHash('sha256').update(JSON.stringify(value)).digest('hex');
const id=z.string().regex(/^[A-Za-z0-9_-]{1,128}$/);
const prose=max=>z.string().max(max).refine(s=>s.isWellFormed()&&s.trim().length>0);
const body=prose(12000),date=z.string().datetime(),origin=z.enum(['user','agent']);
const source={
  bookId:id,contentVersion:prose(256),passageId:id.optional(),
  sourceKind:z.enum(['passage','highlight','comment','answer','annotation','question','note']),
  sourceLayer:z.enum(['original','literal','interpretive','translation']).optional(),
  sourceId:prose(512).optional(),excerpt:body.optional(),quote:body.optional(),question:body.optional(),
};
const content={...source,id,text:z.union([body,z.literal('')]),revisit:z.boolean()};
const entry=z.strictObject({id,text:body,origin,createdAt:date});
const stored=z.strictObject({...content,origin,createdAt:date,updatedAt:date,entries:z.array(entry)})
  .refine(row=>row.text||row.excerpt);
const mutation=z.discriminatedUnion('action',[
  z.strictObject({...content,action:z.literal('create'),revisit:z.boolean().default(true)}),
  z.strictObject({action:z.literal('append'),id,bookId:id.optional(),reflectionId:id,text:body}),
  z.strictObject({action:z.literal('revisit'),id,bookId:id.optional(),reflectionId:id,revisit:z.boolean()}),
]);
const parse=(schema,value)=>{const result=schema.safeParse(value);if(!result.success)fail('Invalid reflection fields');return result.data;};
const fresh=()=>({items:[],decisions:[]});
const notFound=()=>fail('Reflection unavailable',404);
const conflict=()=>fail('Reflection ID already has different content',409);
const byTime=(a,b)=>b.updatedAt.localeCompare(a.updatedAt)||a.id.localeCompare(b.id);
const fold=s=>s.normalize('NFKC').toLowerCase();
const validOwner=owner=>{if(!owner?.id||owner.is_anonymous)fail('Sign in to your library',401);};
const base=({updatedAt,entries,revisit,...row})=>row;
const guard=row=>{if(Buffer.byteLength(JSON.stringify(row))>3500000)fail('Reflection storage full for this book. Export your notes before continuing.',413);};

// A backup can extend an existing thread, never replace or reorder the
// reader's original entries. Stale backups must not revert a local decision.
function merge(document,items,book){
  const seen=new Set(),existing=new Map(document.items.map(row=>[row.id,row]));
  for(const item of parse(z.array(stored),items)){
    if(item.bookId!==book.bookId||seen.has(item.id)||new Set(item.entries.map(e=>e.id)).size!==item.entries.length)fail('Invalid reflection backup');
    seen.add(item.id);
    const target=existing.get(item.id);
    if(!target){document.items.push(item);continue;}
    if(digest(base(parse(stored,target)))!==digest(base(item)))conflict();
    const entries=new Map(target.entries.map(e=>[e.id,e]));
    for(const row of item.entries){
      if(!entries.has(row.id))target.entries.push(row);
      else if(digest(parse(entry,entries.get(row.id)))!==digest(row))conflict();
    }
    target.entries.sort((a,b)=>a.createdAt.localeCompare(b.createdAt));
    if(item.updatedAt>target.updatedAt)target.updatedAt=item.updatedAt;
  }
  guard(document);
}

export function createReflections({userDir,dataStore,getBook,allShelfRows}){
  const root=user=>path.join(userDir(user),'reflections');
  const file=(user,bookId)=>path.join(root(user),digest(bookId)+'.json');
  const store=user=>dataStore||createLockedJsonStore({dataDir:root(user),busyMessage:'Reflections are being saved. Retry shortly.'});
  const read=async(user,bookId)=>store(user).read(file(user,bookId),fresh());
  // Older notebook followups are kept under note keys. Project them with
  // stable identities so an unsaved AI explanation cannot hide user writing.
  async function laterThoughts(user){
    const key=path.join(userDir(user),'notebook-workspace.json');
    const workspace=await (dataStore||createLockedJsonStore({dataDir:userDir(user)})).read(key,{});
    const groups=new Map();
    for(const [noteKey,state] of Object.entries(workspace.recordStates||{})){
      const [first,...entries]=state.understandings||[];
      if(!first)continue;
      const [bookId,kind,sourceId]=JSON.parse(noteKey);
      const item={id:'later-'+digest([noteKey,first.id]),bookId,contentVersion:'legacy-unverified',
        sourceKind:kind,sourceId,text:first.text,origin:'user',createdAt:first.createdAt,
        updatedAt:entries.at(-1)?.createdAt||first.createdAt,revisit:false,entries};
      if(!groups.has(bookId))groups.set(bookId,[]);
      groups.get(bookId).push(item);
    }
    return groups;
  }
  function includeEarlier(doc,groups,bookId){
    if(groups.has(bookId))merge(doc,groups.get(bookId),{bookId});
    return doc;
  }
  async function list(user,{bookId,query,revisit,passageId,reflectionId,origin,books}={}){
    validOwner(user);
    if(bookId!==undefined)parse(id,bookId);
    if(query!==undefined)parse(prose(200),query);
    const groups=await laterThoughts(user);
    const rows=bookId?[{bookId}]:books??await allShelfRows(user),items=[];
    for(let i=0;i<rows.length;i+=8){
      const docs=await Promise.all(rows.slice(i,i+8).map(row=>read(user,row.bookId)));
      for(const [index,doc] of docs.entries())for(const row of includeEarlier(doc,groups,rows[i+index].bookId).items){
        if(reflectionId&&row.id!==reflectionId||passageId&&passageId!==row.passageId||revisit!==undefined&&row.revisit!==revisit)continue;
        if(query||origin){
          const prose=[row,...row.entries].filter(e=>!origin||e.origin===origin).map(e=>e.text);
          if(!origin||origin==='saved-context')prose.push(row.question,row.excerpt,row.quote);
          if(!prose.some(s=>s&&(!query||fold(s).includes(fold(query)))))continue;
        }
        items.push(row);
      }
    }
    return {items:items.sort(byTime)};
  }
  async function change(user,input,{authorize}={}){
    validOwner(user);
    const req=parse(mutation,input),actor=authorize?'agent':'user';
    if(authorize&&(!req.bookId||req.action==='revisit'))fail('Outside granted scope',403);
    const check=async()=>{if(authorize&&(await authorize())?.id!==user.id)fail('Permission withdrawn',403);};
    await check();
    let bookId=req.bookId;
    if(!bookId){
      const {items}=await list(user,{reflectionId:req.reflectionId});
      if(items.length!==1)notFound();
      bookId=items[0].bookId;
    }
    if(req.action==='create'){
      if(!req.text&&!req.excerpt)fail('Write a thought or save an excerpt');
      const book=await getBook(user,bookId);
      if(book.contentVersion!==req.contentVersion||req.passageId&&!book.sections.some(s=>s.paragraphs.some(p=>p.id===req.passageId)))fail('Check the edition and passage',409);
    }
    const earlier=req.reflectionId?.startsWith('later-')?await laterThoughts(user):null;
    return store(user).mutate(file(user,bookId),fresh(),async doc=>{
      if(earlier)includeEarlier(doc,earlier,bookId);
      const now=new Date().toISOString(),creating=req.action==='create';
      const key=creating?req.id:req.reflectionId;
      let item=doc.items.find(row=>row.id===key);
      if(creating){
        const {action,...values}=req;
        if(item){
          const {origin,createdAt,entries,updatedAt,revisit,...saved}=item;
          if(origin!==actor||Object.keys({...saved,...values}).some(k=>k!=='revisit'&&saved[k]!==values[k]))conflict();
        }else{
          item={...values,origin:actor,createdAt:now,updatedAt:now,entries:[]};
          doc.items.push(item);
        }
      }else if(!item)notFound();
      else if(req.action==='append'){
        const previous=item.entries.find(e=>e.id===req.id);
        if(previous){if(previous.text!==req.text||previous.origin!==actor)conflict();}
        else{
          item.entries.push({id:req.id,text:req.text,origin:actor,createdAt:now});
          item.updatedAt=now;
        }
      }else{
        const previous=doc.decisions.find(d=>d.id===req.id);
        if(previous){if(previous.reflectionId!==key||previous.revisit!==req.revisit)conflict();}
        else{doc.decisions.push({id:req.id,reflectionId:key,revisit:req.revisit});item.revisit=req.revisit;item.updatedAt=now;}
      }
      guard(doc);
      await check();
      // A write-only grant never receives the private thread, even on replay.
      return authorize?{bookId,reflectionId:key,id:req.id,origin:actor,saved:true}:{item:structuredClone(item)};
    },{beforeCommit:check});
  }
  async function backup(user,bookId){
    const {items}=includeEarlier(await read(user,bookId),await laterThoughts(user),bookId);
    return items.length?{reflections:items}:{};
  }
  async function restore(user,{book,reflections},preview=false){
    if(reflections===undefined)return;
    const apply=doc=>{merge(doc,reflections,book);return null;};
    if(preview)return apply(structuredClone(await read(user,book.bookId)));
    return store(user).mutate(file(user,book.bookId),fresh(),apply);
  }
  return {list,change,backup,restore};
}

// Paging splits long entries without losing any text or mixing revisions.
export const recallSchema={bookId:id,origin:z.enum(['user','agent','saved-context']).optional(),contentVersion:source.contentVersion.optional(),query:prose(200).optional(),passageId:id.optional(),reflectionId:id.optional(),
  revisit:z.boolean().optional(),offset:z.number().int().min(0).optional(),limit:z.number().int().min(1).max(20).optional(),
  snapshot:z.string().regex(/^[a-f0-9]{64}$/).optional()};
export const saveSchema={bookId:id,id,contentVersion:source.contentVersion,passageId:source.passageId,text:body};
export const appendSchema={bookId:id,id,reflectionId:id,text:body};
export function reflectionQuery(params){
  const args={};
  for(const [key,value] of params){
    if(!Object.hasOwn(recallSchema,key)||Object.hasOwn(args,key))fail('Invalid reflection search');
    if(key==='revisit'){
      if(!['true','false'].includes(value))fail('Invalid revisit filter');
      args[key]=value==='true';
    }else if(key==='offset'||key==='limit'){
      if(!/^\d+$/.test(value))fail('Invalid page');
      args[key]=Number(value);
    }else args[key]=value;
  }
  return args;
}
export async function recallReflections(library,user,input){
  const {offset=0,limit=10,snapshot,contentVersion,...filter}=parse(z.strictObject(recallSchema),input);
  const {items}=await library.reflections.list(user,filter);
  const membership=await library.reflectionBook(user,filter.bookId);
  if(contentVersion&&contentVersion!==membership.contentVersion)fail('Book edition changed',409);
  return reflectionPage(items,membership,filter,{offset,limit,snapshot});
}

// Only first-party library conversations have account-wide authority. External
// connections retain the book bound to their grant, even on an empty search.
export async function recallShelf(library,user,{offset=0,limit=10,snapshot,...filter}){
  const books=(await library.list(user,{metadataOnly:true})).filter(row=>row.inMyShelf);
  const {items}=await library.reflections.list(user,{...filter,books});
  return reflectionPage(items,{shelf:'mine'},filter,{offset,limit,snapshot});
}

function reflectionPage(items,membership,filter,{offset,limit,snapshot}){
  const stamp=digest([Object.entries(filter).sort(([a],[b])=>a.localeCompare(b)),items,membership]);
  if((offset&&!snapshot)||snapshot&&snapshot!==stamp)fail('Reflections changed. Restart this search.',409);
  const parts=[];
  for(const row of items){
    const ref={bookId:row.bookId,contentVersion:row.contentVersion,reflectionId:row.id,passageId:row.passageId,sourceKind:row.sourceKind,sourceLayer:row.sourceLayer,revisit:row.revisit};
    function add(field,event){
      if(!event.text||filter.origin&&filter.origin!==event.origin)return;
      const chars=Array.from(event.text);
      for(let i=0;i<chars.length;i+=1000)parts.push({...ref,field,entryId:event.id,origin:event.origin,createdAt:event.createdAt,
        charOffset:i,continued:i+1000<chars.length,text:chars.slice(i,i+1000).join('')});
    }
    add('thought',row);
    for(const key of ['question','excerpt','quote'])add(key,{...row,origin:'saved-context',text:row[key]});
    for(const entry of row.entries)add('followup',entry);
  }
  const results=[];
  for(const part of parts.slice(offset,offset+limit)){
    if(Buffer.byteLength(JSON.stringify([...results,part]))>21000)break;
    results.push(part);
  }
  const next=offset+results.length;
  const version=membership.contentVersion?{contentVersion:membership.contentVersion}:{};
  return {...membership,results,snapshot:stamp,nextCursor:next<parts.length?{...filter,...version,offset:next,limit,snapshot:stamp}:null};
}
export async function recordAgentReflection(library,user,action,args,authorize){
  const request=parse(z.strictObject(action==='append'?appendSchema:saveSchema),args);
  // A host may send the same idempotency key for two books. Keep the
  // resulting thread and entry identities distinct across synced devices.
  const id='agent-'+digest([action,request.bookId,request.reflectionId,request.id]);
  const receipt=await library.reflections.change(user,{...request,id,action,...(action==='create'?{sourceKind:'note'}:{})},{authorize});
  return {...receipt,id:request.id};
}

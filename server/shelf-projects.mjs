import {randomBytes} from 'node:crypto';
import {fail} from './document-import.mjs';

// A project and its public link are the same record. Updating or revoking it
// takes one CAS, including across instances. No snapshot of a user's shelf.
const KEY='shelf-projects/v1';
const empty=()=>({kind:'leafhour-shelf-projects-v1',projects:[]});
const validId=id=>typeof id==='string'&&/^[A-Za-z0-9_-]{22,64}$/.test(id);
const missing=()=>fail('书架链接不存在或已撤销',404);
function projects(doc){
  if(doc?.kind!=='leafhour-shelf-projects-v1'||!Array.isArray(doc.projects))throw fail('书架项目暂时无法读取',503);
  return doc.projects;
}
function owner(user){
  if(user?.is_anonymous||typeof user?.id!=='string'||!user.id||user.id==='guest'||(user.id==='local-owner'&&user.kind!=='local'))throw fail('请先登录自己的书房',401);
  return user.id;
}
function validText(value,max){
  return typeof value==='string'&&[...value].length<=max&&!/[\p{Cc}\p{Cs}\p{Zl}\p{Zp}\u202a-\u202e\u2066-\u2069]/u.test(value);
}
const validLabels=(title,byline)=>validText(title,64)&&title.trim().length>0&&validText(byline,40);
function publicProject({id,title,byline,ids}){
  return {id,title,byline,ids:[...ids]};
}
const ownProject=row=>({...publicProject(row),revision:row.revision});

export function createShelfProjects({store,publicBookIds,accountDeletion}){
  const catalog=new Set(publicBookIds);
  const validBooks=ids=>Array.isArray(ids)&&ids.length>=1&&ids.length<=24&&new Set(ids).size===ids.length&&ids.every(id=>typeof id==='string'&&catalog.has(id));
  const deleting=async id=>id!=='local-owner'&&Boolean(await accountDeletion.view({id}));
  async function list(user){
    const ownerId=owner(user);
    if(await deleting(ownerId))return {projects:[]};
    const rows=projects(await store.read(KEY,empty()));
    return {projects:rows.filter(row=>row.ownerId===ownerId).map(ownProject)};
  }
  async function get(id){
    if(!validId(id))throw missing();
    const row=projects(await store.read(KEY,empty())).find(item=>item?.id===id);
    // Revalidate after catalog changes. A withdrawn edition must never turn
    // into a public pointer to a book outside the current public catalog.
    if(!row||!validBooks(row.ids)||!validLabels(row.title,row.byline)||await deleting(row.ownerId))throw missing();
    return {project:publicProject(row)};
  }
  async function save(user,input){
    const ownerId=owner(user);
    if(!input||typeof input!=='object'||Array.isArray(input))throw fail('书架项目格式不正确');
    const editing=Object.hasOwn(input,'id'),revoke=input.revoke===true;
    const fields=revoke?['id','revision','revoke']:['title','byline','ids',...(editing?['id','revision']:[])];
    if(Object.keys(input).some(key=>!fields.includes(key))||revoke&&!editing)throw fail('书架项目格式不正确');
    if(editing&&(!validId(input.id)||!Number.isSafeInteger(input.revision)||input.revision<1))throw fail('书架项目或版本不正确');
    const {title,byline='',ids,revision}=input;
    if(!revoke&&!validBooks(ids))throw fail('请选择 1 至 24 本不重复的公版书');
    if(!revoke&&!validLabels(title,byline))throw fail('请填写有效的书架标题和署名');
    const values=revoke?null:{title:title.trim(),byline:byline.trim(),ids:[...ids]};
    // Keep the same link, expected revision and selection on every CAS retry.
    const id=editing?input.id:randomBytes(24).toString('base64url');
    return store.mutate(KEY,empty(),async doc=>{
      const rows=projects(doc);
      if(await deleting(ownerId))throw fail('账号已申请删除，无法发布书架',403);
      const index=rows.findIndex(row=>row.id===id);
      if(!editing){
        if(index!==-1)throw fail('请重新创建书架项目',409);
        const row={id,ownerId,...values,revision:1};
        rows.unshift(row);
        return {project:ownProject(row)};
      }
      const row=rows[index];
      if(!row||row.ownerId!==ownerId)throw missing();
      if(row.revision!==revision)throw fail('书架已在别处更新，请刷新后再试',409);
      if(revoke){rows.splice(index,1);return {revoked:true};}
      Object.assign(row,values,{revision:row.revision+1});
      return {project:ownProject(row)};
    });
  }
  async function revokeAll(user){
    const ownerId=owner(user);
    return store.mutate(KEY,empty(),doc=>{
      doc.projects=projects(doc).filter(row=>row.ownerId!==ownerId);
    });
  }
  return {list,get,save,revokeAll};
}

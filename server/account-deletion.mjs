import {randomUUID} from 'node:crypto';

// Private operator index and user receipt commit together under the store's
// atomic mutate/CAS. Never serve this document through a public listing API.
export const ACCOUNT_DELETION_INDEX_KEY='account-deletion/requests/v1';
const WINDOW=30*86400000;
const empty=()=>({kind:'leafhour-account-deletion-v1',requests:[]});
const fail=(message,status)=>Object.assign(new Error(message),{status});
function owner(user){
 if(user?.is_anonymous===true||typeof user?.id!=='string'||!user.id||user.id.length>512||/[\s\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/u.test(user.id)||['owner','local-owner'].includes(user.id))throw fail('请先登录自己的账号',401);
 return user.id;
}
function validate(doc){
 if(!doc||doc.kind!=='leafhour-account-deletion-v1'||!Array.isArray(doc.requests))throw fail('删除申请记录无法识别，请联系支持',409);
 const owners=new Set(),ids=new Set();
 for(const row of doc.requests){
  if(!row||typeof row.ownerId!=='string'||!row.ownerId||typeof row.requestId!=='string'||!row.requestId||!['requested','completed'].includes(row.status)||!Number.isFinite(Date.parse(row.requestedAt))||Date.parse(row.completeBy)-Date.parse(row.requestedAt)!==WINDOW||owners.has(row.ownerId)||ids.has(row.requestId))throw fail('删除申请记录无法识别，请联系支持',409);
  if(row.status==='completed'&&!validCompletion(row.completion,row.requestedAt))throw fail('删除完成证据无法识别',409);
  owners.add(row.ownerId);ids.add(row.requestId);
 }
 return doc;
}
const receipt=row=>row?{requestId:row.requestId,status:row.status,requestedAt:row.requestedAt,completeBy:row.completeBy}:null;
export function createAccountDeletion({store,clock=Date.now}={}){
 if(typeof store?.read!=='function'||typeof store?.mutate!=='function')throw new TypeError('Account deletion requires a persistent document store');
 return {
  async view(user){const id=owner(user);return receipt(validate(await store.read(ACCOUNT_DELETION_INDEX_KEY,empty())).requests.find(row=>row.ownerId===id));},
  async request(user,input){
   const id=owner(user);
   if(!input||Array.isArray(input)||typeof input!=='object'||Object.keys(input).length!==1||!Object.hasOwn(input,'confirm')||input.confirm!==true)throw fail('请明确确认删除当前账号',400);
   // Stable identity and timestamp across hosted CAS retries.
   const requestedAt=new Date(clock()).toISOString(),completeBy=new Date(Date.parse(requestedAt)+WINDOW).toISOString(),requestId=randomUUID();
   return store.mutate(ACCOUNT_DELETION_INDEX_KEY,empty(),doc=>{
    validate(doc);let row=doc.requests.find(item=>item.ownerId===id);
    if(!row){row={ownerId:id,requestId,status:'requested',requestedAt,completeBy};doc.requests.push(row);}
    return receipt(row);
   });
  }
 };
}
// Operator-only read. It does not mutate statuses or claim erasure took place.
export async function readAccountDeletionQueue({store,clock=Date.now,includeCompleted=false}={}){
 const now=clock();return validate(await store.read(ACCOUNT_DELETION_INDEX_KEY,empty())).requests.filter(row=>includeCompleted||row.status==='requested').map(row=>({...receipt(row),ownerId:row.ownerId,overdue:row.status==='requested'&&Date.parse(row.completeBy)<now})).sort((a,b)=>a.completeBy.localeCompare(b.completeBy));
}

function validCompletion(value,requestedAt){
 const iso=text=>typeof text==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(text)&&Number.isFinite(Date.parse(text));
 return value&&typeof value.evidenceReference==='string'&&value.evidenceReference.trim().length>0&&value.evidenceReference.length<=1024&&!/[\u0000-\u001f\u007f]/.test(value.evidenceReference)&&iso(value.completedAt)&&iso(value.confirmationAt)&&Date.parse(value.completedAt)>=Date.parse(requestedAt)&&Date.parse(value.confirmationAt)>=Date.parse(value.completedAt);
}
// Operator-only attestation AFTER manual verification and confirmation delivery.
// It records evidence; it neither erases data nor contacts an external service.
export async function completeAccountDeletion({store,ownerId,requestId,evidenceReference,confirmationAt,completedAt,clock=Date.now}={}){
 owner({id:ownerId});
 const completion={evidenceReference,confirmationAt,completedAt};
 if(typeof requestId!=='string'||!requestId||!validCompletion(completion,'0001-01-01T00:00:00.000Z')||Date.parse(confirmationAt)>clock())throw fail('需要有效的完成证据与已发送确认时间',400);
 return store.mutate(ACCOUNT_DELETION_INDEX_KEY,empty(),doc=>{
  validate(doc);const row=doc.requests.find(item=>item.ownerId===ownerId&&item.requestId===requestId);
  if(!row)throw fail('找不到匹配的删除申请',404);
  if(!validCompletion(completion,row.requestedAt))throw fail('完成时间不能早于申请',400);
  if(row.status==='completed'){
   if(JSON.stringify(row.completion)!==JSON.stringify(completion))throw fail('完成证据已记录，不能覆盖',409);
   return receipt(row);
  }
  row.completion=completion;row.status='completed';return receipt(row);
 });
}

import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {readAccountDeletionQueue} from '../server/account-deletion.mjs';

export async function deletionQueueReport({store,clock=Date.now,includeCompleted=false}){
 const requests=await readAccountDeletionQueue({store,clock,includeCompleted});
 return {mode:'read-only',count:requests.length,overdue:requests.filter(row=>row.overdue).length,requests};
}
async function main(){
 const args=process.argv.slice(2),includeCompleted=args.includes('--include-completed');if(includeCompleted)args.splice(args.indexOf('--include-completed'),1);let store;
 if(args.length===1&&args[0]==='--hosted'){
  const {createHostedStore}=await import('../deploy/hosted-store.mjs');store=createHostedStore({env:process.env});
 }else if(args.length===2&&args[0]==='--local'){
  const {createLockedJsonStore}=await import('../server/locked-json-store.mjs');store=createLockedJsonStore({dataDir:path.resolve(args[1])});
 }else throw Error('Usage: node tools/account-deletion-queue.mjs --hosted | --local <same document-store directory as server>');
 console.log(JSON.stringify(await deletionQueueReport({store,includeCompleted}),null,2));
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href)main().catch(()=>{console.error('Unable to read deletion queue. Verify store configuration and access. No deletion was performed.');process.exitCode=1;});

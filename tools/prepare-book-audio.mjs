import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';

// Ordering is the versioned site's catalog order, not a claim of global sales.
export async function catalogOpeningPlan({library,entries,count=5}){
 if(!Number.isSafeInteger(count)||count<1||count>5)throw Error('Choose one to five catalog books.');
 const result=[];
 for(const entry of entries.slice(0,count)){
  const book=await library.getBook(null,entry.id);
  if(book.visibility!=='public')throw Error('Only the trusted public catalog can be prepared.');
  const chapterId=book.readingStart?.chapterId||book.chapters.find(c=>c.kind==='body')?.id||book.chapters[0]?.id;
  const paragraphs=book.sections.filter(s=>s.chapterId===chapterId).flatMap(s=>s.paragraphs);
  if(!chapterId||!paragraphs.length)throw Error('Catalog opening is missing.');
  result.push({bookId:book.bookId,title:entry.title,contentVersion:book.contentVersion,chapterId,paragraphs:paragraphs.length,characters:paragraphs.reduce((n,p)=>n+p.original.length,0)});
 }
 return result;
}
export async function prepareCatalogOpenings({library,entries,service,owner,generate=false,count=5,maxCharacters=250000}){
 const plan=await catalogOpeningPlan({library,entries,count});
 const characters=plan.reduce((n,p)=>n+p.characters,0);
 if(characters>maxCharacters)throw Error('Opening chapters exceed the explicitly bounded character capacity.');
 if(!generate)return {generated:false,characters,plan};
 if(!owner?.id)throw Error('A verified account is required.');
 const jobs=[];
 for(const p of plan){
  const idempotencyKey='catalog-opening-'+createHash('sha256').update(JSON.stringify([owner.id,p.bookId,p.contentVersion,'original',service.capabilities?.()||{}])).digest('hex');
  jobs.push(await service.prepare(owner,p.bookId,{contentVersion:p.contentVersion,chapterId:p.chapterId,variant:'original',scope:'chapter',idempotencyKey}));
 }
 return {generated:true,characters,plan,jobs};
}
// Never drain the global queue: the CLI is authorized for these five jobs only.
export async function drainCatalogOpenings({service,owner,jobs,work=new Set(),onProgress=()=>{}}){
 let current=jobs;
 for(;;){
  if(work.size)await Promise.allSettled([...work]);
  current=await Promise.all(current.map(job=>service.getJob(owner,job.bookId,job.id)));
  const runnable=current.filter(job=>['queued','generating'].includes(job.status)&&!(job.retryAt>Date.now()));
  if(!runnable.length){if(work.size)await Promise.allSettled([...work]);return current;}
  for(const job of runnable){const state=await service.tick({owner,bookId:job.bookId,jobId:job.id});onProgress({bookId:job.bookId,processed:state.processed});}
 }
}
async function main(){
 const args=process.argv.slice(2),generate=args.includes('--generate'),cloud=args.includes('--cloud');
 const option=key=>{const i=args.indexOf(key);return i<0?undefined:args[i+1];};
 const allowed=new Set(['--generate','--cloud','--owner-id','--env-directory']);
 for(let i=0;i<args.length;i++){if(!allowed.has(args[i]))throw Error('Unknown option.');if(['--owner-id','--env-directory'].includes(args[i]))i++;}
 const {loadLocalEnvironment}=await import('../server/local-env.mjs');await loadLocalEnvironment({directory:option('--env-directory')||process.cwd()});
 const {createLibraryService}=await import('../server/library-service.mjs');
 const dataDir=path.resolve(process.env.LEAFHOUR_DATA_DIR||'local/service/portal');
 const store=cloud?(await import('../deploy/hosted-store.mjs')).createHostedStore():null;
 const library=await createLibraryService({dataDir:path.join(dataDir,'library'),dataStore:store,translator:null,coverGenerator:null});
 const entries=JSON.parse(await readFile(new URL('../catalog/manifest.json',import.meta.url),'utf8'));
 let owner;
 if(generate){
  const id=option('--owner-id');if(!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id||''))throw Error('Provide the verified test account ID.');
  if(cloud){const key=process.env.SUPABASE_SECRET_KEY,r=await fetch(process.env.SUPABASE_URL+'/auth/v1/admin/users/'+id,{headers:{apikey:key,...(key.startsWith('eyJ')?{Authorization:'Bearer '+key}:{})}}),user=await r.json();if(!r.ok||user.id!==id||user.email!=='test@cubxxw.com')throw Error('Test account identity was not confirmed.');}
  owner={id};
 }
 const {createBookAudioService}=await import('../server/book-audio-service.mjs');
 const {createAudioCatalogLoader}=await import('../server/catalog-audio-grants.mjs');
 const audioCatalog=await createAudioCatalogLoader({library,catalogDir:path.resolve('catalog')});
 const {createBookAudioStorage}=await import('../server/book-audio-storage.mjs');
 const {createBookAudioProvider}=await import('../server/book-audio-provider.mjs');
 const {createAudioStore}=await import('../server/audio-store.mjs');
 const bookStore=await createBookAudioStorage({dataDir:path.join(dataDir,'book-audio'),dataStore:store});
 const reservations=await createAudioStore({dataStore:bookStore,statisticsOnly:false});
 const work=new Set();
 const service=createBookAudioService({schedule:pending=>{work.add(pending);pending.finally(()=>work.delete(pending)).catch(()=>{});},reserveGeneration:(ownerId,requestId,options)=>reservations.reserveGeneration(ownerId,requestId,options),store:bookStore,getBook:library.getBook,getCatalogBook:audioCatalog,provider:createBookAudioProvider()});
 const result=await prepareCatalogOpenings({library,entries,service,owner,generate});
 console.log(JSON.stringify(result));if(!generate)return;
 const jobs=await drainCatalogOpenings({service,owner,jobs:result.jobs,work,onProgress:state=>console.log(JSON.stringify(state))});
 console.log(JSON.stringify({jobs:jobs.map(j=>({bookId:j.bookId,id:j.id,editionId:j.editionId,status:j.status,ready:j.clips.filter(c=>c.status==='ready').length,total:j.clips.length,durationSeconds:j.clips.reduce((n,c)=>n+(c.durationSeconds||0),0)}))}));
 if(jobs.some(j=>j.status!=='ready'))process.exitCode=1;
}
if(globalThis.process?.argv?.[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href)main().catch(()=>{console.error('Book audio preparation stopped; inspect the durable job and configuration.');process.exitCode=1;});

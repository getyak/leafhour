import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createAudioRoutes} from '../server/audio-routes.mjs';
import {createBookAudioService} from '../server/book-audio-service.mjs';
import {createIngestionStorage} from '../server/ingestion-storage.mjs';
import {pcmWav} from './audio-fixture.mjs';

test('edition HTTP handlers work without legacy audio, keep authentication and return verified private bytes',async t=>{
 const dir=await mkdtemp(path.join(tmpdir(),'leafhour-book-audio-route-'));t.after(()=>rm(dir,{recursive:true,force:true}));const owner={id:'route-owner'},book={bookId:'sample',contentVersion:'v1',visibility:'private',chapters:[{id:'c1'}],sections:[{chapterId:'c1',paragraphs:[{id:'p1',original:'A short passage.'}]}]},work=[];
 const library={async getBook(user,id){if(id!=='sample')throw Object.assign(Error('hidden'),{status:404});return book;}},bookAudio=createBookAudioService({store:createIngestionStorage({dataDir:dir}),getBook:library.getBook,provider:{available:true,model:'test',voice:'test',async synthesize(){return {bytes:pcmWav(),mimeType:'audio/wav'};}},schedule:p=>work.push(p)}),routes=createAudioRoutes({audio:null,bookAudio,library});
 const invoke=async(action,method='GET',user=owner,body={})=>{let output,bytes;const headers={},res={setHeader:(k,v)=>headers[k]=v,end:value=>{bytes=value;}};const handled=await routes.handle({req:{method,url:'/audio/'+action},res,user,bookId:'sample',action,body,send:(status,data)=>{output={status,data};}});return {handled,output,bytes,headers};};
 const capabilities=await invoke('capabilities');assert.equal(capabilities.output.data.bookAudio.available,true);await assert.rejects(invoke('editions/prepare','POST',null,{}),e=>e.status===401);
 const prepared=await invoke('editions/prepare','POST',owner,{contentVersion:'v1',chapterId:'c1',variant:'original',scope:'window',idempotencyKey:'route-one'});assert.equal(prepared.handled,true);assert.equal(prepared.output.status,202);await Promise.all(work.splice(0));const job=prepared.output.data;
 assert.equal((await invoke('editions/jobs/'+job.id)).output.data.status,'ready');assert.equal((await invoke('editions/'+job.editionId)).output.data.editionId,job.editionId);const clip=await invoke('editions/'+job.editionId+'/clips/'+job.clips[0].id);assert.deepEqual(clip.bytes,pcmWav());assert.equal(clip.headers['Content-Type'],'audio/wav');assert.match(clip.headers['Cache-Control'],/private/);
 assert.equal((await invoke('editions/jobs/'+job.id+'/cancel','POST')).output.data.status,'cancelled');assert.deepEqual((await invoke('editions/requests/pending-key/cancel','POST')).output.data,{status:'cancelled',idempotencyKey:'pending-key'});
});

test('audio-only backup refuses a combined export above its matching 32 MiB restore limit',async()=>{
 const book={bookId:'sample',contentVersion:'v1'},large='x'.repeat(17*1024*1024);
 const audio={store:{},readData:async()=>({sessions:[],dialogues:[]}),getPreferences:async()=>({large})};
 const routes=createAudioRoutes({audio,bookAudio:{exportBook:async()=>({large})},library:{getBook:async()=>book}});
 let sent=false;await assert.rejects(routes.handle({req:{method:'GET',url:'/audio/export'},res:{setHeader(){}},user:{id:'owner'},bookId:'sample',action:'export',send:()=>{sent=true;}}),e=>e.status===413&&e.code==='backup_too_large');assert.equal(sent,false);
});

test('audio export awaits response backpressure before completing the route',async()=>{
 let begin,release;const started=new Promise(r=>{begin=r;}),blocked=new Promise(r=>{release=r;});
 const routes=createAudioRoutes({audio:null,bookAudio:{exportBook:async()=>({editions:[],audio:[]})},library:{getBook:async()=>({contentVersion:'v1'})}});
 let settled=false;const handle=routes.handle({req:{method:'GET',url:'/audio/export'},res:{setHeader(){}},user:{id:'owner'},bookId:'sample',action:'export',send:async()=>{begin();await blocked;}}).then(result=>{settled=true;return result;});
 await started;await Promise.resolve();assert.equal(settled,false);release();assert.equal(await handle,true);
});

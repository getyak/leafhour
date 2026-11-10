import test from 'node:test';import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {createExecutionGateway,withExecutionAuthority} from '../apps/api/execution-gateway.mjs';
import {createAgentWorker} from '../apps/agent/worker.mjs';import {createInternalClient} from '../packages/adapters/internal-client.mjs';
import {createRemoteProviders} from '../apps/api/remote-providers.mjs';import {createBookAudioService} from '../server/book-audio-service.mjs';import {createBookAudioStorage} from '../server/book-audio-storage.mjs';import {pcmWav} from './audio-fixture.mjs';
test('a persisted book worker executes through the actual gateway and Agent without borrowing a triggering HTTP identity',async t=>{
 const dir=await mkdtemp(path.join(os.tmpdir(),'book-audio-exec-')),store=createBookAudioStorage({dataDir:path.join(dir,'store')}),socketPath=path.join(dir,'api.sock');
 const gateway=await createExecutionGateway({store,socketPath,token:'synthetic-private-worker-token',appendDispatch:async()=>{},pollMs:2});
 const provider=createRemoteProviders({gateway,env:{LEAFHOUR_AGENT_CAPABILITIES:'book-speech'}}).bookAudioProvider;let calls=0;const operations=[];
 const worker=createAgentWorker({client:createInternalClient({socketPath,token:'synthetic-private-worker-token'}),pollMs:2,handlers:{'book-speech':async job=>{calls++;operations.push(job.operation);assert.equal(job.bookId,'private-fixture');assert.equal(job.contentVersion,'v1');return {bytes:pcmWav(),mimeType:'audio/wav',model:provider.model,providerVoice:provider.voice,configFingerprint:provider.configFingerprint};}}});worker.start();
 t.after(async()=>{await worker.close();await gateway.close();await rm(dir,{recursive:true,force:true});});
 const owner={id:'persisted-owner'},book={bookId:'private-fixture',contentVersion:'v1',visibility:'private',source:{format:'txt'},sourceLanguage:'en',chapters:[{id:'first'}],sections:[{chapterId:'first',paragraphs:[{id:'p1',original:'Synthetic authorized chapter.',translations:{}}]}]},work=[];
 const service=createBookAudioService({store,provider,getBook:async user=>{assert.equal(user.id,owner.id);return book;},schedule:p=>work.push(p)});
 const initial=await withExecutionAuthority({ownerId:'unrelated-http-reader',authorize:async()=>false},()=>service.prepare(owner,book.bookId,{contentVersion:'v1',chapterId:'first',scope:'chapter',variant:'original',idempotencyKey:'persisted'}));
 await Promise.all(work);
 const final=await withExecutionAuthority({ownerId:undefined,authorize:async()=>false},()=>service.getJob(owner,book.bookId,initial.id));
 assert.equal(final.status,'ready');assert.equal(calls,1);assert.deepEqual(operations,['synthesize']);
 const execution=await store.read('execution/queue/v1',{jobs:[]});assert.equal(execution.jobs[0].ownerId,owner.id);assert.equal(execution.jobs[0].scope.bookId,book.bookId);assert.equal(execution.jobs[0].type,'book-speech');
});

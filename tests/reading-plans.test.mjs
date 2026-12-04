import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import path from 'node:path';
import {tmpdir} from 'node:os';
import {randomBytes} from 'node:crypto';
import {createReadingPlans} from '../server/reading-plans.mjs';
import {createReaderServer} from '../server/server.mjs';
import {startReadingA2A} from '../server/a2a-reading-server.mjs';
import {safeLibraryReturn} from '../app/library-view-state.mjs';
import {seedStudyEvaluation,studyQuestion} from '../tools/reading-plan-eval-fixture.mjs';

const owner={id:'reading-plan-owner'},other={id:'reading-plan-other'};
async function temp(t){
  const dir=await mkdtemp(path.join(tmpdir(),'leafhour-plan-test-'));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  return dir;
}
const ranges={title:'Saturday',summary:'',date:'2026-12-05',targetMinutes:30};
const item={id:'first',title:'Reread the opening',minutes:30};
test('plans persist status, timing and order across fresh service instances; stale edits cannot overwrite',async t=>{
  const dataDir=await temp(t);
  const opts={dataDir,library:{}},a=createReadingPlans(opts),b=createReadingPlans(opts);
  const initial=await a.create(owner,{id:'weekend',...ranges,items:[item]});
  assert.equal(initial.items[0].status,'unread');
  const same=await b.create(owner,{id:'weekend',...ranges,items:[item]});
  assert.equal(same.revision,0);
  await assert.rejects(a.get(other,'weekend'),{status:404});
  assert.deepEqual(await b.list(other),[]);
  let reading=await a.change(owner,'weekend',{action:'move',operationId:'move-first',baseRevision:0,itemId:'first',status:'reading'});
  assert.equal(reading.items[0].status,'reading');
  await assert.rejects(b.change(owner,'weekend',{action:'remove',operationId:'stale-op',baseRevision:0,itemId:'first'}),{status:409});
  reading=await b.change(owner,'weekend',{action:'move',operationId:'move-first',baseRevision:0,itemId:'first',status:'reading'});
  assert.equal(reading.revision,1);
  const done=await b.change(owner,'weekend',{action:'move',operationId:'done-op',baseRevision:1,itemId:'first',status:'finished'});
  assert.equal(done.items[0].status,'finished');
  assert.deepEqual((await a.list(owner))[0].counts,{unread:0,reading:0,finished:1});
  const archived=await b.change(owner,'weekend',{action:'stash',operationId:'stash-op',baseRevision:2});
  assert.equal(archived.archived,true);
  assert.equal((await a.panel(owner)).selected,null);
  assert.equal((await a.panel(owner,'weekend')).selected.id,'weekend');
  assert.equal((await b.change(owner,'weekend',{action:'restore',operationId:'restore-op',baseRevision:3})).archived,false);
  assert.equal(safeLibraryReturn('/library?workspace=plans&plan=weekend&ui=en'),'/library?workspace=plans&plan=weekend&ui=en');
  assert.equal(safeLibraryReturn('/library?workspace=plans&plan=https://elsewhere.example'),null);
});

test('the A2A study request selects recent questions, verifies real sources, and saves a plan the same account can edit',async t=>{
  const dataDir=await temp(t);
  let author,idForRefs,recordsUsed,fixture;
  const server=await createReaderServer({bookPath:path.join(dataDir,'absent.json'),recordsPath:path.join(dataDir,'records.json'),
    portalDataDir:dataDir,catalogDir:null,sendCode:null,translator:null,companionGenerator:null,
    chatGenerator:async job=>{
      assert.equal(job.text,studyQuestion);
      assert.ok(job.tools.definitions.some(tool=>tool.name==='reader_save_study_packet'));
      const evidence=await job.tools.execute('reader_search_study_questions',{keywords:['规则','选择','自由'],days:30});
      recordsUsed=evidence;
      assert.equal(evidence.totalMatches,2);
      assert.equal(evidence.complete,true);
      const references=evidence.questions.map(question=>({kind:'question',noteKey:question.noteKey}));
      for(const source of fixture.expected){
        const evidence=await job.tools.execute('reader_get_evidence',{bookId:source.bookId,chapterIds:[source.chapterId]});
        const row=evidence.groups[0].evidence[0];
        references.push({kind:'passage',bookId:source.bookId,chapterId:source.chapterId,passageId:source.passageId,
          contentVersion:source.contentVersion,quote:row.text});
      }
      idForRefs='weekend-a2a';
      const packet={id:idForRefs,...ranges,summary:'Later compare both accounts of liberty.',references,
        items:[{...item,detail:'Read both sources and test the difference.',sourceIndexes:[0,1,2,3]}]};
      const bad=structuredClone(packet);bad.id='false-quote';bad.references[2].quote='A fabricated source quote';
      assert.equal((await job.tools.execute('reader_save_study_packet',bad)).error.code,'STALE_SOURCE');
      const saved=await job.tools.execute('reader_save_study_packet',packet);assert.equal(saved.planId,idForRefs);
      return {kind:'conversation',summary:'Saved one reading plan.'};
    }});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{await server.portal.chat.close();await new Promise(resolve=>server.close(resolve));});
  const origin='http://127.0.0.1:'+server.address().port;
  const login=await server.portal.auth.localSession();author=login.user;
  fixture=await seedStudyEvaluation(server.portal.library,author);
  const headers={Cookie:'marginalia_session='+login.token,Origin:origin,'X-Reader-Owner':author.id,'Content-Type':'application/json'};
  const grant=await fetch(origin+'/api/account/privacy',{method:'POST',headers,body:JSON.stringify({
    revision:'2026-11-10',stateVersion:0,grants:{readingAI:true,speech:false,transcription:false},readingRecords:true
  })});
  assert.equal(grant.status,200);
  const credential=randomBytes(32).toString('base64url');
  const gateway=await startReadingA2A({leafhourOrigin:origin,port:0,credential,study:{ownerId:author.id,sessionEnv:'LEAFHOUR_TEST_SESSION'}},
    {allowEphemeralPort:true,env:{LEAFHOUR_TEST_SESSION:login.token}});
  t.after(()=>gateway.close());
  const request={message:{role:'ROLE_USER',messageId:'a2a-test',parts:[{text:studyQuestion}]}};
  const external={Authorization:'Bearer '+credential,'Content-Type':'application/json'};
  const dispatch=()=>fetch(gateway.origin+'/a2a/message:send',{method:'POST',headers:external,body:JSON.stringify(request)});
  const first=await dispatch();
  assert.equal(first.status,200,await first.clone().text());
  const payload=await first.json(),task=payload.task;
  assert.ok(task,payload.message?.parts?.[0]?.text);
  const artifact=task.artifacts[0].parts[1].data.plans[0];
  assert.equal(task.status.state,'TASK_STATE_COMPLETED');
  assert.equal(artifact.id,'weekend-a2a');
  assert.equal(artifact.items[0].status,'unread');
  assert.equal(artifact.referenceCount,4);
  assert.equal(artifact.targetMinutes,30);
  assert.equal(recordsUsed.questions[0].noteKey.includes('unrelated'),false);
  const replay=await dispatch();
  assert.equal((await replay.json()).task.id,task.id);
  const saved=await fetch(origin+'/api/library/reading-plans?panel=1&plan='+idForRefs,{headers});
  assert.equal(saved.status,200);
  const panel=await saved.json();
  assert.equal(panel.plans.length,1);
  assert.equal(panel.selected.references.filter(row=>row.kind==='passage').length,2);
  const done=await fetch(origin+'/api/library/reading-plans/'+idForRefs,{method:'POST',headers,
    body:JSON.stringify({action:'move',operationId:'finish-a2a',baseRevision:0,itemId:'first',status:'finished'})});
  assert.equal(done.status,200);
  assert.equal((await done.json()).items[0].status,'finished');
});

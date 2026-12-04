import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import test from 'node:test';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StreamableHTTPClientTransport} from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import {AI_PRIVACY_REVISION} from '../server/account-privacy.mjs';
import {macHarnessPath,macHarnessToolsPath} from '../server/mac-library-harness.mjs';
import {createReaderServer} from '../server/server.mjs';
import {seedStudyEvaluation,studyQuestion} from '../tools/reading-plan-eval-fixture.mjs';

test('native library tools enforce turn scope, recover one saved plan, and revoke the tool capability',async t=>{
  const dir = await mkdtemp(path.join(tmpdir(),'leafhour-mac-harness-'));
  const server = await createReaderServer({bookPath:path.join(dir,'absent.json'),recordsPath:path.join(dir,'records.json'),
    env:{},sendCode:null,translator:null,chatGenerator:null});
  await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
  t.after(async()=>{server.close();server.closeAllConnections();await server.portal.chat.close();await rm(dir,{recursive:true,force:true});});
  const origin = 'http://127.0.0.1:'+server.address().port;
  const login = await server.portal.auth.localSession(), otherLogin = await server.portal.auth.localSession();
  const fixture = await seedStudyEvaluation(server.portal.library,login.user);
  const native = {'X-Leafhour-Client-Platform':'ios','X-Leafhour-Native-Platform':'macos','X-Leafhour-Time-Zone':'Asia/Singapore'};
  const request = (route,input,headers=native,session=login.token)=>fetch(origin+route,{
    method:input===undefined?'GET':'POST',headers:{Cookie:'marginalia_session='+session,
      'Content-Type':'application/json','X-Reader-Owner':login.user.id,Origin:origin,...headers},
    body:input===undefined?undefined:JSON.stringify(input)
  });
  const connect = async token=>{
    const client = new Client({name:'mac-library-test',version:'1.0.0'});
    await client.connect(new StreamableHTTPClientTransport(new URL(macHarnessToolsPath,origin),{
      requestInit:{headers:{Authorization:'Bearer '+token}}
    }));
    t.after(()=>client.close());
    return client;
  };
  const exercise = async(client,name,args)=>JSON.parse((await client.callTool({name,arguments:args})).content[0].text);
  const savePrivacy = (stateVersion,readingRecords)=>request('/api/account/privacy',{
    revision:AI_PRIVACY_REVISION,stateVersion,grants:{readingAI:true,speech:false,transcription:false},readingRecords
  });

  const id = randomUUID(), input = {id,text:studyQuestion,engine:'codex',timeZone:'Asia/Singapore'};
  assert.equal((await request(macHarnessPath,input,{})).status,404);
  assert.equal((await request(macHarnessPath,{...input,engine:'opencode'})).status,400);
  assert.equal((await savePrivacy(0,false)).status,200);
  const readID = randomUUID(), read = await request(macHarnessPath,{id:readID,text:'Which books do I have?',engine:'claude'});
  assert.equal(read.status,200);
  const basic = await connect((await read.json()).token);
  const basicTools = (await basic.listTools()).tools.map(({name})=>name);
  assert.ok(basicTools.includes('reader_read_chapter'));
  assert.ok(!basicTools.includes('reader_search_study_questions')&&!basicTools.includes('reader_save_study_packet'));
  assert.equal((await request(macHarnessPath+'/'+readID+'/finish',{completed:false})).status,200);

  assert.equal((await savePrivacy(1,true)).status,200);
  const opened = await request(macHarnessPath,input);
  assert.equal(opened.status,200);
  const admission = await opened.json();
  assert.match(admission.token,/^[\w-]{43}$/);
  assert.equal((await request(macHarnessPath,input,native,otherLogin.token)).status,409);
  const mcp = await connect(admission.token);
  const names = (await mcp.listTools()).tools.map(({name})=>name);
  assert.ok(names.includes('reader_save_study_packet')&&!names.includes('reader_search_web'));
  const questions = await exercise(mcp,'reader_search_study_questions',{keywords:['规则','选择','自由'],days:30});
  assert.ok(fixture.expected.every(book=>questions.questions.some(question=>question.noteKey===book.noteKey)));

  const references = [];
  for(const book of fixture.expected){
    const chapter = await exercise(mcp,'reader_read_chapter',{bookId:book.bookId,chapterId:book.chapterId});
    assert.equal(chapter.passages[0].original,book.passage);
    references.push({kind:'question',noteKey:book.noteKey},{kind:'passage',bookId:book.bookId,chapterId:book.chapterId,
      passageId:book.passageId,contentVersion:book.contentVersion,quote:book.passage});
  }
  const saving = {id:'model-generated-id',title:'Weekend reading',summary:'Compare the original passages',targetMinutes:30,
    items:[{id:'compare',title:'Compare the two passages',detail:'Read each excerpt',minutes:30,sourceIndexes:[0,1,2,3]}],references};
  const plan = await exercise(mcp,'reader_save_study_packet',saving);
  assert.equal(plan.planId,'mac-'+id);
  const again = await exercise(mcp,'reader_save_study_packet',{...saving,id:'another-model-id'});
  assert.equal(again.planId,plan.planId);
  const changed = await exercise(mcp,'reader_save_study_packet',{...saving,title:'Another plan'});
  assert.ok(changed.error);
  const receipt = await (await request(macHarnessPath+'/'+id+'/finish',{completed:true})).json();
  assert.equal(receipt.planId,plan.planId);
  assert.equal(receipt.verificationFailed,false);
  assert.equal(receipt.planRequested,true);
  assert.ok(receipt.activity.length);
  await assert.rejects(()=>mcp.listTools(),/401|unauthorized|授权已结束/i);
  const readback = await request('/api/library/reading-plans/'+plan.planId);
  assert.equal(readback.status,200);
  const saved = await readback.json();
  assert.equal(saved.targetMinutes,30);
  assert.equal(saved.references.length,4);
  const replay = await (await request(macHarnessPath,input)).json();
  assert.deepEqual(replay,{id,planId:plan.planId});
  assert.equal((await (await request('/api/library/reading-plans')).json()).plans.length,1);

  const nextID = randomUUID();
  const next = await connect((await (await request(macHarnessPath,{...input,id:nextID,engine:'pi'})).json()).token);
  assert.equal((await savePrivacy(2,false)).status,200);
  assert.equal((await exercise(next,'reader_search_study_questions',{keywords:['自由'],days:30})).error.code,'CONSENT_REQUIRED');
  assert.ok((await exercise(next,'reader_save_study_packet',saving)).error);
  assert.equal((await request(macHarnessPath+'/'+nextID+'/finish',{completed:false})).status,200);
});

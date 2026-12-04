import test from 'node:test';
import assert from 'node:assert/strict';
import {createAgentTraceExporter} from '../server/agent-tracing.mjs';

const env={LANGFUSE_PUBLIC_KEY:'pk-lf-test',LANGFUSE_SECRET_KEY:'sk-lf-test',LANGFUSE_BASE_URL:'https://jp.cloud.langfuse.com'};

test('the Cloud receiver gets bounded opted-in content, and queued export checks consent again',async()=>{
 for(const allowed of [true,false]){
  const sent=[],pending=[];
  const start=createAgentTraceExporter({env,schedule:promise=>pending.push(promise),fetcher:async(_url,request)=>{sent.push(request.body);return new Response(null,{status:200});}});
  const trace=start({model:'deepseek-flash',content:{actor:'f'.repeat(64),permit:async()=>allowed}});
  trace.tool({name:'reader_get_context',startedAt:Date.now(),status:'completed',result:{
   passages:[{original:'BOOK-EXCERPT',privateNote:'PRIVATE-NOTE'}],bookId:'PRIVATE-ID',url:'PRIVATE-URL'
  }});
  trace.tool({name:'reader_list_reading_history',startedAt:Date.now(),status:'completed',result:{passages:[{original:'PRIVATE-HISTORY'}]}});
  trace.finish('completed',{input:'USER-QUESTION',output:'MODEL-ANSWER'});
  await Promise.all(pending);
  assert.equal(sent.length,1);
  for(const text of ['USER-QUESTION','MODEL-ANSWER','BOOK-EXCERPT'])assert.equal(sent[0].includes(text),allowed);
  assert.doesNotMatch(sent[0],/PRIVATE-|sk-lf/);
 }
});

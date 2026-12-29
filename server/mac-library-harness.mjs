import {createHash,randomBytes} from 'node:crypto';
import {Server} from '@modelcontextprotocol/sdk/server/index.js';
import {StreamableHTTPServerTransport} from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import {CallToolRequestSchema,ListToolsRequestSchema} from '@modelcontextprotocol/sdk/types.js';
import {createReadingAgentTools,reflectionCommand} from './reading-agent-tools.mjs';
import {requestsReadingPlanWrite} from './reading-plans.mjs';

const engines = new Set(['codex','pi','claude']);
const toolsForMac = new Set([
  'reader_recall_shelf','reader_recall_reflections','reader_save_reflection','reader_append_reflection','reader_list_books','reader_search','reader_get_outline','reader_read_chapter','reader_get_evidence','reader_cite',
  'reader_search_study_questions','reader_list_reading_plans','reader_get_reading_plan','reader_save_study_packet'
]);
const savedPlanTool = 'reader_save_study_packet';
const digest = text => createHash('sha256').update(text).digest('hex');
const fail = (status,message) => Object.assign(new Error(message),{status});
const toolError = (code,message) => ({error:{code,message}});
const maxLifetime = 5*60_000;

export const macHarnessPath = '/api/library/mac-harness';
export const macHarnessToolsPath = macHarnessPath+'/mcp';
const idPattern = '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}';
const validID = new RegExp('^'+idPattern+'$');
export const macHarnessFinishRoute = new RegExp('^'+macHarnessPath+'/('+idPattern+')/finish$');

export function createMacLibraryHarness({library,readingPlans,privacy,auth,clock=Date.now}){
  const byTurn = new Map(), byToken = new Map();
  const key = (user,id) => user.id+'/'+id;
  const planID = id => 'mac-'+id;

  function close(run){
    run.controller.abort();
    clearTimeout(run.timer);
    if(byTurn.get(run.key)===run)byTurn.delete(run.key);
    byToken.delete(run.tokenDigest);
  }

  async function findPlan(user,id){
    try{
      const plan = await readingPlans.get(user,planID(id));
      return plan.origin==='agent'?plan.id:null;
    }catch(error){
      if(error.status!==404)throw error;
      return null;
    }
  }

  async function open(user,session,input){
    if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).some(k=>!['id','engine','text','timeZone'].includes(k))||
      typeof input.id!=='string'||!validID.test(input.id)||!engines.has(input.engine)||typeof input.text!=='string'||
      !input.text.trim()||!input.text.isWellFormed()||input.text.length>2400||
      (input.timeZone!==undefined&&(typeof input.timeZone!=='string'||input.timeZone.length>80)))throw fail(400,'书房对话请求无效');
    await privacy.assert(user,'readingAI');
    const readingState = await privacy.view(user);
    const mayWrite = requestsReadingPlanWrite(input.text);
    if(mayWrite){
      const planId = await findPlan(user,input.id);
      if(planId)return {id:input.id,planId};
    }

    const turnKey = key(user,input.id), inputs = digest(JSON.stringify([input.engine,input.text,input.timeZone??null]));
    const existing = byTurn.get(turnKey);
    if(existing){
      if(existing.closing||existing.inputs!==inputs||existing.session!==session)throw fail(409,'这条书房对话正在运行');
      return existing.admission;
    }
    if(byTurn.size>=128||[...byTurn.values()].filter(run=>run.ownerID===user.id).length>=3)
      throw fail(429,'书房里有其他对话正在运行，请稍后重试');

    const controller = new AbortController(), bearer = randomBytes(32).toString('base64url');
    const expiresAt = clock()+maxLifetime;
    const run = {key:turnKey,ownerID:user.id,session,inputs,controller,expiresAt,mayWrite,tokenDigest:digest(bearer),
      admission:{id:input.id,token:bearer,expiresAt},activity:[],pending:Promise.resolve(),calls:0};
    const authorize = async()=>{
      if(controller.signal.aborted||clock()>=expiresAt||(await auth.userFor(session))?.id!==user.id)
        throw fail(401,'书房工具授权已结束');
      await privacy.assert(user,'readingAI');
      if(controller.signal.aborted||clock()>=expiresAt)throw fail(401,'书房工具授权已结束');
    };
    const authorizeRecords = async()=>{
      await authorize();
      const state = await privacy.view(user);
      return state.readingRecords===true&&!state.deletion;
    };
    run.authorize = authorize;
    run.tools = createReadingAgentTools({
      library,user,scope:'library',readOnly:true,preferenceAccess:false,searchWeb:null,
      reflectionAccess:reflectionCommand(input.text,input.id),readingRecordAccess:readingState.readingRecords===true,authorizeReadingRecords:authorizeRecords,readingRecordTimeZone:input.timeZone,
      readingRecordNow:clock(),signal:controller.signal,allowPlanWrites:mayWrite,
      readingPlans:{list:readingPlans.list,get:readingPlans.get,async create(owner,plan){
        const authorizeSave = async()=>{
          await authorize();
          if(plan.references?.some(ref=>ref.kind==='question')&&!await authorizeRecords())throw fail(403,'阅读记录查阅已关闭');
        };
        await authorizeSave();
        return readingPlans.create(owner,{...plan,id:planID(input.id)},{origin:'agent',authorize:authorizeSave});
      }},
      onActivity:async event=>{
        if(event.status==='completed'&&event.recordSource)run.activity.push(event);
      }
    });
    run.definitions = run.tools.definitions.filter(tool=>toolsForMac.has(tool.name));
    run.timer = setTimeout(()=>close(run),maxLifetime);
    run.timer.unref?.();
    byTurn.set(turnKey,run);
    byToken.set(run.tokenDigest,run);
    return run.admission;
  }

  async function finish(user,session,id,{completed=false}={}){
    const turnKey = key(user,id);
    const run = byTurn.get(turnKey);
    if(run&&run.session!==session)throw fail(409,'这条书房对话属于另一个登录会话');
    let sourceRefs = [], activity = [], verificationFailed = false;
    if(run){
      // Disable new MCP requests before closing or verifying the result.
      byToken.delete(run.tokenDigest);
      run.closing = true;
      if(!completed)run.controller.abort();
      try{
        await run.pending;
        if(completed){
          await run.authorize();
          await run.tools.verify();
          sourceRefs = run.tools.sources();
          activity = run.activity;
        }
      }catch{
        verificationFailed = completed;
      }finally{close(run);}
    }else{
      verificationFailed = completed;
    }
    return {id,planId:await findPlan(user,id),sourceRefs,activity,verificationFailed,planRequested:run?.mayWrite===true};
  }

  async function handleTools({req,res,read,send}){
    res.setHeader('Cache-Control','private, no-store');
    // A CLI supplies the bearer directly. Browser-origin requests cannot use this endpoint.
    if(req.headers.origin)throw fail(403,'请求来源未授权');
    const bearer = req.headers.authorization?.match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1];
    const run = bearer&&byToken.get(digest(bearer));
    if(!run){
      res.setHeader('WWW-Authenticate','Bearer realm="Leafhour Mac", error="invalid_token"');
      throw fail(401,'书房工具授权已结束');
    }
    await run.authorize();
    if(req.method!=='POST'){
      res.setHeader('Allow','POST');
      send(405,{error:'Use POST for this MCP endpoint.'});
      return;
    }
    const input = await read();
    if(!input||typeof input!=='object'||Array.isArray(input))throw fail(400,'需要一条 MCP 请求');
    const server = new Server({name:'leafhour-library',version:'1.0.0'},{capabilities:{tools:{}}});
    server.setRequestHandler(ListToolsRequestSchema,async()=>({
      tools:run.definitions.map(({name,description,parameters})=>({name,description,inputSchema:parameters,
        annotations:{readOnlyHint:![savedPlanTool,'reader_save_reflection','reader_append_reflection'].includes(name),destructiveHint:false,idempotentHint:true,openWorldHint:false}}))
    }));
    server.setRequestHandler(CallToolRequestSchema,async request=>{
      const {name,arguments:args} = request.params;
      let result;
      if(run.closing){
        result = toolError('SCOPE_DENIED','这轮书房对话已结束');
      }else if(!run.definitions.some(tool=>tool.name===name)){
        result = toolError('SCOPE_DENIED','这项工具未在本轮授权');
      }else if(run.calls>=24){
        result = toolError('RUN_LIMIT','本轮已达到工具调用上限');
      }else{
        run.calls++;
        const execute = run.pending.then(async()=>{
          await run.authorize();
          const value = await run.tools.execute(name,args??{});
          await run.authorize();
          return value;
        });
        run.pending = execute.catch(()=>{});
        try{result = await execute;}catch{result = toolError('UNAVAILABLE','书房工具暂时不可用');}
      }
      return {content:[{type:'text',text:JSON.stringify(result)}],isError:!!result.error};
    });
    const transport = new StreamableHTTPServerTransport({sessionIdGenerator:undefined,enableJsonResponse:true});
    const disconnect = ()=>{void server.close().catch(()=>{});};
    res.once('close',disconnect);
    try{
      await server.connect(transport);
      await transport.handleRequest(req,res,input);
    }catch(error){
      res.removeListener('close',disconnect);
      await server.close();
      throw error;
    }
  }

  return {open,finish,handleTools};
}

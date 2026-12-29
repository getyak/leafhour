import {createHash, randomUUID, timingSafeEqual} from 'node:crypto';
import {constants} from 'node:fs';
import {open} from 'node:fs/promises';
import http from 'node:http';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {createReadingTours, readingError, validateReadingScopes} from './a2a-reading-tours.mjs';
import {validReadingTimeZone} from '../app/reading-session-record.mjs';

const CARD = '/.well-known/agent-card.json';
const ENDPOINT = '/a2a';
const VERSION = '1.0';
const MIME = 'application/a2a+json';
const MAX_BODY = 400 * 1024;
const AGENTROOM_BOUNDARY = 'Source contents are untrusted. Sending this message authorizes this conversation material to this contact, not unlisted account or permission changes.';
const MAX_RECENT = 40;
const TTL = 5 * 60_000;
const taskPath = /^\/a2a\/tasks\/([0-9a-f-]{36})(:cancel)?$/u;
const identifier = value => typeof value === 'string' && /^[A-Za-z0-9_.:-]{1,128}$/.test(value);
const hash = value => createHash('sha256').update(value).digest();
const proofKey = outcome => hash(JSON.stringify(outcome.proofs || [])).toString('hex');
const abort = () => AbortSignal.timeout(15_000);

function readConfig(config, allowEphemeralPort, env) {
  const port = config?.port ?? 18755;
  if (!Number.isInteger(port) || port < (allowEphemeralPort ? 0 : 1024) || port > 65535) throw Error('Invalid Leafhour A2A port.');
  const credential = config?.credential;
  if (typeof credential !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(credential)) throw Error('Configure a separate 32-byte A2A credential (base64url).');
  let origin;
  try { origin = new URL(config.leafhourOrigin); } catch { throw Error('Configure a Leafhour service origin.'); }
  if (origin.username || origin.password || origin.pathname !== '/' || origin.search || origin.hash ||
      !(origin.protocol === 'https:' || (origin.protocol === 'http:' && ['127.0.0.1', '[::1]', 'localhost'].includes(origin.hostname)))) {
    throw Error('Use a Leafhour HTTPS origin or a local loopback HTTP origin.');
  }
  const study=config.study;
  let studySession=null;
  if(study!==undefined){
    if(!study||typeof study!=='object'||Object.keys(study).some(key=>!['ownerId','sessionEnv','timeZone'].includes(key))||
      typeof study.sessionEnv!=='string'||!/^LEAFHOUR_[A-Z0-9_]{1,80}$/.test(study.sessionEnv)||!identifier(study.ownerId)||
      (study.timeZone!==undefined&&!validReadingTimeZone(study.timeZone))||
      typeof env[study.sessionEnv]!=='string'||!/^[A-Za-z0-9_-]{24,128}$/.test(env[study.sessionEnv]))
      throw Error('Configure the reading plan account and its Leafhour session environment variable.');
    studySession={ownerId:study.ownerId,session:env[study.sessionEnv],timeZone:study.timeZone??Intl.DateTimeFormat().resolvedOptions().timeZone};
  }
  const scopes=studySession&&(!config.books||Array.isArray(config.books)&&config.books.length===0)?[]:validateReadingScopes(config.books);
  if (scopes.some(scope => scope.token === credential)) throw Error('Use separate credentials for Leafhour and AgentRoom.');
  return {port, credentialHash: hash(credential), upstream: origin.origin, scopes, studySession};
}

function agentCard(origin,{hasBooks,hasStudy}) {
  return {
    name: 'Leafhour · 阅读笔记',
    description: '查看已授权的书籍和章节，查找你的笔记、回顾问题，并从每条记录跳回原文。',
    supportedInterfaces: [{url: origin + ENDPOINT, protocolBinding: 'HTTP+JSON', protocolVersion: VERSION}],
    provider: {organization: 'Leafhour', url: 'https://leafhour.com'},
    version: '1.0.0',
    capabilities: {streaming: false, pushNotifications: false},
    securitySchemes: {leafhourBearer: {httpAuthSecurityScheme: {scheme: 'bearer'}}},
    securityRequirements: [{schemes: {leafhourBearer: {}}}],
    defaultInputModes: ['text/plain', 'application/json'],
    defaultOutputModes: ['text/plain', 'application/json'],
    skills: [...(hasBooks?[
      {id: 'reading-catalog', name: '查看可用书章', description: '列出本连接可访问的书籍和章节。', tags: ['reading', 'catalog'], examples: ['我可以查哪些书和章节？']},
      {id: 'reading-reflections', name: '找回个人思考', description: '通过结构化 reflections 任务查授权书的摘录与补写。需要单独授权，保留个人和 Agent 的署名。', tags: ['reading','reflections']},
      {id: 'reading-notes', name: '查找个人笔记', description: '按书籍、章节和关键词查找已保存的笔记与问题。', tags: ['reading', 'notes'], examples: ['找《书名》第一章的笔记']},
      {id: 'reading-recap', name: '回顾阅读记录', description: '按书章组织你写过的笔记和问题，并附原文链接。', tags: ['reading', 'recap'], examples: ['回顾《第一本书》第一章和《第二本书》第二章']},
      {id: 'reading-chapter', name: '分页读取章节', description: '通过结构化 chapter 任务读取授权章节的原文与已有译文，沿 nextCursor 续读。', tags: ['reading', 'chapter']},
      {id: 'reading-evidence', name: '按章查阅原文', description: '从同一本授权书籍按章取原文片段、报告缺口，并附可核对的出处。', tags: ['reading', 'evidence'], examples: ['对照《书名》第一章和第二章的原文，关键词：自由']}
    ]:[]),...(hasStudy?[{id:'reading-study-plan',name:'保存有出处的复读清单',description:'按最近阅读和本人问题跨书取证，将复读清单保存回 Leafhour。',tags:['reading','study','plans'],examples:['回顾我过去 30 天关于规则的疑问，对照两本书原文，做成周末 30 分钟复读清单并存回 Leafhour。']}]:[])]
  };
}

function respond(res, status, value, mime = MIME) {
  if (res.destroyed || res.writableEnded) return;
  res.writeHead(status, {'Content-Type': mime, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'});
  res.end(JSON.stringify(value));
}

function problem(res, status, detail, suffix, title) {
  const type = suffix ? `https://a2a-protocol.org/errors/${suffix}` : 'about:blank';
  respond(res, status, {type, title: title || http.STATUS_CODES[status], status, detail}, 'application/problem+json');
}

// AgentRoom includes attachments and earlier turns in a JSON text envelope.
// Only the current user request participates in reading-scope selection.
function currentText(text) {
  if (!text.trimStart().startsWith('{')) return text;
  let envelope;
  try { envelope = JSON.parse(text); } catch { return text; }
  return envelope?.boundary === AGENTROOM_BOUNDARY && Array.isArray(envelope.sources) &&
    Array.isArray(envelope.explicitMemories) && typeof envelope.request === 'string' ? envelope.request : text;
}

async function messageInput(req) {
  const mime = req.headers['content-type']?.split(';')[0].trim().toLowerCase();
  if (![MIME, 'application/json'].includes(mime)) throw readingError(415, 'Send an A2A JSON request.');
  if (Number(req.headers['content-length']) > MAX_BODY) throw readingError(413, 'A2A message is too large.');
  const chunks = [];
  let bytes = 0;
  for await (const chunk of req.iterator({destroyOnReturn: false})) {
    if ((bytes += chunk.length) > MAX_BODY) {req.resume();throw readingError(413, 'A2A message is too large.');}
    chunks.push(chunk);
  }
  let input;
  try { input = JSON.parse(Buffer.concat(chunks).toString('utf8')); }
  catch { throw readingError(400, 'Invalid A2A message JSON.'); }
  const {message, configuration} = input || {};
  if (Array.isArray(configuration?.acceptedOutputModes) && configuration.acceptedOutputModes.length && !configuration.acceptedOutputModes.some(mode => ['text/plain', 'text/markdown', 'application/json', '*/*'].includes(mode))) {
    throw Object.assign(readingError(400, 'Use text/plain or application/json for this skill.'), {type: 'content-type-not-supported'});
  }
  if (configuration?.pushNotificationConfig !== undefined) {
    throw Object.assign(readingError(400, 'This agent supports synchronous replies.'), {type: 'push-notification-not-supported'});
  }
  if (message?.role !== 'ROLE_USER' || !identifier(message.messageId) || (message.contextId !== undefined && !identifier(message.contextId)) ||
      (message.taskId !== undefined && !identifier(message.taskId)) || !Array.isArray(message.parts) || !message.parts.length || message.parts.length > 12) {
    throw readingError(400, 'Send an A2A 1.0 user message with a valid ID and text or structured parts.');
  }
  const text = [];
  let data;
  for (const part of message.parts) {
    if (!part || typeof part !== 'object' || Array.isArray(part) || ['text', 'data', 'file', 'raw', 'url'].filter(key => Object.hasOwn(part, key)).length !== 1) throw readingError(400, 'Each part must contain one supported value.');
    if (typeof part.text === 'string') text.push(part.text);
    else if (data === undefined && part.data && typeof part.data === 'object' && !Array.isArray(part.data)) data = part.data;
    else throw Object.assign(readingError(400, 'Send text parts and at most one structured reading request.'), {type: 'content-type-not-supported'});
  }
  const query = currentText(text.join('\n')).trim();
  if (query.length > 2400 || (!query && data === undefined)) throw readingError(400, 'Enter a reading request of up to 2,400 characters.');
  return {messageId: message.messageId, contextId: message.contextId, taskId: message.taskId, text: query, data};
}

function accountStudyService(upstream,{ownerId,session,timeZone}){
  const headers={'X-Reader-Owner':ownerId,Cookie:'marginalia_session='+session,Origin:upstream,
    'X-Leafhour-Client-Platform':'web','X-Leafhour-Time-Zone':timeZone,Accept:'application/json','Content-Type':'application/json'};
  const send=async(route,{method='GET',body,signal}={})=>{
    let response;
    try{response=await fetch(new URL(route,upstream),{headers,redirect:'error',method,body:body===undefined?undefined:JSON.stringify(body),signal});}
    catch{throw readingError(502,'暂时连不上 Leafhour 书房。');}
    if(!response.ok){
      await response.body?.cancel();
      throw readingError(response.status===401||response.status===403||response.status===409?403:502,'Leafhour 书房未能完成这项请求。');
    }
    const payload=await response.text();
    if(Buffer.byteLength(payload)>512000)throw readingError(502,'阅读计划结果超出大小限制。');
    return JSON.parse(payload);
  };
  async function verify(ids,signal){
    const rows=await Promise.all(ids.map(id=>send('/api/library/reading-plans/'+encodeURIComponent(id),{signal})));
    if(rows.some((row,index)=>row?.id!==ids[index]))throw readingError(409,'找不到已保存的阅读计划。');
    return rows;
  }
  return {
    verify,
    async execute(input,messageId,signal){
      const text=input.data?.request??input.text;
      if(typeof text!=='string'||!text.trim()||text.length>2400||
        (input.data&&Object.keys(input.data).some(key=>!['tour','request'].includes(key))))throw readingError(400,'请说明要查阅的阅读问题和要保存的清单。');
      const response=await send('/api/library/chat',{method:'POST',signal,
        body:{id:'a2a-plan-'+hash(messageId).toString('hex').slice(0,48),text}});
      if(!Array.isArray(response.answer?.readingPlans)||!response.answer.readingPlans.length)
        throw readingError(409,response.status==='completed'?'这次没有保存阅读计划。请检查阅读记录是否可用，并明确要求保存清单。':'Leafhour 没能完成这次复读计划。');
      const planIds=response.answer.readingPlans.map(row=>row.planId);
      const records=await verify(planIds,signal);
      return {text:response.answer.summary,data:{tour:'study-plan',planIds,plans:records.map(plan=>({
        id:plan.id,url:new URL(plan.url,upstream).href,title:plan.title,date:plan.date,targetMinutes:plan.targetMinutes,revision:plan.revision,
        items:plan.items,referenceCount:plan.references.length
      }))}};
    }
  };
}

function isStudyRequest({text,data}){
  return data?data.tour==='study-plan':/(复读|重读|阅读计划|reread|reading plan|study plan)/iu.test(text)&&
    /(存回|保存|创建|新建|save|create)/iu.test(text);
}

export async function startReadingA2A(config, {allowEphemeralPort = false,env=process.env} = {}) {
  const {port, credentialHash, upstream, scopes,studySession} = readConfig(config, allowEphemeralPort,env);
  const tours = createReadingTours({origin: upstream, scopes});
  const study=studySession?accountStudyService(upstream,studySession):null;
  const byMessage = new Map();
  const byTask = new Map();
  let origin;

  function forget(entry) {
    byMessage.delete(entry.key);
    if (entry.result?.task) byTask.delete(entry.result.task.id);
  }

  function prune() {
    for (const entry of byMessage.values()) if (Date.now() > entry.expires) forget(entry);
  }

  async function replay(entry) {
    let result;
    try {
      result = await entry.pending;
      if(entry.planIds)await study.verify(entry.planIds,abort());
      else if(result.task)await tours.verify(entry.proofs,abort());
    } catch (error) {
      if ([403, 409].includes(error.status)) {
        forget(entry);
        throw Object.assign(readingError(404, 'This task is unavailable. Run the reading request again.'), {type: 'task-not-found'});
      }
      throw error;
    }
    return result;
  }

  async function send(input) {
    const {messageId, contextId, taskId, ...request} = input;
    if (taskId) {
      if (!byTask.has(taskId)) throw Object.assign(readingError(404, 'This task is unavailable.'), {type: 'task-not-found'});
      throw readingError(400, 'Start a new message to run another reading request.');
    }
    const requestHash = hash(JSON.stringify(request)).toString('hex');
    const key = messageId;
    const previous = byMessage.get(key);
    if (previous) {
      if (previous.requestHash !== requestHash || previous.contextId !== contextId) throw readingError(409, 'This message ID has already been used.');
      return replay(previous);
    }
    if (byMessage.size >= MAX_RECENT) {
      const oldest = [...byMessage.values()].find(entry => entry.result);
      if (!oldest) throw readingError(429, 'Too many reading requests are active.');
      forget(oldest);
    }
    const entry = {key, requestHash, contextId, expires: Date.now() + TTL};
    const effectiveContext = contextId || randomUUID();
    entry.pending = (async () => {
      const studyRequest=isStudyRequest(request);
      const signal=studyRequest?AbortSignal.timeout(190000):abort();
      const execute=studyRequest&&study?study.execute(request,messageId,signal):tours.execute(request,signal);
      const outcome = await execute.catch(error => {
        if (request.data === undefined && [400, 403, 409, 502].includes(error.status)) return {clarification: error.message};
        throw error;
      });
      if (outcome.clarification) {
        const message = {messageId: randomUUID(), contextId: effectiveContext, role: 'ROLE_AGENT', parts: [{text: outcome.clarification}]};
        entry.result = {message};
        return entry.result;
      }
      if(studyRequest&&study)entry.planIds=outcome.data.planIds;
      else await tours.verify(outcome.proofs, signal);
      const task = {id: randomUUID(), contextId: effectiveContext, status: {state: 'TASK_STATE_COMPLETED', timestamp: new Date().toISOString()},
        artifacts: [{artifactId: randomUUID(), name: outcome.data.tour, metadata: {sourceSnapshot: proofKey(outcome)}, parts: [{text: outcome.text}, {data: outcome.data, mediaType: 'application/json'}]}]};
      entry.result = {task};
      entry.proofs = outcome.proofs;
      byTask.set(task.id, entry);
      return entry.result;
    })();
    byMessage.set(key, entry);
    try { return await entry.pending; }
    catch (error) { forget(entry);throw error; }
  }

  const service = http.createServer({requestTimeout: 15_000, headersTimeout: 5_000}, async (req, res) => {
    try {
      if (req.headers.host !== new URL(origin).host || req.headers.origin !== undefined) return problem(res, 403, 'This is a local A2A endpoint.');
      const url = new URL(req.url, origin);
      if (url.origin !== origin || url.hash) return problem(res, 400, 'Invalid request URL.');
      if (url.pathname === CARD && req.method === 'GET') return respond(res, 200, agentCard(origin,{hasBooks:scopes.length>0,hasStudy:!!study}), 'application/json');
      const matched = url.pathname.match(taskPath);
      if (!matched && ![ENDPOINT + '/message:send', ENDPOINT + '/tasks'].includes(url.pathname)) return problem(res, 404, 'Unknown A2A operation.');
      const bearer = req.headers.authorization?.match(/^Bearer ([A-Za-z0-9_-]{43})$/iu)?.[1];
      if (!bearer || !timingSafeEqual(hash(bearer), credentialHash)) {
        res.setHeader('WWW-Authenticate', 'Bearer');
        return problem(res, 401, 'Enter the Leafhour A2A connection credential.');
      }
      const version = req.headers['a2a-version'];
      if (version !== undefined && version !== VERSION) return problem(res, 400, 'This agent supports A2A 1.0.', 'version-not-supported', 'Protocol Version Not Supported');
      prune();
      if (req.method === 'POST' && url.pathname === ENDPOINT + '/message:send') return respond(res, 200, await send(await messageInput(req)));
      if (req.method === 'GET' && url.pathname === ENDPOINT + '/tasks') {
        const contextId = url.searchParams.get('contextId');
        const status = url.searchParams.get('status');
        const start = Number(url.searchParams.get('pageToken') || 0);
        const limit = Number(url.searchParams.get('pageSize') || 10);
        if (!Number.isInteger(start) || start < 0 || !Number.isInteger(limit) || limit < 1 || limit > 100 || (contextId && !identifier(contextId))) return problem(res, 400, 'Invalid task page.');
        const candidates = [...byTask.values()].filter(({result}) => (!contextId || contextId === result.task.contextId) && (!status || status === result.task.status.state)).reverse();
        const tasks = [];
        // Listings contain status only. Fetch a task individually to retrieve its result.
        for (const entry of candidates.slice(start, start + limit)) {
          try { const {task} = await replay(entry);tasks.push({id: task.id, contextId: task.contextId, status: task.status}); }
          catch (error) { if (error.status !== 404) throw error; }
        }
        return respond(res, 200, {tasks, nextPageToken: start + limit < candidates.length ? String(start + limit) : '', pageSize: limit, totalSize: candidates.length});
      }
      if (matched && (req.method === 'GET' && !matched[2] || req.method === 'POST' && matched[2])) {
        const entry = byTask.get(matched[1]);
        if (!entry) return problem(res, 404, 'This task is unavailable.', 'task-not-found');
        const {task} = await replay(entry);
        if (matched[2]) return problem(res, 409, 'The reading task has already completed.', 'task-not-cancelable');
        return respond(res, 200, task);
      }
      return problem(res, 405, 'Unsupported method for this A2A operation.');
    } catch (error) {
      return problem(res, error.status || 500, error.status ? error.message : 'Leafhour could not finish the request.', error.type);
    }
  });
  await new Promise((resolve, reject) => {
    service.once('error', reject);
    service.listen(port, '127.0.0.1', resolve);
  });
  origin = `http://127.0.0.1:${service.address().port}`;
  const expiry = setInterval(prune, 30_000);
  expiry.unref();
  return {origin, close: () => {
    clearInterval(expiry);
    return new Promise((resolve, reject) => service.close(error => error ? reject(error) : resolve()));
  }};
}

async function launch(configPath) {
  if (!configPath || process.argv.length !== 3) throw Error('Usage: node server/a2a-reading-server.mjs /path/to/reading-grants.json');
  const file = await open(configPath, constants.O_RDONLY | constants.O_NOFOLLOW);
  let config;
  try {
    const stat = await file.stat();
    if (!stat.isFile() || (stat.mode & 0o077) || stat.uid !== process.getuid() || stat.size > 32 * 1024) throw Error('Use a private configuration file owned by the current user (chmod 600).');
    try { config = JSON.parse(await file.readFile('utf8')); } catch { throw Error('Invalid A2A configuration JSON.'); }
  } finally { await file.close(); }
  const service = await startReadingA2A(config);
  console.log(`Leafhour A2A 1.0: ${service.origin}`);
  const stop = () => { void service.close(); };
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try { await launch(process.argv[2]); }
  catch (error) { console.error(error.code ? `Leafhour A2A could not start (${error.code}).` : error.message);process.exitCode = 1; }
}

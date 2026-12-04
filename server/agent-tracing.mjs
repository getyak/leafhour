import {randomBytes} from 'node:crypto';
import {observabilityEnvironment} from './observability.mjs';

const hosts = new Set(['https://cloud.langfuse.com','https://us.cloud.langfuse.com','https://jp.cloud.langfuse.com','https://hipaa.cloud.langfuse.com']);
const uuid = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
const toolName = /^[a-z][a-z0-9_]{0,63}$/;
const spansPerTrace = 40;
let pending = 0;

export const agentTraceDelivery = Symbol('agentTraceDelivery');

export function langfuseConfig(env) {
  const host = env.LANGFUSE_BASE_URL || 'https://cloud.langfuse.com';
  if (!hosts.has(host) || !/^pk-lf-[a-z0-9-]+$/i.test(env.LANGFUSE_PUBLIC_KEY || '') ||
      !/^sk-lf-[a-z0-9-]+$/i.test(env.LANGFUSE_SECRET_KEY || '')) return null;
  const release = [env.LEAFHOUR_SOURCE_COMMIT,env.VERCEL_GIT_COMMIT_SHA,env.SOURCE_VERSION]
    .find(value => /^[a-f0-9]{40}$/i.test(value || ''));
  return {
    url: host + '/api/public/otel/v1/traces',
    authorization: 'Basic ' + Buffer.from(env.LANGFUSE_PUBLIC_KEY + ':' + env.LANGFUSE_SECRET_KEY).toString('base64'),
    release,
    environment: observabilityEnvironment(env)
  };
}

const nanos = value => String(BigInt(Math.trunc(value)) * 1000000n);
const asAttributes = fields => Object.entries(fields).filter(([,value]) => value !== undefined)
  .map(([key,stringValue]) => ({key,value:{stringValue}}));
const usageDetails = usage => {
  const known = key => Number.isSafeInteger(usage?.[key]) && usage[key] >= 0;
  const details = {};
  if (known('inputTokens')) details.input = usage.inputTokens + (known('cacheReadTokens') ? usage.cacheReadTokens : 0);
  if (known('outputTokens')) details.output = usage.outputTokens;
  if (known('cacheReadTokens')) details.cache_read_input_tokens = usage.cacheReadTokens;
  if (known('cacheWriteTokens')) details.cache_write_input_tokens = usage.cacheWriteTokens;
  return Object.keys(details).length ? JSON.stringify(details) : undefined;
};

const boundedText = value => typeof value === 'string' && value.length
  ? value.slice(0,12000).toWellFormed()
  : undefined;

function toolContent(name,result) {
  if (!['reader_get_context','reader_read_chapter'].includes(name) || !Array.isArray(result?.passages)) return;
  const excerpts=result.passages.slice(0,20).map(passage=>boundedText(passage?.original)).filter(Boolean);
  return boundedText(excerpts.join('\n\n'));
}

export function createAgentTraceExporter({env, fetcher = globalThis.fetch, schedule = () => {}}) {
  const config = langfuseConfig(env);
  if (!config) return null;
  return ({operationId, model, startedAt = Date.now(), name = 'reading-agent', content}) => {
    const traceId = randomBytes(16).toString('hex');
    const rootId = randomBytes(8).toString('hex');
    const children = [];
    let dropped = 0;
    let closed = false;
    const shared = {
      'langfuse.environment': config.environment,
      'langfuse.release': config.release,
      'langfuse.trace.name': name,
      'langfuse.trace.metadata.operation_id': uuid.test(operationId || '') ? operationId : undefined
    };
    const add = child => {
      if (closed) return;
      if (children.length < spansPerTrace) children.push(child);
      else dropped++;
    };
    const span = ({id, parent, type, name, status, start, end, details, attributes, output}, actor) => ({
      traceId,
      spanId: id,
      ...(parent ? {parentSpanId:parent} : {}),
      name,
      kind: 1,
      startTimeUnixNano: nanos(start),
      endTimeUnixNano: nanos(Math.max(start,end)),
      status: {code: status === 'completed' ? 1 : status === 'failed' ? 2 : 0},
      attributes: asAttributes({
        ...shared,
        ...attributes,
        'langfuse.user.id': actor,
        'langfuse.observation.output': actor ? output : undefined,
        'langfuse.observation.type': type,
        'langfuse.observation.level': status === 'failed' ? 'ERROR' : undefined,
        'langfuse.observation.status_message': status,
        ...details
      })
    });
    return {
      model({provider, model: callModel, status, usage, costMicrousd, startedAt: begun, finishedAt}) {
        const start = Date.parse(begun), end = Date.parse(finishedAt);
        if (!Number.isFinite(start) || !Number.isFinite(end)) return;
        add({type:'generation',name:provider === 'deepseek' ? 'deepseek.call' : 'model.call',start,end,status,details:{
          'langfuse.observation.model.name': callModel === model ? model : undefined,
          'langfuse.observation.usage_details': usageDetails(usage),
          'langfuse.observation.cost_details': Number.isSafeInteger(costMicrousd)&&costMicrousd>=0 ? JSON.stringify({total:costMicrousd/1e6}) : undefined
        }});
      },
      tool({name, startedAt: start, status, result}) {
        if (toolName.test(name)) add({type:'tool',name,status,start,end:Date.now(),output:content?.()&&status==='completed'?toolContent(name,result):undefined});
      },
      finish(status,{input,delivery}={}) {
        if (closed) return;
        closed = true;
        if (pending >= 6) return;
        pending++;
        const consent = content?.();
        const capturedInput = consent ? boundedText(input) : undefined;
        const work = Promise.resolve().then(async () => {
          const delivered = status==='completed'&&delivery ? await delivery : undefined;
          const outcome = delivered?.status ?? status;
          const doneAt = Date.now();
          let actor;
          try {
            if(delivered?.status==='completed'&&/^[a-f0-9]{64}$/.test(consent?.actor||'')&&await consent.permit()===true)actor=consent.actor;
          } catch {}
          const root = span({id:rootId,type:'agent',name,status:outcome,start:startedAt,end:doneAt,output:actor?boundedText(delivered.output):undefined,details:{
            'langfuse.observation.input': actor ? capturedInput : undefined,
            'langfuse.observation.metadata.dropped_children': dropped ? String(dropped) : undefined
          }},actor);
          const entries = children.map(child => span({...child,id:randomBytes(8).toString('hex'),parent:rootId},actor));
          const response = await fetcher(config.url,{
            method:'POST',
            redirect:'error',
            headers:{
              Authorization:config.authorization,
              'Content-Type':'application/json',
              'x-langfuse-ingestion-version':'4'
            },
            signal:AbortSignal.timeout(2500),
            body:JSON.stringify({resourceSpans:[{
              resource:{attributes:asAttributes({'service.name':'leafhour-agent','service.version':config.release})},
              scopeSpans:[{scope:{name:'leafhour.agent'},spans:[root,...entries]}]
            }]})
          });
          await response.body?.cancel();
        }).catch(() => {}).finally(() => {pending--;});
        try {schedule(work);} catch {}
      }
    };
  };
}

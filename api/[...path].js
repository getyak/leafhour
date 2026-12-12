import {privacyErrorDetails} from '../server/account-privacy.mjs';
import {billingErrorDetails} from '../server/billing-routes.mjs';
import {authMessageId} from '../app/auth-errors.mjs';
import {audioFailureCode} from '../app/audio-errors.mjs';
import {gzipSync} from 'node:zlib';
import {waitUntil} from '@vercel/functions';
import {configurationSummary} from '../server/model-config.mjs';
import {createPortal} from '../server/portal.mjs';
import {createObservability} from '../server/observability.mjs';
import {createHostedStore} from '../deploy/hosted-store.mjs';
import {createHostedAuth} from '../deploy/hosted-auth.mjs';

export function routeOf(req){
  const value=req.query?.path;
  if(Array.isArray(value))return '/api/'+value.join('/');
  if(value)return '/api/'+value;
  const pathname=new URL(req.url||'/','https://reader.invalid').pathname;
  return pathname.startsWith('/api/')?pathname:'/api/'+pathname.replace(/^\/+/, '');
}
const json=(res,status,body,encoding)=>{let payload=Buffer.from(JSON.stringify(body));res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('Cache-Control','private, no-store');const gzipAllowed=encoding===undefined?payload.length>1000000:String(encoding).split(',').some(part=>{const [name,...parameters]=part.trim().split(';');return name.trim().toLowerCase()==='gzip'&&!parameters.some(p=>/^\s*q\s*=\s*0(?:\.0*)?\s*$/i.test(p));});res.setHeader('Vary','Accept-Encoding');if(payload.length>4096&&gzipAllowed){payload=gzipSync(payload);res.setHeader('Content-Encoding','gzip');}if(payload.length>4000000){status=413;payload=Buffer.from(JSON.stringify({error:'内容超过云端传输限制，请分章节导出。原有资料仍保留。'}));res.removeHeader?.('Content-Encoding');}res.statusCode=status;res.end(payload);};
export function createHostedHandler({portalFactory=createPortal,storeFactory=createHostedStore,authFactory=createHostedAuth,background=waitUntil,observabilityFactory=createObservability,env=process.env}={}){
let portalPromise;
const systemObservability=observabilityFactory({dataDir:'hosted',env,schedule:background});
return async function handler(req,res){
  const sendJson=(status,body)=>json(res,status,body,req.headers?.['accept-encoding']);
  res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');
  let enteredPortal=false;
  try{
    const route=routeOf(req);
    // Legacy single-owner APIs never read the private archive on this public surface.
    if(route!=='/api/internal/ingestion/wake'&&!/^\/api\/(shelf-projects(?:\/|$)|public-excerpts(?:\/|$)|billing\/|admin\/billing\/summary$|mcp(?:\/|$)|people(?:\/|$)|auth\/|library(?:\/|$)|account\/(?:privacy|deletion|profile|settings\/export|export(?:\/manifest)?|mcp-server|article-import-grants|mcp-connectors(?:\/[a-f0-9-]{36}\/(?:tools|call|remove))?|reading-preferences|book-audio-preferences|preference-memory|ui-preferences|observability(?:\/events)?)$|book-gifts\/|agent\/)/.test(route))return sendJson(404,{error:'请从书房选择一本书再开始阅读'});
    const origin=env.READER_PUBLIC_ORIGIN;
    if(!origin?.startsWith('https://'))throw Object.assign(new Error('线上书房地址尚未配置'),{status:503});
    if(!portalPromise){console.info(configurationSummary({env,speechSupported:true}));const store=storeFactory({env}),additionalWebOrigins=(env.READER_ADDITIONAL_WEB_ORIGINS||'').split(',').map(value=>value.trim()).filter(Boolean);portalPromise=portalFactory({dataDir:'hosted',publicOrigin:origin,additionalWebOrigins,allowLocal:false,dataStore:store,authService:authFactory({store,env}),hostedMcp:true,schedule:background,env}).catch(e=>{portalPromise=null;throw e;});}
    const portal=await portalPromise,url=new URL(req.url,origin);url.pathname=route;
    // Vercel already consumed this framework route field; domain query keys stay strict.
    if(req.query?.path)url.searchParams.delete('path');
    enteredPortal=true;
    const handled=await portal.handle({req,res,url,send:(status,body)=>sendJson(status,body)});
    if(!handled)sendJson(404,{error:'找不到这个操作'});
  }catch(error){if(!enteredPortal){try{background(Promise.resolve(systemObservability.reportSystemError(error)).catch(()=>false));}catch{}}const retryAfter=Number.isInteger(error.retryAfter)&&error.retryAfter>0?Math.min(3600,error.retryAfter):null;if(retryAfter)res.setHeader('Retry-After',String(retryAfter));sendJson(error.status||500,{error:error.status?error.message:'服务暂时无法完成操作，请重试',...billingErrorDetails(error),...privacyErrorDetails(error),...(retryAfter?{retryAfter}:{}),...(error.status&&authMessageId(error.messageId)?{messageId:error.messageId}:{}),...(audioFailureCode(error.status,error.code)?{code:error.code}:{})});}
}
}
export default createHostedHandler();

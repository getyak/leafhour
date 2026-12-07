// Long-running host for the existing production domain composition. The
// experimental split executor remains an independent, opt-in deployment.
import http from 'node:http';
import path from 'node:path';
import {readFile,mkdir} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import {createPortal} from '../../server/portal.mjs';
import {createDoubaoLiveTranscriber} from '../../server/doubao-transcription.mjs';
import {createHostedStore} from '../../deploy/hosted-store.mjs';
import {createHostedAuth} from '../../deploy/hosted-auth.mjs';
import {createUiEntryHandler} from '../../api/ui-entry.js';
import {canonicalUiEntryPath} from '../../app/ui-first-paint-codec.mjs';
import {createMacReleaseRoutes} from '../../server/macos-release-channel.mjs';
import {contentSecurityPolicy} from '../../server/content-security.mjs';
import {privacyErrorDetails} from '../../server/account-privacy.mjs';
import {billingErrorDetails} from '../../server/billing-routes.mjs';
import {authMessageId} from '../../app/auth-errors.mjs';
import {audioFailureCode} from '../../app/audio-errors.mjs';
import {acceptanceEnvironment,acceptanceRequestAllowed} from './auth-acceptance-policy.mjs';

function origin(value){
 let url;try{url=new URL(value);}catch{throw Error('Production HTTPS origin required');}
 if(url.protocol!=='https:'||url.username||url.password||url.origin!==value)throw Error('Production HTTPS origin must be exact');
 return url;
}
export async function startHostedServer({env=process.env,portalFactory=createPortal,storeFactory=createHostedStore,authFactory=createHostedAuth,entryFactory=createUiEntryHandler}={}){
 const publicOrigin=origin(env.READER_PUBLIC_ORIGIN),additional=(env.READER_ADDITIONAL_WEB_ORIGINS||'').split(',').filter(Boolean).map(value=>origin(value).origin);
 if(!env.LEAFHOUR_DATA_DIR||!path.isAbsolute(env.LEAFHOUR_DATA_DIR))throw Error('Absolute LEAFHOUR_DATA_DIR required');
 if(!/^[a-f0-9]{40}$/.test(env.LEAFHOUR_SOURCE_COMMIT||''))throw Error('Immutable source commit required');
 // Existing hosted MCP/observability contracts use this metadata key. It
 // does not set VERCEL or select the serverless execution mode.
 env={...env,VERCEL_GIT_COMMIT_SHA:env.LEAFHOUR_SOURCE_COMMIT};
 const port=Number(env.LEAFHOUR_API_PORT||18331);if(!Number.isInteger(port)||port<0||port>65535)throw Error('Invalid API port');
 if(env.LEAFHOUR_CANDIDATE_READONLY!==undefined&&!['0','1'].includes(env.LEAFHOUR_CANDIDATE_READONLY))throw Error('Invalid candidate mode');
 const candidateReadOnly=env.LEAFHOUR_CANDIDATE_READONLY==='1';
 const acceptanceEnv=acceptanceEnvironment(env,{publicOrigin:publicOrigin.origin,candidateReadOnly,port});
 const authAcceptance=acceptanceEnv!==null;
 if(authAcceptance)env={...acceptanceEnv,VERCEL_GIT_COMMIT_SHA:env.LEAFHOUR_SOURCE_COMMIT};
 await mkdir(env.LEAFHOUR_DATA_DIR,{recursive:true,mode:0o700});
 const store=storeFactory({env}),auth=authFactory({store,env}),pending=new Set();let closing=false;
 const schedule=work=>{const running=Promise.resolve(work).catch(()=>{});pending.add(running);running.finally(()=>pending.delete(running));};
 // This is also the persistent document-key prefix, not a filesystem cache
 // directory. Keep the established Vercel namespace across execution hosts.
 const portal=await portalFactory({dataDir:'hosted',publicOrigin:publicOrigin.origin,additionalWebOrigins:additional,allowLocal:false,dataStore:store,authService:auth,hostedMcp:true,schedule,env,compiledWeb:true,webDir:env.LEAFHOUR_WEB_ROOT,
  liveVoiceTranscriber:!candidateReadOnly&&!authAcceptance?createDoubaoLiveTranscriber({env}):null,
  ...(authAcceptance?{disableBackground:true,catalogDir:null,translator:null,coverGenerator:null,personGenerator:null,paddleProvider:null,chatGenerator:null,companionGenerator:null,introductionGenerator:null,readingGuideGenerator:null,bookFeedGenerator:null,voiceTranscriber:null,annotationGenerator:null,notebookGenerator:null}: {})});
 const entry=entryFactory({env,storeFactory:()=>store,authFactory:()=>auth,preferencesFactory:()=>portal.uiPreferences,readTemplate:surface=>readFile(path.join(env.LEAFHOUR_TEMPLATE_ROOT||'build/modules/web/templates',surface==='read'?'read.html':'home.html'),'utf8')});
 const version={module:'hosted',sourceCommit:env.LEAFHOUR_SOURCE_COMMIT,protocol:1};
 const macReleaseRoutes=createMacReleaseRoutes({dataDir:env.LEAFHOUR_DATA_DIR,webDir:env.LEAFHOUR_WEB_ROOT||'build/modules/web/public',sourceCommit:version.sourceCommit});
 const server=http.createServer(async(req,res)=>{
  const send=(status,body,type='application/json')=>{if(res.writableEnded||res.destroyed)return;res.statusCode=status;res.setHeader('Content-Type',type+(/^(?:text\/|application\/(?:json|javascript))/.test(type)?'; charset=utf-8':''));res.setHeader('Cache-Control','private, no-store');res.end(req.method==='HEAD'?undefined:type==='application/json'?JSON.stringify(body):body);};
  try{
   const hosts=new Set([publicOrigin.host,...additional.map(value=>new URL(value).host),'127.0.0.1:'+server.address().port,'localhost:'+server.address().port]);
   if(!hosts.has(req.headers.host))return send(403,{error:'当前地址未授权'});
   const url=new URL(req.url,'http://127.0.0.1');
   res.setHeader('X-Content-Type-Options','nosniff');res.setHeader('Referrer-Policy','same-origin');res.setHeader('Content-Security-Policy',contentSecurityPolicy(url.pathname,env));
   if(/^\/(?:internal(?:\/|$)|\.env|\.git(?:\/|$)|node_modules(?:\/|$)|server(?:\/|$)|harness(?:\/|$)|packages(?:\/|$)|config(?:\/|$)|secrets(?:\/|$)|local(?:\/|$))/.test(url.pathname))return send(404,{error:'找不到这个操作'});
   if(authAcceptance)res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');
   if(['/healthz','/version'].includes(url.pathname)&&['GET','HEAD'].includes(req.method))return send(closing?503:200,url.pathname==='/version'?version:{...version,readable:!closing,candidateReadOnly,...(authAcceptance?{authAcceptance:true}: {})});
   if(closing)return send(503,{error:'服务正在更新，请稍后重试'});
   // Even library/book GETs repair deferred import handoffs and may wake
   // paid audio work. A candidate admits only SSR and identity reads.
   if(authAcceptance&&!acceptanceRequestAllowed(req.method,url.pathname))return send(503,{error:'服务正在准备切换，请稍后重试'});
   if(await macReleaseRoutes({req,res,pathname:url.pathname,send}))return;
   if(candidateReadOnly&&(!['GET','HEAD'].includes(req.method)||!(canonicalUiEntryPath(url.pathname)||['/api/ui-entry','/api/ui-entry.js','/api/auth/session'].includes(url.pathname))))return send(503,{error:'服务正在准备切换，请稍后重试'});
   if(canonicalUiEntryPath(url.pathname)||['/api/ui-entry','/api/ui-entry.js'].includes(url.pathname))return await entry(req,res);
   if(!await portal.handle({req,res,url,send}))send(404,{error:'找不到这个操作'});
  }catch(error){const retryAfter=Number.isInteger(error.retryAfter)&&error.retryAfter>0?Math.min(3600,error.retryAfter):null;if(retryAfter)res.setHeader('Retry-After',String(retryAfter));send(error.status||500,{error:error.status?error.message:'服务暂时无法完成操作，请重试',...billingErrorDetails(error),...privacyErrorDetails(error),...(retryAfter?{retryAfter}:{}),...(error.status&&authMessageId(error.messageId)?{messageId:error.messageId}:{}),...(audioFailureCode(error.status,error.code)?{code:error.code}:{})});}
 });
 let shutdown;
 const close=()=>shutdown??=(async()=>{closing=true;portal.liveVoice?.close();const stopped=new Promise(resolve=>server.close(resolve));await Promise.allSettled([portal.chat?.close?.(),portal.audio?.close?.(),portal.ingestionRunner?.close?.(),portal.continuousTranslation?.close()]);await stopped;await Promise.allSettled([...pending]);})();
 try{await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(port,'127.0.0.1',resolve);});}
 catch(error){await close();throw error;}
 return {server,portal,close};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){
 try{const service=await startHostedServer();const stop=()=>service.close().catch(()=>{process.exitCode=1;});process.once('SIGTERM',stop);process.once('SIGINT',stop);}
 catch{console.error('{"event":"hosted_startup_failed"}');process.exitCode=1;}
}

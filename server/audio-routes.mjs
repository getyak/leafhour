import {mediaConfiguration} from './media-config.mjs';import {audioError,prepareNarrationBatch} from './audio-content.mjs';
import {createAudioBackup} from './audio-backup.mjs';
import {estimateAudio} from './audio-estimate.mjs';
export function createAudioRoutes({audio,bookAudio,library,guides,guideGenerator}){
 const backup=audio?createAudioBackup({audio,store:audio.store,getBook:library.getBook}):null;
 let guidesPromise;
 const guideService=()=>guides?Promise.resolve(guides):(guidesPromise??=import('./listening-guide-service.mjs').then(({createListeningGuideService})=>createListeningGuideService({audio,library,generator:guideGenerator,schedule:audio.schedule})));
 return {async handle({req,res,user,bookId,action,body,send}){
  if(action==='capabilities'&&req.method==='GET'){await library.getBook(user,bookId);await send(200,{...(audio?audio.capabilities():{...mediaConfiguration({}).public,speechAvailable:false,dialogueAvailable:false,local:false,reason:'此实例暂未开启听读，仍可继续阅读。'}),bookAudio:bookAudio?(bookAudio.playbackCapabilities?await bookAudio.playbackCapabilities(user,bookId):bookAudio.capabilities()):{available:false,generationAvailable:false}});return true;}
  if(!user?.id)throw audioError('请先进入自己的书房，再准备声音。',401,'authentication_required');
  await library.getBook(user,bookId);
  const get=req.method==='GET',post=req.method==='POST';
  if(action==='export'&&get){
   const includeAudio=new URL(req.url,'http://reader.local').searchParams.get('audio')!=='0';
   const result=backup?await backup.exportAudio({owner:user,bookId,includeAudio}):{kind:'marginalia-audio-backup',schemaVersion:1,bookId,contentVersion:(await library.getBook(user,bookId)).contentVersion,sessions:[],dialogues:[],audio:[],preferences:{}};
   if(bookAudio)result.bookEditions=await bookAudio.exportBook(user,bookId,{includeAudio});else if(!audio)throw audioError('此实例暂未开启听读。',503,'not_configured');
   if(Buffer.byteLength(JSON.stringify(result))>32*1024*1024)throw audioError('听读备份超过 32 MB，请先仅导出清单，分别下载音频。',413,'backup_too_large');
   res.setHeader('Content-Disposition','attachment; filename="leafhour-audio-backup.json"');await send(200,result);return true;
  }
  if((action==='import'||action==='validate')&&post){
   const {bookEditions,...legacy}=body||{},book=await library.getBook(user,bookId),{validateAudioBackup}=await import('./audio-backup.mjs'),valid=validateAudioBackup(book,legacy);
   if(bookEditions!==undefined&&!bookAudio)throw audioError('此实例暂不支持恢复书籍声音。',503,'not_configured');
   const prepared=bookEditions===undefined?null:await bookAudio.validateBookBackup(user,bookId,bookEditions);
   if(!audio&&(valid.sessions.length||valid.dialogues.length||valid.guideJobs.length))throw audioError('此实例暂不支持恢复旧版听读。',503,'not_configured');
   if(action==='validate'){await send(200,{sessions:valid.sessions.length,dialogues:valid.dialogues.length,...(prepared?{bookEditions:prepared}:{})});return true;}
   const restored=backup?await backup.restoreAudio({owner:user,bookId,backup:legacy}):{sessions:0,dialogues:0};
   if(bookEditions!==undefined)restored.bookEditions=await bookAudio.restoreBook(user,bookId,bookEditions);await send(200,restored);return true;
  }
  if(action==='editions'||action.startsWith('editions/')){
   if(!bookAudio)throw audioError('此实例暂未开启书籍声音。',503,'not_configured');
   if(action==='editions/prepare'&&post){await send(202,await bookAudio.prepare(user,bookId,body));return true;}
   if(action==='editions/purge'&&post){const result=await bookAudio.purgeBook(user,bookId);await send(result.status==='purging'?202:200,result);return true;}
   const request=action.match(/^editions\/requests\/([A-Za-z0-9_-]{1,128})\/cancel$/);if(request&&post){await send(200,await bookAudio.cancelRequest(user,bookId,request[1]));return true;}
   const reconciliation=action.match(/^editions\/jobs\/([A-Za-z0-9-]{1,128})\/reconcile$/);if(reconciliation&&post){await send(200,await bookAudio.reconcileJob(user,bookId,reconciliation[1]));return true;}
   const retryUnknown=action.match(/^editions\/jobs\/([A-Za-z0-9-]{1,128})\/retry-unknown$/);if(retryUnknown&&post){await send(202,await bookAudio.retryUnknown(user,bookId,retryUnknown[1],body));return true;}
   const job=action.match(/^editions\/jobs\/([A-Za-z0-9-]{1,128})(\/cancel)?$/);if(job){if(job[2]&&post)await send(200,await bookAudio.cancelJob(user,bookId,job[1]));else if(!job[2]&&get)await send(200,await bookAudio.getJob(user,bookId,job[1]));else return false;return true;}
   const clip=action.match(/^editions\/([a-f0-9]{64})\/clips\/([a-f0-9]{64})$/);if(clip&&get){const {bytes,mimeType,sha256}=await bookAudio.getClip(user,bookId,clip[1],clip[2]);res.statusCode=200;res.setHeader('Content-Type',mimeType);res.setHeader('Content-Length',bytes.length);res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Disposition','inline; filename="leafhour-book-audio.'+(mimeType==='audio/wav'?'wav':'mp3')+'"');res.setHeader('ETag','"'+sha256+'"');res.end(bytes);return true;}
   const edition=action.match(/^editions\/([a-f0-9]{64})$/);if(edition&&get){await send(200,await bookAudio.getManifest(user,bookId,edition[1]));return true;}
   return false;
  }
  if(!audio)throw audioError('此实例暂未开启听读，请在本机书房使用。',503,'not_configured');
  if(action==='guides/prepare'&&post){await send(200,await(await guideService()).prepare(user,bookId,body));return true;}
  if(action==='guides'&&post){await send(202,await(await guideService()).create(user,bookId,body));return true;}
  const guideRequest=action.match(/^guides\/requests\/([A-Za-z0-9-]{1,128})\/cancel$/);
  if(guideRequest&&post){await send(200,await(await guideService()).cancelRequest(user,bookId,guideRequest[1]));return true;}
  const guide=action.match(/^guides\/([A-Za-z0-9-]+)(\/cancel)?$/);
  if(guide){if(guide[2]&&post)await send(200,await(await guideService()).cancel(user,bookId,guide[1]));else if(!guide[2]&&get)await send(200,await(await guideService()).get(user,bookId,guide[1]));else return false;return true;}
  if(action==='prepare'&&post){const prepared=await audio.prepare(user,bookId,body);await send(200,{...prepared,estimate:estimateAudio(prepared.clips,audio.capabilities().speechModel),externalProcessing:true});return true;}
  if(action==='prepare/narration'&&post){const prepared=prepareNarrationBatch(await library.getBook(user,bookId),body);await send(200,{...prepared,estimate:estimateAudio(prepared.clips,audio.capabilities().speechModel),externalProcessing:true});return true;}
  if(action==='preferences'){if(get)await send(200,await audio.getPreferences(user));else if(post)await send(200,await audio.savePreferences(user,body));else return false;return true;}
  if(action==='records'&&get){await send(200,await audio.listRecords(user,bookId));return true;}
  if(action==='sessions'&&post){await send(202,await audio.createSession(user,bookId,body));return true;}
  const cancelledRequest=action.match(/^requests\/([A-Za-z0-9-]{1,128})\/cancel$/);
  if(cancelledRequest&&post){await send(200,await audio.cancelRequest(user,bookId,cancelledRequest[1]));return true;}
  const session=action.match(/^sessions\/([A-Za-z0-9-]+)(\/cancel)?$/);
  if(session){if(session[2]&&post)await send(200,await audio.cancelSession(user,bookId,session[1]));else if(!session[2]&&get)await send(200,await audio.getSession(user,bookId,session[1]));else return false;return true;}
  if(action==='position'&&post){await send(200,await audio.savePosition(user,bookId,body));return true;}
  const clip=action.match(/^clips\/([A-Za-z0-9-]+)$/);if(clip&&get){const {bytes,mimeType}=await audio.getClip(user,bookId,clip[1]);res.statusCode=200;res.setHeader('Content-Type',mimeType);res.setHeader('Content-Length',bytes.length);res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Disposition','inline; filename="leafhour-audio.'+(mimeType==='audio/wav'?'wav':'mp3')+'"');res.end(bytes);return true;}
  if(action==='dialogues'&&post){await send(201,await audio.createDialogue(user,bookId,body));return true;}
  const dialogue=action.match(/^dialogues\/([A-Za-z0-9-]+)$/);if(dialogue){if(get)await send(200,await audio.getDialogue(user,bookId,dialogue[1]));else if(post)await send(200,await audio.editDialogue(user,bookId,dialogue[1],body));else return false;return true;}
  return false;
 }};
}

import {langfuseConfig} from './agent-tracing.mjs';
import {createReadingPlans} from './reading-plans.mjs';
import {createContinuousTranslation} from './continuous-translation.mjs';
import {CREDIT_UNITS} from './billing-service.mjs';
import {createWebSearch} from './reading-agent-search.mjs';
import {createAccountPrivacy,aiRequestScopes} from './account-privacy.mjs';
import {createAccountDeletion} from './account-deletion.mjs';
import {createShelfProjects} from './shelf-projects.mjs';
import {createLockedJsonStore} from './locked-json-store.mjs';
import {executionAuthority,withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {LOCAL_CHAT_ID} from './local-reader-chat.mjs';
import {homeMediaTypes,sendHomeMedia,sendStaticAudio} from './static-audio.mjs';
import {sessionCookie,sessionClient} from './auth-session-policy.mjs';
import {gzipSync} from 'node:zlib';
import {once} from 'node:events';
import {createReadingWorkspaceService} from './reading-workspace-service.mjs';
import {createNotebookGenerator} from '../harness/notebook-generator.mjs';
import {contentSecurityPolicy} from './content-security.mjs';
import {createPeopleService} from './people-service.mjs';
import {createPeopleRoutes} from './people-routes.mjs';
import {loadPeopleSeeds,createSourceReader,searchPeople} from './people-sources.mjs';
import {createPeopleGeneration} from './people-generation.mjs';
import {createPersonGenerator} from '../harness/person-generator.mjs';
import {createPeopleFunding} from './people-funding.mjs';
import {createPeopleRuntimeRoutes} from './people-runtime-routes.mjs';
import {createPeopleGrants} from './people-grants.mjs';
import {bookTransfer as transferReading} from './book-transfer.mjs';
import {documentExportAssets} from './document-export-assets.mjs';
import {bookCoverArtwork} from '../app/book-cover-artwork.mjs';
import {cjkFontAssets} from './cjk-font-assets.mjs';
import {createIngestionRunner} from './ingestion-runner.mjs';
import {readFile} from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createLibraryService} from './library-service.mjs';
import {channelFeedUrl,createFeedReader,createLinkReader} from './reading-feeds.mjs';
import {transcriptSource} from './transcript.mjs';
import {createYouTubeReader} from './youtube-captions.mjs';
import {createArticleReader} from './web-article.mjs';
import {createCoverGenerator} from './generated-cover.mjs';
import {createEmailAuth,smtpSender} from './email-auth.mjs';
import {createTranslator} from './translation.mjs';
import {fail,MAX_FILE_BYTES} from './document-import.mjs';
import {documentByteLimit} from '../app/import-limits.mjs';
import {audioHash} from './audio-content.mjs';
import {createAudioStore} from './audio-store.mjs';
import {createBookAudioService} from './book-audio-service.mjs';
import {createBookAudioStorage} from './book-audio-storage.mjs';
import {createBookAudioProvider} from './book-audio-provider.mjs';
import {createBookAudioPreferences} from './book-audio-preferences.mjs';
import {createBookAudioImports} from './book-audio-imports.mjs';
import {createAudioCatalogLoader} from './catalog-audio-grants.mjs';
import {createAudioService} from './audio-service.mjs';
import {createNaturalSpeechProvider} from './natural-speech-provider.mjs';
import {createDialogueGenerator} from './dialogue-generator.mjs';
import {createGuideGenerator} from './listening-guide-generator.mjs';
import {createAudioRoutes} from './audio-routes.mjs';
import {isCanonicalHome,portalDocument} from './portal-document.mjs';
import {readingGuidePage,sitemapWithReadingGuides} from './reading-guides.mjs';
import {selectInitialUiLanguage,fallbackInitialUiLanguage,initialRetryDocument,needsUiSessionHandoff,sessionUiHandoffDocument} from './ui-first-paint.mjs';
import {canonicalUiEntryPath} from '../app/ui-first-paint-codec.mjs';
import {roomExcerpt,latestRoomQuestion} from '../app/library-workspace.mjs';
import {createReaderChatService} from './reader-chat.mjs';
import {createChatVoice,MAX_TRANSCRIPTION_BODY_BYTES} from './chat-voice.mjs';
import {createChatVoiceLive,LIVE_VOICE_BODY_LIMIT,matchLiveVoiceRoute} from './chat-voice-live.mjs';
import {createDoubaoTranscriber} from './doubao-transcription.mjs';
import {createChatImages} from './chat-images.mjs';
import {chatRuntimeTimeout} from './chat-context.mjs';
import {LIBRARY_CHAT_ID} from '../app/library-chat-context.mjs';
import {createReaderChatGenerator,createReaderAnnotationGenerator} from './reader-chat-generator.mjs';
import {createBookIntroductionService} from './book-introduction.mjs';
import {createIntroductionGenerator} from '../harness/introduction-generator.mjs';
import {createReadingGuideService} from './reading-guide.mjs';
import {createReadingGuideGenerator} from '../harness/reading-guide-generator.mjs';
import {createBookFeedAgent} from './book-feed-agent.mjs';
import {createBookFeedGenerator} from '../harness/book-feed-agent.mjs';
import {createCompanionGenerator} from '../harness/companion-generator.mjs';
import {createLibraryDiscussionGenerator} from '../harness/library-discussion-generator.mjs';
import {authPurpose,authFailure} from './auth-policy.mjs';
import {safeGiftReturn} from '../app/reader-return.mjs';
import {authFailureReturn} from '../app/auth-return.mjs';
import {createAccountProfile} from './account-profile.mjs';
import {createAccountUiPreferences} from './account-ui-preferences.mjs';
import {createObservability} from './observability.mjs';
import {randomUUID,createHash,createHmac} from 'node:crypto';
import {createPaddleProvider} from './paddleocr.mjs';
import {createBookIngestion} from './book-ingestion.mjs';
import {createIngestionStorage} from './ingestion-storage.mjs';
import {createIngestionUpload} from './ingestion-upload.mjs';
import {createBookGifts} from './book-gifts.mjs';
import {createGiftQuoteService} from './gift-quote.mjs';
import {createLibraryPortability} from './library-portability.mjs';
import {decodePersonalRecordId} from '../app/personal-records.mjs';
import {recallReflections,recordAgentReflection,reflectionQuery} from './reading-reflections.mjs';
import {agentReadArgs,scopedAgentRead} from './scoped-agent-reading.mjs';
import {annotationReadArgs} from './reader-annotation-tools.mjs';
import {createDailyReadingService} from './daily-reading.mjs';
import {createRemoteMcp} from './mcp-http.mjs';
import {createMacLibraryHarness,macHarnessPath,macHarnessToolsPath,macHarnessFinishRoute} from './mac-library-harness.mjs';
import {createMcpConnectors} from './mcp-connectors.mjs';
import {portableExportContent,assertPortableContent} from '../app/library-portability.mjs';
import {createBillingRuntime} from './billing-runtime.mjs';
import {createBillingRoutes} from './billing-routes.mjs';
import {createCreditGate} from './credit-gate.mjs';
import {withProviderMeter} from './provider-metering.mjs';
import {commercePage} from '../app/commerce-pages.mjs';
import {betaPage} from '../app/beta-page.mjs';

const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
// Only checked-in public artwork can become a static cover route. Never turn
// book metadata, account paths or a request suffix into a filesystem path.
const publicCoverPaths=new Set(Object.values(bookCoverArtwork).flatMap(artwork=>[artwork.src,...String(artwork.srcSet||'').split(',').map(source=>source.trim().split(/\s+/)[0])]).map(url=>String(url).split('?')[0]).filter(url=>/^\/book-covers\/[a-z0-9-]+-(320|640)\.webp$/.test(url)));
const cookieToken=req=>(req.headers.cookie||'').split(';').map(s=>s.trim()).find(s=>s.startsWith('marginalia_session='))?.slice('marginalia_session='.length);
// JSON.parse also accepts null, scalars and arrays. Every route here reads named
// fields, so anything but a plain object is a malformed request, not a 500.
const jsonObject=value=>{if(!value||typeof value!=='object'||Array.isArray(value))throw fail('请求格式不正确');return value;};
const jsonBody=async(req,limit=29*1024*1024)=>{if(!req.headers['content-type']?.startsWith('application/json'))throw fail('请使用 JSON 请求',415);if(req.body&&typeof req.body==='object'){if(Buffer.byteLength(JSON.stringify(req.body))>limit)throw fail('这次导入内容过大，请分书恢复',413);return jsonObject(req.body);}let size=0;const chunks=[];for await(const chunk of req){size+=chunk.length;if(size>limit)throw fail('这次导入内容过大，请分书恢复',413);chunks.push(chunk);}let parsed;try{parsed=JSON.parse(Buffer.concat(chunks).toString('utf8'));}catch{throw fail('请求格式不正确');}return jsonObject(parsed);};
export async function createPortal({dataDir,publicOrigin=null,additionalWebOrigins=[],sendCode,translator,catalogDir=path.join(root,'catalog'),allowLocal=true,dataStore=null,authService=null,hostedMcp=false,speechProvider,bookAudioProvider,voiceTranscriber,liveVoiceTranscriber,dialogueGenerator,guideGenerator,chatGenerator,companionGenerator,discussionGenerator,introductionGenerator,readingGuideGenerator,bookFeedGenerator,schedule=()=>{},paddleProvider,env=process.env,giftQuoteGenerator=null,annotationGenerator,notebookGenerator,personGenerator,coverGenerator,agentSearchWeb,documentExtractor,documentMetadata,pdfProcessor,articleReader=createArticleReader(),feedReader=createFeedReader(),linkReader=createLinkReader(),youtubeReader=createYouTubeReader({env,local:allowLocal&&!publicOrigin}),billingService=null,compiledWeb=false,webDir=path.join(root,'dist'),disableBackground=false}={}){
  const webOrigins=new Set(publicOrigin?[publicOrigin]:[]);
  if(!Array.isArray(additionalWebOrigins))throw fail('额外网页来源配置无效',503);
  for(const value of additionalWebOrigins){
    let url;try{if(typeof value!=='string'||value.includes('*'))throw Error();url=new URL(value);}catch{throw fail('额外网页来源配置无效',503);}
    if(url.protocol!=='https:'||url.origin!==value||url.username||url.password)throw fail('额外网页来源配置无效',503);
    webOrigins.add(value);
  }
  const billing=billingService||await createBillingRuntime({env,dataStore,dataDir:path.join(dataDir,'billing'),publicOrigin:publicOrigin||'http://localhost:3000'});
  const statisticsOnly=billing.usagePolicy==='beta';
  const sponsored=(user,feature,execute,maxCostUsd=.015)=>(user?.id&&(billing.enabled||statisticsOnly))?withProviderMeter({ownerId:user?.id,feature,funding:statisticsOnly?'beta':'sponsored',...(!statisticsOnly?{maxCostUsd}:{}),record:facts=>billing.recordProviderCall(facts)},execute):execute();
  const auth=authService||await createEmailAuth({dataDir:path.join(dataDir,'auth'),sendCode:sendCode===undefined?await smtpSender():sendCode});
  const privacyStore=dataStore||createLockedJsonStore({dataDir:path.join(dataDir,'privacy')});
  const accountDeletion=createAccountDeletion({store:privacyStore});
  // A local self-hosted instance supplies its own model configuration; the
  // official hosted instance always requires recorded end-user permission.
  const traceIdSecret=env.OBSERVABILITY_ID_SECRET;
  const agentTraceContentAvailable=!!publicOrigin&&env.LEAFHOUR_LANGFUSE_CONTENT_ENABLED==='true'&&!!langfuseConfig(env)&&typeof traceIdSecret==='string'&&traceIdSecret.length>=32;
  const privacy=createAccountPrivacy({agentTraceContentAvailable,store:privacyStore,deletion:{view:user=>user.kind==='local'?null:accountDeletion.view(user)},required:!!publicOrigin||env.VERCEL==='1',volcengineSpeech:env.READER_BOOK_AUDIO_PROVIDER==='volcengine-seed-tts-3.0'});
  const privateFunction=(value,scope='readingAI')=>privacy.guard(value,scope);
  const privateSpeech=value=>privacy.provider(value,{synthesize:'speech'});
  let translationDiagnosticsPending=0;
  const onTranslationDelivery=typeof billing.recordTranslationDelivery==='function'?outcome=>{
    if(translationDiagnosticsPending>=8)return;
    translationDiagnosticsPending++;
    const work=Promise.resolve().then(()=>billing.recordTranslationDelivery(outcome)).catch(()=>{}).finally(()=>{translationDiagnosticsPending--;});
    try{schedule(work);}catch{}
  }:null;
  let bookAudio=null,bookAudioPreferences=null,bookAudioImports=null;
  const library=await createLibraryService({onTranslationDelivery,authorizeGeneration:user=>privacy.assert(user,'readingAI'),captureBookAudioImport:async(owner,book)=>bookAudioImports&&(!publicOrigin||(await privacy.view(owner)).grants.speech)?bookAudioImports.capture(owner,book):{eligible:false},onBookImported:async(owner,book)=>{
    if(!bookAudioImports)return {queued:false,reason:'not_configured'};
    if(publicOrigin&&(!(await privacy.view(owner)).grants.speech||(await accountDeletion.view(owner))))return {queued:false,reason:'consent_required'};
    const result=await bookAudioImports.enqueue(owner,book);if(result.queued)ingestionRunner.tick();return result;
  },statisticsOnly,dataDir:path.join(dataDir,'library'),catalogDir,documentExtractor,documentMetadata,translator:privateFunction(translator===undefined?createTranslator(env):translator),dataStore,coverGenerator:privateFunction(coverGenerator===undefined?createCoverGenerator(env):coverGenerator),schedule});
  const personSeeds=catalogDir===null?[]:await loadPeopleSeeds();
  const publicBookIds=(await library.list(null)).map(book=>book.bookId);
  const shelfProjects=createShelfProjects({store:privacyStore,publicBookIds,accountDeletion});
  const people=createPeopleService({dataDir:path.join(dataDir,'library'),dataStore,seeds:personSeeds,publicBookIds});
  const peopleRoutes=createPeopleRoutes({people});
  const peopleFunding=createPeopleFunding({store:people.store,statisticsOnly});
  const peopleGeneration=createPeopleGeneration({people,generator:privateFunction(personGenerator===undefined?createPersonGenerator({env,validateRecord:people.validateRecord,publicBookIds}):personGenerator),search:searchPeople,sourceReaderFor:(_user,person)=>createSourceReader({sources:person.sources}),store:people.store,schedule,authorize:async(user,{personId})=>{await people.get(user,personId);return true;},fund:peopleFunding.fund});
  const peopleRuntimeRoutes=createPeopleRuntimeRoutes({people,generation:peopleGeneration,auth,funding:peopleFunding});
  const peopleGrants=createPeopleGrants({store:people.store,people});
  const provider=privacy.provider(paddleProvider===undefined?createPaddleProvider({env}):paddleProvider,{submit:'readingAI'});
  const ingestionStore=dataStore||createIngestionStorage({dataDir:path.join(dataDir,'ingestion')});
  bookAudioPreferences=createBookAudioPreferences({store:ingestionStore});
  const observability=createObservability({dataDir:path.join(dataDir,'library'),dataStore,env,schedule});
  const domainOutcome=(user,event,context)=>{const work=observability.event(user,event.name,event.properties,context).catch(()=>false);try{schedule(work);}catch{}};
  const ingestion=createBookIngestion({statisticsOnly,store:ingestionStore,library,provider,documentExtractor,documentMetadata,pdfProcessor,authorizeGeneration:user=>privacy.assert(user,'readingAI'),onOutcome:domainOutcome});
  const ingestionUpload=createIngestionUpload({store:ingestionStore,ingestion});
  const ingestionRunner=disableBackground?{enqueue:async()=>{throw fail('服务正在准备切换，请稍后重试',503);},tick:()=>{throw fail('服务正在准备切换，请稍后重试',503);},authorized:()=>false,close:async()=>{}}:createIngestionRunner({store:ingestionStore,ingestion,schedule,env,publicOrigin:dataStore?publicOrigin:null,backgroundTick:async()=>{await bookAudioImports?.tick();return bookAudio?.tick();},hasBackgroundWork:async()=>!!(await bookAudioImports?.hasPending()||await bookAudio?.hasPending()),backgroundNextAt:async()=>{const rows=await Promise.all([bookAudioImports?.nextWakeAt(),bookAudio?.nextWakeAt()]);const times=rows.filter(x=>Number.isFinite(x));return times.length?Math.min(...times):null;}});
  const profile=createAccountProfile({dataDir:path.join(dataDir,'library'),dataStore});
  // GET-198 bounded batch: the account UI-language choice lives in its own
  // owner record beside the profile; it never touches reading language/mode.
  const uiPreferences=createAccountUiPreferences({dataDir:path.join(dataDir,'library'),dataStore});
  const gifts=createBookGifts({library,dataDir:path.join(dataDir,'library'),dataStore,getProfile:profile.get});
  const giftQuotes=createGiftQuoteService({library,gifts,generator:privateFunction(giftQuoteGenerator),authorizeGeneration:user=>privacy.assert(user,'readingAI'),env,onDiagnostic:env.VERCEL==='1'?event=>console.warn(JSON.stringify(event)):undefined});
  const visibleUser=async user=>user?{id:user.id,...(user.is_anonymous===true?{is_anonymous:true}:{}),email:user.email||null,kind:user.kind,...await profile.get(user)}:null;
  async function shelfView(user,rows){
    for(let attempt=0;attempt<3;attempt++){
      const before=await library.shelfState(user),books=await rows(user),after=await library.shelfState(user);
      if(before.revision===after.revision)return {books,revision:after.revision};
    }
    throw fail('书架正在另一处更新，请稍后刷新',409);
  }
  const readingPlans=createReadingPlans({library,dataDir:path.join(dataDir,'library'),dataStore});
  const readingWorkspace=createReadingWorkspaceService({library,historicalForRestore:(user,id)=>chat.annotations.historicalForRestore(user,id),readSavedAnnotations:(user,id)=>chat.annotations.savedForNotebook(user,id),dataDir:path.join(dataDir,'library'),dataStore,env,generator:privateFunction(notebookGenerator===undefined?createReaderChatGenerator({env,makeGenerator:createNotebookGenerator}):notebookGenerator)});
  const resolveTraceContent=agentTraceContentAvailable?async startedAt=>{
    const ownerId=executionAuthority()?.ownerId;
    const permit=await privacy.agentTracePermit(ownerId?{id:ownerId}:null,startedAt);
    if(permit)return {permit,actor:createHmac('sha256',traceIdSecret).update('langfuse-agent:'+ownerId).digest('hex')};
  }:undefined;
  const readingGenerator=privateFunction(chatGenerator===undefined?createReaderChatGenerator({env,resolveTraceContent,traceSchedule:schedule}):chatGenerator);
  const readingGuides=createReadingGuideService({dataDir:path.join(dataDir,'library','reading-guides'),dataStore,library,generator:privateFunction(readingGuideGenerator===undefined?createReaderChatGenerator({env,makeGenerator:createReadingGuideGenerator}):readingGuideGenerator)});
  const bookFeedTurn=createBookFeedAgent({
    dataDir:path.join(dataDir,'book-feed-agent'),dataStore,signingKey:env.SUPABASE_SECRET_KEY||undefined,
    generator:bookFeedGenerator===undefined?createReaderChatGenerator({env,makeGenerator:createBookFeedGenerator}):bookFeedGenerator,
    permit:user=>privacy.assert(user,'readingAI')
  });
  const bookIntroductions=createBookIntroductionService({library,generator:privateFunction(introductionGenerator===undefined?createReaderChatGenerator({env,makeGenerator:createIntroductionGenerator}):introductionGenerator)});
  const proactiveGenerator=privateFunction(companionGenerator===undefined?createReaderChatGenerator({env,makeGenerator:createCompanionGenerator}):companionGenerator);
  const voice=createChatVoice({store:ingestionStore,transcriber:privateFunction(voiceTranscriber===undefined?createDoubaoTranscriber({env}):voiceTranscriber,'transcription')});
  const liveVoice=liveVoiceTranscriber?createChatVoiceLive({transcriber:liveVoiceTranscriber}):null;
  const chatImages=createChatImages({store:ingestionStore,env});
  const chat=await createReaderChatService({statisticsOnly,readingPlans,generateImage:chatImages.available?(async(user,id,args,options)=>{await privacy.assert(user,'readingAI');return chatImages.generate(user,id,args,options);}):null,exportImage:chatImages.exportImage,restoreImage:chatImages.restoreImage,searchWeb:agentSearchWeb,companionGenerator:proactiveGenerator,discussionGenerator:discussionGenerator===undefined?createReaderChatGenerator({env,makeGenerator:createLibraryDiscussionGenerator}):discussionGenerator,library,people,dataDir:path.join(dataDir,'library'),dataStore,generator:readingGenerator,resolveGuide:readingGuides.resolveReference,conversationTimeoutMs:chatRuntimeTimeout(env)+30000,validateVoice:(user,receipt)=>voice.validate(user,receipt),exportVoice:(user,receipt)=>voice.exportVoice(user,receipt),restoreVoice:(user,asset,options)=>voice.restoreVoice(user,asset,options),annotationGenerator:privateFunction(annotationGenerator===undefined?createReaderAnnotationGenerator({env}):annotationGenerator),onError:(error,context)=>readingGenerator?.reportFailure?.(error,context),onCompanionOutcome:domainOutcome});
  const creditGate=createCreditGate({billing,library,chat,record:facts=>billing.recordProviderCall(facts)});
  const translationPrice=()=>billing.enabled&&!statisticsOnly?CREDIT_UNITS:0;
  const continuousTranslation=!disableBackground&&env.VERCEL!=='1'&&env.LEAFHOUR_CANDIDATE_READONLY!=='1'&&library.translationAvailable?createContinuousTranslation({
    store:ingestionStore,library,unitPrice:translationPrice,
    authorize:user=>privacy.assert(user,'readingAI'),
    recover:async(user,bookId,requestId,price,saved)=>{
      if(!price||!requestId)return true;
      await creditGate.recover(user);
      const operation=await creditGate.operationFor(user,'translation',bookId,requestId);
      return !operation||['released','cancelled','reversed'].includes(operation.status)||saved&&operation.status==='settled';
    },
    generate:async(user,bookId,input,owns)=>{
      if(translationPrice()){
        const quote=await creditGate.quote(user,{action:'translation',bookId,input});
        if(quote.units!==translationPrice())throw fail('翻译价格已变化',402);
        input={...input,billing:{quoteId:quote.id,idempotencyKey:input.id}};
      }
      return creditGate.run({user,action:'translation',bookId,input,execute:(request,generationReceipt)=>library.translate(user,bookId,request.passageId,{
        targetLanguage:request.targetLanguage,expectedContentVersion:request.contentVersion,generationReceipt,...(request.fillMissing?{fillMissing:true}:{}),
        authorizeGeneration:async()=>{
          if(!await owns())return false;
          await privacy.assert(user,'readingAI');
          if(!generationReceipt)return true;
          const op=await billing.operation({ownerId:user.id,operationId:generationReceipt.operationId});
          return op?.status==='running'&&Date.now()-Date.parse(op.startedAt||op.createdAt)<15*60*1000;
        }
      })});
    }
  }):null;
  const billingRoutes=createBillingRoutes({billing,publicOrigin,gate:creditGate,verifyEmail:({req})=>typeof auth.emailVerifiedFor==='function'?auth.emailVerifiedFor(cookieToken(req)):false});
  // One quiet daily companion plan per account; no schedule, model job or
  // generation happens in this process. The external host owns the heartbeat.
  const dailyReading=createDailyReadingService({library,dataDir:path.join(dataDir,'library','daily'),dataStore});
  const portability=createLibraryPortability({library,chat,store:ingestionStore,getBookAudio:()=>bookAudio});
  const connectors=createMcpConnectors({store:ingestionStore,dataDir:path.join(dataDir,'mcp-connectors'),env});
  const macHarness=createMacLibraryHarness({library,readingPlans,privacy,auth});
  const remoteMcp=createRemoteMcp({origin:publicOrigin,dataDir:path.join(dataDir,'mcp'),dataStore,library,auth,annotations:chat.annotations,people,peopleGrants,generation:peopleGeneration,readArticle:articleReader});
  let legacyBook=null;
  const audioLibrary={getBook:(owner,id)=>owner?.id==='legacy-local'&&legacyBook?.bookId===id?Promise.resolve(legacyBook):library.getBook(owner,id)};
  const durableAudio=dataStore&&['read','mutate','putBlob','blob'].every(k=>typeof dataStore[k]==='function');
  const audio=!disableBackground&&(durableAudio||allowLocal&&!publicOrigin&&!dataStore)?await createAudioService({store:await createAudioStore({statisticsOnly,dataDir:path.join(dataDir,'audio'),dataStore:durableAudio?dataStore:null}),getBook:audioLibrary.getBook,recordProviderCall:facts=>billing.recordProviderCall(facts),speechProvider:privateSpeech(speechProvider===undefined?createNaturalSpeechProvider({env}):speechProvider),dialogueGenerator:privateFunction(dialogueGenerator===undefined?createDialogueGenerator({env}):dialogueGenerator),schedule,durable:!!durableAudio,env}):null;
  const audioCatalog=await createAudioCatalogLoader({library,catalogDir});
  const bookAudioStore=audio?await createBookAudioStorage({dataDir:path.join(dataDir,'book-audio'),dataStore:durableAudio?dataStore:null}):null;
  const bookAudioBudget=bookAudioStore?await createAudioStore({dataStore:bookAudioStore,statisticsOnly:false}):null;
  bookAudio=audio?createBookAudioService({authorizeGeneration:owner=>privacy.assert(owner,'speech'),recordProviderCall:facts=>billing.recordProviderCall(facts),store:bookAudioStore,reserveGeneration:(ownerId,requestId,options)=>bookAudioBudget.reserveGeneration(ownerId,requestId,options),getBook:audioLibrary.getBook,getCatalogBook:audioCatalog,provider:privateSpeech(bookAudioProvider||createBookAudioProvider({env})),schedule:work=>{const waking=Promise.resolve(work).catch(()=>{}).then(()=>ingestionRunner.tick());try{schedule(waking);}catch{}}}):null;
  bookAudioImports=bookAudio?createBookAudioImports({store:bookAudioStore,service:bookAudio,getBook:audioLibrary.getBook,preferences:bookAudioPreferences}):null;
  const audioRoutes=createAudioRoutes({audio,bookAudio,library:audioLibrary,guideGenerator:privateFunction(guideGenerator===undefined?createGuideGenerator({env}):guideGenerator)});
  async function handleRequest({req,res,url,send,requestState}){
    // Keep the JSON contract for native clients while streaming large histories
    // past the hosted buffered-response envelope. Buffer slices preserve UTF-8.
    // https://vercel.com/kb/guide/how-to-bypass-vercel-body-size-limit-serverless-functions
    const streamBytes=async(status,bytes,contentType,extraHeaders={})=>{
      const controller=new AbortController(),closed=()=>controller.abort();
      res.once('close',closed);
      try{
        res.writeHead(status,{'Content-Type':contentType,'Cache-Control':'private, no-store, no-transform','X-Accel-Buffering':'no',...extraHeaders});res.flushHeaders?.();
        for(let offset=0;offset<bytes.length;offset+=65536){
          if(res.destroyed||res.writableEnded||controller.signal.aborted)return;
          if(!res.write(bytes.subarray(offset,offset+65536)))try{await once(res,'drain',{signal:controller.signal});}catch(error){if(controller.signal.aborted)return;throw error;}
        }
        res.end();
      }finally{res.off('close',closed);}
    };
    const sendChat=async(status,value)=>{
      const bytes=Buffer.from(JSON.stringify(value));
      if(bytes.length<3*1024*1024){send(status,value);return;}
      await streamBytes(status,bytes,'application/json; charset=utf-8');
    };
    if(url.pathname===macHarnessToolsPath){
      await macHarness.handleTools({req,res,send,read:()=>jsonBody(req,131072)});
      return true;
    }
    if(await remoteMcp.handle({req,res,url,send}))return true;
    const presenceReceivedAt=url.pathname==='/api/library/daily-reading/presence'?Date.now():null;
    const entryPath=canonicalUiEntryPath(url.pathname),internalEntry=entryPath!==null&&entryPath!==url.pathname,p=entryPath||url.pathname,documentUrl=new URL(url);if(entryPath)documentUrl.pathname=entryPath;if(internalEntry)res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');
    const clientPlatform=req.headers['x-leafhour-client-platform'];
    const macClient=clientPlatform==='ios'&&req.headers['x-leafhour-native-platform']==='macos';
    const recordPlatform=macClient?'macos':clientPlatform;
    if((p==='/library.html'||p==='/read.html')&&['GET','HEAD'].includes(req.method)){res.statusCode=308;res.setHeader('Location',p.slice(0,-5)+url.search);res.end();return true;}
    if(p==='/api/webhooks/creem')return billingRoutes.webhook({req,send});
    const beta=p.match(/^\/(?:(en|zh-hans|zh-hant|ja)\/)?beta$/);
    if(beta){if(!['GET','HEAD'].includes(req.method))throw fail('不支持这个请求',405);send(200,betaPage({locale:({'zh-hans':'zh-Hans','zh-hant':'zh-Hant'})[beta[1]]||beta[1]||'en'}),'text/html');return true;}
    const commerce=p.match(/^\/(?:(en|zh-hans|zh-hant|ja)\/)?(pricing|terms|refunds)$/);
    if(commerce){if(!['GET','HEAD'].includes(req.method))throw fail('不支持这个请求',405);send(200,commercePage({kind:commerce[2],locale:({'zh-hans':'zh-Hans','zh-hant':'zh-Hant'})[commerce[1]]||commerce[1]||'en',billingEnabled:billing.enabled&&!statisticsOnly,usagePolicy:statisticsOnly?'beta':'metered'}),'text/html');return true;}
    if(p==='/api/internal/ingestion/wake'){if(req.method!=='POST'||!ingestionRunner.authorized(req.headers.authorization))throw fail('找不到这个操作',404);ingestionRunner.tick();send(202,{accepted:true});return true;}
    const guide=readingGuidePage(p);
    if(guide||p==='/sitemap.xml'){
      if(!['GET','HEAD'].includes(req.method))throw fail('不支持这个请求',405);
      if(guide)send(200,guide,'text/html');
      else send(200,sitemapWithReadingGuides(await readFile(path.join(root,'app/sitemap.xml'),'utf8')),'application/xml');
      return true;
    }
    const shelfRoute='/api/shelf-projects';
    if(p.startsWith(shelfRoute+'/')){
      res.setHeader('Cache-Control','no-store');
      if(req.method!=='GET')throw fail('不支持这个请求',405);
      // Only these uncredentialed public links are readable off-site. Do not
      // resolve a session, even if a same-origin visitor sent their cookie.
      res.setHeader('Access-Control-Allow-Origin','*');
      res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');
      send(200,await shelfProjects.get(p.slice(shelfRoute.length+1)));return true;
    }
    if(p===shelfRoute)res.setHeader('Cache-Control','private, no-store');
    const isAPI=p===shelfRoute||p.startsWith('/api/public-excerpts/')||p==='/api/people'||p.startsWith('/api/people/')||p.startsWith('/api/billing/')||p==='/api/admin/billing/summary'||p.startsWith('/api/auth/')||p.startsWith('/api/library')||p.startsWith('/api/agent/')||p.startsWith('/api/account/')||p.startsWith('/api/book-gifts/');
    const files={'/account-reading-drain.mjs':'account-reading-drain.mjs','/account-shelf-sync.mjs':'account-shelf-sync.mjs','/reading-activity-checkpoint.mjs':'reading-activity-checkpoint.mjs','/reading-recency.mjs':'reading-recency.mjs','/reader-progress-refresh.mjs':'reader-progress-refresh.mjs','/atmosphere-motion.mjs':'atmosphere-motion.mjs','/':'home.html','/library':'home.html','/en':'home.html','/zh-hans':'home.html','/zh-hant':'home.html','/ja':'home.html','/privacy':'en/privacy.html','/en/privacy':'en/privacy.html','/zh-hans/privacy':'zh-hans/privacy.html','/zh-hant/privacy':'zh-hant/privacy.html','/ja/privacy':'ja/privacy.html','/mcp':'en/mcp.html','/en/mcp':'en/mcp.html','/zh-hans/mcp':'zh-hans/mcp.html','/zh-hant/mcp':'zh-hant/mcp.html','/ja/mcp':'ja/mcp.html','/auth.css':'auth.css','/auth-dialog.mjs':'auth-dialog.mjs','/auth-flow.mjs':'auth-flow.mjs','/auth-errors.mjs':'auth-errors.mjs','/audio-errors.mjs':'audio-errors.mjs','/auth-return.mjs':'auth-return.mjs','/auth-assets/google.png':'auth-assets/google.png','/auth-assets/apple.svg':'auth-assets/apple.svg','/portal.css':'portal.css','/portal.js':'portal.js','/owner-scope.mjs':'owner-scope.mjs','/paragraph-anchor.mjs':'paragraph-anchor.mjs','/source-language.mjs':'source-language.mjs','/upload-state.mjs':'upload-state.mjs','/library-backup.mjs':'library-backup.mjs','/reader-api.mjs':'reader-api.mjs','/reading-progress.mjs':'reading-progress.mjs','/progress-sync.mjs':'progress-sync.mjs','/reader-translation.js':'reader-translation.js','/translation-first-use.mjs':'translation-first-use.mjs','/translation-first-use.css':'translation-first-use.css'};
    for(const file of ['shelf.html','shelf-embed.html','shelf-links.mjs','public-shelf.mjs','public-shelf-catalog.mjs','public-shelf.css','shelf-publish.mjs','shelf-publish.css'])files['/'+file]=file;
    if(p==='/shelf.html'||p==='/shelf-embed.html'){
      res.setHeader('Referrer-Policy','no-referrer');
      res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');
      if(p==='/shelf-embed.html')res.removeHeader('X-Frame-Options');
    }
    if(p==='/people'||/^\/(?:people|p)\/[A-Za-z0-9_-]{1,128}$/.test(p))files[p]='people.html';
    if(p.startsWith('/p/')){res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');res.setHeader('Referrer-Policy','no-referrer');}
    for(const file of ['people.css','person-entry.css','people.mjs','people-copy.mjs','person-share.mjs','person-motion.mjs','person-return.mjs','person-return-controller.mjs','reader-companion-loader.mjs','person-model.mjs'])files['/'+file]=file;
    if(/^\/assets\/people\/[A-Za-z0-9_.-]+\.(?:jpg|jpeg|png|webp)$/.test(p))files[p]=p.slice(1);
    for(const file of ['observability-contract.mjs','observability.mjs','observability-settings.mjs','observability-bridge.mjs','paper-companion.mjs','reader-style-ready.mjs','reader-loading.mjs'])files['/'+file]=file;
    for(const file of ['billing.css','billing.mjs','credit-client.mjs','credit-labels.mjs','commerce-pages.mjs'])files['/'+file]=file;
    files['/billing']='billing.html';files['/admin/billing']='billing.html';
    // The local library and reader share these exact public module URLs.
    // Query variants reuse the same backing catalogue; the browser runtime
    // owns its fixed base/retry import policy.
    for(const file of ['reader-audio.js','reader-audio-controls.mjs','reader-audio-bootstrap.mjs','reader-audio-metadata.mjs','live-speech.mjs','reader-answer-speech.mjs','reader-live-listening.mjs','reader-live-listening.css','audio-state.mjs','listening-guide-state.mjs','action-focus.mjs'])files['/'+file]=file;
    for(const file of ['ui-first-paint-codec.mjs','ui-first-paint-bootstrap.mjs','ui-locale.mjs','ui-locale-codec.mjs','ui-locale-controls.mjs','ui-catalogs/en.mjs','ui-catalogs/zh-Hans.mjs','ui-catalogs/zh-Hant.mjs','ui-catalogs/ja.mjs'])files['/'+file]=file;
    for(const file of ['library-portability.mjs','portable-chat.mjs','chat-guide-context.mjs','chat-reactions.mjs','library-data.mjs','library-data.css','fflate.mjs','fflate-LICENSE.txt'])files['/'+file]=file;
    files['/book-audio-playback.mjs']='book-audio-playback.mjs';files['/document-source.mjs']='document-source.mjs';files['/pdf-ingestion.mjs']='pdf-ingestion.mjs';files['/pdf-onboarding.mjs']='pdf-onboarding.mjs';files['/pdf-onboarding-state.mjs']='pdf-onboarding-state.mjs';files['/book-transfer.mjs']='book-transfer.mjs';files['/book-upload-controller.mjs']='book-upload-controller.mjs';files['/chat-book-upload.mjs']='chat-book-upload.mjs';files['/book-import-shelf.mjs']='book-import-shelf.mjs';
    files['/source-review']='source-review.html';for(const file of ['source-review.mjs','source-review.css','source-revisions.mjs'])files['/'+file]=file;
    files['/original-download.mjs']='original-download.mjs';files['/reading-book.mjs']='reading-book.mjs';
    // GET-186/190 reader modules: shared entry policy and the conservative
    // source-emphasis presentation module used by reader and share rendering.
    files['/reader-entry.mjs']='reader-entry.mjs';files['/source-emphasis.mjs']='source-emphasis.mjs';
    files['/reader-conversation.mjs']='reader-conversation.mjs';files['/chat-stream.mjs']='chat-stream.mjs';
    for(const file of ['reader-companion.mjs','reader-companion-state.mjs','reader-companion.css','reader-reading-guide.mjs','reader-reading-guide.css'])files['/'+file]=file;
    files['/reading-arrival.css']='reading-arrival.css';files['/reading-arrival.mjs']='reading-arrival.mjs';files['/arrival-catalog.mjs']='arrival-catalog.mjs';files['/arrival-excerpt.mjs']='arrival-excerpt.mjs';files['/save-receipts.mjs']='save-receipts.mjs';
    files['/home-motion.css']='home-motion.css';files['/home-motion.mjs']='home-motion.mjs';files['/home-scroll-story.mjs']='home-scroll-story.mjs';
    files['/home-sample.css']='home-sample.css';files['/home-sample.mjs']='home-sample.mjs';
    for(const file of ['home-reading-example.mjs','book-presentation.mjs','catalog-editorial-copy.mjs'])files['/'+file]=file;
    files['/home-story.css']='home-story.css';
    for(const file of ['fonts/newsreader/newsreader-home.woff2','fonts/newsreader/newsreader-home-italic.woff2','home-public.css','home-public.mjs','home-locale-codec.mjs','home-experience-copy.mjs','home-experience.css','home-experience.mjs','vendor/three-scene.mjs','vendor/gsap-scroll.mjs','brand-assets/product/ios-reading.webp','brand-assets/product/ios-listening.webp','brand-assets/product/web-reader-640.webp','brand-assets/product/web-translation-640.webp','brand-assets/product/reading-room-900.webp','brand-assets/product/web-reader.webp','brand-assets/product/web-translation.webp'])files['/'+file]=file;
    for(const file of ['brand-assets/audio/alice-opening.mp3','brand-assets/audio/alice-opening.json'])files['/'+file]=file;
    files['/home-books.css']='home-books.css';
    // GET-188 authored-home mobile navigation: exactly one module and one
    // stylesheet, mounted by portal.js on the authored home routes only.
    for(const file of ['home-navigation.css','home-navigation.mjs'])files['/'+file]=file;
    for(const file of ['beta.css','beta-channel.mjs'])files['/'+file]=file;
    for(const file of ['pricing-checkout.mjs','pricing-checkout-flow.mjs','pricing-checkout-markup.mjs','checkout-embed.mjs','pricing-checkout.css'])files['/'+file]=file;
    for(const file of ['library-craft.css','book-binding.mjs','book-cover-ui.mjs','book-cover-labels.mjs','book-cover-artwork.mjs','book-binding.css','brand-assets/sage-paper.webp'])files['/'+file]=file;
    for(const url of publicCoverPaths)files[url]=url.slice(1);
    files['/library-incremental.mjs']='library-incremental.mjs';
    for(const file of ['library-arrival.mjs','library-arrival-state.mjs','library-arrival.css','library-transfer-limits.mjs'])files['/'+file]=file;
    for(const file of ['home-atmosphere.css','home-atmosphere.mjs','brand-assets/sunlit-room.webp','brand-assets/foliage-canopy.webp'])files['/'+file]=file;
    files['/reading-session-record.mjs']='reading-session-record.mjs';
    files['/account-privacy.mjs']='account-privacy.mjs';
    files['/privacy-contract.mjs']='privacy-contract.mjs';
    for(const file of ['reading-time-policy.mjs','reading-manual.mjs','reading-manual-ui.mjs'])files['/'+file]=file;
    files['/auth-session-activity.mjs']='auth-session-activity.mjs';
    files['/reading-toolbar.mjs']='reading-toolbar.mjs';
    for(const file of ['reading-tool-focus.mjs','passage-layers.mjs','source-emphasis.mjs','translation-target.mjs'])files['/'+file]=file;
    for(const file of ['library-notebook.mjs', 'library-notebook-state.mjs', 'library-notebook.css', 'reading-journal.mjs', 'reading-journal.css', 'paper-companion.mjs', 'reading-hub.mjs', 'reading-hub.css', 'reader-style-ready.mjs', 'reader-loading.mjs'])files['/'+file]=file;
    files['/reader-tools.mjs']='reader-tools.mjs';
    files['/reader-lookup-return.css']='reader-lookup-return.css';
    files['/reading-flow.mjs']='reading-flow.mjs';files['/reading-load.mjs']='reading-load.mjs';files['/personal-records.mjs']='personal-records.mjs';files['/reading-chat-scope.mjs']='reading-chat-scope.mjs';files['/personal-record-editor.mjs']='personal-record-editor.mjs';
    for(const file of ['reader-touch-selection.mjs','reader-selection-original.mjs','highlights.mjs','reader-highlights.mjs','reader-annotations.mjs','reader-annotation-margins.mjs','reader-annotation-pending.mjs','reader-annotation-records.mjs','reader-annotations.css','book-introduction.mjs','note-drafts.mjs','reading-preferences.mjs'])files['/'+file]=file;
    files['/reading-flow.css']='reading-flow.css';
    for(const file of ['book-reading-languages.mjs','library-filter-controls.mjs','library-filters.css','choice-control.mjs','choice-control.css','reader-settings-choices.mjs','library-view-state.mjs','library-workspace.mjs','library-workspace.css','reading-calendar.mjs','reading-dashboard.mjs','library-restore.mjs','library-export.mjs','site-appearance.mjs','reading-clock.mjs','reading-outbox.mjs','reading-queue-store.mjs','reading-session-coordinator.mjs','reading-mark-actions.mjs','reading-mark-store.mjs','reading-draft-store.mjs','reading-retained-backup.mjs','reading-journey.mjs','reading-pending-backup.mjs','reading-ending-context.mjs','reading-session.js','reading-session.css','brand-assets/reading-window.webp','brand-assets/page-detail.webp','brand-assets/page-mark.svg','leafhour-brand.css','brand-assets/leafhour-mark.svg','brand-assets/leafhour-social.svg','brand-assets/leafhour-social.png'])files['/'+file]=file;
    for(const file of ['reader-continuous-translation.mjs','reader-mode-translation.mjs','translation-state.mjs','reader-login.mjs','reader-return.mjs','reader-dock.mjs','reader-dock.css','brand-assets/reader-companion.svg','import-limits.mjs','squirrel-motion.mjs','squirrel-position.mjs','library-shell.mjs','library-shell.css','library-daily-reading.mjs','library-daily-reading.css','reader-presence.mjs','preference-memory-codec.mjs','preference-memory-ui.mjs','library-reading-preferences.mjs','settings-save-feedback.mjs','library-chat.mjs','library-chat-state.mjs','library-chat-context.mjs','reading-chat-quote.mjs','reading-chat-input.mjs','reader-chat-workspace.mjs','reader-citation-navigation.mjs','reader-character-context.mjs','reader-chat-workspace.css','library-chat-markdown.mjs','library-chat.css','icons.svg','icons-LICENSE.txt'])files['/'+file]=file;
    for(const file of ['library-profile.mjs','library-book-actions.mjs','reading-schedule.mjs','shelf-order.mjs','library-desk.css','library-desk.mjs','library-feeds.mjs','library-link-import.mjs','library-personal.css','book-gift.css','book-gift.mjs','gift-native-link.mjs','gift-preview.mjs','gift-ritual.mjs','gift-compose.mjs','gift-compose.css','gift-identity.mjs','gift-compose-state.mjs','gift-quote.mjs','gift-waves.mjs','reader-return.mjs'])files['/'+file]=file;
    files['/gift-preview']='book-gift.html';for(const file of ['brand-assets/letter-edge.svg','brand-assets/envelope-edge.svg'])files['/'+file]=file;
    if(safeGiftReturn(p)){files[p]='book-gift.html';res.setHeader('Referrer-Policy','no-referrer');res.setHeader('Cache-Control','private, no-store');}
    Object.assign(files,{'/mcp-guide.css':'mcp-guide.css','/home-locale.mjs':'home-locale.mjs','/home-entry.mjs':'home-entry.mjs','/home-entry-bootstrap.mjs':'home-entry-bootstrap.mjs','/account-ui-preferences-transport.mjs':'account-ui-preferences-transport.mjs','/account-ui-preferences-browser.mjs':'account-ui-preferences-browser.mjs','/account-ui-preferences.mjs':'account-ui-preferences.mjs','/authored-ui-choice.mjs':'authored-ui-choice.mjs','/discovery.css':'discovery.css','/robots.txt':'robots.txt','/reading-guide.css':'reading-guide.css'});
    // GET-167 typography foundation: shared tokens plus the self-hosted
    // Newsreader faces (OFL-1.1); the hosted build also ships its public manifest.
    for(const file of ['typography.css','fonts/lxgw-wenkai/font-faces.css','fonts/lxgw-wenkai/wenkai-00.woff2','fonts/lxgw-wenkai/wenkai-01.woff2','fonts/lxgw-wenkai/wenkai-02.woff2','fonts/lxgw-wenkai/wenkai-03.woff2','fonts/lxgw-wenkai/wenkai-04.woff2','fonts/lxgw-wenkai/wenkai-05.woff2','fonts/lxgw-wenkai/wenkai-06.woff2','fonts/lxgw-wenkai/OFL.txt','fonts/newsreader/newsreader-var.woff2','fonts/newsreader/newsreader-italic-var.woff2','fonts/newsreader/OFL.txt'])files['/'+file]=file;
    for(const file of ['book-export-ui.mjs','document-export.mjs','document-pdf.mjs','vendor/pdf-lib.mjs','vendor/pdf-fontkit.mjs','vendor/pdf-lib-LICENSE.txt','vendor/pdf-fontkit-NOTICE.txt'])files['/'+file]=file;
    for(const asset of documentExportAssets)files['/'+asset]=asset;
    for(const asset of cjkFontAssets)files[asset.url]=asset.file;
    // GET-169 shared interface foundation: hairlines, shadows, focus rings,
    // action vocabulary and the appearance popover chrome.
    files['/leafhour-surfaces.css']='leafhour-surfaces.css';
    files['/beta-usage.mjs']='beta-usage.mjs';files['/commerce.css']='commerce.css';files['/public-navigation.mjs']='public-navigation.mjs';files['/public-page.mjs']='public-page.mjs';
    files['/share.js']='share.js';files['/share-bootstrap.mjs']='share-bootstrap.mjs';files['/share-link.mjs']='share-link.mjs';files['/vendor/share-qr.mjs']='vendor/share-qr.mjs';files['/interface-tokens.css']='interface-tokens.css';files['/share-fonts.mjs']='share-fonts.mjs';
    for(const file of ['settings-controls.mjs','settings-appearance.mjs'])files['/'+file]=file;
    // GET-178 command palette: the small shared trigger is bundled with each
    // scoped page; the palette module and its stylesheet load on demand.
    for(const file of ['palette-bootstrap.mjs','command-palette.mjs','command-palette.css','palette-library.mjs','palette-book.mjs'])files['/'+file]=file;
    // GET-173 shared popover controller and the reader's lazy bookplate
    // bootstrap share the same fixed public URLs on every surface.
    for(const file of ['popover-controls.mjs','reader-book-actions-bootstrap.mjs'])files['/'+file]=file;
    for(const file of ['offline-reading.mjs','offline-reading.css','offline-position.mjs','offline-book-store.mjs','offline-book-codec.mjs','offline-idb.mjs','offline-shelf.mjs'])files['/'+file]=file;
    files['/offline']='offline.html';files['/offline.html']='offline.html';
    if(['/reading-worker.js','/offline-resources.json','/offline-reader.html','/offline-reader'].includes(p)||/^\/reader-web\/(?:reader|style)-[a-f0-9]{16}\.(?:js|css)$/.test(p)){
      if(!['GET','HEAD'].includes(req.method))throw fail('不支持这个请求',405);
      if(!compiledWeb)throw fail('Offline reading resources unavailable',503);
      const generatedFile=p==='/offline-reader'?'offline-reader.html':p.slice(1),bytes=await readFile(path.join(webDir,generatedFile)),type=generatedFile.endsWith('.json')?'application/json':generatedFile.endsWith('.html')?'text/html':generatedFile.endsWith('.css')?'text/css':'text/javascript';
      res.setHeader('Cache-Control',p.startsWith('/reader-web/')?'public, max-age=31536000, immutable':'no-cache');if(p==='/reading-worker.js')res.setHeader('Service-Worker-Allowed','/');if(generatedFile==='offline-reader.html')res.setHeader('Content-Security-Policy',contentSecurityPolicy('/read',env));
      res.statusCode=200;res.setHeader('Content-Type',type+'; charset=utf-8');res.setHeader('Content-Length',bytes.length);res.end(req.method==='HEAD'?undefined:bytes);return true;
    }
    for(const file of ['reading-reflections.mjs','reading-reflections.css','reading-workspace.mjs','reading-workspace-state.mjs','reading-workspace.css','reading-plans.mjs','reading-plans.css','account-tools.mjs','account-export.mjs'])files['/'+file]=file;
    const homeMediaType=homeMediaTypes.get(p);
    if(homeMediaType)files[p]=p.slice(1);
    if(!isAPI&&!files[p])return false;
    if(isAPI||p==='/billing'||p==='/admin/billing'||p==='/source-review'||p==='/library'||p==='/gift-preview'||safeGiftReturn(p))res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');
    if(!isAPI&&(p==='/'||p==='/library')){
      if(req.method!=='GET'&&req.method!=='HEAD')throw fail('不支持这个请求',405);
      if(isCanonicalHome(documentUrl,internalEntry)){
        const html=portalDocument(await readFile(path.join(root,'app/home.html'),'utf8'),'/');
        res.setHeader('Cache-Control','public, max-age=300');
        send(200,html,'text/html');
        return true;
      }
      res.setHeader('Cache-Control','private, no-store');res.setHeader('Vary','Cookie, Accept-Language, Sec-Fetch-Site');
      if(!internalEntry&&needsUiSessionHandoff({url,cookie:req.headers.cookie,secFetchSite:req.headers['sec-fetch-site']})){res.setHeader('X-Robots-Tag','noindex, nofollow, noarchive');send(200,sessionUiHandoffDocument(documentUrl,fallbackInitialUiLanguage({url:documentUrl,cookie:req.headers.cookie,acceptLanguage:req.headers['accept-language']})),'text/html');return true;}
      try{const decision=await selectInitialUiLanguage({url:documentUrl,cookie:req.headers.cookie,acceptLanguage:req.headers['accept-language'],getUser:token=>auth.userFor(token),getAccountPreference:user=>uiPreferences.get(user)}),source=await readFile(path.join(root,'app/home.html'),'utf8');send(200,portalDocument(source,p,{...decision,workspace:['calendar','notes'].includes(documentUrl.searchParams.get('workspace'))?documentUrl.searchParams.get('workspace'):null}),'text/html');}
      catch{res.setHeader('Retry-After','5');send(503,initialRetryDocument(documentUrl,fallbackInitialUiLanguage({url:documentUrl,cookie:req.headers.cookie,acceptLanguage:req.headers['accept-language']})),'text/html');}
      return true;
    }
    if(!isAPI){
      if(req.method!=='GET'&&req.method!=='HEAD')throw fail('不支持这个请求',405);
      const type=homeMediaType||(p==="/robots.txt"?"text/plain":p.endsWith('.ttf')?'font/ttf':p.endsWith('.mp3')?'audio/mpeg':p.endsWith('.json')?'application/json':p.endsWith('.woff2')?'font/woff2':p.endsWith('.txt')?'text/plain':p.endsWith('.webp')?'image/webp':p.endsWith('.png')?'image/png':p.endsWith('.jpg')||p.endsWith('.jpeg')?'image/jpeg':p.endsWith('.svg')?'image/svg+xml':p.endsWith('.css')?'text/css':p.endsWith('.js')||p.endsWith('.mjs')?'text/javascript':'text/html');
      const file=await readFile(path.join(compiledWeb?webDir:path.join(root,'app'),files[p])).catch(error=>{
        if(error.code!=='ENOENT'||!compiledWeb)throw error;
        return readFile(path.join(root,'app',files[p]));
      });
      if(homeMediaType){sendHomeMedia(req,res,file,homeMediaType);return true;}
      if(type.startsWith('audio/')){sendStaticAudio(req,res,file);return true;}
      if(type.startsWith('font/')||type==='application/json'){res.writeHead(200,{'Content-Type':type,'Content-Length':file.length});res.end(req.method==='HEAD'?undefined:file);return true;}
      send(200,type==='text/html'?portalDocument(file.toString('utf8'),p):file,type);return true;
    }
    if(req.method!=='GET'&&req.method!=='POST')throw fail('不支持这个请求',405);
    // Hosted clients must be configured explicitly; Host only describes a local HTTP instance.
    const originAllowed=webOrigins.has(req.headers.origin)||!publicOrigin&&req.headers.origin==='http://'+req.headers.host;
    if(req.headers.origin&&!originAllowed)throw fail('请求来源未授权',403);
    if(req.method==='POST'&&!p.startsWith('/api/agent/')&&!originAllowed)throw fail('请求来源未授权',403);
    if((p==='/api/auth/oauth'||p.startsWith('/api/auth/native/'))&&req.method==='POST'&&publicOrigin&&req.headers.origin!==publicOrigin)throw fail('请在 '+publicOrigin+' 使用 Google 或 Apple 登录。当前页面仍可使用邮箱或密码登录。',403);
    const flowToken=(req.headers.cookie||'').split(';').map(x=>x.trim()).find(x=>x.startsWith('marginalia_auth_flow='))?.slice('marginalia_auth_flow='.length);
    const setFlow=value=>`marginalia_auth_flow=${value}; HttpOnly; Secure; SameSite=Lax; Path=/api/auth; Max-Age=${value?600:0}`;
    if(p.startsWith('/api/auth/native/')||p==='/api/auth/identities'){
      res.setHeader('Cache-Control','private, no-store');res.setHeader('Referrer-Policy','no-referrer');
    }
    if(p==='/api/auth/native/authorize'&&req.method==='GET'){
      if(!publicOrigin||typeof auth.launchNativeOAuth!=='function')throw fail('原生登录服务正在更新，请稍后重试。',503);
      if([...url.searchParams.keys()].length!==1||url.searchParams.getAll('ticket').length!==1)throw fail('登录地址已失效，请重新开始。',400);
      const flow=await auth.launchNativeOAuth(url.searchParams.get('ticket'));
      res.setHeader('Set-Cookie',setFlow('native.'+flow.transactionId));res.setHeader('Location',flow.authorizeUrl);res.statusCode=303;res.end();return true;
    }
    if(p==='/api/auth/callback'&&req.method==='GET'){
      if(!publicOrigin||typeof auth.finishOAuth!=='function'){send(404,{error:'这个登录入口尚未开放'});return true;}
      if(typeof flowToken==='string'&&flowToken.startsWith('native.')){
        let destination;
        try{
          if(typeof auth.finishNativeOAuth!=='function')throw fail('原生登录服务暂不可用。',503);
          const invalid=url.searchParams.getAll('code').length>1||url.searchParams.getAll('error').length>1||url.searchParams.has('code')&&url.searchParams.has('error');
          const result=await auth.finishNativeOAuth(flowToken.slice('native.'.length),{code:invalid?null:url.searchParams.get('code'),error:invalid?'failed':url.searchParams.get('error')||undefined});
          destination=result.redirectURL;
        }catch{destination=new URL('/library?login=1&auth_error=expired',publicOrigin).href;}
        res.setHeader('Set-Cookie',setFlow(''));res.setHeader('Cache-Control','private, no-store');res.setHeader('Referrer-Policy','no-referrer');res.setHeader('Location',destination);res.statusCode=303;res.end();return true;
      }
      let next,session,returnTo=null,errorCode='expired';
      try{
        if(url.searchParams.has('error')){returnTo=await auth.cancelOAuth(flowToken);errorCode='cancelled';}
        else{session=await auth.finishOAuth(flowToken,url.searchParams.get('code'));next=session.next;}
      }catch(error){errorCode=error.status>=500?'unavailable':'expired';returnTo=await auth.cancelOAuth(flowToken).catch(()=>null);}
      if(!session)next=authFailureReturn(returnTo,errorCode);
      const cookies=[setFlow('')];if(session)cookies.push(sessionCookie(session.token,{secure:true}));
      res.setHeader('Set-Cookie',cookies);res.setHeader('Cache-Control','private, no-store');res.setHeader('Referrer-Policy','no-referrer');res.setHeader('Location',new URL(next,publicOrigin).href);res.statusCode=303;res.end();return true;
    }
    const token=cookieToken(req);
    if(p.startsWith('/api/auth/pairing/')){
      res.setHeader('Cache-Control','private, no-store');res.setHeader('Referrer-Policy','no-referrer');
      const action=p.slice('/api/auth/pairing/'.length);
      const isApproval=action==='approve'||action==='inspect';
      if(!publicOrigin?.startsWith('https://')||!auth.pairing||!['start','inspect','approve','poll','cancel'].includes(action))throw fail('这个登录入口尚未开放',404);
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(req.headers.origin!==publicOrigin)throw fail('请求来源未授权',403);
      if(isApproval&&(clientPlatform!=='ios'||macClient))throw fail('请使用 iPhone 上的 Leafhour 授权。',403);
      const input=await jsonBody(req,1024);
      const result=await auth.pairing[action](input,{token,owner:req.headers['x-reader-owner'],target:macClient?'macos':'web'});
      if(action==='poll'&&result.status==='complete'){
        res.setHeader('Set-Cookie',sessionCookie(result.token,{secure:true}));
        send(200,{status:result.status,user:result.user});
      }else send(200,result);
      return true;
    }
    if(p==='/api/auth/logout'&&req.method==='POST'){await jsonBody(req,4096);try{await auth.logout(token,{expectedOwner:req.headers['x-reader-owner']});liveVoice?.cancelSession(token);if(/^[A-Za-z0-9_-]{43}$/.test(token||''))await people.fenceWrites();}catch(error){if(error.readerSessionChanged)res.setHeader('X-Reader-Session-Changed','1');throw error;}res.setHeader('Set-Cookie',`marginalia_session=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0${publicOrigin?.startsWith('https:')?'; Secure':''}`);send(200,{signedOut:true});return true;}
    const excerptRoute=p.match(/^\/api\/public-excerpts\/([A-Za-z0-9_-]{1,128})\/([A-Za-z0-9_.:-]{1,256})$/);
    if(excerptRoute){
      if(req.method!=='GET')throw fail('不支持这个请求',405);
      if([...url.searchParams.keys()].some(k=>k!=='contentVersion')||url.searchParams.getAll('contentVersion').length!==1)throw fail('公版定位参数不正确',400);
      send(200,library.publicExcerpt({bookId:excerptRoute[1],passageId:excerptRoute[2],contentVersion:url.searchParams.get('contentVersion')}));return true;
    }
    const user=req.method==='GET'&&p.startsWith('/api/book-gifts/')?null:await auth.userFor(token);
    requestState.user=user;
    if(p===shelfRoute){
      if(!user?.id||user.is_anonymous)throw fail('请先登录自己的书房',401);
      const expected=req.headers['x-reader-owner'];
      if((req.method==='POST'||expected!==undefined)&&expected!==user.id){
        res.setHeader('X-Reader-Session-Changed','1');throw fail('账户已切换，请重新进入书房',409);
      }
      if(req.method==='GET')send(200,await shelfProjects.list(user));
      else{
        const input=await jsonBody(req,8192);
        const result=await shelfProjects.save(user,input);
        send(Object.hasOwn(input,'id')?200:201,result);
      }
      return true;
    }
    if(p==='/api/account/live-voice-privacy'){
      if(!['GET','POST'].includes(req.method))throw fail('不支持这个语音操作',405);
      if(!originAllowed)throw fail('请求来源未授权',403);
      if(!user?.id||user.is_anonymous||!token)throw fail('请先进入自己的书房',401);
      if(req.headers['x-reader-owner']!==user.id){
        res.setHeader('X-Reader-Session-Changed','1');throw fail('账户已切换，请重新进入书房',409);
      }
      res.setHeader('Cache-Control','private, no-store');
      if(req.method==='GET')send(200,await privacy.liveVoiceView(user));
      else{
        const input=await jsonBody(req,256),current=await auth.userFor(token);
        if(current?.id!==user.id||current.is_anonymous){
          res.setHeader('X-Reader-Session-Changed','1');throw fail('账户已切换，请重新进入书房',409);
        }
        if(res.destroyed)return true;
        const consent=await privacy.saveLiveVoice(current,input);
        if(!consent.allowed)liveVoice?.cancelOwner(user.id);
        send(200,consent);
      }
      return true;
    }
    const liveRoute=matchLiveVoiceRoute(p);
    if(liveRoute){
      if(req.method!=='POST')throw fail('不支持这个语音操作',405);
      if(!user?.id||user.is_anonymous||!token){liveVoice?.cancelSession(token);throw fail('请先进入自己的书房',401);}
      if(req.headers['x-reader-owner']!==user.id){res.setHeader('X-Reader-Session-Changed','1');throw fail('请重新核对当前书房账户，原录音仍保留',409);}
      res.setHeader('Cache-Control','private, no-store');
      if(!liveVoice)throw fail('实时语音识别暂不可用。',503);
      const {id,action}=liveRoute;
      let activeID=id,ownerChanged=false;
      const disconnect=()=>{if(!res.writableFinished&&activeID)liveVoice.cancel(user.id,token,activeID);};
      const assertVoiceSession=async()=>{
        const current=await auth.userFor(token);
        if(current?.id!==user.id||current.is_anonymous){
          ownerChanged=true;
          res.setHeader('X-Reader-Session-Changed','1');
          throw fail('账户已切换，请重新进入书房。原录音仍保留。',409);
        }
        await privacy.assertLiveVoice(current);
      };
      res.once?.('close',disconnect);
      try{
        if(action!=='cancel')await privacy.assertLiveVoice(user);
        const input=await jsonBody(req,action==='chunk'?LIVE_VOICE_BODY_LIMIT:128);
        // Upload time can straddle logout or consent withdrawal.
        if(action!=='cancel'&&!res.destroyed)await assertVoiceSession();
        if(res.destroyed)return true;
        if(action==='start'){
          const result=liveVoice.start(user.id,token,input);activeID=result.id;send(200,result);
        }else if(action==='cancel'){
          if(!input||Array.isArray(input)||typeof input!=='object'||Object.keys(input).length)throw fail('实时语音请求格式不正确。',400);
          liveVoice.cancel(user.id,token,id);send(200,{cancelled:true});
        }else{
          const result=await liveVoice.append(user.id,token,id,input);
          if(result.text||result.final)await assertVoiceSession();
          send(200,result);
        }
      }catch(error){
        // Conflicting simultaneous requests must not cancel the original one.
        if(activeID&&(error.privacyRejected||error.status===401||ownerChanged))liveVoice.cancel(user.id,token,activeID);
        throw error;
      }
      return true;
    }
    const ownerScoped=p==='/api/people'||p.startsWith('/api/people/')||p.startsWith('/api/billing/')||p.startsWith('/api/admin/billing')||p.startsWith('/api/library')||p.startsWith('/api/account/')||req.method==='POST'&&/^\/api\/book-gifts\/[^/]+\/(?:accept|revoke)$/.test(p);
    if(ownerScoped&&req.headers['x-reader-owner']&&req.headers['x-reader-owner']!==(user?.id||'guest')){res.setHeader('X-Reader-Session-Changed','1');throw fail('账户已切换，请重新进入书房。原账户草稿仍留在原处。',409);}
    if(p==='/api/library/book-feed/turn'){
      res.setHeader('Cache-Control','private, no-store');
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      const controller=new AbortController(),cancel=()=>{if(!res.writableEnded)controller.abort();};
      res.once('close',cancel);
      try{
        const input=await jsonBody(req,4096);
        const result=await sponsored(user,'book-feed',()=>bookFeedTurn(user,input,{
          signal:controller.signal,authorize:async()=>(await auth.userFor(token))?.id===user.id
        }));
        if(!res.destroyed)send(200,result);
      }finally{res.removeListener('close',cancel);}
      return true;
    }
    const macHarnessFinish=p.match(macHarnessFinishRoute);
    if(p===macHarnessPath||macHarnessFinish){
      res.setHeader('Cache-Control','private, no-store');
      if(!macClient||req.method!=='POST')throw fail('找不到这个操作',404);
      if(!user?.id||user.is_anonymous||!token)throw fail('请先进入自己的书房',401);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      const input=await jsonBody(req,12288);
      if(macHarnessFinish){
        if(Object.keys(input??{}).length!==1||typeof input.completed!=='boolean')throw fail('无效的对话状态');
        send(200,await macHarness.finish(user,token,macHarnessFinish[1],input));
      }else send(200,await macHarness.open(user,token,input));
      return true;
    }
    // Large original fallback is authenticated before accepting its JSON body.
    if(p==='/api/library/upload'&&req.method==='POST'&&!user)throw fail('请先进入自己的书房',401);
    const transcript=p==='/api/library/transcripts/import';
    const youtubeChannel=p==='/api/library/youtube/channel';
    const youtube=youtubeChannel||p==='/api/library/youtube/preview'||p==='/api/library/youtube/import';
    const readFeed=p==='/api/library/feeds/read';
    const previewLink=p==='/api/library/links/preview';
    if(previewLink||youtube||readFeed||transcript||p==='/api/library/articles/import'||p==='/api/account/article-import-grants'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      const input=await jsonBody(req,transcript?2*1024*1024:8192);
      if(p==='/api/account/article-import-grants'){
        if(!publicOrigin?.startsWith('https://'))throw fail('文章 MCP 需要 HTTPS 地址',503);
        send(201,await library.createArticleGrant(user,input));return true;
      }
      const authorize=async()=>{if((await auth.userFor(token))?.id!==user.id)throw fail('账户已切换，请重新进入书房',409);};
      const preview=youtubeChannel||youtube&&p.endsWith('/preview');
      const keys=youtube&&!preview?['url','track']:transcript?['url','title','text']:['url'];
      if(!input||Object.keys(input).length!==keys.length||!keys.every(key=>typeof input[key]==='string'))throw fail('请输入完整的来源信息');
      if(youtube){
        const controller=new AbortController(),cancel=()=>controller.abort();
        res.once('close',cancel);
        try{
          if(preview){
            await remoteMcp.rateFeed(user);
            const result=youtubeChannel
              ?await linkReader(channelFeedUrl(await youtubeReader.channel(input.url,controller.signal)))
              :await youtubeReader.preview(user.id,input.url,controller.signal);
            await authorize();
            send(200,result);
          }else{
            await remoteMcp.rateArticle(user);
            const source=await youtubeReader.import(user.id,input.url,input.track,controller.signal);
            controller.signal.throwIfAborted();
            await authorize();
            const result=await library.importArticle(user,source,{authorize});
            send(result.status==='imported'?201:200,result);
          }
          return true;
        }finally{res.removeListener('close',cancel);}
      }
      if(previewLink||readFeed){
        await remoteMcp.rateFeed(user);
        const result=await (previewLink?linkReader:feedReader)(input.url);
        await authorize();
        send(200,result);return true;
      }
      await remoteMcp.rateArticle(user);
      const article=transcript?transcriptSource(input):await articleReader(input.url);
      const result=await library.importArticle(user,article,{authorize});
      send(result.status==='imported'?201:200,result);return true;
    }
    const transcriptionRequest=/^\/api\/library\/chat-voice\/[a-f0-9-]{36}\/transcription$/i.test(p);
    if(transcriptionRequest){
      if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
      if(req.headers['x-reader-owner']!==user.id){res.setHeader('X-Reader-Session-Changed','1');throw fail('请重新核对当前书房账户，原录音仍保留',409);}
    }
    const body=req.method==='POST'?await jsonBody(req,transcriptionRequest?MAX_TRANSCRIPTION_BODY_BYTES:p==='/api/library/reflections'||p.startsWith('/api/agent/reflection')?320*1024:['/api/account/privacy','/api/account/deletion','/api/library/discussion'].includes(p)?4096:p.startsWith('/api/account/mcp-connectors')?65536:p==='/api/library/reading-guide'?24576:p==='/api/library/upload'?Math.ceil(MAX_FILE_BYTES/3)*4+4096:p==='/api/library/chat'||p.startsWith('/api/library/chat/')||p==='/api/library/local-chat'||p.startsWith('/api/library/local-chat/')||/^\/api\/library\/books\/[^/]+\/chat$/.test(p)?4*1024*1024:p.startsWith('/api/library/reading-plans')?131072:p==='/api/library/notebook-workspace/analyze'?32768:p==='/api/library/notebook-workspace/import'?3*1024*1024:p==='/api/library/notebook-workspace'?16384:p.startsWith('/api/people')?1024*1024:p.startsWith('/api/billing/')?4*1024*1024:p==='/api/account/observability/events'?16*1024:p==='/api/account/observability'?1024:p==='/api/account/ui-preferences'?4*1024:['/api/account/reading-preferences','/api/account/preference-memory'].includes(p)?8*1024:p.startsWith('/api/library/daily-reading')||p.startsWith('/api/agent/daily-')?8*1024:p.startsWith('/api/auth/')||p.startsWith('/api/book-gifts/')||(p.endsWith('/introduction')||/\/translation-run(?:\/|$)/.test(p))?4096:p.startsWith('/api/library/restore/')?2*1024*1024:p==='/api/account/profile'?160*1024:p.endsWith('/audio/import')||p.endsWith('/audio/validate')?32*1024*1024:['/api/library/import','/api/library/validate'].includes(p)?200*1024*1024:29*1024*1024):null;
    if(p==='/api/account/privacy'||p==='/api/account/deletion'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('请先登录自己的书房',401);
      if(req.method==='POST'&&req.headers['x-reader-owner']!==user.id)throw fail('账户已切换，请重新进入书房',409);
      if(p==='/api/account/privacy'){
        if(req.method==='GET')send(200,await privacy.view(user));
        else if(req.method==='POST'){
          const preferences=await privacy.save(user,body);
          if(preferences.grants.transcription!==true)liveVoice?.cancelOwner(user.id);
          send(200,preferences);
        }
        else throw fail('不支持这个请求',405);
      }else{
        if(req.method==='GET')send(200,await accountDeletion.view(user));
        else if(req.method==='POST'){
          const result=await accountDeletion.request(user,body);
          liveVoice?.cancelOwner(user.id);
          await shelfProjects.revokeAll(user);
          send(202,result);
        }
        else throw fail('不支持这个请求',405);
      }
      return true;
    }
    const authorizeReadingRecords=async()=>{
      if(!user?.id||user.is_anonymous)return false;
      try{
        const state=await privacy.view(user);
        return state.readingRecords===true&&!state.deletion&&(await auth.userFor(token))?.id===user.id;
      }catch{return false;}
    };
    for(const scope of aiRequestScopes(req.method,p,body))await privacy.assert(user,scope);
    if(p==='/api/billing/account'&&user)await creditGate.recover(user);
    if(await billingRoutes.handle({req,res,url,user,body,send}))return true;
    const chatImageRoute=p.match(/^\/api\/library\/chat-images\/([a-f0-9-]{36})$/);
    if(chatImageRoute){
      if(req.method!=='GET')throw fail('不支持这个图片操作',405);
      const bytes=await chatImages.bytes(user,chatImageRoute[1]);
      if((await auth.userFor(token))?.id!==user?.id)throw fail('账户已切换，请重新打开图片',409);
      await streamBytes(200,bytes,'image/png',{'X-Content-Type-Options':'nosniff'});return true;
    }
    const localAllowed=allowLocal&&['127.0.0.1','::1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress)&&!publicOrigin;
    if(p==='/api/library/voice-transcription-capabilities'){
      if(req.method!=='GET')throw fail('不支持这个语音操作',405);
      res.setHeader('Cache-Control','private, no-store');send(200,voice.capabilities(user));return true;
    }
    const voiceRoute=p.match(/^\/api\/library\/chat-voice\/([a-f0-9-]{36})(?:\/(start|part|complete|transcription|parts\/[0-9]+))?$/i);
    if(voiceRoute){
      const [,id,action]=voiceRoute;
      if(req.method==='POST'&&action==='start')send(201,await voice.start(user,id,body));
      else if(req.method==='POST'&&action==='part')send(200,await voice.part(user,id,body));
      else if(req.method==='POST'&&action==='complete')send(200,await voice.complete(user,id));
      else if(req.method==='POST'&&action==='transcription'){
        const authorize=async()=>{const active=(await auth.userFor(token))?.id===user.id;if(!active)res.setHeader('X-Reader-Session-Changed','1');return active;};
        res.setHeader('Cache-Control','private, no-store');send(200,await withBackendExecutionAuthority(user,authorize,()=>voice.transcribe(user,id,body,{authorize})));
      }
      else if(req.method==='GET'&&!action)send(200,await voice.view(user,id));
      else if(req.method==='GET'&&action?.startsWith('parts/')){const bytes=await voice.bytes(user,id,Number(action.slice(6)));res.writeHead(200,{'Content-Type':'application/octet-stream','Content-Length':bytes.length,'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(bytes);}
      else throw fail('不支持这个语音操作',405);
      return true;
    }
    const setSession=value=>res.setHeader('Set-Cookie',sessionCookie(value,{secure:publicOrigin?.startsWith('https:')}));
    if(p==='/api/auth/session/activity'&&req.method==='POST'){
      if(!user)throw fail('请先进入自己的书房',401);
      if(req.headers['x-reader-owner']!==user.id){res.setHeader('X-Reader-Session-Changed','1');throw fail('账户已切换，请重新进入书房',409);}
      if(typeof auth.touchSession!=='function')throw fail('登录更新正在准备中，请稍后重试',503);
      const renewed=await auth.touchSession(token,{client:sessionClient(body.client),expectedOwner:user.id});
      if(!renewed)throw fail('登录已失效，请重新进入',401);
      res.setHeader('Cache-Control','private, no-store');send(200,renewed);return true;
    }
    if(p==='/api/people'||p.startsWith('/api/people/')){
      if(req.method==='POST'&&!user?.id)throw fail('请先进入自己的书房。',401);
      if(req.method==='POST'&&req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户。',409);
      if(await peopleRuntimeRoutes.handle({req,url,user,body,token,send}))return true;
      if(await peopleRoutes.handle({req,res,url,user,body,send,authorize:async()=>{const active=(await auth.userFor(token))?.id===(user?.id);if(!active&&!res.headersSent)res.setHeader('X-Reader-Session-Changed','1');return active;}}))return true;
      throw fail('找不到这个人物操作。',404);
    }
    if(p==='/api/account/book-audio-preferences'){
      if(!user?.id)throw fail('请先进入自己的书房。',401);
      if(req.method==='GET')send(200,await bookAudioPreferences.get(user));
      else if(req.method==='POST'){if(req.headers['x-reader-owner']!==user.id)throw fail('账户已切换，请重新进入书房。',409);send(200,await bookAudioPreferences.set(user,body));}
      else throw fail('不支持这个请求',405);return true;
    }
    if(p==='/api/auth/session'&&req.method==='GET'){
      const capabilities=auth.capabilities?await auth.capabilities():{email:auth.emailAvailable,providers:{google:false,apple:false},otp:{digits:6,expiresIn:600,retryAfter:60}};
      // Host only hides unusable OAuth buttons; it never authorizes a web origin.
      const canonicalHost=publicOrigin&&req.headers.host===new URL(publicOrigin).host;
      const providers=publicOrigin&&!canonicalHost?{google:false,apple:false}:capabilities.providers;
      const pairingAvailable=publicOrigin?.startsWith('https://')&&auth.pairing&&(clientPlatform==='ios'||canonicalHost);
      send(200,{user:await visibleUser(user),emailAvailable:capabilities.email,passwordAvailable:capabilities.password===true,providers,...(typeof auth.beginNativeOAuth==='function'?{nativeOAuth:{version:1}}:{}),...(pairingAvailable?{pairing:{version:1}}:{}),otp:capabilities.otp,localAvailable:localAllowed,translationAvailable:library.translationAvailable,continuousTranslationAvailable:!!continuousTranslation,directUpload:!!dataStore?.beginUpload,documentJobs:true,documentChunks:true,pdfOcrAvailable:!!provider,readingPreferences:user?await library.getReadingPreferences(user):null,billing:{enabled:billing.enabled&&!statisticsOnly,usagePolicy:statisticsOnly?'beta':'metered',statisticsOnly,mode:billing.mode,prices:{translation:1000000,conversation:4000000,annotation:4000000},unitsPerPoint:1000000},preferenceMemory:user?await library.getPreferenceMemory(user):null});return true;
    }
    if(p==='/api/auth/identities'&&req.method==='GET'){
      if(typeof auth.identitiesFor!=='function')throw fail('账号绑定服务正在更新，请稍后重试。',503);
      send(200,await auth.identitiesFor(token,req.headers['x-reader-owner']));return true;
    }
    if(p==='/api/auth/native/start'&&req.method==='POST'){
      if(typeof auth.beginNativeOAuth!=='function')throw fail('原生登录服务正在更新，请稍后重试。',503);
      send(200,await auth.beginNativeOAuth(token,body,req.headers['x-reader-owner']));return true;
    }
    if(p==='/api/auth/native/exchange'&&req.method==='POST'){
      if(typeof auth.exchangeNativeOAuth!=='function')throw fail('原生登录服务正在更新，请稍后重试。',503);
      const session=await auth.exchangeNativeOAuth(token,body,req.headers['x-reader-owner']);setSession(session.token);send(200,{user:session.user});return true;
    }
    if(p==='/api/auth/native/cancel'&&req.method==='POST'){
      if(typeof auth.cancelNativeOAuth!=='function')throw fail('原生登录服务正在更新，请稍后重试。',503);
      await auth.cancelNativeOAuth(body?.transactionId);send(200,{cancelled:true});return true;
    }
    if(p==='/api/account/preference-memory'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user)throw fail('请先进入自己的书房',401);
      if(req.method==='GET'){send(200,await library.getPreferenceMemory(user));return true;}
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      send(200,await library.changePreferenceMemory(user,body,body?.action==='onboarding'?'onboarding':'settings'));return true;
    }
    if(p==='/api/account/reading-preferences'){
      res.setHeader('Cache-Control','private, no-store');
      // GET is read-only and creates no state; guests only ever see an empty view.
      if(req.method==='GET'){send(200,user?await library.getReadingPreferences(user):{revision:0,updatedAt:null,preferences:null});return true;}
      send(200,await library.saveReadingPreferences(user,body));return true;
    }
    if(p==='/api/account/ui-preferences'){
      res.setHeader('Cache-Control','private, no-store');
      // Both methods need the signed-in account. GET is read-only, may omit the
      // owner header and creates no state; a present header must still match.
      // POST is a strict owner-scoped write under the shared Origin/CSRF bound.
      if(!user)throw fail('请先进入自己的书房',401);
      if(req.method==='GET'){
        if(req.headers['x-reader-owner']&&req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
        send(200,await uiPreferences.get(user));return true;
      }
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      send(200,await uiPreferences.save(user,body));return true;
    }
    if(p==='/api/account/observability'||p==='/api/account/observability/events'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user)throw fail('请先进入自己的书房',401);
      if(p==='/api/account/observability'&&req.method==='GET'){send(200,await observability.config(user));return true;}
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      if(p.endsWith('/events'))send(202,await observability.accept(user,body));
      else send(200,await observability.setConsent(user,body));
      return true;
    }
    if(p==='/api/account/profile'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await profile.get(user));return true;}
    if(p==='/api/account/profile'&&req.method==='POST'){send(200,await profile.save(user,body));return true;}
    if(p==='/api/account/export/manifest'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await library.exportManifest(user,{accountData:true}));return true;}
    if(p==='/api/account/export'||p==='/api/account/settings/export'){
      if(req.method!=='GET')throw fail('不支持这个请求',405);
      if(!user)throw fail('请先登录',401);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前账号',409);
      const settings=portableExportContent({kind:'leafhour-settings',schemaVersion:1,exportedAt:new Date().toISOString(),profile:await profile.get(user),reading:await library.getReadingPreferences(user),preferenceMemory:await library.getPreferenceMemory(user),interface:await uiPreferences.get(user),privacy:await observability.config(user),externalMcpServers:await connectors.list(user)});
      const value=p==='/api/account/settings/export'?settings:portableExportContent({kind:'leafhour-account-data',schemaVersion:1,settings,libraryChat:await chat.exportLibraryHistory(user),notebookWorkspace:await readingWorkspace.exportState(user),readingPlans:await readingPlans.exportState(user),dailyReading:await dailyReading.view(user),people:await people.exportPersonalData(user)});
      assertPortableContent(value);res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Disposition','attachment; filename="'+(p.includes('/settings/')?'leafhour-settings':'leafhour-account-data')+'.json"');await sendChat(200,value);return true;
    }
    if(p==='/api/account/mcp-server'){
      if(req.method!=='GET')throw fail('不支持这个请求',405);
      if(!user)throw fail('请先登录',401);
      const applications=new Map((await remoteMcp.applications(user)).map(row=>[row.grantId,row])),books=new Map((await library.list(user)).map(book=>[book.bookId,book]));
      const allGrants=await library.grants(user);
      const grants=allGrants.filter(grant=>!grant.scopes.includes('daily:deliver')&&!grant.scopes.includes('article:import')).map(grant=>{
        const application=applications.get(grant.id),book=books.get(grant.bookId),title=book?.title;
        return {...grant,applicationName:application?.clientName||null,applicationNameVerified:false,bookTitle:typeof title==='string'?title:title?.en||title?.zh||null,...(application?{expiresAt:new Date(Math.min(Date.parse(grant.expiresAt),Date.parse(application.expiresAt))).toISOString()}: {})};
      });
      const articles=publicOrigin?.startsWith('https://')?{articleImportUrl:publicOrigin+'/api/mcp/articles',articleGrants:allGrants.filter(grant=>grant.scopes.includes('article:import'))}:{};
      res.setHeader('Cache-Control','private, no-store');send(200,{url:publicOrigin?publicOrigin+'/api/mcp':null,authentication:'OAuth 2.1',grants,...articles});return true;
    }
    if(p==='/api/account/mcp-connectors'||p.startsWith('/api/account/mcp-connectors/')){
      if(!user)throw fail('请先登录',401);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前账号',409);
      res.setHeader('Cache-Control','private, no-store');
      if(p==='/api/account/mcp-connectors'){
        if(req.method==='GET')send(200,{connections:await connectors.list(user)});
        else if(req.method==='POST')send(201,await connectors.add(user,body));else throw fail('不支持这个请求',405);
      }else{
        const match=p.match(/^\/api\/account\/mcp-connectors\/([a-f0-9-]{36})\/(tools|call|remove)$/);
        if(!match)throw fail('找不到这个连接',404);const [,id,action]=match;
        if(action==='tools'&&req.method==='GET')send(200,await connectors.tools(user,id));
        else if(action==='call'&&req.method==='POST')send(200,await connectors.call(user,id,body));
        else if(action==='remove'&&req.method==='POST')send(200,await connectors.remove(user,id));else throw fail('不支持这个请求',405);
      }return true;
    }
    if(p==='/api/auth/oauth'&&req.method==='POST'){
      if(typeof auth.beginOAuth!=='function')throw authFailure("auth.error.providerPreparing",'这个登录方式正在准备中',503);
      if(flowToken)await auth.cancelOAuth(flowToken);
      const flow=await auth.beginOAuth(body.provider,body.next);res.setHeader('Set-Cookie',setFlow(flow.transactionToken));send(200,{url:flow.authorizeUrl});return true;
    }
    if(p==='/api/auth/password'&&req.method==='POST'){if(typeof auth.signInPassword!=='function')throw authFailure("auth.error.passwordDisabled",'此书房尚未开启密码登录，可以使用验证码或本机书房',503);const session=await auth.signInPassword(body.email,body.password,{client:sessionClient(body.client)});setSession(session.token);send(200,{user:session.user});return true;}
    if(p==='/api/auth/password/setup'&&req.method==='POST'){if(typeof auth.setPassword!=='function')throw authFailure("auth.error.setupDisabled",'此书房尚未开启密码设置',503);send(200,await auth.setPassword(token,body.password,body.setupToken));return true;}
    if(['/api/auth/code','/api/auth/verify'].includes(p)&&req.method==='POST'){
      const purpose=authPurpose(body.purpose);if(purpose!=='login'&&typeof auth.setPassword!=='function')throw authFailure("auth.error.setupDisabled",'此书房尚未开启密码设置',503);
      if(p==='/api/auth/code'){send(200,await auth.requestCode(body.email,purpose));return true;}
      const session=await auth.verifyCode(body.email,body.code,purpose,{client:sessionClient(body.client)});setSession(session.token);send(200,{user:session.user,...(session.passwordSetup?{passwordSetup:true,passwordSetupToken:session.passwordSetupToken}:{})});return true;
    }
    if(p==='/api/auth/local'&&req.method==='POST'){if(!localAllowed)throw fail('本机书房只在本机模式可用',403);const session=await auth.localSession({client:sessionClient(body.client)});setSession(session.token);send(200,{user:session.user});return true;}
    if(p==='/api/library'&&req.method==='GET'){
      if(url.searchParams.get('view')==='account'){
        const desk=url.searchParams.get('desk')==='1';
        if(desk&&(!user?.id||req.headers['x-reader-owner']!==user.id))throw fail('请重新核对当前书房账户',409);
        res.setHeader('Cache-Control','private, no-store');
        const snapshot=await library.accountShelf(user,{desk});
        send(200,{...snapshot,user:await visibleUser(user)});return true;
      }
      const view=await shelfView(user,owner=>library.list(owner,{metadataOnly:url.searchParams.get('view')==='books'}));send(200,{books:view.books,user:await visibleUser(user),shelfRevision:view.revision});return true;
    }
    if(p==='/api/library/local-chat'||p.startsWith('/api/library/local-chat/')){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
      if(req.method==='POST'&&req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      if(p==='/api/library/local-chat'&&req.method==='GET'){send(200,{available:chat.local.available,source:'local-device'});return true;}
      const status=p.match(/^\/api\/library\/local-chat\/([A-Za-z0-9_-]{1,128})$/);
      if(status&&req.method==='GET'){send(200,await chat.local.view(user,status[1]));return true;}
      const tool=p.match(/^\/api\/library\/local-chat\/([A-Za-z0-9_-]{1,128})\/tools\/([A-Za-z0-9_-]{1,128})$/);
      if(tool&&req.method==='POST'){send(200,await chat.local.submitTool(user,tool[1],tool[2],body));return true;}
      const cancel=p.match(/^\/api\/library\/local-chat\/([A-Za-z0-9_-]{1,128})\/cancel$/);
      if(cancel&&req.method==='POST'){const turn=await chat.local.cancel(user,cancel[1]);if(turn.status==='cancelled')await creditGate.cancel(user,'conversation',LOCAL_CHAT_ID,cancel[1]);send(200,turn);return true;}
      if(p!=='/api/library/local-chat')throw fail('找不到这个本机对话操作',404);
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(!String(req.headers.accept||'').split(',').some(value=>value.trim()==='application/x-ndjson'))throw fail('本机对话需要流式连接',406);
      const frame=value=>{
        if(res.destroyed||res.writableEnded)return;
        if(!res.headersSent){res.writeHead(200,{'Content-Type':'application/x-ndjson; charset=utf-8','Cache-Control':'private, no-store, no-transform','X-Accel-Buffering':'no'});res.flushHeaders?.();}
        res.write(JSON.stringify(value)+'\n');
      };
      try{
        const result=await creditGate.run({user,action:'conversation',bookId:LOCAL_CHAT_ID,input:body,execute:input=>chat.local.send(user,input,{onProgress:frame,onToolRequest:frame})});
        frame({type:'result',turn:result});res.end();
      }catch(error){
        if(!res.headersSent)throw error;
        queueFault(requestState,error);frame({type:'error',status:error.status||500,...(error.billingOperation?{billingOperation:error.billingOperation}:{})});res.end();
      }
      return true;
    }
    if(p==='/api/library/chat'||p.startsWith('/api/library/chat/')){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
      if(req.method==='POST'&&req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      if(p==='/api/library/chat/export'&&req.method==='GET'){await sendChat(200,await chat.exportLibraryHistory(user));return true;}
      if(p==='/api/library/chat'&&req.method==='GET'){await sendChat(200,await chat.viewLibrary(user));return true;}
      const cancel=p.match(/^\/api\/library\/chat\/([A-Za-z0-9_-]{1,120})\/cancel$/);
      if(cancel&&req.method==='POST'){const result=await chat.cancelLibrary(user,cancel[1]);if(result.status==='cancelled')await creditGate.cancel(user,'conversation',LIBRARY_CHAT_ID,cancel[1]);await sendChat(200,result);return true;}
      if(p!=='/api/library/chat')throw fail('找不到这个对话操作',404);
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      const streaming=String(req.headers.accept||'').split(',').some(value=>value.trim()==='application/x-ndjson');
      const frame=value=>{
        if(res.destroyed||res.writableEnded)return;
        if(!res.headersSent){res.writeHead(200,{'Content-Type':'application/x-ndjson; charset=utf-8','Cache-Control':'private, no-store, no-transform','X-Accel-Buffering':'no'});res.flushHeaders?.();}
        res.write(JSON.stringify(value)+'\n');
      };
      try{
        const result=await creditGate.run({user,action:'conversation',bookId:LIBRARY_CHAT_ID,input:body,execute:input=>chat.sendLibrary(user,input,{clientPlatform:recordPlatform,operationId:requestState.operationId,readingRecordTimeZone:req.headers['x-leafhour-time-zone'],authorizeReadingRecords,...(streaming?{onProgress:frame}:{}),authorizeImage:async()=>(await auth.userFor(token))?.id===user.id,authorizePeople:async()=>(await auth.userFor(token))?.id===user.id})});
        if(result?.status==='failed')domainOutcome(user,{name:'chat_failed',properties:{page:'library',stage:'chat',outcome:'failure',errorKind:'internal'}},{operationId:requestState.operationId,dedupKey:'library-chat-failed:'+result.id});
        if(streaming){frame({type:'result',turn:result});res.end();}else await sendChat(200,result);
      }catch(error){
        if(!res.headersSent)throw error;
        queueFault(requestState,error);frame({type:'error',status:error.status||500,...(error.billingOperation?{billingOperation:error.billingOperation}:{})});res.end();
      }
      return true;
    }
    if(p==='/api/library/reflections'||p==='/api/library/shelf/add'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('Sign in to your library',401);
      if(req.method==='POST'){
        if(req.headers['x-reader-owner']!==user.id)throw fail('Account changed',409);
        const result=p.endsWith('/add')?await library.addToShelf(user,body):await library.reflections.change(user,body);
        send(200,result);return true;
      }
      if(req.method==='GET'&&p==='/api/library/reflections'){
        const filter=reflectionQuery(url.searchParams);
        send(200,await library.reflections.list(user,filter));return true;
      }
      throw fail('Method not supported',405);
    }
    if(p==='/api/library/pins'&&req.method==='POST'){send(200,await library.setShelfPins(user,body));return true;}
    if(p==='/api/library/order'&&req.method==='POST'){send(200,await library.reorderShelf(user,body));return true;}
    if(p==='/api/library/trash'&&req.method==='GET'){send(200,await shelfView(user,library.trash));return true;}
    if(p==='/api/library/notebook'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await library.notebookPage(user,{readSavedAnnotations:chat.annotations.savedForNotebook,cursor:url.searchParams.get('cursor'),limit:url.searchParams.has('limit')?Number(url.searchParams.get('limit')):12}));return true;}
    if(p==='/api/library/arrival'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await library.arrival(user,{timeZone:url.searchParams.get('timeZone')}));return true;}
    if(p==='/api/library/discussion'&&req.method==='POST'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('请先进入自己的书房',401);
      if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      const controller=new AbortController(),cancel=()=>{if(!res.writableEnded)controller.abort();};
      res.once('close',cancel);
      try{
        const result=await sponsored(user,'companion',()=>chat.discussion(user,body,{signal:controller.signal,
          authorizeRecords:authorizeReadingRecords,authorizeAI:()=>privacy.assert(user,'readingAI')}));
        if(result.context&&!await authorizeReadingRecords())throw fail('阅读记录访问已结束',403);
        if(!res.destroyed)send(200,result);
      }catch(error){
        if(!res.destroyed)throw fail('暂时无法准备讨论点',[400,401,403,409,428,429].includes(error?.status)?error.status:502);
      }finally{res.removeListener('close',cancel);}
      return true;
    }
    if(p==='/api/library/reading-summary'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await library.readingSummary(user,{month:url.searchParams.get('month'),timeZone:url.searchParams.get('timeZone')}));return true;}
    const plansRoute=p.match(/^\/api\/library\/reading-plans(?:\/([A-Za-z0-9_-]{1,128}))?$/);
    if(plansRoute){
      res.setHeader('Cache-Control','private, no-store');
      if(!user?.id||user.is_anonymous)throw fail('请先登录自己的书房',401);
      const id=plansRoute[1];
      if(req.method==='GET')send(200,id?await readingPlans.get(user,id):url.searchParams.get('panel')==='1'?await readingPlans.panel(user,url.searchParams.get('plan')):{plans:await readingPlans.list(user)});
      else if(req.method==='POST'){
        if(req.headers['x-reader-owner']!==user.id)throw fail('账户已切换，请重新进入书房',409);
        send(id?200:201,id?await readingPlans.change(user,id,body):await readingPlans.create(user,body));
      }else throw fail('不支持这个请求',405);
      return true;
    }
    if(p.startsWith('/api/library/notebook-workspace')&&!user?.id)throw fail('Authentication required',401);
    if(p==='/api/library/notebook-workspace'){
      res.setHeader('Cache-Control','private, no-store');
      if(req.method==='GET')send(200,await readingWorkspace.view(user));else if(req.method==='POST')send(200,await readingWorkspace.change(user,body));else throw fail('Unsupported method',405);return true;
    }
    if(p==='/api/library/notebook-workspace/analysis-status'&&req.method==='POST'){
      res.setHeader('Cache-Control','private, no-store');
      send(200,await readingWorkspace.analysisStatus(user,body));return true;
    }
    if(p==='/api/library/notebook-workspace/analyze'&&req.method==='POST'){
      const controller=new AbortController(),cancel=()=>{if(!res.writableEnded)controller.abort();};res.once('close',cancel);
      try{send(200,await sponsored(user,'notebook',()=>readingWorkspace.analyze(user,body,{signal:controller.signal,authorize:()=>auth.userFor(token)})));}catch(error){throw fail('Note analysis could not finish',[400,401,403,404,409,413,429,503].includes(error?.status)?error.status:502);}finally{res.removeListener('close',cancel);}return true;
    }
    if(p==='/api/library/notebook-workspace/export'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await readingWorkspace.exportState(user));return true;}
    if(p==='/api/library/notebook-workspace/import'&&req.method==='POST'){send(200,await readingWorkspace.importState(user,body));return true;}
    if(p==='/api/library/activity'&&req.method==='GET'){send(200,await library.readingActivity(user,{month:url.searchParams.get('month'),timeZone:url.searchParams.get('timeZone')}));return true;}
    if(p==='/api/library/mcp-setup'&&req.method==='GET'){
      if(!user)throw fail('请先进入自己的书房',401);
      if(hostedMcp){const sourceCommit=env.VERCEL_GIT_COMMIT_SHA;if(typeof sourceCommit!=='string'||!/^[a-f0-9]{40}$/.test(sourceCommit))throw fail('线上版本尚未准备好，请稍后重新读取接入配置。',503);send(200,{hosted:true,serviceUrl:publicOrigin,sourceCommit});return true;}
      if(!localAllowed)throw fail('本机接入配置只能在运行 Leafhour 的电脑上读取。远程接入尚未支持。',403);
      const loopback=req.socket.localAddress==='::1'?'[::1]':'127.0.0.1';
      send(200,{command:process.execPath,args:[path.join(root,'server/mcp.mjs')],serviceUrl:'http://'+loopback+':'+req.socket.localPort});return true;
    }
    if(p==='/api/library/pdf-upload/start'&&req.method==='POST'){const result=await ingestionUpload.start(user,body);if(result.job)await ingestionRunner.enqueue(user,result.job.id);send(201,result);return true;}
    const partUpload=p.match(/^\/api\/library\/pdf-upload\/([-a-z0-9]{36})\/(part|target|commit|complete)$/);
    if(partUpload&&req.method==='POST'){const result=partUpload[2]==='complete'?await ingestionUpload.complete(user,partUpload[1]):await ingestionUpload[partUpload[2]](user,partUpload[1],body);if(partUpload[2]==='complete')await ingestionRunner.enqueue(user,result.id);send(200,result);return true;}
    if(p==='/api/library/ingestion'&&req.method==='GET'){const jobs=await ingestion.list(user);for(const job of jobs)if(['preparing','running','publishing'].includes(job.state))await ingestionRunner.enqueue(user,job.id);send(200,{jobs});return true;}
    const importCover=p.match(/^\/api\/library\/ingestion\/([-a-z0-9]{36})\/cover$/);
    if(importCover&&req.method==='GET'){const cover=await ingestion.cover(user,importCover[1]);res.setHeader('Content-Type',cover.mimeType);res.setHeader('Cache-Control','private, no-store');res.end(cover.bytes);return true;}
    const ingestRoute=p.match(/^\/api\/library\/ingestion\/([-a-z0-9]{36})(?:\/(advance|cancel|resume|consent|preview))?$/);
    if(ingestRoute){const [,id,action]=ingestRoute;if(req.method==='GET'&&action==='preview')send(200,await ingestion.preview(user,id));else if(req.method==='GET'&&!action)send(200,await ingestion.view(user,id));else if(req.method==='POST'&&action&&action!=='preview'){const result=action==='consent'?await ingestion.consent(user,id,body):await ingestion[action](user,id);await ingestionRunner.enqueue(user,id);send(200,result);}else throw fail('不支持这个请求',405);return true;}
    if(p==='/api/library/upload/start'&&req.method==='POST'){
      if(!dataStore?.beginUpload)throw fail('此书房使用本机上传',404);
      send(201,await dataStore.beginUpload(user,body));return true;
    }
    if(p==='/api/library/upload/duplicate'&&req.method==='POST'){send(200,{duplicate:await library.findDuplicate(user,body)});return true;}
    if(p==='/api/library/upload/complete'&&req.method==='POST'){
      if(!dataStore?.completeUpload)throw fail('此书房使用本机上传',404);
      if(body.defer===true&&body.duplicatePolicy&&body.duplicatePolicy!=='keep')throw fail('请使用即时入库处理这次重复文件选择');
      const result=await dataStore.completeUpload(user,body.id,library,{...(body.defer===true?{ingestion}:{}),duplicatePolicy:body.duplicatePolicy,operationId:body.operationId});if(body.defer===true&&result.id)await ingestionRunner.enqueue(user,result.id);send(body.defer===true?202:201,body.receiptOnly===true&&body.defer!==true?{bookId:result.bookId,contentVersion:result.contentVersion}:result);return true;
    }
    if(p==='/api/library/upload'&&req.method==='POST'){
      if(!user)throw fail('请先进入自己的书房',401);if(typeof body.base64!=='string'||!body.base64.length||body.base64.length>Math.ceil(documentByteLimit(body.filename)/3)*4||!/^[A-Za-z0-9+/]*={0,2}$/.test(body.base64))throw fail('文件编码不正确');
      if(body.defer===true&&body.duplicatePolicy&&body.duplicatePolicy!=='keep')throw fail('请使用即时入库处理这次重复文件选择');
      const input={filename:body.filename,bytes:Buffer.from(body.base64,'base64'),duplicatePolicy:body.duplicatePolicy,operationId:body.operationId};
      if(body.defer===true){const job=await ingestion.prepareDocument(user,input);await ingestionRunner.enqueue(user,job.id);send(202,job);}else{const result=await library.importDocument(user,input);send(201,body.receiptOnly===true?{bookId:result.bookId,contentVersion:result.contentVersion}:result);}return true;
    }
    if(p==='/api/library/restore/start'&&req.method==='POST'){send(201,await portability.start(user,body));return true;}
    const restoreOperation=p.match(/^\/api\/library\/restore\/([a-f0-9-]{36})\/(part|commit|cancel)$/);
    if(restoreOperation&&req.method==='POST'){const [,id,action]=restoreOperation;send(200,await portability[action](user,id,body));return true;}
    if(p==='/api/library/export'&&req.method==='GET'){res.setHeader('Content-Disposition','attachment; filename="leafhour-library.json"');await sendChat(200,await portability.exportLibrary(user,{includeAudio:url.searchParams.get('audio')==='1'}));return true;}
    if(p==='/api/library/export/manifest'&&req.method==='GET'){
      res.setHeader('Cache-Control','private, no-store');
      send(200,await library.exportManifest(user,{selection:url.searchParams.get('view')==='selection'}));return true;
    }
    if(p==='/api/library/import'&&req.method==='POST'){send(200,await portability.restoreLibrary(user,body));return true;}
    if(p==='/api/library/validate'&&req.method==='POST'){send(200,await portability.validateRestore(user,body));return true;}
    if(p==='/api/library/grants'){if(req.method==='GET')send(200,{grants:(await library.grants(user)).filter(grant=>grant.bookId!==null)});else send(201,await library.createGrant(user,body));return true;}
    const revoke=p.match(/^\/api\/library\/grants\/([^/]+)\/revoke$/);if(revoke&&req.method==='POST'){send(200,await library.revokeGrant(user,revoke[1]));return true;}
    if(p==='/api/library/daily-reading'||p==='/api/library/daily-reading/presence'||p==='/api/library/daily-reading/pause'||p==='/api/library/daily-reading/resume'||p==='/api/library/daily-reading/test'){
      res.setHeader('Cache-Control','private, no-store');
      if(!user)throw fail('请先进入自己的书房',401);if(req.headers['x-reader-owner']!==user.id)throw fail('请重新核对当前书房账户',409);
      if(req.method==='GET'&&p==='/api/library/daily-reading'){send(200,await dailyReading.view(user));return true;}
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(p==='/api/library/daily-reading'){send(200,await dailyReading.configure(user,body));return true;}
      {
        if(p==='/api/library/daily-reading/presence'){send(200,await dailyReading.reportPresence(user,body,{receivedAt:presenceReceivedAt}));return true;}
        if(p==='/api/library/daily-reading/pause'){send(200,await dailyReading.pause(user,body));return true;}
        if(p==='/api/library/daily-reading/resume'){send(200,await dailyReading.resume(user,body));return true;}
        send(200,await dailyReading.requestTest(user,body));return true;
      }
    }
    const gift=p.match(/^\/api\/book-gifts\/([A-Za-z0-9_-]{43})(?:\/(download|download-part|accept|revoke))?$/);
    if(gift){
      const [,giftToken,action]=gift;res.setHeader('Cache-Control','private, no-store');res.setHeader('Referrer-Policy','no-referrer');
      if(!action&&req.method==='GET'){send(200,await gifts.view(giftToken));return true;}
      if(action==='download'&&req.method==='GET'){const backup=await gifts.download(giftToken);if(Buffer.byteLength(JSON.stringify(backup))>3*1024*1024)throw fail('这份阅读包较大，请从赠书信页面分段下载',413);res.setHeader('Content-Disposition','attachment; filename="leafhour-book-gift.json"');send(200,backup);return true;}
      if(action==='download-part'&&req.method==='GET'){send(200,await gifts.downloadPart(giftToken,{offset:Number(url.searchParams.get('offset')||0),snapshot:url.searchParams.get('snapshot')}));return true;}
      if(action==='accept'&&req.method==='POST'){send(200,await gifts.accept(user,giftToken));return true;}
      if(action==='revoke'&&req.method==='POST'){send(200,await gifts.revoke(user,giftToken));return true;}
    }
    if(p==='/api/library/reading-guide'){
      if(req.method!=='POST')throw fail('不支持这个请求',405);
      if(!user?.id||user.is_anonymous)throw fail('请先登录以准备阅读前导',401);
      res.setHeader('Cache-Control','private, no-store');
      const {action='ensure',...target}=body||{};
      if(!['view','ensure','retry'].includes(action))throw fail('阅读前导操作不正确');
      // Reading a cached/in-flight attempt never starts a model or billing meter.
      // Disconnecting a view does not cancel an already accepted book preparation.
      if(action==='view')send(200,await readingGuides.view(user,target));
      else send(200,await sponsored(user,'reading-guide',()=>readingGuides.ensure(user,target,{retry:action==='retry',authorize:async()=>(await auth.userFor(token))?.id===user?.id})));
      return true;
    }
    const match=p.match(/^\/api\/library\/books\/([^/]+)(?:\/(.+))?$/);
    if(match){const [,id,action]=match;
      const runAction=action?.match(/^translation-run(?:\/(preview|pause|resume|stop))?$/);
      if(runAction){
        res.setHeader('Cache-Control','private, no-store');
        if(!user||user.is_anonymous)throw fail('请先进入自己的书房',401);
        if(!continuousTranslation)throw fail('连续翻译暂不可用',503);
        const operation=runAction[1];
        if(req.method==='GET'&&!operation)send(200,await continuousTranslation.view(user,id,url.searchParams.get('chapterId'),url.searchParams.get('revision')));
        else if(req.method==='GET'&&operation==='preview')send(200,await continuousTranslation.preview(user,id,Object.fromEntries(url.searchParams)));
        else if(req.method==='POST'&&!operation)send(202,await continuousTranslation.start(user,id,body));
        else if(req.method==='POST'&&['pause','resume','stop'].includes(operation))send(200,await continuousTranslation[operation](user,id,body.id));
        else throw fail('不支持这个请求',405);
        return true;
      }
      if(action==='introduction'){
        res.setHeader('Cache-Control','private, no-store');
        if(req.method==='GET')send(200,await bookIntroductions.view(user,id));
        else if(req.method==='POST'){
          const controller=new AbortController(),cancel=()=>{if(!res.writableEnded)controller.abort();};res.once('close',cancel);
          try{send(200,await sponsored(user,'introduction',()=>bookIntroductions.generate(user,id,body,{authorize:async()=>(await auth.userFor(token))?.id===user?.id,signal:controller.signal})));}finally{res.removeListener('close',cancel);}
        }
        else throw fail('不支持这个请求',405);
        return true;
      }
      if(action==='draft-anchors'&&req.method==='GET'){
        if(!user)throw fail('请先进入自己的书房',401);
        if(req.headers['x-reader-owner']!==user.id)throw fail('账户已切换，请重新进入书房。',409);
        res.setHeader('Cache-Control','private, no-store');send(200,await library.draftAnchors(user,id));return true;
      }
      if(action==='source-review'&&req.method==='GET'){send(200,await library.sourceReview(user,id));return true;}
      if(action==='source-evidence'&&req.method==='GET'){send(200,await library.sourceEvidence(user,id,{passageId:url.searchParams.get('passageId'),...(url.searchParams.has('page')?{page:Number(url.searchParams.get('page'))}:{})}));return true;}
      if(action==='source-revisions'&&req.method==='POST'){const result=await library.createSourceRevision(user,id,body);send(201,{...result,book:{bookId:result.book.bookId,contentVersion:result.book.contentVersion,title:result.book.title}});return true;}
      if(action==='source-anchors/resolve'&&req.method==='POST'){send(200,await library.resolveSourceAnchor(user,id,body));return true;}
      if(action==='archive'&&req.method==='POST'){send(200,await library.archiveBook(user,id,body));return true;}
      if(action==='restore'&&req.method==='POST'){send(200,await library.restoreBook(user,id,body));return true;}
      if(action==='gifts'&&req.method==='POST'){send(201,await gifts.create(user,id,body));return true;}
      if(action==='gifts'&&req.method==='GET'){send(200,{gifts:await gifts.list(user,id)});return true;}
      // Preparing a quotation only stages a private, owner-bound suggestion; it
      // never publishes a link and the sealing endpoint alone creates a gift.
      if(action==='gift-quote'&&req.method==='POST'){send(200,await sponsored(user,'gift-quote',()=>giftQuotes.prepare(user,id)));return true;}
      if(action?.startsWith('audio/'))return audioRoutes.handle({req,res,url,user,bookId:id,action:action.slice(6),body,send:sendChat});
      if(['native-copy','native-copy/part','native-copy/verify'].includes(action)){
        res.setHeader('Cache-Control','private, no-store');
        if(req.method!=='GET')throw fail('不支持这个请求',405);
        if(action==='native-copy'){send(200,await library.nativeCopy(user,id));return true;}
        const archive=url.searchParams.get('archive');
        if(action==='native-copy/verify'){send(200,await library.verifyNativeCopy(user,id,{archive}));return true;}
        const rawOffset=url.searchParams.get('offset'),offset=/^(?:0|[1-9][0-9]*)$/.test(rawOffset||'')?Number(rawOffset):NaN;
        const part=await library.nativeCopyPart(user,id,{archive,offset});
        res.statusCode=200;res.setHeader('Content-Type','application/octet-stream');res.setHeader('X-Content-Type-Options','nosniff');res.setHeader('Content-Length',part.bytes.length);res.end(part.bytes);return true;
      }
      if(action==='document-export'&&req.method==='GET'){send(200,await library.bookTransfer(user,id));return true;}
      if(action==='content-part'&&req.method==='GET'){send(200,await library.bookTransfer(user,id,Number(url.searchParams.get('offset')),url.searchParams.get('snapshot')));return true;}
      if(!action&&req.method==='GET'){const book=await library.getBook(user,id);if(req.headers['x-reader-book-transfer']==='1'&&Buffer.byteLength(JSON.stringify(book))>3000000&&(dataStore||Buffer.byteLength(JSON.stringify(book))<=96*1024*1024)){res.setHeader('X-Reader-Book-Transfer','parts');send(200,await library.bookTransfer(user,id));}else send(200,book);return true;}
      if(action==='preview'&&req.method==='GET'){
        const book=await library.getBook(user,id),excerpt=roomExcerpt(book,url.searchParams.get('passageId')||undefined);
        let question=null;
        if(user){try{question=latestRoomQuestion(book,await library.records(user,id));}catch{/* An optional personal slip must not hide a readable source excerpt. */}}
        send(200,{...excerpt,question});return true;
      }
      if(action==='companion'&&req.method==='GET'){send(200,await chat.companion.view(user,id));return true;}
      if(action==='companion'&&req.method==='POST'){send(200,await chat.companion.configure(user,id,body));return true;}
      if(action==='companion/observe'&&req.method==='POST'){send(200,await chat.companion.observe(user,id,body));return true;}
      if(action==='companion/messages'&&req.method==='POST'){send(200,await sponsored(user,'companion',()=>chat.companion.generate(user,id,body,{authorize:async()=>(await auth.userFor(token))?.id===user?.id,operationId:requestState.operationId})));return true;}
      if(action==='chat/scope'&&req.method==='POST'){send(200,await chat.configureScope(user,id,body));return true;}
      if(action==='chat'&&req.method==='GET'){await sendChat(200,await chat.view(user,id,{passageId:url.searchParams.get('passageId')||undefined}));return true;}
      if(action==='chat'&&req.method==='POST'){
        const streaming=String(req.headers.accept||'').split(',').some(value=>value.trim()==='application/x-ndjson');
        const frame=value=>{
          if(res.destroyed||res.writableEnded)return;
          if(!res.headersSent){res.writeHead(200,{'Content-Type':'application/x-ndjson; charset=utf-8','Cache-Control':'private, no-store, no-transform','X-Accel-Buffering':'no'});res.flushHeaders?.();}
          res.write(JSON.stringify(value)+'\n');
        };
        try{
          const result=await creditGate.run({user,action:'conversation',bookId:id,input:body,execute:input=>chat.send(user,id,input,{clientPlatform:recordPlatform,operationId:requestState.operationId,readingRecordTimeZone:req.headers['x-leafhour-time-zone'],authorizeReadingRecords,...(streaming?{onProgress:frame}:{}),authorizeImage:async()=>(await auth.userFor(token))?.id===user.id,authorizePeople:async()=> (await auth.userFor(token))?.id===user.id})});
          if(result?.status==='failed')domainOutcome(user,{name:'chat_failed',properties:{page:'reader',stage:'chat',outcome:'failure',errorKind:'internal'}},{operationId:requestState.operationId,dedupKey:'chat-failed:'+result.id});
          if(streaming){frame({type:'result',turn:result});res.end();}else await sendChat(200,result);
        }catch(error){
          if(!res.headersSent)throw error;
          queueFault(requestState,error);
          frame({type:'error',status:error.status||500,...(error.billingOperation?{billingOperation:error.billingOperation}:{})});res.end();
        }
        return true;
      }
      const cancelChat=action?.match(/^chat\/([^/]+)\/cancel$/);if(cancelChat&&req.method==='POST'){const result=await chat.cancel(user,id,cancelChat[1]);if(result.status==='cancelled')await creditGate.cancel(user,'conversation',id,cancelChat[1]);await sendChat(200,result);return true;}
      // GET-195 web API: same owner/session/CSRF gates as the other library
      // routes. The authorize delegate re-reads the actual auth user for the
      // captured session token; request bodies never carry owner identity.
      if(action==='annotations'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await chat.annotations.view(user,id));return true;}
      if(action==='annotations/explain'&&req.method==='POST'){
        res.setHeader('Cache-Control','private, no-store');
        const controller=new AbortController(),stop=()=>{if(!res.writableEnded)controller.abort();};res.once('close',stop);
        if(req.aborted||res.destroyed)controller.abort();
        try{send(200,await creditGate.run({user,action:'annotation',bookId:id,input:body,signal:controller.signal,execute:input=>chat.annotations.explain(user,id,input,{authorize:async()=>(await auth.userFor(token))?.id===user?.id,signal:controller.signal})}));}finally{res.removeListener('close',stop);}
        return true;
      }
      const saveExplanation=action?.match(/^annotations\/threads\/([A-Za-z0-9_-]{1,128})\/messages\/([A-Za-z0-9_-]{1,128})\/save$/);
      if(saveExplanation&&req.method==='POST'){
        res.setHeader('Cache-Control','private, no-store');
        send(200,await chat.annotations.saveExplanation(user,id,saveExplanation[1],saveExplanation[2],body));return true;
      }
      const cancelAnnotation=action?.match(/^annotations\/requests\/([A-Za-z0-9_-]{1,128})\/cancel$/);if(cancelAnnotation&&req.method==='POST'){res.setHeader('Cache-Control','private, no-store');const result=await chat.annotations.cancel(user,id,cancelAnnotation[1]);if(result.request?.status==='cancelled'||result.status==='cancelled')await creditGate.cancel(user,'annotation',id,cancelAnnotation[1]);send(200,result);return true;}
      const removeAnnotation=action?.match(/^annotations\/threads\/([A-Za-z0-9_-]{1,128})\/remove$/);if(removeAnnotation&&req.method==='POST'){res.setHeader('Cache-Control','private, no-store');send(200,await chat.annotations.remove(user,id,removeAnnotation[1]));return true;}
      if(action==='portability-part'&&req.method==='GET'){send(200,await portability.exportPart(user,id,{offset:Number(url.searchParams.get('offset')||0),snapshot:url.searchParams.get('snapshot')}));return true;}
      if(action==='portability-original'&&req.method==='GET'){send(200,await portability.originalPart(user,id,{offset:Number(url.searchParams.get('offset')||0),sha256:url.searchParams.get('sha256')}));return true;}
      if(action==='export-part'&&req.method==='GET'){send(200,await portability.exportPart(user,id,{offset:Number(url.searchParams.get('offset')||0),snapshot:url.searchParams.get('snapshot')}));return true;}
      const sendReading=payload=>{
        if(url.searchParams.has('offset')){send(200,transferReading(payload,Number(url.searchParams.get('offset')),url.searchParams.get('snapshot')));return;}
        const bytes=Buffer.from(JSON.stringify(payload));
        if(bytes.length>3000000&&req.headers['x-reader-compression']==='gzip'){
          const packed=gzipSync(bytes,{level:9});
          // Keep even a base64-encoded bridge response below the hosted 4.5 MB ceiling.
          if(packed.length<=3200000){res.statusCode=200;res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('Content-Encoding','gzip');res.setHeader('Content-Length',packed.length);res.setHeader('Cache-Control','private, no-store');res.setHeader('Vary',[...new Set(String(res.getHeader?.('Vary')||'').split(',').map(v=>v.trim()).filter(Boolean).concat(['Accept-Encoding','X-Reader-Compression']))].join(', '));res.end(packed);return;}
        }
        if(bytes.length>3000000){res.setHeader('X-Reader-Book-Transfer','parts');send(200,transferReading(payload));}else send(200,payload);
      };
      if(action==='reading-manifest'&&req.method==='GET'){
        res.setHeader('Cache-Control','private, no-store');const manifest=await library.readingManifest(user,id);
        const tag='W/"'+createHash('sha256').update(JSON.stringify(manifest,(_key,value)=>value&&typeof value==='object'&&!Array.isArray(value)?Object.fromEntries(Object.entries(value).sort(([a],[b])=>a<b?-1:a>b?1:0)):value)).digest('hex')+'"';res.setHeader('ETag',tag);
        const matches=String(req.headers['if-none-match']||'').split(',').map(value=>value.trim());if(matches.some(value=>value.replace(/^W\//,'')===tag.replace(/^W\//,''))||matches.includes('*')){res.statusCode=304;res.end();return true;}
        sendReading(manifest);return true;
      }
      if(action==='reading'&&req.method==='GET'){sendReading(await library.readingView(user,id,{chapterId:url.searchParams.get('chapterId'),passageId:url.searchParams.get('passageId'),chapterOnly:url.searchParams.get('chapterOnly')==='1',preferChapter:url.searchParams.get('preferChapter')==='1',contentVersion:url.searchParams.get('contentVersion')}));return true;}
      const chapterRead=action?.match(/^chapters\/([A-Za-z0-9_.:-]{1,128})$/);
      if(chapterRead&&req.method==='GET'){sendReading(await library.readingChapter(user,id,chapterRead[1],url.searchParams.get('contentVersion'),{targetLanguage:url.searchParams.get('targetLanguage')??'zh'}));return true;}
      if(action==='cover'&&req.method==='GET'){const cover=await library.getCover(user,id);res.statusCode=200;res.setHeader('Content-Type',cover.mimeType);res.setHeader('Cache-Control','private, no-store');res.setHeader('X-Content-Type-Options','nosniff');res.setHeader('Content-Length',cover.bytes.length);res.end(cover.bytes);return true;}
      if(action==='original/range'&&req.method==='GET'){const part=await library.originalRange(user,id,{offset:Number(url.searchParams.get('offset')),length:Number(url.searchParams.get('length')),sha256:url.searchParams.get('sha256')});res.statusCode=206;res.setHeader('Content-Type','application/octet-stream');res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Length',part.bytes.length);res.setHeader('Content-Range','bytes '+part.offset+'-'+(part.offset+part.bytes.length-1)+'/'+part.total);res.end(part.bytes);return true;}
      if(action==='original/parts'&&req.method==='GET'){send(200,await library.originalParts(user,id));return true;}
      if(action==='original/info'&&req.method==='GET'){send(200,await library.originalInfo(user,id));return true;}
      if(action==='original'&&req.method==='GET'){if(dataStore?.signedBlob){const file=await library.originalDownload(user,id);res.statusCode=302;res.setHeader('Location',file.url+'&download=original.'+(['pdf','epub','txt','md'].includes(file.format)?file.format:'bin'));res.setHeader('Cache-Control','private, no-store');res.end();return true;}const file=await library.getOriginal(user,id);res.statusCode=200;res.setHeader('Content-Type','application/octet-stream');res.setHeader('Content-Disposition','attachment; filename="original.'+(['pdf','epub','txt','md'].includes(file.format)?file.format:'bin')+'"');res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Length',file.bytes.length);res.end(file.bytes);return true;}
      if(['records','records/export'].includes(action)&&req.method==='GET'){
        const records=await library.records(user,id);
        const response=action==='records'?{...records,sourcePositionOffsets:true}:records;
        if(action==='records'&&url.searchParams.get('notebook')==='1'){
          res.setHeader('Cache-Control','private, no-store');
          send(200,{...response,annotations:await chat.annotations.savedForNotebook(user,id)});
        }else send(200,response);
        return true;
      }
      if(['comments','questions'].includes(action)&&req.method==='POST'){send(201,await library.addComment(user,id,{...body,clientPlatform:body.clientPlatform??recordPlatform},action));return true;}
      const editRecord=action?.match(/^(comments|questions)\/([^/]+)\/edit$/);if(editRecord&&req.method==='POST'){send(200,await library.editComment(user,id,decodePersonalRecordId(editRecord[2]),body,editRecord[1]));return true;}
      if(action==='highlights'&&req.method==='POST'){send(201,await library.addHighlight(user,id,{...body,clientPlatform:body.clientPlatform??recordPlatform}));return true;}
      const removeHighlight=action?.match(/^highlights\/([A-Za-z0-9_-]{1,128})\/remove$/);if(removeHighlight&&req.method==='POST'){send(200,await library.removeHighlight(user,id,removeHighlight[1]));return true;}
      if(action==='progress'&&req.method==='POST'){send(200,await library.saveProgress(user,id,body));return true;}
      if(action==='reading-sessions'&&req.method==='POST'){send(201,await library.saveReadingSession(user,id,{...body,clientPlatform:body.clientPlatform??clientPlatform},{macClient}));return true;}
      if(action==='reading-milestones'&&req.method==='POST'){send(201,await library.recordReadingMilestone(user,id,{...body,clientPlatform:body.clientPlatform??recordPlatform}));return true;}
      if(action==='reading-goal'&&req.method==='POST'){send(200,await library.setReadingGoal(user,id,body));return true;}
      // Legacy callers send only passageId and stay compatible; batch callers
      // may pin the optional expected content version.
      if(action==='translate'&&req.method==='POST'){
        const controller=new AbortController(),cancel=()=>{if(!res.writableEnded)controller.abort();};res.once('close',cancel);if(res.destroyed)controller.abort();
        try{send(200,await creditGate.run({user,action:'translation',bookId:id,input:body,signal:controller.signal,execute:(input,generationReceipt)=>library.translate(user,id,input.passageId,{signal:controller.signal,...(input.fillMissing!==undefined?{fillMissing:input.fillMissing}:{}),...(input.sourceLanguage!==undefined?{sourceLanguage:input.sourceLanguage}:{}),...(input.targetLanguage!==undefined?{targetLanguage:input.targetLanguage}:{}),...(input.contentVersion!==undefined?{expectedContentVersion:input.contentVersion}:{}),...(generationReceipt?{generationReceipt,authorizeGeneration:async()=>{const op=await billing.operation({ownerId:user.id,operationId:generationReceipt.operationId});return op?.status==='running'&&Date.now()-Date.parse(op.startedAt||op.createdAt)<15*60*1000;}}:{})})}));}
        finally{res.removeListener('close',cancel);}
        return true;
      }
      if(action==='experiences'&&req.method==='GET'){const book=await library.getBook(user,id);send(200,{bookId:id,contentVersion:book.contentVersion,xrays:[],cards:[],invitations:[],states:{},echoes:[],echoAvailable:false});return true;}
      if(action==='experience-events'&&req.method==='POST'){await library.getBook(user,id);send(200,{accepted:0,reason:'本书尚未开启探索体验统计'});return true;}
      if(action==='records/import'&&req.method==='POST'){const book=await library.getBook(user,id);if(body?.bookId!==id||body.kind!=='marginalia-personal-records')throw fail('请选择这本书的记录包');send(200,await library.restoreLibrary(user,{kind:'marginalia-library',schemaVersion:1,books:[{book,records:body}]}));return true;}
      if(['echo','explain','experiences/export','experiences/import'].includes(action))throw fail('这本书的探索体验尚未接入，可以按段翻译并保存自己的笔记',503);
    }
    if(p.startsWith('/api/agent/')){
      const action=p.slice('/api/agent/'.length),bookId=url.searchParams.get('bookId')||body?.bookId,agentToken=req.headers.authorization?.match(/^Bearer (.+)$/)?.[1];
      // The daily companion token is deliberately narrow: it can only connect,
      // claim and finish this account's plan, and never generic book routes.
      if(['daily-connect','daily-claim','daily-finish'].includes(action)){
        if(req.method!=='POST')throw fail('不支持这个请求',405);
        const identity=await library.authorizeDaily(agentToken),owner={id:identity.id};
        const result=action==='daily-connect'?await dailyReading.connect(owner,body,identity.grant):action==='daily-claim'?await dailyReading.claim(owner,body,identity.grant):await dailyReading.finish(owner,body,identity.grant);
        send(200,result);return true;
      }
      if(['reflections','reflection','reflection-append'].includes(action)){
        res.setHeader('Cache-Control','private, no-store');
        const reading=action==='reflections';
        if(req.method!==(reading?'GET':'POST'))throw fail('Method not supported',405);
        if(!reading&&body.bookId!==bookId)throw fail('Outside granted book',403);
        const authorize=()=>library.authorize(agentToken,bookId,reading?'reflection:read':'reflection:write');
        const owner=await authorize();
        const result=reading?await recallReflections(library,owner,reflectionQuery(url.searchParams)):
          await recordAgentReflection(library,owner,action==='reflection'?'create':'append',body,authorize);
        await authorize();send(200,result);return true;
      }
      const scopes={manifest:'content',passage:'content',context:'content',chapter:'content',search:'content',evidence:'content',notes:'notes',activity:'activity',comment:'comment:write',highlight:'highlight:write',annotations:'annotations',annotation:'annotation:write','audio-prepare':'content','audio-generate':'audio:generate','audio-status':'audio:read','audio-cancel':'audio:generate','audio-clip':'audio:read'};if(!Object.hasOwn(scopes,action))throw fail('找不到这个工具',404);
      const owner=await library.authorize(agentToken,bookId,scopes[action]),book=await library.getBook(owner,bookId),records=()=>library.records(owner,bookId);
      if(action.startsWith('audio-')){
        if(!audio)throw fail('此实例暂未开启听读，请在本机书房使用。',503);
        if(action==='audio-prepare'&&req.method==='POST'){send(200,await audio.prepare(owner,bookId,body));return true;}
        if(action==='audio-generate'&&req.method==='POST'){send(202,await audio.createSession(owner,bookId,body,{key:audioHash(agentToken),authorize:()=>library.authorize(agentToken,bookId,'audio:generate')}));return true;}
        if(action==='audio-status'&&req.method==='GET'){const resume=await library.authorize(agentToken,bookId,'audio:generate').then(()=>true).catch(()=>false),s=await audio.getSession(owner,bookId,url.searchParams.get('sessionId'),{key:audioHash(agentToken),resume,authorize:()=>library.authorize(agentToken,bookId,'audio:generate')});send(200,{...s,clips:s.clips.map(c=>({...c,uri:`reader://books/${bookId}/audio/clips/${c.id}`}))});return true;}
        if(action==='audio-cancel'&&req.method==='POST'){send(200,await audio.cancelSession(owner,bookId,body.sessionId));return true;}
        if(action==='audio-clip'&&req.method==='GET'){const {bytes,mimeType}=await audio.getClip(owner,bookId,url.searchParams.get('clipId'));res.statusCode=200;res.setHeader('Content-Type',mimeType);res.setHeader('Cache-Control','private, no-store');res.end(bytes);return true;}
        throw fail('不支持这个听读操作',405);
      }
      if(action==='evidence'&&req.method==='GET'){
        res.setHeader('Cache-Control','private, no-store');
        const result=await scopedAgentRead({action,args:agentReadArgs(action,url.searchParams),book});
        await library.authorize(agentToken,bookId,'content');send(200,result);return true;
      }
      if(['manifest','context','chapter','passage','search','notes','activity'].includes(action)&&req.method==='GET'){const args=agentReadArgs(action,url.searchParams),activityAllowed=action==='context'&&await library.authorize(agentToken,bookId,'activity').then(()=>true).catch(()=>false);send(200,await scopedAgentRead({action,args,book,records,activityAllowed}));return true;}
      // GET-195 external annotation actions: exact method + own scope each,
      // never the content/notes dispatcher and never the owner's Web view. The
      // captured bearer is re-authorized again inside the domain transaction.
      if(action==='annotations'&&req.method==='GET'){res.setHeader('Cache-Control','private, no-store');send(200,await chat.annotations.readExternal(owner,bookId,annotationReadArgs(url.searchParams),{authorize:()=>library.authorize(agentToken,bookId,'annotations')}));return true;}
      if(action==='annotation'&&req.method==='POST'){res.setHeader('Cache-Control','private, no-store');send(200,await chat.annotations.putExternal(owner,bookId,body,{authorize:()=>library.authorize(agentToken,bookId,'annotation:write')}));return true;}
      if(action==='highlight'&&req.method==='POST'){res.setHeader('Cache-Control','private, no-store');send(200,await library.addAgentHighlight(owner,bookId,body,{authorize:()=>library.authorize(agentToken,bookId,'highlight:write')}));return true;}
      if(action==='comment'&&req.method==='POST'){if(body.origin!=='user')throw fail('只保存用户明确提供的原话');send(201,await library.addComment(owner,bookId,body));return true;}
      throw fail('不支持这个请求',405);
    }
    throw fail('找不到这个操作',404);
  }
  function queueFault(state,error){
    if(error?.observabilityDomainOutcome===true||state.user&&state.observabilityRoute)return;
    const work=(state.user?observability.reportError(state.user,error,{operationId:state.operationId,page:state.page,stage:state.stage}):observability.reportSystemError(error)).catch(()=>false);
    try{schedule(work);}catch{}
  }
  async function handle(context){
    const p=context.url.pathname,operation=context.req.headers['x-leafhour-operation']||context.req.headers['x-reader-operation'];
    const requestState={operationId:typeof operation==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(operation)?operation:randomUUID(),page:p.startsWith('/api/library/books/')?'reader':p.startsWith('/api/library')?'library':'other',stage:/\/companion(?:\/|$)/.test(p)?'companion':/\/chat(?:\/|$)/.test(p)?'chat':/\/(?:ingestion|pdf-upload|upload)(?:\/|$)/.test(p)?'ingestion':/\/(?:reading|chapters)(?:\/|$)/.test(p)?'reader_load':'request',observabilityRoute:p.startsWith('/api/account/observability')};
    try{return await handleRequest({...context,requestState});}catch(error){queueFault(requestState,error);throw error;}
  }
  continuousTranslation?.begin();
  return {handle,continuousTranslation,privacy,accountDeletion,observability,library,people,peopleGeneration,peopleGrants,portability,auth,billing,creditGate,profile,uiPreferences,gifts,giftQuotes,audio,bookAudio,bookAudioPreferences,bookAudioImports,audioRoutes,chat,liveVoice,bookIntroductions,readingGuides,dailyReading,ingestionRunner,setLegacyBook:book=>{legacyBook=book;}};
}

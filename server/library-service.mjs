import {accountReadingResult} from './account-reading-tools.mjs';
import {publicExcerpt} from './public-excerpt.mjs';
import {withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {withCandidateDelivery} from '../packages/domain/execution-delivery.mjs';
import {markUncertainGenerationCommit} from './generation-commit.mjs';
import {chapterTitleUnit,translatedChapterMetadata} from './translation-units.mjs';
import {translationDirection,validateTranslationLanguage,translationPair,projectTranslation,translationPayload,hasTranslations,mergeLanguageMaps} from './translation-languages.mjs';
import {buildReadingSummary} from './reading-summary.mjs';
import {deriveImportedCover} from './imported-cover.mjs';
import {bookCoverArtwork} from '../app/book-cover-artwork.mjs';
import {buildLibraryArrival} from './library-arrival.mjs';
import {memoryFor,recordPreference,applyMemoryChange} from './preference-memory.mjs';
import {resolveVerifiedSource} from './verified-source.mjs';
import {createChapterReadStore} from './chapter-read-store.mjs';
import {createNativeReadingCopy} from './native-reading-copy.mjs';
import {createReflections} from './reading-reflections.mjs';
import {accountBookMetadata,shelfWithPins} from './account-shelf.mjs';
import {readingTimestamp,READING_RECORD_PLATFORMS} from '../app/reading-session-record.mjs';
import {renderPdfEvidence} from './pdf-source-evidence.mjs';
import {epubSourceEvidence} from './epub-import.mjs';
import {buildSourceRevision,migrateSourceNotes} from './source-revisions.mjs';
import {hasOriginalSourceVersion,mergePendingAnchors,validatePendingAnchors} from '../app/source-revisions.mjs';
import {bookCapacity,MAX_BOOK_BYTES,TRANSLATION_RESERVE_BYTES} from './book-capacity.mjs';
import {bookTransfer as transferBook} from './book-transfer.mjs';
import {mkdir,readFile,writeFile,rename,stat,open,unlink} from 'node:fs/promises';
import path from 'node:path';
import {randomBytes,randomUUID} from 'node:crypto';
import {extractDocument,makeBook,digest,fail,MAX_FILE_BYTES,decodePlainText} from './document-import.mjs';
import {normalizeAppearance,normalizeGlobalPreferences,validateGlobalPreferences,validateGlobalPreferencesMetadata,globalPreferencesMetadata,MAX_PREFERENCE_TIMESTAMP} from '../app/reading-preferences.mjs';
import {applyCatalogChapters,alignReadingPosition} from './catalog-chapters.mjs';
import {resumeSummary} from '../app/reading-progress.mjs';
import {validateLibraryBackup} from '../app/library-backup.mjs';
import {validateCurrentReadingChatQuote,normalizeReadingChatQuote} from '../app/reading-chat-quote.mjs';
import {saveHighlight,findHighlight,mergeHighlights,highlightKey} from '../app/highlights.mjs';
import {inferSourceLanguage} from '../app/source-language.mjs';
import {bookReadingLanguages} from '../app/book-reading-languages.mjs';
import {validParagraphAnchor,validSourceCharacterOffset} from '../app/paragraph-anchor.mjs';
import {isReadingLocator,normalizeLocatorInput} from '../app/reading-locator.mjs';
import {applyPersonalRecordEdit} from '../app/personal-records.mjs';
import {isReadingTimeSource} from '../app/reading-time-policy.mjs';
import {translationRequestOptions,assertExpectedContentVersion,assertBatchPassage,assertGenerationSource,mergeGeneratedTranslations,hasCompleteTranslationPair} from './translation-batch.mjs';
import {TranslationFormatError} from './translation.mjs';
import {applyCatalogReadingMetadata} from './catalog-reading-metadata.mjs';
import {structuredCatalogBook} from './structured-catalog.mjs';
import {applyCatalogSample} from './catalog-sample.mjs';
import {createBookIntroductionStore} from './book-introduction-store.mjs';
import {normalizeReadingSession,mergeReadingSession,normalizeReadingMilestone,normalizeReadingGoal,readingJourney,buildReadingCalendar} from './reading-activity.mjs';

const localTranslationsRunning=new Map();
const localLibraryWrites=new Map();
const requireUser=user=>{if(!user?.id)throw fail('请先进入自己的书房',401);return user;};
const canonicalWorkspaceValue=value=>Array.isArray(value)?value.map(canonicalWorkspaceValue):value&&typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(key=>[key,canonicalWorkspaceValue(value[key])])):value;
const emptyRecords=book=>({kind:'marginalia-personal-records',schemaVersion:3,bookId:book.bookId,contentVersion:book.contentVersion,comments:[],questions:[],readingSessions:[],readingMilestones:[],position:null});
const readingDefaults=data=>Object.assign(data,{schemaVersion:3,readingMilestones:data.readingMilestones||[],readingSessions:data.readingSessions||[],highlights:data.highlights||[]});
function mergedPersonalRecords(book,current,incoming,{preserveExisting=false}={}){
  const data=readingDefaults(structuredClone(current));
  if(current.pendingAnchors!==undefined||incoming.pendingAnchors!==undefined)data.pendingAnchors=mergePendingAnchors(current.pendingAnchors,incoming.pendingAnchors);
  if(incoming.sourceRevisionMigration){if(data.sourceRevisionMigration&&data.sourceRevisionMigration.contentVersion!==incoming.sourceRevisionMigration.contentVersion)throw fail('校对迁移回执版本冲突',409);data.sourceRevisionMigration??=structuredClone(incoming.sourceRevisionMigration);}
  data.highlights=mergeHighlights(data.highlights,incoming.highlights||[]);
  for(const key of ['comments','questions']){const map=new Map(data[key].map(r=>[r.id,r]));for(const row of incoming[key])if(!map.has(row.id))map.set(row.id,row);data[key]=[...map.values()];}
  const sessions=new Map(data.readingSessions.map(r=>[r.id,r]));
  for(const session of incoming.readingSessions){const old=sessions.get(session.id);if(isReadingTimeSource(session.source))sessions.set(session.id,mergeReadingSession(old,normalizeReadingSession(session,book)));else if(old&&old.source!==session.source)throw fail('备份中的阅读时段标识冲突，未覆盖记录',409);else if(!old)sessions.set(session.id,session);}
  data.readingSessions=[...sessions.values()];
  const marks=new Map(data.readingMilestones.map(r=>[r.id,r]));
  for(const mark of incoming.readingMilestones||[]){const old=marks.get(mark.id);if(old&&(old.type!==mark.type||old.chapterId!==mark.chapterId||old.contentVersion!==mark.contentVersion))throw fail('备份中的阅读标记标识冲突，未覆盖记录',409);if(!old)marks.set(mark.id,normalizeReadingMilestone(mark,book));}
  data.readingMilestones=[...marks.values()];
  if(incoming.readingGoal&&(!data.readingGoal||Date.parse(incoming.readingGoal.updatedAt)>Date.parse(data.readingGoal.updatedAt)))data.readingGoal=normalizeReadingGoal(incoming.readingGoal);
  if(incoming.position){if(preserveExisting){if(!data.position)data.position={...incoming.position,contentVersion:book.contentVersion};}else data.position={...incoming.position,contentVersion:book.contentVersion,revision:(data.position?.revision||0)+1,updatedAt:new Date().toISOString()};}
  if(incoming.listeningPosition){if(preserveExisting){if(!data.listeningPosition)data.listeningPosition={...incoming.listeningPosition,contentVersion:book.contentVersion};}else data.listeningPosition={...incoming.listeningPosition,contentVersion:book.contentVersion,revision:(data.listeningPosition?.revision||0)+1,updatedAt:new Date().toISOString()};}
  if(Array.isArray(incoming.retainedPositions)&&incoming.retainedPositions.length){const rows=new Map((data.retainedPositions||[]).map(row=>[JSON.stringify(row),row]));for(const row of incoming.retainedPositions)rows.set(JSON.stringify(row),row);data.retainedPositions=[...rows.values()].slice(-20);}
  validatePendingAnchors(data,book);return data;
}
const allPassages=book=>book.sections.flatMap(s=>s.paragraphs.map(p=>({...p,chapterId:s.chapterId})));
const hasVideoCover=book=>book?.source?.kind==='transcript'&&book.source.captions?.thumbnail===true;
function coverImage(book){
  if(book.visibility==='public')return bookCoverArtwork[book.bookId]?.src||null;
  const document=!['article','transcript'].includes(book.source?.kind)&&['pdf','epub','txt','md','markdown'].includes(book.source?.format);
  if(book.visibility!=='private'||(!document&&!hasVideoCover(book))||!/^[a-f0-9]{64}$/.test(book.source?.sha256||''))return null;
  return '/api/library/books/'+encodeURIComponent(book.bookId)+'/cover?v='+book.source.sha256;
}
const brief=book=>({bookId:book.bookId,contentVersion:book.contentVersion,title:book.title,author:book.author,visibility:book.visibility,...bookReadingLanguages(book),topics:book.topics||[],source:book.source,cover:book.cover,coverImage:coverImage(book),description:book.description,...(book.introduction?{introduction:book.introduction}:{}),chineseSample:book.chineseSample,paragraphs:allPassages(book).length,chapters:book.chapters.length,chapterIndex:book.chapters.map(c=>({id:c.id,kind:c.kind,number:c.number,title:c.title,...(c.titleAttribution?{titleAttribution:c.titleAttribution}:{})})),createdAt:book.createdAt});
const emptyShelf=()=>({revision:0,order:[],archived:{}});
const shelfLimit=1000;
const shelfId=id=>typeof id==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(id);
function validateShelfOrder(order){
  if(!Array.isArray(order)||order.length>shelfLimit||order.some(id=>!shelfId(id))||new Set(order).size!==order.length)throw fail('书架顺序不正确，请刷新后重新排列');
}
function validateShelfBackup(entry){
  const shelf=entry.shelf;if(shelf===undefined)return;
  if(!shelf||typeof shelf!=='object'||Array.isArray(shelf)||Object.keys(shelf).some(key=>!['order','archivedAt','pinned','inMyShelf'].includes(key)))throw fail('备份中的书架信息不完整');
  if(shelf.inMyShelf!==undefined&&typeof shelf.inMyShelf!=='boolean')throw fail('Invalid personal shelf membership');
  if(shelf.pinned!==undefined&&typeof shelf.pinned!=='boolean')throw fail('备份中的置顶信息不正确');
  if(shelf.order!==undefined)validateShelfOrder(shelf.order);
  if(shelf.archivedAt!==undefined&&(typeof shelf.archivedAt!=='string'||!Number.isFinite(Date.parse(shelf.archivedAt))))throw fail('备份中的移除时间不正确');
}

// A private base book and an account overlay are user data. Shared catalog
// sample translations remain defaults, so a clean import can replace them.
const restoreTranslationValue=(value,current,base,preserveExisting)=>preserveExisting?{contentVersion:value.contentVersion,translations:{...value.translations,...base?.translations,...(current?.contentVersion===value.contentVersion?current.translations:{})},translationsByLanguage:mergeLanguageMaps(value.translationsByLanguage,base?.translationsByLanguage,current?.contentVersion===value.contentVersion?current.translationsByLanguage:null)}:value;

export async function createLibraryService({dataDir,catalogDir=path.resolve('catalog'),translator=null,dataStore=null,statisticsOnly=false,coverGenerator=null,authorizeGeneration=async()=>{},schedule=null,documentExtractor=extractDocument,documentMetadata,onBookImported=null,onTranslationDelivery=null,captureBookAudioImport=null,bookAudioImportClock=Date.now,bookAudioImportCaptureMs=1000,bookAudioImportHandoffMs=1000}={}){
  if(!dataStore)await mkdir(dataDir,{recursive:true,mode:0o700});
  const introductions=createBookIntroductionStore({statisticsOnly,dataDir:path.join(dataDir,'book-introductions'),dataStore});
  const publicBooks=new Map(),translationsRunning=new Set(),bookAudioRepairing=new Set(),bookAudioSettled=new Map();
  const userDir=user=>path.join(dataDir,'users',digest(requireUser(user).id));
  const read=async(file,fallback)=>{if(dataStore)return dataStore.read(file,fallback);try{return JSON.parse(await readFile(file,'utf8'));}catch(e){if(e.code==='ENOENT')return structuredClone(fallback);throw e;}};
  const rawMutate=async(file,fallback,operation,{beforeCommit}={})=>{
    if(dataStore)return dataStore.mutate(file,fallback,operation,{beforeCommit});
    const key=path.resolve(file),prior=localLibraryWrites.get(key)||Promise.resolve();
    const work=prior.catch(()=>{}).then(async()=>{const data=await read(file,fallback),result=await operation(data);await mkdir(path.dirname(file),{recursive:true,mode:0o700});const pending=file+'.'+randomUUID()+'.pending';let published=false;try{await writeFile(pending,JSON.stringify(data),{mode:0o600});await beforeCommit?.();await rename(pending,file);published=true;return result;}finally{if(!published)await unlink(pending).catch(error=>{if(error.code!=='ENOENT')throw error;});}});
    localLibraryWrites.set(key,work);try{return await work;}finally{if(localLibraryWrites.get(key)===work)localLibraryWrites.delete(key);}
  };
  const catalogFingerprints=new Map();
  const chapterReads=createChapterReadStore({dataDir,dataStore,loadBook:getBook,catalogFingerprint:id=>{const book=publicBooks.get(id);if(!book)return null;if(!catalogFingerprints.has(id))catalogFingerprints.set(id,digest(JSON.stringify({...book,createdAt:undefined})));return catalogFingerprints.get(id);}});
  const mutate=(file,fallback,operation,options)=>chapterReads.writing(file,()=>rawMutate(file,fallback,operation,options));
  if(catalogDir){
    const entries=JSON.parse(await readFile(path.join(catalogDir,'manifest.json'),'utf8'));
    for(const entry of entries){const bytes=await readFile(path.join(catalogDir,entry.file));if(entry.format==='structured'){publicBooks.set(entry.id,structuredCatalogBook(entry,bytes));continue;}const extracted=await extractDocument({filename:entry.file,bytes,textStructure:false});
      // Keep the complete licensed original in the source file; remove only the Gutenberg wrapper from the reading view.
      const body=extracted.pages[0].text,match=body.match(/\*\*\* START OF THE PROJECT GUTENBERG EBOOK[^\n]*\*\*\*([\s\S]*?)\*\*\* END OF THE PROJECT GUTENBERG EBOOK/);
      if(match)extracted.pages[0].text=match[1].trim();
      const book=makeBook({bookId:entry.id,filename:entry.file,sourceHash:digest(bytes),extracted,title:entry.title,author:entry.author,visibility:'public',sourceUrl:entry.sourceUrl,license:'Project Gutenberg · Public domain in the USA; check your local law and the included Gutenberg license.'});
      book.title.en=entry.originalTitle;book.description=entry.description;book.cover=entry.cover;book.topics=entry.topics||[];book.sourceLanguage=entry.sourceLanguage||book.sourceLanguage;
      let prepared=applyCatalogChapters(book),sample;try{sample=JSON.parse(await readFile(path.join(catalogDir,'translations',entry.id+'.zh.json'),'utf8'));}catch(error){if(error.code!=='ENOENT')throw error;}
      if(sample)prepared=applyCatalogSample(prepared,sample);publicBooks.set(book.bookId,prepared);
    }
    let metadata={};try{metadata=JSON.parse(await readFile(path.join(catalogDir,'reading-metadata.json'),'utf8'));}catch(error){if(error.code!=='ENOENT')throw error;}
    for(const entry of entries){const book=publicBooks.get(entry.id);for(const key of ['scopeNote','scope','translation','originalLanguage','edition','credits'])if(entry[key]!==undefined)book.source[key]=entry[key];if(metadata[entry.id])applyCatalogReadingMetadata(book,metadata[entry.id]);}
    for(const id of Object.keys(metadata))if(!publicBooks.has(id))throw Error('Unknown catalog reading metadata: '+id);
  }
  const bookAudioKey=(user,id)=>requireUser(user).id+'|'+id;
  async function captureBookAudioIntent(user,book){
    if(typeof captureBookAudioImport!=='function'||book.visibility!=='private')return null;
    let timer;
    try{
      const captured=await Promise.race([Promise.resolve().then(()=>captureBookAudioImport(user,book)),new Promise(resolve=>{timer=setTimeout(()=>resolve(null),bookAudioImportCaptureMs);})]);
      if(captured?.eligible!==true||!book.chapters.some(c=>c.id===captured.chapterId))return null;
      return {id:'import-'+digest(JSON.stringify([user.id,book.bookId,book.contentVersion])),bookId:book.bookId,contentVersion:book.contentVersion,chapterId:captured.chapterId,visibility:'private',consentCaptured:true,state:'pending',retryAt:0};
    }catch{return null;}finally{clearTimeout(timer);}
  }
  async function repairBookAudioIntent(user,id,contentVersion){
    if(!user?.id||typeof onBookImported!=='function')return false;
    const key=bookAudioKey(user,id);if(bookAudioRepairing.has(key)||bookAudioSettled.get(key)===contentVersion)return false;
    bookAudioRepairing.add(key);
    try{
      const file=path.join(userDir(user),'index.json'),index=await read(file,{books:[]}),row=index.books.find(row=>row.bookId===id),marker=row?._bookAudioImport;
      if(!marker||marker.state!=='pending'){if(row)bookAudioSettled.set(key,contentVersion);return false;}
      if(marker.consentCaptured!==true||marker.id!=='import-'+digest(JSON.stringify([user.id,id,marker.contentVersion]))||marker.visibility!=='private'||row.visibility!=='private')return false;
      if(marker.contentVersion!==contentVersion){await mutate(file,{books:[]},index=>{const current=index.books.find(row=>row.bookId===id)?._bookAudioImport;if(current?.id===marker.id)current.state='cancelled';});bookAudioSettled.set(key,contentVersion);return false;}
      if(marker.retryAt>bookAudioImportClock())return false;
      const intent=await mutate(file,{books:[]},index=>{const current=index.books.find(row=>row.bookId===id)?._bookAudioImport;if(current?.id!==marker.id||current.state!=='pending'||current.retryAt>bookAudioImportClock())return null;current.retryAt=bookAudioImportClock()+60000;return {id:current.id,bookId:id,contentVersion:current.contentVersion,chapterId:current.chapterId,visibility:'private',consentCaptured:true};});
      if(!intent)return false;
      const handoff=Promise.resolve().then(async()=>{
        const result=await onBookImported(user,intent),handedOff=result?.queued===true&&result.id===intent.id,cancelled=result?.queued===false&&['consent_disabled','source_changed','not_private','no_chapter'].includes(result.reason);
        if(!handedOff&&!cancelled)return false;
        await mutate(file,{books:[]},index=>{const current=index.books.find(row=>row.bookId===id)?._bookAudioImport;if(current?.id===intent.id&&current.state==='pending')current.state=handedOff?'handed_off':'cancelled';});
        bookAudioSettled.set(key,contentVersion);return true;
      });
      try{schedule?.(handoff.catch(()=>false));}catch{}
      let timer;try{return await Promise.race([handoff,new Promise(resolve=>{timer=setTimeout(()=>resolve(false),bookAudioImportHandoffMs);})]);}finally{clearTimeout(timer);}
    }catch{return false;}finally{bookAudioRepairing.delete(key);}
  }
  async function repairBookAudioIntents(user){
    if(!user?.id||typeof onBookImported!=='function')return;
    try{const index=await read(path.join(userDir(user),'index.json'),{books:[]}),pending=index.books.filter(row=>row._bookAudioImport?.state==='pending'&&!(row._bookAudioImport.retryAt>bookAudioImportClock())).slice(0,2);for(const row of pending)await repairBookAudioIntent(user,row.bookId,row.contentVersion);}catch{}
  }
  const bookFile=(user,id)=>path.join(userDir(user),'books',digest(id)+'.json');
  const recordFile=(user,id)=>path.join(userDir(user),'records',digest(id)+'.json');
  const translationFile=(user,id)=>path.join(userDir(user),'translations',digest(id)+'.json');
  async function readBookSource(user,id){
    if(typeof id!=='string'||id.length>128)throw fail('找不到这本书',404);
    let book=publicBooks.get(id);
    if(!book){if(!user)throw fail('找不到这本书',404);book=await read(bookFile(user,id),null);}
    if(!book)throw fail('找不到这本书',404);
    return book;
  }
  async function draftAnchors(user,id){
    requireUser(user);
    const book=await readBookSource(user,id);
    return {bookId:book.bookId,contentVersion:book.contentVersion,
      sections:book.sections.map(section=>({paragraphs:section.paragraphs.map(({id})=>({id}))}))};
  }
  async function getBook(user,id){
    let book=await readBookSource(user,id);
    if(user&&book.visibility==='private')await repairBookAudioIntent(user,id,book.contentVersion);
    book=structuredClone(book);
    delete book._giftReceive;
    delete book.introduction;
    if(book.visibility==='private')book.sourceLanguage=inferSourceLanguage(book.sections.flatMap(s=>s.paragraphs).slice(0,10).map(p=>p.original).join('\n'));
    const overlay=user?await read(translationFile(user,id),{}):{};
    for(const p of book.sections.flatMap(section=>section.paragraphs))if(overlay[p.id]?.contentVersion===book.contentVersion)Object.assign(p,translationPayload(overlay[p.id]));
    book.chapters=translatedChapterMetadata(book,overlay);
    if(user){const introduction=await introductions.get(user,book);if(introduction)book.introduction=introduction;}
    return book;
  }
  async function translationUnit(user,book,passageId){
    const passage=allPassages(book).find(row=>row.id===passageId);
    if(passage)return passage;
    if(!chapterTitleUnit(book,passageId))return null;
    return chapterTitleUnit(book,passageId,await read(translationFile(user,book.bookId),{}));
  }
  const nativeCopies=createNativeReadingCopy({dataDir,dataStore,loadBook:getBook,assertAccess:async(user,id)=>{
    requireUser(user);if(typeof id!=='string'||!id||id.length>128)throw fail('找不到这本书',404);
    if(publicBooks.has(id))return;
    const index=await read(path.join(userDir(user),'index.json'),{books:[]});if(!index.books.some(book=>book.bookId===id&&book.visibility==='private'))throw fail('找不到这本书',404);
  },captureSnapshot:async(user,id)=>{
    const snapshot=await chapterReads.manifest(user,id),introduction=await introductions.get(user,{...snapshot.book,sections:snapshot.introductionSections});
    await chapterReads.assertCurrent(user,id,snapshot);
    // Introductions are saved independently of chapter writes. Include their
    // actual saved value so final verification fences those editorial changes.
    return {snapshotId:digest(JSON.stringify([snapshot.id,introduction||null])),contentVersion:snapshot.contentVersion};
  }});
  const readingCache=snapshot=>({schemaVersion:1,snapshotId:snapshot.id,chapters:structuredClone(snapshot.chapters)});
  async function readingMetadata(user,snapshot){
    const book=structuredClone(snapshot.book);
    // Cached manifests created before title translation still carry the canonical titles.
    book.chapters=translatedChapterMetadata(book);
    if(user){const introduction=await introductions.get(user,{...book,sections:snapshot.introductionSections});if(introduction)book.introduction=introduction;}
    return book;
  }
  async function readingManifest(user,id){
    const snapshot=await chapterReads.manifest(user,id),book=await readingMetadata(user,snapshot);
    book.reading={partial:true,loadedChapters:[],hasTranslations:snapshot.hasTranslations};book.readingCache=readingCache(snapshot);
    await chapterReads.assertCurrent(user,id,snapshot);return book;
  }
  async function readingView(user,id,{chapterId,passageId,chapterOnly=false,preferChapter=false,contentVersion}={}){
    const snapshot=await chapterReads.manifest(user,id);
    if(chapterOnly&&contentVersion&&contentVersion!==snapshot.contentVersion)throw fail('书籍版本已更新，请重新打开这本书',409);
    const book=await readingMetadata(user,snapshot);
    const partial=chapterOnly||(preferChapter&&book.chapters.length>1)||snapshot.byteLength+(book.introduction?Buffer.byteLength(JSON.stringify(book.introduction))+16:0)>256*1024;
    if(!partial){Object.assign(book,await chapterReads.complete(user,id,snapshot));book.chapters=translatedChapterMetadata(book);book.readingCache=readingCache(snapshot);await chapterReads.assertCurrent(user,id,snapshot);return book;}
    if(chapterOnly){
      const readable=new Set(book.sections.filter(section=>section.paragraphs.length).map(section=>section.chapterId));
      book.chapters=book.chapters.filter(chapter=>readable.has(chapter.id));
    }
    const selected=book.sections.find(s=>s.paragraphs.some(p=>p.id===passageId))?.chapterId
      ||(book.chapters.some(c=>c.id===chapterId)?chapterId:null)
      ||(book.chapters.some(c=>c.id===book.readingStart?.chapterId)?book.readingStart.chapterId:null)
      ||book.chapters[0]?.id;
    if(!selected)throw fail('这本书暂时没有可阅读的文字正文',409);
    const chapter=await chapterReads.chapter(user,id,snapshot,selected);
    if(chapterOnly)book.sections=chapter.sections;
    else{
      let offset=0;
      book.sections=book.sections.map(section=>section.chapterId===selected?chapter.sections[offset++]:section);
    }
    book.reading={partial:true,loadedChapters:[selected],hasTranslations:snapshot.hasTranslations,...(chapterOnly?{chapterOnly:true}:{})};
    book.readingCache=readingCache(snapshot);
    await chapterReads.assertCurrent(user,id,snapshot);return book;
  }
  async function readingChapter(user,id,chapterId,contentVersion,options={}){
    const targetLanguage=validateTranslationLanguage(options.targetLanguage??'zh');
    const snapshot=await chapterReads.manifest(user,id);
    if(contentVersion!==snapshot.contentVersion)throw fail('书籍版本已更新，请重新打开这本书',409);
    const result=await chapterReads.chapter(user,id,snapshot,chapterId);await chapterReads.assertCurrent(user,id,snapshot);return {...result,sections:result.sections.map(s=>({...s,paragraphs:s.paragraphs.map(p=>projectTranslation(p,targetLanguage))}))};
  }
  async function previewRestoreBooks(user,backup,{preserveExisting=true}={}){
    requireUser(user);const books=[];
    for(const {book}of backup.books){
      const privateBase=publicBooks.has(book.bookId)?null:await read(bookFile(user,book.bookId),null),result=structuredClone(publicBooks.get(book.bookId)||preserveExisting&&privateBase||{...book,visibility:'private'}),basePassages=new Map(preserveExisting&&privateBase?allPassages(privateBase).map(p=>[p.id,p]):[]),overlay=structuredClone(await read(path.join(userDir(user),'translations',digest(book.bookId)+'.json'),{}));
      for(const p of allPassages(book))if(hasTranslations(p)){const value={contentVersion:book.contentVersion,...translationPayload(p)},current=Object.hasOwn(overlay,p.id)?overlay[p.id]:null;Object.defineProperty(overlay,p.id,{value:restoreTranslationValue(value,current,basePassages.get(p.id),preserveExisting),enumerable:true,writable:true,configurable:true});}
      delete result._giftReceive;if(result.visibility==='private')result.sourceLanguage=inferSourceLanguage(allPassages(result).slice(0,10).map(p=>p.original).join('\n'));
      let introduction;
      try{introduction=!preserveExisting&&book.introduction?book.introduction:await introductions.get(user,result)||book.introduction;}catch(error){if([400,409].includes(error.status))throw fail('备份简介与目标保留的原文结构冲突，未开始恢复',409);throw error;}
      delete result.introduction;if(introduction)result.introduction=introduction;
      for(const p of result.sections.flatMap(s=>s.paragraphs))if(overlay[p.id]?.contentVersion===result.contentVersion)Object.assign(p,translationPayload(overlay[p.id]));
      books.push(result);
    }
    const byId=new Map(books.map(b=>[b.bookId,b])),projected={...backup,books:backup.books.map(entry=>{const book=byId.get(entry.book.bookId);return {...entry,book,records:{...entry.records,position:alignReadingPosition(book,entry.records.position)}};})};
    try{validateLibraryBackup(projected);}catch(error){if([400,409].includes(error.status))throw fail('备份记录或锚点与目标保留的书籍结构冲突，未开始恢复',409);throw error;}
    return books;
  }
  // Account-wide reading defaults live beside the account records, never in the
  // avatar/auth identity. GET is read-only and creates no state; saves require
  // the authenticated owner and CAS the persisted revision with strict v1 keys.
  const readingPreferencesFile=user=>path.join(userDir(user),'reading-preferences.json');
  async function getReadingPreferences(user){
    requireUser(user);const stored=await read(readingPreferencesFile(user),{});
    if(!stored?.preferences)return {revision:0,updatedAt:null,preferences:null};
    return {revision:Number.isSafeInteger(stored.revision)?stored.revision:0,updatedAt:typeof stored.updatedAt==='string'&&stored.updatedAt.length<=MAX_PREFERENCE_TIMESTAMP?stored.updatedAt:null,preferences:normalizeGlobalPreferences(stored.preferences)};
  }
  async function getPreferenceMemory(user){requireUser(user);const data=await read(readingPreferencesFile(user),{});return {revision:data.revision||0,updatedAt:data.updatedAt||null,preferences:data.preferences?normalizeGlobalPreferences(data.preferences):null,memory:memoryFor(data,user)};}
  async function changePreferenceMemory(user,input,source='settings'){requireUser(user);return mutate(readingPreferencesFile(user),{},data=>applyMemoryChange(data,user,input,source));}
  async function saveReadingPreferences(user,input){
    requireUser(user);if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).some(key=>!['baseRevision','preferences'].includes(key)))throw fail('阅读习惯请求包含未知字段，尚未保存');
    if(!Number.isSafeInteger(input.baseRevision)||input.baseRevision<0)throw fail('请先读取当前阅读习惯，再保存修改');
    let preferences;try{preferences=validateGlobalPreferences(input?.preferences);}catch{throw fail('阅读习惯格式不正确，尚未保存');}
    return mutate(readingPreferencesFile(user),{},data=>{
      const revision=data.revision||0;
      if(revision!==input.baseRevision)throw fail('阅读习惯已在另一处更新，请刷新后重新保存',409);
      if(revision>=Number.MAX_SAFE_INTEGER)throw fail('阅读习惯版本已超过可保存范围',409);
      const memory=memoryFor(data,user),at=new Date().toISOString();
      for(const key of ['mode','preferredLanguage','theme'])if(data.preferences?.[key]!==preferences[key])recordPreference(memory,'update',key,preferences[key],'settings',at);
      memory.onboarding.status=preferences.onboarding;data.memory=memory;
      data.kind='marginalia-reading-preferences';data.schemaVersion=1;data.revision=revision+1;data.updatedAt=at;data.preferences=preferences;
      return {revision:data.revision,updatedAt:data.updatedAt,preferences:structuredClone(preferences)};
    });
  }
  async function restoreReadingPreferences(user,metadata,{preserveExisting=false}={}){
    requireUser(user);let incoming;try{incoming=validateGlobalPreferencesMetadata(metadata);}catch{throw fail('备份中的阅读习惯信息不完整，未开始恢复');}
    return mutate(readingPreferencesFile(user),{},data=>{
      // A configured target keeps its own preferences: an unchanged no-op.
      if(preserveExisting&&data.preferences)return {revision:data.revision||0,updatedAt:data.updatedAt||null,preferences:structuredClone(data.preferences)};
      // Replacing content must advance past every revision whose CAS write was
      // valid before this restore, while never landing below the archive's own
      // revision and never leaving the safe-integer range.
      const current=data.revision||0;
      if(current>=Number.MAX_SAFE_INTEGER)throw fail('阅读习惯版本已超过可保存范围',409);
      const revision=Math.max(current+1,incoming.revision);
      data.kind='marginalia-reading-preferences';data.schemaVersion=1;data.revision=revision;data.updatedAt=incoming.updatedAt;data.preferences=structuredClone(incoming.preferences);if(incoming.memory)data.memory=structuredClone(incoming.memory);else delete data.memory;
      return {revision,updatedAt:incoming.updatedAt,preferences:structuredClone(incoming.preferences)};
    });
  }
  const shelfFile=user=>path.join(userDir(user),'shelf.json');
  const publicRows=[...publicBooks.values()].map(brief);
  async function allShelfRows(user){const index=user?await read(path.join(userDir(user),'index.json'),{books:[]}):{books:[]};return publicRows.concat(index.books.map(({_bookAudioImport,...row})=>row));}
  const reflections=createReflections({userDir,dataStore,getBook,allShelfRows});
  // Public editions are shared. Only the membership and reading data belong to an account.
  const inMyShelf=(shelf,id)=>!publicBooks.has(id)||!!shelf.added?.includes(id)||!!shelf.pinned?.includes(id);
  async function reflectionBook(user,bookId){
    requireUser(user);
    const shelf=await read(shelfFile(user),emptyShelf()),book=(await allShelfRows(user)).find(b=>b.bookId===bookId);
    if(!book)throw fail('Book unavailable',404);
    return {bookId,contentVersion:book.contentVersion,inMyShelf:!Object.hasOwn(shelf.archived,bookId)&&inMyShelf(shelf,bookId)};
  }
  async function addToShelf(user,{bookId}={}){
    requireUser(user);
    if(!shelfId(bookId)||!publicBooks.has(bookId))throw fail('Select a community book',404);
    return mutate(shelfFile(user),emptyShelf(),shelf=>{
      if(!shelf.added?.includes(bookId)||Object.hasOwn(shelf.archived,bookId)){
        checkShelfRevision(shelf,shelf.revision);
        shelf.added=[...new Set([...(shelf.added||[]),bookId])];
        delete shelf.archived[bookId];
        shelf.revision++;
      }
      return {bookId,inMyShelf:true,shelfRevision:shelf.revision};
    });
  }
  const activeOrder=(shelf,rows)=>{const visible=rows.filter(row=>!Object.hasOwn(shelf.archived,row.bookId)).map(row=>row.bookId),available=new Set(visible);return [...shelf.order.filter(id=>available.has(id)),...visible.filter(id=>!shelf.order.includes(id))];};
  function visibleShelf(shelf,rows){const available=new Set(rows.map(row=>row.bookId));return {revision:shelf.revision,order:shelf.order.length?activeOrder(shelf,rows):[],archived:Object.fromEntries(Object.entries(shelf.archived).filter(([id])=>available.has(id)))};}
  async function shelfState(user){if(!user)return emptyShelf();const [shelf,rows]=await Promise.all([read(shelfFile(user),emptyShelf()),allShelfRows(user)]);return visibleShelf(shelf,rows);}
  // Keep excerpts out of general shelf metadata, including archived rows.
  function latestDeskNote(book,records,latest){
    if(!records||records.bookId!==book.bookId||!book.contentVersion)return latest;
    for(const [field,kind] of [['comments','comment'],['questions','question']]){
      if(!Array.isArray(records[field]))continue;
      for(const row of records[field]){
        if(row?.origin!=='user'||row.deletedAt||row.contentVersion!==book.contentVersion||
           row.bookId&&row.bookId!==book.bookId||typeof row.text!=='string'||!row.text.trim()||
           ![row.id,row.passageId].every(id=>typeof id==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(id)))continue;
        const stamp=Date.parse(row.updatedAt||row.createdAt);
        if(!Number.isFinite(stamp)||latest&&stamp<=latest.stamp)continue;
        const excerpt=Array.from(row.text.trim());
        latest={bookId:book.bookId,contentVersion:book.contentVersion,passageId:row.passageId,
          id:row.id,kind,stamp,text:excerpt.slice(0,140).join('')+(excerpt.length>140?'…':'')};
      }
    }
    return latest;
  }
  async function accountShelf(user,{desk=false}={}){
    requireUser(user);
    for(let attempt=0;attempt<3;attempt++){
      const [shelf,all]=await Promise.all([read(shelfFile(user),emptyShelf()),allShelfRows(user)]),rows=[...new Map(all.map(row=>[row.bookId,row])).values()];
      const order=shelf.order.length?activeOrder(shelf,rows):[],rank=new Map(order.map((id,index)=>[id,index])),pinned=new Set(shelf.pinned||[]),items=new Array(rows.length);let cursor=0;
      let recentNote=null;
      async function worker(){while(cursor<rows.length){
        const index=cursor++,row=rows[index],records=await read(recordFile(user,row.bookId),null);
        if(desk&&!Object.hasOwn(shelf.archived,row.bookId)){
          recentNote=latestDeskNote(row,records,recentNote);
        }
        items[index]=accountBookMetadata({...row,inMyShelf:inMyShelf(shelf,row.bookId),coverImage:coverImage(row)},records,{pinned:pinned.has(row.bookId),shelfPosition:rank.get(row.bookId)});}}
      await Promise.all(Array.from({length:Math.min(6,rows.length)},worker));
      const [after,newRows]=await Promise.all([read(shelfFile(user),emptyShelf()),allShelfRows(user)]);
      if(shelf.revision!==after.revision||digest(JSON.stringify(rows.map(row=>[row.bookId,row.contentVersion])))!==digest(JSON.stringify([...new Map(newRows.map(row=>[row.bookId,row])).values()].map(row=>[row.bookId,row.contentVersion]))))continue;
      const books=items.filter(row=>!Object.hasOwn(shelf.archived,row.bookId));if(order.length)books.sort((a,b)=>rank.get(a.bookId)-rank.get(b.bookId));
      return {kind:'leafhour-account-shelf-v1',...(desk?{recentNote}:{}),books,archivedBooks:items.filter(row=>Object.hasOwn(shelf.archived,row.bookId)).map(row=>({...row,archivedAt:shelf.archived[row.bookId]})),shelfRevision:shelf.revision,shelf:shelfWithPins(shelf,visibleShelf(shelf,rows),rows)};
    }
    throw fail('书架正在另一处更新，请稍后刷新',409);
  }
  const requireShelfRevision=input=>{if(!Number.isSafeInteger(input?.baseRevision)||input.baseRevision<0)throw fail('请先读取当前书架版本，再保存调整');return input.baseRevision;};
  const checkShelfRevision=(shelf,revision)=>{if(shelf.revision!==revision)throw fail('书架已在另一处更新，请刷新后再试',409);if(shelf.revision>=Number.MAX_SAFE_INTEGER)throw fail('书架版本已超过可保存范围',409);};
  async function setShelfPins(user,input){
    requireUser(user);const revision=requireShelfRevision(input);validateShelfOrder(input?.bookIds);if(!input.bookIds.length||typeof input.pinned!=='boolean')throw fail('请选择要置顶的书籍');
    return mutate(shelfFile(user),emptyShelf(),async shelf=>{
      checkShelfRevision(shelf,revision);const rows=await allShelfRows(user),available=new Set(rows.map(row=>row.bookId));if(input.bookIds.some(id=>!available.has(id)))throw fail('找不到要置顶的书籍',404);
      const next=new Set(shelf.pinned||[]);for(const id of input.bookIds){if(input.pinned)next.add(id);else next.delete(id);}if(next.size>shelfLimit)throw fail('置顶书籍较多，请先整理',413);
      if(!Array.isArray(shelf.pinned)||JSON.stringify([...next])!==JSON.stringify(shelf.pinned)){shelf.pinned=[...next];shelf.revision++;}
      return shelfWithPins(shelf,visibleShelf(shelf,rows),rows);
    });
  }
  async function reorderShelf(user,input){
    requireUser(user);const revision=requireShelfRevision(input);validateShelfOrder(input?.bookIds);
    return mutate(shelfFile(user),emptyShelf(),async shelf=>{
      checkShelfRevision(shelf,revision);const rows=await allShelfRows(user),available=new Set(rows.map(row=>row.bookId)),active=activeOrder(shelf,rows);
      if(input.bookIds.some(id=>!available.has(id)||Object.hasOwn(shelf.archived,id)))throw fail('找不到要排列的书籍',404);
      if(input.bookIds.length!==active.length)throw fail('书架已有变化，请刷新后重新排列',409);
      // Keep archived slots so restoring a book returns it to its former place.
      const next=[...input.bookIds];shelf.order=shelf.order.filter(id=>available.has(id)).map(id=>Object.hasOwn(shelf.archived,id)?id:next.shift()).filter(Boolean).concat(next);
      if(shelf.order.length>shelfLimit)throw fail('书架最多支持排列 1000 本书，请先导出整理',413);
      shelf.revision++;return visibleShelf(shelf,rows);
    });
  }
  async function changeArchive(user,id,input,restore){
    requireUser(user);const revision=requireShelfRevision(input);await getBook(user,id);
    return mutate(shelfFile(user),emptyShelf(),async shelf=>{
      checkShelfRevision(shelf,revision);const rows=await allShelfRows(user);
      if(!rows.some(row=>row.bookId===id))throw fail('找不到这本书',404);
      const archived=Object.hasOwn(shelf.archived,id);
      if(restore){if(archived)delete shelf.archived[id];}
      else if(!archived){if(Object.keys(shelf.archived).length>=shelfLimit)throw fail('已移除的书较多，请先导出整理',413);shelf.archived={...shelf.archived,[id]:new Date().toISOString()};}
      if(archived===restore)shelf.revision++;
      return visibleShelf(shelf,rows);
    });
  }
  const archiveBook=(user,id,input)=>changeArchive(user,id,input,false);
  const restoreBook=(user,id,input)=>changeArchive(user,id,input,true);
  async function trash(user){if(!user)return [];const [shelf,rows]=await Promise.all([read(shelfFile(user),emptyShelf()),allShelfRows(user)]);return rows.filter(row=>Object.hasOwn(shelf.archived,row.bookId)).map(row=>({...row,archivedAt:shelf.archived[row.bookId]}));}
  async function list(user,{metadataOnly=false}={}){
    await repairBookAudioIntents(user);
    const [all,shelf]=await Promise.all([allShelfRows(user),user?read(shelfFile(user),emptyShelf()):emptyShelf()]),order=shelf.order.length?activeOrder(shelf,all):null,positions=order&&new Map(order.map((id,index)=>[id,index])),rows=all.filter(row=>!Object.hasOwn(shelf.archived,row.bookId));
    if(positions)rows.sort((a,b)=>positions.get(a.bookId)-positions.get(b.bookId));
    return Promise.all(rows.map(async originalRow=>{
      const row={...originalRow,inMyShelf:inMyShelf(shelf,originalRow.bookId),coverImage:coverImage(originalRow)};
      if(!user||metadataOnly)return {...row,...(positions?{shelfPosition:positions.get(row.bookId)}:{}),resume:null,journey:null,...(user?{personalizationPending:true}:{})};
      const data=await read(recordFile(user,row.bookId),{position:null});
      // Private indexes may carry an older language guess. Use the source already
      // loaded on this path; metadataOnly above keeps its existing fast snapshot.
      const book=publicBooks.get(row.bookId)||await read(bookFile(user,row.bookId),null);
      const sourceLanguage=book?.visibility==='private'&&book.sections?inferSourceLanguage(book.sections.flatMap(s=>s.paragraphs).slice(0,10).map(p=>p.original).join('\n')):row.sourceLanguage||book?.sourceLanguage||(book?.sections?inferSourceLanguage(book.sections.flatMap(s=>s.paragraphs).slice(0,10).map(p=>p.original).join('\n')):null);
      const overlay=await read(path.join(userDir(user),'translations',digest(row.bookId)+'.json'),{});
      if(book)for(const p of book.sections?.flatMap(section=>section.paragraphs)||[])if(overlay[p.id]?.contentVersion===book.contentVersion)Object.assign(p,translationPayload(overlay[p.id]));
      return {...row,...bookReadingLanguages({...book,sourceLanguage},overlay),topics:row.topics||book?.topics||[],...(positions?{shelfPosition:positions.get(row.bookId)}:{}),resume:book&&data.position?resumeSummary(book,data.position):null,journey:book?readingJourney(book,data):null};
    }));
  }
  const coverJobs=new Map();let coverQueue=Promise.resolve();
  const coverResult=bytes=>({mimeType:'image/webp',bytes});
  async function generatedCover(user,book){
    const file=path.join(userDir(user),'covers',book.source.sha256+'-ai-v1.json'),cached=await read(file,null);
    if(cached?.data)return coverResult(Buffer.from(cached.data,'base64'));
    if(!coverGenerator)throw fail('这本书没有原文件封面',404);
    await authorizeGeneration(user);
    const token=randomUUID(),leaseMs=150000;let localLock=false;
    if(!dataStore){
      await mkdir(path.dirname(file),{recursive:true,mode:0o700});
      const lock=file+'.lease';
      try{const info=await stat(lock);if(Date.now()-info.mtimeMs>leaseMs)await unlink(lock);}catch(error){if(error.code!=='ENOENT')throw error;}
      try{const handle=await open(lock,'wx',0o600);await handle.close();localLock=true;}catch(error){if(error.code==='EEXIST')throw fail('封面正在准备，请稍后再看',503);throw error;}
    }
    try{
      const claim=await mutate(file,{},state=>{
        if(state.data)return {data:state.data};
        // A lease expiring does not prove the provider did not charge. Only
        // an explicit rejection can release a dispatched request for retry.
        if(state.requestedAt||state.token||state.retryAfter>Date.now()||state.leaseUntil>Date.now())return {};
        state.leaseUntil=Date.now()+leaseMs;state.token=token;state.requestedAt=new Date().toISOString();return {mine:true};
      });
      if(claim.data)return coverResult(Buffer.from(claim.data,'base64'));
      if(!claim.mine)throw fail('封面正在准备，请稍后再看',503);
      try{
        const generated=await withBackendExecutionAuthority(user,async()=>{const fresh=await getBook(user,book.bookId);return fresh.contentVersion===book.contentVersion;},()=>coverGenerator({bookId:book.bookId,contentVersion:book.contentVersion,title:book.title,author:book.author}));
        if(!Buffer.isBuffer(generated?.bytes)||!generated.bytes.length||generated.bytes.length>1024*1024)throw Error('Invalid cover');
        await withCandidateDelivery(generated,()=>mutate(file,{},state=>{if(state.token!==token)throw fail('封面任务已变化，请稍后再看',503);Object.assign(state,{data:generated.bytes.toString('base64'),kind:'ai-generated',model:generated.model,prompt:generated.prompt,createdAt:new Date().toISOString(),leaseUntil:0,retryAfter:0});delete state.token;}));
        return coverResult(generated.bytes);
      }catch(error){
        const privacyRejected=error.privacyRejected===true&&error.submissionState==='rejected';
        await mutate(file,{},state=>{if(state.token===token){state.leaseUntil=0;state.retryAfter=privacyRejected?0:Date.now()+15*60*1000;state.failure=privacyRejected||error.coverGenerationStatus==='rejected'?'rejected':'uncertain';if(state.failure==='rejected')delete state.requestedAt;delete state.token;}});
        if(privacyRejected)throw error;
        throw fail('封面暂时未能生成，原文可以继续阅读',502);
      }
    }finally{if(localLock)await unlink(file+'.lease').catch(()=>{});}
  }
  async function getCover(user,id){
    requireUser(user);const index=await read(path.join(userDir(user),'index.json'),{books:[]}),book=index.books.find(row=>row.bookId===id&&row.visibility==='private');
    if(hasVideoCover(book)&&/^private-transcript-[a-f0-9]{28}$/.test(id)){
      const cover=await read(path.join(userDir(user),'covers',id+'-youtube.json'),null);
      if(cover?.data)return coverResult(Buffer.from(cover.data,'base64'));
      throw fail('视频封面不可用',404);
    }
    if(!book||['article','transcript'].includes(book.source?.kind)||!['pdf','epub','txt','md','markdown'].includes(book.source?.format))throw fail('这本书没有原文件封面',404);
    const hash=book.source.sha256;if(!/^[a-f0-9]{64}$/.test(hash||''))throw fail('找不到原文件封面',404);
    const file=path.join(userDir(user),'covers',hash+'-v1.json'),cached=await read(file,null);
    if(cached?.data)return coverResult(Buffer.from(cached.data,'base64'));
    const key=user.id+':'+hash;
    if(!coverJobs.has(key)){
      const sourceWork=coverQueue.catch(()=>{}).then(async()=>{
        if(cached?.missing||!['pdf','epub'].includes(book.source.format))return null;
        const originalFile=path.join(userDir(user),'originals',hash);let info;
        try{info=dataStore?await dataStore.blobInfo(originalFile):await stat(originalFile);}catch(error){if(error.code==='ENOENT')throw fail('找不到原文件封面',404);throw error;}
        if(!info||info.size>MAX_FILE_BYTES)throw fail('找不到原文件封面',404);
        const bytes=await (dataStore?dataStore.blob(originalFile):readFile(originalFile));
        if(bytes.length>MAX_FILE_BYTES||digest(bytes)!==hash)throw fail('原文件校验失败，请重新上传',409);
        const cover=await (documentMetadata?documentMetadata(bytes,{filename:book.source.filename||'',format:book.source.format}).then(result=>result.cover):deriveImportedCover(bytes,book.source.format)).catch(error=>{if(error.status===422)return null;throw error;});
        await mutate(file,{},data=>Object.assign(data,cover?{data:cover.toString('base64')}:{missing:true}));
        if(!cover)return null;
        return {mimeType:'image/webp',bytes:cover};
      });
      coverQueue=sourceWork.catch(()=>{});
      const work=sourceWork.then(cover=>cover||generatedCover(user,book));coverJobs.set(key,work);
      work.finally(()=>coverJobs.delete(key)).catch(()=>{});
    }
    return coverJobs.get(key);
  }
  async function importDocument(user,input){requireUser(user);return importExtracted(user,{...input,extracted:await documentExtractor(input)});}
  async function saveOriginalBytes(user,hash,bytes){
    const originals=path.join(userDir(user),'originals'),destination=path.join(originals,hash);
    if(dataStore){await dataStore.putBlob(destination,bytes);return;}
    await mkdir(originals,{recursive:true,mode:0o700});
    const temporary=destination+'.'+randomUUID()+'.pending';
    await writeFile(temporary,bytes,{mode:0o600});
    await rename(temporary,destination);
  }
  async function importArticle(user,article,{authorize}={}){
    requireUser(user);
    const {url,title,author,bytes,extracted}=article;
    const kind=article.kind==='transcript'?'transcript':'article';
    const id='private-'+kind+'-'+digest(user.id+'|'+url).slice(0,28);
    const file=bookFile(user,id),indexFile=path.join(userDir(user),'index.json');
    let book=await read(file,null);
    if(!book){
      const hash=digest(bytes);
      const filename=Array.from(title.replace(/[\\/:*?"<>|\u0000-\u001f]/g,' ').trim()).slice(0,100).join('')||'article';
      const candidate=makeBook({bookId:id,filename:filename+'.md',sourceHash:hash,extracted,title,author,sourceUrl:url,article:true});
      candidate.source.kind=kind;
      if(kind==='transcript'&&article.captions){
        candidate.source.captions={...article.captions,thumbnail:Boolean(article.thumbnail)};
      }
      bookCapacity(candidate);
      await authorize?.();
      await saveOriginalBytes(user,hash,bytes);
      if(hasVideoCover(candidate)){
        await rawMutate(path.join(userDir(user),'covers',id+'-youtube.json'),{},record=>{
          record.data??=article.thumbnail.toString('base64');
        },{beforeCommit:authorize});
      }
      // One identity per publisher URL. Concurrent imports and future
      // source edits keep the first snapshot and its passage anchors.
      // This is insert-only, so a duplicate cannot invalidate a reader
      // snapshot while the first import is publishing it.
      book=await rawMutate(file,{},data=>{
        if(!data.bookId)Object.assign(data,candidate);
        return structuredClone(data);
      },{beforeCommit:authorize});
    }
    await authorize?.();
    const index=await read(indexFile,{books:[]});
    let status='existing';
    if(!index.books.some(row=>row.bookId===id)){
      await chapterReads.manifest(user,id);
      status=await mutate(indexFile,{books:[]},data=>{
        if(data.books.some(row=>row.bookId===id))return 'existing';
        data.books.push(brief(book));
        return 'imported';
      },{beforeCommit:authorize});
    }
    const shelf=await read(shelfFile(user),emptyShelf());
    return {bookId:id,title:book.title.en||book.title.zh,author:book.author,sourceUrl:book.source.url,
      publicationDate:book.source.publicationDate||null,status:Object.hasOwn(shelf.archived,id)?'archived':status};
  }
  async function findDuplicate(user,{sha256}={}){
    requireUser(user);if(typeof sha256!=='string'||!/^[a-f0-9]{64}$/.test(sha256))throw fail('原件摘要无效');
    const canonical='private-'+digest(user.id+sha256).slice(0,24),first=await read(bookFile(user,canonical),null);
    if(first?.source?.sha256===sha256)return {bookId:first.bookId,title:first.title};
    const index=await read(path.join(userDir(user),'index.json'),{books:[]});
    for(const row of index.books.filter(b=>b.source?.sha256===sha256)){const candidate=await read(bookFile(user,row.bookId),null);if(candidate?.contentVersion===sha256&&candidate.source?.sha256===sha256)return {bookId:candidate.bookId,title:candidate.title};}
    return null;
  }
  async function importExtracted(user,input){
    requireUser(user);const policy=input.duplicatePolicy??'keep';
    if(!['keep','replace','new'].includes(policy))throw fail('重复书籍处理方式无效');
    if(policy==='new'&&(typeof input.operationId!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(input.operationId)))throw fail('新副本需要稳定的操作标识');
    const reference=input.verifiedSource!==undefined?resolveVerifiedSource(user,input.verifiedSource):null,extracted=input.extracted,hash=reference?.sha256||digest(input.bytes);
    const duplicate=policy==='new'?null:await findDuplicate(user,{sha256:hash});
    let id=policy==='new'?'private-copy-'+digest(user.id+'|'+input.operationId.toLowerCase()).slice(0,32):duplicate?.bookId||'private-'+digest(user.id+hash).slice(0,24),existing=await read(bookFile(user,id),null);
    if(existing&&existing.source?.sha256!==hash)throw fail('已保存的原文版本与此文件不一致，未覆盖书籍或记录',409);
    const book=existing||makeBook({bookId:id,filename:input.filename,sourceHash:hash,extracted});
    if(!existing)bookCapacity(book);
    if(reference)await reference.adopt(path.join(userDir(user),'originals',hash),dataStore);
    else await saveOriginalBytes(user,hash,input.bytes);
    if(!existing||policy==='replace')await mutate(bookFile(user,id),{},data=>{
      if(data.bookId){if(data.source?.sha256!==hash)throw fail('此操作标识已用于另一份原件',409);return;}
      Object.assign(data,book);
    });
    // Publish the shelf entry after chapter storage is readable. A failed build
    // keeps the canonical source private and lets the same import reconcile it.
    await chapterReads.manifest(user,id);
    const indexFile=path.join(userDir(user),'index.json');
    let alreadyVisible=false;try{alreadyVisible=(await read(indexFile,{books:[]})).books.some(row=>row.bookId===id);}catch{}
    const audioIntent=alreadyVisible?null:await captureBookAudioIntent(user,book);
    // Shelf visibility and the captured consent intent share the same CAS.
    await mutate(indexFile,{books:[]},data=>{if(!data.books.some(b=>b.bookId===id))data.books.push({...brief(book),...(audioIntent?{_bookAudioImport:audioIntent}:{})});});
    bookAudioSettled.delete(bookAudioKey(user,id));
    if(existing)await mutate(shelfFile(user),emptyShelf(),shelf=>{if(Object.hasOwn(shelf.archived,id)){if(shelf.revision>=Number.MAX_SAFE_INTEGER)throw fail('书架版本已超过可保存范围',409);delete shelf.archived[id];shelf.revision++;}});
    const result=await getBook(user,id);
    // Persist the audio job after publication; synthesis itself is independent.
    // Audio setup failure must never revoke a readable, committed source.
    if(!captureBookAudioImport&&onBookImported)try{await onBookImported(user,result);}catch{}
    if(!existing&&coverGenerator&&schedule&&['txt','md','markdown'].includes(book.source?.format)){
      // Register with the host's waitUntil before returning the upload receipt.
      // A visible card joins this same job; text never waits for image generation.
      const work=getCover(user,id).catch(()=>null);try{schedule(work);}catch{}
    }
    return result;
  }
  async function sourceEvidence(user,id,input){
    requireUser(user);const book=await getBook(user,id),passage=allPassages(book).find(p=>p.id===input?.passageId);if(!passage)throw fail('找不到来源段落',404);const original=await getOriginal(user,id);
    if(book.source.format==='epub')return {format:'epub',sha256:original.sha256,...epubSourceEvidence(original.bytes,passage.source)};
    if(book.source.format==='pdf'){const page=input?.page??passage.source?.pdfPage;return {format:'pdf',sha256:original.sha256,page,pages:passage.source?.pdfPages||[passage.source?.pdfPage].filter(Boolean),image:await renderPdfEvidence(original.bytes,page)};}
    const decoded=decodePlainText(original.bytes),text=passage.source?.textNormalization==='lf'?decoded.replace(/\r\n?/g,'\n'):decoded,at=Number.isSafeInteger(passage.source?.textOffset)?passage.source.textOffset:text.indexOf(passage.original),offset=Math.max(0,at-1000);return {format:book.source.format,sha256:original.sha256,sourceText:text.slice(offset,offset+50000),truncated:offset>0||offset+50000<text.length};
  }
  async function sourceReview(user,id){
    requireUser(user);const book=await getBook(user,id);if(book.visibility!=='private')throw fail('请在自己的来源文件中校对，公版目录不会被修改',403);
    const info=await originalInfo(user,id),personal=await recordsForBook(user,book);
    return {bookId:id,contentVersion:book.contentVersion,contentManifest:transferBook(book),source:{...book.source,...(book.source.revision?{revision:{parentBookId:book.source.revision.parentBookId,parentContentVersion:book.source.revision.parentContentVersion,operation:book.source.revision.operation}}:{})},original:info,chapters:book.chapters.length,sections:book.sections.length,paragraphs:allPassages(book).length,reviewed:allPassages(book).filter(p=>p.source?.review==='visually_checked').length,pendingAnchors:personal.pendingAnchors||[],migration:personal.sourceRevisionMigration||null};
  }
  async function createSourceRevision(user,id,input){
    requireUser(user);const before=await getBook(user,id);if(before.visibility!=='private')throw fail('共享目录不可校对，请使用自己的原件',403);
    if(input?.baseContentVersion!==before.contentVersion)throw fail('原文版本已变化，请重新读取后校对',409);
    const original=await getOriginal(user,id);let pdfPages=null,extracted=null;
    if(before.source.format==='pdf'){const {PDFDocument}=await import('pdf-lib');try{const pdf=await PDFDocument.load(original.bytes,{updateMetadata:false});pdfPages=pdf.getPageCount();}catch{throw fail('PDF 原件无法核对，请检查是否损坏或加密',422);}}
    if(input.operation==='reextract')extracted=await documentExtractor({filename:original.filename,bytes:original.bytes});
    const built=buildSourceRevision({book:before,input,userId:user.id,pdfPages,extracted}),book=built.book;bookCapacity(book);
    const saved=await read(recordFile(user,book.bookId),null);
    // A completed retry is read-only: never resnapshot or overwrite a later note.
    if(!saved?.sourceRevisionMigration){
      const incoming=migrateSourceNotes(before,book,await recordsForBook(user,before),built.anchorMap);incoming.sourceRevisionMigration={parentBookId:id,parentContentVersion:before.contentVersion,contentVersion:book.contentVersion,completedAt:new Date().toISOString()};
      validateLibraryBackup({kind:'marginalia-library',schemaVersion:1,books:[{book,records:incoming}]});guardRecordSize(incoming);
      await mutate(bookFile(user,book.bookId),{},data=>{if(data.bookId){if(data.contentVersion!==book.contentVersion||data.source?.revision?.parentBookId!==id)throw fail('修订版本标识冲突，原书已保留',409);}else Object.assign(data,book);});
      await mutate(recordFile(user,book.bookId),emptyRecords(book),data=>{if(data.sourceRevisionMigration)return;const merged=mergedPersonalRecords(book,data,incoming,{preserveExisting:true});guardRecordSize(merged);Object.assign(data,merged);});
    }
    const actual=await getBook(user,book.bookId),personal=await recordsForBook(user,actual);validatePendingAnchors(personal,actual);
    await mutate(path.join(userDir(user),'index.json'),{books:[]},data=>{if(!data.books.some(row=>row.bookId===actual.bookId))data.books.push(brief(actual));});
    await chapterReads.manifest(user,actual.bookId);
    return {book:actual,migrated:personal.comments.length+personal.questions.length,pending:personal.pendingAnchors?.filter(row=>row.state==='pending').length||0,originalBookId:id,originalPreserved:true};
  }
  async function resolveSourceAnchor(user,id,input){
    requireUser(user);const book=await getBook(user,id);if(!input||input.contentVersion!==book.contentVersion||!allPassages(book).some(p=>p.id===input.passageId))throw fail('请选择当前修订中的来源段落',409);
    return mutate(recordFile(user,id),emptyRecords(book),data=>{const pending=data.pendingAnchors?.find(row=>row.id===input.pendingId);if(!pending)throw fail('找不到待确认的私人记录',404);
      if(pending.state==='resolved'){if(pending.passageId!==input.passageId)throw fail('这条记录已确认到另一段，请重新读取',409);return structuredClone(pending);}
      const note={...pending.record,bookId:id,contentVersion:book.contentVersion,passageId:input.passageId},same=data[pending.type].find(row=>row.id===note.id);
      if(same)throw fail('此记录标识已在当前修订使用，原话和待确认记录均保留',409);
      data[pending.type].push(note);Object.assign(pending,{state:'resolved',passageId:input.passageId,recordId:note.id,resolvedAt:new Date().toISOString()});validatePendingAnchors(data,book);guardRecordSize(data);return structuredClone(pending);
    });
  }
  async function originalInfo(user,id){
    requireUser(user);const book=await getBook(user,id);if(book.visibility!=='private')throw fail('公版书请使用书籍出处查看底本',404);
    const hash=book.source?.sha256;if(!hasOriginalSourceVersion(book))throw fail('原文件信息不完整，请保留提取原文并重新上传原文件',409);
    const filename=typeof book.source.filename==='string'?book.source.filename:'original.'+book.source.format;
    try{const file=dataStore?await dataStore.blobInfo(path.join(userDir(user),'originals',hash)):await stat(path.join(userDir(user),'originals',hash));if(!file)throw Object.assign(new Error('Missing original'),{code:'ENOENT'});if((file.isFile&&!file.isFile())||file.size>MAX_FILE_BYTES)throw fail('原文件不完整，请重新上传',409);return {available:true,filename,format:book.source.format,bytes:file.size,sha256:hash};}
    catch(error){if(error.code!=='ENOENT')throw error;return {available:false,filename,format:book.source.format,reason:'此书房没有原文件。JSON 备份只包含提取文字与记录；重新上传同一原文件即可补回。'};}
  }
  async function getOriginal(user,id){
    const info=await originalInfo(user,id);if(!info.available)throw fail(info.reason,404);const book=await getBook(user,id),bytes=await (dataStore?dataStore.blob(path.join(userDir(user),'originals',book.source.sha256)):readFile(path.join(userDir(user),'originals',book.source.sha256)));
    if(bytes.length>MAX_FILE_BYTES||digest(bytes)!==book.source.sha256)throw fail('原文件校验失败，未提供损坏的文件，请重新上传',409);
    return {...info,bytes};
  }
  async function originalParts(user,id){const info=await originalInfo(user,id);if(!info.available)throw fail(info.reason,404);if(!dataStore?.blobDownloads)throw fail('本机原件使用直接下载',404);return {...info,parts:await dataStore.blobDownloads(path.join(userDir(user),'originals',info.sha256),{size:info.bytes,sha256:info.sha256})};}
  async function originalRange(user,id,{offset,length,sha256}){
    requireUser(user);if(typeof id!=='string'||id.length>128)throw fail('找不到这本书',404);if(!Number.isSafeInteger(offset)||offset<0||!Number.isSafeInteger(length)||length<1||length>1048576)throw fail('原文件分段位置无效');
    const index=await read(path.join(userDir(user),'index.json'),{books:[]}),entry=index.books.find(row=>row.bookId===id&&row.visibility==='private');
    if(!entry)throw fail('找不到这本书',404);const hash=entry.source?.sha256;
    if(typeof hash!=='string'||!/^[a-f0-9]{64}$/.test(hash)||hash!==sha256)throw fail('原文件版本无法核对，请重新打开书籍',409);
    const file=path.join(userDir(user),'originals',hash);
    if(dataStore?.blobRange)return dataStore.blobRange(file,{offset,length,sha256:hash});
    const handle=await open(file,'r');try{const {size}=await handle.stat();if(size>MAX_FILE_BYTES||offset+length>size)throw fail('原文件分段超出范围');const bytes=Buffer.alloc(length),result=await handle.read(bytes,0,length,offset);if(result.bytesRead!==length)throw fail('原文件分段不完整',409);return {bytes,offset,total:size};}finally{await handle.close();}
  }
  async function originalDownload(user,id){
    const file=await getOriginal(user,id),book=await getBook(user,id);if(file.bytes.length>8*1024*1024)throw fail('大原件请在阅读页使用“下载原文件校对”，分块校验后下载',413);
    return {...file,bytes:undefined,url:await dataStore.signedBlob(path.join(userDir(user),'originals',book.source.sha256))};
  }
  async function recordsForBook(user,book){if(!user)return emptyRecords(book);const data=readingDefaults(await read(recordFile(user,book.bookId),emptyRecords(book)));data.position=alignReadingPosition(book,data.position);if(data.listeningPosition)data.listeningPosition=alignReadingPosition(book,data.listeningPosition);return data;}
  async function recordSource(user,id){
    const shared=publicBooks.get(id);if(shared)return {book:shared};
    const snapshot=await chapterReads.manifest(user,id);return {book:snapshot.book,snapshot};
  }
  async function assertRecordSource(user,id,source){if(source.snapshot)await chapterReads.assertCurrent(user,id,source.snapshot);}
  async function records(user,id){const source=await recordSource(user,id),value=await recordsForBook(user,source.book);await assertRecordSource(user,id,source);return value;}
  // This read projection never loads source books, translation overlays or introductions.
  async function notebookPage(user,{cursor=null,limit=12,readSavedAnnotations,bookIds}={}){
    requireUser(user);if(!Number.isInteger(limit)||limit<1||limit>12)throw fail('Invalid notebook page size',400);
    const [available,shelf]=await Promise.all([allShelfRows(user),read(shelfFile(user),emptyShelf())]);
    const chosen=bookIds?new Set(bookIds):null;
    const books=[...new Map(available.filter(row=>!chosen||chosen.has(row.bookId)).map(({bookId,contentVersion,title,author})=>[bookId,{bookId,contentVersion,title,author}])).values()].sort((a,b)=>a.bookId.localeCompare(b.bookId));
    const scope=digest(JSON.stringify([user.id,books,shelf.revision,shelf.archived]));let offset=0;
    if(cursor!==null){
      if(typeof cursor!=='string'||cursor.length>256||! /^[A-Za-z0-9_-]+$/.test(cursor))throw fail('Invalid notebook cursor',400);
      let decoded;try{decoded=JSON.parse(Buffer.from(cursor,'base64url').toString('utf8'));}catch{throw fail('Invalid notebook cursor',400);}
      if(!decoded||Object.keys(decoded).sort().join(',')!=='offset,scope'||!Number.isSafeInteger(decoded.offset)||decoded.offset<0||typeof decoded.scope!=='string'||!/^[a-f0-9]{64}$/.test(decoded.scope))throw fail('Invalid notebook cursor',400);
      if(decoded.scope!==scope)throw fail('Notebook shelf changed; retry',409);offset=decoded.offset;if(offset>books.length)throw fail('Invalid notebook cursor',400);
    }
    const batch=books.slice(offset,offset+limit),results=new Array(batch.length);let work=0;
    const fields=['id','bookId','origin','text','quote','quoteOrigin','quoteLanguage','quoteVariant','clientPlatform','passageId','parts','contentVersion','createdAt','updatedAt','revision','lastEditId','status'];
    async function worker(){while(work<batch.length){const index=work++,book=batch[index];try{
      const stored=await read(recordFile(user,book.bookId),emptyRecords(book));if(stored?.bookId!==book.bookId)throw Error('Unmatched records');
      const records={bookId:book.bookId,contentVersion:stored.contentVersion};
      for(const kind of ['comments','questions','highlights'])records[kind]=(Array.isArray(stored[kind])?stored[kind]:[]).filter(row=>row?.origin==='user'&&!row.deletedAt&&(row.bookId===undefined||row.bookId===book.bookId)).map(row=>Object.fromEntries(fields.filter(key=>Object.hasOwn(row,key)).map(key=>[key,row[key]])));
      if(readSavedAnnotations)records.annotations=await readSavedAnnotations(user,book.bookId);
      const entry={book,records},bytes=Buffer.byteLength(JSON.stringify(entry));results[index]=bytes>3500000?{failed:{...book,fallback:true}}:{entry,bytes};
    }catch{results[index]={failed:book};}}}
    await Promise.all(Array.from({length:Math.min(3,batch.length)},worker));
    const entries=[],failed=[],included=[];let bytes=0,consumed=0;
    for(let index=0;index<batch.length;index++){const result=results[index];if(result.entry&&entries.length&&bytes+result.bytes>3500000)break;included.push(batch[index]);consumed++;if(result.failed)failed.push(result.failed);else{entries.push(result.entry);bytes+=result.bytes;}}
    const completed=offset+consumed,nextCursor=completed<books.length?Buffer.from(JSON.stringify({scope,offset:completed})).toString('base64url'):null;
    return {books:included,entries,failed,completed,total:books.length,nextCursor};
  }

  const guardRecordSize=data=>{if(dataStore&&Buffer.byteLength(JSON.stringify(data))>3500000)throw Object.assign(fail('阅读记录已超过云端单书容量，请保留导出备份并在本机继续',413),{code:'PERSONAL_RECORD_CAPACITY'});};
  async function saveReadingSession(user,id,input,{macClient=false}={}){
    requireUser(user);
    const source=await recordSource(user,id),book=source.book,submitted=normalizeReadingSession(input,book);
    return mutate(recordFile(user,id),emptyRecords(book),async raw=>{
      await assertRecordSource(user,id,source);
      const data=readingDefaults(raw),index=data.readingSessions.findIndex(s=>s.id===submitted.id);
      const previous=index>=0?data.readingSessions[index]:null;
      if(!previous&&data.readingSessions.length>=10000)throw fail('阅读时段较多，请保留导出备份',413);
      // A session already started with the legacy native label keeps that label.
      const next=macClient&&submitted.clientPlatform==='ios'&&previous?.clientPlatform!=='ios'?{...submitted,clientPlatform:'macos'}:submitted;
      const merged=mergeReadingSession(previous,next),saved=merged===previous?previous:{...merged,recordedAt:new Date().toISOString()};
      if(index>=0)data.readingSessions[index]=saved;
      else data.readingSessions.push(saved);
      guardRecordSize(data);
      return saved;
    });
  }
  async function recordReadingMilestone(user,id,input){
    requireUser(user);const source=await recordSource(user,id),book=source.book,mark=normalizeReadingMilestone(input,book);
    return mutate(recordFile(user,id),emptyRecords(book),async raw=>{await assertRecordSource(user,id,source);const data=readingDefaults(raw),old=data.readingMilestones.find(r=>r.id===mark.id);if(old){if(old.type!==mark.type||old.chapterId!==mark.chapterId||old.contentVersion!==mark.contentVersion)throw fail('阅读标记标识冲突，原标记已保留',409);return old;}if(data.readingMilestones.length>=10000)throw fail('阅读标记较多，请保留导出备份',413);data.readingMilestones.push(mark);guardRecordSize(data);return mark;});
  }
  async function setReadingGoal(user,id,input){
    requireUser(user);const book=await getBook(user,id),goal=normalizeReadingGoal({minutes:input?.minutes});return mutate(recordFile(user,id),emptyRecords(book),raw=>{const data=readingDefaults(raw);data.readingGoal=goal;guardRecordSize(data);return goal;});
  }
  async function arrivalEntries(user){
    const [rows,shelf]=await Promise.all([allShelfRows(user),read(shelfFile(user),emptyShelf())]);
    return Promise.all(rows.filter(row=>!Object.hasOwn(shelf.archived,row.bookId)).map(async book=>({book,records:await read(recordFile(user,book.bookId),emptyRecords(book))})));
  }
  async function arrival(user,query){
    requireUser(user);buildLibraryArrival([],query);
    return buildLibraryArrival(await arrivalEntries(user),query);
  }
  async function discussionAnchor(user,query){
    requireUser(user);buildLibraryArrival([],query);
    const entries=await arrivalEntries(user),{lastRead}=buildLibraryArrival(entries,query),now=Date.now();
    let latest=lastRead?.chapterId&&lastRead.passageId
      ? {...lastRead,contentVersion:entries.find(row=>row.book.bookId===lastRead.bookId)?.book.contentVersion}:null;
    for(const {book,records} of entries){
      const {resume}=accountBookMetadata(book,records,{now});
      if(!resume)continue;
      const at=resume.observedAt||resume.updatedAt, time=Date.parse(at);
      if(!Number.isFinite(time)||time>now||latest&&time<=Date.parse(latest.at))continue;
      latest={bookId:book.bookId,contentVersion:book.contentVersion,chapterId:resume.chapterId,passageId:resume.passageId,at};
    }
    return latest;
  }
  async function readingActivity(user,query){
    requireUser(user);buildReadingCalendar([],query);const index=await read(path.join(userDir(user),'index.json'),{books:[]}),ids=[...new Set([...publicBooks.keys(),...index.books.map(b=>b.bookId)])];
    const entries=await Promise.all(ids.map(async id=>{const book=publicBooks.get(id)||await read(bookFile(user,id),null);if(!book)return null;return {book,records:await read(recordFile(user,id),emptyRecords(book))};}));return buildReadingCalendar(entries.filter(Boolean),query);
  }
  async function readingSummary(user,query){
    requireUser(user);buildReadingSummary([],query);
    const rows=[...new Map((await allShelfRows(user)).map(row=>[row.bookId,row])).values()],entries=new Array(rows.length);let offset=0;
    const array=value=>Array.isArray(value)?value:[];
    const needsSource=(row,records)=>records?.bookId===row.bookId&&(array(records.readingSessions).some(session=>session?.bookId===row.bookId&&session.contentVersion===row.contentVersion&&isReadingTimeSource(session.source)&&array(session.segments).length>0)||['comments','questions'].some(field=>array(records[field]).some(note=>note?.origin==='user'&&!note.deletedAt&&typeof note.text==='string'))||array(records.readingMilestones).some(mark=>mark?.origin==='user'&&['chapter_read','book_finished'].includes(mark.type)));
    async function worker(){while(offset<rows.length){
      const index=offset++,row=rows[index],records=await read(recordFile(user,row.bookId),null);
      // Keep zero-duration catalog rows without building account chapter caches.
      // Only real personal activity needs source anchors/version validation.
      if(!needsSource(row,records)){const book={...row,sections:[],chapters:row.chapterIndex||[]};entries[index]={book,records:emptyRecords(book)};continue;}
      const shared=publicBooks.get(row.bookId);if(shared){entries[index]={book:shared,records};continue;}
      const snapshot=await chapterReads.manifest(user,row.bookId);entries[index]={book:snapshot.book,records};await chapterReads.assertCurrent(user,row.bookId,snapshot);
    }}
    await Promise.all(Array.from({length:Math.min(3,rows.length)},worker));return buildReadingSummary(entries,query);
  }
  async function accountReading(user, action, args, {timeZone, now=Date.now(), signal}={}){
    requireUser(user);
    if(user.is_anonymous)throw fail('请先登录自己的书房',401);
    signal?.throwIfAborted();
    const [all,shelf]=await Promise.all([allShelfRows(user),read(shelfFile(user),emptyShelf())]);
    const rows=[...new Map(all.map(row=>[row.bookId,row])).values()].filter(row=>!args.bookId||row.bookId===args.bookId);
    const entries=new Array(rows.length);
    let next=0,missingBooks=0;
    const inspectProgress=action==='reader_get_book_progress';
    async function worker(){
      while(next<rows.length){
        signal?.throwIfAborted();
        const index=next++,row=rows[index];
        try{
          const stored=await read(recordFile(user,row.bookId),null);
          const archived=Object.hasOwn(shelf.archived,row.bookId);
          if(stored && stored.bookId!==row.bookId){missingBooks++;continue;}
          const records=stored||emptyRecords(row);
          const hasFacts=action==='reader_get_reading_stats'
            ? records.readingSessions?.length
            : records.position||records.readingSessions?.length||records.readingMilestones?.length;
          if(!inspectProgress&&!hasFacts){
            if(args.bookId)entries[index]={book:{...row,chapters:[],sections:[]},records:emptyRecords(row),archived};
            continue;
          }
          const publicBook=publicBooks.get(row.bookId);
          if(publicBook){entries[index]={book:publicBook,records,archived};continue;}
          const snapshot=await chapterReads.manifest(user,row.bookId);
          await chapterReads.assertCurrent(user,row.bookId,snapshot);
          entries[index]={book:snapshot.book,records,archived};
        }catch(error){
          signal?.throwIfAborted();
          missingBooks++;
        }
      }
    }
    await Promise.all(Array.from({length:Math.min(3,rows.length)},worker));
    signal?.throwIfAborted();
    return accountReadingResult(action,entries.filter(Boolean),args,{timeZone,now,missingBooks});
  }
  // Selected saved records are resolved as the owner. The caller supplies keys and revisions only.
  const workspaceStateFile=user=>path.join(userDir(user),'notebook-workspace.json');
  async function workspaceRecords(user,noteKeys,{readSavedAnnotations}={}){
    requireUser(user);if(!Array.isArray(noteKeys)||noteKeys.length>10000)throw fail('Invalid note selection',400);
    return Promise.all(noteKeys.map(async noteKey=>{
      let parts;try{parts=JSON.parse(noteKey);}catch{throw fail('Invalid note key',400);}
      if(!Array.isArray(parts)||parts.length!==3||parts.some(v=>typeof v!=='string'||!v||v.length>128)||!['comment','question','highlight','annotation'].includes(parts[1])||JSON.stringify(parts)!==noteKey)throw fail('Invalid note key',400);
      const [bookId,kind,id]=parts,book=(await chapterReads.manifest(user,bookId)).book;
      const stored=kind==='annotation'?{annotations:await readSavedAnnotations?.(user,bookId)}:await read(recordFile(user,bookId),emptyRecords(book));
      const field={comment:'comments',question:'questions',highlight:'highlights',annotation:'annotations'}[kind];
      const origin=kind==='annotation'?'ai':'user';
      const record=stored[field]?.find(row=>row.id===id&&!row.deletedAt&&row.origin===origin&&(row.bookId===undefined||row.bookId===bookId));
      if(!record||record.contentVersion!==book.contentVersion)throw fail('Saved note is unavailable',404);
      const snapshot={noteKey,bookId,kind,recordId:id,revision:record.revision||0,contentVersion:record.contentVersion,title:book.title,author:book.author||'',origin,...(kind==='annotation'?{annotationSource:record.provenance?.source}:{}),createdAt:record.createdAt||null,updatedAt:record.updatedAt||record.createdAt||null,text:record.text||'',quote:record.quote||null,quoteOrigin:record.quoteOrigin||null,quoteLanguage:record.quoteLanguage||null,parts:record.parts||null,passageId:record.passageId||null};
      return {...snapshot,sourceHash:digest(JSON.stringify(canonicalWorkspaceValue(snapshot)))};
    }));
  }
  async function addHighlight(user,id,input){
    requireUser(user);const book=await getBook(user,id);
    return mutate(recordFile(user,id),emptyRecords(book),raw=>{
      if(input.clientPlatform!==undefined&&!READING_RECORD_PLATFORMS.includes(input.clientPlatform))throw fail('记录来源不正确');
      const data=readingDefaults(raw),existed=data.highlights.some(row=>row.id===input.id),saved=saveHighlight(data.highlights,input,book);
      if(!existed&&input.clientPlatform)saved.clientPlatform=input.clientPlatform;
      guardRecordSize(data);return saved;
    });
  }
  // External selections reuse the reader's exact UTF-16 anchors and record
  // transaction. No prose is written as a user comment and no model runs.
  async function addAgentHighlight(user,id,input,{authorize=async()=>false}={}){
    requireUser(user);
    if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).some(k=>!['bookId','id','quote'].includes(k))||input.bookId!==id)throw fail('高亮请求格式不正确');
    const quote=normalizeReadingChatQuote(input.quote,{allowRecap:false});
    if(quote.bookId!==id)throw fail('所选文字不属于这本书',409);
    const check=async()=>{if((await authorize())?.id!==user.id)throw fail('Agent 授权无效或范围不足',403);};
    await check();const initial=await getBook(user,id);
    const selection={id:input.id,bookId:id,contentVersion:quote.contentVersion,chapterId:quote.chapterId,createdVia:'external-agent',parts:quote.parts.map(p=>({passageId:p.passageId,language:p.layer==='original'?'en':'zh',variant:p.layer==='original'?'interpretive':p.layer,start:p.start,end:p.end,text:p.text}))};
    return mutate(recordFile(user,id),emptyRecords(initial),async raw=>{
      await check();const book=await getBook(user,id),data=readingDefaults(raw),old=findHighlight(data.highlights,input.id);
      // Exact historical retries retain deletion and the original receipt.
      if(!old)validateCurrentReadingChatQuote(quote,book);
      else if(highlightKey(old)!==highlightKey(selection))throw fail('高亮标识冲突，原记录已保留',409);
      const saved=saveHighlight(data.highlights,selection,book);guardRecordSize(data);
      return {highlightId:saved.id,status:saved.deletedAt?'deleted':'stored',createdAt:saved.createdAt};
    });
  }
  async function removeHighlight(user,id,highlightId){
    requireUser(user);const book=await getBook(user,id);
    const row=await mutate(recordFile(user,id),emptyRecords(book),raw=>{const data=readingDefaults(raw),row=findHighlight(data.highlights,highlightId);if(!row)throw fail('找不到这条高亮',404);row.deletedAt??=new Date().toISOString();guardRecordSize(data);return row;});
    // The deletion is only acknowledged once every bound annotation run has
    // been fenced, so a late answer cannot publish after this ACK. An exact
    // retry of an already-deleted highlight re-runs the listener; it must not
    // silently ACK a failed invalidation.
    await notifySourceMutation(user,id,{type:'highlight-deleted',highlightId:row.id,ids:[row.id,...(row.requestIds||[])]});
    return row;
  }
  async function addComment(user,id,input,type='comments'){
    requireUser(user);const book=await getBook(user,id);
    if(!['comments','questions'].includes(type)||typeof input?.id!=='string'||!input.id||input.id.length>128||typeof input.text!=='string'||!input.text.trim()||type==='comments'&&input.text.length>2000||!allPassages(book).some(p=>p.id===input.passageId)||input.origin&&input.origin!=='user'||input.contentVersion&&input.contentVersion!==book.contentVersion)throw fail('记录无法对应当前原文');
    const createdAt=new Date().toISOString(),record={id:input.id,bookId:id,contentVersion:book.contentVersion,passageId:input.passageId,text:input.text,origin:'user',createdAt,updatedAt:createdAt,revision:0,...(type==='questions'?{status:'open'}:{})};
    if(input.clientPlatform!==undefined&&!READING_RECORD_PLATFORMS.includes(input.clientPlatform))throw fail('记录来源不正确');
    if(input.clientPlatform)record.clientPlatform=input.clientPlatform;
    if(typeof input.quote==='string'&&input.quote.length<=4000){record.quote=input.quote;record.quoteLanguage=input.quoteLanguage==='en'?'en':'zh';if(['original','translation'].includes(input.quoteOrigin))record.quoteOrigin=input.quoteOrigin;if(input.quoteOrigin==='translation'&&['literal','interpretive'].includes(input.quoteVariant))record.quoteVariant=input.quoteVariant;}
    return mutate(recordFile(user,id),emptyRecords(book),data=>{const old=data[type].find(r=>r.id===record.id);if(old){if(old.passageId!==record.passageId||old.text!==record.text)throw fail('记录标识冲突',409);return old;}if(type==='comments'&&data[type].length>=10000)throw fail('请先导出记录',413);data[type].push(record);guardRecordSize(data);return record;});
  }
  async function editComment(user,id,recordId,input,type='comments'){
    requireUser(user);const book=await getBook(user,id);
    if(!['comments','questions'].includes(type)||typeof recordId!=='string'||!recordId||recordId.length>128)throw fail('找不到自己的这条记录',404);
    return mutate(recordFile(user,id),emptyRecords(book),data=>{
      const record=data[type].find(row=>row.id===recordId);if(!record)throw fail('找不到自己的这条记录',404);
      const saved=applyPersonalRecordEdit(record,input,book);guardRecordSize(data);return saved;
    });
  }
  async function saveProgress(user,id,input){
    requireUser(user);const source=await recordSource(user,id),book=source.book,passage=allPassages(book).find(p=>p.id===input.passageId);
    const kind=input.kind===undefined?'reading':input.kind;
    if(!['reading','listening'].includes(kind))throw fail('阅读位置类型不正确');
    if(input.contentVersion!==undefined&&input.contentVersion!==book.contentVersion)throw fail('阅读位置的原文版本已更新，现有位置仍保留',409);
    const observed=input.observedAt===undefined?Date.now():readingTimestamp(input.observedAt);if(!Number.isFinite(observed)||observed>Date.now()+300000)throw fail('阅读活动时间不正确');
    if(!passage||passage.chapterId!==input.chapterId||!validParagraphAnchor(input)||!['zh','en','parallel'].includes(input.mode)||!['literal','interpretive'].includes(input.variant))throw fail('阅读位置无法对应原文');
    let validationPassage=passage;
    if(source.snapshot&&(isReadingLocator(input)||input.sourceCharacterOffset!==undefined)){
      // A private manifest contains IDs only. Verify against its immutable
      // source chapter without reopening canonical book or translation bodies.
      const chapter=await chapterReads.chapter(user,id,source.snapshot,input.chapterId);
      validationPassage=allPassages(chapter).find(row=>row.id===input.passageId)||validationPassage;
    }
    if(isReadingLocator(input)&&input.layer&&input.layer!=='original'){
      const overlay=await read(translationFile(user,id),{});
      if(overlay[input.passageId]?.contentVersion===book.contentVersion)validationPassage={...validationPassage,...translationPayload(overlay[input.passageId])};
    }
    const locator=normalizeLocatorInput(input,validationPassage);
    if(input.sourceCharacterOffset!==undefined){
      if(input.contentVersion!==book.contentVersion)throw fail('阅读位置无法对应原文');
      if(!validSourceCharacterOffset(input.sourceCharacterOffset,validationPassage?.original))throw fail('阅读位置无法对应原文');
    }
    let appearancePatch;
    try{
      const supplied=normalizeAppearance(input,true);
      appearancePatch=Object.fromEntries(Object.entries(supplied).filter(([key])=>input[key]!==undefined));
    }catch{throw fail('阅读设置不正确');}
    if(input.baseRevision!==undefined&&(!Number.isInteger(input.baseRevision)||input.baseRevision<0))throw fail('阅读位置版本不正确');
    const chapter=book.chapters.find(row=>row.id===input.chapterId),chapterTitle=typeof chapter?.title==='string'?chapter.title:chapter?.title?.zh||chapter?.title?.en;
    const {sourceCharacterOffset:derivedSourceOffset,...locatorFields}=locator||{};
    const sourceCharacterOffset=input.sourceCharacterOffset!==undefined?input.sourceCharacterOffset:derivedSourceOffset;
    const position={chapterId:input.chapterId,passageId:input.passageId,contentVersion:book.contentVersion,observedAt:new Date(observed).toISOString(),...(chapterTitle?{chapterTitle}:{}),offset:input.offset,...(input.withinParagraph!==undefined?{withinParagraph:input.withinParagraph}:{}),...(sourceCharacterOffset!==undefined?{sourceCharacterOffset}:{}),mode:input.mode,variant:input.variant,...appearancePatch,...locatorFields};
    return mutate(recordFile(user,id),emptyRecords(book),async data=>{
      await assertRecordSource(user,id,source);
      const field=kind==='listening'?'listeningPosition':'position';
      const revision=data[field]?.revision||0;
      if(input.baseRevision!==undefined&&input.baseRevision!==revision)throw fail((kind==='listening'?'听书':'阅读')+'位置已在另一处更新，请选择从哪里继续',409);
      const previousAppearance=normalizeAppearance(data.position||{});
      const saved={...previousAppearance,...position,revision:revision+1,updatedAt:new Date().toISOString()};
      data[field]=saved;
      guardRecordSize(data);
      return saved;
    });
  }
  function reportTranslationDelivery(outcome){
    if(!outcome||!onTranslationDelivery)return;
    try{Promise.resolve(onTranslationDelivery(outcome)).catch(()=>{});}catch{}
  }
  async function translate(user,id,passageId,options={}){
    requireUser(user);const requestOptions=translationRequestOptions(options),{expectedContentVersion,generationReceipt,authorizeGeneration,signal,fillMissing}=requestOptions;
    if(signal?.aborted){reportTranslationDelivery('cancelled');signal.throwIfAborted();}
    const book=await getBook(user,id),passages=allPassages(book),i=passages.findIndex(p=>p.id===passageId);
    const passage=i<0?await translationUnit(user,book,passageId):passages[i];
    if(!passage)throw fail('找不到当前段落',404);
    const isTitle=i<0;
    // A stale expected version is refused before any charged provider request.
    assertExpectedContentVersion(book,expectedContentVersion);
    const {sourceLanguage,targetLanguage}=translationDirection(passage,requestOptions,book.sourceLanguage),selected=projectTranslation(passage,targetLanguage);
    if(!fillMissing)assertBatchPassage(selected,expectedContentVersion);
    if(hasCompleteTranslationPair(selected)){if(!isTitle)await notifySourceMutation(user,id,{type:'translation-ack',bookId:id,passageId});reportTranslationDelivery('cached');return selected;}
    if(!translator)throw fail('翻译服务尚未配置，原文仍可继续阅读',503);
    // This domain fence also covers unmetered/self-hosted calls: disabling
    // billing must never turn a passage request into an unbounded book payload.
    let sourceScalars=0;for(const _ of passage.original){if(++sourceScalars>4000)throw fail('这一段或邻近上下文超过单段处理范围，原文仍可阅读',413);}
    const translationContext=(isTitle?[passage]:passages.slice(Math.max(0,i-1),i+2)).map(p=>({id:p.id,original:p.original,...(p.source?.lineBreaks?.length?{lineBreaks:p.source.lineBreaks}:{})}));
    if(translationContext.some(p=>Buffer.byteLength(p.original)>24576)||Buffer.byteLength(JSON.stringify(translationContext))>24576)throw fail('这一段或邻近上下文超过单段处理范围，原文仍可阅读',413);
    const key=JSON.stringify([user.id,id,passageId]);
    const localKey=!dataStore?JSON.stringify([path.resolve(dataDir),user.id,id]):null;
    const claims=localKey?(localTranslationsRunning.get(localKey)??new Map()):null;
    const bytes=bookCapacity(book,TRANSLATION_RESERVE_BYTES);
    const parallel=fillMissing===true&&bytes+2*TRANSLATION_RESERVE_BYTES<=MAX_BOOK_BYTES;
    const busy=message=>Object.assign(fail(message,409),{code:'translation_busy'});
    if(translationsRunning.has(key)||claims?.has(key))throw busy('这一段正在翻译，请稍后查看');
    if(translationsRunning.size>=2)throw fail('翻译服务正在处理其他段落，请稍后再试',429);
    if(claims?.size&&(!parallel||claims.size>=2||[...claims.values()].includes(false)))throw busy('这本书正在保存另一段译文，请稍后再试');
    translationsRunning.add(key);
    if(localKey){claims.set(key,parallel);localTranslationsRunning.set(localKey,claims);}
    let ticket,stopWaiting,outcome,commitAttempted=false;
    // Versions saved before this generation may only be replaced when they are
    // unchanged drafts; reviewed and concurrent versions survive untouched.
    const before={...selected.translations};
    const checkPermission=async()=>{signal?.throwIfAborted();if(authorizeGeneration&&!await authorizeGeneration()){outcome='cancelled';throw fail('本次翻译已取消或过期，未保存结果',409);}signal?.throwIfAborted();};
    try{
      if(dataStore?.reserveTranslation)ticket=await dataStore.reserveTranslation(user,id,passageId,{parallel});
      {const latest=await getBook(user,id),saved=projectTranslation(await translationUnit(user,latest,passageId),targetLanguage);assertGenerationSource({book,fresh:latest,passage,freshPassage:saved});assertExpectedContentVersion(latest,expectedContentVersion);if(!fillMissing)assertBatchPassage(saved,expectedContentVersion);if(hasCompleteTranslationPair(saved)){if(!isTitle)await notifySourceMutation(user,id,{type:'translation-ack',bookId:id,passageId});outcome='cached';return saved;}bookCapacity(latest,TRANSLATION_RESERVE_BYTES);}
      await checkPermission();
      // Also release our waiter if an injected provider ignores cancellation.
      // The actual provider receives the signal and aborts its network request.
      const interrupted=signal&&new Promise((_,reject)=>{stopWaiting=()=>reject(signal.reason);signal.addEventListener('abort',stopWaiting,{once:true});});
      signal?.throwIfAborted();
      outcome='provider_failed';
      const generation=withBackendExecutionAuthority(user,async()=>{await checkPermission();const latest=await getBook(user,id);assertGenerationSource({book,fresh:latest,passage,freshPassage:await translationUnit(user,latest,passageId)});return true;},()=>translator({bookId:id,passageId,sourceLanguage,targetLanguage,passages:translationContext,sourceVersion:book.contentVersion,...(isTitle?{kind:'chapter_title'}:{})},{signal}));
      const result=await (interrupted?Promise.race([generation,interrupted]):generation);
      outcome='format_rejected';
      if(!result||!['literal','interpretive'].every(k=>typeof result[k]==='string'&&result[k].trim()&&result[k].length<=(isTitle?1000:12000)))throw fail('翻译结果不完整，请重试；原文已保留',502);
      outcome='save_failed';
      await checkPermission();
      const translations=Object.fromEntries(['literal','interpretive'].map(variant=>[variant,{text:result[variant],sourceLanguage,targetLanguage,status:'draft',variant,origin:'ai',model:result.model||'configured-provider',sourceVersion:book.contentVersion,createdAt:new Date().toISOString(),...(generationReceipt?{generationReceipt}:{})}]));
      // Re-read source and ownership before saving; an updated or deleted book
      // is neither recreated nor given a stale translation overlay.
      const fresh=await getBook(user,id),freshPassage=await translationUnit(user,fresh,passageId);
      assertGenerationSource({book,fresh,passage,freshPassage});
      let saved;
      await withCandidateDelivery(result,()=>mutate(translationFile(user,id),{},async data=>{
        await checkPermission();
        const current=data[passageId]?.contentVersion===fresh.contentVersion?data[passageId]:{},existing={...translationPair(freshPassage,targetLanguage),...translationPair(current,targetLanguage)},pair=mergeGeneratedTranslations({existing,before,generated:translations,fillMissing});
        saved={contentVersion:fresh.contentVersion,translations:{...freshPassage.translations,...current.translations},translationsByLanguage:mergeLanguageMaps(freshPassage.translationsByLanguage,current.translationsByLanguage)};
        if(targetLanguage==='zh')saved.translations=pair;else saved.translationsByLanguage[targetLanguage]=pair;
        data[passageId]=saved;
        const projected={...fresh,chapters:translatedChapterMetadata(fresh,data),sections:fresh.sections.map(s=>({...s,paragraphs:s.paragraphs.map(p=>data[p.id]?.contentVersion===fresh.contentVersion?{...p,...translationPayload(data[p.id])}:p)}))};
        bookCapacity(projected);
      },{beforeCommit:async()=>{
        await checkPermission();
        const latest=await readBookSource(user,id);
        const current=isTitle?chapterTitleUnit(latest,passageId):allPassages(latest).find(row=>row.id===passageId);
        assertGenerationSource({book,fresh:latest,passage,freshPassage:current});
        commitAttempted=true;
      }}));
      outcome='saved';
      if(!fillMissing)await chapterReads.manifest(user,id);
      if(!isTitle)await notifySourceMutation(user,id,{type:'translation-ack',bookId:id,passageId});
      return projectTranslation({...freshPassage,...translationPayload(saved)},targetLanguage);
    }catch(error){
      if(outcome!=='saved'){
        if(commitAttempted)outcome='save_unconfirmed';
        else if(signal?.aborted||error?.privacyRejected)outcome='cancelled';
        else if(error instanceof TranslationFormatError)outcome='format_rejected';
        else if(error?.code==='provider_meter_unavailable')outcome='meter_unavailable';
      }
      throw commitAttempted&&generationReceipt?markUncertainGenerationCommit(error,generationReceipt):error;
    }finally{reportTranslationDelivery(outcome);if(stopWaiting)signal.removeEventListener('abort',stopWaiting);translationsRunning.delete(key);if(localKey){claims.delete(key);if(!claims.size)localTranslationsRunning.delete(localKey);}if(ticket)await dataStore.releaseTranslation(ticket).catch(()=>{});}
  }
  const grantsFile=path.join(dataDir,'grants.json');
  // The daily companion gets its own internal-only grant: fixed 30-day expiry
  // and the single narrow daily:deliver scope. Generic grant creation can
  // neither request that scope nor any other duration.
  const DAILY_GRANT_SCOPE='daily:deliver',DAILY_GRANT_TTL_MS=30*86400000;
  const ARTICLE_GRANT_SCOPE='article:import',ARTICLE_GRANT_TTL_MS=90*86400000;
  async function issueGrant(user,bookId,scopes,ttlMs,label){
    const token=randomBytes(32).toString('base64url'),grant={id:randomUUID(),ownerId:user.id,bookId,scopes:[...new Set(scopes)],tokenHash:digest(token),createdAt:new Date().toISOString(),expiresAt:new Date(Date.now()+ttlMs).toISOString(),revoked:false,...(label?{label}:{})};
    await mutate(grantsFile,{grants:[]},data=>{if(data.grants.filter(g=>g.ownerId===user.id&&!g.revoked&&Date.parse(g.expiresAt)>Date.now()).length>=50)throw fail('请先撤回不再使用的授权',413);data.grants.push(grant);});
    const {tokenHash,ownerId,...visible}=grant;return {...visible,token};
  }
  async function createGrant(user,input){
    requireUser(user);
    if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).some(key=>!['bookId','scopes'].includes(key)))throw fail('请选择授权范围');
    const {bookId,scopes}=input;await getBook(user,bookId);
    // GET-195 adds only the two explicit annotation scopes to this allowlist:
    // existing grants, defaults and the daily/audio/content scopes never expand.
    if(!Array.isArray(scopes)||!scopes.length||scopes.some(s=>!['content','notes','activity','comment:write','highlight:write','audio:read','audio:generate','annotations','annotation:write','reflection:read','reflection:write'].includes(s)||s===DAILY_GRANT_SCOPE))throw fail('请选择授权范围');
    return issueGrant(user,bookId,scopes,7*86400000);
  }
  async function createMcpGrant(user,bookId,scopes=['content']){requireUser(user);await getBook(user,bookId);if(!Array.isArray(scopes)||!scopes.includes('content')||scopes.some(s=>!['content','annotations','highlight:write','annotation:write','reflection:read','reflection:write'].includes(s)))throw fail('请选择授权范围');return issueGrant(user,bookId,scopes,3600000);}
  async function createDailyGrant(user,{bookId}={}){
    requireUser(user);await getBook(user,bookId);
    return issueGrant(user,bookId,[DAILY_GRANT_SCOPE],DAILY_GRANT_TTL_MS);
  }
  async function createArticleGrant(user,input){
    requireUser(user);
    if(user.is_anonymous)throw fail('请先登录',401);
    if(!input||Object.keys(input).length!==1||typeof input.label!=='string'||!input.label.trim()||input.label.length>60||/[\u0000-\u001f\u007f]/.test(input.label))throw fail('请输入接入名称');
    return issueGrant(user,null,[ARTICLE_GRANT_SCOPE],ARTICLE_GRANT_TTL_MS,input.label.trim());
  }
  async function authorizeArticleImport(token){
    const data=await read(grantsFile,{grants:[]}),grant=typeof token==='string'&&data.grants.find(g=>g.tokenHash===digest(token));
    if(!grant||grant.revoked||Date.parse(grant.expiresAt)<=Date.now()||grant.bookId!==null||grant.scopes.length!==1||grant.scopes[0]!==ARTICLE_GRANT_SCOPE)throw fail('The article import token has expired, was revoked or lacks permission.',401);
    return {id:grant.ownerId};
  }
  async function authorize(token,id,scope){const data=await read(grantsFile,{grants:[]}),grant=typeof token==='string'&&data.grants.find(g=>g.tokenHash===digest(token));if(!grant||grant.revoked||Date.parse(grant.expiresAt)<=Date.now()||scope===DAILY_GRANT_SCOPE||scope===ARTICLE_GRANT_SCOPE||grant.bookId!==id||!grant.scopes.includes(scope))throw fail('Agent 授权无效或范围不足',403);return {id:grant.ownerId};}
  async function authorizeDaily(token){
    const data=await read(grantsFile,{grants:[]}),grant=typeof token==='string'&&data.grants.find(g=>g.tokenHash===digest(token));
    if(!grant||grant.revoked||Date.parse(grant.expiresAt)<=Date.now()||grant.scopes.length!==1||grant.scopes[0]!==DAILY_GRANT_SCOPE)throw fail('Agent 授权无效或范围不足',403);
    return {id:grant.ownerId,grant:{id:grant.id,bookId:grant.bookId,scopes:[...grant.scopes],expiresAt:grant.expiresAt,ownerId:grant.ownerId}};
  }
  async function isGrantActive(id){const data=await read(grantsFile,{grants:[]}),grant=data.grants.find(g=>g.id===id);return !!grant&&!grant.revoked&&Date.parse(grant.expiresAt)>Date.now();}
  const grantRevocationListeners=new Set();
  // Narrow source-mutation hook in the grant-revocation style: a successful
  // source/highlight deletion, restore or translation ACK awaits every bound
  // listener first. A listener failure fails the API response honestly.
  const sourceMutationListeners=new Set();
  async function notifySourceMutation(user,bookId,event){
    for(const listener of sourceMutationListeners)await listener(user,bookId,event);
    // Share the records key with external highlight writes. A stalled hosted
    // CAS must retry and revalidate the current selection before a source ACK.
    const book=await getBook(user,bookId);
    await mutate(recordFile(user,bookId),emptyRecords(book),()=>{});
  }
  async function grants(user){requireUser(user);return (await read(grantsFile,{grants:[]})).grants.filter(g=>g.ownerId===user.id).map(({ownerId,tokenHash,...g})=>g);}
  async function revokeGrant(user,id){
    requireUser(user);
    const result=await mutate(grantsFile,{grants:[]},data=>{const grant=data.grants.find(g=>g.id===id&&g.ownerId===user.id);if(!grant)throw fail('找不到这条授权',404);grant.revoked=true;return {revoked:true,bookId:grant.bookId};});
    if(result.bookId===null)return {revoked:true};
    // Revocation is only acknowledged once every bound daily plan has been
    // invalidated, so a late daily finish cannot publish after it.
    for(const listener of grantRevocationListeners)await listener(user.id,id);
    // Fence queued record writes before acknowledging withdrawal. A hosted
    // CAS retry rechecks its grant; a previously committed write stays history.
    const book=await getBook(user,result.bookId).catch(error=>{if(error.status===404)return null;throw error;});
    if(book)await mutate(recordFile(user,result.bookId),emptyRecords(book),()=>{});
    return {revoked:true};
  }
  async function shelfBackup(user,id){
    const shelf=await read(shelfFile(user),emptyShelf()),pinsInitialized=Array.isArray(shelf.pinned),pinned=pinsInitialized&&shelf.pinned.includes(id);if(!shelf.order.length&&!Object.hasOwn(shelf.archived,id)&&!pinsInitialized&&!shelf.added?.includes(id))return {};
    const available=new Set((await allShelfRows(user)).map(row=>row.bookId));
    return {shelf:{...(shelf.added?.includes(id)?{inMyShelf:true}:{}),...(shelf.order.length?{order:shelf.order.filter(key=>available.has(key))}:{}),...(Object.hasOwn(shelf.archived,id)?{archivedAt:shelf.archived[id]}:{}),...(pinsInitialized?{pinned}:{})}};
  }
  async function exportLibrary(user){requireUser(user);const books=[];for(const row of await allShelfRows(user)){const book=await getBook(user,row.bookId);books.push({book,records:await records(user,row.bookId),...await reflections.backup(user,row.bookId),...await shelfBackup(user,row.bookId)});}const prefs=await getPreferenceMemory(user);return {kind:'marginalia-library',schemaVersion:1,exportedAt:new Date().toISOString(),books,includesOriginalFiles:false,...(prefs.preferences?{readingPreferences:globalPreferencesMetadata(prefs)}:{})};}
  async function exportManifest(user,{accountData=false,selection=false}={}){
    requireUser(user);const rows=[...new Map((await allShelfRows(user)).map(row=>[row.bookId,row])).values()];
    const extended=accountData||selection;
    if(rows.length>(extended?1000:100))throw fail(extended?'账号导出最多容纳 1000 本书，请在本机分批导出。':'单份备份最多容纳100本书，请在本机按书整理后导出。',413);
    const [prefs,shelf]=await Promise.all([getPreferenceMemory(user),selection?read(shelfFile(user),emptyShelf()):null]);
    const books=rows.map(({bookId,contentVersion,title,visibility})=>({bookId,contentVersion,...(selection?{title,visibility,archived:Object.hasOwn(shelf.archived,bookId)}:{})}));
    return {kind:'marginalia-export-manifest',schemaVersion:1,exportedAt:new Date().toISOString(),books,...(prefs.preferences?{readingPreferences:globalPreferencesMetadata(prefs)}:{})};
  }
  async function exportBookEntry(user,id){
    requireUser(user);const book=await getBook(user,id);if(book.visibility==='public')delete book.createdAt;
    return {book,records:await recordsForBook(user,book),...await reflections.backup(user,id),...await shelfBackup(user,id)};
  }
  async function restoreOriginal(user,id,bytes){
    requireUser(user);const book=await getBook(user,id),hash=book.source?.sha256;
    if(book.visibility!=='private'||!Buffer.isBuffer(bytes)||bytes.length<1||bytes.length>MAX_FILE_BYTES||digest(bytes)!==hash)throw fail('原文件与恢复的书籍版本不符');
    const file=path.join(userDir(user),'originals',hash);
    if(dataStore)await dataStore.putBlob(file,bytes);
    else{await mkdir(path.dirname(file),{recursive:true,mode:0o700});const tmp=file+'.'+randomUUID()+'.pending';await writeFile(tmp,bytes,{mode:0o600});await rename(tmp,file);}
    return {restored:true};
  }
  async function exportBookPart(user,id,{offset=0,snapshot=null}={}){
    requireUser(user);
    if(!Number.isSafeInteger(offset)||offset<0||offset>512*1024*1024||snapshot!==null&&(typeof snapshot!=='string'||!/^[a-f0-9]{64}$/.test(snapshot))||offset>0&&!snapshot)throw fail('备份分段范围不正确。');
    const book=await getBook(user,id),personal=await recordsForBook(user,book);
    // Bundled editions are rebuilt on each instance; its start time is not source metadata.
    if(book.visibility==='public')delete book.createdAt;
    const bytes=Buffer.from(JSON.stringify({book,records:personal,...await reflections.backup(user,id),...await shelfBackup(user,id)})),hash=digest(bytes);
    if(bytes.length>512*1024*1024)throw fail('这本书的备份过大，请在本机导出。',413);
    if(snapshot&&snapshot!==hash)throw fail('这本书刚刚有新记录，请重试导出。',409);
    if(offset>=bytes.length)throw fail('备份分段范围不正确。');
    const next=Math.min(bytes.length,offset+1048576);
    return {kind:'marginalia-book-export-part',schemaVersion:1,bookId:book.bookId,contentVersion:book.contentVersion,offset,totalBytes:bytes.length,nextOffset:next<bytes.length?next:null,snapshot:hash,data:bytes.subarray(offset,next).toString('base64')};
  }
  async function validateRestore(user,backup){
    requireUser(user);const summary=validateLibraryBackup(backup);
    for(const entry of backup.books){validateShelfBackup(entry);await reflections.restore(user,entry,true);}
    const shelf=await read(shelfFile(user),emptyShelf()),incomingOrders=backup.books.flatMap(entry=>entry.shelf?.order||[]),incomingArchived=backup.books.filter(entry=>entry.shelf?.archivedAt).map(entry=>entry.book.bookId),incomingPinned=backup.books.filter(entry=>entry.shelf?.pinned===true).map(entry=>entry.book.bookId);
    if(new Set([...shelf.order,...incomingOrders]).size>shelfLimit||new Set([...Object.keys(shelf.archived),...incomingArchived]).size>shelfLimit||new Set([...(shelf.pinned||[]),...incomingPinned]).size>shelfLimit)throw fail('备份中的书架超过 1000 本，请在本机整理后恢复',413);
    // Validate the entire package before changing any persisted data.
    for(const entry of backup.books){const b=entry?.book,r=entry?.records;if(!b||typeof b.bookId!=='string'||!b.bookId||b.bookId.length>128||typeof b.contentVersion!=='string'||!Array.isArray(b.chapters)||!b.chapters.length||!Array.isArray(b.sections)||b.sections.some(s=>!Array.isArray(s?.paragraphs))||!Array.isArray(b.annotations)||!Array.isArray(b.glossary)||!b.title||typeof b.title.zh!=='string'||!b.source||typeof b.source.format!=='string')throw fail('书籍格式不完整');
      if(dataStore&&Buffer.byteLength(JSON.stringify(b))>MAX_BOOK_BYTES)throw fail('这本备份的文字量超过云端限制，请在本机恢复',413);
      const existing=publicBooks.get(b.bookId)||await read(bookFile(user,b.bookId),null);if(existing&&(existing.contentVersion!==b.contentVersion||JSON.stringify(allPassages(existing).map(p=>[p.id,p.original]))!==JSON.stringify(allPassages(b).map(p=>[p.id,p.original]))))throw fail('备份的原文版本与书房已有内容冲突，未覆盖原书或记录',409);
      const passages=allPassages(b),ids=new Set(passages.map(p=>p.id));if(!passages.length||ids.size!==passages.length||passages.some(p=>typeof p.id!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(p.id)||typeof p.original!=='string'||!p.translations||Array.isArray(p.translations)||!b.chapters.some(c=>c.id===p.chapterId)))throw fail('原文锚点不完整');
      if(!r||r.bookId!==b.bookId||!Array.isArray(r.comments)||!Array.isArray(r.questions)||!Array.isArray(r.readingSessions)||[...r.comments,...r.questions].some(n=>!ids.has(n.passageId)||n.origin!=='user'||typeof n.text!=='string'||!n.text.isWellFormed())||r.comments.some(n=>n.text.length>2000))throw fail('个人记录无法对应原文');
      if(r.position&&!passages.some(p=>p.id===r.position.passageId&&p.chapterId===r.position.chapterId))throw fail('阅读位置无法恢复');
      const saved=existing?await read(recordFile(user,b.bookId),emptyRecords(b)):emptyRecords(b);guardRecordSize(mergedPersonalRecords(b,saved,r));
    }
    return summary;
  }
  async function restoreLibrary(user,backup,{preserveExisting=false}={}){
    await validateRestore(user,backup);
    const finalBooks=new Map((await previewRestoreBooks(user,backup,{preserveExisting})).map(book=>[book.bookId,book]));
    for(const {book,records:incoming}of backup.books){
      const privateBase=preserveExisting&&!publicBooks.has(book.bookId)?await read(bookFile(user,book.bookId),null):null,basePassages=new Map(privateBase?allPassages(privateBase).map(p=>[p.id,p]):[]);
      if(!publicBooks.has(book.bookId)){const privateBook={...book,visibility:'private'};delete privateBook.introduction;await mutate(bookFile(user,book.bookId),{},data=>{if(!preserveExisting||!data.bookId)Object.assign(data,privateBook);});await mutate(path.join(userDir(user),'index.json'),{books:[]},data=>{if(!preserveExisting)data.books=data.books.filter(b=>b.bookId!==book.bookId);if(!data.books.some(b=>b.bookId===book.bookId))data.books.push(brief(privateBook));});}
      await introductions.restore(user,finalBooks.get(book.bookId),{preserveExisting});
      const overlay=Object.create(null);for(const p of allPassages(book))if(hasTranslations(p))overlay[p.id]={contentVersion:book.contentVersion,...translationPayload(p)};
      await mutate(path.join(userDir(user),'translations',digest(book.bookId)+'.json'),{},data=>{for(const [id,value]of Object.entries(overlay)){const current=Object.hasOwn(data,id)?data[id]:null,next=restoreTranslationValue(value,current,basePassages.get(id),preserveExisting);Object.defineProperty(data,id,{value:next,enumerable:true,writable:true,configurable:true});}});
      await mutate(recordFile(user,book.bookId),emptyRecords(book),raw=>{const data=mergedPersonalRecords(book,raw,incoming,{preserveExisting});guardRecordSize(data);Object.assign(raw,data);});
    }
    for(const entry of backup.books)await reflections.restore(user,entry);
    if(backup.books.some(entry=>entry.shelf))await mutate(shelfFile(user),emptyShelf(),shelf=>{
      const added=[...new Set([...(shelf.added||[]),...backup.books.filter(e=>e.shelf?.inMyShelf&&publicBooks.has(e.book.bookId)).map(e=>e.book.bookId)])];
      const order=[...new Set([...shelf.order,...backup.books.flatMap(entry=>entry.shelf?.order||[])])],archived={...shelf.archived},pinned=[...new Set([...(shelf.pinned||[]),...backup.books.filter(entry=>entry.shelf?.pinned===true).map(entry=>entry.book.bookId)])],initializePins=!Array.isArray(shelf.pinned)&&backup.books.some(entry=>typeof entry.shelf?.pinned==='boolean');
      for(const entry of backup.books)if(entry.shelf?.archivedAt&&!Object.hasOwn(archived,entry.book.bookId))Object.defineProperty(archived,entry.book.bookId,{value:entry.shelf.archivedAt,enumerable:true,writable:true,configurable:true});
      if(order.length>shelfLimit||Object.keys(archived).length>shelfLimit||pinned.length>shelfLimit)throw fail('书架正在另一处更新，请刷新后重新恢复',409);
      if(added.length!==(shelf.added||[]).length||JSON.stringify(order)!==JSON.stringify(shelf.order)||JSON.stringify(archived)!==JSON.stringify(shelf.archived)||JSON.stringify(pinned)!==JSON.stringify(shelf.pinned||[])||initializePins){checkShelfRevision(shelf,shelf.revision);shelf.added=added;shelf.order=order;shelf.archived=archived;if(pinned.length||shelf.pinned!==undefined||initializePins)shelf.pinned=pinned;shelf.revision++;}
    });
    if(backup.readingPreferences!==undefined)await restoreReadingPreferences(user,backup.readingPreferences,{preserveExisting});
    for(const entry of backup.books){await chapterReads.manifest(user,entry.book.bookId);await notifySourceMutation(user,entry.book.bookId,{type:'restore',bookId:entry.book.bookId});}
    return {restored:backup.books.length};
  }
  async function receiveGift(user,backup){
    requireUser(user);validateLibraryBackup(backup);
    if(backup.books.length!==1||Buffer.byteLength(JSON.stringify(backup))>MAX_FILE_BYTES)throw fail('请选择一份 20 MB 以内的单书阅读包',413);
    const entry=backup.books[0],incoming=entry.book,personal=entry.records;
    if(entry.shelf!==undefined||entry.localReadingDrafts!==undefined||['comments','questions','readingSessions','readingMilestones','highlights'].some(key=>personal[key]?.length)||personal.position||personal.readingGoal)throw fail('赠书阅读包不能包含个人记录');
    if(backup.readingPreferences!==undefined)throw fail('赠书阅读包不能包含账户阅读习惯');
    const unreadable=()=>fail('这份阅读包的原文与译文合计超过云端阅读容量，请下载后在本机接收',413);
    if(dataStore&&Buffer.byteLength(JSON.stringify(incoming))>3500000)throw unreadable();
    const original=structuredClone(incoming),overlay={},fingerprint=digest(JSON.stringify(incoming));original.visibility='private';delete original._giftReceive;
    for(const paragraph of allPassages(original))if(hasTranslations(paragraph))overlay[paragraph.id]={contentVersion:original.contentVersion,...translationPayload(paragraph)};
    for(const section of original.sections)for(const paragraph of section.paragraphs){paragraph.translations={};delete paragraph.translationsByLanguage;}
    const pendingOriginal={...original,_giftReceive:{fingerprint}};
    if(dataStore&&[pendingOriginal,overlay].some(document=>Buffer.byteLength(JSON.stringify(document))>3500000))throw fail('阅读包的原文或译文超过云端单份容量，请在本机接收',413);
    const guardOverlay=(source,next)=>{
      if(!dataStore)return;
      if(Buffer.byteLength(JSON.stringify(next))>3500000)throw fail('译文已超过云端单份容量，已有记录已保留',413);
      const projected=structuredClone(source);
      for(const section of projected.sections)for(const paragraph of section.paragraphs)if(next[paragraph.id]?.contentVersion===source.contentVersion)Object.assign(paragraph,translationPayload(next[paragraph.id]));
      if(Buffer.byteLength(JSON.stringify(projected))>3500000)throw unreadable();
    };
    const sameOriginal=book=>book.contentVersion===incoming.contentVersion&&JSON.stringify(allPassages(book).map(p=>[p.id,p.original]))===JSON.stringify(allPassages(incoming).map(p=>[p.id,p.original]));
    if(publicBooks.has(incoming.bookId)){
      const catalog=publicBooks.get(incoming.bookId);if(!sameOriginal(catalog))throw fail('书架已有同标识的另一版本，原书和记录已保留',409);
      if(Object.keys(overlay).length){
        const paragraphs=new Map(allPassages(catalog).map(paragraph=>[paragraph.id,paragraph]));
        await mutate(path.join(userDir(user),'translations',digest(incoming.bookId)+'.json'),{},current=>{
          for(const [id,translation]of Object.entries(overlay)){
            const saved=current[id];if(saved&&saved.contentVersion!==catalog.contentVersion)throw fail('译文来源版本已变化，已有译文已保留',409);
            const existing=saved?.translations||paragraphs.get(id)?.translations||{},missing=Object.fromEntries(Object.entries(translation.translations).filter(([variant])=>!Object.hasOwn(existing,variant)));
            current[id]={...saved,contentVersion:catalog.contentVersion,translations:{...missing,...existing},translationsByLanguage:mergeLanguageMaps(translation.translationsByLanguage,paragraphs.get(id)?.translationsByLanguage,saved?.translationsByLanguage)};
          }
          guardOverlay(catalog,current);
        });
      }
      await chapterReads.manifest(user,incoming.bookId);
      return {bookId:incoming.bookId,alreadyOwned:true};
    }
    // Claim the original with CAS. A concurrent import wins intact; accepting a
    // letter must never replace that copy, its translations or personal records.
    const claim=await mutate(bookFile(user,incoming.bookId),{},current=>{
      if(Object.keys(current).length){
        if(!sameOriginal(current))throw fail('书架已有同标识的另一版本，原书和记录已保留',409);
        if(current._giftReceive&&current._giftReceive.fingerprint!==fingerprint)throw fail('另一封赠书尚未收好，请先重试原来的赠书链接',409);
        return {created:false,pending:!!current._giftReceive};
      }
      Object.assign(current,pendingOriginal);return {created:true,pending:true};
    });
    if(claim.pending&&Object.keys(overlay).length)await mutate(path.join(userDir(user),'translations',digest(incoming.bookId)+'.json'),{},current=>{
      for(const [id,translation]of Object.entries(overlay)){
        if(current[id]&&current[id].contentVersion!==original.contentVersion)throw fail('译文来源版本已变化，已有译文已保留',409);
        current[id]={...translation,translations:{...translation.translations,...current[id]?.translations},translationsByLanguage:mergeLanguageMaps(translation.translationsByLanguage,current[id]?.translationsByLanguage)};
      }
      guardOverlay(original,current);
    });
    await mutate(path.join(userDir(user),'index.json'),{books:[]},current=>{if(!current.books.some(row=>row.bookId===incoming.bookId))current.books.push(brief(original));});
    if(claim.pending)await mutate(bookFile(user,incoming.bookId),{},current=>{if(current._giftReceive?.fingerprint===fingerprint)delete current._giftReceive;});
    await chapterReads.manifest(user,incoming.bookId);
    return {bookId:incoming.bookId,alreadyOwned:!claim.created};
  }
  return {publicExcerpt:input=>publicExcerpt(publicBooks,input),accountShelf,setShelfPins,addToShelf,reflectionBook,reflections,nativeCopy:nativeCopies.prepare,nativeCopyPart:nativeCopies.part,verifyNativeCopy:nativeCopies.verify,getCover,introductions,sourceEvidence,sourceReview,createSourceRevision,resolveSourceAnchor,bookTransfer:async(user,id,offset,snapshot)=>transferBook(await getBook(user,id),offset,snapshot),list,shelfState,reorderShelf,archiveBook,restoreBook,trash,getBook,draftAnchors,readingView,readingManifest,readingChapter,findDuplicate,importDocument,importExtracted,importArticle,originalInfo,getOriginal,originalDownload,originalParts,originalRange,records,notebookPage,workspaceRecords,workspaceStateFile,readingSummary,accountReading,getReadingPreferences,saveReadingPreferences,getPreferenceMemory,changePreferenceMemory,addComment,editComment,addHighlight,addAgentHighlight,removeHighlight,saveProgress,saveReadingSession,recordReadingMilestone,setReadingGoal,readingActivity,arrival,discussionAnchor,translate,createGrant,createMcpGrant,createDailyGrant,createArticleGrant,authorize,authorizeDaily,authorizeArticleImport,isGrantActive,registerGrantRevocation:listener=>{grantRevocationListeners.add(listener);return()=>grantRevocationListeners.delete(listener);},registerSourceMutation:listener=>{sourceMutationListeners.add(listener);return()=>sourceMutationListeners.delete(listener);},grants,revokeGrant,exportLibrary,exportManifest,exportBookPart,exportBookEntry,restoreOriginal,validateRestore,previewRestoreBooks,restoreLibrary,receiveGift,translationUnit,translationAvailable:!!translator};
}

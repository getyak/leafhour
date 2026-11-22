import {validateLibraryBackup} from './library-backup.mjs';

const PART_BYTES=1048576,MAX_BOOK_BYTES=512*1024*1024;
const invalid=()=>Error('备份分段未通过校验，尚未生成备份，请重试。');
const hash=async bytes=>[...new Uint8Array(await crypto.subtle.digest('SHA-256',bytes))].map(n=>n.toString(16).padStart(2,'0')).join('');
const MAX_SELECTION_BOOKS=1000;
// Only these explicit export GETs use retries. Restore and model POSTs never do.
export async function readExportResource({api,url,assertCurrent=()=>{},pause=ms=>new Promise(resolve=>setTimeout(resolve,ms))}){
  for(let attempt=0;attempt<3;attempt++){
    assertCurrent();
    try{const value=await api(url);assertCurrent();return value;}
    catch(error){assertCurrent();if(attempt===2||!([408,500,502,503,504].includes(error.status)||error.retryable===true&&(error.status===undefined||error.status>=200&&error.status<300)))throw error;await pause(attempt===0?200:600);assertCurrent();}
  }
}
function validateManifest(manifest,maxBooks){
  if(!Number.isInteger(maxBooks)||maxBooks<1||maxBooks>MAX_SELECTION_BOOKS||manifest?.kind!=='marginalia-export-manifest'||manifest.schemaVersion!==1||!Number.isFinite(Date.parse(manifest.exportedAt))||!Array.isArray(manifest.books)||manifest.books.length>maxBooks)throw invalid();
  const books=new Map();
  for(const book of manifest.books){
    if(!/^[A-Za-z0-9_-]{1,128}$/.test(book?.bookId)||books.has(book.bookId)||typeof book.contentVersion!=='string'||!book.contentVersion||book.contentVersion.length>256)throw invalid();
    books.set(book.bookId,book);
  }
  return books;
}

export async function readLibraryExportSelection({api,assertCurrent}){
  const manifest=await readExportResource({api,assertCurrent,url:'/api/library/export/manifest?view=selection'});
  validateManifest(manifest,MAX_SELECTION_BOOKS);
  return manifest;
}

function citedBooks(entry){
  const ids=new Set();
  for(const turn of Array.isArray(entry.chat?.turns)?entry.chat.turns:[]){
    const answer=turn?.answer;
    for(const ref of Array.isArray(answer?.sourceRefs)?answer.sourceRefs:[])if(typeof ref?.bookId==='string')ids.add(ref.bookId);
    for(const ref of Array.isArray(answer?.recommendations)?answer.recommendations:[])if(['library','catalog'].includes(ref?.source)&&typeof ref.bookId==='string')ids.add(ref.bookId);
  }
  return ids;
}

export async function exportLibraryInParts({api,assertCurrent=()=>{},onProgress=()=>{},partAction='export-part',manifestURL='/api/library/export/manifest',maxBooks=100,maxTotalBytes=512*1024*1024,pause,manifest=null,bookIds=null,includeRelated=false}){
  if(!globalThis.crypto?.subtle?.digest)throw Error('当前连接无法校验备份，请使用HTTPS或本机localhost打开书房后再导出。');
  const read=url=>readExportResource({api,url,assertCurrent,pause});
  assertCurrent();manifest??=await read(manifestURL);assertCurrent();
  const byId=validateManifest(manifest,bookIds===null?maxBooks:MAX_SELECTION_BOOKS);
  if(bookIds!==null&&(!Array.isArray(bookIds)||bookIds.length>maxBooks||new Set(bookIds).size!==bookIds.length||bookIds.some(id=>!byId.has(id))))throw invalid();
  const ids=bookIds===null?[...byId.keys()]:[...bookIds],queued=new Set(ids);
  let cumulativeBytes=0;
  const backup={kind:'marginalia-library',schemaVersion:1,exportedAt:manifest.exportedAt,books:[],includesOriginalFiles:false,...(manifest.readingPreferences!==undefined?{readingPreferences:manifest.readingPreferences}:{})};
  for(const [index,id]of ids.entries()){
    const book=byId.get(id);
    let entry;
    for(let attempt=0;attempt<3;attempt++){
      assertCurrent();let offset=0,snapshot=null,total=null;const chunks=[];
      try{
        do{
          assertCurrent();const part=await read('/api/library/books/'+encodeURIComponent(book.bookId)+'/'+partAction+'?offset='+offset+(snapshot?'&snapshot='+snapshot:''));assertCurrent();
          if(part?.kind!=='marginalia-book-export-part'||part.schemaVersion!==1||part.bookId!==book.bookId||part.contentVersion!==book.contentVersion||part.offset!==offset||!Number.isSafeInteger(part.totalBytes)||part.totalBytes<1||part.totalBytes>MAX_BOOK_BYTES||!/^[a-f0-9]{64}$/.test(part.snapshot)||snapshot&&snapshot!==part.snapshot||total!==null&&total!==part.totalBytes||typeof part.data!=='string'||part.data.length>Math.ceil(PART_BYTES/3)*4||part.data.length%4||!/^[A-Za-z0-9+/]*={0,2}$/.test(part.data))throw invalid();
          snapshot=part.snapshot;total=part.totalBytes;if(total+cumulativeBytes>maxTotalBytes)throw Object.assign(Error('备份总容量超过限制，请在本机分批整理'),{status:413});let binary;try{binary=atob(part.data);}catch{throw invalid();}
          const bytes=Uint8Array.from(binary,c=>c.charCodeAt(0)),expected=Math.min(PART_BYTES,total-offset),next=offset+bytes.length;
          if(bytes.length!==expected||part.nextOffset!==(next<total?next:null))throw invalid();
          chunks.push(bytes);offset=next;onProgress({bookIndex:index+1,bookCount:ids.length,receivedBytes:offset,totalBytes:total,attempt});assertCurrent();
        }while(offset<total);
        const bytes=new Uint8Array(total);let cursor=0;for(const chunk of chunks){bytes.set(chunk,cursor);cursor+=chunk.length;}
        const actualHash=await hash(bytes);assertCurrent();if(actualHash!==snapshot)throw invalid();
        try{entry=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));}catch{throw invalid();}
        if(entry?.book?.bookId!==book.bookId||entry.book.contentVersion!==book.contentVersion)throw invalid();
        validateLibraryBackup({kind:'marginalia-library',schemaVersion:1,books:[entry]});break;
      }catch(error){assertCurrent();if(error.status===409&&attempt<2)continue;if(error.status===409)throw Error('这本书的记录仍在更新，尚未生成备份。请先结束阅读，再重试导出。');throw error;}
    }
    cumulativeBytes+=new TextEncoder().encode(JSON.stringify(entry)).length;backup.books.push(entry);
    if(includeRelated)for(const related of citedBooks(entry)){
      if(queued.has(related))continue;
      if(!byId.has(related))throw Object.assign(Error('Missing citation source'),{messageId:'data.relatedMissing'});
      if(ids.length===maxBooks)throw Object.assign(Error('Too many books with citation sources'),{messageId:'data.relatedTooMany'});
      ids.push(related);queued.add(related);
    }
  }
  assertCurrent();
  // Account JSON is not a single legacy restore archive. Validate every entry
  // in bounded groups while retaining the cumulative byte bound above.
  if(maxBooks<=100)validateLibraryBackup(backup);
  else for(let offset=0;offset<Math.max(1,backup.books.length);offset+=100)validateLibraryBackup({...backup,books:backup.books.slice(offset,offset+100)});
  return backup;
}

import {readFile} from 'node:fs/promises';
import path from 'node:path';

// A readable catalog entry is not itself permission to distribute its audio.
export async function createAudioCatalogLoader({library,catalogDir}){
 const entries=catalogDir?JSON.parse(await readFile(path.join(catalogDir,'manifest.json'),'utf8')):[];
 const grants=new Map(entries.filter(e=>e.audioSharing?.permitted===true&&/^[a-f0-9]{64}$/.test(e.audioSharing.sourceSha256||'')).map(e=>[e.id,e.audioSharing]));
 return async(_owner,id)=>{
  const grant=grants.get(id);if(!grant)return null;
  const book=await library.getBook(null,id);
  if(book.visibility!=='public'||grant.sourceSha256!==(book.source?.sha256||book.contentVersion))return null;
  return {...book,audioSharing:structuredClone(grant)};
 };
}

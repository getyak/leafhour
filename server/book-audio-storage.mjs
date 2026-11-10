import path from 'node:path';
import {createIngestionStorage} from './ingestion-storage.mjs';
import {createLockedJsonStore} from './locked-json-store.mjs';
import {unlink} from 'node:fs/promises';
import {digest} from './document-import.mjs';

// The hosted adapter already owns its CAS transaction. Local manifests use the
// same cross-process lock as the library, while blobs retain ingestion's atomic
// write/rename layout and read/mutate/putBlob/blob interface.
export function createBookAudioStorage({dataDir,dataStore=null}){
 if(dataStore)return dataStore;
 const documents=createLockedJsonStore({dataDir:path.join(dataDir,'documents')}),blobs=createIngestionStorage({dataDir:path.join(dataDir,'blobs')});
 return {read:documents.read,mutate:documents.mutate,putBlob:blobs.putBlob,blob:blobs.blob,deleteDocument:documents.deleteDocument,async deleteBlob(key){try{await unlink(path.join(dataDir,'blobs',digest(key)));}catch(error){if(error.code!=='ENOENT')throw error;}}};
}

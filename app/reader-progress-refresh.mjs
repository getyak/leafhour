import {createForegroundRefresh} from './account-shelf-sync.mjs';
import {mergeLoadedReadingRecords} from './reading-load.mjs';
import {resolveReadingPosition} from './reading-progress.mjs';
import {confirmsPendingPosition} from './offline-position.mjs';

function retainedPosition(local,book,revision){
 if(local?.pending!==true||local.contentVersion!==book.contentVersion||local.baseRevision!==revision
  ||typeof local.observedAt!=='string'||!Number.isFinite(Date.parse(local.observedAt))
  ||typeof local.localWriterId!=='string'||!local.localWriterId||!Number.isSafeInteger(local.localSequence))return null;
 const mapped=resolveReadingPosition(book,local);
 return mapped&&mapped.chapterId===local.chapterId?local:null;
}

// Network reconciliation is optional after the reader is usable. The synchronous
// reader still owns real-event checkpoints, durable local storage and editors.
export function adoptForegroundProgress(host,{fresh,revision}){
 const current=host.current(),book=current.book,changedSource=fresh.bookId!==book.bookId||fresh.contentVersion!==book.contentVersion;
 const remoteRevision=Number.isSafeInteger(fresh.position?.revision)?fresh.position.revision:0;
 let local=null;try{local=host.local();}catch{}
 if(!changedSource){
  const records=mergeLoadedReadingRecords(fresh,current.records);
  if(remoteRevision<revision)records.position=current.records.position;
  host.adopt(records);
 }
 if(host.acknowledge&&!changedSource&&!fresh.offline&&remoteRevision>=revision&&confirmsPendingPosition(book,local,fresh.position)){
  host.sync.adopt(remoteRevision);
  host.acknowledge(fresh.position,local);
  host.updated();
  return;
 }
 if(changedSource||remoteRevision>revision){
  if(local?.pending)host.retain({bookId:book.bookId,local,remote:fresh.position});
  host.sync.pause();host.conflict(changedSource);
 }
 host.updated();
 // Replay the durable event only after confirming the same edition and base
 // revision. A newer remote revision retains the existing recovery choice.
 if(host.retry&&!changedSource&&!fresh.offline&&!host.sync.paused&&!host.sync.pending
  &&remoteRevision===revision&&(!fresh.position||fresh.position.revision===revision)){
  const position=retainedPosition(local,book,revision);
  if(position)return host.retry(position);
 }
}
export function createReaderProgressRefresh(host){
 return createForegroundRefresh({
  capture:()=>{const value=host.current();return {owner:value.owner,epoch:value.epoch,recordsGeneration:value.recordsGeneration??0,bookId:value.book?.bookId,version:value.book?.contentVersion};},
  isCurrent:ticket=>{const value=host.current();return value.ready&&!!ticket.owner&&ticket.owner===value.owner&&ticket.epoch===value.epoch&&ticket.recordsGeneration===(value.recordsGeneration??0)&&ticket.bookId===value.book?.bookId&&ticket.version===value.book?.contentVersion;},
  read:async()=>{
   await host.sync.settle();const revision=host.sync.revision,version=host.current().book.contentVersion;
   const fresh=await host.read();
   if(host.sync.pending||host.sync.revision!==revision||host.current().book.contentVersion!==version)return null;
   return {fresh,revision};
  },apply:value=>adoptForegroundProgress(host,value)
 });
}

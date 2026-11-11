// Transport guard for an explicitly authorized release. This module neither
// authenticates nor publishes; callers retain the existing CLI authentication,
// project/source checks, original publisher lock and unknown-result recovery.
import {openSync,closeSync,writeFileSync,fsyncSync,constants} from 'node:fs';
import {dirname,isAbsolute} from 'node:path';

export function oneWriteDispatcher({url,marker,delegate}){
 const expected=new URL(url);
 if(expected.username||expected.password||expected.hash||!isAbsolute(marker)||typeof delegate?.dispatch!=='function')throw Error('Invalid production dispatch guard');
 return {
  dispatch(options,handler){
   const origin=new URL(String(options.origin));
   if(options.method!=='POST'||origin.href!==expected.origin+'/'||options.path!==expected.pathname+expected.search)throw Error('Production dispatch destination changed');
   let fd;
   try{fd=openSync(marker,constants.O_CREAT|constants.O_EXCL|constants.O_WRONLY|constants.O_NOFOLLOW,0o600);}
   catch(error){if(error.code==='EEXIST')throw Error('Production request already dispatched; reconcile without resending');throw error;}
   try{
    writeFileSync(fd,JSON.stringify({phase:'dispatch-unknown',method:'POST',url:expected.href})+'\n');
    fsyncSync(fd);
   }finally{closeSync(fd);}
   const parent=openSync(dirname(marker),constants.O_RDONLY);
   try{fsyncSync(parent);}finally{closeSync(parent);}
   // Keep marker even when dispatch throws or its response is lost. Its
   // existence fences CLI retries, auth resends, internal redirects and restart.
   return delegate.dispatch(options,handler);
  },
  close(...args){return delegate.close?.(...args);},
  destroy(...args){return delegate.destroy?.(...args);}
 };
}

export function fenceProductionFetch({url,marker,fetch,getDispatcher}){
 const expected=new URL(url).href;
 return async function guardedFetch(input,options={}){
  const actual=new URL(typeof input==='string'||input instanceof URL?input:input.url);
  const method=String(options.method??input?.method??'GET').toUpperCase();
  if(method==='GET'||method==='HEAD')return fetch(input,options);
  if(method!=='POST'||actual.href!==expected)throw Error('Mutation outside the authorized production request');
  const delegate=options.dispatcher??getDispatcher();
  return fetch(input,{...options,redirect:'error',dispatcher:oneWriteDispatcher({url:expected,marker,delegate})});
 };
}

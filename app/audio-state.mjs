export function createPlaybackState(){let generation=0,active=null,following=true;return {begin(identity){if(!active||active.owner!==identity.owner||active.book!==identity.book||active.session!==identity.session)following=true;active={...identity,generation:++generation};return {...active};},accept(ticket){return !!active&&ticket?.generation===active.generation&&ticket.owner===active.owner&&ticket.book===active.book;},stop(){active=null;generation++;},setFollowing(value){following=!!value;},get following(){return following;}};}

// One already-generated clip, owned by one mounted account/book/session. This
// downloads existing audio only; it never prepares or submits provider work.
export function createReadyClipBuffer({maximumBytes=4*1024*1024}={}){
 let entry=null;
 function clear(){const previous=entry;entry=null;previous?.controller.abort();}
 return {
  warm(key,bytes,load){
   if(!Number.isSafeInteger(bytes)||bytes<=0||bytes>maximumBytes){clear();return;}
   if(entry?.key===key)return;
   clear();const controller=new AbortController(),current={key,controller,promise:null};entry=current;
   current.promise=Promise.resolve().then(()=>{if(controller.signal.aborted)return null;return load(controller.signal);})
    .then(blob=>controller.signal.aborted||!blob||blob.size!==bytes||blob.size>maximumBytes?null:blob)
    .catch(()=>null);
  },
  take(key){
   if(entry?.key!==key){clear();return null;}
   // Adoption keeps this same download. Later clear() calls cancel only future
   // lookahead, while the normal playback ticket owns the adopted response.
   const current=entry;entry=null;return current.promise;
  },
  clear,
 };
}

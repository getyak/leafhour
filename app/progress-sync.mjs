export function createProgressSync({revision=0,send,beforeSend=()=>{},onSaved=()=>{},onConflict=()=>{},onFailure=()=>{}}){
  let currentRevision=revision,paused=false,queue=Promise.resolve(),generation=0,pending=0;
  return {
    get revision(){return currentRevision;},get paused(){return paused;},
    get pending(){return pending;},pause(){paused=true;},settle(){return queue.catch(()=>null);},
    adopt(value){generation++;currentRevision=Number.isInteger(value)&&value>=0?value:0;paused=false;},
    save(position){
      pending++;
      const submittedGeneration=generation;
      const work=queue.catch(()=>{}).then(async()=>{
        if(paused||submittedGeneration!==generation)return null;
        const request={...position,baseRevision:currentRevision};beforeSend(request);
        try{
          const result=await send(request);
          if(submittedGeneration!==generation)return null;
          if(request.sourceCharacterOffset!==undefined&&result.sourceCharacterOffset!==request.sourceCharacterOffset){
            throw Error('Original reading position is unconfirmed');
          }
          for(const key of ['locatorVersion','layer','targetLanguage','layerOffset','layerFingerprint']){
            if(request[key]!==undefined&&result[key]!==request[key])throw Error('Reading locator is unconfirmed');
          }
          if(request.context!==undefined&&(result.context?.before!==request.context?.before||result.context?.after!==request.context?.after))throw Error('Reading context is unconfirmed');
          if(Number.isInteger(result.revision))currentRevision=result.revision;
          onSaved(result,request);
          return result;
        }
        catch(error){if(submittedGeneration!==generation)return null;if(error.status===409){paused=true;onConflict(error);}else onFailure(error);throw error;}
      }).finally(()=>{pending--;});queue=work;return work;
    }
  };
}

// Keep the latest already-captured position ready when this page is hidden.
export function createProgressAutosave({send,setTimer=setTimeout,clearTimer=clearTimeout}){
  let timer=null,position=null;
  function cancel(){
    if(timer!==null)clearTimer(timer);
    timer=null;
    position=null;
  }
  function flush(){
    const checkpoint=position;
    cancel();
    if(checkpoint)return send(checkpoint);
  }
  return {
    get pending(){return position!==null;},
    schedule(checkpoint){cancel();position=checkpoint;timer=setTimer(flush,450);},
    cancel,flush
  };
}

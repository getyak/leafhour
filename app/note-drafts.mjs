const validText=(value,max)=>typeof value==='string'&&value.length<=max;
const validPending=(value,key)=>value&&validText(value.id,128)&&value.id&&validText(value.passageId,256)&&key.endsWith(':'+value.passageId)&&validText(value.text,2000)&&value.text.trim();
const boundedPayload=value=>{const payload=structuredClone(value);if(!validText(payload.quote,4000))delete payload.quote;return payload;};
export function createNoteDrafts(saved,legacy={}){
  const entries=new Map(),saving=new Set(),source=saved?.version===1&&saved.entries&&typeof saved.entries==='object'?saved.entries:legacy;
  for(const [key,value]of Object.entries(source||{})){
    if(!/^(comment|question):/.test(key))continue;
    const text=typeof value==='string'?value:value?.text;if(!validText(text,2000))continue;
    entries.set(key,{text,pending:validPending(value?.pending,key)?boundedPayload(value.pending):null,...(Number.isSafeInteger(value?.editBaseRevision)&&value.editBaseRevision>=0?{editBaseRevision:value.editBaseRevision}:{})});
  }
  const entry=key=>{if(!entries.has(key))entries.set(key,{text:'',pending:null});return entries.get(key);};
  const acknowledge=(key,record)=>{
    const draft=entry(key),pending=draft.pending;
    if(!pending||!record||record.deletedAt||record.origin&&record.origin!=='user'
      ||pending.id!==record.id||pending.text!==record.text||pending.passageId!==record.passageId
      ||pending.bookId&&pending.bookId!==record.bookId
      ||pending.contentVersion&&pending.contentVersion!==record.contentVersion)return false;
    if(pending.editId!==undefined){
      // Editing changes the author's words; the receipt still carries the existing quotation.
      if(record.lastEditId!==pending.editId||record.revision!==pending.baseRevision+1)return false;
    }else if(pending.quote!==(record.quote??undefined)||typeof pending.quote==='string'
      &&['original','translation'].includes(pending.quoteOrigin)&&pending.quoteOrigin!==record.quoteOrigin)return false;
    if(draft.text===pending.text)draft.text='';draft.pending=null;return true;
  };
  return {
    text:key=>entries.get(key)?.text||'',
    pending:key=>entries.get(key)?.pending?structuredClone(entries.get(key).pending):null,
    busy:key=>saving.has(key),
    editBaseRevision:key=>entries.get(key)?.editBaseRevision,
    setEditBaseRevision(key,revision){if(!Number.isSafeInteger(revision)||revision<0)throw Error('修改版本不正确');entry(key).editBaseRevision=revision;},
    edit(key,text){if(!validText(text,2000))throw Error('文字过长');entry(key).text=text;},
    begin(key,payload,newId){
      if(saving.has(key))throw Error('这条记录正在保存');const draft=entry(key);
      if(!draft.pending){if(!draft.text.trim())throw Error('请先写下自己的想法');draft.pending={...boundedPayload(payload),id:newId(),text:draft.text};}
      saving.add(key);return structuredClone(draft.pending);
    },
    acknowledge,
    finish:key=>saving.delete(key),
    // Explicit cancel/conflict refresh only: never discard the user's newer text.
    discardPending(key){if(saving.has(key))throw Error('这条记录正在保存');entry(key).pending=null;},
    reconcile(key,records){return !saving.has(key)&&!!entries.get(key)?.pending&&records.some(record=>acknowledge(key,record));},
    snapshot:()=>({version:1,entries:Object.fromEntries([...entries].map(([key,value])=>[key,structuredClone(value)]))})
  };
}

// Only bind this to a dedicated note editor. The annotation composer also
// sends AI follow-ups and must never submit a message through this shortcut.
export function bindNoteSave(area,save){
  save.setAttribute('aria-keyshortcuts','Meta+Enter Control+Enter');
  let composing=false;
  area.addEventListener('compositionstart',()=>{composing=true;});
  area.addEventListener('compositionend',()=>{composing=false;});
  area.addEventListener('keydown',event=>{
    if(event.key!=='Enter'||!(event.ctrlKey||event.metaKey)||event.shiftKey||event.altKey||
       composing||event.isComposing||event.keyCode===229||event.defaultPrevented)return;
    event.preventDefault();
    if(!event.repeat&&!save.disabled)save.click();
  });
}

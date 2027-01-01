import {getUiLocale,onUiLocaleChange,t,uiHref} from './ui-locale.mjs';
import {LIBRARY_CHAT_VERSION} from './library-chat-context.mjs';

const endpoint='/api/library/reflections';
const aiSource=item=>item.sourceKind==='answer'||item.sourceKind==='annotation';
const sourceName=item=>t(({passage:'ws.quotation',answer:'reflection.answer',note:'ws.notesTitle'})[item.sourceKind]||'ws.'+item.sourceKind);
const missingSource=item=>item.contentVersion==='legacy-unverified'||item.passageId?'notebook.sourceUnavailable':aiSource(item)?'reflection.chatOnly':null;
const sourceLabel=item=>['passage','highlight'].includes(item.sourceKind)&&item.sourceLayer?layerName(item):sourceName(item);
const quoteLabel=item=>layerName(item)||t('notebook.quote');
const layerName=item=>item.sourceLayer?t(item.sourceLayer==='original'?'ws.original':item.sourceLayer==='translation'?'ws.translation':'reader.annotation.'+item.sourceLayer):'';
const authorship=entry=>entry.origin==='agent'?'AI':t('reader.annotation.mine');
export const historyOf=item=>[...(item.text?[item]:[]),...item.entries];
const clean=object=>Object.fromEntries(Object.entries(object).filter(([,v])=>typeof v==='string'&&v.trim()));

export function reflectionSource({bookId,contentVersion,passageId,sourceKind,sourceId,sourceLayer,excerpt,question,quote}){
  return clean({bookId,contentVersion,passageId,sourceKind,sourceId,sourceLayer,excerpt,question,quote});
}
export function noteReflection(note){
  const layer=new URLSearchParams(note.href?.split('?')[1]).get('layer');
  return reflectionSource({...note,sourceId:note.id,sourceKind:note.kind,excerpt:note.text||note.quote,
    sourceLayer:layer||(['original','translation'].includes(note.quoteOrigin)?note.quoteOrigin:null),
    quote:note.kind==='highlight'?null:note.quote,question:note.kind==='question'?note.text:null});
}
export function selectionReflection(selection){
  const first=selection.parts[0];
  return reflectionSource({...selection,sourceKind:selection.id?'highlight':'passage',sourceId:selection.id,passageId:first.passageId,
    sourceLayer:first.language==='en'?'original':first.variant,excerpt:selection.parts.map(p=>p.text).join('\n\n')});
}
export function answerReflection(turn,book,excerpt){
  // An answer is a saved conversation excerpt. Never invent a citation from
  // the reader's current position or borrow one from another book.
  const refs=turn.answer.sourceRefs?.filter(r=>r.bookId===book.bookId&&r.passageId)||[];
  const ref=refs.length===1?refs[0]:null;
  const quote=turn.quote?.bookId===book.bookId?turn.quote:null;
  const version=turn.contentVersion===LIBRARY_CHAT_VERSION?book.contentVersion:turn.contentVersion;
  return reflectionSource({bookId:book.bookId,contentVersion:quote?.contentVersion||ref?.contentVersion||version||book.contentVersion,
    sourceKind:'answer',sourceId:turn.id,excerpt:excerpt||turn.answer.summary,question:turn.text,
    quote:quote?.parts.map(part=>part.text).join('\n\n')||ref?.quote,passageId:quote?.parts[0]?.passageId||ref?.passageId,sourceLayer:quote?.parts[0]?.layer||ref?.layer});
}
export async function annotationReflection(thread,message){
  // Match the notebook's per-thread message identifier, even if this
  // explanation was saved before the reader opened the notebook.
  const payload=new TextEncoder().encode(JSON.stringify([thread.id,message.id]));
  const bytes=new Uint8Array(await crypto.subtle.digest('SHA-256',payload));
  const sourceId=Array.from(bytes,value=>value.toString(16).padStart(2,'0')).join('');
  const first=thread.quote.parts[0],question=thread.messages.slice(0,thread.messages.indexOf(message)).findLast(row=>row.origin==='user');
  return reflectionSource({...thread.quote,sourceId,sourceKind:'annotation',excerpt:message.body,question:question?.body,
    quote:thread.quote.parts.map(part=>part.text).join('\n\n'),passageId:first.passageId,sourceLayer:first.layer});
}
export function sameReflection(item,source){
  if(item.bookId!==source.bookId||item.contentVersion!==source.contentVersion||item.sourceKind!==source.sourceKind)return false;
  if(item.sourceId||source.sourceId)return item.sourceId===source.sourceId&&(source.sourceKind!=='answer'||item.excerpt===source.excerpt);
  return item.passageId===source.passageId&&item.sourceLayer===source.sourceLayer&&item.excerpt===source.excerpt;
}
export function reflectionHref(item,book){
  if(!item.passageId||!item.contentVersion||item.contentVersion==='legacy-unverified'||book?.contentVersion&&book.contentVersion!==item.contentVersion)return '';
  const params=new URLSearchParams({book:item.bookId,passage:item.passageId,contentVersion:item.contentVersion});
  if(['original','literal','interpretive'].includes(item.sourceLayer))params.set('layer',item.sourceLayer);
  return '/read?'+params;
}
export function filterReflections(items,{query='',revisit=false,title=item=>item.bookId}={}){
  const needle=query.trim().normalize('NFKC').toLowerCase();
  return items.filter(item=>(!revisit||item.revisit)&&(!needle||[title(item),item.question,item.excerpt,item.quote,...historyOf(item).map(entry=>entry.text)].join('\n').normalize('NFKC').toLowerCase().includes(needle)));
}

// The notebook already contains some of these rows. Join for display and
// search only. Never expand the material selected for analysis or writes.
export function reflectionIndex(notes,metadata,items){
  const byKey=new Map(notes.map(note=>[note.key,note]));
  const recordStates={...metadata.recordStates},independent=[],marked=new Map();
  function resolve(item){
    const key=JSON.stringify([item.bookId,item.sourceKind,item.sourceId]);
    const note=byKey.get(key),original=metadata.recordStates?.[key]?.understandings||[];
    const projection=item.contentVersion==='legacy-unverified'&&item.id.startsWith('later-')&&
      original.length&&item.text===original[0].text&&item.createdAt===original[0].createdAt;
    if(note&&(projection||sameReflection(item,noteReflection(note))))return {note,original,projection};
    return null;
  }
  for(const item of items){
    const match=resolve(item);
    if(!match){independent.push(item);continue;}
    const {note:{key},projection,original}=match;
    if(item.revisit)marked.set(key,item);
    const extra=projection?item.entries.filter(row=>!original.some(old=>old.id===row.id)):historyOf(item);
    if(!extra.length)continue;
    const previous=recordStates[key]||{};
    const understandings=[...(previous.understandings||[]),...extra].sort((a,b)=>a.createdAt.localeCompare(b.createdAt));
    recordStates[key]={...previous,understandings};
  }
  return {linkedNote:item=>resolve(item)?.note,marked,independent,display:{recordStates}};
}

const md=value=>String(value).replace(/[\\`*_\[\]<>#!|~]/g,'\\$&').replace(/\r?\n/g,'  \n');
const quoted=text=>md(text).split('\n').map(line=>'> '+line).join('\n');
export function reflectionsMarkdown(items,{baseUrl='https://leafhour.com',title=item=>item.bookId,book=()=>null,includeAI=true}={}){
  const lines=['# '+t('reflection.title')];
  for(const item of items){
    const link=reflectionHref(item,book(item));
    lines.push('## '+md(title(item)),item.createdAt+(item.revisit?' · '+t('reflection.mark'):''));
    for(const entry of historyOf(item))if(includeAI||entry.origin!=='agent')lines.push('### '+authorship(entry)+' · '+entry.createdAt,md(entry.text));
    if(item.quote)lines.push(quoteLabel(item),quoted(item.quote));
    if(item.question)lines.push(t('ws.question'),quoted(item.question));
    if(item.excerpt&&item.excerpt!==item.question&&(includeAI||!aiSource(item)))lines.push(sourceLabel(item),quoted(item.excerpt));
    if(item.passageId)lines.push(link?'['+t('ws.source')+']('+new URL(link,baseUrl).href+')':t('notebook.sourceUnavailable'));
    else if(missingSource(item))lines.push(t(missingSource(item)));
    lines.push([item.bookId,item.contentVersion,item.passageId,item.sourceId].filter(Boolean).map(md).join(' · '));
  }
  return lines.join('\n\n')+'\n';
}

// Both the reading page and the notebook use this controller. The server owns
// the record. Local storage only holds this account's unfinished additions.
export function mountReflections({document,api,getAccount,getBooks=()=>[],getTitle,storage,onChange=()=>{},onNotice=()=>{},linkedNote=()=>null,visitNote}){
  const win=document.defaultView;
  if(document.head&&!document.querySelector('link[href="/reading-reflections.css"]')){
    const link=document.createElement('link');link.rel='stylesheet';link.href='/reading-reflections.css';document.head.append(link);
  }
  try{storage??=win.localStorage;}catch{}
  let current=null,accountEpoch=0;
  const pending=new Map(),captures=new Map(),volatile=new Map();
  const book=item=>getBooks().find(row=>row.bookId===item.bookId);
  const title=item=>{const b=book(item);return (b&&getTitle?.(b))||(typeof b?.title==='string'?b.title:b?.title?.zh||b?.title?.en)||item.bookId;};
  const el=(tag,cls='',text)=>{const node=document.createElement(tag);node.className=cls;if(text!==undefined)node.textContent=text;return node;};
  const button=(key,run,cls='')=>{const control=el('button',cls,t(key));control.type='button';control.addEventListener('click',run);return control;};
  const date=stamp=>{const time=el('time','',new Intl.DateTimeFormat(getUiLocale(),{year:'numeric',month:'short',day:'numeric',hour:'2-digit',minute:'2-digit'}).format(new Date(stamp)));time.dateTime=stamp;return time;};
  function read(key){
    if(volatile.has(key))return volatile.get(key);
    try{const value=JSON.parse(storage?.getItem(key)||'null');if(typeof value?.text==='string')return value;}catch{}
    return null;
  }
  function write(key,value){
    try{
      if(!storage)throw Error();
      if(value)storage.setItem(key,JSON.stringify(value));else storage.removeItem(key);
      volatile.delete(key);return true;
    }catch{volatile.set(key,value);return false;}
  }
  function clear(){
    const old=current;current=null;accountEpoch++;
    old?.close();pending.clear();captures.clear();volatile.clear();
  }
  async function send(account,body,key){
    // Keep the immutable operation until the server confirms it. In
    // particular a dropped response is not permission to append twice.
    const scopedKey=JSON.stringify([account,body.bookId,key]);
    const operation=pending.get(scopedKey)||{...body,id:body.id||crypto.randomUUID()};
    pending.set(scopedKey,operation);
    const {item}=await api(endpoint,operation);
    if(item?.id!==(operation.reflectionId||operation.id)||item.bookId!==operation.bookId||
        operation.action==='create'&&(!item.revisit||!sameReflection(item,operation))||
        operation.action==='append'&&!item.entries.some(entry=>entry.id===operation.id&&entry.text===operation.text)||
        operation.action==='revisit'&&item.revisit!==operation.revisit)throw Error();
    pending.delete(scopedKey);
    return item;
  }
  async function markSource(account,source,sameAccount){
    const key=JSON.stringify([account,source]);
    if(captures.has(key))return captures.get(key);
    const run=async()=>{
      const {items}=await api(endpoint+'?bookId='+encodeURIComponent(source.bookId));
      if(!sameAccount())return;
      const item=items.find(row=>sameReflection(row,source));
      if(!item)return send(account,{action:'create',...source,text:'',revisit:true},key);
      if(!item.revisit)return send(account,{action:'revisit',bookId:item.bookId,reflectionId:item.id,revisit:true},item.id+':true');
      return item;
    };
    const task=run();
    captures.set(key,task);
    try{return await task;}
    finally{if(captures.get(key)===task)captures.delete(key);}
  }
  async function capture(source){
    const account=getAccount(),epoch=accountEpoch;
    const sameAccount=()=>epoch===accountEpoch&&account===getAccount();
    if(!account)return;
    if([source.excerpt,source.question,source.quote].some(value=>value?.length>12000)){
      onNotice('reflection.tooLong',true);return;
    }
    try{
      const item=await markSource(account,source,sameAccount);
      if(!sameAccount())return;
      onChange(item);
      onNotice('reflection.marked',false);
      return item;
    }catch{if(sameAccount())onNotice('reflection.failed',true);}
  }
  async function unmark(item){
    const account=getAccount(),epoch=accountEpoch;
    if(!account||!item?.revisit)return;
    try{
      const updated=await send(account,{action:'revisit',bookId:item.bookId,reflectionId:item.id,revisit:false},item.id+':false');
      if(epoch===accountEpoch&&account===getAccount())onChange(updated);
    }catch{if(epoch===accountEpoch&&account===getAccount())onNotice('reflection.failed',true);}
  }
  function open(source){
    const account=getAccount(),epoch=accountEpoch;
    if(!account||current?.open)return;
    const opener=document.activeElement,selection=document.getSelection?.();
    const range=selection?.rangeCount&&!selection.isCollapsed?selection.getRangeAt(0).cloneRange():null;
    const dialog=current=el('dialog','reading-reflections'),header=el('header'),body=el('div','reflection-body');
    const heading=el('h2','',t('reflection.title')),close=button('reader.shell.close',()=>dialog.close(),'reflection-close');
    close.textContent='×';close.setAttribute('aria-label',t('reader.shell.close'));
    dialog.setAttribute('aria-label',heading.textContent);header.append(heading,close);dialog.append(header,body);
    const sameAccount=()=>accountEpoch===epoch&&getAccount()===account;
    const live=()=>current===dialog&&dialog.open&&sameAccount();
    let repaint=()=>{},items=[],query='',revisit=false,includeAI=true;
    const off=onUiLocaleChange(()=>{
      if(!live())return;
      heading.textContent=t('reflection.title');dialog.setAttribute('aria-label',heading.textContent);
      close.setAttribute('aria-label',t('reader.shell.close'));repaint();
    });
    function finish(){
      off();dialog.remove();
      if(dialog===current){
        current=null;
        if(getAccount()!==account)return;
        if(opener?.isConnected)opener.focus({preventScroll:true});
        if(range?.startContainer.isConnected&&range.endContainer.isConnected){
          selection.removeAllRanges();selection.addRange(range);
        }
      }
    }
    dialog.addEventListener('close',finish,{once:true});
    document.body.append(dialog);dialog.showModal();
    function edit(item,{saved=false}={}){
      const key='marginalia-reflection-draft:'+account+':'+item.bookId+':'+item.id;
      const draft=read(key);
      if(draft?.id&&item.entries.some(entry=>entry.id===draft.id&&entry.text===draft.text))write(key,null);
      const block=el('article','reflection-detail'),meta=el('p','reflection-meta');
      meta.append(el('span','',title(item)),date(item.createdAt));block.append(meta);
      if(item.question)block.append(el('p','reflection-question',item.question));
      const label=sourceLabel(item);
      if(item.excerpt&&item.excerpt!==item.question){
        const quote=el('blockquote','',item.excerpt);
        if(aiSource(item)){
          const details=el('details');details.append(el('summary','',label),quote);block.append(details);
        }else block.append(el('p','reflection-label',label),quote);
      }
      if(item.quote){
        block.append(el('p','reflection-label',quoteLabel(item)),el('blockquote','',item.quote));
      }
      const note=linkedNote(item);
      const href=note?.sourceAvailable?note.href:reflectionHref(item,book(item));
      if(href){
        const link=el('a','',t('ws.source'));link.href=uiHref(href,{keepPageLocale:true});link.target='_blank';link.rel='noopener';link.referrerPolicy='same-origin';block.append(link);
      }else if(missingSource(item))block.append(el('p','reflection-label',t(missingSource(item))));
      const editor=el('textarea'),actions=el('div','reflection-actions'),status=el('p','reflection-status');
      editor.maxLength=12000;editor.rows=3;editor.value=read(key)?.text||'';
      editor.placeholder=t('reflection.prompt');editor.setAttribute('aria-label',t('reflection.write'));
      status.setAttribute('role','status');
      const save=button('reflection.write',()=>submit('append'),'primary');
      const mark=button('reflection.mark',()=>submit('revisit'),'reflection-mark');
      mark.setAttribute('aria-pressed',String(item.revisit));
      actions.append(save,mark);
      const update=()=>{save.disabled=!editor.value.trim();};
      editor.addEventListener('input',()=>{
        update();
        const retained=write(key,editor.value?{text:editor.value}:null);
        status.textContent=editor.value?t(retained?'ws.localDraft':'ws.draftVolatile'):'';
      });
      update();
      if(editor.value)status.textContent=t(volatile.has(key)?'ws.draftVolatile':'ws.localDraft');
      else if(saved)status.textContent=t('ws.saved');

      if(historyOf(item).length){
        const history=el('details','reflection-history');history.open=!!(source||query||saved);
        history.append(el('summary','',t('ws.understandings')));
        for(const entry of historyOf(item)){
          const by=el('p','reflection-meta');by.append(el('span','',authorship(entry)),date(entry.createdAt));
          history.append(by,el('p','reflection-text',entry.text));
        }
        block.append(history);
      }
      if(note&&visitNote&&!editor.value){
        // There is one composer for a notebook note. Leave older drafts recoverable.
        save.remove();
        actions.append(button('ws.viewNote',()=>{dialog.close();visitNote(note);},'reflection-open-note'));
      }else block.append(editor);
      block.append(actions,status);
      async function submit(action){
        if(!live()||editor.disabled)return;
        const append=action==='append',text=editor.value;
        if(append&&!text.trim())return;
        const data={action,bookId:item.bookId,reflectionId:item.id};
        if(append){
          const held=read(key);
          data.id=held?.id&&held.text===text?held.id:crypto.randomUUID();data.text=text;
          write(key,{id:data.id,text});
        }else data.revisit=!item.revisit;
        mark.disabled=save.disabled=editor.disabled=true;status.textContent=t('record.saving');
        try{
          const updated=await send(account,data,append?data.id:item.id+':'+data.revisit);
          if(!sameAccount())return;
          onChange(updated);
          if(append&&read(key)?.id===data.id)write(key,null);
          if(!live())return;
          items=items.map(row=>row.bookId===updated.bookId&&row.id===updated.id?updated:row);
          if(!block.isConnected)return;
          if(!append&&!source){
            const container=block.parentElement;
            if(revisit&&!updated.revisit){repaint();body.querySelector('input').focus({preventScroll:true});return;}
            container.querySelector('.reflection-label').textContent=summaryLabel(updated);
          }
          const replacement=edit(updated,{saved:append});
          block.replaceWith(replacement);
          const focus=append&&replacement.querySelector('textarea,.reflection-open-note');
          (focus||replacement.querySelector('.reflection-mark')).focus({preventScroll:true});
        }catch{
          if(!live())return;
          mark.disabled=editor.disabled=false;update();status.textContent=t('reflection.failed');
        }
      }
      return block;
    }
    const summaryLabel=item=>[title(item),item.revisit&&t('reflection.mark')].filter(Boolean).join(' · ');
    function collection(){
      const toolbar=el('div','reflection-toolbar'),search=el('input'),results=el('div','reflection-results'),footer=el('footer');
      const matches=()=>filterReflections(items,{query,revisit,title});
      function render(){
        const rows=matches();download.disabled=!rows.length;
        results.replaceChildren();
        for(const item of rows){
          const container=el('details','reflection-item'),summary=el('summary');
          const clue=item.question||(!aiSource(item)&&item.excerpt)||
            (item.text?authorship(item)+' · '+item.text:sourceName(item));
          if(item.question||!aiSource(item)&&item.excerpt)container.classList.add('reflection-has-context');
          summary.append(el('span','reflection-clue',clue),el('span','reflection-label',summaryLabel(item)),date(item.createdAt));
          const needle=query.trim().normalize('NFKC').toLowerCase();
          const hit=needle&&historyOf(item).find(row=>row.text.normalize('NFKC').toLowerCase().includes(needle));
          if(hit)summary.append(el('span','reflection-text',authorship(hit)+' · '+hit.text));
          container.append(summary);container.addEventListener('toggle',()=>{
            if(!container.open||container.children.length>1)return;
            container.append(edit(item));
          });results.append(container);
        }
        if(!rows.length)results.append(el('p','reflection-empty',t(items.length?'notebook.noMatch':'reflection.empty')));
      }
      search.type='search';search.placeholder=t('reflection.search');search.setAttribute('aria-label',search.placeholder);search.value=query;
      search.addEventListener('input',()=>{query=search.value;render();});
      const only=button('reflection.mark',()=>{revisit=!revisit;only.setAttribute('aria-pressed',String(revisit));render();},'reflection-mark');
      only.setAttribute('aria-pressed',String(revisit));toolbar.append(search,only);
      const download=button('reflection.export',()=>{
        if(!live())return;
        const md=reflectionsMarkdown(matches(),{baseUrl:win.location.origin,title,book,includeAI});
        const url=URL.createObjectURL(new Blob([md],{type:'text/markdown;charset=utf-8'}));
        const a=el('a');a.href=url;a.download='leafhour-reflections.md';dialog.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);
      });
      const option=el('label'),ai=el('input');ai.type='checkbox';ai.checked=includeAI;ai.addEventListener('change',()=>{includeAI=ai.checked;});
      option.append(ai,el('span','',t('reflection.includeAI')));footer.append(option,download);body.replaceChildren(toolbar,results,footer);render();
    }
    async function load(){
      body.replaceChildren(el('p','reflection-status',t('ws.loading')));
      try{
        const rows=source?[source]:(await api(endpoint)).items;
        if(!live())return;
        if(!Array.isArray(rows))throw Error();
        items=rows;
        if(!source){repaint=collection;collection();if(document.activeElement===close)body.querySelector('input')?.focus({preventScroll:true});return;}
        repaint=()=>body.replaceChildren(edit(items[0]));
        repaint();
      }catch{
        if(!live())return;
        const message=el('p','reflection-status',t('reflection.failed'));message.setAttribute('role','alert');
        body.replaceChildren(message,button('ws.retry',load));
      }
    }
    void load();
  }
  return {capture,unmark,review:()=>open(null),show:open,clear};
}

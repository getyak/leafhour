import {youtubeLink,validFeed} from './library-feeds.mjs';

export function linkKind(value){
  let url;
  try{url=new URL(value);}catch{return 'invalid';}
  if(url.protocol!=='https:'||url.username||url.password||url.port)return 'invalid';
  if(youtubeLink(value))return 'video';
  if(/^(?:www\.|m\.)?youtube\.com$/.test(url.hostname)){
    if(/^\/@/.test(url.pathname))return 'handle';
    if(/^\/(?:channel\/UC[\w-]{22}(?:\/|$)|feeds\/videos\.xml$)/.test(url.pathname))return 'web';
    return 'invalidYoutube';
  }
  if(url.hostname==='youtu.be')return 'invalidYoutube';
  if(/^(?:www\.|m\.)?bilibili\.com$/.test(url.hostname))return 'manual';
  return 'web';
}

function lengthLabel(seconds){
  const h=Math.floor(seconds/3600);
  const two=n=>String(n).padStart(2,'0');
  return (h?h+':':'')+two(Math.floor(seconds/60)%60)+':'+two(seconds%60);
}

function sourcesFor(data){
  if(!data)return [];
  if(data.kind==='feed')return [data.feed];
  if(data.kind==='page')return data.feeds;
  if(!/^UC[\w-]{22}$/.test(data.channelId))return [];
  return [{title:data.channel||'YouTube',url:'https://www.youtube.com/feeds/videos.xml?channel_id='+data.channelId}];
}

// One form lives in the active dialog. Only the two explicit actions can
// save anything. Editing a link invalidates every pending preview for it.
export function mountLinkImport({t,getUiLocale,onUiLocaleChange,api,ownerScope,own,status,findSaved,openSaved,openBook,refresh,subscriptions}){
  const $=id=>document.getElementById(id);
  const form=$('link-import-form'),url=$('link-import-url'),manual=$('transcript-manual');
  const toggle=$('transcript-toggle'),action=$('link-read'),track=$('youtube-track'),check=$('link-preview');
  const source=$('link-feed'),subscribe=$('link-subscribe'),saveManual=$('transcript-import-submit');
  const image=$('link-thumbnail'),message='transcript-import-status';
  const title=$('transcript-title'),text=$('transcript-text'),drafts=new Map();
  let preview=null,request=null,manualMode=false,generatedTitle='',sourceKey='',timer,completed=false,deferred=null;
  const value=()=>url.value.trim();
  const saved=()=>findSaved(youtubeLink(value())||preview?.url||value());
  const label=(node,id,params)=>own(node,{id,params});
  const current=op=>request===op&&ownerScope.isCurrent(op.ticket);
  function begin(kind){
    const op={kind,ticket:ownerScope.capture(),controller:new AbortController(),dialog:form.closest('dialog')};
    request=op;completed=false;
    status(message,'');
    paint();
    return op;
  }
  function finish(op){
    if(!current(op))return;
    request=null;
    const waiting=deferred;
    deferred=null;
    // A dialog opened while a save was in flight waited for this form. Attach
    // it only after the request settles, instead of carrying busy state across.
    if(waiting&&$(waiting.slot)?.closest('dialog')?.open)reveal(waiting.slot,waiting.entry,{fresh:waiting.fresh});
    else paint();
  }
  function setChoices(control,choices){
    const selected=control.value;
    control.replaceChildren(...choices);
    if(choices.some(option=>option.value===selected))control.value=selected;
  }
  function paintSubscription(){
    const choices=sourcesFor(preview);
    const section=$('link-subscription');
    section.hidden=!subscriptions||!choices.length;
    if(section.hidden)return;
    $('link-feed-label').hidden=choices.length===1;
    setChoices(source,choices.map(feed=>{
      const host=new URL(feed.url).hostname;
      const name=feed.title===host?host:feed.title+' · '+host;
      return new Option(name,feed.url);
    }));
    const item=choices.find(feed=>feed.url===source.value);
    const following=subscriptions.has(item.url);
    source.disabled=Boolean(request);
    subscribe.disabled=following||Boolean(request);
    const host=new URL(item.url).hostname;
    // A choice list already identifies its publisher. Name the selected
    // section on the action so two feeds from one blog stay distinct.
    const name=item.title.length>50||(preview.kind==='page'&&choices.length===1)?host:item.title;
    label(subscribe,following?'links.following':request?.kind==='subscribe'?'feeds.working':'links.follow',{name});
    $('link-subscription-hint').hidden=!following&&form.closest('dialog')?.id==='feed-dialog';
    label($('link-subscription-hint'),following?'links.followed':'links.updates');
  }
  function paint(){
    const kind=linkKind(value()),video=kind==='video',busy=Boolean(request),existing=saved();
    const available=Boolean(preview?.tracks?.length),feed=preview?.kind==='feed';
    const inspecting=request?.kind==='preview',writing=request?.kind==='import';
    url.readOnly=busy&&!inspecting;
    check.disabled=busy||!value();
    check.hidden=Boolean(preview)||manualMode;
    label(check,inspecting?'links.loading':'links.preview');
    $('link-hint').hidden=Boolean(preview)||manualMode||form.closest('dialog')?.id==='feed-dialog';
    $('link-summary').hidden=!preview;
    $('youtube-track-control').hidden=!available||manualMode||Boolean(existing);
    track.disabled=busy;
    const note=$('link-disclosure');
    note.hidden=!preview||manualMode||feed||Boolean(existing);
    if(!note.hidden)label(note,video?available?'youtube.confirm':'youtube.empty':'desk.articleHint');
    toggle.hidden=!video||Boolean(existing)||Boolean(!available&&preview&&!manualMode);
    toggle.disabled=busy&&!inspecting;
    toggle.setAttribute('aria-expanded',String(manualMode));
    label(toggle,manualMode?'youtube.back':'youtube.manual');
    manual.hidden=manual.disabled=!manualMode;
    saveManual.disabled=busy;
    label(saveManual,writing?'desk.saving':'portal.article.open');
    action.hidden=feed||manualMode||(!existing&&!preview);
    action.disabled=busy&&!(inspecting&&existing);
    label(action,existing?video?'youtube.open':'desk.open':writing?video?'desk.saving':'portal.article.importing':
      video&&!available?'youtube.manual':video?'links.readVideo':'portal.article.open');
    paintSubscription();
    if(!preview)return;
    const details=video?[preview.channel,preview.duration&&lengthLabel(preview.duration),
      preview.chapters&&t('youtube.chapters',{count:preview.chapters})]:
      [new URL(preview.url).hostname,feed&&t('links.entries',{count:preview.feed.entries.length})];
    $('link-meta').textContent=details.filter(Boolean).join(' · ');
    if(!available)return;
    const names=new Intl.DisplayNames([getUiLocale()],{type:'language'});
    setChoices(track,preview.tracks.map(item=>{
      let name=item.language;
      try{name=names.of(item.language)||name;}catch{}
      return new Option(name+' · '+t(item.automatic?'youtube.auto':'youtube.provided'),item.key);
    }));
  }
  function cancelPreview(){
    clearTimeout(timer);
    if(request?.kind==='preview'){request.controller.abort();request=null;}
  }
  function reset(){
    cancelPreview();
    preview=null;completed=false;
    const next=youtubeLink(value())||value();
    if(next!==sourceKey){
      if(sourceKey){
        if(text.value||title.value!==generatedTitle)drafts.set(sourceKey,{title:title.value,text:text.value});
        else drafts.delete(sourceKey);
      }
      const draft=drafts.get(next);
      title.value=draft?.title||'';
      text.value=draft?.text||'';
      $('transcript-file').value='';
      generatedTitle='';
      sourceKey=next;
    }
    manualMode=linkKind(value())==='manual'&&!saved();
    track.replaceChildren();
    source.replaceChildren();
    image.hidden=true;
    image.removeAttribute('src');
    $('link-title').textContent=$('link-meta').textContent='';
    status(message,'');
    paint();
  }
  async function inspect(){
    clearTimeout(timer);
    if(request||form.hidden||!url.reportValidity()||preview)return;
    const kind=linkKind(value()),video=kind==='video';
    if(kind==='manual')return;
    if(kind==='invalid'||kind==='invalidYoutube'){
      status(message,{id:kind==='invalid'?'links.invalid':'youtube.invalid'},true);return;
    }
    const op=begin('preview');
    try{
      const route=video?'youtube/preview':kind==='handle'?'youtube/channel':'links/preview';
      const data=await api('/api/library/'+route,{url:value()},{signal:op.controller.signal});
      if(!current(op))return;
      if(data.kind==='feed'&&!validFeed(data.feed))throw Error();
      preview=data;
      $('link-title').textContent=data.title;
      if(video&&(!title.value||title.value===generatedTitle))generatedTitle=title.value=data.title;
      if(data.thumbnail?.startsWith('data:image/webp;base64,')){
        image.src=data.thumbnail;
        image.hidden=false;
      }
    }catch(error){
      if(current(op)){
        const id=error.status===429?'portal.article.busy':kind==='handle'?'links.handleFailed':
          video?error.status===503?'youtube.offline':'youtube.failed':'links.failed';
        status(message,{id},true);
      }
    }finally{finish(op);}
  }
  function useManual(){
    cancelPreview();
    manualMode=!manualMode;
    status(message,'');
    paint();
    if(manualMode)(title.value?text:title).focus();
    else url.focus();
  }
  async function read(){
    const existing=saved();
    if(existing&&!manualMode){cancelPreview();openSaved(existing);return;}
    if(request||form.hidden||!form.reportValidity()||(!manualMode&&!preview))return;
    const video=linkKind(value())==='video';
    if(video&&!manualMode&&!preview.tracks.length){useManual();return;}
    const route=manualMode?'transcripts':video?'youtube':'articles';
    const input={url:value()};
    if(manualMode)Object.assign(input,{title:title.value.trim(),text:text.value});
    else if(video)input.track=track.value;
    const op=begin('import');
    try{
      const data=await api('/api/library/'+route+'/import',input,{signal:op.controller.signal});
      if(!current(op))return;
      completed=true;
      if(data.status==='archived')status(message,{id:'desk.archived'});
      else if(!op.detached&&op.dialog.open&&!form.hidden)openBook(data.bookId);
      else void refresh().then(paint).catch(()=>{});
    }catch(error){
      if(current(op)){
        const id=error.status===429?'portal.article.busy':manualMode?'desk.invalid':
          video?'youtube.trackFailed':'portal.article.error';
        status(message,{id},true);
      }
    }finally{finish(op);}
  }
  async function follow(){
    if(request||!subscriptions||!preview||!source.value||subscriptions.has(source.value))return;
    const op=begin('subscribe');
    try{
      const result=await subscriptions.subscribe(source.value,preview.feed);
      if(!current(op))return;
      if(!result)status(message,{id:result===null?'feeds.unsaved':'feeds.working'},true);
      else completed=true;
      if(result&&result!==source.value&&preview.kind==='page'){
        preview.feeds.find(item=>item.url===source.value).url=result;
        source.selectedOptions[0].value=result;
      }
    }catch(error){
      if(current(op))status(message,{id:error.status===429?'portal.article.busy':'links.followFailed'},true);
    }finally{finish(op);}
  }
  function leave(){
    if(request)request.detached=true;
    cancelPreview();
  }
  url.addEventListener('input',event=>{
    reset();
    // Auto-preview a complete pasted URL. Never send partial typed web links.
    if(youtubeLink(value())||event.inputType==='insertFromPaste'&&url.validity.valid){
      timer=setTimeout(inspect,250);
    }
  });
  url.addEventListener('keydown',event=>{
    if(event.key==='Enter'&&!event.isComposing){event.preventDefault();void inspect();}
  });
  form.addEventListener('submit',event=>{
    event.preventDefault();
    if(manualMode)void read();else void inspect();
  });
  check.addEventListener('click',inspect);
  toggle.addEventListener('click',useManual);
  action.addEventListener('click',read);
  source.addEventListener('change',()=>{status(message,'');paintSubscription();});
  subscribe.addEventListener('click',follow);
  for(const dialog of [$('upload-dialog'),$('feed-dialog')]){
    dialog.addEventListener('close',()=>{
      if(deferred&&$(deferred.slot)?.closest('dialog')===dialog)deferred=null;
      if(form.closest('dialog')===dialog&&!dialog.open)leave();
    });
  }
  function reveal(slot,entry,{fresh=false}={}){
    const parent=$(slot),moving=parent!==form.parentElement;
    // Never move a link that is still being imported or followed into the
    // other dialog. Keep its dialog slot and draft until the request settles.
    if(request&&request.kind!=='preview'){
      if(moving){deferred={slot,entry,fresh};return;}
      form.hidden=false;paint();return;
    }
    deferred=null;
    if(moving)parent.append(form);
    form.hidden=false;
    // Closing a dialog keeps a typed link, preview or error for the next open.
    // Only a completed action clears the shared form on a fresh open.
    if(entry||fresh&&!manualMode&&completed){
      url.value=entry?.url||'';
      reset();
    }else paint();
    if(entry){
      if(!title.value)generatedTitle=title.value=entry.title.slice(0,200);
      if(manualMode)text.focus();else void inspect();
    }else url.focus();
  }
  onUiLocaleChange(paint);
  paint();
  return {leave,paintSubscription,
    clear(){request?.controller.abort();request=null;completed=false;deferred=null;sourceKey=generatedTitle='';drafts.clear();form.reset();reset();},
    show:reveal
  };
}

import {youtubeLink} from './library-feeds.mjs';

function lengthLabel(seconds){
  const h=Math.floor(seconds/3600);
  const two=n=>String(n).padStart(2,'0');
  return (h?h+':':'')+two(Math.floor(seconds/60)%60)+':'+two(seconds%60);
}

// Preview is read-only. On confirmation the server resolves the selected
// track again from its own metadata, never a client-supplied download URL.
export function mountYouTubeImport({t,getUiLocale,onUiLocaleChange,api,ownerScope,own,status,findSaved,openSaved,openBook,refresh}){
  const $=id=>document.getElementById(id);
  const form=$('transcript-import-form'),url=$('transcript-import-url'),manual=$('transcript-manual');
  const toggle=$('transcript-toggle'),action=$('youtube-action'),track=$('youtube-track');
  const card=$('youtube-preview'),image=$('youtube-thumbnail'),message='transcript-import-status';
  let preview=null,request=null,manualMode=false,generatedTitle='',sourceKey='';
  const drafts=new Map();
  const title=$('transcript-title'),text=$('transcript-text');
  const isBili=()=>{try{return /^(www\.|m\.)?bilibili\.com$/.test(new URL(url.value).hostname);}catch{return false;}};
  const saved=()=>findSaved(youtubeLink(url.value));
  function paint(){
    const busy=Boolean(request),available=Boolean(preview?.tracks.length),bili=isBili();
    const existing=saved();
    if(existing)manualMode=false;
    manual.hidden=manual.disabled=!manualMode;
    card.hidden=!preview;
    $('youtube-track-control').hidden=!available||manualMode||Boolean(existing);
    $('youtube-hint').hidden=manualMode||Boolean(existing);
    own($('youtube-hint'),{id:!preview?'youtube.hint':available?'youtube.confirm':'youtube.empty'});
    toggle.hidden=bili||Boolean(existing)||Boolean(preview&&!available&&!manualMode);
    toggle.disabled=busy;
    toggle.setAttribute('aria-expanded',String(manualMode));
    own(toggle,{id:manualMode?'youtube.back':'youtube.manual'});
    action.hidden=manualMode;
    action.disabled=busy||!url.value.trim();
    own(action,{id:request?.writing?'desk.saving':busy?'youtube.loading':existing?'youtube.open':
      available?'portal.article.open':preview?'youtube.manual':'youtube.preview'});
    url.readOnly=Boolean(request?.writing);
    track.disabled=busy;
    if(!preview)return;
    const details=[preview.channel,preview.duration&&lengthLabel(preview.duration),
      preview.chapters&&t('youtube.chapters',{count:preview.chapters})];
    $('youtube-meta').textContent=details.filter(Boolean).join(' · ');
    if(!available)return;
    const selected=track.value;
    const names=new Intl.DisplayNames([getUiLocale()],{type:'language'});
    track.replaceChildren(...preview.tracks.map(item=>{
      let label=item.language;
      try{label=names.of(item.language)||label;}catch{}
      return new Option(label+' · '+t(item.automatic?'youtube.auto':'youtube.provided'),item.key);
    }));
    if(preview.tracks.some(t=>t.key===selected))track.value=selected;
  }
  function cancelPreview(){
    if(request&&!request.writing){request.controller.abort();request=null;}
  }
  function reset(){
    cancelPreview();
    preview=null;
    const next=youtubeLink(url.value)||url.value.trim();
    if(!sourceKey&&(text.value||title.value)&&youtubeLink(url.value))sourceKey=next;
    if(next!==sourceKey){
      if(sourceKey){
        if(text.value||title.value!==generatedTitle)drafts.set(sourceKey,{title:title.value,text:text.value});
        else drafts.delete(sourceKey);
      }
      const saved=drafts.get(next);
      title.value=saved?.title||'';
      text.value=saved?.text||'';
      $('transcript-file').value='';
      generatedTitle='';
      sourceKey=next;
    }
    manualMode=isBili();
    track.replaceChildren();
    image.hidden=true;
    image.removeAttribute('src');
    $('youtube-title').textContent=$('youtube-meta').textContent='';
    status(message,'');
    paint();
  }
  function useManual(){
    manualMode=!manualMode;
    status(message,'');
    paint();
    if(manualMode)$($('transcript-title').value?'transcript-text':'transcript-title').focus();
    else url.focus();
  }
  async function run(){
    if(request||form.hidden||!url.reportValidity())return;
    const value=url.value.trim();
    const existing=saved();
    if(existing){openSaved(existing);return;}
    if(!youtubeLink(value)){status(message,{id:'youtube.invalid'},true);return;}
    if(preview&&!preview.tracks.length){useManual();return;}
    const ticket=ownerScope.capture(),writing=Boolean(preview);
    const op={writing,controller:new AbortController()};
    request=op;
    status(message,'');
    paint();
    try{
      const data=await api('/api/library/youtube/'+(writing?'import':'preview'),
        writing?{url:value,track:track.value}:{url:value},{signal:op.controller.signal});
      if(!ownerScope.isCurrent(ticket)||request!==op)return;
      if(writing){
        if(data.status==='archived')status(message,{id:'desk.archived'});
        else if(!op.detached&&$('upload-dialog').open&&!form.hidden)openBook(data.bookId);
        else void refresh().then(paint).catch(()=>{});
        return;
      }
      preview=data;
      $('youtube-title').textContent=data.title;
      if(!title.value||title.value===generatedTitle)generatedTitle=title.value=data.title;
      if(data.thumbnail?.startsWith('data:image/webp;base64,')){
        image.src=data.thumbnail;
        image.hidden=false;
      }
    }catch(error){
      if(request===op&&ownerScope.isCurrent(ticket)){
        const id=error.status===429?'portal.article.busy':error.status===503?'youtube.offline':
          writing?'youtube.trackFailed':'youtube.failed';
        status(message,{id},true);
      }
    }finally{
      if(request===op){
        request=null;
        paint();
        if(preview?.tracks.length&&!writing)track.focus();
        else if(!op.detached)action.focus();
      }
    }
  }
  function leave(){
    if(request?.writing)request.detached=true;
    cancelPreview();
    paint();
  }
  url.addEventListener('input',reset);
  url.addEventListener('keydown',event=>{
    if(event.key==='Enter'&&!manualMode&&!event.isComposing){event.preventDefault();void run();}
  });
  toggle.addEventListener('click',useManual);
  action.addEventListener('click',run);
  $('upload-dialog').addEventListener('close',leave);
  onUiLocaleChange(paint);
  paint();
  return {leave,clear(){request?.controller.abort();request=null;sourceKey=generatedTitle='';drafts.clear();reset();},
    choose(entry){
      if(request?.writing)return;
      url.value=entry.url;
      reset();
      if(!title.value||title.value===generatedTitle)generatedTitle=title.value=entry.title.slice(0,200);
      if(manualMode)$('transcript-text').focus();
      else void run();
    }
  };
}

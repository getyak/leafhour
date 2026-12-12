import {audioQuotePreview} from './listening-guide-state.mjs';

// Presentation belongs to the existing document audio owner. This module never
// fetches, generates, restores or creates media, and never owns chat state.
export function mountAudioControls({document,player,media,put,M,toggle,source,updateClock,getLocale}){
 const $=id=>document.getElementById(id),removers=[],leaves=new WeakMap();
 const show=(target,message,attribute)=>{const key=attribute||'text',values=leaves.get(target)||new Map(),value=JSON.stringify(message);if(values.get(key)===value)return;values.set(key,value);leaves.set(target,values);put(target,message,attribute);};
 const on=(target,type,fn)=>{target.addEventListener(type,fn);removers.push(()=>target.removeEventListener(type,fn));};
 const make=(tag,id,key)=>{const n=document.createElement(tag);n.id=id;if(key)put(n,M('controls.'+key));return n;};
 const main=player.querySelector('.audio-player-main'),line=player.querySelector('.audio-player-line');line.id='audio-player-line';
 const collapse=make('button','audio-collapse');collapse.type='button';collapse.className='audio-player-icon';collapse.textContent='⌄';put(collapse,M('controls.collapse'),'aria-label');main.append(collapse);
 const state=make('span','audio-state'),quote=make('blockquote','audio-quote');state.className='visually-hidden';state.setAttribute('role','status');state.setAttribute('aria-live','polite');
 const details=$('audio-details'),passageActions=make('div','audio-passage-actions');
 const transcript=make('button','audio-transcript','transcript');
 transcript.type='button';
 transcript.setAttribute('aria-controls',quote.id);
 transcript.setAttribute('aria-pressed','false');
 transcript.hidden=true;
 player.prepend(state,quote,transcript);
 passageActions.append($('audio-source'),$('audio-ask'));
 details.prepend(passageActions);
 const more=make('details','audio-more'),summary=make('summary','audio-more-label','more');more.append(summary);
 for(const id of ['audio-continue','audio-guide-retry','audio-download','audio-script','audio-close'])more.append($(id));
 details.append(more);put($('audio-close'),M('controls.end'));put($('audio-source'),M('controls.return'));
 const immersive=make('button','audio-immersive-toggle');immersive.type='button';immersive.className='audio-immersive-toggle';immersive.hidden=true;document.body.append(immersive);
 let snapshot=null,output='idle',engaged=false,disposed=false,showTranscript=false,transcriptClip=null;
 function expand(value){
  if(player.dataset.expanded!==String(value)){
   more.open=false;
   if(value&&$('reading-session')?.dataset.expanded==='true')document.dispatchEvent(new Event('reader:audio-expand'));
  }
  player.dataset.expanded=String(value);
  details.hidden=!value;quote.hidden=transcript.hidden=!value||!quote.textContent;
  $('audio-expand').setAttribute('aria-expanded',String(value));collapse.hidden=!value;
  line.hidden=!value||!media.getAttribute('src')||!Number.isFinite(media.duration)||media.duration<=0;
 }
 // The floating tray and the player can both move. Keep the mini player live
 // when the tray needs its space, without invoking the explicit collapse action.
 function fitTools(){
  if(player.hidden||player.dataset.expanded!=='true'||$('reading-session')?.dataset.expanded!=='true')return;
  const box=player.getBoundingClientRect();
  const overlaps=node=>{
   const rect=node?.getBoundingClientRect();
   return rect&&rect.left<box.right&&rect.right>box.left&&rect.top<box.bottom&&rect.bottom>box.top;
  };
  if(!overlaps($('reading-tools-panel'))&&!overlaps($('reading-tools-trigger')))return;
  const active=document.activeElement;
  expand(false);
  if(player.contains(active)&&active.closest?.('[hidden]'))$('audio-expand').focus({preventScroll:true});
 }
 function chatLayout(){
  const chat=$('reader-conversation'),narrow=!!chat?.open&&document.defaultView.innerWidth<1100,header=chat?.querySelector('.library-chat-header');
  const target=narrow&&header?header:document.body;if(immersive.parentElement!==target)target.append(immersive);
 }
 function refreshTitle(){
  if(disposed||!snapshot)return;
  const {active,book,chapterId,formatChapterTitle}=snapshot,chapter=book?.chapters?.find(c=>c.id===chapterId),title=chapter?.title;
  const heading=typeof title==='string'?title:formatChapterTitle?.(book,chapter,getLocale())||title?.zh||title?.en;
  show($('audio-now-title'),active?.mode==='dialogue'?M(active.dialogueSnapshot?.intent==='intro'?'introTitle':active.dialogueSnapshot?.intent==='book'?'bookTitle':'aiTitle'):active?.mode==='preview'?M('previewTitle'):heading||book?.title?.zh||book?.title?.en||M('listen'));
 }
 function refreshTranscript(clip,active){
  const preview=audioQuotePreview(clip);
  const full=showTranscript&&!!preview.trim();
  const clipped=preview.length<clip?.text?.length;
  const lastCodeUnit=preview.charCodeAt(preview.length-1);
  const compact=lastCodeUnit>=0xd800&&lastCodeUnit<=0xdbff?preview.slice(0,-1):preview;
  const key=clip?active.id+':'+snapshot.index:null;
  if(transcriptClip!==key||quote.dataset.fullText!==String(full)){
   transcriptClip=key;
   transcript.setAttribute('aria-pressed',String(full));
   quote.dataset.fullText=String(full);
   if(full)quote.tabIndex=0;else quote.removeAttribute('tabindex');
   quote.scrollTop=0;
  }
  show(quote,full?clip.text:clipped?compact.trimEnd()+'…':compact);
  const language=clip?.language||active?.language||'';
  // For generated reading clips, 'en' selects the original text layer.
  const originalLanguage=language==='en'&&['selection','chapter'].includes(active?.mode)?snapshot.book?.sourceLanguage:null;
  show(quote,originalLanguage==='zh'?'zh-Hans':originalLanguage||language,'lang');
 }
 function refresh(){
  if(disposed||!snapshot)return;
  const {active,flow,loading,busy,voice,layer,error}=snapshot,clip=active?.clips?.[snapshot.index];
  refreshTitle();
  const requested=!!flow?.desired||!!loading?.play;
  const key=snapshot.uncertain&&media.paused?'unknown':error&&media.paused?'failed':output==='waiting'&&!media.paused?'buffering':output==='playing'&&!media.paused?'playing':requested?'preparing':media.getAttribute('src')?'paused':'resume';
  show(state,M('controls.'+key));show($('audio-now-meta'),M('controls.identity',{layer,voice,state:M('controls.'+key)}));
  refreshTranscript(clip,active);
  player.dataset.output=key;
  // A silent restore must not introduce a playback command in immersion.
  immersive.hidden=player.hidden||!engaged;
  const pauses=$('audio-toggle').textContent==='Ⅱ';
  immersive.textContent=$('audio-toggle').textContent;show(immersive,M(pauses?'pause':'play'),'aria-label');
  immersive.dataset.recover=String(!pauses&&(!!snapshot.uncertain||!!error&&!media.getAttribute('src')));
  $('audio-previous').disabled=!!busy||snapshot.blocked||snapshot.index<=0;
  $('audio-next').disabled=!!busy||snapshot.blocked||!active||snapshot.index>=active.clips.length-1;
  expand(player.dataset.expanded==='true');
  chatLayout();
 }
 on(transcript,'click',()=>{showTranscript=!showTranscript;refresh();});
 on(collapse,'click',()=>{expand(false);$('audio-expand').focus({preventScroll:true});});
 on(immersive,'click',()=>{if(immersive.dataset.recover==='true'){$('reader-exit-fullscreen')?.click();expand(true);}else toggle();});
 // Source navigation is handled by the controller's own navigation ticket.
 $('audio-source').onclick=source;
 for(const event of ['playing','waiting','stalled','pause','ended','error','play'])on(media,event,()=>{
  if(event==='play')engaged=true;
  output=event==='playing'?'playing':['waiting','stalled'].includes(event)?'waiting':'idle';refresh();
 });
 for(const event of ['loadedmetadata','durationchange'])on(media,event,()=>{updateClock();refresh();});
 on(document,'reader:tools-open',fitTools);on(document.defaultView,'resize',fitTools);
 on(document,'reader:chat-layout',chatLayout);on(document.defaultView,'resize',chatLayout);
 expand(false);
 return {update(value){snapshot=value;if(value.flow?.desired||value.loading?.play)engaged=true;refresh();},expand,refreshTitle,reset(){engaged=false;output='idle';showTranscript=false;transcriptClip=null;expand(false);immersive.hidden=true;},dispose(){disposed=true;for(const off of removers)off();immersive.remove();}};
}

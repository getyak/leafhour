import {mountAudioControls} from './reader-audio-controls.mjs';
import {createBookAudioPlayback,bookAudioInput,bookAudioResumeInput,validateBookAudioClips} from './book-audio-playback.mjs';
import {audioVoiceUi,sourceNarrationPreferenceKey,sourceNarrationVoiceName,sourceNarrationVoices} from './reader-audio-metadata.mjs';
import {getUiLocale,getUiLinkLocale,t,uiReady,onUiLocaleChange,createUiLabels} from './ui-locale.mjs';
import {readerLoginUrl} from './reader-return.mjs';
import {createPlaybackState,createReadyClipBuffer} from './audio-state.mjs';
import {audioFailureCode} from './audio-errors.mjs';
import {trackActionFocus} from './action-focus.mjs';
import {guideRequest,sceneQuestion,sceneSourceIds,createGuideRunner,originalAudioExcerpt} from './listening-guide-state.mjs';
import {inspectReadingPosition,passageLayerText,readingContextForOffset,sha256Hex} from './reading-locator.mjs';
import {sentenceSlices} from './live-speech.mjs';

const mounts=new WeakMap();
export function mountReaderAudio({document=globalThis.document,window=document.defaultView,readerFetch,readerStorageKey,readerSession,metadata,importInput,openImport=()=>importInput.click(),validScope=()=>true,localStorage=globalThis.localStorage,navigator=globalThis.navigator,ResizeObserver=globalThis.ResizeObserver,location=globalThis.location,URL=globalThis.URL,crypto=globalThis.crypto,setTimeout=globalThis.setTimeout,clearTimeout=globalThis.clearTimeout}={}){
 const prior=mounts.get(document);if(prior)return prior;
 let disposed=false,pageHide=()=>{},lastPageHide=null;const cleanup=[];
 const dispose=()=>{if(disposed)return;disposed=true;for(const release of cleanup.splice(0).reverse())try{release();}catch{}if(mounts.get(document)===handle)mounts.delete(document);};
 const assertScope=()=>{if(disposed||!validScope())throw Error('Disposed audio owner');};
 const listen=(target,event,callback,options)=>{target.addEventListener(event,callback,options);cleanup.push(()=>target.removeEventListener(event,callback,options));};
 const handle={ready:null,dispatch:(action,intent)=>{if(action==='pagehide')return pageHide(intent);return handle.ready.then(owner=>{assertScope();return owner.dispatch(action,intent);});},dispose};
 mounts.set(document,handle);
 handle.ready=(async()=>{await uiReady;assertScope();

// Only fixed UI leaves/attributes are retained. Parameters are captured by the
// business callback; locale publication never reads reader, media, tasks or prefs.
 let sceneGeneration=0,controls=null,presentationError=null,uncertain=null,retainedVoice=null,entryIntent=null,narration=null,bookAudio=null,citationPlaybackSource=null,explicitLegacyVoice=false,audioNavigation=0,markGeneration=0,loadingClip=null,playbackCommand=0,showClipTimeRemaining=false;
const cancelledSessions=new Set();
function invalidateScene(){sceneGeneration++;}
const M=(key,params={})=>Object.freeze({id:'audio.'+key,params:Object.freeze({...params})});
const format=message=>message?.id
 ?t(message.id,Object.fromEntries(Object.entries(message.params).map(([key,value])=>[key,format(value)])))
 :String(message??'');
const ownedLabels=createUiLabels((id,params)=>format({id,params}));
function put(target,message,attribute){
 if(disposed||!validScope()||!target)return;
 if(message?.id){if(attribute)ownedLabels.attr(target,attribute,message.id,message.params);else ownedLabels.text(target,message.id,message.params);}
 else{ownedLabels.forget(target,attribute||'text');if(attribute)target.setAttribute(attribute,format(message));else target.textContent=format(message);}
}
function pruneLabels(){ownedLabels.prune();}
function uiError(key){return Object.assign(Error(key),{ui:M(key)});}
const $=id=>document.getElementById(id),reader=()=>window.marginaliaReader;
const node=(tag,cls,text)=>{const n=document.createElement(tag);if(cls)n.className=cls;if(text!==undefined){const leaf=document.createTextNode('');n.append(leaf);put(leaf,text);}return n;};
const button=(text,fn,cls='audio-secondary')=>{const b=node('button',cls,text);b.type='button';b.addEventListener('click',()=>{if(!disposed)fn();});return b;};
const playback=createPlaybackState(),media=document.createElement('audio');media.id='reader-audio-media';media.preload='metadata';document.body.append(media);cleanup.push(()=>media.remove());
const readyClipBuffer=createReadyClipBuffer();cleanup.push(()=>readyClipBuffer.clear());
const dialog=node('dialog','audio-dialog');dialog.id='audio-dialog';dialog.setAttribute('aria-labelledby','audio-dialog-title');dialog.innerHTML='<header class="audio-dialog-header"><h2 id="audio-dialog-title"></h2><button type="button" aria-label="Close listening panel">Close</button></header><div class="audio-dialog-body"></div>';document.body.append(dialog);cleanup.push(()=>dialog.remove());const body=dialog.lastElementChild;dialog.querySelector('button').onclick=()=>dialog.close();listen(dialog,'close',()=>panelRevision++);
const player=node('section','audio-player');player.id='audio-player';player.hidden=true;put(player,M('player'),'aria-label');player.innerHTML='<div class="audio-player-main"><button class="audio-play" id="audio-toggle" aria-label="Play">▶</button><button class="audio-playing-label" id="audio-expand" aria-expanded="false" aria-controls="audio-details"><strong id="audio-now-title">Listen to this passage</strong><small id="audio-now-meta"></small></button><button class="audio-player-icon audio-previous" id="audio-previous" aria-label="Previous clip">‹</button><button class="audio-player-icon audio-next" id="audio-next" aria-label="Next clip">›</button><button class="audio-player-icon" id="audio-close" aria-label="Stop and close audio">×</button></div><div class="audio-player-line"><input id="audio-seek" type="range" value="0" min="0" max="100" step="0.1" aria-label="Clip progress"><button type="button" class="audio-clock" id="audio-clock"></button></div><div class="audio-player-details" id="audio-details" hidden><button id="audio-sound-settings">Voice</button><select id="audio-speed" aria-label="Playback speed"><option value="0.75">0.75×</option><option value="1">1×</option><option value="1.25">1.25×</option><option value="1.5">1.5×</option></select><button id="audio-continue" hidden>Prepare next part</button><button id="audio-source">View source</button><button id="audio-ask">Ask about this</button><button id="audio-guide-retry" hidden>Reload</button><button id="audio-download">Download clip</button><button id="audio-script" hidden>View script</button><button id="audio-return-follow" class="audio-follow" hidden>Return to spoken passage</button></div><p id="audio-player-status" class="audio-player-status" role="status" aria-live="polite"></p>';document.body.append(player);cleanup.push(()=>player.remove());
put(dialog.querySelector('button'),M('close'));
put(dialog.querySelector('button'),M('closePanel'),'aria-label');
for(const [id,key,attr] of [
 ['audio-toggle','play','aria-label'],['audio-previous','previous','aria-label'],['audio-next','next','aria-label'],['audio-close','stop','aria-label'],['audio-seek','seek','aria-label'],['audio-speed','speed','aria-label'],
 ['audio-now-title','listen'],['audio-clock','clipTimeToggle','title'],['audio-sound-settings','sound'],['audio-continue','continue'],['audio-source','source'],['audio-ask','ask'],['audio-guide-retry','retry'],['audio-download','download'],['audio-script','script'],['audio-return-follow','followReturn'],
]) {const target=$(id);target?.removeAttribute('data-ui');target?.removeAttribute('lang');put(target,M(key),attr);}

for(const option of $('audio-speed').options)put(option,M('speedValue',{speed:option.value}));
for(const id of ['show-audio','listen-from-here','settings-listening-records','export-listening','import-listening']){$(id)?.removeAttribute('data-ui');$(id)?.removeAttribute('lang');}
const unsubscribeLabels=onUiLocaleChange(()=>{ownedLabels.refresh({pruneDetached:true});controls?.refreshTitle();});cleanup.push(()=>{unsubscribeLabels();ownedLabels.clear();});
let metadataError=false,capabilities=null,prefs={narrator:'Sulafat',guide:'Charon',questioner:'Puck',speed:1,follow:true},sourceVoice=null,active=null,index=0,blobUrl=null,epoch=0,pollTimer=null,panelRevision=0,started=false,lastPosition=0,preparedInput=null,currentDialogue=null,currentGuideCandidate=null,busy=false,autoScrollUntil=0,waitingPlay=null;
const sourceVoiceKey=sourceNarrationPreferenceKey(readerSession?.user?.id);
const voiceUi=(voice,field='label')=>sourceNarrationVoiceName(voice?.id)?field==='label'?sourceNarrationVoiceName(voice.id):M('narrateHint'):audioVoiceUi(voice,field);
const guideRequestKey=readerStorageKey('leafhour-guide-request-v1');
const guideResumeKey=readerStorageKey('leafhour-guide-job-v1');
const resumeKey=readerStorageKey('marginalia-audio-position-v1'),prefsKey=readerStorageKey('marginalia-audio-preferences-v1');
async function api(action,data,intent=entryIntent){const check=()=>{assertScope();if(intent&&!intent.valid())throw Error('Stale audio action');};check();const response=await readerFetch('/api/audio/'+action,data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});check();let result;try{result=await response.json();}catch{throw Error('Audio service unavailable');}check();if(!response.ok)throw Object.assign(Error(result.error||'Audio request failed'),{status:response.status,...(audioFailureCode(response.status,result.code)?{code:result.code}:{})});return result;}
// This fetch closure is permanently bound to this document's original owner/book.
// Cancellation must survive UI disposal; it never adopts the next reader scope.
function cancelOwnedSession(session){
 if(session?.mode==='book-edition'||session?.status!=='generating'||!session.id||cancelledSessions.has(session.id))return;
 cancelledSessions.add(session.id);void readerFetch('/api/audio/sessions/'+encodeURIComponent(session.id)+'/cancel',{method:'POST',headers:{'Content-Type':'application/json'},body:'{}',keepalive:true}).catch(()=>{});
}
function cancelOwnedRequest(flow){
 const key=flow?.request?.idempotencyKey;if(!key||cancelledSessions.has('request:'+key))return;
 cancelledSessions.add('request:'+key);void readerFetch('/api/audio/requests/'+encodeURIComponent(key)+'/cancel',{method:'POST',headers:{'Content-Type':'application/json'},body:'{}',keepalive:true}).catch(()=>{});
}
function interruptNarration(flow){
 if(disposed||!validScope()||narration!==flow)return;
 cancelOwnedRequest(flow);flow.failed='prepare';flow.desired=false;transport();playerStatus(M('interrupted'));
}
function panel(title){if(disposed||!validScope())return panelRevision;const displaced=body.contains(document.activeElement);panelRevision++;put($('audio-dialog-title'),title);body.replaceChildren();pruneLabels();if(!dialog.open)dialog.showModal();else if(displaced)dialog.querySelector('button').focus({preventScroll:true});return panelRevision;}
function status(text,error=false,target=body){if(disposed||!validScope())return;let p=target.querySelector('.audio-status');if(!p){p=node('p','audio-status');p.setAttribute('role','status');p.setAttribute('aria-live','polite');target.append(p);}put(p,text);p.setAttribute('role',error?'alert':'status');p.classList.toggle('is-error',error);}
function playerStatus(text){presentationError=['failure','mediaError','deviceError','failed','interrupted'].some(key=>text?.id==='audio.'+key)?text:null;if(controls)syncView();put($('audio-player-status'),text);}
function showPlayer(){if(disposed||!validScope())return;player.hidden=false;document.body.classList.add('has-audio');updateClock();if(controls)syncView();}
function updatePlayerClearance(){document.body.style.setProperty('--audio-player-clearance',player.hidden?'0px':Math.ceil(window.innerHeight-player.getBoundingClientRect().top+12)+'px');}
const observer=new ResizeObserver(updatePlayerClearance);cleanup.push(()=>observer.disconnect());observer.observe(player);listen(window,'resize',updatePlayerClearance);
function clearMark(){document.querySelectorAll('.is-speaking').forEach(n=>{n.classList.remove('is-speaking');n.removeAttribute('aria-current');});}
function paintSpeakingPassage(id){const passage=document.getElementById(id);passage?.classList.add('is-speaking');passage?.setAttribute('aria-current','true');}
async function mark(){
 const generation=++markGeneration;clearMark();if(active?.mode==='dialogue')return;
 const id=active?.clips[index]?.passageId;if(!id)return;
 const p=document.getElementById(id);
 if(playback.following&&prefs.follow){const bounds=p?.getBoundingClientRect();if(!p||(document.body.dataset.paginated==='true'?reader()?.isPassageVisible(id)===false:bounds.top<110||bounds.bottom>window.innerHeight-190)){autoScrollUntil=Date.now()+700;const owned=!!bookAudio;if(owned)audioNavigation++;try{await reader()?.goToPassage(id,{validate:()=>!disposed&&generation===markGeneration&&active?.clips[index]?.passageId===id});}finally{if(owned)audioNavigation--;}}}
 if(disposed||!validScope()||generation!==markGeneration||active?.clips[index]?.passageId!==id)return;
 paintSpeakingPassage(id);
}
function label(){const clip=active?.clips[index];$('audio-script').hidden=active?.mode!=='dialogue';$('audio-continue').hidden=!!narration||!nextNarrationInput();$('audio-source').hidden=!clip?.passageId;$('audio-source').disabled=!clip?.passageId;$('audio-ask').hidden=$('audio-ask').disabled=!sceneSourceIds({book:reader()?.getBook(),clip}).length;$('audio-download').disabled=clip?.status!=='ready';$('audio-previous').disabled=index===0;$('audio-next').disabled=!active||index>=active.clips.length-1;for(const button of $('audio-details').querySelectorAll('.audio-mobile-step'))button.disabled=button.dataset.direction==='previous'?index===0:!active||index>=active.clips.length-1;if(controls)syncView();}

let lastCloudListening=0;
function syncListeningSentence(){
 if(!active||!readerSession?.user||active.mode!=='book-edition')return;
 const now=Date.now();if(now-lastCloudListening<3000&&!media.paused&&!media.ended)return;
 const clip=active.clips?.[index];if(!clip?.passageId)return;
 const book=reader()?.getBook(),passage=book?.sections.flatMap(section=>section.paragraphs).find(row=>row.id===clip.passageId);if(!passage)return;
 const layer=active.variant==='original'?'original':active.variant,target=layer==='original'?null:(active.targetLanguage||'zh');
 const canonical=passageLayerText(passage,layer,target||'zh');if(canonical===null)return;
 let offset=Math.max(0,Math.min(canonical.length,Number.isFinite(clip.start)?clip.start:0));
 if(typeof clip.text==='string'&&clip.text.length&&Number.isFinite(media.currentTime)&&Number.isFinite(media.duration)&&media.duration>0){
  const within=Math.max(0,Math.min(clip.text.length,Math.round(clip.text.length*Math.min(1,media.currentTime/media.duration))));
  const locale=layer==='original'?(book.sourceLanguage||'und'):(target||'zh');
  const slices=sentenceSlices(clip.text,locale);
  const slice=slices.find(row=>within>=row.start&&within<row.end)||slices.at(-1);
  offset=(Number.isFinite(clip.start)?clip.start:0)+(slice?slice.start:0);
 }
 offset=Math.max(0,Math.min(canonical.length,Number.isFinite(offset)?offset:0));
 lastCloudListening=now;
 try{reader()?.saveListeningPosition?.({passageId:clip.passageId,layer,targetLanguage:target,layerOffset:offset});}catch{}
}
function remember(){if(!active||!media.getAttribute('src')||media.readyState===0)return;if(active.mode==='book-edition'){const saved=bookAudio?.checkpoint(index,media.currentTime,prefs.speed);if(saved)try{localStorage.setItem(resumeKey,JSON.stringify({...saved,kind:'book-edition',sessionId:'edition:'+saved.editionId,ownerId:readerSession?.user?.id||null,bookId:reader().getBook().bookId,contentVersion:active.contentVersion}));}catch{}syncListeningSentence();return;}const position={sessionId:active.id,clipIndex:index,seconds:Number.isFinite(media.currentTime)?media.currentTime:0};try{localStorage.setItem(resumeKey,JSON.stringify(position));}catch{}if(Date.now()-lastPosition>3000){lastPosition=Date.now();api('position',position).catch(()=>{});}}
async function stop(cancel=true){if(active&&validScope())remember();controls?.reset();presentationError=null;playbackCommand++;readyClipBuffer.clear();bookAudio?.dispose();bookAudio=null;citationPlaybackSource=null;const previous=active;if(!active||active.status==='generating')cancelOwnedRequest(narration);epoch++;markGeneration++;narration=null;playback.stop();clearTimeout(pollTimer);showClipTimeRemaining=false;resetMedia();loadingClip=null;waitingPlay=null;active=null;clearMark();player.hidden=true;document.body.classList.remove('has-audio');if(cancel){guideRunner.cancel().catch(()=>{});try{localStorage.removeItem(guideResumeKey);localStorage.removeItem(guideRequestKey);}catch{}cancelOwnedSession(previous);}}
function resetMedia(){media.onended=null;media.onloadedmetadata=null;media.pause();media.removeAttribute('src');media.load();if(blobUrl)URL.revokeObjectURL(blobUrl);blobUrl=null;updateClock();}
function readyClipKey(clip){return `${epoch}:${active.id}:${clip.id}:${clip.sha256||''}`;}
function warmReadyClip(){
 if(disposed||!validScope()||!active||active.mode==='book-edition'||media.paused||narration?.desired===false)return;
 const clip=active.clips[index+1];
 if(clip?.status!=='ready'||!/^[a-f0-9]{64}$/.test(clip.sha256||''))return;
 readyClipBuffer.warm(readyClipKey(clip),clip.bytes,async signal=>{
  const response=await readerFetch('/api/audio/clips/'+clip.id,{signal});
  if(!response.ok||!validScope()||disposed||signal.aborted)return null;
  const declared=response.headers?.get('content-length');
  if(declared!=null&&Number(declared)!==clip.bytes){await response.body?.cancel();return null;}
  const blob=await response.blob();
  if(blob.size!==clip.bytes||blob.type!==clip.mimeType||signal.aborted)return null;
  const digest=await crypto.subtle.digest('SHA-256',await blob.arrayBuffer());
  const hash=Array.from(new Uint8Array(digest),byte=>byte.toString(16).padStart(2,'0')).join('');
  return hash===clip.sha256?blob:null;
 });
}
function pendingMessage(){return active?.status==='queued'?M('queued'):active?.status==='generating'?M('pending'):active?.status==='failed'?M('failed'):M('interrupted');}
async function loadClip(next,play=true,seconds=0){
 const clip=active?.clips[next];if(!clip)return;
 if(controls&&unknownBlocked()&&(active.mode!=='book-edition'||clip.status!=='ready')){playerStatus(M('controls.unknown'));return;}
 invalidateScene();resetMedia();index=next;label();
 const ticket=playback.begin({owner:readerSession?.user?.id||'legacy-local',book:reader().getBook().bookId,session:active.id,clip:index});ticket.play=!!play;ticket.command=playbackCommand;if(!prefs.follow)playback.setFollowing(false);if(typeof narration?.following==='boolean'){playback.setFollowing(narration.following&&prefs.follow);narration.following=null;}if(clip.status!=='ready'){waitingPlay={play,seconds};clearMark();transport();playerStatus(pendingMessage());return;}waitingPlay=null;loadingClip=ticket;transport();playerStatus(M('loading'));
 try{let blob;if(active.mode==='book-edition')blob=await bookAudio.getBlob(clip);else{const prepared=readyClipBuffer.take(readyClipKey(clip));blob=prepared?await prepared:null;if(!validScope()||!playback.accept(ticket))return;if(!blob){const response=await readerFetch('/api/audio/clips/'+clip.id);if(!validScope())return;if(!response.ok)throw Error('Audio unavailable');blob=await response.blob();}}if(!validScope()||!playback.accept(ticket))return;if(blobUrl)URL.revokeObjectURL(blobUrl);blobUrl=URL.createObjectURL(blob);media.src=blobUrl;media.playbackRate=prefs.speed;media.onloadedmetadata=()=>{if(playback.accept(ticket)){if(seconds>0&&Number.isFinite(media.duration))media.currentTime=Math.min(seconds,media.duration);updateClock();}};
  media.onended=()=>{
   if(!playback.accept(ticket)||!active)return;
   const standard=active.mode==='book-edition',nextClip=active.clips[index+1];
   if(standard&&!narration?.desired)return;
   if(standard&&unknownBlocked()&&nextClip?.status!=='ready'){
    remember();narration.desired=false;index++;resetMedia();transport();playerStatus(M('controls.unknown'));return;
   }
   if(nextClip)loadClip(index+1,true);
   else if(standard&&['generating','queued','interrupted'].includes(active.status)){waitingPlay={play:active.status!=='interrupted',seconds:0};index=active.clips.length;resetMedia();if(active.status==='interrupted')narration.desired=false;transport();playerStatus(active.status==='interrupted'?M('failure'):pendingMessage());}
   else if(narration?.continuous&&narration.next&&narration.desired){const next={...narration.input,from:narration.next};void playReading(next,null,playback.following,narration.identity);}
   else{if(narration)narration.desired=false;playerStatus(M('finished'));put($('audio-toggle'),'▶');put($('audio-toggle'),M('replay'),'aria-label');clearMark();}
  };
  await mark();if(!validScope()||!playback.accept(ticket))return;
  if(ticket.play&&ticket.command===playbackCommand&&(narration?.desired??true)){
   try{await media.play();updateBookBuffer();playerStatus(active?.mode==='book-edition'&&unknownBlocked()?M('nextPreparationFailed'):'');}
   catch{if(narration)narration.desired=false;transport();playerStatus(M('deviceError'));}
  }else playerStatus(M('restored'));
 }catch(error){if(playback.accept(ticket)){if(narration)narration.desired=false;playerStatus(error.ui||M('failure'));}}
 finally{if(loadingClip===ticket){loadingClip=null;transport();}}
}
function updateBookBuffer(){bookAudio?.update(index,media.currentTime,media.getAttribute('src')&&Number.isFinite(media.duration)?media.duration:undefined,prefs.speed);}
function pauseReading(){playbackCommand++;if(loadingClip)loadingClip.play=false;readyClipBuffer.clear();if(narration)narration.desired=false;if(waitingPlay)waitingPlay.play=false;bookAudio?.pause();media.pause();transport();}
function clipTime(seconds){
 const whole=Math.floor(seconds);
 return Math.floor(whole/60)+':'+String(whole%60).padStart(2,'0');
}
function updateClock(){
 const duration=media.duration,known=!!media.getAttribute('src')&&Number.isFinite(duration)&&duration>0;
 const line=$('audio-player-line'),clock=$('audio-clock'),seek=$('audio-seek');
 if(line)line.hidden=!known||player.dataset.expanded!=='true';
 clock.disabled=seek.disabled=!known;
 if(!known){put(clock,'');put(seek,'','aria-valuetext');seek.value='0';return;}
 const current=Math.max(0,Math.min(duration,Number.isFinite(media.currentTime)?media.currentTime:0));
 const rate=media.playbackRate,speed=rate>0&&Number.isFinite(rate)?rate:1;
 const position={current:clipTime(current),total:clipTime(duration)};
 const remaining=clipTime(Math.ceil((duration-current)/speed));
 put(clock,showClipTimeRemaining?M('clipTimeRemaining',{remaining}):M('clipTimePosition',position));
 put(seek,M('clock',position),'aria-valuetext');
 seek.value=String(current/duration*100);
}
listen($('audio-clock'),'click',()=>{
 if($('audio-clock').disabled)return;
 showClipTimeRemaining=!showClipTimeRemaining;updateClock();
});
listen(media,'play',()=>{warmReadyClip();put($('audio-toggle'),'Ⅱ');put($('audio-toggle'),M('pause'),'aria-label');});listen(media,'pause',()=>{put($('audio-toggle'),'▶');put($('audio-toggle'),M('play'),'aria-label');});listen(media,'timeupdate',()=>{updateClock();remember();updateBookBuffer();});listen(media,'error',()=>{if(active)playerStatus(M('mediaError'));});
async function poll(sessionId,version){
 try{const updated=await api('sessions/'+sessionId);if(version!==epoch||active?.id!==sessionId)return;active=updated;label();warmReadyClip();if(!media.getAttribute('src')&&active.clips[index]?.status==='ready')await loadClip(index,narration?.desired??waitingPlay?.play??true,waitingPlay?.seconds||0);if(active.status==='failed'){playerStatus(M('failed'));return;}if(active.status==='generating')pollTimer=setTimeout(()=>poll(sessionId,version),750);else if(!media.getAttribute('src'))playerStatus(pendingMessage());}catch(error){if(version===epoch)playerStatus(error.ui||M('failure'));}
}
async function start(input){
 if(busy)return;if(controls&&unknownBlocked())return showUncertain();busy=true;const revision=panelRevision;dialog.setAttribute('aria-busy','true');const availableControls=[...body.querySelectorAll('button,select,input,textarea')].filter(control=>!control.disabled);for(const control of availableControls)control.disabled=true;
 try{const voice=(input.mode===undefined||input.mode==='selection')&&Array.isArray(input.parts)?sourceNarrationVoice(input):input.voice||prefs.narrator;await stop();const version=epoch;status(M('preparing'));const result=await api('sessions',{...input,voice,idempotencyKey:crypto.randomUUID()});if(version!==epoch)return;active=result;index=0;showPlayer();label();if(revision===panelRevision)dialog.close();playerStatus(M('background'));await poll(active.id,version);}catch(error){if(dialog.open&&revision===panelRevision)status(error.ui||M('failure'),true);else{showPlayer();playerStatus(error.ui||M('failure'));}}finally{busy=false;if(!disposed){dialog.setAttribute('aria-busy','false');for(const control of availableControls)if(control.isConnected)control.disabled=false;}}
}
// The edition API authorizes bounded lookahead across chapters. Legacy explicit
// selections and voices keep their existing source-scoped session contract.
async function playReading(input,intent=entryIntent,following,identity=null){
 if(controls&&unknownBlocked())return showUncertain();
 let voice;try{voice=identity?.voice||sourceNarrationVoice(input);}catch(error){await showVoices();status(error.ui||M('failure'),true);return;}
 const standard=identity?identity.standard:!!(input.batch&&capabilities?.bookAudio?.available&&!explicitLegacyVoice&&!sourceVoice&&(!readerSession||readerSession.user));identity=identity||{voice,standard};
 if(standard)return playBookReading(input,intent,following);
 if(!capabilities?.speechAvailable||readerSession&&!readerSession.user)return prepare(input,intent);
 const stopping=stop(),version=epoch;await stopping;if(version!==epoch)return;
 const flow={input,identity,continuous:!!input.batch,next:null,desired:true,following,failed:null,retrying:false};narration=flow;
 const current=()=>!disposed&&validScope()&&version===epoch&&narration===flow&&(!intent||intent.valid());
 showPlayer();playerStatus(M('preparing'));transport();
 try{
  const prepared=await api(input.batch?'prepare/narration':'prepare',input,intent);if(!current()){interruptNarration(flow);return;}
  flow.next=prepared.continuation||null;
  const request={...(prepared.input||input),voice,idempotencyKey:crypto.randomUUID()};flow.request=request;
  flow.retry=async()=>{
   if(!current()||flow.retrying)return;flow.retrying=true;flow.failed=null;
   try{
    const response=await readerFetch('/api/audio/sessions',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(request)});
    const session=await response.json();
    if(!response.ok)throw Object.assign(Error('Audio request failed'),{status:response.status,code:audioFailureCode(response.status,session.code)});
    if(!current()){cancelOwnedSession(session);interruptNarration(flow);return;}
    if(session.status==='cancelled'){interruptNarration(flow);return;}
    active=session;index=0;label();transport();await poll(session.id,version);
   }catch(error){if(current()){flow.failed='create';flow.desired=false;if(!error.status)uncertain={reconcile:()=>api('sessions',request,null)};transport();playerStatus(M(uncertain?'controls.unknown':'failure'));}else interruptNarration(flow);}
   finally{flow.retrying=false;}
  };
  await flow.retry();
 }catch(error){if(current()){
  flow.failed='prepare';flow.desired=false;transport();playerStatus(error.ui||M('failure'));
  if(audioFailureCode(error.status,error.code)){panel(M('listen'));status(M('failure'),true);body.append(button(M('fallback'),()=>{dialog.close();return playReading({...input,language:'en',targetLanguage:undefined,...(input.batch?{from:{...input.from,start:0}}:{parts:input.parts?.map(p=>({passageId:p.passageId,language:'en'}))})},null);}));}
 }else interruptNarration(flow);}
}

async function playBookReading(input,intent=entryIntent,following,restored=null){
 const stopping=stop(),version=epoch;await stopping;if(version!==epoch)return;
 index=0;const frozen=bookAudioInput(input,reader().getBook()),flow={input,edition:true,desired:!restored,following,failed:null,resumeSeconds:restored?.seconds||0};narration=flow;
 const current=()=>!disposed&&validScope()&&version===epoch&&narration===flow;
 showPlayer();playerStatus(M('preparing'));transport();
 const queue=createBookAudioPlayback({bookId:reader().getBook().bookId,input:frozen,fetch:readerFetch,current,mayPrepare:()=>flow.desired,uuid:()=>crypto.randomUUID(),setTimer:setTimeout,clearTimer:clearTimeout,
  validate:(job,valid,requested)=>validateBookAudioClips(job,{book:()=>reader().getBook(),input:requested||frozen,ensurePassages:ids=>reader().ensurePassages?.(ids),current:valid}),
  onUpdate:value=>{if(!current())return;active=value;label();if(flow.desired&&!media.getAttribute('src')&&!loadingClip){if(active.clips[index]?.status==='ready'){const seconds=flow.resumeSeconds;flow.resumeSeconds=0;void loadClip(index,true,seconds);}else{transport();playerStatus(pendingMessage());}}},
  onError:error=>{
   if(!current())return;
   if(!uncertain?.checking&&(error.code==='provider_unknown'||error.reconcile&&!error.status&&!error.code))uncertain={reconcile:queue.nextUncertain()||error.reconcile,next:queue.nextUncertain};
   flow.failed='edition';if(!media.getAttribute('src')&&active?.clips[index]?.status!=='ready')flow.desired=false;transport();playerStatus(media.getAttribute('src')&&active?.clips[index]?.status==='ready'?M('nextPreparationFailed'):error.ui||M(uncertain?'controls.unknown':'failure'));if(audioFailureCode(error.status,error.code)){panel(M('listen'));status(M('failure'),true);body.append(button(M('fallback'),()=>{dialog.close();return playReading({...input,language:'en',from:{...input.from,start:0}},null);}));}
  },
 });bookAudio=queue;
 flow.retry=async()=>{
  if(!current())return;
  const pending=loadingClip,command=playbackCommand;
  flow.desired=true;flow.failed=null;transport();
  if(await queue.resume()!==true||!current()||!flow.desired||command!==playbackCommand)return;
  // Pause disarms the load. Only the accepted resume may rearm that same clip.
  if(pending){
   if(!playback.accept(pending))return;
   if(loadingClip===pending){
    pending.command=command;pending.play=true;transport();return;
   }
   // The blob may already have been attached while cancellation was settling.
   if(media.getAttribute('src')&&media.paused)return playAttachedClip();
  }
  if(active?.clips[index]?.status==='ready'&&!media.getAttribute('src')&&!loadingClip)await loadClip(index,true);
 };
 if(intent&&!intent.valid()){queue.dispose();flow.desired=false;flow.failed='edition';transport();return;}
 if(restored){try{await queue.restore(restored);if(current()){waitingPlay={play:false,seconds:restored.seconds};playerStatus(M('resume'));transport();}}catch(error){if(current()){flow.failed='edition';playerStatus(error.ui||M('failure'));}}}else await queue.start();
}
function estimateLine(estimate){return M('estimate',{time:M(estimate.seconds<60?'seconds':'minutes',{count:estimate.seconds<60?estimate.seconds:Math.ceil(estimate.seconds/60)}),cost:estimate.usdRange?M('usd',{low:estimate.usdRange.low.toFixed(4),high:estimate.usdRange.high.toFixed(4)}):M('usage')});}
function selectionInput(mode='selection'){const book=reader().getBook(),state=reader().getState();if(mode==='chapter')return {mode,chapterId:state.chapterId,contentVersion:book.contentVersion,language:state.mode==='en'?'en':'zh',variant:state.variant};const owner=reader(),selection=owner.getNarrationSelection?owner.getNarrationSelection():owner.getAudioSelection?.()||owner.getExcerpt();if(!selection?.parts?.length)throw uiError('selectText');return {contentVersion:book.contentVersion,chapterId:selection.chapterId,language:selection.parts[0].language,variant:selection.parts[0].variant||state.variant,...(selection.targetLanguage?{targetLanguage:selection.targetLanguage}:{}),parts:selection.parts};}
function unavailable(){if(!capabilities?.local&&!capabilities?.supported){status(M('unavailable'));return true;}if(readerSession&&!readerSession.user){status(M('loginNotice'));body.append(button(M('login'),()=>location.assign(readerLoginUrl({bookId:reader().getBook().bookId,passageId:reader().getSelectedId()||reader().getAnchor()?.passageId,ui:getUiLinkLocale()}))));return true;}return false;}
function narrationPreview(clips){const groups=[];for(const clip of clips){const prior=groups.at(-1);if(prior?.passageId===clip.passageId&&prior.end===clip.start&&prior.language===clip.language){prior.text+=clip.text;prior.end=clip.end;}else groups.push({...clip});}return groups.map(c=>c.text).join('\n\n');}
async function prepare(input,intent=entryIntent){const revision=panel(M('listen'));preparedInput=input;body.append(node('p','audio-kicker',input.language==='en'?M('narrationOriginal'):M('translation',{variant:input.variant==='literal'?M('literalName'):M('interpretiveName')})));if(unavailable())return;status(M('checking'));try{const result=await api(input.batch?'prepare/narration':'prepare',input,intent);if(revision!==panelRevision||intent&&!intent.valid())return;body.replaceChildren(node('p','audio-kicker',input.language==='en'?M('narrationOriginal'):M('translation',{variant:input.variant==='literal'?M('literalName'):M('interpretiveName')})));pruneLabels();body.append(node('blockquote','audio-preview',narrationPreview(result.clips)));body.append(node('p','audio-intro',M('clipEstimate',{estimate:estimateLine(result.estimate),count:result.clips.length})));if(result.estimate.usdRange)body.append(node('p','audio-policy',M('pricePolicy')));const actions=node('div','audio-actions');if(input.batch)body.append(node('p','audio-policy',result.continuation?M('batchContinue'):M('batchEnd')));const go=button(M('start'),()=>start(result.input||input),'audio-primary');go.disabled=!capabilities.speechAvailable;actions.append(go,button(M('changeVoice'),showVoices));body.append(actions,node('p','audio-policy',capabilities.speechAvailable?M('speechPolicy'):M('speechUnavailable')));}catch(error){if(revision===panelRevision&&(!intent||intent.valid())){status(error.ui||M('failure'),true);if(audioFailureCode(error.status,error.code))body.append(button(M('fallback'),()=>prepare({...input,language:'en',targetLanguage:undefined,...(input.batch?{from:{...input.from,start:0}}:{parts:input.parts?.map(p=>({passageId:p.passageId,language:'en'}))})})));}}}
function showChapter(){panel(M('chapter'));body.append(node('p','audio-intro',M('chapterIntro')));body.append(choice(M('guideIntro'),M('guideIntroHint'),()=>showGuide('intro')),choice(M('narrate'),M('narrateHint'),()=>{dialog.close();return playReading(fromCurrentPassage());}),choice(M('explain'),M('explainHint'),()=>showGuide('explain')));const more=node('div','audio-actions');more.append(button(M('records'),showRecords),button(M('book'),()=>showGuide('book')));body.append(more);}
function fromCurrentPassage(snapshot){const book=reader().getBook(),state=snapshot?.state||reader().getState(),chapterId=snapshot?.chapterId||reader().getChapterId(),rows=book.sections.filter(s=>s.chapterId===chapterId).flatMap(s=>s.paragraphs),anchor=snapshot?.from||reader().getAnchor?.()?.passageId;return {batch:true,contentVersion:book.contentVersion,chapterId,language:state.mode==='en'?'en':'zh',variant:state.variant,targetLanguage:state.mode==='en'?undefined:state.translationTarget||state.targetLanguage||book.targetLanguage||book.translationTargetLanguage||book.reading?.targetLanguage,from:{passageId:rows.find(p=>p.id===anchor)?.id||rows[0]?.id,start:0}};}
function nextNarrationInput(){if(!active||!['selection','chapter'].includes(active.mode))return null;const last=active.clips.at(-1),book=reader()?.getBook();if(!last||book?.contentVersion!==active.contentVersion)return null;const rows=book.sections.filter(s=>s.chapterId===active.chapterId).flatMap(s=>s.paragraphs),at=rows.findIndex(p=>p.id===last.passageId),p=rows[at],targetLanguage=active.targetLanguage,pair=targetLanguage?p?.translationsByLanguage?.[targetLanguage]:p?.translations,text=active.language==='en'?p?.original:pair?.[active.variant]?.text;if(typeof text!=='string')return null;const from=last.end<text.length?{passageId:p.id,start:last.end}:rows[at+1]?{passageId:rows[at+1].id,start:0}:null;return from?{batch:true,contentVersion:book.contentVersion,chapterId:active.chapterId,language:active.language,variant:active.variant,targetLanguage,from}:null;}
function choice(title,description,fn){const b=button('',fn,'audio-choice'),text=node('span');text.append(node('strong','',title),node('small','',description));const arrow=node('span','','↗');arrow.setAttribute('aria-hidden','true');b.append(text,arrow);return b;}
let lastGuideJob=null,restoringGuide=false,guideTimer=null;
const guideRunner=createGuideRunner({request:api,setTimer:(fn,ms)=>disposed?null:(guideTimer=setTimeout(fn,ms)),clearTimer:id=>clearTimeout(id),onProgress:job=>{if(disposed||!validScope())return;lastGuideJob=job;currentGuideCandidate=null;$('audio-guide-retry').hidden=true;try{localStorage.setItem(guideResumeKey,job.id);localStorage.removeItem(guideRequestKey);}catch{}const progress=job.progress;playerStatus(job.status==='preparing'?(progress?.stage==='outline'?M('outline',{completed:progress.completedBatches,total:progress.totalBatches}):progress?.stage==='verify'?M('verify'):progress?.stage==='script'?M('scriptProgress'):M('guideProgress')):M('scriptSaved'));},onError:error=>{if(disposed||!validScope())return;if(error.guideStatus)try{localStorage.removeItem(guideResumeKey);localStorage.removeItem(guideRequestKey);}catch{}showPlayer();if(lastGuideJob?.id||!error.guideStatus){$('audio-guide-retry').hidden=false;put($('audio-guide-retry'),error.guideStatus?M('prepareAgain'):M('retry'));$('audio-guide-retry').onclick=()=>error.guideStatus?showGuide(lastGuideJob.scope?.intent||'explain'):guideRunner.retry();}playerStatus(error.ui||M('failure'));if(lastGuideJob?.transcript&&!lastGuideJob.dialogueId){currentGuideCandidate=lastGuideJob;$('audio-script').hidden=false;}if(lastGuideJob?.dialogueId)api('dialogues/'+lastGuideJob.dialogueId).then(d=>{currentDialogue=d;$('audio-script').hidden=false;}).catch(()=>{});},onReady:async job=>{if(disposed||!validScope())return;const version=epoch,s=await api('sessions/'+job.sessionId);if(version!==epoch){await api('sessions/'+s.id+'/cancel',{}).catch(()=>{});return;}active=s;index=0;waitingPlay={play:!restoringGuide,seconds:0};try{localStorage.removeItem(guideResumeKey);localStorage.removeItem(guideRequestKey);localStorage.setItem(resumeKey,JSON.stringify({sessionId:s.id,clipIndex:0,seconds:0}));}catch{}showPlayer();label();await poll(s.id,version);}});
async function showGuide(intent){
 let authorizedInput=null;const revision=panel(intent==='intro'?M('guideIntro'):intent==='book'?M('book'):M('explain'));if(unavailable())return;
 const intro=node('p','audio-intro',intent==='intro'?M('guideIntroPolicy'):intent==='book'?M('bookPolicy'):M('explainPolicy'));body.append(intro);
 const select=node('select');put(select,M('scope'),'aria-label');for(const [value,text]of [['through',M('through')],['chapter',M('wholeSpoiler')]]){const option=node('option','',text);option.value=value;select.append(option);}
 if(intent==='explain'){const field=node('label','audio-setting',M('scope'));field.append(select);body.append(field);}
 const scope=node('p','audio-guide-scope'),receipt=node('p','audio-policy');body.append(scope,receipt);
 const actions=node('div','audio-actions'),go=button(M('startGuide'),async()=>{
  if(go.disabled||guideRunner.active)return;go.disabled=true;select.disabled=true;
  try{const input=authorizedInput;if(!input)throw uiError('checkScope');await stop();lastGuideJob=null;restoringGuide=false;showPlayer();put($('audio-now-title'),intent==='intro'?M('preparingIntro'):intent==='book'?M('preparingBook'):M('preparingGuide'));put($('audio-now-meta'),M('aiStop'));dialog.close();const request={...input,idempotencyKey:crypto.randomUUID(),confirmProcessing:true};try{localStorage.setItem(guideRequestKey,JSON.stringify(request));}catch{}await guideRunner.start(request);}
  catch(error){status(error.ui||M('failure'),true);go.disabled=false;select.disabled=false;}
 },'audio-primary');go.disabled=true;actions.append(go);body.append(actions);
 let selectionRevision=0;
 const preview=async()=>{const version=++selectionRevision;go.disabled=true;put(scope,M('checkingScope'));try{const input=guideRequest(reader(),intent,select.value),result=await api('guides/prepare',input);if(revision!==panelRevision||version!==selectionRevision)return;authorizedInput=input;if(intent==='explain')put(intro,select.value==='chapter'?M('wholePolicy'):M('throughPolicy'));const time=result.estimatedDurationSeconds;put(scope,M('guideScope',{scope:intent==='book'?M('wholeBook'):intent==='explain'&&select.value==='chapter'?M('wholeChapter'):M('selectedScope'),count:result.sourceCount,time:time?time.max<=90?M('rangeSeconds',{range:time.min+(time.min===time.max?'':'–'+time.max)}):M('rangeMinutes',{min:Math.max(1,Math.round(time.min/60)),max:Math.max(1,Math.ceil(time.max/60))}):''}));put(receipt,M('guideReceipt'));go.disabled=result.externalProcessing?.available===false||!capabilities.speechAvailable;if(go.disabled)put(receipt,M('receiptSetup',{receipt:M('guideReceipt'),setup:M('setup')}));}catch(error){if(revision===panelRevision&&version===selectionRevision){put(scope,'');status(error.ui||M('failure'),true);}}};select.onchange=preview;await preview();
}
// Scene reads are explicit actions. Locale commits leave this ticket valid;
// owner/view/playback changes invalidate it even if the same IDs later return.
function captureAudioScene(){
 if(disposed)return null;
 const owner=reader(),book=owner?.getBook(),clip=active?.clips[index];
 if(!book||!clip)return null;
 return {owner,ownerId:readerSession?.user?.id||null,bookId:book.bookId,contentVersion:book.contentVersion,sessionId:active.id,clipId:clip.id,clip,clipIndex:index,epoch,panelRevision,generation:sceneGeneration};
}
function acceptAudioScene(ticket){
 if(!ticket||disposed||ticket.generation!==sceneGeneration||ticket.epoch!==epoch||ticket.panelRevision!==panelRevision||ticket.sessionId!==active?.id||ticket.clipIndex!==index||ticket.clipId!==active?.clips[index]?.id||ticket.ownerId!==(readerSession?.user?.id||null))return false;
 const owner=reader(),book=owner?.getBook();
 return owner===ticket.owner&&book?.bookId===ticket.bookId&&book?.contentVersion===ticket.contentVersion;
}
async function loadedSceneQuestion(ticket){
 if(!acceptAudioScene(ticket))return null;
 const ids=sceneSourceIds({book:ticket.owner.getBook(),clip:ticket.clip});
 await ticket.owner.ensurePassages?.(ids);
 if(!acceptAudioScene(ticket))return null;
 const book=ticket.owner.getBook(),raw=book.sections.flatMap(section=>section.paragraphs).find(passage=>passage.id===ticket.clip.passageId)?.original;
 // Canonical spoken offsets do not address retained Markdown. A book audio
 // question cites its real passage and carries the exact spoken block separately.
 const clip=active?.mode==='book-edition'&&typeof raw==='string'?{...ticket.clip,sourceRefs:[{passageId:ticket.clip.passageId,quote:raw.slice(0,500)}]}:ticket.clip;
 const question=sceneQuestion({book,clip,formatter:(id,params)=>t(id,params)});
 const excerpt=active?.mode==='book-edition'&&active.variant==='original'&&originalAudioExcerpt(book,clip);
 return question&&excerpt?{...question,excerpt}:question;
}
async function askAudioScene(){
 const ticket=captureAudioScene();let question;
 try{question=await loadedSceneQuestion(ticket);}
 catch(error){if(acceptAudioScene(ticket))playerStatus(error.ui||M('failure'));return;}
 if(!acceptAudioScene(ticket)||!question)return;
 pauseReading();remember();controls.expand(false);playerStatus('');
 const focusOnClose=()=>{
  const play=$('audio-toggle');
  if(!acceptAudioScene(ticket)||player.hidden||!play||play.disabled||play.hidden)return false;
  play.focus({preventScroll:true});
  return document.activeElement===play;
 };
 document.dispatchEvent(new CustomEvent('reader:audio-question',{detail:{...question,bookId:ticket.bookId,ownerId:ticket.ownerId,focusOnClose}}));
}
async function showAudioSources(){
 const ticket=captureAudioScene();let question;
 try{question=await loadedSceneQuestion(ticket);}
 catch(error){if(acceptAudioScene(ticket))playerStatus(error.ui||M('failure'));return;}
 if(!acceptAudioScene(ticket)||!question)return;
 try{await ticket.owner.ensurePassages?.(question.passageIds);}
 catch(error){if(acceptAudioScene(ticket)){pauseReading();remember();panel(M('sources'));status(error.ui||M('failure'),true);}return;}
 if(!acceptAudioScene(ticket))return;
 pauseReading();remember();panel(M('sources'));
 const rows=new Map(ticket.owner.getBook().sections.flatMap(s=>s.paragraphs).map(p=>[p.id,p]));
 body.append(node('p','audio-intro',M('sourcesHint')));
 for(const id of question.passageIds){const p=rows.get(id);body.append(choice(p.original.slice(0,180),M('openPassage'),()=>{dialog.close();autoScrollUntil=Date.now()+700;reader().goToPassage(id);}));}
}
async function makeDialogue(){const revision=panel(M('dialogue'));if(unavailable())return;const book=reader().getBook(),chapterId=reader().getChapterId(),rows=book.sections.filter(s=>s.chapterId===chapterId).flatMap(s=>s.paragraphs);body.append(node('p','audio-intro',M('dialoguePolicy')));const scopeSelect=node('select');put(scopeSelect,M('scope'),'aria-label');const all=node('option','',M('allContent'));all.value='all';scopeSelect.append(all);for(const s of book.sections.filter(s=>s.chapterId===chapterId)){const o=node('option','',M('section',{number:s.number||s.id,count:s.paragraphs.length}));o.value=String(s.number);scopeSelect.append(o);}const field=node('label','audio-setting',M('scope'));field.append(scopeSelect);body.append(field,node('p','audio-policy',M('dialogueScope',{count:rows.length})));const go=button(M('generateScript'),async()=>{const focus=trackActionFocus(document,go);let rendered=false;go.disabled=true;scopeSelect.disabled=true;status(M('readingScript'));try{const scope=scopeSelect.value==='all'?{}:{passageIds:book.sections.find(s=>String(s.number)===scopeSelect.value&&s.chapterId===chapterId).paragraphs.map(p=>p.id)};const d=await api('dialogues',{chapterId,contentVersion:book.contentVersion,...scope});if(revision===panelRevision){renderDialogue(d);rendered=true;}}catch(error){if(revision===panelRevision){status(error.ui||M('failure'),true);go.disabled=false;scopeSelect.disabled=false;}}finally{if(dialog.open&&(revision===panelRevision||rendered))focus.restore(rendered?body.querySelector('textarea')||dialog.querySelector('button'):go);else focus.stop();}},'audio-primary');go.disabled=!capabilities.dialogueAvailable;const actions=node('div','audio-actions');actions.append(go);body.append(actions);}
function sourceButton(ref){const b=button('',()=>{dialog.close();reader().goToPassage(ref.passageId);},'audio-turn-source');b.append(node('span','',M('sourceQuote')),document.createTextNode(ref.quote));return b;}
function renderGuideCandidate(job){panel(M('candidate'));body.append(node('p','audio-policy',M('candidatePolicy')));const rows=new Map(reader().getBook().sections.flatMap(s=>s.paragraphs).map(p=>[p.id,p]));for(const turn of job.transcript?.turns||[]){const row=node('section','audio-turn'),input=node('textarea');input.value=turn.text;input.readOnly=true;put(input,M('candidateLine',{role:turn.speaker==='guide'?M('guideRole'):M('questionerRole')}),'aria-label');row.append(node('p','audio-turn-label',turn.speaker==='guide'?M('guideRole'):M('questionerRole')),input);for(const ref of turn.sourceRefs||[])if(typeof ref.quote==='string'&&rows.get(ref.passageId)?.original?.includes(ref.quote))row.append(sourceButton(ref));body.append(row);}}
function renderDialogue(d,readOnly=false){currentGuideCandidate=null;currentDialogue=d;const revision=panel(M('dialogue'));const header=node('div','audio-script-heading');header.append(node('p','',readOnly?M('scriptVersion',{revision:d.revision}):d.origin==='user-edited-ai'?M('editedScript'):M('editableScript')),node('p','',M('turns',{count:d.turns.length})));body.append(header);if(!readOnly){const estimate=node('p','audio-intro',M('estimating'));body.append(estimate);api('prepare',{mode:'dialogue',dialogueId:d.id,revision:d.revision}).then(result=>{if(revision===panelRevision)put(estimate,M('estimateDisclaimer',{estimate:estimateLine(result.estimate)}));}).catch(()=>{if(revision===panelRevision)put(estimate,M('actualCost'));});}const fields=[];for(const turn of d.turns){const row=node('section','audio-turn'),label=node('label','audio-turn-label',turn.speaker==='guide'?M('guideRole'):M('questionerRole')),input=node('textarea');input.value=turn.text;input.readOnly=readOnly;input.maxLength=1200;put(input,M('line',{role:turn.speaker==='guide'?M('guideRole'):M('questionerRole')}),'aria-label');label.append(node('span','',readOnly?M('savedVersion'):M('editable')));row.append(label,input);for(const ref of turn.sourceRefs)row.append(sourceButton(ref));body.append(row);fields.push(input);}const actions=node('div','audio-actions');const save=button(M('save'),async()=>{const revision=panelRevision,focus=trackActionFocus(document,save);let rendered=false;save.disabled=true;try{const updated=await api('dialogues/'+d.id,{revision:d.revision,turns:d.turns.map((t,i)=>({...t,text:fields[i].value}))});if(revision!==panelRevision||!dialog.open)return;renderDialogue(updated);rendered=true;status(M('saved'));}catch(e){if(revision===panelRevision){status(e.ui||M('failure'),true);save.disabled=false;}}finally{if(dialog.open&&(revision===panelRevision||rendered))focus.restore(rendered?body.querySelector('textarea')||dialog.querySelector('button'):save);else focus.stop();}});const listen=button(M('listenDialogue'),()=>{if(fields.some((f,i)=>f.value!==d.turns[i].text)){status(M('saveFirst'));return;}start({mode:'dialogue',dialogueId:d.id,revision:d.revision});},'audio-primary');listen.disabled=!capabilities.speechAvailable;if(readOnly)actions.append(button(M('latestScript'),async()=>{try{renderDialogue(await api('dialogues/'+d.id));}catch(e){status(e.ui||M('failure'),true);}}));else actions.append(listen,save);body.append(actions,node('p','audio-policy',M('dialogueReceipt')));}
// Source voices are an account-local choice, separate from Gemini casting.
// The legacy selection API addresses originals and the existing Chinese layer.
function sourceVoices(input=fromCurrentPassage()){
 if(!sourceVoiceKey)return [];
 return sourceNarrationVoices({capabilities,book:reader().getBook(),input});
}
function sourceNarrationVoice(input){
 if(!sourceVoice){
  const selection=!input.batch&&input.parts?.length&&(input.mode===undefined||input.mode==='selection');
  return !explicitLegacyVoice&&selection&&sourceVoices(input).some(voice=>voice.id==='natural-seed')?'natural-seed':prefs.narrator;
 }
 if(input.text!==undefined||input.mode!==undefined&&input.mode!=='selection'||!input.batch&&!input.parts?.length||!sourceVoices(input).some(voice=>voice.id===sourceVoice))throw uiError('notConfigured');
 return sourceVoice;
}
function webVoices(){return (capabilities?.voices||[]).filter(voice=>typeof voice.id==='string'&&!voice.id.startsWith('natural-'));}
function normalizeWebVoicePreferences(){for(const [key,fallback]of [['narrator','Sulafat'],['guide','Charon'],['questioner','Puck']])if(typeof prefs[key]==='string'&&prefs[key].startsWith('natural-'))prefs[key]=fallback;}
function voiceSelect(key,title){
 const label=node('label','audio-setting',title),select=node('select');put(select,title,'aria-label');
 for(const voice of key==='narrator'?[...webVoices(),...sourceVoices()]:webVoices()){const option=node('option','',voiceUi(voice));option.value=voice.id;select.append(option);}
 if(!select.options.length){const option=node('option','',M('voicesUnavailable'));option.value=prefs[key];select.append(option);select.disabled=true;}
 if(key==='narrator'&&capabilities?.bookAudio?.available){const option=node('option','',M('narration'));option.value='book-standard';select.prepend(option);select.disabled=false;}
 if(key==='narrator'&&sourceVoice&&!Array.from(select.options).some(option=>option.value===sourceVoice)){const option=node('option','',M('voicesUnavailable'));option.value='';option.disabled=true;select.prepend(option);}
 select.value=key==='narrator'&&sourceVoice?(sourceVoices().some(voice=>voice.id===sourceVoice)?sourceVoice:''):key==='narrator'&&capabilities?.bookAudio?.available&&!explicitLegacyVoice?'book-standard':prefs[key];
 select.onchange=()=>{
  if(!Array.from(select.options).some(option=>option.value===select.value&&!option.disabled))return;
  if(key==='narrator'){
   sourceVoice=sourceNarrationVoiceName(select.value)?select.value:null;explicitLegacyVoice=select.value!=='book-standard';
   try{if(sourceVoiceKey){if(sourceVoice)localStorage.setItem(sourceVoiceKey,sourceVoice);else localStorage.removeItem(sourceVoiceKey);}localStorage.setItem(readerStorageKey('leafhour-book-audio-voice-v1'),explicitLegacyVoice?'legacy':'standard');}catch{}
   if(sourceVoice||select.value==='book-standard'){renderListeningSummary();return;}
  }
  prefs[key]=select.value;savePrefs();
 };label.append(select);return {label,select};
}
async function bookAudioPreferences(data){
 assertScope();const response=await readerFetch('/api/account/book-audio-preferences',data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});assertScope();const value=await response.json();assertScope();if(!response.ok||typeof value.autoPrepareFirstChapter!=='boolean')throw uiError('failure');return value;
}
async function mountBookAudioConsent(revision){
 if(!readerSession?.user||!capabilities?.bookAudio?.available)return;
 const label=node('label','audio-setting',M('autoPrepareFirstChapter')),field=document.createElement('input');field.type='checkbox';field.disabled=true;field.checked=false;field.setAttribute('data-book-audio-consent','');label.append(field);body.append(label,node('p','audio-policy',M('autoPrepareFirstChapterPolicy')));
 const current=()=>!disposed&&validScope()&&revision===panelRevision&&dialog.open;let confirmed=false;
 field.onchange=async()=>{if(!current()||field.disabled)return;const selected=field.checked;field.disabled=true;try{const value=await bookAudioPreferences({autoPrepareFirstChapter:selected});if(current()){confirmed=value.autoPrepareFirstChapter;field.checked=confirmed;}}catch(error){if(current()){field.checked=confirmed;status(error.ui||M('failure'),true);}}finally{if(current())field.disabled=false;}};
 try{const value=await bookAudioPreferences();if(current()){confirmed=value.autoPrepareFirstChapter;field.checked=confirmed;field.disabled=false;}}catch(error){if(current())status(error.ui||M('failure'),true);}
}
async function showVoices(){
 normalizeWebVoicePreferences();const revision=panel(M('preferences'));$('settings-dialog')?.close();
 const narrator=voiceSelect('narrator',M('narrator')),description=node('p','audio-policy');
 if(active||narration){const current=node('p','audio-policy');put(current,M('controls.currentVoice',{voice:active?.mode==='book-edition'?M('narration'):voiceUi(capabilities?.voices?.find(v=>v.id===active?.clips[index]?.voice))||M('listening')}));body.append(current,node('p','audio-policy',M('controls.nextVoice')));}
 const describe=()=>{put(description,narrator.select.value==='book-standard'?M('narrateHint'):voiceUi(capabilities?.voices?.find(voice=>voice.id===narrator.select.value),'description')||M('voiceHint'));};
 narrator.select.addEventListener('change',describe);describe();body.append(narrator.label,description);
 const canPreview=()=>webVoices().some(voice=>voice.id===narrator.select.value);
 const preview=button(M('preview'),()=>{if(canPreview())return previewVoice(prefs.narrator,revision);});const updatePreview=()=>{preview.hidden=!canPreview()||!!active||!!narration;preview.disabled=preview.hidden||!capabilities?.speechAvailable;};updatePreview();narrator.select.addEventListener('change',updatePreview);body.append(preview);
 const later=button(M('controls.useNext'),()=>dialog.close());body.append(later);
 const change=button(M('controls.changeHere'),()=>{if(!canReplace())return;const clip=active.clips[index],input={batch:true,contentVersion:active.contentVersion,chapterId:clip.chapterId||active.chapterId,language:active.mode==='book-edition'?(active.variant==='original'?'en':'zh'):active.language,variant:active.variant==='original'?'literal':active.variant,targetLanguage:active.targetLanguage,from:{passageId:clip.passageId,start:0}};retainedVoice=active.mode==='book-edition'?M('narration'):voiceUi(capabilities?.voices?.find(v=>v.id===clip.voice))||M('listening');dialog.close();return playReading(input,null,false);});
 const canReplace=()=>!unknownBlocked()&&!!active&&['selection','chapter','book-edition'].includes(active.mode)&&!!active.clips[index]?.passageId&&active.contentVersion===reader()?.getBook()?.contentVersion&&!busy&&!loadingClip&&!narration?.failed&&!narration?.retrying&&!['queued','generating'].includes(active.status);
 change.disabled=!canReplace();change.hidden=!active;body.append(change);
 const speed=node('label','audio-setting',M('speed')),select=node('select');put(select,M('speed'),'aria-label');
 for(const value of [0.75,1,1.25,1.5]){const option=node('option','',M('speedValue',{speed:value}));option.value=value;select.append(option);}
 select.value=prefs.speed;select.onchange=()=>setSpeed(Number(select.value));speed.append(select);body.append(speed);
 const follow=node('label','audio-setting',M('follow')),check=document.createElement('input');check.type='checkbox';check.checked=prefs.follow;check.onchange=()=>{prefs.follow=check.checked;playback.setFollowing(check.checked);savePrefs();};follow.append(check);body.append(follow);
 const roles=node('details','audio-role-details');roles.append(node('summary','',M('roleVoices')));
 for(const [key,title]of [['guide',M('guideRole')],['questioner',M('questionerRole')]])roles.append(voiceSelect(key,title).label);
 body.append(roles,node('p','audio-policy',M('previewReceipt')));
 await mountBookAudioConsent(revision);
 if(!capabilities?.speechAvailable&&!capabilities?.bookAudio?.available)status(M('preferencesUnavailable'));
}
function renderListeningSummary(){const summary=$('settings-listening-summary');summary?.removeAttribute('data-ui');summary?.removeAttribute('lang');if(metadataError){put(summary,{id:'audioBootstrap.metadataFailed',params:{}});return;}if(summary)put(summary,M('summary',{voice:sourceVoice?(sourceVoices().some(voice=>voice.id===sourceVoice)?sourceNarrationVoiceName(sourceVoice):M('voicesUnavailable')):capabilities?.bookAudio?.available&&!explicitLegacyVoice?M('narration'):voiceUi(capabilities?.voices?.find(voice=>voice.id===prefs.narrator))||M('narrator'),speed:prefs.speed,follow:prefs.follow?M('following'):M('freeReading')}));}

async function previewVoice(voice,revision){if(typeof voice!=='string'||voice.startsWith('natural-')){status(M('notConfigured'),true);return;}if(!capabilities?.speechAvailable){status(M('notConfigured'),true);return;}const book=reader().getBook();await start({mode:'ai-response',text:'读到这里，可以停一会儿。把一句话听完整，再回到原文，慢慢想。',voice,contentVersion:book.contentVersion});if(revision===panelRevision&&active)put($('audio-now-title'),M('voicePreview'));}
function savePrefs(){metadataError=false;try{localStorage.setItem(prefsKey,JSON.stringify(prefs));}catch{}media.playbackRate=prefs.speed;$('audio-speed').value=String(prefs.speed);renderListeningSummary();api('preferences',prefs).catch(()=>{});}
function setSpeed(value){prefs.speed=value;savePrefs();updateClock();updateBookBuffer();}
async function exportRecords(includeAudio=true){const intent=entryIntent,revision=panelRevision;const current=()=>!disposed&&validScope()&&revision===panelRevision&&(!intent||intent.valid());try{const data=await api(includeAudio===false?'export?audio=0':'export',undefined,intent);assertScope();if(!current())return;download(new Blob([JSON.stringify(data,null,2)],{type:'application/json'}),'marginalia-listening.json');status(includeAudio===false?M('exportTextDone'):M('exportDone'));}catch(e){if(current())status(e.ui||M('failure'),true);}}
async function resumeSession(id){try{await stop();const s=await api('sessions/'+id),passage=s.clips[s.position?.clipIndex||0]?.passageId;if(passage&&s.mode!=='dialogue'){autoScrollUntil=Date.now()+700;reader().goToPassage(passage);}active=s;index=s.position?.clipIndex||0;showPlayer();label();try{localStorage.setItem(resumeKey,JSON.stringify({sessionId:s.id,clipIndex:index,seconds:s.position?.seconds||0}));}catch{}dialog.close();await loadClip(index,false,s.position?.seconds||0);if(s.status==='generating')pollTimer=setTimeout(()=>poll(s.id,epoch),750);}catch(e){status(e.ui||M('failure'),true);}}
async function showRecords(message='',intent=entryIntent){const revision=panel(M('records'));if(unavailable())return;status(M('restoring'));try{const records=await api('records',undefined,intent);if(revision!==panelRevision||intent&&!intent.valid())return;body.replaceChildren();pruneLabels();if(message)body.append(node('p','audio-intro',message));const transfers=node('div','audio-actions');transfers.append(button(M('exportText'),()=>exportRecords(false)),button(M('exportAudio'),()=>exportRecords()),button(M('restore'),openImport));body.append(transfers);const chapter=id=>{const c=reader().getBook().chapters.find(x=>x.id===id);return c?(c.number>0?M('chapterNumber',{number:c.number}):c.title?.zh||M('frontMatter')):M('listening');};const candidates=(records.guideJobs||[]).filter(j=>j.hasTranscript&&!j.dialogueId&&j.status!=='preparing');if(!records.sessions.length&&!records.dialogues.length&&!candidates.length){body.append(node('p','audio-intro',M('empty')));return;}if(records.sessions.length){body.append(node('h3','audio-record-heading',M('audioPositions')));for(const s of records.sessions){const title=s.mode==='dialogue'?M('twoSpeakers'):s.mode==='ai-response'?M('response'):M('narration');body.append(choice(M('recordTitle',{chapter:chapter(s.chapterId),title}),M('recordProgress',{ready:s.readyCount,count:s.clipCount,position:s.position.clipIndex+1}),()=>resumeSession(s.id)));}}if(candidates.length){body.append(node('h3','audio-record-heading',M('candidate')));for(const job of candidates)body.append(choice(M('recordTitle',{chapter:chapter(job.chapterId),title:job.intent==='book'?M('bookTitle'):M('introTitle')}),M('candidateHint'),async()=>{try{const saved=await api('guides/'+job.id);if(revision===panelRevision)renderGuideCandidate(saved);}catch(e){status(e.ui||M('failure'),true);}}));}if(records.dialogues.length){body.append(node('h3','audio-record-heading',M('scripts')));for(const d of records.dialogues)body.append(choice(M('recordRevision',{chapter:chapter(d.chapterId),revision:d.revision}),M('recordTurns',{count:d.turnCount,origin:d.origin==='user-edited-ai'?M('edited'):M('aiScript')}),async()=>{try{const script=await api('dialogues/'+d.id);if(revision===panelRevision)renderDialogue(script);}catch(e){status(e.ui||M('failure'),true);}}));}}catch(e){if(revision===panelRevision&&(!intent||intent.valid()))status(e.ui||M('failure'),true);}}
function download(blob,name){if(disposed||!validScope())return;const url=URL.createObjectURL(blob),a=node('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}
async function importRecords(file,intent){
 const valid=()=>{assertScope();if(intent?.valid&&!intent.valid())throw Error('Stale import intent');};
 try{valid();if(!file||file.size>32*1024*1024)throw uiError('backupSize');const text=await file.text();valid();const pack=JSON.parse(text);await api('validate',pack,intent);valid();await api('import',pack,intent);valid();const saved=await api('preferences',undefined,intent);valid();prefs={...prefs,...saved};normalizeWebVoicePreferences();savePrefs();await showRecords(M('restoreDone'),intent);}
 catch(e){if(!disposed&&(!intent?.valid||intent.valid()))status(e.ui||M('failure'),true);}
 finally{importInput.value='';}
}
function transport(){const playing=!media.paused||!media.getAttribute('src')&&(!!narration?.desired||!!loadingClip?.play&&loadingClip.command===playbackCommand||!!waitingPlay?.play);put($('audio-toggle'),playing?'Ⅱ':'▶');put($('audio-toggle'),M(playing?'pause':'play'),'aria-label');if(controls)syncView();}
async function playAttachedClip(){
 try{if(media.ended)await loadClip(0,true);else await media.play();updateBookBuffer();playerStatus(narration?.failed==='edition'?M('nextPreparationFailed'):'');}catch{playerStatus(M('deviceError'));}
}
$('audio-toggle').onclick=async()=>{
 const queue=bookAudio,flow=narration,version=epoch,blocked=unknownBlocked();
 if((!queue||blocked)&&!media.getAttribute('src')&&loadingClip&&playback.accept(loadingClip)){
  if(loadingClip.play&&loadingClip.command===playbackCommand&&(flow?.desired??true))pauseReading();
  else{loadingClip.play=true;loadingClip.command=playbackCommand;if(flow)flow.desired=true;transport();}
  return;
 }
 if(blocked&&(media.ended||media.paused&&!media.getAttribute('src')))return reconcileUncertain();
 if(!active){if(narration?.failed==='edition')return narration.retry();if(narration?.failed==='prepare')return playReading(narration.input,null,narration.following,narration.identity);if(narration?.failed==='create'){narration.desired=true;transport();return narration.retry();}if(narration){narration.desired=!narration.desired;transport();}return;}
 const currentResume=()=>!disposed&&validScope()&&version===epoch&&bookAudio===queue&&narration===flow&&flow?.desired===true;
 if(!media.getAttribute('src')&&narration&&active.clips[index]?.status==='ready'&&!loadingClip){narration.desired=true;if(queue){if(await queue.resume()!==true||!currentResume())return;if(loadingClip||media.getAttribute('src'))return;}const seconds=narration.resumeSeconds||0;narration.resumeSeconds=0;await loadClip(index,true,seconds);return;}
 if(!media.getAttribute('src')&&!narration){await loadClip(index,!(waitingPlay?.play??false),waitingPlay?.seconds||active.position?.seconds||0);return;}
 if(!media.getAttribute('src')){if(narration?.edition){if(narration.desired)pauseReading();else await narration.retry();return;}if(narration)narration.desired=!narration.desired;const play=narration?.desired??!(waitingPlay?.play??false);waitingPlay={play,seconds:waitingPlay?.seconds||0};transport();return;}
 if(media.paused){if(narration)narration.desired=true;if(queue&&!unknownBlocked()){if(narration?.failed==='edition')narration.failed=null;if(await queue.resume()!==true||!currentResume())return;}await playAttachedClip();}
 else pauseReading();
};$('audio-close').onclick=()=>stop();$('audio-expand').onclick=()=>{controls.expand(player.dataset.expanded!=='true');};$('audio-previous').onclick=()=>loadClip(index-1);$('audio-next').onclick=()=>loadClip(index+1);$('audio-speed').onchange=e=>setSpeed(Number(e.target.value));$('audio-seek').oninput=e=>{if(Number.isFinite(media.duration)){media.currentTime=media.duration*Number(e.target.value)/100;updateClock();}};$('audio-continue').onclick=()=>{const input=nextNarrationInput();if(input){pauseReading();remember();prepare(input);}};$('audio-sound-settings').onclick=showVoices;$('audio-source').onclick=showAudioSources;$('audio-ask').onclick=askAudioScene;$('audio-return-follow').onclick=()=>{const focus=trackActionFocus(document,$('audio-return-follow'));playback.setFollowing(true);prefs.follow=true;savePrefs();$('audio-return-follow').hidden=true;mark();focus.restore($('audio-expand'));};$('audio-download').onclick=async()=>{if(!active)return;try{let blob;if(active.mode==='book-edition')blob=await bookAudio.getBlob(active.clips[index]);else{const response=await readerFetch('/api/audio/clips/'+active.clips[index].id);if(!response.ok)throw uiError('clipNotReady');blob=await response.blob();}download(blob,'leafhour-'+(index+1)+(blob.type.includes('wav')?'.wav':'.mp3'));}catch(e){playerStatus(e.ui||M('failure'));}};$('audio-script').onclick=async()=>{try{if(currentGuideCandidate)renderGuideCandidate(currentGuideCandidate);else if(active?.mode==='dialogue')renderDialogue(active.dialogueSnapshot||await api('dialogues/'+active.dialogueId),!!active.dialogueSnapshot);else if(currentDialogue)renderDialogue(currentDialogue);}catch(e){playerStatus(e.ui||M('failure'));}};
function unknownBlocked(){return !!uncertain||active?.status==='unknown'||!!active?.clips?.some(clip=>clip.status==='unknown');}
function showUncertain(){panel(M('controls.unknown'));status(M('controls.unknownHint'));body.append(button(M('controls.reconcile'),reconcileUncertain));}
async function reconcileUncertain(){
 if(!uncertain?.reconcile)return showUncertain();if(uncertain.checking)return;
 const pending=uncertain;pending.checking=true;showUncertain();
 try{
  const result=await pending.reconcile();assertScope();if(uncertain!==pending)return;
  if(!['ready','failed','cancelled','interrupted'].includes(result.status)||result.clips?.some(clip=>clip.status==='unknown')){status(M('controls.unknownHint'));return;}
  const next=pending.next?.();
  if(next){uncertain={reconcile:next,next:pending.next};if(controls)syncView();status(M('controls.unknownHint'));return;}
  uncertain=null;
  if(active?.mode==='book-edition'){
   if(result.status==='ready'&&!unknownBlocked()){narration.failed=null;playerStatus(media.paused?M('restored'):'');}
  }else if(active){
   const clips=new Map((result.clips||[]).map(clip=>[clip.id,clip]));
   active={...active,status:result.status,clips:active.clips.map(clip=>clips.get(clip.id)?{...clip,...clips.get(clip.id)}:clip)};
  }
  if(controls)syncView();status(M('controls.checked'));
 }
 catch{if(!disposed&&validScope())status(M('controls.unknownHint'));}finally{pending.checking=false;}
}
listen(document,'leafhour:audio-takeover',event=>{if(event.detail!=='generated'&&(!media.paused||narration?.desired||loadingClip?.play||waitingPlay?.play))pauseReading();});
listen(media,'play',()=>document.dispatchEvent(new CustomEvent('leafhour:audio-takeover',{detail:'generated'})));
listen(media,'playing',()=>{retainedVoice=null;if(controls)syncView();});
function syncView(){
 const clip=active?.clips[index],book=reader()?.getBook(),voice=retainedVoice||(active?.mode==='book-edition'?M('narration'):voiceUi(capabilities?.voices?.find(v=>v.id===clip?.voice))||M('listening')),layer=M(active?.mode==='book-edition'?(active.variant==='original'?'original':active.variant==='literal'?'literalName':'interpretiveName'):active?.language==='en'?'original':active?.variant==='literal'?'literalName':'interpretiveName');
 controls.update({active,formatChapterTitle:reader()?.formatChapterTitle,flow:narration,loading:loadingClip||waitingPlay,index,busy,book,chapterId:clip?.chapterId||active?.chapterId||narration?.input?.chapterId||reader()?.getChapterId(),voice,layer,error:presentationError,uncertain:unknownBlocked(),blocked:unknownBlocked()||!!narration?.failed||!!narration?.retrying||!media.getAttribute('src')&&['queued','generating'].includes(active?.status)});
}
async function returnToAudio(){
 if(active?.mode==='dialogue')return showAudioSources();
 const session=active,id=active?.clips[index]?.passageId,version=epoch;if(!id)return;
 const valid=()=>!disposed&&validScope()&&version===epoch&&active===session;
 try{await reader()?.ensurePassages?.([id]);if(!valid())return;autoScrollUntil=Date.now()+700;audioNavigation++;try{await reader()?.goToPassage(id,{validate:valid});}finally{audioNavigation--;}if(valid()){controls.expand(false);document.getElementById(id)?.focus?.({preventScroll:true});}}
 catch{if(valid())playerStatus(M('failure'));}
}
controls=mountAudioControls({document,player,media,put,M,toggle:()=>$('audio-toggle').click(),source:returnToAudio,updateClock,getLocale:getUiLocale});cleanup.push(()=>controls.dispose());
syncView();
async function dispatch(action,intent={}){
 assertScope();if(intent.valid&&!intent.valid())return;const prior=entryIntent;entryIntent=intent.valid?intent:null;try{
 if(action==='show-audio'||action==='listen-from-here'){
  try{if(!intent.input)throw uiError('selectText');if(intent.dismissTools)intent.dismissTools();else reader().dismissTools();return playReading(intent.input,intent);}
  catch(e){panel(M(action==='show-audio'?'listen':'fromHere'));status(e.ui||M('failure'),true);}return;
 }
 if(action==='listen-chapter')return playReading(fromCurrentPassage(intent.reading),entryIntent);
 if(action==='listen-options'){if(unknownBlocked())return showUncertain();return showChapter();}
 if(action==='open-voice-settings')return showVoices();
 if(action==='settings-listening-records'){$('settings-dialog')?.close();return showRecords();}
 if(action==='export-listening'){$('settings-dialog')?.close();panel(M('exportTitle'));return exportRecords();}
 if(action==='import-listening'){$('settings-dialog')?.close();panel(M('restoreTitle'));return importRecords(intent.file,intent);}
 }finally{if(entryIntent===intent)entryIntent=prior;}
}
listen(document,'reader:page',userScroll);
function userScroll(event){if(event?.target?.closest?.('#audio-player'))return;if((active||narration)&&(['wheel','touchmove','keydown'].includes(event?.type)||Date.now()>autoScrollUntil)){playback.setFollowing(false);if(narration)narration.following=false;$('audio-return-follow').hidden=false;}}listen(window,'wheel',userScroll,{passive:true});listen(window,'touchmove',userScroll,{passive:true});listen(window,'keydown',e=>{if(['ArrowDown','ArrowUp','PageDown','PageUp'].includes(e.key)&&!e.target.closest('input,textarea,select'))userScroll(e);});
pageHide=event=>{if(lastPageHide===event)return;lastPageHide=event;remember();pauseReading();if(!event.persisted)dispose();};listen(window,'pagehide',pageHide);
function navigationAudio(event){
 const {reason,passageId}=event.detail||{},ownsNavigation=bookAudio&&!audioNavigation;
 if(ownsNavigation&&media.paused&&!media.ended&&media.getAttribute('src')){
  if(reason==='lookup-original'&&active?.variant==='original'&&active.clips[index]?.passageId===passageId){
   citationPlaybackSource=media.src;
   if(event.type==='reader:jump')paintSpeakingPassage(passageId);
   return;
  }
  if(reason==='lookup-return'&&citationPlaybackSource===media.src){
   if(event.type==='reader:jump'){
    citationPlaybackSource=null;
    const clip=active?.clips[index];
    if(clip)paintSpeakingPassage(clip.passageId);
   }
   return;
  }
 }
 if(event.type==='reader:chapter')userScroll(event);
 if(ownsNavigation&&reason!=='appearance')void stop();
}
listen(document,'reader:jump',navigationAudio);listen(document,'reader:chapter',navigationAudio);
function bindMediaSession(){if(!('mediaSession' in navigator))return;const handlers={play:()=>{if(active&&media.paused)$('audio-toggle').click();},pause:()=>pauseReading(),previoustrack:()=>loadClip(index-1),nexttrack:()=>loadClip(index+1),seekbackward:()=>{media.currentTime=Math.max(0,media.currentTime-15);},seekforward:()=>{if(Number.isFinite(media.duration))media.currentTime=Math.min(media.duration,media.currentTime+15);},stop:()=>stop()};for(const [action,handler]of Object.entries(handlers))try{navigator.mediaSession.setActionHandler(action,handler);cleanup.push(()=>navigator.mediaSession.setActionHandler(action,null));}catch{}}
function mediaMetadata(){if(!('mediaSession' in navigator)||typeof MediaMetadata==='undefined'||!active)return;navigator.mediaSession.metadata=new MediaMetadata({title:$('audio-now-title').textContent,artist:'Leafhour',album:reader().getBook().title?.zh||reader().getBook().title||format(M('listening'))});}
listen(media,'loadedmetadata',mediaMetadata);
async function boot(){if(disposed)return;bindMediaSession();if(started||!reader()?.getBook())return;started=true;try{const snapshot=await metadata;assertScope();metadataError=!!snapshot.error;capabilities=snapshot.capabilities;prefs={...prefs,...snapshot.prefs};sourceVoice=snapshot.sourceVoice||null;try{explicitLegacyVoice=localStorage.getItem(readerStorageKey('leafhour-book-audio-voice-v1'))==='legacy';}catch{}normalizeWebVoicePreferences();$('audio-speed').value=String(prefs.speed);renderListeningSummary();if(snapshot.capabilitiesFailed)return;let guideId;try{guideId=localStorage.getItem(guideResumeKey);}catch{}if(!guideId){let pending;try{pending=JSON.parse(localStorage.getItem(guideRequestKey)||'null');}catch{}if(pending?.idempotencyKey){restoringGuide=true;showPlayer();put($('audio-now-title'),M('restoringGuide'));await guideRunner.start(pending);return;}}if(guideId){restoringGuide=true;showPlayer();put($('audio-now-title'),M('restoringGuide'));await guideRunner.resume(guideId);return;}let saved;try{saved=JSON.parse(localStorage.getItem(resumeKey)||'null');}catch{}if(saved?.kind==='book-edition'||saved?.sessionId?.startsWith('edition:')){const input=bookAudioResumeInput(saved,{ownerId:readerSession?.user?.id,book:reader().getBook()});if(input)await playBookReading(input,null,false,saved);return;}if(saved?.sessionId){try{active=await api('sessions/'+saved.sessionId);index=Number.isInteger(saved.clipIndex)?Math.max(0,Math.min(saved.clipIndex,active.clips.length-1)):0;if(Number.isFinite(saved.seconds)&&saved.seconds>=0&&saved.seconds<=86400)active.position={clipIndex:index,seconds:saved.seconds};if(active.status==='unknown'||active.clips.some(c=>c.status==='unknown'))uncertain={reconcile:()=>api('sessions/'+saved.sessionId,undefined,null)};showPlayer();label();playerStatus(M('resume'));}catch{}}
  if(!active&&!narration&&readerSession?.user&&reader()?.getBook()){
   try{
    const response=await readerFetch('/api/records');
    if(response.ok){const records=await response.json(),book=reader().getBook(),inspected=records.listeningPosition?inspectReadingPosition(book,records.listeningPosition):{position:null};
     if(inspected.position){const p=inspected.position,layer=p.layer;const input={batch:true,contentVersion:book.contentVersion,chapterId:p.chapterId,language:layer==='original'?'en':'zh',variant:layer==='original'?(reader().getState()?.variant||'literal'):layer,...(layer!=='original'?{targetLanguage:p.targetLanguage||'zh'}:{}),from:{passageId:p.passageId,start:p.layerOffset}};await playBookReading(input,null,false);return;}}
   }catch{}
  }}catch{if(disposed)return;capabilities={speechAvailable:false,dialogueAvailable:false,local:true,voices:[]};renderListeningSummary();}}
listen(document,'reader:ready',invalidateScene);listen(document,'reader:session-changed',invalidateScene);
cleanup.push(()=>{bookAudio?.dispose();bookAudio=null;citationPlaybackSource=null;if(!active||active.status==='generating')cancelOwnedRequest(narration);cancelOwnedSession(active);panelRevision++;epoch++;markGeneration++;narration=null;playback.stop();clearTimeout(pollTimer);clearTimeout(guideTimer);if(!media.paused)media.pause();media.removeAttribute('src');media.load();if(blobUrl)URL.revokeObjectURL(blobUrl);clearMark();document.body.classList.remove('has-audio');document.body.style.setProperty('--audio-player-clearance','0px');});
await boot();assertScope();
return {dispatch};

})().catch(error=>{dispose();throw error;});
 return handle;
}

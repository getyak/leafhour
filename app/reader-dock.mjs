import {overlayOpen} from './popover-controls.mjs';
import {mountSquirrelPosition,resolveUnobstructedPosition} from './squirrel-position.mjs';

// The optional global layout loads with the dock, outside the reader startup bundle.
export function mountGlobalReading({document,immersion,beforeLayout=immersion.captureAnchor||(()=>null),afterLayout=immersion.restoreAnchor||(()=>{}),onReadingChange=()=>{},translate=()=>''}){
 const entry=document.getElementById('reader-dock-immersion'),exit=document.getElementById('reader-exit-fullscreen'),removers=[],pendingLayouts=new Set();
 let active=false,disposed=false,previousFocused=true,entering=false;
 const listen=(node,type,fn)=>{node?.addEventListener(type,fn);removers.push(()=>node?.removeEventListener(type,fn));};
 const refreshLabels=()=>{entry?.setAttribute('aria-pressed',String(active));const text=translate(active?'reader.immersion.exit':'reader.immersion.enter');if(typeof text==='string'&&entry){entry.setAttribute('aria-label',text);entry.title=text;}if(exit){const full=!!document.fullscreenElement,key=active&&!full?'reader.immersion.exit':'reader.fullscreen.exit',label=exit.querySelector?.('.quiet-label')||exit,value=translate(key);label.setAttribute('data-ui',key);if(typeof value==='string'){label.textContent=value;exit.setAttribute('aria-label',value);}}};
 const restore=()=>{
  if(disposed||!active)return;
  const anchor=beforeLayout();active=false;document.body.dataset.readingImmersive='false';onReadingChange(false);immersion.setFocused(previousFocused);afterLayout(anchor);refreshLabels();entry?.focus({preventScroll:true});
 };
 async function exitReading(){
  if(disposed||!active)return false;restore();
  if(document.fullscreenElement)await immersion.exitFullscreen();
  if(!disposed)immersion.setFocused(previousFocused);return !disposed;
 }
 async function toggleReading(){
  if(active)return exitReading();if(disposed||entering)return false;
  const anchor=beforeLayout();previousFocused=document.body.classList.contains('is-focused');active=true;entering=true;document.body.dataset.readingImmersive='true';onReadingChange(true);immersion.setFocused(true);afterLayout(anchor);refreshLabels();exit?.focus({preventScroll:true});
  try{
   if(!document.fullscreenElement)await immersion.toggleFullscreen();
   if(!disposed&&!active){if(document.fullscreenElement)await immersion.exitFullscreen();if(!disposed)immersion.setFocused(previousFocused);}
   return !disposed&&active;
  }finally{entering=false;}
 }
 const owner={toggleReading,exitReading,captureLayout(){let changed=false;const events=['wheel','touchmove','pointerdown','keydown','reader:page','reader:jump','reader:chapter'],touch=()=>{changed=true;},finish=()=>{for(const event of events)document.removeEventListener(event,touch,true);pendingLayouts.delete(finish);return !changed;};for(const event of events)document.addEventListener(event,touch,true);pendingLayouts.add(finish);return finish;},updateLabels:refreshLabels,isReading:()=>active,dispose(){if(disposed)return;disposed=true;active=false;document.body.dataset.readingImmersive='false';for(const off of removers)off();for(const finish of pendingLayouts)finish();immersion.setReadingOwner(null);}};
 listen(entry,'click',toggleReading);
 listen(document,'fullscreenchange',()=>{if(active&&!document.fullscreenElement)restore();refreshLabels();});
 listen(document,'reader:chat-layout',()=>{if(active&&document.getElementById('reader-conversation')?.open)void exitReading();});
 document.body.dataset.readingImmersive='false';immersion.setReadingOwner(owner);refreshLabels();return owner;
}

const styles=new WeakMap();
export function loadReaderDockStyles(document){
 if(styles.has(document))return styles.get(document);
 const link=document.createElement('link');link.rel='stylesheet';link.href='/reader-dock.css';
 const pending=new Promise(resolve=>{
  const finish=ready=>{link.removeEventListener('load',loaded);link.removeEventListener('error',failed);if(!ready){link.remove();styles.delete(document);}resolve(ready);};
  const loaded=()=>finish(true),failed=()=>finish(false);link.addEventListener('load',loaded);link.addEventListener('error',failed);(document.head||document.querySelector('head')).append(link);
 });
 styles.set(document,pending);return pending;
}

// Presentation only: reuse the mounted conversation trigger and real settings.
export function mountReaderDock({document=globalThis.document,window=document.defaultView,onSettings=()=>{},onListen=()=>{},onLayout=()=>{},labels=()=>({}),getSession=()=>null,getLoginReturn,mountPosition=mountSquirrelPosition,immersion=null,beforeLayout,afterLayout,onReadingChange,translate,conversation,prepareReading=()=>{},closeNotes=()=>{}}={}){
 const root=document.getElementById('reader-dock'),settings=document.getElementById('reader-dock-settings'),host=document.getElementById('reading-tools-chat-slot'),trigger=host?.querySelector('.library-chat-trigger');
 if(!root||!settings)return {unmount(){},updateLabels(){}};
 const reading=immersion?mountGlobalReading({document,immersion,beforeLayout,afterLayout,onReadingChange:onReadingChange||((active)=>{if(active){prepareReading();if(!document.getElementById('note-panel')?.hidden)closeNotes();}conversation?.setImmersive(active);}),translate}):null;
 const original=host?.parentElement,next=host?.nextSibling,listeners=[];
 let disposed=false,frame=null,position,moving=false,login=null,loginReady=null;
 const toolbar=document.getElementById('reader-dock-toolbar')||root;if(trigger)toolbar.append(host);root.hidden=false;document.body.classList.add('has-reader-dock');
 const listen=(node,type,fn,options)=>{node?.addEventListener(type,fn,options);listeners.push(()=>node?.removeEventListener(type,fn,options));};
 const obstacleIds=new Set(['book-page','audio-player','note-panel','reader-rail','reading-header','reading-tools-panel']);
 const obstacles=()=>[...obstacleIds].flatMap(id=>{
  const node=document.getElementById(id);if(!node||node.hidden||node.inert||id==='reading-header'&&node.getAttribute('aria-hidden')==='true'||id==='reading-tools-panel'&&node.getAttribute('aria-hidden')==='true')return [];
  if(id==='book-page'||root.contains(node))return [];const box=node.getBoundingClientRect();return box.width>0&&box.height>0?[box]:[];
 });
 const clearanceProperty='--reader-controls-clearance';
 const compactButton=document.createElement('button');
 compactButton.type='button';compactButton.className='reader-dock-expand';compactButton.hidden=true;
 compactButton.setAttribute('aria-controls','reader-dock-toolbar');
 compactButton.setAttribute('data-ui-aria-label','reader.tools.expand');
 const labelCompactButton=()=>compactButton.setAttribute('aria-label',translate?.('reader.tools.expand')||'Expand reading tools');
 labelCompactButton();
 if(toolbar!==root)root.append(compactButton);

 let drawerViewportWidth,compact=false,readingDelta=0,touch=null,idleTimer=null,userRevealed=false;
 const canCompact=()=>toolbar!==root&&window.innerWidth<=600&&document.body.dataset.paginated!=='true'
  &&document.body.dataset.readingImmersive!=='true'&&root.dataset.audio!=='true'
  &&document.getElementById('reader-lookup-actions')?.hidden!==false
  &&document.getElementById('reading-session')?.dataset.expanded!=='true'
  &&!document.body.classList.contains('has-margin-note')
  &&document.getElementById('note-panel')?.hidden!==false
  &&document.getElementById('audio-bootstrap-status')?.hidden!==false
  &&!overlayOpen(document);
 const setCompact=next=>{
  if(compact===next)return;
  const returnFocus=document.activeElement===compactButton;
  compact=next;root.dataset.compact=String(next);
  toolbar.hidden=next;compactButton.hidden=!next;
  compactButton.setAttribute('aria-expanded',String(!next));
  if(!next&&returnFocus)settings.focus({preventScroll:true});
 };
 const syncCompact=()=>{if(compact&&!canCompact()){readingDelta=0;setCompact(false);}};

 const syncAudio=()=>{
  const body=document.body,audio=document.getElementById('audio-player'),drawer=document.getElementById('reader-conversation');
  if(audio&&audio.parentElement!==root)root.prepend(audio);
  root.dataset.audio=String(!!audio&&!audio.hidden);
  syncCompact();
  const viewport=window.visualViewport;
  const mobileDrawer=drawer?.open&&drawer.classList.contains('is-reader-chat-mobile');
  if(mobileDrawer)drawerViewportWidth=window.innerWidth;
  // A closed drawer releases focus before the keyboard finishes retracting.
  const keyboardRetracting=drawerViewportWidth===window.innerWidth&&viewport&&(viewport.scale??1)===1&&viewport.height<window.innerHeight-1;
  if(!mobileDrawer&&!keyboardRetracting)drawerViewportWidth=undefined;
  if((compact||mobileDrawer||keyboardRetracting)&&body.style.getPropertyValue(clearanceProperty))return;
  const bottom=(viewport?.offsetTop||0)+(viewport?.height||window.innerHeight);
  const clearance=body.dataset.readingImmersive==='true'?0:Math.ceil(Math.max(0,bottom-root.getBoundingClientRect().top+12));
  if(body.style.getPropertyValue(clearanceProperty)!==clearance+'px')body.style.setProperty(clearanceProperty,clearance+'px');
 };
 const clearIdle=()=>{if(idleTimer!==null){window.clearTimeout?.(idleTimer);idleTimer=null;}};
 // The first screen fades the dock away after a quiet pause, so prose is not
 // left under floating controls before the reader starts scrolling. Any
 // explicit interaction or upward scroll keeps the dock open afterwards.
 const armIdle=()=>{
  clearIdle();
  if(userRevealed||!canCompact()||compact||document.hidden)return;
  idleTimer=window.setTimeout(()=>{
   idleTimer=null;
   if(!disposed&&!userRevealed&&canCompact()&&!compact&&!root.contains(document.activeElement)&&document.getSelection?.()?.isCollapsed!==false){setCompact(true);schedule();}
  },2600);
 };
 const layout=()=>{frame=null;if(!disposed){syncCompact();position?.layout();syncAudio();armIdle();if(moving)frame=window.requestAnimationFrame(layout);}};
 const schedule=()=>{if(!disposed&&frame===null)frame=window.requestAnimationFrame(layout);};
 const readingBounds=bounds=>{
  const chat=document.getElementById('reader-conversation');
  if(!document.body.classList.contains('has-reader-chat')||!chat?.open)return bounds;
  return {...bounds,width:Math.min(bounds.width,Math.max(0,chat.getBoundingClientRect().left-12-bounds.left))};
 };
 position=mountPosition({launcher:root,handle:trigger||settings,window,storageKey:'marginalia:reader-dock-position:v1',labels:labels(),resolvePosition:point=>resolveUnobstructedPosition({...point,bounds:readingBounds(point.bounds),obstacles:obstacles()}),onLayout:()=>{syncAudio();onLayout();}});
 const captureReaderAnchor=beforeLayout||immersion?.captureAnchor,restoreReaderAnchor=afterLayout||immersion?.restoreAnchor;
 listen(document,'reader:lookup-dock',()=>{
  // Changing the bottom reservation can repaginate the current text.
  const anchor=captureReaderAnchor?.(),clearance=document.body.style.getPropertyValue(clearanceProperty);
  position?.layout();syncAudio();
  if(anchor&&document.body.style.getPropertyValue(clearanceProperty)!==clearance)restoreReaderAnchor?.(anchor);
 });
 listen(root,'pointerdown',()=>{userRevealed=true;clearIdle();});
 listen(root,'focusin',()=>{userRevealed=true;clearIdle();});
 listen(root,'keydown',()=>{userRevealed=true;clearIdle();});
 listen(settings,'click',()=>{if(!disposed)onSettings();});
 listen(compactButton,'click',()=>{if(!disposed){readingDelta=0;userRevealed=true;clearIdle();setCompact(false);schedule();}});
 const listenButton=document.getElementById('reader-dock-listen');
 listen(listenButton,'click',()=>{
  if(disposed)return;
  const audio=document.getElementById('audio-player');
  const live=document.getElementById('listen-current-sentence');
  const chapter=document.getElementById('listen-chapter');
  const online=chapter?.hasAttribute('data-online-default')&&!chapter.hidden&&!chapter.disabled&&window.navigator?.onLine!==false;
  const action=audio&&!audio.hidden?document.getElementById('audio-expand'):online?chapter:live&&!live.hidden?live:document.getElementById('listen-options');
  if(!action||action.disabled)return;
  onListen();
  listenButton.focus({preventScroll:true});
  action.click();
 });
 for(const type of ['reader:layout','reader:focus','reader:page','reader:chapter','reader:ready','reader:chat-layout','reader:tools-open'])listen(document,type,schedule);
 listen(window,'scroll',schedule,{passive:true});
 const page=document.getElementById('book-page');
 // Only a reading gesture may hide controls. Restoring a location or hydrating
 // a chapter can scroll the window, so the scroll event is only used for layout.
 const readingGesture=(event,delta)=>{
  const active=document.activeElement;
  if(!event.isTrusted||!Number.isFinite(delta)||!delta||!canCompact()||root.dataset.dragging==='true'
   ||active&&root.contains(active)&&active.matches(':focus-visible')
   ||document.getSelection?.()?.isCollapsed===false
   ||event.target?.closest?.('button,a,input,textarea,select,[contenteditable="true"]')){
   readingDelta=0;return;
  }
  readingDelta=Math.sign(delta)===Math.sign(readingDelta)?readingDelta+delta:delta;
  if(!compact&&readingDelta>=80||compact&&readingDelta<=-60){
   if(compact){userRevealed=true;clearIdle();}
   setCompact(!compact);readingDelta=0;schedule();
  }
 };
 listen(page,'wheel',event=>{
  if(!event.ctrlKey&&Math.abs(event.deltaY)>Math.abs(event.deltaX))
   readingGesture(event,event.deltaY*(event.deltaMode===1?16:event.deltaMode===2?window.innerHeight:1));
 },{passive:true});
 listen(page,'touchstart',event=>{touch=event.touches.length===1?event.touches[0]:null;},{passive:true});
 listen(page,'touchmove',event=>{
  const next=event.touches.length===1?event.touches[0]:null,previous=touch;
  touch=next;
  if(!next||!previous||next.identifier!==previous.identifier){readingDelta=0;return;}
  const delta=previous.clientY-next.clientY;
  if(Math.abs(delta)>Math.abs(previous.clientX-next.clientX))readingGesture(event,delta);
 },{passive:true});
 for(const type of ['touchend','touchcancel'])listen(page,type,()=>{touch=null;},{passive:true});
 listen(page,'transitionrun',event=>{if(event.target===page&&event.propertyName==='transform'){moving=true;schedule();}});
 for(const type of ['transitionend','transitioncancel'])listen(page,type,event=>{if(event.target===page&&event.propertyName==='transform'){moving=false;schedule();}});
 const Resize=window.ResizeObserver,resize=Resize?new Resize(schedule):null;
 for(const id of ['book-page','reader-dock','audio-player']){const node=document.getElementById(id);if(node)resize?.observe(node);}
 // Conversation tokens and button decoration do not change reading geometry.
 // Observe actual obstacles, including an audio player mounted after the dock.
 const obstructionSelector=[...obstacleIds].map(id=>'#'+id).join(',');
 const affectsGeometry=record=>record.type==='attributes'
  ?record.target===document.body||obstacleIds.has(record.target.id)
   ||record.target.id==='audio-bootstrap-status'
   ||(record.attributeName==='open'||record.attributeName==='data-popover-open')&&record.target.matches('dialog,[popover]')
  :record.type==='childList'&&[...record.addedNodes,...record.removedNodes].some(node=>obstacleIds.has(node.id)||node.querySelector?.(obstructionSelector));
 const Observer=window.MutationObserver,observer=Observer?new Observer(records=>{if(!records.some(affectsGeometry))return;const player=document.getElementById('audio-player');if(player)resize?.observe(player);schedule();}):null;
 observer?.observe(document.body,{subtree:true,childList:true,attributes:true,attributeFilter:['hidden','class','aria-hidden','open','data-popover-open']});
 layout();document.dispatchEvent(new Event('reader:dock-availability'));
 return {openLogin(){return (loginReady??=import('./reader-login.mjs').then(module=>{if(!disposed)login=module.mountReaderLogin({document,session:getSession(),getReturnTo:getLoginReturn});})).then(()=>{if(!disposed)return login.open();}).catch(error=>{loginReady=null;throw error;});},updateLabels(){if(!disposed){position.updateLabels(labels());reading?.updateLabels();labelCompactButton();}},unmount(){if(disposed)return;disposed=true;clearIdle();setCompact(false);compactButton.remove();delete root.dataset.compact;reading?.dispose();login?.dispose();window.cancelAnimationFrame(frame);observer?.disconnect();resize?.disconnect();position.dispose();const audio=document.getElementById('audio-player');if(audio&&root.contains(audio))document.body.append(audio);document.body.style.setProperty(clearanceProperty,'0px');for(const off of listeners)off();if(trigger&&original?.isConnected!==false)original.insertBefore(host,next?.parentElement===original?next:null);root.hidden=true;document.body.classList.remove('has-reader-dock');document.dispatchEvent(new Event('reader:dock-availability'));}};
}

// The source stays visible in every mode. Only the facing page changes.
export function selectDemoMode(root,mode){
 if(!['read','translate','ask'].includes(mode))return false;
 const panels=[...root.querySelectorAll('[data-demo-panel]')];
 if(mode!=='read'&&!panels.some(panel=>panel.dataset.demoPanel===mode))return false;
 for(const panel of panels)panel.hidden=panel.dataset.demoPanel!==mode;
 for(const button of root.querySelectorAll('[data-demo-mode]'))button.setAttribute('aria-pressed',String(button.dataset.demoMode===mode));
 root.dataset.mode=mode;
 return true;
}

export function transcriptCueAt(cues,time){
 let active=-1;
 for(let index=0;index<cues.length;index++){if(time<cues[index].start)break;active=index;}
 return active;
}

export function mountListeningTranscript(root,win){
 const audio=root?.querySelector('[data-home-audio]'),text=root?.querySelector('#listening-transcript'),doc=root?.ownerDocument;
 if(!audio?.addEventListener||!text||!win?.fetch||!doc?.createElement)return ()=>{};
 const original=text.textContent,abort=new AbortController(),cleanups=[];
 let disposed=false,cues=null,nodes=[],last=-2;
 const update=()=>{
  if(!cues)return;
  const active=audio.ended?cues.length-1:transcriptCueAt(cues,Math.max(0,audio.currentTime||0));
  if(active===last)return;last=active;
  nodes.forEach((node,index)=>{node.dataset.cueState=index===active?'current':index<active?'past':'future';});
 };
 const fallback=()=>{cues=null;text.textContent=original;delete text.dataset.followAudio;};
 for(const event of ['timeupdate','seeking','seeked','play','ended']){audio.addEventListener(event,update);cleanups.push(()=>audio.removeEventListener(event,update));}
 audio.addEventListener('error',fallback);cleanups.push(()=>audio.removeEventListener('error',fallback));
 win.fetch('/brand-assets/audio/alice-opening.json',{signal:abort.signal}).then(response=>{if(!response.ok)throw new Error('No transcript');return response.json();}).then(data=>{
  if(disposed||audio.error)return;
  const candidate=data.cues;
  if(!Array.isArray(candidate)||!candidate.length||candidate.map(cue=>cue.text).join('')!==original||candidate.some((cue,index)=>!Number.isFinite(cue.start)||cue.start<0||(index&&cue.start<=candidate[index-1].start)))return;
  cues=candidate;const visual=doc.createElement('span');visual.setAttribute('aria-hidden','true');
  nodes=cues.map(cue=>{const node=doc.createElement('span');node.textContent=cue.text;node.className='listening-cue';visual.append(node);return node;});
  const accessible=doc.createElement('span');accessible.className='sr-only';accessible.textContent=original;
  text.replaceChildren(visual,accessible);text.dataset.followAudio='true';update();
 }).catch(()=>{});
 return ()=>{disposed=true;abort.abort();for(const cleanup of cleanups)cleanup();fallback();};
}

export function mountHomeExperience(root,win=root?.ownerDocument?.defaultView){
 const stage=root?.querySelector('#product-stage'),doc=root?.ownerDocument;
 if(!root||root.hidden||!stage||!win)return ()=>{};
 const cleanups=[mountListeningTranscript(root,win)];
 const listen=(target,type,fn)=>{
  target.addEventListener(type,fn);
  cleanups.push(()=>target.removeEventListener(type,fn));
 };
 const controls=stage.querySelector?.('.demo-mode-controls');
 if(controls){
  controls.hidden=false;
  for(const button of controls.querySelectorAll('[data-demo-mode]')){
   listen(button,'click',()=>selectDemoMode(stage,button.dataset.demoMode));
  }
  listen(stage.querySelector('[data-demo-return]'),'click',()=>{
   selectDemoMode(stage,'read');
   controls.querySelector('[data-demo-mode="read"]').focus();
  });
  cleanups.push(()=>{selectDemoMode(stage,'translate');controls.hidden=true;});
 }
 const audio=root.querySelector('[data-home-audio]');
 const stopPreview=()=>audio?.pause();
 listen(doc,'visibilitychange',()=>{if(doc.hidden)stopPreview();});
 listen(win,'pagehide',stopPreview);
 return ()=>{stopPreview();for(const cleanup of cleanups)cleanup();};
}
if(typeof document!=='undefined')mountHomeExperience(document.getElementById('home-view'));

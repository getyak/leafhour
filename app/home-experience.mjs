// Optional, homepage-only enhancements. The HTML remains the source of truth.
export function selectDemoMode(root,mode){
 if(!['read','translate','ask'].includes(mode))return false;
 const panels=[...root.querySelectorAll('[data-demo-panel]')];
 if(!panels.some(panel=>panel.dataset.demoPanel===mode))return false;
 for(const panel of panels)panel.hidden=panel.dataset.demoPanel!==mode;
 for(const button of root.querySelectorAll('[data-demo-mode]'))button.setAttribute('aria-pressed',String(button.dataset.demoMode===mode));
 root.dataset.mode=mode;return true;
}

// One clock drives both viewports. Pausing freezes the current reply as well as
// the slide; there is no animation frame loop or background catch-up.
export function createDemoPlayback({render,setTimeout,clearTimeout,now=()=>performance.now()}){
 const modes=['read','translate','ask'],duration={read:4800,translate:5600,ask:9800};
 let mode='read',elapsed=0,timer=null,running=false,disposed=false,armedAt=0,delay=0;
 const paint=()=>render(mode,mode==='ask'?Math.max(0,Math.min(1,(elapsed-650)/4600)):1);
 const cancel=()=>{if(timer!==null)clearTimeout(timer);timer=null;};
 const schedule=()=>{cancel();if(!running||disposed)return;delay=mode==='ask'?Math.min(120,duration[mode]-elapsed):duration[mode]-elapsed;armedAt=now();timer=setTimeout(()=>{timer=null;elapsed+=delay;if(elapsed>=duration[mode]){mode=modes[(modes.indexOf(mode)+1)%modes.length];elapsed=0;}paint();schedule();},delay);};
 paint();
 return {
  setRunning(value){if(disposed||running===value)return;if(!value&&timer!==null)elapsed+=Math.max(0,Math.min(delay,now()-armedAt));running=value;schedule();},
  select(next){if(disposed||!modes.includes(next))return false;mode=next;elapsed=next==='ask'?5250:0;paint();schedule();return true;},
  dispose(){disposed=true;running=false;cancel();}
 };
}

export function mountDemoPlayback(stage,win){
 const doc=stage?.ownerDocument,button=stage?.querySelector?.('[data-demo-playback]');
 if(!doc||!button||!win?.setTimeout)return ()=>{};
 const root=stage.closest('#home-view'),media=win.matchMedia('(prefers-reduced-motion: reduce)'),cleanups=[];
 const answers=[...stage.querySelectorAll('[data-demo-answer]')].map(node=>({node,text:Array.from(node.textContent)}));
 let visible=!win.IntersectionObserver,playing=false,departed=false,disposed=false;
 let previousMode=null,replyProgress=1,scrollTargets=[];
 const scrollReply=()=>{for(const {node,overflow} of scrollTargets)node.scrollTop=overflow*Math.max(0,(replyProgress-.35)/.65);};
 const measureReply=()=>{if(disposed||stage.dataset.mode!=='ask')return;scrollTargets=[...stage.querySelectorAll('.showcase-messages')].map(node=>({node,overflow:Math.max(0,node.scrollHeight-node.clientHeight)}));scrollReply();};
 const listen=(target,type,fn)=>{target.addEventListener(type,fn);cleanups.push(()=>target.removeEventListener(type,fn));};
 const playback=createDemoPlayback({setTimeout:win.setTimeout.bind(win),clearTimeout:win.clearTimeout.bind(win),render(mode,progress){
  selectDemoMode(stage,mode);
  stage.querySelector('.web-reader-demo').dataset.mode=mode;
  stage.dataset.reply=progress>=1?'complete':progress>0?'streaming':'thinking';
  for(const {node,text} of answers){const value=text.slice(0,Math.ceil(text.length*progress)).join('');if(node.textContent!==value)node.textContent=value;}
  replyProgress=progress;
  if(mode==='ask'){if(previousMode!==mode)measureReply();else scrollReply();}
  previousMode=mode;
 }});
 const update=()=>{
  if(disposed)return;
  const running=visible&&playing&&!departed&&!doc.hidden&&!root?.hidden&&(!root||root.contains(stage))&&!media.matches;
  playback.setRunning(running);stage.dataset.playing=String(running);
  button.hidden=media.matches;
  const label=playing?button.dataset.pauseLabel:button.dataset.resumeLabel;
  button.setAttribute('aria-label',label);
  button.title=label;
  button.querySelector('[data-demo-playback-icon]').textContent=playing?'Ⅱ':'▶';
 };
 const select=mode=>{
  playing=false;
  playback.select(mode);
  update();
 };
 const controls=stage.querySelector('.demo-mode-controls');
 if(controls)controls.hidden=false;
 for(const control of stage.querySelectorAll('[data-demo-mode]'))listen(control,'click',()=>select(control.dataset.demoMode));
 for(const back of stage.querySelectorAll('[data-demo-return]'))listen(back,'click',()=>{
  select('read');
  stage.querySelector('[data-demo-mode="read"]').focus({preventScroll:true});
 });
 for(const link of root?.querySelectorAll('[data-demo-jump]')??[]){
  listen(link,'click',()=>{
   select(link.dataset.demoJump);
   win.requestAnimationFrame(()=>stage.querySelector('[data-demo-mode="ask"]').focus({preventScroll:true}));
  });
  link.hidden=false;
  cleanups.push(()=>{link.hidden=true;});
 }
 listen(button,'click',()=>{playing=!playing;update();});
 listen(stage,'focusin',event=>{if(event.target!==button&&playing){playing=false;update();}});
 listen(doc,'visibilitychange',update);listen(media,'change',()=>{if(media.matches){playing=false;playback.select(stage.dataset.mode);}update();});
 listen(win,'pagehide',()=>{departed=true;update();});listen(win,'pageshow',()=>{departed=false;update();});
 if(win.IntersectionObserver){const observer=new win.IntersectionObserver(entries=>{visible=entries.some(entry=>entry.isIntersecting&&entry.intersectionRatio>=.15);update();},{threshold:[0,.15]});observer.observe(stage);cleanups.push(()=>observer.disconnect());}
 if(win.MutationObserver&&root){const observer=new win.MutationObserver(update);observer.observe(root,{attributes:true,attributeFilter:['hidden'],childList:true});cleanups.push(()=>observer.disconnect());}
 if(win.ResizeObserver){const observer=new win.ResizeObserver(measureReply);observer.observe(stage);cleanups.push(()=>observer.disconnect());}
 doc.fonts?.ready.then(()=>measureReply());
 stage.dataset.demoEnhanced='true';update();
 return ()=>{disposed=true;playback.dispose();for(const cleanup of cleanups)cleanup();delete stage.dataset.demoEnhanced;for(const {node,text} of answers)node.textContent=text.join('');};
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
 const cleanups=[],demo=root.querySelector('.web-reader-demo');
 const preference=win.matchMedia('(prefers-reduced-motion: reduce)'),compact=win.matchMedia('(max-width: 700px)');
 let engaged=false;
 let disposed=false,visible=true,motion=null,scene=null,loading=false,generation=0;
 const listen=(target,type,fn,options)=>{target.addEventListener(type,fn,options);cleanups.push(()=>target.removeEventListener(type,fn,options));};
 cleanups.push(mountDemoPlayback(stage,win),mountListeningTranscript(root,win));
 // Native controls remain usable without JavaScript. The recording is a saved
 // public excerpt: loading the homepage never submits text to a speech service.
 const audio=root.querySelector('[data-home-audio]');
 const stopPreview=()=>audio?.pause();
 const stopEffects=()=>{generation++;motion?.revert();motion=null;scene?.dispose();scene=null;};
 async function startEffects(){
  if(disposed||root.hidden||doc.hidden||!visible||preference.matches||compact.matches||win.navigator.connection?.saveData||loading||motion||!engaged)return;
  loading=true;const version=++generation;
  try{
   const {gsap,ScrollTrigger}=await import('./vendor/gsap-scroll.mjs');
   if(disposed||version!==generation||preference.matches||compact.matches||doc.hidden||root.hidden||!visible)return;
   gsap.registerPlugin(ScrollTrigger);
   motion=gsap.context(()=>{
    gsap.fromTo(demo,{rotateY:7,rotateX:5,rotateZ:-1.5},{rotateY:-2,rotateX:0,rotateZ:0,y:-22,ease:'none',scrollTrigger:{trigger:stage,start:'top 65%',end:'bottom top',scrub:.7}});
    gsap.to(root.querySelector('.phone-demo'),{y:-52,rotateZ:1,ease:'none',scrollTrigger:{trigger:stage,start:'top 65%',end:'bottom top',scrub:.9}});
    gsap.to(root.querySelector('.floating-voice'),{y:-24,rotateZ:0,ease:'none',scrollTrigger:{trigger:stage,start:'top 65%',end:'bottom top',scrub:.8}});
    gsap.fromTo(root.querySelector('.platform-desktop'),{rotateY:-13,rotateZ:-4},{rotateY:0,rotateZ:0,ease:'none',scrollTrigger:{trigger:'#platforms',start:'top bottom',end:'center center',scrub:.8}});
   },root);
   // The product and controls are already usable before any 3D dependency loads.
   const canvas=stage.querySelector('canvas'),context=canvas.getContext('webgl2',{alpha:true,antialias:true,powerPreference:'low-power'});
   if(!context)return;
   const THREE=await import('./vendor/three-scene.mjs');
   if(disposed||version!==generation||preference.matches||compact.matches||doc.hidden||root.hidden||!visible)return;
   scene=createPaperScene({THREE,canvas,context,win});
   motion.add(()=>gsap.to(scene.progress,{value:1,ease:'none',onUpdate:()=>scene?.render(),scrollTrigger:{trigger:stage,start:'top 85%',end:'bottom top',scrub:.6}}));
  }catch{
   // A browser denying WebGL, or a failed optional chunk, keeps the static paper.
  }finally{loading=false;if(version!==generation&&!disposed)startEffects();}
 }
 let observer=null;
 if(win.IntersectionObserver){observer=new win.IntersectionObserver(entries=>{visible=entries.some(row=>row.isIntersecting);if(visible)startEffects();},{rootMargin:'150px'});observer.observe(stage);cleanups.push(()=>observer.disconnect());}
 const update=()=>{stopEffects();if(!doc.hidden&&!root.hidden)startEffects();else stopPreview();};
 listen(preference,'change',update);listen(compact,'change',update);listen(doc,'visibilitychange',update);listen(win,'pagehide',()=>{stopEffects();stopPreview();});listen(win,'pageshow',()=>startEffects());
 let mutation=null;
 if(win.MutationObserver){mutation=new win.MutationObserver(()=>{if(root.hidden||!root.contains(stage)){stopEffects();stopPreview();}else startEffects();});mutation.observe(root,{attributes:true,attributeFilter:['hidden'],childList:true});cleanups.push(()=>mutation.disconnect());}
 const engage=()=>{engaged=true;startEffects();};
 listen(win,'scroll',engage,{passive:true});listen(stage,'pointerdown',engage,{passive:true});listen(stage,'focusin',engage);
 return ()=>{if(disposed)return;disposed=true;stopEffects();stopPreview();for(const cleanup of cleanups)cleanup();};
}

function createPaperScene({THREE:T,canvas,context,win}){
 const renderer=new T.WebGLRenderer({canvas,context,alpha:true,antialias:true,powerPreference:'low-power'});
 renderer.setPixelRatio(Math.min(win.devicePixelRatio||1,1.4));renderer.outputColorSpace=T.SRGBColorSpace;
 const scene=new T.Scene(),camera=new T.PerspectiveCamera(39,1,.1,60);camera.position.set(0,0,12);
 scene.add(new T.AmbientLight(0xffffff,1.4));const light=new T.DirectionalLight(0xfff9df,1.6);light.position.set(-3,6,8);scene.add(light);
 const fans=[],resources=[],progress={value:0};
 function fan(x,y,scale,rotation){
  const group=new T.Group();group.position.set(x,y,0);group.scale.setScalar(scale);group.rotation.set(-.3,-.4,rotation);scene.add(group);fans.push(group);
  for(let n=0;n<7;n++){
   const geometry=new T.PlaneGeometry(1.95,2.9,24,6),positions=geometry.attributes.position;
   for(let i=0;i<positions.count;i++){
    const px=positions.getX(i),py=positions.getY(i);
    positions.setZ(i,Math.pow((px+.975)/1.95,2)*(.65+n*.03)+Math.sin(py*1.1)*.07);
   }
   geometry.computeVertexNormals();
   const material=new T.MeshStandardMaterial({color:new T.Color(n%2?'#c5d5b1':'#a4ba8b'),roughness:.87,metalness:0,side:T.DoubleSide});
   const page=new T.Mesh(geometry,material);page.position.set(.3+n*.05,0,n*.055);page.rotation.z=(n-3)*.18;page.rotation.y=(n-3)*.08;
   group.add(page);resources.push(geometry,material);
  }
 }
 fan(4,1.1,1.05,-.45);fan(-4.8,-1.1,.69,2.8);
 function render(){
  if(win.document.hidden)return;
  fans[0].rotation.y=-.4+progress.value*.55;fans[0].rotation.z=-.45-progress.value*.3;fans[1].rotation.z=2.8+progress.value*.5;
  renderer.render(scene,camera);
 }
 function resize(){const box=canvas.getBoundingClientRect();if(!box.width||!box.height)return;renderer.setSize(box.width,box.height,false);camera.aspect=box.width/box.height;camera.updateProjectionMatrix();render();}
 const observer=new win.ResizeObserver(resize);observer.observe(canvas);resize();canvas.parentElement.classList.add('is-ready');
 const lost=()=>canvas.parentElement.classList.remove('is-ready');canvas.addEventListener('webglcontextlost',lost);
 return {progress,render,dispose(){observer.disconnect();canvas.removeEventListener('webglcontextlost',lost);canvas.parentElement.classList.remove('is-ready');for(const resource of resources)resource.dispose();renderer.dispose();}};
}
if(typeof document!=='undefined')mountHomeExperience(document.getElementById('home-view'));

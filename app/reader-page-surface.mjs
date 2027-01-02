import {createPageTurn,leafSegments,leafDragProgress,shouldCommitPageTurn,withinPaperSnapshotBudget} from './reader-page-turn.mjs';

// Paper styling belongs to the requested page mode, outside scroll startup.
let stylesReady=true;
const styleDocument=globalThis.document;
if(styleDocument?.head&&!styleDocument.querySelector('link[data-reader-paper]')){
  stylesReady=await new Promise(resolve=>{
    const link=styleDocument.createElement('link');link.rel='stylesheet';link.href='/reader-paper.css';link.dataset.readerPaper='';
    link.addEventListener('load',()=>resolve(true),{once:true});link.addEventListener('error',()=>{link.remove();resolve(false);},{once:true});styleDocument.head.append(link);
  });
}

// Temporary visual copies never own a passage, selection, or reading position.
export default function mountReaderPageSurface({document,viewport,text,getGeometry,isBlocked=()=>false,onTurn}){
  const view=document.defaultView,host=viewport.parentElement;
  if(!document.createElement||!text.cloneNode||!host?.append)return {turn:onTurn,sync(){},cancel(){},dispose(){}};
  let disposed=false,presentation=null,warm=null,drag=null,ignoreClickUntil=0;
  const removers=[],handles=[];
  const selected=()=>!!view.getSelection()?.toString();
  const blocked=()=>disposed||document.hidden||isBlocked()||selected();
  const reduced=()=>!!view.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
  const listen=(node,event,fn,options)=>{node.addEventListener(event,fn,options);removers.push(()=>node.removeEventListener(event,fn,options));};
  const pageWidth=()=>{
    const rect=host.getBoundingClientRect?.();
    const columns=getGeometry()?.columns===2?2:1;
    return Math.max(1,(rect?.width??host.clientWidth??1)/columns);
  };
  const clear=()=>{
    if(presentation?.frame!=null)view.cancelAnimationFrame(presentation.frame);
    presentation?.root.remove();presentation=null;
    host.removeAttribute('data-paper-turning');host.removeAttribute('data-paper-dragging');
    scheduleWarm();
  };
  function copyAt(container,offset,shape){
    const copy=text.cloneNode(true);copy.removeAttribute('id');
    for(const node of copy.querySelectorAll('[id],[data-id],[autofocus]')){node.removeAttribute('id');node.removeAttribute('data-id');node.removeAttribute('autofocus');}
    copy.classList.add('paper-turn-text');
    Object.assign(copy.style,{position:'absolute',left:-offset+'px',top:shape.top+'px',width:shape.width+'px',height:shape.height+'px',columnCount:String(shape.columns),columnGap:shape.gap+'px',columnFill:'auto',margin:'0',transform:'none'});
    container.append(copy);
  }
  function draw(progress,direction){
    if(!presentation)return;
    const {strips,width,origin}=presentation;
    for(const [i,part] of leafSegments(progress,width,strips.length,direction).entries()){
      strips[i].style.transform='translate3d('+(origin+part.x)+'px,0,'+(part.z+.5)+'px) rotateY('+part.angle+'deg)';
      strips[i].style.setProperty('--paper-turn-light',String(Math.sin(progress*Math.PI)*(.03+Math.abs(i/strips.length-.5)*.12)));
    }
  }
  function snapshotGeometry(direction){
    const geometry=getGeometry();
    if(!geometry||!geometry.active||geometry.page+direction<0||geometry.page+direction>=geometry.count||!stylesReady||reduced())return null;
    if(!withinPaperSnapshotBudget(text.querySelectorAll('*').length,text.textContent.length))return null;
    const bounds=viewport.getBoundingClientRect(),paper=host.getBoundingClientRect();
    const outer=bounds.left-paper.left,width=geometry.columns===2?bounds.width/2+outer:paper.width;
    if(!width||!viewport.clientHeight)return null;
    return {geometry,bounds,paper,outer,width};
  }
  function snapshotKey(direction,snapshot){
    const {geometry,bounds,paper,outer,width}=snapshot;
    return [direction,geometry.page,geometry.count,geometry.columns,geometry.gap,geometry.step,
      bounds.left,bounds.top,bounds.width,bounds.height,viewport.clientHeight,
      paper.left,paper.top,paper.width,paper.height,outer,width,
      text.childElementCount,text.textContent.length].join('|');
  }
  function buildPresentation(direction,snapshot){
    const {geometry,bounds,paper,outer,width}=snapshot;
    const origin=geometry.columns===2?bounds.width/2:direction===1?-outer:bounds.width+outer;
    const frontStart=direction===1?origin:origin-width;
    const backStart=geometry.columns===2?(direction===1?-outer:origin):frontStart;
    const destination=geometry.page+direction;
    const root=document.createElement('div');root.className='paper-turn-layer';root.inert=true;root.setAttribute('aria-hidden','true');
    Object.assign(root.style,{left:outer+'px',top:'0',width:bounds.width+'px',height:paper.height+'px'});
    const shape={width:bounds.width,height:viewport.clientHeight,top:bounds.top-paper.top,columns:geometry.columns,gap:geometry.gap};
    const peek=document.createElement('div');peek.className='paper-turn-peek';
    const peekStart=geometry.columns===2?(direction===1?origin:-outer):-outer;
    Object.assign(peek.style,{left:peekStart+'px',width:width+'px'});copyAt(peek,destination*geometry.step+peekStart,shape);root.append(peek);
    // Keep the other half of the original spread beneath the moving leaf.
    if(geometry.columns===2){
      const fixed=document.createElement('div');fixed.className='paper-turn-peek';
      const fixedStart=direction===1?-outer:origin;
      Object.assign(fixed.style,{left:fixedStart+'px',width:width+'px'});
      copyAt(fixed,geometry.page*geometry.step+fixedStart,shape);root.append(fixed);
    }
    const strips=[],count=4,stripWidth=width/count;
    for(let i=0;i<count;i++){
      const strip=document.createElement('div');strip.className='paper-turn-strip';strip.style.width=(stripWidth+.6)+'px';
      const front=document.createElement('div'),back=document.createElement('div');front.className='paper-turn-face';back.className='paper-turn-face';
      const frontOffset=direction===1?frontStart+i*stripWidth:frontStart+width-(i+1)*stripWidth;
      const backOffset=direction===1?backStart+width-(i+1)*stripWidth:backStart+i*stripWidth;
      front.style.transform=direction===1?'none':'rotateY(180deg)';back.style.transform=direction===1?'rotateY(180deg)':'none';
      copyAt(front,geometry.page*geometry.step+frontOffset,shape);copyAt(back,destination*geometry.step+backOffset,shape);
      strip.append(front,back);root.append(strip);strips.push(strip);
    }
    return {root,strips,width,origin,direction};
  }
  function warmDirection(direction){
    if(disposed||presentation||reduced())return null;
    const snapshot=snapshotGeometry(direction);if(!snapshot)return null;
    const key=snapshotKey(direction,snapshot);
    if(warm?.key===key)return warm.presentation;
    const built=buildPresentation(direction,snapshot);if(!built)return null;
    warm={key,presentation:built};return built;
  }
  function scheduleWarm(){
    if(disposed||presentation||warm||reduced())return;
    const run=()=>{if(!disposed&&!presentation)warmDirection(1);};
    if(view.requestIdleCallback)view.requestIdleCallback(run,{timeout:150});
    else if(view.setTimeout)view.setTimeout(run,0);
  }
  function prepare(direction){
    if(presentation)return true;
    const snapshot=snapshotGeometry(direction);
    if(!snapshot)return false;
    const key=snapshotKey(direction,snapshot);
    let built=null;
    if(warm?.key===key){built=warm.presentation;warm=null;}
    else built=buildPresentation(direction,snapshot);
    if(!built)return false;
    presentation=built;draw(0,direction);
    if(built.root.parentElement!==host)host.append(built.root);
    host.setAttribute('data-paper-turning','true');return true;
  }
  const motion=createPageTurn({requestFrame:fn=>view.requestAnimationFrame(fn),cancelFrame:id=>view.cancelAnimationFrame(id),reducedMotion:()=>reduced()||!presentation,
    onPaint:state=>{if(!state.active)clear();else draw(state.progress,state.direction);}});
  function cancel(){
    const previous=drag;drag=null;
    host.removeAttribute('data-paper-dragging');
    if(previous)ignoreClickUntil=(view.performance?.now?.()||previous.time)+500;
    if(previous?.node.hasPointerCapture?.(previous.id))previous.node.releasePointerCapture(previous.id);
    warm=null;
    motion.cancel();clear();
  }
  function animateCopy(copy,direction,from,to,duration){
    if(!copy){clear();return;}
    if(presentation!==copy)return;
    if(reduced()||!Number.isFinite(duration)||duration<=0){clear();return;}
    const start=view.performance.now(),span=Math.max(1,duration);
    const paint=time=>{
      if(presentation!==copy)return;
      const t=Math.max(0,Math.min(1,(time-start)/span));
      draw(from+(to-from)*(t*t*(3-2*t)),direction);
      if(t>=1){clear();return;}
      copy.frame=view.requestAnimationFrame(paint);
    };
    copy.frame=view.requestAnimationFrame(paint);
  }
  // Commit the logical turn now, then let the inert paper finish moving. A new
  // input clears only this visual copy and reads from the already-settled page.
  function commitVisual(direction,source,fromProgress=0){
    if(blocked()){motion.cancel();clear();return false;}
    const copy=presentation;
    if(!copy){
      motion.cancel();clear();
      return onTurn(direction,source);
    }
    presentation=null;
    motion.cancel();
    copy.root.remove();host.removeAttribute('data-paper-turning');host.removeAttribute('data-paper-dragging');
    const committed=onTurn(direction,source);
    if(!committed||reduced()){if(copy.root.parentElement)copy.root.remove();return committed;}
    presentation=copy;host.append(copy.root);host.setAttribute('data-paper-turning','true');
    const from=Math.max(0,Math.min(1,Number(fromProgress)||0));
    animateCopy(copy,direction,from,1,Math.max(60,Math.round(320*(1-from))));
    return true;
  }
  // Discrete input owns the logical turn synchronously. Animate only the
  // inert copy so an immediate second press cannot coalesce or undo a turn.
  function keyboardTurn(direction,source){
    if(blocked())return false;
    const g=getGeometry();if(!g?.active)return false;
    const interrupted=!!presentation;
    cancel();
    if(interrupted||!prepare(direction))return onTurn(direction,source);
    return commitVisual(direction,source,0);
  }
  function turn(direction,provenance={}){
    if(blocked())return false;
    const g=getGeometry();if(!g?.active)return false;
    return keyboardTurn(direction,{trusted:provenance.trusted===true});
  }
  for(const direction of [-1,1]){
    const node=document.createElement('button');node.type='button';node.className='paper-turn-handle '+(direction===1?'is-next':'is-previous');
    node.setAttribute('aria-labelledby',direction===1?'page-next':'page-previous');node.setAttribute('aria-controls','chapter-text');
    node.addEventListener('click',event=>{if(event.detail&&event.timeStamp<ignoreClickUntil)return;turn(direction,{trusted:event.isTrusted===true});});
    listen(node,'pointerdown',event=>{
      if(event.button!==0||event.isPrimary===false||blocked())return;
      const g=getGeometry();if(!g?.active||!(direction===1?g.next:g.previous))return;
      if(presentation||motion.active){motion.cancel();clear();}
      prepare(direction);
      event.preventDefault();const current=motion.grab(direction);if(!current)return;
      const width=presentation?.width||pageWidth();
      host.setAttribute('data-paper-dragging','true');
      drag={node,id:event.pointerId,originX:event.clientX,time:event.timeStamp,width,direction:current.direction,progress:current.progress,distance:0,velocity:0,moved:false,trusted:event.isTrusted===true};node.setPointerCapture(event.pointerId);
    });
    listen(node,'pointermove',event=>{
      if(!drag||drag.id!==event.pointerId)return;if(blocked()){cancel();return;}
      const distance=(drag.originX-event.clientX)*drag.direction;if(Math.abs(distance)>4)drag.moved=true;
      const dt=Math.max(8,event.timeStamp-drag.time)/1000,width=drag.width;
      const progress=leafDragProgress(distance,width);
      drag.velocity=(distance-drag.distance)/dt;
      const progressVelocity=(progress-drag.progress)/dt;
      drag.distance=distance;drag.time=event.timeStamp;drag.progress=progress;
      motion.drag(progress,progressVelocity);
    });
    function release(event,cancelled){
      if(!drag||drag.id!==event.pointerId)return;const previous=drag;drag=null;ignoreClickUntil=event.timeStamp+500;
      host.removeAttribute('data-paper-dragging');
      if(node.hasPointerCapture(event.pointerId))node.releasePointerCapture(event.pointerId);
      const source={trusted:!cancelled&&previous.trusted&&event.isTrusted===true};
      if(blocked()||cancelled){
        if(presentation&&!reduced())motion.settle(0);else{motion.cancel();clear();}
        return;
      }
      const elapsed=event.timeStamp-previous.time;
      const velocity=elapsed>100?0:previous.velocity;
      const commit=!previous.moved||shouldCommitPageTurn({distance:previous.distance,width:previous.width,velocity,ended:true});
      if(!commit){
        if(presentation&&!reduced())motion.settle(0);else{motion.cancel();clear();}
        return;
      }
      commitVisual(previous.direction,source,previous.moved?previous.progress:0);
    }
    listen(node,'pointerenter',()=>{if(!drag)warmDirection(direction);});
    listen(node,'pointerup',event=>release(event,false));listen(node,'pointercancel',event=>release(event,true));listen(node,'lostpointercapture',event=>release(event,true));
    host.append(node);handles.push({node,direction});
  }
  listen(document,'selectionchange',()=>{if(selected())cancel();});listen(document,'visibilitychange',()=>{if(document.hidden)cancel();});
  for(const event of ['reader:jump','reader:chapter','reader:ready','reader:session-changed','reader:page','reader:layout'])listen(document,event,cancel);
  listen(view,'pagehide',cancel);
  listen(document,'keydown',event=>{
    if(event.key==='Escape'&&presentation){event.preventDefault();cancel();return;}
  });
  const sync=()=>{const g=getGeometry();for(const {node,direction} of handles){node.hidden=!g?.active;node.disabled=!g?.active||(direction===1?!g.next:!g.previous);}scheduleWarm();};
  sync();
  return {turn,keyboardTurn,cancel,sync,dispose(){if(disposed)return;cancel();disposed=true;warm?.presentation.root.remove();warm=null;motion.dispose();for(const remove of removers)remove();for(const {node}of handles)node.remove();}};
}

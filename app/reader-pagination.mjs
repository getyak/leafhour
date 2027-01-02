import {t,onUiLocaleChange} from './ui-locale.mjs';
import {mountReaderPageInputs,fragmentProgress,visiblePageAnchor,measurePageGeometry,visiblePageRect,pageRestorePoint,capturePagedReadingLayerAnchor} from './reader-page-inputs.mjs';
export {pageKeyDirection,pageGeometry,fragmentProgress,fragmentIndex} from './reader-page-inputs.mjs';
export {captureParagraphAnchor,paragraphScrollDelta,captureReadingLayerAnchor,scrollAnchorTarget,attachOriginalReadingPoint,originalSourceCharacterOffset,attachReadingLocator} from './reader-page-inputs.mjs';
export function mountReaderPagination({document,onScrollKey,onShortcuts,isBlocked=()=>false,onTurn=()=>{},onBoundary=()=>false,hasBoundary=()=>false}){
  const view=document.defaultView,viewport=document.getElementById('reading-pages'),text=document.getElementById('chapter-text'),end=document.getElementById('page-end'),controls=document.getElementById('page-turner'),previous=document.getElementById('page-previous'),next=document.getElementById('page-next'),label=document.getElementById('page-position');
  let active=false,page=0,acceptedScrollLeft=0,lastAnchor,resizeFrame,resizeEpoch=0,pointerFocus=false,pageLabel,disposed=false;
  const inputs=mountReaderPageInputs({document,onScrollKey,onShortcuts,viewport,text,getGeometry:()=>active?{...geometry(),page,active,previous:!previous.disabled,next:!next.disabled}:null,isBlocked,onTurn:commitTurn});
  const cancelResize=()=>{resizeEpoch++;view.cancelAnimationFrame(resizeFrame);inputs.cancel();};
  const listeners=[];
  const listen=(target,name,fn,options)=>{const owned=event=>{if(!disposed)fn(event);};target.addEventListener(name,owned,options);listeners.push(()=>target.removeEventListener(name,owned,options));};
  // Locale publication reads only the last measured UI descriptor. Measuring
  // columns or restoring anchors here would disturb an active text selection.
  function updateLabels(){if(!disposed&&pageLabel)label.textContent=t(pageLabel.id,pageLabel.params);}
  const offLocale=onUiLocaleChange(updateLabels);
  const geometry=()=>measurePageGeometry(view,text,viewport);
  function sync(){
    if(!active){inputs.sync();return;}
    text.style.setProperty?.('--paper-page-height',viewport.clientHeight+'px');
    const {step,count,columns}=geometry();end.style.left=((count-1)*step+viewport.clientWidth-1)+'px';page=Math.max(0,Math.min(count-1,Math.round(viewport.scrollLeft/step)));
    const chapterEnd=page===count-1;
    controls.dataset.chapterEnd=String(chapterEnd);
    previous.disabled=page===0&&!hasBoundary(-1);next.disabled=chapterEnd&&!hasBoundary(1);
    inputs.sync();
    pageLabel={id:columns===2?'reader.pages.spread':'reader.pages.single',params:{page:page+1,count}};updateLabels();
  }
  const visibleAnchor=()=>active?visiblePageAnchor(text,viewport):null;
  function setPageOffset(left){
    viewport.scrollLeft=left;
    acceptedScrollLeft=viewport.scrollLeft;
  }
  function syncPosition(){
    const moved=Math.abs(viewport.scrollLeft-acceptedScrollLeft)>.5;
    sync();
    if(active&&moved){
      acceptedScrollLeft=viewport.scrollLeft;
      lastAnchor=visibleAnchor();
    }
  }
  function anchor(){return active?(lastAnchor||visibleAnchor()):null;}
  const visibleRect=node=>visiblePageRect(viewport,node);
  function revealRect(rect,passageId){
    if(!active||!rect)return false;const node=document.getElementById(passageId);if(!node)return false;
    const rects=[...node.getClientRects()],index=rects.findIndex(r=>rect.left>=r.left-.5&&rect.left<r.right+.5);if(index<0)return false;
    restore({passageId,offset:rect.top,withinParagraph:fragmentProgress(rects,index)});return true;
  }
  function restore(position){
    cancelResize();
    if(!active||!position)return;const node=document.getElementById(position.passageId);if(!node||!text.contains(node))return;
    const target=pageRestorePoint(node,viewport,position,geometry);if(!target)return;
    sync();setPageOffset(target.left);sync();lastAnchor=target.anchor;
  }
  function turn(direction,source={}){
    // Paging remains immediate if its optional visual module is still loading.
    return inputs.turn(direction,source);
  }
  function commitTurn(direction,source={}){
    if(!active||isBlocked()||view.getSelection()?.toString())return false;
    cancelResize();
    const {count,step}=geometry(),target=page+direction;
    if(target<0||target>=count){if(!onBoundary(direction,{trusted:source.trusted===true}))return false;sync();return true;}
    page=target;setPageOffset(page*step);sync();lastAnchor=visibleAnchor();
    if(text.contains(document.activeElement))document.getElementById('book-page').focus({preventScroll:true});
    onTurn({trusted:source.trusted===true});return true;
  }
  listen(previous,'click',event=>turn(-1,{trusted:event.isTrusted===true}));listen(next,'click',event=>turn(1,{trusted:event.isTrusted===true}));
  // Native scrolling may be observed first by a layout or scroll event.
  listen(viewport,'scroll',syncPosition,{passive:true});
  listen(document,'reader:layout',syncPosition);
  listen(document,'reader:continuation-ready',syncPosition);
  listen(text,'pointerdown',event=>{if(active){pointerFocus=true;try{event.target.closest('.passage')?.focus({preventScroll:true});}finally{pointerFocus=false;}}});
  listen(text,'focusin',event=>{
    if(!active||pointerFocus||!event.target.matches('.passage'))return;
    const rects=[...event.target.getClientRects()],visible=visibleRect(event.target),index=visible?rects.findIndex(r=>r.left===visible.left&&r.top===visible.top):0;
    restore({passageId:event.target.dataset.id,...(visible?{offset:visible.top,withinParagraph:fragmentProgress(rects,index)}:{})});onTurn({trusted:false});
  });
  const observer=new view.ResizeObserver(()=>{
    if(!active||disposed)return;
    cancelResize();
    const epoch=resizeEpoch,offset=viewport.scrollLeft;
    const position=Math.abs(offset-acceptedScrollLeft)>.5?visibleAnchor():lastAnchor;
    resizeFrame=view.requestAnimationFrame(()=>{
      if(disposed||!active||epoch!==resizeEpoch)return;
      if(Math.abs(viewport.scrollLeft-offset)>.5){
        syncPosition();return;
      }
      restore(position);sync();
    });
  });observer.observe(viewport);
  for(const event of ['reader:jump','reader:chapter','reader:ready','reader:session-changed','reader:page'])listen(document,event,cancelResize);
  return {
    get active(){return active;},anchor,restore,sync,visibleRect,revealRect,
    translationGeometry(){return active?{...geometry(), page, bounds:viewport.getBoundingClientRect()}:null;},
    captureLayer(position,mode){
      const current=Math.abs(viewport.scrollLeft-acceptedScrollLeft)>.5?visibleAnchor()||position:position;
      return capturePagedReadingLayerAnchor(text,viewport,current,mode);
    },
    update(state){
      if(disposed)return;
      cancelResize();
      const enabled=state.pageLayout==='spread'&&state.mode!=='parallel';
      if(enabled!==active){active=enabled;document.body.dataset.paginated=String(active);controls.hidden=!active;end.hidden=!active;setPageOffset(0);page=0;lastAnchor=null;if(active)view.scrollTo(0,0);}
      document.getElementById('page-layout').value=state.pageLayout;
      document.getElementById('page-layout-setting').hidden=state.mode==='parallel';document.getElementById('page-layout-hint').hidden=state.mode==='parallel';sync();
    },
    last(){if(!active)return;cancelResize();sync();setPageOffset((geometry().count-1)*geometry().step);sync();lastAnchor=visibleAnchor();},
    unmount(){if(disposed)return;disposed=true;active=false;inputs.dispose();offLocale();observer.disconnect?.();view.cancelAnimationFrame(resizeFrame);for(const release of listeners)release();listeners.length=0;}
  };
}

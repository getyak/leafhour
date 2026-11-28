import {captureParagraphAnchor,paragraphScrollDelta} from './paragraph-anchor.mjs';
export {captureParagraphAnchor,paragraphScrollDelta};

const scrollPassage=(text,anchor)=>text.querySelector('[data-id="'+anchor.passageId+'"]');
const readingLayers=passage=>[...(passage?.querySelectorAll('p[data-reading-layer]')||[])];

export function captureReadingLayerAnchor(text,anchor,threshold,mode){
  if(!anchor)return anchor;
  const required=mode==='en'?'original':mode==='zh'?'translation':null;
  for(const node of readingLayers(scrollPassage(text,anchor))){
    const kind=node.dataset.readingLayer;
    if(required&&kind!==required||node.closest('[hidden]'))continue;
    const bounds=node.getBoundingClientRect();
    if(bounds.height>0&&bounds.top<=threshold&&bounds.bottom>threshold){
      return {...anchor,readingLayer:{kind,lang:node.lang,variant:node.dataset.variant,position:captureParagraphAnchor(bounds,threshold)}};
    }
  }
  return anchor;
}

export function scrollAnchorTarget(text,anchor){
  const passage=scrollPassage(text,anchor),layer=anchor.readingLayer;
  const shared=layer&&readingLayers(passage).find(node=>node.dataset.readingLayer===layer.kind&&node.lang===layer.lang&&
    (layer.kind==='original'||node.dataset.variant===layer.variant)&&!node.closest('[hidden]')&&node.getBoundingClientRect().height>0);
  return shared?{node:shared,position:layer.position}:{node:passage,position:anchor};
}

// Columns fragment the existing, selectable text. Paragraph IDs and content stay intact.
export function pageGeometry({width,scrollWidth,gap}){
  const step=width+gap;
  return {step,count:Math.max(1,Math.ceil((scrollWidth-width-.5)/step)+1)};
}
const totalHeight=rects=>rects.reduce((sum,r)=>sum+r.height,0);
export const overlapsPage=(rect,bounds)=>rect.right>bounds.left+1&&rect.left<bounds.right-1;
export function fragmentProgress(rects,index){const total=totalHeight(rects);return total?totalHeight(rects.slice(0,index))/total:0;}
export function fragmentIndex(rects,progress=0){
  const target=totalHeight(rects)*progress;let height=0;
  for(let i=0;i<rects.length;i++){height+=rects[i].height;if(height>target+.5)return i;}
  return Math.max(0,rects.length-1);
}

export function visiblePageAnchor(text,viewport){
  const bounds=viewport.getBoundingClientRect();
  for(const node of text.querySelectorAll('.passage')){
    const rects=[...node.getClientRects()],index=rects.findIndex(r=>overlapsPage(r,bounds)&&r.bottom>bounds.top&&r.top<bounds.bottom);
    if(index<0)continue;
    return {passageId:node.dataset.id,offset:rects[index].top,...(index?{withinParagraph:fragmentProgress(rects,index)}:{})};
  }
  return null;
}

export function measurePageGeometry(view,text,viewport){
  const style=view.getComputedStyle(text),gap=parseFloat(style.columnGap)||0,columns=Number(style.columnCount)||1;
  return {...pageGeometry({width:viewport.clientWidth,scrollWidth:text.scrollWidth,gap}),gap,columns};
}

export function visiblePageRect(viewport,node){
  const bounds=viewport.getBoundingClientRect();
  return [...node.getClientRects()].find(rect=>overlapsPage(rect,bounds))||null;
}

export function pageRestorePoint(node,viewport,position,geometry){
  const rects=[...node.getClientRects()],rect=rects[fragmentIndex(rects,position.withinParagraph)];
  if(!rect)return null;
  const {step,count}=geometry(),left=rect.left-viewport.getBoundingClientRect().left+viewport.scrollLeft;
  return {
    left:Math.max(0,Math.min(count-1,Math.floor((left+.5)/step)))*step,
    anchor:{passageId:position.passageId,offset:Number.isFinite(position.offset)?position.offset:rect.top,...(position.withinParagraph!==undefined?{withinParagraph:position.withinParagraph}:{})}
  };
}

export function pageKeyDirection(event,{blocked=false,selection=''}={}){
  if(blocked||selection||event.defaultPrevented||event.isComposing||event.metaKey||event.ctrlKey||event.altKey||event.shiftKey||event.target?.isContentEditable||event.target?.closest?.('input,textarea,select,a,.source-preformatted,[role=tab],[role=menu],[contenteditable=true]'))return 0;
  return event.key==='ArrowRight'?1:event.key==='ArrowLeft'?-1:0;
}

// Basic input remains available even when the optional visual assets fail.
export function mountReaderPageInputs({document,viewport,text,getGeometry,isBlocked=()=>false,onTurn,loadSurface=()=>import('./reader-page-surface.mjs')}){
  let surface,loading=false,disposed=false;
  function turn(direction,provenance={}){
    if(disposed||!getGeometry()?.active||isBlocked()||document.defaultView.getSelection()?.toString())return false;
    const source={trusted:provenance.trusted===true};return surface?surface.turn(direction,source):onTurn(direction,source);
  }
  const key=event=>{
    const direction=pageKeyDirection(event,{blocked:disposed||!getGeometry()?.active||isBlocked(event.target),selection:document.defaultView.getSelection()?.toString()});
    if(direction){event.preventDefault();turn(direction,{trusted:event.isTrusted===true});}
  };
  document.addEventListener('keydown',key);
  async function enhance(){
    if(loading||surface||disposed)return;loading=true;
    try{const mount=(await loadSurface()).default;if(!disposed){surface=mount({document,viewport,text,getGeometry,isBlocked,onTurn});surface.sync();}}
    catch{}finally{loading=false;}
  }
  return {turn,cancel:()=>surface?.cancel(),sync(){surface?.sync();if(getGeometry()?.active)enhance();},dispose(){if(disposed)return;disposed=true;document.removeEventListener('keydown',key);surface?.dispose();}};
}

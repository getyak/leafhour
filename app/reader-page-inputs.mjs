import {captureParagraphAnchor,paragraphScrollDelta,textRange} from './paragraph-anchor.mjs';
import {locatorTargetLanguage,passageLayerText,readingContextMatches,sha256Hex} from './reading-locator.mjs';
export {captureParagraphAnchor,paragraphScrollDelta};

const scrollPassage=(text,anchor)=>text.querySelector('[data-id="'+anchor.passageId+'"]');
const readingLayers=passage=>[...(passage?.querySelectorAll('p[data-reading-layer]')||[])].filter(node=>!node.closest('[hidden]'));
const requestedLayers=(passage,mode)=>{
  const required=mode==='en'?'original':mode==='zh'?'translation':null;
  return readingLayers(passage).filter(node=>!required||node.dataset.readingLayer===required);
};
const withReadingLayer=(anchor,node,position,textPoint)=>{const target=node.dataset.translationTarget||'zh';return {...anchor,readingLayer:{kind:node.dataset.readingLayer,lang:node.lang,variant:node.dataset.variant,...(node.dataset.readingLayer==='translation'&&target!=='zh'?{targetLanguage:target}:{}),position,...(textPoint?{textPoint}:{})}};};
const readingTextSample=(text,offset)=>text.slice(Math.max(0,offset-12),offset+12);

function characterStart(text,offset){
  const previous=text.charCodeAt(offset-1),current=text.charCodeAt(offset);
  return previous>=0xD800&&previous<=0xDBFF&&current>=0xDC00&&current<=0xDFFF?offset-1:offset;
}

function textPointRect(node,text,offset){
  const document=node.ownerDocument;
  if(!document?.createRange||!document.createTreeWalker)return null;
  const start=characterStart(text,offset),length=text.codePointAt(start)>0xFFFF?2:1;
  const range=textRange(document,node,start,start+length);
  const rects=[...(range?.getClientRects?.()||[])];
  return rects.find(rect=>rect.width>0&&rect.height>0)||rects[0];
}

function captureTextPoint(node,after,inside=()=>true){
  if(!node.ownerDocument?.createRange)return null;
  const text=node.textContent;
  let start=0,end=text.length;
  while(start<end){
    const mid=Math.floor((start+end)/2),rect=textPointRect(node,text,mid);
    if(!rect)return null;
    if(after(rect))end=mid;else start=mid+1;
  }
  if(start===text.length)return null;
  const offset=characterStart(text,start),rect=textPointRect(node,text,offset);
  return rect&&inside(rect)?{offset,sample:readingTextSample(text,offset)}:null;
}

function restoreTextPoint(node,point){
  if(!point||!Number.isSafeInteger(point.offset)||point.offset<0||!node.ownerDocument?.createRange)return null;
  const text=node.textContent;
  if(point.offset>=text.length||readingTextSample(text,point.offset)!==point.sample)return null;
  return textPointRect(node,text,point.offset);
}
const sameReadingLayer=(node,layer)=>layer&&node.dataset.readingLayer===layer.kind&&node.lang===layer.lang&&
  (layer.kind==='original'||(node.dataset.variant===layer.variant&&(node.dataset.translationTarget||'zh')===(layer.targetLanguage||'zh')));
const matchingLayer=(passage,layer)=>layer&&readingLayers(passage).find(node=>sameReadingLayer(node,layer)&&node.getBoundingClientRect().height>0);

export function attachOriginalReadingPoint(text,anchor,original,mode){
  const offset=anchor?.sourceCharacterOffset;
  if(anchor?.readingLayer||!Number.isSafeInteger(offset)||offset<0||typeof original!=='string'||!original.length)return anchor;
  const node=requestedLayers(scrollPassage(text,anchor),mode)
    .find(layer=>layer.dataset.readingLayer==='original'&&layer.textContent===original);
  if(!node)return anchor;
  let scalar=0,utf16=0,last=0;
  for(const character of original){
    if(scalar===offset)break;
    last=utf16;
    utf16+=character.length;
    scalar++;
  }
  if(scalar!==offset)return anchor;
  if(utf16===original.length)utf16=last;
  return withReadingLayer(anchor,node,{offset:anchor.offset,withinParagraph:anchor.withinParagraph},
    {offset:utf16,sample:readingTextSample(original,utf16)});
}

export function originalSourceCharacterOffset(text,anchor,original){
  const layer=anchor?.readingLayer,point=layer?.textPoint;
  if(layer?.kind!=='original'||!Number.isSafeInteger(point?.offset)||point.offset<0||typeof original!=='string'||point.offset>=original.length)return undefined;
  const node=matchingLayer(scrollPassage(text,anchor),layer);
  if(!node||node.textContent!==original||readingTextSample(original,point.offset)!==point.sample)return undefined;
  const end=characterStart(original,point.offset);
  let scalar=0,utf16=0;
  for(const character of original){
    if(utf16===end)return scalar;
    utf16+=character.length;
    scalar++;
  }
  return undefined;
}

function captureScrollTextPoint(node,threshold,preferred){
  // A wider scroll line can start on the previous paper page.
  const rect=preferred&&restoreTextPoint(node,preferred);
  return rect?.top<=threshold+1&&rect.bottom>threshold?preferred:captureTextPoint(node,rect=>rect.bottom>threshold);
}

export function captureReadingLayerAnchor(text,anchor,threshold,mode,precise=false,preferred){
  if(!anchor)return anchor;
  for(const node of requestedLayers(scrollPassage(text,anchor),mode)){
    const bounds=node.getBoundingClientRect();
    if(bounds.height>0&&bounds.top<=threshold&&bounds.bottom>threshold){
      const previous=preferred?.passageId===anchor.passageId&&sameReadingLayer(node,preferred.readingLayer)?preferred.readingLayer.textPoint:null;
      const point=precise?captureScrollTextPoint(node,threshold,previous):null;
      return withReadingLayer(anchor,node,captureParagraphAnchor(bounds,threshold),point);
    }
  }
  return anchor;
}

export function capturePagedReadingLayerAnchor(text,viewport,anchor,mode){
  if(!anchor)return anchor;
  const bounds=viewport.getBoundingClientRect(),passage=scrollPassage(text,anchor);
  const fragments=[...(passage?.getClientRects()||[])],preferred=fragments[fragmentIndex(fragments,anchor.withinParagraph)];
  const visible=rect=>overlapsPage(rect,bounds)&&rect.bottom>bounds.top&&rect.top<bounds.bottom;
  for(const node of requestedLayers(passage,mode)){
    const rects=[...node.getClientRects()];
    let index=preferred?rects.findIndex(rect=>visible(rect)&&overlapsPage(rect,preferred)):-1;
    if(index<0)index=rects.findIndex(visible);
    if(index>=0){
      const fragment=rects[index];
      const point=captureTextPoint(node,rect=>rect.left>=fragment.left-.5,rect=>overlapsPage(rect,fragment));
      return withReadingLayer(anchor,node,{offset:fragment.top,withinParagraph:fragmentProgress(rects,index)},point);
    }
  }
  return anchor;
}

export function scrollAnchorTarget(text,anchor){
  const passage=scrollPassage(text,anchor),layer=anchor.readingLayer;
  const shared=matchingLayer(passage,layer);
  if(!shared)return {node:passage,position:anchor};
  const point=restoreTextPoint(shared,layer.textPoint);
  if(!point)return {node:shared,position:layer.position};
  const bounds=shared.getBoundingClientRect(),withinParagraph=Math.max(0,Math.min(1,(point.top-bounds.top)/bounds.height));
  return {node:shared,position:{...layer.position,withinParagraph}};
}


export function attachReadingLocator(text,anchor,passage){
  if(!anchor||anchor.locatorVersion!==2||!passage)return anchor;
  const target=locatorTargetLanguage(anchor)||'zh';
  const canonical=passageLayerText(passage,anchor.layer,target);
  if(canonical===null)return anchor;
  const passageNode=scrollPassage(text,anchor);
  const node=readingLayers(passageNode).find(candidate=>anchor.layer==='original'
    ? candidate.dataset.readingLayer==='original'
    : candidate.dataset.readingLayer==='translation'&&candidate.dataset.variant===anchor.layer&&(candidate.dataset.translationTarget||'zh')===target);
  if(!node||node.textContent!==canonical)return anchor;
  if(!Number.isSafeInteger(anchor.layerOffset)||anchor.layerOffset<0||anchor.layerOffset>canonical.length)return anchor;
  if(sha256Hex(canonical)!==anchor.layerFingerprint||!readingContextMatches(canonical,anchor.layerOffset,anchor.context))return anchor;
  const existing=matchingLayer(passageNode,anchor.readingLayer);
  if(existing&&existing.textContent===canonical)return anchor;
  const current=anchor.readingLayer;
  const readingLayer={kind:anchor.layer==='original'?'original':'translation',lang:node.lang,...(anchor.layer==='original'?{variant:node.dataset.variant??undefined}:{variant:anchor.layer,...(target!=='zh'?{targetLanguage:target}:{})}),position:{offset:Number.isFinite(anchor.offset)?anchor.offset:0,...(Number.isFinite(anchor.withinParagraph)?{withinParagraph:anchor.withinParagraph}:{})},textPoint:{offset:anchor.layerOffset,sample:readingTextSample(canonical,anchor.layerOffset)}};
  return {...anchor,readingLayer};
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
  const layer=matchingLayer(node,position.readingLayer),projected=layer?position.readingLayer.position:position;
  const rects=[...(layer||node).getClientRects()];
  const rect=(layer&&restoreTextPoint(layer,position.readingLayer.textPoint))||rects[fragmentIndex(rects,projected.withinParagraph)];
  if(!rect)return null;
  const {step,count}=geometry(),left=rect.left-viewport.getBoundingClientRect().left+viewport.scrollLeft;
  const anchor={passageId:position.passageId,offset:Number.isFinite(position.offset)?position.offset:rect.top,...(position.withinParagraph!==undefined?{withinParagraph:position.withinParagraph}:{})};
  if(layer){
    // The layer only chooses a column. Save the paragraph’s own fragment so a
    // later resume reaches the same page without an ephemeral layer descriptor.
    const fragments=[...node.getClientRects()],index=fragments.findIndex(candidate=>overlapsPage(candidate,rect));
    if(index>=0){
      anchor.offset=fragments[index].top;
      if(index)anchor.withinParagraph=fragmentProgress(fragments,index);
      else delete anchor.withinParagraph;
    }
  }
  return {left:Math.max(0,Math.min(count-1,Math.floor((left+.5)/step)))*step,anchor};
}

function ownsReadingKeys(event){
  return !event.defaultPrevented&&!event.isComposing&&event.keyCode!==229&&!event.metaKey&&!event.ctrlKey&&!event.altKey
    &&!event.target?.isContentEditable&&!event.target?.closest?.('input,textarea,select,button,summary,a,audio,video,dialog,[popover],.source-preformatted,[role=tab],[role=menu],[role=button],[role=slider],[role=textbox],[contenteditable=true]');
}

export function pageKeyDirection(event,{blocked=false,selection=''}={}){
  return blocked||selection||!ownsReadingKeys(event)?0:directionForKey(event);
}

function directionForKey(event){
  if(event.key===' ')return event.shiftKey?-1:1;
  if(event.shiftKey)return 0;
  if(['ArrowRight','ArrowDown','PageDown'].includes(event.key))return 1;
  if(['ArrowLeft','ArrowUp','PageUp'].includes(event.key))return -1;
  return 0;
}

// Basic input remains available even when the optional visual assets fail.
export function mountReaderPageInputs({document,onScrollKey,onShortcuts,viewport,text,getGeometry,isBlocked=()=>false,onTurn,loadSurface=()=>import('./reader-page-surface.mjs')}){
  let surface,loading=false,disposed=false;
  function turn(direction,provenance={}){
    if(disposed||!getGeometry()?.active||isBlocked()||document.defaultView.getSelection()?.toString())return false;
    const source={trusted:provenance.trusted===true};return surface?surface.turn(direction,source):onTurn(direction,source);
  }
  const key=event=>{
    const helpKey=event.key==='?'||event.key==='？';
    const direction=directionForKey(event);
    if(disposed||(!helpKey&&!direction)||!ownsReadingKeys(event)||isBlocked(event.target))return;
    const view=document.defaultView;
    if(view.getSelection()?.toString())return;
    if(helpKey&&onShortcuts){
      event.preventDefault();
      onShortcuts();
      document.getElementById('settings-tab-reading').click();
      const help=document.getElementById('reading-shortcuts');
      help.open=true;
      help.querySelector('summary').focus({preventScroll:true});
      help.scrollIntoView({block:'center'});
      return;
    }
    if(!direction)return;
    if(!getGeometry()?.active){
      // Leave fine-grained scrolling to the browser.
      if(!onScrollKey||event.key==='ArrowUp'||event.key==='ArrowDown')return;
      event.preventDefault();
      if(event.repeat)return;
      onScrollKey(event);
      view.scrollBy({top:direction*Math.max(view.innerHeight/2,view.innerHeight-72),behavior:'instant'});
      return;
    }
    event.preventDefault();
    if(event.repeat)return;
    // A distinct press commits one spread even during a paper animation.
    if(surface?.keyboardTurn)surface.keyboardTurn(direction,{trusted:event.isTrusted===true});
    else onTurn(direction,{trusted:event.isTrusted===true});
  };
  document.addEventListener('keydown',key);
  async function enhance(){
    if(loading||surface||disposed)return;loading=true;
    try{const mount=(await loadSurface()).default;if(!disposed){surface=mount({document,viewport,text,getGeometry,isBlocked,onTurn});surface.sync();}}
    catch{}finally{loading=false;}
  }
  return {turn,cancel:()=>surface?.cancel(),sync(){surface?.sync();if(getGeometry()?.active)enhance();},dispose(){if(disposed)return;disposed=true;document.removeEventListener('keydown',key);surface?.dispose();}};
}

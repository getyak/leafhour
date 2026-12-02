export function validParagraphAnchor(position){
  return !!position&&Number.isFinite(position.offset)&&Math.abs(position.offset)<=4000
    &&(position.withinParagraph===undefined||Number.isFinite(position.withinParagraph)&&position.withinParagraph>=0&&position.withinParagraph<=1)
    &&(position.sourceCharacterOffset===undefined||Number.isSafeInteger(position.sourceCharacterOffset)&&position.sourceCharacterOffset>=0);
}
export function validSourceCharacterOffset(offset,original){
  if(!Number.isSafeInteger(offset)||offset<0||typeof original!=='string'||!original.length||offset>original.length)return false;
  let length=0;
  for(const _ of original)if(++length>=offset)return true;
  return false;
}
export function captureParagraphAnchor({top,height},threshold){
  const anchor={offset:Math.max(-4000,Math.min(4000,top))};
  if(top<threshold&&Number.isFinite(height)&&height>0)anchor.withinParagraph=Math.max(0,Math.min(1,(threshold-top)/height));
  return anchor;
}
export function paragraphScrollDelta({top,height},anchor,threshold){
  return anchor.withinParagraph!==undefined&&height>0?top+anchor.withinParagraph*height-threshold:top-anchor.offset;
}

// Works with text nodes inside persistent marks as well as plain prose.
export function textRange(document,prose,start,end){
  const walker=document.createTreeWalker(prose,4),range=document.createRange();let node,offset=0,started=false;
  while((node=walker.nextNode())){const next=offset+node.textContent.length;if(!started&&start<=next){range.setStart(node,start-offset);started=true;}if(started&&end<=next){range.setEnd(node,end-offset);return range;}offset=next;}
  return null;
}

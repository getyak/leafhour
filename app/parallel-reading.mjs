import {t,getUiLocale,onUiLocaleChange} from './ui-locale.mjs';
export const parallelStyles=/* @__PURE__ */Object.freeze([
  {id:'plain',name:'素面对照',description:'原文与译文同等清晰，适合细读核对。'},
  {id:'muted',name:'译文淡化',description:'原文先入眼，译文安静地留作参考。'},
  {id:'quote',name:'引用侧线',description:'用一条细线区分译文，来回对照更容易。'},
  {id:'tint',name:'柔和底色',description:'给译文铺一层浅色，快速找到对应段落。'},
  {id:'reveal',name:'点按揭晓',description:'先试着读原文，再逐段查看已有译文。'}
]);
// Canonical UI IDs are independent of the retained legacy text data.
export const parallelStyleIds=Object.freeze(['plain','muted','quote','tint','reveal']);

// Every pair keeps its original paragraph anchor; revealing only changes local display.
export function createParallelPair({document,layers,variant,prose,passageId,revealed=new Set(),onReveal=change=>change(),example=false}){
  const pair=document.createElement('div');pair.className='parallel-pair'+(layers.some(layer=>layer.kind==='translation')?'':' parallel-source-only');
  for(const layer of layers){
    const column=document.createElement('div');column.className='parallel-column parallel-'+layer.kind;
    const labelId=layer.kind==='original'?'lo':layer.kind==='missing'?'parallel.missing.'+(variant==='literal'?'literal':'interpretive'):example?'parallel.example':variant==='literal'?'ll':'li';
    column.setAttribute('role','group');column.setAttribute('data-ui-aria-label',labelId);column.setAttribute('aria-label',t(labelId));
    const text=prose(layer,variant);
    if(layer.kind==='translation'){
      const key=passageId+':'+variant,toggle=document.createElement('button');toggle.type='button';toggle.className='parallel-reveal';
      const content=document.createElement('div');content.className='parallel-translation-text';content.id='parallel-translation-'+passageId+'-'+variant;content.append(text);
      toggle.setAttribute('aria-controls',content.id);
      const sync=()=>{const open=revealed.has(key),id=open?'parallel.hide':'parallel.show';column.dataset.revealed=String(open);toggle.setAttribute('aria-expanded',String(open));toggle.setAttribute('data-ui',id);toggle.textContent=t(id);};
      toggle.addEventListener('click',event=>{event.stopPropagation();onReveal(()=>{if(revealed.has(key))revealed.delete(key);else revealed.add(key);sync();});});sync();
      column.append(toggle,content);
    }else column.append(text);
    pair.append(column);
  }
  return pair;
}

export function mountParallelSettings({document,onChange}){
  const root=document.getElementById('parallelStyle');
  for(const style of parallelStyleIds){
    const option=document.createElement('option'),id='parallel.style.'+style+'.name';option.value=style;option.setAttribute('data-ui',id);option.textContent=t(id);root.append(option);
  }
  const listeners=[];
  for(const key of ['parallelLayout','parallelStyle','parallelColor','parallelBackground']){const control=document.getElementById(key),change=event=>onChange({[key]:event.target.value});control.addEventListener('change',change);listeners.push(()=>control.removeEventListener('change',change));}
  const preview=document.getElementById('parallel-preview');
  const paragraphs=[];
  const pair=createParallelPair({document,passageId:'settings-preview',variant:'interpretive',example:true,layers:[{kind:'original'},{kind:'translation'}],prose:()=>{const p=document.createElement('p');paragraphs.push(p);return p;}});preview.append(pair);
  const updatePreview=()=>{const locale=getUiLocale();for(const [index,id]of ['parallel.preview.source','parallel.preview.translation'].entries()){const node=paragraphs[index],value=t(id);if(node.textContent!==value)node.textContent=value;node.lang=index===0?(locale==='en'?'zh-Hans':'en'):locale;}for(const node of pair.querySelectorAll('[data-ui-aria-label]'))node.setAttribute('aria-label',t(node.getAttribute('data-ui-aria-label')));for(const node of pair.querySelectorAll('[data-ui]'))node.textContent=t(node.getAttribute('data-ui'));};
  updatePreview();const offLocale=onUiLocaleChange(updatePreview);
  return {unmount(){offLocale();for(const off of listeners.splice(0))off();}};
}

export function applyParallelAppearance(document,state){
  for(const key of ['parallelLayout','parallelStyle','parallelColor','parallelBackground'])document.body.dataset[key]=state[key];
  for(const key of ['parallelLayout','parallelStyle','parallelColor','parallelBackground'])document.getElementById(key).value=state[key];
  const description=document.getElementById('parallel-style-description'),style=parallelStyleIds.includes(state.parallelStyle)?state.parallelStyle:null;
  if(style){const id='parallel.style.'+style+'.description';description.setAttribute('data-ui',id);description.textContent=t(id);}else{description.removeAttribute('data-ui');description.textContent='';}
}

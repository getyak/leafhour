import {homeLocale} from './home-locale-codec.mjs';

export const sampleInterpretations=[
  {code:'zh-Hans',name:'简体中文',labels:{
    'zh-Hans':'中文意译 · 页面示例',en:'Chinese interpretation · Reading example',
    'zh-Hant':'中文意譯 · 頁面範例',ja:'中国語の意訳 · ページ例'
  },text:'“一本书如果没有图画，也没有对话，那有什么用呢？”爱丽丝想。'},
  {code:'zh-Hant',name:'繁體中文',labels:{
    'zh-Hans':'中文意译（繁体） · 页面示例',en:'Chinese (Traditional) interpretation · Reading example',
    'zh-Hant':'中文意譯（繁體） · 頁面範例',ja:'中国語（繁体字）の意訳 · ページ例'
  },text:'「一本書如果沒有圖畫，也沒有對話，那有什麼用呢？」愛麗絲想。'},
  {code:'ja',name:'日本語',labels:{
    'zh-Hans':'日语意译 · 页面示例',en:'Japanese interpretation · Reading example',
    'zh-Hant':'日語意譯 · 頁面範例',ja:'日本語の意訳 · ページ例'
  },text:'「絵も会話もない本なんて、いったい何の役に立つのかしら」とアリスは思った。'},
  {code:'es',name:'Español',labels:{
    'zh-Hans':'西班牙语意译 · 页面示例',en:'Spanish interpretation · Reading example',
    'zh-Hant':'西班牙語意譯 · 頁面範例',ja:'スペイン語の意訳 · ページ例'
  },text:'«¿De qué sirve un libro —pensó Alicia— si no tiene dibujos ni diálogos?»'},
  {code:'en',name:'English',labels:{
    'zh-Hans':'英语意译 · 页面示例',en:'English interpretation · Website example',
    'zh-Hant':'英語意譯 · 頁面範例',ja:'英語の意訳 · ページ例'
  },text:'A way that can be put into words is not the enduring Way. A name that can be given is not the enduring name.',source:{
    author:'LAOZI',bookId:'gutenberg-tao-te-ching-zh',passageId:'5cf18c66f57352f3-p00001',lang:'zh-Hant',text:'道可道，非常道。名可名，非常名。',
    titles:{en:'Tao Te Ching · Chinese original','zh-Hans':'《道德经》· 中文原文','zh-Hant':'《道德經》· 中文原文',ja:'『老子』· 中国語原文'}
  }}
];

const aliceSource={author:'LEWIS CARROLL',bookId:'gutenberg-alice',passageId:'01b38ea4c710a84b-p00008',lang:'en',text:'“and what is the use of a book,” thought Alice “without pictures or conversations?”',titles:{en:'Alice’s Adventures in Wonderland · English original','zh-Hans':'《爱丽丝梦游仙境》· 英文原文','zh-Hant':'《愛麗絲夢遊仙境》· 英文原文',ja:'『不思議の国のアリス』· 英語原文'}};
export const sampleSource=entry=>entry?.source||aliceSource;
export const sampleSourceUrl=entry=>{const source=sampleSource(entry);return '/read?'+new URLSearchParams({book:source.bookId,passage:source.passageId,layer:'original'});};
export const sampleForLocale=locale=>sampleInterpretations.find(entry=>entry.code===locale)||sampleInterpretations.find(entry=>entry.code==='en');
const escape=value=>String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
export function homeSampleDocument(html,locale){
  const entry=sampleForLocale(locale),source=sampleSource(entry);
  return html
    .replace(/(<div class="sample-heading">)[\s\S]*?(<\/div>)/,(_,before,after)=>before+'<span>'+escape(source.author)+'</span><h2 id="sample-source-title">'+escape((source.titles[locale]||source.titles.en).split(/\s*·/)[0])+'</h2>'+after)
    .replace(/<p class="sample-original" lang="[^"]*">[\s\S]*?<\/p>/,'<p class="sample-original" lang="'+source.lang+'">'+escape(source.text)+'</p>')
    .replace(/(<div class="sample-translation">)<span>[\s\S]*?<\/p>/,(_,before)=>before+'<span>'+escape(sampleLabel(entry,locale))+'</span><p lang="'+entry.code+'">'+escape(entry.text)+'</p>')
    .replace(/(<div class="sample-footer"><a href=")[^"]*(")/,(_,before,after)=>before+escape(sampleSourceUrl(entry))+after);
}

export const sampleLabel=(entry,uiLocale)=>{
  const label=entry?.labels?.[uiLocale]||entry?.labels?.['zh-Hans']||Object.values(entry?.labels||{}).find(Boolean)||'';
  return label?label+({'zh-Hans':' · AI 草稿',en:' · AI draft','zh-Hant':' · AI 草稿',ja:' · AI の下書き'}[uiLocale]||''):'';
};
export const nextSampleIndex=(current,count)=>count>0?((current+1)%count+count)%count:0;

export function mountHomeSample(root,win=root?.ownerDocument?.defaultView){
  const block=root?.querySelector?.('.sample-sheet .sample-translation');
  const label=block?.querySelector?.('span'),text=block?.querySelector?.('p');
  const doc=root?.ownerDocument,card=block?.closest?.('.sample-sheet');
  if(root?.hidden||!label||!text||!card||!doc?.createElement||!win?.setTimeout||!block.prepend||!card.addEventListener)return ()=>{};
  const original={label:label.textContent,text:text.textContent,lang:text.getAttribute('lang')};
  const originalNode=card.querySelector('.sample-original'),heading=card.querySelector('.sample-heading'),link=card.querySelector('.sample-footer a');
  const originalSource=originalNode?{text:originalNode.textContent,lang:originalNode.getAttribute('lang'),heading:heading?.innerHTML,href:link?.getAttribute('href')}:null;
  const group=doc.createElement('div'),content=doc.createElement('div');
  const groupLabels={'zh-Hans':'双语阅读示例',en:'Bilingual reading example','zh-Hant':'雙語閱讀範例',ja:'読み比べの例'};
  const bookNames={
    en:['Alice','Tao Te Ching'],ja:['アリス','老子'],
    'zh-Hans':['爱丽丝','道德经'],'zh-Hant':['愛麗絲','道德經']
  };
  group.className='sample-languages';group.setAttribute('role','group');group.setAttribute('aria-label',groupLabels[homeLocale(doc)]||groupLabels.en);
  content.className='sample-interpretation';
  block.insertBefore(content,label);content.append(label,text);card.querySelector(".sample-footer").append(group);
  const preference=win.matchMedia?.('(prefers-reduced-motion: reduce)');
  let index=sampleInterpretations.indexOf(sampleForLocale(homeLocale(doc))),timer=0,disposed=false,manual=true,hover=false,focused=card.contains(doc.activeElement);
  let visible=!win.IntersectionObserver,animations=[];
  const listeners=[];
  const listen=(target,type,handler)=>{target?.addEventListener?.(type,handler);listeners.push(()=>target?.removeEventListener?.(type,handler));};
  const clearTimer=()=>{win.clearTimeout(timer);timer=0;};
  const stopAnimation=()=>{for(const animation of animations)animation.cancel();animations=[];block.style.height='';};
  const select=(next,animate=true)=>{
    const before=block.getBoundingClientRect?.().height;
    stopAnimation();index=next;
    const entry=sampleInterpretations[index];
    label.textContent=sampleLabel(entry,homeLocale(doc));text.textContent=entry.text;text.setAttribute('lang',entry.code);
    const source=sampleSource(entry);
    if(originalNode){originalNode.textContent=source.text;originalNode.setAttribute('lang',source.lang);}
    if(heading){
      heading.querySelector('span').textContent=source.author;
      heading.querySelector('h2').textContent=(source.titles[homeLocale(doc)]||source.titles.en).split(/\s*·/)[0];
    }
    for(const example of card.querySelectorAll('[data-example]')){
      example.hidden=example.dataset.example!==(entry.source?'tao':'alice');
    }
    if(link)link.setAttribute('href',sampleSourceUrl(entry)+'&ui='+homeLocale(doc));
    picker.value=entry.code;
    if(!animate||preference?.matches||!content.animate||!block.animate)return;
    const after=block.getBoundingClientRect?.().height;
    const options={duration:380,easing:'cubic-bezier(.22,1,.36,1)'};
    animations.push(content.animate([{opacity:0,transform:'translateY(6px)'},{opacity:1,transform:'translateY(0)'}],options));
    if(Number.isFinite(before)&&Number.isFinite(after)){
      // Convert the measured border box to the CSS height's box model.
      const style=win.getComputedStyle?.(block);
      const extra=style&&style.boxSizing!=='border-box'
        ? ['paddingTop','paddingBottom','borderTopWidth','borderBottomWidth'].reduce((sum,key)=>sum+(parseFloat(style[key])||0),0):0;
      block.style.height=(after-extra)+'px';
      const height=block.animate([{height:(before-extra)+'px'},{height:(after-extra)+'px'}],options);
      animations.push(height);
      const finish=()=>{if(!disposed&&animations.includes(height))block.style.height='';};
      height.finished?.then(finish,finish);
    }
  };
  const schedule=(delay=5000)=>{
    clearTimer();
    if(disposed||manual||preference?.matches||hover||focused||doc.hidden||!visible)return;
    timer=win.setTimeout(()=>{select(nextSampleIndex(index,sampleInterpretations.length));schedule();},delay);
  };
  const picker=doc.createElement('select'),locale=homeLocale(doc);
  const names={en:{'zh-Hans':'Chinese (Simplified)','zh-Hant':'Chinese (Traditional)',ja:'Japanese',es:'Spanish',en:'English'},ja:{'zh-Hans':'簡体字中国語','zh-Hant':'繁体字中国語',ja:'日本語',es:'スペイン語',en:'英語'}};
  picker.setAttribute('aria-label',groupLabels[locale]||groupLabels.en);
  for(const entry of sampleInterpretations){
    const option=doc.createElement('option');option.value=entry.code;option.lang=locale;
    const book=bookNames[locale]?.[entry.source?1:0]||bookNames.en[entry.source?1:0];
    option.textContent=book+' · '+(names[locale]?.[entry.code]||entry.name);
    picker.append(option);
  }
  listen(picker,'change',()=>{const next=sampleInterpretations.findIndex(entry=>entry.code===picker.value);if(next>=0){manual=true;clearTimer();select(next);}});
  group.append(picker);
  listen(card,'pointerenter',()=>{hover=true;clearTimer();});
  listen(card,'pointerleave',()=>{hover=false;schedule(6000);});
  listen(card,'pointerdown',()=>schedule(6000));
  listen(card,'focusin',()=>{focused=true;clearTimer();});
  listen(card,'focusout',event=>{focused=card.contains(event.relatedTarget);schedule(6000);});
  listen(doc,'visibilitychange',()=>{if(doc.hidden)stopAnimation();schedule();});
  listen(preference,'change',()=>{stopAnimation();schedule();});
  let observer;
  if(win.IntersectionObserver){
    observer=new win.IntersectionObserver(entries=>{
      visible=entries.some(entry=>entry.isIntersecting);schedule();
    });observer.observe(card);
  }
  select(index,false);schedule();
  return ()=>{
    disposed=true;clearTimer();stopAnimation();observer?.disconnect();listeners.forEach(off=>off());
    group.remove();content.before(label,text);content.remove();
    label.textContent=original.label;text.textContent=original.text;
    if(originalNode&&originalSource){originalNode.textContent=originalSource.text;if(originalSource.lang===null)originalNode.removeAttribute('lang');else originalNode.setAttribute('lang',originalSource.lang);if(heading&&originalSource.heading!==undefined)heading.innerHTML=originalSource.heading;if(link){if(originalSource.href===null)link.removeAttribute('href');else link.setAttribute('href',originalSource.href);}}
    if(original.lang===null)text.removeAttribute('lang');else text.setAttribute('lang',original.lang);
  };
}

if(typeof document!=='undefined')mountHomeSample(document.getElementById('home-view'));

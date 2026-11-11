import {sampleForLocale,sampleSource,sampleSourceUrl} from './home-sample.mjs';
const escape=value=>String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const copy={
 en:{original:'Chinese original',translation:'English interpretation · AI draft',draft:'Reading example',chapter:'Chapter 1',source:'Read the original',web:'Web · Interactive demo',phone:'iOS · Interactive demo',read:'Read the original',compare:'Compare languages',ask:'Ask AI',notes:'Margin notes',placeholder:'Ask about this passage…',context:'This book',question:'Why does the opening say the Way cannot be put into words?',answer:'The opening separates the Way from the words we use for it. A name helps us approach an idea, but cannot contain everything it points to. Read “the enduring Way” beside “a way that can be put into words.”',citation:'Back to the passage',pause:'Pause demo',resume:'Play demo',demo:'Reading features'},
 ja:{original:'英語原文',translation:'日本語の意訳 · AI の下書き',draft:'表示例',chapter:'第1章',source:'原文を読む',web:'Web · 操作デモ',phone:'iOS · 操作デモ',read:'原文を読む',compare:'訳文と比べる',ask:'AI に聞く',notes:'余白の対話',placeholder:'この一節について聞く…',context:'この本',question:'なぜ物語は退屈な場面から始まるの？',answer:'静かな川辺と、その後の不思議な冒険との対比が生まれます。退屈しているアリスの目を通して読むと、白ウサギの登場がいっそう意外に感じられます。「絵も会話もない本」という言葉にも注目してみてください。',citation:'原文に戻る',pause:'デモを一時停止',resume:'デモを再生',demo:'読書機能'},
 'zh-Hans':{original:'英文原文',translation:'中文意译 · AI 草稿',draft:'阅读示例',chapter:'第一章',source:'读这一页',web:'Web · 交互演示',phone:'iOS · 交互演示',read:'原文阅读',compare:'双语对照',ask:'问问 AI',notes:'松鼠 AI',placeholder:'聊聊这段文字…',context:'当前这本书',question:'为什么故事从无聊开始？',answer:'平静的河岸，让接下来的奇遇显得更意外。我们先看到爱丽丝渴望有趣的事，才跟着她注意到白兔。再看看她对“没有图画，也没有对话”的抱怨，冒险已经有了一个小小的开端。',citation:'回到原句',pause:'暂停演示',resume:'继续演示',demo:'阅读功能'},
 'zh-Hant':{original:'英文原文',translation:'中文意譯 · AI 草稿',draft:'閱讀範例',chapter:'第一章',source:'讀這一頁',web:'Web · 互動示範',phone:'iOS · 互動示範',read:'原文閱讀',compare:'雙語對照',ask:'問問 AI',notes:'松鼠 AI',placeholder:'聊聊這段文字…',context:'目前這本書',question:'為什麼故事從無聊開始？',answer:'平靜的河岸，讓接下來的奇遇顯得更意外。我們先看到愛麗絲渴望有趣的事，才跟著她注意到白兔。再看看她對「沒有圖畫，也沒有對話」的抱怨，冒險已經有了一個小小的開端。',citation:'回到原句',pause:'暫停示範',resume:'繼續示範',demo:'閱讀功能'}
};

const leaf='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" aria-hidden="true"><path d="M5 19v-7a7 7 0 0 1 7-7h7v7a7 7 0 0 1-7 7H5Z"/><path d="m9 15 6-6M11 9h4v4"/></svg>';

function conversation(locale,{phone=false}={}){
 const labels=copy[locale],entry=sampleForLocale(locale),source=sampleSource(entry);
 return '<aside class="showcase-chat'+(phone?' showcase-chat-phone':'')+'" aria-label="'+escape(labels.notes)+'">'+
  '<header class="showcase-chat-header"><span class="showcase-leaf">'+leaf+'</span><div><strong>'+escape(labels.notes)+'</strong><span>'+escape(source.titles[locale].split(' · ')[0])+'</span></div><span class="showcase-more" aria-hidden="true">···</span></header>'+
  '<div class="showcase-messages"><p class="showcase-question">'+escape(labels.question)+'</p><div class="showcase-response"><span class="showcase-response-mark">'+leaf+'<span>Leafhour</span></span><p class="showcase-answer"><span class="showcase-answer-reserve" aria-hidden="true">'+escape(labels.answer)+'</span><span data-demo-answer aria-hidden="true">'+escape(labels.answer)+'</span><span class="sr-only">'+escape(labels.answer)+'</span></p><span class="showcase-thinking" aria-hidden="true"><i></i><i></i><i></i></span><button class="showcase-citation" data-demo-return type="button">'+escape(labels.citation)+' <span aria-hidden="true">↗</span></button></div></div>'+
  '<div class="showcase-composer" aria-hidden="true"><span>'+escape(labels.placeholder)+'</span><div><span>'+escape(labels.context)+'</span><span class="showcase-send">↑</span></div></div></aside>';
}

function showcase(locale){
 const labels=copy[locale],modes=['read','translate','ask'];
 const panels=phone=>modes.map(mode=>'<div id="demo-'+(phone?'phone-':'')+mode+'" data-demo-panel="'+mode+'"'+(mode!=='read'?' hidden':'')+'>'+(
  mode==='ask'?(phone?conversation(locale,{phone}):'<div class="showcase-ask-layout">'+example(locale,{originalOnly:true})+conversation(locale)+'</div>'):
  example(locale,{originalOnly:mode==='read',compact:phone,interactive:!phone}))+'</div>').join('');
 return '<div class="web-reader-demo" data-mode="read"><div class="demo-chrome"><span class="demo-dots" aria-hidden="true"><i></i><i></i><i></i></span><span>leafhour.com</span><span class="demo-platform">Web</span></div>'+
  '<div class="demo-capture-toolbar"><span class="demo-brand">Leafhour</span><div class="demo-mode-controls" role="group" aria-label="'+escape(labels.demo)+'">'+modes.map((mode,index)=>'<button type="button" data-demo-mode="'+mode+'" aria-pressed="'+(index===0)+'" aria-controls="demo-'+mode+' demo-phone-'+mode+'"><span class="demo-mode-number" aria-hidden="true">0'+(index+1)+'</span>'+escape(labels[['read','compare','ask'][index]])+'</button>').join('')+'</div></div><div class="demo-panels demo-real-captures">'+panels(false)+'</div></div>'+
  '<div class="phone-demo showcase-phone" aria-label="'+escape(labels.phone)+'"><div class="showcase-phone-status" aria-hidden="true"><span>9:41</span><i></i><span>▰</span></div><div class="showcase-phone-nav" aria-hidden="true"><span>‹</span><span>Leafhour</span><span>···</span></div><div class="showcase-phone-panels">'+panels(true)+'</div><span class="phone-home" aria-hidden="true"></span></div>'+
  '<button type="button" class="demo-playback" data-demo-playback data-pause-label="'+escape(labels.pause)+'" data-resume-label="'+escape(labels.resume)+'" aria-label="'+escape(labels.pause)+'" hidden><span data-demo-playback-icon aria-hidden="true">Ⅱ</span></button>';
}

function example(locale,{originalOnly=false,compact=false,interactive=true}={}){
 const entry=sampleForLocale(locale),source=sampleSource(entry),labels=copy[locale];
 return '<article class="demo-local-page'+(compact?' demo-local-compact':'')+'" data-home-reading-example="'+locale+'">'+
   '<header><span>'+escape(source.author)+'</span><span>'+escape(labels.draft)+'</span></header>'+
   '<h3>'+escape(compact?source.titles[locale].split(' · ')[0]:source.titles[locale])+'</h3><p class="demo-local-chapter">'+escape(labels.chapter)+'</p>'+
   '<div class="demo-local-layers'+(originalOnly?' is-original':'')+'"><section><span class="demo-local-label">'+escape(labels.original)+'</span><p lang="'+source.lang+'">'+escape(source.text)+'</p></section>'+
   (originalOnly?'':'<section><span class="demo-local-label">'+escape(labels.translation)+'</span><p lang="'+entry.code+'">'+escape(entry.text)+'</p></section>')+'</div>'+
   (interactive?'<a class="demo-local-source" href="'+escape(sampleSourceUrl(entry))+'">'+escape(labels.source)+' <span aria-hidden="true">↗</span></a>':'<span class="demo-local-source">'+escape(labels.source)+'</span>')+'</article>';
}

// Public passages and authored interpretations form a labeled product demo.
// They do not expose an account session or replace saved translations.
export function homeReadingExamples(html,locale){
 if(!copy[locale])return html;
 const labels=copy[locale];
 let rendered=html.replace(/<div class="web-reader-demo"[\s\S]*?(?=<div class="floating-voice")/,()=>showcase(locale));
 const images=rendered;
 rendered=images.replace(/<img\b[^>]*src="\/brand-assets\/product\/(web-reader|web-translation|ios-listening|ios-reading)\.webp"[^>]*>/g,(_,kind,offset)=>{
   const figureStart=images.lastIndexOf('<figure',offset),figureEnd=figureStart<0?-1:images.indexOf('</figure>',figureStart);
   const decorative=figureStart>=0&&figureEnd>offset&&/aria-hidden="true"/.test(images.slice(figureStart,images.indexOf('>',figureStart)));
   return example(locale,{originalOnly:kind==='web-reader',compact:kind.startsWith('ios-'),interactive:!decorative});
 })
   .replace(/(<div class="stage-caption">)[\s\S]*?(<\/div>)/,(_,before,after)=>before+'<span>'+escape(labels.web)+'</span><span>'+escape(labels.phone)+'</span>'+after);
 if(locale==='en'){
   const books=[['gutenberg-tao-te-ching-zh','tao-te-ching-zh','Tao Te Ching','Laozi (traditional attribution)'],['gutenberg-analects-zh','analects-zh','The Analects','Confucius and disciples'],['gutenberg-zhuangzi-zh','zhuangzi-zh','Zhuangzi','Zhuang Zhou and his school (traditional attribution)']];
   const cards=books.map(([id,cover,title,author])=>'<a class="book-card public-sample-book" href="/read?book='+id+'"><div class="book-art '+cover+'"><img src="/book-covers/'+cover+'-320.webp" alt="" width="160" height="240" loading="lazy" decoding="async"></div><h3 lang="en">'+title+'</h3><p>'+author+'</p><span class="book-audio-note">Chinese original</span></a>').join('');
   rendered=rendered.replace(/(<p class="shelf-listening-intro">)[\s\S]*?(<\/p>)/,(_,before,after)=>before+'Begin with a Chinese original. The reading example above shows an English interpretation; each book keeps its original text.'+after)
     .replace(/<div id="featured-books" class="book-grid">([\s\S]*?)<\/div>(<p class="catalog-note">)/,(_,prepared,after)=>'<div id="featured-books" class="book-grid">'+cards+'</div><details class="home-audio-editions"><summary>English editions with opening audio</summary><div class="book-grid">'+prepared+'</div></details>'+after)
     .replace(/(<div class="hero-actions"><a class="primary" href=")[^"]*(")/,(_,before,after)=>before+escape(sampleSourceUrl(sampleForLocale(locale)))+after)
     .replace(/(<a class="home-footer-cta" href=")[^"]*(")/,(_,before,after)=>before+escape(sampleSourceUrl(sampleForLocale(locale)))+after);
 }
 return rendered;
}

import {sampleForLocale,sampleSource,sampleSourceUrl} from './home-sample.mjs';
const escape=value=>String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const copy={
 en:{original:'Chinese original',translation:'English interpretation · AI draft',draft:'Reading example',chapter:'Chapter 1',source:'Read the original',web:'Web · Reading example',phone:'iOS · Layout example'},
 ja:{original:'英語原文',translation:'日本語の意訳 · AI の下書き',draft:'表示例',chapter:'第1章',source:'原文を読む',web:'Web · 読書の表示例',phone:'iOS · レイアウト例'}
};

function example(locale,{originalOnly=false,compact=false,interactive=true}={}){
 const entry=sampleForLocale(locale),source=sampleSource(entry),labels=copy[locale];
 return '<article class="demo-local-page'+(compact?' demo-local-compact':'')+'" data-home-reading-example="'+locale+'">'+
   '<header><span>'+escape(source.author)+'</span><span>'+escape(labels.draft)+'</span></header>'+
   '<h3>'+escape(source.titles[locale])+'</h3><p class="demo-local-chapter">'+escape(labels.chapter)+'</p>'+
   '<div class="demo-local-layers'+(originalOnly?' is-original':'')+'"><section><span class="demo-local-label">'+escape(labels.original)+'</span><p lang="'+source.lang+'">'+escape(source.text)+'</p></section>'+
   (originalOnly?'':'<section><span class="demo-local-label">'+escape(labels.translation)+'</span><p lang="'+entry.code+'">'+escape(entry.text)+'</p></section>')+'</div>'+
   (interactive?'<a class="demo-local-source" href="'+escape(sampleSourceUrl(entry))+'">'+escape(labels.source)+' <span aria-hidden="true">↗</span></a>':'<span class="demo-local-source">'+escape(labels.source)+'</span>')+'</article>';
}

// These are explicitly labeled examples, not localized screenshots or saved
// translations. Real product images remain intact for their authored locale.
export function homeReadingExamples(html,locale){
 if(!copy[locale])return html;
 const labels=copy[locale];
 let rendered=html.replace(/<img\b[^>]*src="\/brand-assets\/product\/(web-reader|web-translation|ios-listening|ios-reading)\.webp"[^>]*>/g,(_,kind,offset)=>{
   const figureStart=html.lastIndexOf('<figure',offset),figureEnd=figureStart<0?-1:html.indexOf('</figure>',figureStart);
   const decorative=figureStart>=0&&figureEnd>offset&&/aria-hidden="true"/.test(html.slice(figureStart,html.indexOf('>',figureStart)));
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

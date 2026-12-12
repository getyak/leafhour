import {sampleForLocale,sampleSourceUrl} from './home-sample.mjs';

// These are authored examples, never a live request or a saved answer.
// The language picker changes the source work as well as the translation.
const examples={
 en:{
  label:'Sample answer',
  tao:['Why does the opening repeat “Way”?','The first “way” can be described. The enduring Way slips past any one description. Repeating the word makes you hear the difference.'],
  alice:['Why does Alice want pictures or conversations?','She wants something to look at or a voice to listen to. A moment later, a talking rabbit gives her both.']
 },
 'zh-Hans':{
  label:'回答示例',
  tao:['两个“道”有什么不同？','第一个“道”指我们要谈的道。第二个“道”是动词，意思是说出来。试着把“可道”读成“能说清楚”，再看后半句。'],
  alice:['爱丽丝为什么想看图画、听对话？','姐姐的书让她觉得无聊。她想有点东西可看，有个声音可听。紧接着，一只会说话的白兔就跑了过来。']
 },
 'zh-Hant':{
  label:'回答範例',
  tao:['兩個「道」有什麼不同？','第一個「道」指我們要談的道。第二個「道」是動詞，意思是說出來。試著把「可道」讀成「能說清楚」，再看後半句。'],
  alice:['愛麗絲為什麼想看圖畫、聽對話？','姊姊的書讓她覺得無聊。她想有些東西可看，有個聲音可聽。緊接著，一隻會說話的白兔就跑了過來。']
 },
 ja:{
  label:'回答例',
  tao:['二つの「道」はどう違う？','最初の「道」は、ここで語ろうとしている道を指します。次の「道」は「言葉で表す」という動詞です。「可道」を「言葉にできる」と読んでみてください。'],
  alice:['アリスはなぜ絵や会話を欲しがるの？','姉の本に退屈したアリスは、目で楽しめるものや、耳を傾けたくなる声を求めています。そこへ、言葉を話す白ウサギが現れます。']
 }
};

export function homeReadingExamples(html,locale){
 const copy=examples[locale];
 if(!copy)return html;
 const conversations=['tao','alice'].map(book=>{
  const [question,answer]=copy[book];
  return `<div data-example="${book}"${(book==='tao')!==(locale==='en')?' hidden':''}>
    <h3>${question}</h3><span>${copy.label}</span><p>${answer}</p>
  </div>`;
 });
 let rendered=html.replace('<!-- reading-conversation -->',()=>conversations.join(''));
 if(locale==='en'){
   const books=[['gutenberg-tao-te-ching-zh','tao-te-ching-zh','Tao Te Ching','Laozi (traditional attribution)'],['gutenberg-analects-zh','analects-zh','The Analects','Confucius and disciples'],['gutenberg-zhuangzi-zh','zhuangzi-zh','Zhuangzi','Zhuang Zhou and his school (traditional attribution)']];
   const cards=books.map(([id,cover,title,author])=>'<a class="book-card public-sample-book" href="/read?book='+id+'"><div class="book-art '+cover+'"><img src="/book-covers/'+cover+'-320.webp" alt="" width="160" height="240" loading="lazy" decoding="async"></div><h3 lang="en">'+title+'</h3><p>'+author+'</p><span class="book-audio-note">Chinese original</span></a>').join('');
   rendered=rendered.replace(/(<p class="shelf-listening-intro">)[\s\S]*?(<\/p>)/,(_,before,after)=>before+'Read a Chinese classic in the original, or open an English book with audio below.'+after)
     .replace(/<div id="featured-books" class="book-grid">([\s\S]*?)<\/div>(<p class="catalog-note">)/,(_,prepared,after)=>'<div id="featured-books" class="book-grid">'+cards+'</div><details class="home-audio-editions"><summary>English editions with opening audio</summary><div class="book-grid">'+prepared+'</div></details>'+after)
     .replace(/(<div class="hero-actions"><a class="primary" href=")[^"]*(")/,(_,before,after)=>before+sampleSourceUrl(sampleForLocale(locale)).replaceAll('&','&amp;')+after)
     .replace(/(<a class="home-footer-cta" href=")[^"]*(")/,(_,before,after)=>before+sampleSourceUrl(sampleForLocale(locale)).replaceAll('&','&amp;')+after);
 }
 return rendered;
}

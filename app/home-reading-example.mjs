import {sampleForLocale,sampleSourceUrl} from './home-sample.mjs';

// These are authored examples, never a live request or a saved answer.
// The language picker changes the source work as well as the translation.
const examples={
 en:{
  label:'Sample answer',
  tao:['Where does “Way” turn into a verb?', 'I tried “speak” for the second “way.” Then I reached the next line. Can I do the same with “name”?'],
  alice:['When does Alice get her conversation?', 'I was waiting for Alice to answer the Rabbit. Then I went back two words. Who is it talking to?']
 },
 'zh-Hans':{
  label:'回答示例',
  tao:['哪个“道”能读成“说”？', '我把“可道”念成“能说”。念到下一句又停住了。“名可名”，后一个“名”怎么念？'],
  alice:['白兔开口，就算有对话了吗？', '我等着爱丽丝接话。往回看，才留意到白兔开口前那两个词，to itself。']
 },
 'zh-Hant':{
  label:'回答範例',
  tao:['哪個「道」能讀成「說」？', '我把「可道」念成「能說」。念到下一句又停住了。「名可名」，後一個「名」怎麼念？'],
  alice:['白兔開口，就算有對話了嗎？', '我等著愛麗絲接話。往回看，才留意到白兔開口前那兩個詞，to itself。']
 },
 ja:{
  label:'回答例',
  tao:['どの「道」を「語る」と読む？', '「可道」を「語れる」と読んでみた。次の「名可名」でまた立ち止まった。二つ目の「名」はどう読もう。'],
  alice:['ウサギが口をきけば、もう会話？', 'アリスの返事を待っていた。少し戻ってみると、ウサギのせりふの直前に to itself とある。']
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

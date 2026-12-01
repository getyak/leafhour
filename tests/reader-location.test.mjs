import test from 'node:test';
import assert from 'node:assert/strict';
const location=()=>import('../app/reader-location.mjs').catch(()=>({}));
test('chapter progress measures only this rendered chapter and reaches its visible end',async()=>{
 const {chapterScrollProgress:progress}=await location();assert.equal(typeof progress,'function');
 assert.equal(progress({top:80,bottom:2080,viewport:800,inset:80}),0);
 assert.equal(progress({top:-560,bottom:1440,viewport:800,inset:80}),.5);
 assert.equal(progress({top:-1200,bottom:800,viewport:800,inset:80}),1);
 assert.equal(progress({top:-1900,bottom:100,viewport:800,inset:80}),1);
 // Appending the next chapter does not change the measured chapter rectangle.
 assert.equal(progress({top:-560,bottom:1440,viewport:800,inset:80,documentHeight:90000}),.5);
});
test('a chapter-end recap attaches a short exact source excerpt and rejects incomplete chapters',async()=>{
 const {chapterEndExcerpt}=await import('../app/reader-location.mjs');
 const original='(first line) '+('a softly spoken sentence with words. '.repeat(9))+'🐇 A final line.  ';
 const book={bookId:'test',contentVersion:'edition',chapters:[{id:'ch01',kind:'body'},{id:'ch02',kind:'body'}],sections:[
  {chapterId:'ch01',paragraphs:[{id:'heading',kind:'source_heading',original:'Heading'},{id:'p10',original},{id:'section-break',original:'* * *'}]},
  {chapterId:'ch02',paragraphs:[{id:'p21',unloaded:true}]}
 ]};
 const snapshot=chapterEndExcerpt(book,'ch01'),tail=snapshot.parts[0];
 assert.equal(snapshot.chapterId,'ch01');assert.equal(snapshot.contentVersion,'edition');
 assert.equal(tail.passageId,'p10');assert.equal(tail.language,'en');assert.equal(tail.variant,'original');
 assert.equal(tail.text,original.slice(tail.start,tail.end));
 assert.equal(tail.end,original.trimEnd().length);assert.ok(tail.text.length<=220);
 assert.equal(tail.text.isWellFormed(),true);
 assert.equal(chapterEndExcerpt(book,'ch02'),null);
 assert.equal(chapterEndExcerpt({...book,source:{structure:'automatic_groups'}},'ch01'),null);
 assert.equal(chapterEndExcerpt({...book,chapters:[{id:'ch01',kind:'frontmatter'}]},'ch01'),null);
});
test('reading estimates use language-appropriate units and ignore punctuation',async()=>{
 const {passageReadingMinutes}=await import('../app/reader-location.mjs');
 assert.equal(passageReadingMinutes("don't ".repeat(238),'en-US'),1);
 assert.equal(passageReadingMinutes('讀'.repeat(390),'zh-Hant'),1);
 assert.equal(passageReadingMinutes('読'.repeat(200),'ja'),null);
 assert.equal(passageReadingMinutes('* * *','und'),0);
 assert.equal(passageReadingMinutes('漢'.repeat(390)+' '+('word '.repeat(238)),'zh-Hans'),2);
});
test('remaining time follows the existing passage anchor and uses a single presented layer',async()=>{
 const {fixture}=await import('./annotation-dom-fixture.mjs'),{createChapterEstimate}=await import('../app/reader-location.mjs');
 const english='word '.repeat(238),chinese='讀'.repeat(780);
 const {document}=fixture('<body><section id="chapter"><div class="passage source-chapter-heading" data-id="heading"><p data-reading-layer="original" lang="en">Chapter One</p></div><div class="passage" data-id="a"><p data-reading-layer="original" lang="en">'+english+'</p><p data-reading-layer="translation" lang="zh-Hant">'+chinese+'</p></div><div class="passage" data-id="b"><p data-reading-layer="translation" lang="zh-Hant">'+chinese+'</p></div></section></body>');
 const root=document.getElementById('chapter'),index=createChapterEstimate(root);
 assert.equal(index.remaining({passageId:'heading'}),3);
 assert.equal(index.remaining({passageId:'a',withinParagraph:.5}),2.5);
 assert.equal(index.remaining({passageId:'b',withinParagraph:.75}),.5);
 assert.equal(index.remaining({passageId:'b',withinParagraph:1}),0);
 assert.equal(index.remaining({passageId:'outside'}),null);
 const primary=root.querySelector('[data-id="a"]').querySelector('p');
 primary.getBoundingClientRect=()=>({top:-150,height:100});
 assert.equal(index.remaining({passageId:'a',withinParagraph:.2},24),2,'the lower translation does not leave earlier original prose unread');
 const para=root.querySelector('[data-id="b"]').querySelector('p');para.setAttribute('lang','und');
 assert.equal(createChapterEstimate(root).remaining({passageId:'a'}),null,'unsupported future text does not generate a fabricated estimate');
});
test('scroll estimates look at the current text without measuring all earlier passages',async()=>{
 const {createChapterEstimate}=await location();
 let measurements=0;
 const passages=Array.from({length:512},(_,index)=>{
  const rect=()=>{measurements++;return {top:index*30,bottom:(index+1)*30,height:30};};
  const prose={textContent:'word '.repeat(238),getAttribute:()=> 'en',getBoundingClientRect:rect};
  return {querySelector:()=>prose,dataset:{id:'p'+index},classList:{contains:()=>false},getBoundingClientRect:rect};
 });
 const indexed=createChapterEstimate({querySelectorAll:()=>passages});
 assert.equal(indexed.remainingAtScroll(500*30+15),11.5);
 assert.ok(measurements<=11,'a distant passage must not measure the intervening text');
});
test('the location pill displays estimated minutes and the device choice preserves the existing progress',async()=>{
 const {fixture}=await import('./annotation-dom-fixture.mjs'),{requestUiRoute}=await import('../app/ui-locale.mjs'),{mountReaderLocation}=await location();
 await requestUiRoute('en');
 const {document,win}=fixture('<body class="is-focused"><header id="reading-header"></header><span id="running-progress"></span><div id="reading-pages"><article id="chapter-text"><section data-chapter-id="a"><div class="passage" data-id="p"><p data-reading-layer="original" lang="en">'+('word '.repeat(714))+'</p></div></section></article></div><button id="reading-tools-trigger"></button><output id="page-position">Page 2 / 4</output><div id="reading-location-setting" hidden><select id="reading-location-display"><option value="time">Time</option><option value="progress">Progress</option></select></div></body>');
 win.ResizeObserver=class{observe(){}disconnect(){}};
 const saved=new Map();win.localStorage={getItem:key=>saved.get(key),setItem:(key,value)=>saved.set(key,value)};
 const book={chapters:[{id:'a',kind:'body',title:{en:'One'}}],sections:[{chapterId:'a',paragraphs:[{id:'p'}]}]},reader={getBook:()=>book,getChapterId:()=> 'a',getAnchor:()=>({chapterId:'a',passageId:'p',withinParagraph:part})};
 let part=0;
 const attach=()=>mountReaderLocation({document,tools:{toolbar:{reveal(){}}},getReader:()=>reader});
 let locationHandle=attach();win.flushFrames();
 const badge=()=>document.getElementById('reading-location').textContent,display=document.getElementById('reading-location-display');
 assert.match(badge(),/About 3 min left/);
 assert.equal(document.getElementById('reading-location-setting').hidden,false);
 part=.8;document.body.dataset.paginated='true';document.dispatchEvent(new Event('reader:page'));win.flushFrames();
 assert.match(badge(),/Under 1 min left/);assert.equal(document.getElementById('running-progress').textContent,'2 / 4');
 display.value='progress';display.dispatchEvent(new Event('change'));win.flushFrames();
 assert.doesNotMatch(badge(),/min left/);assert.match(badge(),/Page 2 \/ 4/);
 locationHandle.unmount();locationHandle=attach();win.flushFrames();assert.equal(display.value,'progress');assert.doesNotMatch(badge(),/min left/);
 display.value='time';display.dispatchEvent(new Event('change'));win.flushFrames();
 document.body.dataset.paginated='false';part=0;
 const replacement=document.createElement('p');replacement.setAttribute('data-reading-layer','translation');replacement.setAttribute('lang','zh-Hans');replacement.textContent='讀'.repeat(780);
 document.querySelector('.passage').replaceChildren(replacement);document.dispatchEvent(new Event('reader:passage-layer'));win.flushFrames();
 assert.match(badge(),/About 2 min left/,'switching a single passage refreshes the stored count');
 book.sections[0].paragraphs[0].unloaded=true;document.dispatchEvent(new Event('reader:layout'));win.flushFrames();
 assert.doesNotMatch(badge(),/min left|Page 2/);
 locationHandle.unmount();assert.equal(document.getElementById('reading-location-setting').hidden,true);
});
test('unlaid out, empty, nonfinite or occluded geometry is unknown, never a fake zero',async()=>{
 const {chapterScrollProgress:progress}=await location();assert.equal(typeof progress,'function');
 for(const patch of [{bottom:80},{bottom:NaN},{top:Infinity},{viewport:0},{inset:800}])assert.equal(progress({top:80,bottom:2080,viewport:800,inset:80,...patch}),null);
 assert.equal(progress({top:80,bottom:400,viewport:800,inset:80}),1,'the whole short chapter is visible');
 assert.equal(progress({top:900,bottom:1200,viewport:800,inset:80}),0,'a short chapter below view is not complete');
});
test('chapter numbering distinguishes real body chapters, fragments and named frontmatter',async()=>{
 const {locationChapter}=await location();assert.equal(typeof locationChapter,'function');
 const chapters=[{id:'front',kind:'frontmatter',title:{zh:'Preface'}},{id:'a',kind:'body',number:5},{id:'b',kind:'body',number:9}];
 assert.deepEqual(locationChapter({chapters},'b'),{id:'reader.location.chapter',params:{number:2,count:2}});
 assert.deepEqual(locationChapter({chapters},'front'),{title:'Preface'});
 assert.deepEqual(locationChapter({chapters,source:{structure:'automatic_groups'}},'a'),{id:'reader.location.fragment',params:{number:2,count:3}});
 assert.equal(locationChapter({chapters},'missing'),null);
});

test('public frontmatter locations use editorial labels while original Chinese headings stay literal',async()=>{
 const {locationChapter}=await location(),chapter={id:'front',kind:'frontmatter',titleAttribution:'editorial_navigation',title:{zh:'出版说明与前言',en:'Front matter'}},book={bookId:'gutenberg-alice',visibility:'public',chapters:[chapter]};
 assert.deepEqual(locationChapter(book,'front','en'),{title:'Front matter'});
 assert.deepEqual(locationChapter({...book,sourceLanguage:'zh',chapters:[{...chapter,titleAttribution:'source',title:{zh:'自序',en:'自序'}}]},'front','en'),{title:'自序'});
});
test('local reader serves the location enhancement as executable code',async()=>{
 const {createReaderServer}=await import('../server/server.mjs'),fs=await import('node:fs/promises'),os=await import('node:os'),path=await import('node:path');
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'reader-location-')),server=await createReaderServer({bookPath:root+'/missing.json',recordsPath:root+'/records.json',portalDataDir:root+'/portal',env:{},allowLocal:true});
 try{await new Promise(r=>server.listen(0,'127.0.0.1',r));const response=await fetch('http://127.0.0.1:'+server.address().port+'/reader-location.mjs');assert.equal(response.status,200);assert.match(response.headers.get('content-type'),/javascript/);assert.match(await response.text(),/mountReaderLocation/);}finally{await new Promise(r=>server.close(r));await fs.rm(root,{recursive:true,force:true});}
});
test('display subscription follows layout and locale, delegates reveal and releases stale callbacks',async()=>{
 const {fixture}=await import('./annotation-dom-fixture.mjs'),{requestUiRoute}=await import('../app/ui-locale.mjs');await requestUiRoute('en');
 const {mountReaderLocation}=await location();assert.equal(typeof mountReaderLocation,'function');
 const {document,win}=fixture('<body class="is-focused"><header id="reading-header"></header><button id="open-book-info"></button><button id="open-chapter"></button><span id="running-progress"></span><div id="reading-pages"><article id="chapter-text"><section data-chapter-id="a"><p class="passage">Original</p></section></article></div><button id="reading-tools-trigger" aria-describedby="existing"></button><output id="page-position">Two pages · 2 / 5</output></body>');
 let resize,disconnected=0;win.ResizeObserver=class{constructor(fn){resize=fn;}observe(){}disconnect(){disconnected++;}};
 const book={title:{zh:'完整书名📚'},chapters:[{id:'a',kind:'body',title:{zh:'完整章节名'},number:1}],sections:[{chapterId:'a',paragraphs:[{id:'p',original:'Original'}]}]};
 let top=24;document.querySelector('[data-chapter-id]').getBoundingClientRect=()=>({top,bottom:top+2000});
 const revealed=[],tools={toolbar:{reveal:(...args)=>revealed.push(args)}},reader={getBook:()=>book,getChapterId:()=> 'a'};
 const before=win.requestAnimationFrame,frames=[];win.requestAnimationFrame=fn=>{frames.push(fn);return before(fn);};
 const handle=mountReaderLocation({document,tools,getReader:()=>reader});win.flushFrames();
 assert.match(document.getElementById('reading-location').textContent,/Chapter 1 \/ 1 · 0% within chapter/);
 assert.equal(document.getElementById('open-chapter').title,'完整章节名');
 top=-538;resize();win.flushFrames();assert.equal(document.getElementById('running-progress').textContent,'50%');
 document.body.dataset.paginated='true';document.dispatchEvent(new Event('reader:page'));win.flushFrames();assert.equal(document.getElementById('running-progress').textContent,'2 / 5');assert.equal(document.getElementById('running-progress').getAttribute('aria-label'),'Two pages · 2 / 5');assert.doesNotMatch(document.getElementById('reading-location').textContent,/%/);
 const move=new Event('pointermove');Object.assign(move,{pointerType:'mouse',clientY:8,buttons:0});document.dispatchEvent(move);assert.deepEqual(revealed,[],'pointer movement cannot wake pure reading');
 const stale=frames.at(-1);document.dispatchEvent(new Event('reader:session-changed'));stale();resize();win.flushFrames();
 assert.equal(disconnected,1);assert.equal(document.getElementById('reading-location'),null);assert.equal(document.getElementById('reading-tools-trigger').getAttribute('aria-describedby'),'existing');
 document.dispatchEvent(move);assert.equal(revealed.length,0);await requestUiRoute('ja');handle.unmount();assert.equal(disconnected,1);
});

test('reader location tooltips use public localized identities without changing reader source',async()=>{
 const {fixture}=await import('./annotation-dom-fixture.mjs'),{requestUiRoute}=await import('../app/ui-locale.mjs'),{mountReaderLocation}=await location();await requestUiRoute('en');
 const {document,win}=fixture('<body><header id="reading-header"></header><button id="open-book-info"></button><button id="open-chapter"></button><span id="running-progress"></span><div id="reading-pages"><article id="chapter-text"><section data-chapter-id="a"><p class="passage">Original</p></section></article></div><button id="reading-tools-trigger"></button><output id="page-position"></output></body>');win.ResizeObserver=class{observe(){}disconnect(){}};
 const book={bookId:'gutenberg-alice',visibility:'public',title:{zh:'爱丽丝梦游仙境',en:'Alice’s Adventures in Wonderland'},source:{structure:'source_chapters'},chapters:[{id:'a',kind:'body',number:1,titleAttribution:'editorial_navigation',title:{zh:'掉进兔子洞',en:'Down the Rabbit-Hole'}}],sections:[{chapterId:'a',paragraphs:[{id:'p',original:'Original'}]}]},before=JSON.stringify(book),handle=mountReaderLocation({document,tools:{toolbar:{reveal(){}}},getReader:()=>({getBook:()=>book,getChapterId:()=> 'a'})});
 try{win.flushFrames();assert.equal(document.getElementById('open-book-info').title,'Alice’s Adventures in Wonderland');assert.equal(document.getElementById('open-chapter').title,'Down the Rabbit-Hole');await requestUiRoute('ja');assert.equal(document.getElementById('open-book-info').title,'不思議の国のアリス');assert.equal(document.getElementById('open-chapter').title,'Down the Rabbit-Hole');assert.equal(JSON.stringify(book),before);}finally{handle.unmount();await requestUiRoute('en');}
});
test('a location module resolved after reader disposal cannot mount a new subscription',async()=>{
 const fs=await import('node:fs/promises'),vm=await import('node:vm');const source=await fs.readFile(new URL('../app/reader.js',import.meta.url),'utf8');
 const statement=source.split('\n').find(line=>line.startsWith('void import(')&&line.includes('mountReaderLocation'));assert.ok(statement);
 let mounts=0;vm.runInNewContext(statement.replace(/import\([^)]+\)/,'loading'),{loading:Promise.resolve({mountReaderLocation:()=>mounts++}),readerDisposed:true,document:{},readerTools:{}});await Promise.resolve();await Promise.resolve();assert.equal(mounts,0);
});
test('hub layout waits for optional styles and ignores a load completed after owner disposal',async()=>{
 const {fixture}=await import('./annotation-dom-fixture.mjs'),{loadReadingHubStyles}=await import('../app/reading-hub.mjs'),{mountReaderLocation}=await location();
 const {document,win}=fixture('<head></head><body><header id="reading-header"><button id="open-settings">Aa</button></header><span id="running-progress"></span><div id="reading-pages"><article id="chapter-text"></article></div><section id="reading-session"><button id="reading-tools-trigger"></button><div id="reading-tools-panel"></div></section></body>');
 win.ResizeObserver=class{observe(){}disconnect(){}};
 const settings=document.getElementById('open-settings'),handle=mountReaderLocation({document,tools:{toolbar:{reveal(){}}},getReader:()=>null});
 assert.equal(document.getElementById('reading-hub-primary'),null,'unstyled enhancement cannot move existing actions');
 assert.ok(document.getElementById('reading-header').contains(settings));
 const pending=loadReadingHubStyles(document);document.dispatchEvent(new Event('reader:session-changed'));
 document.querySelector('link[data-reading-hub-style]').dispatchEvent(new Event('load'));await pending;await Promise.resolve();
 assert.equal(document.getElementById('reading-hub-primary'),null,'an old owner cannot finish mounting after stylesheet load');
 assert.ok(document.getElementById('reading-header').contains(settings));handle.unmount();
});

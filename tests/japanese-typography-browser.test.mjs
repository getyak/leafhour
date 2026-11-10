import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';

// Opt in to the host's existing browser installation; the product gains no
// browser dependency and this fixture never opens an account or a service.
const browserModule=process.env.LEAFHOUR_PLAYWRIGHT_MODULE;
test('text language selects its font stack without losing the reader font choice', {skip:!browserModule}, async()=>{
  const {chromium}=await import(pathToFileURL(browserModule));
  const browser=await chromium.launch({channel:'chrome',headless:true});
  try{
    const page=await browser.newPage();
    await page.route('**/*',route=>route.abort());
    const [typography,reader]=await Promise.all(['typography.css','styles.css'].map(file=>readFile(new URL('../app/'+file,import.meta.url),'utf8')));
    await page.setContent(`<!doctype html><html lang="ja"><head><style>${typography.replace(/^@import[^;]+;/gm,'')}${reader}</style></head><body>
      <button id="ui">読書の設定</button>
      <article id="book-page" class="book-page" data-font-family="song" style="--book:var(--font-serif);--english:var(--font-latin);--reading-tracking:.07em;--reading-line:2.3">
        <div class="passage"><p id="ja" lang="ja">読書の時間。<span lang="en">Alice’s book</span></p></div>
        <div class="passage"><p id="zh" lang="zh-Hans">读书的时间。</p></div>
        <div class="passage"><p id="en" lang="en">Alice’s book</p></div>
      </article>
    </body></html>`);
    const style=selector=>page.locator(selector).evaluate(node=>{const css=getComputedStyle(node);return {family:css.fontFamily,tracking:css.letterSpacing,line:css.lineHeight,lineBreak:css.lineBreak};});
    const japanese=await style('#ja'),chinese=await style('#zh'),english=await style('#en');
    assert.match(japanese.family,/Hiragino Mincho ProN|Yu Mincho/,'Japanese prose must reach a Japanese serif before a Chinese face');
    assert.doesNotMatch(japanese.family,/Songti SC|Noto Serif CJK SC|Leafhour WenKai/);
    assert.match(chinese.family,/Songti SC/,'a Chinese original keeps its own font stack inside Japanese UI');
    assert.doesNotMatch(chinese.family,/Hiragino Mincho/);
    assert.ok(english.family.indexOf('Leafhour Serif')<english.family.indexOf('Songti SC'),'the English original retains the Latin-first stack');
    assert.equal(japanese.lineBreak,'strict');
    assert.equal(chinese.lineBreak,'auto','Japanese line-breaking rules must not leak into Chinese originals');
    assert.equal(english.lineBreak,'auto');
    assert.equal(japanese.tracking,'1.54px','the saved .07em tracking remains effective');
    assert.equal(japanese.line,'50.6px','the saved 2.3 line height remains effective');
    assert.match((await style('#ui')).family,/Hiragino Sans|Yu Gothic/,'UI controls keep a Japanese sans stack');
    const japaneseStacks=await page.locator('#ja').evaluate(node=>Object.fromEntries(['--font-serif','--font-latin','--font-cjk-serif','--font-sans','--font-hand'].map(key=>[key,getComputedStyle(node).getPropertyValue(key).trim()])));
    for(const [key,native]of [['--font-serif','Hiragino Mincho ProN'],['--font-latin','Hiragino Mincho ProN'],['--font-cjk-serif','Hiragino Mincho ProN'],['--font-sans','Hiragino Sans'],['--font-hand','YuKyokasho']]){
      const stack=japaneseStacks[key];
      assert.ok(stack.includes('Leafhour CJK')&&stack.indexOf(native)<stack.indexOf('Leafhour CJK'),key+' must prefer native Japanese faces while keeping the existing CJK coverage fallback for stock hosts');
      assert.match(stack,/"Leafhour CJK", (?:sans-serif|serif)$/);
    }

    await page.locator('#book-page').evaluate(node=>{node.dataset.fontFamily='kai';node.style.setProperty('--book','var(--font-hand)');});
    assert.match((await style('#ja')).family,/Yu Kyokasho/,'the Japanese handwritten choice must survive a language boundary');
    assert.match((await style('#zh')).family,/Leafhour WenKai/,'the same saved choice uses the Chinese handwritten stack for Chinese text');
    await page.locator('#book-page').evaluate(node=>{node.dataset.fontFamily='sans';node.style.setProperty('--book','var(--interface)');node.style.setProperty('--english','var(--interface)');});
    assert.match((await style('#ja')).family,/Hiragino Sans|Yu Gothic/);
    assert.doesNotMatch((await style('#ja')).family,/Leafhour Serif/);
    assert.match((await style('#en')).family,/-apple-system/,'the explicit sans choice also applies to the English original');

    await page.locator('html').evaluate(node=>node.lang='en');
    assert.match((await style('#ja')).family,/Hiragino Sans|Yu Gothic/,'Japanese source text keeps its stack when only the UI language changes');
    assert.equal(await page.locator('#zh').textContent(),'读书的时间。','the original text is untouched');
  }finally{await browser.close();}
});

test('Japanese home headings fit narrow screens with or without scroll enhancement', {skip:!browserModule}, async()=>{
  const {chromium}=await import(pathToFileURL(browserModule));
  const browser=await chromium.launch({channel:'chrome',headless:true});
  try{
    const page=await browser.newPage({viewport:{width:320,height:780},reducedMotion:'reduce'});
    await page.route('**/*',route=>route.abort());
    const files=['typography.css','portal.css','home-story.css'];
    const css=(await Promise.all(files.map(file=>readFile(new URL('../app/'+file,import.meta.url),'utf8')))).join('\n').replace(/^@import[^;]+;/gm,'');
    await page.setContent(`<!doctype html><html lang="ja"><head><style>${css}</style></head><body><main id="home-view"><section class="home-hero"><div class="hero-copy"><h1>一冊の本に、<br>もう少し時間を。</h1></div></section></main></body></html>`);
    const measure=()=>page.locator('h1').evaluate(node=>{const css=getComputedStyle(node),box=node.getBoundingClientRect();return {height:box.height,line:parseFloat(css.lineHeight),tracking:parseFloat(css.letterSpacing),overflow:document.documentElement.scrollWidth>innerWidth};});
    const fallback=await measure();
    assert.equal(Math.round(fallback.height/fallback.line),2,'without scroll enhancement the authored two lines must not become three');
    assert.ok(fallback.tracking>=0,'Japanese headings must not inherit Latin negative tracking');
    assert.equal(fallback.overflow,false);
    await page.locator('.home-hero').evaluate(node=>node.dataset.scrollStory='true');
    assert.equal(Math.round((await measure()).height/(await measure()).line),2);
    assert.equal(await page.locator('h1').textContent(),'一冊の本に、もう少し時間を。');
  }finally{await browser.close();}
});

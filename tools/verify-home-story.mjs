// LEAFHOUR_PLAYWRIGHT_MODULE=/path/to/playwright/index.mjs node tools/verify-home-story.mjs --local /tmp/leafhour-home
// A public URL can replace --local. The private shell always uses an isolated server.
import assert from 'node:assert/strict';
import {mkdir,mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createReaderServer} from '../server/server.mjs';

const [target,output,scope]=process.argv.slice(2);
if(!target||!output)throw Error('Expected --local or a public base URL, followed by an output directory');
if(scope&&scope!=='--library-only')throw Error('Unexpected option '+scope);
const modulePath=process.env.LEAFHOUR_PLAYWRIGHT_MODULE;
const {chromium}=await import(modulePath?pathToFileURL(modulePath):'playwright');
const executablePath=process.env.LEAFHOUR_CHROMIUM_EXECUTABLE||
 (process.platform==='darwin'?'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome':undefined);
const scenarios=[
 // width, height, page language, color scheme, JavaScript
 [1440,900,'en','light',true],[390,844,'en','dark',true],
 [1440,900,'zh-Hans','dark',true],[390,844,'zh-Hans','light',true],
 [1100,800,'zh-Hant','light',true],[375,812,'zh-Hant','dark',true],
 [1440,900,'ja','dark',true],[320,700,'ja','light',true],
 [1440,900,'en','light',false],[390,844,'zh-Hans','dark',false]
];
const books={
 alice:{id:'gutenberg-alice',passage:'01b38ea4c710a84b-p00008',original:/pictures or conversations/},
 tao:{id:'gutenberg-tao-te-ching-zh',passage:'5cf18c66f57352f3-p00001',original:/道可道/}
};
const filmAsset=/^\/brand-assets\/product\/leafhour\./;
const results=[];
async function href(page,selector){
 const link=page.locator(selector);
 assert.ok(await link.isVisible(),selector+' should be visible');
 const url=new URL(await link.getAttribute('href'),page.url());
 assert.equal(url.origin,new URL(page.url()).origin,selector);
 return url;
}
async function checkSample(page,code,js){
 const source=books[code];
 assert.match(await page.locator('.sample-original').innerText(),source.original);
 const url=await href(page,'.sample-footer a');
 assert.equal(url.pathname,'/read');
 assert.equal(url.searchParams.get('book'),source.id);
 assert.equal(url.searchParams.get('passage'),source.passage);
 assert.equal(url.searchParams.get('layer'),'original');
 if(!js)return;
 await page.locator('[data-demo-mode="ask"]').click();
 const answer=page.locator('#demo-ask [data-example]:visible');
 assert.equal(await answer.getAttribute('data-example'),code);
 for(const selector of ['h3','span','p'])assert.ok((await answer.locator(selector).innerText()).trim());
 assert.ok(await page.locator('.sample-original').isVisible());
 assert.ok(await page.locator('#demo-translate').isHidden());
 await page.locator('[data-demo-return]').click();
 const read=page.locator('[data-demo-mode="read"]');
 assert.equal(await read.getAttribute('aria-pressed'),'true');
 assert.ok(await read.evaluate(button=>button===document.activeElement));
 assert.ok(await page.locator('#demo-ask').isHidden());
 await page.locator('[data-demo-mode="translate"]').click();
 assert.ok(await page.locator('#demo-translate').isVisible());
}

async function checkFilm(page,locale,shot){
 const video=page.locator('#home-film video'),dialog=page.locator('#home-film');
 await page.locator('#film').click();
 await dialog.waitFor();
 await page.waitForFunction(()=>{
  const film=document.querySelector('#home-film video');
  return film.currentTime>0.15;
 });
 const playback=await video.evaluate(v=>{
  v.pause();
  return {duration:v.duration,languages:Array.from(v.textTracks,t=>t.language)};
 });
 assert.equal(playback.duration,20);
 assert.equal(playback.languages[0],locale);
 assert.equal(new Set(playback.languages).size,4);
 assert.equal(await video.locator('track[default]').count(),0);
 await video.evaluate(v=>{v.textTracks[0].mode='hidden';});
 await page.waitForFunction(()=>document.querySelector('#home-film video').textTracks[0].cues?.length>0);
 await video.evaluate(v=>{v.currentTime=11.5;});
 await page.waitForFunction(()=>{
  const film=document.querySelector('#home-film video');
  return !film.seeking&&film.readyState>=2&&Math.abs(film.currentTime-11.5)<.1;
 });
 await page.mouse.move(1,1);
 await shot('answer');
 await page.keyboard.press('Escape');
 await dialog.waitFor({state:'hidden'});
 await page.waitForFunction(()=>document.activeElement?.id==='film');
 await page.goto(page.url()+'#film');
 await dialog.waitFor();
 assert.ok(await video.evaluate(v=>v.paused&&v.poster.endsWith('leafhour.webp')));
 await page.locator('[data-film-close]').click();
 await page.waitForFunction(()=>!location.hash);
 return playback;
}

async function checkHome(page,base,scenario,shot){
 const [width,height,locale,,js]=scenario;
 const media=[],badResponses=[];
 page.on('request',req=>{
  const path=new URL(req.url()).pathname;
  if(filmAsset.test(path))media.push(path);
 });
 page.on('response',r=>{if(r.status()>=400)badResponses.push([r.status(),new URL(r.url()).pathname]);});
 const response=await page.goto(base+'/'+locale.toLowerCase(),{waitUntil:'domcontentloaded'});
 assert.equal(response.status(),200);
 assert.equal(await page.locator('html').getAttribute('lang'),locale);
 await page.locator('.riverbank').evaluate(image=>image.decode());
 await page.evaluate(()=>document.fonts.ready);
 const initial=await page.evaluate(()=>{
  const rect=s=>document.querySelector(s).getBoundingClientRect().toJSON();
  return {title:document.title,heading:rect('.home-hero h1'),action:rect('.hero-actions .primary'),
   background:getComputedStyle(document.body).backgroundColor,
   art:document.querySelector('.riverbank').naturalWidth,scrollWidth:document.documentElement.scrollWidth};
 });
 await shot('hero');
 assert.ok(initial.title&&initial.art>0,'Missing title or riverbank illustration');
 assert.ok(initial.scrollWidth<=width,'Homepage overflows its viewport');
 for(const rect of [initial.heading,initial.action]){
  assert.ok(rect.width>0&&rect.left>=0&&rect.right<=width+1&&rect.top>=0&&rect.bottom<=height+1,'Heading and CTA fit on arrival');
 }
 const expected=locale==='en'?'tao':'alice';
 for(const selector of ['.hero-actions .primary','.home-footer-cta']){
  const url=await href(page,selector);
  assert.equal(url.pathname,'/read',selector);
  assert.equal(url.searchParams.get('book'),books[expected].id);
 }
 const account=await href(page,'#account-button');
 assert.equal(account.pathname,'/library');
 assert.equal(account.searchParams.get('login'),'1');
 assert.equal((await href(page,'#film')).pathname,'/brand-assets/product/leafhour.mp4');
 assert.deepEqual(media,[],'Film files should load only on demand');
 const playback=js?await checkFilm(page,locale,shot):null;
 assert.equal(await page.locator('.demo-mode-controls').isVisible(),js);
 assert.ok(await page.locator('.sample-translation p').isVisible());
 await page.locator('#product-stage').scrollIntoViewIfNeeded();
 await shot('sample');
 await checkSample(page,expected,js);
 if(js){
  const picker=page.locator('.sample-languages select');
  assert.equal(await picker.inputValue(),locale);
  await picker.selectOption('es');
  assert.match(await page.locator('.sample-translation p').innerText(),/Alicia/);
  await checkSample(page,'alice',true);
  if(expected!=='tao'){
   await picker.selectOption('en');
   await checkSample(page,'tao',true);
  }
 }
 const cards=page.locator('#featured-books .book-card');
 const count=await cards.count();
 assert.ok(count>=3,'Expected a shelf of public books');
 for(const card of await cards.all()){
  await card.scrollIntoViewIfNeeded();
  const url=new URL(await card.getAttribute('href'),page.url());
  assert.equal(url.pathname,'/read');
  assert.match(url.searchParams.get('book'),/^gutenberg-/);
  await card.locator('img').evaluate(img=>img.decode());
 }
 await shot('shelf');
 assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
 assert.deepEqual(badResponses,[]);
 return {initial,playback,books:count};
}

async function checkLibrary(page,base,shot){
 // Start with an empty cache. A navigation from the homepage can reuse its
 // decoded image in the hidden DOM without transferring it over the network.
 const html=await page.request.get(base+'/en');
 const account=(await html.text()).match(/id="account-button" href="([^"]+)"/)?.[1];
 assert.ok(account);
 const requests=[];
 page.on('request',req=>requests.push(new URL(req.url()).pathname));
 await page.goto(new URL(account.replaceAll('&amp;','&'),base).href,{waitUntil:'domcontentloaded'});
 await page.locator('#auth-dialog[open]').waitFor();
 assert.equal(new URL(page.url()).pathname,'/library');
 await page.keyboard.press('Escape');
 await page.locator('#auth-dialog').waitFor({state:'hidden'});
 assert.ok(await page.locator('#home-view').isHidden());
 await page.locator('#library-books[aria-busy="false"] .book-card-link').first().waitFor();
 assert.ok(requests.includes('/api/auth/session'));
 const marketing=requests.filter(path=>filmAsset.test(path)||/^\/(?:home-(?:story|public)\.css|brand-assets\/riverbank)/.test(path));
 assert.deepEqual(marketing,[],'Private shelf should not load campaign artwork or styles');
 await shot('shelf');
 return {books:await page.locator('#library-books .book-card').count()};
}

await mkdir(output,{recursive:true});
const dir=await mkdtemp(join(tmpdir(),'leafhour-home-'));
let browser,server;
async function run(name,options,check){
 const context=await browser.newContext({...options,reducedMotion:'reduce'});
 const page=await context.newPage(),errors=[];
 page.setDefaultTimeout(30000);
 page.setDefaultNavigationTimeout(45000);
 page.on('pageerror',err=>errors.push(err.message));
 const shot=label=>page.screenshot({path:join(output,name+'-'+label+'.png')});
 try{
  const details=await check(page,shot);
  assert.deepEqual(errors,[]);
  results.push({name,passed:true,...details});
  console.log('PASS',name);
 }catch(error){
  await shot('failure').catch(()=>{});
  results.push({name,passed:false,error:error.message,errors});
  console.error('FAIL',name,error.message);
  process.exitCode=1;
 }finally{await context.close();}
}
try{
 server=await createReaderServer({bookPath:join(dir,'missing.json'),recordsPath:join(dir,'records.json'),
  allowLocal:false,env:{},translator:null,chatGenerator:null,sendCode:null});
 await new Promise((resolve,reject)=>server.once('error',reject).listen(0,'127.0.0.1',resolve));
 const isolated='http://127.0.0.1:'+server.address().port,base=target==='--local'?isolated:new URL(target).origin;
 browser=await chromium.launch({headless:true,executablePath});
 await run('anonymous-library',{},(page,shot)=>checkLibrary(page,isolated,shot));
 for(const scenario of scope==='--library-only'?[]:scenarios){
  const [width,height,locale,colorScheme,javaScriptEnabled]=scenario;
  const name=[width,locale,colorScheme,javaScriptEnabled?'js':'nojs'].join('-');
  await run(name,{viewport:{width,height},colorScheme,javaScriptEnabled},
   (page,shot)=>checkHome(page,base,scenario,shot));
 }
 const report={results,passed:results.every(r=>r.passed),limits:['Chromium viewports only. The library check runs on an isolated local HTTP server without signing in.']};
 await writeFile(join(output,'report.json'),JSON.stringify(report,null,2)+'\n');
}finally{
 await browser?.close();
 if(server?.listening){server.closeAllConnections();await new Promise(resolve=>server.close(resolve));}
 await rm(dir,{recursive:true,force:true});
}

import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

// Optional browser harness: LEAFHOUR_PLAYWRIGHT_MODULE=/path/to/playwright-core/index.mjs
// node tools/verify-page-turn-browser.mjs [output-directory]
const root = path.resolve(fileURLToPath(new URL('..', import.meta.url)));
const outputDirectory = process.argv[2] ? path.resolve(process.argv[2]) : null;
const playwrightPath = process.env.LEAFHOUR_PLAYWRIGHT_MODULE; 
const { chromium } = await import(playwrightPath ? pathToFileURL(playwrightPath) : 'playwright-core');
const mime = { '.mjs': 'text/javascript', '.js': 'text/javascript', '.css': 'text/css' };
const html = `<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="/app/reader-paper.css" data-reader-paper><style>
html,body{margin:0;background:#f8f6ef;font:20px/1.8 Georgia,serif}body[data-paginated=true]{background:#f8f6ef}
body[data-paginated=true] .book-page{width:390px;height:700px;margin:0;padding:24px 22px;position:relative;box-sizing:border-box;overflow:hidden;background:#f8f6ef}
body[data-paginated=true] #chapter-text{width:346px;height:652px;column-count:1;column-gap:72px;position:relative}
.passage{margin:0 0 18px;break-inside:avoid;font-size:18px;line-height:1.8}
.paper-turn-handle{position:absolute;bottom:0;width:44px;height:64px;}
.paper-turn-handle.is-next{right:0}.paper-turn-handle.is-previous{left:0}
#page-turn-hud{position:fixed;left:8px;top:8px;z-index:99;background:#fff;border:1px solid #999;font:12px monospace;padding:4px;white-space:pre;display:none}
</style></head><body data-paginated="true"><div id="page-turn-hud"></div><main id="book-page" class="book-page" tabindex="-1"><div id="reading-pages"><article id="chapter-text"></article><span id="page-end"></span></div></main>
<script type="module">
import mountReaderPageSurface from '/app/reader-page-surface.mjs';
function pageTurnOwnsProgressInput(event,paged){
  if(event?.target?.closest?.('.paper-turn-handle,[data-paper-turning],[data-paper-dragging],[data-page-turn]'))return true;
  return event?.type==='keydown'&&paged&&document.body?.dataset?.paginated==='true'&&['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','PageUp','PageDown',' '].includes(event.key);
}
const mode=new URLSearchParams(location.search).get('mode')||'perf';
const paragraphs=mode==='perf'?120:40,spans=mode==='perf'?6:3;
const text=document.getElementById('chapter-text');
for(let i=0;i<paragraphs;i++){
  const p=document.createElement('p');p.className='passage';p.dataset.id='p'+i;
  for(let j=0;j<spans;j++){
    const s=document.createElement('span');
    s.textContent='P'+i+'°'+j+' '+(mode==='perf'?'The river bends around the old mill. A bell rings far away. ':('Short passage '+i+' text with 中文 and selection.'));
    p.append(s);
  }
  text.append(p);
}
window.__reduceMotion=false;
window.matchMedia=query=>({matches:window.__reduceMotion&&String(query).includes('prefers-reduced-motion'),media:String(query),addEventListener(){},removeEventListener(){},addListener(){},removeListener(){}});
const state={page:0,chapter:0,pages:parseInt(new URLSearchParams(location.search).get('pages')||'100',10),chapters:2,commits:[],progress:[],guardWrites:0};
window.__state=state;
function advance(direction){
  let next=state.page+direction;
  if(next>=state.pages){if(state.chapter+1>=state.chapters)return false;state.chapter++;state.page=0;}
  else if(next<0){if(state.chapter===0)return false;state.chapter--;state.page=state.pages-1;}
  else state.page=next;
  const at=performance.now();
  state.commits.push({direction,chapter:state.chapter,page:state.page,trusted:false,at});
  state.progress.push({chapter:state.chapter,page:state.page,at});
  document.dispatchEvent(new CustomEvent('reader:page',{detail:{trusted:false}}));
  return true;
}
const surface=mountReaderPageSurface({document,viewport:document.getElementById('reading-pages'),text,
  getGeometry:()=>({active:true,page:state.page,count:state.pages,columns:1,gap:48,step:390,previous:state.page>0||state.chapter>0,next:state.page<state.pages-1||state.chapter<state.chapters-1}),
  isBlocked:()=>false,onTurn:(direction)=>advance(direction)});
window.__surface=surface;
// Mirror the reader's generic reading-input persistence guard for page controls.
for(const type of ['pointerdown','touchstart','touchmove','keydown'])document.addEventListener(type,event=>{if(!event.isTrusted&&!window.__synthetic)return;if(!pageTurnOwnsProgressInput(event,true))state.guardWrites++;},true);
document.addEventListener('pointerdown',e=>{window.__dragStart=e.timeStamp;window.__perf.downStart=performance.now();},true);
document.addEventListener('pointermove',e=>{window.__perf.moveStart=performance.now();window.__moveAt=e.timeStamp;},true);
window.__perf={};
const nextHandle=document.querySelector('.paper-turn-handle.is-next');
const previousHandle=document.querySelector('.paper-turn-handle.is-previous');
nextHandle.addEventListener('pointerdown',()=>{window.__perf.downEnd=performance.now();});
nextHandle.addEventListener('pointermove',()=>{window.__perf.moveEnd=performance.now();});
window.__ready=true;

function fire(node,type,x,time){
  const event=new PointerEvent(type,{bubbles:true,cancelable:true,button:0,isPrimary:true,pointerId:7,clientX:x});
  Object.defineProperty(event,'timeStamp',{value:time});
  node.dispatchEvent(event);
}
window.__replayNativeClick=window.__replayNativeClick||null;
window.__synthetic=false;
window.__installSyntheticCapture=function(){
  window.__synthetic=true;
  Element.prototype.setPointerCapture=function(){};
  Element.prototype.hasPointerCapture=function(){return false};
  Element.prototype.releasePointerCapture=function(){};
};
window.__drag=function(direction,{distance=80,duration=50,pullback=0,pullbackDuration=50,releaseDelay=5,base=0}={}){
  const node=direction===1?nextHandle:previousHandle,start=direction===1?370:20;
  fire(node,'pointerdown',start,base);
  fire(node,'pointermove',start-distance*direction,base+duration);
  if(pullback)fire(node,'pointermove',start-(distance-pullback)*direction,base+duration+Math.max(8,pullbackDuration));
  fire(node,'pointerup',start-(distance-pullback)*direction,base+duration+(pullback?Math.max(8,pullbackDuration):0)+releaseDelay);
};
window.__replay300=function(){
  window.__installSyntheticCapture();
  let seed=0x51a7;
  const random=()=>{seed=(seed*1664525+1013904223)>>>0;return seed/0x100000000};
  const jitter=span=>Math.round((random()*2-1)*span);
  const result={passed:0,misTurns:0,duplicateSubmits:0,cancelWrites:0,classes:{}};
  const reset=(pages=4)=>{state.chapter=0;state.page=0;state.pages=pages;state.chapters=2;state.commits=[];state.progress=[];state.guardWrites=0;window.__reduceMotion=false;};
  const verify=(expected,kind)=>{
    const ok=state.chapter===expected.chapter&&state.page===expected.page&&state.commits.length===expected.commits&&state.progress.length===expected.commits&&state.guardWrites===0;
    if(ok){result.passed++;result.classes[kind]=(result.classes[kind]||0)+1;}
    else if(kind==='pullback'||kind==='selection')result.cancelWrites++;
    else if(kind==='consecutive')result.duplicateSubmits++;
    else result.misTurns++;
  };
  for(let i=0;i<50;i++){
    reset();window.__drag(1,{distance:80+jitter(6),duration:40+jitter(8),base:i*10000});verify({chapter:0,page:1,commits:1},'light-flick');
    reset();window.__drag(1,{distance:320,duration:400,pullback:20+jitter(4),pullbackDuration:50,base:i*10000});verify({chapter:0,page:0,commits:0},'pullback');
    reset();for(let n=0;n<3;n++)window.__drag(1,{distance:80,duration:30,base:i*10000+n*80});verify({chapter:0,page:3,commits:3},'consecutive');
    reset();state.page=3;window.__drag(1,{distance:90,duration:45,base:i*10000});verify({chapter:1,page:0,commits:1},'cross-chapter');
    reset();const range=document.createRange();range.selectNodeContents(text.querySelector('.passage'));const selection=getSelection();selection.removeAllRanges();selection.addRange(range);const selectedText=selection.toString();window.__drag(1,{distance:320,duration:400,pullback:20,pullbackDuration:50,base:i*10000});const selectionKept=getSelection().toString()===selectedText&&selectedText.length>0;verify({chapter:0,page:0,commits:0},'selection');if(!selectionKept)result.cancelWrites++;getSelection().removeAllRanges();
    reset();window.__reduceMotion=true;window.__drag(1,{distance:80,duration:40,base:i*10000});window.__drag(1,{distance:320,duration:400,pullback:20,pullbackDuration:50,base:i*10000+500});verify({chapter:0,page:1,commits:1},'reduced-motion');
  }
  return result;
};
window.__startPerf=function(){state.page=0;state.chapter=0;state.pages=100;state.commits=[];state.progress=[];};
</script></body></html>`;

const server=http.createServer((req,res)=>{
  const url=new URL(req.url,'http://127.0.0.1');
  if(url.pathname==='/bench.html'){res.writeHead(200,{'content-type':'text/html'});res.end(html);return;}
  if(url.pathname==='/favicon.ico'){res.writeHead(204);res.end();return;}
  const file=path.join(root,decodeURIComponent(url.pathname));
  if(!file.startsWith(root)||!fs.existsSync(file)){res.writeHead(404);res.end('not found');return;}
  res.writeHead(200,{'content-type':mime[path.extname(file)]||'application/octet-stream'});fs.createReadStream(file).pipe(res);
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const port=server.address().port;
const browser=await chromium.launch({headless:true,channel:'chrome'});
try{
  const perfPage=await browser.newPage({viewport:{width:390,height:700},deviceScaleFactor:1});
  const errors=[];perfPage.on('pageerror',e=>errors.push(String(e)));perfPage.on('console',m=>{if(m.type()==='error')errors.push(m.text());});
  await perfPage.goto(`http://127.0.0.1:${port}/bench.html?mode=perf&pages=100`);
  await perfPage.waitForFunction(()=>window.__ready===true);
  await perfPage.evaluate(()=>window.__startPerf());
  await perfPage.waitForTimeout(100);
  const handle=await perfPage.locator('.paper-turn-handle.is-next').boundingBox();
  const x=handle.x+handle.width/2,y=handle.y+handle.height/2;
  const samples=[];
  for(let i=0;i<60;i++){
    await perfPage.mouse.move(x,y);
    await perfPage.mouse.down();
    await perfPage.mouse.move(x-160,y,{steps:1});
    const latency=await perfPage.evaluate(()=>new Promise(resolve=>requestAnimationFrame(ts=>resolve(ts-window.__moveAt))));
    const state=await perfPage.evaluate(()=>{const s=window.__state,p=window.__perf;return {page:s.page,commits:s.commits.length,progress:s.progress.length,guardWrites:s.guardWrites,layer:!!document.querySelector('.paper-turn-layer'),downMs:p.downEnd-p.downStart,moveMs:p.moveEnd-p.moveStart,chars:window.__state&&document.getElementById('chapter-text').textContent.length,elements:document.getElementById('chapter-text').querySelectorAll('*').length};});
    samples.push({latency,downMs:state.downMs,moveMs:state.moveMs,layer:state.layer,page:state.page});
    await perfPage.mouse.up();
  }
  const values=samples.map(s=>s.latency).sort((a,b)=>a-b);
  const pct=(arr,p)=>arr[Math.min(arr.length-1,Math.floor((arr.length-1)*p))];
  const perfState=await perfPage.evaluate(()=>({page:window.__state.page,commits:window.__state.commits.length,progress:window.__state.progress.length,guardWrites:window.__state.guardWrites,chars:document.getElementById('chapter-text').textContent.length,elements:document.getElementById('chapter-text').querySelectorAll('*').length}));
  const perf={samples:values.length,p50Ms:pct(values,.5),p95Ms:pct(values,.95),maxMs:values.at(-1),downP95Ms:pct(samples.map(s=>s.downMs).sort((a,b)=>a-b),.95),state:perfState,allAnimated:samples.every(s=>s.layer),errors};

  const replayPage=await browser.newPage({viewport:{width:390,height:700},deviceScaleFactor:1});
  const replayErrors=[];replayPage.on('pageerror',e=>replayErrors.push(String(e)));replayPage.on('console',m=>{if(m.type()==='error')replayErrors.push(m.text());});
  await replayPage.goto(`http://127.0.0.1:${port}/bench.html?mode=replay&pages=4`);
  await replayPage.waitForFunction(()=>window.__ready===true);
  const replay=await replayPage.evaluate(()=>window.__replay300());
  replay.errors=replayErrors;
  let recording=null;
  if(outputDirectory){
    fs.mkdirSync(outputDirectory,{recursive:true});
    const videoDir=fs.mkdtempSync(path.join(outputDirectory,'.video-'));
    const context=await browser.newContext({viewport:{width:390,height:700},deviceScaleFactor:1,recordVideo:{dir:videoDir,size:{width:390,height:700}}});
    const demo=await context.newPage();
    const demoErrors=[];demo.on('pageerror',e=>demoErrors.push(String(e)));demo.on('console',m=>{if(m.type()==='error')demoErrors.push(m.text());});
    await demo.goto(`http://127.0.0.1:${port}/bench.html?mode=replay&pages=10`);
    await demo.waitForFunction(()=>window.__ready===true);
    await demo.evaluate(()=>{
      const s=window.__state;s.page=0;s.chapter=0;s.pages=10;s.chapters=2;s.commits=[];s.progress=[];s.guardWrites=0;
      window.__reduceMotion=false;window.__timeline=[];window.__selectionKept=null;window.__class='idle';
      window.__mark=(type,extra={})=>window.__timeline.push({t:performance.now(),type,...extra});
      for(const type of ['pointerdown','pointermove','pointerup','pointercancel'])document.addEventListener(type,event=>{if(event.target?.closest?.('.paper-turn-handle'))window.__mark(type,{x:Math.round(event.clientX),handle:event.target.className});},true);
      const hud=document.getElementById('page-turn-hud');hud.style.display='block';
      const paint=()=>{const state=window.__state;hud.textContent=`t=${performance.now().toFixed(0)}ms\nclass=${window.__class}\npage=${state.chapter}:${state.page}\ncommits=${state.commits.length} progress=${state.progress.length}`;requestAnimationFrame(paint);};paint();
    });
    await demo.waitForTimeout(250);
    const box=await demo.locator('.paper-turn-handle.is-next').boundingBox();
    const x=box.x+box.width/2,y=box.y+box.height/2;
    const mark=async(name,extra={})=>demo.evaluate(([name,extra])=>{window.__class=name;window.__mark('class',{name,...extra});},[name,extra]);
    const flick=async()=>{await demo.mouse.move(x,y);await demo.mouse.down();await demo.mouse.move(x-80,y);await demo.waitForTimeout(16);await demo.mouse.up();};
    const pullback=async()=>{
      await demo.mouse.move(x,y);await demo.mouse.down();
      for(let k=1;k<=10;k++){await demo.mouse.move(x-k*32,y);await demo.waitForTimeout(30);}
      for(let k=1;k<=3;k++){await demo.mouse.move(x-320+k*7,y);await demo.waitForTimeout(16);}
      await demo.waitForTimeout(5);await demo.mouse.up();
    };
    await mark('light-flick');await flick();await demo.waitForTimeout(380);
    await mark('pullback');await pullback();await demo.waitForTimeout(480);
    await mark('consecutive');for(let n=0;n<3;n++){await flick();await demo.waitForTimeout(80);}await demo.waitForTimeout(420);
    await mark('cross-chapter');await demo.evaluate(()=>{window.__state.chapter=0;window.__state.page=window.__state.pages-1;});await demo.waitForTimeout(60);await flick();await demo.waitForTimeout(420);
    await mark('selection');await demo.evaluate(()=>{const range=document.createRange();range.selectNodeContents(document.querySelector('.passage'));const selection=getSelection();selection.removeAllRanges();selection.addRange(range);});await demo.waitForTimeout(120);await flick();await demo.waitForTimeout(120);await demo.evaluate(()=>{window.__selectionKept=getSelection().toString().length>0;getSelection().removeAllRanges();});await demo.waitForTimeout(240);
    await mark('reduced-motion');await demo.evaluate(()=>{window.__reduceMotion=true;});await demo.waitForTimeout(60);await flick();await demo.waitForTimeout(180);await pullback();await demo.waitForTimeout(240);
    await mark('done');await demo.waitForTimeout(260);
    const timeline=await demo.evaluate(()=>({events:window.__timeline,commits:window.__state.commits,progress:window.__state.progress,selectionKept:window.__selectionKept,state:{page:window.__state.page,chapter:window.__state.chapter,commits:window.__state.commits.length,progress:window.__state.progress.length,guardWrites:window.__state.guardWrites}}));
    const video=demo.video();
    await context.close();
    let videoPath=null;
    try{videoPath=await video.path();}catch{}
    if(videoPath&&fs.existsSync(videoPath))fs.copyFileSync(videoPath,path.join(outputDirectory,'page-turn.webm'));
    fs.writeFileSync(path.join(outputDirectory,'page-turn-timeline.json'),JSON.stringify({platform:'Web',fixture:'390x700, snapshot budget 840 elements / 47580 chars',events:[...timeline.events].sort((a,b)=>a.t-b.t),commits:timeline.commits,progress:timeline.progress,selectionKept:timeline.selectionKept,state:timeline.state,errors:demoErrors},null,2));
    recording={video:videoPath?'page-turn.webm':null,timeline:'page-turn-timeline.json',events:timeline.events.length,selectionKept:timeline.selectionKept,commits:timeline.commits.length,progress:timeline.progress.length,guardWrites:timeline.state.guardWrites,errors:demoErrors};
  }
  const report={generatedAt:new Date().toISOString(),web:{performance:perf,replay,recording}};
  if(outputDirectory){fs.mkdirSync(outputDirectory,{recursive:true});fs.writeFileSync(path.join(outputDirectory,'page-turn-web-metrics.json'),JSON.stringify(report,null,2));}
  console.log(JSON.stringify(report,null,2));
  if(perf.p95Ms>50||!perf.allAnimated||perfState.commits!==60||perfState.progress!==60||perfState.guardWrites!==0||perf.errors.length)process.exitCode=1;
  if(replay.passed!==300||replay.misTurns!==0||replay.duplicateSubmits!==0||replay.cancelWrites!==0||replay.errors.length)process.exitCode=1;
} finally {await browser.close();server.close();}

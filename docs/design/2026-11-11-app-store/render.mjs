import {mkdir,writeFile,readFile} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {dirname,resolve} from 'node:path';
import {createServer} from 'node:http';
import {createHash} from 'node:crypto';
const root=dirname(fileURLToPath(import.meta.url));
// Use an existing Playwright installation; no download or paid service needed.
const {chromium}=await import(process.env.PLAYWRIGHT_MODULE||'playwright');
const types={'.html':'text/html','.json':'application/json','.png':'image/png'};
const server=createServer(async(req,res)=>{
 try{const name=decodeURIComponent(new URL(req.url,'http://localhost').pathname);const file=resolve(root,'.'+name);
  if(!file.startsWith(root+'/')){res.writeHead(403).end();return}
  res.setHeader('Content-Type',types[file.slice(file.lastIndexOf('.'))]||'application/octet-stream');res.end(await readFile(file));
 }catch{res.writeHead(404).end()}
});await new Promise(r=>server.listen(0,'127.0.0.1',r));
const origin='http://127.0.0.1:'+server.address().port;
const browser=await chromium.launch({headless:true,...(process.env.CHROMIUM_PATH?{executablePath:process.env.CHROMIUM_PATH}:{})});
const manifest=[];const frames=['01-library','02-reading','03-listening','04-squirrel','05-languages'];
const selected=new Set(process.argv.slice(2));
for(const family of selected)if(!['iphone','iphone-large','ipad'].includes(family))throw Error('Unknown export family: '+family);
try{
 for(const [family,w,h] of [['iphone',1206,2622],['iphone-large',1320,2868],['ipad',2064,2752]].filter(([family])=>!selected.size||selected.has(family))){
  await mkdir(resolve(root,'exports',family),{recursive:true});
  const page=await browser.newPage({viewport:{width:w,height:h},deviceScaleFactor:1,colorScheme:'light'});
  for(const frame of frames){
   await page.goto(origin+'/studio.html?export=1&family='+family+'&frame='+frame);
   await page.waitForFunction(()=>document.documentElement.dataset.ready==='true');
   const geometry=await page.evaluate(()=>{const p=document.querySelector('.poster');const t=document.querySelector('.headline').getBoundingClientRect();const s=document.querySelector('.subtitle').getBoundingClientRect();const v=document.querySelector('.screen').getBoundingClientRect();const i=document.querySelector('.screen img');return {titleFits:t.bottom<s.top,subtitleFits:s.bottom<v.top,screenshotArea:v.width*v.height/(innerWidth*innerHeight),naturalWidth:i.naturalWidth,naturalHeight:i.naturalHeight,canvas:window.artwork.size}});
   if(!geometry.titleFits||!geometry.subtitleFits||!geometry.naturalWidth)throw Error('Artwork geometry failed: '+family+'/'+frame);
   const file='exports/'+family+'/'+frame+'.png';const png=await page.screenshot({path:resolve(root,file),omitBackground:false});
   if(png.readUInt32BE(16)!==w||png.readUInt32BE(20)!==h||png[25]===6)throw Error('PNG format check failed');
   manifest.push({file,width:w,height:h,sha256:createHash('sha256').update(png).digest('hex'),...geometry});
  }
  await page.close();
 }
 const page=await browser.newPage({viewport:{width:1960,height:860},deviceScaleFactor:1});
 for(const family of ['iphone','ipad'].filter(family=>!selected.size||selected.has(family))){
  await page.goto(origin+'/studio.html?family='+family);await page.waitForFunction(()=>document.documentElement.dataset.ready==='true');await page.screenshot({path:resolve(root,'exports/overview-'+family+'.png'),fullPage:true});
 }
 await writeFile(resolve(root,'exports/validation.json'),JSON.stringify({generatedAt:new Date().toISOString(),items:manifest},null,2)+'\n');
 const names={'01-library':'Your books. Your quiet place.','02-reading':'A little more time with a good book.','03-listening':'Keep the story going.','04-squirrel':'Stay curious. Ask Squirrel.','05-languages':'Read across languages.'};
 const groups=[['iphone','iPhone · 1206 × 2622'],['iphone-large','iPhone large · 1320 × 2868'],['ipad','iPad 13-inch · 2064 × 2752']].filter(([family])=>!selected.size||selected.has(family));
 await writeFile(resolve(root,'gallery.html'),'<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Leafhour · App Store artwork</title><style>*{box-sizing:border-box}body{margin:0;background:#ecece4;color:#274936;font-family:-apple-system,BlinkMacSystemFont,sans-serif}main{max-width:1900px;margin:auto;padding:44px 32px}h1{font:48px Georgia,serif;margin:0 0 12px}p{line-height:1.6;color:#586d5d}h2{font-size:22px;margin:52px 0 24px}.grid{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:22px}figure{margin:0}img{width:100%;height:auto;display:block;box-shadow:0 10px 28px #15362818}a{color:inherit}figcaption{font-size:13px;line-height:1.4;margin-top:12px}.pending{margin-top:50px;padding-top:24px;border-top:1px solid #bfcbbd}@media(max-width:1000px){.grid{grid-template-columns:repeat(2,minmax(0,1fr))}}@media(max-width:480px){main{padding:28px 20px}.grid{grid-template-columns:1fr}}</style><main><h1>Leafhour</h1><p>Five stories, told with real native screens. English App Store artwork · 11 November 2026.<br>Click any image for the full-resolution PNG. These assets have not been uploaded to App Store Connect.</p>'+groups.map(([family,title])=>'<section><h2>'+title+'</h2><div class="grid">'+frames.map(frame=>'<figure><a href="exports/'+family+'/'+frame+'.png"><img loading="lazy" alt="'+names[frame]+'" src="exports/'+family+'/'+frame+'.png"></a><figcaption>'+names[frame]+'</figcaption></figure>').join('')+'</div></section>').join('')+'<p class="pending"><strong>iPhone Duo:</strong> native outer and inner captures are pending a Duo-capable Xcode runtime. No substituted phone or tablet image is presented as a Duo capture. <a href="README.md">Capture notes and editable source</a>.</p></main></html>');
 console.log(JSON.stringify({exported:manifest.length,allOpaque:true,allDimensionsVerified:true}));
}finally{await browser.close();await new Promise(r=>server.close(r))}

import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {fixture} from './annotation-dom-fixture.mjs';
import {customNewsreader} from '../tools/lib/platform-font-observer.mjs';
import {homeDocument} from '../app/home-locale.mjs';

const source=await readFile(new URL('../tools/platform-typography.mjs',import.meta.url),'utf8');
const html=await readFile(new URL('../app/home.html',import.meta.url),'utf8');
const start=source.indexOf('  await session.installFontHold();'),end=source.indexOf('  for(const [route,locale]',start);
assert.ok(start>=0&&end>start);
const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;

// Execute the real acceptance sequence against the authored homepage and an
// explicit root-document replacement. Font usage is the controlled CDP edge;
// neither a copied homepage nor a local browser/SDK is needed for this contract.
async function observe({retireRootFont=true,withholdCurrent=true,loadedLatinFamily='Newsreader'}={}){
 const authored=homeDocument(html,'en');assert.match(authored,/<html lang="en">/);
 const {document}=fixture(authored);document.readyState='complete';document.fonts={ready:Promise.resolve(true)};
 // This small DOM fixture parses descendants, not the authored html wrapper.
 document.documentElement.lang='en';document.documentElement.setAttribute('lang','en');
 const location={pathname:'/en',href:'http://localhost:1234/en'},events=[],probes=[],receipt={};let holding=false;
 const session={
  paused:new Set(),
  async installFontHold(){holding=true;events.push('hold installed');},
  async navigateProduct(url){events.push('navigate '+new URL(url).pathname);location.pathname=new URL(url).pathname;location.href=url;if(holding){if(withholdCurrent)this.paused.add('live-font');if(url.endsWith('/')&&retireRootFont){this.paused.clear();events.push('root font retired');}}},
  async until(check,label){assert.ok(await check(),label);},
  async fonts(selector,label,options){
   const node=document.querySelector(selector);assert.ok(node,'A real authored text node must exist for '+label);
   const language=node.getAttribute('lang')||document.documentElement.lang;
   probes.push({selector,label,holding,options,language,text:node.textContent});
   const font=language==='en'?(holding?{isCustomFont:false,glyphCount:5,familyName:'Georgia'}:{isCustomFont:true,glyphCount:5,familyName:loadedLatinFamily}):{isCustomFont:false,glyphCount:16,familyName:'Noto Serif CJK TC'};
   return {label,fonts:[font]};
  },
  async cjkGlyphs(selector,label,options){
   const node=document.querySelector(selector);assert.equal(node.getAttribute('lang'),'zh-Hant');assert.equal(node.textContent,'道可道，非常道。名可名，非常名。');assert.equal(options.serif,true);
   const value=await this.fonts(selector,label,options);assert.ok(value.fonts.every(font=>font.glyphCount>0&&/Noto.*Serif.*CJK/.test(font.familyName)));
  },
  async capture(name){events.push('capture '+name);},
  async releaseFontHold(){assert.ok(this.paused.size,'A live held font must remain until the fallback probe finishes');holding=false;this.paused.clear();events.push('hold released');}
 };
 const cdp={evaluate:async expression=>new Function('document','location','return ('+expression+');')(document,location)};
 const run=new AsyncFunction('session','origin','cdp','args','bindAndroidProductViewport','delay','assert','customNewsreader','receipt','let viewport={};'+source.slice(start,end)+';return viewport;');
 await run(session,'http://localhost:1234',cdp,{mode:'desktop'},()=>assert.fail('desktop must retain its native viewport'),async()=>{},assert,customNewsreader,receipt);
 return {events,probes,receipt};
}

test('the cold-font probe keeps a current authored-document hold before checking the canonical public homepage',async()=>{
 const result=await observe();assert.deepEqual(result.events.filter(row=>row.startsWith('navigate ')),['navigate /en','navigate /']);assert.ok(result.events.indexOf('capture home-controlled-font-delay')<result.events.indexOf('hold released'));assert.ok(result.events.indexOf('hold released')<result.events.indexOf('navigate /'));assert.deepEqual(result.receipt.rootEntry,{pathname:'/',lang:'en'});
});

test('the homepage acceptance probes the real serif headline rather than the removed hero-line wrapper',async()=>{
 const result=await observe({retireRootFont:false}),headline=result.probes.find(row=>row.label.includes('headline'));
 assert.equal(headline.selector,'#home-view .hero-copy h1');assert.equal(headline.holding,false);
 const cold=result.probes.find(row=>row.holding);assert.equal(cold.selector,'#home-view .sample-translation p[lang="en"]');assert.equal(cold.language,'en');assert.equal(cold.options.awaitFonts,false);
 const loaded=result.probes.find(row=>row.label==='loaded English interpretation');assert.equal(loaded.selector,cold.selector);assert.equal(loaded.options.alignment,'nearest','the completed cold scroll already brought this same real text box into view');
 const original=result.probes.find(row=>row.selector==='#home-view .sample-original');assert.equal(original.language,'zh-Hant');assert.equal(original.holding,false,'the Chinese original receives its own CJK coverage check after font release');
});

test('loaded English interpretation still fails when its actual Latin glyphs are not Newsreader',async()=>{
 await assert.rejects(observe({loadedLatinFamily:'Arial'}),/English interpretation must render actual custom Newsreader glyphs/);
});

test('a cold-font run without a live current-document hold still fails closed',async()=>{
 await assert.rejects(observe({withholdCurrent:false}),/font-paused authored homepage/);
});

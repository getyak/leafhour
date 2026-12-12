import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {betaPage} from '../app/beta-page.mjs';
import {portalDocument} from '../server/portal-document.mjs';
import {homeDocument} from '../app/home-locale.mjs';
const source=await readFile(new URL('../app/home.html',import.meta.url),'utf8');
test('private library strips optional product-demo scripts and styles',()=>{
 const html=portalDocument(source,'/library');
 assert.doesNotMatch(html,/(?:src|href)="\/home-experience\.(?:mjs|css)"/);
 assert.match(html,/<div id="home-view" hidden>/);
});
test('all public locales offer keyboard-native demo controls and honest iOS access',()=>{
 for(const locale of ['en','zh-Hans','zh-Hant','ja']){
  const html=homeDocument(source,locale);
  assert.match(html,/id="product-stage"/);
  assert.equal([...html.matchAll(/data-demo-mode="(?:read|translate|ask)"/g)].length,3);
  assert.ok(html.includes('href="/'+({en:'en','zh-Hans':'zh-hans','zh-Hant':'zh-hant',ja:'ja'}[locale])+'/beta#ios"'));
  assert.match(html,/href="https:\/\/apps\.apple\.com\/us\/app\/leafhour\/id6828101923"/);
  assert.doesNotMatch(html,/https:\/\/testflight\.apple\.com/);
  assert.match(html,/class="sample-original"/);
  assert.match(html,/data-demo-panel="ask" hidden/);
  assert.match(html,/aria-controls="demo-translate" aria-pressed="true"/);
 }
});

test('changing modes preserves the original, switches the facing page and ignores invalid input',async()=>{
 const {selectDemoMode}=await import('../app/home-experience.mjs');
 const panels=['translate','ask'].map(mode=>({dataset:{demoPanel:mode},hidden:mode!=='translate'}));
 const buttons=['read','translate','ask'].map(mode=>({dataset:{demoMode:mode},attributes:{},setAttribute(key,value){this.attributes[key]=value;}}));
 const root={dataset:{},querySelectorAll:selector=>selector==='[data-demo-panel]'?panels:buttons};
 assert.equal(selectDemoMode(root,'ask'),true);
 assert.deepEqual(panels.map(panel=>panel.hidden),[true,false]);
 assert.deepEqual(buttons.map(button=>button.attributes['aria-pressed']),['false','false','true']);
 assert.equal(selectDemoMode(root,'<script>'),false);assert.equal(root.dataset.mode,'ask');assert.deepEqual(panels.map(panel=>panel.hidden),[true,false]);
 assert.equal(selectDemoMode(root,'read'),true);assert.deepEqual(panels.map(panel=>panel.hidden),[true,true]);
});

test('the static example keeps its source and the matching question in every language',()=>{
 for(const locale of ['en','zh-Hans','zh-Hant','ja']){
  const html=homeDocument(source,locale);
  const stage=html.slice(html.indexOf('id="product-stage"'),html.indexOf('id="books"'));
  assert.equal([...stage.matchAll(/class="sample-original"/g)].length,1);
  assert.equal([...stage.matchAll(/data-demo-panel=/g)].length,2);
  assert.ok(stage.includes('data-example="'+(locale==='en'?'tao':'alice')+'">'));
  assert.ok(stage.includes('data-example="'+(locale==='en'?'alice':'tao')+'" hidden>'));
  assert.match(stage,/data-demo-return/);
  assert.doesNotMatch(stage,/test@|data-demo-playback|<canvas/);
  assert.match(html,/id="film" href="\/brand-assets\/product\/leafhour\.mp4"/);
  assert.match(html,/<video preload="none" playsinline controls aria-labelledby="film-title"><\/video>/);
 }
});

test('audio cue lookup follows media time, including backward seeks and the end',async()=>{
 const {transcriptCueAt}=await import('../app/home-experience.mjs');
 const cues=[{start:0},{start:4.3},{start:8.1}];
 assert.equal(transcriptCueAt(cues,0),0);assert.equal(transcriptCueAt(cues,4.29),0);
 assert.equal(transcriptCueAt(cues,4.3),1);assert.equal(transcriptCueAt(cues,18.6),2);
 assert.equal(transcriptCueAt(cues,2),0);assert.equal(transcriptCueAt([],2),-1);
});

test('a hidden homepage never queries or initializes browser APIs',async()=>{
 const {mountHomeExperience}=await import('../app/home-experience.mjs');
 const root={hidden:true,querySelector(){return null;}};
 assert.equal(typeof mountHomeExperience(root),'function');
});

test('public delivery keeps marketing independent while the private entry retains its application',async()=>{
 const home=portalDocument(source,'/en'),library=portalDocument(source,'/library');
 assert.doesNotMatch(home,/src="\/(?:portal\.js|public-page\.mjs|palette-bootstrap\.mjs|reading-arrival\.mjs)"/);
 const stylesheet=home.match(/href="\/home-public\.css\?v=[a-f0-9]{12}"/)?.[0];
 const css=await readFile(new URL('../app/home-public.css',import.meta.url));
 const version=createHash('sha256').update(css).digest('hex').slice(0,12);
 assert.equal(stylesheet,'href="/home-public.css?v='+version+'"');
 assert.ok(betaPage({locale:'en'}).includes(stylesheet));
 assert.match(home,/src="\/home-public\.mjs"/);
 assert.doesNotMatch(home,/<div id="library-view"/);
 assert.match(library,/src="\/portal\.js"/);assert.doesNotMatch(library,/src="\/home-public\.mjs"/);
 const marketing=library.slice(library.indexOf('<div id="home-view"'),library.indexOf('<div id="library-view"'));
 for(const img of marketing.matchAll(/<img\b[^>]*>/g))assert.match(img[0],/loading="lazy"/);
});

test('native recorded preview pauses on hide, departure and disposal without invoking device speech',async()=>{
 const {mountHomeExperience}=await import('../app/home-experience.mjs');
 const node=()=>Object.assign(new EventTarget(),{dataset:{},attributes:{},setAttribute(key,value){this.attributes[key]=value;}});
 const root=node(),stage=node();let paused=0;
 const audio={pause(){paused++;}};
 const oldVoice=node();oldVoice.querySelector=()=>({textContent:''});
 const buttons=['read','translate','ask'].map(mode=>Object.assign(node(),{dataset:{demoMode:mode}}));const back=node();
 const demo={querySelectorAll:()=>buttons,querySelector:()=>back};
 const nodes={'#product-stage':stage,'.web-reader-demo':demo,'[data-home-audio]':audio,'[data-voice-preview]':oldVoice,'[data-voice-status]':{textContent:'Old device voice'}};root.querySelector=s=>nodes[s];root.contains=()=>true;
 const doc=new EventTarget();doc.hidden=false;root.ownerDocument=doc;
 const win=new EventTarget(),media=new EventTarget();media.matches=true;
 Object.assign(win,{matchMedia:()=>media,navigator:{connection:{saveData:true}}});
 const dispose=mountHomeExperience(root,win);
 assert.equal(paused,0);
 doc.hidden=true;doc.dispatchEvent(new Event('visibilitychange'));assert.equal(paused,1);
 doc.hidden=false;doc.dispatchEvent(new Event('visibilitychange'));assert.equal(paused,1);
 win.dispatchEvent(new Event('pagehide'));assert.equal(paused,2);
 dispose();assert.equal(paused,3);
 doc.dispatchEvent(new Event('visibilitychange'));win.dispatchEvent(new Event('pagehide'));assert.equal(paused,3);
});

test('public CJK fallback also covers translations revealed by the sample controls',async()=>{
 const {sampleInterpretations}=await import('../app/home-sample.mjs');
 const css=await readFile(new URL('../app/home-public.css',import.meta.url),'utf8');
 const ranges=[...css.matchAll(/unicode-range:([^}]+)/g)].flatMap(match=>match[1].split(',').map(value=>value.trim().replace(/^U\+/i,'').split('-').map(hex=>parseInt(hex,16))));
 for(const sample of sampleInterpretations)for(const char of sample.text){
  if(!/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]/u.test(char))continue;
  const point=char.codePointAt(0);
  assert.ok(ranges.some(([start,end=start])=>point>=start&&point<=end),sample.code+' loses actual sample glyph '+char);
 }
});

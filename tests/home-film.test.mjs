import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {parseHTML} from 'linkedom';
import {homeDocument} from '../app/home-locale.mjs';
import {publicHomeDocument} from '../app/home-public-document.mjs';
import {mountHomeFilm} from '../app/home-public.mjs';

const template=await readFile(new URL('../app/home.html',import.meta.url),'utf8');
const stem='/brand-assets/product/leafhour';
function fixture(locale='en',hash=''){
 const {document:doc,Event:DOMEvent}=parseHTML(publicHomeDocument(homeDocument(template,locale)));
 const win=new EventTarget();
 win.location=new URL('https://example.org/en?source=share'+hash);
 win.history={state:{ref:'share'},replaceState(state,_title,url){
  assert.equal(state,this.state);
  win.location=new URL(url);
 }};
 const link=doc.querySelector('#film'),dialog=doc.querySelector('#home-film');
 const video=dialog.querySelector('video'),audio=doc.querySelector('[data-home-audio]');
 const calls={show:0,play:0,pause:0,load:0,audio:0,focus:0};
 Object.assign(video,{
  play(){calls.play++;return Promise.resolve();},
  pause(){calls.pause++;},load(){calls.load++;this.currentTime=0;}
 });
 audio.pause=()=>calls.audio++;
 link.focus=options=>{assert.equal(options.preventScroll,true);calls.focus++;};
 dialog.showModal=()=>{dialog.open=true;calls.show++;};
 dialog.close=()=>{dialog.open=false;dialog.dispatchEvent(new DOMEvent('close'));};
 dialog.getBoundingClientRect=()=>({left:20,top:20,right:480,bottom:320});
 const click=(target=link,props={})=>{
  const event=Object.assign(new DOMEvent('click',{bubbles:true,cancelable:true}),props);
  target.dispatchEvent(event);
  return event.defaultPrevented;
 };
 const navigate=value=>{win.location.hash=value;win.dispatchEvent(new Event('hashchange'));};
 const visible=value=>{doc.hidden=!value;doc.dispatchEvent(new DOMEvent('visibilitychange'));};
 return {doc,win,link,dialog,video,calls,click,navigate,visible,mount:()=>mountHomeFilm(doc,win)};
}

test('the ordinary film link only loads media after activation and respects modified clicks',()=>{
 const {mount,click,dialog,video,calls}=fixture();
 mount();
 for(const props of [{metaKey:true},{ctrlKey:true},{shiftKey:true},{altKey:true},{button:1}]){
  assert.equal(click(undefined,props),false);
 }
 assert.equal(calls.show,0);
 assert.equal(calls.play,0);
 assert.equal(calls.audio,0);
 assert.ok(!video.src&&!video.poster&&!video.querySelector('track'));
 assert.equal(click(),true);
 assert.equal(calls.play,1);
 assert.equal(calls.audio,1);
 assert.equal(video.src,stem+'.mp4');
 assert.equal(video.poster,stem+'.webp');
 assert.equal(dialog.open,true);
 click(dialog.querySelector('[data-film-close]'));
 assert.equal(calls.pause,1);
 assert.equal(calls.focus,1);
 click();
 assert.equal(calls.play,2);
 assert.equal(video.querySelectorAll('track').length,4);
});

test('a shared film starts on the poster, with page-language subtitles first and no autoplay',()=>{
 for(const lang of ['en','zh-Hans','zh-Hant','ja']){
  const {mount,dialog,video,calls,win}=fixture(lang,'#film');
  mount();
  assert.equal(dialog.open,true);
  assert.equal(calls.play,0);
  assert.equal(video.poster,stem+'.webp');
  assert.equal(video.getAttribute('preload'),'none');
  const tracks=[...video.querySelectorAll('track')];
  assert.deepEqual(tracks.map(t=>t.srclang).sort(),['en','ja','zh-Hans','zh-Hant']);
  assert.equal(tracks[0].srclang,lang);
  assert.ok(tracks.every(t=>!t.default),'Keep the bilingual film unobstructed unless captions are requested');
  for(const track of tracks){
   assert.ok(track.label);
   assert.equal(track.kind,'subtitles');
   assert.equal(track.src,stem+'.'+track.srclang+'.vtt');
  }
  dialog.close(); // The browser dispatches close after Escape.
  assert.equal(calls.pause,1);
  assert.equal(calls.focus,1);
  assert.equal(win.location.href,'https://example.org/en?source=share');
 }
});

test('moving between fragments and leaving the page pause the film without restarting it',()=>{
 const {mount,navigate,visible,video,dialog,click,calls,win}=fixture('ja','#books');
 mount();
 assert.equal(calls.show,0);
 click();
 visible(false);
 visible(true);
 win.dispatchEvent(new Event('pagehide'));
 assert.equal(calls.pause,2);
 assert.equal(calls.play,1);
 video.currentTime=6;
 navigate('#listen');
 assert.equal(dialog.open,false);
 assert.equal(win.location.hash,'#listen');
 navigate('#film');
 assert.equal(calls.load,1);
 assert.equal(calls.play,1);
 click(dialog,{clientX:40,clientY:50});
 assert.equal(dialog.open,true);
 click(dialog,{clientX:1,clientY:2});
 assert.equal(dialog.open,false);
 assert.equal(win.location.hash,'');
});

test('unavailable dialogs and non-home pages preserve direct links and ignore #film',()=>{
 for(const mode of ['unsupported','library','beta']){
  const {mount,doc,dialog,click,calls}=fixture('en','#film');
  if(mode==='unsupported')delete dialog.showModal;
  if(mode==='library')doc.querySelector('#home-view').hidden=true;
  if(mode==='beta')dialog.remove();
  mount();
  assert.equal(click(),false);
  assert.equal(calls.show,0);
  assert.equal(calls.play,0);
 }
});

test('a rejected play request leaves the controls and download link available',async()=>{
 const {mount,video,dialog,click}=fixture();
 video.play=()=>Promise.reject(new Error('Playback blocked'));
 mount();
 click();
 await Promise.resolve();
 assert.equal(dialog.open,true);
 assert.equal(video.hasAttribute('controls'),true);
 assert.equal(dialog.querySelector('[download]').href,stem+'.mp4');
});

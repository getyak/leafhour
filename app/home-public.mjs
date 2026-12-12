import {publicNavigationCopy} from './public-navigation.mjs';
import {homeLocale} from './home-locale-codec.mjs';

// A small public shell: no library, account, upload or model controllers.
function mountPublicShell(doc){
const trigger=doc.getElementById('home-menu-trigger'),menu=doc.getElementById('home-menu');
trigger?.setAttribute('lang',doc.documentElement.lang);menu?.setAttribute('lang',doc.documentElement.lang);
const close=()=>{menu?.close();trigger?.setAttribute('aria-expanded','false');};
if(trigger&&menu){
 const title=doc.getElementById('home-menu-title');
 const desktop=matchMedia('(min-width: 981px)');
 const copy=publicNavigationCopy(doc.documentElement.lang);
 const navigationTitle=title.textContent;
 const navigationLabel=trigger.getAttribute('aria-label');
 const updateLabels=()=>{
  title.textContent=desktop.matches?copy.language:navigationTitle;
  trigger.setAttribute('aria-label',desktop.matches?copy.language:navigationLabel);
 };
 desktop.addEventListener('change',updateLabels);
 updateLabels();
 const links=doc.getElementById('home-menu-links');
 for(const anchor of doc.querySelectorAll('.home-navigation a'))links?.append(anchor.cloneNode(true));
 trigger.addEventListener('click',()=>{if(menu.open){close();return;}menu.showModal();trigger.setAttribute('aria-expanded','true');});
 menu.querySelector('[data-close]')?.addEventListener('click',close);
 menu.addEventListener('close',()=>{trigger.setAttribute('aria-expanded','false');trigger.focus({preventScroll:true});});
 menu.addEventListener('click',event=>{if(event.target===menu)close();});
 menu.addEventListener('click',event=>{if(event.target.closest('a[href]'))close();});
}
try{const value=localStorage.getItem('marginalia-portal-appearance');if(['paper','night','system'].includes(value))doc.documentElement.dataset.siteTheme=value;}catch{}
// Native picture selection follows the OS until the reader chooses a palette.
const artwork=doc.querySelector('.home-hero picture source');
if(artwork){
 const followTheme=()=>{
  const theme=doc.documentElement.dataset.siteTheme;
  artwork.media=theme==='night'?'all':theme==='paper'?'not all':'(prefers-color-scheme: dark)';
 };
 followTheme();
 new MutationObserver(followTheme).observe(doc.documentElement,{attributes:true,attributeFilter:['data-site-theme']});
}
const theme=doc.getElementById('site-theme');
theme?.addEventListener('click',async()=>{
 try{await import('./site-appearance.mjs');theme.click();}catch{}
},{once:true});

const downloadPlatforms=doc.querySelector('[data-download-platforms]');
if(downloadPlatforms){
 const {userAgent,platform,maxTouchPoints}=navigator;
 const isMac=/Mac/i.test(platform||userAgent);
 const isIOS=/iPhone|iPad|iPod/i.test(`${platform} ${userAgent}`)||(isMac&&maxTouchPoints>1);
 const linkedPlatform=location.hash.slice(1);
 const preferred=['macos','ios','web'].includes(linkedPlatform)
  ? linkedPlatform
  : isIOS?'ios':isMac?'macos':'web';
 const option=doc.getElementById(preferred);
 if(option){
  downloadPlatforms.querySelector('[data-featured]')?.removeAttribute('data-featured');
  option.setAttribute('data-featured','');
 }
}
}

// Keep the ordinary MP4 link usable without dialog support or JavaScript.
export function mountHomeFilm(doc,win=doc.defaultView){
 const link=doc.getElementById('film'),dialog=doc.getElementById('home-film');
 const video=dialog?.querySelector('video'),close=dialog?.querySelector('[data-film-close]');
 if(!link||!video||!close||!dialog.showModal||!win||doc.getElementById('home-view')?.hidden)return;

 const prepare=()=>{
  if(video.src)return;
  const stem=link.getAttribute('href').replace(/\.mp4$/,'');
  const languages={en:'English','zh-Hans':'简体中文','zh-Hant':'繁體中文',ja:'日本語'};
  const preferred=homeLocale(doc);
  for(const locale of [preferred,...Object.keys(languages).filter(code=>code!==preferred)]){
   const track=doc.createElement('track');
   track.kind='subtitles';
   track.label=languages[locale];
   track.srclang=locale;
   // The film already carries bilingual titles. Extra subtitles are opt-in.
   track.src=stem+'.'+locale+'.vtt';
   video.append(track);
  }
  video.poster=stem+'.webp';
  video.src=link.href;
 };
 const open=()=>{
  prepare();
  for(const audio of doc.querySelectorAll('audio'))if(!audio.paused)audio.pause();
  if(!dialog.open)dialog.showModal();
 };
 link.addEventListener('click',event=>{
  if(event.defaultPrevented||event.button||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;
  event.preventDefault();
  open();
  // Native controls and the download link stay available if playback is denied.
  if(!doc.hidden)video.play().catch(()=>{});
 });
 close.addEventListener('click',()=>dialog.close());
 dialog.addEventListener('click',event=>{
  if(event.target!==dialog)return;
  const {left,right,top,bottom}=dialog.getBoundingClientRect();
  if(event.clientX<left||event.clientX>right||event.clientY<top||event.clientY>bottom)dialog.close();
 });
 dialog.addEventListener('close',()=>{
  if(dialog.open)return;
  video.pause();
  link.focus({preventScroll:true});
  if(win.location.hash==='#film')win.history.replaceState(win.history.state,'',win.location.href.split('#')[0]);
 });
 const syncHash=()=>{
  if(win.location.hash==='#film'){
   if(!dialog.open&&video.currentTime)video.load();
   open();
  }else if(dialog.open)dialog.close();
 };
 doc.addEventListener('visibilitychange',()=>{if(doc.hidden&&dialog.open)video.pause();});
 win.addEventListener('pagehide',()=>{if(dialog.open)video.pause();});
 win.addEventListener('hashchange',syncHash);
 syncHash();
}

if(typeof document!=='undefined'){
 mountPublicShell(document);
 mountHomeFilm(document);
}

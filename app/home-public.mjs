import {publicNavigationCopy} from './public-navigation.mjs';

// A small public shell: no library, account, upload or model controllers.
const doc=document,trigger=doc.getElementById('home-menu-trigger'),menu=doc.getElementById('home-menu');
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

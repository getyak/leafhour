import {mountHomeNavigation} from './home-navigation.mjs';
import './site-appearance.mjs';

// Support pages need the shared public menu, without the private library or
// billing controllers. Search keeps its existing on-demand palette bootstrap.
if(globalThis.document&&!document.body.classList.contains('library-page')){
 const menu=mountHomeNavigation();
 document.querySelector('#home-menu [data-close]')?.addEventListener('click',()=>menu?.close('user'));
}

// Manual MCP setup stays folded until requested; copying never starts OAuth.
for(const button of globalThis.document?.querySelectorAll('[data-mcp-copy]')||[]){
 button.addEventListener('click',async()=>{
  const status=document.querySelector('[data-mcp-copy-status]');
  try{await navigator.clipboard.writeText(document.querySelector('[data-mcp-address]').textContent);if(status)status.textContent=button.dataset.success;}
  catch{if(status)status.textContent=button.dataset.failure;}
 });
}

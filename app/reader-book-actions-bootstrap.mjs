import {uiReady,t,onUiLocaleChange} from './ui-locale.mjs';
import {otherOverlayOpen,focusableTrigger} from './popover-controls.mjs';

// The bookplate and reader share dialog use one lazy enhancement.
// Late code is reusable, but callbacks belong to a primitive source/owner stamp.
// Metadata retry never starts generation, gifting or a second overlay registry.
export function mountReaderBookActionsBootstrap({document,info,getBook,getReader=()=>null,api,session,bookId,getOwner=()=>session?.user?.id||'guest',loadEnhancement=()=>import('./reader-book-actions.mjs')}){
  const status=document.getElementById('book-intro-status'),retry=document.getElementById('book-intro-retry'),view=document.defaultView||globalThis;
  let generation=0,pending=null,shared=null,mounted=null,disposed=false,unsubscribe=()=>{},statusId=null,enhancementOwnsStatus=false,timer=null;
  const identity=()=>[getBook()?.bookId,getBook()?.contentVersion,getOwner()].join('\0');
  const paint=()=>{
    if(retry){retry.textContent=t('bookActions.retry');retry.hidden=statusId!=='loadFailure';}
    if(status){status.textContent=statusId?t('bookActions.'+statusId):'';status.setAttribute('role',statusId==='loadFailure'?'alert':'status');}
  };
  const updateLabels=()=>{if(!disposed&&!enhancementOwnsStatus)paint();};
  const offLocale=onUiLocaleChange(updateLabels);void uiReady.then(updateLabels);updateLabels();
  const reset=()=>{if(mounted||enhancementOwnsStatus)return;statusId=null;paint();};
  const invalidate=()=>{generation++;clearTimeout(timer);pending=null;reset();};
  const current=stamp=>!disposed&&stamp[0]===generation&&stamp[1]===identity();
  const fail=()=>{
    clearTimeout(timer);pending=null;enhancementOwnsStatus=false;statusId='loadFailure';paint();
  };
  function loadModule(){
    const promise=shared??=(async()=>loadEnhancement())();
    return promise.catch(error=>{if(shared===promise)shared=null;throw error;});
  }
  function mount(module){
    if(mounted)return mounted;
    clearTimeout(timer);
    enhancementOwnsStatus=true;
    statusId=null;
    paint();
    try{mounted=module.mountReaderBookActions({document,info,getBook,getReader,api,session,bookId});}
    catch(error){enhancementOwnsStatus=false;throw error;}
    pending=null;
    return mounted;
  }
  function request(){
    if(disposed||mounted||pending||!info.isOpen()||!getBook())return;
    const stamp=[++generation,identity()];pending=stamp;
    statusId='preparing';paint();
    timer=setTimeout(()=>{if(current(stamp)){generation++;fail();}},15000);
    loadModule().then(async module=>{
      await uiReady;if(!current(stamp)||!info.isOpen())return;
      if(!focusableTrigger(info.trigger)||otherOverlayOpen(document,info.element)){fail();return;}
      mount(module);
    }).catch(()=>{if(current(stamp))fail();});
  }
  async function openGift({trigger,opener,beforeOpen,isCurrent}){
    const dialog=trigger?.closest('dialog[open]');
    if(disposed||!bookId||!getBook()||dialog?.id!=='share-dialog')return false;
    const source=identity();
    const module=mounted?null:await loadModule();
    await uiReady;
    if(disposed||source!==identity()||!dialog.open||!isCurrent()||!focusableTrigger(trigger))return false;
    return mount(module).openGift({opener,beforeOpen});
  }
  const onRetry=()=>{info.element?.focus({preventScroll:true});request();};
  retry?.addEventListener('click',onRetry);
  unsubscribe=info.subscribe({onChange:open=>{if(open)request();else invalidate();}});
  const onReady=()=>{
    if(pending&&!current(pending)){invalidate();request();}
  };
  const events=['reader:ready','reader:chapter'];for(const event of events)document.addEventListener(event,onReady);
  document.addEventListener('reader:session-changed',dispose);view.addEventListener?.('pagehide',dispose);
  function dispose(){
    if(disposed)return;disposed=true;invalidate();
    for(const event of events)document.removeEventListener(event,onReady);
    document.removeEventListener('reader:session-changed',dispose);view.removeEventListener?.('pagehide',dispose);
    unsubscribe();offLocale();retry?.removeEventListener('click',onRetry);
    mounted?.dispose();mounted=null;enhancementOwnsStatus=false;reset();
  }
  return {clear(){invalidate();mounted?.clear();},openGift,dispose};
}

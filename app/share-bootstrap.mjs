// Layout, QR and export code wait for an explicit Share action.
const triggers=['reader-share','show-share','share-passage'].map(id=>document.getElementById(id)).filter(Boolean);
let modulePromise;

function loadPanel(){
 const styles=new Promise((resolve,reject)=>{
  const link=document.createElement('link');
  link.rel='stylesheet';
  link.href='/share.css';
  link.onload=resolve;
  link.onerror=()=>{link.remove();reject(Error('share styles'));};
  document.head.append(link);
 });
 return Promise.all([import('./share.js'),styles]).then(([panel])=>panel);
}

let opening=false;
async function open(event){
 const trigger=event.currentTarget;
 if(opening)return;
 const reader=window.marginaliaReader;
 let intent;
 try{
  const anchor=reader.getAnchor();
  const snapshot=trigger.id==='reader-share'?reader.getPageShareIntent(anchor):reader.getShareIntent(trigger.id==='share-passage');
  if(!snapshot)throw Error('missing passage');
  intent={snapshot:structuredClone(snapshot),owner:reader.getOwner?.()??'guest',anchor,trigger};
 }catch{
  reader?.announceShareStatus?.('share.chooseFirst');
  return;
 }
 opening=true;
 trigger.setAttribute?.('aria-busy','true');
 try{
  const panel=await (modulePromise??=loadPanel());
  if(window.marginaliaReader===reader&&trigger.isConnected!==false)panel.openShareIntent(intent);
 }catch{
  modulePromise=null;
  reader.announceShareStatus?.('share.renderFailed');
 }finally{
  opening=false;
  trigger.removeAttribute?.('aria-busy');
 }
}

for(const button of triggers)button.addEventListener('click',open);

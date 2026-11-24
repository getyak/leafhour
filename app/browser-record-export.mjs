export function exportBrowserRecords({storage,owner}){
 if(typeof owner!=='string'||!owner||owner.includes('|'))throw Error('Authenticated owner required');
 const reading=['marginalia-focus-drafts-v1','marginalia-focus-drafts-v2','marginalia-record-edit-drafts-v1','marginalia-focus-position-v1','marginalia-reading-outbox-v1','marginalia-reading-marks-v1','marginalia-reading-ending-drafts-v1','marginalia-reading-ending-context-v1'];
 const chat=['chat-draft','chat-quote','chat-quote-ack','chat-pending'].map(name=>'marginalia:'+name+':'+encodeURIComponent(owner)+':');
 const prefixes=[...reading.map(name=>name+'|'+owner+'|'),...chat,'marginalia-workspace-draft:'+encodeURIComponent(owner)+':'],entries=[];
 for(let index=0;index<storage.length;index++){
  const key=storage.key(index);let annotation=false;
  if(key?.startsWith('marginalia-annotation-pending-v1|'))try{const scope=JSON.parse(key.slice('marginalia-annotation-pending-v1|'.length));annotation=Array.isArray(scope)&&scope.length===3&&scope[0]===owner&&scope.slice(1).every(value=>typeof value==='string'&&value.length>0);}catch{}
  if(annotation||prefixes.some(prefix=>key?.startsWith(prefix)))entries.push({key,value:storage.getItem(key)});
 }
 return {kind:'leafhour-browser-records',schemaVersion:1,entries};
}

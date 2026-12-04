import {quotePanelSourceNodes} from './passage-layers.mjs';
import {sourceEmphasisEligible} from './source-emphasis.mjs';

// A small DOM-only Markdown subset. Raw HTML is always a text node.
export function safeChatUrl(value,{sourceRefs=[],recommendations=[],allowRecommendations=false,origin=globalThis.location?.origin}={}){
  if(typeof value!=='string'||/[\u0000-\u0020\u007f\\]/.test(value))return null;
  if(value.startsWith('/')){
    if(value.startsWith('//'))return null;
    const matching=[...sourceRefs,...(allowRecommendations?recommendations:[])].filter(ref=>ref.url===value);
    if(new Set(matching.map(ref=>JSON.stringify([ref.bookId,ref.passageId,ref.contentVersion,ref.layer]))).size>1)return null;
    return matching.some(ref=>{const base='/read?book='+encodeURIComponent(ref.bookId)+(ref.passageId?'&passage='+encodeURIComponent(ref.passageId):'');return value===base||typeof ref.contentVersion==='string'&&['original','literal','interpretive'].includes(ref.layer)&&value===base+'&contentVersion='+encodeURIComponent(ref.contentVersion)+'&layer='+ref.layer;})?value:null;
  }
  try{const url=new URL(value);if(url.username||url.password)return null;if(origin&&url.origin===origin)return safeChatUrl(url.pathname+url.search+url.hash,{sourceRefs,recommendations,allowRecommendations,origin});return ['http:','https:'].includes(url.protocol)&&!url.username&&!url.password?url.href:null;}catch{return null;}
}
const pendingExcerpts=new WeakMap();

function citedParagraph(book,ref){
  if(!sourceEmphasisEligible(book)||ref.layer!=='original'||ref.bookId!==book.bookId||ref.contentVersion!==book.contentVersion||typeof ref.quote!=='string'||!ref.quote)return null;
  for(const section of book.sections||[]){
    const paragraph=section.paragraphs.find(row=>row.id===ref.passageId);
    if(paragraph)return paragraph;
  }
  return null;
}

function excerptNodes(document,book,ref,original){
  const text=ref.quote;
  const literal=()=>[document.createTextNode(text)];
  if(typeof original!=='string')return literal();
  const hasOffsets=ref.start!==undefined||ref.end!==undefined;
  const start=hasOffsets?ref.start:original.indexOf(text);
  const end=hasOffsets?ref.end:start+text.length;
  if(!hasOffsets&&(start<0||start!==original.lastIndexOf(text)))return literal();
  const {nodes}=quotePanelSourceNodes(document,{
    book,parts:[{language:'en',text,start,end}],originalFor:()=>original
  });
  for(const node of nodes)if(node.className==='source-syntax')node.hidden=true;
  return nodes;
}

function composeExcerpt(document,excerpt,book,ref){
  const paragraph=citedParagraph(book,ref);
  const source=document.createElement('span');
  source.className='chat-quote';
  if(paragraph&&['en','zh'].includes(book.sourceLanguage))source.setAttribute('lang',book.sourceLanguage);
  if(paragraph?.unloaded){
    source.setAttribute('data-excerpt-pending','');
    source.append(document.createTextNode(ref.quote));
    pendingExcerpts.set(source,{document,ref});
  }else source.append(...excerptNodes(document,book,ref,paragraph?.original));
  excerpt.append(source);
}

function refreshExcerpts(container,book){
  for(const node of container.querySelectorAll('[data-excerpt-pending]')){
    const pending=pendingExcerpts.get(node);
    if(!pending)continue;
    const {document,ref}=pending,paragraph=citedParagraph(book,ref);
    if(!paragraph||paragraph.unloaded)continue;
    const selection=document.getSelection?.();
    if(selection&&!selection.isCollapsed&&selection.containsNode?.(node,true))continue;
    node.replaceChildren(...excerptNodes(document,book,ref,paragraph.original));
    node.removeAttribute('data-excerpt-pending');
    pendingExcerpts.delete(node);
  }
}

export function renderChatMarkdown(document,text,{sourceRefs=[],onInternalLink,onInternalLinkCreated,plainExcerpts=false,excerptLink,sourceBook}={}){
  const root=document.createElement('div');root.className='library-chat-text library-chat-markdown';
  const literal=(parent,value)=>parent.append(document.createTextNode(value));
  if(plainExcerpts){
    for(const ref of sourceRefs){
      const excerpt=document.createElement('blockquote');
      composeExcerpt(document,excerpt,sourceBook,ref);
      if(excerptLink)excerpt.append(excerptLink(ref));
      root.append(excerpt);
    }
    return root;
  }
  function inline(parent,value,depth=0){
    if(depth>8){literal(parent,value);return;}
    const token=/(`+)([^`\n]+)\1|\[([^\]\n]+)\]\(([^\s)]+)\)|\*\*([^*\n]+)\*\*|__([^_\n]+)__|\*([^*\n]+)\*|_([^_\n]+)_/g;let start=0,match;
    while((match=token.exec(value))){literal(parent,value.slice(start,match.index));
      if(match[1]){const code=document.createElement('code');code.textContent=match[2];parent.append(code);}
      else if(match[3]){const url=safeChatUrl(match[4],{sourceRefs});if(url){const link=document.createElement('a');link.href=url;if(url.startsWith('/')){onInternalLinkCreated?.(link,url,sourceRefs.find(ref=>ref.url===url));link.addEventListener('click',event=>onInternalLink?.(event,sourceRefs.find(ref=>ref.url===url)));}else{link.target='_blank';link.rel='noopener noreferrer';}inline(link,match[3],depth+1);parent.append(link);}else literal(parent,match[0]);}
      else{const el=document.createElement(match[5]||match[6]?'strong':'em');inline(el,match[5]||match[6]||match[7]||match[8],depth+1);parent.append(el);}start=token.lastIndex;
    }literal(parent,value.slice(start));
  }
  const lines=String(text).replace(/\r\n?/g,'\n').split('\n');
  const cells=line=>line.trim().replace(/^\||\|$/g,'').split('|').map(s=>s.trim());
  const divider=line=>/^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(line||'');
  const block=line=>/^\s*(#{1,6}\s|>|```|~~~|[-+*]\s|\d+[.)]\s)/.test(line||'');
  for(let i=0;i<lines.length;){
    const line=lines[i];if(!line.trim()){i++;continue;}
    const fence=line.match(/^\s*(`{3,}|~{3,})(.*)$/);
    if(fence){const pre=document.createElement('pre'),code=document.createElement('code'),body=[];i++;while(i<lines.length&&!lines[i].trim().startsWith(fence[1]))body.push(lines[i++]);if(i<lines.length)i++;code.textContent=body.join('\n');pre.append(code);root.append(pre);continue;}
    const heading=line.match(/^\s*(#{1,6})\s+(.+?)\s*#*$/);if(heading){const el=document.createElement('h'+heading[1].length);inline(el,heading[2]);root.append(el);i++;continue;}
    if(line.includes('|')&&divider(lines[i+1])){
      const wrap=document.createElement('div');wrap.className='library-chat-table';const table=document.createElement('table'),head=document.createElement('thead'),row=document.createElement('tr');for(const value of cells(line)){const cell=document.createElement('th');inline(cell,value);row.append(cell);}head.append(row);table.append(head);const body=document.createElement('tbody');i+=2;
      while(i<lines.length&&lines[i].trim()&&lines[i].includes('|')){const row=document.createElement('tr');for(const value of cells(lines[i++])){const cell=document.createElement('td');inline(cell,value);row.append(cell);}body.append(row);}table.append(body);wrap.append(table);root.append(wrap);continue;
    }
    if(/^\s*>/.test(line)){const quote=document.createElement('blockquote'),body=[];while(i<lines.length&&/^\s*>/.test(lines[i]))body.push(lines[i++].replace(/^\s*>\s?/,''));inline(quote,body.join('\n'));root.append(quote);continue;}
    const list=line.match(/^\s*([-+*]|\d+[.)])\s+(.+)$/);if(list){const ordered=/^\d/.test(list[1]),el=document.createElement(ordered?'ol':'ul');while(i<lines.length){const item=lines[i].match(/^\s*([-+*]|\d+[.)])\s+(.+)$/);if(!item||/^\d/.test(item[1])!==ordered)break;const li=document.createElement('li');inline(li,item[2]);el.append(li);i++;}root.append(el);continue;}
    const paragraph=document.createElement('p'),body=[line];i++;while(i<lines.length&&lines[i].trim()&&!block(lines[i])&&!(lines[i].includes('|')&&divider(lines[i+1])))body.push(lines[i++]);inline(paragraph,body.join('\n'));root.append(paragraph);
  }
  return root;
}

// Loaded with the answer renderer when a conversation opens; this presentation
// code does not enter the fixed reader startup bundle or own a locale runtime.
function renderChatRecommendations({parent,answer,node,ui,sourceHref}){
    const candidates=(answer.recommendations||[]).slice(0,3);if(!candidates.length)return;
    const section=node('details','library-chat-recommendations');section.append(ui('summary','library-chat-source-label','rb'));
    for(const item of candidates){const url=safeChatUrl(item.url,{recommendations:candidates,allowRecommendations:true});if(!url)continue;
      const card=node('a','library-chat-recommendation');if(url.startsWith('/'))sourceHref(card,url);else{card.href=url;card.target='_blank';card.rel='noopener noreferrer';}
      card.append(node('span','',item.title),ui('small','',item.owned?'il':item.source==='catalog'?'rn':'eb'));section.append(card);
    }parent.append(section);
  }

function renderChatContext({item,contextBody,sourceLink,node,ui,uiAttr,live}){
    contextBody.replaceChildren();contextBody.append(sourceLink('chat.location.back',item.passageId));
    const choice=node('select','library-chat-layer-choice');uiAttr(choice,'aria-label','chat.textVersion');
    for(const [value,id]of [['original','lo'],['literal','ll'],['interpretive','li']]){const option=ui('option','',id);option.value=value;choice.append(option);}choice.value='original';
    const sourceHost=node('div');contextBody.append(choice,sourceHost);
    const paint=()=>{const key=choice.value;
      const block=node('div','library-chat-source'),value=item[key],status=item.translationStatus?.[key],label=node('p','library-chat-source-label');
      label.append(ui('span','',({original:'lo',literal:'ll',interpretive:'li'})[key]));if(key!=='original'&&status==='draft')label.append(ui('span','','ds'));
      const className=key==='original'?'library-chat-original':'';
      block.append(label,value?node('p',className,value):ui('p',className,'t.nr'));sourceHost.replaceChildren(block);
    };live(choice,'change',paint);paint();
}

async function copyAnswer({text,element,control,answer,isDisposed,t}){
 try{await navigator.clipboard.writeText(text);if(isDisposed())return;control.setAttribute('data-ui','cpd');control.textContent=t('cpd');}
 catch{if(isDisposed())return;revealAnswer(answer);const range=document.createRange();range.selectNodeContents(element);const selection=window.getSelection();selection.removeAllRanges();selection.addRange(range);control.setAttribute('data-ui','sel');control.textContent=t('sel');}
}

function revealAnswer(answer){const fold=[...answer.children].find(n=>n.classList.contains('library-chat-answer-toggle'));if(fold?.getAttribute('aria-expanded')==='false')fold.click();}

function renderSelectedSnapshot({quote,question,node,ui,sourceLink,marginal}){const selected=node(marginal?'details':'blockquote','library-chat-selected-snapshot'+(marginal?' library-chat-references':''));selected.open=false;if(marginal)selected.style.cssText='border:0;padding:0;margin:0 0 8px';selected.append(ui(selected.tagName==='DETAILS'?'summary':'p','library-chat-source-label',quote.purpose==='character-evidence'?'reader.character.evidenceScope':quote.purpose?'chat.scope.recap':'chat.quote.snapshot'),ui('span','library-chat-source-label',({original:'lo',literal:'ll',interpretive:'li'})[quote.parts[0].layer]));if(quote.parts.some(part=>part.translationStatus==='draft'))selected.append(ui('span','library-chat-source-label','ds'));selected.append(node('p','',quote.parts.map(part=>part.text).join('\n\n')),sourceLink('backToQuote',quote.parts[0].passageId,quote.bookId));question.append(selected);}

function mountRestingComposer({root,frame,form,footer,input,status,statusBar,node,ui,listen,isMarginalNote,getView,hasScope,isComposing,onStop,onLayout}){
 let awake=false,visible=false;
 const bar=node('div','library-chat-resting-composer'),wakeButton=ui('button','library-chat-wake library-chat-text-button','chat.continue'),stop=ui('button','library-chat-resting-stop library-chat-text-button','st');
 bar.style.cssText='display:flex;align-items:center;gap:12px;padding:0 24px;flex:none';wakeButton.style.cssText='flex:1;min-height:48px;text-align:start;font-size:14px';stop.style.minWidth='44px';wakeButton.type=stop.type='button';bar.hidden=wakeButton.hidden=true;bar.append(wakeButton,stop);frame.insertBefore(bar,form);
 function paint(view,enabled=visible){
   visible=enabled;
   const compact=visible&&isMarginalNote()&&!awake&&!isComposing()&&document.activeElement!==input
     &&view.turns.some(turn=>turn.answer?.summary||turn.partial?.text)
     &&(!!view.pending||!view.draft&&!view.quote)&&!view.retry&&!view.loadError&&!view.scopePending&&!view.scopeUnconfirmed
     &&view.data?.available!==false&&hasScope()&&(!view.notice||!!view.pending)&&!status.classList.contains('has-error');
   root.classList.toggle('is-reading-reply',compact);form.hidden=!visible||compact;footer.hidden=!visible;footer.style.height=compact?'max(8px,env(safe-area-inset-bottom))':'';
   bar.hidden=wakeButton.hidden=!compact;wakeButton.disabled=!!view.pending;stop.hidden=!view.pending;stop.disabled=view.pending?.status==='stopping';statusBar.hidden=!status.textContent||compact;
 }
 function wake(){awake=true;paint(getView());}
 function rest(){if(!isMarginalNote()||isComposing())return;awake=false;if(document.activeElement===input)input.blur?.();paint(getView());onLayout();}
 listen(wakeButton,'click',()=>{wake();input.focus({preventScroll:true});onLayout();});listen(stop,'click',onStop);
 return {paint,wake,rest,reset(){awake=false;}};
}

function addAnswerFold({answer,heading,copy,summary,ui,live,t,marginal=false}){
 const body=[...answer.children].find(n=>n.classList.contains('library-chat-markdown'));
 // Preserve the actual opening paragraph. Older long lists remain intact and
 // selectable behind one explicit expansion; copying still uses raw Markdown.
 const preview=marginal&&body?.children[0]?.tagName==='P'?body.children[0]:null;
 const longList=body&&[...body.children].some(n=>['OL','UL'].includes(n.tagName)&&n.children.length>=5);
 if(preview&&body.children.length>1&&(summary.length>1200||longList)){
   const depth=[...body.children].filter(n=>n!==preview),fold=ui('button','library-chat-text-button library-chat-answer-toggle','chat.answer.expand');fold.type='button';fold.setAttribute('aria-expanded','false');
   preview.hidden=false;for(const n of depth)n.hidden=true;
   live(fold,'click',()=>{const expanded=fold.getAttribute('aria-expanded')!=='true';for(const n of depth)n.hidden=!expanded;fold.setAttribute('aria-expanded',String(expanded));const id=expanded?'chat.answer.collapse':'chat.answer.expand';fold.setAttribute('data-ui',id);fold.textContent=t(id);});
   answer.insertBefore(fold,body.nextSibling||copy);return;
 }
 if(summary.length<=1200)return;
          const content=[...answer.children].filter(n=>n!==heading&&n!==copy&&!n.classList.contains('library-chat-evidence')),fold=ui('button','library-chat-text-button library-chat-answer-toggle','chat.answer.collapse');fold.type='button';fold.setAttribute('aria-expanded','true');
          live(fold,'click',()=>{const collapsed=fold.getAttribute('aria-expanded')==='true';for(const n of content)n.hidden=collapsed;fold.setAttribute('aria-expanded',String(!collapsed));const id=collapsed?'chat.answer.expand':'chat.answer.collapse';fold.setAttribute('data-ui',id);fold.textContent=t(id);});answer.append(fold);
        }
function pendingText(turn,view,t){
    if(turn.status==='failed'){const kind=({not_submitted:'notSubmitted',request_rejected:'rejected',generation_failed:'generation',pricing_unavailable:'pricing',save_failed:'save',result_invalid:'validation',context_changed:'context',no_character_evidence:'noEvidence'})[turn.failureCode];return t(kind?'chat.failure.'+kind:turn.failureCode==='interrupted'?'cs.noAnswerContinue':'cs.noAnswer');}
    if(turn.status==='cancelled')return t('chat.stopped');
    if(view.pending?.status==='stopping')return t('stopping');
    if(view.retry?.uncertain&&view.retry.payload.id===turn.id){
      if(turn.partial?.text)return t('chat.partialSaved');
      return view.retry.checked?t('n.cont'):t('n.cf');
    }
    if(turn.partial?.text)return t('chat.streaming');
    const activity=Array.isArray(turn.activity)?turn.activity:[];
    const active=activity.findLast(item=>item.status==='running');return active?t('chat.activity.'+activityKey(active.tool))+' · '+t('chat.activity.running'):t('th');
  }

function renderGeneratedImage(row,turn,node){
  for(const image of (turn.images||turn.answer?.images||[]).slice(0,1)){
    if(typeof image.id!=='string'||!/^[-a-f0-9]{36}$/.test(image.id)||image.url!=='/api/library/chat-images/'+image.id)continue;
    const figure=node('figure','library-chat-generated-image'),picture=node('img');picture.src=image.url;picture.alt=String(image.title||'AI');picture.loading='lazy';picture.referrerPolicy='no-referrer';figure.append(picture,node('figcaption','','AI · '+String(image.title||'')));row.append(figure);
  }
}

function updatePrefix(row,turn,node,marginal,busy){
    let answer=[...row.children].find(child=>child.className.split(' ').includes('library-chat-stream'));
    if(!answer&&turn.partial?.text){answer=node('div','library-chat-answer library-chat-stream');const heading=node('div','library-chat-answer-heading'+(marginal?' sr-only':''));heading.append(node('p','library-chat-attribution','AI'));answer.append(heading,node('div','library-chat-stream-text'));row.insertBefore(answer,[...row.children].find(child=>child.className.includes('library-chat-turn-status'))||null);}
    if(answer){const text=[...answer.children].find(child=>child.className==='library-chat-stream-text'),next=turn.partial?.text||'';if(text.textContent!==next){if(text.firstChild?.nodeType===3&&next.startsWith(text.textContent))text.firstChild.appendData(next.slice(text.textContent.length));else text.textContent=next;}answer.hidden=!next;answer.setAttribute('aria-busy',String(busy));answer.setAttribute('aria-live','off');}
  }

function updateBillingLink(link,visible,parent,ui,sourceHref){
 if(!link&&visible){
  link=sourceHref(ui('a','library-chat-billing','billing.accountLink'),'/billing');
  link.target='_blank';
  link.rel='noopener';
  parent.append(link);
 }
 if(link)link.hidden=!visible;
 return link;
}

renderChatMarkdown.decorations=Object.freeze({updateBillingLink,copyAnswer,revealAnswer,refreshExcerpts,renderSelectedSnapshot,mountRestingComposer,addAnswerFold,pendingText,renderGeneratedImage,updatePrefix,renderEvidence:renderChatEvidence,renderReferences:renderChatReferences,renderActivity:renderChatActivity,renderRecommendations:renderChatRecommendations,renderContext:renderChatContext});

// This module is loaded with answer Markdown, outside reader startup.
const activityKey=tool=>({reader_get_context:'context',reader_list_reading_history:'readingHistory',reader_get_reading_stats:'readingStats',reader_get_book_progress:'bookProgress',reader_read_chapter:'chapter',reader_list_books:'library',reader_get_outline:'outline',reader_search:'search',reader_recommend_books:'books',reader_search_web:'web',reader_cite:'cite',get_preferences:'preferences',update_preference:'preferences',delete_preference:'preferences'})[tool]||'other';
const title=value=>typeof value==='string'?value:value?.zh||value?.en||'';
const failed=item=>item.status==='failed'||item.partialFailure===true;

function renderChatActivity({parent,turn,completed,ownerRow,node,ui,t,paintFor,createUiMessage,disclosed=false}){
 const activity=Array.isArray(turn.activity)?turn.activity:[];if(!completed||!activity.length)return;
 const details=node(disclosed?'section':'details','library-chat-activity-details library-chat-text'),summary=node(disclosed?'p':'summary','library-chat-evidence-heading');
 const summaryMsg=createUiMessage(text=>{summary.textContent=text;}),failures=activity.filter(failed).length;
 summaryMsg.set(turn.activityTruncated?'chat.activity.recent':failures?'chat.activity.withFailures':'chat.activity.summary',{count:activity.length,failed:failures});paintFor(ownerRow,()=>summaryMsg.refresh());details.append(summary);
 for(const item of activity){
  const row=node('div','library-chat-receipt'),heading=node('p','library-chat-receipt-action');
  const status=item.status==='completed'?(item.partialFailure?'chat.receipt.partialFailure':'done'):item.status==='running'?(turn.status==='running'?'chat.activity.running':'chat.receipt.stopped'):'fl';
  const action=createUiMessage(text=>{heading.textContent=text;});paintFor(ownerRow,()=>action.set('chat.receipt.action',{name:t('chat.activity.'+activityKey(item.tool)),status:t(status)}));row.append(heading);
  const target=[title(item.bookTitle),title(item.chapterTitle)].filter(Boolean).join(' · ');
  if(target)row.append(node('p','library-chat-receipt-target',target));
  if(typeof item.query==='string'&&item.query){const query=node('p','library-chat-receipt-query'),msg=createUiMessage(text=>{query.textContent=text;});msg.set('chat.receipt.query',{query:item.query});paintFor(ownerRow,()=>msg.refresh());row.append(query);}
  if(item.status==='completed'&&Number.isSafeInteger(item.resultCount)&&item.resultCount>=0&&['passages','matches','chapters','books','sources','citation'].includes(item.resultKind)){
   const result=node('p','library-chat-receipt-result'),msg=createUiMessage(text=>{result.textContent=text;});
   msg.set(item.resultKind==='matches'&&item.resultCount===0?'chat.receipt.empty':'chat.receipt.'+item.resultKind,{count:item.resultCount});paintFor(ownerRow,()=>msg.refresh());row.append(result);
   if(item.hasMore)row.append(ui('p','library-chat-receipt-more','chat.receipt.more'));
  }
  details.append(row);
 }
 parent.append(details);
}

function renderChatReferences({parent,refs,node,ui,sourceLink,createUiMessage,paintFor,ownerRow,bookId,disclosed=false,turn,directRef}){
 if(!refs?.length)return;
 const references=node(disclosed?'section':'details','library-chat-references'),summary=node(disclosed?'p':'summary','library-chat-evidence-heading'),refsMsg=createUiMessage(text=>{summary.textContent=text;});
 refsMsg.set('chat.referencesCount',{count:refs.length});paintFor(ownerRow,()=>refsMsg.refresh());references.append(summary);
 for(const ref of refs){
  const quote=node('blockquote','',ref.quote),label=node('span','library-chat-source-label');
  const receipt=turn?.activity?.find(item=>item.status==='completed'&&item.bookId===ref.bookId&&(!ref.contentVersion||item.contentVersion===ref.contentVersion));
  const target=[title(ref.bookTitle)||title(receipt?.bookTitle),title(ref.chapterTitle)].filter(Boolean).join(' · ');
  if(target)quote.append(node('p','library-chat-source-label library-chat-source-target',target));
  label.append(ui('span','',({original:'lo',literal:'ll',interpretive:'li'})[ref.layer]||'lo'));if(ref.translationStatus==='draft')label.append(ui('span','','ds'));
  quote.append(label);if(ref!==directRef)quote.append(sourceLink('backToQuote',ref.passageId,ref.bookId||bookId,ref));references.append(quote);
 }
 parent.append(references);
}

function selectedOriginalAction(turn,bookId,sourceVersion){
 const quote=turn.quote,refs=turn.answer.sourceRefs||[];
 if(turn.status!=='completed'||!turn.selectionOnly||!quote||quote.purpose||quote.bookId!==bookId||quote.contentVersion!==sourceVersion||quote.parts?.length!==1)return null;
 const part=quote.parts[0];
 if(part.layer!=='original'||typeof part.text!=='string'||!part.text.trim()||!Number.isSafeInteger(part.start)||part.start<0||part.end!==part.start+part.text.length)return null;
 const selection={bookId,passageId:part.passageId,contentVersion:quote.contentVersion,layer:'original',quote:part.text,start:part.start,end:part.end};
 if(!refs.length)return {label:'chat.returnToOriginalSelection',reference:selection};
 const ref=refs[0];
 if(refs.length!==1||ref.layer!==selection.layer||ref.passageId!==selection.passageId||ref.contentVersion!==selection.contentVersion||ref.bookId!==bookId||typeof ref.quote!=='string'||!ref.quote.trim())return null;
 const offset=part.text.indexOf(ref.quote);
 if(offset<0||part.text.indexOf(ref.quote,offset+1)!==-1)return null;
 const start=part.start+offset;
 return {label:'chat.viewOriginalCitation',reference:{...ref,start,end:start+ref.quote.length},ref};
}

function renderAccountReadingSources({parent,turn,node,ui}){
 const seen=new Set();
 for(const item of turn.activity||[]){
  const name=({reading_history:'readingHistory',reading_stats:'readingStats',book_progress:'bookProgress'})[item.recordSource];
  const path=item.recordSourceUrl;
  if(item.status!=='completed'||!name||typeof path!=='string'||!/^\/(?:read\?book=|library\?workspace=calendar(?:&|$))/.test(path)||/[\x00-\x20\\]/.test(path))continue;
  const dates=[...new Set([item.recordFrom,item.recordTo].filter(Boolean))].join(' – ');
  const identity=JSON.stringify([name,path,dates,item.recordTimeZone]);
  if(seen.has(identity))continue;
  seen.add(identity);
  const row=node('p','library-chat-receipt-target'),link=ui('a','library-chat-source-link','chat.activity.'+name);
  link.href=path;row.append(link);
  const scope=[dates,item.recordTimeZone].filter(Boolean).join(' · ');
  if(scope)row.append(node('span','',' · '+scope));
  parent.append(row);
 }
}

function renderChatEvidence(options){
 const {parent,turn,node,ui,bookId,sourceVersion,navigateSource,live}=options;
 for(const saved of turn.answer?.readingPlans??[]){
  if(typeof saved.title!=='string'||!/^\/library\?workspace=plans&plan=[A-Za-z0-9_-]{1,128}$/.test(saved.url||''))continue;
  const link=node('a','library-chat-source-link',saved.title);
  link.href=saved.url;parent.append(link);
 }
 renderAccountReadingSources(options);
 const direct=sourceVersion?selectedOriginalAction(turn,bookId,sourceVersion):null;
 if(direct){
  const action=ui('button','library-chat-source-link library-chat-text-button library-chat-passage-action',direct.label);
  action.type='button';
  live(action,'click',()=>navigateSource(bookId,direct.reference.passageId,direct.reference,action));
  parent.append(action);
 }
 if(!turn.answer?.sourceRefs?.length&&!turn.activity?.length)return;
 if(turn.quote?.purpose){
  renderChatActivity({...options,completed:true});
  return;
 }
 const evidence=node('details','library-chat-evidence');evidence.append(ui('summary','','chat.evidence'));
 renderChatActivity({...options,parent:evidence,completed:true,disclosed:true});
 renderChatReferences({...options,parent:evidence,refs:turn.answer?.sourceRefs,disclosed:true,directRef:direct?.ref});parent.append(evidence);
}

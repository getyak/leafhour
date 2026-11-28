import {validateExcerpt} from './share-model.mjs';
import {quotePanelSourceNodes} from './passage-layers.mjs';

function originalPart(passage,part){
 const translated=part.language!=='en',text=translated?passage.original:part.text;
 return {passageId:part.passageId,language:'en',start:translated?0:part.start,end:translated?text.length:part.end,text,wholePassage:translated};
}

export function originalSelectionParts(book,snapshot){
 const {passages}=validateExcerpt(book,snapshot);
 return passages.map(({passage,part})=>originalPart(passage,part));
}

export function loadSelectionComparisonStyles(document){
 const link=document.createElement('link');
 link.rel='stylesheet';link.href='/reader-selection-original.css';
 return new Promise((resolve,reject)=>{
  link.addEventListener('load',resolve,{once:true});
  link.addEventListener('error',()=>{link.remove();reject(Error('Selection comparison styles unavailable'));},{once:true});
  document.head.append(link);
 });
}

export function mountReaderSelectionOriginal({document,dialog,content,listen,write,getBook,getExcerpt,isVisible,onOpen,askButton,recapButton,askStatus,onAsk,getTranslationTarget=()=> 'zh',getReturnToReading=()=>null}){
 let returnToReading,openedExcerpt;
 const close=()=>{returnToReading=openedExcerpt=null;if(dialog.open)dialog.close();content.replaceChildren();};
 listen(dialog,'close',()=>{
  if(dialog.open)return;
  const restore=returnToReading;returnToReading=openedExcerpt=null;content.replaceChildren();restore?.();
 });
 const report=message=>{if(askStatus)askStatus.textContent=message;};
 if(askButton&&onAsk)listen(askButton,'click',()=>{
  if(dialog.open&&openedExcerpt)onAsk(openedExcerpt,close,report);
 });
 if(recapButton&&onAsk)listen(recapButton,'click',()=>{
  const last=openedExcerpt?.parts.at(-1);
  if(dialog.open&&last?.language==='en')onAsk({...openedExcerpt,parts:[last]},close,report,'chapter-recap');
 });
 for(const event of ['reader:chapter','reader:jump','reader:page','reader:layout','reader:session-changed'])listen(document,event,close);

 function renderStatement(key,language,text){
  const section=document.createElement('section'),label=document.createElement('p'),quote=document.createElement('blockquote');
  section.className='reading-source';write(label,'reader.selection.'+key);quote.lang=language;quote.textContent=text;
  section.append(label,quote);
  return {section,quote};
 }

 function renderTranslations(passage,target,expanded){
  const variants=target==='zh'?passage.translations:passage.translationsByLanguage?.[target];
  const details=document.createElement('details'),summary=document.createElement('summary');
  details.className='selection-comparison-translations';details.open=expanded;
  write(summary,'reader.selection.paragraphTranslations');details.append(summary);
  const language=target==='zh'?'zh-Hans':target.startsWith('name:')?'und':target;
  for(const variant of ['literal','interpretive']){
   const row=variants?.[variant],section=document.createElement('section'),heading=document.createElement('h3'),label=document.createElement('span');
   write(label,'reader.shell.'+variant+'Passage');heading.append(label);
   if(row?.status==='draft'){
    const status=document.createElement('span');write(status,'share.artifact.draftSuffix');heading.append(status);
   }
   const text=document.createElement('p');
   if(typeof row?.text==='string'&&row.text.trim()){text.lang=language;text.dataset.translationVariant=variant;text.textContent=row.text;}
   else{write(text,'reader.selection.noTranslation');text.className='selection-translation-unavailable';}
   section.append(heading,text);details.append(section);
  }
  return details;
 }

 return {
  open(){
   const book=getBook(),snapshot=structuredClone(getExcerpt());
   if(!isVisible(snapshot))throw Error('selection changed');
   const {passages}=validateExcerpt(book,snapshot),target=getTranslationTarget();
   const sections=passages.map(({passage,part})=>{
    const group=document.createElement('article');group.className='selection-comparison-passage';
    const original=originalPart(passage,part);
    if(original.wholePassage)group.append(renderStatement('selectedTranslation','zh-Hans',part.text).section);
    const {section,quote}=renderStatement(original.wholePassage?'wholeOriginal':'exactOriginal',book.sourceLanguage||'en','');
    quote.append(...quotePanelSourceNodes(document,{book,snapshot,parts:[original],originalFor:()=>passage.original}).nodes);
    group.append(section,renderTranslations(passage,target,passages.length===1));
    return group;
   });
   returnToReading=getReturnToReading();openedExcerpt=snapshot;
   if(askStatus)askStatus.textContent='';
   if(recapButton)recapButton.hidden=snapshot.parts.at(-1).language!=='en';
   content.replaceChildren(...sections);
   if(!dialog.open)dialog.showModal();
   content.scrollTop=0;onOpen();
  },
  dispose:close
 };
}

import {Parser} from 'commonmark';
import {audioError} from './audio-content.mjs';

// Mirrors the native reader's CommonMark visible text. Native compares its exact
// utterance with the returned clips before generation; GFM/retained-source
// differences therefore stop playback rather than substituting another text.
export function nativeAudioText(source){
 const document=new Parser().parse(source);let text='';
 const separator=()=>{if(!text.endsWith('\n'))text+='\n';};
 const children=node=>{for(let child=node.firstChild;child;child=child.next)render(child);};
 const render=node=>{
  switch(node.type){
   case 'text':case 'code':text+=node.literal;break;
   case 'softbreak':case 'linebreak':text+='\n';break;
   case 'paragraph':case 'heading':case 'block_quote':children(node);separator();break;
   case 'code_block':text+=node.literal.replace(/\n$/,'');separator();break;
   case 'thematic_break':text+='────────';separator();break;
   case 'image':text+='[插图：';children(node);text+=']';break;
   case 'html_inline':break;
   case 'html_block':{let value='',inside=false;for(const c of node.literal){if(c==='<')inside=true;else if(c==='>')inside=false;else if(!inside)value+=c;}text+=value.trim();separator();break;}
   case 'list':{let number=node.listStart||1;for(let item=node.firstChild;item;item=item.next){text+=node.listType==='ordered'?number+'. ':'• ';children(item);separator();number++;}separator();break;}
   default:children(node);
  }
 };
 render(document);return text;
}
export function validateNativeAudioSelection(input){
 if(input?.nativePlainText!==undefined&&typeof input.nativePlainText!=='boolean')throw audioError('原生朗读格式无效。');
 if(input?.nativePlainText===true&&((input.mode!==undefined&&input.mode!=='selection')||input.text!==undefined||!Array.isArray(input.parts)||!input.parts.length))throw audioError('原生朗读需要明确的原文或译文选区。');
}

import {createHash} from 'node:crypto';
import {audioError} from './audio-content.mjs';

export function createBookAudioPreferences({store}){
 const key=owner=>{if(typeof owner?.id!=='string'||!owner.id||owner.id.length>512||owner.is_anonymous)throw audioError('请先进入自己的书房。',401,'authentication_required');return 'book-audio/preferences/v1/'+createHash('sha256').update(owner.id).digest('hex');};
 const empty=()=>({autoPrepareFirstChapter:false});
 return {
  async get(owner){const value=await store.read(key(owner),empty());return {autoPrepareFirstChapter:value.autoPrepareFirstChapter===true};},
  async set(owner,input){const recordKey=key(owner);if(!input||Array.isArray(input)||Object.keys(input).join(',')!=='autoPrepareFirstChapter'||typeof input.autoPrepareFirstChapter!=='boolean')throw audioError('请选择是否准备首章音频。');return store.mutate(recordKey,empty(),row=>{row.autoPrepareFirstChapter=input.autoPrepareFirstChapter;return {autoPrepareFirstChapter:row.autoPrepareFirstChapter};});}
 };
}

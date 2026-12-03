import {modelConfiguration} from './model-config.mjs';
import {naturalVoices} from './natural-speech-config.mjs';
export function mediaConfiguration(env=process.env,options){
 const models=modelConfiguration(env),natural=naturalVoices(env,options);
 const gemini=env.GEMINI_API_KEY?['Sulafat','Charon','Puck','Kore'].map(id=>({id,label:'Gemini · '+id,provider:'gemini',model:models.speech})):[];
 return {public:{textModel:models.audioScript,speechModel:models.speech,imageModel:models.image,speechAvailable:!!env.GEMINI_API_KEY||natural.length>0,naturalVoices:[...natural,...gemini],dialogueAvailable:!!env.DEEPSEEK_API_KEY,voices:[{id:'Sulafat',label:'温暖',description:'平静地读，适合长一些的段落'},{id:'Charon',label:'清晰',description:'条理清楚，适合讲解'},{id:'Puck',label:'轻快',description:'语气轻松，适合对话'},{id:'Kore',label:'沉稳',description:'声音坚定，节奏从容'},...natural]},credentials:{geminiKey:env.GEMINI_API_KEY,deepseekKey:env.DEEPSEEK_API_KEY}};
}

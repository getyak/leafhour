import {settingGroup,switchRow,mountConfirm} from './settings-controls.mjs';
import {PRIVACY_REVISION,VOLCENGINE_SPEECH_DISCLOSURE,currentConsentRefusal,AGENT_TRACE_DISCLOSURE} from './privacy-contract.mjs';
export {PRIVACY_REVISION};
const copy={en:{title:'Privacy & account',intro:'Choose each external AI feature separately. Reading and export remain available when declined.',readingAI:'AI reading',speech:'Speech generation',transcription:'Speech recognition',readingAIDetail:'Reading passages and questions go to the configured reading model, currently DeepSeek. Private notes are excluded unless you submit them. PDF recognition sends selected page images to PaddleOCR. Automatic covers send book title and author to Doubao Seedream; requested illustrations send your scene prompt to that service.',speechDetail:'Text goes to the configured ElevenLabs, MiniMax, Qwen or Google Gemini voice service. Availability depends on configuration.',transcriptionDetail:'Audio goes to configured Doubao recognition, or on-device Apple recognition on iPhone (audio stays on the device).',allow:'Allow this feature',cancel:'Not now',cancelDeletion:'Cancel',save:'Saved',failure:'Could not save. Try again.',remove:'Request account deletion',consequence:'This starts manual account deletion, with a target of 30 days. New AI work will stop. Export your records first. A receipt means requested, not erased.',confirm:'Submit deletion request',pending:'Deletion requested. Target completion: ',signin:'Sign in to manage privacy.',policy:'Privacy policy'},'zh-Hans':{title:'隐私与账号',intro:'分别选择是否使用外部 AI。不同意也能阅读和导出。',readingAI:'AI 阅读',speech:'语音生成',transcription:'语音识别',readingAIDetail:'相关原文和问题发送给配置的阅读模型，目前为 DeepSeek。私人笔记仅在你主动提交时发送。PDF 识别将选定页图像发送给 PaddleOCR。自动封面将书名和作者发送给豆包 Seedream；请求插图会将你提供的场景提示发送给该服务。',speechDetail:'文本发送给配置的 ElevenLabs、MiniMax、Qwen 或 Google Gemini 语音服务；能否使用取决于当前配置。',transcriptionDetail:'音频发送给配置的豆包识别；iPhone 的 Apple 识别仅在设备上处理，不向 Apple 发送音频。',allow:'允许此功能',cancel:'暂不允许',cancelDeletion:'取消',save:'已保存',failure:'未能保存，请重试。',remove:'申请删除账号',consequence:'这会提交人工删除申请，目标在 30 天内处理。新的 AI 任务将停止。请先导出记录。收到申请回执不代表数据已删除。',confirm:'提交删除申请',pending:'已申请删除，目标完成日期：',signin:'登录后可管理隐私。',policy:'隐私政策'},'zh-Hant':{title:'隱私與帳號',intro:'分別選擇是否使用外部 AI。不同意也能閱讀和匯出。',readingAI:'AI 閱讀',speech:'語音生成',transcription:'語音辨識',readingAIDetail:'相關原文和問題傳送給設定的閱讀模型，目前為 DeepSeek。私人筆記僅在你主動提交時傳送。PDF 辨識將選定頁面影像傳送給 PaddleOCR。自動封面將書名和作者傳送給豆包 Seedream；請求插圖會將你提供的場景提示傳送給該服務。',speechDetail:'文字傳送給設定的 ElevenLabs、MiniMax、Qwen 或 Google Gemini 語音服務；能否使用取決於目前設定。',transcriptionDetail:'音訊傳送給設定的豆包辨識；iPhone 的 Apple 辨識僅在裝置上處理，不向 Apple 傳送音訊。',allow:'允許此功能',cancel:'暫不允許',cancelDeletion:'取消',save:'已儲存',failure:'無法儲存，請重試。',remove:'申請刪除帳號',consequence:'這會提交人工刪除申請，目標在 30 天內處理。新的 AI 工作將停止。請先匯出紀錄。收到申請回執不代表資料已刪除。',confirm:'提交刪除申請',pending:'已申請刪除，目標完成日期：',signin:'登入後可管理隱私。',policy:'隱私政策'},ja:{title:'プライバシーとアカウント',intro:'外部 AI の機能ごとに選べます。同意しなくても読書とエクスポートは利用できます。',readingAI:'AI 読書',speech:'音声生成',transcription:'音声認識',readingAIDetail:'関連する本文と質問を設定済みモデル（現在は DeepSeek）に送信します。個人ノートは自分で送信した場合のみ対象です。PDF 認識は選択したページ画像を PaddleOCR に送信します。自動表紙では書名と著者を Doubao Seedream に送り、依頼したイラストでは指定した場面のプロンプトを同サービスに送ります。',speechDetail:'文章を設定済みの ElevenLabs、MiniMax、Qwen または Google Gemini に送信します。利用可否は設定によります。',transcriptionDetail:'音声を設定済みの Doubao、または iPhone の端末内 Apple 音声認識で処理します。端末内認識の音声は Apple に送信しません。',allow:'この機能を許可',cancel:'今は許可しない',cancelDeletion:'キャンセル',save:'保存しました',failure:'保存できませんでした。再試行してください。',remove:'アカウント削除を申請',consequence:'手動削除を申請します。30 日以内の対応を目標とし、新しい AI 処理は停止します。先に記録を保存してください。受付は削除完了を意味しません。',confirm:'削除を申請',pending:'削除申請済み。対応目標日：',signin:'ログインして設定してください。',policy:'プライバシーポリシー'}};
const text=locale=>copy[locale]||copy.en;
const volcengineSpeechDetail={
 en:' When you use Doubao narration, the text goes to Volcengine in mainland China.',
 'zh-Hans':'使用豆包朗读时，待朗读的文字会发送到火山引擎中国区。',
 'zh-Hant':'使用豆包朗讀時，待朗讀的文字會傳送到火山引擎中國區。',
 ja:' 豆包の読み上げでは、本文を中国本土の Volcano Engine に送信します。'
};
function scopeDetail(locale,scope,disclosure){
 const detail=text(locale)[scope+'Detail'];
 if(scope!=='speech'||disclosure!==VOLCENGINE_SPEECH_DISCLOSURE)return detail;
 return detail+(volcengineSpeechDetail[locale]||volcengineSpeechDetail.en);
}
function ask(scope,locale,disclosure){return new Promise(resolve=>{const c=text(locale),dialog=document.createElement('dialog');dialog.className='settings-confirm';const h=document.createElement('h2'),p=document.createElement('p'),yes=document.createElement('button'),no=document.createElement('button');h.textContent=c[scope];p.textContent=scopeDetail(locale,scope,disclosure);yes.textContent=c.allow;no.textContent=c.cancel;yes.type=no.type='button';yes.className='primary';no.className='outline';dialog.append(h,p,no,yes);document.body.append(dialog);let allowed=false;yes.onclick=()=>{allowed=true;dialog.close();};no.onclick=()=>dialog.close();dialog.addEventListener('close',()=>{dialog.remove();resolve(allowed);},{once:true});dialog.showModal();no.focus();});}
let consentQueue=Promise.resolve();
export async function privacyFetch(url,options={}, {fetcher=fetch,owner,isCurrent=()=>true,locale='en',prompt=(scope,disclosure)=>ask(scope,locale,disclosure),initialResponse}={}){
 const response=initialResponse||await fetcher(url,options);if(response.status!==428||!owner||!isCurrent()||options.signal?.aborted)return response;
 let refusal;try{refusal=await response.clone().json();}catch{return response;}
 if(!currentConsentRefusal(refusal))return response;
 const current=async()=>{if(!isCurrent()||options.signal?.aborted)return false;const r=await fetcher('/api/auth/session');return r.ok&&(await r.json()).user?.id===owner&&isCurrent()&&!options.signal?.aborted;};
 const previous=consentQueue;let release;consentQueue=new Promise(resolve=>{release=resolve;});await previous;
 try{
 if(!await current())return response;
 const headers={'Content-Type':'application/json','X-Reader-Owner':owner};const r=await fetcher('/api/account/privacy',{headers});if(!r.ok)return response;let state=await r.json();if(state.revision!==PRIVACY_REVISION||state.deletion||!await current())return response;
 if(state.grants?.[refusal.scope]!==true){
  const disclosure=refusal.scope==='speech'?state.speechDisclosure:undefined;
  if(disclosure&&disclosure!==VOLCENGINE_SPEECH_DISCLOSURE)return response;
  if(!await prompt(refusal.scope,disclosure)||!await current())return response;
  const fresh=await fetcher('/api/account/privacy',{headers});if(!fresh.ok)return response;
  state=await fresh.json();if(state.revision!==PRIVACY_REVISION||state.deletion||!await current())return response;
  if(refusal.scope==='speech'&&state.speechDisclosure!==disclosure)return response;
 }
 if(state.grants?.[refusal.scope]===true)return await current()?fetcher(url,options):response;
 if(!Number.isSafeInteger(state.stateVersion)||state.stateVersion<0)return response;
 const grants=Object.fromEntries(['readingAI','speech','transcription'].map(key=>[key,key===refusal.scope||state.grants?.[key]===true]));const saved=await fetcher('/api/account/privacy',{method:'POST',headers,body:JSON.stringify({revision:PRIVACY_REVISION,grants,stateVersion:state.stateVersion,speechDisclosure:refusal.scope==='speech'?state.speechDisclosure:undefined})});
 if(!saved.ok||!await current())return response;
 return fetcher(url,options);
 }finally{release();}
}
const recordCopy={
 en:['Let AI read my reading records','The configured reading model receives the requested reading history, recorded time, or progress.'],
 'zh-Hans':['允许 AI 查阅我的阅读记录','配置的阅读模型会收到回答所需的阅读历史、计时统计或续读位置。'],
 'zh-Hant':['允許 AI 查閱我的閱讀記錄','設定的閱讀模型會收到回答所需的閱讀歷史、計時統計或續讀位置。'],
 ja:['AI に読書記録へのアクセスを許可','設定済みの読書モデルに、回答に必要な読書履歴、読書時間、読書位置を送信します。']
};
const traceCopy={
 en:['Share conversation content for diagnostics','Langfuse Cloud stores the question you send, the AI answer, and excerpts returned by book-reading tools. Off by default. Turning this off stops new uploads. Contact support to request deletion of past traces.'],
 'zh-Hans':['共享对话内容用于排查问题','Langfuse Cloud 会保存你发出的问题、AI 回答和读书工具返回的原文片段。默认关闭。关闭后停止新上传，已保存的记录可联系支持申请删除。'],
 'zh-Hant':['分享對話內容以協助排查問題','Langfuse Cloud 會儲存你送出的問題、AI 回答與讀書工具傳回的原文片段。預設關閉。關閉後停止新上傳，已儲存的紀錄可聯絡支援申請刪除。'],
 ja:['診断のために会話内容を共有','Langfuse Cloud に送信した質問、AI の回答、読書ツールが取得した本文の抜粋を保存します。初期設定ではオフです。オフにすると新しい送信は止まります。既存の記録の削除はサポートにご連絡ください。']
};
export function mountAccountPrivacy({root,getSession,api,document=globalThis.document,getLocale=()=>'en'}){
 let owner=null,epoch=0,state=null,busy=false;const group=settingGroup({document}),rows={},inputs={};const status=document.createElement('p');status.className='settings-status';status.setAttribute('role','status');const remove=document.createElement('button');remove.type='button';remove.className='outline';const link=document.createElement('a');link.className='text-link';const confirm=mountConfirm({document});
 for(const key of ['readingAI','readingRecords','agentTraceContent','speech','transcription']){const input=document.createElement('input');input.type='checkbox';input.id='account-privacy-'+key;inputs[key]=input;rows[key]=switchRow({document,input});group.body.append(rows[key].root);input.addEventListener('change',()=>void save());}
 group.body.append(status,link,remove,confirm.dialog);root.append(group.root);
 const valid=(captured,token)=>owner===captured&&getSession()?.user?.id===captured&&epoch===token;
 function paint(){
  const locale=getLocale(),c=text(locale);
  group.setTitle(c.title);group.setDescription(c.intro);
  for(const [key,input] of Object.entries(inputs)){
   const row=rows[key],records=key==='readingRecords',trace=key==='agentTraceContent';
   const labels=records?(recordCopy[locale]||recordCopy.en):trace?(traceCopy[locale]||traceCopy.en):null;
   const available=!trace||state?.agentTraceDisclosure===AGENT_TRACE_DISCLOSURE;
   row.root.hidden=!available;
   input.checked=(labels?state?.[key]:state?.grants?.[key])===true;
   row.setLabel(labels?.[0]||c[key]);
   row.setDescription(labels?.[1]||scopeDetail(locale,key,state?.speechDisclosure));
   row.setDisabled(!owner||!state||busy||!!state.deletion||!available||!!labels&&(!state.grants?.readingAI||typeof state[key]!=='boolean'));
   row.sync();
  }
  remove.textContent=c.remove;
  remove.disabled=!owner||!state||busy||!!state.deletion;
  link.textContent=c.policy;
  link.href=({'en':'/privacy','zh-Hans':'/zh-hans/privacy','zh-Hant':'/zh-hant/privacy',ja:'/ja/privacy'})[locale]||'/privacy';
  if(state?.deletion)status.textContent=c.pending+new Date(state.deletion.completeBy).toLocaleDateString(locale)+' · '+state.deletion.requestId;
  else if(!owner)status.textContent=c.signin;
 }
 async function refresh(){const captured=owner,token=++epoch;state=null;busy=false;status.textContent='';paint();if(!owner)return;try{const result=await api('/api/account/privacy');if(valid(captured,token)){state=result;paint();}}catch{if(valid(captured,token))status.textContent=text(getLocale()).failure;}}
 async function save(){if(busy||!state||!owner)return;const captured=owner,token=epoch,grants=Object.fromEntries(['readingAI','speech','transcription'].map(k=>[k,inputs[k].checked])),readingRecords=typeof state.readingRecords==='boolean'?grants.readingAI&&inputs.readingRecords.checked:undefined;const agentTraceDisclosure=state.agentTraceDisclosure===AGENT_TRACE_DISCLOSURE?AGENT_TRACE_DISCLOSURE:undefined;const agentTraceContent=agentTraceDisclosure?grants.readingAI&&inputs.agentTraceContent.checked:undefined;busy=true;paint();try{const result=await api('/api/account/privacy',{revision:PRIVACY_REVISION,grants,readingRecords,agentTraceContent,agentTraceDisclosure,stateVersion:state.stateVersion,speechDisclosure:state.speechDisclosure===VOLCENGINE_SPEECH_DISCLOSURE?state.speechDisclosure:undefined});if(valid(captured,token)){state=result;status.textContent=text(getLocale()).save;}}catch(error){if(valid(captured,token)){if(error.status===409||error.code==='privacy_state_conflict'){await refresh();}status.textContent=text(getLocale()).failure;}}finally{if(valid(captured,token)){busy=false;paint();}}}
 remove.onclick=()=>{const captured=owner,token=epoch,c=text(getLocale());confirm.open({title:c.remove,consequence:c.consequence,confirmLabel:c.confirm,cancelLabel:c.cancelDeletion,opener:remove,onConfirm:async()=>{if(!valid(captured,token)||busy)return;busy=true;paint();try{const receipt=await api('/api/account/deletion',{confirm:true});if(valid(captured,token))state={...state,deletion:receipt};}catch{if(valid(captured,token))status.textContent=text(getLocale()).failure;}finally{if(valid(captured,token)){busy=false;paint();}}}});};
 return {refresh,update(){const next=getSession()?.user?.id||null;if(next!==owner){owner=next;confirm.close({focus:false});void refresh();}else paint();},updateLabels:paint};
}

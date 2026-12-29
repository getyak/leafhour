import {getUiLocale,getUiLocaleState,onUiLocaleChange} from './ui-locale.mjs';
import {getSiteAppearance} from './site-appearance.mjs';
import {switchRow} from './settings-controls.mjs';
const copy={
 en:{data:'Export',dataHelp:'Books, notes, translations, conversations and reading records from this account. Includes drafts saved in this browser. Export other devices separately.',settings:'Export settings',all:'Export my data',originals:'Include original files',audio:'Include listening audio',external:'External MCP servers',externalHelp:'Connect tools to Leafhour. Nothing from your reading room is sent automatically.',name:'Name',url:'MCP server URL',token:'Access token (optional)',add:'Connect',refresh:'Refresh',remove:'Disconnect',tools:'Tools',call:'Run tool',args:'Arguments (JSON)',confirm:'These arguments will be sent to this server. Tools may change data in that service.',revoke:'Revoke access',loading:'Working…',done:'Ready',error:'Could not finish. Check the connection and try again.',login:'Sign in to manage your data and connections.',copy:'Copy server URL',copied:'Copied',unavailable:'Remote MCP requires a hosted HTTPS instance.',inFlight:'Disconnected. A tool call already in flight may still finish; check its result before retrying.',uncertain:'The tool result is unconfirmed. Check the connected service before retrying.',choose:'Choose a tool',schema:'Parameters'},
 'zh-Hans':{data:'导出',dataHelp:'导出此账号的书籍、笔记、译文、对话和阅读记录。包含此浏览器已保存的草稿，其他设备的数据需在原设备导出。',settings:'导出设置',all:'导出本人数据',originals:'包含原文件',audio:'包含听读音频',external:'外部 MCP 服务器',externalHelp:'把外部工具连接到 Leafhour。不会自动发送书房内容。',name:'名称',url:'MCP 服务器地址',token:'访问令牌（可选）',add:'连接',refresh:'刷新',remove:'断开连接',tools:'查看工具',call:'调用工具',args:'参数（JSON）',confirm:'将向此服务器发送以上参数。工具可能修改对方服务中的数据。',revoke:'撤回授权',loading:'正在处理…',done:'已完成',error:'未能完成，请检查连接后重试。',login:'登录后管理自己的数据与连接。',copy:'复制服务器地址',copied:'已复制',unavailable:'远程 MCP 需要部署在 HTTPS 实例。',inFlight:'已断开。已经开始的工具调用仍可能完成，请先核对结果再重试。',uncertain:'工具调用结果尚未确认，请先在对方服务核对，再决定是否重试。',choose:'选择工具',schema:'参数格式'},
 'zh-Hant':{data:'匯出',dataHelp:'匯出此帳戶的書籍、筆記、譯文、對話和閱讀紀錄。包含此瀏覽器已儲存的草稿，其他裝置的資料需在原裝置匯出。',settings:'匯出設定',all:'匯出本人資料',originals:'包含原始檔',audio:'包含聽讀音訊',external:'外部 MCP 伺服器',externalHelp:'把外部工具連接到 Leafhour。不會自動傳送書房內容。',name:'名稱',url:'MCP 伺服器位址',token:'存取權杖（選填）',add:'連接',refresh:'重新整理',remove:'中斷連接',tools:'查看工具',call:'呼叫工具',args:'參數（JSON）',confirm:'將向此伺服器傳送以上參數。工具可能修改對方服務中的資料。',revoke:'撤回授權',loading:'正在處理…',done:'已完成',error:'未能完成，請檢查連接後重試。',login:'登入後管理自己的資料與連接。',copy:'複製伺服器位址',copied:'已複製',unavailable:'遠端 MCP 需要部署在 HTTPS 執行個體。',inFlight:'已中斷。已經開始的工具呼叫仍可能完成，請先核對結果再重試。',uncertain:'工具呼叫結果尚未確認，請先在對方服務核對，再決定是否重試。',choose:'選擇工具',schema:'參數格式'},
 ja:{data:'エクスポート',dataHelp:'このアカウントの本、メモ、翻訳、会話と読書記録を保存します。このブラウザに保存した下書きも含みます。他の端末では個別に保存してください。',settings:'設定を保存',all:'自分のデータを保存',originals:'原本ファイルを含める',audio:'音声を含める',external:'外部 MCP サーバー',externalHelp:'外部ツールを Leafhour に接続します。書斎の内容は自動送信されません。',name:'名前',url:'MCP サーバー URL',token:'アクセストークン（任意）',add:'接続',refresh:'更新',remove:'接続解除',tools:'ツール',call:'実行',args:'引数（JSON）',confirm:'この引数をサーバーに送信します。ツールは接続先のデータを変更する場合があります。',revoke:'権限を取り消す',loading:'処理中…',done:'完了',error:'完了できませんでした。接続を確認してください。',login:'ログインしてデータと接続を管理してください。',copy:'サーバー URL をコピー',copied:'コピーしました',unavailable:'リモート MCP には HTTPS が必要です。',inFlight:'接続を解除しました。開始済みの呼び出しは完了する場合があります。再実行前に結果を確認してください。',uncertain:'結果が未確認です。再実行前に接続先で確認してください。',choose:'ツールを選択',schema:'パラメータ'}
};
const appCopy={
 "en": {
  "server": "Connect AI apps",
  "serverHelp": "Ask about an authorized book in ChatGPT or Claude, with links back to the text.",
  "manual": "Manual setup",
  "chatgpt": "ChatGPT (Web)",
  "claude": "Claude",
  "chat1": "On ChatGPT Web, open Plugins and choose Add custom MCP server.",
  "chat2": "Copy the address from Manual setup below, choose OAuth, then sign in to Leafhour and approve one book.",
  "claude1": "In Claude, open Customize → Connectors and add a custom connector.",
  "claude2": "Use the address from Manual setup. Under OAuth client, choose Register automatically, then sign in to Leafhour and approve one book. Team and Enterprise may need an owner to add it first.",
  "guide": "Connection steps",
  "none": "Start in one of the apps above. Choose a book when Leafhour asks for access.",
  "otherApp": "Other authorization",
  "bookFallback": "Authorized book",
  "expired": "Expired",
  "expiredList": "Expired access",
  "reconnect": "See reconnection steps",
  "appNameNote": "App names are supplied by the connecting app.",
  "permissionNote": "Read-only by default, for one book. Change permissions by revoking access and reconnecting. Books stored only on your device are unavailable; private notes and reading history are not opened automatically.",
  "scopeContent": "Read book text and translations",
  "scopeAnnotations": "Read AI annotations",
  "scopeHighlight": "Save highlights",
  "scopeAnnotationWrite": "Save AI annotations",
  "scopeReflections": "Read saved reflections and shelf membership",
  "scopeRecordReflection": "Save Agent reflections",
  "scopeNotes": "Read private notes",
  "scopeActivity": "Read reading history",
  "scopeOther": "Other selected permissions",
  "scopeCommentWrite": "Save reader comments",
  "scopeAudioRead": "Read saved audio",
  "scopeAudioGenerate": "Generate listening audio",
  "chat3": "After creating the plugin, install it. In a new conversation, use @ to select it, then ask about your authorized book.",
  "claude3": "In the conversation, open + → Connectors and enable this connector before asking about the book."
 },
 "zh-Hans": {
  "server": "连接 AI 应用",
  "serverHelp": "在 ChatGPT 或 Claude 里问已授权的书，并带回原文出处。",
  "manual": "手动设置",
  "chatgpt": "ChatGPT（网页）",
  "claude": "Claude",
  "chat1": "在 ChatGPT 网页打开 Plugins，选择 Add custom MCP server。",
  "chat2": "从下方手动设置复制地址，选择 OAuth，再登录 Leafhour 并授权一本书。",
  "claude1": "在 Claude 打开 Customize → Connectors，添加自定义连接器。",
  "claude2": "填入手动设置中的地址，在 OAuth client 选择 Register automatically，再登录 Leafhour 并授权一本书。团队或企业账号可能需要 Owner 先添加。",
  "guide": "查看连接步骤",
  "none": "先在上方任一应用中开始连接。Leafhour 询问授权时，再选择一本书。",
  "otherApp": "其他授权",
  "bookFallback": "已授权的书",
  "expired": "已过期",
  "expiredList": "已过期的授权",
  "reconnect": "查看重新连接步骤",
  "appNameNote": "应用名称由连接方提供。",
  "permissionNote": "默认只读一本书。更改权限请撤回后重新连接。仅保存在设备上的书不可用；私人笔记与阅读记录不会因连接而自动开放。",
  "scopeContent": "读取原文与译文",
  "scopeAnnotations": "读取 AI 注解",
  "scopeHighlight": "保存划线",
  "scopeAnnotationWrite": "保存 AI 注解",
  "scopeReflections": "读取个人思考与本书上架状态",
  "scopeRecordReflection": "保存 Agent 的思考",
  "scopeNotes": "读取私人笔记",
  "scopeActivity": "读取阅读记录",
  "scopeOther": "其他已选权限",
  "scopeCommentWrite": "保存读者评论",
  "scopeAudioRead": "读取已有音频",
  "scopeAudioGenerate": "生成听读音频",
  "chat3": "创建插件后还需安装。在新对话中输入 @ 选择它，再询问已授权的书。",
  "claude3": "在对话中打开 + → Connectors，启用这个连接器，再询问书中内容。"
 },
 "zh-Hant": {
  "server": "連接 AI 應用程式",
  "serverHelp": "在 ChatGPT 或 Claude 裡詢問已授權的書，並帶回原文出處。",
  "manual": "手動設定",
  "chatgpt": "ChatGPT（網頁）",
  "claude": "Claude",
  "chat1": "在 ChatGPT 網頁開啟 Plugins，選擇 Add custom MCP server。",
  "chat2": "從下方手動設定複製位址，選擇 OAuth，再登入 Leafhour 並授權一本書。",
  "claude1": "在 Claude 開啟 Customize → Connectors，新增自訂連接器。",
  "claude2": "填入手動設定中的位址，在 OAuth client 選擇 Register automatically，再登入 Leafhour 並授權一本書。團隊或企業帳戶可能需要 Owner 先新增。",
  "guide": "查看連接步驟",
  "none": "先在上方任一應用程式中開始連接。Leafhour 詢問授權時，再選擇一本書。",
  "otherApp": "其他授權",
  "bookFallback": "已授權的書",
  "expired": "已過期",
  "expiredList": "已過期的授權",
  "reconnect": "查看重新連接步驟",
  "appNameNote": "應用程式名稱由連接方提供。",
  "permissionNote": "預設唯讀一本書。更改權限請撤回後重新連接。僅儲存在裝置上的書無法使用；私人筆記與閱讀紀錄不會因連接而自動開放。",
  "scopeContent": "讀取原文與譯文",
  "scopeAnnotations": "讀取 AI 註解",
  "scopeHighlight": "儲存劃線",
  "scopeAnnotationWrite": "儲存 AI 註解",
  "scopeReflections": "讀取個人思考與本書上架狀態",
  "scopeRecordReflection": "儲存 Agent 的思考",
  "scopeNotes": "讀取私人筆記",
  "scopeActivity": "讀取閱讀紀錄",
  "scopeOther": "其他已選權限",
  "scopeCommentWrite": "儲存讀者評論",
  "scopeAudioRead": "讀取已有音訊",
  "scopeAudioGenerate": "產生聽讀音訊",
  "chat3": "建立外掛後還需安裝。在新對話中輸入 @ 選擇它，再詢問已授權的書。",
  "claude3": "在對話中開啟 + → Connectors，啟用這個連接器，再詢問書中內容。"
 },
 "ja": {
  "server": "AI アプリを接続",
  "serverHelp": "ChatGPT や Claude で許可した本について質問し、原文の出典を確認できます。",
  "manual": "手動設定",
  "chatgpt": "ChatGPT（Web）",
  "claude": "Claude",
  "chat1": "ChatGPT の Web 版で Plugins を開き、Add custom MCP server を選びます。",
  "chat2": "下の手動設定から URL をコピーし、OAuth を選択します。Leafhour にログインして本を1冊許可します。",
  "claude1": "Claude で Customize → Connectors を開き、カスタムコネクタを追加します。",
  "claude2": "手動設定の URL を入力し、OAuth client で Register automatically を選びます。Leafhour にログインして本を1冊許可します。チームや企業では Owner による追加が必要な場合があります。",
  "guide": "接続手順を見る",
  "none": "まず上のアプリで接続を始めます。Leafhour の許可画面で本を1冊選んでください。",
  "otherApp": "その他の許可",
  "bookFallback": "許可した本",
  "expired": "期限切れ",
  "expiredList": "期限切れの許可",
  "reconnect": "再接続の手順を見る",
  "appNameNote": "アプリ名は接続元が指定しています。",
  "permissionNote": "初期設定では本1冊の読み取りのみです。権限の変更は取り消してから再接続してください。端末内だけの本は使えません。接続するだけで個人メモや読書履歴へのアクセスは許可されません。",
  "scopeContent": "原文と翻訳を読む",
  "scopeAnnotations": "AI 注釈を読む",
  "scopeHighlight": "ハイライトを保存",
  "scopeAnnotationWrite": "AI 注釈を保存",
  "scopeReflections": "考えと本棚への追加状況を読む",
  "scopeRecordReflection": "エージェントの考えを保存",
  "scopeNotes": "個人メモを読む",
  "scopeActivity": "読書履歴を読む",
  "scopeOther": "その他の選択済み権限",
  "scopeCommentWrite": "読者のコメントを保存",
  "scopeAudioRead": "保存済み音声を読む",
  "scopeAudioGenerate": "読み上げ音声を生成",
  "chat3": "プラグインを作成したらインストールします。新しい会話で @ から選択し、許可した本について質問します。",
  "claude3": "会話で + → Connectors を開き、このコネクタを有効にしてから本について質問します。"
 }
};
const articleCopy={
 en:{articleAccess:'Scheduled article imports',articleHelp:'Give an agent a token to add public articles to your library. It expires after 90 days. Schedule runs in the agent’s own app.',articleLabel:'Agent name',articleIssue:'Create import token',articleCopy:'Copy import token',articleToken:'Copy the token now. It is shown only once.',articleScope:'Import public articles'},
 'zh-Hans':{articleAccess:'定时导入文章',articleHelp:'授权 Agent 把公开文章加进你的书房。令牌有效期为 90 天，请在 Agent 所在的应用设置时间。',articleLabel:'Agent 名称',articleIssue:'创建导入令牌',articleCopy:'复制导入令牌',articleToken:'请现在复制令牌，它只显示这一次。',articleScope:'导入公开文章'},
 'zh-Hant':{articleAccess:'定時匯入文章',articleHelp:'授權 Agent 將公開文章加入你的書房。權杖有效期為 90 天，請在 Agent 所在的應用程式設定時間。',articleLabel:'Agent 名稱',articleIssue:'建立匯入權杖',articleCopy:'複製匯入權杖',articleToken:'請現在複製權杖，它只會顯示這一次。',articleScope:'匯入公開文章'},
 ja:{articleAccess:'記事の定期取り込み',articleHelp:'公開記事を書斎に追加する権限を Agent に与えます。トークンは 90 日間有効です。実行時刻は Agent のアプリで設定します。',articleLabel:'Agent の名前',articleIssue:'取り込み用トークンを作成',articleCopy:'取り込み用トークンをコピー',articleToken:'今すぐコピーしてください。トークンは一度だけ表示されます。',articleScope:'公開記事を取り込む'}
};
export function mountAccountTools({root,api,getSession}){
 const labels=[],el=(tag,id)=>{const n=document.createElement(tag);if(id){labels.push([n,id]);n.textContent=L()[id];}return n;},L=()=>({...((copy[getUiLocale()])||copy.en),...((appCopy[getUiLocale()])||appCopy.en),...(articleCopy[getUiLocale()]||articleCopy.en)});
 const button=(id,action)=>{const b=el('button',id);b.type='button';b.className='outline';b.addEventListener('click',action);return b;};
 const host=el('div');host.className='account-tools';let owner,session,epoch=0,busy=false,toolsEpoch=0,focusAfter=null;
 const status=el('p');status.setAttribute('role','status');status.setAttribute('aria-live','polite');
 const fields=[];const field=(parent,key,type='text')=>{const input=el('input');input.type=type;input.autocomplete='off';if(type==='checkbox'){const row=switchRow({document,input,label:L()[key]});labels.push([row.label,key]);parent.append(row.root);}else{const wrap=el('label',key);wrap.append(input);parent.append(wrap);}fields.push(input);return input;};
 const group=(title,help,collapsed=false)=>{const section=el(collapsed?'details':'section');section.className='settings-group';section.append(el(collapsed?'summary':'h3',title),el('p',help));host.append(section);return section;};
 const data=group('data','dataHelp'),originals=field(data,'originals','checkbox'),audio=field(data,'audio','checkbox');
 const download=(value,name)=>{const url=URL.createObjectURL(new Blob([JSON.stringify(value,null,2)],{type:'application/json'})),a=el('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);};
 const run=async work=>{if(busy||!getSession()?.user)return;const ticket=epoch,currentSession=getSession(),currentOwner=getSession()?.user?.id;busy=true;status.textContent=L().loading;paint();const assert=()=>{if(ticket!==epoch||getSession()!==currentSession||getSession()?.user?.id!==currentOwner)throw Error('Account changed');};const call=async(...args)=>{assert();const result=await api(...args);assert();return result;};try{const completed=await work(call,assert);assert();status.textContent=typeof completed==='string'?completed:L().done;}catch(error){if(ticket===epoch)status.textContent=error?.mcpCall?L().uncertain:L().error;}finally{if(ticket===epoch){busy=false;paint();const target=focusAfter;focusAfter=null;target?.focus();}}};
 const browserSettings=()=>({appearance:getSiteAppearance(),interfaceLanguage:{preference:getUiLocaleState().preference,effective:getUiLocale()}});
 data.append(button('settings',()=>run(async(call,assert)=>{const value=await call('/api/account/settings/export');assert();value.browserSettings=browserSettings();download(value,'leafhour-settings.json');})),button('all',()=>run(async(call,assert)=>{const {exportAccountData,exportBrowserRecords}=await import('./account-export.mjs');assert();const value=await exportAccountData({api:call,assertCurrent:assert,includeOriginals:originals.checked,includeAudio:audio.checked});assert();value.browser=exportBrowserRecords({storage:localStorage,owner:getSession().user.id});value.browserSettings=browserSettings();assert();download(value,'leafhour-personal-data.json');})));
 const external=group('external','externalHelp',true),form=el('form'),name=field(form,'name'),url=field(form,'url','url'),token=field(form,'token','password');name.required=url.required=true;name.maxLength=80;url.placeholder='https://example.com/mcp';token.maxLength=8192;
 const submit=el('button','add');submit.type='submit';submit.className='primary';form.append(submit);form.addEventListener('submit',event=>{event.preventDefault();void run(async call=>{await call('/api/account/mcp-connectors',{name:name.value,url:url.value,token:token.value});token.value='';name.value=url.value='';await load(call);});});
 const connections=el('div'),toolPanel=el('div'),toolSelect=el('select'),args=el('textarea'),result=el('pre');toolPanel.hidden=true;args.value='{}';args.rows=4;const argsLabel=el('label','args');argsLabel.append(args);fields.push(toolSelect,args);toolSelect.setAttribute('aria-label',L().choose);let selectedID='',available=[];
 const toolDescription=el('p'),schema=el('pre'),schemaDetails=el('details');schemaDetails.append(el('summary','schema'),schema);
 const describeTool=()=>{const tool=available.find(row=>row.name===toolSelect.value);toolDescription.textContent=tool?.description||'';schema.textContent=JSON.stringify(tool?.inputSchema||{},null,2);};
 toolSelect.addEventListener('change',()=>{args.value='{}';result.textContent='';describeTool();});
 const invoke=button('call',()=>run(async call=>{const input=JSON.parse(args.value);let output;try{output=await call('/api/account/mcp-connectors/'+selectedID+'/call',{name:toolSelect.value,arguments:input,confirm:true});}catch(error){if(error.status===502)error.mcpCall=true;throw error;}result.textContent=JSON.stringify(output,null,2);}));
 toolPanel.append(toolSelect,toolDescription,schemaDetails,argsLabel,el('p','confirm'),invoke,result);external.append(form,button('refresh',()=>run(load)),connections,toolPanel);
 const server=group('server','serverHelp',true),serverAddress=el('code'),grants=el('div');let serverURL='';
 const manual=el('details');manual.append(el('summary','manual'),serverAddress,button('copy',()=>run(async()=>{if(!serverURL)throw Error();await navigator.clipboard.writeText(serverURL);})));
 const guidePath=()=>({en:'/mcp','zh-Hans':'/zh-hans/mcp','zh-Hant':'/zh-hant/mcp',ja:'/ja/mcp'}[getUiLocale()]||'/mcp');
 const guideLink=key=>{const a=el('a',key);a.href=guidePath();a.addEventListener('click',()=>{a.href=guidePath();});return a;};
 for(const [app,steps]of [['chatgpt',['chat1','chat2','chat3']],['claude',['claude1','claude2','claude3']]]){const detail=el('details'),list=el('ol');detail.append(el('summary',app));for(const step of steps)list.append(el('li',step));detail.append(list,guideLink('guide'));server.append(detail);}
 server.append(el('p','permissionNote'),manual,button('refresh',()=>run(load)),grants,el('p','appNameNote'));
 const articles=group('articleAccess','articleHelp',true),articleAddress=el('code'),articleForm=el('form'),articleName=field(articleForm,'articleLabel'),articleSubmit=el('button','articleIssue');
 const articleResult=el('div'),articleToken=el('code'),articleGrants=el('div');
 articleName.required=true;articleName.maxLength=60;articleSubmit.type='submit';articleSubmit.className='outline';
 articleForm.append(articleSubmit);articleResult.hidden=true;articles.hidden=true;
 function clearArticleToken(){articleToken.textContent='';articleResult.hidden=true;}
 articleResult.append(el('p','articleToken'),articleToken,button('articleCopy',()=>run(async()=>{
  if(!articleToken.textContent)return;
  await navigator.clipboard.writeText(articleToken.textContent);clearArticleToken();return L().copied;
 })));
 articles.append(articleAddress,articleForm,articleResult,articleGrants);
 articles.addEventListener('toggle',()=>{if(!articles.open)clearArticleToken();});
 articleForm.addEventListener('submit',event=>{event.preventDefault();void run(async call=>{
  clearArticleToken();
  const grant=await call('/api/account/article-import-grants',{label:articleName.value});
  articleName.value='';if(articles.open){articleToken.textContent=grant.token;articleResult.hidden=false;}
  await load(call);
 });});
 root.insertBefore(host,root.children[0]);host.append(status);
 async function load(call){
  const remote=await call('/api/account/mcp-connectors'),local=await call('/api/account/mcp-server');
  connections.replaceChildren();toolPanel.hidden=true;available=[];selectedID='';toolsEpoch++;
  for(const connection of remote.connections){const row=el('div'),title=el('strong');title.textContent=connection.name;const endpoint=el('p');endpoint.textContent=connection.url;row.append(title,endpoint,button('tools',()=>run(async call=>{const current=++toolsEpoch,reply=await call('/api/account/mcp-connectors/'+connection.id+'/tools');if(current!==toolsEpoch)return;available=reply.tools;selectedID=connection.id;toolSelect.replaceChildren();for(const tool of available){const option=el('option');option.value=tool.name;option.textContent=tool.title||tool.name;toolSelect.append(option);}args.value='{}';result.textContent='';describeTool();toolPanel.hidden=false;focusAfter=toolSelect;})),button('remove',()=>run(async call=>{const receipt=await call('/api/account/mcp-connectors/'+connection.id+'/remove',{});await load(call);return receipt.pendingCalls?L().inFlight:L().done;})));connections.append(row);}
  serverURL=local.url||'';serverAddress.textContent=serverURL||L().unavailable;grants.replaceChildren();
  grantData=local.grants;paintGrants();
  articles.hidden=!local.articleImportUrl;articleAddress.textContent=local.articleImportUrl||'';
  articleGrantData=local.articleGrants||[];paintArticleGrants();
 }
 let grantData=[],articleGrantData=[];
 function paintArticleGrants(){
  articleGrants.replaceChildren();
  for(const grant of articleGrantData.filter(row=>!row.revoked)){
   const row=el('div'),label=el('strong'),expiry=el('p'),date=new Date(grant.expiresAt);
   label.textContent=grant.label;expiry.textContent=L().articleScope+' · '+date.toLocaleDateString(getUiLocale());
   row.append(label,expiry);
   if(date.getTime()<=Date.now())row.append(el('p','expired'));
   else row.append(button('revoke',()=>run(async call=>{await call('/api/library/grants/'+grant.id+'/revoke',{});clearArticleToken();await load(call);})));
   articleGrants.append(row);
  }
 }
 function paintGrants(){grants.replaceChildren();
  const active=grantData.filter(grant=>!grant.revoked&&Date.parse(grant.expiresAt)>Date.now()),expired=grantData.filter(grant=>!grant.revoked&&Date.parse(grant.expiresAt)<=Date.now()).sort((a,b)=>Date.parse(b.expiresAt)-Date.parse(a.expiresAt)).slice(0,5);if(!active.length)grants.append(el('p','none'));
  const scopeNames={'reflection:read':'scopeReflections','reflection:write':'scopeRecordReflection',content:'scopeContent',annotations:'scopeAnnotations','highlight:write':'scopeHighlight','annotation:write':'scopeAnnotationWrite',notes:'scopeNotes',activity:'scopeActivity','comment:write':'scopeCommentWrite','audio:read':'scopeAudioRead','audio:generate':'scopeAudioGenerate'};
  const grantRow=(grant,isExpired)=>{const row=el('div'),app=el('strong'),book=el('p'),permissions=el('p');app.textContent=grant.applicationName||L().otherApp;book.textContent=grant.bookTitle||L().bookFallback;permissions.textContent=grant.scopes.map(scope=>L()[scopeNames[scope]||'scopeOther']).join(', ');row.append(app,book,permissions);const unknown=grant.scopes.filter(scope=>!scopeNames[scope]);if(unknown.length){const detail=el('details'),codes=el('code');codes.textContent=unknown.join(', ');detail.append(el('summary','scopeOther'),codes);row.append(detail);}if(isExpired)row.append(el('p','expired'),guideLink('reconnect'));else row.append(button('revoke',()=>run(async call=>{await call('/api/library/grants/'+grant.id+'/revoke',{});await load(call);})));return row;};
  for(const grant of active)grants.append(grantRow(grant,false));
  if(expired.length){const history=el('details');history.append(el('summary','expiredList'));for(const grant of expired)history.append(grantRow(grant,true));grants.append(history);}
 }
 function paint(){const disabled=busy||!getSession()?.user;for(const control of host.querySelectorAll('button,input,select,textarea'))control.disabled=disabled;host.setAttribute('aria-busy',String(busy));}
 function update(){const next=getSession();if(owner!==next?.user?.id||session!==next){owner=next?.user?.id;session=next;epoch++;busy=false;toolsEpoch++;focusAfter=null;token.value='';args.value='{}';result.textContent='';connections.replaceChildren();grantData=[];grants.replaceChildren();serverAddress.textContent='';serverURL='';articles.hidden=true;articles.open=false;articleAddress.textContent='';articleName.value='';articleGrantData=[];articleGrants.replaceChildren();clearArticleToken();toolPanel.hidden=true;status.textContent=owner?'':L().login;}paint();}
 const refreshLabels=()=>{for(const [node,key]of labels)if(node.isConnected){if(node.tagName==='LABEL')node.firstChild.textContent=L()[key];else node.textContent=L()[key];}toolSelect.setAttribute('aria-label',L().choose);paintGrants();paintArticleGrants();};
 onUiLocaleChange(refreshLabels);update();return {update,clear:update,refresh:()=>run(load)};
}

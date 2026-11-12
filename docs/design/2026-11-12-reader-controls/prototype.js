(()=>{'use strict';
const $=id=>document.getElementById(id),params=new URLSearchParams(location.search);
const symbols={play:'<path d="M8 5.5v13l11-6.5Z" fill="currentColor" stroke="none"/>',pause:'<path d="M8 6v12M16 6v12" stroke-width="3"/>',stop:'<rect x="7" y="7" width="10" height="10" rx="1" fill="currentColor" stroke="none"/>',up:'<path d="m7 14 5-5 5 5"/>',down:'<path d="m7 10 5 5 5-5"/>',more:'<circle cx="5" cy="12" r="1" fill="currentColor"/><circle cx="12" cy="12" r="1" fill="currentColor"/><circle cx="19" cy="12" r="1" fill="currentColor"/>',headphones:'<path d="M4 13v-2a8 8 0 0 1 16 0v2M4 12H3v7h4v-7ZM20 12h1v7h-4v-7Z"/>',expand:'<path d="M8 3H3v5m13-5h5v5M3 16v5h5m13-5v5h-5"/>',chat:'<path d="M5 4h14a2 2 0 0 1 2 2v11a2 2 0 0 1-2 2H7l-4 2V6a2 2 0 0 1 2-2Z"/>',prev:'<path d="M5 6v12m13-12-9 6 9 6Z"/>',next:'<path d="M19 6v12M6 6l9 6-9 6Z"/>',retry:'<path d="M20 8a8 8 0 1 0 .2 7M20 3v5h-5"/>',check:'<circle cx="10" cy="10" r="6"/><path d="m15 15 5 5"/>'};
function icon(name){return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'+symbols[name]+'</svg>';}
let scene=params.get('state')||'restored',panel=params.get('panel')||null,tray=null,voice='温暖',currentVoice='温暖',pendingVoice=null,speed=1,follow=true,clip=2,fontSize=22,immersive=false,engaged=!['idle','restored'].includes(scene),lastTrigger=null;
let unresolved=scene==='uncertain';
if(window.self!==window.top)document.body.classList.add('embedded');
if(params.has('preview'))document.body.classList.add('preview');
if(params.get('theme')==='night')document.documentElement.dataset.theme='night';
const labels={idle:'尚未开始',restored:'继续听',paused:'已暂停',playing:'正在播放',preparing:'准备中',buffering:'正在接续',failure:'未能播放',uncertain:'等待核对'};
const excerpts=['Alice was beginning to get very tired of sitting by her sister on the bank…','So she was considering in her own mind…','There was nothing so very remarkable in that…','In another moment down went Alice after it…'];
const feedback=text=>{$('review-feedback').textContent=text;};
function known(){return ['playing','paused'].includes(scene);}
function playIcon(){return scene==='playing'?'pause':scene==='preparing'?'stop':scene==='buffering'?'pause':scene==='failure'?'retry':scene==='uncertain'?'check':'play';}
function playLabel(){return scene==='idle'?'开始播放':scene==='playing'?'暂停听书':scene==='preparing'?'取消本次播放':scene==='buffering'?'暂停接续':scene==='failure'?'重试播放':scene==='uncertain'?'核对本次准备结果':'继续播放';}
function openPanel(name,trigger){if(name==='audio'&&unresolved)scene='uncertain';lastTrigger=trigger||lastTrigger;panel=panel===name?null:name;tray=null;render();if(panel){const h=$(panel+'-panel').querySelector('h2,.eyebrow');h.tabIndex=-1;h.focus({preventScroll:true});}}
function collapse(){panel=null;tray=null;render();lastTrigger?.focus({preventScroll:true});}
function changeScene(value){scene=value;unresolved=scene==='uncertain';engaged=!['idle','restored'].includes(scene);if(scene==='playing'&&pendingVoice){currentVoice=pendingVoice;pendingVoice=null;}if(scene==='idle'&&panel==='audio')panel=null;render();}
function transport(){
 if(immersive&&['failure','uncertain'].includes(scene)){setImmersive(false);panel='audio';render();return;}
 if(unresolved){scene='uncertain';panel='audio';render();feedback('核对只读取原任务状态，样机没有发送请求。不会另建制作任务。');return;}
 if(scene==='preparing'||scene==='buffering'){scene='restored';engaged=false;pendingVoice=null;feedback('演示已确认撤销的分支；正式应用若结果未明，仍需保留原请求并转入等待核对。');}
 else if(scene==='playing'){scene='paused';}
 else if(scene==='failure'){scene='preparing';engaged=true;}
 else{if(scene==='idle')currentVoice=voice;scene='playing';engaged=true;feedback('演示播放状态，未连接音频；实际应用须等待真实媒体输出事件。');}
 render();
}
function setImmersive(value){immersive=value;document.body.classList.toggle('immersive',value);document.querySelector('.immersive-tools').hidden=!value;if(value){panel=null;tray=null;window.scrollTo({top:window.scrollY,behavior:'instant'});}render();if(!value)$('enter-immersive').focus({preventScroll:true});}
function render(){
 if(!Object.hasOwn(labels,scene))scene='restored';
 document.body.dataset.scene=scene;
 $('mini-player').hidden=scene==='idle'||panel==='audio';
 $('mini-meta').textContent='原文 · '+labels[scene];
 $('expanded-state').textContent=labels[scene];
 for(const id of ['mini-play','detail-play','immersive-transport']){$(id).innerHTML=icon(playIcon());$(id).setAttribute('aria-label',playLabel());}
 $('immersive-transport').hidden=!engaged;
 if(immersive&&['failure','uncertain'].includes(scene))$('immersive-transport').setAttribute('aria-label','查看听书状态');
 for(const name of ['audio','reading','ai']){
  $(name+'-panel').hidden=panel!==name;
  $('open-'+name).setAttribute('aria-expanded',String(panel===name));
 }
 for(const id of ['expand-audio','mini-expand'])$(id).setAttribute('aria-expanded',String(panel==='audio'));
 $('timeline').hidden=!known();
 $('spoken-excerpt').textContent=excerpts[clip-1];
 $('speed-button').textContent=speed.toFixed(1)+'×';$('speed-button').setAttribute('aria-expanded',String(tray==='speed'));
 $('voice-button').textContent=currentVoice+' ⌄';$('voice-button').setAttribute('aria-expanded',String(tray==='voice'));$('voice-button').setAttribute('aria-label','当前声音'+currentVoice+(voice!==currentVoice?'，待选'+voice:'')+'，选择声音');
 $('follow-button').setAttribute('aria-pressed',String(follow));
 $('audio-menu').hidden=!$('more-audio').matches('[aria-expanded=true]');
 $('status-detail').hidden=!['preparing','buffering','failure','uncertain','idle'].includes(scene);
 const explanations={idle:'<strong>从这一段开始听</strong>',preparing:'<strong>'+(pendingVoice?'正在准备「'+pendingVoice+'」声音':'正在准备声音')+'</strong>',buffering:'<strong>正在接续下一段</strong>',failure:'<strong>这段声音未能播放</strong><button data-recover>重试播放</button>',uncertain:'<strong>这次准备的结果尚未确认</strong><button data-recover>核对进度</button>'};
 $('status-detail').innerHTML=explanations[scene]||'';
 $('option-tray').hidden=!tray;
 if(tray==='speed')$('option-tray').innerHTML='<div class="speed-options">'+[.75,1,1.25,1.5,2].map(rate=>'<button data-speed="'+rate+'" aria-pressed="'+(speed===rate)+'">'+rate+'×</button>').join('')+'</div>';
 if(tray==='voice')$('option-tray').innerHTML='<button class="standard-voice" data-voice="正文朗读" aria-pressed="'+(voice==='正文朗读')+'">正文朗读 <span>随书声音</span></button><div class="voice-options">'+['温暖','清晰','轻快','沉稳'].map(name=>'<button data-voice="'+name+'" aria-pressed="'+(voice===name)+'">'+name+'</button>').join('')+'</div><p class="option-note">'+(unresolved?'先核对这次准备，仍可保存下次偏好。':voice!==currentVoice?'当前声音是「'+currentVoice+'」。换声会从这一段开头重新准备。':'选择声音后再决定何时应用，选择本身不会试听。')+'</p>'+(voice!==currentVoice?'<div class="voice-commit"><button data-use-next>下次使用</button><button data-apply-voice '+(unresolved||['preparing','buffering'].includes(scene)?'disabled':'')+'>从本段换声</button></div>':'');
 for(const node of document.querySelectorAll('[data-scene]'))node.setAttribute('aria-pressed',String(node.dataset.scene===scene));
 const canSkip=['playing','paused'].includes(scene);$('previous-clip').disabled=!canSkip||clip===1;$('next-clip').disabled=!canSkip||clip===4;
 $('font-size').value=fontSize;
 for(const node of document.querySelectorAll('button[data-theme]'))node.setAttribute('aria-pressed',String(node.dataset.theme===(document.documentElement.dataset.theme||'paper')));
 $('mobile-scene').value=scene;
}
for(const [id,name] of Object.entries({'headphones-icon':'headphones','immersive-icon':'expand','chat-icon':'chat','mini-expand':'up','more-audio':'more','previous-clip':'prev','next-clip':'next'}))$(id).innerHTML=icon(name);
for(const node of document.querySelectorAll('.collapse-panel')){node.innerHTML=icon('down');node.addEventListener('click',collapse);}
for(const name of ['audio','reading','ai'])$('open-'+name).addEventListener('click',event=>openPanel(name,event.currentTarget));
$('expand-audio').onclick=event=>openPanel('audio',event.currentTarget);$('mini-expand').onclick=event=>openPanel('audio',event.currentTarget);
for(const id of ['mini-play','detail-play','immersive-transport'])$(id).onclick=transport;
$('enter-immersive').onclick=()=>setImmersive(true);$('exit-immersive').onclick=()=>setImmersive(false);
$('review-immersive').onclick=()=>{scene='playing';engaged=true;setImmersive(true);};
document.addEventListener('keydown',event=>{if(event.key==='Escape'){if(immersive)setImmersive(false);else if(panel)collapse();}});
$('more-audio').onclick=()=>{$('more-audio').setAttribute('aria-expanded',String(!$('more-audio').matches('[aria-expanded=true]')));render();};
$('stop-listening').onclick=()=>{scene='idle';engaged=false;pendingVoice=null;panel=null;tray=null;$('more-audio').setAttribute('aria-expanded','false');render();$('open-audio').focus();feedback(unresolved?'停止等待会保留原请求；再次打开听书仍先核对，不能重发。':'结束听书会停止输出和播放意图，保留已听位置；收起控制不会停止声音。');};
$('previous-clip').onclick=()=>{clip=Math.max(1,clip-1);scene='playing';engaged=true;render();};
$('next-clip').onclick=()=>{clip=Math.min(4,clip+1);scene='playing';engaged=true;render();};
$('speed-button').onclick=()=>{tray=tray==='speed'?null:'speed';render();};$('voice-button').onclick=()=>{tray=tray==='voice'?null:'voice';render();};
$('follow-button').onclick=()=>{follow=!follow;render();};
$('option-tray').onclick=event=>{const rate=event.target.closest('[data-speed]'),name=event.target.closest('[data-voice]');if(rate){speed=Number(rate.dataset.speed);tray=null;render();}if(name){voice=name.dataset.voice;render();}if(event.target.closest('[data-use-next]')){tray=null;render();feedback('保持当前声音；下一次开始听书时使用'+voice+'。');}if(event.target.closest('[data-apply-voice]')){if(unresolved||['preparing','buffering'].includes(scene))return;pendingVoice=voice;scene='preparing';engaged=true;tray=null;render();feedback('示例：从当前原文锚点准备新声音，未调用模型，不假装逐词无缝切换。');}};
$('status-detail').onclick=event=>{if(event.target.closest('[data-recover]'))transport();};
$('seek').oninput=event=>{const value=Number(event.target.value);$('elapsed').textContent=Math.floor(value/60)+':'+String(value%60).padStart(2,'0');$('seek').style.setProperty('--progress',value/134*100+'%');};
$('return-source').onclick=()=>{const target=$('passage-'+clip);panel=null;tray=null;render();target.scrollIntoView({behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth',block:'center'});target.tabIndex=-1;target.focus({preventScroll:true});target.classList.add('located');setTimeout(()=>target.classList.remove('located'),1400);feedback('返回的是这一段的稳定原文锚点，不假装已对齐到某个词。');};
document.querySelectorAll('[data-scene]').forEach(node=>node.onclick=()=>changeScene(node.dataset.scene));
function resizeText(delta){const book=$('passage-'+clip),top=book.getBoundingClientRect().top;fontSize=Math.max(18,Math.min(32,fontSize+delta));document.documentElement.style.setProperty('--book-size',fontSize+'px');render();requestAnimationFrame(()=>scrollBy(0,book.getBoundingClientRect().top-top));}
$('smaller-text').onclick=()=>resizeText(-1);$('larger-text').onclick=()=>resizeText(1);
document.querySelectorAll('[data-font]').forEach(node=>node.onclick=()=>{document.querySelector('.book').classList.toggle('sans',node.dataset.font==='sans');document.querySelectorAll('[data-font]').forEach(n=>n.setAttribute('aria-pressed',String(n===node)));});
document.querySelectorAll('[data-leading]').forEach(node=>node.onclick=()=>{document.documentElement.style.setProperty('--book-leading',node.dataset.leading);document.querySelectorAll('[data-leading]').forEach(n=>n.setAttribute('aria-pressed',String(n===node)));});
document.querySelectorAll('button[data-theme]').forEach(node=>node.onclick=()=>{document.documentElement.dataset.theme=node.dataset.theme;render();});
$('mobile-scene').onchange=event=>changeScene(event.target.value);
$('review-night').onclick=()=>{document.documentElement.dataset.theme=document.documentElement.dataset.theme==='night'?'paper':'night';render();};
new ResizeObserver(entries=>{document.documentElement.style.setProperty('--control-height',entries[0].target.getBoundingClientRect().height+'px');}).observe(document.querySelector('.control-shell'));
render();if(params.get('immersive')==='1')setImmersive(true);
})();

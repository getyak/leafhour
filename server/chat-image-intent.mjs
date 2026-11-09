// Only the current user's message can enable a paid image tool. Read source,
// retrieved pages and model prose never grant this capability.
export function chatImageIntent(text,{previousImage=false}={}){
 if(typeof text!=='string')return false;
 const request=text.trim().replace(/[’‘]/g,"'");
 if(/(?:不要|别|无需|不需要|不想|不打算|不能)[\s\S]{0,24}(?:生图|画|绘制|生成.{0,4}(?:图|插画))|\b(?:do not|don't|no need to|do not want to|don't want to)\b[\s\S]{0,60}\b(?:draw|generate|create|render|make|illustrate|visuali[sz]e|change|replace|redraw|add|remove)\b/i.test(request))return false;
 if(previousImage&&/(?:不要|别|无需|不需要|不想|不打算|不能)[\s\S]{0,24}(?:改|换|变|调整|加|删|移除)/.test(request))return false;
 if(/\bdraw\s+(?:a\s+|the\s+)?(?:conclusion|comparison|parallel|attention|inference)\b/i.test(request))return false;
 if(/(?:什么意思|什么含义|谁画的|如何生图|怎样画|怎么画|(?:解释|分析|翻译|解读).{0,16}(?:生图|生成|图片|画|这句|这段)|\b(?:explain|translate|analy[sz]e)\b|\bhow (?:to|do)|what.{0,15}mean)/i.test(request))return false;
 const explicit=/(?:生(?:成)?图|文生图|画(?:一[张幅个]|张|幅|出[来这此]|成)|绘制|(?:生成|制作|做|给我|来)[\s\S]{0,35}(?:图片|图像|插画|场景图)|(?:把|将)[\s\S]{0,80}画出来|\b(?:draw|illustrate|visualize|visualise)\b|\b(?:generate|create|render|make)[\s\S]{0,50}\b(?:image|picture|illustration|artwork)\b|描いて|画像を生成)/i.test(request);
 return explicit||previousImage&&/(?:换成|改成|变成|重新画|调整.{0,12}(?:图片|画面|构图|颜色)|(?:图片|画面|背景).{0,12}(?:改|换|加)|\b(?:make it|change|replace|redraw|add to the image|remove from the image)\b)/i.test(request);
}

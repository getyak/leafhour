export const commonTranslationTargets=Object.freeze({
 zh:'中文',en:'English',ja:'日本語',ko:'한국어',fr:'Français',de:'Deutsch',es:'Español'
});
const customPrefix='name:';
const languageName=/^\p{L}[\p{L}\p{M} .’'()-]{0,63}$/u;

export function translationTargetFromInput(value){
 const name=String(value??'').normalize('NFKC').trim().replace(/\s+/g,' ').toLowerCase();
 if(Object.hasOwn(commonTranslationTargets,name))return name;
 const common=Object.entries(commonTranslationTargets).find(([,label])=>label.toLowerCase()===name);
 if(common)return common[0];
 return languageName.test(name)?customPrefix+name:null;
}

export function customTranslationName(target){
 if(typeof target!=='string'||!target.startsWith(customPrefix))return null;
 const name=target.slice(customPrefix.length);
 return translationTargetFromInput(name)===target?name:null;
}

export function isTranslationTarget(target){
 return typeof target==='string'&&(Object.hasOwn(commonTranslationTargets,target)||!!customTranslationName(target));
}

export function translationTargetLabel(target){
 return Object.hasOwn(commonTranslationTargets,target)?commonTranslationTargets[target]:customTranslationName(target)||'';
}

export function targetMatchesSource(target,source){
 return !!target&&target===source?.toLowerCase().split('-')[0];
}

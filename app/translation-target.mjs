export const commonTranslationTargets=Object.freeze({
 zh:'中文',en:'English',ja:'日本語',ko:'한국어',fr:'Français',de:'Deutsch',es:'Español'
});
const englishTranslationTargets=Object.freeze({zh:'Chinese',en:'English',ja:'Japanese',ko:'Korean',fr:'French',de:'German',es:'Spanish'});
const customPrefix='name:';
const languageName=/^\p{L}[\p{L}\p{M} .’'()-]{0,63}$/u;

const normalizeName=value=>String(value??'').normalize('NFKC').trim().replace(/\s+/g,' ').toLowerCase();
const nativeTarget=name=>Object.hasOwn(commonTranslationTargets,name)?name:
 Object.keys(commonTranslationTargets).find(code=>commonTranslationTargets[code].toLowerCase()===name);

export function translationTargetFromInput(value){
 const name=normalizeName(value);
 const common=nativeTarget(name)||Object.keys(englishTranslationTargets).find(code=>englishTranslationTargets[code].toLowerCase()===name);
 return common||(languageName.test(name)?customPrefix+name:null);
}

export function customTranslationName(target){
 if(typeof target!=='string'||!target.startsWith(customPrefix))return null;
 const name=target.slice(customPrefix.length);
 return name===normalizeName(name)&&languageName.test(name)&&!nativeTarget(name)?name:null;
}

export function isTranslationTarget(target){
 return typeof target==='string'&&(Object.hasOwn(commonTranslationTargets,target)||!!customTranslationName(target));
}

export function translationTargetLabel(target,locale){
 const labels=locale==='en'?englishTranslationTargets:commonTranslationTargets;
 return Object.hasOwn(labels,target)?labels[target]:customTranslationName(target)||'';
}

export function targetMatchesSource(target,source){
 return !!target&&target===source?.toLowerCase().split('-')[0];
}

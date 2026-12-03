const slugs={en:'en','zh-Hans':'zh-hans','zh-Hant':'zh-hant',ja:'ja'};
const labels={en:{platforms:'Platforms',beta:'Join the beta',method:'How to read',agent:'Agent access',pricing:'Pricing',main:'Main navigation',close:'Close menu',open:'Open navigation menu',balance:'Points',appearance:'Appearance',language:'Language'},'zh-Hans':{platforms:'各端体验',beta:'加入内测',method:'阅读的方法',agent:'Agent 接入',pricing:'价格',main:'主导航',close:'关闭菜单',open:'打开导航菜单',balance:'阅读点',appearance:'页面外观',language:'切换界面语言'},'zh-Hant':{platforms:'各端體驗',beta:'加入內測',method:'閱讀的方法',agent:'Agent 接入',pricing:'價格',main:'主導覽',close:'關閉選單',open:'開啟導覽選單',balance:'閱讀點',appearance:'頁面外觀',language:'語言'},ja:{platforms:'対応プラットフォーム',beta:'ベータ版に参加',method:'読み方',agent:'Agent 接続',pricing:'料金',main:'メインナビゲーション',close:'閉じる',open:'ナビゲーションメニューを開く',balance:'ポイント',appearance:'外観',language:'表示言語'}};
export const publicNavigationCopy=locale=>labels[locale]||labels.en;
export function publicPageHref(page,locale='en'){
 if(!['mcp','pricing','beta'].includes(page))throw new TypeError('Unknown public destination');
 const slug=slugs[locale]||'en';return '/'+slug+'/'+page;
}
export const navigationGlobe='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><circle cx="12" cy="12" r="8"/><ellipse cx="12" cy="12" rx="3.5" ry="8"/><path d="M4 12h16"/></svg>';
export function publicNavigation({locale='en',methodHref='#how',current=null}={}){
 const c=publicNavigationCopy(locale);
 const platformHref=methodHref.replace(/#how$/,'#platforms');
 const platform=current==='beta'
  ?`<a class="home-nav" data-ui="nav.beta" href="${publicPageHref('beta',locale)}" aria-current="page">${c.beta}</a>`
  :`<a class="home-nav" href="${platformHref}">${c.platforms}</a>`;
 return `<nav class="home-navigation" data-ui-aria-label="nav.main" aria-label="${c.main}"><a class="home-nav" data-ui="nav.method" href="${methodHref}">${c.method}</a><a class="home-nav" data-ui="nav.agent" data-public-page="mcp" href="${publicPageHref('mcp',locale)}"${current==='mcp'?' aria-current="page"':''}>${c.agent}</a><a class="home-nav" data-ui="nav.pricing" data-public-page="pricing" href="${publicPageHref('pricing',locale)}"${current==='pricing'?' aria-current="page"':''}>${c.pricing}</a>${platform}</nav>`;
}
const documentCopy={
 en:{home:'Leafhour home',room:'My reading room',compact:'Library',search:'Search & commands'},
 'zh-Hans':{home:'Leafhour 首页',room:'我的书房',compact:'书房',search:'搜索与命令'},
 'zh-Hant':{home:'Leafhour 首頁',room:'我的書房',compact:'書房',search:'搜尋與指令'},
 ja:{home:'Leafhour ホーム',room:'自分の書斎',compact:'書斎',search:'検索とコマンド'},
};
// Authored support documents keep their own content; the local server and
// hosted build both render this header from the current public destinations.
export function publicDocumentHeader({locale='en',current=null,search=true}={}){
 const c=documentCopy[locale]||documentCopy.en,nav=publicNavigationCopy(locale),home=slugs[locale]&&locale!=='en'?'/'+slugs[locale]:'/';
 return `<header class="site-header public-document-header"><a class="brand" href="${home}" aria-label="${c.home}"><span class="brand-mark" aria-hidden="true"><svg viewBox="0 0 40 40" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 32V20A13 13 0 0 1 21 7h11v11a14 14 0 0 1-14 14H8Z"/><path d="M16 23h7v-9"/></svg></span><span class="brand-name" lang="en">Leafhour</span></a>${publicNavigation({locale,methodHref:home+'#how',current})}<a class="home-account" id="account-button" href="/library?ui=${locale}" aria-label="${c.room}"><span class="public-account-full">${c.room}</span><span class="public-account-compact" aria-hidden="true">${c.compact}</span><span aria-hidden="true">↗</span></a>${search?`<button class="public-search palette-entry" data-palette-open type="button" aria-label="${c.search}" title="${c.search}"><svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true"><circle cx="8.5" cy="8.5" r="5.5"/><path d="m13 13 4 4"/></svg></button>`:''}<button class="home-menu-trigger" id="home-menu-trigger" type="button" aria-haspopup="dialog" aria-controls="home-menu" aria-expanded="false" aria-label="${nav.open}">${navigationGlobe}</button></header>`;
}
export function publicNavigationMenu({locale='en',languages=''}){
 const settings={en:'Interface language settings','zh-Hans':'界面语言设置','zh-Hant':'介面語言設定',ja:'表示言語の設定'}[locale]||'Interface language settings';
 languages+='<a href="/library?settings=appearance" data-ui="ui.language.settings">'+settings+'</a>';
 const c=publicNavigationCopy(locale);
 return `<dialog autofocus id="home-menu" class="home-menu-sheet" aria-labelledby="home-menu-title"><button class="dialog-close" data-close="home-menu" type="button" aria-label="${c.close}">×</button><h2 id="home-menu-title" data-ui="nav.main">${c.main}</h2><nav class="home-menu-links" id="home-menu-links" aria-label="${c.main}"></nav><div class="home-menu-languages" id="home-menu-languages"><span class="home-languages" aria-label="${c.language}">${languages}</span></div></dialog>`;
}

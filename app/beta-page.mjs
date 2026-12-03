import {publicDocumentHeader,publicNavigationMenu} from './public-navigation.mjs';
import {homePublicStylesheet} from './home-public-document.mjs';
import {betaChannels,publicTestFlightUrl} from './beta-channel.mjs';

const slugs={en:'en','zh-Hans':'zh-hans','zh-Hant':'zh-hant',ja:'ja'};
const languageNames={en:'English','zh-Hans':'简体中文','zh-Hant':'繁體中文',ja:'日本語'};
const copy={
  "en": {
    "downloads": {
      "heading": "Get Leafhour",
      "mac": "Download for macOS",
      "macNote": "Apple silicon · macOS 14+",
      "ios": "Get it on the App Store",
      "iosNote": "iPhone and iPad · OS 17+",
      "web": "Open the Web app",
      "webNote": "No installation required",
      "preview": "TestFlight beta",
      "mcp": "Connect a reading agent",
      "local": "Run Leafhour locally",
      "more": "More options"
    },
    "title": "Downloads and connections",
    "description": "Read with Leafhour in your browser, on iPhone and iPad, or on your Mac. Find the App Store release, TestFlight, and more ways to connect.",
    "trial": "Read a sample",
    "expectTitle": "Before you begin",
    "expect": [
      [
        "Still taking shape",
        "Some interactions may change, and you may run into rough edges. Your specific feedback helps us decide what to fix."
      ],
      [
        "Reading stays free",
        "During beta, reading and AI features are free, with no usage quota or point deductions. We record usage to improve the service."
      ],
      [
        "Your own reading room",
        "Use the same Leafhour account on the web, iPhone, iPad and Mac. Books imported on a device stay there until you choose to upload them."
      ]
    ],
    "pricing": "See reading-points details",
    "feedbackTitle": "Tell us about\nyour reading.",
    "feedbackIntro": "Something getting in the way of reading? We would like to hear about it.",
    "emailAction": "Write us an email",
    "emailNote": "Feedback goes to our support email. No community account or public issue required.",
    "skip": "Skip to content",
    "privacyLink": "Privacy",
    "terms": "Terms",
    "appearance": "Appearance",
    "languages": "Page language",
    "home": "Back to Leafhour"
  },
  "zh-Hans": {
    "downloads": {
      "heading": "获取 Leafhour",
      "mac": "下载 macOS 版",
      "macNote": "Apple 芯片 · macOS 14 及以上",
      "ios": "前往 App Store",
      "iosNote": "iPhone 和 iPad · 系统 17 及以上",
      "web": "打开网页版",
      "webNote": "无需安装",
      "preview": "TestFlight 测试版",
      "mcp": "连接阅读 Agent",
      "local": "在本地运行",
      "more": "更多方式"
    },
    "title": "下载与接入",
    "description": "在浏览器、iPhone、iPad 或 Mac 上使用 Leafhour。查看 App Store 正式版、TestFlight 和更多接入方式。",
    "trial": "在 Web 试读",
    "expectTitle": "开始之前",
    "expect": [
      [
        "还在不断打磨",
        "部分交互会继续调整，也可能遇到不够顺手的地方。具体的使用反馈能帮助我们确定下一步。"
      ],
      [
        "阅读保持免费",
        "内测期间免费使用，不限制使用额度，也不扣阅读点。我们只统计用量，用于改进服务。"
      ],
      [
        "同一个私人书房",
        "网页、iPhone、iPad 和 Mac 可以使用同一个 Leafhour 账号。本机导入的书籍留在设备上，上传由你主动选择。"
      ]
    ],
    "pricing": "查看阅读点说明",
    "feedbackTitle": "读起来如何，\n想听听你的感受。",
    "feedbackIntro": "哪里读得不顺手，或有新的想法，都可以直接写信给我们。",
    "emailAction": "直接写邮件",
    "emailNote": "通过邮箱联系，无需加入社群，也不必公开提交问题。",
    "skip": "跳到正文",
    "privacyLink": "隐私说明",
    "terms": "服务条款",
    "appearance": "页面外观",
    "languages": "页面语言",
    "home": "回到 Leafhour"
  },
  "zh-Hant": {
    "downloads": {
      "heading": "取得 Leafhour",
      "mac": "下載 macOS 版",
      "macNote": "Apple 晶片 · macOS 14 以上",
      "ios": "前往 App Store",
      "iosNote": "iPhone 和 iPad · 系統 17 以上",
      "web": "開啟網頁版",
      "webNote": "無須安裝",
      "preview": "TestFlight 測試版",
      "mcp": "連接閱讀 Agent",
      "local": "在本機執行",
      "more": "更多方式"
    },
    "title": "下載與連接",
    "description": "在瀏覽器、iPhone、iPad 或 Mac 上使用 Leafhour。查看 App Store 正式版、TestFlight 和更多連接方式。",
    "trial": "在 Web 試讀",
    "expectTitle": "開始之前",
    "expect": [
      [
        "還在持續打磨",
        "部分互動會繼續調整，也可能遇到不夠順手的地方。具體的使用回饋能幫助我們決定下一步。"
      ],
      [
        "閱讀保持免費",
        "內測期間免費使用，不限制使用額度，也不扣閱讀點。我們只統計用量，用於改善服務。"
      ],
      [
        "同一個私人書房",
        "網頁、iPhone、iPad 和 Mac 可以使用同一個 Leafhour 帳號。本機匯入的書籍留在裝置上，是否上傳由你決定。"
      ]
    ],
    "pricing": "查看閱讀點說明",
    "feedbackTitle": "讀起來如何，\n想聽聽你的感受。",
    "feedbackIntro": "哪裡讀得不順手，或有新的想法，都可以直接寫信給我們。",
    "emailAction": "直接寫郵件",
    "emailNote": "透過信箱聯絡，無需加入社群，也不必公開提交問題。",
    "skip": "跳到正文",
    "privacyLink": "隱私說明",
    "terms": "服務條款",
    "appearance": "頁面外觀",
    "languages": "頁面語言",
    "home": "回到 Leafhour"
  },
  "ja": {
    "downloads": {
      "heading": "Leafhourを入手",
      "mac": "macOS版をダウンロード",
      "macNote": "Appleシリコン · macOS 14以降",
      "ios": "App Storeで入手",
      "iosNote": "iPhoneとiPad · OS 17以降",
      "web": "Web版を開く",
      "webNote": "インストール不要",
      "preview": "TestFlightベータ版",
      "mcp": "読書エージェントを接続",
      "local": "ローカルで実行",
      "more": "その他の方法"
    },
    "title": "ダウンロードと接続",
    "description": "ブラウザ、iPhone、iPad、MacでLeafhourを。App Store版、TestFlight、その他の利用方法をご案内します。",
    "trial": "Webで試し読み",
    "expectTitle": "始める前に",
    "expect": [
      [
        "改善を続けています",
        "操作が変わったり、使いづらい点が見つかったりすることがあります。具体的なご感想が改善の手がかりになります。"
      ],
      [
        "読書は無料です",
        "ベータ期間中はAI機能も無料で、利用枠による制限やポイント消費はありません。改善のために利用量のみを記録します。"
      ],
      [
        "同じ自分の書斎",
        "Web、iPhone、iPad、Macで同じLeafhourアカウントを使えます。端末に取り込んだ本は、自分でアップロードするまで端末に残ります。"
      ]
    ],
    "pricing": "ポイントについて",
    "feedbackTitle": "読んでみて、\nいかがでしたか。",
    "feedbackIntro": "読みにくかったところや、あったらうれしいこと。メールでお聞かせください。",
    "emailAction": "メールを書く",
    "emailNote": "メールで直接ご連絡ください。コミュニティへの参加や公開投稿は不要です。",
    "skip": "本文へスキップ",
    "privacyLink": "プライバシー",
    "terms": "利用規約",
    "appearance": "外観",
    "languages": "表示言語",
    "home": "Leafhourに戻る"
  }
};
export const betaCopy=locale=>copy[locale]||copy.en;
const escape=value=>String(value).replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));

function downloadSection({c,slug,install,sampleUrl,roomUrl}){
 const d=c.downloads;
 const platforms=[
  {id:'macos',name:'macOS',href:betaChannels.macDownloadUrl,label:d.mac,note:d.macNote,arrow:'↓'},
  {id:'ios',name:'iOS / iPadOS',href:betaChannels.appStoreUrl,label:d.ios,note:d.iosNote,arrow:'↗'},
  {id:'web',name:'Web',href:roomUrl,label:d.web,note:d.webNote,arrow:'↗'}
 ];
 return `<section class="beta-downloads" id="downloads" tabindex="-1" aria-labelledby="beta-downloads-title">
  <img class="beta-download-mark" src="/brand-assets/leafhour-mark.svg" width="48" height="48" alt="">
  <h1 id="beta-downloads-title">${escape(d.heading)}</h1>
  <div class="beta-download-platforms" data-download-platforms>${platforms.map(({id,name,href,label,note,arrow})=>`<article class="beta-download-option" id="${id}"${id==='macos'?' data-featured':''}>
   <span class="beta-platform-icon" aria-hidden="true"><span></span></span>
   <div class="beta-platform-description"><h2 lang="en">${escape(name)}</h2><p id="${id}-requirements">${escape(note)}</p></div>
   <a class="beta-platform-action" href="${escape(href)}" aria-describedby="${id}-requirements">${escape(label)}<span aria-hidden="true">${arrow}</span></a>
  </article>`).join('')}</div>
  <details class="beta-download-extra"><summary>${escape(d.more)}</summary><div class="beta-download-extras"><a class="beta-small-link" href="${escape(sampleUrl)}">${escape(c.trial)}</a>${install?`<a class="beta-small-link" data-beta-install href="${escape(install)}" rel="noopener noreferrer">${escape(d.preview)}</a>`:''}<a class="beta-small-link" href="/${slug}/mcp">${escape(d.mcp)}</a><a class="beta-small-link" href="${escape(betaChannels.localSetupUrl)}">${escape(d.local)}</a></div></details>
 </section>`;
}

export function betaPage({locale='en',testflightUrl=betaChannels.testflightUrl}={}){
 if(!Object.hasOwn(slugs,locale))locale='en';
 const c=betaCopy(locale),slug=slugs[locale],canonical=`https://leafhour.com/${slug}/beta`,install=publicTestFlightUrl(testflightUrl);
 const languages=Object.entries(slugs).map(([lang,s])=>`<a href="/${s}/beta" lang="${lang}" hreflang="${lang}"${lang===locale?' aria-current="true"':''}>${languageNames[lang]}</a>`).join('');
 const schema=JSON.stringify({'@context':'https://schema.org','@type':'WebPage','@id':canonical+'#page',url:canonical,name:c.title+' · Leafhour',description:c.description,inLanguage:locale,isPartOf:{'@id':'https://leafhour.com/#website'}}).replaceAll('<','\\u003c');
 const sampleUrl=`/read?book=gutenberg-alice&ui=${locale}`;
 const roomUrl=`/library?ui=${locale}`;
 return `<!doctype html><html lang="${locale}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><title>${c.title} · Leafhour</title><meta name="description" content="${escape(c.description)}"><link rel="canonical" href="${canonical}">${Object.entries(slugs).map(([lang,s])=>`<link rel="alternate" hreflang="${lang}" href="https://leafhour.com/${s}/beta">`).join('')}<link rel="alternate" hreflang="x-default" href="https://leafhour.com/en/beta"><meta property="og:type" content="website"><meta property="og:title" content="${c.title} · Leafhour"><meta property="og:description" content="${escape(c.description)}"><meta property="og:url" content="${canonical}"><meta property="og:image" content="https://leafhour.com/brand-assets/leafhour-social.png"><meta name="twitter:card" content="summary_large_image"><script type="application/ld+json">${schema}</script><link rel="icon" href="/brand-assets/leafhour-mark.svg" type="image/svg+xml"><link rel="preload" href="/fonts/newsreader/newsreader-home.woff2" as="font" type="font/woff2" crossorigin><link rel="stylesheet" href="${homePublicStylesheet}"><link rel="stylesheet" href="/beta.css?v=4850147116b6"><script type="module" src="/home-public.mjs?v=e5cb4a0be563"></script></head>
<body class="beta-page"><a class="skip" href="#main">${c.skip}</a>${publicDocumentHeader({locale,current:'beta',search:false})}
<main id="main" tabindex="-1">
 ${downloadSection({c,slug,install,sampleUrl,roomUrl})}
 <section class="beta-expect" aria-labelledby="beta-expect-title"><h2 id="beta-expect-title">${c.expectTitle}</h2><div>${c.expect.map(([title,body])=>`<article><h3>${escape(title)}</h3><p>${escape(body)}</p></article>`).join('')}<a class="beta-small-link" href="/${slug}/pricing">${c.pricing}<span aria-hidden="true">↗</span></a></div></section>
 <section class="beta-feedback" id="feedback" aria-labelledby="beta-feedback-title"><div class="beta-feedback-intro"><h2 id="beta-feedback-title">${c.feedbackTitle.split('\n').map(escape).join('<br>')}</h2><p>${c.feedbackIntro}</p></div><div class="beta-feedback-contact"><a class="beta-email" href="mailto:${betaChannels.supportEmail}?subject=Leafhour%20beta%20feedback">${betaChannels.supportEmail}<span aria-hidden="true">↗</span></a><p class="beta-note">${c.emailNote}</p></div></section>
</main><footer class="site-footer beta-footer"><div><a class="brand" href="/${slug}" aria-label="${c.home}"><span class="brand-name" lang="en">Leafhour</span></a><p>© 2026 Leafhour</p></div><div class="beta-footer-links"><a href="/${slug}/privacy">${c.privacyLink}</a><a href="/${slug}/terms">${c.terms}</a><a href="mailto:${betaChannels.supportEmail}">${c.emailAction}</a><span class="beta-theme"><span>${c.appearance}</span><button id="site-theme" class="site-theme" type="button" aria-label="${c.appearance}">◐</button></span></div><nav class="beta-languages" aria-label="${c.languages}">${languages}</nav></footer>${publicNavigationMenu({locale,languages})}</body></html>`;
}

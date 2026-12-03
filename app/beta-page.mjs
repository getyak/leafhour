import {publicDocumentHeader,publicNavigationMenu} from './public-navigation.mjs';
import {homePublicStylesheet} from './home-public-document.mjs';
import {betaChannels,publicTestFlightUrl} from './beta-channel.mjs';

const slugs={en:'en','zh-Hans':'zh-hans','zh-Hant':'zh-hant',ja:'ja'};
const languageNames={en:'English','zh-Hans':'简体中文','zh-Hant':'繁體中文',ja:'日本語'};
const copy={
  "en": {
    "downloads": {
      "title": "Get Leafhour",
      "web": {
        "body": "Open your reading room or try a classic in your browser.",
        "detail": "No installation required",
        "action": "Open the Web app"
      },
      "ios": {
        "body": "Take your books with you and read or listen offline.",
        "detail": "iOS 17 or iPadOS 17 and later",
        "action": "Get it on the App Store",
        "preview": "Try the TestFlight beta",
        "region": "App Store availability varies by region."
      },
      "macos": {
        "body": "Read on your Mac and listen with macOS system voices.",
        "detail": "macOS 14 and later · Build from source",
        "action": "View Mac build instructions"
      },
      "connections": "More ways to connect",
      "mcp": {
        "title": "Connect a reading agent",
        "body": "Connect via MCP and authorize access to a book.",
        "action": "View MCP setup"
      },
      "local": {
        "title": "Run your own Leafhour",
        "body": "Run the Web app and reading service on your own machine.",
        "action": "View local setup"
      }
    },
    "title": "Downloads and connections",
    "description": "Read with Leafhour in your browser, on iPhone and iPad, or on your Mac. Find the App Store release, TestFlight, and more ways to connect.",
    "heading": "Make room for\nyour next book.",
    "intro": "Bring a book you want to spend time with. Read, listen or ask about a passage on the device you use to read.",
    "iosCaption": "Actual iPhone reading interface · public-domain sample",
    "webTitle": "Start with a few pages.",
    "webBody": "Open a sample in your browser. Compare the original and translation, then continue into your own reading room when you are ready.",
    "trial": "Read a sample",
    "room": "Open my reading room",
    "webNote": "No account needed for sample reading.",
    "webCaption": "Actual Web reader · public-domain sample",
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
      "title": "获取 Leafhour",
      "web": {
        "body": "在浏览器打开书房，或试读公版经典。",
        "detail": "无需安装",
        "action": "打开网页版"
      },
      "ios": {
        "body": "出门时带上书，离线也能阅读和听书。",
        "detail": "需要 iOS 17 或 iPadOS 17 及以上版本",
        "action": "前往 App Store",
        "preview": "通过 TestFlight 试用测试版",
        "region": "App Store 上架情况因地区而异。"
      },
      "macos": {
        "body": "在 Mac 上读书，也可以用系统语音听原文。",
        "detail": "需要 macOS 14 及以上版本 · 从源码构建",
        "action": "查看 Mac 构建说明"
      },
      "connections": "更多接入方式",
      "mcp": {
        "title": "连接阅读 Agent",
        "body": "通过 MCP 接入，按书授权访问。",
        "action": "查看 MCP 接入指南"
      },
      "local": {
        "title": "自己运行 Leafhour",
        "body": "在自己的机器上部署网页和阅读服务。",
        "action": "查看本地运行指南"
      }
    },
    "title": "下载与接入",
    "description": "在浏览器、iPhone、iPad 或 Mac 上使用 Leafhour。查看 App Store 正式版、TestFlight 和更多接入方式。",
    "heading": "下一本书，\n一起慢慢读。",
    "intro": "带一本想读的书来。在顺手的设备上读几页、听一段，遇到难句还可以接着问。",
    "iosCaption": "iPhone 真实阅读界面 · 公版样书",
    "webTitle": "先读几页，再决定。",
    "webBody": "打开浏览器就能试读。在原文与译文间对照，准备好后，再把自己的书放进书房。",
    "trial": "在 Web 试读",
    "room": "打开我的书房",
    "webNote": "公版样书无需注册，可以直接开始。",
    "webCaption": "Web 真实阅读界面 · 公版样书",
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
      "title": "取得 Leafhour",
      "web": {
        "body": "在瀏覽器開啟書房，或試讀公版經典。",
        "detail": "無須安裝",
        "action": "開啟網頁版"
      },
      "ios": {
        "body": "出門時帶上書，離線也能閱讀和聽書。",
        "detail": "需要 iOS 17 或 iPadOS 17 以上版本",
        "action": "前往 App Store",
        "preview": "透過 TestFlight 試用測試版",
        "region": "App Store 上架情況因地區而異。"
      },
      "macos": {
        "body": "在 Mac 上讀書，也可以用系統語音聽原文。",
        "detail": "需要 macOS 14 以上版本 · 從原始碼建置",
        "action": "查看 Mac 建置說明"
      },
      "connections": "更多連接方式",
      "mcp": {
        "title": "連接閱讀 Agent",
        "body": "透過 MCP 連接，依書籍授權存取。",
        "action": "查看 MCP 連接指南"
      },
      "local": {
        "title": "自行執行 Leafhour",
        "body": "在自己的機器上部署網頁和閱讀服務。",
        "action": "查看本機執行指南"
      }
    },
    "title": "下載與連接",
    "description": "在瀏覽器、iPhone、iPad 或 Mac 上使用 Leafhour。查看 App Store 正式版、TestFlight 和更多連接方式。",
    "heading": "下一本書，\n一起慢慢讀。",
    "intro": "帶一本想讀的書來。在順手的裝置上讀幾頁、聽一段，遇到難句還可以接著問。",
    "iosCaption": "iPhone 真實閱讀介面 · 公版範例書",
    "webTitle": "先讀幾頁，再決定。",
    "webBody": "打開瀏覽器就能試讀。在原文與譯文間對照，準備好後，再把自己的書放進書房。",
    "trial": "在 Web 試讀",
    "room": "打開我的書房",
    "webNote": "公版範例書無需註冊，可以直接開始。",
    "webCaption": "Web 真實閱讀介面 · 公版範例書",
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
      "title": "Leafhourを入手",
      "web": {
        "body": "ブラウザで自分の書斎を開くか、サンプルの名作を試し読みできます。",
        "detail": "インストール不要",
        "action": "Web版を開く"
      },
      "ios": {
        "body": "本を持ち歩いて、オフラインでも読んだり聴いたりできます。",
        "detail": "iOS 17またはiPadOS 17以降",
        "action": "App Storeで入手",
        "preview": "TestFlightでベータ版を試す",
        "region": "App Storeでの提供状況は地域によって異なります。"
      },
      "macos": {
        "body": "Macで本を読み、システム音声で原文を聴けます。",
        "detail": "macOS 14以降 · ソースからビルド",
        "action": "Mac版のビルド手順を見る"
      },
      "connections": "その他の利用方法",
      "mcp": {
        "title": "読書エージェントを接続",
        "body": "MCP経由で接続し、本ごとにアクセスを許可できます。",
        "action": "MCPの設定を見る"
      },
      "local": {
        "title": "Leafhourを自分で運用",
        "body": "Webアプリと読書サービスを自分のマシンで実行します。",
        "action": "ローカル実行の手順を見る"
      }
    },
    "title": "ダウンロードと接続",
    "description": "ブラウザ、iPhone、iPad、MacでLeafhourを。App Store版、TestFlight、その他の利用方法をご案内します。",
    "heading": "次の一冊を、\n一緒にゆっくり。",
    "intro": "読みたい本を一冊持って、使い慣れた端末で読んでみてください。耳で聴いたり、気になる一節について質問したりできます。",
    "iosCaption": "実際のiPhone画面 · パブリックドメインのサンプル",
    "webTitle": "まずは数ページから。",
    "webBody": "ブラウザでサンプルを開き、原文と訳文を見比べてください。準備ができたら、自分の本を書斎へ。",
    "trial": "Webで試し読み",
    "room": "自分の書斎を開く",
    "webNote": "サンプルの試し読みには登録不要です。",
    "webCaption": "実際のWeb画面 · パブリックドメインのサンプル",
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
  {id:'browser',name:'Web',copy:d.web,href:roomUrl,secondary:`<a class="beta-small-link" href="${escape(sampleUrl)}">${escape(c.trial)}<span aria-hidden="true">↗</span></a>`},
  {id:'ios',name:'iPhone & iPad',copy:d.ios,href:betaChannels.appStoreUrl,secondary:install?`<a class="beta-small-link" data-beta-install href="${escape(install)}" rel="noopener noreferrer">${escape(d.ios.preview)}<span aria-hidden="true">↗</span></a>`:'',note:d.ios.region},
  {id:'macos',name:'macOS',copy:d.macos,href:betaChannels.macBuildUrl}
 ];
 const connections=[{copy:d.mcp,href:`/${slug}/mcp`},{copy:d.local,href:betaChannels.localSetupUrl}];
 return `<section class="beta-downloads" id="downloads" tabindex="-1" aria-labelledby="beta-downloads-title">
  <h2 id="beta-downloads-title">${escape(d.title)}</h2>
  <ul class="beta-platforms" role="list">${platforms.map(({id,name,copy,href,secondary='',note=''})=>`<li class="beta-platform" id="${id}">
   <div class="beta-platform-top"><h3>${escape(name)}</h3><span class="beta-device beta-device-${id}" aria-hidden="true"><span></span></span></div>
   <p class="beta-platform-body">${escape(copy.body)}</p>
   <p class="beta-platform-detail">${escape(copy.detail)}</p>
   <div class="beta-platform-actions"><a class="beta-platform-action" href="${escape(href)}">${escape(copy.action)}<span aria-hidden="true">↗</span></a>
   ${secondary}${note?`<p class="beta-platform-note">${escape(note)}</p>`:''}</div>
  </li>`).join('')}</ul>
  <div class="beta-connections"><h3>${escape(d.connections)}</h3><ul role="list">${connections.map(({copy,href})=>`<li><div><h4>${escape(copy.title)}</h4><p>${escape(copy.body)}</p></div><a class="beta-small-link" href="${escape(href)}">${escape(copy.action)}<span aria-hidden="true">↗</span></a></li>`).join('')}</ul></div>
 </section>`;
}

export function betaPage({locale='en',testflightUrl=betaChannels.testflightUrl}={}){
 if(!Object.hasOwn(slugs,locale))locale='en';
 const c=betaCopy(locale),slug=slugs[locale],canonical=`https://leafhour.com/${slug}/beta`,install=publicTestFlightUrl(testflightUrl);
 const languages=Object.entries(slugs).map(([lang,s])=>`<a href="/${s}/beta" lang="${lang}" hreflang="${lang}"${lang===locale?' aria-current="true"':''}>${languageNames[lang]}</a>`).join('');
 const schema=JSON.stringify({'@context':'https://schema.org','@type':'WebPage','@id':canonical+'#page',url:canonical,name:c.title+' · Leafhour',description:c.description,inLanguage:locale,isPartOf:{'@id':'https://leafhour.com/#website'}}).replaceAll('<','\\u003c');
 const sampleUrl=`/read?book=gutenberg-alice&ui=${locale}`;
 const roomUrl=`/library?ui=${locale}`;
 return `<!doctype html><html lang="${locale}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><title>${c.title} · Leafhour</title><meta name="description" content="${escape(c.description)}"><link rel="canonical" href="${canonical}">${Object.entries(slugs).map(([lang,s])=>`<link rel="alternate" hreflang="${lang}" href="https://leafhour.com/${s}/beta">`).join('')}<link rel="alternate" hreflang="x-default" href="https://leafhour.com/en/beta"><meta property="og:type" content="website"><meta property="og:title" content="${c.title} · Leafhour"><meta property="og:description" content="${escape(c.description)}"><meta property="og:url" content="${canonical}"><meta property="og:image" content="https://leafhour.com/brand-assets/leafhour-social.png"><meta name="twitter:card" content="summary_large_image"><script type="application/ld+json">${schema}</script><link rel="icon" href="/brand-assets/leafhour-mark.svg" type="image/svg+xml"><link rel="preload" href="/fonts/newsreader/newsreader-home.woff2" as="font" type="font/woff2" crossorigin><link rel="stylesheet" href="${homePublicStylesheet}"><link rel="stylesheet" href="/beta.css?v=c77afd7ee053"><script type="module" src="/home-public.mjs"></script></head>
<body class="beta-page"><a class="skip" href="#main">${c.skip}</a>${publicDocumentHeader({locale,current:'beta',search:false})}
<main id="main" tabindex="-1">
 <section class="beta-hero" aria-labelledby="beta-title"><div class="beta-intro"><h1 id="beta-title">${c.heading.split('\n').map(escape).join('<br>')}</h1><p class="beta-lede">${c.intro}</p>
 <div class="beta-actions"><a class="primary" href="#downloads">${c.downloads.title}<span aria-hidden="true">↓</span></a><a class="beta-secondary" href="${escape(sampleUrl)}">${c.trial}<span aria-hidden="true">↗</span></a></div></div>
 <figure class="beta-phone"><div class="beta-phone-paper" aria-hidden="true"></div><img src="/brand-assets/product/ios-reading.webp" width="480" height="1044" fetchpriority="high" alt="${escape(c.iosCaption)}"><figcaption>${c.iosCaption}</figcaption></figure></section>
 ${downloadSection({c,slug,install,sampleUrl,roomUrl})}
 <section class="beta-web" id="web" aria-labelledby="beta-web-title"><figure><img src="/brand-assets/product/web-reader-640.webp" width="640" height="407" loading="lazy" alt="${escape(c.webCaption)}"><figcaption>${c.webCaption}</figcaption></figure><div><p class="beta-page-label">Web</p><h2 id="beta-web-title">${c.webTitle}</h2><p>${c.webBody}</p><div class="beta-actions"><a class="primary" href="${escape(sampleUrl)}">${c.trial}<span aria-hidden="true">↗</span></a><a class="beta-secondary" href="${escape(roomUrl)}">${c.room}</a></div><p class="beta-note">${c.webNote}</p></div></section>
 <section class="beta-expect" aria-labelledby="beta-expect-title"><h2 id="beta-expect-title">${c.expectTitle}</h2><div>${c.expect.map(([title,body])=>`<article><h3>${escape(title)}</h3><p>${escape(body)}</p></article>`).join('')}<a class="beta-small-link" href="/${slug}/pricing">${c.pricing}<span aria-hidden="true">↗</span></a></div></section>
 <section class="beta-feedback" id="feedback" aria-labelledby="beta-feedback-title"><div class="beta-feedback-intro"><h2 id="beta-feedback-title">${c.feedbackTitle.split('\n').map(escape).join('<br>')}</h2><p>${c.feedbackIntro}</p></div><div class="beta-feedback-contact"><a class="beta-email" href="mailto:${betaChannels.supportEmail}?subject=Leafhour%20beta%20feedback">${betaChannels.supportEmail}<span aria-hidden="true">↗</span></a><p class="beta-note">${c.emailNote}</p></div></section>
</main><footer class="site-footer beta-footer"><div><a class="brand" href="/${slug}" aria-label="${c.home}"><span class="brand-name" lang="en">Leafhour</span></a><p>© 2026 Leafhour</p></div><div class="beta-footer-links"><a href="/${slug}/privacy">${c.privacyLink}</a><a href="/${slug}/terms">${c.terms}</a><a href="mailto:${betaChannels.supportEmail}">${c.emailAction}</a><span class="beta-theme"><span>${c.appearance}</span><button id="site-theme" class="site-theme" type="button" aria-label="${c.appearance}">◐</button></span></div><nav class="beta-languages" aria-label="${c.languages}">${languages}</nav></footer>${publicNavigationMenu({locale,languages})}</body></html>`;
}

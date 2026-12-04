const product = '../../../app/brand-assets/product/';
const art = '../../../app/book-covers/alice-640.webp';
const mark = '../../../app/brand-assets/leafhour-mark.svg';

export const formats = {
  launch: [1600, 1000, '发布主图', 'Launch hero'],
  link: [1200, 630, '横版分享卡', 'Link card'],
  feed: [1080, 1350, '社媒图文', 'Social feed'],
  story: [1080, 1920, '竖屏动态', 'Social story'],
  web: [1440, 900, 'Web 产品图', 'Web'],
  iphone: [1320, 2868, 'iPhone 商店图', 'iPhone'],
  ipad: [2064, 2752, 'iPad 商店图', 'iPad'],
  mac: [2880, 1800, 'Mac 产品图', 'Mac'],
  source: [1200, 630, '开源分享卡', 'Open source card'],
};

const translations = {
  zh: {
    small: '开源阅读书房',
    headline: ['把一本书', '读进去。'],
    desc: '对照原文与译文，读到难处就追问。',
    launchFoot: 'Web · iPhone · iPad · Mac',
    book: '《爱丽丝梦游仙境》',
    feed: {headline:['读到哪里，','就从哪里追问。'],desc:'带上想读的书。遇到难句，先对照译文，再带着原句问 AI。'},
    story: {headline:['今天，','再读几页。'],desc:'随手翻开一本书，也可以从这一段开始听。'},
    web: {headline:['打开浏览器，','翻到第一页。'],desc:'英文原文和中文译文并排读。公版书可直接试读。', foot:'在 leafhour.com 试读'},
    iphone: {headline:['放下屏幕，','接着听。'],desc:'从当前段落开始听，沿着原文读下去。',foot:'iPhone'},
    ipad: {headline:['留一整页，','给正在读的书。'],desc:'在 iPad 上排好版面，专心读接下来的一章。',foot:'iPad'},
    mac: {headline:['给书留一个','专注的窗口。'],desc:'正文居中，目录、搜索和字号就在手边。',foot:'macOS · Apple 芯片'},
    source: {headline:['自己的书房，','自己搭起来。'],desc:'AGPL-3.0 开源。Web、移动端、Mac 和服务端源码都在同一个仓库。支持本地运行与自托管。',foot:'github.com/getyak/leafhour'},
  },
  en: {
    small: 'An open-source reading room',
    headline: ['Stay with', 'a book.'],
    desc: 'Read the original beside its translation. Ask a question when a passage stops you.',
    launchFoot: 'Web · iPhone · iPad · Mac',
    book: 'Alice’s Adventures in Wonderland',
    feed: {headline:['A good page','raises questions.'],desc:'Bring your own books. Compare translations and ask AI about the passage in front of you.'},
    story: {headline:['A few more','pages today.'],desc:'Open a book or listen from the passage you were reading.'},
    web: {headline:['Open a tab.','Turn a page.'],desc:'Read the English original beside its Chinese translation. Try a classic in your browser.',foot:'Read at leafhour.com'},
    iphone: {headline:['Take the next','page with you.'],desc:'Listen from the passage you’ve reached and follow the original text.',foot:'iPhone'},
    ipad: {headline:['A little more','room to read.'],desc:'Make the page comfortable on iPad and settle into the next chapter.',foot:'iPad'},
    mac: {headline:['A home for','your book.'],desc:'A native reader with contents, search and type controls close at hand.',foot:'macOS · Apple silicon'},
    source: {headline:['Self-host','your library.'],desc:'AGPL-3.0. Explore the Web, mobile, desktop and server source in one repo. Run locally or self-host.',foot:'github.com/getyak/leafhour'},
  },
};

const screens = {
  web: [product + 'web-translation.webp','English and Chinese side by side in the Leafhour Web reader'],
  phone: ['captures/iphone.webp','The Leafhour iPhone reader with listening controls'],
  ipad: ['captures/ipad.webp','Alice’s Adventures in Wonderland in the native Leafhour iPad reader'],
  mac: [product + 'reading-room-900.webp','Alice’s Adventures in Wonderland in the native Leafhour Mac reader'],
};

function device(kind) {
  const [url, alt] = screens[kind];
  const bar = kind === 'web' ? '<div class="browser" aria-hidden="true"><i></i><i></i><i></i><span>leafhour.com</span></div>' : '';
  return `<figure class="device ${kind}">${bar}<img src="${url}" alt="${alt}"></figure>`;
}

function stage(format) {
  const hero = '<div class="artwork"></div>';
  const stages = {
    launch: hero + device('mac') + device('ipad') + device('phone'),
    link: hero + device('web') + device('phone'),
    feed: hero + device('web') + device('phone'),
    story: hero + device('phone'),
    web: hero + device('web'),
    iphone: hero + device('phone'),
    ipad: hero + device('ipad'),
    mac: hero + device('mac'),
    source: hero + '<div class="bookplate"><img src="' + mark + '" alt=""><span>AGPL-3.0</span><small>getyak / leafhour</small></div>',
  };
  return stages[format];
}

if (typeof document !== 'undefined') {
  const params = new URLSearchParams(location.search);
  const format = params.get('format');
  const language = params.get('lang') === 'en' ? 'en' : 'zh';
  const content = document.querySelector('#content');

  if (Object.hasOwn(formats, format)) {
    const copy = translations[language];
    const words = copy[format] ?? copy;
    const brand = (({web:'Web',iphone:'iPhone',ipad:'iPad',mac:'macOS'})[format] ?? '');
    const store = format === 'iphone' || format === 'ipad';
    const footer = store ? copy.book : words.foot ?? copy.launchFoot;
    document.documentElement.lang = language === 'en' ? 'en' : 'zh-Hans';
    document.body.className = 'render';
    content.innerHTML = `
      <article class="poster ${format} ${language}" style="--art:url('${art}')">
        <div class="texture" aria-hidden="true"></div>
        <header><div class="brand"><img src="${mark}" alt="">Leafhour</div>${brand ? `<span>${brand}</span>` : ''}</header>
        <div class="copy">
          ${['launch','link','source'].includes(format) ? `<p class="eyebrow">${copy.small}</p>` : ''}
          <h1>${words.headline.map(line => `<span>${line}</span>`).join('')}</h1>
          <p class="desc">${words.desc}</p>
        </div>
        <div class="stage">${stage(format)}</div>
        <footer><span>${footer}</span><span>${store || footer.includes('leafhour.com') || format === 'source' ? '' : 'leafhour.com'}</span></footer>
      </article>`;
  } else {
    document.body.className = 'gallery';
    content.innerHTML = `<header><div class="brand"><img src="${mark}" alt="">Leafhour</div><h1>推广素材 / Promotion kit</h1><p>《爱丽丝梦游仙境》 · Alice’s Adventures in Wonderland</p></header>
      <section>${Object.entries(formats).map(([key, [w,h,zh,en]]) => `
        <article><h2>${zh} <span>${en}　${w} × ${h}</span></h2>
        <div class="variants">${['zh','en'].map(lang => `
          <a href="exports/${key}-${lang}.jpg" aria-label="${en}: ${lang === 'zh' ? '简体中文' : 'English'}"><img src="exports/${key}-${lang}.jpg" alt="${en}, ${lang === 'zh' ? '简体中文' : 'English'}" loading="lazy"></a>`).join('')}</div></article>`).join('')}</section>`;
  }
}

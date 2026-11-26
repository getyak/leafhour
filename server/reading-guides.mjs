import {HtmlRenderer, Parser} from 'commonmark';
import {readingGuideCopy} from './reading-guide-copy.mjs';
import {readingGuideHref as href, readingGuideLocales as locales, readingGuideRoutes} from './reading-guide-routes.mjs';

export {readingGuideRoutes};

const site = 'https://leafhour.com';
const parser = new Parser();
const renderer = new HtmlRenderer({safe: true});
const escape = value => value.replace(/[&<>"']/g, character => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
})[character]);
const alternates = slug => [
  ...locales.map(({lang, prefix}) => [lang, site + href(slug, prefix)]),
  ['x-default', site + href(slug, '')],
];

const guideByPath = new Map(readingGuideRoutes.map(guide => [guide.pathname, guide]));

function guideList({lang, prefix}, omit) {
  return Object.entries(readingGuideCopy)
    .filter(([slug]) => slug !== omit)
    .map(([slug, copy]) => `<li><a href="${href(slug, prefix)}" lang="${lang}">${escape(copy[lang].title)} <span aria-hidden="true">→</span></a></li>`)
    .join('');
}

export function homeGuideLinks(lang) {
  const headings = {en: 'Reading guides', 'zh-Hans': '阅读指南', 'zh-Hant': '閱讀指南', ja: '読書ガイド'};
  const locale = lang === 'zh-Hans' || lang === 'zh-Hant' ? locales[1] : locales[0];
  const heading = headings[lang] || headings.en;
  const languageNote = {'zh-Hant': '以下指南以簡體中文提供。', ja: 'ガイドは英語で読めます。'}[lang];
  const items = Object.entries(readingGuideCopy).map(([slug, copy], index) => {
    const {title, description} = copy[locale.lang];
    return `<li${index === 0 ? ' class="home-guide-featured"' : ''}><a href="${href(slug, locale.prefix)}" lang="${locale.lang}">
      <span class="home-guide-title">${escape(title)}</span>
      <span class="home-guide-arrow" aria-hidden="true">→</span>
      ${index === 0 ? `<span class="home-guide-summary">${escape(description)}</span>` : ''}
    </a></li>`;
  }).join('');
  return `<section class="home-guides" id="reading-guides" aria-labelledby="reading-guides-title">
    <h2 id="reading-guides-title">${heading}</h2>
    ${languageNote ? `<p class="home-guides-language">${languageNote}</p>` : ''}
    <ul role="list">${items}</ul>
  </section>`;
}

export function readingGuidePage(pathname) {
  const guide = guideByPath.get(pathname);
  if (!guide) return null;
  const {lang, prefix, slug} = guide;
  const {title, description, introduction, body} = readingGuideCopy[slug][lang];
  const zh = lang === 'zh-Hans';
  const home = prefix || '/';
  const canonical = site + pathname;
  const social = site + '/brand-assets/leafhour-social.png';
  const schema = {
    '@context': 'https://schema.org',
    '@type': 'Article',
    headline: title,
    description,
    inLanguage: lang,
    mainEntityOfPage: canonical,
    author: {'@type': 'Organization', name: 'Leafhour', url: site + '/'},
    publisher: {'@type': 'Organization', '@id': site + '/#organization', name: 'Leafhour'},
  };
  const links = locales.map(locale => {
    const current = locale.lang === lang ? ' aria-current="page"' : '';
    return `<a href="${href(slug, locale.prefix)}" lang="${locale.lang}" hreflang="${locale.lang}"${current}>${locale.label}</a>`;
  }).join('');
  const sample = '/read?book=gutenberg-alice&amp;passage=01b38ea4c710a84b-p00008&amp;layer=original&amp;ui=' + lang;
  const importLink = '/library?upload=1&amp;ui=' + lang;
  const isPhone = slug === 'import-books-iphone';
  const primary = isPhone
    ? [zh ? '/zh-hans/beta#ios' : '/en/beta#ios', zh ? '查看 iPhone 内测' : 'See the iPhone beta']
    : [sample, zh ? '试读《爱丽丝梦游仙境》' : 'Read the Alice sample'];
  const secondary = isPhone ? [sample, zh ? '在 Safari 试读' : 'Try the reader in Safari'] : [importLink, zh ? '导入自己的书' : 'Import your own book'];
  const article = renderer.render(parser.parse(body));
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escape(title)} | Leafhour</title>
<meta name="description" content="${escape(description)}">
<link rel="canonical" href="${canonical}">
${alternates(slug).map(([locale, url]) => `<link rel="alternate" hreflang="${locale}" href="${url}">`).join('\n')}
<meta property="og:type" content="article">
<meta property="og:site_name" content="Leafhour">
<meta property="og:title" content="${escape(title)}">
<meta property="og:description" content="${escape(description)}">
<meta property="og:url" content="${canonical}">
<meta property="og:image" content="${social}">
<meta property="og:image:alt" content="Leafhour">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="/brand-assets/leafhour-mark.svg" type="image/svg+xml">
<link rel="stylesheet" href="/interface-tokens.css">
<link rel="stylesheet" href="/reading-guide.css">
<script type="application/ld+json">${JSON.stringify(schema).replaceAll('<', '\\u003c')}</script>
</head>
<body class="reading-guide">
<header class="guide-header"><a class="guide-brand" href="${home}"><img src="/brand-assets/leafhour-mark.svg" width="28" height="28" alt=""><span lang="en">Leafhour</span></a><nav aria-label="${zh ? '指南语言' : 'Guide language'}">${links}</nav></header>
<main>
  <a class="guide-back" href="${home}#reading-guides">${zh ? '← 阅读指南' : '← Reading guides'}</a>
  <article>
    <h1>${escape(title)}</h1>
    <p>${escape(introduction)}</p>
    <div class="guide-actions"><a class="guide-primary" href="${primary[0]}">${primary[1]} <span aria-hidden="true">→</span></a><a href="${secondary[0]}">${secondary[1]}</a></div>
    ${article}
  </article>
  <nav class="guide-related" aria-labelledby="guide-related-title"><h2 id="guide-related-title">${zh ? '接着读' : 'Keep reading'}</h2><ul>${guideList(guide, slug)}</ul></nav>
</main>
</body>
</html>
`;
}

export function sitemapWithReadingGuides(source) {
  const entries = readingGuideRoutes.map(({slug, pathname}) =>
    `<url><loc>${site + pathname}</loc>${alternates(slug).map(([lang, url]) =>
      `<xhtml:link rel="alternate" hreflang="${lang}" href="${url}"/>`,
    ).join('')}</url>`,
  );
  return source.replace('</urlset>', entries.map(entry => '  ' + entry + '\n').join('') + '</urlset>');
}

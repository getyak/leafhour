# Leafhour 推广素材 · Promotion kit

![Leafhour 发布主图](exports/launch-zh.jpg)

同一本《爱丽丝梦游仙境》贯穿 Web、iPhone、iPad 和 Mac。中文版主句为「把一本书读进去」，英文版沿用「Stay with a book.」。截图来自 Leafhour 的实际阅读界面，外框和版画是排版素材。

| 用途 / Use | 尺寸 / Pixels | 简体中文 | English |
| --- | ---: | --- | --- |
| 发布主图 / Launch hero | 1600 × 1000 | [JPG](exports/launch-zh.jpg) | [JPG](exports/launch-en.jpg) |
| 链接预览 / Link card | 1200 × 630 | [JPG](exports/link-zh.jpg) | [JPG](exports/link-en.jpg) |
| 社媒图文 / Social feed | 1080 × 1350 | [JPG](exports/feed-zh.jpg) | [JPG](exports/feed-en.jpg) |
| 竖屏动态 / Social story | 1080 × 1920 | [JPG](exports/story-zh.jpg) | [JPG](exports/story-en.jpg) |
| Web / 浏览器试读 | 1440 × 900 | [JPG](exports/web-zh.jpg) | [JPG](exports/web-en.jpg) |
| iPhone / App Store | 1320 × 2868 | [JPG](exports/iphone-zh.jpg) | [JPG](exports/iphone-en.jpg) |
| iPad / App Store | 2064 × 2752 | [JPG](exports/ipad-zh.jpg) | [JPG](exports/ipad-en.jpg) |
| Mac / 独立下载页 | 2880 × 1800 | [JPG](exports/mac-zh.jpg) | [JPG](exports/mac-en.jpg) |
| 开源分享 / Source card | 1200 × 630 | [JPG](exports/source-zh.jpg) | [JPG](exports/source-en.jpg) |

## 发布文案 · Launch copy

> 把一本书读进去。把 EPUB、PDF 或 Markdown 放进 Leafhour，对照原文与译文。遇到难句，可以带着原文问 AI，也可以从正在读的段落开始听。
>
> Leafhour 是开源阅读书房，支持 Web、iPhone、iPad 和 Mac。想先看看，可以直接在浏览器里翻开《爱丽丝梦游仙境》。

> Stay with a book. Bring an EPUB, PDF, or Markdown file into Leafhour. Read the original beside its translation, ask AI about a difficult passage, or listen from the paragraph you’ve reached.
>
> Leafhour is an open-source reading room for Web, iPhone, iPad, and Mac. Open Alice’s Adventures in Wonderland in your browser to try it.

- [Web 公版试读 / Read in your browser](https://leafhour.com/read?book=gutenberg-alice)
- [iPhone / iPad App Store](https://apps.apple.com/app/leafhour/id6828101923)
- [Mac 下载页 / Mac download](https://leafhour.com/beta#macos)
- [GitHub · AGPL-3.0](https://github.com/getyak/leafhour)

横版分享卡适合 X、GitHub 和链接预览。4:5 图适合小红书、朋友圈和 Instagram 图文；9:16 图适合 Stories 和竖屏动态。iPhone 和 iPad 的画布对应 Apple 列出的截图尺寸。Mac 图配合官网下载使用。[Apple 截图规格](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)

## Edit and render

[posters.mjs](posters.mjs) contains the copy, capture paths and sizes. [posters.css](posters.css) contains the layout. The [gallery](index.html) lists the exports and supports live preview with the renderer’s local server.

Run from the checkout root with Node.js 22 and Google Chrome. Install Playwright in a temporary directory if it is unavailable in the checkout:

```sh
asset_tools="$(mktemp -d)"
npm install --prefix "$asset_tools" --no-save playwright
LEAFHOUR_PLAYWRIGHT="$asset_tools/node_modules/playwright" \
  node docs/design/leafhour-promotion/render.mjs
```

The renderer checks image and font loading, headline bounds and canvas dimensions before writing each export. Pass an output directory as the first argument or set `LEAFHOUR_PREVIEW=1` with the default output to leave the gallery open on a printed local URL. Set `CHROME_BIN` to use a different Chromium executable. No Leafhour credentials, hosted API, or model are needed to render the kit.

## Sources and license

- Alice’s Adventures in Wonderland by Lewis Carroll. The Leafhour catalog uses the [Project Gutenberg edition](https://www.gutenberg.org/ebooks/11), public domain in the United States. The Web reader includes Leafhour’s checked-in Chinese sample translation.
- The Web parallel-reading and Mac window captures are reused from Leafhour’s [published product captures](../../../app/brand-assets/product/NOTICE.md). The source for the paper texture and emblem is recorded with the [brand artwork](../../../app/brand-assets/README.md). The original Alice book-cover illustration follows the [cover artwork record](../../book-cover-artwork.md).
- The iPhone 17 Pro Max and iPad Pro 13-inch captures were taken on the iOS 26.4 simulators on 2026-12-04 using the Leafhour 0.14.1 local build. The iPhone shows listening controls before playback. The iPad shows the first chapter in reading mode. Both import an EPUB packaged from `catalog/alice.txt`. The device frames and browser address bar are presentation elements. Capture files are stripped of metadata.
- Leafhour and the original editable material in this kit use [AGPL-3.0](../../../LICENSE). The bundled fonts retain their upstream licenses: [Newsreader](../../../app/fonts/newsreader/OFL.txt) and [Noto Serif SC](../../../app/fonts/noto-serif-sc/OFL.txt).

## Verification · 2026-12-04

The export run produced all 18 images at the listed dimensions. The gallery loaded all 18 at 390 and 1440 CSS pixels in Chrome. Both language sets were reviewed as thumbnails and individual platform captures were inspected at full size. The native screenshots contain the public Alice excerpt, and the capture review found no visible identity or credential fields. The production Web sample opened as a guest after the temporary test-account sign-in was verified and signed out. The images were prepared for distribution.

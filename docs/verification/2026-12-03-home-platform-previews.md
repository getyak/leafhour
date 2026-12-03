# Homepage platform previews

The section shows chapter one of Lewis Carroll’s *Alice’s Adventures in Wonderland* in the Web reader, iPhone listening interface and native Mac reader. The Web and iPhone captures reuse the existing public-domain captures. The iPhone image came from an iPhone 17 Pro simulator. The Mac image is from a signed December 3 QA build. The captures show the product screens and do not exercise a cross-device account or measure position sync.

Chromium loaded the built public home in English, Simplified Chinese, Traditional Chinese and Japanese at 320, 390, 768, 1280 and 1440 CSS pixels. The checks switched platforms by touch and keyboard, opened a full-size capture, verified that the images fit their containers and checked the exact public excerpt, iPhone links and the localized macOS download destination. The 768 px check used a dark system appearance. The 320 and 1280 px checks ran without JavaScript. No JavaScript or console errors were observed in those runs.

All 212 focused Web tests passed, including the shared focus and release snapshot checks. The Web build, public-build check and release manifest verification passed. WebKit also switched all three previews on a 390 px dark viewport with touch and JavaScript disabled. No new Apple builds or account data were required.

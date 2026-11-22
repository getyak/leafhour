# Leafhour 的深读搜索入口

官网定位为「AI 时代，深度读完一本书」。读者可以带一本书来，读原文，卡住时对照译文或提问，把自己的理解留在原句旁。

## 首批入口

| 读者的任务 | 英文路径 |
| --- | --- |
| 想借助 AI 读完一本书 | `/guides/deep-reading-ai` |
| 想把英文 EPUB 对照中文读 | `/guides/bilingual-epub` |
| 想让 AI 帮忙理解正在读的段落 | `/guides/ask-ai-about-a-passage` |
| 想在 iPhone 导入自己的电子书 | `/guides/import-books-iphone` |

每个路径都有简体中文版本，路径加 `/zh-hans` 前缀。标题、正文与样例用各自的语言编写，各页在首屏附近提供实际试读、导入或内测入口。公版例句和读者练习使用仓库已核对的《爱丽丝梦游仙境》底本。站点地图新增 8 个公开地址。

## 抓取与发布验收

改动前，同一个 `/` 在请求语言为英语、简体中文和日语时会返回不同正文和 canonical。改动后，无有效显式 `ui` 参数的 `/` 始终返回英文与自指 canonical。显式语言地址照常可访问，书房和阅读器各自处理界面语言。Google 建议为不同语言使用不同地址，并声明互指的 hreflang。这项修复处理了可复验的信号冲突。[Google Search Central](https://developers.google.com/search/docs/specialty/international/locale-adaptive-pages)

发布后，读回同一源码版本的 `/`、8 篇指南、`/sitemap.xml` 与 `/robots.txt`，确认匿名和不同浏览器语言访客收到稳定内容，公开页返回 200，书房、阅读器、API 与私人链接仍有原来的收录排除。具备 Search Console 权限时，用网址检查测试根首页的线上版本，提交首页重新编入索引，并检查现有 sitemap 的最近读取情况。[Google 重新抓取说明](https://developers.google.com/search/docs/crawling-indexing/ask-google-to-recrawl)

## 上线后怎么读数据

基线来自本次任务提供的 Search Console 报告。2026 年 10 月 15 日至 11 月 19 日，网页搜索有 15 次曝光、0 次点击。根首页当时在「已抓取，尚未编入索引」。开发时当前 Chrome 登录态无该域名资源的访问权，无法独立刷新报表。

- 上线日期以生产实际版本为准。上线后第 7 天与第 28 天查看首页和八个入口的收录、曝光和点击，记录首次收录时间与 Google 选择的 canonical。
- 用 Search Console 的「网页」搜索类型，按页面和查询分别读数。品牌词使用不区分大小写的 `leaf[ -]?hour` 匹配，可见的其余查询记为非品牌词。隐藏查询不归入任一组，同时保留未筛选的页面总数。
- 第三个完整月用来检验原规划的非品牌点击区间 30–120 次，60 次是工作假设。两种语言版本同属一个主题，比较时保留逐页数据，避免把多语言页面数当成独立需求数。
- 公开页的试读与导入路线可以逐条验收。Search Console 只记录搜索表现，匿名试读和导入转化暂无可用归因数据。若未来能在现有隐私约定内取得聚合数据，再按主题比较试读打开量和导入完成量。

<p align="center"><img src="app/brand-assets/leafhour-mark.svg" width="60" height="60" alt=""></p>

<h1 align="center">Leafhour</h1>

<p align="center"><strong>开源阅读 Agent，陪你读完一本想读的书。</strong></p>

[English](README.md) | **简体中文** | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md)

带一本自己的书来，或挑一本公版经典。读到卡住的那一句，就在书页上提问。点开回答里的引用，回到原文接着读。有想法时，写几句自己的话。

[**在网页读《爱丽丝梦游仙境》**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=zh-Hans) · [iPhone 与 iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/zh-hans/beta#macos) · [在本机运行](#在本机运行) · [推广素材和平台截图](docs/design/leafhour-promotion/README.md)

![Leafhour 网页阅读器，左边是爱丽丝的原文，右边是 Agent 的回答和出处](docs/readme-media/reading-agent.webp)

[**下载屏幕录制**](docs/readme-media/reading-agent.mp4?raw=true) · 英文界面，回答为预写示例。选句、工具调用和引用跳转都在实际运行的应用中完成。

<details>
<summary>直接看演示</summary>

![选中原句、向 Agent 提问、核对出处并回到同一条回答的录屏](docs/readme-media/reading-agent-demo.webp)

</details>

## 问完，回到书里

> 为什么爱丽丝想看一本有图画、有对话的书？

在《爱丽丝梦游仙境》里选中原句，连同问题发给 Agent。展开回答下方的「查阅与出处」，看看 Agent 查了什么，再点引用对照原文。看完可以回到同一条回答，也可以留在这一页继续读。

想对照不同章节，可以在书内对话中提问。Agent 会按需翻查相关段落，默认只查当前这本书。[对话范围与出处](docs/reading-chat-scope.md)

公版片段可以直接读。在 leafhour.com 登录后，可以提问并保存阅读记录。

## 按自己的方式读

- **对照原文和译文。** 可以单独读，也可以并排看。直译和意译各自保留为草稿。见[阅读语言与显示设置](docs/reading-preferences.md)。
- **从读到的地方开始听。** 听的时候可以跟着正文走，听完能回到当前段落。提前下载的章节也能离线读。见[离线阅读](docs/verification/2026-10-29-offline-reading-cache.md)和[朗读](docs/natural-narration.md)。
- **把自己的想法留在书边。** 高亮和笔记都能回到原文。不同书的笔记可以放在一起查，也能导出。见[我的笔记](docs/reading-journal.md)和[书房导出与恢复](docs/library-portability.md)。

![《爱丽丝梦游仙境》同一章的 Mac 原生阅读窗口和 iPhone 听书界面](docs/readme-media/reading-on-mac-and-iphone.webp)

[**Mac 阅读窗口**](app/brand-assets/product/reading-room-900.webp) · [**iPhone 听书**](app/brand-assets/product/ios-listening.webp) · [**网页双语对照**](app/brand-assets/product/web-translation.webp)

## 接入自己的 Agent

通过 [MCP OAuth](docs/mcp-oauth.md) 连接 `https://leafhour.com/api/mcp`，也可以用[本机 stdio 适配器](docs/mcp-reading.md)。由你选书和权限，随时撤回。在线连接默认只读。[Leafhour 阅读技能](skills/leafhour-reading/SKILL.md)提供了读原文、核对出处和引用的工作方式。

<details>
<summary>MCP 工具索引</summary>

连接与读取工具包括 `reader_get_connection`、`reader_get_manifest`、`reader_get_context`、`reader_get_chapter` 和 `reader_search`。

其他工具取决于连接方式和授权范围。查阅 [stdio](docs/mcp-reading.md) 或 [OAuth](docs/mcp-oauth.md) 文档了解 `reader_get_notes`、`reader_get_reading_activity`、`reader_get_annotations`、`reader_add_highlight`、`reader_add_annotation` 和 `reader_add_comment`。[Agent 接口说明](docs/reading-agent-interop.md)涵盖跨章取证和本机 A2A。

</details>

## 在本机运行

使用 Node.js 22，版本至少为 22.13。

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

打开[本机书房](http://127.0.0.1:8330/library)。读内置经典或导入 PDF、EPUB、TXT、Markdown，无需 AI 密钥。扫描版 PDF 经允许可用已配置的 OCR 识别。EPUB 按书内阅读顺序导入。文件限制和原件保存见[书籍导入](docs/book-upload-reading.md)。

要用阅读 Agent 或 AI 翻译，从 [`.env.example`](.env.example) 创建 `.env`，填入 `DEEPSEEK_API_KEY`。参见[配置](docs/configuration.md)、[本地数据和备份](docs/local-instance.md)及[自托管](infra/linux/README.md)。运行 `npm test` 可执行项目测试。

## 项目与许可

[公版目录与底本](docs/world-catalog.md) · [iPhone/iPad 源码](apps/ios/README.md) · [macOS 源码](apps/macos/README.md) · [安全](SECURITY.zh-CN.md)

Leafhour 代码采用 [AGPL-3.0](LICENSE) 许可。公版目录逐本注明底本和权利信息。你的私人书籍和阅读记录与源码仓库分开保存。

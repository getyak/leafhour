[English](README.md) | **简体中文** | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md)

<h1>
  <a href="https://leafhour.com/zh-hans">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/readme-media/leafhour-dark.webp">
      <img src="docs/readme-media/leafhour-light.webp" width="100%" alt="Leafhour — Stay with a book.">
    </picture>
  </a>
</h1>

**Leafhour 是我做的开源阅读 Agent。** 碰到没读懂的句子，我就在书页上提问。看完回答，点回它引用的那一段接着读。你可以带自己的书来，也可以从公版经典开始。

[**读《爱丽丝》**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=zh-Hans) · [演示](https://leafhour.com/#film) · [本机运行](#在本机运行) · [自托管](infra/linux/README.md)

## 读《爱丽丝》时，问一句

试读这段原文无需登录。在 leafhour.com 登录后，可以提问并保存阅读进度。

> 为什么爱丽丝想看一本有图画、有对话的书？

选中第一段里以 “without pictures or conversations?” 结尾的那句话，连同问题发给 Agent。展开回答下方的「查阅与出处」，点开引用就能对照原文。看完可以回到同一条回答，也可以留在书页上接着读。

![Leafhour 网页阅读器，左边是爱丽丝的原文，右边是 Agent 的回答和出处](docs/readme-media/reading-agent.webp)

网页演示中的回答是预先写好的。选句、查阅原文和跳转到出处都在 Leafhour 里完成。<br>
[下载原始录屏](docs/readme-media/reading-agent.mp4?raw=true)

<details>
<summary>展开看原始录屏</summary>

![带着原句提问，核对出处后回到同一条回答的录屏](docs/readme-media/reading-agent-demo.webp)

</details>

<details>
<summary>查阅范围和语音提问</summary>

想对照不同章节，可以在书内对话中提问。Agent 会按需翻查相关段落，默认只查当前这本书。[对话范围与出处](docs/reading-chat-scope.md)

在 iPhone 上也能用语音提问。开启转录后，发出的语音消息会保留录音和转录文字。 [iPhone 阅读体验](docs/ios-reading-experience.md)

</details>

## 在本机运行

使用 Node.js 22，版本至少为 22.13。阅读和导入书籍都不需要 AI 密钥。

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

打开[本机书房](http://127.0.0.1:8330/library)，读内置经典或导入 PDF、EPUB、TXT、Markdown。扫描版 PDF 经允许可用已配置的 OCR 识别。EPUB 按书内阅读顺序导入。文件限制和原件保存见[书籍导入](docs/book-upload-reading.md)。

要用阅读 Agent 或 AI 翻译，从 [`.env.example`](.env.example) 创建 `.env`，填入 `DEEPSEEK_API_KEY`。参见[配置](docs/configuration.md)、[本地数据和备份](docs/local-instance.md)及[自托管](infra/linux/README.md)。运行 `npm test` 可执行项目测试。

## 把书和自己的想法留在一起

- **原文和译文对照。** 可以分开读，也可以并排看。直译与意译分开保存。 [阅读语言与显示设置](docs/reading-preferences.md)
- **带自己的书，下次接着读。** 导入自己的书后，可以保存进度，下次接着读。提前下载的章节可以离线打开。 [书籍导入](docs/book-upload-reading.md) · [离线阅读](docs/verification/2026-10-29-offline-reading-cache.md)
- **把读过的东西找回来。** 高亮、笔记和提问都能回到原文。「我的笔记」能跨书搜索并导出 Markdown，在阅读日历里，可以回看每天读了哪些书、用了多久。 [阅读日历与笔记](docs/reading-journal.md) · [书房导出与恢复](docs/library-portability.md)

## 把一句话留到下次再想

Web、iOS 和 macOS 默认打开「我的书架」。自己导入的书放在这里。「社区推荐」列出可直接翻阅的公版书，喜欢哪本就加入书架。书的版本和段落编号保持不变，你的划线、评论和思考只跟自己的账号走。

读到一句不认同的话，可以先点「留着再读」，关掉输入框接着读。划线、评论和 AI 回答里的一小段也可以单独留下。想写时再打开「我的思考」，先用自己的话回答，再展开当时的解读。下次改变主意，添一条带日期的补充。取消再读标记或取消收藏原来的解读，已经写下的内容都还在。

三端可以搜索、回看和导出。恢复书房备份时，已同步的思考也会一起回来，旧笔记里的补写也能找回。仅在本机的书和没提交的草稿留在设备上。能核对版本和段落时可以跳回原文，找不到出处时仍能读到保存的片段。

只记得当时想过「自由」，忘了在哪本书里写的？在隐私设置里允许 AI 查阅阅读记录后，试着在书房对话里输入 `/recall 上次我怎么理解自由？`。Agent 可以从你的书架里跨书找原话。想留下另一种解释，可以说 `/remember 把刚才那个反例补到《瓦尔登湖》的自由笔记里`。Agent 的补充会单独署名，保留你原来的表述。

外部应用通过 MCP 一次连接一本书。加入书架不会授予访问权。经你单独授权后，`reflection:read` 允许 `reader_recall_reflections` 查询这本书的思考、摘录和补写，传 `origin=user` 只读你写的内容。`reflection:write` 允许 `reader_save_reflection` 和 `reader_append_reflection` 以 Agent 身份新建或补写。如果只授权写入，应用只能拿到保存回执。A2A 可以在逐本授权后跨书回顾，优先列出自己书架里的书。

## 从读到的地方开始听

在 Mac 上，从读到的那一段开始听，书页会跟着朗读往下走。翻到别处后，随时可以跳回播放位置。换个声音，也能接着听。

![《爱丽丝梦游仙境》同一章的 Mac 原生阅读窗口和 iPhone 听书界面](docs/readme-media/reading-on-mac-and-iphone.webp)

[iPhone 与 iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/zh-hans/beta#macos)

[**Mac 阅读窗口**](app/brand-assets/product/reading-room-900.webp) · [**iPhone 听书**](app/brand-assets/product/ios-listening.webp) · [**网页双语对照**](app/brand-assets/product/web-translation.webp)

<details>
<summary>朗读声音、试听感受与计费</summary>

听书也是我最喜欢的功能之一。感谢字节跳动 Seed 团队。Seed TTS 3.0 读中文和英文时，停顿和语气都让我惊艳。这几段听起来，有我喜欢的 ElevenLabs 那种自然感。

我试用时，火山引擎中国大陆控制台显示 Seed TTS 3.0 为 **¥1.50 / 万计费字符**。Eleven v4 Turbo 的 API 标价是 **US$0.40 / 万计费字符**。两家对字符的计数规则不同，实际费用要看文本、模型和套餐。 [Seed 试用记录](docs/verification/2026-12-03-seed-online-listening.md) · [ElevenLabs API 价格](https://elevenlabs.io/pricing/api)

- **在线声音。** 已配置 Seed TTS 3.0 的实例，可在支持在线朗读的书里选用。Leafhour 也接入了 Qwen、MiniMax 和 ElevenLabs 的在线语音，实际显示的选项取决于平台与服务配置。 [在线朗读说明](docs/natural-narration.md)
- **Mac 本机声音。** Apple 芯片的 Mac 在 macOS 15 及以上可下载 **Qwen3-TTS 0.6B** 或 **1.7B**，下载后可以离线朗读，两款我听着都不错。也可以用系统语音，或连接自己跑在这台 Mac 上的语音服务。 [Mac 听书设置](apps/macos/README.md#listening-voices)

</details>

## 在 Mac 上换一个 Agent

Leafhour 内置阅读 Agent 由官方 **DeepSeek Harness（DSH）** 驱动。在 macOS 的阅读对话里，你也可以选用本机安装的 **Codex CLI、Claude Code、Pi 或 OpenCode** 来运行对话。进入设置里的 AI 引擎，选好程序并通过连接测试，然后在阅读对话里切换。

Leafhour 会把当前段落、问题和该引擎相关的对话发给命令行程序。模型和用量由你在该程序里配置的服务决定。 [Mac AI 引擎设置](apps/macos/README.md#ai-engines) · [内置 Agent 的对话范围](docs/reading-chat-scope.md)

## 接入自己的 Agent

我也常用 **Pile In** 和自己的 Leafhour 聊书。想把书接到自己的 Agent 上，有两个入口。

- **MCP 给 Agent 一组查书工具。** Agent 可以查目录和章节，也可以搜原文，拿到能跳回书页的引文。可通过 OAuth 连到 `https://leafhour.com/api/mcp`，也可以用本机 stdio 适配器。在线连接按书授权，默认只读，随时可撤回。 [OAuth 接入](docs/mcp-oauth.md) · [本机 stdio](docs/mcp-reading.md) · [Leafhour 阅读技能](skills/leafhour-reading/SKILL.md)
- **A2A（Agent-to-Agent）把一次阅读任务交给 Leafhour。** 本机网关可以按授权找书章、回顾笔记或取出跨章原文，结果带有打开书页的链接。另行配置账号授权后，还可以把查询到的问题和原文做成一份复读清单，存回书房。 [A2A 接入](docs/reading-a2a.md) · [复读清单实测](docs/verification/2026-12-04-reading-plan-eval.md)

试着交给它一个具体任务。

> 找出我最近一个月读过的两本书里，我对「规则怎么影响选择」提过哪些问题。对照两本书的原文，做一份周末 30 分钟的复读清单，存回 Leafhour。

<details>
<summary>MCP 工具索引</summary>

连接与读取工具包括 `reader_get_connection`、`reader_get_manifest`、`reader_get_context`、`reader_get_chapter` 和 `reader_search`。

其他工具取决于连接方式和授权范围。查阅 [stdio](docs/mcp-reading.md) 或 [OAuth](docs/mcp-oauth.md) 文档了解 `reader_get_notes`、`reader_get_reading_activity`、`reader_get_annotations`、`reader_add_highlight`、`reader_add_annotation` 和 `reader_add_comment`。[Agent 接口说明](docs/reading-agent-interop.md)涵盖跨章取证和本机 A2A。

</details>

## 项目与许可

[截图与推广素材](docs/design/leafhour-promotion/README.md) · [公版目录与底本](docs/world-catalog.md) · [iPhone/iPad 源码](apps/ios/README.md) · [macOS 源码](apps/macos/README.md) · [安全](SECURITY.zh-CN.md)

Leafhour 代码采用 [AGPL-3.0](LICENSE) 许可。公版目录逐本注明底本和权利信息。你的私人书籍和阅读记录与源码仓库分开保存。

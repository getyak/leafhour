<p align="center"><img src="app/brand-assets/leafhour-mark.svg" width="60" height="60" alt=""></p>

<h1 align="center">Leafhour</h1>

<p align="center"><strong>開源閱讀 Agent，陪你讀完一本想讀的書。</strong></p>

[English](README.md) | [简体中文](README.zh-CN.md) | **繁體中文** | [日本語](README.ja.md)

帶一本自己的書來，或挑一本公版經典。讀到卡住的那一句，就在書頁上提問。點開回答裡的引文，回到原文接著讀。有想法時，用自己的話記下來。

[**在網頁讀《愛麗絲夢遊仙境》**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=zh-Hant) · [iPhone 與 iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/zh-hant/beta#macos) · [在本機執行](#在本機執行) · [推廣素材與平台截圖](docs/design/leafhour-promotion/README.md)

![Leafhour 網頁閱讀器，左側是愛麗絲的原文，右側是 Agent 的回答與出處](docs/readme-media/reading-agent.webp)

[**下載螢幕錄影**](docs/readme-media/reading-agent.mp4?raw=true) · 英文介面，回答為預先撰寫的範例。選句、工具呼叫和引文跳轉都在實際執行的應用程式中完成。

<details>
<summary>直接看示範</summary>

![選取原句、向 Agent 提問、核對出處並回到同一則回答的錄影](docs/readme-media/reading-agent-demo.webp)

</details>

## 問完，回到書裡

> 愛麗絲為什麼想看一本有圖畫、有對話的書？

在《愛麗絲夢遊仙境》裡選取原句，連同問題送給 Agent。展開回答下方的「查閱與出處」，看看 Agent 查了什麼，再點選引文對照原文。看完可以回到同一則回答，也可以留在這一頁繼續讀。

想對照不同章節，可以在書內對話中提問。Agent 會查閱需要的段落，預設只查目前這本書。[對話範圍與出處](docs/reading-chat-scope.md)

公版片段可以直接讀。在 leafhour.com 登入後，可以提問並儲存閱讀紀錄。

## 按自己的方式讀

- **對照原文和譯文。** 可以分開讀，也可以並排看。直譯和意譯各自保留為草稿。見[閱讀語言與顯示設定](docs/reading-preferences.md)。
- **從讀到的地方開始聽。** 邊聽邊看正文，聽完能回到目前段落。事先下載的章節也能離線讀。見[離線閱讀](docs/verification/2026-10-29-offline-reading-cache.md)與[朗讀](docs/natural-narration.md)。
- **把自己的想法留在書頁旁。** 劃記和筆記都能回到原文。不同書的筆記可以一起搜尋，也能匯出。見[我的筆記](docs/reading-journal.md)與[書房匯出與還原](docs/library-portability.md)。

![《愛麗絲夢遊仙境》同一章的 Mac 原生閱讀視窗和 iPhone 聽書介面](docs/readme-media/reading-on-mac-and-iphone.webp)

[**Mac 閱讀視窗**](app/brand-assets/product/reading-room-900.webp) · [**iPhone 聽書**](app/brand-assets/product/ios-listening.webp) · [**網頁雙語對照**](app/brand-assets/product/web-translation.webp)

## 連接自己的 Agent

透過 [MCP OAuth](docs/mcp-oauth.md) 連線至 `https://leafhour.com/api/mcp`，也可以使用[本機 stdio 介接器](docs/mcp-reading.md)。書籍和權限由你選擇，隨時可以撤銷。線上連線預設唯讀。[Leafhour 閱讀技能](skills/leafhour-reading/SKILL.md)提供閱讀原文、核對出處與引用的做法。

<details>
<summary>MCP 工具索引</summary>

連線與讀取工具包括 `reader_get_connection`、`reader_get_manifest`、`reader_get_context`、`reader_get_chapter` 和 `reader_search`。

其他工具依連線方式與授權範圍而定。請參閱 [stdio](docs/mcp-reading.md) 或 [OAuth](docs/mcp-oauth.md) 文件，了解 `reader_get_notes`、`reader_get_reading_activity`、`reader_get_annotations`、`reader_add_highlight`、`reader_add_annotation` 和 `reader_add_comment`。[Agent 介面說明](docs/reading-agent-interop.md)涵蓋跨章取用原文證據與本機 A2A。

</details>

## 在本機執行

使用 Node.js 22，版本至少為 22.13。

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

開啟[本機書房](http://127.0.0.1:8330/library)。閱讀內建經典或匯入 PDF、EPUB、TXT、Markdown，無須 AI 金鑰。掃描版 PDF 經允許後可用已設定的 OCR 辨識。EPUB 依書內指定的順序匯入。檔案限制與原始檔保存方式見[書籍匯入](docs/book-upload-reading.md)。

若要使用閱讀 Agent 或 AI 翻譯，從 [`.env.example`](.env.example) 建立 `.env`，填入 `DEEPSEEK_API_KEY`。詳見[設定](docs/configuration.md)、[本機資料與備份](docs/local-instance.md)與[自行架設](infra/linux/README.md)。執行 `npm test` 可檢查專案。

## 專案與授權

[公版目錄與底本](docs/world-catalog.md) · [iPhone/iPad 原始碼](apps/ios/README.md) · [macOS 原始碼](apps/macos/README.md) · [安全性](SECURITY.zh-Hant.md)

Leafhour 程式碼採用 [AGPL-3.0](LICENSE) 授權。公版目錄逐本列出底本與權利資訊。你的私人書籍和閱讀紀錄與原始碼儲存庫分開保存。

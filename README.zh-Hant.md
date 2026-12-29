[English](README.md) | [简体中文](README.zh-CN.md) | **繁體中文** | [日本語](README.ja.md)

<h1>
  <a href="https://leafhour.com/zh-hant">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/readme-media/leafhour-dark.webp">
      <img src="docs/readme-media/leafhour-light.webp" width="100%" alt="Leafhour — Stay with a book.">
    </picture>
  </a>
</h1>

**Leafhour 是我做的開源閱讀 Agent。** 碰到沒讀懂的句子，我就在書頁上提問。看完回答，點回它引用的那一段接著讀。你可以帶自己的書來，也可以從公版經典開始。

[**讀《愛麗絲》**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=zh-Hant) · [示範](https://leafhour.com/#film) · [本機執行](#在本機執行) · [自行架設](infra/linux/README.md)

## 讀《愛麗絲》時，問一句

試讀這段原文無須登入。在 leafhour.com 登入後，可以提問並儲存閱讀進度。

> 愛麗絲為什麼想看一本有圖畫、有對話的書？

選取第一段裡以 “without pictures or conversations?” 結尾的那句話，連同問題送給 Agent。展開回答下方的「查閱與出處」，點選引文就能對照原文。看完可以回到同一則回答，也可以留在書頁上接著讀。

![Leafhour 網頁閱讀器，左側是愛麗絲的原文，右側是 Agent 的回答與出處](docs/readme-media/reading-agent.webp)

網頁示範中的回答是預先寫好的。選取原句、查閱原文和跳轉至出處都在 Leafhour 裡完成。<br>
[下載原始螢幕錄影](docs/readme-media/reading-agent.mp4?raw=true)

<details>
<summary>展開看原始螢幕錄影</summary>

![帶著原句提問，核對出處後回到同一則回答的錄影](docs/readme-media/reading-agent-demo.webp)

</details>

<details>
<summary>查閱範圍與語音提問</summary>

想對照不同章節，可以在書內對話中提問。Agent 會查閱需要的段落，預設只查目前這本書。[對話範圍與出處](docs/reading-chat-scope.md)

在 iPhone 上也能用語音提問。開啟轉錄後，送出的語音訊息會保留錄音和轉錄文字。 [iPhone 閱讀體驗](docs/ios-reading-experience.md)

</details>

## 在本機執行

使用 Node.js 22，版本至少為 22.13。閱讀和匯入書籍都不需要 AI 金鑰。

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

開啟[本機書房](http://127.0.0.1:8330/library)，閱讀內建經典或匯入 PDF、EPUB、TXT、Markdown。掃描版 PDF 經允許後可用已設定的 OCR 辨識。EPUB 依書內指定的順序匯入。檔案限制與原始檔保存方式見[書籍匯入](docs/book-upload-reading.md)。

若要使用閱讀 Agent 或 AI 翻譯，從 [`.env.example`](.env.example) 建立 `.env`，填入 `DEEPSEEK_API_KEY`。詳見[設定](docs/configuration.md)、[本機資料與備份](docs/local-instance.md)與[自行架設](infra/linux/README.md)。執行 `npm test` 可檢查專案。

## 把書和自己的想法放在一起

- **對照原文與譯文。** 可以分開讀，也可以並排看。直譯和意譯分開儲存。 [閱讀語言與顯示設定](docs/reading-preferences.md)
- **帶自己的書，下次接著讀。** 匯入書籍後可以儲存進度。事先下載的章節可以離線開啟。 [書籍匯入](docs/book-upload-reading.md) · [離線閱讀](docs/verification/2026-10-29-offline-reading-cache.md)
- **找回讀過的內容。** 劃記、筆記和問題都能回到原文。「我的筆記」可以跨書搜尋並匯出 Markdown，在閱讀日曆裡，可以回顧每天讀了哪些書、花了多少時間。 [閱讀日曆與筆記](docs/reading-journal.md) · [書房匯出與還原](docs/library-portability.md)

## 留一句話，下次再想

Web、iOS 和 macOS 預設開啟「我的書架」。自己匯入的書放在這裡。「社群推薦」列出可以直接翻閱的公版書，喜歡哪一本就加入書架。版本和段落編號維持不變，你的劃線、評論和思考只跟著自己的帳號。

讀到一句不認同的話，可以先點「留著再讀」，關掉輸入框繼續讀。劃線、評論和 AI 回答中的一小段也能單獨留下。想寫時再開啟「我的思考」，先用自己的話回答，再展開當時的解讀。下次改變想法，添一筆有日期的補充。取消再讀標記或取消收藏原來的解讀，寫下的內容都還在。

三端都能搜尋、回顧和匯出。帳號書籍已同步的思考隨書房備份一起還原，舊筆記中的補寫也能找回。僅在本機的書和未送出的草稿留在裝置上。能核對版本和段落時可以跳回原文，找不到出處時仍能讀到儲存的片段。

在隱私設定允許 AI 查閱閱讀紀錄後，試著在書房對話輸入 `/recall 上次我怎麼理解自由？`。想不起書名時，Agent 可以在自己的書架裡跨書找原話。輸入 `/remember 把剛才那個反例補到《湖濱散記》的自由筆記裡`，Agent 的補充會單獨署名，保留你原來的說法。

外部應用程式透過 MCP 一次連接一本書。加入書架不會授予存取權。應用程式提出額外權限要求並經你同意後，`reflection:read` 允許 `reader_recall_reflections` 查詢這本書的思考、摘錄和補寫，傳入 `origin=user` 只讀你寫的內容。`reflection:write` 允許 `reader_save_reflection` 和 `reader_append_reflection` 以 Agent 身分新增或補寫。僅授予寫入權限時只會收到儲存回執。A2A 可以在逐本授權後跨書回顧，優先列出自己書架裡的書。

## 從讀到的地方開始聽

在 Mac 上，從讀到的那一段開始聽，書頁會跟著朗讀往下移動。翻到別處後，隨時可以跳回播放位置。切換聲音，也能接著聽。

![《愛麗絲夢遊仙境》同一章的 Mac 原生閱讀視窗和 iPhone 聽書介面](docs/readme-media/reading-on-mac-and-iphone.webp)

[iPhone 與 iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/zh-hant/beta#macos)

[**Mac 閱讀視窗**](app/brand-assets/product/reading-room-900.webp) · [**iPhone 聽書**](app/brand-assets/product/ios-listening.webp) · [**網頁雙語對照**](app/brand-assets/product/web-translation.webp)

<details>
<summary>朗讀聲音、試聽心得與計費</summary>

聽書也是我最喜歡的功能之一。感謝字節跳動 Seed 團隊。Seed TTS 3.0 讀中文和英文時，停頓和語氣都讓我驚喜。這幾段聽起來，有我喜歡的 ElevenLabs 那種自然感。

我試用時，火山引擎中國大陸主控台顯示 Seed TTS 3.0 為 **¥1.50／萬計費字元**。Eleven v4 Turbo 的 API 定價為 **US$0.40／萬計費字元**。兩家的字元計算規則不同，實際費用依文字、模型和方案而定。 [Seed 試用紀錄](docs/verification/2026-12-03-seed-online-listening.md) · [ElevenLabs API 價格](https://elevenlabs.io/pricing/api)

- **線上聲音。** 已設定 Seed TTS 3.0 的站台可在支援線上朗讀的書裡選用。Leafhour 也串接了 Qwen、MiniMax 和 ElevenLabs 的線上語音，實際選項依平台和服務設定而定。 [線上朗讀說明](docs/natural-narration.md)
- **Mac 本機聲音。** 搭載 Apple 晶片並使用 macOS 15 以上的 Mac，可下載 **Qwen3-TTS 0.6B** 或 **1.7B**，下載後可以離線朗讀，兩款我聽起來都不錯。也可以使用系統語音，或連接自己在這台 Mac 上執行的語音服務。 [Mac 聽書設定](apps/macos/README.md#listening-voices)

</details>

## 在 Mac 上換一個 Agent

Leafhour 內建的閱讀 Agent 採用官方 **DeepSeek Harness（DSH）**。在 macOS 的閱讀對話裡，你也可以選用本機安裝的 **Codex CLI、Claude Code、Pi 或 OpenCode**。在設定的 AI 引擎中選擇程式，通過連線測試後，就能在閱讀對話中切換。

Leafhour 會將目前段落、問題與該引擎相關的對話交給命令列程式。模型與用量由你在該程式中設定的服務決定。 [Mac AI 引擎設定](apps/macos/README.md#ai-engines) · [內建 Agent 的對話範圍](docs/reading-chat-scope.md)

## 連接自己的 Agent

我也常用 **Pile In** 和自己的 Leafhour 聊書。想把書接到自己的 Agent，有兩種方式。

- **MCP 提供查書工具。** Agent 可以查看目錄和章節，也能搜尋原文，取得能開回書頁的引文。可用 OAuth 連到 `https://leafhour.com/api/mcp`，也可使用本機 stdio 介接器。線上連線按書授權，預設唯讀，隨時可以撤銷。 [OAuth 連線](docs/mcp-oauth.md) · [本機 stdio](docs/mcp-reading.md) · [Leafhour 閱讀技能](skills/leafhour-reading/SKILL.md)
- **A2A（Agent-to-Agent）可將一次閱讀任務交給 Leafhour。** 本機閘道能在授權範圍內查找章節、回顧筆記或取出跨章原文，結果附有可開啟書頁的連結。另行設定帳號授權後，也能把找到的問題與原文整理成重讀清單並存回書房。 [A2A 連線](docs/reading-a2a.md) · [重讀清單實測](docs/verification/2026-12-04-reading-plan-eval.md)

試著交給它一件具體的事。

> 找出我最近一個月讀過的兩本書裡，我對「規則怎麼影響選擇」提過哪些問題。對照兩本書的原文，做一份週末 30 分鐘的重讀清單，存回 Leafhour。

<details>
<summary>MCP 工具索引</summary>

連線與讀取工具包括 `reader_get_connection`、`reader_get_manifest`、`reader_get_context`、`reader_get_chapter` 和 `reader_search`。

其他工具依連線方式與授權範圍而定。請參閱 [stdio](docs/mcp-reading.md) 或 [OAuth](docs/mcp-oauth.md) 文件，了解 `reader_get_notes`、`reader_get_reading_activity`、`reader_get_annotations`、`reader_add_highlight`、`reader_add_annotation` 和 `reader_add_comment`。[Agent 介面說明](docs/reading-agent-interop.md)涵蓋跨章取用原文證據與本機 A2A。

</details>

## 專案與授權

[截圖與推廣素材](docs/design/leafhour-promotion/README.md) · [公版目錄與底本](docs/world-catalog.md) · [iPhone/iPad 原始碼](apps/ios/README.md) · [macOS 原始碼](apps/macos/README.md) · [安全性](SECURITY.zh-Hant.md)

Leafhour 程式碼採用 [AGPL-3.0](LICENSE) 授權。公版目錄逐本列出底本與權利資訊。你的私人書籍和閱讀紀錄與原始碼儲存庫分開保存。

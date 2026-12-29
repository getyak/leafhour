**English** | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md)

<h1>
  <a href="https://leafhour.com/en">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/readme-media/leafhour-dark.webp">
      <img src="docs/readme-media/leafhour-light.webp" width="100%" alt="Leafhour — Stay with a book.">
    </picture>
  </a>
</h1>

**Leafhour is an open-source reading agent.** Ask about a sentence, check the passage the answer cites, and read on. Bring your own book or start with a classic.

[**Read Alice**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=en) · [Demo](https://leafhour.com/#film) · [Install](#running-locally) · [Self‑host](infra/linux/README.md)

## Ask about a line in *Alice*

The excerpt is open to everyone. Sign in on leafhour.com to ask questions and save your place.

> Why does Alice wish the book had pictures and conversations?

Select the line ending in *“without pictures or conversations?”* and send it with your question. Open **Lookups and sources** below the answer, then follow the citation to the original text. You can return to the same answer or stay on the page and read on.

![Leafhour’s Web reader with the Alice passage on the left and the agent’s answer and source on the right](docs/readme-media/reading-agent.webp)

The Web demo uses a scripted answer. The selection, lookups and jump to the source run in Leafhour.<br>
[Download the recording](docs/readme-media/reading-agent.mp4?raw=true)

<details>
<summary>Replay the original screen recording here</summary>

![Screen recording of selecting the line, asking the agent, checking its sources and returning to the answer](docs/readme-media/reading-agent-demo.webp)

</details>

<details>
<summary>Scope and voice questions</summary>

Ask in the book conversation to compare passages across chapters. The agent reads the relevant passages as needed, within the current book by default. [Conversation scope and sources](docs/reading-chat-scope.md)

On iPhone, you can also ask aloud. With transcription enabled, sent voice messages retain the recording and transcript. [Reading on iPhone](docs/ios-reading-experience.md)

</details>

## Running locally

Use Node.js 22.13 or later in the 22.x series. Reading and importing books work without an AI key.

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

Open [the local reading room](http://127.0.0.1:8330/library) to read the bundled classics or import PDF, EPUB, TXT and Markdown. Scanned PDF pages can use configured OCR with permission. EPUB follows the book’s embedded reading order. See [book import](docs/book-upload-reading.md) for file limits and original storage.

For the reading agent and AI translation, create `.env` from [`.env.example`](.env.example) and set `DEEPSEEK_API_KEY`. See [configuration](docs/configuration.md), [local data and backups](docs/local-instance.md) and [self-hosting](infra/linux/README.md). Run `npm test` to check the project.

## Keep your books and your own words together

- **Compare the original and the translation.** Read either one or put them side by side. Literal and interpretive translations are saved separately. [Reading languages and display](docs/reading-preferences.md)
- **Bring your own books and keep your place.** Import books, pick up where you stopped, and open downloaded chapters offline. [Importing books](docs/book-upload-reading.md) · [Offline reading](docs/verification/2026-10-29-offline-reading-cache.md)
- **Find what you read and wrote.** Highlights, notes and questions link back to the text. Search notes across books and export them to Markdown. The reading calendar shows what you read and how long you spent on a given day. [Reading calendar and notes](docs/reading-journal.md) · [Library export and restore](docs/library-portability.md)

## Keep a line for a second reading

Web, iOS and macOS open on **My shelf** with the books you imported. Browse the public-domain editions in **Community picks** and add a book to your shelf. Its edition and passage IDs stay the same. Your highlights, comments and reflections belong to your account.

When a sentence gives you pause, mark it for rereading and close the editor to keep reading. You can also save a highlight, a comment or just part of an AI answer. Come back to **My reflections**, write what you think now, then reveal the earlier answer. Each addition is dated. Clearing the flag or unsaving the original explanation keeps your writing intact.

Search, review and export on all three platforms. Library backups restore synced reflections and earlier notebook follow-ups. Device-only books and unsubmitted drafts stay on the device. Jump back when the edition and passage match. If the source is unavailable, the saved excerpt remains readable.

After allowing AI access to reading records in privacy settings, try `/recall What did I write about freedom?` in library chat. The Agent can search your shelf across books when you forget the title. Try `/remember Add that counterexample to my reflection on freedom in Walden`. Agent additions carry their own attribution and preserve your words.

External MCP apps connect to one book at a time. Adding a book grants no access. If requested and approved, `reflection:read` lets `reader_recall_reflections` search that book’s reflections, excerpts and follow-ups. Use `origin=user` for your own words. With `reflection:write`, `reader_save_reflection` and `reader_append_reflection` create or append entries attributed to the Agent. A write-only grant returns a receipt. A2A can review multiple explicitly authorized books, with personal shelf results first.

## Listen from where you left off

On Mac, start listening at the current passage. The page follows the voice. Browse another chapter, jump back to the playback position or change voices without losing your place.

![The same chapter of Alice open in the native Mac reader and on iPhone with listening controls](docs/readme-media/reading-on-mac-and-iphone.webp)

[iPhone & iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/en/beta#macos)

[**Mac reader**](app/brand-assets/product/reading-room-900.webp) · [**iPhone listening**](app/brand-assets/product/ios-listening.webp) · [**Web parallel reading**](app/brand-assets/product/web-translation.webp)

<details>
<summary>Narration options, trial notes and pricing</summary>

Listening is one of my favorite parts of Leafhour. Thanks to the Seed team at ByteDance. The pauses and delivery in the short Chinese and English passages I tried with Seed TTS 3.0 genuinely surprised me. They had much of the natural quality I like in ElevenLabs.

The Volcengine mainland China console showed **CNY 1.50 per 10,000 billable characters** for Seed TTS 3.0 when I tried it. The Eleven v4 Turbo API lists **US$0.40 per 10,000 billable characters**. The providers count characters differently, and the cost depends on the text, model and plan. [Seed trial notes](docs/verification/2026-12-03-seed-online-listening.md) · [ElevenLabs API pricing](https://elevenlabs.io/pricing/api)

- **Online narration.** Instances configured for Seed TTS 3.0 can offer it for eligible books. Leafhour also integrates online voices from Qwen, MiniMax and ElevenLabs. The available voices depend on the platform and server configuration. [Online narration](docs/natural-narration.md)
- **On-device narration on Mac.** Apple silicon Macs running macOS 15 or later can download **Qwen3-TTS 0.6B** or **1.7B** and synthesize offline. Both sounded good to me. You can also use system voices or connect a speech server running on the same Mac. [Mac listening voices](apps/macos/README.md#listening-voices)

</details>

## Choose a different agent on Mac

Leafhour’s built-in reading agent runs on the official **DeepSeek Harness (DSH)**. The macOS reading conversation can also run **Codex CLI, Claude Code, Pi or OpenCode** installed on your Mac. Pick the executable in **Settings → AI Engines** and run **Test and Connect**. The connected engine then appears in the conversation.

Leafhour supplies the current passage, your question and relevant turns from that engine. The CLI’s configured provider determines the model and usage. [Mac AI engine setup](apps/macos/README.md#ai-engines) · [Built-in conversation scope](docs/reading-chat-scope.md)

## Connect your own agent

I often use **Pile In** to talk to my Leafhour library about books. There are two ways to connect your own agent.

- **MCP gives an agent book tools.** Read the table of contents and chapters, search the original text, and retrieve quotes linked to the passage. Connect to `https://leafhour.com/api/mcp` with OAuth or use the local stdio adapter. Hosted grants are per book, read-only by default, and revocable. [OAuth setup](docs/mcp-oauth.md) · [Local stdio](docs/mcp-reading.md) · [Leafhour reading skill](skills/leafhour-reading/SKILL.md)
- **A2A (Agent-to-Agent) hands Leafhour a reading task.** The local gateway can look up chapters, revisit authorized notes, or gather evidence across chapters. The result links back to the book. With separately configured account access, a task can also turn questions and passages into a rereading plan and save it to the library. [A2A setup](docs/reading-a2a.md) · [Rereading plan walkthrough](docs/verification/2026-12-04-reading-plan-eval.md)

Try giving the agent a specific task.

> Find the questions I asked about how rules shape choices in two books I read last month. Compare the original passages, make a 30-minute weekend rereading plan, and save it to Leafhour.

<details>
<summary>MCP tool reference</summary>

The connection and reading tools include `reader_get_connection`, `reader_get_manifest`, `reader_get_context`, `reader_get_chapter` and `reader_search`.

Additional tools depend on the transport and grant. See the [stdio](docs/mcp-reading.md) and [OAuth](docs/mcp-oauth.md) guides for `reader_get_notes`, `reader_get_reading_activity`, `reader_get_annotations`, `reader_add_highlight`, `reader_add_annotation` and `reader_add_comment`. See [reading-agent interoperability](docs/reading-agent-interop.md) for cross-chapter evidence and local A2A.

</details>

## Project and license

[Screenshots and press kit](docs/design/leafhour-promotion/README.md) · [Catalog and source editions](docs/world-catalog.md) · [iPhone/iPad source](apps/ios/README.md) · [macOS source](apps/macos/README.md) · [Security](SECURITY.md)

Leafhour’s code is licensed under [AGPL-3.0](LICENSE). Each catalog edition has its own source and rights information. Your private books and reading records are stored separately from the source repository.

<p align="center"><img src="app/brand-assets/leafhour-mark.svg" width="60" height="60" alt=""></p>

<h1 align="center">Leafhour</h1>

<p align="center"><strong>An open-source reading agent for the books you want to finish.</strong></p>

**English** | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md)

Bring your own book or pick a classic. Ask about the line that stopped you, open the passage behind the answer, and keep reading. Save what you thought in your own words.

[**Read Alice on the Web**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=en) · [iPhone & iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/en/beta#macos) · [Run locally](#running-locally) · [Promotion kit and screenshots](docs/design/leafhour-promotion/README.md)

![Leafhour’s Web reader with the Alice passage on the left and the agent’s answer and source on the right](docs/readme-media/reading-agent.webp)

[**Download the screen recording**](docs/readme-media/reading-agent.mp4?raw=true) · English interface, scripted sample answer. The passage, tool calls and citation navigation are from the running app.

<details>
<summary>Play the demo inline</summary>

![Screen recording of selecting the line, asking the agent, checking its sources and returning to the answer](docs/readme-media/reading-agent-demo.webp)

</details>

## From a question back to the book

> Why does Alice wish the book had pictures and conversations?

Select the line in *Alice’s Adventures in Wonderland* and send it with your question. Leafhour shows what the agent consulted. Open **Lookups and sources** to see the quoted text, then follow the citation. From there, return to the same answer or stay on the page and read on.

Ask in the book conversation to compare passages across chapters. The agent reads the relevant passages as needed, within the current book by default. [Conversation scope and sources](docs/reading-chat-scope.md)

The Alice excerpt is open to everyone. Sign in on leafhour.com to ask the agent and save your reading.

## Make the book yours

- **Read across languages.** Switch between the original and the translation, or put them side by side. Literal and interpretive translations have their own drafts. See [reading languages and display](docs/reading-preferences.md).
- **Listen where you left off.** Follow the text while listening and come back to the passage. Download chapters for offline reading. See [offline reading](docs/verification/2026-10-29-offline-reading-cache.md) and [listening](docs/natural-narration.md).
- **Keep your own words.** Save highlights and notes that lead back to the source. Browse them across books and export your records. See [My Notes](docs/reading-journal.md) and [library export and restore](docs/library-portability.md).

![The same chapter of Alice open in the native Mac reader and on iPhone with listening controls](docs/readme-media/reading-on-mac-and-iphone.webp)

[**Mac reader**](app/brand-assets/product/reading-room-900.webp) · [**iPhone listening**](app/brand-assets/product/ios-listening.webp) · [**Web parallel reading**](app/brand-assets/product/web-translation.webp)

## Connect your own agent

Connect via [MCP with OAuth](docs/mcp-oauth.md) at `https://leafhour.com/api/mcp`, or use the [local stdio adapter](docs/mcp-reading.md). You choose the book and the permissions, and can revoke access. The hosted connection starts read-only. The [Leafhour reading skill](skills/leafhour-reading/SKILL.md) gives compatible agents a workflow for reading and citing sources.

<details>
<summary>MCP tool reference</summary>

The connection and reading tools include `reader_get_connection`, `reader_get_manifest`, `reader_get_context`, `reader_get_chapter` and `reader_search`.

Additional tools depend on the transport and grant. See the [stdio](docs/mcp-reading.md) and [OAuth](docs/mcp-oauth.md) guides for `reader_get_notes`, `reader_get_reading_activity`, `reader_get_annotations`, `reader_add_highlight`, `reader_add_annotation` and `reader_add_comment`. See [reading-agent interoperability](docs/reading-agent-interop.md) for cross-chapter evidence and local A2A.

</details>

## Running locally

Use Node.js 22, version 22.13 or newer.

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

Open [the local reading room](http://127.0.0.1:8330/library). You can read the bundled classics and import PDF, EPUB, TXT and Markdown without an AI key. Scanned PDF pages can use configured OCR with permission. EPUB follows the book’s embedded reading order. See [book import](docs/book-upload-reading.md) for file limits and original storage.

For the reading agent and AI translation, create `.env` from [`.env.example`](.env.example) and set `DEEPSEEK_API_KEY`. See [configuration](docs/configuration.md), [local data and backups](docs/local-instance.md) and [self-hosting](infra/linux/README.md). Run `npm test` to check the project.

## Project and license

[Catalog and source editions](docs/world-catalog.md) · [iPhone/iPad source](apps/ios/README.md) · [macOS source](apps/macos/README.md) · [Security](SECURITY.md)

Leafhour’s code is licensed under [AGPL-3.0](LICENSE). Each catalog edition has its own source and rights information. Your private books and reading records are stored separately from the source repository.

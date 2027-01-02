# Leafhour for macOS

Leafhour is a SwiftUI and AppKit reading room for macOS 14 and later. The app uses the existing Leafhour account and reading APIs, its own login Keychain item, and separate on-disk libraries for the device and each signed-in account.

## Build and run

Use Xcode Command Line Tools and the repository's Node.js version. Install the repository dependencies with `npm ci` before packaging the bundled editions. Run these commands from the repository root.

```sh
apps/macos/build-app.sh
open build/macos/Leafhour.app
swift test --package-path apps/macos
```

The local build is signed ad hoc. Xcode users can also run `xcodegen generate --spec apps/macos/project.yml` and open the generated project.

The downloaded app checks the macOS release listed on leafhour.com and shows a download link in the library sidebar when a newer version is available. Choose **Leafhour → Check for Updates…** to check now.

To update a local Leafhour Git checkout from the Mac app, select its folder under **Settings → Source Updates**. Debug builds initially use the checkout they were built from. Leafhour checks on launch and every five minutes. When the current branch can fast-forward to its configured upstream, click **Update Source** in the lower-left corner of the library to update the checkout. Commit or stash changes to tracked files first, and rebuild the app to run the updated code.

The Mac opens the library on disk first. If a login is saved in the Keychain, Leafhour opens that account’s local library while it checks the session and refreshes the cloud shelf. A connection failure leaves the saved books available. If the server rejects the session, Leafhour closes the account library and opens the device library. The account’s files and reading records stay on disk.

The Classics shelf includes public-domain reading editions of *Alice’s Adventures in Wonderland*, *Meditations*, and *Walden*. The original Project Gutenberg files and license notices are bundled. Leafhour saves PDF, EPUB, TXT, and Markdown imports on this Mac first. When signed in, **Import and Sync Book** adds the book to the cloud library in the background. The book is readable on this Mac while sync runs or waits for a retry. Choose **Import on This Mac Only** from the import menu to keep an original on this device. When a cloud book has a saved copy, Leafhour opens it from disk. The first opening of a cloud-only book fetches the requested chapter, which remains readable offline. Choose **Save for Offline Reading** for a complete text copy and available translations, or **Open current edition** to fetch a newer edition. Mac system voices can read the original and available translations offline.

Open **Reading Appearance** in a book’s toolbar to preview nine paper options, including **System**. Open **Reading Atmosphere** beside it to choose a scene, show its photo in the page margins, or mix nature sounds with the original instrumental score. The two audio layers have independent volume sliders and play offline. Background sound starts on request and stops when narration begins or when you return to the shelf. Optional backdrops, the selected scene, and sound levels are saved on this Mac. [Local verification](../../docs/verification/2026-12-04-macos-reading-atmosphere.md)

## Reading and page turns

Press **?** in the text, click the keyboard in the toolbar or choose **Reading → Reading shortcuts** (⌘/) to see shortcuts for the current layout. Change the layout under **Reading Appearance → Layout**.

| Key | Scroll | Pages (default) | Focus |
| --- | --- | --- | --- |
| Space or Page Down | Next screen | Next page | Next screen |
| Shift–Space or Page Up | Previous screen | Previous page | Previous screen |
| ← / → | Previous / next screen | Previous / next page | Previous / next sentence |
| ↑ / ↓ | Scroll a little | Previous / next page | Previous / next paragraph |

With the text active, press ⌥⌘← or ⌥⌘→ to change chapters, ⌥⌘1 for contents, ⌘F to search or ⇧⌘I for immersive reading. Move the pointer to the top to reveal the toolbar. Close side panels to return to keyboard reading. In Pages, horizontal trackpad gestures and the outer margins also turn pages. Page curl is the default. Choose Slide, Fade or None under **Layout**. Reduce Motion disables the transition.

New books open in Pages. A saved layout takes precedence. In **Reading Appearance**, choose Automatic, Single page or Facing pages. Automatic uses two pages when the window and type size allow. Each press advances one visible spread. The outer numbers identify individual pages within this chapter. A narrow window falls back to one page. Parallel reading keeps the original and translation paired.

Use **Translation → Parallel** with **Two Columns** to read two languages side by side. Drag the center gap to adjust the split or double-click to reset it. **Compare** has the same width control and independent type size and ink intensity for each language. The window can temporarily limit a split or stack the text to keep it readable. The Mac remembers these additional settings locally for each book and account. The original PDF view keeps PDFKit navigation.

Hover highlights a pair of passages. When both texts have the same number of detected sentences, the reader can also highlight the same sentence number in each. This is a reading aid and may not match translated sentence boundaries. Hold Option over a passage for a short preview of a saved translation. This gesture does not order a translation.

Page numbers apply to the current layout and chapter. Remaining time is an estimate from source length, separate from recorded reading time. Turning a page by hand while listening lets audio continue without moving the reader back. Use the player's location button to resume following.

Press **⇧⌘P** to pause or resume narration. Space turns pages in the text and controls playback on the shelf or in the floating player. Open the floating player from the playback bar or **Window → Show Listening Window**. Closing the floating player keeps playback going, and the window stays hidden until you open it again.

Use **Voice** in the listening bar to choose a Mac voice, a local model, or an online model available for the current book and text language. Signed-in readers can choose online voices in cloud books and in the bundled classics. The classics request verified catalogue passages and keep their reading position in the local copy. Changing the voice keeps the text layer, the last verified playback position, and the current play or pause state. The page follows playback by default and marks the current line in the margin. Use **Follow Along** to browse independently, then choose **Resume Following** to return to playback. Online audio may need time to prepare. When a model provides only clip-level timing, the app resumes from the last verified clip position.

## My Shelf and reflections

**My Shelf** opens first. Signed-in readers can browse public editions in **Community Picks** and choose **Add to My Shelf**. Adding a book requires a connection. Older shelf snapshots keep their existing books visible until the server supplies membership information.

Choose **Worth Revisiting** on a passage, selection, reading note, or completed book chat answer. In an original PDF, select a single continuous range on one page with a matching text layer. For cloud books, expand **Reading Notes → Highlights and AI Annotations** to load saved sources. You can keep an excerpt without writing anything, or select just part of an AI answer. **My Reflections** in the library sidebar searches across books. Open it from **Reading Notes** to see only this edition. Reveal earlier thoughts when ready, append a dated entry, or export the current results as Markdown. **My Words Only** includes your full saved writing history. The other export choices add sources and optionally AI excerpts.

Drafts stay in the current profile on this Mac. Reflections on local copies without a cloud identity, including bundled classics, stay local. Saved changes to cloud editions queue offline and retry in the same account. You can also choose **Retry** in **My Reflections**. A missing source or changed edition does not erase saved writing or link it to a similar passage.

## Publish an update

Run `apps/macos/publish-release.sh /path/to/Leafhour.dmg [release-notes.md]` from the Git checkout after signing and notarizing the app and disk image. The image carries `LICENSE.txt` and `SOURCE.txt` with the build commit and source tree. The official publisher uses the existing GitHub and VPS operator access.

The command checks the signing identity, notarization, signed bundle version and source tree. It verifies the published GitHub tag and re-downloads both assets before promoting the Mac channel. It then reads back the website download redirect and the legacy `/release.json` used by installed clients. Running the same command again reuses verified assets and resumes channel publication.

## AI engines

Open a book and press **⌘J** for the reading conversation. To add **Claude Code**, **Codex**, **Pi**, or **OpenCode**, find it in **Settings → Reading Engines**, choose an executable and optional model, then select **Test and Connect**. This sends a short sample prompt to the configured provider. After a verified reply, the engine appears in the conversation footer. Changes to the executable or model require another connection test. Messages to a local engine include the current passage, question, and relevant turns from that engine. Usage depends on the CLI’s model provider.

In **My Shelf**, click the leaf to see discussion points from your recent reading when the account allows Reading AI and access to reading records. Click a discussion point to put it in the draft. Press **Return** to send and open the conversation in the resizable right sidebar. Switch between **Book Details** and **Conversation** there.

Choose Leafhour, Codex, Pi, or Claude Code from the composer. The library and book engine choices are saved separately. Local CLIs send the question and selected tool results to their configured providers. To save a rereading checklist, ask explicitly to save it. The saved card appears after the Mac reads the plan back from the account. Expand it to read the steps and minutes, or open it in Reading Plans.

For **Codex (ACP)**, install the [Codex ACP adapter](https://github.com/agentclientprotocol/codex-acp#installation) and sign in to Codex using its file-backed login. In **Settings → Reading Engines**, choose **Codex (ACP)**, select the `codex-acp` executable, and select **Test and Connect**. Choose it in the library conversation footer. Tool activity appears as the engine searches reading questions, checks citations, and saves plans.

The conversation panel displays available cloud citations and suggested follow-up questions. Source links for the current edition return to the cited passage. The app keeps local drafts and records the original request before a potentially billable cloud submission so recovery can use the same request.

## Verification on December 3, 2026

- In the signed local app, opened *Alice’s Adventures in Wonderland*, navigated chapters, started and paused the Mac narrator, and received a real Codex answer quoting “pictures or conversations” from the public-domain text. Relaunched the app and resumed the same chapter. The native password form and its email-code fallback were inspected in the running app.
- The desktop suite exercises password sign-in and account isolation, chapter-first cloud opening and resume, cloud reply streaming with citation and follow-up, offline import, and CLI process input, output, and cancellation. The cloud endpoints and non-Codex CLI replies in this suite use isolated fixtures.
- The shared native core suite ran 531 passing tests and skipped two. The desktop suite passed five tests. The Web build and the six CI-planner tests passed. Two existing macOS operations tests could not open a local socket in this session.
- Production sign-in and a production Leafhour AI reply remain unverified. The configured test credential could not be read in this session. Claude Code and OpenCode launched from the native app and returned no model reply. Claude Code reported no local login. OpenCode 1.4.11 was installed. Pi was unavailable in the executable locations checked.
- The voice-switching build passed 56 macOS tests. In the signed local app, the Chinese voice panel opened above the listening bar, showed the English voice regions and the online-model entry, and switched to Daniel while paused at the same place in *Alice’s Adventures in Wonderland*. Isolated audio fixtures covered automatic Seed narration, selecting Qwen at a nonzero source offset, and fallback when online audio is unavailable. Production model playback was outside this check.
- The bundled-classics update passed 57 macOS tests and produced a signed local build. The three packaged catalogue versions matched the live public reading manifests. An isolated audio test selected an online voice at a nonzero offset in a local copy with a repeated paragraph, requested the corresponding catalogue passage, and kept the local playback checkpoint.
- The build with both catalogue narration and local models passed 62 macOS tests. Two opt-in playback checks were skipped in that run.

### Listening voices

Open **Settings → Listening Voice** to choose a local default before starting playback, or use **Voice** in the playback bar to switch at the current position. **Online Models** lists models such as Seed TTS 3.0 for the bundled classics and eligible cloud books.

- **Qwen3-TTS 0.6B / 1.7B** run on Apple silicon with macOS 15 or later. The first playback downloads the chosen model from Hugging Face (about 1 GB or 2.2 GB, respectively). Leafhour loads one Qwen model at a time. Installed files are reused for offline reading, and the downloaded model files live in the Leafhour Application Support `ListeningModels` directory.
- **Custom Local Model** connects to a speech server you run on the same Mac. Set its URL, model identifier, and voice identifier. A base URL such as `http://127.0.0.1:8000` uses `/v1/audio/speech`. The server must accept the OpenAI-compatible JSON request and return audio such as WAV. Leafhour sends the current listening segment to that loopback endpoint and rejects redirects. Any upstream connections made by that server are controlled by its own configuration.
- Local audio follows the visible original or translation and marks the generated text segment. Playback resumes from that segment when it has no word timing.

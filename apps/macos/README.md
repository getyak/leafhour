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

The Classics shelf includes public-domain reading editions of *Alice’s Adventures in Wonderland*, *Meditations*, and *Walden*. The original Project Gutenberg files and license notices are bundled. PDF, EPUB, TXT, and Markdown files can be imported from the Mac. Local imports stay on this Mac. Signed-in readers can open a cloud book directly at its current chapter and sync their reading position. The book’s context menu offers “Save for Offline Reading” for a complete text copy and the available translations. Cached chapters remain readable offline. The Mac system voice reads source text offline.

## AI engines

Open a book and press **⌘J** for the reading conversation. To add **Claude Code**, **Codex**, **Pi**, or **OpenCode**, find it in **Settings → AI Engines**, choose an executable and optional model, then select **Test and Connect**. This sends a short sample prompt to the configured provider. After a verified reply, the engine appears in the conversation footer. Changes to the executable or model require another connection test. Messages to a local engine include the current passage, question, and relevant turns from that engine. Usage depends on the CLI’s model provider.

The conversation panel displays available cloud citations and suggested follow-up questions. Source links for the current edition return to the cited passage. The app keeps local drafts and records the original request before a potentially billable cloud submission so recovery can use the same request.

## Verification on December 3, 2026

- In the signed local app, opened *Alice’s Adventures in Wonderland*, navigated chapters, started and paused the Mac narrator, and received a real Codex answer quoting “pictures or conversations” from the public-domain text. Relaunched the app and resumed the same chapter. The native password form and its email-code fallback were inspected in the running app.
- The desktop suite exercises password sign-in and account isolation, chapter-first cloud opening and resume, cloud reply streaming with citation and follow-up, offline import, and CLI process input, output, and cancellation. The cloud endpoints and non-Codex CLI replies in this suite use isolated fixtures.
- The shared native core suite ran 531 passing tests and skipped two. The desktop suite passed five tests. The Web build and the six CI-planner tests passed. Two existing macOS operations tests could not open a local socket in this session.
- Production sign-in and a production Leafhour AI reply remain unverified. The configured test credential could not be read in this session. Claude Code and OpenCode launched from the native app and returned no model reply. Claude Code reported no local login. OpenCode 1.4.11 was installed. Pi was unavailable in the executable locations checked.

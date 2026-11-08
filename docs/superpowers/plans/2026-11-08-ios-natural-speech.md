# Native natural speech implementation plan

> **For agentic workers:** Use superpowers:executing-plans for native integration; independent server and capture tasks may run with superpowers:dispatching-parallel-agents.

**Goal:** Deliver actual cloud book narration and polished held speech capture with reviewable real evidence.
**Architecture:** Reuse authenticated source-bound audio sessions; a server provider router adds natural voice IDs. Native playback bridges those sessions into ReaderSpeech. Capture feedback is independent.
**Tech Stack:** Node 22, SwiftUI/UIKit/AVFAudio/Speech, iOS 17+.
**Spec:** `docs/superpowers/specs/2026-11-08-ios-natural-speech-design.md`.

## Global constraints

Preserve unrelated dirty work. No provider keys in client/source/logs. Keep owner/book/version fencing, cancellation, bounded generation, original audio and transcript provenance. No paid CI or preview deployment. Use existing publishing only. Native worktree tools failed to locate the repository on their host; an isolated local Git worktree was created as fallback.

## Review focus

- Cancellation while session creation is awaiting must cancel by the original idempotency key.
- Account changes must prevent old audio from starting after download.
- Unicode and Markdown source/display differences must not play a different text.
- Pausing while preparing must not auto-play when preparation completes.
- Recognition or audio interruptions must preserve genuine words without duplicate send.

## Task 1: Server natural voice router

Files: new server natural-speech provider module and tests; media configuration, portal wiring, audio session content/cache metadata as necessary.
Interfaces: `naturalVoices` capability list and `natural-*` IDs; existing prepare/sessions/clips/requests cancellation endpoints. `nativePlainText:true` derives server-owned visible text, never accepts raw client speech text.
- [x] Write failing provider routing, source/owner, cache, cancellation and rendering tests.
- [x] Add router and source-derived native preparation, preserving existing Gemini behavior.
- [x] Run affected audio/provider/session/HTTP tests and a bounded actual provider sample; record factual success/failure without secret values.

## Task 2: Held recognition refinement

Files: ChatSpeechRecorder, ReaderQuickQuestion, ReaderVoiceCaptureBar and focused capture tests; new focused helper files as useful.
Interfaces: defaultable `inputLevel: Double` and recognition locale/context settings; keep `ReaderVoiceRecording` test doubles source compatible.
- [x] Reproduce/pin capture policy, locale, levels and finalization/cancellation behavior.
- [x] Implement real level feedback and refined recognition without changing ordinary chat or ownership semantics.
- [x] Run appropriate unit tests; coordinate simulator/build use with the main agent.

## Task 3: Native cloud playback

Files: new source-scoped cloud narration client/player, ReaderSpeech, listening settings and ReaderScreen, focused native tests.
Interfaces: consume Task 1 capabilities, exact server clip text and authenticated bytes; use system speech when selected/offline. Do not infer word timing from character proportion.
- [x] Write failing source validation and cancellation tests, then implement.
- [x] Wire cloud voice choices, preparation state, pause/resume/speed and honest errors into the existing player.
- [ ] Build, test and observe actual generated audio playing through the native UI.

## Task 4: Review and delivery

- [x] Review complete diff independently, resolve material findings with regressions.
- [x] Run required affected local checks and build; export copy inventory.
- [ ] Commit scoped work, push once, create PR, follow current-head CI to normal merge.
- [ ] Track existing publication without a manual bypass; report actual deployment/device limitations and present real audio samples.

## Execution record

Source/window, raw-audio digest and cancellation regressions passed; source-bound real-account HTTP generation and native actual-audio playback passed. Native visual inspection remains pending manual Mac unlock. See `docs/verification/2026-11-08-ios-natural-speech.md` for exact scopes; PR, hosted publication and physical-device stages are not inferred from local build success.

# Reader and voice responsiveness implementation plan

> **For agentic workers:** Use superpowers:subagent-driven-development. This user explicitly requested independent sub-agents and autonomous implementation.

**Goal:** Resolve the four reported native reader interaction problems and provide reviewable evidence.

**Architecture:** Preserve the existing native reader, playback owner and voice retention pipeline; bound expensive projection work and make recording state visible in a separate overlay.

**Tech Stack:** SwiftUI/UIKit, Observation, AVFoundation, Speech, XCTest; iOS 17+ with SDK-guarded iOS 26 glass.

**Spec:** ../specs/2026-11-08-reader-voice-responsiveness-design.md

## Global constraints

- Shared checkout has an isolated task branch; preserve unrelated output and all other worktrees.
- Only the root agent runs native build/test operations, serially with two build jobs. Local guard commands are absent; use a task-specific artifact directory and existing Leafhour Navigation QA simulator without erasing data.
- Isolated DEBUG app identity: org.leafhour.reader.voice.testing. All source content is synthetic. No account login or paid services.
- Navigation agent owns ReaderBottomBar; listening agent owns ReaderListening/ReaderSpeech and lifecycle work; voice agent owns quick-capture/recorder/bar/composer. Root integrates ReaderScreen overlay, test fixture, UI regression and delivery documentation.
- One consolidated PR after local verification and independent review; wait for CI gate before normal merge. No preview deployment or direct production action.

## Review focus

- Large-book tail lookups must not rescan the book during view updates.
- Hidden/cancelled projections must never publish stale rows or revive a destination.
- Exit must not lose unsaved state/time when writes fail or the anchor changes.
- Releasing while permission UI is open must not start a late recording.
- Cancelling finalization must not submit a late transcript or leave an unowned recording.

## Tasks

- [x] Establish the current baseline and retain test receipts; add focused regression tests before implementation where behavior is testable.
- [x] Navigation: disable outer glass interaction and add local press feedback, preserving layout/hit targets; verify hold and drag-out on native UI.
- [x] Listening/exit: eliminate repeated book scans and synchronous chapter projection, suspend hidden work, keep persistence gates; verify large synthetic books, invalidation, quick switches and exit.
- [x] Voice: real-time cancel arming, visible capture bar, safe finalization cancellation and unchanged retention; verify state machine and final transcript behavior.
- [x] Integrate root overlay and native UI tests, regenerate the project only after new files settle, then run core/app/UI checks serially.
- [x] Independently review all task diffs and resulting screens, resolve findings, record real metrics and scores with limitations.
- [ ] Run affected repository checks, commit/push one branch, create/attach PR, follow CI to merge, restore local main, distinguish source/Apple/device states.

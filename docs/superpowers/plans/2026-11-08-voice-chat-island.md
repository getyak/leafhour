# Voice Chat and listening island implementation plan

> Execute inline with `superpowers:executing-plans`; review the final diff independently.

**Goal:** Make reader voice ordinary asynchronous Chat input and stabilize history and playback controls.
**Architecture:** Extend existing durable conversation drafts with a serialized outgoing voice queue. Reuse original retention and exact-request retries. Stabilize scroll anchors and the reader control's initial touch lifetime. Move expanded widget content below the camera.
**Tech Stack:** SwiftUI, UIKit, ActivityKit, existing OfflineLibrary and CloudLibraryClient.
**Spec:** `docs/superpowers/specs/2026-11-08-voice-chat-island.md`.

## Constraints and review focus

Keep account/book/version isolation, original audio, source quotes and unrelated composer drafts. Do not submit interrupted retain-only captures. Retry must keep the original request ID. Recovery after termination must retain the queue. No new paid CI capacity or preview deployment. Physical microphone and camera-cutout acceptance are separately recorded.

## Tasks

- [x] Add regressions for capture during an outstanding answer, queued persistence, single submission and camera-safe/history layout.
- [x] Implement the voice outbox and ordinary message presentation, with explicit inline failures and no supplementary-text/cancel card.
- [x] Retain the AI control from touch-down and stabilize history geometry/true end marker.
- [x] Bound compact island content and put expanded identity/actions below the camera.
- [x] Run affected native tests, native build and source contracts; inspect actual screenshots and review the complete diff.

Remote delivery follows the repository's existing authorized PR/CI/merge workflow. The PR and workflow receipts are the authoritative remote state; source merge, TestFlight processing and device acceptance are reported separately. Local implementation evidence is in `docs/verification/2026-11-08-voice-chat-island.md`.

## Audio-handoff follow-up

- [x] Reproduce old recognition cleanup deactivating newer Chat audio and old book cleanup affecting a voice player.
- [x] Reproduce a retired newer intent allowing old auto-resume, and a superseded preparation activating the session.
- [x] Bind recorder/player activation and cleanup to a lease, persist the intent revision after release, and bind book resume to the originating capture.
- [x] Run the complete native and scoped UI regression receipts on the isolated task simulator; retain every failed/interrupted candidate separately from the final results.

The same authorized remote-delivery workflow above publishes this follow-up to the existing PR.

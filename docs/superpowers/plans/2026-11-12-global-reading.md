# Global Reading Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep AI lookup prose quiet, name AI directly, and provide one global reading action with a reliable return.
**Architecture:** Extend the existing immersion owner and persistent dock. Let the conversation owner retain its own open state and draft while suspended.
**Tech Stack:** Existing browser JavaScript, CSS, native fullscreen and Node test runner.
**Spec:** `docs/superpowers/specs/2026-11-12-global-reading-design.md`

## Global Constraints

No dependency, model request, paid capacity, iOS feature or deployment changes.
Use existing account/book guards, layout anchor, conversation close/open and
copy export/lint. Keep human copy-review history unchanged.

## Review Focus

- Fullscreen denied or unsupported: layout and exit remain usable.
- Exit while browser entry is pending: a late native entry cannot trap the user.
- Narrow conversation closure: inert state and browser history are released.
- Return after navigation/disposal: do not reopen a different reader or account.
- Wide pagination and locale changes: retain anchor, draft and control identity.

## Tasks

- [x] Change existing UI regressions to require concrete failure receipts inside
  collapsed evidence, with no generic warning or empty disclosure; observe red,
  remove the paragraph, and verify green. Rename AI entry/header via catalogs.
- [x] Add failing immersion/controller tests for explicit global entry, native
  denial, pending exit, browser exit and cleanup. Extend
  `mountReaderImmersion` with `toggleReading`, `exitReading`, `isReading` and
  `onReadingChange(active)`, wire the dock and existing exit owner, then verify.
- [x] Add conversation regressions for suspend/restore without changing drafts
  or saved expansion, stale reader guards and quiet initial expansion. Expose
  `setImmersive(active)` from the existing conversation owner and integrate it.
- [ ] Verify affected reader/UI/locale/copy/release checks, inspect real browser
  interactions and screenshots, obtain fresh review, then push one consolidated
  PR and follow its current-head CI through normal merge. Preserve unrelated
  work and report publication separately.

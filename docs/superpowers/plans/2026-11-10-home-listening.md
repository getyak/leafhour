# Homepage Listening Implementation Plan

> **For agentic workers:** Use `superpowers:executing-plans` for inline implementation and one final independent review.

**Goal:** Let visitors hear real prepared narration and understand how listening and saved translations fit their reading room.

**Architecture:** Keep the shared HTML and authored four-language rows. Native audio provides progressive playback with no account/model dependency; the existing homepage enhancement handles lifecycle pause. Reuse the existing public CSS build and source allowlist.

**Tech Stack:** HTML, CSS, JavaScript modules, Node 22, existing public build.

**Spec:** `docs/superpowers/specs/2026-11-10-home-listening-design.md`

## Global Constraints

- No provider generation, credentials, private content, autoplay, or eager audio download.
- Retain four public locales, native controls, reduced-motion support, and separate original/translation ownership.
- Only four verified complete opening chapters may be described as prepared; Walden remains incomplete.
- No new deployment path or changes to an in-flight iOS release.

## Review Focus

- A browser without JavaScript still has a usable audio control.
- Hidden/private pages and page departure stop preview playback.
- The real audio transcript and checksum remain bound to the saved public source.
- Long translated headings and narrow screens remain readable without overflow.
- Website copy does not imply cross-device position sync or ready audio for the whole catalog.

### Task 1: Real audio and honest presentation

**Files:** `app/home.html`, `app/home-experience.mjs`, `app/home-experience-copy.mjs`, `app/home-experience.css`, `app/brand-assets/audio/`, `tests/home-experience.test.mjs`, `release-files.json`.

**Interfaces:** Retain `mountHomeExperience(root, win)` and its cleanup function. Native `[data-home-audio]` is the only sample player; authored HTML owns its controls and source.

- [x] Replace the old system-voice test with lifecycle checks for the native recorded sample; observe the failure.
- [x] Reuse the saved Alice paragraph, bind its public provenance and transcript, replace the continuity section, and update the hero/listening/book/translation copy in all locales.
- [x] Remove system speech synthesis; pause the native preview on hide, departure and disposal.
- [x] Run homepage tests, public build, copy checks and release policy. Inspect real playback, no-JS, reduced motion, night and responsive layouts.
- [ ] Record actual verification, independently review the complete branch, commit and push once, wait for CI before normal merge, update local main and report publication separately.

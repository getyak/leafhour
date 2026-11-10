# Global Listening Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans in the current session. Steps use checkbox syntax for tracking.

**Goal:** Keep listening alive across navigation with a persistent, collapsible player and silent relaunch recovery.

**Architecture:** A root-owned ListeningPlayback retains the active session and speech engine. Scoped OfflineLibrary persistence records resumable book identity and voice/speed while ReaderState owns the precise listening checkpoint. UIKit reserves the native player's measured height without duplicating keyboard ownership.

**Tech Stack:** SwiftUI Observation, UIKit, AVFAudio, LeafhourCore, XCTest.

**Spec:** docs/superpowers/specs/2026-11-10-global-listening-design.md

## Global Constraints

- iOS 17 minimum, no new dependencies or provider fallback.
- Preserve unrelated dirty project settings in the primary checkout.
- No automatic speech or cloud generation during restoration.
- Account-owned durable state and source fingerprint validation remain required.
- Follow current resource and shared simulator admission rules.

## Review Focus

- An old reader disappearing after book replacement must not stop the new player.
- Retained playback must keep sync ownership and avoid duplicate session writers.
- Delayed profile restore cannot adopt another account's audio or overwrite newer listening intent.
- Keyboard and accessibility text sizes must reserve real control height.
- Explicit stop and book removal must not resurrect a player on relaunch.

### Task 1: Scoped restoration state

**Files:** LeafhourCore/Sources/LeafhourCore/ListeningResume.swift; LeafhourCore/Tests/LeafhourCoreTests/ListeningResumeTests.swift.
**Interfaces:** OfflineLibrary.listeningResume() and saveListeningResume(_:); ListeningResume validates local book/source identity and finite speed.
- [x] Write tests for profile isolation, round-trip, clear and source replacement; run and observe missing API failure.
- [x] Implement atomic scoped persistence and validation.
- [x] Run the focused core tests and record results.

### Task 2: Retained playback and navigation

**Files:** Leafhour/ListeningPlayback.swift; Leafhour/LeafhourApp.swift; Leafhour/ReaderSpeech.swift; Leafhour/ReaderScreen.swift; Leafhour/ReaderListeningPanel.swift; LeafhourAppTests/ListeningPlaybackTests.swift.
**Interfaces:** ListeningPlayback owns session/speech, adopts only explicit starts, restores silently and exposes stop/reset; LibraryModel presents retained listening sessions and retains their sync leases.
- [x] Write lifecycle tests for return, replacement, stop, silent restore and obsolete-account responses.
- [x] Implement shared ownership, independent navigation and saved restoration.
- [x] Run native focused lifecycle and existing speech/Now Playing tests.

### Task 3: Root player and delivery

**Files:** Leafhour/ListeningMiniPlayer.swift; Leafhour/RootTabPager.swift; Leafhour/GlobalChatScreen.swift; LeafhourAppTests/RootTabLayoutTests.swift; LeafhourUITests/GlobalListeningUITests.swift.
**Interfaces:** RootTabPager accepts optional hosted player; measured height contributes to page safe area above tabs or keyboard.
- [x] Add geometry and UI regressions for controls, capsule, tab navigation and relaunch.
- [x] Implement full bar, capsule, explicit stop menu and full-player routing.
- [x] Run affected checks, inspect native UI, request independent review, fix confirmed issues and update evidence.
- [x] Commit and open linked PR #389 / Linear GET-481.
- [ ] Current-candidate CI and normal merge are tracked by PR #389; this file records the pre-merge verification snapshot.

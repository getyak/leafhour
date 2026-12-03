# iOS listening, December 3, 2026

- `ReaderInteractionTests` exercised a synthetic HTTP 428 from the book-audio endpoint, checked the resumed sentence offset, and rejected a stale resume command after switching to system speech. The tests also checked that speech consent preserves the other grants and that the existing Seed alias resolves to one visible choice.
- `testCloudNarrationConsentAndVoiceChoicesStayInThePlayer` passed on the iOS 26.4 simulator. It checked that the reading page opens without a permanent play button, that the consent sheet can be canceled and reopened, and that accepting it reaches the next cloud audio request. It also checked the grouped selector and the single Seed choice.
- On the iOS 26.4 simulator, listening stayed active while playback controls were collapsed. The chapter's final translation cleared the expanded player at Accessibility XXXL in both portrait and landscape. The test scrolled in the transcript margin to avoid triggering native text selection. `ReaderPaginationTests` also checked that reader controls preserve the chapter's final line.
- The iOS Node checks passed (345 tests), including the 10 release metadata tests. The previous marketing version in App Store Connect was 0.14.0, build 227.

Verification used synthetic text and accounts in the simulator. Live-provider synthesis and physical-device playback are separate checks.

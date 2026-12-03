# iOS listening, December 3, 2026

- `ReaderInteractionTests` exercised a synthetic HTTP 428 from the book-audio endpoint, checked the resumed sentence offset, and rejected a stale resume command after switching to system speech. The tests also checked that speech consent preserves the other grants and that the existing Seed alias resolves to one visible choice.
- `testCloudNarrationConsentAndVoiceChoicesStayInThePlayer` passed on the iOS 26.4 simulator. It checked that the reading page opens without a permanent play button, that the consent sheet can be canceled and reopened, and that accepting it reaches the next cloud audio request. It also checked the grouped selector and the single Seed choice.
- On the iOS 26.4 simulator, listening stayed active while playback controls were collapsed. The chapter-tail check swipes on the transcript margin so that native text selection stays available in the text itself. `ReaderPaginationTests` checked that reader controls preserve the chapter's final line.
- The release metadata tests passed (10 tests). The previous marketing version in App Store Connect was 0.14.0, build 227.

These checks used synthetic text and accounts. They did not use a physical device or make new paid synthesis requests.

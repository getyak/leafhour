# GET-458 — choose how to read

Translation settings now use a target-language picker and three explicit actions: original, translation, bilingual. A translated action returns directly to the page, including when tapping the already selected mode. Comparison order and variant are secondary; Aa hides source size, contrast and spacing. Valid saved targets remain unchanged; opening a conflicting target chooses a different preferred language without starting generation.

Explicit following waits for both local/remote cache refresh and a current viewport. Refreshing remains distinct from a stopped generation. Closing, backgrounding and source/language/identity changes retain cancellation and pending-request recovery. Preparing translation shows a small leaf in quiet reading, with static Reduced Motion behavior.

## Local evidence, 2026-11-09

- Core: `BookLanguageSettingsTests`, 12 passed, 0 failed. New resolver test first failed because the resolver was absent, then passed.
- Native App: `TranslationFollowingAppTests`, 5 passed, 0 failed. Includes real paused chapter refresh, a cached first paragraph, no generation during refresh, and only the uncached second paragraph generated afterward. All transport is synthetic.
- Native UI: `ImmersiveReaderUITests/testTranslationModeReturnsDirectlyAndComparisonAdjustmentsStayCollapsed`, 1 passed, 0 failed on the existing Primary iPhone, iOS 26.5, Xcode 26.6. Uses the existing allowlisted synthetic fixture bundle, never real book/model requests.
- First native attempt: App tests passed; UI stopped before the reader because the ordinary bundle did not activate fixtures. Second attempt: disclosure-group identifier inheritance hid individual slider identifiers. Both failures are retained; the final attempt fixes the fixture selection and inherited identifier, and passes.
- Independent review found and corrected refresh/start races, selected-mode restart, and hidden/overlapping preparation feedback. No new P0/P1 remains in the final review.
- Source checks: `git diff --check` passed.

[Expanded comparison controls](comparison-controls.png) show invented fixture text only. Aa is collapsed by default.

PR CI, merge, Apple processing, real-account continuity, VoiceOver interaction and physical-device acceptance are separate stages; this local record does not claim them.

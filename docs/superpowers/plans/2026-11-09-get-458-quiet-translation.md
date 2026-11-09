# GET-458 quiet translation controls

**Goal:** Choose a target language and one of original, translation or bilingual, then return directly to reading.
**Spec:** https://linear.app/getyak/issue/GET-458
**Architecture:** Keep existing per-book settings, real translations and bounded translation service. Native pickers replace text entry. Explicit translated-mode selection arms following, which waits for a freshly validated viewport after reflow.
**Stack:** SwiftUI, LeafhourCore, XCTest.

## Constraints and review focus

- Preserve valid saved language choices and existing translated text; resolve a same-language target using preferred system languages only when opening translation settings.
- No model work from opening settings, changing language, typography or reflow alone. A translated-mode tap is the explicit start action.
- Missing identity, source text, foreground or current page must never widen scope or generate.
- Closing, source mode, account/source/language changes and background revoke work; uncertain transport retains original recovery request.
- Secondary comparison layout, variant and Aa controls remain available on reopening, with Dynamic Type and native controls.

## Sequential implementation

- [x] Add and test a locale-aware, non-conflicting target resolver in `BookLanguageSettings.swift` and `BookLanguageSettingsTests.swift`.
- [x] Replace `ReaderBookLanguageChoices` with a picker and `TranslationDisplayChoices` with three modes and collapsed comparison adjustments.
- [x] Add explicit viewport-waiting start in `ReaderReadingContent` and verify that no requests start before a current page, cancellation works, and a stale page cannot be reused.
- [x] Simplify `ReaderPageTranslationPanel`; update the obsolete UI flow test to cover immediate return and collapsed controls.
- [ ] Run affected Core/App/Simulator checks, independent review, current-head CI, normal merge; record native release and physical-device gaps separately.

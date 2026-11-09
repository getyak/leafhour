# GET-435 — excerpt sharing

Source issue: https://linear.app/getyak/issue/GET-435

Excerpt sharing opens the actual image, with Page, Mark and Ink previews. Short excerpts default to Mark; longer excerpts default to Page. Content export grows with the complete text; card export retains the selected readable font size. Aa contains size, spacing and script-aware typefaces. Image and complete-text copy are available beside native sharing. Brand and QR are off initially; an excerpt QR requires a verified original-passage link. Existing raw theme identifiers and explicit, rights-gated whole-book gifting remain compatible.

## Verification

Synthetic fixtures only: no private book, account mutation, paid generation or provider claim.

- Native focused run: 18 BookShareCard tests passed; ReaderLayout ran 31 tests, 30 passed and one skipped because no selected private source exists in this dedicated test app. The skip is not acceptance of a private large document.
- Two native excerpt UI tests passed: actual text selection, paginated iOS edit-menu Share, final card preview, theme and typography controls, content mode and system image destinations. A subsequent focused UI test also passed complete-text copy and image copy, including an actual image in the pasteboard.
- Chat sharing regression passed separately, retaining explicit adjacent context and the existing frosted card treatment.
- Render cases include one Chinese sentence, two English sentences, about 200 Chinese characters, Japanese multiple paragraphs, and mixed scripts/emoji with a long synthetic title. CoreText assertions check the actual glyph faces; bitmap tests preserve complete graphemes, readable font size and explicit size-budget fallback.
- Account changes and stale asynchronous file preparation cannot export another account's payload. Authentication/token/home/gift URLs cannot silently become an excerpt QR.
- Independent review found no remaining actionable issue after the account recheck, context treatment and reader-focus fixes.

## Failures and fixes

The initial red test demonstrated the old default-on QR. Early UI attempts failed to find the paginated native edit menu; the helper now uses the real menu and its Forward button. After that, selecting Share exposed a real reader deadlock: updateUIView synchronously disabled UITextView while UIKit resigned first responder inside a SwiftUI graph update. A sampled main-thread stack identified this transition. Presentation changes now run on the next main turn and validate the current reader, owner and latest request. Regression tests verify deferred focus changes and reject stale cover requests after reopening. Both selection-to-share UI tests passed after this change; the retries alone are not the fix.

Logs and sample are retained locally under the registered GET-435 artifact. Final xcresults: Test-Leafhour-2026.11.09_13-22-19-+0800 and Test-Leafhour-2026.11.09_13-26-29-+0800. Durable copies of the logs and images are in ~/.local/share/leafhour-reading-evidence/get-435-20261109/. Screenshots here are synthetic native Simulator evidence, inspected before commit. Physical share destinations, social-feed appearance, VoiceOver and real-account continuity remain unrun.

![Mark preview](mark-preview.png)
![Typography and copy controls](type-and-export.png)
![Complete content export](content-export.png)

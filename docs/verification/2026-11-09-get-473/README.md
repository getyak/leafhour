# GET-473 — grouped question and answer

Global Chat and book marginal conversations use the same turn component. A question, its reply, images/status and its three follow-ups share one lightly outlined paper surface. Compact reader typography and follow-ups apply to both. Message ownership, individual selection, reactions, references and export remain unchanged.

Opening existing global history now places the latest exchange together. Empty initial loads consume that placement before the first submission, preserving the first streamed answer's normal follow behavior. An explicit saved-answer target and manual history browsing retain priority.

Validation on 2026-11-09, Xcode 26.6 / iOS 26.5, shared Primary iPhone:

- 30 ChatMarkdown app tests passed, including a new native-window regression for a growing first global reply after empty loading, existing long-answer placement, selected target, native CJK typography and accessibility measurements.
- Global chat keyboard/composer → direct submission → Markdown answer UI passed with the repository's allowed isolated `org.leafhour.get317.testing` fixture. An earlier UI attempt used an unlisted test bundle and failed before fixture shelf readiness; it did not exercise this feature.
- Independent review found an initial empty-history placement regression, fixed before the final run. Final review found no confirmed remaining P0/P1/P2.
- Copy export and whitespace checks passed. No account-owned reading records or model calls were used. Production, TestFlight and physical-device results are separate.

Native logs and xcresults: `/private/tmp/ai-test-leafhour-linear-continue-20261109.Qfud1o/` (`get473-final.xcresult`, `get473-ui.xcresult`).

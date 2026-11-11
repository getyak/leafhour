# Web reading sidebar — local design and verification

Date: 2026-11-11. Base: public `origin/main` at `66b61233`.

The initial request refined the web reader's AI surface locally. The user's
subsequent “更新到远程” authorizes commit, push and the normal reviewed PR
delivery. An iOS release remains outside this change.

## Design

At widths of 1,100 px and above, margin notes occupy a dedicated right column,
360–440 px wide. The book retains its own reading column and remains selectable,
scrollable, and keyboard accessible. Desktop page mode uses one text column.
The composer stays visible below the independently scrolling conversation.

The first authenticated desktop opening expands the sidebar without adding a
browser history entry or focusing the composer. A device preference remembers
explicit expansion or collapse. Narrow screens start with the book and open
notes as a drawer; containment and keyboard focus trapping apply there only.
The independent annotation explanation remains modal at every viewport width.

The guide shows its opening and AI draft attribution first. Reading method,
question, and scope details remain available under “Reading approach”. Existing
guide content, account boundaries, and generation policy are retained.

## Verification

- 274 related tests passed; zero failures, cancellations, or skipped tests.
- Checks cover the chat workspace, conversation, guide, shared chat UI,
  annotation UI, cleanup, pagination, tool focus, locale behavior, and reader
  bundle builds. The existing public asset size limits pass unchanged.
- `git diff --check` passed.
- Browser plugin unavailable; used the host's existing Playwright and Chrome.
- Rendered real conversation and guide components with isolated public-domain
  Tao Te Ching text and a clearly labeled sample conversation. No cloud account
  data or provider generation was used.
- Inspected 1512×982, 1100×800, 1099×800, 390×844, and a 390×360 short viewport.
  Verified independent scrolling, collapse/reload preference, draft retention,
  guide disclosure, responsive isolation, visible input actions, and absence of
  horizontal overflow. Also checked Japanese UI and night-theme colors.
- The component fixture produced no JavaScript errors, relevant console warnings,
  blank page, or framework error overlay.
- The full reader also booted with a local fixture backend and displayed the real
  source and sidebar without JavaScript errors or failed asset requests. This
  fixture does not implement the account-language synchronization service; its
  recovery notice is not a real-account acceptance result.

These results do not establish real-account model behavior, physical iPhone
keyboard behavior, Safari acceptance, or production deployment.

## Message surface refinement

The follow-up uses the user's supplied Grok screenshot for the dark outgoing /
light incoming contrast, with role-label restraint and nearby message actions
informed by `apps/ios/Leafhour/ChatConversationView.swift`. Leafhour retains its
paper palette, leaf mark, and green action details.

Outgoing messages sit to the right in ink-colored bubbles. Completed and
streamed replies use a softly tinted paper surface with 20 px corners. Visible
“My question” and repeated “AI” message headings are removed; accessible role
attribution and stored provenance remain available. The guide's draft attribution
retains its separate meaning. Copy becomes a small icon beneath the response,
with its accessible name and a 44 px target.

Latest refinement validation: 143 related tests passed, including the shared
chat UI, reader conversation, workspace, and fixed-budget reader builds.
Eight local browser checks passed: label treatment, reply surface, exact answer
copy, draft retention, mobile overflow, touch target size, streamed surface,
and streamed label treatment. Desktop, mobile, and night screenshots were
inspected. The isolated browser fixture produced no console errors or warnings.
The fixture's clipboard API was replaced for the copy check, leaving the host
clipboard untouched. No commit, push, or deployment was performed.

## Interactive settings and dock responsiveness

The earlier `/preview` was a component-only layout fixture: its settings-looking
button opened chat instead of a settings controller. It has been replaced with
the full reader and the actual settings controls, using the same isolated sample
backend. Existing preview URLs redirect to this interactive reader.

In the real reader, the old dock stayed against the viewport edge and was covered
by the expanded chat sidebar. Pointer hit testing landed on the chat send button
instead of settings. The dock now matches the horizontal controls shown in the
design and constrains restored/dragged positions to the reading area. The former
cartoon gutter no longer narrows the book, including on mobile.

The dock's broad mutation callback also scheduled placement for conversation
content that did not change any reading obstacle. It now filters those changes,
while retaining resize/layout/scroll handling and late audio-player observation.
A synthetic sequence of 12 conversation-text updates caused 12 dock-placement
frames before the fix and zero afterward. Idle observation did not show a
continuous animation loop. These counts are a local fixture measurement, not a
claim about real-device frame rates or all possible sources of lag.

Validation: 128 related tests passed, with no failures or skips. Two added
regressions failed before the implementation and passed afterward: unrelated
conversation updates must not reposition the dock, and a restored position must
remain reachable beside the sidebar. Reader bundle size checks passed unchanged.

The full-reader browser check exercised pointer and keyboard opening, repeated
open/close, actual 26 px prose rendering, paper-theme changes, focus return,
source-position retention, conversation-draft retention, and mobile touch/width.
No JavaScript errors or console warnings were recorded. The local fixture now
also implements the account UI-preference response contract, superseding the
earlier fixture-only account-language notice. No cloud account data was changed.

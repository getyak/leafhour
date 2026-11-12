# Global reading and quiet AI — verification

## Behavior

Generic incomplete-answer prose is removed from all four UI catalogs and the
answer renderer. Concrete failed/partial lookups remain inside the existing
closed evidence entry; stored activity facts and source-return links remain.
The AI entry and heading use AI; authored annotations and personal notes retain
their own names.

The persistent dock adds Immersion, including the single-book `/read` route
without an AI launcher. Entry closes AI through its existing owner, retains
the draft and current anchor, and hides persistent chrome. The visible exit,
Escape and browser exit restore the preceding layout. A denied/unsupported
native fullscreen request retains a usable page-level layout and exit.

The optional global controller is served with the existing dock module. Chat
suspension lives in the already independent workspace module. Existing locale
ownership and the 320 KiB reader-script budget remain enforced without changes.

## Local checks

- New behavior and review regressions were observed failing before their fixes.
- Core reader/chat/dock/workspace regressions: 170 passed, zero skips.
- Review found three important cases: no-launcher single-book entry, restored
  narrow-drawer Back history, and native fullscreen settlement after reading
  moved. Each now has a red-to-green regression. No review finding was deferred.
- The complete local deployment suite exposed the existing audio-boundary
  fixture's older immersion interface at `review R7: ordinary reader pointer
  and keyboard callbacks remain active outside recovery surface`. The reader
  now tolerates that interface; the actual audio-boundary suite passed all 116
  cases afterward. That run recorded 5,867 passes, this one failure and three
  existing skips. The first full run is retained as a failed run, not green.
  Current-head PR CI remains the full-suite merge gate.
- Historical copy suite after syncing main: 46 passed, one existing skip. Real
  pinned Vale/textlint ran separately; approvals and evidence were not renewed.
- Web build passed under the existing asset budget after moving optional
  layout work outside startup. An initial over-budget build and a rejected
  locale edge were fixed without raising limits or widening allowed callers.
- Runtime packaging, public build, release allowlist and source-provenance
  checks passed separately after syncing main `53a1d8f8`.

## Browser proof

Browser plugin not available. Used existing Playwright and Chrome, isolated
temporary accounts, public-domain Alice and a synthetic generator, with no paid
model calls. All temporary account/record files were removed by the fixture.

Passed desktop Chinese (1440×1000), mobile Chinese (390×844), Japanese night
(1280×900), and wide paginated English (1440×1000): AI naming, no generic banner,
concrete lookup/source details, actual source return, global layout enter/exit,
draft and source-anchor retention, unchanged saved expansion preference, no
duplicate generation, and no horizontal overflow. The mobile case explicitly
rejects native fullscreen and verifies the page-level fallback. Screenshots
were visually inspected. Isolated audio/guide providers deliberately return
503; the fixture records these separately, with no other browser errors.

Additional rendered checks passed for bare `/read` without an AI launcher,
and for entering from desktop AI, resizing to a narrow drawer, restoring AI,
and using browser Back to close the drawer while retaining the draft and book.
The bare-route fixture was corrected to use a real public-domain source model
after an incomplete synthetic model could not render.

The checks do not establish Safari, physical iPhone, real-provider generation
or production acceptance. This task changes the Web reader only. Main's native
audio fixes were retained during sync; this task does not release iOS or deploy
production.

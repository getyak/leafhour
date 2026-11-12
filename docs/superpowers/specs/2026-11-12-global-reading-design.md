# Quiet AI and global reading

The user requested removal of generic lookup-failure prose from the reading
surface, a global immersive-reading action, and the name AI instead of Margin
notes. This is an authorized refinement of the existing Web reader.

## Decisions

- Remove the generic incomplete-answer paragraph. Actual lookup failures and
  partial results remain in the initially closed lookup details. Preserve
  existing receipt/history facts; do not invent successful evidence.
- Rename the AI launcher and conversation heading to AI in all four interface
  languages. Authored annotations and personal notes keep their existing names.
- Add Immersion to the persistent reading dock, beside settings and AI. Reuse
  the current fullscreen owner and visible exit action. Entering closes the
  conversation and transient tools, preserves the current reading anchor, and
  hides persistent chrome. Native text selection and deliberate passage tools
  remain available. Request browser fullscreen when available; the page layout
  remains immersive if the browser cannot enter fullscreen.
- Exit through the visible action, Escape, or browser fullscreen exit. Restore
  the current reading anchor and the preceding AI open state without changing
  the saved expansion preference, draft, selected scope or request identity.
  Deliberately reopening AI leaves global reading. Do not restore another
  account, book version or reader instance.

## Approaches

Reusing only the hidden header fullscreen action leaves the AI sidebar and dock
visible. CSS-only hiding leaves a narrow-screen conversation's inert state and
history active. The chosen approach reuses the immersion controller and closes
the actual conversation through its existing owner before changing layout.

## Boundaries and proof

No generation, audio playback, timer, reading permissions, dependency or native
iOS feature changes. Retain original/translation attribution and source links.
Test failure receipts without banners, fullscreen denial and late completion,
Escape, locale rebinding, draft/preference retention and stale-reader disposal.
Inspect desktop, narrow screen, night and paginated reader behavior using
isolated identities and synthetic replies. Production publication remains
separate from PR merge.

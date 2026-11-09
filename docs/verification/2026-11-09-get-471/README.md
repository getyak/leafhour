# GET-471: follow the narrated paragraph

A short source/translation pair is followed as one measured group, using the visible transcript height minus the complete player clearance. Longer text follows actual source sentence geometry; translation offsets are never invented. Native layout retries an unconsumed follow request, and viewport, measured pair, inset or tray changes invalidate the follow geometry even within one sentence.

Only a deliberate vertical pan on the owning transcript scroll view pauses following. Programmatic scroll, selection, a horizontal contact and transport presses do not count as browsing. Locate or playback resumes following; pause retains the current paragraph. Comparison display does not alter the spoken language.

## Verification

- ReaderImmersionTests: 8 native tests passed, including deferred native layout, whole-pair clearance, changing tray clearance within one sentence, disabled following, explicit resumption and native selection behavior.
- A real AVSpeechSynthesizer callback UI test exercises sentence highlighting, automatic chapter advance, matching comparison visibility and steady pause. Final UI result: 1 passed.
- Independent final review: no remaining confirmed P0/P1/P2; whitespace validation passed.

The initial UI entry expected the retired listening sheet and failed before playback. A later assertion mistakenly read the UITextView label instead of its text value, while the screenshot showed actual cross-chapter playback. Both original results are retained, and the current continuous-listening flow uses the actual text value. Tests use explicit synthetic source and translation records, no account books or generated audio editions. Simulator speech does not establish physical audio quality, VoiceOver, lock-screen behavior or tester installation. Hosted CI, merge and Apple processing are independent states.

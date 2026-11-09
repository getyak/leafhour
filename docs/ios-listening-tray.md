# Listening transcript and floating player

## Behavior

The listening screen has one selectable, scrolling transcript. Each source
paragraph is immediately followed by its available translation, with a smaller
font, a short indent and a thin leading rule. The comparison switch changes
visibility only; it does not change narration language or generate translations.
Only stored translations are rendered; source text remains available when a
translation is absent.

The player floats above the transcript rather than reserving a footer. Its
expanded state contains chapter transport, speed, play/pause, the compact AI
entry and the shared contents/read/listen/appearance/type controls. Tap the grip,
swipe downward or leave the controls idle for five seconds to contract it. The
compact state retains speed and play/pause; tap the upward chevron or swipe up
to expand. Playback continues through either transition.

Play, speed and the paper surface move together with a damped spring. Reduce
Motion disables these transitions. Expansion does not resize the transcript.
The final paragraph can scroll above the measured complete overlay, including
the return-to-narration control. The retained tail clearance never shrinks on
contraction and therefore cannot pull already visible text to a new position.

Manual scrolling or selection suspends following. Return to narration restores
following explicitly. Pausing preserves the displayed passage and audio cursor.
Repeated paragraph numbers, network/provider status and comparison labels no
longer occupy the normal listening surface. Sound settings and stop remain
available through settings; preparation appears on play and actionable errors
remain visible.

## Interaction retention

Idle contraction is suspended during text contact/selection, pressed transport
controls, speed boost, navigation focus, AI press/recording, a presented sheet,
VoiceOver, an inactive scene or an actionable speech message. Chapter and play
actions restart the idle interval. The native speed button reports touch-down
before its long-press recognizer begins, and releases retention on touch-up,
cancel and view dismantling. AI cancellation/release remains interactive while
other transport actions are disabled for recording.

## Scope and verification

This change is limited to native presentation and interaction. Stable paragraph
IDs, translation variants, account ownership, narration requests and saved
positions keep their existing contracts. The opt-in DEBUG
`--listening-design-preview` fixture uses invented prose and one explicitly
stored translation variant; it makes no account or model request.

Verification is recorded for the integrated code based on `8b5c82bb` on
2026-11-09. The selected native regression tests cover shared transcript
geometry, compact playback, automatic contraction, chapter interaction timing,
large-type portrait/landscape tail clearance and native speed touch retention.
Runtime outcomes are recorded below.

- Native application tests: 58 passed on the local iOS 26.4 Simulator, covering
  transcript projection/selection, native speed contact, quick questions and
  actual local speech playback timing. These do not certify physical audio.
- Five UI scenarios passed across focused local replays: inline comparison and
  native selection, playback/reply continuity through contraction, chapter idle
  timing, an unchanged transcript viewport, and final-translation clearance at
  maximum accessibility type in portrait and landscape. The final two-case run
  succeeded after one library-startup timeout was retried. After expansion the
  tail test scrolls the newly available clearance explicitly, preserving the
  requirement that expansion itself never moves text.
- Offline JavaScript contracts: 267 passed.
- Offline iOS Python contracts: 326 passed with Python 3.13. The first local
  invocation used Python 3.10, which lacks `unittest.TestCase.enterContext`;
  the invocation was corrected without changing application or contract code.
- Copy export: no generated inventory changes. Native dependency provenance and
  archive/upload shell syntax checks passed.
- Independent review: contact retention, complete-overlay clearance and old
  settings test entry points were corrected before delivery.

The initial local simulator attempt stalled while installing the test app and
was interrupted before tests executed. A later debugger attachment also stalled;
the completed native run used a temporary copy of the same test scheme with
debugger attachment disabled. That local launcher copy is excluded from the
delivery. The first UI run exposed inherited compact-button identifiers, which
were fixed by declaring a containing accessibility group. The tests now scroll
on exposed text and identify the real expansion button. A subsequent local
system-load spike caused UI timeouts. The configured Mac mini independently
passed all seven immersion tests, but its UI attempt remained on a blank launch
screen before entering the library and is not counted as UI acceptance. The
final successful UI replay ran on the recovered local host. Local evidence is
in `delivery-posix-native.xcresult`, `delivery-ui-final.xcresult` and
`delivery-ui-tail.xcresult`; earlier failed cases were addressed or retried as
described above, rather than reported as full-suite passes.

Simulator evidence does not establish real-device audio, microphone, VoiceOver, production
deployment or Apple distribution acceptance. This work does not request a new
iOS release version, TestFlight upload or production deployment.

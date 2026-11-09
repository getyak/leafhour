# GET-431 — reading Live Activity

Scope: https://linear.app/getyak/issue/GET-431

The activity uses a custom page/leaf mark and muted leaf/ink palette. Compact/minimal states have no visible text; the compact trailing ring shows only a known position in the current spoken paragraph. Expanded and lock-screen states share one chapter-first line, playback and stop actions, and a 0.75pt position line. Paused labels, elapsed timers, waveform and the large media action row are removed from these presentations.

The fraction comes from actual output-position callbacks in the unchanged spoken text, carried at the existing five-second checkpoint cadence. It is not book progress, duration, a reading-time entry or fabricated original/translation alignment. Unknown/non-finite/out-of-range values are not presented. Existing Now Playing metadata keeps its existing contract without a manufactured duration.

[Apple interactivity documentation](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities) limits Live Activity buttons to the expanded and Lock Screen presentations. Compact therefore uses the requested ring option; opening the body/mark returns to the existing app reader via `leafhour://listening`. It never imports a book or reconstructs a stale session. Actual playback/stop keeps the existing token-scoped AudioPlaybackIntent and lifecycle guards.

## Local verification

- Synchronized main through GET-458 merge `9892f020`; Xcode 26.6 / iOS 26.5, Primary iPhone, isolated test identity.
- 24 app tests passed after base synchronization: 4 system-control, 7 activity/preview/link, 13 actual local PCM/playback-marker tests. Existing foreign-token, late-stop, disabled activity, ownership and replacement tests remain intact.
- Activity progress remains optional in legacy Codable receipts; invalid values are hidden. The paragraph fraction does not populate media duration.
- The actual shared widget views rendered natively at 300pt and maximum accessibility type size, plus a compact mark/ring preview. All images were inspected; text remains one line and complete labels remain available to accessibility.
- Independent review found no confirmed P0/P1/P2 after the compact-control adjustment. `git diff --check` passed.

## Earlier results and limits

The new position test compiled RED before its field existed. The first build then exposed the shared presentation file's missing AppIntents import; corrected before passing validation. An early compact implementation used an independent button; official platform documentation led to the ring option before final acceptance. Simulator audio-service warnings were present; selected tests passed. No audible physical-device claim is made.

[Compact](compact.png), [Expanded](expanded.png), [Maximum type](expanded-accessibility.png) are synthetic native previews of the shared views, not screenshots of the actual system Dynamic Island. Physical camera/cutout geometry, device VoiceOver and tester installation remain unrun. The initial leaf was static; the November 10 follow-up below adds a short transition driven by real position updates. Source, PR CI/merge and Apple/device results are recorded separately.

Logs and native attachments: `/Users/cubxxw/.local/share/leafhour-reading-evidence/get-431-20261109/`.


## November 10 follow-up

The account-backed Agent QA Simulator rendered the actual system compact and expanded Live Activity. Pause was observed in the system presentation, and tapping the leaf returned to the existing paused reader. These checks used the integrated candidate before the animation follow-up, not a synthetic preview or a physical device. The existing system voice was selected for this bounded check and the original natural-voice preference was restored; no external voice request was made.

A short 1.4-second opacity transition now follows the existing real spoken-position updates in all shared mark presentations. There is no independent timer or extra activity update. Reduced Motion fixes the playing mark opacity and removes transitions; paused and unknown-position states stay still. This is an update-driven pulse, not an unsupported continuous WidgetKit loop.

Verification of the new follow-up is recorded separately from the earlier system interaction checks. An interrupted test-host startup executed no tests; an initial new test failed to compile because the accessibility environment value is read-only. The test now renders real-position/paused/unknown frames and checks the reduced-motion presentation rule directly.

The corrected targeted run passed all 8 ReaderListeningActivityTests on Xcode 26.6 / iOS 26.5, with no skips or failures. Independent review of the follow-up found no confirmed P0/P1/P2. The system-motion observation remains separate from this result.

The properly signed account-backed Simulator build was then updated to this follow-up and its server/native identity reverified. Actual system compact screenshots at different spoken positions show the leaf changing opacity alongside the real position ring. The same interior leaf pixel changed across three captures (RGB approximately 0.733/0.763/0.632, 0.719/0.750/0.621, 0.770/0.800/0.664); the host rendering test separately verifies the position/paused/unknown rule. This establishes real system position-driven frames, not a physical-device or continuous-loop claim. Playback was paused and the original natural-auto voice preference restored after the offline system-voice check.

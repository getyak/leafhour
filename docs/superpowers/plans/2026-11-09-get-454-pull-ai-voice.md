# GET-454 — pull up a voice question

Approved specification: https://linear.app/getyak/issue/GET-454

Use three explicitly requested subagents for gesture ownership, drawer motion and voice lifecycle. Root integrates ReaderScreen and Xcode source membership, then runs one shared native build and independent review. No concurrent Simulator/build/provider work.

Gesture contract: TextReadingView and PDFReadingView expose optional onAIPullBegin: () -> Bool, onAIPull: (ReaderAIPullVisual) -> Void, onAIPullCommit: () -> Void, onAIPullCancel: () -> Void. Begin freezes source/account/quote without starting a microphone. A Core visual value has distance: Double, isArmed: Bool and isTracking: Bool, plus .idle. A single native recognizer owns one touch after upward intent, rejects selection/links/controls/edges/multitouch, continuous scrolling and PDF zoom, and cannot reverse into a bookmark/page turn. 72pt open, 56pt disarm hysteresis, >18pt reversal cancels; velocity cannot replace distance. Geometry/context/lifecycle changes cancel previews.

Motion contract: ReaderAIVoiceDrawer(capture: ReaderQuickCapture, visual: ReaderAIPullVisual, isPresented: Bool, paper: Color, onCancel: () -> Void, onSend: () -> Void). Overlay only; no source reflow. Only its top handle dismisses by drag; transcript scroll stays local. Reduced motion and accessible buttons supported. Existing VoiceCaptureBar remains for old hold capture.

Voice contract: ReaderQuickCapture adds EntryMode (.held/.latched), default held. start accepts entryMode default .held. applicationStateChanged(active: Bool, background: Bool) preserves only latched preparing permission intent during temporary inactive, waits for active before actual audio start; background cancels preparing/retains recording, explicit finishing send stays owned. invalidateSource() invalidates unsent state. Old held release-send/up-cancel remains. ChatSpeechRecorder gates real audio start on foreground after permission and validates its identity. Delayed callbacks never delete transferred originals or stop a newer take.

Root stores a frozen ReaderQuickQuestionContext at gesture begin and validates owner/book/source again at commit. It starts latched capture alongside drawer opening, blocks further reader gestures only after commit, preserves anchors, cancels preview on geometry changes, and handles account/source/navigation/interruption/rotation without reopening stale drawers.

Verification: deterministic Core/native state tests; old held-path regression; synthetic UI for chrome-hidden pull, short/diagonal/reverse, continued recording after release, explicit send/cancel and page invariance. Narrow/landscape/maximum Dynamic Type/reduced motion rendering and accessibility controls. Record unrun real permissions/first word/haptics/physical VoiceOver separately. Review scores require evidence and scope; no inferred 95+ physical acceptance. Current-head CI and normal merge precede the new batch TestFlight.

The prior local branch/stash recovery identifiers from the issue were not resolvable in the current Git stores. They remain preserved as historical references; implementation is additive from verified public main 3d68b0ab and does not delete historical worktrees or stashes.

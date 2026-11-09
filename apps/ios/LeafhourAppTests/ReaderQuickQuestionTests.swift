import XCTest
import LeafhourCore
import UIKit
@testable import Leafhour

@MainActor final class ReaderQuickQuestionTests: XCTestCase {
    func testLatchedPermissionIntentWaitsForForegroundAndReleaseDoesNotFinishIt() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        capture.start(entryMode: .latched) { _, _ in XCTFail("A latched release cannot submit") }
        await Task.yield()
        capture.applicationStateChanged(active: false, background: false)
        recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(capture.entryMode, .latched)
        XCTAssertEqual(capture.phase, .preparing)
        XCTAssertFalse(recorder.recording)
        capture.applicationStateChanged(active: true, background: false)
        for _ in 0..<10 { await Task.yield() }
        capture.setPressed(false)
        XCTAssertEqual(capture.phase, .recording)
        XCTAssertEqual(recorder.finishes, 0)
        capture.cancel()
    }

    func testHeldPermissionIntentIsCancelledByTemporaryInactivity() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        capture.start { _, _ in XCTFail("A released permission intent cannot submit") }
        await Task.yield()
        XCTAssertEqual(capture.entryMode, .held)
        capture.applicationStateChanged(active: false, background: false)
        recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(capture.phase, .idle)
        XCTAssertFalse(recorder.recording)
    }

    func testBackgroundAndSourceInvalidationRetireLatchedPermissionIntent() async {
        for background in [true, false] {
            let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
            capture.start(entryMode: .latched) { _, _ in XCTFail("An invalidated source cannot submit") }
            await Task.yield()
            if background { capture.applicationStateChanged(active: false, background: true) }
            else { capture.invalidateSource() }
            recorder.completePreparation()
            capture.applicationStateChanged(active: true, background: false)
            for _ in 0..<10 { await Task.yield() }
            XCTAssertEqual(capture.phase, .idle)
            XCTAssertFalse(recorder.recording, "Late permission cannot reopen the microphone")
        }
    }

    func testExplicitFinishingSendSurvivesBackgroundSourceChangeAndInterruption() async throws {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        try Data("isolated-explicit-send-original".utf8).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        recorder.finishURL = original; recorder.deferredFinish = true
        var sends: [Bool] = []
        capture.start(entryMode: .latched) { _, send in sends.append(send) }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        capture.applicationStateChanged(active: false, background: true)
        capture.invalidateSource(); capture.interrupt(audioIntentRevision: capture.audioIntentRevision)
        XCTAssertEqual(capture.phase, .finishing)
        XCTAssertEqual(capture.finishingSendIntent, true)
        recorder.completeFinish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(sends, [true])
        capture.cancel()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    func testBackgroundAndSourceChangeRetainAnUnsentOriginalWithoutSubmitting() async {
        for background in [true, false] {
            let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
            var sends: [Bool] = []
            capture.start(entryMode: .latched) { _, send in sends.append(send) }
            await Task.yield(); recorder.completePreparation()
            for _ in 0..<10 { await Task.yield() }
            if background { capture.applicationStateChanged(active: false, background: true) }
            else { capture.invalidateSource() }
            for _ in 0..<10 { await Task.yield() }
            XCTAssertEqual(sends, [false])
            XCTAssertEqual(recorder.finishes, 1)
        }
    }

    func testAnOldInterruptionAndTranscriptCannotAffectANewerTake() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var sends: [Bool] = []
        capture.start(entryMode: .latched) { _, send in sends.append(send) }
        await Task.yield(); recorder.audioIntentRevision = 11; recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        capture.interrupt(audioIntentRevision: 11)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(sends, [false])
        capture.start(entryMode: .latched) { _, _ in }
        await Task.yield(); recorder.audioIntentRevision = 12; recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.emitSavedTranscript("Current take", index: 1)
        capture.interrupt(audioIntentRevision: 11)
        recorder.emitSavedTranscript("Stale take", index: 0)
        XCTAssertEqual(capture.phase, .recording)
        XCTAssertEqual(capture.transcript, "Current take")
        XCTAssertEqual(recorder.finishes, 1)
        capture.cancel()
    }

    func testLateCancelledFinishCannotDeleteAnAlreadyTransferredOriginal() async throws {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        try Data("isolated-transferred-original".utf8).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        recorder.finishURL = original; recorder.deferredFinish = true
        var handoffs = 0
        capture.start(entryMode: .latched) { _, _ in XCTFail("Cancelled A cannot hand off") }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        capture.cancel()
        capture.start(entryMode: .latched) { _, _ in handoffs += 1 }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.deferredFinish = false
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(handoffs, 1)
        recorder.completeFinish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "A stale result cannot remove a URL now owned by retention")
    }

    func testColdVoiceTestHostRemainsOfflineAndUnauthenticated() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = VideoAcceptanceFixture.closedVoiceHost(root: root)
        XCTAssertNil(model.account)
        let account = await model.cloud.activeAccount(), base = await model.cloud.baseURL
        XCTAssertNil(account); XCTAssertEqual(base.host, "fixture.invalid")
    }

    func testColdVoiceHostTransportBlocksEvenARealServiceURL() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReaderVoiceHostClosedTransport.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            _ = try await session.data(from: URL(string: "https://leafhour.com/api/auth/session")!)
            XCTFail("The closed bootstrap must never reach a real service")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
    }

    func testCaptureIntentDoesNotReuseThePreviousRecordingBeforeStart() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        recorder.audioIntentRevision = 10
        capture.start { _, _ in }
        XCTAssertNil(capture.audioIntentRevision)
        await Task.yield()
        recorder.audioIntentRevision = 11
        XCTAssertEqual(capture.audioIntentRevision, 11)
        capture.cancel()
        XCTAssertEqual(capture.audioIntentRevision, 11)
        capture.start { _, _ in }
        XCTAssertNil(capture.audioIntentRevision)
        capture.cancel(); recorder.completePreparation()
    }
    func testOutstandingAnswerDoesNotDisableAnotherVoiceCapture() {
        let tools = ReaderCloudTools()
        tools.generating = true
        XCTAssertTrue(tools.canStartQuickQuestion, "AI execution must not own the microphone entry point")
    }

    func testSleepingChromeMovingTheButtonDoesNotLookLikeAnUpwardCancel() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let button = UIButton(frame: CGRect(x: 300, y: 400, width: 48, height: 48))
        window.addSubview(button)
        let gesture = WindowPositionHold(target: nil, action: nil)
        gesture.coordinateWindow = window; button.addGestureRecognizer(gesture)
        var cancellations: [Bool] = []
        let input = NativeQuickAIControl(capturing: false, status: .idle, canRecord: true, onOpen: {},
            onStart: { button.frame.origin.y += 150 }, onRelease: { cancellations.append($0) })
        let coordinator = NativeQuickAIControl.Coordinator(input)
        for slideUp in [false, true] {
            button.frame.origin.y = 400; gesture.windowPoint = CGPoint(x: 324, y: 424)
            gesture.inputState = .began; coordinator.hold(gesture)
            if slideUp { gesture.windowPoint.y -= 80 }
            gesture.inputState = .ended; coordinator.hold(gesture)
        }
        XCTAssertEqual(cancellations, [false, true], "Chrome movement is not finger movement; an actual upward slide still cancels")
    }

    func testSlidingUpPreviewsCancellationBeforeReleaseAndSlidingBackKeepsTheQuestion() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let button = UIButton(frame: CGRect(x: 300, y: 400, width: 48, height: 48))
        window.addSubview(button)
        let gesture = WindowPositionHold(target: nil, action: nil)
        gesture.coordinateWindow = window; button.addGestureRecognizer(gesture)
        var previews: [Bool] = [], releases: [Bool] = [], opens = 0
        let input = NativeQuickAIControl(capturing: false, status: .idle, canRecord: true,
            onOpen: { opens += 1 }, onStart: { button.frame.origin.y += 150 },
            onRelease: { releases.append($0) }, onCancellationChanged: { previews.append($0) })
        let coordinator = NativeQuickAIControl.Coordinator(input)
        gesture.windowPoint = CGPoint(x: 324, y: 424); gesture.inputState = .began; coordinator.hold(gesture)
        for y in [344.0, 342.0, 410.0, 340.0, 410.0] {
            gesture.windowPoint.y = y; gesture.inputState = .changed; coordinator.hold(gesture)
        }
        XCTAssertEqual(previews, [true, false, true, false], "Preview updates once per threshold crossing, not for every audio or drag update")
        XCTAssertTrue(releases.isEmpty, "Crossing the cancel threshold cannot discard the recording before release")
        gesture.inputState = .ended; coordinator.hold(gesture)
        XCTAssertEqual(releases, [false])
        XCTAssertEqual(opens, 0, "Releasing a hold cannot also open Chat")
    }

    func testSystemCancelledHoldRetainsTheOriginalWithoutSending() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var submissions: [Bool] = []
        let input = NativeQuickAIControl(capturing: false, status: .idle, canRecord: true, onOpen: {},
            onStart: { capture.start { _, send in submissions.append(send) } },
            onRelease: { _ in XCTFail("A system cancellation must use the interrupted retention path") },
            onInterrupted: { capture.finish(send: false) })
        let coordinator = NativeQuickAIControl.Coordinator(input)
        let gesture = WindowPositionHold(target: nil, action: nil)
        gesture.inputState = .began; coordinator.hold(gesture)
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        gesture.inputState = .cancelled; coordinator.hold(gesture)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(submissions, [false])
        XCTAssertEqual(recorder.finishes, 1)
    }

    func testReleaseOrCancelInTheStartTurnNeverStartsTheMicrophone() async {
        for cancel in [false, true] {
            let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
            capture.start { _, _ in XCTFail("An already released hold cannot send") }
            if cancel { capture.cancel() } else { capture.finish() }
            for _ in 0..<10 { await Task.yield() }
            XCTAssertEqual(recorder.starts, 0, "A queued start must validate ownership before touching permissions or the microphone")
            recorder.completePreparation()
            for _ in 0..<10 { await Task.yield() }
            capture.cancel()
        }
    }

    func testReleaseDuringPermissionPreparationCancelsLateCaptureWithoutSending() async {
        let recorder = SuspendedQuickRecorder()
        let subject = ReaderQuickCapture(recorder: recorder)
        var sends = 0
        subject.start { _, _ in sends += 1 }
        await Task.yield()
        subject.finish()
        recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(subject.isCapturing)
        XCTAssertFalse(recorder.recording)
        XCTAssertEqual(sends, 0)
        XCTAssertFalse(subject.isCapturing)
    }

    func testUpwardCancellationDoesNotSendOrOpenAConversation() async {
        let recorder = SuspendedQuickRecorder()
        let capture = ReaderQuickCapture(recorder: recorder)
        var sends = 0
        capture.start { _, _ in sends += 1 }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(capture.isCapturing)
        capture.cancel()
        capture.finish()
        XCTAssertEqual(sends, 0)
        XCTAssertFalse(recorder.recording)
        XCTAssertFalse(capture.isCapturing)
    }

    func testFinishOnceRetainsAudioAndFrozenCallbackEvenIfReaderMoves() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var currentPage = "page-three", delivered: [String] = [], submitValues: [Bool] = []
        let capturedPage = currentPage
        capture.start { voice, submit in
            XCTAssertEqual(voice.transcript, "Explain this sentence")
            delivered.append(capturedPage); submitValues.append(submit)
        }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        currentPage = "page-five"
        capture.finish(); capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(delivered, ["page-three"])
        XCTAssertEqual(submitValues, [true])
        XCTAssertEqual(recorder.finishes, 1)
        XCTAssertEqual(currentPage, "page-five")
    }

    func testRecorderFailureDuringAHoldDoesNotLeaveCapturePermanentlyLocked() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        capture.start { _, _ in XCTFail("A failed recording cannot be sent") }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.recording = false; recorder.error = "The microphone stopped saving"
        capture.finish()
        XCTAssertTrue(capture.canBegin, "A failed system capture must release the hold state")
        XCTAssertFalse(capture.isCapturing)
        XCTAssertEqual(capture.error, "The microphone stopped saving")
    }

    func testSavingFailureExposesAnEditableRealTranscriptWithoutWaitingForRelease() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var submissions = 0
        capture.start { _, _ in submissions += 1 }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.emitTranscript("The actual partial")
        recorder.recording = false; recorder.error = "The original could not be saved"
        recorder.emitTranscript("The actual partial")
        XCTAssertEqual(capture.phase, .idle)
        XCTAssertEqual(capture.transcript, "The actual partial")
        capture.editRecoveredTranscript("The corrected partial")
        XCTAssertEqual(capture.transcript, "The corrected partial")
        capture.finish()
        XCTAssertEqual(submissions, 0, "A failed original cannot be presented as a sent voice message")
        XCTAssertEqual(capture.error, "The original could not be saved")
    }

    func testRepeatedHoldWhileFinalizingDoesNotReplaceThePlaybackHandoff() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var handoffs = 0
        capture.start(beforeStart: { handoffs += 1 }) { _, _ in }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        capture.finish()
        XCTAssertFalse(capture.canBegin)
        capture.start(beforeStart: { handoffs += 1 }) { _, _ in XCTFail("A second finish cannot replace the first callback") }
        XCTAssertEqual(handoffs, 1)
        for _ in 0..<10 { await Task.yield() }
    }

    func testCancelledQueuedFinishCannotTouchTheNextRecording() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var firstHandoffs = 0, secondHandoffs = 0
        capture.start { _, _ in firstHandoffs += 1 }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        // Queue A's finalization, then cancel and begin B without yielding.
        capture.finish(); capture.cancel()
        capture.start { _, _ in secondHandoffs += 1 }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(recorder.finishes, 0, "An invalidated queued task cannot call the shared recorder after a new capture starts")
        XCTAssertEqual(firstHandoffs, 0)
        XCTAssertEqual(capture.phase, .recording)
        XCTAssertTrue(recorder.recording)
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(recorder.finishes, 1)
        XCTAssertEqual(firstHandoffs, 0)
        XCTAssertEqual(secondHandoffs, 1)
    }

    func testInterruptedRecordingRetainsOriginalWithoutSubmitting() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var submissions: [Bool] = []
        capture.start { _, submit in submissions.append(submit) }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        capture.finish(send: false)
        XCTAssertEqual(capture.finishingSendIntent, false)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(submissions, [false])
        XCTAssertEqual(recorder.finishes, 1)
    }

    func testARevisedEmptyPartialDoesNotKeepWordsTheRecognizerRemoved() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        capture.start { _, _ in XCTFail("Updating the transcript cannot submit a question") }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.emitTranscript("A tentative phrase")
        XCTAssertEqual(capture.transcript, "A tentative phrase")
        recorder.emitTranscript("")
        XCTAssertEqual(capture.transcript, "", "The live panel must show the current result, including a cleared partial")
        capture.cancel()
    }

    func testCancellationDuringFinalRecognitionCannotSubmitALateOriginal() async throws {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        try Data("caff-isolated-cancelled-original".utf8).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        recorder.deferredFinish = true; recorder.finishURL = original
        var submissions = 0
        capture.start { _, _ in submissions += 1 }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.emitTranscript("Do not send this")
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(capture.phase, .finishing)
        capture.cancel()
        XCTAssertEqual(capture.phase, .idle, "Cancel must remain available while the final words are being recognized")
        recorder.completeFinish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(submissions, 0, "Late final recognition must not cross the original ownership handoff after cancellation")
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path), "A cancelled late original must not become an unowned temporary file")
        XCTAssertEqual(capture.transcript, "")
    }

    func testFinalWordsRemainVisibleAndReachTheSingleOriginalHandoff() async {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        recorder.deferredFinish = true
        var received: [String] = []
        capture.start { voice, _ in received.append(voice.transcript) }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        recorder.emitTranscript("Explain")
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        recorder.emitTranscript("Explain the final word")
        XCTAssertEqual(capture.transcript, "Explain the final word")
        recorder.finishTranscript = "Explain the final word"
        recorder.completeFinish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(received, ["Explain the final word"])
        XCTAssertEqual(recorder.finishes, 1)
    }

    func testCancellationAfterOriginalOwnershipHandoffCannotDeleteTheRetainedVoice() async throws {
        let recorder = SuspendedQuickRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        try Data("caff-isolated-handed-off-original".utf8).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        recorder.finishURL = original
        var received: URL?
        capture.start { voice, _ in received = voice.url }
        await Task.yield(); recorder.completePreparation()
        for _ in 0..<10 { await Task.yield() }
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(received, original)
        capture.cancel()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "The capture controller cannot cancel a voice after the retention service owns it")
    }

    func testNavigationSleepsWithoutRemovingPlaybackAndManualCollapseSurvivesWake() {
        var controls = ReaderListeningControls()
        controls.sleepNavigation()
        XCTAssertFalse(controls.navigationVisible)
        XCTAssertTrue(controls.transportExpanded)
        controls.collapseTransport()
        controls.wakeNavigation()
        XCTAssertTrue(controls.navigationVisible)
        XCTAssertFalse(controls.transportExpanded)
        controls.sleepNavigation()
        controls.expandTransport()
        XCTAssertFalse(controls.navigationVisible)
        XCTAssertTrue(controls.transportExpanded)
    }

    func testOnlySavedUnreadAnswerIsReadyAndReadingAnotherTurnCannotClearIt() {
        let tools = ReaderCloudTools()
        tools.quickTargetID = "question"
        tools.turns = [ReaderConversationTurn(id: "question", question: "Explain", answer: nil, status: "running")]
        XCTAssertEqual(tools.quickQuestionStatus, .attention, "A persisted run without a live connection needs reconciliation")
        tools.turns[0].status = "failed"
        XCTAssertEqual(tools.quickQuestionStatus, .attention)
        tools.turns = [ReaderConversationTurn(id: "question", question: "Explain", answer: "Saved answer", status: "completed")]
        XCTAssertEqual(tools.quickQuestionStatus, .ready)
        tools.markQuickAnswerRead("another-turn")
        XCTAssertEqual(tools.quickQuestionStatus, .ready)
        tools.markQuickAnswerRead("question")
        XCTAssertEqual(tools.quickQuestionStatus, .idle)
    }
}

@MainActor private final class SuspendedQuickRecorder: ReaderVoiceRecording {
    var audioIntentRevision: UInt?
    var recording = false
    var error: String?
    private var continuation: CheckedContinuation<Void, Never>?
    private var finishContinuation: CheckedContinuation<Void, Never>?
    private var update: ((String) -> Void)?
    private var savedUpdates: [(String) -> Void] = []
    private var active = true
    private var permissionReady = false
    private var cancelled = false
    var deferredFinish = false
    var finishURL = URL(fileURLWithPath: "/tmp/synthetic-quiet-voice.caf")
    var finishTranscript = "Explain this sentence"
    var finishes = 0
    var starts = 0
    func start(draft: String, update: @escaping (String) -> Void) async {
        starts += 1; cancelled = false
        self.update = update; savedUpdates.append(update); permissionReady = false
        await withCheckedContinuation { continuation = $0 }
        guard !cancelled else { return }
        recording = true
    }
    func completePreparation() {
        permissionReady = true
        if active || cancelled { continuation?.resume(); continuation = nil }
    }
    func applicationStateChanged(active: Bool, background: Bool) {
        self.active = active
        if active && permissionReady { continuation?.resume(); continuation = nil }
    }
    func emitTranscript(_ text: String) { update?(text) }
    func emitSavedTranscript(_ text: String, index: Int) { savedUpdates[index](text) }
    func completeFinish() { finishContinuation?.resume(); finishContinuation = nil }
    func finish() async throws -> ChatRecordedVoice {
        finishes += 1; recording = false
        if deferredFinish { await withCheckedContinuation { finishContinuation = $0 } }
        return ChatRecordedVoice(id: UUID(), url: finishURL, durationMs: 1500, transcript: finishTranscript)
    }
    @discardableResult func cancel() -> String { cancelled = true; recording = false; return "" }
}

@MainActor private final class WindowPositionHold: UILongPressGestureRecognizer {
    weak var coordinateWindow: UIWindow?
    var windowPoint = CGPoint.zero
    var inputState = UIGestureRecognizer.State.possible
    override var state: UIGestureRecognizer.State {
        get { inputState }
        set { inputState = newValue }
    }
    override func location(in view: UIView?) -> CGPoint {
        guard let view else { return windowPoint }
        return view.convert(windowPoint, from: coordinateWindow)
    }
}

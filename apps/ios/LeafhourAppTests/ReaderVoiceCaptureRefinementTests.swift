import XCTest
import Observation
import SwiftUI
import UIKit
@testable import Leafhour

@MainActor final class ReaderVoiceCaptureRefinementTests: XCTestCase {
    func testLevelUsesTheRealRecorderOnlyWhileRecordingAndClearsOnCancel() async {
        let recorder = MeteredRefinementRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        capture.start { _, _ in XCTFail("A cancelled capture cannot send") }
        for _ in 0..<10 { await Task.yield() }
        recorder.inputLevel = 0.42
        XCTAssertEqual(capture.inputLevel, 0.42)
        recorder.inputLevel = 0
        XCTAssertEqual(capture.inputLevel, 0, "Silence cannot be replaced by a simulated waveform")
        recorder.inputLevel = 0.8
        capture.cancel()
        XCTAssertEqual(capture.inputLevel, 0, "An old meter must disappear as soon as the capture is retired")
    }

    func testLegacyRecorderWithoutAMeterStillCapturesRealTranscript() async {
        let capture = ReaderQuickCapture(recorder: LegacyRefinementRecorder())
        var received: String?
        capture.start { voice, _ in received = voice.transcript }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(capture.inputLevel, 0)
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(received, "The actual user words")
    }

    func testOnlyExplicitBoundedVocabularyReachesTheRecorder() async {
        let recorder = MeteredRefinementRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        capture.start(contextualStrings: ["  Leafhour  ", "leafhour", "Chapter One", String(repeating: "x", count: 81)]) { _, _ in }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(recorder.contextualStrings, ["Leafhour", "Chapter One"])
        capture.cancel()
    }

    func testRecognitionFailureStaysVisibleWhileTheOriginalContinuesRecording() async {
        let recorder = MeteredRefinementRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        var received: ChatRecordedVoice?
        capture.start { voice, _ in received = voice }
        for _ in 0..<10 { await Task.yield() }
        recorder.error = "Recognition stopped; the original is still recording"
        XCTAssertEqual(capture.recognitionNotice, "Recognition stopped; the original is still recording")
        XCTAssertEqual(capture.phase, .recording)
        capture.finish()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(received?.transcript, "The actual user words")
        XCTAssertEqual(received?.url.lastPathComponent, "isolated-refinement-original.caf")
        XCTAssertNil(capture.recognitionNotice)
    }

    func testKeyboardToFirstCaptureSettlesAndCancelRemainsAccessible() async throws {
        let state = CaptureBarLayoutState()
        let host = CaptureBarLayoutHost(rootView: CaptureBarKeyboardHost(state: state))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host; window.makeKeyAndVisible(); host.view.frame = window.bounds
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(180)); host.view.layoutIfNeeded()
        window.makeKeyAndVisible()
        let input = try XCTUnwrap(textInput(in: host.view))
        XCTAssertTrue(input.becomeFirstResponder())
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(input.isFirstResponder, "Exercise the first capture while the real keyboard is being dismissed")
        input.resignFirstResponder()
        state.phase = .preparing
        try await Task.sleep(for: .milliseconds(20))
        state.phase = .recording
        for level in [0.2, 0.7, 0.0] {
            state.level = level
            try await Task.sleep(for: .milliseconds(90)); host.view.layoutIfNeeded()
        }
        XCTAssertLessThan(host.layoutCount, 60, "The capture must settle instead of continuously invalidating its own layout")
        XCTAssertGreaterThan(state.captureFrame.height, 100)
        XCTAssertLessThan(state.captureFrame.height, 400, "Portrait capture keeps its ideal height instead of filling the screen")
        let cancel = try XCTUnwrap(accessibleCancel(in: host.view))
        XCTAssertTrue(window.bounds.contains(cancel.accessibilityFrame), "Cancel remains inside the visible window")
        XCTAssertGreaterThanOrEqual(cancel.accessibilityFrame.height, 44)
        XCTAssertTrue(cancel.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(state.cancellations, 1)
        XCTAssertNil(state.phase)
    }

    func testCompactAccessibleCaptureKeepsCancelVisibleWithinItsExternalHeight() async throws {
        let state = CaptureBarLayoutState(); state.phase = .recording; state.maximumHeight = 200
        let host = UIHostingController(rootView: CaptureBarKeyboardHost(state: state)
            .environment(\.dynamicTypeSize, .accessibility5).environment(\.verticalSizeClass, .compact))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 844, height: 300))
        window.rootViewController = host; window.makeKeyAndVisible(); host.view.frame = window.bounds
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(180)); host.view.layoutIfNeeded()
        XCTAssertGreaterThan(state.captureFrame.height, 44)
        XCTAssertLessThanOrEqual(state.captureFrame.height, 200.5)
        let cancel = try XCTUnwrap(accessibleCancel(in: host.view))
        XCTAssertTrue(window.bounds.contains(cancel.accessibilityFrame))
        XCTAssertGreaterThanOrEqual(cancel.accessibilityFrame.height, 44)
        XCTAssertTrue(cancel.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(state.cancellations, 1)
    }

    private func textInput(in view: UIView) -> UIResponder? {
        if view is UITextField || view is UITextView { return view }
        return view.subviews.lazy.compactMap { self.textInput(in: $0) }.first
    }

    private func accessibleCancel(in root: NSObject) -> NSObject? {
        var visited = Set<ObjectIdentifier>()
        func search(_ object: NSObject) -> NSObject? {
            guard visited.insert(ObjectIdentifier(object)).inserted, visited.count < 1000 else { return nil }
            if object.accessibilityLabel == "取消本次录音" { return object }
            if let view = object as? UIView {
                for child in view.subviews { if let found = search(child) { return found } }
            }
            let count = object.accessibilityElementCount()
            if count > 0, count < 1000 {
                for index in 0..<count {
                    if let child = object.accessibilityElement(at: index) as? NSObject, let found = search(child) { return found }
                }
            }
            return nil
        }
        return search(root)
    }
}

@MainActor @Observable private final class CaptureBarLayoutState {
    var phase: VoiceCaptureBar.Phase?
    var level: Double = 0
    var maximumHeight: CGFloat?
    @ObservationIgnored var captureFrame: CGRect = .zero
    @ObservationIgnored var cancellations = 0
}

private struct CaptureBarKeyboardHost: View {
    @Bindable var state: CaptureBarLayoutState
    @FocusState private var focused: Bool
    @State private var draft = "A synthetic keyboard layout question"
    var body: some View {
        ScrollView { Text("An isolated conversation layout.").frame(maxWidth: .infinity) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if let phase = state.phase {
                        VoiceCaptureBar(phase: phase, transcript: "", startedAt: Date(), cancellationArmed: false,
                            paper: .white, releaseToSend: false, maximumHeight: state.maximumHeight, inputLevel: state.level,
                            onCancel: { state.cancellations += 1; state.phase = nil }, onSend: {})
                            .background { GeometryReader { geometry in
                                Color.clear.onAppear { state.captureFrame = geometry.frame(in: .global) }
                                    .onChange(of: geometry.frame(in: .global)) { _, frame in state.captureFrame = frame }
                            } }
                    } else {
                        TextField("Question", text: $draft, axis: .vertical).focused($focused).padding(12)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 10)
            }
            .task { if state.phase == nil { focused = true } }
            .onChange(of: state.phase) { _, phase in if phase != nil { focused = false } }
    }
}

private final class CaptureBarLayoutHost<Content: View>: UIHostingController<Content> {
    private(set) var layoutCount = 0
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); layoutCount += 1
    }
}

@MainActor @Observable private final class MeteredRefinementRecorder: ReaderVoiceRecording {
    var recording = false
    var error: String?
    var inputLevel: Double = 0
    var contextualStrings: [String] = []
    func start(draft: String, update: @escaping (String) -> Void) async { recording = true }
    func start(draft: String, contextualStrings: [String], update: @escaping (String) -> Void) async {
        self.contextualStrings = contextualStrings
        recording = true
    }
    func finish() async throws -> ChatRecordedVoice {
        recording = false
        return ChatRecordedVoice(id: UUID(), url: URL(fileURLWithPath: "/tmp/isolated-refinement-original.caf"), durationMs: 600, transcript: "The actual user words")
    }
    @discardableResult func cancel() -> String { recording = false; return "" }
}

/// Deliberately implements only the original protocol, as existing fixtures do.
@MainActor private final class LegacyRefinementRecorder: ReaderVoiceRecording {
    var recording = false
    var error: String?
    func start(draft: String, update: @escaping (String) -> Void) async { recording = true }
    func finish() async throws -> ChatRecordedVoice {
        recording = false
        return ChatRecordedVoice(id: UUID(), url: URL(fileURLWithPath: "/tmp/isolated-legacy-original.caf"), durationMs: 600, transcript: "The actual user words")
    }
    @discardableResult func cancel() -> String { recording = false; return "" }
}

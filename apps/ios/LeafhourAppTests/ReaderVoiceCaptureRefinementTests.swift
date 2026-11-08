import XCTest
import Observation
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

import XCTest
import CryptoKit
import AVFoundation
@testable import LeafhourCore
@testable import Leafhour

@MainActor final class NaturalSpeechPreparationTests: XCTestCase {
    func testPauseCancelsAnUnfinishedRequestAndResumeUsesANewIdentity() async throws {
        let first = expectation(description: "First preparation"), cancelled = expectation(description: "Paused preparation cancelled"), resumed = expectation(description: "Explicit resume prepares again")
        let loader = PausedNarrationLoader(first: first, cancelled: cancelled, resumed: resumed)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader
        player.selection = NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "sample", contentVersion: "v1", sourceFormat: "txt"), chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: 0, length: 5), expectedText: "Hello", nativePlainText: false)
        player.speak(AVSpeechUtterance(string: "Hello"))
        await fulfillment(of: [first], timeout: 2)
        XCTAssertTrue(player.pauseSpeaking(at: .immediate))
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertFalse(player.isOutputPlaying)
        XCTAssertTrue(player.continueSpeaking())
        await fulfillment(of: [resumed], timeout: 2)
        let ids = await loader.ids
        XCTAssertEqual(ids.count, 2)
        if ids.count == 2 { XCTAssertNotEqual(ids[0], ids[1]) }
        _ = player.stopSpeaking(at: .immediate)
    }
    func testActualGeneratedQwenAudioPlaysPausesAndFinishes() async throws {
        try await actualAudioSample(file: "qwen-zh.wav", receipt: "qwen-receipt.json", mime: "audio/wav")
    }
    func testActualGeneratedElevenTurboAudioPlaysPausesAndFinishes() async throws {
        try await actualAudioSample(file: "elevenlabs-en.mp3", receipt: "elevenlabs-receipt.json", mime: "audio/mpeg")
    }
    func testActualGeneratedElevenV4BookAudioPlaysPausesAndDoesNotDuplicateBufferedClips() async throws {
        guard let directory = ProcessInfo.processInfo.environment["LEAFHOUR_BOOK_AUDIO_SAMPLES"] else {
            throw XCTSkip("Opt in with task-owned, verified Eleven v4 book audio and its sanitized receipt.")
        }
        let root = URL(fileURLWithPath: directory), file = root.appendingPathComponent("elevenlabs-v4.mp3")
        let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("elevenlabs-v4-receipt.json"))) as! [String: Any]
        let text = try XCTUnwrap(metadata["text"] as? String), duration = try XCTUnwrap(metadata["durationSeconds"] as? Double)
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(metadata["model"] as? String, "eleven_v4")
        XCTAssertEqual(metadata["sha256"] as? String, SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        let decoded = try AVAudioFile(forReading: file)
        XCTAssertEqual(Double(decoded.length) / decoded.processingFormat.sampleRate, duration, accuracy: 0.1)
        let started = expectation(description: "Actual v4 MP3 reached native output"), finished = expectation(description: "Both distinct v4 source clips finished")
        let loader = V4ResumingSampleLoader(bytes: bytes, text: text)
        let player = ReaderNaturalSpeechPlayer(), probe = NaturalPlaybackProbe(finished: finished)
        player.client = loader; player.delegate = probe; player.playbackRate = 4
        let combined = text + text
        player.selection = NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "actual-v4-book-audio", contentVersion: "real-v4-sample", sourceFormat: "txt"),
            chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: 0, length: combined.utf16.count), expectedText: combined, nativePlainText: false,
            editionSourceText: combined, editionModel: "eleven_v4")
        var first = true
        player.onOutputStateChange = { playing in if playing && first { first = false; started.fulfill() } }
        player.speak(AVSpeechUtterance(string: combined))
        await fulfillment(of: [started], timeout: 8)
        XCTAssertTrue(player.isOutputPlaying)
        XCTAssertTrue(player.pauseSpeaking(at: .immediate))
        let pausedBuffer = player.bufferedPlaybackSeconds
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(player.isOutputPlaying)
        XCTAssertEqual(player.bufferedPlaybackSeconds, pausedBuffer, accuracy: 0.06)
        XCTAssertTrue(player.continueSpeaking())
        await fulfillment(of: [finished], timeout: 40)
        XCTAssertFalse(player.isOutputPlaying)
        let calls = await loader.requestIDs
        XCTAssertEqual(calls.count, 2)
        if calls.count == 2 { XCTAssertNotEqual(calls[0], calls[1]) }
        XCTAssertEqual(probe.boundaries.filter { $0.location == 0 }.count, 2, "Initial output plus explicit resume; the first file must not be queued a third time")
        XCTAssertEqual(probe.boundaries.filter { $0.location == text.utf16.count }.count, 1)
        _ = player.stopSpeaking(at: .immediate)
        withExtendedLifetime(probe) { }
    }

    func testPauseAndResumeDoesNotQueueADownloadedClipTwice() async throws {
        guard let directory = ProcessInfo.processInfo.environment["LEAFHOUR_NATURAL_AUDIO_SAMPLES"] else { throw XCTSkip("Requires actual audio samples") }
        let root = URL(fileURLWithPath: directory)
        let receipt = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("qwen-receipt.json"))) as! [String: Any]
        let text = try XCTUnwrap(receipt["text"] as? String), bytes = try Data(contentsOf: root.appendingPathComponent("qwen-zh.wav"))
        let started = expectation(description: "First downloaded clip played"), finished = expectation(description: "Both distinct clips finished")
        let player = ReaderNaturalSpeechPlayer(), probe = NaturalPlaybackProbe(finished: finished)
        player.client = ResumingSampleLoader(bytes: bytes, text: text); player.delegate = probe; player.playbackRate = 4
        player.selection = NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "two-clips", contentVersion: "v1", sourceFormat: "txt"), chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: 0, length: text.utf16.count * 2), expectedText: text + text, nativePlainText: false)
        var first = true
        player.onOutputStateChange = { playing in if playing && first { first = false; started.fulfill() } }
        player.speak(AVSpeechUtterance(string: text + text))
        await fulfillment(of: [started], timeout: 8)
        XCTAssertTrue(player.pauseSpeaking(at: .immediate))
        XCTAssertTrue(player.continueSpeaking())
        await fulfillment(of: [finished], timeout: 20)
        // First output and explicit resume report the same actual clip boundary.
        // A duplicate queued clip would report that first boundary a third time.
        XCTAssertEqual(probe.boundaries.filter { $0.location == 0 }.count, 2)
        XCTAssertEqual(probe.boundaries.filter { $0.location == text.utf16.count }.count, 1)
        withExtendedLifetime(probe) { }
    }
    private func actualAudioSample(file: String, receipt: String, mime: String) async throws {
        guard let directory = ProcessInfo.processInfo.environment["LEAFHOUR_NATURAL_AUDIO_SAMPLES"] else {
            throw XCTSkip("Opt in with a task-owned directory of actual generated speech and sanitized receipts.")
        }
        let root = URL(fileURLWithPath: directory)
        let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(receipt))) as! [String: Any]
        let text = try XCTUnwrap(metadata["text"] as? String), bytes = try Data(contentsOf: root.appendingPathComponent(file))
        let started = expectation(description: "Actual generated audio reached native output"), finished = expectation(description: "Actual audio finished")
        let player = ReaderNaturalSpeechPlayer(), probe = NaturalPlaybackProbe(finished: finished)
        player.delegate = probe
        player.client = ActualSampleLoader(bytes: bytes, mime: mime, text: text)
        player.selection = NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "actual-audio", contentVersion: "v1", sourceFormat: "txt"), chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: 0, length: text.utf16.count), expectedText: text, nativePlainText: false)
        var firstOutput = true
        player.onOutputStateChange = { playing in if playing && firstOutput { firstOutput = false; started.fulfill() } }
        player.speak(AVSpeechUtterance(string: text))
        await fulfillment(of: [started], timeout: 8)
        XCTAssertTrue(player.isOutputPlaying)
        XCTAssertTrue(player.pauseSpeaking(at: .immediate))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(player.isOutputPlaying)
        player.playbackRate = 1.25
        XCTAssertTrue(player.continueSpeaking())
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertFalse(player.isOutputPlaying)
        withExtendedLifetime(probe) { }
    }
}

private struct ActualSampleLoader: NaturalSpeechLoading {
    let bytes: Data, mime: String, text: String
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: mime, range: NSRange(location: 0, length: text.utf16.count), text: text, provider: "actual-sample", model: nil))
    }
}

@MainActor private final class NaturalPlaybackProbe: NSObject, AVSpeechSynthesizerDelegate {
    let finished: XCTestExpectation
    var boundaries: [NSRange] = []
    init(finished: XCTestExpectation) { self.finished = finished }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished.fulfill() }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in XCTFail("Actual generated audio was cancelled before completion"); self.finished.fulfill() }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.boundaries.append(range) }
    }
}

private actor ResumingSampleLoader: NaturalSpeechLoading {
    let bytes: Data, text: String
    private var calls = 0
    init(bytes: Data, text: String) { self.bytes = bytes; self.text = text }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        calls += 1
        let current = calls
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: 0, length: text.utf16.count), text: text, provider: "actual-sample", model: nil))
        if current == 1 { try await Task.sleep(for: .seconds(60)) }
        else { try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: text.utf16.count, length: text.utf16.count), text: text, provider: "actual-sample", model: nil)) }
    }
}

private actor PausedNarrationLoader: NaturalSpeechLoading {
    let first: XCTestExpectation, cancelled: XCTestExpectation, resumed: XCTestExpectation
    private(set) var ids: [UUID] = []
    init(first: XCTestExpectation, cancelled: XCTestExpectation, resumed: XCTestExpectation) {
        self.first = first; self.cancelled = cancelled; self.resumed = resumed
    }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        ids.append(requestID)
        let index = ids.count
        if index == 1 { first.fulfill() } else if index == 2 { resumed.fulfill() }
        do { try await Task.sleep(for: .seconds(60)) }
        catch { if index == 1 { cancelled.fulfill() }; throw error }
    }
}

private actor V4ResumingSampleLoader: NaturalSpeechLoading {
    let bytes: Data, text: String
    private(set) var requestIDs: [UUID] = []
    init(bytes: Data, text: String) { self.bytes = bytes; self.text = text }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        requestIDs.append(requestID)
        let firstCall = requestIDs.count == 1
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/mpeg", range: NSRange(location: 0, length: text.utf16.count), text: text, provider: "elevenlabs", model: "eleven_v4"))
        if firstCall { try await Task.sleep(for: .seconds(60)) }
        else {
            try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/mpeg", range: NSRange(location: text.utf16.count, length: text.utf16.count), text: text, provider: "elevenlabs", model: "eleven_v4"))
        }
    }
}

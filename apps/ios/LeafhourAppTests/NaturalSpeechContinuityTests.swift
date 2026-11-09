import XCTest
import AVFoundation
@testable import LeafhourCore
@testable import Leafhour

@MainActor final class NaturalSpeechContinuityTests: XCTestCase {
    // A completion-triggered requeue reports false between these already-ready
    // clips. The engine must schedule both before the first one has ended.
    func testReadyClipsKeepOutputPlayingAcrossTheirBoundary() async throws {
        let finished = expectation(description: "Both clips reached output")
        let probe = ContinuityProbe(finished: finished), player = ReaderNaturalSpeechPlayer()
        player.client = ContinuityLoader(bytes: try Self.wave(), clips: 2)
        player.selection = Self.selection("One. Two.")
        player.delegate = probe
        var outputStates: [Bool] = []
        player.onOutputStateChange = { outputStates.append($0) }
        player.speak(AVSpeechUtterance(string: "One. Two."))
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(probe.boundaries, [NSRange(location: 0, length: 5), NSRange(location: 5, length: 4)])
        XCTAssertEqual(outputStates, [true, false], "Ready audio must not enter preparation again at each clip boundary")
        _ = player.stopSpeaking(at: .immediate)
    }

    func testOneNextWindowIsPreparedBeforeCurrentOutputFinishesAndAdoptedOnce() async throws {
        let prepared = expectation(description: "Bounded next window prepared")
        let firstFinished = expectation(description: "First window output finished")
        let finished = expectation(description: "Prepared window output finished")
        let loader = WindowLoader(bytes: try Self.wave(), nextStarted: prepared)
        let player = ReaderNaturalSpeechPlayer(), probe = ContinuityProbe(finished: firstFinished)
        player.client = loader; player.selection = Self.selection("First."); player.delegate = probe
        player.speak(AVSpeechUtterance(string: "First."))
        let next = Self.selection("Next.", start: 6)
        player.prepareNext(next)
        await fulfillment(of: [prepared], timeout: 2)
        XCTAssertEqual(probe.finishCount, 0, "Lookahead must begin while current output remains queued")
        await fulfillment(of: [firstFinished], timeout: 3)
        probe.finished = finished
        player.selection = next
        player.speak(AVSpeechUtterance(string: "Next."), continuing: true)
        await fulfillment(of: [finished], timeout: 3)
        let calls = await loader.selections, concurrent = await loader.maxConcurrent
        XCTAssertEqual(calls, ["First.", "Next."])
        XCTAssertEqual(concurrent, 1, "One owner may not run overlapping paid streams")
        _ = player.stopSpeaking(at: .immediate)
    }

    func testPauseCancelsLookaheadBeforeItCanBecomeAudible() async throws {
        let prepared = expectation(description: "Next stream started"), cancelled = expectation(description: "Next stream cancelled")
        let loader = WindowLoader(bytes: try Self.wave(), nextStarted: prepared, nextCancelled: cancelled, blockNext: true)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = Self.selection("First.")
        player.speak(AVSpeechUtterance(string: "First."))
        player.prepareNext(Self.selection("Next.", start: 6))
        await fulfillment(of: [prepared], timeout: 2)
        XCTAssertTrue(player.pauseSpeaking(at: .immediate))
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertFalse(player.isOutputPlaying)
        _ = player.stopSpeaking(at: .immediate)
    }

    func testAutomaticAdvanceAdoptsAStillPreparingWindowWithoutAnotherRequest() async throws {
        let prepared = expectation(description: "Next request began"), firstFinished = expectation(description: "First output finished")
        let finished = expectation(description: "Adopted request output finished")
        let loader = WindowLoader(bytes: try Self.wave(), nextStarted: prepared, delayNext: true)
        let player = ReaderNaturalSpeechPlayer(), probe = ContinuityProbe(finished: firstFinished)
        player.client = loader; player.selection = Self.selection("First."); player.delegate = probe
        player.speak(AVSpeechUtterance(string: "First."))
        let next = Self.selection("Next.", start: 6)
        player.prepareNext(next)
        await fulfillment(of: [prepared, firstFinished], timeout: 3)
        probe.finished = finished; player.selection = next
        player.speak(AVSpeechUtterance(string: "Next."), continuing: true)
        await loader.releaseNext()
        await fulfillment(of: [finished], timeout: 3)
        let calls = await loader.selections
        XCTAssertEqual(calls, ["First.", "Next."])
        _ = player.stopSpeaking(at: .immediate)
    }

    func testManualReplacementDiscardsPreparedWords() async throws {
        let prepared = expectation(description: "Old lookahead prepared"), finished = expectation(description: "Manual destination finished")
        let loader = WindowLoader(bytes: try Self.wave(), nextStarted: prepared)
        let player = ReaderNaturalSpeechPlayer(), probe = ContinuityProbe(finished: finished)
        player.client = loader; player.selection = Self.selection("First."); player.delegate = probe
        player.speak(AVSpeechUtterance(string: "First."))
        player.prepareNext(Self.selection("Next.", start: 6))
        await fulfillment(of: [prepared], timeout: 2)
        player.selection = Self.selection("Manual.", passage: "p2")
        player.speak(AVSpeechUtterance(string: "Manual."))
        await fulfillment(of: [finished], timeout: 3)
        XCTAssertEqual(probe.words.last, "Manual.")
        XCTAssertFalse(probe.words.contains("Next."))
        _ = player.stopSpeaking(at: .immediate)
    }

    func testChangedSourceVersionCannotAdoptOldPreparedAudio() async throws {
        let prepared = expectation(description: "Old version prepared"), firstFinished = expectation(description: "First output finished")
        let finished = expectation(description: "New version output finished")
        let loader = WindowLoader(bytes: try Self.wave(), nextStarted: prepared)
        let player = ReaderNaturalSpeechPlayer(), probe = ContinuityProbe(finished: firstFinished)
        player.client = loader; player.selection = Self.selection("First."); player.delegate = probe
        player.speak(AVSpeechUtterance(string: "First."))
        player.prepareNext(Self.selection("Next.", start: 6))
        await fulfillment(of: [prepared, firstFinished], timeout: 3)
        probe.finished = finished
        player.selection = Self.selection("Next.", start: 6, version: "v2")
        player.speak(AVSpeechUtterance(string: "Next."), continuing: true)
        await fulfillment(of: [finished], timeout: 3)
        let versions = await loader.versions
        XCTAssertEqual(versions, ["v1", "v1", "v2"])
        _ = player.stopSpeaking(at: .immediate)
    }

    private static func selection(_ text: String, start: Int = 0, passage: String = "p1", version: String = "v1") -> NaturalNarrationSelection {
        NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "continuity", contentVersion: version, sourceFormat: "txt"),
            chapterID: "ch1", passageID: passage, sourceRange: NSRange(location: start, length: text.utf16.count), expectedText: text, nativePlainText: false)
    }

    /// Local deterministic PCM exercises real scheduling without a paid provider.
    private static func wave() throws -> Data {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_000))
        buffer.frameLength = 12_000
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<12_000 { samples[index] = 0.01 * sin(Float(index) * 2 * .pi * 220 / 24_000) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }
}

private struct ContinuityLoader: NaturalSpeechLoading {
    let bytes: Data
    let clips: Int
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        let pieces = clips == 2 ? ["One. ", "Two."] : [selection.expectedText]
        var offset = 0
        for text in pieces {
            try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: offset, length: text.utf16.count), text: text, provider: "fixture", model: nil))
            offset += text.utf16.count
        }
    }
}

@MainActor private final class ContinuityProbe: NSObject, AVSpeechSynthesizerDelegate {
    var finished: XCTestExpectation
    var boundaries: [NSRange] = []
    var words: [String] = []
    var finishCount = 0
    init(finished: XCTestExpectation) { self.finished = finished }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finishCount += 1; self.finished.fulfill() }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in XCTFail("Fixture audio unexpectedly cancelled"); self.finished.fulfill() }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.boundaries.append(range); self.words.append(utterance.speechString) }
    }
}

private actor WindowLoader: NaturalSpeechLoading {
    let bytes: Data
    let nextStarted: XCTestExpectation
    let nextCancelled: XCTestExpectation?
    let blockNext: Bool
    let delayNext: Bool
    private var nextReleased = false
    private(set) var selections: [String] = []
    private(set) var versions: [String] = []
    private var concurrent = 0
    private(set) var maxConcurrent = 0
    init(bytes: Data, nextStarted: XCTestExpectation, nextCancelled: XCTestExpectation? = nil, blockNext: Bool = false, delayNext: Bool = false) {
        self.bytes = bytes; self.nextStarted = nextStarted; self.nextCancelled = nextCancelled; self.blockNext = blockNext; self.delayNext = delayNext
    }
    func releaseNext() { nextReleased = true }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        concurrent += 1; maxConcurrent = max(maxConcurrent, concurrent)
        defer { concurrent -= 1 }
        selections.append(selection.expectedText)
        versions.append(selection.identity.contentVersion)
        if selection.expectedText == "Next." {
            if selections.filter({ $0 == "Next." }).count == 1 { nextStarted.fulfill() }
            if blockNext {
                do { try await Task.sleep(for: .seconds(60)) }
                catch { nextCancelled?.fulfill(); throw error }
            }
            while delayNext && !nextReleased { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: 0, length: selection.expectedText.utf16.count), text: selection.expectedText, provider: "fixture", model: nil))
    }
}

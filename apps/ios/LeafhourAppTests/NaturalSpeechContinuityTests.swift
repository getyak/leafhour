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

    func testStandardEditionPreparesFullNextPassageAcrossChapterBeforeOutputEnds() async throws {
        let prepared = expectation(description: "Next chapter prepared before current output ends")
        let firstFinished = expectation(description: "First output finished"), lastFinished = expectation(description: "Next chapter output finished")
        let nextText = String(repeating: "Next chapter. ", count: 100)
        let loader = EditionWindowLoader(bytes: try Self.wave(), prepared: prepared)
        let player = ReaderNaturalSpeechPlayer(), probe = ContinuityProbe(finished: firstFinished)
        player.client = loader; player.selection = Self.selection("First."); player.delegate = probe
        player.speak(AVSpeechUtterance(string: "First."))
        let next = NaturalNarrationSelection(identity: Self.selection("First.").identity, chapterID: "ch2", passageID: "p2",
            sourceRange: NSRange(location: 0, length: nextText.utf16.count), expectedText: nextText, nativePlainText: false, editionSourceText: nextText)
        player.prepareNext(next)
        await fulfillment(of: [prepared], timeout: 2)
        XCTAssertEqual(probe.finishCount, 0)
        await fulfillment(of: [firstFinished], timeout: 3)
        probe.finished = lastFinished; player.selection = next
        player.speak(AVSpeechUtterance(string: nextText), continuing: true)
        await fulfillment(of: [lastFinished], timeout: 3)
        let chapters = await loader.chapters
        XCTAssertEqual(chapters, ["ch1", "ch2"], "Adopt the exact prepared request without paying again")
        _ = player.stopSpeaking(at: .immediate)
    }

    func testSpeedChangePrefetchesUsingActualBufferedSeconds() async throws {
        let prepared = expectation(description: "Next window enters buffer at double speed")
        let loader = EditionWindowLoader(bytes: try Self.wave(seconds: 180), prepared: prepared)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = Self.selection("First.")
        player.speak(AVSpeechUtterance(string: "First."))
        let next = NaturalNarrationSelection(identity: Self.selection("First.").identity, chapterID: "ch2", passageID: "p2",
            sourceRange: NSRange(location: 0, length: 5), expectedText: "Next.", nativePlainText: false, editionSourceText: "Next.")
        player.prepareNext(next)
        try await Task.sleep(for: .milliseconds(200))
        let normalSpeed = await loader.chapters
        XCTAssertEqual(normalSpeed, ["ch1"], "180 seconds is already above the 120-second lookahead threshold at normal speed")
        player.playbackRate = 2
        await fulfillment(of: [prepared], timeout: 2)
        let doubleSpeed = await loader.chapters
        XCTAssertEqual(doubleSpeed, ["ch1", "ch2"])
        _ = player.stopSpeaking(at: .immediate)
    }

    func testTenShortPassagesArePreparedWhileFirstAudioContinues() async throws {
        let ready = expectation(description: "All ten short passages entered the buffer")
        let rows = (0..<10).map { Self.editionSelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 2), lastPassage: "p9", ready: ready)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText))
        player.prepareNext(rows[1])
        await fulfillment(of: [ready], timeout: 1.5)
        let calls = await loader.passageIDs, concurrent = await loader.maxConcurrent
        XCTAssertEqual(calls, (0..<10).map { "p\($0)" })
        XCTAssertEqual(concurrent, 1, "Durable request journal remains serial")
        XCTAssertTrue(player.isOutputPlaying, "The first two-second paragraph must continue while several successors are prepared")
        _ = player.stopSpeaking(at: .immediate)
    }

    func testVerifiedLegacyWindowsRefillSeriallyAndUseAbsoluteSourceEnds() async throws {
        let ready = expectation(description: "Several verified legacy windows prepared during first output")
        let rows = (0..<5).map { Self.legacySelection(index: $0, start: 37) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 4), lastPassage: "p4", ready: ready)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = rows[0]
        var resolved: [String] = []
        player.nextEditionSelection = { previous, end, _ in
            XCTAssertEqual(end, NSMaxRange(previous.sourceRange), "Legacy received ranges are relative to the selected substring")
            resolved.append(previous.passageID)
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText))
        player.prepareNext(rows[1])
        await fulfillment(of: [ready], timeout: 3)
        let calls = await loader.passageIDs, concurrent = await loader.maxConcurrent
        XCTAssertEqual(calls, (0..<5).map { "p\($0)" })
        XCTAssertEqual(concurrent, 1)
        XCTAssertTrue(player.isOutputPlaying, "Refill must not hold the first clip for a long warmup")
        XCTAssertTrue(resolved.contains("p1"))
        _ = player.stopSpeaking(at: .immediate)
    }

    func testLegacyQueueStopsAtTwelveFutureWindows() async throws {
        let ready = expectation(description: "Twelve future windows reached the hard boundary")
        let rows = (0..<30).map { Self.legacySelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 4), lastPassage: "p12", ready: ready)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [ready], timeout: 3)
        try await Task.sleep(for: .milliseconds(200))
        let calls = await loader.passageIDs
        XCTAssertEqual(calls, (0...12).map { "p\($0)" })
        _ = player.stopSpeaking(at: .immediate)
    }

    func testLegacyQueueReservesAllTwentyPossibleServiceClips() async throws {
        let ready = expectation(description: "One conservative legacy reservation fits")
        let rows = (0..<5).map { Self.legacySelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 4), lastPassage: "p1", ready: ready)
        let player = ReaderNaturalSpeechPlayer(maximumBufferedBlocks: 21)
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [ready], timeout: 3)
        try await Task.sleep(for: .milliseconds(200))
        let calls = await loader.passageIDs
        XCTAssertEqual(calls, ["p0", "p1"], "A thousand-unit legacy window can contain multiple service blocks")
        _ = player.stopSpeaking(at: .immediate)
    }

    func testStandardBufferTargetsRealSecondsAndRefillsForDoubleSpeed() async throws {
        let normalReady = expectation(description: "At least three minutes of original-speed audio prepared")
        let doubleReady = expectation(description: "At least six minutes of original-speed audio prepared")
        let rows = (0..<30).map { Self.editionSelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 30), lastPassage: "p5", ready: normalReady)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [normalReady], timeout: 4)
        try await Task.sleep(for: .milliseconds(250))
        let normal = await loader.passageIDs
        XCTAssertTrue((6...7).contains(normal.count), "Stop filling near 180 actual seconds, rather than processing the entire book")
        XCTAssertGreaterThan(player.bufferedPlaybackSeconds, 178)
        XCTAssertLessThanOrEqual(player.bufferedPlaybackSeconds, 210)
        await loader.signal(passage: "p11", ready: doubleReady)
        player.playbackRate = 2
        await fulfillment(of: [doubleReady], timeout: 4)
        try await Task.sleep(for: .milliseconds(250))
        let doubled = await loader.passageIDs
        XCTAssertTrue((12...13).contains(doubled.count), "Two-times playback needs twice the saved source audio")
        XCTAssertGreaterThan(player.bufferedPlaybackSeconds, 178)
        XCTAssertLessThanOrEqual(player.bufferedPlaybackSeconds, 195)
        _ = player.stopSpeaking(at: .immediate)
    }

    func testBufferedWindowsAdoptAcrossAChapterWithoutAnotherGenerationRequest() async throws {
        let ready = expectation(description: "Whole short fixture prepared"), firstFinished = expectation(description: "First window finished")
        let rows = (0..<10).map { Self.editionSelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(), lastPassage: "p9", ready: ready)
        let player = ReaderNaturalSpeechPlayer(), probe = ContinuityProbe(finished: firstFinished)
        player.client = loader; player.selection = rows[0]; player.delegate = probe
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [ready, firstFinished], timeout: 3)
        for index in 1...5 {
            let finished = expectation(description: "Prepared window \(index) played")
            probe.finished = finished; player.selection = rows[index]
            player.speak(AVSpeechUtterance(string: rows[index].expectedText), continuing: true)
            await fulfillment(of: [finished], timeout: 2)
        }
        let calls = await loader.passageIDs, concurrent = await loader.maxConcurrent
        XCTAssertEqual(calls, (0..<10).map { "p\($0)" })
        XCTAssertEqual(concurrent, 1)
        XCTAssertEqual(probe.words.last, rows[5].expectedText)
        XCTAssertEqual(rows[5].chapterID, "ch2")
        _ = player.stopSpeaking(at: .immediate)
    }

    func testSourceBlockCeilingStopsShortPassageLookaheadBeforeTheWholeBook() async throws {
        let ready = expectation(description: "A bounded set of short windows prepared")
        let rows = (0..<30).map { Self.editionSelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 2), lastPassage: "p3", ready: ready)
        let player = ReaderNaturalSpeechPlayer(maximumBufferedBlocks: 4)
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [ready], timeout: 1.5)
        try await Task.sleep(for: .milliseconds(250))
        let calls = await loader.passageIDs
        XCTAssertEqual(calls, ["p0", "p1", "p2", "p3"])
        XCTAssertTrue(player.isOutputPlaying)
        _ = player.stopSpeaking(at: .immediate)
    }

    func testPauseRetiresEveryPreparedAndInFlightSuccessor() async throws { try await assertBufferRetires(navigating: false) }
    func testNavigationRetiresLookaheadWithoutRestartingItsTimer() async throws { try await assertBufferRetires(navigating: true) }
    func testLegacyPauseCancelsTheOriginalInFlightSuccessorAndStopsRefilling() async throws {
        try await assertBufferRetires(navigating: false, legacy: true)
    }
    func testLegacyNavigationCancelsLookaheadWithoutRestartingItsTimer() async throws {
        try await assertBufferRetires(navigating: true, legacy: true)
    }

    private func assertBufferRetires(navigating: Bool, legacy: Bool = false) async throws {
        let started = expectation(description: "Fourth window has an in-flight request"), cancelled = expectation(description: "That exact request cancelled")
        let rows = (0..<20).map { legacy ? Self.legacySelection(index: $0) : Self.editionSelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 2), lastPassage: "p19", ready: nil,
            blockedPassage: "p3", blockedStarted: started, blockedCancelled: cancelled)
        let player = ReaderNaturalSpeechPlayer()
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [started], timeout: 1.5)
        if navigating { player.cancelPreparedNext() } else { XCTAssertTrue(player.pauseSpeaking(at: .immediate)) }
        await fulfillment(of: [cancelled], timeout: 1)
        try await Task.sleep(for: .milliseconds(600))
        let calls = await loader.passageIDs
        XCTAssertEqual(calls, ["p0", "p1", "p2", "p3"], "Retired work may not silently grow again")
        XCTAssertEqual(player.isOutputPlaying, navigating)
        _ = player.stopSpeaking(at: .immediate)
    }

    private static func legacySelection(index: Int, start: Int = 0) -> NaturalNarrationSelection {
        let text = "Passage \(index)."
        return NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "legacy-buffer", contentVersion: "v1", sourceFormat: "txt"),
            chapterID: "ch1", passageID: "p\(index)", sourceRange: NSRange(location: start, length: text.utf16.count),
            expectedText: text, nativePlainText: false, sourceFingerprint: String(repeating: "a", count: 64))
    }

    private static func editionSelection(index: Int, version: String = "v1") -> NaturalNarrationSelection {
        let text = "Passage \(index)."
        return NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "buffer", contentVersion: version, sourceFormat: "txt"),
            chapterID: index < 5 ? "ch1" : "ch2", passageID: "p\(index)", sourceRange: NSRange(location: 0, length: text.utf16.count),
            expectedText: text, nativePlainText: false, editionSourceText: text, editionModel: "fixture", editionVoiceID: "fixture")
    }

    private static func selection(_ text: String, start: Int = 0, passage: String = "p1", version: String = "v1") -> NaturalNarrationSelection {
        NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: "isolated", bookID: "continuity", contentVersion: version, sourceFormat: "txt"),
            chapterID: "ch1", passageID: passage, sourceRange: NSRange(location: start, length: text.utf16.count), expectedText: text, nativePlainText: false)
    }

    /// Local deterministic PCM exercises real scheduling without a paid provider.
    static func wave(seconds: Double = 0.5) throws -> Data {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let frames = Int(24_000 * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<frames { samples[index] = 0.01 * sin(Float(index) * 2 * .pi * 220 / 24_000) }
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

private actor EditionWindowLoader: NaturalSpeechLoading {
    let bytes: Data, prepared: XCTestExpectation
    var chapters: [String] = []
    init(bytes: Data, prepared: XCTestExpectation) { self.bytes = bytes; self.prepared = prepared }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        chapters.append(selection.chapterID)
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: 0, length: selection.expectedText.utf16.count), text: selection.expectedText, provider: "fixture", model: nil))
        if selection.chapterID == "ch2" { prepared.fulfill() }
    }
}

private actor BufferWindowLoader: NaturalSpeechLoading {
    let bytes: Data, lastPassage: String, ready: XCTestExpectation?
    var passageIDs: [String] = []
    var concurrent = 0, maxConcurrent = 0
    private var extraSignals: [String: XCTestExpectation] = [:]
    private var signalled = false
    private let blockedPassage: String?
    private let blockedStarted: XCTestExpectation?
    private let blockedCancelled: XCTestExpectation?
    func signal(passage: String, ready: XCTestExpectation) { extraSignals[passage] = ready }
    init(bytes: Data, lastPassage: String, ready: XCTestExpectation?, blockedPassage: String? = nil, blockedStarted: XCTestExpectation? = nil, blockedCancelled: XCTestExpectation? = nil) {
        self.bytes = bytes; self.lastPassage = lastPassage; self.ready = ready
        self.blockedPassage = blockedPassage; self.blockedStarted = blockedStarted; self.blockedCancelled = blockedCancelled
    }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        concurrent += 1; maxConcurrent = max(maxConcurrent, concurrent)
        defer { concurrent -= 1 }
        passageIDs.append(selection.passageID)
        try await Task.sleep(for: .milliseconds(20))
        if selection.passageID == blockedPassage {
            blockedStarted?.fulfill()
            do { try await Task.sleep(for: .seconds(60)) }
            catch { blockedCancelled?.fulfill(); throw error }
        }
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: 0, length: selection.expectedText.utf16.count), text: selection.expectedText, provider: "fixture", model: "fixture"))
        if selection.passageID == lastPassage, !signalled { signalled = true; ready?.fulfill() }
        extraSignals.removeValue(forKey: selection.passageID)?.fulfill()
    }
}

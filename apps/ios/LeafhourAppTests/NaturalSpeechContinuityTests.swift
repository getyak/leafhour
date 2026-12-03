import XCTest
import AVFoundation
@testable import LeafhourCore
@testable import Leafhour

@MainActor final class NaturalSpeechContinuityTests: XCTestCase {
    // A completion-triggered requeue reports false between these already-ready
    // clips. The engine must schedule both before the first one has ended.
    func testReadyClipsKeepOutputPlayingAcrossTheirBoundary() async throws {
        let finished = expectation(description: "Both clips reached output")
        let diagnostic = ContinuityDiagnostic()
        let probe = ContinuityProbe(finished: finished, diagnostic: diagnostic), player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = ContinuityLoader(bytes: try Self.wave(), clips: 2, diagnostic: diagnostic)
        player.selection = Self.selection("One. Two.")
        player.delegate = probe
        var outputStates: [Bool] = []
        player.onOutputStateChange = { [weak player] output in
            outputStates.append(output)
            diagnostic.record("output_changed", output: output, preparedEnd: player?.currentPreparedEnd,
                bufferedSeconds: player?.bufferedPlaybackSeconds)
        }
        diagnostic.record("speak_requested")
        player.speak(AVSpeechUtterance(string: "One. Two."))
        await fulfillment(of: [finished], timeout: 5)
        let report = diagnostic.report(preparedEnd: player.currentPreparedEnd, bufferedSeconds: player.bufferedPlaybackSeconds,
            output: player.isOutputPlaying, finishCount: probe.finishCount, boundaries: probe.boundaries,
            outputStates: outputStates, errorNoticePresent: player.errorNotice != nil)
        print("LEAFHOUR_READY_CLIPS_DIAGNOSTIC " + report)
        let attachment = XCTAttachment(string: report)
        attachment.name = "Ready clip software callback stages"; attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertEqual(probe.boundaries, [NSRange(location: 0, length: 5), NSRange(location: 5, length: 4)], report)
        XCTAssertEqual(outputStates, [true, false], "Ready audio must not enter preparation again at each clip boundary. " + report)
    }

    func testGeminiAtOneAndAHalfSpeedFallsBackAtTheEndOfTheLastPlayedClip() async throws {
        let fallback = expectation(description: "Playback handed back the first unread source offset")
        let probe = GeminiHandoffProbe(fallback: fallback)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = GeminiDelayedTailLoader(bytes: try Self.wave(seconds: 1))
        player.voiceID = "Kore"
        player.playbackRate = 1.5
        player.selection = Self.selection("First. Second.", start: 20)
        player.delegate = probe
        player.speak(AVSpeechUtterance(string: "First. Second."))
        await fulfillment(of: [fallback], timeout: 3)
        XCTAssertEqual(probe.played, [NSRange(location: 0, length: 7)])
        XCTAssertEqual(player.fallbackSpokenOffset, 27)
    }

    func testGeminiLookaheadTargetsSixtySecondsAtTheActualPlaybackRate() async throws {
        let sources = (0..<5).map { Self.legacySelection(index: $0) }
        let twoReady = expectation(description: "Two upcoming windows supply more than sixty playable seconds")
        let extra = expectation(description: "Do not synthesize beyond the chosen buffer")
        extra.isInverted = true
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 33), lastPassage: "p2", ready: twoReady,
            forbiddenPassage: "p3", forbiddenStarted: extra)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = loader; player.voiceID = "Kore"; player.playbackRate = 1.5
        player.selection = sources[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = sources.firstIndex(where: { $0.passageID == previous.passageID }),
                  index + 1 < sources.count else { return nil }
            return (sources[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: sources[0].expectedText))
        player.prepareNext(sources[1])
        await fulfillment(of: [twoReady], timeout: 3)
        await fulfillment(of: [extra], timeout: 0.5)
        XCTAssertGreaterThan(player.bufferedPlaybackSeconds, 60)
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
        // The real audio engine can take several seconds to drain on a busy CI simulator.
        await fulfillment(of: [prepared, firstFinished], timeout: 10)
        probe.finished = finished; player.selection = next
        player.speak(AVSpeechUtterance(string: "Next."), continuing: true)
        await loader.releaseNext()
        await fulfillment(of: [finished], timeout: 10)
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
        let initialPrepared = expectation(description: "The complete 180-second initial window is decoded and prepared")
        let started = expectation(description: "Initial audio reached actual output")
        let premature = expectation(description: "Next window must not start above the normal-speed buffer threshold")
        premature.isInverted = true
        let prepared = expectation(description: "Next window enters buffer at double speed")
        let loader = EditionWindowLoader(bytes: try Self.wave(seconds: 0.1), prepared: prepared,
            initialBytes: try Self.wave(seconds: 180), normalSpeedNextStarted: premature)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        let initial = NaturalNarrationSelection(identity: Self.selection("First.").identity, chapterID: "ch1", passageID: "p1",
            sourceRange: NSRange(location: 0, length: 6), expectedText: "First.", nativePlainText: false, editionSourceText: "First.")
        player.client = loader; player.selection = initial
        var observedPreparation = false, observedOutput = false
        player.onWindowPrepared = { selection, end in
            if selection.chapterID == "ch1", !observedPreparation {
                observedPreparation = true; XCTAssertEqual(end, 6); initialPrepared.fulfill()
            }
        }
        player.onOutputStateChange = { playing in
            if playing, !observedOutput { observedOutput = true; started.fulfill() }
        }
        player.speak(AVSpeechUtterance(string: "First."))
        await fulfillment(of: [initialPrepared, started], timeout: 3)
        XCTAssertEqual(player.currentPreparedEnd, 6)
        XCTAssertTrue(player.isOutputPlaying)
        XCTAssertGreaterThan(player.bufferedPlaybackSeconds, 120)
        XCTAssertLessThanOrEqual(player.bufferedPlaybackSeconds, 180.1)
        let next = NaturalNarrationSelection(identity: initial.identity, chapterID: "ch2", passageID: "p2",
            sourceRange: NSRange(location: 0, length: 5), expectedText: "Next.", nativePlainText: false, editionSourceText: "Next.")
        player.prepareNext(next)
        // Observe the forbidden request event across two prefetch-monitor ticks,
        // after establishing the actual decoded and playing buffer.
        await fulfillment(of: [premature], timeout: 1)
        let normalSpeed = await loader.chapters
        XCTAssertEqual(normalSpeed, ["ch1"], "180 seconds is already above the 120-second lookahead threshold at normal speed")
        await loader.allowNextWindow()
        player.playbackRate = 2
        XCTAssertLessThan(player.bufferedPlaybackSeconds, 120)
        await fulfillment(of: [prepared], timeout: 2)
        let doubleSpeed = await loader.chapters
        XCTAssertEqual(doubleSpeed, ["ch1", "ch2"])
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
        let started = expectation(description: "First clip reached actual output before future audio is ready")
        let blocked = expectation(description: "First future window is waiting at its generation barrier")
        let ready = expectation(description: "Several verified legacy windows prepared during first output")
        let rows = (0..<5).map { Self.legacySelection(index: $0, start: 37) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 4), lastPassage: "p4", ready: ready,
            blockedPassage: "p1", blockedStarted: blocked)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = loader; player.selection = rows[0]
        var observedFirstOutput = false
        player.onOutputStateChange = { playing in
            if playing, !observedFirstOutput { observedFirstOutput = true; started.fulfill() }
        }
        var resolved: [String] = []
        player.nextEditionSelection = { previous, end, _ in
            XCTAssertEqual(end, NSMaxRange(previous.sourceRange), "Legacy received ranges are relative to the selected substring")
            resolved.append(previous.passageID)
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText))
        player.prepareNext(rows[1])
        // Download completion and the real played-sample callback have no
        // ordering guarantee. Hold the next window until output proves that
        // playback does not wait for a fully prepared future queue.
        await fulfillment(of: [blocked, started], timeout: 3)
        XCTAssertTrue(player.isOutputPlaying, "First output must start while the future window is still blocked")
        let waitingCalls = await loader.passageIDs
        XCTAssertEqual(waitingCalls, ["p0", "p1"], "Future preparation must stay blocked until actual output is observed")
        await loader.releaseBlockedPassage()
        await fulfillment(of: [ready], timeout: 3)
        let calls = await loader.passageIDs, concurrent = await loader.maxConcurrent
        XCTAssertEqual(calls, (0..<5).map { "p\($0)" })
        XCTAssertEqual(concurrent, 1)
        XCTAssertTrue(player.isOutputPlaying, "Actual first output must continue while verified successors refill")
        XCTAssertTrue(resolved.contains("p1"))
    }

    func testLegacyQueueStopsAtTwelveFutureWindows() async throws {
        let initialized = expectation(description: "Initial audio is prepared and the first future window is blocked")
        let ready = expectation(description: "Twelve future windows reached the hard boundary")
        let checked = expectation(description: "The complete twelfth future window asks for its successor")
        let forbidden = expectation(description: "A thirteenth future request must never start")
        forbidden.isInverted = true
        let rows = (0..<30).map { Self.legacySelection(index: $0) }
        // This tests a source-window ceiling, independently of short first-clip
        // exhaustion, artificial request latency, or the duration ceiling.
        let firstAudio = try Self.wave(seconds: 30), futureAudio = try Self.wave(seconds: 0.1)
        let loader = BufferWindowLoader(bytes: futureAudio, lastPassage: "p12", ready: ready,
            blockedPassage: "p1", blockedStarted: initialized, audioByPassage: ["p0": firstAudio], delayMilliseconds: 0,
            forbiddenPassage: "p13", forbiddenStarted: forbidden)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = loader; player.selection = rows[0]
        var observedBoundary = false
        player.nextEditionSelection = { previous, _, _ in
            if previous.passageID == "p12", !observedBoundary { observedBoundary = true; checked.fulfill() }
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }), index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText)); player.prepareNext(rows[1])
        await fulfillment(of: [initialized], timeout: 3)
        await loader.releaseBlockedPassage()
        await fulfillment(of: [ready, checked], timeout: 3)
        XCTAssertLessThan(player.bufferedPlaybackSeconds, 120, "The duration target must not hide a missing twelve-window ceiling")
        await fulfillment(of: [forbidden], timeout: 1)
        let calls = await loader.passageIDs
        XCTAssertEqual(calls, (0...12).map { "p\($0)" })
        let concurrent = await loader.maxConcurrent
        XCTAssertEqual(concurrent, 1)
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

    func testChangedFutureSourceKeepsTheAudioPrefixAndReplacesOnlyTheStaleTail() async throws {
        let outputStarted = expectation(description: "First window reaches the audio output")
        let staleStarted = expectation(description: "Stale third window is in flight")
        staleStarted.assertForOverFulfill = false
        let staleCancelled = expectation(description: "Cancel the stale request")
        let refilled = expectation(description: "Current fourth window prepares")
        var rows = (0..<4).map { Self.editionSelection(index: $0) }
        let stale = rows[2], replacement = "New source."
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 4), lastPassage: "p3", ready: refilled,
            blockedPassage: "p2", blockedStarted: staleStarted, blockedCancelled: staleCancelled)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = loader; player.selection = rows[0]
        var observedFirstOutput = false
        player.onOutputStateChange = { playing in
            if playing, !observedFirstOutput { observedFirstOutput = true; outputStarted.fulfill() }
        }
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }),
                  index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText))
        player.prepareNext(rows[1])
        await fulfillment(of: [staleStarted, outputStarted], timeout: 3)
        rows[2] = NaturalNarrationSelection(identity: stale.identity, chapterID: stale.chapterID,
            passageID: stale.passageID, sourceRange: NSRange(location: 0, length: replacement.utf16.count),
            expectedText: replacement, nativePlainText: false, editionSourceText: replacement,
            editionModel: stale.editionModel, editionVoiceID: stale.editionVoiceID)
        player.revalidatePreparedWindows { selection, _ in
            selection.passageID != stale.passageID || selection.expectedText == replacement
        }
        await fulfillment(of: [staleCancelled], timeout: 2)
        await loader.releaseBlockedPassage()
        await fulfillment(of: [refilled], timeout: 2)
        let requests = await loader.passageIDs
        XCTAssertEqual(requests, ["p0", "p1", "p2", "p2", "p3"])
        XCTAssertTrue(player.isOutputPlaying)
    }

    func testPauseKeepsCompletedLookaheadAndResumesFromItsTail() async throws {
        let pending = expectation(description: "Fourth window is in flight")
        pending.assertForOverFulfill = false
        let cancelled = expectation(description: "Pause cancels the uncompleted request")
        let refilled = expectation(description: "Playback refills after the retained windows")
        let rows = (0..<5).map { Self.editionSelection(index: $0) }
        let loader = BufferWindowLoader(bytes: try Self.wave(seconds: 4), lastPassage: "p4", ready: refilled,
            blockedPassage: "p3", blockedStarted: pending, blockedCancelled: cancelled)
        let player = ReaderNaturalSpeechPlayer()
        defer { _ = player.stopSpeaking(at: .immediate) }
        player.client = loader; player.selection = rows[0]
        player.nextEditionSelection = { previous, _, _ in
            guard let index = rows.firstIndex(where: { $0.passageID == previous.passageID }),
                  index + 1 < rows.count else { return nil }
            return (rows[index + 1], "original")
        }
        player.speak(AVSpeechUtterance(string: rows[0].expectedText))
        player.prepareNext(rows[1])
        await fulfillment(of: [pending], timeout: 2)
        XCTAssertTrue(player.pauseSpeaking(at: .immediate))
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertGreaterThan(player.bufferedPlaybackSeconds, 8, "Pause retains the two fully prepared future windows")
        await loader.releaseBlockedPassage()
        XCTAssertTrue(player.continueSpeaking())
        await fulfillment(of: [refilled], timeout: 2)
        let calls = await loader.passageIDs
        XCTAssertEqual(calls, ["p0", "p1", "p2", "p3", "p3", "p4"], "Only unfinished work needs to be prepared again")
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

@MainActor private final class GeminiHandoffProbe: NSObject, AVSpeechSynthesizerDelegate {
    let fallback: XCTestExpectation
    var played: [NSRange] = []
    init(fallback: XCTestExpectation) { self.fallback = fallback }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.fallback.fulfill() }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.played.append(range) }
    }
}

private struct GeminiDelayedTailLoader: NaturalSpeechLoading {
    let bytes: Data
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: 0, length: 7),
            text: "First. ", provider: "gemini", model: "gemini-3.8-flash-lite-tts"))
        try await Task.sleep(for: .seconds(20))
    }
}

private struct ContinuityLoader: NaturalSpeechLoading {
    let bytes: Data
    let clips: Int
    let diagnostic: ContinuityDiagnostic?
    init(bytes: Data, clips: Int, diagnostic: ContinuityDiagnostic? = nil) {
        self.bytes = bytes; self.clips = clips; self.diagnostic = diagnostic
    }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        let pieces = clips == 2 ? ["One. ", "Two."] : [selection.expectedText]
        var offset = 0
        for (index, text) in pieces.enumerated() {
            diagnostic?.record("load_offer", clipIndex: index, range: NSRange(location: offset, length: text.utf16.count))
            try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: "audio/wav", range: NSRange(location: offset, length: text.utf16.count), text: text, provider: "fixture", model: nil))
            diagnostic?.record("load_delivered", clipIndex: index)
            offset += text.utf16.count
        }
        diagnostic?.record("load_complete")
    }
}

@MainActor private final class ContinuityProbe: NSObject, AVSpeechSynthesizerDelegate {
    private nonisolated let diagnostic: ContinuityDiagnostic?
    var finished: XCTestExpectation
    var boundaries: [NSRange] = []
    var words: [String] = []
    var finishCount = 0
    init(finished: XCTestExpectation, diagnostic: ContinuityDiagnostic? = nil) { self.finished = finished; self.diagnostic = diagnostic }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        diagnostic?.record("delegate_finish_received")
        Task { @MainActor in
            self.diagnostic?.record("probe_finish_applied")
            self.finishCount += 1; self.finished.fulfill()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        diagnostic?.record("delegate_cancel_received")
        Task { @MainActor in
            self.diagnostic?.record("probe_cancel_applied")
            XCTFail("Fixture audio unexpectedly cancelled"); self.finished.fulfill()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        diagnostic?.record("delegate_boundary_received", range: range)
        Task { @MainActor in
            self.diagnostic?.record("probe_boundary_applied", range: range)
            self.boundaries.append(range); self.words.append(utterance.speechString)
        }
    }
}

/// Bounded test-only observations of software callbacks, never acoustic proof.
/// Events contain fixed stage labels, times and numeric state; no source text,
/// account identifiers, URLs or credentials are recorded.
private final class ContinuityDiagnostic: @unchecked Sendable {
    private let lock = NSLock()
    private let started = ProcessInfo.processInfo.systemUptime
    private var events: [[String: Any]] = []
    private var dropped = 0
    func record(_ phase: String, clipIndex: Int? = nil, range: NSRange? = nil, output: Bool? = nil,
                preparedEnd: Int? = nil, bufferedSeconds: Double? = nil) {
        var event: [String: Any] = ["phase": phase, "seconds": ProcessInfo.processInfo.systemUptime - started,
            "mainThread": Thread.isMainThread]
        if let clipIndex { event["clipIndex"] = clipIndex }
        if let range { event["rangeLocation"] = range.location; event["rangeLength"] = range.length }
        if let output { event["output"] = output }
        if let preparedEnd { event["preparedEnd"] = preparedEnd }
        if let bufferedSeconds, bufferedSeconds.isFinite { event["bufferedSeconds"] = bufferedSeconds }
        lock.lock(); defer { lock.unlock() }
        if events.count < 64 { events.append(event) } else { dropped += 1 }
    }
    func report(preparedEnd: Int?, bufferedSeconds: Double, output: Bool, finishCount: Int,
                boundaries: [NSRange], outputStates: [Bool], errorNoticePresent: Bool) -> String {
        lock.lock(); let savedEvents = events, savedDropped = dropped; lock.unlock()
        let prepared: Any = preparedEnd.map { $0 as Any } ?? NSNull()
        let buffered: Any = bufferedSeconds.isFinite ? bufferedSeconds as Any : NSNull()
        let state: [String: Any] = ["case": "ready_clips_boundary", "evidence": "software_callbacks_only",
            "preparedEnd": prepared, "bufferedSeconds": buffered, "output": output, "finishCount": finishCount,
            "boundaries": boundaries.map { ["location": $0.location, "length": $0.length] }, "outputStates": outputStates,
            "errorNoticePresent": errorNoticePresent, "events": savedEvents, "droppedEvents": savedDropped]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return "{\"diagnosticEncodingFailed\":true}" }
        return String(decoding: data, as: UTF8.self)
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
    private let initialBytes: Data?
    private let normalSpeedNextStarted: XCTestExpectation?
    private var nextWindowAllowed = false
    var chapters: [String] = []
    init(bytes: Data, prepared: XCTestExpectation, initialBytes: Data? = nil, normalSpeedNextStarted: XCTestExpectation? = nil) {
        self.bytes = bytes; self.prepared = prepared; self.initialBytes = initialBytes; self.normalSpeedNextStarted = normalSpeedNextStarted
    }
    func allowNextWindow() { nextWindowAllowed = true }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        chapters.append(selection.chapterID)
        if selection.chapterID == "ch2", !nextWindowAllowed { normalSpeedNextStarted?.fulfill() }
        let audio = selection.chapterID == "ch1" ? initialBytes ?? bytes : bytes
        try await onClip(NaturalNarrationClip(bytes: audio, mimeType: "audio/wav", range: NSRange(location: 0, length: selection.expectedText.utf16.count), text: selection.expectedText, provider: "fixture", model: nil))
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
    private var blockedReleased = false
    private let audioByPassage: [String: Data]
    private let delayMilliseconds: Int
    private let forbiddenPassage: String?
    private let forbiddenStarted: XCTestExpectation?
    func signal(passage: String, ready: XCTestExpectation) { extraSignals[passage] = ready }
    func releaseBlockedPassage() { blockedReleased = true }
    init(bytes: Data, lastPassage: String, ready: XCTestExpectation?, blockedPassage: String? = nil, blockedStarted: XCTestExpectation? = nil, blockedCancelled: XCTestExpectation? = nil,
         audioByPassage: [String: Data] = [:], delayMilliseconds: Int = 20, forbiddenPassage: String? = nil, forbiddenStarted: XCTestExpectation? = nil) {
        self.bytes = bytes; self.lastPassage = lastPassage; self.ready = ready
        self.blockedPassage = blockedPassage; self.blockedStarted = blockedStarted; self.blockedCancelled = blockedCancelled
        self.audioByPassage = audioByPassage; self.delayMilliseconds = delayMilliseconds
        self.forbiddenPassage = forbiddenPassage; self.forbiddenStarted = forbiddenStarted
    }
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        concurrent += 1; maxConcurrent = max(maxConcurrent, concurrent)
        defer { concurrent -= 1 }
        passageIDs.append(selection.passageID)
        if selection.passageID == forbiddenPassage { forbiddenStarted?.fulfill() }
        if delayMilliseconds > 0 { try await Task.sleep(for: .milliseconds(delayMilliseconds)) }
        if selection.passageID == blockedPassage {
            blockedStarted?.fulfill()
            do {
                let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(60))
                while !blockedReleased, clock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            }
            catch { blockedCancelled?.fulfill(); throw error }
        }
        let audio = audioByPassage[selection.passageID] ?? bytes
        try await onClip(NaturalNarrationClip(bytes: audio, mimeType: "audio/wav", range: NSRange(location: 0, length: selection.expectedText.utf16.count), text: selection.expectedText, provider: "fixture", model: "fixture"))
        if selection.passageID == lastPassage, !signalled { signalled = true; ready?.fulfill() }
        extraSignals.removeValue(forKey: selection.passageID)?.fulfill()
    }
}

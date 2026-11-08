import XCTest
import AVFoundation
import Observation
import LeafhourCore
@testable import Leafhour

@MainActor final class ReaderListeningPerformanceTests: XCTestCase {
    func testHiddenListeningPanelDoesNotObserveReaderCheckpointsOrPlayback() throws {
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let panel = ReaderListeningPanel(session: session, speech: speech, isActive: false, isPresented: false)
        let changes = ListeningObservationChanges()
        withObservationTracking {
            _ = panel.body
        } onChange: { changes.record() }

        var preferences = session.state.preferences
        preferences.fontSize += 1
        session.state.preferences = preferences
        speech.voiceID = "synthetic-voice"
        session.chapterIndex = 0

        XCTAssertEqual(changes.count, 0,
            "A hidden listening panel must not observe source, saved-position or playback state. Otherwise each reading/save checkpoint re-enters chapter lookup and resume validation while returning to the shelf.")
    }

    func testHiddenListeningPanelDoesNotRetokenizeSavedLongPassageAcrossCheckpoints() throws {
        let source = String(repeating: "Invented long paragraph, with 🙂 and another sentence. ", count: 2_000)
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24, lastPassage: source)
        let passage = try XCTUnwrap(session.chapter.passages.last)
        let content = ReaderSpeechContent(chapterID: session.chapter.id, passage: passage, variant: nil, translation: nil)
        session.state.listeningPosition = ReaderListeningPosition(sourceVersion: session.book.sourceVersion,
            chapterID: session.chapter.id, passageID: passage.id, layer: "original", utf16Offset: 0,
            textFingerprint: content.fingerprint, viewport: session.currentAnchor)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let panel = ReaderListeningPanel(session: session, speech: speech, isActive: false, isPresented: false)
        let changes = ListeningObservationChanges()
        let started = ContinuousClock.now
        for _ in 0..<20 {
            withObservationTracking { _ = panel.body } onChange: { changes.record() }
        }
        print("LISTENING_HIDDEN_LARGE_BOOK chapters=12000 passages=288000 twentyBodies=\(started.duration(to: .now))")
        var saved = try XCTUnwrap(session.state.listeningPosition)
        saved.utf16Offset = 1
        session.state.listeningPosition = saved
        XCTAssertEqual(changes.count, 0, "Saving a listening cursor cannot wake an invisible transcript or its sentence tokenizer")
    }

    func testHiddenListeningBodyCostDoesNotGrowWithUnrelatedChapters() throws {
        let small = try makeSession(chapterCount: 1, passagesPerChapter: 24)
        let large = try makeSession(chapterCount: 12_000, passagesPerChapter: 24)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let smallPanel = ReaderListeningPanel(session: small, speech: speech, isActive: false, isPresented: false)
        let largePanel = ReaderListeningPanel(session: large, speech: speech, isActive: false, isPresented: false)
        func duration(_ panel: ReaderListeningPanel) -> Duration {
            let started = ContinuousClock.now
            for _ in 0..<50 { _ = panel.body }
            return started.duration(to: .now)
        }
        _ = duration(smallPanel)
        let smallDuration = duration(smallPanel), largeDuration = duration(largePanel)
        print("LISTENING_HIDDEN_SCALING small=\(smallDuration) twelveThousandChapters=\(largeDuration)")
        XCTAssertLessThan(largeDuration, max(.milliseconds(20), smallDuration * 5),
            "Invisible player bookkeeping must remain independent of the book's chapter count")
    }

    func testColdLargeBookProjectionRunsOffMainAndReusesRowsAcrossRoundTrips() async throws {
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let calls = ListeningPreparationCalls()
        let projection = ReaderListeningProjection { request, known in
            calls.recordCurrentThread()
            return await ReaderListeningProjection.prepare(request, knownChapters: known)
        }
        let request = ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil)
        let started = ContinuousClock.now
        await projection.project(request)
        print("LISTENING_VISIBLE_LARGE_BOOK chapters=12000 passages=288000 projected=\(projection.rows.count) firstProjection=\(started.duration(to: .now))")
        XCTAssertEqual(projection.chapterIndex, 11_999)
        XCTAssertEqual(projection.rows.count, 24, "Preparing a player chapter must not materialize the whole serial")
        XCTAssertEqual(projection.previousChapterID, "c11998")
        XCTAssertNil(projection.nextChapterID)
        let row = try XCTUnwrap(projection.rows.last)
        for _ in 0..<100 {
            projection.cancel()
            await projection.project(request)
        }
        XCTAssertEqual(calls.count, 1, "Unchanged reading/listening round trips reuse the completed chapter projection")
        XCTAssertFalse(calls.usedMainThread, "Chapter search, saved-position validation and Markdown parsing must leave the main actor")
        XCTAssertTrue(row === projection.rows.last)
        XCTAssertEqual(projection.rows.last?.content.passageID, "p11999-23")
    }

    func testCancelledPreparationCannotPublishLateTranscript() async throws {
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let gate = ListeningProjectionGate()
        let projection = ReaderListeningProjection { request, known in
            let result = await ReaderListeningProjection.prepare(request, knownChapters: known)
            // Model an uncooperative local parser returning after cancellation.
            await gate.suspend()
            return result
        }
        let request = ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil)
        let preparation = Task { await projection.project(request) }
        await gate.waitUntilStarted()
        projection.cancel()
        await gate.release()
        await preparation.value
        XCTAssertFalse(projection.hasProjection)
        XCTAssertTrue(projection.rows.isEmpty, "Leaving the player must fence a completed-but-late result")
    }

    func testLatestChapterSurvivesLatePreviousPreparationAndCachedRoundTrip() async throws {
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let gate = ListeningProjectionGate()
        let projection = ReaderListeningProjection { request, known in
            let result = await ReaderListeningProjection.prepare(request, knownChapters: known)
            if request.key.requestedChapterID == "c0" { await gate.suspend() }
            return result
        }
        let current = ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil)
        await projection.project(current)
        let original = try XCTUnwrap(projection.rows.last)
        let next = ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: "c0")
        let oldPreparation = Task { await projection.project(next) }
        await gate.waitUntilStarted()
        XCTAssertFalse(projection.isCurrent(next.key), "Retained rows cannot start the newly requested chapter before its source is ready")
        await projection.project(current)
        await gate.release()
        await oldPreparation.value
        XCTAssertEqual(projection.chapterIndex, 11_999)
        XCTAssertTrue(projection.isCurrent(current.key))
        XCTAssertFalse(projection.isCurrent(next.key))
        XCTAssertTrue(projection.rows.last === original, "Returning to a cached chapter must cancel an unrelated in-flight chapter before reusing it")
    }

    func testResumeValidationInvalidatesForViewportAndTranslationChanges() async throws {
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24)
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let passage = try XCTUnwrap(session.chapter.passages.last)
        session.state.preferences.viewMode = .translation
        session.state.preferences.translationVariant = .literal
        session.changeTranslationSettings(BookTranslationSettings(sourceLanguage: .en, targetLanguage: .zh))
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: "合成译文。继续听下一句。", targetLanguage: .zh)])
        XCTAssertEqual(session.translations[passage.id]?.literal, "合成译文。继续听下一句。", "The fixture must publish a translation in this book's explicit target language")
        let content = ReaderSpeechContent(chapterID: session.chapter.id, passage: passage, variant: .literal, translation: session.translations[passage.id])
        session.state.listeningPosition = ReaderListeningPosition(sourceVersion: session.book.sourceVersion,
            chapterID: session.chapter.id, passageID: passage.id, layer: "literal", utf16Offset: 5,
            textFingerprint: content.fingerprint, viewport: session.currentAnchor)
        let projection = ReaderListeningProjection()
        await projection.project(ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil))
        XCTAssertEqual(projection.resumePosition, session.state.listeningPosition)
        XCTAssertEqual(projection.rows.last?.content.layer, "literal")

        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: "已经变化的合成译文。", targetLanguage: .zh)])
        await projection.project(ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil))
        XCTAssertNil(projection.resumePosition, "A changed translation cannot reuse offsets or fingerprints from the previous text")
        XCTAssertEqual(projection.rows.last?.content.text, "已经变化的合成译文。")

        session.state.preferences.viewMode = .source
        let original = ReaderSpeechContent(chapterID: session.chapter.id, passage: passage, variant: nil, translation: nil)
        session.state.listeningPosition = ReaderListeningPosition(sourceVersion: session.book.sourceVersion,
            chapterID: session.chapter.id, passageID: passage.id, layer: "original", utf16Offset: 0,
            textFingerprint: original.fingerprint, viewport: session.currentAnchor)
        session.state.anchor?.characterOffset = 1
        await projection.project(ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil))
        XCTAssertNil(projection.resumePosition, "Moving the reading viewport invalidates the old resume relationship")
        speech.userNavigated()
        session.state.anchor?.characterOffset = 0
        await projection.project(ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil))
        XCTAssertNil(projection.resumePosition, "Returning to an equal anchor after manual navigation must not resurrect the prior resume decision")
    }

    func testAsynchronousMarkdownProjectionKeepsCrossParagraphSourceOffsets() async throws {
        let session = try makeSession(chapterCount: 1, passagesPerChapter: 3)
        var book = session.book
        book.kind = .markdown
        book.chapters[0].passages[0].text = "# Heading"
        book.chapters[0].passages[1].text = "Read the [quiet link][target]. Next sentence."
        book.chapters[0].passages[2].text = "[target]: https://example.invalid"
        let markdownSession = ReaderSession(book: book, state: session.state, original: session.original, directory: session.directory, library: ListeningPerformanceStateStore())
        let speech = ReaderSpeech(synthesizer: ListeningPerformanceSynthesizer(), audioSession: ListeningPerformanceAudioSession())
        let projection = ReaderListeningProjection()
        await projection.project(ReaderListeningProjectionRequest(session: markdownSession, speech: speech, browsingChapterID: nil))
        let row = try XCTUnwrap(projection.rows.first { $0.id == "p0-1" })
        XCTAssertTrue(row.content.text.contains("Read the quiet link."))
        XCTAssertFalse(row.content.text.contains("[target]"))
        let spokenOffset = (row.content.text as NSString).range(of: "quiet").location
        XCTAssertEqual(row.content.location(at: spokenOffset).utf16Offset,
                       (book.chapters[0].passages[1].text as NSString).range(of: "quiet").location)
    }

    func testFirstStartAndSeekFromLastChapterMeasureWholeSerialWithoutLosingPosition() async throws {
        // About 120 MB of logical UTF-8 source, with the 288,000 passage shape
        // of a long serial. Sharing invented paragraph storage keeps the test
        // fixture inexpensive; the real API still inspects every passage.
        let paragraph = String(repeating: "合成读者沿着河边走了一段路，回到书页接着阅读。下一句保留真实位置。", count: 4)
        let source = "Earlier synthetic sentence. Current 🙂 sentence starts here. Last synthetic sentence."
        let session = try makeSession(chapterCount: 12_000, passagesPerChapter: 24, lastPassage: source, paragraphText: paragraph)
        let passage = try XCTUnwrap(session.chapter.passages.last)
        let expected = "Current 🙂 sentence starts here. Last synthetic sentence."
        let offset = (source as NSString).range(of: "Current").location
        session.state.anchor?.characterOffset = SourceTextOffsets(source).scalarOffset(forUTF16Offset: offset)
        let anchor = session.currentAnchor
        let synthesizer = ListeningPerformanceSynthesizer()
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: ListeningPerformanceAudioSession())

        let start = ContinuousClock.now
        speech.start(session, useSavedPosition: false)
        let startDuration = start.duration(to: .now)
        print("LISTENING_FIRST_START_SERIAL chapters=12000 passages=288000 logicalUTF8Bytes=\(paragraph.utf8.count * 288_000) mainThread=\(ListeningExecutionThread.isMain()) elapsed=\(startDuration)")
        XCTAssertTrue(speech.playing)
        XCTAssertEqual(speech.count, 288_000)
        XCTAssertEqual(speech.position, 287_999)
        XCTAssertEqual(speech.chapterID, "c11999")
        XCTAssertEqual(synthesizer.spoken.last?.speechString, expected)
        XCTAssertEqual(session.currentAnchor, anchor, "Starting audio cannot replace the reading viewport with a guessed offset")

        speech.pause()
        let location = ReaderSpeechLocation(chapterID: session.chapter.id, passageID: passage.id,
            layer: "original", snapshot: source, utf16Offset: offset + 3)
        let seekStart = ContinuousClock.now
        XCTAssertTrue(speech.seek(session, to: location))
        let seekDuration = seekStart.duration(to: .now)
        print("LISTENING_FIRST_SEEK_SERIAL chapters=12000 passages=288000 logicalUTF8Bytes=\(paragraph.utf8.count * 288_000) mainThread=\(ListeningExecutionThread.isMain()) elapsed=\(seekDuration)")
        XCTAssertEqual(speech.position, 287_999)
        XCTAssertEqual(speech.chapterID, "c11999")
        XCTAssertEqual(synthesizer.spoken.last?.speechString, expected)
        XCTAssertEqual(session.currentAnchor, anchor)
        speech.releasePresentation()
        _ = await session.flush()
    }

    private func makeSession(chapterCount: Int, passagesPerChapter: Int, lastPassage: String? = nil, paragraphText: String? = nil) throws -> ReaderSession {
        // Decode only a small public-shape template. Keep the large fixture in
        // memory; it contains invented text and never touches an account store.
        let data = Data(#"{"id":"listening-performance","title":"Synthetic serial","author":"","kind":"txt","sourceVersion":"synthetic-v1","originalFilename":"synthetic.txt","importedAt":0,"chapters":[{"id":"c0","title":"Synthetic chapter","sourcePath":"0","passages":[{"id":"p0","text":"Invented source paragraph. Another sentence.","heading":false}]}]}"#.utf8)
        var book = try JSONDecoder().decode(LocalBook.self, from: data)
        let chapterTemplate = book.chapters[0], passageTemplate = chapterTemplate.passages[0]
        book.chapters = (0..<chapterCount).map { chapterIndex in
            var chapter = chapterTemplate
            chapter.id = "c\(chapterIndex)"
            chapter.title = "Synthetic chapter \(chapterIndex)"
            chapter.passages = (0..<passagesPerChapter).map { passageIndex in
                var passage = passageTemplate
                passage.id = "p\(chapterIndex)-\(passageIndex)"
                if let paragraphText { passage.text = paragraphText }
                if chapterIndex == chapterCount - 1, passageIndex == passagesPerChapter - 1, let lastPassage { passage.text = lastPassage }
                return passage
            }
            return chapter
        }
        let last = try XCTUnwrap(book.chapters.last), passage = try XCTUnwrap(last.passages.last)
        var state = ReaderState()
        state.preferences.viewMode = .source
        state.anchor = ReadingAnchor(chapterID: last.id, passageID: passage.id)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return ReaderSession(book: book, state: state, original: root.appendingPathComponent("source.txt"), directory: root,
                             library: ListeningPerformanceStateStore())
    }
}

private final class ListeningObservationChanges: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    func record() { lock.lock(); defer { lock.unlock() }; value += 1 }
}

private final class ListeningPreparationCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0, mainCalls = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    var usedMainThread: Bool { lock.lock(); defer { lock.unlock() }; return mainCalls > 0 }
    func recordCurrentThread() {
        let isMainThread = Thread.isMainThread
        lock.lock(); defer { lock.unlock() }; calls += 1; if isMainThread { mainCalls += 1 }
    }
}

private enum ListeningExecutionThread {
    static func isMain() -> Bool { Thread.isMainThread }
}

private actor ListeningProjectionGate {
    private var started = false, released = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var continuation: CheckedContinuation<Void, Never>?
    func suspend() async {
        started = true; startWaiters.forEach { $0.resume() }; startWaiters = []
        if released { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}

@MainActor private final class ListeningPerformanceSynthesizer: ReaderSpeechSynthesizing {
    weak var delegate: (any AVSpeechSynthesizerDelegate)?
    var playbackRate: Float = 1
    var spoken: [AVSpeechUtterance] = []
    func speak(_ utterance: AVSpeechUtterance) { spoken.append(utterance) }
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool { true }
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool { true }
    func continueSpeaking() -> Bool { true }
}

@MainActor private final class ListeningPerformanceAudioSession: ReaderSpeechAudioSession {
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions) throws { }
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws { }
}

private actor ListeningPerformanceStateStore: ReaderStateStore {
    func saveState(_ state: ReaderState, bookID: String) async throws { }
}

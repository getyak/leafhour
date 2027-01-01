import AVFAudio
import LeafhourCore
import Observation
import XCTest
@testable import Leafhour

@MainActor final class ListeningPlaybackTests: XCTestCase {
    func testErrorPresentationChangesLanguageWithoutMutatingTheReceiptOrPausedPosition() async throws {
        let previous = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader), synth = RetainedListeningSynthesizer()
        session.state.preferences.viewMode = .source
        let speech = ReaderSpeech(synthesizer: synth, audioSession: RetainedListeningAudioSession())
        speech.start(session)
        defer { speech.stop() }
        let utterance = try XCTUnwrap(synth.spoken.last)
        let spokenWord = (utterance.speechString as NSString).range(of: "listening")
        XCTAssertNotEqual(spokenWord.location, NSNotFound)
        let advanced = expectation(description: "The current utterance reports an actual nonzero word offset")
        withObservationTracking { _ = speech.spokenWordRange } onChange: { advanced.fulfill() }
        speech.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: spokenWord, utterance: utterance)
        await fulfillment(of: [advanced], timeout: 1)
        XCTAssertEqual(speech.spokenWordRange, spokenWord)
        speech.pause(); speech.speed = 1.25
        let savedPosition = try XCTUnwrap(session.state.listeningPosition), offset = speech.displayOffset
        let text = speech.text, voice = speech.voiceID, calls = synth.spoken.count
        XCTAssertGreaterThan(offset, 0)
        XCTAssertEqual(savedPosition.utf16Offset, offset)
        speech.message = "MiniMax 连接失败或超时。"
        for (language, expected) in [("en", "MiniMax could not connect or timed out."), ("ja", "MiniMax に接続できないか、タイムアウトしました。"), ("zh-Hans", "MiniMax 连接失败或超时。") ] {
            InterfaceLanguage.saveSelection(language)
            XCTAssertEqual(speech.displayMessage, expected)
            XCTAssertEqual(speech.message, "MiniMax 连接失败或超时。")
        }
        let observed = expectation(description: "Changing the raw error invalidates its displayed presentation")
        withObservationTracking { _ = speech.displayMessage } onChange: { observed.fulfill() }
        let literal = "My source {0} · MiniMax 连接失败或超时。\n100% {1}"
        speech.message = literal
        await fulfillment(of: [observed], timeout: 1)
        XCTAssertEqual(speech.displayMessage, literal)
        XCTAssertEqual(speech.message, literal)
        XCTAssertEqual(session.state.listeningPosition, savedPosition)
        XCTAssertEqual(speech.displayOffset, offset)
        XCTAssertEqual(speech.text, text)
        XCTAssertEqual(speech.voiceID, voice)
        XCTAssertEqual(speech.speed, 1.25)
        XCTAssertEqual(synth.spoken.count, calls, "Rendering a failure cannot request audio or restart a paused player")
        XCTAssertTrue(speech.paused)
        XCTAssertFalse(speech.playing)
    }

    func testLateVerificationFailureStopsAudioAfterReaderHasGoneAway() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        let speech = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        model.listening.connect(session, speech: speech, library: model.library); speech.start(session)
        model.reader = nil
        session.failPackageVerification("Synthetic delayed integrity failure")
        for _ in 0..<100 {
            if model.listening.session == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(session.packageVerificationError)
        XCTAssertFalse(speech.playing)
        XCTAssertNil(model.listening.session)
        speech.toggle(session)
        XCTAssertFalse(speech.playing, "A remote or delayed command cannot restart rejected source")
        model.listening.stop()
    }
    func testContinuingParagraphDoesNotReadoptOrResaveTheBook() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        let speech = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        model.listening.connect(session, speech: speech, library: model.library); speech.start(session)
        let revision = model.listening.intentRevision
        for _ in 0..<10 { speech.onPlaybackStarted?() }
        XCTAssertEqual(model.listening.intentRevision, revision, "A paragraph transition is not a new listening intent")
        model.listening.stop()
    }

    func testFeedListeningTargetsOriginalEvenWithSavedTranslationAndIndependentResume() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        let speech = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        let passage = session.chapter.passages[0]
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: "合成直译。", interpretive: "合成意译。", targetLanguage: session.translationSettings.targetLanguage)])
        session.state.preferences.viewMode = .translation
        speech.start(session)
        speech.pause()
        XCTAssertNotNil(session.state.listeningPosition)
        speech.stop()
        speech.prefersIndependentListeningResume = true
        let projection = ReaderListeningProjection()
        let request = ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: session.chapter.id, forceOriginal: true)
        await projection.project(request)
        XCTAssertNil(projection.resumePosition)
        let content = try XCTUnwrap(projection.rows.first?.content)
        XCTAssertEqual(content.layer, "original")
        XCTAssertEqual(content.source, passage.text)
        XCTAssertEqual(content.passageID, passage.id)
        XCTAssertFalse(speech.playing)
        XCTAssertTrue(speech.seek(session, to: content.location(at: 0)))
        XCTAssertEqual(speech.layer, "original")
        XCTAssertEqual(speech.passageID, passage.id)
        speech.stop()
    }

    func testIndependentResumeKeepsOriginalLayerAfterReadingTranslationElsewhere() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        session.state.preferences.viewMode = .source
        let synth = RetainedListeningSynthesizer()
        let speech = ReaderSpeech(synthesizer: synth, audioSession: RetainedListeningAudioSession())
        speech.start(session); speech.pause()
        let checkpoint = try XCTUnwrap(session.state.listeningPosition)
        let passage = session.chapter.passages[0]
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: "合成直译。", interpretive: "合成意译。", targetLanguage: session.translationSettings.targetLanguage)])
        session.state.preferences.viewMode = .translation
        session.state.anchor?.characterOffset = 20
        speech.stop(); speech.prefersIndependentListeningResume = true
        let projection = ReaderListeningProjection()
        await projection.project(ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: nil))
        XCTAssertEqual(projection.resumePosition?.layer, checkpoint.layer)
        speech.toggle(session)
        XCTAssertEqual(speech.layer, checkpoint.layer)
        XCTAssertEqual(speech.text, passage.text)
        XCTAssertEqual(speech.displayOffset, checkpoint.utf16Offset)
        XCTAssertEqual(session.state.preferences.viewMode, .translation, "Resuming audio cannot change reading preferences")
        speech.stop()
    }
    func testPlaybackRetainsSessionAcrossShelfNavigationAndReusesIt() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        let synth = RetainedListeningSynthesizer()
        let speech = ReaderSpeech(synthesizer: synth, audioSession: RetainedListeningAudioSession())
        model.listening.connect(session, speech: speech, library: model.library)
        speech.start(session)
        XCTAssertTrue(model.listening.session === session)
        let calls = synth.spoken.count
        model.reader = nil
        XCTAssertTrue(speech.playing)
        XCTAssertTrue(model.listening.session === session)
        await model.open(book)
        XCTAssertTrue(model.reader === session, "One canonical writer retains notes and independent listening checkpoints")
        XCTAssertEqual(synth.spoken.count, calls, "Reopening the player cannot restart audio")
        model.listening.preferReader(true, for: speech)
        model.reader = nil
        speech.userNavigated()
        model.showListening()
        XCTAssertTrue(model.reader === session)
        XCTAssertEqual(model.readerSurfaceMode, .reading)
        XCTAssertTrue(speech.following)
        XCTAssertEqual(synth.spoken.count, calls, "Returning to the spoken text cannot restart audio")
        model.listening.stop()
    }

    func testBrowsingDifferentBookDoesNotReplacePlaybackAndExplicitStartDoes() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let first = try XCTUnwrap(model.reader)
        let old = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        model.listening.connect(first, speech: old, library: model.library); old.start(first)
        model.reader = nil
        let source = root.appendingPathComponent("other.txt")
        try Data("Another synthetic book. Its own listening position.".utf8).write(to: source)
        let other = try await XCTUnwrap(model.library).importFile(source)
        await model.open(other)
        let second = try XCTUnwrap(model.reader)
        let next = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        model.listening.connect(second, speech: next, library: model.library)
        XCTAssertTrue(old.playing)
        XCTAssertTrue(model.listening.session === first)
        next.start(second)
        XCTAssertFalse(old.playing)
        XCTAssertTrue(model.listening.session === second)
        XCTAssertTrue(model.listening.speech === next)
        model.listening.stop()
    }

    func testColdRestoreIsSilentAndStopRemainsStoppedAfterRelaunch() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        let speech = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        model.listening.connect(session, speech: speech, library: model.library)
        speech.start(session); speech.pause()
        await model.listening.flush()
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://synthetic.invalid")!)
        let reopened = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        await reopened.loadCachedShelf(); await reopened.awaitListeningRestoration()
        XCTAssertNil(reopened.reader, "Cold launch stays on the shelf")
        XCTAssertEqual(reopened.listening.session?.book.id, book.id)
        XCTAssertFalse(try XCTUnwrap(reopened.listening.speech).playing)
        XCTAssertFalse(try XCTUnwrap(reopened.listening.speech).paused)
        reopened.listening.stop(); await reopened.listening.flush()
        let again = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        await again.loadCachedShelf(); await again.awaitListeningRestoration()
        XCTAssertNil(again.listening.session)
        model.listening.reset()
    }

    func testOpeningBookWhileRestoringListeningDoesNotInterruptReading() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try XCTUnwrap(model.library)
        try await library.saveListeningResume(ListeningResume(bookID: book.id, sourceVersion: book.sourceVersion,
                                                               voiceID: "fixture", speed: 1))
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://synthetic.invalid")!)
        let reopened = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        await reopened.loadCachedShelf()
        await reopened.open(book)
        await reopened.awaitListeningRestoration()

        let reader = try XCTUnwrap(reopened.reader)
        for _ in 0..<100 where reader.packageVerificationPending && reader.packageVerificationError == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(reader.packageVerificationPending)
        XCTAssertNil(reader.packageVerificationError)
        XCTAssertNil(reopened.message)
        let reopenedLibrary = try XCTUnwrap(reopened.library)
        let savedListening = try await reopenedLibrary.listeningResume()
        XCTAssertEqual(savedListening?.bookID, book.id)
    }

    func testResetInvalidatesOldReaderCallbacksAndClearsOnlyMemory() async throws {
        let (model, book, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        await model.open(book)
        let session = try XCTUnwrap(model.reader)
        let speech = ReaderSpeech(synthesizer: RetainedListeningSynthesizer(), audioSession: RetainedListeningAudioSession())
        model.listening.connect(session, speech: speech, library: model.library)
        speech.start(session); await model.listening.flush()
        model.listening.reset()
        XCTAssertFalse(speech.playing)
        XCTAssertNil(model.listening.session)
        speech.start(session)
        XCTAssertNil(model.listening.session, "An obsolete reader cannot adopt audio into a new account")
        speech.stop()
        let receipt = try await XCTUnwrap(model.library).listeningResume()
        XCTAssertEqual(receipt?.bookID, book.id, "Switching account preserves the prior profile's resume entry")
    }

    private func fixture() async throws -> (LibraryModel, LocalBook, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://synthetic.invalid")!)
        let model = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        let source = root.appendingPathComponent("synthetic.txt")
        try Data("Synthetic listening paragraph. The second sentence continues.".utf8).write(to: source)
        let book = try await XCTUnwrap(model.library).importFile(source)
        await model.loadCachedShelf()
        return (model, book, root)
    }
}

@MainActor private final class RetainedListeningSynthesizer: ReaderSpeechSynthesizing {
    weak var delegate: (any AVSpeechSynthesizerDelegate)?
    var playbackRate: Float = 1
    var spoken: [AVSpeechUtterance] = []
    func speak(_ utterance: AVSpeechUtterance) { spoken.append(utterance) }
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool { true }
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool { true }
    func continueSpeaking() -> Bool { true }
}

@MainActor private final class RetainedListeningAudioSession: ReaderSpeechAudioSession {
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions) throws {}
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {}
}

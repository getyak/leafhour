import AVFAudio
import LeafhourCore
import XCTest
@testable import Leafhour

@MainActor final class ListeningPlaybackTests: XCTestCase {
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

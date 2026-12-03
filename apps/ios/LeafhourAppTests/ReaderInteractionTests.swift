import XCTest
import CryptoKit
import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit
import LeafhourCore
@testable import Leafhour

@MainActor
final class ReaderInteractionTests: XCTestCase {
    func testFinalRecognitionCannotDeactivateANewerChatAudioOwner() {
        let audio = SpeechAudioSessionProbe()
        let finishing = ChatAudioSessionLease(session: audio)
        let newer = ChatAudioSessionLease(session: audio)
        finishing.release()
        XCTAssertFalse(audio.activations.contains(false), "Finishing an older capture must not deactivate a newer capture or message playback")
        newer.release(); newer.release()
        XCTAssertEqual(audio.activations, [false], "Only the current owner may deactivate the session, once")
    }

    func testFinalRecognitionCannotResumeBookOverANewerChatAudioOwner() async throws {
        let session = try await session(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: audio)
        speech.start(session)
        let revision = try XCTUnwrap(speech.suspendForQuickQuestion())
        let newer = ChatAudioSessionLease(session: audio)
        speech.resumeAfterQuickQuestion(revision: revision, session: session)
        XCTAssertFalse(speech.playing, "An old capture's completion must not restart the book over a newer microphone/playback owner")
        newer.release(); speech.stop()
    }

    func testChatAudioClaimPausesBookAndRetiredBookCannotCloseItsAudio() async throws {
        let session = try await session(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: audio)
        speech.start(session)
        let voice = ChatAudioSessionLease(session: audio)
        XCTAssertFalse(speech.playing, "Replaying a voice message must take audio focus from the book")
        XCTAssertTrue(speech.paused)
        audio.activations.removeAll()
        speech.stop()
        XCTAssertTrue(audio.activations.isEmpty, "The retired reader cannot deactivate a voice message's session")
        voice.release()
        XCTAssertEqual(audio.activations, [false])
    }

    func testRetiredChatAudioCannotDeactivateANewerReader() async throws {
        let session = try await session(), audio = SpeechAudioSessionProbe()
        let voice = ChatAudioSessionLease(session: audio)
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: audio)
        speech.start(session); audio.activations.removeAll()
        voice.release()
        XCTAssertTrue(audio.activations.isEmpty)
        XCTAssertTrue(speech.playing)
        speech.stop()
    }

    func testFinalRecognitionCannotResumeAfterNewerChatAudioOwnerHasRetired() async throws {
        let session = try await session(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: audio)
        speech.start(session)
        let revision = try XCTUnwrap(speech.suspendForQuickQuestion())
        let finishing = ChatAudioSessionLease(session: audio)
        let newer = ChatAudioSessionLease(session: audio)
        newer.release(); finishing.release()
        speech.resumeAfterQuickQuestion(revision: revision, session: session)
        XCTAssertFalse(speech.playing, "A newer explicit audio intent must remain authoritative after its lease ends")
        speech.stop()
    }

    func testSupersededPreparationCannotActivateSharedAudio() {
        let audio = SpeechAudioSessionProbe()
        let preparing = ChatAudioSessionLease(session: audio)
        let newer = ChatAudioSessionLease(session: audio)
        XCTAssertThrowsError(try preparing.activate(category: .playAndRecord, mode: .measurement, options: []))
        XCTAssertTrue(audio.activations.isEmpty)
        XCTAssertTrue(audio.categoryOptions.isEmpty)
        preparing.release(); newer.release()
    }

    func testOwnQuickCaptureIntentStillResumesUnchangedBook() async throws {
        let session = try await session(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: audio)
        speech.start(session)
        let revision = try XCTUnwrap(speech.suspendForQuickQuestion())
        let capture = ChatAudioSessionLease(session: audio)
        capture.release()
        speech.resumeAfterQuickQuestion(revision: revision, session: session, audioIntent: capture.intentRevision)
        XCTAssertTrue(speech.playing)
        speech.stop()
    }

    func testQuickRecordingCannotStealAReplacementAudioOwner() async throws {
        let session = try await session(), sharedAudio = SpeechAudioSessionProbe()
        let first = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: sharedAudio)
        let second = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: sharedAudio)
        first.start(session)
        let revision = try XCTUnwrap(first.suspendForQuickQuestion())
        second.start(session)
        first.resumeAfterQuickQuestion(revision: revision, session: session)
        XCTAssertFalse(first.playing, "Finishing an old recording must not reclaim a newer playback owner's audio")
        XCTAssertTrue(second.playing)
        first.stop(); second.stop()
    }

    func testQuickRecordingHandoffResumesOnlyItsUnchangedPlayback() async throws {
        let session = try await session(), engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session)
        let revision = try XCTUnwrap(speech.suspendForQuickQuestion())
        XCTAssertFalse(speech.playing); XCTAssertTrue(speech.paused)
        NotificationCenter.default.post(name: .leafhourChatMicrophoneWillStart, object: nil)
        speech.resumeAfterQuickQuestion(revision: revision, session: session)
        XCTAssertTrue(speech.playing, "The recorder's duplicate microphone handoff must not revoke our own lease")
        let cancelled = try XCTUnwrap(speech.suspendForQuickQuestion())
        speech.userNavigated()
        speech.resumeAfterQuickQuestion(revision: cancelled, session: session)
        XCTAssertFalse(speech.playing, "An intervening navigation must never resume old playback")
        speech.stop()
    }

    func testQuickRecordingCannotResumeAfterStopOrAnExplicitPause() async throws {
        let session = try await session(), engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        for stop in [false, true] {
            speech.start(session)
            let revision = try XCTUnwrap(speech.suspendForQuickQuestion())
            if stop { speech.stop() } else { speech.pause() }
            speech.resumeAfterQuickQuestion(revision: revision, session: session)
            XCTAssertFalse(speech.playing)
        }
        speech.stop()
    }

    func testTranscriptSeekStartsAtTappedSentenceAndRejectsStaleText() async throws {
        let source = "First sentence. Second 🙂 sentence. Third sentence."
        let session = try await session(source: source), engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        let passage = try XCTUnwrap(session.chapter.passages.first)
        let originalAnchor = session.currentAnchor
        let location = ReaderSpeechLocation(chapterID: session.chapter.id, passageID: passage.id, layer: "original", snapshot: passage.text, utf16Offset: (passage.text as NSString).range(of: "Second").location + 3)
        XCTAssertTrue(speech.seek(session, to: location))
        XCTAssertEqual(engine.spoken.last?.speechString, "Second 🙂 sentence. Third sentence.")
        let count = engine.spoken.count
        XCTAssertFalse(speech.seek(session, to: .init(chapterID: location.chapterID, passageID: location.passageID, layer: "original", snapshot: "stale text", utf16Offset: 0)))
        XCTAssertEqual(engine.spoken.count, count)
        XCTAssertTrue(speech.playing)
        XCTAssertEqual(session.currentAnchor, originalAnchor, "A listening seek does not write an invented reading position")
        speech.stop()
    }

    func testTranslatedTranscriptSeekUsesItsOwnLayerAndRejectsInvalidOffsets() async throws {
        let session = try await session(), engine = SpeechSynthesizerProbe()
        let passage = try XCTUnwrap(session.chapter.passages.first)
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: "第一句。第二句🙂。", interpretive: "另一种译法。")])
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        let text = "第一句。第二句🙂。"
        XCTAssertTrue(speech.seek(session, to: .init(chapterID: session.chapter.id, passageID: passage.id, layer: "literal", snapshot: text, utf16Offset: 4)))
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        for (language, title) in [(InterfaceLanguage.chinese, "直译"), (.english, "Literal"), (.japanese, "直訳")] {
            InterfaceLanguage.saveSelection(language.rawValue)
            XCTAssertEqual(speech.layerTitle, title)
        }
        XCTAssertEqual(engine.spoken.last?.speechString, "第二句🙂。")
        for offset in [-1, 500, (text as NSString).range(of: "🙂").location + 1] {
            XCTAssertFalse(speech.seek(session, to: .init(chapterID: session.chapter.id, passageID: passage.id, layer: "literal", snapshot: text, utf16Offset: offset)))
        }
        speech.stop()
    }

    func testMissingTranslationFallbackDoesNotChangeTheChosenTranscriptLayer() async throws {
        let session = try await session(source: "First source paragraph.\n\nA paragraph with no translation."), engine = SpeechSynthesizerProbe()
        var preferences = session.state.preferences; preferences.viewMode = .translation; session.changePreferences(preferences)
        let first = session.chapter.passages[0]
        session.updateTranslations([first.id: ReadingTranslation(original: first.text, literal: "第一段的直译。")])
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session); XCTAssertEqual(speech.requestedLayer, "literal")
        speech.move(1); XCTAssertEqual(speech.layer, "original")
        XCTAssertEqual(speech.requestedLayer, "literal", "A missing row must not replace the whole transcript or selection layer")
        speech.stop()
    }

    func testSeekingAnOriginalFallbackRetainsTheConfiguredTranslationForFollowingParagraphs() async throws {
        let session = try await session(source: "Missing translation here.\n\nNext source paragraph."), engine = SpeechSynthesizerProbe()
        var preferences = session.state.preferences; preferences.viewMode = .translation; preferences.translationVariant = .literal
        session.changePreferences(preferences)
        let first = session.chapter.passages[0], next = session.chapter.passages[1]
        session.updateTranslations([next.id: ReadingTranslation(original: next.text, literal: "下一段的直译。")])
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        XCTAssertTrue(speech.seek(session, to: .init(chapterID: session.chapter.id, passageID: first.id, layer: "original", snapshot: first.text, utf16Offset: 0)))
        XCTAssertEqual(speech.layer, "original")
        XCTAssertEqual(speech.requestedLayer, "literal", "A displayed source fallback must not discard the configured narration layer")
        speech.move(1)
        XCTAssertEqual(speech.layer, "literal"); XCTAssertEqual(engine.spoken.last?.speechString, "下一段的直译。")
        speech.releasePresentation(); _ = await session.flush()
    }

    func testSeekingAnExplicitOriginalWithARealTranslationKeepsOriginalNarration() async throws {
        let session = try await session(source: "First source paragraph.\n\nNext source paragraph."), engine = SpeechSynthesizerProbe()
        var preferences = session.state.preferences; preferences.viewMode = .translation; session.changePreferences(preferences)
        let first = session.chapter.passages[0], next = session.chapter.passages[1]
        session.updateTranslations([first.id: ReadingTranslation(original: first.text, literal: "第一段直译。"), next.id: ReadingTranslation(original: next.text, literal: "下一段直译。")])
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        XCTAssertTrue(speech.seek(session, to: .init(chapterID: session.chapter.id, passageID: first.id, layer: "original", snapshot: first.text, utf16Offset: 0)))
        XCTAssertEqual(speech.requestedLayer, "original")
        speech.move(1)
        XCTAssertEqual(speech.layer, "original"); XCTAssertEqual(engine.spoken.last?.speechString, "Next source paragraph.")
        speech.releasePresentation(); _ = await session.flush()
    }

    func testParallelSeekOfAMissingRowRetainsTheActiveTranslatedNarrationLayer() async throws {
        let session = try await session(source: "First source paragraph.\n\nMissing translation here.\n\nLast source paragraph."), engine = SpeechSynthesizerProbe()
        var preferences = session.state.preferences; preferences.viewMode = .parallel; session.changePreferences(preferences)
        let first = session.chapter.passages[0], missing = session.chapter.passages[1], last = session.chapter.passages[2]
        session.updateTranslations([first.id: ReadingTranslation(original: first.text, literal: "第一段直译。"), last.id: ReadingTranslation(original: last.text, literal: "最后一段直译。")])
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        XCTAssertTrue(speech.seek(session, to: .init(chapterID: session.chapter.id, passageID: first.id, layer: "literal", snapshot: "第一段直译。", utf16Offset: 0)))
        XCTAssertTrue(speech.seek(session, to: .init(chapterID: session.chapter.id, passageID: missing.id, layer: "original", snapshot: missing.text, utf16Offset: 0)))
        XCTAssertEqual(speech.requestedLayer, "literal")
        speech.move(1)
        XCTAssertEqual(engine.spoken.last?.speechString, "最后一段直译。")
        speech.releasePresentation(); _ = await session.flush()
    }

    func testTemporarySpeedBoostIsBoundedAndRestoresOnPauseStopAndRelease() async throws {
        let session = try await session(), engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.speed = 1.25; speech.start(session)
        speech.beginSpeedBoost(); XCTAssertGreaterThan(speech.speed, 1.25)
        for _ in 0..<30 { speech.increaseSpeedBoost() }
        XCTAssertEqual(speech.speed, 5)
        speech.endSpeedBoost(); XCTAssertEqual(speech.speed, 1.25)
        speech.beginSpeedBoost(); speech.pause(); XCTAssertEqual(speech.speed, 1.25)
        speech.toggle(session); speech.beginSpeedBoost(); speech.stop(); XCTAssertEqual(speech.speed, 1.25)
        XCTAssertEqual(session.state.preferences.speechSpeed, 1, "A temporary boost must not persist")
    }

    func testListeningSpeedSanitizesInvalidValuesAndKeepsTheRequestedEndpoints() {
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: SpeechAudioSessionProbe())
        speech.speed = .nan
        XCTAssertEqual(speech.speed, 1)
        speech.speed = -.infinity
        XCTAssertEqual(speech.speed, 1)
        speech.speed = 0.1
        XCTAssertEqual(speech.speed, 0.5)
        speech.speed = 8
        XCTAssertEqual(speech.speed, 5)
        speech.speed = 0.5
        XCTAssertEqual(speech.speed, 0.5)
        speech.speed = 5
        XCTAssertEqual(speech.speed, 5)
    }

    func testBackgroundRestoresBoostAndCheckpointsWithoutPausingAuthorizedOutput() async throws {
        let session = try await session(), engine = ListeningOutputProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: audio)
        speech.speed = 1.25; speech.start(session); engine.output(true)
        XCTAssertEqual(audio.categoryOptions.first, [], "Long-form listening must own primary playback, not duck/mix with another Now Playing app")
        speech.beginSpeedBoost()
        let pauses = engine.pauses, deactivations = audio.activations.filter { !$0 }.count
        speech.applicationDidBackground()
        XCTAssertTrue(speech.playing); XCTAssertTrue(speech.isOutputPlaying); XCTAssertFalse(speech.paused)
        XCTAssertFalse(speech.boosting); XCTAssertEqual(speech.speed, 1.25)
        XCTAssertEqual(engine.pauses, pauses)
        XCTAssertEqual(audio.activations.filter { !$0 }.count, deactivations)
        XCTAssertNotNil(session.state.listeningPosition)
        speech.releasePresentation(); _ = await session.flush()
    }

    func testMediaStateWaitsForPCMOutputAndRemotePlayDoesNotTogglePlayingAudio() async throws {
        let session = try await session(), engine = ListeningOutputProbe()
        let sink = ListeningMediaSink(), commands = ListeningRemoteCommands()
        let center = ReaderNowPlayingCenter(sink: sink, commands: commands)
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe(), nowPlayingCenter: center)
        speech.start(session)
        XCTAssertTrue(speech.playing); XCTAssertFalse(speech.isOutputPlaying)
        XCTAssertEqual(sink.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        engine.output(true)
        XCTAssertTrue(speech.isOutputPlaying)
        XCTAssertEqual(sink.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1)
        let play = try XCTUnwrap(commands.handlers[.play])
        XCTAssertEqual(play(), .success)
        XCTAssertTrue(speech.playing); XCTAssertEqual(engine.pauses, 0)
        XCTAssertEqual(try XCTUnwrap(commands.handlers[.pause])(), .success)
        XCTAssertFalse(speech.playing); XCTAssertTrue(speech.paused)
        XCTAssertEqual(sink.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        XCTAssertEqual(play(), .success)
        XCTAssertTrue(speech.playing); XCTAssertEqual(engine.continuations, 1)
        speech.releasePresentation()
        XCTAssertNil(sink.nowPlayingInfo)
        engine.output(true)
        XCTAssertFalse(speech.isOutputPlaying)
        XCTAssertNil(sink.nowPlayingInfo, "A late engine callback after teardown cannot restore lock-screen identity")
        XCTAssertEqual(play(), .commandFailed)
        _ = await session.flush()
    }

    func testListeningChapterCommandsSkipImageOnlyChaptersAndNeverBecomeParagraphSteps() async throws {
        let data = Data(#"{"id":"chapter-controls","title":"Actual Book","author":"Actual Author","kind":"txt","sourceVersion":"v1","originalFilename":"fixture.txt","importedAt":0,"chapters":[{"id":"c1","title":"One","sourcePath":"1","passages":[{"id":"p1","text":"First chapter starts.","heading":false},{"id":"p2","text":"First chapter continues.","heading":false}]},{"id":"c2","title":"Image only","sourcePath":"2","passages":[{"id":"image","text":"","heading":false,"resourcePath":"image.png"}]},{"id":"c3","title":"Three","sourcePath":"3","passages":[{"id":"p3","text":"Third chapter starts.","heading":false},{"id":"p4","text":"Third chapter continues.","heading":false}]}]}"#.utf8)
        let book = try JSONDecoder().decode(LocalBook.self, from: data), root = FileManager.default.temporaryDirectory
        let session = ReaderSession(book: book, state: ReaderState(), original: root.appendingPathComponent("chapter-controls.txt"), directory: root, library: SpeechStateStoreProbe())
        let engine = ListeningOutputProbe(), sink = ListeningMediaSink(), commands = ListeningRemoteCommands()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe(), nowPlayingCenter: ReaderNowPlayingCenter(sink: sink, commands: commands))
        speech.start(session); speech.move(1)
        XCTAssertFalse(speech.canPreviousChapter); XCTAssertTrue(speech.canNextChapter)
        XCTAssertEqual(try XCTUnwrap(commands.handlers[.nextChapter])(), .success)
        XCTAssertEqual(speech.chapterID, "c3"); XCTAssertEqual(speech.passageID, "p3")
        XCTAssertEqual(engine.spoken.last?.speechString, "Third chapter starts.")
        XCTAssertTrue(speech.canPreviousChapter); XCTAssertFalse(speech.canNextChapter)
        XCTAssertEqual(sink.nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] as? String, "Three")
        speech.move(1); speech.moveChapter(-1)
        XCTAssertEqual(speech.chapterID, "c1"); XCTAssertEqual(speech.passageID, "p1")
        XCTAssertEqual(session.chapterIndex, 0, "Listening chapter navigation does not write an invented reading position")
        speech.releasePresentation(); _ = await session.flush()
    }

    func testPausedChapterNavigationChangesChapterWithoutStartingAudio() async throws {
        let book = try JSONDecoder().decode(LocalBook.self, from: Data(#"{"id":"paused-chapters","title":"Paused chapters","author":"","kind":"txt","sourceVersion":"v1","originalFilename":"fixture.txt","importedAt":0,"chapters":[{"id":"c1","title":"One","sourcePath":"1","passages":[{"id":"p1","text":"First chapter starts.","heading":false}]},{"id":"c2","title":"Two","sourcePath":"2","passages":[{"id":"p2","text":"Second chapter starts.","heading":false}]}]}"#.utf8))
        let root = FileManager.default.temporaryDirectory
        let session = ReaderSession(book: book, state: ReaderState(), original: root.appendingPathComponent("paused-chapters.txt"), directory: root, library: SpeechStateStoreProbe())
        let engine = ListeningOutputProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: audio)
        speech.start(session); engine.output(true); speech.pause()
        let spoken = engine.spoken.count, activations = audio.activations.filter { $0 }.count

        speech.moveChapter(1)

        XCTAssertEqual(speech.chapterID, "c2"); XCTAssertEqual(speech.passageID, "p2")
        XCTAssertEqual(speech.activeSentence, "Second chapter starts.")
        XCTAssertFalse(speech.playing); XCTAssertTrue(speech.paused); XCTAssertFalse(speech.isOutputPlaying)
        XCTAssertEqual(engine.spoken.count, spoken, "Selecting a chapter while paused must not synthesize or begin playing")
        XCTAssertEqual(audio.activations.filter { $0 }.count, activations, "A paused chapter selection must not claim audio output")
        XCTAssertEqual(engine.continuations, 0)
        XCTAssertEqual(session.state.listeningPosition?.chapterID, "c2", "The paused destination is the next explicit resume position")

        speech.toggle(session)
        XCTAssertTrue(speech.playing); XCTAssertFalse(speech.paused)
        XCTAssertEqual(engine.spoken.last?.speechString, "Second chapter starts.")
        XCTAssertEqual(engine.spoken.count, spoken + 1)
        XCTAssertEqual(engine.continuations, 0, "The previous chapter's paused buffer must not be resumed")
        speech.releasePresentation(); _ = await session.flush()
    }

    func testChapterNavigationFromBrowsedChapterSelectsItsNeighborWithoutPlayingIntermediateChapters() async throws {
        let book = try JSONDecoder().decode(LocalBook.self, from: Data(#"{"id":"browsed-chapters","title":"Browsed chapters","author":"","kind":"txt","sourceVersion":"v1","originalFilename":"fixture.txt","importedAt":0,"chapters":[{"id":"c1","title":"One","sourcePath":"1","passages":[{"id":"p1","text":"First chapter starts.","heading":false}]},{"id":"c2","title":"Two","sourcePath":"2","passages":[{"id":"p2","text":"Second chapter starts.","heading":false}]},{"id":"c3","title":"Three","sourcePath":"3","passages":[{"id":"p3","text":"Third chapter starts.","heading":false}]}]}"#.utf8))
        let root = FileManager.default.temporaryDirectory
        let session = ReaderSession(book: book, state: ReaderState(), original: root.appendingPathComponent("browsed-chapters.txt"), directory: root, library: SpeechStateStoreProbe())
        let engine = ListeningOutputProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: audio)
        speech.start(session)
        XCTAssertEqual(speech.chapterID, "c1")
        XCTAssertEqual(speech.chapterID(adjacentTo: "c3", delta: -1), "c2", "Transport follows the displayed chapter, independently of the audio chapter")
        XCTAssertNil(speech.chapterID(adjacentTo: "c3", delta: 1))
        XCTAssertTrue(speech.selectChapter("c2"))
        XCTAssertEqual(speech.chapterID, "c2"); XCTAssertTrue(speech.playing)
        XCTAssertEqual(engine.spoken.map(\.speechString), ["First chapter starts.", "Second chapter starts."])
        XCTAssertFalse(speech.selectChapter("outside-book"))
        XCTAssertEqual(engine.spoken.count, 2)

        let replacement = ReaderSpeech(synthesizer: ListeningOutputProbe(), audioSession: audio)
        replacement.start(session)
        XCTAssertFalse(speech.selectChapter("c3"), "A superseded reader must not take back another reader's audio through navigation")
        XCTAssertEqual(engine.spoken.count, 2)
        speech.releasePresentation(); replacement.releasePresentation(); _ = await session.flush()
    }

    func testOldReaderTeardownCannotDeactivateAReplacementReadersAudioSession() async throws {
        let session = try await session(), sink = ListeningMediaSink(), commands = ListeningRemoteCommands()
        let center = ReaderNowPlayingCenter(sink: sink, commands: commands), audio = SpeechAudioSessionProbe()
        let firstEngine = ListeningOutputProbe(), secondEngine = ListeningOutputProbe()
        let first = ReaderSpeech(synthesizer: firstEngine, audioSession: audio, nowPlayingCenter: center)
        let second = ReaderSpeech(synthesizer: secondEngine, audioSession: audio, nowPlayingCenter: center)
        first.start(session); second.start(session)
        XCTAssertEqual(firstEngine.pauses, 1, "A replacement must pause the prior PCM before taking the shared audio session")
        XCTAssertFalse(first.playing); XCTAssertTrue(first.paused)
        let deactivations = audio.activations.filter { !$0 }.count
        first.releasePresentation()
        XCTAssertEqual(audio.activations.filter { !$0 }.count, deactivations, "A superseded reader releases its own engine without deactivating the current shared audio session")
        XCTAssertNotNil(sink.nowPlayingInfo)
        second.releasePresentation(); _ = await session.flush()
    }

    func testSupersededReadersLateRateUpdateCannotReclaimNewRemoteCommands() async throws {
        let session = try await session(), sink = ListeningMediaSink(), commands = ListeningRemoteCommands()
        let center = ReaderNowPlayingCenter(sink: sink, commands: commands), audio = SpeechAudioSessionProbe()
        let first = ReaderSpeech(synthesizer: ListeningOutputProbe(), audioSession: audio, nowPlayingCenter: center)
        let second = ReaderSpeech(synthesizer: ListeningOutputProbe(), audioSession: audio, nowPlayingCenter: center)
        first.start(session); second.start(session)
        let currentPlay = try XCTUnwrap(commands.handlers[.play])
        first.speed = 1.5
        XCTAssertEqual(currentPlay(), .success, "A paused former reader's late state or artwork update cannot reclaim the replacement's media session")
        XCTAssertTrue(second.playing)
        first.toggle(session)
        XCTAssertTrue(first.playing); XCTAssertTrue(second.paused)
        XCTAssertEqual(sink.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1.5,
                       "Only explicit resume may take ownership back")
        first.releasePresentation(); second.releasePresentation(); _ = await session.flush()
    }

    func testLanguageRefreshUpdatesPausedSystemPresentationWithoutResumingOrChangingTheCursor() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("en")
        let session = try await session(), engine = ListeningOutputProbe(), audio = SpeechAudioSessionProbe()
        let sink = ListeningMediaSink(), activities = LanguageListeningActivityProbe()
        let center = ReaderNowPlayingCenter(sink: sink, commands: ListeningRemoteCommands(), activities: activities)
        let speech = ReaderSpeech(synthesizer: engine, audioSession: audio, nowPlayingCenter: center)
        speech.start(session); engine.output(true); speech.pause()
        let token = activities.sessionID, position = session.state.listeningPosition
        let spokenCount = engine.spoken.count, continuations = engine.continuations, activations = audio.activations
        let voice = speech.voiceID, speed = speech.speed, sentence = speech.activeSentence
        XCTAssertEqual(activities.state?.interfaceLanguage, "en")
        let updates = activities.updates

        InterfaceLanguage.saveSelection("ja")
        speech.refreshInterfaceLanguage()

        XCTAssertEqual(activities.updates, updates + 1)
        XCTAssertEqual(activities.sessionID, token)
        XCTAssertEqual(activities.state?.interfaceLanguage, "ja")
        XCTAssertEqual(activities.state?.phase, .paused)
        XCTAssertEqual(sink.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        XCTAssertEqual(sink.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, session.book.title)
        XCTAssertNotNil(speech.lockScreenArtwork)
        XCTAssertTrue(speech.paused); XCTAssertFalse(speech.playing); XCTAssertFalse(speech.isOutputPlaying)
        XCTAssertEqual(engine.spoken.count, spokenCount); XCTAssertEqual(engine.continuations, continuations)
        XCTAssertEqual(audio.activations, activations)
        XCTAssertEqual(speech.voiceID, voice); XCTAssertEqual(speech.speed, speed)
        XCTAssertEqual(speech.activeSentence, sentence); XCTAssertEqual(session.state.listeningPosition, position)
        speech.releasePresentation(); _ = await session.flush()
    }

    func testReleasedArtworkCannotPublishWhenItsOldLoadCompletes() async throws {
        let session = try await session(), loader = SuspendedListeningCoverLoader()
        let engine = ListeningOutputProbe(), sink = ListeningMediaSink(), commands = ListeningRemoteCommands()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe(), nowPlayingCenter: ReaderNowPlayingCenter(sink: sink, commands: commands), coverLoader: loader)
        let loading = expectation(description: "Isolated cover load starts")
        loader.started = loading
        let preparing = Task { await speech.prepareArtwork(session, cloud: nil, library: nil, traits: UITraitCollection(userInterfaceStyle: .light)) }
        await fulfillment(of: [loading], timeout: 2)
        speech.start(session); speech.releasePresentation()
        let cover = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 8)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 4, height: 8))
        }
        loader.complete(cover); await preparing.value
        XCTAssertNil(speech.bookCoverImage); XCTAssertNil(speech.lockScreenArtwork)
        XCTAssertNil(sink.nowPlayingInfo)
        XCTAssertFalse(speech.playing)
        _ = await session.flush()
    }

    func testMicrophoneHandoffPausesAndRevokesRemotePlaybackUntilExplicitContinue() async throws {
        let session = try await session(), engine = ListeningOutputProbe(), sink = ListeningMediaSink(), commands = ListeningRemoteCommands()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe(), nowPlayingCenter: ReaderNowPlayingCenter(sink: sink, commands: commands))
        speech.start(session); engine.output(true)
        let play = try XCTUnwrap(commands.handlers[.play])
        NotificationCenter.default.post(name: .leafhourChatMicrophoneWillStart, object: nil)
        await Task.yield()
        XCTAssertTrue(speech.paused); XCTAssertFalse(speech.playing); XCTAssertFalse(speech.isOutputPlaying)
        XCTAssertNotNil(session.state.listeningPosition)
        XCTAssertNil(sink.nowPlayingInfo)
        XCTAssertEqual(play(), .commandFailed, "An old lock-screen play command cannot take audio back from microphone capture")
        speech.speed = 1.5
        XCTAssertNil(sink.nowPlayingInfo)
        speech.toggle(session)
        XCTAssertTrue(speech.playing)
        XCTAssertEqual(engine.spoken.count, 2, "After handoff, explicit continue rebuilds the saved passage rather than retaining a microphone-competing PCM engine")
        speech.releasePresentation(); _ = await session.flush()
    }

    func testLostAudioRoutePausesWithoutResumingForANewDeviceOrEndedInterruption() async throws {
        let session = try await session(), engine = ListeningOutputProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session); engine.output(true); speech.beginSpeedBoost()
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(speech.playing); XCTAssertTrue(speech.paused); XCTAssertFalse(speech.boosting)
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue])
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                       AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(speech.playing); XCTAssertEqual(engine.continuations, 0)
        speech.releasePresentation(); _ = await session.flush()
    }

    func testChineseVoiceSettingsHideUnrelatedLanguagesAndFollowTheTranslatedLayer() async throws {
        let session = try await session(source: "窗外的风停了，读者翻开书页，继续读下一段。")
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: SpeechAudioSessionProbe())
        let chinese = speech.systemVoices(for: session)
        XCTAssertFalse(chinese.isEmpty)
        XCTAssertTrue(chinese.allSatisfy { $0.language.hasPrefix("zh") })
        XCTAssertFalse(chinese.contains { $0.language == "bn-IN" })
        let passage = try XCTUnwrap(session.chapter.passages.first { !$0.heading })
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: "The wind outside has stopped. The reader opens a quiet book and continues to the next paragraph.")])
        var preferences = session.state.preferences; preferences.viewMode = .translation
        session.changePreferences(preferences)
        let english = speech.systemVoices(for: session)
        XCTAssertFalse(english.isEmpty)
        XCTAssertTrue(english.allSatisfy { $0.language.hasPrefix("en") })
    }

    func testAnIncompatibleSavedSystemVoicePausesAtTheCurrentChinesePassage() async throws {
        let session = try await session(source: "窗外的风停了，读者翻开书页，继续读下一段。\n\n院子里的树叶静静地落下，书页仍留在原来的位置。")
        let engine = SpeechSynthesizerProbe(), speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.chooseVoice(try XCTUnwrap(AVSpeechSynthesisVoice(language: "en-US")).identifier)
        speech.start(session)
        XCTAssertFalse(speech.playing); XCTAssertTrue(speech.paused)
        XCTAssertTrue(engine.spoken.isEmpty)
        XCTAssertEqual(speech.position, 0)
        XCTAssertNotNil(speech.message)
        speech.chooseVoice(try XCTUnwrap(AVSpeechSynthesisVoice(language: "zh-CN")).identifier)
        speech.restartVoice(); speech.toggle(session)
        XCTAssertTrue(speech.playing); XCTAssertEqual(engine.spoken.count, 1)
        XCTAssertEqual(speech.position, 0)
        speech.stop()
    }

    func testSystemVoiceActionResumesVietnameseFromTheRequestedSentenceAfterCloudFailure() async throws {
        try await verifyVietnameseQuotaFallback(explicitVoice: true)
    }

    func testDefaultVietnameseListenAutomaticallyRecoversFromAQuotaFailure() async throws {
        try await verifyVietnameseQuotaFallback(explicitVoice: false)
    }

    private func verifyVietnameseQuotaFallback(explicitVoice: Bool) async throws {
        let verse = "Trăm năm trong cõi người ta, Chữ tài chữ mệnh khéo là ghét nhau. Trải qua một cuộc bể dâu."
        let imported = try await session(source: verse)
        let owner = "00000000-0000-4000-8000-000000000683"
        var book = imported.book
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "kieu-test", contentVersion: "v1", sourceFormat: "txt")
        let session = ReaderSession(book: book, state: imported.state, original: imported.original, directory: imported.directory, library: SpeechStateStoreProbe())
        let engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        XCTAssertEqual(speech.narrationLanguage(for: session), "vi")
        try XCTSkipIf(speech.systemVoices(for: session).isEmpty, "This simulator does not have a Vietnamese system voice")

        let passage = try XCTUnwrap(session.chapter.passages.first)
        let offset = (passage.text as NSString).range(of: "Trải qua").location
        let sourceHash = SHA256.hash(data: Data(passage.text.utf8)).map { String(format: "%02x", $0) }.joined()
        let chapterID = session.chapter.id
        StandardMarkdownAudioProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/capabilities") { return Data(#"{"speechAvailable":false,"bookAudio":{"available":true,"model":"fixture","voice":"fixture"}}"#.utf8) }
            if path.hasSuffix("book-audio-preferences") { return Data(#"{"autoPrepareFirstChapter":false}"#.utf8) }
            if path.hasSuffix("/cancel") { return try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!]) }
            XCTAssertTrue(path.hasSuffix("/prepare"))
            let input = try JSONSerialization.jsonObject(with: StandardMarkdownAudioProtocol.body(request)) as! [String: Any]
            XCTAssertEqual((input["from"] as? [String: Any])?["start"] as? Int, offset)
            let clip: [String: Any] = ["id": "clip", "chapterId": chapterID, "passageId": passage.id, "start": 0, "end": passage.text.utf16.count,
                "text": passage.text, "sourceHash": sourceHash, "textRepresentation": "native-plain-v1",
                "status": "failed", "error": ["code": "insufficient_credits"]]
            return try JSONSerialization.data(withJSONObject: ["id": "job", "idempotencyKey": input["idempotencyKey"]!, "editionId": "edition",
                "bookId": "kieu-test", "contentVersion": "v1", "variant": "original", "model": "fixture", "voice": "fixture",
                "status": "failed", "clips": [clip]])
        }
        defer { StandardMarkdownAudioProtocol.handler = nil }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StandardMarkdownAudioProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://standard-markdown.test")!,
            credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-listening-fixture"), configuration: configuration,
            naturalNarrationJournalDirectory: imported.directory.appendingPathComponent("narration-test"))
        await speech.prepareNaturalVoices(session, cloud: cloud)
        if explicitVoice { speech.chooseVoice("natural-auto") }
        speech.updateVisible(ReaderSpeechLocation(chapterID: chapterID, passageID: passage.id, layer: "original", snapshot: passage.text, utf16Offset: offset))
        speech.start(session)
        defer { speech.stop() }
        for _ in 0..<100 where !speech.paused && engine.spoken.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        if explicitVoice {
            XCTAssertTrue(speech.paused)
            XCTAssertTrue(engine.spoken.isEmpty)
            XCTAssertEqual(session.state.listeningPosition?.utf16Offset, offset)
            speech.continueWithSystemVoice()
        }
        XCTAssertTrue(speech.playing)
        XCTAssertEqual(speech.position, 0)
        XCTAssertEqual(engine.spoken.count, 1)
        XCTAssertEqual(engine.spoken.first?.voice?.language, "vi-VN")
        XCTAssertTrue(engine.spoken.first?.speechString.hasPrefix("Trải qua") == true)
    }

    func testChoosingACompatibleVoiceReplacesTheCurrentUtteranceOnce() async throws {
        let session = try await session(), engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session)
        let voice = try XCTUnwrap(speech.systemVoices(for: session).first)
        speech.chooseVoice(voice.identifier)
        XCTAssertEqual(engine.spoken.count, 2)
        speech.chooseVoice(voice.identifier)
        XCTAssertEqual(engine.spoken.count, 2, "Selecting the existing voice cannot restart preparation")
        speech.stop()
    }

    func testShortNumericAndLetterPassagesUseTheSurroundingReadingLanguage() async throws {
        for source in ["123", "I", "A"] {
            let session = try await session(source: source)
            let engine = SpeechSynthesizerProbe(), speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
            speech.chooseVoice(try XCTUnwrap(AVSpeechSynthesisVoice(language: "en-US")).identifier)
            speech.start(session)
            XCTAssertTrue(speech.playing, "A short chapter marker must not be mistaken for a foreign language: \(source)")
            XCTAssertEqual(engine.spoken.count, 1)
            speech.stop()
        }
    }

    func testChineseDefaultsToConfiguredMiniMaxAndOtherLanguagesKeepStandardAudio() throws {
        let voices = try JSONDecoder().decode([NaturalNarrationVoice].self, from: Data(#"[{"id":"natural-auto","label":"Standard","provider":"elevenlabs","model":"eleven_v4","usesBookAudioEdition":true},{"id":"natural-minimax","label":"MiniMax","provider":"minimax","model":"speech-2.8-hd","voiceName":"Warm Bestie"}]"#.utf8))
        XCTAssertEqual(ReaderSpeech.defaultVoiceID(language: "zh-Hans", voices: voices), "natural-minimax")
        XCTAssertEqual(ReaderSpeech.defaultVoiceID(language: "en", voices: voices), "natural-auto")
        XCTAssertEqual(ReaderSpeech.defaultVoiceID(language: "zh", voices: Array(voices.prefix(1))), "natural-auto")
        XCTAssertEqual(ReaderSpeech.defaultVoiceID(language: "zh", voices: []), "")
        XCTAssertEqual(voices[1].displayLabel, "MiniMax · Speech 2.8 HD")
        XCTAssertEqual(voices[1].voiceName, "Warm Bestie")
        let qwen = try JSONDecoder().decode(NaturalNarrationVoice.self, from: Data(#"{"id":"natural-qwen","label":"Qwen","provider":"qwen","model":"qwen3-tts-flash","languages":["zh","en"]}"#.utf8))
        XCTAssertTrue(qwen.supports(language: "zh-Hans"))
        XCTAssertFalse(qwen.supports(language: "bn"))
        XCTAssertFalse(qwen.supports(language: nil))
        XCTAssertTrue(ReaderSpeech.voiceLanguage("zh-TW", matches: "zh-Hant"))
        XCTAssertFalse(ReaderSpeech.voiceLanguage("bn-IN", matches: "zh-Hans"))
    }

    func testAdvertisedSeedEditionIsDefaultForChineseAndEnglish() throws {
        let voices = try JSONDecoder().decode([NaturalNarrationVoice].self, from: Data(#"[{"id":"natural-auto","label":"Standard","provider":"volcengine-seed-tts-3.0","model":"doubao-seed-tts-3.0","usesBookAudioEdition":true},{"id":"natural-minimax","label":"MiniMax","provider":"minimax","model":"speech-2.8-hd"}]"#.utf8))
        XCTAssertEqual(ReaderSpeech.defaultVoiceID(language: "zh-Hans", voices: voices), "natural-auto")
        XCTAssertEqual(ReaderSpeech.defaultVoiceID(language: "en", voices: voices), "natural-auto")
        XCTAssertEqual(voices[0].displayLabel, "Seed TTS 3.0")
        XCTAssertTrue(NaturalNarrationVoice.isNatural("natural-seed"))
    }

    func testSeedVoiceListShowsTheEditionOnceAndPreservesAStandaloneSeed() throws {
        let voices = try JSONDecoder().decode([NaturalNarrationVoice].self, from: Data(#"[{"id":"natural-auto","label":"Standard","provider":"volcengine-seed-tts-3.0","model":"doubao-seed-tts-3.0","usesBookAudioEdition":true},{"id":"natural-seed","label":"Seed","provider":"volcengine-seed-tts-3.0","model":"doubao-seed-tts-3.0"},{"id":"natural-qwen","label":"Qwen","provider":"qwen","model":"qwen3-tts-flash"}]"#.utf8))
        XCTAssertEqual(ReaderSpeech.visibleNaturalVoices(voices).map(\.id), ["natural-auto", "natural-qwen"])
        XCTAssertEqual(ReaderSpeech.visibleNaturalVoices(Array(voices.dropFirst())).map(\.id), ["natural-seed", "natural-qwen"])
    }

    func testSpeechConsentPreservesOtherGrantsAndRequiresARecognizedDisclosure() throws {
        func snapshot(disclosure: String) throws -> AccountPrivacy {
            let data = Data("""
                {"revision":"2026-11-10","stateVersion":42,"speechDisclosure":"\(disclosure)",
                 "grants":{"readingAI":true,"speech":false,"transcription":false}}
                """.utf8)
            return try JSONDecoder().decode(AccountPrivacy.self, from: data)
        }
        let current = try snapshot(disclosure: AccountPrivacy.volcengineSpeechDisclosure)
        XCTAssertEqual(current.grantsForEnablingSpeech, .init(readingAI: true, speech: true, transcription: false))
        XCTAssertFalse(current.grants.speech)
        XCTAssertNil(try snapshot(disclosure: "future-unrecognized").grantsForEnablingSpeech)
    }

    func testSeedAuthorizationRefusalPausesAtTheSentenceAndResumesAfterConsent() async throws {
        let imported = try await session(source: "First sentence. Continue with the second sentence.")
        let owner = "00000000-0000-4000-8000-000000000685"
        var book = imported.book
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "seed-consent-fixture", contentVersion: "v1", sourceFormat: "txt")
        let session = ReaderSession(book: book, state: imported.state, original: imported.original,
            directory: imported.directory, library: SpeechStateStoreProbe())
        let engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        let passage = try XCTUnwrap(session.chapter.passages.first)
        let offset = (passage.text as NSString).range(of: "Continue").location
        let requests = NSLock()
        var starts: [Int] = []
        StandardMarkdownAudioProtocol.responseStatus = { request in
            request.url!.path.hasSuffix("/prepare") ? 428 : 200
        }
        StandardMarkdownAudioProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/capabilities") {
                return Data(#"{"speechAvailable":true,"naturalVoices":[{"id":"natural-seed","label":"Seed","provider":"volcengine-seed-tts-3.0","model":"seed","languages":["en","zh"]}],"bookAudio":{"available":true,"provider":"volcengine-seed-tts-3.0","model":"seed","voice":"fixture"}}"#.utf8)
            }
            if path.hasSuffix("book-audio-preferences") { return Data(#"{"autoPrepareFirstChapter":false}"#.utf8) }
            if path.hasSuffix("/cancel") {
                return try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!])
            }
            XCTAssertTrue(path.hasSuffix("/prepare"))
            let input = try JSONSerialization.jsonObject(with: StandardMarkdownAudioProtocol.body(request)) as? [String: Any]
            requests.withLock { starts.append((input?["from"] as? [String: Any])?["start"] as? Int ?? -1) }
            return Data(#"{"error":"Consent required","code":"ai_consent_required","scope":"speech"}"#.utf8)
        }
        defer { speech.stop(); StandardMarkdownAudioProtocol.handler = nil; StandardMarkdownAudioProtocol.responseStatus = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StandardMarkdownAudioProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://standard-markdown.test")!,
            credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-listening-fixture"), configuration: configuration)
        await speech.prepareNaturalVoices(session, cloud: cloud)
        speech.updateVisible(.init(chapterID: session.chapter.id, passageID: passage.id, layer: "original",
                                  snapshot: passage.text, utf16Offset: offset))
        speech.start(session)
        for _ in 0..<100 where !speech.requiresSpeechConsent { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(speech.speechConsentAccount(for: session)?.ownerID, owner)
        XCTAssertTrue(speech.paused)
        XCTAssertTrue(engine.spoken.isEmpty)
        let intent = speech.playbackCommandRevision
        speech.resumeAfterSpeechConsent(session, revision: intent &+ 1)
        XCTAssertEqual(requests.withLock { starts }, [offset])
        speech.resumeAfterSpeechConsent(session, revision: intent)
        for _ in 0..<100 where !speech.requiresSpeechConsent { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(requests.withLock { starts }, [offset, offset])
        speech.continueWithSystemVoice()
        XCTAssertTrue(engine.spoken.last?.speechString.hasPrefix("Continue") == true)
        XCTAssertFalse(speech.requiresSpeechConsent)
    }

    private func session(source: String = "A quiet passage to read aloud.", filename: String = "reader.txt") async throws -> ReaderSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(filename)
        try Data(source.utf8).write(to: file)
        let library = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await library.importFile(file)
        var state = try await library.state(book.id)
        state.translationSettings = BookTranslationSettings(sourceLanguage: .en, targetLanguage: .zh)
        return ReaderSession(book: book, state: state, original: try await library.originalURL(book.id), directory: try await library.bookDirectory(book.id), library: library)
    }

    func testCompanionComposerIsVisibleWithoutScrollingLongHistory() async throws {
        try await assertCompanionComposerVisible(dynamicType: .large)
    }

    func testCompanionComposerRemainsVisibleAtAccessibilityTextSize() async throws {
        try await assertCompanionComposerVisible(dynamicType: .accessibility3)
    }

    private func assertCompanionComposerVisible(dynamicType: DynamicTypeSize) async throws {
        let session = try await session(), tools = ReaderCloudTools()
        let controller = UIHostingController(rootView: NavigationStack {
            ReaderConversationPanel(session: session, tools: tools, cloud: nil)
        }.environment(\.dynamicTypeSize, dynamicType))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        window.rootViewController = controller
        window.isHidden = false
        addTeardownBlock { window.isHidden = true; window.rootViewController = nil }
        controller.view.layoutIfNeeded()
        // Let the view's local read complete before supplying a long saved conversation.
        try await Task.sleep(for: .milliseconds(100))
        tools.turns = (0..<30).map { ReaderConversationTurn(id: "saved-\($0)", question: "Question \($0)", answer: String(repeating: "A saved answer. ", count: 20), status: "completed") }
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        controller.view.layoutIfNeeded()
        let field = try XCTUnwrap(descendants(of: controller.view).first {
            $0 is UITextField || ($0 as? UITextView)?.isEditable == true
        }, "The composer must be mounted even when the saved conversation is long")
        let frame = field.convert(field.bounds, to: window)
        XCTAssertGreaterThan(frame.height, 0)
        XCTAssertGreaterThanOrEqual(frame.minY, window.bounds.minY)
        XCTAssertLessThanOrEqual(frame.maxY, window.bounds.maxY, "The input must stay in the visible half sheet, outside scrolling history")
    }

    private func descendants(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }


    func testStartingAtAMiddleSentenceDoesNotRepeatEarlierSource() async throws {
        let source = "First sentence is already read. Second sentence begins here. Last sentence remains."
        let session = try await session(source: source), synthesizer = SpeechSynthesizerProbe()
        let start = (source as NSString).range(of: "Second").location
        let scalar = SourceTextOffsets(source).scalarOffset(forUTF16Offset: start)
        session.go(to: 0, anchor: ReadingAnchor(chapterID: session.chapter.id, passageID: session.chapter.passages[0].id, characterOffset: scalar))
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: SpeechAudioSessionProbe())
        speech.start(session)
        XCTAssertEqual(synthesizer.spoken.first?.speechString, "Second sentence begins here. Last sentence remains.")
    }


    func testActualCallbackAddsTheUtterancePrefixAndRestartsOnlyTheCurrentSentence() async throws {
        let source = "Earlier sentence. Current sentence begins here. Third sentence finishes."
        let session = try await session(source: source), engine = SpeechSynthesizerProbe()
        let start = (source as NSString).range(of: "Current").location
        session.go(to: 0, anchor: ReadingAnchor(chapterID: session.chapter.id, passageID: session.chapter.passages[0].id, characterOffset: SourceTextOffsets(source).scalarOffset(forUTF16Offset: start)))
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session)
        let utterance = try XCTUnwrap(engine.spoken.last)
        let range = (utterance.speechString as NSString).range(of: "Third")
        speech.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: range, utterance: utterance)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(speech.highlight?.wordRange.location, (source as NSString).range(of: "Third").location)
        XCTAssertEqual(speech.activeSentence, "Third sentence finishes.")
        speech.speed = 1.25; speech.restartVoice()
        XCTAssertEqual(engine.spoken.last?.speechString, "Third sentence finishes.")
        speech.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: NSRange(location: 0, length: 7), utterance: utterance)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertNil(speech.highlight, "An old utterance must not paint after a voice restart")
        speech.stop(); _ = await session.flush()
    }

    func testPausedProgressSurvivesANewSpeechObjectWithoutReturningToTheViewportParagraph() async throws {
        let session = try await session(source: "First visible paragraph.\n\nSecond paragraph starts. Second paragraph continues."), firstEngine = SpeechSynthesizerProbe()
        let first = ReaderSpeech(synthesizer: firstEngine, audioSession: SpeechAudioSessionProbe())
        first.start(session); first.move(1)
        let utterance = try XCTUnwrap(firstEngine.spoken.last)
        first.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: (utterance.speechString as NSString).range(of: "continues"), utterance: utterance)
        try await Task.sleep(for: .milliseconds(20)); first.pause(); _ = await session.flush()
        let secondEngine = SpeechSynthesizerProbe(), second = ReaderSpeech(synthesizer: secondEngine, audioSession: SpeechAudioSessionProbe())
        second.start(session)
        XCTAssertEqual(secondEngine.spoken.last?.speechString, "Second paragraph continues.")
        second.stop(); first.stop(); _ = await session.flush()
    }

    func testTranslationStartsFromItsOwnVisibleUTF16Offset() async throws {
        let session = try await session(source: "An original source paragraph."), engine = SpeechSynthesizerProbe()
        let passage = session.chapter.passages[0], translation = "第一句保留。第二句正在阅读。第三句还未开始。"
        var preferences = session.state.preferences; preferences.viewMode = .translation; session.changePreferences(preferences)
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: translation, interpretive: "独立意译。")])
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.updateVisible(ReaderSpeechLocation(chapterID: session.chapter.id, passageID: passage.id, layer: "literal", snapshot: translation, utf16Offset: (translation as NSString).range(of: "第二句").location))
        speech.start(session)
        XCTAssertEqual(engine.spoken.last?.speechString, "第二句正在阅读。第三句还未开始。")
        let utterance = try XCTUnwrap(engine.spoken.last)
        speech.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: NSRange(location: 0, length: 3), utterance: utterance)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(speech.highlight?.location.layer, "literal")
        XCTAssertEqual(speech.highlight?.wordRange.location, (translation as NSString).range(of: "第二句").location)
        speech.stop(); _ = await session.flush()
    }

    func testIndependentNaturalResumeValidatesTheSavedSpokenLanguage() async throws {
        let imported = try await session(source: "这是一段用于测试的中文原文。听书应该继续播放中文，不应该因为阅读英文译文而丢失已经选择的声音。")
        let owner = "00000000-0000-4000-8000-000000000682"
        var book = imported.book
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "saved-chinese-voice", contentVersion: "v1", sourceFormat: "txt")
        let session = ReaderSession(book: book, state: imported.state, original: imported.original, directory: imported.directory, library: SpeechStateStoreProbe())
        let passage = try XCTUnwrap(session.chapter.passages.first)
        let content = ReaderSpeechContent(chapterID: session.chapter.id, passage: passage, variant: nil, translation: nil)
        session.state.listeningPosition = ReaderListeningPosition(sourceVersion: book.sourceVersion, chapterID: session.chapter.id,
            passageID: passage.id, layer: "original", utf16Offset: 0, textFingerprint: content.fingerprint, viewport: session.currentAnchor)
        var settings = session.translationSettings; settings.targetLanguage = .en; session.changeTranslationSettings(settings)
        session.updateTranslations([passage.id: ReadingTranslation(original: passage.text,
            literal: "This invented English translation is deliberately different from the Chinese original being resumed.", interpretive: "An independent English translation.", targetLanguage: .en)])
        var preferences = session.state.preferences; preferences.viewMode = .translation; session.changePreferences(preferences)
        StandardMarkdownAudioProtocol.handler = { request in
            if request.url!.path.hasSuffix("/capabilities") {
                return Data(#"{"speechAvailable":true,"naturalVoices":[{"id":"natural-minimax","label":"Synthetic Chinese","provider":"minimax","model":"fixture","languages":["zh"]}]}"#.utf8)
            }
            return Data(#"{"autoPrepareFirstChapter":false}"#.utf8)
        }
        defer { StandardMarkdownAudioProtocol.handler = nil }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StandardMarkdownAudioProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://standard-markdown.test")!,
            credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-listening-fixture"), configuration: configuration)
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: SpeechAudioSessionProbe())
        await speech.prepareNaturalVoices(session, cloud: cloud)
        XCTAssertEqual(speech.naturalVoices.map(\.id), ["natural-minimax"])
        XCTAssertEqual(speech.narrationLanguage(for: session), "en")
        speech.chooseVoice("natural-minimax")
        speech.resumeListening(session)
        XCTAssertTrue(speech.playing); XCTAssertFalse(speech.paused); XCTAssertNil(speech.message)
        XCTAssertEqual(speech.layer, "original"); XCTAssertEqual(speech.voiceID, "natural-minimax")
        XCTAssertEqual(session.state.preferences.viewMode, .translation)
        speech.stop()
        speech.prefersIndependentListeningResume = true
        XCTAssertFalse(speech.playing); XCTAssertFalse(speech.paused)
        XCTAssertTrue(speech.narrationLanguage(for: session)?.hasPrefix("zh") == true)
        XCTAssertEqual(speech.availableNaturalVoices(for: session).map(\.id), ["natural-minimax"])
        speech.reconcileVoiceChoice(for: session)
        XCTAssertEqual(speech.voiceID, "natural-minimax", "Opening settings while silently restored preserves the saved spoken language")
        XCTAssertEqual(session.state.preferences.viewMode, .translation)
    }

    func testStandardMarkdownAudioUsesTheSameCanonicalTextInParallelWithTranslations() async throws {
        let imported = try await session(source: "Read the **quiet** orchard. Next sentence.\n\nAnother paragraph.", filename: "standard.md")
        let owner = "00000000-0000-4000-8000-000000000682"
        var book = imported.book
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "markdown-standard", contentVersion: "v1", sourceFormat: "md")
        let session = ReaderSession(book: book, state: imported.state, original: imported.original, directory: imported.directory, library: SpeechStateStoreProbe())
        var preferences = session.state.preferences; preferences.viewMode = .parallel; session.changePreferences(preferences)
        let other = try XCTUnwrap(session.chapter.passages.last), passage = try XCTUnwrap(session.chapter.passages.first)
        session.updateTranslations([other.id: ReadingTranslation(original: other.text, literal: "另一段译文", interpretive: "独立意译")])
        let bytes = try NaturalSpeechContinuityTests.wave(seconds: 1)
        let checksum = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let paragraphs = Dictionary(uniqueKeysWithValues: session.chapter.passages.map { ($0.id, $0.text) })
        let chapterID = session.chapter.id
        StandardMarkdownAudioProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/capabilities") { return Data(#"{"speechAvailable":false,"bookAudio":{"available":true,"model":"fixture","voice":"fixture"}}"#.utf8) }
            if path.hasSuffix("book-audio-preferences") { return Data(#"{"autoPrepareFirstChapter":false}"#.utf8) }
            if path.hasSuffix("/cancel") { return try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!]) }
            if path.contains("/clips/") { return bytes }
            let input = try JSONSerialization.jsonObject(with: StandardMarkdownAudioProtocol.body(request)) as! [String: Any]
            let id = (input["from"] as! [String: Any])["passageId"] as! String
            let raw = paragraphs[id]!, plain = MarkdownDocument(source: raw, gfmExtensions: false).text
            let sourceHash = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
            let clip: [String: Any] = ["id": "md-clip-" + id, "chapterId": chapterID, "passageId": id, "start": 0, "end": plain.utf16.count,
                "text": plain, "sourceHash": sourceHash, "textRepresentation": "native-plain-v1", "status": "ready", "mimeType": "audio/wav", "bytes": bytes.count, "sha256": checksum]
            return try JSONSerialization.data(withJSONObject: ["id": "md-job-" + id, "idempotencyKey": input["idempotencyKey"]!, "editionId": "md-edition", "bookId": "markdown-standard", "contentVersion": "v1",
                "variant": "original", "targetLanguage": NSNull(), "model": "fixture", "voice": "fixture", "provider": "fixture", "status": "ready", "clips": [clip], "continuation": NSNull()])
        }
        defer { StandardMarkdownAudioProtocol.handler = nil }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StandardMarkdownAudioProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://standard-markdown.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-md-fixture"), configuration: configuration)
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: SpeechAudioSessionProbe())
        await speech.prepareNaturalVoices(session, cloud: cloud)
        speech.start(session)
        for _ in 0..<100 where speech.highlight == nil && speech.playing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(speech.usesBookAudioEdition)
        XCTAssertEqual(speech.text, "Read the quiet orchard. Next sentence.\n")
        XCTAssertNil(speech.message, "The standard edition must be accepted regardless of parallel display mode")
        XCTAssertNil(speech.spokenWordRange, "A raw parallel transcript must not receive canonical-word offsets")
        let highlight = try XCTUnwrap(speech.highlight)
        XCTAssertEqual(highlight.location.utf16Offset, 0)
        XCTAssertEqual(highlight.wordRange, NSRange(location: 0, length: passage.text.utf16.count), "Highlight only the honest raw-source paragraph")
        let rawTranscript = ReaderSpeechContent(chapterID: chapterID, passage: passage, variant: nil, translation: nil)
        XCTAssertEqual(speech.transcriptSentenceRange(for: rawTranscript), NSRange(location: 0, length: rawTranscript.text.utf16.count))
        speech.stop()
        preferences.viewMode = .source; session.changePreferences(preferences)
        speech.start(session, useSavedPosition: false)
        XCTAssertEqual(speech.text, "Read the quiet orchard. Next sentence.\n", "Switching display mode cannot select another canonical edition")
        speech.stop(); try await Task.sleep(for: .milliseconds(60)); _ = await session.flush()
    }

    func testMarkdownSpeechReusesTheChaptersCrossParagraphReferenceRendering() async throws {
        let session = try await session(source: "# Heading\n\nRead the [quiet link][target]. Next sentence.\n\n[target]: https://example.invalid\n", filename: "reader.md"), engine = SpeechSynthesizerProbe()
        let passage = try XCTUnwrap(session.chapter.passages.first { $0.text.contains("quiet link") })
        session.go(to: 0, anchor: ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id))
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe()); speech.start(session)
        let utterance = try XCTUnwrap(engine.spoken.last)
        XCTAssertTrue(utterance.speechString.contains("Read the quiet link."))
        XCTAssertFalse(utterance.speechString.contains("[target]"))
        speech.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: (utterance.speechString as NSString).range(of: "quiet"), utterance: utterance)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(speech.highlight?.wordRange.location, (passage.text as NSString).range(of: "quiet").location)
        speech.stop(); _ = await session.flush()
    }


    func testGeminiCrossesReadyParagraphAtOneAndAHalfSpeedAndContinuesWithSystemVoice() async throws {
        let imported = try await session(source: "The first morning was quiet.\n\nThe second morning was bright.\n\nThe third morning was windy.")
        let owner = "00000000-0000-4000-8000-000000000685"
        var book = imported.book
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "gemini-fallback", contentVersion: "v1", sourceFormat: "txt")
        let session = ReaderSession(book: book, state: imported.state, original: imported.original, directory: imported.directory, library: SpeechStateStoreProbe())
        var preferences = session.state.preferences; preferences.viewMode = .source; session.changePreferences(preferences)
        let passages = session.chapter.passages
        let supported = try XCTUnwrap(passages.last)
        let texts = Dictionary(uniqueKeysWithValues: passages.map { ($0.id, $0.text) })
        let bytes = try NaturalSpeechContinuityTests.wave(seconds: 1.8)
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        StandardMarkdownAudioProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/capabilities") {
                return Data(#"{"speechAvailable":true,"naturalVoices":[{"id":"Kore","label":"Gemini","provider":"gemini","model":"gemini-3.8-flash-lite-tts"}]}"#.utf8)
            }
            if path.hasSuffix("book-audio-preferences") { return Data(#"{"autoPrepareFirstChapter":false}"#.utf8) }
            if path.hasSuffix("/cancel") {
                return try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!])
            }
            if path.contains("/clips/") { return bytes }
            let requestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: StandardMarkdownAudioProtocol.body(request)) as? [String: Any])
            let parts = try XCTUnwrap(requestJSON["parts"] as? [[String: Any]])
            let part = try XCTUnwrap(parts.first)
            let id = try XCTUnwrap(part["passageId"] as? String)
            let source = try XCTUnwrap(texts[id])
            let start = try XCTUnwrap(part["start"] as? Int), end = try XCTUnwrap(part["end"] as? Int)
            let blocked = id == supported.id
            let clip: [String: Any] = ["id": "clip-" + id, "passageId": id, "start": start, "end": end,
                "text": (source as NSString).substring(with: NSRange(location: start, length: end - start)), "sourceHash": id,
                "voice": "Kore", "status": blocked ? "pending" : "ready", "mimeType": "audio/wav", "bytes": bytes.count,
                "sha256": sha, "provider": "gemini", "model": "gemini-3.8-flash-lite-tts"]
            if path.hasSuffix("/prepare") { return try JSONSerialization.data(withJSONObject: ["clips": [clip]]) }
            return try JSONSerialization.data(withJSONObject: ["id": "job-" + id, "idempotencyKey": requestJSON["idempotencyKey"]!,
                "bookId": "gemini-fallback", "contentVersion": "v1", "status": blocked ? "failed" : "ready", "clips": [clip],
                "error": ["code": "rate_limited", "message": "fixture 429"]])
        }
        defer { StandardMarkdownAudioProtocol.handler = nil }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StandardMarkdownAudioProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://standard-markdown.test")!,
            credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "fixture-only"), configuration: configuration)
        let engine = SpeechSynthesizerProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        try XCTSkipIf(speech.systemVoices(for: session).isEmpty, "Requires an installed English system voice")
        await speech.prepareNaturalVoices(session, cloud: cloud)
        speech.chooseVoice("Kore"); speech.speed = 1.5
        speech.start(session)
        defer { speech.stop() }
        var audibleCloudPassages: [String] = []
        for _ in 0..<250 {
            if let id = speech.highlight?.location.passageID, audibleCloudPassages.last != id { audibleCloudPassages.append(id) }
            if !engine.spoken.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(audibleCloudPassages, passages.dropLast().map(\.id))
        XCTAssertEqual(engine.spoken.map(\.speechString), [supported.text])
        XCTAssertEqual(engine.playbackRate, 1.5)
        XCTAssertEqual(speech.voiceID, "Kore")
        XCTAssertEqual(speech.passageID, supported.id)
        XCTAssertTrue(speech.playing)
    }

    func testBrowsingAheadKeepsPreparingAudioFromTheListeningPosition() async throws {
        try await verifyAudioLookaheadSurvives(.browse)
    }

    func testUnrelatedTranslationArrivalKeepsPreparingOriginalAudio() async throws {
        try await verifyAudioLookaheadSurvives(.translation)
    }

    func testResumingAReaderContinuesPrefetchPastCompletedWindows() async throws {
        try await verifyAudioLookaheadSurvives(.resume)
    }

    private enum BufferInteraction { case browse, translation, resume }

    private func verifyAudioLookaheadSurvives(_ interaction: BufferInteraction) async throws {
        let imported = try await session(source: "The first short paragraph.\n\nThe next short paragraph.\n\nA third short paragraph.")
        let owner = "00000000-0000-4000-8000-000000000684"
        var book = imported.book
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "prefetch-test", contentVersion: "v1", sourceFormat: "txt")
        let session = ReaderSession(book: book, state: imported.state, original: imported.original, directory: imported.directory, library: SpeechStateStoreProbe())
        var preferences = session.state.preferences; preferences.viewMode = .source; session.changePreferences(preferences)
        let passages = session.chapter.passages
        let first = try XCTUnwrap(passages.first), next = try XCTUnwrap(passages.dropFirst().first)
        let third = try XCTUnwrap(passages.dropFirst(2).first)
        let texts = Dictionary(uniqueKeysWithValues: passages.map { ($0.id, $0.text) })
        let chapterID = session.chapter.id
        let bytes = try NaturalSpeechContinuityTests.wave(seconds: 6)
        let checksum = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let prefetched = expectation(description: "Second passage audio requested before the first ends")
        prefetched.assertForOverFulfill = true
        let pending = interaction == .resume ? expectation(description: "Third window pending before pause") : nil
        let refilled = interaction == .resume ? expectation(description: "Third window downloaded after resume") : nil
        let pendingResponse = ListeningBufferPendingResponse()
        StandardMarkdownAudioProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/capabilities") { return Data(#"{"speechAvailable":false,"bookAudio":{"available":true,"model":"fixture","voice":"fixture"}}"#.utf8) }
            if path.hasSuffix("book-audio-preferences") { return Data(#"{"autoPrepareFirstChapter":false}"#.utf8) }
            if path.hasSuffix("/cancel") { return try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!]) }
            if path.contains("/clips/") {
                if path.hasSuffix("/clip-" + next.id) { prefetched.fulfill() }
                if path.hasSuffix("/clip-" + third.id) { refilled?.fulfill() }
                return bytes
            }
            if path.contains("/jobs/"), let previous = pendingResponse.current { return previous }
            let input = try JSONSerialization.jsonObject(with: StandardMarkdownAudioProtocol.body(request)) as! [String: Any]
            let id = (input["from"] as! [String: Any])["passageId"] as! String
            let text = texts[id]!
            let sourceHash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            let shouldWait = pending != nil && id == third.id && pendingResponse.current == nil
            let status = shouldWait ? "pending" : "ready"
            let clip: [String: Any] = ["id": "clip-" + id, "chapterId": chapterID, "passageId": id, "start": 0, "end": text.utf16.count,
                "text": text, "sourceHash": sourceHash, "textRepresentation": "native-plain-v1", "status": status, "mimeType": "audio/wav", "bytes": bytes.count, "sha256": checksum]
            let response = try JSONSerialization.data(withJSONObject: ["id": "job-" + id, "idempotencyKey": input["idempotencyKey"]!,
                "editionId": "edition", "bookId": "prefetch-test", "contentVersion": "v1", "variant": "original",
                "model": "fixture", "voice": "fixture", "status": shouldWait ? "generating" : "ready",
                "clips": [clip], "continuation": NSNull()])
            if shouldWait { pendingResponse.store(response); pending?.fulfill() }
            return response
        }
        defer { StandardMarkdownAudioProtocol.handler = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StandardMarkdownAudioProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://standard-markdown.test")!,
            credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-listening-fixture"), configuration: configuration)
        let speech = ReaderSpeech(synthesizer: SpeechSynthesizerProbe(), audioSession: SpeechAudioSessionProbe())
        await speech.prepareNaturalVoices(session, cloud: cloud)
        speech.start(session)
        defer { speech.stop() }
        XCTAssertEqual(speech.passageID, first.id)

        switch interaction {
        case .browse:
            speech.userNavigated()
            XCTAssertFalse(speech.following)
        case .translation:
            session.updateTranslations([next.id: ReadingTranslation(original: next.text, literal: "下一段", interpretive: "接下来的这一段")])
            speech.contentChanged()
        case .resume:
            await fulfillment(of: [try XCTUnwrap(pending)], timeout: 3)
            speech.pause()
            XCTAssertTrue(speech.paused)
            speech.toggle(session)
        }
        await fulfillment(of: [prefetched], timeout: 3)
        if let refilled { await fulfillment(of: [refilled], timeout: 3) }
        XCTAssertTrue(speech.playing)
        XCTAssertEqual(speech.passageID, first.id)
        XCTAssertNil(speech.message)
    }

    func testNaturalAdvanceCrossesAChapterWithoutReenablingManualFollow() async throws {
        let data = Data(#"{"id":"speech-fixture","title":"Book","author":"","kind":"txt","sourceVersion":"v1","originalFilename":"speech.txt","importedAt":0,"chapters":[{"id":"c1","title":"One","sourcePath":"1","passages":[{"id":"p1","text":"First chapter.","heading":false}]},{"id":"c2","title":"Two","sourcePath":"2","passages":[{"id":"p2","text":"Second chapter.","heading":false}]}]}"#.utf8)
        let book = try JSONDecoder().decode(LocalBook.self, from: data)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = ReaderSession(book: book, state: ReaderState(), original: directory.appendingPathComponent("source.txt"), directory: directory, library: SpeechStateStoreProbe())
        let engine = SpeechSynthesizerProbe(), speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session); speech.userNavigated()
        speech.speechSynthesizer(AVSpeechSynthesizer(), didFinish: try XCTUnwrap(engine.spoken.last))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(speech.chapterID, "c2"); XCTAssertEqual(engine.spoken.last?.speechString, "Second chapter.")
        XCTAssertTrue(speech.playing); XCTAssertFalse(speech.following)
        speech.stop(); _ = await session.flush()
    }

    func testUnexpectedSystemCancellationPausesInsteadOfPretendingToPlay() async throws {
        let session = try await session(), engine = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: engine, audioSession: audio); speech.start(session)
        speech.speechSynthesizer(AVSpeechSynthesizer(), didCancel: try XCTUnwrap(engine.spoken.last))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(speech.playing); XCTAssertTrue(speech.paused); XCTAssertNotNil(speech.message)
        speech.toggle(session); XCTAssertTrue(speech.playing); XCTAssertEqual(engine.spoken.count, 2)
        speech.stop(); _ = await session.flush()
    }


    func testHeadingsKeepTheSameOriginalLayerTheReaderDisplays() throws {
        let passage = try JSONDecoder().decode(Passage.self, from: Data(#"{"id":"h1","text":"Original title","heading":true}"#.utf8))
        let content = ReaderSpeechContent(chapterID: "c1", passage: passage, variant: .literal, translation: ReadingTranslation(original: passage.text, literal: "标题译文"))
        XCTAssertEqual(content.layer, "original"); XCTAssertEqual(content.text, passage.text)
    }

    func testImageOnlyTailDoesNotWrapListeningBackToTheStart() async throws {
        let data = Data(#"{"id":"tail-fixture","title":"Book","author":"","kind":"pdf","sourceVersion":"v1","originalFilename":"speech.pdf","importedAt":0,"chapters":[{"id":"c1","title":"One","sourcePath":"1","passages":[{"id":"p1","text":"Earlier text.","heading":false}]},{"id":"c2","title":"Two","sourcePath":"2","passages":[{"id":"p2","text":"","heading":false}]}]}"#.utf8)
        let book = try JSONDecoder().decode(LocalBook.self, from: data), root = FileManager.default.temporaryDirectory
        let session = ReaderSession(book: book, state: ReaderState(), original: root.appendingPathComponent("isolated-speech.pdf"), directory: root, library: SpeechStateStoreProbe())
        session.go(to: 1)
        let engine = SpeechSynthesizerProbe(), speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
        speech.start(session)
        XCTAssertTrue(engine.spoken.isEmpty); XCTAssertFalse(speech.playing); XCTAssertNotNil(speech.message)
        XCTAssertEqual(session.chapterIndex, 1)
        _ = await session.flush()
    }

    func testChangedMarkdownDisplayStopsTheOldUtteranceEvenWhenRawSourceIsUnchanged() async throws {
        let session = try await session(source: "The **quiet** orchard stays.\n\nAnother source paragraph.", filename: "reader.md"), engine = SpeechSynthesizerProbe()
        var preferences = session.state.preferences; preferences.viewMode = .translation; session.changePreferences(preferences)
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe()); speech.start(session)
        XCTAssertEqual(speech.requestedLayer, "literal"); XCTAssertEqual(speech.layer, "original")
        let original = session.chapter.passages[0].text
        XCTAssertFalse(try XCTUnwrap(engine.spoken.last).speechString.contains("**"))
        let other = session.chapter.passages[1]
        session.updateTranslations([other.id: ReadingTranslation(original: other.text, literal: "另一段译文", interpretive: "独立意译")])
        XCTAssertEqual(session.chapter.passages[0].text, original)
        speech.contentChanged()
        XCTAssertFalse(speech.playing); XCTAssertNotNil(speech.message)
        _ = await session.flush()
    }

    func testUnchangedParallelMarkdownKeepsPlayingWhenAnotherParagraphGetsTranslated() async throws {
        let session = try await session(source: "The **quiet** orchard stays.\n\nAnother source paragraph.", filename: "reader.md"), engine = SpeechSynthesizerProbe()
        var preferences = session.state.preferences; preferences.viewMode = .parallel; session.changePreferences(preferences)
        let speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe()); speech.start(session)
        XCTAssertEqual(speech.requestedLayer, "original"); XCTAssertEqual(speech.layer, "original")
        let initial = try XCTUnwrap(engine.spoken.last).speechString, count = engine.spoken.count
        XCTAssertFalse(initial.contains("**"))
        let other = session.chapter.passages[1]
        session.updateTranslations([other.id: ReadingTranslation(original: other.text, literal: "另一段译文", interpretive: "独立意译")])
        speech.contentChanged()
        XCTAssertTrue(speech.playing); XCTAssertNil(speech.message)
        XCTAssertEqual(engine.spoken.count, count); XCTAssertEqual(engine.spoken.last?.speechString, initial)
        speech.stop(); _ = await session.flush()
    }


    func testStartingOnAnImageOnlyMovesForwardWithinItsChapter() async throws {
        for hasLaterText in [false, true] {
            var rows: [[String: Any]] = [["id": "p1", "text": "Earlier text.", "heading": false], ["id": "image", "text": "", "heading": false, "resourcePath": "picture.png"]]
            if hasLaterText { rows.append(["id": "p3", "text": "Later text.", "heading": false]) }
            let value: [String: Any] = ["id":"image-fixture", "title":"Book", "author":"", "kind":"txt", "sourceVersion":"v1", "originalFilename":"fixture.txt", "importedAt":0, "chapters":[["id":"c1", "title":"One", "sourcePath":"1", "passages": rows]]]
            let book = try JSONDecoder().decode(LocalBook.self, from: JSONSerialization.data(withJSONObject: value)), root = FileManager.default.temporaryDirectory
            let session = ReaderSession(book: book, state: ReaderState(), original: root.appendingPathComponent("isolated-image.txt"), directory: root, library: SpeechStateStoreProbe())
            session.go(to: 0, anchor: ReadingAnchor(chapterID: "c1", passageID: "image"))
            let engine = SpeechSynthesizerProbe(), speech = ReaderSpeech(synthesizer: engine, audioSession: SpeechAudioSessionProbe())
            speech.start(session)
            XCTAssertEqual(engine.spoken.last?.speechString, hasLaterText ? "Later text." : nil)
            speech.stop(); _ = await session.flush()
        }
    }

    func testPauseBeforeTheSynthesizerIsReadyStillWaitsForExplicitResume() async throws {
        let session = try await session(), synthesizer = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        synthesizer.pauseAccepted = false
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: audio)
        speech.start(session)

        speech.pause()

        XCTAssertTrue(speech.paused, "A system pause rejection must not discard the reader's pause intent")
        XCTAssertFalse(speech.playing)
        XCTAssertEqual(audio.activations.last, false)
        XCTAssertEqual(synthesizer.spoken.count, 1)
        speech.speed = 1.5
        speech.restartVoice()
        XCTAssertEqual(synthesizer.spoken.count, 1)
        speech.toggle(session)
        XCTAssertTrue(speech.playing)
        XCTAssertEqual(synthesizer.spoken.count, 2)
        XCTAssertEqual(synthesizer.continuations, 0, "A rejected system pause needs a fresh utterance only after explicit resume")
    }

    func testLateFinishAfterPauseDoesNotAdvanceToTheNextPassage() async throws {
        let session = try await session(source: "First passage stays paused.\n\nSecond passage must not start."), synthesizer = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: audio)
        speech.start(session)
        let first = try XCTUnwrap(synthesizer.spoken.first)
        speech.pause()

        speech.speechSynthesizer(AVSpeechSynthesizer(), didFinish: first)
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(speech.position, 0)
        XCTAssertEqual(synthesizer.spoken.count, 1, "A finish callback queued before pause must not start the next passage")
        XCTAssertTrue(speech.paused)
        XCTAssertFalse(speech.playing)
        speech.toggle(session)
        XCTAssertEqual(synthesizer.spoken.count, 2)
        XCTAssertEqual(synthesizer.spoken.last?.speechString, "First passage stays paused.")
        XCTAssertTrue(speech.playing)
    }

    func testChangingSpeedWhilePausedWaitsForExplicitResume() async throws {
        let session = try await session(), synthesizer = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: audio)
        speech.start(session)
        speech.pause()
        let activations = audio.activations.filter { $0 }.count

        speech.speed = 1.5
        speech.restartVoice()

        XCTAssertTrue(speech.paused)
        XCTAssertFalse(speech.playing)
        XCTAssertEqual(synthesizer.spoken.count, 1, "Changing a paused preference must not enqueue speech")
        XCTAssertEqual(audio.activations.filter { $0 }.count, activations)

        speech.toggle(session)

        XCTAssertTrue(speech.playing)
        XCTAssertFalse(speech.paused)
        XCTAssertEqual(synthesizer.spoken.count, 2)
        XCTAssertEqual(synthesizer.spoken.last?.rate ?? 0, AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.001)
        XCTAssertEqual(synthesizer.playbackRate, 1.5, accuracy: 0.001)
        XCTAssertEqual(synthesizer.continuations, 0, "Resume must rebuild the passage with the chosen speed")
    }

    func testChangingVoiceWhilePausedWaitsForExplicitResume() async throws {
        let session = try await session(), synthesizer = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: audio)
        speech.start(session)
        speech.pause()
        let voice = try XCTUnwrap(speech.systemVoices(for: session).first)

        speech.voiceID = voice.identifier
        speech.restartVoice()

        XCTAssertTrue(speech.paused)
        XCTAssertFalse(speech.playing)
        XCTAssertEqual(synthesizer.spoken.count, 1)
        speech.toggle(session)
        XCTAssertEqual(synthesizer.spoken.count, 2)
        XCTAssertEqual(synthesizer.spoken.last?.voice?.identifier, voice.identifier)
        XCTAssertTrue(speech.playing)
    }

    func testResumeWithoutPreferenceChangesContinuesPausedUtterance() async throws {
        let session = try await session(), synthesizer = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: audio)
        speech.start(session)
        speech.pause()
        speech.toggle(session)
        XCTAssertEqual(synthesizer.spoken.count, 1)
        XCTAssertEqual(synthesizer.continuations, 1)
        XCTAssertTrue(speech.playing)
        XCTAssertFalse(speech.paused)
    }

    func testChangingPreferencesDuringPlaybackRestartsWithNewSpeed() async throws {
        let session = try await session(), synthesizer = SpeechSynthesizerProbe(), audio = SpeechAudioSessionProbe()
        let speech = ReaderSpeech(synthesizer: synthesizer, audioSession: audio)
        speech.start(session)
        speech.speed = 1.25
        speech.restartVoice()
        XCTAssertEqual(synthesizer.spoken.count, 2)
        XCTAssertEqual(synthesizer.spoken.last?.rate ?? 0, AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.001)
        XCTAssertEqual(synthesizer.playbackRate, 1.25, accuracy: 0.001)
        XCTAssertTrue(speech.playing)
        XCTAssertFalse(speech.paused)
    }
}

@MainActor
private final class SpeechSynthesizerProbe: ReaderSpeechSynthesizing {
    weak var delegate: (any AVSpeechSynthesizerDelegate)?
    var playbackRate: Float = 1
    var spoken: [AVSpeechUtterance] = []
    var continuations = 0
    var pauseAccepted = true
    func speak(_ utterance: AVSpeechUtterance) { spoken.append(utterance) }
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool { true }
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool { pauseAccepted }
    func continueSpeaking() -> Bool { continuations += 1; return true }
}

@MainActor
private final class SpeechAudioSessionProbe: ReaderSpeechAudioSession {
    var activations: [Bool] = []
    var categoryOptions: [AVAudioSession.CategoryOptions] = []
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions) throws { categoryOptions.append(options) }
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws { activations.append(active) }
}

private actor SpeechStateStoreProbe: ReaderStateStore {
    func saveState(_ state: ReaderState, bookID: String) async throws { }
}

@MainActor private final class ListeningOutputProbe: ReaderSpeechSynthesizing {
    weak var delegate: (any AVSpeechSynthesizerDelegate)?
    var playbackRate: Float = 1
    var isOutputPlaying = false
    var onOutputStateChange: (@MainActor (Bool) -> Void)?
    var spoken: [AVSpeechUtterance] = []
    var pauses = 0
    var continuations = 0
    func output(_ playing: Bool) { isOutputPlaying = playing; onOutputStateChange?(playing) }
    func speak(_ utterance: AVSpeechUtterance) { spoken.append(utterance); output(false) }
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool { output(false); return true }
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool { pauses += 1; output(false); return true }
    func continueSpeaking() -> Bool { continuations += 1; output(true); return true }
}

@MainActor private final class ListeningMediaSink: ReaderNowPlayingSink {
    var nowPlayingInfo: [String: Any]?
}

@MainActor private final class ListeningRemoteCommands: ReaderRemoteCommandRegistering {
    var handlers: [ReaderRemoteCommand: @MainActor () -> MPRemoteCommandHandlerStatus] = [:]
    var registrations: [UUID: ReaderRemoteCommand] = [:]
    func register(_ command: ReaderRemoteCommand, handler: @escaping @MainActor () -> MPRemoteCommandHandlerStatus) -> UUID {
        let token = UUID(); registrations[token] = command; handlers[command] = handler; return token
    }
    func remove(_ token: UUID) { if let command = registrations.removeValue(forKey: token) { handlers[command] = nil } }
    func setEnabled(_ enabled: Bool, for command: ReaderRemoteCommand) {}
}

@MainActor private final class SuspendedListeningCoverLoader: ReaderListeningCoverLoading {
    var pending: CheckedContinuation<UIImage?, Never>?
    var started: XCTestExpectation?
    func load(book: LocalBook, original: URL, directory: URL, cloud: CloudLibraryClient?, library: OfflineLibrary?) async -> UIImage? {
        await withCheckedContinuation { pending = $0; started?.fulfill() }
    }
    func complete(_ image: UIImage?) { let continuation = pending; pending = nil; continuation?.resume(returning: image) }
}

private final class ListeningBufferPendingResponse: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Data?
    var current: Data? { lock.withLock { bytes } }
    func store(_ value: Data) { lock.withLock { bytes = value } }
}

private final class StandardMarkdownAudioProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> Data)?
    static var responseStatus: ((URLRequest) -> Int)?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "standard-markdown.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.cancelled) }
            let bytes = try handler(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.responseStatus?(request) ?? 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
    static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var bytes = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; bytes.append(contentsOf: buffer.prefix(count)) }
        return bytes
    }
}

@MainActor private final class LanguageListeningActivityProbe: ReaderListeningActivityPublishing {
    var sessionID: String?
    var state: ListeningActivityAttributes.ContentState?
    var updates = 0
    func publish(sessionID: String, state: ListeningActivityAttributes.ContentState) {
        self.sessionID = sessionID; self.state = state; updates += 1
    }
    func end(sessionID: String) { if self.sessionID == sessionID { self.sessionID = nil; state = nil } }
    func reconcile() {}
    func flush() async { }
}

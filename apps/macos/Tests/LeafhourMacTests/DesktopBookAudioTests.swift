import Foundation
import CryptoKit
import LeafhourCore
import os
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopBookAudioTests: XCTestCase {
    func testBookEditionUsesCanonicalMarkdownAndRecoversRawOffsets() {
        let raw = "前面 **山路** 继续🗺️。"
        let passage = DesktopBookAudioPassage(raw, usesMarkdown: true)
        let word = (raw as NSString).range(of: "继续").location

        XCTAssertEqual(passage.text as String, "前面 山路 继续🗺️。\n")
        XCTAssertEqual(passage.displayOffset(word), (passage.text as NSString).range(of: "继续").location)
        XCTAssertEqual(passage.sourceOffset(passage.displayOffset(word)), word)
        XCTAssertEqual(passage.displayOffset(raw.utf16.count), passage.text.length)

        let map = passage.text.range(of: "🗺️")
        XCTAssertEqual(passage.displayOffset(passage.sourceOffset(map.location + 1)), map.location)
    }

    func testSeedPrepareUsesSavedSourceAndPauseCancelsThatRequest() async throws {
        try await runSeedPauseTest(useTranslation: false)
    }

    func testVisibleTranslationUsesItsOwnSeedEditionAndCheckpoint() async throws {
        try await runSeedPauseTest(useTranslation: true)
    }

    func testExplicitOriginalPointInTranslationViewStartsTheOriginalEdition() async throws {
        try await runSeedPauseTest(useTranslation: true, explicitOriginal: true)
    }

    func testUnapprovedSeedVoiceContinuesWithMacVoiceAtTheSelectedOriginalPoint() async throws {
        try await runSeedPauseTest(useTranslation: false, explicitOriginal: true, permissionRequired: true)
    }

    func testVoiceSwitchKeepsThePausedTranslationCheckpoint() async throws {
        try await runSeedPauseTest(useTranslation: true, switchToMacWhilePaused: true)
    }

    func testSwitchFromSeedKeepsPlayingAtTheCurrentPoint() async throws {
        try await withRollingAudio { listening, reader, passages, _ in
            let target = passages[2]
            let offset = (target.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: target.id, sourceOffset: offset)
            for _ in 0..<100 where listening.spokenClip?.sourceRange.location != offset {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
            listening.selectVoice(.mac(nil))

            XCTAssertEqual(listening.voiceChoice, .mac(nil))
            XCTAssertEqual(listening.phase, .playing)
            XCTAssertEqual(listening.passageID, target.id)
            XCTAssertEqual(listening.sentence?.text, "Selected sentence.")
            XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)
        }
    }

    func testSwitchBackToSeedWhilePausedStartsAtTheSamePointOnResume() async throws {
        try await withRollingAudio { listening, reader, passages, fixture in
            let target = passages[2]
            let offset = (target.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: target.id, sourceOffset: offset)
            listening.selectVoice(.mac(nil))
            listening.pause()
            listening.selectVoice(.online("natural-auto"))
            for _ in 0..<100 where listening.checkingOnlineVoice {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.voiceChoice, .online("natural-auto"))
            XCTAssertEqual(listening.phase, .paused)
            XCTAssertEqual(fixture.requests.withLock { $0.count }, 0)
            XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)

            listening.resume()
            for _ in 0..<100 where listening.spokenClip?.sourceRange.location != offset {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.phase, .playing)
            XCTAssertEqual(listening.passageID, target.id)
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
        }
    }

    func testUnavailableSeedVoiceLeavesMacPlaybackInPlace() async throws {
        try await withRollingAudio { listening, reader, passages, fixture in
            fixture.offline.withLock { $0 = true }
            listening.play(reader, passageID: passages[0].id, sourceOffset: 0)
            listening.selectVoice(.mac(nil))
            listening.selectVoice(.online("natural-auto"))
            XCTAssertEqual(listening.voiceChoice, .mac(nil))
            XCTAssertEqual(listening.phase, .playing)
            for _ in 0..<100 where listening.checkingOnlineVoice {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.voiceChoice, .mac(nil))
            XCTAssertEqual(listening.phase, .playing)
            XCTAssertNotNil(listening.voiceSwitchNotice)
            XCTAssertEqual(fixture.requests.withLock { $0.count }, 0)
        }
    }

    func testAdvertisedOnlineModelPlaysTheSelectedPassageOffset() async throws {
        try await withRollingAudio(advertiseModels: true) { listening, reader, passages, fixture in
            let target = passages[2]
            let offset = (target.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: target.id, sourceOffset: offset)
            listening.selectVoice(.mac(nil))
            listening.pause()

            let models = await listening.availableOnlineVoices()
            XCTAssertEqual(models.map(\.id), ["natural-auto", "natural-qwen"])
            XCTAssertEqual(fixture.receipt.withLock { $0 }, nil)
            listening.selectVoice(.online("natural-qwen"))
            for _ in 0..<100 where listening.checkingOnlineVoice {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.phase, .paused)
            XCTAssertEqual(fixture.receipt.withLock { $0 }, nil)
            listening.resume()
            for _ in 0..<100 where listening.spokenClip == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            let request = try XCTUnwrap(fixture.receipt.withLock { $0 })
            XCTAssertEqual(request["voice"].string, "natural-qwen")
            XCTAssertEqual(request["parts"].array.first?["start"].number, Double(offset))
            XCTAssertEqual(listening.onlineVoice?.model, "qwen3-tts-flash")
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
            XCTAssertEqual(listening.preview, "Selected sentence.")
        }
    }

    func testBundledClassicPlaysOnlineFromItsLocalPosition() async throws {
        try await withRollingAudio(bundledClassic: true) { listening, reader, passages, fixture in
            let passage = passages[2]
            let offset = (passage.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: passage.id, sourceOffset: offset)
            XCTAssertEqual(listening.voiceChoice, .mac(nil))
            listening.pause()
            XCTAssertTrue(listening.canSelectOnlineVoice)
            let choices = await listening.availableOnlineVoices()
            XCTAssertEqual(choices.map(\.id), ["natural-auto"])
            XCTAssertTrue(fixture.requests.withLock { $0.isEmpty })

            listening.selectVoice(.online("natural-auto"))
            for _ in 0..<100 where listening.checkingOnlineVoice {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.phase, .paused)
            listening.resume()
            for _ in 0..<100 where listening.spokenClip?.sourceRange.location != offset {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(fixture.requests.withLock { $0.first?.0 }, "catalog-" + passage.id)
            XCTAssertNil(reader.book.cloud)
            XCTAssertEqual(listening.passageID, passage.id)
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
            XCTAssertEqual(reader.state.listeningPosition?.passageID, passage.id)
            XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)
        }
    }

    func testTimedPlaybackAdvancesWithinTheSameVerifiedText() async throws {
        try await withRollingAudio { listening, reader, passages, _ in
            let target = passages[2]
            let offset = (target.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: target.id, sourceOffset: 0)
            for _ in 0..<100 where listening.playbackOffset(in: target.text, variant: nil) != offset {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(listening.passageID, target.id)
            XCTAssertEqual(listening.playbackOffset(in: target.text, variant: nil), offset)
            XCTAssertNil(listening.playbackOffset(in: target.text, variant: .interpretive))
            XCTAssertNil(listening.playbackOffset(in: target.text + " ", variant: nil))
        }
    }

    func testNextChapterAudioIsPreparedWhileFastPlaybackIsStillInTheFirstChapter() async throws {
        try await withRollingAudio(acrossChapters: true) { listening, reader, passages, fixture in
            listening.speed = 2
            listening.play(reader, passageID: passages[0].id, sourceOffset: 0)
            await self.fulfillment(of: [fixture.nextPrepared], timeout: 5)
            XCTAssertEqual(listening.passageID, passages[0].id)
            XCTAssertNotNil(listening.spokenClip)
            XCTAssertNil(listening.sentence)
            XCTAssertEqual(listening.companionExcerpt.first?.text, "The ferry waited.")
            XCTAssertEqual(listening.companionExcerpt.first?.isNarrated, true)
            for _ in 0..<100 where listening.passageID != passages[1].id {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(listening.passageID, passages[1].id)
            XCTAssertEqual(listening.anchor?.chapterID, reader.book.chapters[1].id)
            XCTAssertEqual(fixture.requests.withLock { $0.filter { $0.0 == passages[1].id }.count }, 1)
        }
    }

    func testShortPassagesPrepareFiveUpcomingClipsBeforeTheFirstFinishes() async throws {
        try await withRollingAudio(acrossChapters: true, extraPassages: 4) { listening, reader, passages, fixture in
            listening.play(reader, passageID: passages[0].id, sourceOffset: 0)
            await self.fulfillment(of: [fixture.nextPrepared], timeout: 5)
            for _ in 0..<60 where fixture.requests.withLock({ $0.count }) < 6 {
                try await Task.sleep(for: .milliseconds(20))
            }
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(listening.passageID, passages[0].id)
            XCTAssertEqual(fixture.requests.withLock { $0.map(\.0) }, passages.prefix(6).map(\.id))
            for _ in 0..<150 where listening.passageID != passages[1].id {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.passageID, passages[1].id)
            XCTAssertEqual(fixture.requests.withLock { $0.filter { $0.0 == passages[1].id }.count }, 1)
        }
    }

    func testJumpCancelsOldLookaheadAndStartsAtTheVerifiedWordTime() async throws {
        try await withRollingAudio(holdNext: true) { listening, reader, passages, fixture in
            listening.play(reader, passageID: passages[0].id, sourceOffset: 0)
            await self.fulfillment(of: [fixture.nextPrepared], timeout: 5)
            let priorRequest = fixture.requests.withLock { $0.last?.1 }
            let target = passages[2]
            let offset = (target.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: target.id, sourceOffset: offset)
            await self.fulfillment(of: [fixture.cancelled], timeout: 5)
            XCTAssertEqual(fixture.cancelledID.withLock { $0 }, priorRequest)
            for _ in 0..<100 where listening.spokenClip?.sourceRange.location != offset {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.passageID, target.id)
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
            XCTAssertEqual(listening.preview, "Selected sentence.")
            XCTAssertEqual(listening.companionExcerpt.first?.text, "Selected sentence.")
            XCTAssertEqual(listening.companionExcerpt.first?.isNarrated, true)
        }
    }

    func testPreparedChapterReplaysFromTheVerifiedDeviceCache() async throws {
        try await withRollingAudio { listening, reader, passages, fixture in
            listening.prepareChapter(in: reader)
            for _ in 0..<150 where listening.isPreparingChapter {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard case .ready? = listening.chapterPreparation?.state else { return XCTFail("The chapter was not ready") }
            XCTAssertEqual(listening.chapterPreparation?.completed, passages.count)
            XCTAssertEqual(fixture.requests.withLock { $0.count }, passages.count)
            fixture.offline.withLock { $0 = true }
            listening.play(reader, passageID: passages[0].id, sourceOffset: 0)
            for _ in 0..<100 where listening.spokenClip == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.onlineVoice?.provider, NaturalNarrationVoice.volcengineProvider)
            XCTAssertNotNil(listening.spokenClip)
            XCTAssertEqual(fixture.requests.withLock { $0.count }, passages.count)
        }
    }

    func testConfiguredLoopbackModelStartsAtSelectedPointWhenRequested() async throws {
        guard let endpoint = ProcessInfo.processInfo.environment["LEAFHOUR_LOOPBACK_TTS_SMOKE_URL"] else {
            throw XCTSkip("Requires the loopback speech fixture.")
        }
        let voice = try DesktopCustomListeningVoice(endpoint: endpoint, model: "fixture-model", voice: "fixture-voice")
        try await withRollingAudio { listening, reader, passages, fixture in
            listening.saveCustomVoice(voice)
            let target = passages[2]
            let offset = (target.text as NSString).range(of: "Selected").location
            listening.play(reader, passageID: target.id, sourceOffset: offset)
            for _ in 0..<100 where listening.spokenClip == nil && listening.error == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertNil(listening.error)
            XCTAssertEqual(listening.localVoice, .custom(voice))
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
            XCTAssertEqual(listening.preview, "Selected sentence.")
            XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)
            XCTAssertEqual(fixture.requests.withLock { $0.count }, 0)
            listening.pause()
            XCTAssertEqual(listening.phase, .paused)
            listening.resume()
            XCTAssertEqual(listening.phase, .playing)
        }
    }

    private func withRollingAudio(acrossChapters: Bool = false, holdNext: Bool = false, advertiseModels: Bool = false,
        bundledClassic: Bool = false, extraPassages: Int = 0,
        check: (DesktopListening, ReaderSession, [Passage], DesktopBookAudioFixture) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent(bundledClassic ? "leafhour-classic-alice.md" : "rolling.txt")
        let firstPassage = bundledClassic ? "Earlier sentence. Selected sentence." : "The ferry waited."
        let paragraphs = [firstPassage, "The boat crossed.", "Earlier sentence. Selected sentence."]
            + (0..<extraPassages).map { "The ferry continued on leg \($0 + 1)." }
        try Data(paragraphs.joined(separator: "\n\n").utf8).write(to: file)
        let library = try OfflineLibrary(root: directory.appendingPathComponent("books"), scope: .device)
        var book = try await library.importFile(file)
        var first = try XCTUnwrap(book.chapters.first)
        let passages = first.passages
        XCTAssertEqual(passages.count, paragraphs.count)
        if acrossChapters {
            var second = first
            first.passages = Array(passages.prefix(1))
            second.id = "second-chapter"
            second.passages = Array(passages.dropFirst())
            book.chapters = [first, second]
        }
        let resources: Bundle
        if bundledClassic {
            resources = try classicResources(directory, book: book)
        } else {
            book.cloud = CloudBookIdentity(ownerID: DesktopBookAudioProtocol.owner, bookID: "fixture-book",
                                           contentVersion: "edition-2", sourceFormat: "txt")
            resources = .main
        }
        let fixture = DesktopBookAudioFixture(denyPermission: false,
            audioPassages: Dictionary(uniqueKeysWithValues: passages.map {
                bundledClassic ? ("catalog-" + $0.id, $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) : ($0.id, $0.text)
            }),
            nextID: passages[1].id, holdNext: holdNext, advertiseModels: advertiseModels)
        DesktopBookAudioProtocol.fixture.withLock { $0 = fixture }
        defer { DesktopBookAudioProtocol.fixture.withLock { $0 = nil } }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopBookAudioProtocol.self]
        let client = CloudLibraryClient(
            baseURL: URL(string: "https://desktop-book-audio.invalid")!, credential: CloudCredential(
                account: CloudAccount(id: DesktopBookAudioProtocol.owner, email: nil), token: "fixture"),
            configuration: configuration, naturalNarrationJournalDirectory: directory.appendingPathComponent("journal"))
        let reader = ReaderSession(book: book, state: ReaderState(), original: file, directory: directory, library: library)
        let listening = DesktopListening(cloud: client, resources: resources)
        defer { listening.stop() }
        try await check(listening, reader, passages, fixture)
    }

    private func classicResources(_ directory: URL, book: LocalBook) throws -> Bundle {
        let bundle = directory.appendingPathComponent("Classic.bundle", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "org.leafhour.classic-fixture",
            "CFBundlePackageType": "BNDL"
        ], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        let chapters = book.chapters.map { chapter in
            ["id": "catalog-" + chapter.id, "title": chapter.title, "passages": chapter.passages.map { passage in
                let text = passage.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let digest = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                return ["id": "catalog-" + passage.id, "digest": digest]
            }] as [String: Any]
        }
        let index = try JSONSerialization.data(withJSONObject: [
            "localSourceVersion": book.sourceVersion, "bookID": "fixture-book",
            "contentVersion": "edition-2", "sourceFormat": "txt", "chapters": chapters
        ])
        try index.write(to: resources.appendingPathComponent("leafhour-classic-alice.audio.json"))
        return try XCTUnwrap(Bundle(url: bundle))
    }

    private func runSeedPauseTest(useTranslation: Bool, explicitOriginal: Bool = false,
                                  permissionRequired: Bool = false, switchToMacWhilePaused: Bool = false) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let raw = "前面 **山路** 继续通往安静的山谷。"
        let original = directory.appendingPathComponent("fixture.md")
        try Data(raw.utf8).write(to: original)
        let library = try OfflineLibrary(root: directory.appendingPathComponent("books"), scope: .device)
        var book = try await library.importFile(original)
        let chapter = try XCTUnwrap(book.chapters.first)
        let passage = try XCTUnwrap(chapter.passages.first)
        let translated = "The mountain road continues."
        let speaksTranslation = useTranslation && !explicitOriginal
        let checkpointText = speaksTranslation ? translated : passage.text
        let offset = (checkpointText as NSString).range(of: speaksTranslation ? "continues" : "继续").location
        let layer = speaksTranslation ? "interpretive" : "original"
        XCTAssertNotEqual(offset, NSNotFound)
        book.cloud = CloudBookIdentity(ownerID: DesktopBookAudioProtocol.owner, bookID: "fixture-book",
                                       contentVersion: "edition-2", sourceFormat: "md")
        var state = ReaderState()
        if useTranslation {
            state.preferences.viewMode = .translation
            state.preferences.translationVariant = .interpretive
            state.translationSettings = BookTranslationSettings(targetLanguage: .en)
        }
        state.listeningPosition = ReaderListeningPosition(
            sourceVersion: book.sourceVersion, chapterID: chapter.id, passageID: passage.id, layer: layer,
            utf16Offset: explicitOriginal ? 0 : offset,
            textFingerprint: ReaderBookmarkPresentation.fingerprint(checkpointText), viewport: nil)
        let reader = ReaderSession(book: book, state: state, original: original, directory: directory, library: library)
        if useTranslation {
            reader.updateTranslations([passage.id: ReadingTranslation(original: passage.text, interpretive: translated, targetLanguage: .en)])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopBookAudioProtocol.self]
        let client = CloudLibraryClient(
            baseURL: URL(string: "https://desktop-book-audio.invalid")!, credential: CloudCredential(
                account: CloudAccount(id: DesktopBookAudioProtocol.owner, email: nil), token: "fixture"),
            configuration: configuration, naturalNarrationJournalDirectory: directory.appendingPathComponent("journal"))

        let fixture = DesktopBookAudioFixture(denyPermission: permissionRequired)
        DesktopBookAudioProtocol.fixture.withLock { $0 = fixture }
        defer { DesktopBookAudioProtocol.fixture.withLock { $0 = nil } }
        let listening = DesktopListening(cloud: client)
        defer { listening.stop() }
        if explicitOriginal { listening.play(reader, passageID: passage.id, sourceOffset: offset) }
        else { listening.play(reader) }
        await fulfillment(of: [fixture.prepared], timeout: 5)
        let input = try XCTUnwrap(fixture.receipt.withLock { $0 })
        let requestID = try XCTUnwrap(input["idempotencyKey"].string)
        let expectedStart = speaksTranslation ? offset : ("前面 山路 " as NSString).length
        XCTAssertEqual(input["from"]["start"].number, Double(expectedStart))
        XCTAssertEqual(input["from"]["passageId"].string, passage.id)
        XCTAssertEqual(input["throughPassageId"].string, passage.id)
        XCTAssertEqual(input["chapterId"].string, chapter.id)
        XCTAssertEqual(input["contentVersion"].string, "edition-2")
        XCTAssertEqual(input["variant"].string, layer)
        XCTAssertEqual(input["targetLanguage"].string, speaksTranslation ? "en" : nil)
        if permissionRequired {
            for _ in 0..<50 where listening.sentence == nil && listening.error == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(listening.phase, .playing)
            XCTAssertNil(listening.onlineVoice)
            XCTAssertFalse(listening.preparingOnline)
            XCTAssertNil(listening.error)
            XCTAssertTrue(listening.needsSpeechPermission)
            XCTAssertEqual(listening.speechPrivacyURL?.path, "/library")
            XCTAssertEqual(listening.sentence?.text, "继续通往安静的山谷。")
            XCTAssertEqual(listening.anchor?.characterOffset, SourceTextOffsets(passage.text).scalarOffset(forUTF16Offset: offset))
            XCTAssertEqual(reader.state.listeningPosition?.layer, "original")
            return
        }
        if speaksTranslation { XCTAssertEqual(listening.preview, translated) }
        if explicitOriginal { XCTAssertNil(listening.sentence, "Cloud preparation does not establish a spoken sentence") }
        XCTAssertEqual(listening.onlineVoice?.provider, NaturalNarrationVoice.volcengineProvider)
        XCTAssertTrue(listening.preparingOnline)
        listening.pause()
        await fulfillment(of: [fixture.cancelled], timeout: 5)
        XCTAssertEqual(fixture.cancelledID.withLock { $0 }, requestID)
        XCTAssertEqual(listening.phase, .paused)
        XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)
        XCTAssertEqual(reader.state.listeningPosition?.layer, layer)
        XCTAssertEqual(reader.state.listeningPosition?.textFingerprint, ReaderBookmarkPresentation.fingerprint(checkpointText))
        if switchToMacWhilePaused {
            listening.selectVoice(.mac(nil))
            XCTAssertEqual(listening.phase, .paused)
            XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)
            listening.resume()
            XCTAssertEqual(listening.phase, .playing)
            XCTAssertEqual(listening.preview, "continues.")
            XCTAssertEqual(listening.spokenClip?.variant, .interpretive)
            XCTAssertEqual(listening.spokenClip?.sourceRange.location, offset)
            XCTAssertEqual(reader.state.listeningPosition?.layer, layer)
        }
    }
}

private final class DesktopBookAudioFixture: @unchecked Sendable {
    let denyPermission: Bool
    let audioPassages: [String: String]
    let nextID: String?
    let holdNext: Bool
    let advertiseModels: Bool
    let prepared = XCTestExpectation(description: "Seed edition prepare")
    let nextPrepared = XCTestExpectation(description: "Next Seed audio prepared")
    let cancelled = XCTestExpectation(description: "Seed edition cancel")
    let receipt = OSAllocatedUnfairLock<CloudJSON?>(initialState: nil)
    let cancelledID = OSAllocatedUnfairLock<String?>(initialState: nil)
    let requests = OSAllocatedUnfairLock<[(String, String)]>(initialState: [])
    let offline = OSAllocatedUnfairLock(initialState: false)

    init(denyPermission: Bool, audioPassages: [String: String] = [:], nextID: String? = nil,
         holdNext: Bool = false, advertiseModels: Bool = false) {
        self.denyPermission = denyPermission
        self.audioPassages = audioPassages
        self.nextID = nextID
        self.holdNext = holdNext
        self.advertiseModels = advertiseModels
    }
}

private final class DesktopBookAudioProtocol: URLProtocol {
    static let owner = "4ed5e9c7-2692-432d-bb07-a24095b3e56e"
    static let fixture = OSAllocatedUnfairLock<DesktopBookAudioFixture?>(initialState: nil)
    private static let audio: Data = {
        let pcmBytes: UInt32 = 96_000
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8); append(UInt32(36) + pcmBytes)
        data.append(contentsOf: "WAVEfmt ".utf8); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(16_000)); append(UInt32(32_000)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: "data".utf8); append(pcmBytes)
        data.append(Data(count: Int(pcmBytes)))
        return data
    }()

    private static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "desktop-book-audio.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let fixture = Self.fixture.withLock({ $0 }),
              request.value(forHTTPHeaderField: "X-Reader-Owner") == Self.owner else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }
        if fixture.offline.withLock({ $0 }) {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if url.path == "/api/library/books/fixture-book/audio/capabilities", request.httpMethod == "GET" {
            let online = fixture.advertiseModels ? """
                "speechAvailable":true,"naturalVoices":[
                    {"id":"natural-qwen","label":"Qwen","provider":"qwen","model":"qwen3-tts-flash","languages":["en"]},
                    {"id":"natural-seed","label":"Seed","provider":"volcengine-seed-tts-3.0","model":"seed-tts-3.0","languages":["en"]},
                    {"id":"natural-minimax","label":"MiniMax","provider":"minimax","model":"speech-2.8-hd","languages":["fr"]}
                ]
                """ : #""speechAvailable":false"#
            respond("""
                {\(online),"bookAudio":{"available":true,"provider":"volcengine-seed-tts-3.0","model":"seed-tts-3.0"}}
                """)
        } else if fixture.advertiseModels, url.path.hasSuffix("/audio/prepare") || url.path.hasSuffix("/audio/sessions"),
                  let data = body(), let input = try? CloudJSON.decode(data) {
            respondWithOnlineSelection(input, fixture: fixture)
        } else if fixture.advertiseModels, url.path.hasSuffix("/audio/clips/fixture-clip") {
            send(Self.audio, status: 200, mime: "audio/wav")
        } else if url.path == "/api/library/books/fixture-book/audio/editions/prepare", request.httpMethod == "POST",
                  let data = body(), let input = try? CloudJSON.decode(data) {
            if let passage = input["from"]["passageId"].string, let text = fixture.audioPassages[passage],
               let chapter = input["chapterId"].string, let key = input["idempotencyKey"].string {
                let first = fixture.requests.withLock { requests in
                    let first = !requests.contains { $0.0 == passage }
                    requests.append((passage, key))
                    return first
                }
                if passage == fixture.nextID, first { fixture.nextPrepared.fulfill() }
                if passage == fixture.nextID, fixture.holdNext { return }
                let length = (text as NSString).length
                let offset = (text as NSString).range(of: "Selected").location
                var clip: [String: CloudJSON] = [
                    "id": .string(passage), "chapterId": .string(chapter), "passageId": .string(passage),
                    "start": .number(0), "end": .number(Double(length)), "text": .string(text),
                    "sourceHash": .string(Self.hash(Data(text.utf8))), "textRepresentation": .string("native-plain-v1"),
                    "bytes": .number(Double(Self.audio.count)), "sha256": .string(Self.hash(Self.audio)),
                    "mimeType": .string("audio/wav"), "status": .string("ready"), "durationSeconds": .number(3)
                ]
                if offset != NSNotFound {
                    clip["timings"] = .array([
                        .object(["start": .number(0), "end": .number(7), "startTime": .number(0), "endTime": .number(0.6)]),
                        .object(["start": .number(Double(offset)), "end": .number(Double(offset + 8)),
                                 "startTime": .number(1.2), "endTime": .number(1.8)])
                    ])
                }
                if let json = try? CloudJSON.encode([
                    "id": .string("fixture-job"), "editionId": .string("fixture-edition"),
                    "bookId": .string("fixture-book"), "contentVersion": .string("edition-2"),
                    "idempotencyKey": .string(key), "variant": .string("original"),
                    "model": .string("seed-tts-3.0"), "provider": .string(NaturalNarrationVoice.volcengineProvider),
                    "status": .string("ready"), "clips": .array([.object(clip)])
                ]) { respond(String(decoding: json, as: UTF8.self)) }
                return
            }
            fixture.receipt.withLock { $0 = input }
            fixture.prepared.fulfill()
            if fixture.denyPermission {
                respond(#"{"error":"Online voice permission required","code":"ai_consent_required","scope":"speech"}"#, status: 428)
            }
            // Pause must retire this request while its prepare response is pending.
        } else if url.path.contains("/editions/fixture-edition/clips/"), !fixture.audioPassages.isEmpty {
            send(Self.audio, status: 200, mime: "audio/wav")
        } else if url.path.hasPrefix("/api/library/books/fixture-book/audio/editions/requests/"),
                  url.lastPathComponent == "cancel", request.httpMethod == "POST" {
            let id = url.deletingLastPathComponent().lastPathComponent
            let first = fixture.cancelledID.withLock { previous in
                guard previous == nil else { return false }
                previous = id
                return true
            }
            respond(#"{"status":"cancelled","idempotencyKey":"\#(id)"}"#)
            if first { fixture.cancelled.fulfill() }
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }

    override func stopLoading() {}

    private func respondWithOnlineSelection(_ input: CloudJSON, fixture: DesktopBookAudioFixture) {
        guard let part = input["parts"].array.first, let passage = part["passageId"].string,
              let start = part["start"].number, let end = part["end"].number,
              let source = fixture.audioPassages[passage] as NSString? else { return }
        let text = source.substring(with: NSRange(location: Int(start), length: Int(end - start)))
        var clip: [String: CloudJSON] = [
            "id": .string("fixture-clip"), "passageId": .string(passage), "start": .number(start), "end": .number(end),
            "text": .string(text), "sourceHash": .string(Self.hash(Data((source as String).utf8)))
        ]
        var response: [String: CloudJSON] = [:]
        if let voice = input["voice"].string, let key = input["idempotencyKey"].string {
            fixture.receipt.withLock { $0 = input }
            clip["voice"] = .string(voice)
            clip["provider"] = .string("qwen")
            clip["model"] = .string("qwen3-tts-flash")
            clip["status"] = .string("ready")
            clip["mimeType"] = .string("audio/wav")
            clip["bytes"] = .number(Double(Self.audio.count))
            clip["sha256"] = .string(Self.hash(Self.audio))
            response = ["id": .string("fixture-session"), "bookId": .string("fixture-book"),
                        "contentVersion": .string("edition-2"), "status": .string("ready"), "idempotencyKey": .string(key)]
        }
        response["clips"] = .array([.object(clip)])
        if let data = try? CloudJSON.encode(response) { respond(String(decoding: data, as: UTF8.self)) }
    }

    private func respond(_ json: String, status: Int = 200) {
        send(Data(json.utf8), status: status, mime: "application/json")
    }

    private func send(_ data: Data, status: Int, mime: String) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                             headerFields: ["Content-Type": mime]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func body() -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { return data }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}

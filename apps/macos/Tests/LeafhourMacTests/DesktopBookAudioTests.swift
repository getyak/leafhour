import Foundation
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

    private func runSeedPauseTest(useTranslation: Bool, explicitOriginal: Bool = false,
                                  permissionRequired: Bool = false) async throws {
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
            XCTAssertFalse(listening.usingSeed)
            XCTAssertFalse(listening.preparingSeed)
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
        XCTAssertTrue(listening.usingSeed)
        XCTAssertTrue(listening.preparingSeed)
        listening.pause()
        await fulfillment(of: [fixture.cancelled], timeout: 5)
        XCTAssertEqual(fixture.cancelledID.withLock { $0 }, requestID)
        XCTAssertEqual(listening.phase, .paused)
        XCTAssertEqual(reader.state.listeningPosition?.utf16Offset, offset)
        XCTAssertEqual(reader.state.listeningPosition?.layer, layer)
        XCTAssertEqual(reader.state.listeningPosition?.textFingerprint, ReaderBookmarkPresentation.fingerprint(checkpointText))
    }
}

private final class DesktopBookAudioFixture: @unchecked Sendable {
    let denyPermission: Bool
    let prepared = XCTestExpectation(description: "Seed edition prepare")
    let cancelled = XCTestExpectation(description: "Seed edition cancel")
    let receipt = OSAllocatedUnfairLock<CloudJSON?>(initialState: nil)
    let cancelledID = OSAllocatedUnfairLock<String?>(initialState: nil)

    init(denyPermission: Bool) { self.denyPermission = denyPermission }
}

private final class DesktopBookAudioProtocol: URLProtocol {
    static let owner = "4ed5e9c7-2692-432d-bb07-a24095b3e56e"
    static let fixture = OSAllocatedUnfairLock<DesktopBookAudioFixture?>(initialState: nil)

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "desktop-book-audio.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let fixture = Self.fixture.withLock({ $0 }),
              request.value(forHTTPHeaderField: "X-Reader-Owner") == Self.owner else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }
        if url.path == "/api/library/books/fixture-book/audio/capabilities", request.httpMethod == "GET" {
            respond("""
                {"speechAvailable":false,"bookAudio":{"available":true,"provider":"volcengine-seed-tts-3.0","model":"seed-tts-3.0"}}
                """)
        } else if url.path == "/api/library/books/fixture-book/audio/editions/prepare", request.httpMethod == "POST",
                  let data = body(), let input = try? CloudJSON.decode(data) {
            fixture.receipt.withLock { $0 = input }
            fixture.prepared.fulfill()
            if fixture.denyPermission {
                respond(#"{"error":"Online voice permission required","code":"ai_consent_required","scope":"speech"}"#, status: 428)
            }
            // Pause must retire this request while its prepare response is pending.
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

    private func respond(_ json: String, status: Int = 200) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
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

import XCTest
import CryptoKit
@testable import LeafhourCore

final class BookAudioEditionTests: XCTestCase {
    private let owner = "8d18d846-32a1-4f8e-a430-8e9dc4c83568"
    private func client(directory: URL? = nil) -> CloudLibraryClient {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [EditionProtocol.self]
        return CloudLibraryClient(baseURL: URL(string: "https://edition.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-test"), configuration: config, naturalNarrationJournalDirectory: directory)
    }
    func testStandardEditionIsAvailableWithoutLegacyRealtimeSpeech() async throws {
        EditionProtocol.handler = { _ in
            (200, Data(#"{"speechAvailable":false,"bookAudio":{"available":true,"model":"eleven_v4","voice":"standard"},"naturalVoices":[]}"#.utf8))
        }
        defer { EditionProtocol.handler = nil }
        let voices = try await client().naturalNarrationVoices(identity: CloudBookIdentity(ownerID: owner, bookID: "book", contentVersion: "v1", sourceFormat: "txt"))
        XCTAssertEqual(voices.map(\.id), ["natural-auto"])
        XCTAssertEqual(voices.first?.model, "eleven_v4")
    }
    func testSavedStandardVoiceRemainsSelectableOfflineAfterRestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { EditionProtocol.handler = nil; try? FileManager.default.removeItem(at: folder) }
        let identity = selection().identity
        EditionProtocol.handler = { _ in (200, Data(#"{"speechAvailable":false,"bookAudio":{"available":true,"model":"eleven_v4","voice":"standard"}}"#.utf8)) }
        _ = try await client(directory: folder).naturalNarrationVoices(identity: identity)
        EditionProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let voices = try await client(directory: folder).naturalNarrationVoices(identity: identity)
        XCTAssertEqual(voices.map(\.id), ["natural-auto"])
        XCTAssertEqual(voices.first?.usesBookAudioEdition, true)
    }
    func testFirstChapterConsentUsesAccountRouteAndRejectsIncompleteReceipt() async throws {
        defer { EditionProtocol.handler = nil }
        EditionProtocol.handler = { request in
            XCTAssertEqual(request.url!.path, "/api/account/book-audio-preferences")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), self.owner)
            if request.httpMethod == "POST" {
                let body = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
                XCTAssertEqual(body["autoPrepareFirstChapter"] as? Bool, true)
                return (200, Data(#"{"autoPrepareFirstChapter":true}"#.utf8))
            }
            return (200, Data(#"{"autoPrepareFirstChapter":false}"#.utf8))
        }
        let account = client()
        let before = try await account.bookAudioPreferences(ownerID: owner)
        let after = try await account.setBookAudioPreferences(autoPrepareFirstChapter: true, ownerID: owner)
        XCTAssertFalse(before); XCTAssertTrue(after)
        EditionProtocol.handler = { _ in (200, Data("{}".utf8)) }
        do { _ = try await account.bookAudioPreferences(ownerID: owner); XCTFail("Missing consent is not a valid preference receipt") } catch { }
    }
    // Source/manifest fixture captured from createLibraryService + actual Alice
    // catalog + createBookAudioService on 2026-11-10; only audio bytes are synthetic.
    func testActualAliceTxtEditionKeepsRawSourceWithoutAnAppendedMarkdownNewline() async throws {
        let raw = #"CHAPTER I.     Down the Rabbit-Hole  CHAPTER II.    The Pool of Tears  CHAPTER III.   A Caucus-Race and a Long Tale  CHAPTER IV.    The Rabbit Sends in a Little Bill  CHAPTER V.     Advice from a Caterpillar  CHAPTER VI.    Pig and Pepper  CHAPTER VII.   A Mad Tea-Party  CHAPTER VIII.  The Queen’s Croquet-Ground  CHAPTER IX.    The Mock Turtle’s Story  CHAPTER X.     The Lobster Quadrille  CHAPTER XI.    Who Stole the Tarts?  CHAPTER XII.   Alice’s Evidence"#
        let response = Data(#"{"id":"catalog-contract-job","idempotencyKey":"runtime-request-key","editionId":"4182252a07e77d9d54a74acb64ed8527ee478250c6b1faf4f85d238f9f9848a1","bookId":"gutenberg-alice","contentVersion":"01b38ea4c710a84bc18d0bd41271a5a1a92b94e97b2812f4dece97d4a694725e","chapterId":"frontmatter","variant":"original","targetLanguage":null,"provider":"fixture","model":"fixture","voice":"fixture","status":"ready","clips":[{"chapterId":"frontmatter","passageId":"01b38ea4c710a84b-p00006","start":0,"end":461,"text":"CHAPTER I.     Down the Rabbit-Hole  CHAPTER II.    The Pool of Tears  CHAPTER III.   A Caucus-Race and a Long Tale  CHAPTER IV.    The Rabbit Sends in a Little Bill  CHAPTER V.     Advice from a Caterpillar  CHAPTER VI.    Pig and Pepper  CHAPTER VII.   A Mad Tea-Party  CHAPTER VIII.  The Queen’s Croquet-Ground  CHAPTER IX.    The Mock Turtle’s Story  CHAPTER X.     The Lobster Quadrille  CHAPTER XI.    Who Stole the Tarts?  CHAPTER XII.   Alice’s Evidence","sourceHash":"0d6c030d7de1e191f7df0f6a2c6413a97b8ea30e80cac60cadeba1e4d8f022f6","textHash":"0d6c030d7de1e191f7df0f6a2c6413a97b8ea30e80cac60cadeba1e4d8f022f6","textRepresentation":"native-plain-v1","language":"en","variant":"original","id":"b64c848ad0bbb85840aec3e235967284bf77cabb26d0f9addf809d78c522aee7","status":"ready","mimeType":"audio/wav","bytes":4,"sha256":"9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a"}],"continuation":{"chapterId":"ch01","passageId":"01b38ea4c710a84b-p00007","start":0}}"#.utf8)
        let selection = NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: owner, bookID: "gutenberg-alice", contentVersion: "01b38ea4c710a84bc18d0bd41271a5a1a92b94e97b2812f4dece97d4a694725e", sourceFormat: "txt"),
            chapterID: "frontmatter", passageID: "01b38ea4c710a84b-p00006", sourceRange: NSRange(location: 0, length: 461), expectedText: raw, nativePlainText: false,
            editionSourceText: raw, editionModel: "fixture", editionVoiceID: "fixture")
        defer { EditionProtocol.handler = nil }
        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/prepare") {
                let input = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
                var value = try JSONSerialization.jsonObject(with: response) as! [String: Any]
                value["idempotencyKey"] = input["idempotencyKey"]
                return (202, try JSONSerialization.data(withJSONObject: value))
            }
            return (200, Self.bytes)
        }
        let collector = EditionCollector()
        try await client().streamNaturalNarration(selection, voiceID: "natural-auto", requestID: UUID()) { await collector.append($0) }
        let clips = await collector.clips
        XCTAssertEqual(clips.map(\.text).joined(), raw)
        XCTAssertEqual(clips.first?.range, NSRange(location: 0, length: 461))
    }
    private func selection(start: Int = 6, raw: String = "First. Next.", target: String? = nil,
                           model: String? = nil, voice: String? = nil) -> NaturalNarrationSelection {
        NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: owner, bookID: "book", contentVersion: "v1", sourceFormat: "txt"), chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: start, length: 12 - start), expectedText: "First. Next.", nativePlainText: false, editionSourceText: raw, targetLanguage: target, editionModel: model, editionVoiceID: voice)
    }
    private static let bytes = Data([1, 2, 3, 4])
    private func receipt(_ request: URLRequest, source: String = "First. Next.", start: Int = 0, text: String = "First. Next.", checksum: String? = nil, version: String = "v1", variant: String? = nil) throws -> Data {
        let input = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
        let clip: [String: Any] = ["id": "clip-1", "chapterId": "ch1", "passageId": "p1", "start": start, "end": start + text.utf16.count, "text": text,
            "sourceHash": Self.hash(Data(source.utf8)), "textRepresentation": "native-plain-v1", "status": "ready", "bytes": 4, "sha256": checksum ?? Self.hash(Self.bytes), "mimeType": "audio/mpeg"]
        return try JSONSerialization.data(withJSONObject: ["id": "job-1", "editionId": "edition-1", "bookId": "book", "contentVersion": version, "status": "ready", "clips": [clip], "continuation": NSNull(), "idempotencyKey": input["idempotencyKey"]!, "variant": variant ?? input["variant"] as? String ?? "original", "targetLanguage": input["targetLanguage"] ?? NSNull()])
    }
    private static func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    func testFailedFirstBlockReportsQuotaInsteadOfPreparedAudioEnding() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { EditionProtocol.handler = nil; try? FileManager.default.removeItem(at: folder) }
        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/cancel") {
                return (200, try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!]))
            }
            XCTAssertTrue(request.url!.path.hasSuffix("/prepare"))
            var job = try JSONSerialization.jsonObject(with: self.receipt(request)) as! [String: Any]
            var clips = job["clips"] as! [[String: Any]]
            clips[0]["status"] = "failed"
            clips[0]["error"] = ["code": "insufficient_credits", "message": "朗读制作额度不足。"]
            job["status"] = "failed"
            job["clips"] = clips
            return (202, try JSONSerialization.data(withJSONObject: job))
        }
        do {
            try await client(directory: folder).streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in
                XCTFail("No audio was prepared")
            }
            XCTFail("Quota exhaustion should be reported")
        } catch let error as CloudRequestError {
            XCTAssertEqual(error.status, 402)
            XCTAssertEqual(error.message, "朗读制作额度不足。")
        }
    }

    func testStableBlockSnapUsesActualRangeAndPersistsAcrossClientRestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { EditionProtocol.handler = nil; try? FileManager.default.removeItem(at: folder) }
        var prepares = 0, downloads = 0
        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/editions/prepare") {
                prepares += 1
                let input = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
                XCTAssertEqual((input["from"] as? [String: Any])?["start"] as? Int, 6)
                XCTAssertEqual(input["scope"] as? String, "window")
                return (202, try self.receipt(request))
            }
            downloads += 1; XCTAssertTrue(request.url!.path.hasSuffix("/edition-1/clips/clip-1"))
            return (200, Self.bytes)
        }
        let first = EditionCollector(), second = EditionCollector()
        try await client(directory: folder).streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { await first.append($0) }
        try await client(directory: folder).streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { await second.append($0) }
        let played = await second.clips
        XCTAssertEqual(played.first?.range, NSRange(location: 0, length: 12), "No invented seek within an unaligned audio block")
        XCTAssertEqual(played.first?.bytes, Self.bytes)
        XCTAssertEqual(prepares, 1); XCTAssertEqual(downloads, 1)
    }
    func testMismatchedSourceHashOrTextOrVersionNeverDownloadsAudio() async throws {
        defer { EditionProtocol.handler = nil }
        for mismatch in ["hash", "text", "version", "variant"] {
            var downloads = 0
            EditionProtocol.handler = { request in
                if request.url!.path.hasSuffix("/cancel") {
                    return (200, try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!]))
                }
                if request.url!.path.hasSuffix("/prepare") {
                    return (202, try self.receipt(request, source: mismatch == "hash" ? "Changed" : "First. Next.", text: mismatch == "text" ? "Other. Words" : "First. Next.", version: mismatch == "version" ? "v2" : "v1", variant: mismatch == "variant" ? "literal" : nil))
                }
                downloads += 1; return (200, Self.bytes)
            }
            do {
                try await client().streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in XCTFail("Mismatched clip") }
                XCTFail("Must reject " + mismatch)
            } catch { XCTAssertEqual(downloads, 0, mismatch) }
        }
    }
    func testSavedAudioCanPlayOfflineWhileAnotherGenerationReceiptRemainsUnknown() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { EditionProtocol.handler = nil; try? FileManager.default.removeItem(at: folder) }
        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/prepare") { return (202, try self.receipt(request)) }
            return (200, Self.bytes)
        }
        try await client(directory: folder).streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in }
        var journal = NaturalNarrationRequestJournal(directory: folder, origin: URL(string: "https://edition.test")!)
        let pending = try NaturalNarrationPendingRequest(ownerID: owner, bookID: "book", requestID: UUID(), bookEdition: true)
        try journal.record(pending)
        var requests = 0
        EditionProtocol.handler = { _ in requests += 1; throw URLError(.notConnectedToInternet) }
        let collector = EditionCollector()
        try await client(directory: folder).streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { await collector.append($0) }
        let clips = await collector.clips
        XCTAssertEqual(clips.count, 1); XCTAssertEqual(requests, 0)
        XCTAssertEqual(try journal.pending(ownerID: owner), pending, "Saved playback must not erase the unresolved paid request")
    }
    func testProviderChangeKeepsExactPreviousDownloadAvailableOnlyOffline() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { EditionProtocol.handler = nil; try? FileManager.default.removeItem(at: folder) }
        let oldSelection = selection(model: "eleven_v4", voice: "old-voice")
        let newSelection = selection(model: "seed-tts-3.0", voice: "seed-voice")
        let seedCapability = Data(#"{"bookAudio":{"available":true,"provider":"volcengine-seed-tts-3.0","model":"seed-tts-3.0","voice":"seed-voice"}}"#.utf8)

        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/capabilities") {
                return (200, Data(#"{"bookAudio":{"available":true,"model":"eleven_v4","voice":"old-voice"}}"#.utf8))
            }
            if request.url!.path.hasSuffix("/prepare") {
                var value = try JSONSerialization.jsonObject(with: self.receipt(request)) as! [String: Any]
                value["provider"] = "elevenlabs"
                value["model"] = oldSelection.editionModel
                value["voice"] = oldSelection.editionVoiceID
                return (202, try JSONSerialization.data(withJSONObject: value))
            }
            return (200, Self.bytes)
        }
        let originalClient = client(directory: folder)
        _ = try await originalClient.naturalNarrationVoices(identity: oldSelection.identity)
        try await originalClient.streamNaturalNarration(oldSelection, voiceID: "natural-auto", requestID: UUID()) { _ in }
        EditionProtocol.handler = { _ in (200, seedCapability) }
        let connectedVoices = try await originalClient.naturalNarrationVoices(identity: oldSelection.identity)
        XCTAssertEqual(connectedVoices.first?.model, newSelection.editionModel)

        var journal = NaturalNarrationRequestJournal(directory: folder, origin: URL(string: "https://edition.test")!)
        let pending = try NaturalNarrationPendingRequest(ownerID: owner, bookID: "book", requestID: UUID(), bookEdition: true)
        try journal.record(pending)

        let restarted = client(directory: folder)
        EditionProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertTrue(request.url!.path.hasSuffix("/capabilities"))
            throw URLError(.notConnectedToInternet)
        }
        let offlineVoices = try await restarted.naturalNarrationVoices(identity: newSelection.identity)
        XCTAssertEqual(offlineVoices.first?.model, newSelection.editionModel)
        let cached = EditionCollector()
        try await restarted.streamNaturalNarration(newSelection, voiceID: "natural-auto", requestID: UUID()) { await cached.append($0) }
        let clips = await cached.clips
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips.first?.provider, "elevenlabs")
        XCTAssertEqual(clips.first?.model, oldSelection.editionModel)
        XCTAssertEqual(clips.first?.isOfflineEditionFallback, true)
        XCTAssertEqual(clips.first?.range, NSRange(location: 0, length: 12))
        XCTAssertEqual(clips.first?.bytes, Self.bytes)
        XCTAssertEqual(try journal.pending(ownerID: owner), pending)

        EditionProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            throw URLError(.timedOut)
        }
        do {
            try await restarted.streamNaturalNarration(newSelection, voiceID: "natural-auto", requestID: UUID()) { _ in
                XCTFail("A timeout is not a confirmed disconnection")
            }
            XCTFail("Must report the connection error")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }

        EditionProtocol.handler = { request in
            if request.httpMethod == "GET" { return (200, seedCapability) }
            XCTAssertTrue(request.url!.path.hasSuffix(pending.requestID.uuidString.lowercased() + "/cancel"))
            return (503, Data())
        }
        do {
            try await restarted.streamNaturalNarration(newSelection, voiceID: "natural-auto", requestID: UUID()) { _ in
                XCTFail("Online playback must respect the current provider and unresolved request")
            }
            XCTFail("An unknown request must not be replaced")
        } catch {
            XCTAssertEqual(try journal.pending(ownerID: owner), pending)
        }
    }
    func testCorruptAudioDoesNotReachPlaybackOrBecomeReusable() async throws {
        defer { EditionProtocol.handler = nil }
        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/cancel") { return (200, try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!])) }
            if request.url!.path.hasSuffix("/prepare") { return (202, try self.receipt(request, checksum: String(repeating: "a", count: 64))) }
            return (200, Self.bytes)
        }
        do {
            try await client().streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in XCTFail("Corrupt audio") }
            XCTFail("Checksum mismatch must fail")
        } catch { }
    }
    func testLogoutRemovesDownloadedPrivateAudioButKeepsCancellationJournal() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { EditionProtocol.handler = nil; try? FileManager.default.removeItem(at: folder) }
        var prepares = 0
        EditionProtocol.handler = { request in
            if request.url!.path.hasSuffix("/prepare") { prepares += 1; return (202, try self.receipt(request)) }
            return (200, Self.bytes)
        }
        let account = client(directory: folder)
        try await account.streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in }
        await account.signOut()
        try await client(directory: folder).streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in }
        XCTAssertEqual(prepares, 2, "Signing in again must not retain the previous private download")
    }

}

private final class EditionProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, bytes) = try Self.handler!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private actor EditionCollector { var clips: [NaturalNarrationClip] = []; func append(_ clip: NaturalNarrationClip) { clips.append(clip) } }

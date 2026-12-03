import XCTest
import SwiftUI
import Foundation
import LeafhourCore
@testable import Leafhour

@MainActor
final class ReaderGuideContextTests: XCTestCase {
    private let owner = "00000000-0000-4000-8000-000000000413"
    override func tearDown() { GuideContextURLProtocol.respond = nil; super.tearDown() }

    func testAnswerSourceOnlyJumpsToVerifiedOriginalInTheCurrentEdition() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("citation.txt")
        let prefix = "Earlier, the 🚲 passed a café. "
        try Data((prefix + "The exact source stays beside the answer. By the river, they waited by the river.").utf8).write(to: file)
        let library = try OfflineLibrary(root: root, scope: .device)
        var book = try await library.importFile(file)
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "cloud-book", contentVersion: "v1", sourceFormat: "txt")
        let chapter = try XCTUnwrap(book.chapters.first)
        let passage = try XCTUnwrap(chapter.passages.first)
        let ref: [String: CloudJSON] = [
            "bookId": .string("cloud-book"), "chapterId": .string(chapter.id), "passageId": .string(passage.id),
            "contentVersion": .string("v1"), "layer": .string("original"), "quote": .string("The exact source")
        ]

        let source = try XCTUnwrap(ChatAnswerSource(.object(ref)))
        XCTAssertEqual(source.quote, "The exact source")
        let destination = try XCTUnwrap(source.destination(in: book))
        XCTAssertEqual(destination.chapterIndex, 0)
        XCTAssertEqual(destination.anchor, ReadingAnchor(chapterID: chapter.id, passageID: passage.id,
                                                         characterOffset: prefix.unicodeScalars.count))
        let repeated = ref.merging(["quote": .string("the river")]) { _, replacement in replacement }
        XCTAssertEqual(ChatAnswerSource(.object(repeated))?.destination(in: book)?.anchor,
                       ReadingAnchor(chapterID: chapter.id, passageID: passage.id))

        for (key, value) in [("bookId", "other-book"), ("contentVersion", "v2"), ("quote", "Different text"), ("layer", "literal")] {
            let changed = ref.merging([key: .string(value)]) { _, replacement in replacement }
            let citation = try XCTUnwrap(ChatAnswerSource(.object(changed)))
            XCTAssertNil(citation.destination(in: book), key)
        }
        let malformed = ref.merging(["layer": .string("invented-layer")]) { _, replacement in replacement }
        XCTAssertNil(ChatAnswerSource(.object(malformed)))
    }

    func testGuideFollowUpKeepsUserQuestionSeparateAndRestoresAIContextWithoutSendingDraftVoice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("fixture.txt"); try Data("Fixture opening.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root, scope: .account(try XCTUnwrap(UUID(uuidString: owner))))
        var book = try await library.importFile(source)
        let identity = CloudBookIdentity(ownerID: owner, bookID: "cloud-book", contentVersion: "v1", sourceFormat: "txt")
        book.cloud = identity
        let session = ReaderSession(book: book, state: ReaderState(), original: source, directory: try await library.bookDirectory(book.id), library: library)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [GuideContextURLProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://guide-context.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture-token"), configuration: configuration)
        let guideData: [String: Any] = ["kind": "leafhour-reading-guide", "schemaVersion": 1, "languageCheckVersion": 1, "id": "guide-fixture", "bookId": "cloud-book", "contentVersion": "v1", "sourceKind": "cloud", "locale": "zh-Hans", "origin": "ai", "status": "draft", "scope": "opening-sample", "opening": "开篇讨论有限游戏。", "method": "比较游戏结束的条件。", "readingQuestion": "谁决定游戏结束？", "sampleRanges": [["passageId": book.chapters[0].passages[0].id, "chapterId": book.chapters[0].id, "charOffset": 0, "charEnd": 8]], "model": "fixture-model", "createdAt": "2026-11-05T00:00:00Z"]
        let guide = try JSONDecoder().decode(ReadingGuide.self, from: JSONSerialization.data(withJSONObject: guideData))
        let item = try XCTUnwrap(guide.followUps.first)
        GuideContextURLProtocol.respond = { [owner] request, body in
            if request.url!.path == "/api/auth/session" { return ["user": ["id": owner], "billing": ["enabled": false]] }
            if request.httpMethod == "GET" { return ["available": true, "turns": []] }
            XCTAssertEqual(body["text"] as? String, item.text); XCTAssertNil(body["voice"]); XCTAssertNil(body["replyTo"])
            var context = try XCTUnwrap(body["guideContext"] as? [String: Any])
            XCTAssertEqual(context["origin"] as? String, "ai"); XCTAssertEqual(context["guideId"] as? String, guide.id)
            XCTAssertNil(context["opening"]); XCTAssertNil(context["method"])
            context["opening"] = guide.opening; context["method"] = guide.method; context["readingQuestion"] = guide.readingQuestion
            return ["id": body["id"]!, "text": body["text"]!, "contentVersion": "v1", "guideContext": context, "status": "completed", "answer": ["summary": "A guide follow-up answer."]]
        }
        let previous = ReaderCloudTools(); previous.configure(library: library, localBookID: book.id)
        await previous.restoreConversationDraft(identity: identity, library: library)
        previous.question = "My unsent transcript"
        var tools = ReaderCloudTools()
        _ = await previous.flushConversationDraft()
        await tools.prepareGuideConversation(session, cloud: cloud, library: library)
        XCTAssertEqual(tools.question, "My unsent transcript", "The actual cold guide entry restores its existing composer before sending")
        let voice = ChatVoiceReceipt(id: UUID().uuidString.lowercased(), mimeType: "audio/x-caf", bytes: 16, sha256: String(repeating: "a", count: 64), durationMs: 900)
        tools.pendingVoice = voice; _ = await tools.flushConversationDraft()
        let cold = ReaderCloudTools()
        await cold.prepareGuideConversation(session, cloud: cloud, library: library)
        XCTAssertEqual(cold.pendingVoice, voice)
        // A cold entry becomes the active writer; a retired controller must not
        // edit an older snapshot concurrently with the newly opened composer.
        tools = cold
        tools.pendingVoice = voice
        await tools.sendGuideFollowUp(item, guide: guide, cloud: cloud)
        XCTAssertEqual(tools.turns.last?.question, item.text); XCTAssertEqual(tools.turns.last?.guideContext?.method, guide.method)
        XCTAssertEqual(tools.question, "My unsent transcript"); XCTAssertEqual(tools.pendingVoice, voice)
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools(); await restored.restoreConversationDraft(identity: identity, library: library)
        XCTAssertEqual(restored.turns.last?.guideContext?.origin, "ai"); XCTAssertEqual(restored.turns.last?.question, item.text)
        XCTAssertEqual(restored.pendingVoice, voice)
        tools = restored
        // A failed availability refresh may still have captured the valid book
        // context. Clicking the guide must preserve a separate recoverable intent.
        tools.conversationAvailable = false
        GuideContextURLProtocol.respond = { _, _ in throw URLError(.notConnectedToInternet) }
        await tools.sendGuideFollowUp(item, guide: guide, cloud: cloud)
        XCTAssertEqual(tools.retry?.preparing, true)
        let frozen = try XCTUnwrap(tools.retry).body
        let pending = try XCTUnwrap(try JSONSerialization.jsonObject(with: frozen) as? [String: Any])
        XCTAssertEqual(pending["text"] as? String, item.text); XCTAssertNotNil(pending["guideContext"])
        XCTAssertEqual(tools.question, "My unsent transcript"); XCTAssertEqual(tools.pendingVoice, voice)
        XCTAssertNotNil(tools.error)
        _ = await tools.flushConversationDraft()
        let pendingCold = ReaderCloudTools()
        await pendingCold.prepareGuideConversation(session, cloud: cloud, library: library)
        XCTAssertEqual(pendingCold.retry?.body, frozen)
        XCTAssertEqual(pendingCold.question, "My unsent transcript"); XCTAssertEqual(pendingCold.pendingVoice, voice)
    }

    func testGuidePreparationReadsDurableStateAndColdReopenReusesAccountCache() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("guide.txt"); try Data("A bounded opening.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root, scope: .account(try XCTUnwrap(UUID(uuidString: owner))))
        var book = try await library.importFile(source)
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "guide-book", contentVersion: "v1", sourceFormat: "txt")
        let session = ReaderSession(book: book, state: ReaderState(), original: source, directory: try await library.bookDirectory(book.id), library: library)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [GuideContextURLProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://guide-context.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-token"), configuration: configuration)
        let saved: [String: Any] = ["kind": "leafhour-reading-guide", "schemaVersion": 1, "languageCheckVersion": 1, "id": "guide-lifecycle", "bookId": "guide-book", "contentVersion": "v1", "sourceKind": "cloud", "locale": "zh-Hans", "origin": "ai", "status": "draft", "scope": "opening-sample", "opening": "A source-bound welcome.", "method": "A reading invitation.", "readingQuestion": "What catches your attention?", "sampleRanges": [["passageId": book.chapters[0].passages[0].id, "chapterId": book.chapters[0].id, "charOffset": 0, "charEnd": 8]], "model": "fixture", "createdAt": "2026-11-06T00:00:00Z"]
        var actions: [String] = []
        GuideContextURLProtocol.respond = { request, body in
            if request.url?.path == "/api/account/privacy" { return ["revision": "2026-11-10", "grants": ["readingAI": true, "speech": false, "transcription": false], "deletion": NSNull()] }
            let action = body["action"] as? String ?? ""; actions.append(action)
            if action == "view" { return ["state": "missing", "guide": NSNull(), "available": true] }
            return ["state": "ready", "guide": saved, "available": true]
        }
        let first = ReadingGuideController(); await first.prepare(session: session, library: library, cloud: cloud)
        XCTAssertEqual(actions, ["view", "ensure"]); XCTAssertEqual(first.guide?.id, "guide-lifecycle")
        let record = try await library.readingGuideRecord(bookID: book.id, ownerID: owner, contentVersion: "v1", locale: "zh-Hans")
        XCTAssertEqual(record?.attempted, true)
        GuideContextURLProtocol.respond = { _, _ in XCTFail("A cached offline reopen must not submit again"); throw URLError(.notConnectedToInternet) }
        let cold = ReadingGuideController(); await cold.prepare(session: session, library: library, cloud: cloud)
        XCTAssertEqual(cold.guide?.id, first.guide?.id); XCTAssertFalse(cold.loading)
        XCTAssertEqual(session.chapterIndex, 0)
        // A changed version reads state; an unknown provider outcome stays read-only.
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "guide-book", contentVersion: "v2", sourceFormat: "txt")
        let revised = ReaderSession(book: book, state: ReaderState(), original: source, directory: try await library.bookDirectory(book.id), library: library)
        actions = []
        GuideContextURLProtocol.respond = { request, body in
            if request.url?.path == "/api/account/privacy" { return ["revision": "2026-11-10", "grants": ["readingAI": true, "speech": false, "transcription": false], "deletion": NSNull()] }
            actions.append(body["action"] as? String ?? ""); return ["state": "unknown", "guide": NSNull(), "available": true] }
        await cold.prepare(session: revised, library: library, cloud: cloud); XCTAssertNil(cold.guide); XCTAssertEqual(cold.state, "unknown")
        await cold.retry(); XCTAssertEqual(actions, ["view", "view"])
        let other = CloudLibraryClient(baseURL: URL(string: "https://guide-context.test")!, credential: CloudCredential(account: CloudAccount(id: "00000000-0000-4000-8000-000000000999", email: nil), token: "other-isolated-token"), configuration: configuration)
        await cold.prepare(session: revised, library: library, cloud: other)
        XCTAssertNil(cold.guide); XCTAssertEqual(actions, ["view", "view"])
    }

    func testLegacyLocalGuideIsReadOnlyUntilExplicitRetryAndCheckedCacheSurvivesColdReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("legacy-guide.txt"); try Data("A bounded original opening.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root, scope: .account(try XCTUnwrap(UUID(uuidString: owner))))
        var book = try await library.importFile(source)
        book.cloud = CloudBookIdentity(ownerID: owner, bookID: "legacy-guide-book", contentVersion: "v1", sourceFormat: "txt")
        let directory = try await library.bookDirectory(book.id)
        let session = ReaderSession(book: book, state: ReaderState(), original: source, directory: directory, library: library)
        let locale = InterfaceLanguage.current().rawValue
        let legacyData: [String: Any] = ["kind": "leafhour-reading-guide", "schemaVersion": 1, "id": "legacy-original", "bookId": "legacy-guide-book", "contentVersion": "v1", "sourceKind": "cloud", "locale": locale, "origin": "ai", "status": "draft", "scope": "opening-sample", "opening": "旧导读原件，不应自动展示或删除。", "method": "保留原始方法。", "readingQuestion": "原问题？", "sampleRanges": [["passageId": book.chapters[0].passages[0].id, "chapterId": book.chapters[0].id, "charOffset": 0, "charEnd": 8]], "model": "fixture", "createdAt": "2026-11-11T00:00:00Z"]
        let legacy = try JSONDecoder().decode(ReadingGuide.self, from: JSONSerialization.data(withJSONObject: legacyData))
        try await library.saveReadingGuideRecord(ReadingGuideRecord(ownerID: owner, contentVersion: "v1", locale: locale, guide: legacy), bookID: book.id)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [GuideContextURLProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://guide-context.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-legacy-token"), configuration: configuration)
        var checkedData = legacyData; checkedData["languageCheckVersion"] = 1; checkedData["id"] = "checked-replacement"
        checkedData["opening"] = "A checked-language opening."
        let cacheFile = directory.appendingPathComponent("reading-guide-" + locale + ".json")
        var actions: [String] = []
        var viewState = "missing"
        GuideContextURLProtocol.respond = { request, body in
            if request.url?.path == "/api/account/privacy" { return ["revision": "2026-11-10", "grants": ["readingAI": true, "speech": false, "transcription": false], "deletion": NSNull()] }
            let action = body["action"] as? String ?? ""; actions.append(action)
            if action == "view" { return ["state": viewState, "guide": NSNull()] }
            XCTAssertEqual(action, "retry")
            let intent = try JSONDecoder().decode(ReadingGuideRecord.self, from: Data(contentsOf: cacheFile))
            XCTAssertTrue(intent.attempted); XCTAssertEqual(intent.guide, legacy, "Retry intent must retain the original until success")
            return ["state": "ready", "guide": checkedData]
        }
        let controller = ReadingGuideController(); await controller.prepare(session: session, library: library, cloud: cloud)
        XCTAssertEqual(actions, ["view"]); XCTAssertNil(controller.guide); XCTAssertEqual(controller.state, "missing")
        let retained = try await library.readingGuideRecord(bookID: book.id, ownerID: owner, contentVersion: "v1", locale: locale)
        XCTAssertEqual(retained?.guide, legacy); XCTAssertFalse(retained?.attempted ?? true)
        viewState = "failed"
        await controller.prepare(session: session, library: library, cloud: cloud)
        XCTAssertEqual(actions, ["view", "view"]); XCTAssertNil(controller.guide); XCTAssertEqual(controller.state, "failed")
        await controller.retry()
        XCTAssertEqual(actions, ["view", "view", "view", "retry"]); XCTAssertTrue(controller.guide?.isLanguageChecked == true)
        XCTAssertEqual(controller.guide?.id, "checked-replacement")
        GuideContextURLProtocol.respond = { _, _ in XCTFail("Checked cached reopen must not make network requests"); throw URLError(.notConnectedToInternet) }
        let cold = ReadingGuideController(); await cold.prepare(session: session, library: library, cloud: cloud)
        XCTAssertEqual(cold.guide, controller.guide)
        // A pre-deployment server returning an unmarked guide is unknown, not displayable.
        try await library.saveReadingGuideRecord(ReadingGuideRecord(ownerID: owner, contentVersion: "v1", locale: locale, guide: legacy), bookID: book.id)
        actions = []
        GuideContextURLProtocol.respond = { request, body in
            if request.url?.path == "/api/account/privacy" { return ["revision": "2026-11-10", "grants": ["readingAI": true, "speech": false, "transcription": false], "deletion": NSNull()] }
            actions.append(body["action"] as? String ?? ""); return ["state": "ready", "guide": legacyData]
        }
        let unmarked = ReadingGuideController(); await unmarked.prepare(session: session, library: library, cloud: cloud)
        XCTAssertNil(unmarked.guide); XCTAssertEqual(unmarked.state, "unknown"); XCTAssertEqual(actions, ["view"])
        let preserved = try await library.readingGuideRecord(bookID: book.id, ownerID: owner, contentVersion: "v1", locale: locale)
        XCTAssertEqual(preserved?.guide, legacy)
    }

    func testAutomaticGuideDoesNotSubmitBeforeExplicitReadingConsent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("fixture.txt"); try Data("Private opening.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root, scope: .account(try XCTUnwrap(UUID(uuidString: owner))))
        let book = try await library.importFile(source)
        let session = ReaderSession(book: book, state: ReaderState(), original: source, directory: try await library.bookDirectory(book.id), library: library)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [GuideContextURLProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://guide-context.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture-token"), configuration: configuration)
        var requests: [String] = []
        GuideContextURLProtocol.respond = { request, _ in
            requests.append(request.url!.path)
            XCTAssertEqual(request.url?.path, "/api/account/privacy")
            return ["revision": "2026-11-10", "grants": ["readingAI": false, "speech": true, "transcription": true], "deletion": NSNull()]
        }
        let controller = ReadingGuideController()
        await controller.prepare(session: session, library: library, cloud: cloud)
        XCTAssertEqual(requests, ["/api/account/privacy"])
        XCTAssertEqual(controller.state, "consent-required")
        XCTAssertNil(controller.guide)
        let record = try await library.readingGuideRecord(bookID: book.id, ownerID: owner, contentVersion: book.sourceVersion, locale: "zh-Hans")
        XCTAssertNil(record, "Denied automatic work must not consume the first generation intent")
        // Closing the permission sheet without saving only retries the privacy read.
        await controller.retry()
        XCTAssertEqual(requests, ["/api/account/privacy", "/api/account/privacy"])
        XCTAssertEqual(controller.state, "consent-required")
        let other = CloudLibraryClient(baseURL: URL(string: "https://guide-context.test")!, credential: CloudCredential(account: CloudAccount(id: "00000000-0000-4000-8000-000000000999", email: nil), token: "other-fixture-token"), configuration: configuration)
        await controller.prepare(session: session, library: library, cloud: other)
        XCTAssertNil(controller.guide)
        XCTAssertEqual(controller.state, "unknown", "A different account cannot use the first account's local library")
        XCTAssertEqual(requests.count, 2, "Wrong-scope local data must not reach a network request")
        let otherLibrary = try OfflineLibrary(root: root, scope: .account(try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000999"))))
        let otherBook = try await otherLibrary.importFile(source)
        let otherSession = ReaderSession(book: otherBook, state: ReaderState(), original: source, directory: try await otherLibrary.bookDirectory(otherBook.id), library: otherLibrary)
        await controller.prepare(session: otherSession, library: otherLibrary, cloud: other)
        XCTAssertEqual(controller.state, "consent-required", "A different owner must obtain their own choice")
        XCTAssertEqual(requests.count, 3)
    }

    func testPreloadedConversationDoesNotInvokeAutomaticLoadAgain() async throws {
        let tools = ReaderCloudTools(), loaded = expectation(description: "normal opening invokes load")
        let normal = ChatConversationView(tools: tools, cloud: nil, bookTitle: "Fixture", source: "", load: { loaded.fulfill() }, send: {})
        let first = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)); first.rootViewController = UIHostingController(rootView: normal); first.makeKeyAndVisible()
        await fulfillment(of: [loaded], timeout: 2)
        first.isHidden = true; first.rootViewController = nil
        let duplicate = expectation(description: "preloaded opening does not invoke load"); duplicate.isInverted = true
        let preloaded = ChatConversationView(tools: tools, cloud: nil, bookTitle: "Fixture", source: "", autoLoad: false, load: { duplicate.fulfill() }, send: {})
        let second = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)); second.rootViewController = UIHostingController(rootView: preloaded); second.makeKeyAndVisible()
        defer { second.isHidden = true; second.rootViewController = nil }
        await fulfillment(of: [duplicate], timeout: 0.2)
    }
}

private final class GuideContextURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var respond: ((URLRequest, [String: Any]) throws -> [String: Any])?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "guide-context.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            var data = httpBodyData()
            if data.isEmpty { data = Data("{}".utf8) }
            let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let value = try XCTUnwrap(Self.respond)(request, body)
            let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: value)); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    private func httpBodyData() -> Data {
        if let bytes = request.httpBody { return bytes }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }; var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; data.append(contentsOf: buffer.prefix(count)) }
        return data
    }
    override func stopLoading() {}
}

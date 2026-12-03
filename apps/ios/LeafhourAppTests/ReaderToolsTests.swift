import XCTest
import Foundation
import UIKit
import SwiftUI
import Vision
import AVFoundation
import LeafhourCore
@testable import Leafhour

@MainActor
final class ReaderToolsTests: XCTestCase {
    private let owner = "00000000-0000-4000-8000-000000000312"
    private struct Fixture {
        let session: ReaderSession
        let library: OfflineLibrary
        let cloud: CloudLibraryClient
        let passage: Passage
    }
    private func fixture(source: String = "A 😀 café and a quiet page.", markdown: Bool = false, cloudBook: Bool = true, persistCloud: Bool = false) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(markdown ? "reader.md" : "reader.txt")
        try Data(source.utf8).write(to: file)
        let library = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: persistCloud ? .account(UUID(uuidString: owner)!) : .device)
        var book = try await library.importFile(file)
        if cloudBook { book.cloud = CloudBookIdentity(ownerID: owner, bookID: "cloud-book", contentVersion: "source-v1", sourceFormat: markdown ? "md" : "txt") }
        if persistCloud, let identity = book.cloud {
            let chapters = try JSONDecoder().decode([BookChapter].self, from: JSONSerialization.data(withJSONObject: [["id": "c1", "title": "One", "sourcePath": "1", "passages": [["id": "p1", "text": source, "heading": false]]]]))
            let content: [String: Any] = ["bookId": identity.bookID, "contentVersion": identity.contentVersion,
                "sections": chapters.map { chapter in ["chapterId": chapter.id, "paragraphs": chapter.passages.map { ["id": $0.id, "original": $0.text, "translations": [:]] }] }]
            book = try await library.importCloud(CloudReadingCopy(identity: identity, title: "Synthetic retry book", author: "", chapters: chapters, content: JSONSerialization.data(withJSONObject: content)))
        }
        var state = try await library.state(book.id)
        state.translationSettings = BookTranslationSettings(sourceLanguage: .en, targetLanguage: .zh)
        let directory = try await library.bookDirectory(book.id)
        let original = try await library.originalURL(book.id)
        let session = ReaderSession(book: book, state: state, original: original, directory: directory, library: library)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ReaderToolsURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-test-token")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://leafhour.test")!, credential: credential, configuration: configuration)
        return Fixture(session: session, library: library, cloud: cloud, passage: try XCTUnwrap(session.chapter.passages.first))
    }
    private nonisolated func metadata(enabled: Bool = true) -> [String: Any] {
        ["user": ["id": owner], "billing": ["enabled": enabled, "mode": "test", "unitsPerPoint": 1_000_000, "prices": ["translation": 1_000_000, "conversation": 4_000_000]]]
    }
    private nonisolated func quote(_ request: [String: Any], action: String = "translation") -> [String: Any] {
        let input = request["input"] as? [String: Any] ?? [:]
        return ["id": "quote-test", "ownerId": owner, "action": action, "mode": "test", "units": action == "translation" ? 1_000_000 : 4_000_000,
            "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)),
            "scope": ["bookId": "cloud-book", "requestId": input["id"] ?? "", "passageId": input["passageId"] ?? "", "contentVersion": "source-v1", "sourceLanguage": input["sourceLanguage"] ?? "en", "targetLanguage": input["targetLanguage"] ?? "zh"]]
    }
    override func tearDown() {
        ReaderToolsURLProtocol.install(nil)
        super.tearDown()
    }
    func testMessageReferenceAndLikesRestoreWithoutChangingTheQuestion() async throws {
        let fixture = try await fixture(cloudBook: false, persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.httpMethod == "GET" { return (200, ["available": true]) }
            let reference = body["replyTo"] as? [String: String]
            XCTAssertEqual(reference?["turnId"], "earlier")
            XCTAssertEqual(reference?["role"], "assistant")
            XCTAssertEqual(body["text"] as? String, "Why this phrase?")
            return (200, ["id": body["id"]!, "text": body["text"]!, "replyTo": reference!, "status": "completed", "answer": ["summary": "A follow-up"]])
        }
        ReaderToolsURLProtocol.install(probe)
        tools.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        tools.turns = [ReaderConversationTurn(id: "earlier", question: "An earlier question", answer: "An earlier answer", status: "completed")]
        tools.question = "Why this phrase?"
        tools.referenceMessage(tools.turns[0], role: "assistant")
        tools.toggleMessageLike(turnID: "earlier", role: "assistant")
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools()
        restored.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await restored.loadConversation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(restored.pendingMessageReference?.text, "An earlier answer")
        XCTAssertEqual(restored.question, "Why this phrase?")
        XCTAssertTrue(restored.isMessageLiked(turnID: "earlier", role: "assistant"))
        await restored.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(restored.pendingMessageReference)
        XCTAssertEqual(restored.turns.last?.replyTo?.text, "An earlier answer")
        XCTAssertEqual(restored.turns.last?.question, "Why this phrase?")
    }

    func testReactionsRestoreAndOnlySendWithAnExplicitQuestion() async throws {
        let fixture = try await fixture(cloudBook: false, persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        var sentReactions: [[String: String]]?
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.httpMethod == "GET" { return (200, ["available": true]) }
            sentReactions = body["reactions"] as? [[String: String]]
            return (200, ["id": body["id"]!, "text": body["text"]!, "status": "completed", "answer": ["summary": "Follow-up"]])
        }
        ReaderToolsURLProtocol.install(probe)
        tools.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        tools.turns = [ReaderConversationTurn(id: "earlier", question: "Question", answer: "Answer", status: "completed", contentVersion: fixture.session.book.sourceVersion)]
        tools.setMessageReaction(turnID: "earlier", role: "assistant", emoji: "💡")
        XCTAssertNil(sentReactions)
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools()
        restored.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await restored.loadConversation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(restored.messageReaction(turnID: "earlier", role: "assistant"), "💡")
        restored.setMessageReaction(turnID: "missing", role: "assistant", emoji: "❤️")
        XCTAssertNil(restored.messageReaction(turnID: "missing", role: "assistant"))
        restored.question = "Continue"
        await restored.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(sentReactions, [["turnId": "earlier", "role": "assistant", "emoji": "💡"]])
        XCTAssertEqual(restored.turns.last?.question, "Continue")
    }

    func testStaleAndUnknownVersionReactionsRemainVisibleButNeverBlockANewEditionMessage() {
        let tools = ReaderCloudTools()
        tools.turns = [ReaderConversationTurn(id: "old", question: "Old", answer: "Old answer", status: "completed", contentVersion: "v1"), ReaderConversationTurn(id: "new", question: "New", answer: "New answer", status: "completed", contentVersion: "v2"), ReaderConversationTurn(id: "legacy", question: "Legacy", answer: "Legacy answer", status: "completed")]
        for turn in tools.turns { tools.setMessageReaction(turnID: turn.id, role: "assistant", emoji: "💡") }
        XCTAssertEqual(tools.messageReactionTargets(contentVersion: "v2"), [["turnId": "new", "role": "assistant", "emoji": "💡"]])
        XCTAssertEqual(tools.messageReaction(turnID: "old", role: "assistant"), "💡")
        XCTAssertEqual(tools.messageReaction(turnID: "legacy", role: "assistant"), "💡")
    }

    func testLegacyLikedMessageCanBeUnmarkedAfterRestoration() async throws {
        let fixture = try await fixture(cloudBook: false, persistCloud: true)
        let identity = CloudBookIdentity(ownerID: owner, bookID: "legacy-chat", contentVersion: "v1", sourceFormat: "")
        let draft: [String: Any] = ["question": "", "likedMessages": ["earlier:assistant"], "turns": [["id": "earlier", "question": "Question", "answer": "Answer", "status": "completed"]]]
        try await fixture.library.saveConversationDraft(JSONSerialization.data(withJSONObject: draft), bookID: identity.bookID, ownerID: owner)
        let tools = ReaderCloudTools()
        await tools.restoreConversationDraft(identity: identity, library: fixture.library)
        XCTAssertTrue(tools.isMessageLiked(turnID: "earlier", role: "assistant"))
        tools.toggleMessageLike(turnID: "earlier", role: "assistant")
        XCTAssertNil(tools.messageReaction(turnID: "earlier", role: "assistant"))
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: identity, library: fixture.library)
        XCTAssertNil(restored.messageReaction(turnID: "earlier", role: "assistant"))
    }

    func testSharedMessagesRetainOrderAndExplicitRoleAttribution() {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        let turns = [ReaderConversationTurn(id: "one", question: "Q1", answer: "A1", status: "completed"), ReaderConversationTurn(id: "two", question: "Q2", answer: "Unfinished", status: "running")]
        let companion = ReaderConversationTurn(id: "companion", question: "", answer: "A companion thought", status: "completed")
        let long = ChatShareMessage(turnID: "long", role: "assistant", text: String(repeating: "字", count: 200))
        for (language, userLabel, assistantLabel) in [
            (InterfaceLanguage.chinese, "我", "松鼠 · AI"),
            (.english, "Me", "Squirrel · AI"),
            (.japanese, "自分", "リス・AI")
        ] {
            InterfaceLanguage.saveSelection(language.rawValue)
            let rows = ChatShareMessage.ordered(turns)
            XCTAssertEqual(rows.map(\.id), ["one:user", "one:assistant", "two:user"], language.rawValue)
            XCTAssertEqual(rows.map(\.attributedText), [userLabel + "\nQ1", assistantLabel + "\nA1", userLabel + "\nQ2"], language.rawValue)
            XCTAssertEqual(rows.map(\.text), ["Q1", "A1", "Q2"], "Roles must not change message content or include an unfinished AI answer")
            XCTAssertEqual(ChatShareMessage.ordered([companion]).map(\.role), ["assistant"])
            XCTAssertTrue(long.contextExcerpt(fromEnd: true).hasPrefix(assistantLabel + "\n…"), language.rawValue)
            XCTAssertTrue(long.contextExcerpt(fromEnd: false).hasSuffix("…"), language.rawValue)
        }
    }

    func testChatShareImageUsesReadableAssistantMarkdownWithoutChangingCopyOrTextExport() throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let markdown = "## 慢读 Reading\n\n**保留问题** and *stay curious*.\n\n- 第一项 first\n- 第二项 second\n\n```swift\nlet orchard = \"果园\"\nprint(orchard)\n```"
        let question = "请保留我输入的 **字面标记** 与 `code`"
        let reader = ChatShareMessage(turnID: "user", role: "user", text: question)
        let assistant = ChatShareMessage(turnID: "answer", role: "assistant", text: markdown)
        let before = "松鼠 · AI\n## 前文 Context\n\n**先前观点**"
        let after = "我\n不要改我的 **标记**"
        let selection = ChatShareSelection(title: "阅读对话", messages: [reader, assistant], before: before, after: after)
        let raw = selection.shareContent(includeContext: true)
        let image = selection.shareContent(includeContext: true, forImage: true)
        XCTAssertEqual(reader.text, question)
        XCTAssertEqual(assistant.text, markdown)
        XCTAssertEqual(selection.text, "我\n" + question + "\n\n松鼠 · AI\n" + markdown)
        XCTAssertEqual(raw.text, selection.text)
        XCTAssertEqual(raw.contextBefore, before)
        XCTAssertEqual(raw.contextAfter, after)
        XCTAssertTrue(raw.plainText.contains(markdown))
        XCTAssertTrue(image.text.contains("我\n" + question))
        XCTAssertTrue(image.text.contains("松鼠 · AI\n慢读 Reading"))
        XCTAssertTrue(image.text.contains("保留问题 and stay curious."))
        XCTAssertTrue(image.text.contains("• 第一项 first"))
        XCTAssertTrue(image.text.contains("• 第二项 second"))
        XCTAssertTrue(image.text.contains("let orchard = \"果园\"\nprint(orchard)"))
        XCTAssertFalse(image.text.contains("## 慢读"))
        XCTAssertFalse(image.text.contains("**保留问题**"))
        XCTAssertFalse(image.text.contains("```"))
        XCTAssertEqual(image.contextBefore, "松鼠 · AI\n" + MarkdownDocument(source: "## 前文 Context\n\n**先前观点**").text)
        XCTAssertEqual(image.contextAfter, after)
        let page = try XCTUnwrap(NativeShareCardRenderer.pages(image, format: .portrait).first)
        XCTAssertEqual(page.text, image.text)
    }

    func testDefinitiveReferenceRejectionRestoresTheQuoteButPreservesANewerDraftQuote() async throws {
        for failAtAuthentication in [true, false] {
            for selectNewerReference in [true, false] {
                let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
                let original = ReaderConversationTurn(id: "original", question: "Earlier", answer: "Earlier answer", status: "completed")
                let newer = ReaderConversationTurn(id: "newer", question: "Newer", answer: "Newer answer", status: "completed")
                tools.turns = [original, newer]; tools.question = "Follow up"
                tools.referenceMessage(original, role: "assistant")
                probe.respond = { [self] request, _ in
                    if request.url!.path == "/api/auth/session" {
                        if selectNewerReference { tools.referenceMessage(newer, role: "assistant") }
                        if failAtAuthentication { return (401, ["error": "Synthetic session rejection"]) }
                        return (200, metadata(enabled: false))
                    }
                    return (422, ["error": "Synthetic definitive rejection"])
                }
                ReaderToolsURLProtocol.install(probe)
                await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
                XCTAssertEqual(tools.question, "Follow up")
                XCTAssertEqual(tools.pendingMessageReference?.turnId, selectNewerReference ? "newer" : "original")
                XCTAssertNil(tools.retry)
            }
        }
    }

    func testPartialAssistantCannotBecomeAQuotedMessage() {
        let tools = ReaderCloudTools()
        let turn = ReaderConversationTurn(id: "partial", question: "Keep my words", answer: "Provisional", status: "running")
        tools.referenceMessage(turn, role: "assistant")
        XCTAssertNil(tools.pendingMessageReference)
        tools.referenceMessage(turn, role: "user")
        XCTAssertEqual(tools.pendingMessageReference?.text, "Keep my words")
        tools.referenceMessage(turn, role: "tool")
        XCTAssertEqual(tools.pendingMessageReference?.role, "user")
    }

    func testLocalStreamReadsPinnedContextAfterReopeningOnAnotherPage() async throws {
        let fixture = try await fixture(source: "First paragraph.\n\nSecond paragraph.", cloudBook: false, persistCloud: true)
        let probe = ReaderToolsProbe(), initial = ReaderCloudTools()
        let first = fixture.session.chapter.passages[0], second = fixture.session.chapter.passages[1]
        var sawLocalTool = false
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path == "/api/library/local-chat" { return (200, ["available": true]) }
            if request.url!.path.contains("/tools/") {
                let result = try XCTUnwrap(body["result"] as? [String: Any])
                let passages = try XCTUnwrap(result["passages"] as? [[String: Any]])
                XCTAssertEqual(passages.first?["passageId"] as? String, first.id, "The tool must read the frozen conversation context, not the later visible page")
                sawLocalTool = true
                return (200, ["accepted": true])
            }
            XCTFail("Unexpected route " + request.url!.path); return (500, [:])
        }
        probe.frames = { request in
            guard request.httpMethod == "POST", request.url!.path == "/api/library/local-chat" else { return nil }
            let input = probe.posts(to: "/api/library/local-chat").last!.json, id = input["id"] as! String
            return [
                .object(["type": .string("tool_request"), "id": .string(id), "callId": .string("call-one"), "name": .string("reader_get_context"), "args": .object([:]), "bookId": .string(fixture.session.book.id), "contentVersion": .string(fixture.session.book.sourceVersion)]),
                .object(["type": .string("progress"), "id": .string(id), "sequence": .number(1), "text": .string("A partial answer")]),
                .object(["type": .string("result"), "turn": .object(["id": .string(id), "text": .string("A pinned question"), "status": .string("completed"), "answer": .object(["summary": .string("A complete answer")])])])
            ]
        }
        ReaderToolsURLProtocol.install(probe)
        initial.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await initial.loadConversation(fixture.session, cloud: fixture.cloud)
        initial.question = "A pinned question"
        let saved = await initial.flushConversationDraft(); XCTAssertTrue(saved)
        fixture.session.moved(ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: second.id))
        let restored = ReaderCloudTools(); restored.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await restored.loadConversation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(restored.chatContext?.passageID, first.id)
        await restored.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertTrue(sawLocalTool)
        XCTAssertEqual(restored.turns.last?.answer, "A complete answer")
        XCTAssertTrue(restored.responseText.isEmpty)
    }
    func testConversationPublishesOutgoingMessageBeforeSessionRequest() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        tools.question = "Explain this now"
        var sawImmediateMessage = false
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" {
                sawImmediateMessage = tools.turns.last?.question == "Explain this now" && tools.question.isEmpty && tools.loading
                XCTAssertTrue(sawImmediateMessage, "Send must publish before authentication or billing round trips")
                tools.question = "A later draft"
                return (200, metadata(enabled: false))
            }
            let input = body
            return (200, ["id": input["id"]!, "text": input["text"]!, "status": "completed", "answer": ["summary": "An answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertTrue(sawImmediateMessage)
        XCTAssertEqual(tools.question, "A later draft")
        XCTAssertEqual(tools.turns.count, 1)
        XCTAssertEqual(tools.turns.last?.answer, "An answer")
    }
    func testSameTextTypedAfterSendSurvivesEarlierReply() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        tools.question = "Explain this now"
        var sawImmediateMessage = false
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" {
                sawImmediateMessage = tools.turns.last?.question == "Explain this now" && tools.question.isEmpty && tools.loading
                XCTAssertTrue(sawImmediateMessage, "Send must publish before authentication or billing round trips")
                tools.question = "Explain this now"
                return (200, metadata(enabled: false))
            }
            let input = body
            return (200, ["id": input["id"]!, "text": input["text"]!, "status": "completed", "answer": ["summary": "An answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertTrue(sawImmediateMessage)
        XCTAssertEqual(tools.question, "Explain this now")
        XCTAssertEqual(tools.turns.count, 1)
        XCTAssertEqual(tools.turns.last?.answer, "An answer")
    }
    func testPreflightFailureRestoresRecordedVoice() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        await tools.restoreConversationDraft(identity: ReaderCloudTools.libraryChatIdentity(ownerID: owner), library: fixture.library)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        try Data("synthetic voice original".utf8).write(to: source)
        try await tools.attachVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: "Preserve this voice"))
        let receipt = try XCTUnwrap(tools.pendingVoice)
        probe.respond = { request, _ in
            XCTAssertTrue(request.url!.path.hasSuffix("/start")); return (200, [:])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepareLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(tools.pendingVoice, receipt, "A preflight rejection must restore the playable recording")
        XCTAssertEqual(tools.question, "Preserve this voice")
        XCTAssertNotNil(tools.error)
    }
    func testLocalBookConversationDoesNotUploadBook() async throws {
        let fixture = try await fixture(cloudBook: false, persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, body in
            switch request.url!.path {
            case "/api/auth/session": return (200, metadata(enabled: false))
            case "/api/library/local-chat" where request.httpMethod == "GET": return (200, ["available": true])
            case "/api/library/local-chat":
                let input = body
                let local = try XCTUnwrap(input["localBook"] as? [String: Any])
                XCTAssertEqual(local["bookId"] as? String, fixture.session.book.id)
                XCTAssertEqual(local["contentVersion"] as? String, fixture.session.book.sourceVersion)
                XCTAssertEqual(input["text"] as? String, "Read my local book")
                return (200, ["id": input["id"]!, "text": input["text"]!, "status": "completed", "answer": ["summary": "Local answer"]])
            default: XCTFail("Local chat must not upload or require a cloud book: " + request.url!.path); return (500, [:])
            }
        }
        ReaderToolsURLProtocol.install(probe)
        tools.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        XCTAssertTrue(tools.conversationAvailable)
        tools.question = "Read my local book"
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(tools.turns.last?.answer, "Local answer")
        XCTAssertNil(fixture.session.book.cloud)
    }
    func testOpeningToolsKeepsPauseReachableAndManualPauseSurvivesClosingTools() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let fixture = try await fixture(cloudBook: false)
        let session = fixture.session
        session.moved(ReadingAnchor(chapterID: session.chapter.id, passageID: fixture.passage.id))
        session.setReadingVisible(true); session.startReadingTime()
        XCTAssertNil(session.readingTimeError)
        session.setReadingVisible(false)
        XCTAssertEqual(session.readingTimePhase, .paused)
        XCTAssertTrue(session.readingTimeWantsRunning)
        let controls = ReaderTimeControls(session: session)
        let host = UIHostingController(rootView: NavigationStack { Form { controls }.navigationTitle("阅读工具") })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host; window.makeKeyAndVisible(); host.view.frame = window.bounds
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(180)); host.view.layoutIfNeeded()
        func renderedText(_ name: String) throws -> String {
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate; request.recognitionLanguages = ["zh-Hans", "en-US"]; request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").replacingOccurrences(of: " ", with: "")
        }
        let automaticPause = try renderedText("Reading tools · automatic pause retains Pause action")
        XCTAssertTrue(automaticPause.contains("暂停计时"), automaticPause)
        XCTAssertFalse(automaticPause.contains("继续计时"), automaticPause)
        // Exercise the same action used by the rendered production button.
        controls.toggleRecording()
        XCTAssertFalse(session.readingTimeWantsRunning)
        session.setReadingVisible(true)
        XCTAssertEqual(session.readingTimePhase, .paused, "Closing a tool must not undo a manual pause")
        try await Task.sleep(for: .milliseconds(100)); host.view.layoutIfNeeded()
        let manualPause = try renderedText("Reading tools · manual pause offers Continue")
        XCTAssertTrue(manualPause.contains("继续计时"), manualPause)
        session.finishReadingTime(); _ = await session.flushReadingTime()
    }
    func testReadingTimeToolsRenderAtSystemSizesWithoutStartingOrStampingActivity() async throws {
        let fixture = try await fixture()
        let originalActivity = fixture.session.state.lastActivityAt
        for typeSize in [DynamicTypeSize.large, .accessibility5] {
            let content = NavigationStack {
                Form { ReaderTimeControls(session: fixture.session) }.navigationTitle("阅读时间")
            }.environment(\.dynamicTypeSize, typeSize)
            let host = UIHostingController(rootView: content)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = host; window.makeKeyAndVisible()
            host.view.frame = window.bounds; host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Reading time tools · " + String(describing: typeSize)
            attachment.lifetime = .keepAlways; add(attachment)
            XCTAssertEqual(fixture.session.readingTimePhase, .idle)
            XCTAssertEqual(fixture.session.readingTimeDurationSeconds, 0)
            XCTAssertEqual(fixture.session.state.lastActivityAt, originalActivity)
            window.isHidden = true; window.rootViewController = nil
        }
    }
    func testOpeningTranslationOnlyReadsAndKeepsVariantsSeparate() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        probe.respond = { request, _ in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertFalse(request.url!.absoluteString.contains("%2D"), "Unreserved book/chapter IDs must match the server's route IDs")
            return (200, ["sections": [["paragraphs": [["id": fixture.passage.id, "original": fixture.passage.text,
                "translations": ["literal": ["text": "直译内容", "status": "reviewed"], "interpretive": ["text": "独立的意译内容", "status": "draft"]]]]]]])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools()
        await tools.loadTranslation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(tools.translation?.literal, "直译内容")
        XCTAssertEqual(tools.translation?.interpretive, "独立的意译内容")
        XCTAssertEqual(tools.translation?.literalStatus, "reviewed")
        XCTAssertEqual(tools.translation?.interpretiveStatus, "draft")
        XCTAssertEqual(probe.requests.count, 1)
        XCTAssertNil(tools.consent)
        XCTAssertNil(tools.retry)
    }
    func testOpeningIntroductionAndConversationNeverGenerates() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        probe.respond = { request, _ in
            XCTAssertEqual(request.httpMethod, "GET")
            if request.url!.path.hasSuffix("introduction") { return (200, ["source": "ai", "text": "已保存的开篇导读"]) }
            return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 2], "turns": [["id": "saved", "text": "我之前的问题", "status": "completed", "answer": ["summary": "已保存的回答"]]]])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools()
        await tools.loadIntroduction(fixture.session, cloud: fixture.cloud)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(tools.introduction, "已保存的开篇导读")
        XCTAssertEqual(tools.turns.first?.answer, "已保存的回答")
        XCTAssertEqual(tools.scopeRevision, 2)
        XCTAssertEqual(probe.requests.count, 2)
        XCTAssertTrue(probe.requests.allSatisfy { $0.httpMethod == "GET" })
    }
    func testPreparingRequiresConfirmationAndCancellationNeverSubmits() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata()) }
            XCTAssertEqual(request.url!.path, "/api/billing/quotes")
            return (200, quote(body))
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools()
        await tools.prepare("translation", session: fixture.session, cloud: fixture.cloud)
        let consent = try XCTUnwrap(tools.consent)
        XCTAssertTrue(consent.explanation.contains("1 阅读点"))
        XCTAssertTrue(consent.explanation.contains("沙盒"))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: consent.body) as? [String: Any])
        XCTAssertEqual((body["billing"] as? [String: String])?["quoteId"], "quote-test")
        tools.consent = nil
        XCTAssertNil(tools.retry)
        XCTAssertEqual(probe.requests.filter { $0.httpMethod == "POST" }.count, 1, "Only a quote may be requested before confirmation")
        XCTAssertFalse(probe.requests.contains { $0.url!.path.hasSuffix("translate") })
    }
    func testWrongOwnerPriceScopeAndExpiredQuotesNeverSubmit() async throws {
        let fixture = try await fixture()
        for invalid in ["owner", "price", "book", "version", "request", "mode", "expired"] {
            let probe = ReaderToolsProbe()
            probe.respond = { [self] request, body in
                if request.url!.path == "/api/auth/session" { return (200, metadata()) }
                XCTAssertEqual(request.url!.path, "/api/billing/quotes")
                var value = quote(body), scope = value["scope"] as! [String: Any]
                switch invalid {
                case "owner": value["ownerId"] = "different-owner"
                case "price": value["units"] = 99
                case "book": scope["bookId"] = "different-book"
                case "version": scope["contentVersion"] = "stale"
                case "request": scope["requestId"] = "different-request"
                case "mode": value["mode"] = "live"
                default: value["expiresAt"] = "2020-01-01T00:00:00Z"
                }
                value["scope"] = scope
                return (200, value)
            }
            ReaderToolsURLProtocol.install(probe)
            let tools = ReaderCloudTools()
            await tools.prepare("translation", session: fixture.session, cloud: fixture.cloud)
            XCTAssertNil(tools.consent, invalid)
            XCTAssertNotNil(tools.error, invalid)
            XCTAssertFalse(probe.requests.contains { $0.url!.path.hasSuffix("translate") }, invalid)
        }
    }
    func testRetryReusesExactRequestAndBillingIdentity() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        var submitted: [[String: Any]] = []
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata()) }
            if request.url!.path == "/api/billing/quotes" { return (200, quote(body)) }
            submitted.append(body)
            if submitted.count == 1 { return (503, ["error": "Temporary interruption"]) }
            return (200, ["id": fixture.passage.id, "original": fixture.passage.text, "translations": ["literal": ["text": "literal"], "interpretive": ["text": "interpretive"]]])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools()
        await tools.prepare("translation", session: fixture.session, cloud: fixture.cloud)
        let consent = try XCTUnwrap(tools.consent)
        await tools.perform(consent, cloud: fixture.cloud)
        let retry = try XCTUnwrap(tools.retry)
        XCTAssertEqual(retry.body, consent.body)
        await tools.perform(retry, cloud: fixture.cloud)
        XCTAssertNil(tools.retry)
        XCTAssertEqual(submitted.count, 2)
        XCTAssertEqual(submitted[0]["id"] as? String, submitted[1]["id"] as? String)
        XCTAssertEqual(submitted[0]["billing"] as? [String: String], submitted[1]["billing"] as? [String: String])
        XCTAssertEqual(probe.requests.filter { $0.url!.path == "/api/billing/quotes" }.count, 1)
    }
    func testJapaneseRetryPreservesFrenchPanelAndCachesOriginalLanguage() async throws {
        let fixture = try await fixture(persistCloud: true), probe = ReaderToolsProbe()
        var translationAttempts = 0
        func row(_ target: String, _ literal: String, _ interpretive: String) -> [String: Any] {
            ["id": fixture.passage.id, "original": fixture.passage.text, "translations": [
                "literal": ["text": literal, "status": "draft", "targetLanguage": target],
                "interpretive": ["text": interpretive, "status": "draft", "targetLanguage": target]]]
        }
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata()) }
            if request.url!.path == "/api/billing/quotes" { return (200, quote(body)) }
            if request.httpMethod == "GET" {
                let language = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "targetLanguage" }?.value
                let paragraph: [String: Any] = language == "fr" ? row("fr", "Une page calme.", "Un moment de lecture.") : ["id": fixture.passage.id, "original": fixture.passage.text, "translations": [:]]
                return (200, ["sections": [["paragraphs": [paragraph]]]])
            }
            translationAttempts += 1
            if translationAttempts == 1 { return (503, ["error": "Temporary interruption"]) }
            return (200, row("ja", "静かなページ。", "静かな読書のひととき。"))
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools()
        tools.configure(library: fixture.library, localBookID: fixture.session.book.id)
        fixture.session.changeTranslationSettings(BookTranslationSettings(sourceLanguage: .en, targetLanguage: .ja))
        await tools.loadTranslation(fixture.session, cloud: fixture.cloud)
        await tools.prepare("translation", session: fixture.session, cloud: fixture.cloud)
        let consent = try XCTUnwrap(tools.consent)
        await tools.perform(consent, cloud: fixture.cloud)
        let retry = try XCTUnwrap(tools.retry)
        XCTAssertEqual(retry.body, consent.body)

        fixture.session.changeTranslationSettings(BookTranslationSettings(sourceLanguage: .en, targetLanguage: .fr))
        await tools.loadTranslation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(tools.translation?.literal, "Une page calme.")
        XCTAssertEqual(tools.translation?.interpretive, "Un moment de lecture.")
        await tools.perform(retry, cloud: fixture.cloud)
        XCTAssertEqual(tools.translation?.literal, "Une page calme.")
        XCTAssertEqual(tools.translation?.interpretive, "Un moment de lecture.")
        XCTAssertNil(tools.retry)
        XCTAssertNil(tools.error)
        XCTAssertNotNil(tools.completedTranslation)
        let submissions = probe.posts(to: "/api/library/books/cloud-book/translate")
        XCTAssertEqual(submissions.count, 2)
        XCTAssertEqual(submissions.first?.data, consent.body)
        XCTAssertEqual(submissions.first?.data, submissions.last?.data, "Recovery must submit the exact original request")
        XCTAssertEqual(probe.requests.filter { $0.url!.path == "/api/billing/quotes" }.count, 1)
        let japanese = try await fixture.library.readingTranslations(bookID: fixture.session.book.id, targetLanguage: .ja)
        let french = try await fixture.library.readingTranslations(bookID: fixture.session.book.id, targetLanguage: .fr)
        XCTAssertEqual(japanese[fixture.passage.id]?.literal, "静かなページ。")
        XCTAssertEqual(japanese[fixture.passage.id]?.interpretive, "静かな読書のひととき。")
        XCTAssertNil(french[fixture.passage.id]?.literal)
        fixture.session.changeTranslationSettings(BookTranslationSettings(sourceLanguage: .en, targetLanguage: .ja))
        await tools.loadTranslation(fixture.session, cloud: nil)
        XCTAssertEqual(tools.translation?.literal, "静かなページ。")
        XCTAssertEqual(tools.translation?.interpretive, "静かな読書のひととき。")
    }
    func testSelectedUnicodeQuoteUsesUTF16OffsetsAndNoPrivateNotes() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        fixture.session.selection = SelectedQuote(anchor: ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id, characterOffset: 2), text: "😀 café")
        fixture.session.state.notes.append(ReaderNote(anchor: fixture.session.selection!.anchor, quote: "😀 café", body: "PRIVATE NOTE MUST STAY LOCAL"))
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata()) }
            if request.url!.path == "/api/billing/quotes" { return (200, self.quote(body, action: "conversation")) }
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url!.path, "/api/library/books/cloud-book/chat")
            return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "status": "completed", "answer": ["summary": "Selected source answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools(); tools.question = "What does this mean?"
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry); XCTAssertNil(tools.error)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 1)
        let submitted = try XCTUnwrap(posts.first)
        let body = submitted.json
        XCTAssertEqual(tools.turns.last?.id, body["id"] as? String)
        XCTAssertEqual((body["billing"] as? [String: String])?["quoteId"], "quote-test")
        let quote = try XCTUnwrap(body["quote"] as? [String: Any])
        let part = try XCTUnwrap((quote["parts"] as? [[String: Any]])?.first)
        XCTAssertEqual(part["start"] as? Int, 2)
        XCTAssertEqual(part["end"] as? Int, 9)
        XCTAssertEqual(part["text"] as? String, "😀 café")
        XCTAssertEqual((fixture.passage.text as NSString).substring(with: NSRange(location: 2, length: 7)), "😀 café")
        XCTAssertNil(body["notes"])
        XCTAssertNil(body["drafts"])
        XCTAssertNil(body["preferenceWrites"])
        XCTAssertFalse(String(decoding: submitted.data, as: UTF8.self).contains("PRIVATE NOTE"))
    }
    func testMarkdownSpeechUsesRenderedTextWithoutFormattingMarkers() {
        let source = "# A quiet page\n\n**Bold** and [a link](https://example.com).\n\n```swift\nlet n = 1\n```"
        let spoken = ReaderSpeech.spokenText(source, kind: .markdown)
        XCTAssertTrue(spoken.contains("A quiet page"))
        XCTAssertTrue(spoken.contains("Bold"))
        XCTAssertTrue(spoken.contains("a link"))
        XCTAssertTrue(spoken.contains("let n = 1"))
        XCTAssertFalse(spoken.contains("**"))
        XCTAssertFalse(spoken.contains("```"))
        XCTAssertFalse(spoken.contains("https://example.com"))
        XCTAssertEqual(ReaderSpeech.spokenText(source, kind: .txt), source)
    }
    func testFormattedSelectionPreservesDisplayAndSubmitsExactRawSource() async throws {
        let raw = "A **bold** thought &amp; 😀."
        let fixture = try await fixture(source: raw, markdown: true), probe = ReaderToolsProbe()
        let reading = TextReadingView(session: fixture.session, onNote: { _ in }, onSource: { _ in }, onWake: { _ in }, onReadingScroll: { })
        let coordinator = reading.makeCoordinator(), view = UITextView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        coordinator.view = view; coordinator.updateContent(view)
        let visible = "A bold thought & 😀."
        let range = (view.text as NSString).range(of: visible)
        XCTAssertNotEqual(range.location, NSNotFound)
        let selected = try XCTUnwrap(coordinator.selectedQuote(in: view, range: range))
        XCTAssertEqual(selected.text, visible)
        XCTAssertEqual(selected.sourceText, raw)
        fixture.session.selection = selected
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url!.path, "/api/library/books/cloud-book/chat")
            return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "status": "completed", "answer": ["summary": "Source answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools(); tools.question = "Explain the selected sentence."
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 1)
        let body = try XCTUnwrap(posts.first).json
        XCTAssertEqual(tools.turns.last?.id, body["id"] as? String)
        let quote = try XCTUnwrap(body["quote"] as? [String: Any])
        let part = try XCTUnwrap((quote["parts"] as? [[String: Any]])?.first)
        XCTAssertEqual(part["text"] as? String, raw)
        let start = try XCTUnwrap(part["start"] as? Int), end = try XCTUnwrap(part["end"] as? Int)
        XCTAssertEqual((fixture.passage.text as NSString).substring(with: NSRange(location: start, length: end - start)), raw)
        XCTAssertNil(tools.error)
    }
    func testLongMixedQuoteKeepsRawScalarOffsetThroughPlainAndMarkdownReflow() async throws {
        let raw = String(repeating: "a字😀e\u{301} ", count: 220) + "**bold** &amp; tail😀 end"
        let rawRange = (raw as NSString).range(of: "tail😀")
        let expectedScalar = (raw as NSString).substring(to: rawRange.location).unicodeScalars.count
        for markdown in [false, true] {
            let fixture = try await fixture(source: raw, markdown: markdown)
            let reading = TextReadingView(session: fixture.session, onNote: { _ in }, onSource: { _ in }, onWake: { _ in }, onReadingScroll: { })
            let coordinator = reading.makeCoordinator(), view = UITextView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
            coordinator.view = view; coordinator.updateContent(view)
            for fontSize in [22.0, 26.0] {
                var preferences = fixture.session.state.preferences; preferences.fontSize = fontSize
                fixture.session.changePreferences(preferences); coordinator.updateContent(view)
                let range = (view.text as NSString).range(of: "tail😀")
                XCTAssertNotEqual(range.location, NSNotFound)
                let selected = try XCTUnwrap(coordinator.selectedQuote(in: view, range: range))
                XCTAssertEqual(selected.text, "tail😀")
                XCTAssertEqual(selected.sourceText, "tail😀")
                XCTAssertEqual(selected.anchor.characterOffset, expectedScalar)
                XCTAssertEqual(selected.anchor.passageID, fixture.passage.id)
                let span = try XCTUnwrap(coordinator.spans.first)
                XCTAssertEqual(span.sourceOffsets.utf16Offset(forScalarOffset: expectedScalar), rawRange.location)
            }
            coordinator.invalidate()
            XCTAssertTrue(coordinator.spans.isEmpty)
            XCTAssertNil(coordinator.markdown)
            _ = await fixture.session.flush()
        }
    }
    func testDismissAndScrollClearTemporarySelectionWithoutChangingDrafts() async throws {
        let fixture = try await fixture(source: "First thought.\n\nSecond thought.")
        let first = fixture.passage, second = try XCTUnwrap(fixture.session.chapter.passages.last)
        XCTAssertNotEqual(first.id, second.id)
        let quote = SelectedQuote(anchor: ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: first.id), text: first.text)
        let draft = NoteDraft(anchor: quote.anchor, quote: quote.text, body: "Keep my unsaved thought")
        fixture.session.state.drafts[quote.anchor.key] = draft
        fixture.session.recordVisible(ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: second.id), navigationID: fixture.session.navigationID)
        fixture.session.selection = quote
        XCTAssertEqual(ReaderCloudTools.currentPassage(fixture.session)?.id, first.id)
        fixture.session.clearTransientSelection() // Same action used by sheet onDismiss.
        XCTAssertEqual(ReaderCloudTools.currentPassage(fixture.session)?.id, second.id)
        fixture.session.selection = quote
        let reading = TextReadingView(session: fixture.session, onNote: { _ in }, onSource: { _ in }, onWake: { _ in }, onReadingScroll: { })
        reading.makeCoordinator().scrollViewWillBeginDragging(UIScrollView())
        XCTAssertNil(fixture.session.selection)
        XCTAssertEqual(ReaderCloudTools.currentPassage(fixture.session)?.id, second.id)
        XCTAssertEqual(fixture.session.state.drafts[quote.anchor.key], draft)
    }
    func testDefiniteScopeRejectionAllowsRefreshAndNewRequestWithoutLosingQuestion() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, _ in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 3], "turns": []]) }
            return (412, ["error": "查阅范围已变化"])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools(); tools.question = "Keep this question."
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry)
        XCTAssertEqual(tools.question, "Keep this question.")
        let original = try XCTUnwrap(probe.posts(to: "/api/library/books/cloud-book/chat").first)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 2)
        let refreshed = try XCTUnwrap(posts.last)
        XCTAssertNotEqual(original.json["id"] as? String, refreshed.json["id"] as? String)
        XCTAssertEqual(refreshed.json["scopeRevision"] as? Int, 3)
        XCTAssertEqual(refreshed.json["text"] as? String, "Keep this question.")
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry)
    }
    func testUnknownConflictKeepsExactRetryAndBlocksASecondRequest() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, _ in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            return (409, ["error": "This request may still be running"])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools(); tools.question = "Keep the original request."
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        let original = try XCTUnwrap(probe.posts(to: "/api/library/books/cloud-book/chat").first)
        let retry = try XCTUnwrap(tools.retry)
        XCTAssertEqual(retry.id, original.json["id"] as? String)
        XCTAssertEqual(retry.body, original.data)
        let before = probe.requests.count
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(tools.consent)
        XCTAssertEqual(probe.requests.count, before)
        XCTAssertTrue(tools.question.isEmpty)
        XCTAssertEqual(tools.turns.last?.question, "Keep the original request.")
        await tools.perform(retry, cloud: fixture.cloud)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts.first?.data, posts.last?.data)
        XCTAssertEqual(tools.retry?.id, retry.id)
    }
    func testTrustedTerminalLedgerReceiptUnlocksRejectedRequest() async throws {
        let fixture = try await fixture(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, _ in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            return (409, ["error": "Quote no longer usable", "billingOperation": ["id": "isolated-operation", "status": "not_started"]])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools(); tools.question = "Preserve my words."
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        let original = try XCTUnwrap(probe.posts(to: "/api/library/books/cloud-book/chat").first)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry)
        XCTAssertEqual(tools.generationTerminalStatus, "not_started")
        XCTAssertEqual(tools.question, "Preserve my words.")
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 2)
        XCTAssertNotEqual(posts.last?.json["id"] as? String, original.json["id"] as? String)
        XCTAssertEqual(posts.last?.json["text"] as? String, "Preserve my words.")
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry)
    }
    func testCompanionKeepsCapturedQuoteAfterNativeSelectionIsDismissed() async throws {
        let fixture = try await fixture(source: "Selected first thought.\n\nNow reading another thought."), probe = ReaderToolsProbe()
        let selected = SelectedQuote(anchor: ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id), text: fixture.passage.text, sourceText: fixture.passage.text)
        fixture.session.selection = selected
        fixture.session.clearTransientSelection()
        let next = try XCTUnwrap(fixture.session.chapter.passages.last)
        fixture.session.recordVisible(ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: next.id), navigationID: fixture.session.navigationID)
        XCTAssertNotEqual(next.id, selected.anchor.passageID)
        XCTAssertEqual(ReaderCloudTools.currentPassage(fixture.session)?.id, next.id)
        XCTAssertEqual(ReaderCloudTools.currentPassage(fixture.session, selection: selected)?.id, selected.anchor.passageID)
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.httpMethod == "POST" {
                XCTAssertEqual(body["passageId"] as? String, selected.anchor.passageID)
                return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "status": "completed", "answer": ["summary": "Captured source answer"]])
            }
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            XCTAssertEqual(components?.queryItems?.first { $0.name == "passageId" }?.value, selected.anchor.passageID)
            return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": []])
        }
        ReaderToolsURLProtocol.install(probe)
        let tools = ReaderCloudTools(); tools.question = "Explain my captured selection."
        await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: selected)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud, selection: selected)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry); XCTAssertNil(tools.error)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 1)
        let body = try XCTUnwrap(posts.first).json
        XCTAssertEqual(body["passageId"] as? String, selected.anchor.passageID)
        XCTAssertTrue(ReaderPanel.companion(selected).isCompanion)
        XCTAssertTrue(ReaderPanel.conversation.isCompanion)
        XCTAssertFalse(ReaderPanel.records.isCompanion)
    }
    func testGlobalChatLoadsRealContextWithoutDownloadingAndRetainsHistoryOnRefreshFailure() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools()
        let book = CloudShelfBook(id: "cloud-book", title: "A book", author: "", contentVersion: "source-v1")
        let probe = ReaderToolsProbe()
        probe.respond = { request, _ in
            XCTAssertEqual(request.url?.path, "/api/library/books/cloud-book/chat")
            XCTAssertNil(request.url?.query)
            return (200, ["bookId": "cloud-book", "contentVersion": "source-v1", "available": true,
                "context": ["passageId": "source-p1", "original": "Actual source", "chapterTitle": "Chapter"],
                "turns": [["id": "old-turn", "text": "My question", "status": "completed", "answer": ["summary": "Saved answer"]]]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.loadConversation(book: book, ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(tools.chatContext?.original, "Actual source")
        XCTAssertEqual(tools.turns.first?.answer, "Saved answer")
        XCTAssertEqual(probe.requests.count, 1)
        tools.question = "An unfinished question"
        let failed = ReaderToolsProbe(); failed.respond = { _, _ in throw URLError(.notConnectedToInternet) }
        ReaderToolsURLProtocol.install(failed)
        await tools.loadConversation(book: book, ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(tools.turns.first?.answer, "Saved answer")
        XCTAssertEqual(tools.question, "An unfinished question")
        XCTAssertEqual(tools.chatContext?.original, "Actual source")
        XCTAssertNotNil(tools.error)
    }

    func testConversationDraftAndUncertainRequestRestoreWithTheSameIdentity() async throws {
        let fixture = try await fixture()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try OfflineLibrary(root: root, scope: .account(XCTUnwrap(UUID(uuidString: owner))))
        let identity = CloudBookIdentity(ownerID: owner, bookID: "cloud-book", contentVersion: "source-v1", sourceFormat: "txt")
        let tools = ReaderCloudTools()
        await tools.restoreConversationDraft(identity: identity, library: library)
        tools.question = "Keep this draft after relaunch"
        let probe = ReaderToolsProbe(); probe.respond = { [self] request, _ in
            if request.url?.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            throw URLError(.networkConnectionLost)
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(tools.consent)
        let intent = try XCTUnwrap(tools.retry)
        let initialPosts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(initialPosts.count, 1)
        XCTAssertEqual(initialPosts.first?.data, intent.body)
        XCTAssertEqual(initialPosts.first?.json["id"] as? String, intent.id)
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: identity, library: library)
        XCTAssertTrue(restored.question.isEmpty)
        XCTAssertEqual(restored.turns.last?.question, "Keep this draft after relaunch")
        let retry = try XCTUnwrap(restored.retry)
        XCTAssertEqual(retry.id, intent.id); XCTAssertEqual(retry.body, intent.body)
        let completed = ReaderToolsProbe(); completed.respond = { _, body in
            XCTAssertEqual(body["id"] as? String, intent.id)
            return (200, ["id": intent.id, "text": "Keep this draft after relaunch", "status": "completed", "answer": ["summary": "Recovered answer"]])
        }
        ReaderToolsURLProtocol.install(completed)
        // A newer edit must survive the earlier request's successful answer.
        restored.question = "A newer draft"
        await restored.perform(retry, cloud: fixture.cloud)
        XCTAssertEqual(restored.question, "A newer draft")
        XCTAssertEqual(restored.turns.last?.answer, "Recovered answer")
        XCTAssertNil(restored.retry)
        let flushed = await restored.flushConversationDraft(); XCTAssertTrue(flushed)
        let otherBook = ReaderCloudTools()
        await otherBook.restoreConversationDraft(identity: CloudBookIdentity(ownerID: owner, bookID: "other-book", contentVersion: "source-v1", sourceFormat: "txt"), library: library)
        XCTAssertTrue(otherBook.question.isEmpty)
    }

    func testGlobalChatDraftKeepsItsOriginalContextUntilExplicitlyChanged() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools()
        let book = CloudShelfBook(id: "cloud-book", title: "Book", author: "", contentVersion: "source-v1")
        func install(_ passage: String) {
            let probe = ReaderToolsProbe(); probe.respond = { _, _ in
                (200, ["bookId": "cloud-book", "contentVersion": "source-v1", "available": true,
                    "context": ["passageId": passage, "original": passage, "chapterTitle": "Chapter"], "turns": []])
            }; ReaderToolsURLProtocol.install(probe)
        }
        install("first"); await tools.loadConversation(book: book, ownerID: owner, cloud: fixture.cloud)
        tools.question = "About the first passage"
        install("second"); await tools.loadConversation(book: book, ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(tools.chatContext?.passageID, "first")
        XCTAssertTrue(tools.canUpdateChatContext)
        tools.updateChatContext()
        XCTAssertEqual(tools.chatContext?.passageID, "second")
        XCTAssertEqual(tools.question, "About the first passage")
    }

    func testAQuestionTypedBeforeContextLoadsPersistsTheFirstVisibleSource() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try OfflineLibrary(root: root, scope: .account(XCTUnwrap(UUID(uuidString: owner))))
        let identity = CloudBookIdentity(ownerID: owner, bookID: "cloud-book", contentVersion: "source-v1", sourceFormat: "")
        await tools.restoreConversationDraft(identity: identity, library: library)
        tools.question = "Written before the first context arrived"
        let probe = ReaderToolsProbe(); probe.respond = { _, _ in
            (200, ["bookId": "cloud-book", "contentVersion": "source-v1", "available": true,
                "context": ["passageId": "p1", "original": "First visible source", "chapterTitle": "Chapter"], "turns": []])
        }; ReaderToolsURLProtocol.install(probe)
        await tools.loadConversation(book: CloudShelfBook(id: "cloud-book", title: "Book", author: "", contentVersion: "source-v1"), ownerID: owner, cloud: fixture.cloud)
        let flushed = await tools.flushConversationDraft(); XCTAssertTrue(flushed)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: identity, library: library)
        XCTAssertEqual(restored.question, "Written before the first context arrived")
        XCTAssertEqual(restored.chatContext?.original, "First visible source")
    }

    func testChangingTheEndOfAnOriginalSelectionAllowsAnExplicitContextSwitch() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let fixture = try await fixture(), tools = ReaderCloudTools()
        let probe = ReaderToolsProbe(); probe.respond = { _, _ in (200, ["bookId": "cloud-book", "available": true, "turns": []]) }
        ReaderToolsURLProtocol.install(probe)
        let anchor = ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id)
        let short = SelectedQuote(anchor: anchor, text: "A")
        let longer = SelectedQuote(anchor: anchor, text: "A 😀")
        XCTAssertEqual(short.id, longer.id, "Existing note identity remains stable")
        await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: short)
        tools.question = "Keep the original range"
        await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: longer)
        XCTAssertTrue(tools.canUpdateChatContext)
        XCTAssertEqual(tools.chatContext?.selection?.text, "A")
        tools.updateChatContext()
        XCTAssertEqual(tools.chatContext?.selection?.text, "A 😀")
        XCTAssertEqual(tools.chatContext?.sourceLabel, "选中的原文")
    }

    func testNewSelectionDuringPreparationOrGenerationKeepsSentQuoteAndRestoresPendingSelection() async throws {
        for suspendedPath in ["/api/auth/session", "/api/library/books/cloud-book/chat"] {
            let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
            let entered = expectation(description: "Suspended " + suspendedPath)
            let release = DispatchSemaphore(value: 0)
            let anchor = ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id)
            probe.respond = { [self] request, body in
                if request.httpMethod == "GET", request.url?.path != "/api/auth/session" { return (200, ["bookId": "cloud-book", "available": true, "turns": []]) }
                if request.url?.path == suspendedPath {
                    entered.fulfill()
                    _ = release.wait(timeout: .now() + 5)
                }
                if request.url?.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
                return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "quote": body["quote"] ?? [:], "status": "completed", "answer": ["summary": "Synthetic answer"]])
            }
            ReaderToolsURLProtocol.install(probe)
            let identity = try XCTUnwrap(fixture.session.book.cloud)
            await tools.restoreConversationDraft(identity: identity, library: fixture.library)
            await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: SelectedQuote(anchor: anchor, text: "A"), attachSelection: true)
            tools.question = "Question about A"
            let sending = Task { await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud) }
            await fulfillment(of: [entered], timeout: 3)
            let loading = Task { await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: SelectedQuote(anchor: anchor, text: "A 😀"), attachSelection: true) }
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(tools.chatContext?.selection?.text, "A", "The displayed quote must match the sending request")
            release.signal(); await loading.value; await sending.value
            XCTAssertEqual(tools.turns.last?.quote?.parts.first?.text, "A")
            XCTAssertTrue(tools.canUpdateChatContext, "The newly attached quote remains pending after completion")
            let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
            let restored = ReaderCloudTools(); await restored.restoreConversationDraft(identity: identity, library: fixture.library)
            XCTAssertTrue(restored.canUpdateChatContext)
            restored.updateChatContext()
            XCTAssertEqual(restored.chatContext?.selection?.text, "A 😀")
        }
    }

    func testNewExplicitSelectionReplacesDraftQuoteWithoutDiscardingQuestion() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { _, _ in (200, ["bookId": "cloud-book", "available": true, "turns": []]) }
        ReaderToolsURLProtocol.install(probe)
        let anchor = ReadingAnchor(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: SelectedQuote(anchor: anchor, text: "A"))
        tools.question = "Keep this unsent question"
        await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: SelectedQuote(anchor: anchor, text: "A 😀"), attachSelection: true)
        XCTAssertEqual(tools.chatContext?.selection?.text, "A 😀")
        XCTAssertEqual(tools.question, "Keep this unsent question")
        tools.removeChatSelection()
        XCTAssertNil(tools.chatContext?.selection)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud, selection: SelectedQuote(anchor: anchor, text: "A 😀"))
        XCTAssertNil(tools.chatContext?.selection, "Refresh must not silently reattach the removed excerpt")
        XCTAssertEqual(probe.requests.filter { $0.httpMethod == "POST" }.count, 0)
    }

    func testAccountChatLoadsWithoutABookAndRetainsHistoryWhenRefreshFails() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { request, _ in
            XCTAssertEqual(request.url?.path, "/api/library/chat")
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, ["bookId": ReaderCloudTools.libraryChatID, "contentVersion": ReaderCloudTools.libraryChatVersion,
                "scope": ["mode": "library", "revision": 0], "available": true, "context": NSNull(),
                "turns": [["id": "account-answer", "text": "Hello", "status": "completed", "answer": ["summary": "Saved reply"]]]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.loadLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertTrue(tools.conversationAvailable); XCTAssertEqual(tools.scope, "library")
        XCTAssertNil(tools.chatContext); XCTAssertEqual(probe.requests.count, 1)
        tools.question = "An unfinished thought"
        let failed = ReaderToolsProbe(); failed.respond = { _, _ in throw URLError(.notConnectedToInternet) }
        ReaderToolsURLProtocol.install(failed)
        await tools.loadLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(tools.turns.first?.answer, "Saved reply")
        XCTAssertEqual(tools.question, "An unfinished thought"); XCTAssertNotNil(tools.error)
    }

    func testFailedConversationKeepsPaidImageReceiptThroughReplyRefreshRecoveryAndRestart() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        let image = ChatGeneratedImage(id: "00000000-0000-4000-8000-000000000813", title: "A quiet tree", prompt: "A quiet tree on a white page",
            model: "isolated-image-test", mimeType: "image/png", bytes: 42, sha256: String(repeating: "a", count: 64), width: 64, height: 64,
            url: "/api/library/chat-images/00000000-0000-4000-8000-000000000813")
        let images = try JSONSerialization.jsonObject(with: JSONEncoder().encode([image]))
        probe.respond = { [self] request, body in
            if request.url?.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            XCTAssertEqual(request.url?.path, "/api/library/chat")
            if request.httpMethod == "GET" {
                return (200, ["bookId": ReaderCloudTools.libraryChatID, "contentVersion": ReaderCloudTools.libraryChatVersion,
                    "scope": ["mode": "library", "revision": 0], "available": true,
                    "turns": [["id": "failed-image", "text": "Draw a tree", "status": "failed", "images": images, "answer": NSNull()],
                              ["id": "legacy-image", "text": "Earlier tree", "status": "completed", "answer": ["summary": "Earlier image", "images": images]]]])
            }
            return (200, ["id": body["id"]!, "text": body["text"]!, "status": "failed", "images": images,
                "answer": NSNull(), "error": "The image is saved, but the text reply failed."])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.restoreConversationDraft(identity: identity, library: fixture.library)
        tools.scope = "library"; tools.question = "Draw a tree"
        await tools.prepareLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(tools.turns.last?.status, "failed"); XCTAssertNil(tools.turns.last?.answer)
        XCTAssertEqual(tools.turns.last?.generatedImages, [image], "A failed text reply still owns its saved image receipt")
        XCTAssertNotNil(tools.error)
        let flushed = await tools.flushConversationDraft(); XCTAssertTrue(flushed)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: identity, library: fixture.library)
        XCTAssertEqual(restored.turns.last?.generatedImages, [image], "Relaunch must preserve the paid image independently of text status")

        await restored.loadLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertEqual(restored.turns.first?.status, "failed")
        XCTAssertEqual(restored.turns.first?.generatedImages, [image])
        XCTAssertEqual(restored.turns.last?.generatedImages, [image], "Older answer.images receipts remain readable")
        let refreshed = await restored.flushConversationDraft(); XCTAssertTrue(refreshed)

        let intent = ReaderGenerationConsent(id: "failed-image", title: "Recover original request", explanation: "", path: "/api/library/chat",
            ownerID: owner, body: Data("{}".utf8), action: "conversation", passageID: ReaderCloudTools.libraryChatPassage)
        let recoveryDraft: [String: Any] = ["question": "", "retry": try JSONSerialization.jsonObject(with: JSONEncoder().encode(intent)),
            "quickTargetID": intent.id, "turns": [["id": intent.id, "question": "Draw a tree", "status": "running"]]]
        try await fixture.library.saveConversationDraft(JSONSerialization.data(withJSONObject: recoveryDraft), bookID: identity.bookID, ownerID: owner)
        let recovering = ReaderCloudTools()
        await recovering.restoreConversationDraft(identity: identity, library: fixture.library)
        await recovering.reconcileQuickQuestion(cloud: fixture.cloud)
        XCTAssertEqual(recovering.turns.first?.status, "failed")
        XCTAssertEqual(recovering.turns.first?.generatedImages, [image], "Read-only recovery must retain the original successful image")
        XCTAssertEqual(probe.posts(to: "/api/library/chat").count, 1, "Refreshing the receipt must never generate another image")
    }

    func testAccountChatDraftAndUncertainRequestKeepTheirOwnIdentityAfterRestart() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try OfflineLibrary(root: root, scope: .account(XCTUnwrap(UUID(uuidString: owner))))
        let identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        await tools.restoreConversationDraft(identity: identity, library: library)
        tools.question = "No book is needed for this question"; tools.scope = "library"
        let probe = ReaderToolsProbe(); probe.respond = { [self] request, _ in
            if request.url?.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            XCTAssertEqual(request.url?.path, "/api/library/chat")
            throw URLError(.networkConnectionLost)
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepareLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertNil(tools.consent)
        let intent = try XCTUnwrap(tools.retry)
        XCTAssertEqual(intent.path, "/api/library/chat"); XCTAssertFalse(intent.explanation.contains("原文："))
        let posts = probe.posts(to: "/api/library/chat")
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.data, intent.body)
        XCTAssertEqual(posts.first?.json["id"] as? String, intent.id)
        let flushed = await tools.flushConversationDraft(); XCTAssertTrue(flushed)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: identity, library: library)
        XCTAssertTrue(restored.question.isEmpty)
        XCTAssertEqual(restored.turns.last?.question, "No book is needed for this question")
        XCTAssertEqual(restored.retry?.id, intent.id); XCTAssertEqual(restored.retry?.body, intent.body)
        XCTAssertNil(restored.chatContext)
        let bookDraft = try await library.conversationDraft(bookID: "cloud-book", ownerID: owner)
        XCTAssertNil(bookDraft)
    }

    func testAccountConversationStillValidatesItsPaidQuoteBeforeSending() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        tools.question = "Talk to me"; tools.scope = "library"
        probe.respond = { [self] request, body in
            if request.url?.path == "/api/auth/session" { return (200, metadata()) }
            if request.url?.path == "/api/billing/quotes" {
                XCTAssertEqual(body["bookId"] as? String, ReaderCloudTools.libraryChatID)
                let input = try XCTUnwrap(body["input"] as? [String: Any])
                return (200, ["id": "account-quote", "ownerId": owner, "action": "conversation", "units": 4_000_000, "mode": "test",
                    "scope": ["bookId": ReaderCloudTools.libraryChatID, "contentVersion": ReaderCloudTools.libraryChatVersion,
                        "passageId": ReaderCloudTools.libraryChatPassage, "requestId": try XCTUnwrap(input["id"] as? String)]])
            }
            XCTAssertEqual(request.url?.path, "/api/library/chat"); XCTAssertEqual(request.httpMethod, "POST")
            return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "status": "completed", "answer": ["summary": "Paid reply"]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepareLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry); XCTAssertNil(tools.error)
        let quotes = probe.posts(to: "/api/billing/quotes"), posts = probe.posts(to: "/api/library/chat")
        XCTAssertEqual(quotes.count, 1); XCTAssertEqual(posts.count, 1)
        let body = try XCTUnwrap(posts.first).json
        let input = try XCTUnwrap(quotes.first?.json["input"] as? [String: Any])
        XCTAssertEqual(body["id"] as? String, input["id"] as? String)
        XCTAssertEqual((body["billing"] as? [String: String])?["quoteId"], "account-quote")
        XCTAssertFalse(try XCTUnwrap((body["billing"] as? [String: String])?["idempotencyKey"]).isEmpty)
        XCTAssertEqual(tools.turns.last?.id, body["id"] as? String)
        XCTAssertEqual(tools.turns.last?.answer, "Paid reply"); XCTAssertTrue(tools.question.isEmpty)
        XCTAssertEqual(probe.requests.map { $0.url!.path }, ["/api/auth/session", "/api/billing/quotes", "/api/library/chat"])
    }

    func testDirectPaidConversationRetryReusesWireBodyWithoutAnotherQuote() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        tools.question = "Keep one paid request."
        var attempts = 0
        probe.respond = { [self] request, body in
            if request.url?.path == "/api/auth/session" { return (200, metadata()) }
            if request.url?.path == "/api/billing/quotes" { return (200, quote(body, action: "conversation")) }
            XCTAssertEqual(request.url?.path, "/api/library/books/cloud-book/chat")
            attempts += 1
            if attempts == 1 { return (503, ["error": "Temporary interruption"]) }
            return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "status": "completed", "answer": ["summary": "One paid answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertNil(tools.consent)
        let retry = try XCTUnwrap(tools.retry)
        let original = try XCTUnwrap(probe.posts(to: "/api/library/books/cloud-book/chat").first)
        XCTAssertEqual(retry.id, original.json["id"] as? String)
        XCTAssertEqual(retry.body, original.data)
        XCTAssertTrue(tools.question.isEmpty)
        XCTAssertEqual(tools.turns.last?.question, "Keep one paid request.")
        await tools.perform(retry, cloud: fixture.cloud)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts.first?.data, posts.last?.data)
        XCTAssertEqual(posts.first?.json["billing"] as? [String: String], posts.last?.json["billing"] as? [String: String])
        XCTAssertEqual(probe.posts(to: "/api/billing/quotes").count, 1)
        XCTAssertNil(tools.retry); XCTAssertNil(tools.error)
        XCTAssertEqual(tools.turns.last?.id, retry.id)
        XCTAssertEqual(tools.turns.last?.answer, "One paid answer"); XCTAssertTrue(tools.question.isEmpty)
    }

    func testInvalidPaidConversationQuoteNeverSubmitsAndPreservesQuestion() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        tools.question = "Keep my question."
        probe.respond = { [self] request, body in
            if request.url?.path == "/api/auth/session" { return (200, metadata()) }
            XCTAssertEqual(request.url?.path, "/api/billing/quotes")
            var value = quote(body, action: "conversation")
            value["ownerId"] = "another-owner"
            return (200, value)
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(probe.posts(to: "/api/billing/quotes").count, 1)
        XCTAssertTrue(probe.posts(to: "/api/library/books/cloud-book/chat").isEmpty)
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry); XCTAssertNotNil(tools.error)
        XCTAssertEqual(tools.question, "Keep my question."); XCTAssertTrue(tools.turns.isEmpty)
    }

    func testLongOrdinaryQuestionSubmitsDirectlyWithoutTruncation() async throws {
        let fixture = try await fixture(), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let text = String(repeating: "中文 question 😀\n", count: 350)
        XCTAssertGreaterThan(text.count, 2000)
        tools.question = text
        probe.respond = { [self] request, body in
            if request.url?.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            XCTAssertEqual(request.url?.path, "/api/library/books/cloud-book/chat"); XCTAssertEqual(request.httpMethod, "POST")
            return (200, ["id": body["id"] ?? "", "text": body["text"] ?? "", "status": "completed", "answer": ["summary": "Long question received"]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 1)
        let body = try XCTUnwrap(posts.first).json
        XCTAssertEqual(body["text"] as? String, text.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertNil(tools.consent); XCTAssertNil(tools.retry); XCTAssertNil(tools.error)
        XCTAssertEqual(tools.turns.last?.id, body["id"] as? String)
        XCTAssertTrue(tools.question.isEmpty)
    }
}

private final class ReaderToolsProbe: @unchecked Sendable {
    var respond: ((URLRequest, [String: Any]) throws -> (Int, [String: Any]))?
    var frames: ((URLRequest) -> [CloudJSON]?)?
    private let lock = NSLock()
    struct Submission {
        let request: URLRequest
        let data: Data
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }
    }
    private var captured: [URLRequest] = []
    private var submissions: [Submission] = []
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    func posts(to path: String) -> [Submission] {
        lock.lock(); defer { lock.unlock() }
        return submissions.filter { $0.request.httpMethod == "POST" && $0.request.url?.path == path }
    }
    func response(_ request: URLRequest) throws -> (Int, [String: Any]) {
        lock.lock(); captured.append(request); lock.unlock()
        var bytes = request.httpBody
        if bytes == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var value = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                value.append(contentsOf: buffer.prefix(count))
            }
            bytes = value
        }
        if let bytes { lock.lock(); submissions.append(Submission(request: request, data: bytes)); lock.unlock() }
        let body = bytes.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return try XCTUnwrap(respond)(request, body)
    }
}
private final class ReaderToolsURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var probe: ReaderToolsProbe?
    static func install(_ value: ReaderToolsProbe?) { lock.lock(); probe = value; lock.unlock() }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "leafhour.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); let probe = Self.probe; Self.lock.unlock()
        do {
            let (status, value) = try XCTUnwrap(probe).response(request)
            let frames = probe?.frames?(request)
            let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": frames == nil ? "application/json" : "application/x-ndjson"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let frames {
                for frame in frames { var line = try JSONEncoder().encode(frame); line.append(10); client?.urlProtocol(self, didLoad: line) }
            } else { client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: value)) }
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

extension ReaderToolsTests {
    func testDirectFollowUpFreezesQuestionReferencesParentAndPreservesComposerVoiceAcrossSuspension() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { Thread.sleep(forTimeInterval: 0.05); return (200, metadata(enabled: false)) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "turns": []]) }
            XCTAssertNil(body["voice"]); XCTAssertNil(body["quote"])
            let reply = body["replyTo"] as? [String: String]; XCTAssertEqual(reply?["turnId"], "parent"); XCTAssertEqual(reply?["role"], "assistant")
            return (200, ["id": body["id"]!, "text": body["text"]!, "status": "completed", "answer": ["summary": "The finite game has a boundary."]])
        }
        ReaderToolsURLProtocol.install(probe)
        tools.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await tools.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        let parent = ReaderConversationTurn(id: "parent", question: "What is a game?", answer: "Finite games end with a winner.", status: "completed", contentVersion: "source-v1")
        tools.turns = [parent]; tools.question = "My unsent voice transcript"
        let voice = ChatVoiceReceipt(id: UUID().uuidString.lowercased(), mimeType: "audio/x-caf", bytes: 16, sha256: String(repeating: "a", count: 64), durationMs: 1000)
        tools.pendingVoice = voice
        let item = try XCTUnwrap(parent.followUpSuggestions.first)
        let sending = Task { await tools.sendFollowUp(item, parent: parent, cloud: fixture.cloud) }
        for _ in 0..<100 where !tools.sendingFollowUp { await Task.yield() }
        XCTAssertTrue(tools.sendingFollowUp)
        tools.question = "A newer draft written during generation"
        await tools.sendFollowUp(item, parent: parent, cloud: fixture.cloud)
        await sending.value
        let posts = probe.posts(to: "/api/library/books/cloud-book/chat")
        XCTAssertEqual(posts.count, 1); XCTAssertEqual(posts.first?.json["text"] as? String, item.text)
        XCTAssertEqual(tools.question, "A newer draft written during generation"); XCTAssertEqual(tools.pendingVoice, voice)
        XCTAssertEqual(tools.turns.last?.followUpSuggestions.count, 3)
        let flushed = await tools.flushConversationDraft(); XCTAssertTrue(flushed)
        let restored = ReaderCloudTools(); await restored.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        XCTAssertEqual(restored.question, tools.question); XCTAssertEqual(restored.pendingVoice, voice)
    }

    func testSnapshotConversationNamespaceDoesNotOverwriteRegularDraftAndRetainsActualSources() async throws {
        let fixture = try await fixture(persistCloud: true), probe = ReaderToolsProbe()
        let namespace = "contents-search:" + fixture.session.book.id
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.httpMethod == "GET" { return (200, ["available": true]) }
            XCTAssertEqual(request.url!.path, "/api/library/local-chat")
            let local = body["localBook"] as? [String: Any] ?? [:]
            let ref: [String: Any] = ["bookId": local["bookId"]!, "contentVersion": local["contentVersion"]!, "chapterId": local["chapterId"]!, "passageId": local["passageId"]!, "quote": "A 😀 café", "source": "local-device"]
            return (200, ["id": body["id"]!, "text": body["text"]!, "status": "completed", "answer": ["summary": "A source-backed answer", "sourceRefs": [ref]]])
        }
        ReaderToolsURLProtocol.install(probe)
        let ordinary = ReaderCloudTools(); ordinary.configure(library: fixture.library, localBookID: fixture.session.book.id)
        await ordinary.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        ordinary.question = "Regular unsent question"; let saved = await ordinary.flushConversationDraft(); XCTAssertTrue(saved)
        let search = ReaderCloudTools(); search.configure(library: fixture.library, localBookID: fixture.session.book.id, draftNamespace: namespace)
        await search.loadSnapshotConversation(fixture.session, cloud: fixture.cloud)
        search.question = "Find the source"; await search.prepare("conversation", session: fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(search.turns.last?.sourceRefs?.first?["source"].string, "local-device")
        let regular = ReaderCloudTools(); await regular.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        XCTAssertEqual(regular.question, "Regular unsent question")
        let scoped = try await fixture.library.conversationDraft(bookID: namespace, ownerID: owner); XCTAssertNotNil(scoped)
    }

    func testReadingGuideReusesVersionedCacheWithoutOrdinaryConversation() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let fixture = try await fixture(persistCloud: true), probe = ReaderToolsProbe()
        probe.respond = { request, body in
            if request.url?.path == "/api/account/privacy" { return (200, ["revision": "2026-11-10", "grants": ["readingAI": true, "speech": false, "transcription": false], "deletion": NSNull()]) }
            XCTAssertEqual(request.url!.path, "/api/library/reading-guide"); XCTAssertNil(body["context"])
            return (200, ["guide": ["kind": "leafhour-reading-guide", "schemaVersion": 1, "languageCheckVersion": 1, "id": "guide-fixture", "bookId": "cloud-book", "contentVersion": "source-v1", "sourceKind": "cloud", "locale": "zh-Hans", "origin": "ai", "status": "draft", "scope": "opening-sample", "opening": "开篇讨论有限游戏。", "method": "先比较游戏如何结束。", "readingQuestion": "谁决定游戏结束？", "sampleRanges": [["passageId": "p1", "chapterId": "c1", "charOffset": 0, "charEnd": 8]], "model": "fixture-model", "createdAt": "2026-11-05T00:00:00Z"]])
        }
        ReaderToolsURLProtocol.install(probe)
        let controller = ReadingGuideController(); await controller.prepare(session: fixture.session, library: fixture.library, cloud: fixture.cloud)
        XCTAssertNotNil(controller.guide); XCTAssertEqual(controller.guide?.followUps.count, 3)
        let recreated = ReadingGuideController(); await recreated.prepare(session: fixture.session, library: fixture.library, cloud: fixture.cloud)
        XCTAssertEqual(recreated.guide, controller.guide); XCTAssertEqual(probe.posts(to: "/api/library/reading-guide").count, 1)
    }

    func testVoiceDraftRetainsOriginalAndTranscriptAcrossConversationRecreation() async throws {
        let fixture = try await fixture()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = try OfflineLibrary(root: root, scope: .account(try XCTUnwrap(UUID(uuidString: owner))))
        let source = root.appendingPathComponent("synthetic-voice.caf")
        let bytes = Data("caff-synthetic-retained-voice".utf8)
        try bytes.write(to: source)
        let tools = ReaderCloudTools(), identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        await tools.restoreConversationDraft(identity: identity, library: library)
        try await tools.attachVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: "保留这段转写文字。"))
        let receipt = try XCTUnwrap(tools.pendingVoice)
        XCTAssertEqual(tools.question, "保留这段转写文字。")
        let recreated = ReaderCloudTools()
        await recreated.restoreConversationDraft(identity: identity, library: library)
        XCTAssertEqual(recreated.pendingVoice, receipt)
        XCTAssertEqual(recreated.question, tools.question)
        let url = try await recreated.voiceURL(receipt, cloud: fixture.cloud)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertNil(recreated.consent)
    }
    func testCloudRecognitionFailureCannotSendWrongLanguagePreviewAndSurvivesRelaunch() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { request, _ in
            XCTAssertEqual(request.url!.path, "/api/library/voice-transcription-capabilities")
            return (503, ["error": "识别服务暂不可用"])
        }
        ReaderToolsURLProtocol.install(probe)
        let identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        await tools.restoreConversationDraft(identity: identity, library: fixture.library)
        let source = fixture.session.directory.appendingPathComponent("cloud-recognition-failed.caf")
        let bytes = Data("caff-recoverable-before-network".utf8); try bytes.write(to: source)
        let recording = ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: "incorrect English preview", transcription: ChatVoiceTranscription(originalDraft: "原来的草稿"))
        do { try await tools.attachVoice(recording, cloud: fixture.cloud); XCTFail("Unavailable service must stay recoverable") } catch { }
        XCTAssertFalse(tools.canSubmitVoice)
        XCTAssertEqual(tools.question, "原来的草稿")
        let retained = try XCTUnwrap(tools.pendingVoice)
        let url = try await fixture.library.chatVoiceURL(retained, ownerID: owner)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        let recreated = ReaderCloudTools(); await recreated.restoreConversationDraft(identity: identity, library: fixture.library)
        XCTAssertEqual(recreated.pendingVoice, retained); XCTAssertFalse(recreated.canSubmitVoice)
        XCTAssertEqual(recreated.question, "原来的草稿")
        await recreated.prepareLibraryConversation(ownerID: owner, cloud: fixture.cloud)
        XCTAssertTrue(recreated.turns.isEmpty)
        XCTAssertTrue(probe.posts(to: "/api/library/chat").isEmpty)
    }

    func testFailedQuickCloudTranscriptKeepsSendIntentRecoverableWithoutAutomaticFallback() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { request, _ in
            XCTAssertEqual(request.url!.path, "/api/library/voice-transcription-capabilities")
            return (503, ["error": "识别服务暂不可用"])
        }
        ReaderToolsURLProtocol.install(probe)
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let source = fixture.session.directory.appendingPathComponent("quick-cloud-recognition-failed.caf")
        try Data("caff-recoverable-before-cloud-asr".utf8).write(to: source)
        let recording = ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: "wrong English preview", transcription: ChatVoiceTranscription(originalDraft: ""))
        await tools.submitQuickVoice(recording, context: context, cloud: fixture.cloud, library: fixture.library)
        let draft = try XCTUnwrap(tools.quickVoiceOutbox.first)
        XCTAssertEqual(draft.id, recording.id.uuidString.lowercased())
        XCTAssertEqual(draft.text, ""); XCTAssertEqual(draft.sendAfterRetention, false)
        XCTAssertEqual(draft.transcription?.status, .failed)
        let recreated = ReaderCloudTools(); await recreated.restoreQuickQuestion(fixture.session, cloud: fixture.cloud, library: fixture.library)
        await recreated.sendQuickVoiceDraft(cloud: fixture.cloud, includeRetainedDraft: false)
        XCTAssertTrue(recreated.turns.isEmpty)
        XCTAssertEqual(recreated.quickVoiceOutbox.first?.transcription?.status, .failed)
    }
    func testDoubaoLiveFinalKeepsOriginalAndChineseTextWithoutAnotherRecognition() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { _, _ in
            XCTFail("A verified final live transcript must not call either transcription endpoint again")
            return (500, [:])
        }
        ReaderToolsURLProtocol.install(probe)
        let identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        await tools.restoreConversationDraft(identity: identity, library: fixture.library)
        let source = fixture.session.directory.appendingPathComponent("live-final-original.caf")
        let bytes = Data("caff-synthetic-live-final-original".utf8)
        try bytes.write(to: source)
        var state = ChatVoiceTranscription(originalDraft: "原来的草稿")
        let text = try state.resolve(.init(available: true, text: "请读下一页。", provider: "doubao", model: "volc.seedasr.sauc.duration"), fallback: "")
        let recording = ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: text, transcription: state, ownerID: owner)
        try await tools.attachVoice(recording, cloud: fixture.cloud)
        XCTAssertTrue(tools.canSubmitVoice)
        XCTAssertEqual(tools.question, "原来的草稿\n请读下一页。")
        let receipt = try XCTUnwrap(tools.pendingVoice)
        let retained = try await fixture.library.chatVoiceURL(receipt, ownerID: owner)
        XCTAssertEqual(try Data(contentsOf: retained), bytes)
    }
    func testCloudRecognizedChineseReplacesEnglishPreviewOnlyAfterOriginalUpload() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        await tools.restoreConversationDraft(identity: identity, library: fixture.library)
        let source = fixture.session.directory.appendingPathComponent("synthetic-cloud-recognition.caf")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)); buffer.frameLength = 4800
        for frame in 0..<4800 { buffer.floatChannelData![0][frame] = sin(Float(frame) * 0.1) * 0.25 }
        do { let file = try AVAudioFile(forWriting: source, settings: format.settings); try file.write(from: buffer) }
        var uploaded: [String: Any] = [:], complete = false
        probe.respond = { request, body in
            switch request.url!.lastPathComponent {
            case "voice-transcription-capabilities": return (200, ["available": true])
            case "start": uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]])
            case "complete": complete = true; return (200, uploaded)
            case "transcription":
                XCTAssertTrue(complete, "The original must be uploaded before recognition")
                XCTAssertEqual(body["sourceSha256"] as? String, uploaded["sha256"] as? String)
                let wav = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(body["audio"] as? String)))
                XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
                return (200, ["available": true, "text": "请解释这句话。", "provider": "doubao", "model": "volc.seedasr.sauc.duration"])
            default: XCTFail("Recognition must not submit a Chat turn"); return (500, [:])
            }
        }
        ReaderToolsURLProtocol.install(probe)
        let recording = ChatRecordedVoice(id: UUID(), url: source, durationMs: 100, transcript: "existing draft\nplease enter later", transcription: ChatVoiceTranscription(originalDraft: "existing draft"))
        try await tools.attachVoice(recording, cloud: fixture.cloud)
        XCTAssertEqual(tools.question, "existing draft\n请解释这句话。")
        XCTAssertTrue(tools.canSubmitVoice); XCTAssertNotNil(tools.pendingVoice)
        XCTAssertTrue(tools.turns.isEmpty)
    }

    func testUnconfiguredCloudKeepsAppleRecognitionWithoutUploadingOrSending() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        await tools.restoreConversationDraft(identity: ReaderCloudTools.libraryChatIdentity(ownerID: owner), library: fixture.library)
        probe.respond = { request, _ in
            XCTAssertEqual(request.url!.path, "/api/library/voice-transcription-capabilities")
            return (200, ["available": false])
        }
        ReaderToolsURLProtocol.install(probe)
        let source = fixture.session.directory.appendingPathComponent("unconfigured-cloud.caf")
        try Data("caff-actual-local-preview-original".utf8).write(to: source)
        try await tools.attachVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: "系统实际识别的原话", transcription: ChatVoiceTranscription(originalDraft: "")), cloud: fixture.cloud)
        XCTAssertEqual(tools.question, "系统实际识别的原话"); XCTAssertTrue(tools.canSubmitVoice)
        XCTAssertEqual(tools.pendingVoiceTranscription?.status, .unavailable)
    }

    func testSignOutDuringVoiceCapabilityCheckKeepsOriginalAndCannotSubmitChat() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let identity = ReaderCloudTools.libraryChatIdentity(ownerID: owner)
        await tools.restoreConversationDraft(identity: identity, library: fixture.library)
        let entered = expectation(description: "Recognition capability request in flight"), release = DispatchSemaphore(value: 0)
        probe.respond = { request, _ in
            if request.url!.path == "/api/auth/logout" { return (200, [:]) }
            XCTAssertEqual(request.url!.path, "/api/library/voice-transcription-capabilities")
            entered.fulfill(); _ = release.wait(timeout: .now() + 5)
            return (200, ["available": true])
        }
        ReaderToolsURLProtocol.install(probe)
        let source = fixture.session.directory.appendingPathComponent("signed-out-voice.caf")
        try Data("caff-signed-out-original".utf8).write(to: source)
        let attachment = Task { try await tools.attachVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: "wrong preview", transcription: ChatVoiceTranscription(originalDraft: "旧账号草稿")), cloud: fixture.cloud) }
        await fulfillment(of: [entered], timeout: 3)
        let signOut = Task { await fixture.cloud.signOut() }
        for _ in 0..<100 { if await fixture.cloud.activeAccount() == nil { break }; await Task.yield() }
        let active = await fixture.cloud.activeAccount(); XCTAssertNil(active)
        release.signal(); await signOut.value
        do { try await attachment.value; XCTFail("A retired owner cannot finish recognition") } catch { }
        XCTAssertEqual(tools.question, "旧账号草稿"); XCTAssertFalse(tools.canSubmitVoice)
        let restored = ReaderCloudTools(); await restored.restoreConversationDraft(identity: identity, library: fixture.library)
        XCTAssertEqual(restored.pendingVoice, tools.pendingVoice); XCTAssertFalse(restored.canSubmitVoice)
        XCTAssertTrue(tools.turns.isEmpty); XCTAssertTrue(probe.posts(to: "/api/library/chat").isEmpty)
    }

    func testConcurrentVoiceRetriesTranscribeAndSendOnlyOneFrozenQuestion() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil)), id = UUID()
        let source = fixture.session.directory.appendingPathComponent("concurrent-cloud-voice.caf")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)); buffer.frameLength = 4800
        for frame in 0..<4800 { buffer.floatChannelData![0][frame] = sin(Float(frame) * 0.1) * 0.25 }
        do { let file = try AVAudioFile(forWriting: source, settings: format.settings); try file.write(from: buffer) }
        probe.respond = { _, _ in (503, ["error": "Temporary capability failure"]) }
        ReaderToolsURLProtocol.install(probe)
        await tools.submitQuickVoice(ChatRecordedVoice(id: id, url: source, durationMs: 100, transcript: "wrong preview", transcription: ChatVoiceTranscription(originalDraft: "")), context: context, cloud: fixture.cloud, library: fixture.library)
        var uploaded: [String: Any] = [:]
        let transcriptionPath = "/api/library/chat-voice/" + id.uuidString.lowercased() + "/transcription", chatPath = "/api/library/books/cloud-book/chat"
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/library/voice-transcription-capabilities" { return (200, ["available": true]) }
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path.hasSuffix("/start") { uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]]) }
            if request.url!.path.hasSuffix("/complete") { return (200, uploaded) }
            if request.url!.path == transcriptionPath { return (200, ["available": true, "text": "解释这段原文。", "provider": "doubao", "model": "volc.seedasr.sauc.duration"]) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": []]) }
            XCTAssertEqual(request.url!.path, chatPath); XCTAssertEqual(body["id"] as? String, id.uuidString.lowercased())
            XCTAssertEqual(body["text"] as? String, "解释这段原文。")
            return (200, ["id": body["id"]!, "text": body["text"]!, "voice": body["voice"]!, "status": "completed", "answer": ["summary": "One answer"]])
        }
        let first = Task { await tools.sendQueuedVoice(id.uuidString.lowercased(), cloud: fixture.cloud) }
        let second = Task { await tools.sendQueuedVoice(id.uuidString.lowercased(), cloud: fixture.cloud) }
        await first.value; await second.value
        XCTAssertEqual(probe.posts(to: transcriptionPath).count, 1)
        XCTAssertEqual(probe.posts(to: chatPath).count, 1)
        XCTAssertEqual(tools.turns.first?.id, id.uuidString.lowercased()); XCTAssertTrue(tools.quickVoiceOutbox.isEmpty)
    }
    func testInterruptedCaptureRecoveryNeverUpgradesRetentionIntoSending() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { _, _ in XCTFail("Retry retention must not submit an interrupted voice"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let source = fixture.session.directory.appendingPathComponent("retain-only.caf")
        try Data("caff-interrupted-retain-only".utf8).write(to: source)
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: "Do not send automatically"), context: context, cloud: nil, library: fixture.library, send: false)
        let restored = ReaderCloudTools()
        await restored.restoreQuickQuestion(fixture.session, cloud: fixture.cloud, library: fixture.library)
        XCTAssertNotNil(restored.pendingQuickRecording)
        await restored.retryQuickRecording(cloud: fixture.cloud)
        XCTAssertNil(restored.pendingQuickRecording)
        XCTAssertNotNil(restored.quickVoiceDraft, "Retaining succeeds and exposes the explicit send action")
        XCTAssertTrue(restored.turns.isEmpty)
        XCTAssertNil(restored.retry)
    }

    func testRetainedCaptureCanRetryTheSameDraftAfterAWriteFailure() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { _, _ in XCTFail("Retaining a voice is not a model submission"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        await tools.restoreQuickQuestion(fixture.session, cloud: fixture.cloud, library: fixture.library)
        let initialSaved = await tools.flushConversationDraft(); XCTAssertTrue(initialSaved)
        let profile = fixture.session.directory.deletingLastPathComponent().deletingLastPathComponent()
        let draft = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: profile, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("chat-") && $0.pathExtension == "json" })
        let backup = profile.appendingPathComponent("draft-write-failure-backup.json")
        try FileManager.default.moveItem(at: draft, to: backup)
        try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: false)
        let source = fixture.session.directory.appendingPathComponent("retry-retention.caf")
        try Data("caff-draft-write-failure".utf8).write(to: source)
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1000, transcript: "Retain this text"), context: context, cloud: fixture.cloud, library: fixture.library, send: false)
        XCTAssertNotNil(tools.pendingQuickRecording); XCTAssertNotNil(tools.quickVoiceDraft); XCTAssertNotNil(tools.draftError)
        let voice = try XCTUnwrap(tools.quickVoiceDraft?.voice)
        let retained = try await fixture.library.chatVoiceURL(voice, ownerID: owner)
        try FileManager.default.removeItem(at: retained)
        try FileManager.default.removeItem(at: draft)
        try FileManager.default.moveItem(at: backup, to: draft)
        await tools.retryQuickRecording(cloud: fixture.cloud)
        XCTAssertNil(tools.pendingQuickRecording, "The same retained capture must be able to finish saving")
        XCTAssertNil(tools.draftError)
        XCTAssertEqual(tools.quickVoiceDraft?.text, "Retain this text")
        let recovered = try await fixture.library.chatVoiceURL(voice, ownerID: owner)
        XCTAssertEqual(try Data(contentsOf: recovered), Data("caff-draft-write-failure".utf8))
        XCTAssertTrue(tools.turns.isEmpty)
    }

    func testFinishedQuickVoiceRemainsIndexedAfterAuthFailureAndRelaunch() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { _, _ in XCTFail("Recovery must not send or load a model request"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let original = fixture.session.directory.appendingPathComponent("auth-interrupted.caf")
        try Data("caff-auth-interrupted-original".utf8).write(to: original)
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: original, durationMs: 1000, transcript: "Keep this voice"), context: context, cloud: nil, library: fixture.library)
        XCTAssertEqual(tools.pendingQuickRecording?.recording.transcript, "Keep this voice")
        XCTAssertFalse(tools.canStartQuickQuestion)
        XCTAssertEqual(tools.quickQuestionStatus, .attention)
        let recreated = ReaderCloudTools()
        await recreated.restoreQuickQuestion(fixture.session, cloud: fixture.cloud, library: fixture.library)
        let pending = try XCTUnwrap(recreated.pendingQuickRecording)
        XCTAssertEqual(pending.recording.transcript, "Keep this voice")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.recording.url.path))
        XCTAssertEqual(pending.context.book.chapters, fixture.session.book.chapters)
        await recreated.discardQuickRecording()
        XCTAssertNil(recreated.pendingQuickRecording)
    }

    func testQuickVoiceUsesFrozenQuotePreservesComposerAndRestoresUnreadTarget() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let source = fixture.session.directory.appendingPathComponent("quick-original.caf")
        try Data("caff-synthetic-quick-original".utf8).write(to: source)
        let selected = SelectedQuote(anchor: .init(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id), text: fixture.passage.text)
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: selected))
        var uploaded: [String: Any] = [:]
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path.hasSuffix("/start") { uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]]) }
            if request.url!.path.hasSuffix("/complete") { return (200, uploaded) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": []]) }
            XCTAssertEqual(body["text"] as? String, "Explain this original")
            XCTAssertEqual(body["passageId"] as? String, context.passageID)
            XCTAssertNotNil(body["voice"])
            XCTAssertNil(body["replyTo"], "A quick voice must not borrow an unrelated draft reference")
            return (200, ["id": body["id"]!, "text": body["text"]!, "contentVersion": "source-v1", "voice": body["voice"]!, "status": "completed", "answer": ["summary": "The saved quick answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        tools.question = "My unsent draft"
        tools.pendingMessageReference = ReaderMessageReference(turnId: "earlier", role: "user", text: "Unsent reference")
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: "Explain this original"), context: context, cloud: fixture.cloud, library: fixture.library)
        XCTAssertNil(tools.error)
        XCTAssertEqual(tools.question, "My unsent draft")
        XCTAssertEqual(tools.pendingMessageReference?.turnId, "earlier")
        XCTAssertEqual(tools.quickQuestionStatus, .ready)
        let target = try XCTUnwrap(tools.quickTargetID)
        XCTAssertEqual(tools.turns.first { $0.id == target }?.answer, "The saved quick answer")
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        XCTAssertEqual(restored.quickTargetID, target)
        XCTAssertEqual(restored.quickQuestionStatus, .ready)
        restored.markQuickAnswerRead(target)
        let readSaved = await restored.flushConversationDraft(); XCTAssertTrue(readSaved)
        let read = ReaderCloudTools()
        await read.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        XCTAssertEqual(read.quickQuestionStatus, .idle)
    }

    func testImplicitVoicePositionKeepsSourceContextWithoutInventingAUserQuotation() async throws {
        let fixture = try await fixture(persistCloud: true)
        let position = SelectedQuote(anchor: .init(chapterID: fixture.session.chapter.id, passageID: fixture.passage.id), text: fixture.passage.text)
        let implicit = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: position, includeQuote: false))
        XCTAssertEqual(implicit.passageID, position.anchor.passageID)
        XCTAssertEqual(implicit.original, fixture.passage.text)
        XCTAssertNil(implicit.quote)
        let explicit = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: position))
        XCTAssertEqual(explicit.quote, position)
    }

    func testVoiceReleasedDuringAnAnswerSurvivesRelaunchAndSendsWithoutAnEditor() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        tools.generating = true
        probe.respond = { _, _ in XCTFail("A queued voice waits for the current answer"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        for words in ["First spoken question", "Second spoken question"] {
            let source = fixture.session.directory.appendingPathComponent(UUID().uuidString + ".caf")
            try Data("caff-synthetic-queued-original".utf8).write(to: source)
            await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: words), context: context, cloud: fixture.cloud, library: fixture.library)
            XCTAssertNil(tools.quickVoiceDraft, "A released message belongs in Chat, not a supplementary-text editor")
            XCTAssertTrue(tools.canStartQuickQuestion)
        }
        let queueSaved = await tools.flushConversationDraft(); XCTAssertTrue(queueSaved)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        var sent: [String] = [], uploaded: [String: Any] = [:], savedTurns: [[String: Any]] = []
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path.hasSuffix("/start") { uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]]) }
            if request.url!.path.hasSuffix("/complete") { return (200, uploaded) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": savedTurns]) }
            sent.append(body["text"] as? String ?? "")
            let turn: [String: Any] = ["id": body["id"]!, "text": body["text"]!, "contentVersion": "source-v1", "voice": body["voice"]!, "status": "completed", "answer": ["summary": "Synthetic answer"]]
            savedTurns.append(turn); return (200, turn)
        }
        await restored.sendQuickVoiceDraft(cloud: fixture.cloud)
        await restored.sendQuickVoiceDraft(cloud: fixture.cloud)
        XCTAssertEqual(sent, ["First spoken question", "Second spoken question"], "Restore and repeated drains must submit each released message once, in order")
        XCTAssertEqual(restored.turns.count, 2)
        XCTAssertEqual(restored.quickQuestionStatus, .ready)
    }

    func testRejectedVoiceStaysRecoverableAfterHistoryReloadAndRetriesWithTheSameID() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil)), id = UUID()
        let source = fixture.session.directory.appendingPathComponent("rejected-voice.caf")
        try Data("caff-synthetic-rejected-original".utf8).write(to: source)
        var reject = true, submitted: [String] = [], uploaded: [String: Any] = [:]
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path.hasSuffix("/start") { uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]]) }
            if request.url!.path.hasSuffix("/complete") { return (200, uploaded) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": []]) }
            submitted.append(body["id"] as? String ?? "")
            if reject { return (403, ["error": "Synthetic rejection before generation"]) }
            return (200, ["id": body["id"]!, "text": body["text"]!, "voice": body["voice"]!, "status": "completed", "answer": ["summary": "Recovered answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        await tools.submitQuickVoice(ChatRecordedVoice(id: id, url: source, durationMs: 1200, transcript: "Keep this rejected question"), context: context, cloud: fixture.cloud, library: fixture.library)
        XCTAssertEqual(submitted, [id.uuidString.lowercased()])
        XCTAssertEqual(tools.quickVoiceOutbox.first?.id, id.uuidString.lowercased(), "A local failed row is not a server receipt")
        await tools.loadConversation(fixture.session, cloud: fixture.cloud)
        XCTAssertEqual(tools.queuedVoiceMessages.first?.text, "Keep this rejected question", "History reload cannot erase an unsent message")
        reject = false
        await tools.sendQueuedVoice(id.uuidString.lowercased(), cloud: fixture.cloud)
        XCTAssertEqual(submitted, [id.uuidString.lowercased(), id.uuidString.lowercased()])
        XCTAssertEqual(tools.turns.last?.answer, "Recovered answer")
    }

    func testFinishingHistoryLoadWakesAnAlreadyReleasedVoice() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let source = fixture.session.directory.appendingPathComponent("loading-voice.caf")
        try Data("caff-synthetic-loading-original".utf8).write(to: source)
        let sent = expectation(description: "Queued question sent after loading")
        var uploaded: [String: Any] = [:]
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path.hasSuffix("/start") { uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]]) }
            if request.url!.path.hasSuffix("/complete") { return (200, uploaded) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": []]) }
            sent.fulfill(); return (200, ["id": body["id"]!, "text": body["text"]!, "voice": body["voice"]!, "status": "completed", "answer": ["summary": "Synthetic answer"]])
        }
        ReaderToolsURLProtocol.install(probe)
        tools.loading = true
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: "Send after load"), context: context, cloud: fixture.cloud, library: fixture.library)
        tools.loading = false
        await fulfillment(of: [sent], timeout: 3)
        for _ in 0..<40 { await Task.yield() }
    }

    func testRestoredQueueRecognizesAServerReceiptWithoutSubmittingAgain() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil)), id = UUID()
        let source = fixture.session.directory.appendingPathComponent("accepted-voice.caf")
        try Data("caff-synthetic-accepted-original".utf8).write(to: source)
        tools.generating = true
        await tools.submitQuickVoice(ChatRecordedVoice(id: id, url: source, durationMs: 1200, transcript: "Already accepted"), context: context, cloud: fixture.cloud, library: fixture.library)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        let draft = try XCTUnwrap(restored.quickVoiceOutbox.first)
        let voice = try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.voice))
        var correctReceipt = false
        probe.respond = { request, _ in
            if request.httpMethod != "GET" { XCTFail("The server already owns this request ID; do not rebuild or upload it"); return (409, [:]) }
            let turn: [String: Any] = ["id": draft.id, "text": correctReceipt ? draft.text : "Different spoken question",
                "origin": "user", "passageId": draft.context.passageID, "contentVersion": draft.context.identity.contentVersion,
                "voice": voice, "status": "completed", "answer": ["summary": "Already saved answer"]]
            return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 9], "turns": [turn]])
        }
        ReaderToolsURLProtocol.install(probe)
        await restored.sendQuickVoiceDraft(cloud: fixture.cloud)
        XCTAssertEqual(restored.quickVoiceOutbox.first?.id, draft.id, "An unrelated receipt must not consume the retained voice")
        XCTAssertNil(restored.turns.last?.answer)
        correctReceipt = true
        await restored.sendQueuedVoice(draft.id, cloud: fixture.cloud)
        XCTAssertEqual(restored.turns.last?.answer, "Already saved answer")
        XCTAssertTrue(restored.quickVoiceOutbox.isEmpty)
    }

    func testInvalidBookCannotAutomaticallyDrainARestoredVoice() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let source = fixture.session.directory.appendingPathComponent("invalid-book-voice.caf")
        try Data("caff-synthetic-invalid-source".utf8).write(to: source)
        tools.generating = true
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: "Do not submit invalid source"), context: context, cloud: fixture.cloud, library: fixture.library)
        fixture.session.failPackageVerification("Synthetic source verification failure")
        probe.respond = { _, _ in XCTFail("Source verification must gate queued model work"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        let restored = ReaderCloudTools()
        await restored.restoreQuickQuestion(fixture.session, cloud: fixture.cloud, library: fixture.library)
        await restored.sendQuickVoiceDraft(cloud: fixture.cloud, includeRetainedDraft: false)
        XCTAssertFalse(restored.quickVoiceOutbox.isEmpty)
    }

    func testAnOldSourceQueueCannotBlockANewVoiceFromTheCurrentVersion() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        var context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let old = fixture.session.directory.appendingPathComponent("old-source-voice.caf")
        try Data("caff-synthetic-old-source".utf8).write(to: old)
        tools.generating = true
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: old, durationMs: 1200, transcript: "Old source question"), context: context, cloud: fixture.cloud, library: fixture.library)
        let restored = ReaderCloudTools()
        let identity = CloudBookIdentity(ownerID: owner, bookID: "cloud-book", contentVersion: "source-v2", sourceFormat: "txt")
        await restored.restoreConversationDraft(identity: identity, library: fixture.library)
        probe.respond = { _, _ in XCTFail("Do not submit an older source"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        await restored.sendQuickVoiceDraft(cloud: fixture.cloud)
        var uploaded: [String: Any] = [:], questions: [String] = []
        probe.respond = { [self] request, body in
            if request.url!.path == "/api/auth/session" { return (200, metadata(enabled: false)) }
            if request.url!.path.hasSuffix("/start") { uploaded = body; return (200, ["count": 1, "partBytes": 2097152, "received": [0]]) }
            if request.url!.path.hasSuffix("/complete") { return (200, uploaded) }
            if request.httpMethod == "GET" { return (200, ["bookId": "cloud-book", "available": true, "scope": ["mode": "book", "revision": 0], "turns": []]) }
            questions.append(body["text"] as? String ?? "")
            XCTAssertEqual(body["contentVersion"] as? String, "source-v2")
            return (200, ["id": body["id"]!, "text": body["text"]!, "voice": body["voice"]!, "status": "completed", "answer": ["summary": "Current source answer"]])
        }
        context.book.cloud = identity
        let current = fixture.session.directory.appendingPathComponent("current-source-voice.caf")
        try Data("caff-synthetic-current-source".utf8).write(to: current)
        await restored.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: current, durationMs: 1200, transcript: "Current source question"), context: context, cloud: fixture.cloud, library: fixture.library)
        XCTAssertEqual(questions, ["Current source question"])
        XCTAssertEqual(restored.quickVoiceOutbox.first?.text, "Old source question", "An obsolete source must remain retained without blocking new input")
    }

    func testOlderUnrecognizedVoiceDoesNotHideANewerSavedAnswer() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools()
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        let source = fixture.session.directory.appendingPathComponent("unrecognized-voice.caf")
        try Data("caff-synthetic-unrecognized-original".utf8).write(to: source)
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: ""), context: context, cloud: fixture.cloud, library: fixture.library, send: false)
        XCTAssertTrue(tools.canStartQuickQuestion)
        tools.quickTargetID = "newer-answer"
        tools.turns = [ReaderConversationTurn(id: "newer-answer", question: "A newer question", answer: "A saved answer", status: "completed")]
        XCTAssertEqual(tools.quickQuestionStatus, .ready)
        XCTAssertNotNil(tools.quickVoiceDraft, "Acknowledging a later answer must not delete an earlier original")
    }

    func testInterruptedQuickVoiceRetainsSeparateDraftWithoutNetworkSubmission() async throws {
        let fixture = try await fixture(persistCloud: true), tools = ReaderCloudTools(), probe = ReaderToolsProbe()
        probe.respond = { _, _ in XCTFail("Retaining an interrupted recording must not submit or load a model request"); return (500, [:]) }
        ReaderToolsURLProtocol.install(probe)
        let source = fixture.session.directory.appendingPathComponent("interrupted.caf")
        try Data("caff-synthetic-interrupted".utf8).write(to: source)
        let context = try XCTUnwrap(ReaderQuickQuestionContext(session: fixture.session, quote: nil))
        tools.question = "Existing text"
        await tools.submitQuickVoice(ChatRecordedVoice(id: UUID(), url: source, durationMs: 1200, transcript: ""), context: context, cloud: fixture.cloud, library: fixture.library, send: false)
        XCTAssertEqual(tools.question, "Existing text")
        XCTAssertNotNil(tools.quickVoiceDraft)
        XCTAssertEqual(tools.quickQuestionStatus, .attention)
        let saved = await tools.flushConversationDraft(); XCTAssertTrue(saved)
        let restored = ReaderCloudTools()
        await restored.restoreConversationDraft(identity: try XCTUnwrap(fixture.session.book.cloud), library: fixture.library)
        XCTAssertNotNil(restored.quickVoiceDraft)
        let receipt = try XCTUnwrap(restored.quickVoiceDraft?.voice)
        let retained = try await fixture.library.chatVoiceURL(receipt, ownerID: owner)
        XCTAssertNoThrow(try Data(contentsOf: retained))
    }

}

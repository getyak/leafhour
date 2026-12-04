import Foundation
import LeafhourCore
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopConversationRetryTests: XCTestCase {
    func testRejectedQuoteIsReplacedWithoutChangingTheQuestionIdentity() async throws {
        let (conversation, root) = try await makeConversation()
        defer { try? FileManager.default.removeItem(at: root) }
        let passage = try XCTUnwrap(conversation.session?.chapter.passages.first)
        let turn = DesktopTurn(id: "question-one", engine: .leafhour, question: "What does this mean?", passageID: passage.id,
                               request: Data(#"{"id":"question-one","billing":{"quoteId":"expired","idempotencyKey":"question-one"}}"#.utf8))
        conversation.turns = [turn]
        conversation.retry(turn)
        try await waitForReply(conversation)
        let rejected = try XCTUnwrap(conversation.turns.first)
        XCTAssertNotNil(rejected.error)
        XCTAssertNil(rejected.request)
        XCTAssertEqual(rejected.id, turn.id)

        conversation.retry(rejected)
        try await waitForReply(conversation)
        let recovered = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(conversation.turns.count, 1)
        XCTAssertEqual(recovered.id, turn.id)
        XCTAssertEqual(recovered.answer, "A fresh quote funded this answer.", recovered.error ?? "")
    }

    func testCancelBeforeTurnIsVisibleKeepsTheRequestForRecovery() async throws {
        let (conversation, root) = try await makeConversation()
        defer { try? FileManager.default.removeItem(at: root) }
        let passage = try XCTUnwrap(conversation.session?.chapter.passages.first)
        let turn = DesktopTurn(id: "question-to-stop", engine: .leafhour, question: "What happens next?", passageID: passage.id,
                               request: Data(#"{"id":"question-to-stop"}"#.utf8))
        conversation.turns = [turn]
        conversation.retry(turn)
        var observed = false
        for _ in 0..<100 {
            if RetryProtocol.stopRecoveryStarted.wait(timeout: .now()) == .success { observed = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(observed)
        await conversation.stop()
        let stopped = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(stopped.request, turn.request)
        XCTAssertTrue(stopped.error?.contains("couldn’t confirm") == true)
    }

    func testSwitchingPassagesKeepsTheDraftAndSubmitsTheLatestPassage() async throws {
        let first = "The ferry crossed the river."
        let second = "They followed the lanterns up the hill."
        let (conversation, root) = try await makeConversation(source: first + "\n\n" + second)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try XCTUnwrap(conversation.session)
        let passages = session.chapter.passages
        XCTAssertEqual(passages.count, 2)
        let firstPassage = try XCTUnwrap(passages.first)
        let secondPassage = try XCTUnwrap(passages.last)
        let firstAnchor = ReadingAnchor(chapterID: session.chapter.id, passageID: firstPassage.id)
        let secondAnchor = ReadingAnchor(chapterID: session.chapter.id, passageID: secondPassage.id)
        let readingPosition = session.currentAnchor
        let question = "Ask about the selected paragraph."
        XCTAssertTrue(conversation.attachSentence(firstAnchor, quote: first))
        conversation.draft = question

        conversation.attachPassage(secondAnchor)
        XCTAssertEqual(conversation.attachedText, second)
        XCTAssertNil(conversation.attachedSentence)
        XCTAssertEqual(conversation.draft, question)
        XCTAssertEqual(session.currentAnchor, readingPosition)
        conversation.send()
        try await waitForReply(conversation)

        let completed = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(completed.passageID, secondAnchor.passageID)
        XCTAssertEqual(completed.answer, "The selected paragraph reached the reading agent.", completed.error ?? "")
        XCTAssertEqual(conversation.quotedText(for: completed), second)
        XCTAssertNil(conversation.attachment)
        let reopened = DesktopConversation(session: session,
                                           cloud: CloudLibraryClient(baseURL: URL(string: "https://billing-retry.invalid")!),
                                           settings: conversation.settings, ownerID: nil)
        XCTAssertEqual(reopened.quotedText(for: try XCTUnwrap(reopened.turns.first)), second)
    }

    func testSentenceAttachmentPersistsAndUsesItsOriginalUTF16Range() async throws {
        let selected = "A sentence worth asking about."
        let prefix = "🎯 Read this first. "
        let (conversation, root) = try await makeConversation(source: prefix + selected + " And one after.")
        defer { try? FileManager.default.removeItem(at: root) }
        let passage = try XCTUnwrap(conversation.session?.chapter.passages.first)
        let anchor = ReadingAnchor(chapterID: try XCTUnwrap(conversation.session?.chapter.id), passageID: passage.id,
                                   characterOffset: prefix.unicodeScalars.count)
        XCTAssertFalse(conversation.attachSentence(anchor, quote: "A different sentence."))
        XCTAssertTrue(conversation.attachSentence(anchor, quote: selected))
        XCTAssertEqual(conversation.attachedText, selected)
        conversation.draft = "Explain the sentence."
        conversation.persist()
        let reopened = DesktopConversation(session: try XCTUnwrap(conversation.session),
                                           cloud: CloudLibraryClient(baseURL: URL(string: "https://billing-retry.invalid")!),
                                           settings: conversation.settings, ownerID: nil)
        XCTAssertEqual(reopened.attachment, anchor)
        XCTAssertEqual(reopened.attachedText, selected)
        XCTAssertEqual(reopened.draft, "Explain the sentence.")

        conversation.send()
        try await waitForReply(conversation)
        let completed = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(completed.answer, "This answer has an exact source sentence.", completed.error ?? "")
        XCTAssertEqual(completed.question, "Explain the sentence.")
        XCTAssertEqual(completed.sentence?.text, selected)
        XCTAssertNil(conversation.attachment)
    }

    func testSentenceReplyWithAnIncorrectQuoteKeepsTheSubmittedRequest() async throws {
        let selected = "A sentence worth asking about."
        let (conversation, root) = try await makeConversation(source: selected)
        defer { try? FileManager.default.removeItem(at: root) }
        let passage = try XCTUnwrap(conversation.session?.chapter.passages.first)
        let anchor = ReadingAnchor(chapterID: try XCTUnwrap(conversation.session?.chapter.id), passageID: passage.id)
        XCTAssertTrue(conversation.attachSentence(anchor, quote: selected))
        conversation.draft = "Mismatched quote."
        conversation.send()
        try await waitForReply(conversation)
        let interrupted = try XCTUnwrap(conversation.turns.first)
        XCTAssertNotNil(interrupted.request)
        XCTAssertNotNil(interrupted.error)
        XCTAssertEqual(interrupted.answer, "")
        XCTAssertEqual(interrupted.sentence?.text, selected)
    }

    func testRejectedLocalConnectionLeavesTheTurnAndCannotBeRetriedUntilConnected() async throws {
        let (conversation, root) = try await makeConversation()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("fixture-codex")
        try Data("""
        #!/bin/sh
        if [ "$(/bin/cat)" = 'Leafhour connection test. Reply with OK.' ]; then
            printf '%s\n' '{"type":"item.completed","item":{"type":"agent_message","text":"OK"}}'
            exit 0
        fi
        printf '%s\n' 'Error: 401 unauthorized' >&2
        exit 1
        """.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        conversation.settings.paths[Harness.codex.id] = executable.path
        await conversation.settings.connect(.codex)
        conversation.settings.selected = .codex
        conversation.draft = "A local reading question."
        conversation.send()
        try await waitForReply(conversation)

        let failure = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(failure.engine, .codex)
        XCTAssertEqual(failure.question, "A local reading question.")
        XCTAssertNotNil(failure.error)
        XCTAssertEqual(conversation.settings.selected, .leafhour)
        XCTAssertEqual(conversation.settings.availableEngines, [.leafhour])
        XCTAssertFalse(conversation.canRetry(failure))
        conversation.retry(failure)
        XCTAssertNil(conversation.activeID)
        XCTAssertEqual(conversation.turns.first?.error, failure.error)
    }

    private func makeConversation(source: String = "A sentence worth reading.") async throws -> (DesktopConversation, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let original = root.appendingPathComponent("fixture.txt")
        try Data(source.utf8).write(to: original)
        let library = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await library.importFile(original)
        let session = try await ReaderSession(book: book, state: library.state(book.id), original: original,
                                              directory: library.bookDirectory(book.id), library: library)
        let owner = RetryProtocol.owner
        let account = CloudAccount(id: owner, email: "reader@example.invalid", displayName: nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RetryProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://billing-retry.invalid")!,
                                       credential: CloudCredential(account: account, token: "fixture-session"),
                                       configuration: configuration)
        let suite = "leafhour-retry-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let conversation = DesktopConversation(session: session, cloud: cloud, settings: AgentSettings(defaults: defaults), ownerID: owner)
        return (conversation, root)
    }

    private func waitForReply(_ conversation: DesktopConversation) async throws {
        for _ in 0..<100 where conversation.activeID != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(conversation.activeID)
    }
}

private final class RetryProtocol: URLProtocol {
    static let owner = "60000000-0000-4000-8000-000000001002"
    static let stopRecoveryStarted = DispatchSemaphore(value: 0)

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "billing-retry.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
        let input = requestBody().flatMap { try? CloudJSON.decode($0) } ?? .null
        let response: (Int, CloudJSON)
        switch url.path {
        case "/api/account/privacy":
            response = (200, .object(["revision": .string(AccountPrivacy.currentRevision), "stateVersion": .number(1), "grants": .object([
                "readingAI": .bool(true), "speech": .bool(false), "transcription": .bool(false)
            ])]))
        case "/api/auth/session":
            response = (200, .object(["user": .object(["id": .string(Self.owner)]), "billing": .object([
                "enabled": .bool(true), "mode": .string("test"), "unitsPerPoint": .number(1_000_000),
                "prices": .object(["conversation": .number(4_000_000)])
            ])]))
        case "/api/billing/quotes":
            let intent = input["input"]
            response = (200, .object(["id": .string("fresh"), "ownerId": .string(Self.owner),
                "action": .string("conversation"), "units": .number(4_000_000),
                "scope": .object(["requestId": intent["id"], "bookId": input["bookId"],
                                  "passageId": intent["passageId"], "contentVersion": intent["contentVersion"]])
            ]))
        case "/api/library/local-chat" where input["quote"] != .null:
            let mismatched = input["text"].string == "Mismatched quote."
            let part = input["quote"]["parts"].array.first
            let selected = "A sentence worth asking about."
            let start = mismatched ? 0 : "🎯 Read this first. ".utf16.count
            XCTAssertEqual(input["quote"]["kind"].string, "leafhour-reading-quote")
            XCTAssertEqual(input["quote"]["bookId"], input["localBook"]["bookId"])
            XCTAssertEqual(input["quote"]["chapterId"], input["localBook"]["chapterId"])
            XCTAssertEqual(part?["passageId"], input["passageId"])
            XCTAssertEqual(part?["layer"].string, "original")
            XCTAssertEqual(part?["text"].string, selected)
            XCTAssertEqual(part?["start"].number, Double(start))
            XCTAssertEqual(part?["end"].number, Double(start + selected.utf16.count))
            response = (200, .object(["id": input["id"], "contentVersion": input["contentVersion"],
                                    "passageId": input["passageId"], "text": input["text"],
                                    "quote": mismatched ? .null : input["quote"], "status": .string("completed"),
                                    "answer": .object(["summary": .string("This answer has an exact source sentence.")])]))
        case "/api/library/local-chat" where input["text"].string == "Ask about the selected paragraph.":
            XCTAssertEqual(input["localBook"]["original"].string, "They followed the lanterns up the hill.")
            XCTAssertEqual(input["localBook"]["passageId"], input["passageId"])
            response = (200, .object(["id": input["id"], "contentVersion": input["contentVersion"],
                                    "passageId": input["passageId"], "text": input["text"], "status": .string("completed"),
                                    "answer": .object(["summary": .string("The selected paragraph reached the reading agent.")])]))
        case "/api/library/local-chat" where input["billing"]["quoteId"].string == "fresh":
            XCTAssertEqual(input["billing"]["idempotencyKey"].string, "question-one")
            response = (200, .object(["id": input["id"], "contentVersion": input["contentVersion"], "status": .string("completed"),
                                    "answer": .object(["summary": .string("A fresh quote funded this answer.")])]))
        case "/api/library/local-chat":
            response = (409, .object(["error": .string("Expired quote"), "billingOperation": .object(["status": .string("not_started")])]))
        case "/api/library/local-chat/question-to-stop":
            Self.stopRecoveryStarted.signal()
            response = (200, .object(["turn": .object(["id": .string("question-to-stop"), "status": .string("running")])]))
        default:
            response = (404, .object(["error": .string("No original turn")]))
        }
        guard let http = HTTPURLResponse(url: url, statusCode: response.0, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": "application/json"]),
              let data = try? JSONEncoder().encode(response.1) else { return }
        client.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: data)
        client.urlProtocolDidFinishLoading(self)
    }

    private func requestBody() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { return data }
            if count < 0 { return nil }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}

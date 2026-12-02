import Foundation
import LeafhourCore
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopReadingFlowTests: XCTestCase {
    func testUnsentConversationAndItsPassageRecoverWithoutClosingTheWindow() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("draft-fixture.md")
        try Data("# River\n\nThe ferry crossed the river.\n\n# Hill\n\nThey followed the lanterns up the hill.".utf8).write(to: original)
        let store = try OfflineLibrary(root: directory.appendingPathComponent("library"), scope: .device)
        let book = try await store.importFile(original)
        let bookDirectory = try await store.bookDirectory(book.id)
        let session = ReaderSession(book: book, state: try await store.state(book.id), original: original,
                                    directory: bookDirectory, library: store)
        let otherChapter = try XCTUnwrap(book.chapters.last)
        let passage = try XCTUnwrap(otherChapter.passages.last)
        let attachment = ReadingAnchor(chapterID: otherChapter.id, passageID: passage.id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-test-" + UUID().uuidString))
        let settings = AgentSettings(defaults: defaults)
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://draft-fixture.invalid")!)

        let opened = DesktopConversation(session: session, cloud: cloud, settings: settings, ownerID: nil)
        let draft = "What does the lantern scene tell us? 🚆"
        opened.draft = draft
        opened.attachment = attachment
        let archive = bookDirectory.appendingPathComponent("macos-reading-conversation.json")
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: archive.path) {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path), "Typing should save without closing the pane.")
        let reopened = DesktopConversation(session: session, cloud: cloud, settings: settings, ownerID: nil)
        XCTAssertEqual(reopened.draft, draft)
        XCTAssertEqual(reopened.attachment, attachment)
        XCTAssertEqual(reopened.attachedText, passage.text)
        XCTAssertTrue(reopened.turns.isEmpty)

        reopened.draft = "A later draft without an explicit passage."
        reopened.attachment = nil
        reopened.flushComposer()
        let latest = DesktopConversation(session: session, cloud: cloud, settings: settings, ownerID: nil)
        XCTAssertEqual(latest.draft, reopened.draft)
        XCTAssertNil(latest.attachment)
        XCTAssertTrue(latest.turns.isEmpty)
    }

    func testPasswordLoginCloudShelfOpeningAndResumeAreAccountScoped() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!, configuration: configuration)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-test-" + UUID().uuidString))
        let model = DesktopLibrary(root: directory, cloud: cloud, defaults: defaults)
        await model.start()
        XCTAssertNil(model.account)
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        XCTAssertEqual(model.account?.id, DesktopFlowProtocol.owner)

        let remote = try XCTUnwrap(model.entries.first { $0.remote?.id == "fixture-novel" })
        await model.open(remote)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertEqual(reader.book.cloud?.ownerID, DesktopFlowProtocol.owner)
        XCTAssertEqual(reader.chapter.passages.first?.text, "A brisk passage on the river.")
        let next = try XCTUnwrap(reader.chapter.passages.last)
        let anchor = ReadingAnchor(chapterID: reader.chapter.id, passageID: next.id, characterOffset: 3)
        reader.protectOpeningPosition()
        reader.moved(anchor)
        try await model.closeReader()
        let downloaded = try XCTUnwrap(model.entries.first { $0.remote?.id == "fixture-novel" })
        XCTAssertNotNil(downloaded.local)
        await model.open(downloaded)
        XCTAssertEqual(model.reader?.currentAnchor, anchor)
        let conversation = try XCTUnwrap(model.conversation)
        conversation.settings.selected = .leafhour
        conversation.draft = "What moved the travelers?"
        conversation.send()
        for _ in 0..<100 {
            if conversation.activeID == nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(conversation.activeID)
        let reply = try XCTUnwrap(conversation.turns.last)
        XCTAssertEqual(reply.passageID, "passage-2")
        XCTAssertEqual(reply.answer, "The current carried them onward.", reply.error ?? "")
        XCTAssertEqual(reply.sources.first?.passageID, "passage-2")
        XCTAssertEqual(reply.followUps, ["How does the author describe the river?"])
        try await model.signOut()
        XCTAssertNil(model.reader)
        XCTAssertNil(model.account)
        XCTAssertFalse(model.entries.contains { $0.remote?.id == "fixture-novel" || $0.local?.cloud != nil })
    }

    func testOfflineImportAndNarrationCursorCanCrossChapterBoundaries() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bookURL = directory.appendingPathComponent("fixture.md")
        try Data("# River\n\nFirst paragraph.\n\nSecond paragraph.\n\n# Hill\n\nLast paragraph.".utf8).write(to: bookURL)
        let model = DesktopLibrary(root: directory.appendingPathComponent("library"),
                                   cloud: CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!))
        await model.start()
        await model.importFile(bookURL)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertGreaterThanOrEqual(reader.book.chapters.count, 2)
        let chapter = reader.book.chapters[0]
        let cursor = NarrationCursor(chapter: 0, passage: chapter.passages.count - 1)
        let next = try XCTUnwrap(cursor.moving(1, in: reader.book.chapters))
        XCTAssertEqual(next.chapter, 1)
        XCTAssertEqual(next.moving(-1, in: reader.book.chapters), cursor)
        try await model.closeReader()
        XCTAssertNotNil(model.recentEntry)
    }

    func testRejectedSavedSessionKeepsCachedAccountBooksClosedAndRestoresDeviceShelf() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let privateFile = directory.appendingPathComponent("private-book.md")
        let deviceFile = directory.appendingPathComponent("device-book.md")
        try Data("# Private book\n\nAn account-only paragraph.".utf8).write(to: privateFile)
        try Data("# Device book\n\nAn offline paragraph.".utf8).write(to: deviceFile)
        let owner = try XCTUnwrap(UUID(uuidString: DesktopFlowProtocol.owner))
        let privateLibrary = try OfflineLibrary(root: directory, scope: .account(owner))
        let deviceLibrary = try OfflineLibrary(root: directory, scope: .device)
        let cachedBook = try await privateLibrary.importFile(privateFile)
        let deviceBook = try await deviceLibrary.importFile(deviceFile)
        let account = CloudAccount(id: DesktopFlowProtocol.owner, email: "reader@example.invalid", displayName: nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!,
                                       credential: CloudCredential(account: account, token: "expired-fixture"),
                                       configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        let startup = Task { await model.start() }
        var verifying = false
        for _ in 0..<100 {
            if DesktopFlowProtocol.expiredRestoreStarted.wait(timeout: .now()) == .success {
                verifying = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(verifying)
        XCTAssertFalse(model.entries.contains { $0.local?.id == cachedBook.id })
        await model.open(ShelfEntry(id: cachedBook.id, local: cachedBook, remote: nil))
        XCTAssertNil(model.reader)
        DesktopFlowProtocol.finishExpiredRestore.signal()
        await startup.value

        let signedIn = await cloud.activeAccount()
        XCTAssertNil(signedIn)
        XCTAssertNil(model.account)
        XCTAssertNil(model.reader)
        XCTAssertNil(model.conversation)
        XCTAssertEqual(model.entries.compactMap(\.local?.id), [deviceBook.id])
        let deviceEntry = try XCTUnwrap(model.entries.first)
        await model.open(deviceEntry)
        XCTAssertEqual(model.reader?.book.id, deviceBook.id)
    }

    func testContinueReadingUsesCrossDeviceActivityAndIgnoresAnUntouchedLocalOpening() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://recency-fixture.invalid")!, configuration: configuration)
        let libraryURL = directory.appendingPathComponent("library")
        let model = DesktopLibrary(root: libraryURL, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")

        let file = directory.appendingPathComponent("paper.txt")
        try Data("A passage that was opened on this Mac.".utf8).write(to: file)
        await model.importFile(file)
        let untouched = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertNil(untouched.state.lastActivityAt)
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.remote?.id, "fixture-novel")

        let local = try XCTUnwrap(model.entries.first { $0.remote == nil })
        await model.open(local)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        reader.setReadingVisible(true)
        reader.recordReadingInteraction()
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.id, local.id)

        let second = directory.appendingPathComponent("unread.txt")
        try Data("An unread book opened after the real reading session.".utf8).write(to: second)
        await model.importFile(second)
        let unread = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertNil(unread.state.lastActivityAt)
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.id, local.id)
    }

    func testOverlappingShelfRefreshesShareTheAccountRequest() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        let lock = NSLock()
        var requests = 0
        let requested = expectation(description: "Cloud shelf refresh started")
        let release = DispatchSemaphore(value: 0)
        DesktopFlowProtocol.onShelfRequest = {
            let count = lock.withLock { requests += 1; return requests }
            guard count == 2 else { return nil }
            requested.fulfill()
            return release
        }
        defer { DesktopFlowProtocol.onShelfRequest = nil }
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")

        let first = Task { await model.refresh() }
        await fulfillment(of: [requested], timeout: 3)
        let joined = expectation(description: "Second refresh entered the model")
        let second = Task {
            joined.fulfill()
            await model.refresh()
        }
        await fulfillment(of: [joined], timeout: 3)
        release.signal()
        await first.value
        await second.value

        XCTAssertEqual(lock.withLock { requests }, 2)
        XCTAssertEqual(model.shelf?.books.first?.id, "fixture-novel")
    }

    func testConversationRefreshInterleavesMacAndCloudTurnsWithoutDroppingTheDraft() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://history-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let entry = try XCTUnwrap(model.entries.first)
        await model.open(entry)
        let conversation = try XCTUnwrap(model.conversation)
        let passage = "passage-1"
        conversation.turns = [
            DesktopTurn(id: "legacy-mac", engine: .codex, question: "Older archived question", passageID: passage, answer: "Still available."),
            DesktopTurn(id: "mac-between", engine: .codex, question: "Middle question", passageID: passage,
                        createdAt: ReadingRecency.date("2026-11-02T00:00:00Z"), answer: "A local answer."),
            DesktopTurn(id: "cloud-first", engine: .leafhour, question: "Stale cached copy", passageID: passage),
            DesktopTurn(id: "mac-latest", engine: .codex, question: "Most recent local question", passageID: passage,
                        createdAt: ReadingRecency.date("2026-11-04T00:00:00Z"), answer: "Latest local answer.")
        ]
        conversation.draft = "An unsent follow-up."
        await conversation.updateScope()
        XCTAssertEqual(conversation.turns.map(\.id), ["legacy-mac", "cloud-first", "mac-between", "cloud-later", "mac-latest"])
        XCTAssertEqual(conversation.turns[1].answer, "Read about the river.")
        XCTAssertEqual(conversation.draft, "An unsent follow-up.")
        let reopened = DesktopConversation(session: conversation.session, cloud: cloud, settings: conversation.settings, ownerID: model.account?.id)
        XCTAssertEqual(reopened.turns.map(\.id), conversation.turns.map(\.id))
        XCTAssertEqual(reopened.draft, conversation.draft)
    }

    func testAnInterruptedCloudReplyKeepsTheStreamedTextWithoutConfirmingAnAnswer() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://partial-reply-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first))
        let conversation = try XCTUnwrap(model.conversation)
        conversation.attachment = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2")
        conversation.draft = "What moved the travelers?"
        conversation.send()
        for _ in 0..<100 where conversation.activeID != nil { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertNil(conversation.activeID)
        let stopped = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(stopped.error, "The fixture cut the connection.")
        XCTAssertEqual(stopped.answer, "")
        XCTAssertEqual(stopped.replyText, "The current")
        XCTAssertTrue(stopped.sources.isEmpty)
        XCTAssertTrue(stopped.followUps.isEmpty)
        XCTAssertNotNil(stopped.request)

        let archive = conversation.session.directory.appendingPathComponent("macos-reading-conversation.json")
        let saved = try String(contentsOf: archive, encoding: .utf8)
        XCTAssertTrue(saved.contains("The current"), "The streamed text must survive closing the reading window.")
        let reopened = DesktopConversation(session: conversation.session, cloud: cloud, settings: conversation.settings, ownerID: model.account?.id)
        XCTAssertEqual(reopened.turns.first?.answer, "")
        XCTAssertEqual(reopened.turns.first?.replyText, "The current")
        XCTAssertNotNil(reopened.turns.first?.error)
        XCTAssertEqual(reopened.turns.first?.request, stopped.request)
    }

    func testConversationRecoversOnlyTheMatchingSubmittedQuestionAndKeepsTheNextDraft() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://receipt-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first))
        let conversation = try XCTUnwrap(model.conversation)
        func pending(_ id: String, text: String, scope: Double = 2) throws -> DesktopTurn {
            let request = try CloudJSON.encode([
                "id": .string(id), "text": .string(text), "passageId": .string("passage-1"),
                "contentVersion": .string("v1"), "scopeRevision": .number(scope)
            ])
            return DesktopTurn(id: id, engine: .leafhour, question: text, passageID: "passage-1",
                               error: "The connection dropped.", request: request)
        }
        var matching = try pending("matching", text: "Will this arrive?")
        matching.answer = "Preview stored by an earlier Mac build."
        matching.error = nil
        let changedText = try pending("different-text", text: "My original question")
        let changedScope = try pending("different-scope", text: "Will this arrive?", scope: 3)
        let cancelled = try pending("cancelled", text: "Can I stop this?")
        conversation.turns = [matching, changedText, changedScope, cancelled]
        conversation.draft = "An unsent follow-up."
        conversation.persist()

        let reopened = DesktopConversation(session: conversation.session, cloud: cloud, settings: conversation.settings, ownerID: model.account?.id)
        XCTAssertEqual(reopened.turns.first?.answer, "")
        XCTAssertEqual(reopened.turns.first?.replyText, matching.answer)
        XCTAssertNotNil(reopened.turns.first?.error)
        await reopened.updateScope()

        let byID = Dictionary(uniqueKeysWithValues: reopened.turns.map { ($0.id, $0) })
        XCTAssertEqual(byID.count, 4)
        XCTAssertEqual(byID[matching.id]?.answer, "The saved answer arrived.")
        XCTAssertNil(byID[matching.id]?.partialReply)
        XCTAssertNil(byID[matching.id]?.request)
        XCTAssertNil(byID[matching.id]?.error)
        XCTAssertEqual(byID[changedText.id]?.request, changedText.request)
        XCTAssertEqual(byID[changedText.id]?.question, changedText.question)
        XCTAssertEqual(byID[changedScope.id]?.request, changedScope.request)
        XCTAssertTrue(byID[cancelled.id]?.terminalCloudFailure == true)
        XCTAssertNil(byID[cancelled.id]?.request)
        XCTAssertEqual(reopened.draft, "An unsent follow-up.")
    }

    private func testDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}

private final class DesktopFlowProtocol: URLProtocol {
    static let owner = "60000000-0000-4000-8000-000000001001"
    static var onShelfRequest: (() -> DispatchSemaphore?)?
    static let expiredRestoreStarted = DispatchSemaphore(value: 0)
    static let finishExpiredRestore = DispatchSemaphore(value: 0)
    override class func canInit(with request: URLRequest) -> Bool {
        ["reader-fixture.invalid", "recency-fixture.invalid", "history-fixture.invalid", "receipt-fixture.invalid",
         "partial-reply-fixture.invalid"].contains(request.url?.host ?? "")
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let client else { return }
        var status = 200
        var headers = ["Content-Type": "application/json"]
        let user = #"{"id":"\#(Self.owner)","email":"reader@example.invalid"}"#
        let activity = url.host == "recency-fixture.invalid" ? #","lastReadAt":"2026-10-10T10:00:00Z""# : ""
        let book = #"{"bookId":"fixture-novel","title":"A Novel","author":"R. Reader","contentVersion":"v1","source":{"format":"txt"},"visibility":"public"\#(activity)}"#
        let body: String
        switch url.path {
        case "/api/auth/password":
            XCTAssertEqual(request.httpMethod, "POST")
            headers["Set-Cookie"] = "marginalia_session=isolated-fixture; Path=/; Secure; HttpOnly"
            body = #"{"user":\#(user)}"#
        case "/api/library":
            if let release = Self.onShelfRequest?() { _ = release.wait(timeout: .now() + 5) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "marginalia_session=isolated-fixture")
            body = #"{"user":\#(user),"books":[\#(book)],"kind":"leafhour-account-shelf-v1","archivedBooks":[],"shelf":{"order":["fixture-novel"],"archived":{},"pinned":[],"pinsInitialized":true,"revision":1}}"#
        case "/api/library/books/fixture-novel/native-copy":
            status = 404
            body = #"{"error":"No prepared copy"}"#
        case "/api/library/books/fixture-novel/reading-manifest":
            body = #"{"bookId":"fixture-novel","title":"A Novel","author":"R. Reader","contentVersion":"v1","chapters":[{"id":"chapter-1","title":"The River"}],"source":{"format":"txt"}}"#
        case "/api/library/books/fixture-novel/chapters/chapter-1":
            body = #"{"bookId":"fixture-novel","chapterId":"chapter-1","contentVersion":"v1","sections":[{"chapterId":"chapter-1","paragraphs":[{"id":"passage-1","original":"A brisk passage on the river."},{"id":"passage-2","original":"The river carried them onward."}]}]}"#
        case "/api/library/books/fixture-novel/records":
            body = #"{"bookId":"fixture-novel","contentVersion":"v1","notes":[],"comments":[],"records":{"notes":[],"comments":[]},"revision":0}"#
        case "/api/auth/session":
            if request.value(forHTTPHeaderField: "Cookie") == "marginalia_session=expired-fixture" {
                Self.expiredRestoreStarted.signal()
                _ = Self.finishExpiredRestore.wait(timeout: .now() + 5)
                status = 401
                body = #"{"error":"Expired session"}"#
            } else {
                body = #"{"user":\#(user),"billing":{"enabled":false}}"#
            }
        case "/api/account/privacy":
            body = #"{"revision":"2026-11-10","stateVersion":1,"grants":{"readingAI":true,"speech":false,"transcription":false}}"#
        case "/api/library/books/fixture-novel/chat":
            if url.host == "receipt-fixture.invalid" {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
                body = """
                {"scope":{"mode":"book","revision":2},"available":true,"turns":[
                  {"id":"matching","origin":"user","text":"Will this arrive?","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"completed","answer":{"summary":"The saved answer arrived."}},
                  {"id":"different-text","origin":"user","text":"A different question","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"completed","answer":{"summary":"The wrong answer."}},
                  {"id":"different-scope","origin":"user","text":"Will this arrive?","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"completed","answer":{"summary":"The wrong scope."}},
                  {"id":"cancelled","origin":"user","text":"Can I stop this?","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"cancelled"}
                ]}
                """
            } else if request.httpMethod == "POST" {
                if let payload = requestBody(),
                   let decoded = try? CloudJSON.decode(payload), let id = decoded["id"].string {
                    XCTAssertEqual(decoded["passageId"].string, "passage-2")
                    XCTAssertEqual(decoded["text"].string, "What moved the travelers?")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/x-ndjson")
                    headers["Content-Type"] = "application/x-ndjson"
                    let progress = #"{"type":"progress","id":"\#(id)","sequence":1,"text":"The current"}"#
                    let finish = url.host == "partial-reply-fixture.invalid"
                        ? #"{"type":"error","status":503,"error":"The fixture cut the connection."}"#
                        : #"{"type":"result","turn":{"id":"\#(id)","status":"completed","contentVersion":"v1","answer":{"summary":"The current carried them onward.","sourceRefs":[{"bookId":"fixture-novel","passageId":"passage-2","layer":"original","quote":"The river carried them onward."}],"followUps":[{"text":"How does the author describe the river?"}]}}}"#
                    body = [progress, finish].joined(separator: "\n") + "\n"
                } else {
                    status = 400
                    body = #"{"error":"Expected a reading question body"}"#
                }
            } else if url.host == "history-fixture.invalid" {
                body = """
                {"scope":{"mode":"book","revision":0},"available":true,"turns":[
                  {"id":"cloud-first","text":"Where did I leave off?","contentVersion":"v1","passageId":"passage-1","createdAt":"2026-11-01T00:00:00.000Z","status":"completed","answer":{"summary":"Read about the river."}},
                  {"id":"cloud-later","text":"What is the setting?","contentVersion":"v1","passageId":"passage-1","createdAt":"2026-11-03T00:00:00Z","status":"completed","answer":{"summary":"The next scene is on the river."}},
                  {"id":"old-edition","text":"What was in the old book?","contentVersion":"v0","passageId":"passage-1","createdAt":"2026-11-03T00:00:00Z","status":"completed","answer":{"summary":"This is from another edition."}}
                ]}
                """
            } else {
                body = #"{"scope":{"mode":"book","revision":0},"turns":[],"available":true}"#
            }
        case "/api/auth/logout":
            body = #"{"ok":true}"#
        default:
            status = 404
            body = "{}"
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
    private func requestBody() -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { return output }
            output.append(contentsOf: buffer.prefix(count))
        }
    }
    override func stopLoading() {}
}

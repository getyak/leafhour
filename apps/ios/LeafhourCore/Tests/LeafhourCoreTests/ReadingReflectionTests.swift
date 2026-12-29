import XCTest
@testable import LeafhourCore

final class ReadingReflectionTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let user = UUID()
    var owner: String { user.uuidString.lowercased() }
    var client: CloudLibraryClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CloudMockProtocol.self]
        return CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!,
            credential: .init(account: .init(id: owner, email: nil), token: "isolated-fixture"), configuration: config)
    }
    override func tearDown() {
        CloudMockProtocol.handler = nil
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testDraftAndLocalHistorySurviveRestartAndStayInAccount() async throws {
        let original = try OfflineLibrary(root: root, scope: .account(user))
        let create = ReflectionMutation.create(bookId: "device", contentVersion: "v1", passageId: "p",
            sourceKind: "answer", sourceId: "message", excerpt: "AI answer", question: "Why?",
            sourceLayer: "original", quote: "The book", text: "First thought")
        try await original.saveReflectionDraft(create, ownerID: owner, localOnly: true)
        let reopened = try OfflineLibrary(root: root, scope: .account(user))
        let cached = try await reopened.reflectionSnapshot(ownerID: owner)
        XCTAssertEqual(cached.drafts, [create])
        XCTAssertTrue(cached.isLocal(create.id))
        do {
            try await reopened.recordReflection(create, ownerID: owner, localOnly: false)
            XCTFail("A local draft must never become a cloud mutation")
        } catch {}
        try await reopened.recordReflection(create, ownerID: owner, localOnly: true)
        let append = ReflectionMutation.append(reflectionId: create.id, text: "Later opinion")
        try await reopened.saveReflectionDraft(append, ownerID: owner, localOnly: true)
        try await reopened.recordReflection(append, ownerID: owner, localOnly: true)
        try await reopened.recordReflection(append, ownerID: owner, localOnly: true)
        try await reopened.saveReflectionDraft(append, ownerID: owner, localOnly: true)
        let result = try await reopened.recordReflection(.revisit(reflectionId: create.id, revisit: false),
            ownerID: owner, localOnly: true)
        XCTAssertTrue(result.pending.isEmpty)
        XCTAssertTrue(result.drafts.isEmpty)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertFalse(item.revisit)
        XCTAssertEqual(item.history.map(\.text), ["First thought", "Later opinion"])
        XCTAssertTrue(item.history.allSatisfy { ReadingRecency.date($0.createdAt) != nil })
        XCTAssertTrue(item.matches("opinion"))
        XCTAssertTrue(item.matches("book"))
        XCTAssertEqual(item.excerpt, "AI answer")
        XCTAssertEqual(item.sourceLayer, "original")
        do { _ = try await reopened.reflectionSnapshot(ownerID: nil); XCTFail("Accepted device scope") } catch {}
        do { _ = try await reopened.reflectionSnapshot(ownerID: UUID().uuidString); XCTFail("Accepted another owner") } catch {}
        let device = try OfflineLibrary(root: root, scope: .device)
        let deviceState = try await device.reflectionSnapshot(ownerID: nil)
        XCTAssertTrue(deviceState.items.isEmpty)
    }

    func testPendingCreateAndAppendSurviveMismatchedReceiptAndRetryWithOriginalIDs() async throws {
        let library = try OfflineLibrary(root: root, scope: .account(user))
        let create = ReflectionMutation.create(bookId: "b", contentVersion: "v", sourceKind: "highlight", excerpt: "Saved alone", text: "")
        let first = try await library.recordReflection(create, ownerID: owner, localOnly: false)
        let append = ReflectionMutation.append(reflectionId: create.id, text: "My words", bookId: "b")
        let next = try await library.recordReflection(append, ownerID: owner, localOnly: false)
        let revisit = ReflectionMutation.revisit(reflectionId: create.id, revisit: false, bookId: "b")
        let end = try await library.recordReflection(revisit, ownerID: owner, localOnly: false)
        let fake = Data(#"{"item":{"id":"wrong","bookId":"b","contentVersion":"v","sourceKind":"highlight","text":"other","origin":"user","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z","entries":[],"revisit":true}}"#.utf8)
        CloudMockProtocol.handler = { _ in (200, fake) }
        do { try await library.syncReflections(ownerID: owner, client: client); XCTFail("Invalid receipt accepted") } catch {}
        let restored = try OfflineLibrary(root: root, scope: .account(user))
        let before = try await restored.reflectionSnapshot(ownerID: owner)
        XCTAssertEqual(before.pending, [create, append, revisit])
        XCTAssertEqual(before.items.first?.history.map(\.text), ["My words"])
        var received = [String]()
        CloudMockProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), self.owner)
            XCTAssertEqual(request.url?.path, "/api/library/reflections")
            if request.httpMethod == "GET" {
                return (200, try JSONEncoder().encode(["items": end.items]))
            }
            let data = try Self.payload(request)
            let id = try XCTUnwrap(data["id"].string)
            received.append(id)
            XCTAssertEqual(data["bookId"].string, "b")
            if id == revisit.id { XCTAssertNil(data.object["text"], "The strict revisit schema does not accept a text field") }
            let state = id == create.id ? first : id == append.id ? next : end
            return (200, try JSONEncoder().encode(["item": state.items[0]]))
        }
        let after = try await restored.syncReflections(ownerID: owner, client: client)
        XCTAssertEqual(received, [create.id, append.id, revisit.id])
        XCTAssertEqual(after.items, end.items)
        XCTAssertTrue(after.pending.isEmpty)
    }

    func testAgentWordsAreNeverClassifiedAsPersonalEntries() throws {
        let input = Data(#"{"id":"r","bookId":"b","contentVersion":"v","sourceKind":"note","text":"System suggestion","origin":"agent","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","entries":[{"id":"e","text":"My correction","origin":"user","createdAt":"2026-01-02T00:00:00Z"}],"revisit":true}"#.utf8)
        let item = try JSONDecoder().decode(ReadingReflection.self, from: input)
        XCTAssertEqual(item.history.map(\.origin), ["agent", "user"])
        XCTAssertTrue(item.matches("correction"))
        XCTAssertFalse(ReflectionMutation.append(id: "e", reflectionId: "r", text: "System suggestion").confirms(item))
    }

    func testShelfMembershipAndAddReceiptRequireTheRequestedBook() async throws {
        let row = try CloudJSON.decode(Data(#"{"bookId":"a","contentVersion":"v1","visibility":"public","inMyShelf":false}"#.utf8))
        let book = try XCTUnwrap(CloudShelfBook(json: row))
        XCTAssertFalse(book.belongsToMyShelf)
        XCTAssertFalse(try JSONDecoder().decode(CloudShelfBook.self, from: JSONEncoder().encode(book)).belongsToMyShelf)
        XCTAssertTrue(CloudShelfBook(id: "legacy", title: "", author: "", contentVersion: "v").belongsToMyShelf)
        CloudMockProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/library/shelf/add")
            XCTAssertEqual(try Self.payload(request)["bookId"].string, "a")
            return (200, Data(#"{"bookId":"a","inMyShelf":true,"shelfRevision":3}"#.utf8))
        }
        let revision = try await client.addToShelf(bookID: "a", ownerID: owner)
        XCTAssertEqual(revision, 3)
        CloudMockProtocol.handler = { _ in (200, Data(#"{"bookId":"other","inMyShelf":true,"shelfRevision":4}"#.utf8)) }
        do { _ = try await client.addToShelf(bookID: "a", ownerID: owner); XCTFail("Wrong book receipt accepted") } catch {}
    }

    func testUTF16BoundDoesNotSplitSelectionOrDiscardTypedDraft() async throws {
        XCTAssertNil(ReflectionMutation.excerpt(" \n"))
        let text = String(repeating: "a", count: 11_999) + "😃"
        XCTAssertEqual(ReflectionMutation.excerpt(text)?.utf16.count, 11_999)
        let device = try OfflineLibrary(root: root, scope: .device)
        let mutation = ReflectionMutation.create(bookId: "local", contentVersion: "v", sourceKind: "note", text: text)
        try await device.saveReflectionDraft(mutation, ownerID: nil, localOnly: true)
        do { try await device.recordReflection(mutation, ownerID: nil, localOnly: true); XCTFail("Long text silently altered") } catch {}
        let result = try await device.reflectionSnapshot(ownerID: nil)
        XCTAssertEqual(result.drafts.first?.text, text)
    }

    private static func payload(_ request: URLRequest) throws -> CloudJSON {
        if let body = request.httpBody { return try CloudJSON.decode(body) }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            guard n > 0 else { break }
            data.append(buffer, count: n)
        }
        return try CloudJSON.decode(data)
    }
}

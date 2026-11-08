import XCTest
import CryptoKit
@testable import LeafhourCore

final class NaturalNarrationCancellationTests: XCTestCase {
    private let owner = "1EBAA111-1122-4333-8444-555555555555".lowercased()
    private let otherOwner = "2EBAA111-1122-4333-8444-555555555555".lowercased()
    private let baseURL = URL(string: "https://journal-speech.test")!

    private func client(ownerID: String? = nil, directory: URL? = nil, origin: URL? = nil) -> CloudLibraryClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NaturalJournalProtocol.self]
        return CloudLibraryClient(baseURL: origin ?? baseURL, credential: CloudCredential(account: CloudAccount(id: ownerID ?? owner, email: nil), token: "isolated-journal-test"), configuration: configuration, naturalNarrationJournalDirectory: directory)
    }
    private func selection(ownerID: String? = nil, book: String = "first-book") -> NaturalNarrationSelection {
        NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: ownerID ?? owner, bookID: book, contentVersion: "v1", sourceFormat: "txt"), chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: 0, length: 8), expectedText: "Read 😀.", nativePlainText: false)
    }
    private func attempt(_ client: CloudLibraryClient, book: String = "first-book", ownerID: String? = nil, id: UUID = UUID()) async throws {
        try await client.streamNaturalNarration(selection(ownerID: ownerID, book: book), voiceID: "natural-auto", requestID: id) { _ in }
    }
    private func leaveUnconfirmed(_ client: CloudLibraryClient, transport: NaturalJournalTransport, id: UUID) async {
        transport.failSessionCreation = true
        do { try await attempt(client, id: id); XCTFail("A lost create reply cannot finish") } catch { }
        XCTAssertEqual(transport.createdKeys, [id.uuidString.lowercased()])
    }
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("natural-journal-" + UUID().uuidString, isDirectory: true) }

    func testCancel503BlocksReplacementForTheSameBookAndAnotherBook() async throws {
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let client = client(), old = UUID()
        await leaveUnconfirmed(client, transport: transport, id: old)
        transport.failSessionCreation = false
        for book in ["first-book", "another-book"] {
            do { try await attempt(client, book: book); XCTFail("Unknown cancellation must block another paid create") } catch { }
        }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
        XCTAssertTrue(transport.cancelPaths.allSatisfy { $0.contains("first-book/audio/requests/" + old.uuidString.lowercased()) })
    }

    func testOfflineCancelAlsoBlocksReplacement() async throws {
        let transport = NaturalJournalTransport(); transport.cancellationReply = .offline; NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let client = client(), old = UUID()
        await leaveUnconfirmed(client, transport: transport, id: old)
        transport.failSessionCreation = false
        do { try await attempt(client, book: "another-book"); XCTFail("Offline cancellation is unknown") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
    }

    func testConfirmedExactOriginalCancellationAllowsNewPaidCreate() async throws {
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let client = client(), old = UUID(), new = UUID()
        await leaveUnconfirmed(client, transport: transport, id: old)
        transport.cancellationReply = .confirmed; transport.failSessionCreation = false
        try await attempt(client, book: "another-book", id: new)
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased(), new.uuidString.lowercased()])
        XCTAssertEqual(transport.cancelPaths.last, "/api/library/books/first-book/audio/requests/" + old.uuidString.lowercased() + "/cancel")
    }

    func testWrongCancellationKeyCannotClearThePendingOriginal() async throws {
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let client = client(), old = UUID()
        await leaveUnconfirmed(client, transport: transport, id: old)
        transport.cancellationReply = .wrongKey; transport.failSessionCreation = false
        do { try await attempt(client); XCTFail("An acknowledgement for another key cannot clear the old request") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
    }

    func testNewClientRestoresTheOriginalRequestAndBlocksAnotherBook() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let old = UUID()
        await leaveUnconfirmed(client(directory: directory), transport: transport, id: old)
        transport.failSessionCreation = false
        do { try await attempt(client(directory: directory), book: "after-relaunch"); XCTFail("Relaunch cannot forget an unconfirmed request") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(files.count, 1)
        let journal = try String(contentsOf: directory.appendingPathComponent(files[0]))
        XCTAssertTrue(journal.lowercased().contains(old.uuidString.lowercased()))
        XCTAssertFalse(journal.contains("Read")); XCTAssertFalse(journal.contains("isolated-journal-test"))
    }

    func testAnotherOwnerCannotCancelOrClearTheOriginalOwnersJournal() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let old = UUID()
        await leaveUnconfirmed(client(directory: directory), transport: transport, id: old)
        transport.cancellationReply = .confirmed
        let cancelCount = transport.cancelPaths.count
        _ = await client(ownerID: otherOwner, directory: directory).cancelNaturalNarration(selection(), requestID: old)
        XCTAssertEqual(transport.cancelPaths.count, cancelCount, "New credentials must never be used for the old owner")
        transport.cancellationReply = .unavailable; transport.failSessionCreation = false
        do { try await attempt(client(directory: directory), book: "after-account-switch"); XCTFail("The original owner's pending request must survive") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
    }

    func testCorruptJournalFailsClosedBeforeAnyPaidCreate() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let old = UUID()
        await leaveUnconfirmed(client(directory: directory), transport: transport, id: old)
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }
        try Data("corrupt-retained-journal".utf8).write(to: directory.appendingPathComponent(files[0]))
        transport.cancellationReply = .confirmed; transport.failSessionCreation = false
        do { try await attempt(client(directory: directory)); XCTFail("A damaged journal cannot authorize new spending") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(files[0])), "corrupt-retained-journal")
    }

    func testUnwritableJournalPreventsPaidSubmission() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        try Data("this-is-a-file".utf8).write(to: directory)
        let transport = NaturalJournalTransport(); transport.failSessionCreation = false; NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        do { try await attempt(client(directory: directory)); XCTFail("A request must be durable before paid submission") } catch { }
        XCTAssertTrue(transport.createdKeys.isEmpty)
    }

    func testMissingPendingFieldCannotMasqueradeAsAnAcknowledgedEmptyJournal() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let old = UUID()
        await leaveUnconfirmed(client(directory: directory), transport: transport, id: old)
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }
        try Data(#"{"version":1}"#.utf8).write(to: directory.appendingPathComponent(files[0]))
        transport.cancellationReply = .confirmed; transport.failSessionCreation = false
        do { try await attempt(client(directory: directory)); XCTFail("A missing pending field is corruption, not an empty journal") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
    }

    func testAMissingDiskFileCannotForgetTheClientsKnownUnconfirmedRequest() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let client = client(directory: directory), old = UUID()
        await leaveUnconfirmed(client, transport: transport, id: old)
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(files[0]))
        transport.failSessionCreation = false
        do { try await attempt(client, book: "another-book"); XCTFail("The known original key must survive a missing disk file") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
    }

    func testFreshClientCannotTreatAnExistingOwnerDirectoryWithAMissingJournalAsFirstPlay() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let old = UUID()
        await leaveUnconfirmed(client(directory: directory), transport: transport, id: old)
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(files[0]))
        transport.cancellationReply = .confirmed; transport.failSessionCreation = false
        do { try await attempt(client(directory: directory), book: "after-relaunch"); XCTFail("A missing record in an existing owner directory must fail closed after restart") } catch { }
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased()])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(files[0]).path), "Recovery must not silently replace the missing original key with a new request")
    }

    func testOriginHasAnIndependentPendingNamespace() async throws {
        let directory = folder(); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = NaturalJournalTransport(); NaturalJournalProtocol.transport = transport
        defer { NaturalJournalProtocol.transport = nil }
        let old = UUID(), new = UUID()
        await leaveUnconfirmed(client(directory: directory), transport: transport, id: old)
        transport.failSessionCreation = false
        try await attempt(client(directory: directory, origin: URL(string: "https://other-speech.test")!), id: new)
        XCTAssertEqual(transport.createdKeys, [old.uuidString.lowercased(), new.uuidString.lowercased()])
    }

    func testConcurrentSameOwnerCreatesCannotPassOnePendingSnapshot() async throws {
        let transport = NaturalJournalTransport(); transport.failSessionCreation = false
        let preparing = expectation(description: "First request holds the owner gate across prepare")
        transport.prepareEntered = preparing; transport.prepareDelay = 0.15
        NaturalJournalProtocol.transport = transport; defer { NaturalJournalProtocol.transport = nil }
        let client = client(), first = Task { try await attempt(client) }
        await fulfillment(of: [preparing], timeout: 2)
        do { try await attempt(client, book: "another-book"); XCTFail("A reentrant second stream must not enter paid creation") } catch { }
        try await first.value
        XCTAssertEqual(transport.createdKeys.count, 1)
    }

    func testReadyClipsStillWaitForTheSessionToBecomeTerminalBeforeClearingTheJournal() async throws {
        let transport = NaturalJournalTransport(); transport.failSessionCreation = false; transport.creationStillGenerating = true
        NaturalJournalProtocol.transport = transport; defer { NaturalJournalProtocol.transport = nil }
        let client = client()
        try await attempt(client)
        XCTAssertEqual(transport.sessionReads, 1, "Ready clips alone do not prove the server worker has ended")
        XCTAssertTrue(transport.cancelPaths.isEmpty, "A healthy worker should be observed to terminal, not cancelled as an error")
        transport.creationStillGenerating = false
        try await attempt(client, book: "next-book")
        XCTAssertEqual(transport.createdKeys.count, 2)
        XCTAssertTrue(transport.cancelPaths.isEmpty, "A verified normal completion releases the paid-create gate")
    }
}

private final class NaturalJournalTransport: @unchecked Sendable {
    enum CancellationReply { case unavailable, offline, confirmed, wrongKey }
    private let lock = NSLock()
    var cancellationReply = CancellationReply.unavailable
    var failSessionCreation = true
    var prepareDelay: TimeInterval = 0
    var prepareEntered: XCTestExpectation?
    var creationStillGenerating = false
    private var lastCreated: (book: String, key: String)?
    private var reads = 0
    private var keys: [String] = [], cancellations: [String] = []
    var createdKeys: [String] { lock.lock(); defer { lock.unlock() }; return keys }
    var cancelPaths: [String] { lock.lock(); defer { lock.unlock() }; return cancellations }
    var sessionReads: Int { lock.lock(); defer { lock.unlock() }; return reads }
    func handle(_ request: URLRequest) throws -> (Int, Data) {
        let path = request.url!.path
        if path.hasSuffix("/cancel") {
            lock.lock(); cancellations.append(path); let mode = cancellationReply; lock.unlock()
            switch mode {
            case .unavailable: return (503, Data("{}".utf8))
            case .offline: throw URLError(.notConnectedToInternet)
            case .confirmed, .wrongKey:
                let key = mode == .wrongKey ? UUID().uuidString.lowercased() : request.url!.pathComponents.dropLast().last!
                return (200, try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": key]))
            }
        }
        let bytes = Data([1, 2, 3, 4]), checksum = SHA256.hash(data: Data([1, 2, 3, 4])).map { String(format: "%02x", $0) }.joined()
        let clip: [String: Any] = ["id": "clip-1", "text": "Read 😀.", "passageId": "p1", "start": 0, "end": 8, "voice": "natural-auto", "status": "ready", "bytes": 4, "sha256": checksum, "mimeType": "audio/wav"]
        if path.hasSuffix("/prepare") {
            prepareEntered?.fulfill(); if prepareDelay > 0 { Thread.sleep(forTimeInterval: prepareDelay) }
            return (200, try JSONSerialization.data(withJSONObject: ["clips": [clip]]))
        }
        if path.hasSuffix("/clips/clip-1") { return (200, bytes) }
        if path.hasSuffix("/sessions/session-1") {
            lock.lock(); reads += 1; let created = lastCreated!; lock.unlock()
            return (200, try JSONSerialization.data(withJSONObject: ["id": "session-1", "bookId": created.book, "contentVersion": "v1", "idempotencyKey": created.key, "status": "ready", "clips": [clip]]))
        }
        if path.hasSuffix("/sessions") {
            let body = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
            let key = body["idempotencyKey"] as! String
            lock.lock(); keys.append(key); let fail = failSessionCreation; lock.unlock()
            if fail { return (503, Data("{}".utf8)) }
            let book = request.url!.pathComponents[4]
            lock.lock(); lastCreated = (book, key); let generating = creationStillGenerating; lock.unlock()
            return (202, try JSONSerialization.data(withJSONObject: ["id": "session-1", "bookId": book, "contentVersion": "v1", "idempotencyKey": key, "status": generating ? "generating" : "ready", "clips": [clip]]))
        }
        throw URLError(.badURL)
    }
}

private final class NaturalJournalProtocol: URLProtocol, @unchecked Sendable {
    static var transport: NaturalJournalTransport?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.transport!.handle(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

enum NaturalNarrationTestTransport {
    static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

import Foundation
import XCTest
import zlib
@testable import LeafhourCore

final class NativeCopyResumeTests: XCTestCase {
    private let owner = "00000000-0000-4000-8000-000000000431"
    private let otherOwner = "00000000-0000-4000-8000-000000000432"
    private var roots: [URL] = []

    override func tearDown() {
        ResumeProtocol.handler = nil
        for root in roots { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func temporaryRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeCopyResume-" + UUID().uuidString)
        roots.append(root)
        return root
    }

    private func client(_ account: String) -> CloudLibraryClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ResumeProtocol.self]
        return CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!,
                                  credential: CloudCredential(account: CloudAccount(id: account, email: nil), token: "synthetic-session"),
                                  configuration: config)
    }

    private func randomText(_ count: Int, seed: UInt64) -> String {
        var value = seed
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8)
        var bytes = [UInt8](); bytes.reserveCapacity(count)
        for _ in 0..<count {
            value = value &* 6364136223846793005 &+ 1442695040888963407
            bytes.append(alphabet[Int(value >> 32) % alphabet.count])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func model(bookID: String, contentVersion: String = "v1", padding: String) throws -> Data {
        let model: [String: CloudJSON] = [
            "bookId": .string(bookID), "contentVersion": .string(contentVersion),
            "title": .string("Synthetic novel"), "author": .string("Fixture"),
            "source": .object(["format": .string("txt")]),
            "readingStart": .object(["chapterId": .string("c1"), "passageId": .string("p1")]),
            "chapters": .array([
                .object(["id": .string("c1"), "title": .string("One")]),
                .object(["id": .string("c2"), "title": .string("Two")])
            ]),
            "sections": .array([
                .object(["chapterId": .string("c1"), "paragraphs": .array([
                    .object(["id": .string("p1"), "original": .string("First synthetic paragraph.")]),
                    .object(["id": .string("p2"), "original": .string("Second synthetic paragraph.")])
                ])]),
                .object(["chapterId": .string("c2"), "paragraphs": .array([
                    .object(["id": .string("p3"), "original": .string(padding)])
                ])])
            ])
        ]
        return try CloudJSON.encode(model)
    }

    static func gzip(_ bytes: Data) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw URLError(.cannotDecodeContentData) }
        defer { deflateEnd(&stream) }
        return try bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: UInt8.self).baseAddress!); stream.avail_in = UInt32(bytes.count)
            var output = Data(), status: Int32 = Z_OK
            repeat {
                var chunk = Data(count: 65_536); stream.avail_out = UInt32(chunk.count)
                status = chunk.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in stream.next_out = buffer.bindMemory(to: UInt8.self).baseAddress!; return deflate(&stream, Z_FINISH) }
                guard status == Z_OK || status == Z_STREAM_END else { throw URLError(.cannotDecodeContentData) }
                chunk.count -= Int(stream.avail_out); output.append(chunk)
            } while status != Z_STREAM_END
            return output
        }
    }

    private func partFiles(under root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "part" { files.append(url) }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func testInterruptedDownloadResumesOnlyMissingPartsAcrossFreshStoreAndClient() async throws {
        let bookID = "resume-book"
        let fixture = try NativeCopyFixture(bookID: bookID, contentVersion: "v1",
                                            snapshotID: String(repeating: "a", count: 64),
                                            content: model(bookID: bookID, padding: randomText(3_200_000, seed: 431)))
        XCTAssertGreaterThan(fixture.archive.count, NativeReadingCopyPlan.partBytes * 2)
        ResumeProtocol.handler = { try fixture.respond($0) }
        let root = temporaryRoot()

        fixture.failOffsets = [NativeReadingCopyPlan.partBytes]
        let firstStore = try NativeCopyChunkStore(root: root.appendingPathComponent("chunks"))
        do {
            _ = try await client(owner).downloadReadingCopy(fixture.remote, ownerID: owner, chunkStore: firstStore)
            XCTFail("Interrupted download returned a copy")
        } catch { }
        XCTAssertEqual(fixture.archiveOffsets(), [0, NativeReadingCopyPlan.partBytes])
        let plan = try fixture.plan()
        let firstVerified = try await firstStore.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(firstVerified, NativeReadingCopyPlan.partBytes)

        fixture.resetRequests()
        fixture.failOffsets = []
        let secondStore = try NativeCopyChunkStore(root: root.appendingPathComponent("chunks"))
        let copy = try await client(owner).downloadReadingCopy(fixture.remote, ownerID: owner, chunkStore: secondStore)
        XCTAssertEqual(copy.content, fixture.content)
        let expectedOffsets = Array(stride(from: NativeReadingCopyPlan.partBytes, to: fixture.archive.count, by: NativeReadingCopyPlan.partBytes))
        XCTAssertEqual(fixture.archiveOffsets(), expectedOffsets)
        XCTAssertFalse(fixture.archiveOffsets().contains(0), "Verified parts must survive a fresh store/client")
        let resumedBytes = fixture.archiveOffsets().reduce(0) { $0 + min(NativeReadingCopyPlan.partBytes, fixture.archive.count - $1) }
        XCTAssertLessThanOrEqual(resumedBytes, fixture.archive.count - NativeReadingCopyPlan.partBytes)
        let fullVerified = try await secondStore.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(fullVerified, fixture.archive.count)

        await secondStore.clear(ownerID: owner, bookID: bookID, contentVersion: "v1")
        let clearedVerified = try await secondStore.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(clearedVerified, 0)
    }

    func testCorruptStoredPartIsRejectedAndOnlyThatPartRefetched() async throws {
        let bookID = "corrupt-part"
        let fixture = try NativeCopyFixture(bookID: bookID, contentVersion: "v1",
                                            snapshotID: String(repeating: "a", count: 64),
                                            content: model(bookID: bookID, padding: randomText(3_200_000, seed: 432)))
        ResumeProtocol.handler = { try fixture.respond($0) }
        let root = temporaryRoot()
        let storeRoot = root.appendingPathComponent("chunks")
        let store = try NativeCopyChunkStore(root: storeRoot)
        let copy = try await client(owner).downloadReadingCopy(fixture.remote, ownerID: owner, chunkStore: store)
        XCTAssertEqual(copy.content, fixture.content)
        let plan = try fixture.plan()
        let files = partFiles(under: storeRoot)
        XCTAssertGreaterThanOrEqual(files.count, 3)
        var damaged = try Data(contentsOf: files[1])
        damaged[damaged.startIndex] ^= 1
        try damaged.write(to: files[1], options: .atomic)
        let damagedVerified = try await store.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(damagedVerified, fixture.archive.count - NativeReadingCopyPlan.partBytes)

        fixture.resetRequests()
        let restartedStore = try NativeCopyChunkStore(root: storeRoot)
        let repaired = try await client(owner).downloadReadingCopy(fixture.remote, ownerID: owner, chunkStore: restartedStore)
        XCTAssertEqual(repaired.content, fixture.content)
        XCTAssertEqual(fixture.archiveOffsets(), [NativeReadingCopyPlan.partBytes])
        let repairedVerified = try await restartedStore.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(repairedVerified, fixture.archive.count)
    }

    func testChunkCacheIsIsolatedByAccountVersionSnapshotAndArchive() async throws {
        let bookID = "isolated-book"
        let base = try NativeCopyFixture(bookID: bookID, contentVersion: "v1",
                                         snapshotID: String(repeating: "a", count: 64),
                                         content: model(bookID: bookID, padding: randomText(3_200_000, seed: 433)))
        ResumeProtocol.handler = { try base.respond($0) }
        let root = temporaryRoot()
        let store = try NativeCopyChunkStore(root: root.appendingPathComponent("chunks"))
        let originalPlan = try base.plan()
        let originalBytes = base.archive.count
        _ = try await client(owner).downloadReadingCopy(base.remote, ownerID: owner, chunkStore: store)
        let initialVerified = try await store.verifiedByteCount(plan: originalPlan, ownerID: owner)
        XCTAssertEqual(initialVerified, originalBytes)

        // Another account cannot see this account's verified parts.
        base.resetRequests()
        _ = try await client(otherOwner).downloadReadingCopy(base.remote, ownerID: otherOwner, chunkStore: store)
        XCTAssertEqual(base.archiveOffsets().first, 0)
        XCTAssertEqual(base.archiveOffsets().count, originalPlan.partCount)

        // Another snapshot fingerprint cannot see S1's parts.
        base.snapshotID = String(repeating: "b", count: 64)
        base.resetRequests()
        _ = try await client(owner).downloadReadingCopy(base.remote, ownerID: owner, chunkStore: store)
        XCTAssertEqual(base.archiveOffsets().first, 0)
        XCTAssertEqual(base.archiveOffsets().count, originalPlan.partCount)

        // A different archive digest under the same account/version/snapshot
        // cannot reuse or mix with the previous archive's parts.
        base.snapshotID = String(repeating: "a", count: 64)
        try base.setContent(model(bookID: bookID, padding: randomText(3_200_000, seed: 434)))
        XCTAssertNotEqual(base.archiveSHA, originalPlan.sha256)
        base.resetRequests()
        _ = try await client(owner).downloadReadingCopy(base.remote, ownerID: owner, chunkStore: store)
        XCTAssertEqual(base.archiveOffsets().first, 0)
        XCTAssertEqual(base.archiveOffsets().count, originalPlan.partCount)

        // Another content version cannot see earlier versions' parts. The
        // model carries its version, so its archive digest changes too.
        base.contentVersion = "v2"
        try base.setContent(model(bookID: bookID, contentVersion: "v2", padding: randomText(3_200_000, seed: 435)))
        base.resetRequests()
        _ = try await client(owner).downloadReadingCopy(base.remote, ownerID: owner, chunkStore: store)
        XCTAssertEqual(base.archiveOffsets().first, 0)
        XCTAssertEqual(base.archiveOffsets().count, originalPlan.partCount)

        // The original entry remains isolated and intact.
        let originalVerified = try await store.verifiedByteCount(plan: originalPlan, ownerID: owner)
        XCTAssertEqual(originalVerified, originalBytes)
    }

    func testInterruptedCopyCannotReplaceVerifiedChapterBookAndNotesSurviveRestart() async throws {
        let bookID = "notes-book"
        let ownerUUID = try XCTUnwrap(UUID(uuidString: owner))
        let root = temporaryRoot()
        let library = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        let first = BookChapter(id: "c1", title: "One", sourcePath: "c1", passages: [
            Passage(id: "p1", text: "First synthetic paragraph."),
            Passage(id: "p2", text: "Second synthetic paragraph.")
        ])
        let outline = BookChapter(id: "c2", title: "Two", sourcePath: "c2", passages: [])
        let initialContent = try CloudJSON.encode(["bookId": .string(bookID), "contentVersion": .string("v1"),
            "sections": .array([.object(["chapterId": .string("c1"), "paragraphs": .array([
                .object(["id": .string("p1"), "original": .string("First synthetic paragraph.")]),
                .object(["id": .string("p2"), "original": .string("Second synthetic paragraph.")])
            ])])])])
        let identity = CloudBookIdentity(ownerID: owner, bookID: bookID, contentVersion: "v1", sourceFormat: "txt")
        let chapterBook = try await library.importCloud(CloudReadingCopy(identity: identity, title: "Synthetic",
            author: "Fixture", chapters: [first, outline], content: initialContent, usesChapterCache: true))
        var state = ReaderState()
        let anchor = ReadingAnchor(chapterID: "c1", passageID: "p1", characterOffset: 3)
        let note = ReaderNote(anchor: anchor, quote: "First synthetic", body: "My offline note")
        state.anchor = anchor; state.notes = [note]
        state.drafts[anchor.key] = NoteDraft(anchor: anchor, quote: "First synthetic", body: "Draft survives")
        try await library.saveState(state, bookID: chapterBook.id)

        let fixture = try NativeCopyFixture(bookID: bookID, contentVersion: "v1",
                                            snapshotID: String(repeating: "a", count: 64),
                                            content: model(bookID: bookID, padding: randomText(3_200_000, seed: 435)))
        ResumeProtocol.handler = { try fixture.respond($0) }
        fixture.failOffsets = [NativeReadingCopyPlan.partBytes]
        let store = try await library.nativeCopyChunkStore(ownerID: owner)
        do {
            _ = try await client(owner).downloadReadingCopy(fixture.remote, ownerID: owner, chunkStore: store)
            XCTFail("Partial archive returned a copy")
        } catch { }
        let listedWhilePartial = try await library.books()
        XCTAssertEqual(listedWhilePartial.map(\.id), [chapterBook.id])
        XCTAssertTrue(listedWhilePartial[0].hasOnlySomeChapters)

        // A fresh actor on the same account root represents a relaunch: only
        // durable state and verified parts may survive.
        let restarted = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        let persisted = try await restarted.state(chapterBook.id)
        XCTAssertEqual(persisted.anchor, anchor)
        XCTAssertEqual(persisted.notes, [note])
        XCTAssertEqual(persisted.drafts[anchor.key]?.body, "Draft survives")

        fixture.failOffsets = []
        fixture.resetRequests()
        let restartedStore = try await restarted.nativeCopyChunkStore(ownerID: owner)
        let copy = try await client(owner).downloadReadingCopy(fixture.remote, ownerID: owner, chunkStore: restartedStore)
        XCTAssertEqual(fixture.archiveOffsets(), Array(stride(from: NativeReadingCopyPlan.partBytes, to: fixture.archive.count, by: NativeReadingCopyPlan.partBytes)))
        let complete = try await restarted.importCloud(copy, replaceExisting: true)
        XCTAssertFalse(complete.hasOnlySomeChapters)
        let after = try await restarted.state(complete.id)
        XCTAssertEqual(after, state)
        let listedAfter = try await restarted.books()
        XCTAssertEqual(listedAfter.map(\.id), [complete.id])
        XCTAssertFalse(listedAfter[0].hasOnlySomeChapters)
    }

    @MainActor func testOfflineBookSavesPersistsAndResumesPendingJobWithMinimalTransfer() async throws {
        let bookID = "pending-save"
        let ownerUUID = try XCTUnwrap(UUID(uuidString: owner))
        let root = temporaryRoot()
        let library = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        let fixture = try NativeCopyFixture(bookID: bookID, contentVersion: "v1",
                                            snapshotID: String(repeating: "a", count: 64),
                                            content: model(bookID: bookID, padding: randomText(3_200_000, seed: 436)))
        ResumeProtocol.handler = { try fixture.respond($0) }
        fixture.failOffsets = [NativeReadingCopyPlan.partBytes]
        let firstSaves = OfflineBookSaves()
        firstSaves.save(fixture.remote, ownerID: owner, client: client(owner), library: library) { _ in }
        for _ in 0..<200 {
            if case .failed = firstSaves.activity(for: bookID) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .failed = firstSaves.activity(for: bookID) else { return XCTFail("Expected interrupted save") }
        let pending = try await library.pendingOfflineSaves(ownerID: owner)
        XCTAssertEqual(pending.map(\.bookID), [bookID])
        let plan = try fixture.plan()
        let store = try await library.nativeCopyChunkStore(ownerID: owner)
        let pendingVerified = try await store.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(pendingVerified, NativeReadingCopyPlan.partBytes)

        // Relaunch: a fresh saver plus a fresh library actor on the same root.
        fixture.resetRequests()
        fixture.failOffsets = []
        let restartedLibrary = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        let restartedSaves = OfflineBookSaves()
        var savedBook: LocalBook?
        await restartedSaves.resumePending(ownerID: owner, client: client(owner), library: restartedLibrary) { book in
            savedBook = book
        }
        for _ in 0..<400 {
            if savedBook != nil, (try? await restartedLibrary.pendingOfflineSaves(ownerID: owner))?.isEmpty == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(savedBook)
        XCTAssertFalse(savedBook?.hasOnlySomeChapters ?? true)
        let remainingPending = try await restartedLibrary.pendingOfflineSaves(ownerID: owner)
        XCTAssertTrue(remainingPending.isEmpty)
        XCTAssertEqual(fixture.archiveOffsets().first, NativeReadingCopyPlan.partBytes)
        XCTAssertEqual(fixture.archiveOffsets(), Array(stride(from: NativeReadingCopyPlan.partBytes, to: fixture.archive.count, by: NativeReadingCopyPlan.partBytes)))
        let restartedStore = try await restartedLibrary.nativeCopyChunkStore(ownerID: owner)
        let clearedVerified = try await restartedStore.verifiedByteCount(plan: plan, ownerID: owner)
        XCTAssertEqual(clearedVerified, 0, "Chunks clear only after the verified package is published")
    }

    func testChunkStoreRejectsOtherAccountFolder() async throws {
        let ownerUUID = try XCTUnwrap(UUID(uuidString: owner))
        let root = temporaryRoot()
        let library = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        do {
            _ = try await library.nativeCopyChunkStore(ownerID: otherOwner)
            XCTFail("Another account's chunk store was accepted")
        } catch { }
    }
}

private final class NativeCopyFixture: @unchecked Sendable {
    struct Recorded: Sendable { let path: String; let offset: Int?; let bytes: Int }
    let bookID: String
    var contentVersion: String
    var snapshotID: String
    private(set) var content: Data
    private(set) var archive: Data
    private(set) var archiveSHA: String
    private(set) var partHashes: [String]
    var failOffsets: Set<Int> = []
    private let lock = NSLock()
    private var _requests: [Recorded] = []

    init(bookID: String, contentVersion: String, snapshotID: String, content: Data) throws {
        self.bookID = bookID; self.contentVersion = contentVersion; self.snapshotID = snapshotID
        self.content = content; self.archive = Data(); self.archiveSHA = ""; self.partHashes = []
        try setContent(content)
    }

    func setContent(_ content: Data) throws {
        self.content = content
        let packed = try NativeCopyResumeTests.gzip(content)
        archive = packed
        archiveSHA = Disk.hash(packed)
        partHashes = stride(from: 0, to: packed.count, by: NativeReadingCopyPlan.partBytes).map { offset in
            Disk.hash(packed.subdata(in: offset..<min(packed.count, offset + NativeReadingCopyPlan.partBytes)))
        }
    }

    var remote: CloudShelfBook { CloudShelfBook(id: bookID, title: "Synthetic", author: "Fixture", contentVersion: contentVersion) }

    private func record(_ request: URLRequest, offset: Int?, bytes: Int) {
        lock.lock(); defer { lock.unlock() }
        _requests.append(Recorded(path: request.url?.path ?? "", offset: offset, bytes: bytes))
    }
    func resetRequests() { lock.lock(); _requests = []; lock.unlock() }
    var requests: [Recorded] { lock.lock(); defer { lock.unlock() }; return _requests }
    func archiveOffsets() -> [Int] {
        requests.filter { $0.path.hasSuffix("/part") }.compactMap(\.offset)
    }

    func plan() throws -> NativeReadingCopyPlan {
        let plan: [String: CloudJSON] = [
            "kind": .string("leafhour-native-copy-v1"), "bookId": .string(bookID),
            "contentVersion": .string(contentVersion), "snapshotId": .string(snapshotID),
            "sha256": .string(archiveSHA), "compressedBytes": .number(Double(archive.count)),
            "uncompressedBytes": .number(Double(content.count)), "partBytes": .number(Double(NativeReadingCopyPlan.partBytes)),
            "encoding": .string("gzip"), "partHashes": .array(partHashes.map { .string($0) })
        ]
        return try NativeReadingCopyPlan(try CloudJSON.encode(plan), bookID: bookID)
    }

    func respond(_ request: URLRequest) throws -> (Int, Data, [String: String]) {
        let url = request.url!
        if url.path.hasSuffix("/native-copy") {
            record(request, offset: nil, bytes: 0)
            let plan: [String: CloudJSON] = [
                "kind": .string("leafhour-native-copy-v1"), "bookId": .string(bookID),
                "contentVersion": .string(contentVersion), "snapshotId": .string(snapshotID),
                "sha256": .string(archiveSHA), "compressedBytes": .number(Double(archive.count)),
                "uncompressedBytes": .number(Double(content.count)), "partBytes": .number(Double(NativeReadingCopyPlan.partBytes)),
                "encoding": .string("gzip"), "partHashes": .array(partHashes.map { .string($0) })
            ]
            return (200, try CloudJSON.encode(plan), ["Content-Type": "application/json"])
        }
        if url.path.hasSuffix("/part") {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let offset = Int(items.first { $0.name == "offset" }?.value ?? "") ?? -1
            let archiveValue = items.first { $0.name == "archive" }?.value
            let expectedHash = Disk.hash(archive)
            if archiveValue != expectedHash {
                record(request, offset: offset, bytes: 0)
                return (404, Data("{\"error\":\"missing\"}".utf8), ["Content-Type": "application/json"])
            }
            if failOffsets.contains(offset) {
                record(request, offset: offset, bytes: 0)
                return (503, Data("{\"error\":\"network\"}".utf8), ["Content-Type": "application/json"])
            }
            let bytes = archive.subdata(in: offset..<min(archive.count, offset + NativeReadingCopyPlan.partBytes))
            record(request, offset: offset, bytes: bytes.count)
            return (200, bytes, ["Content-Type": "application/octet-stream"])
        }
        if url.path.hasSuffix("/verify") {
            record(request, offset: nil, bytes: 0)
            let verified: [String: CloudJSON] = [
                "valid": .bool(true), "bookId": .string(bookID), "contentVersion": .string(contentVersion),
                "snapshotId": .string(snapshotID), "sha256": .string(archiveSHA)
            ]
            return (200, try CloudJSON.encode(verified), ["Content-Type": "application/json"])
        }
        return (404, Data("{}".utf8), ["Content-Type": "application/json"])
    }
}

private final class ResumeProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, Data, [String: String]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, bytes, headers) = try Self.handler!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

import XCTest
@testable import LeafhourCore

final class CloudSyncTests: XCTestCase {
    func testSuspendedPushCannotEraseAnExplicitDeviceChoice() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 3)
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata(); metadata.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"); metadata.remotePositionRevision = 8
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        let bytes = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "revision": .number(8)]))
        let started = expectation(description: "Second push waiting for records"), release = DispatchSemaphore(value: 0)
        CloudMockProtocol.handler = { request in
            if request.url!.path.hasSuffix("records") { started.fulfill(); guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) } }
            return (200, bytes)
        }
        let work = Task { try await sync.synchronize(book.id, pull: false) }
        await fulfillment(of: [started], timeout: 3)
        metadata.positionConflict = true; metadata.explicitDeviceChoice = true
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        release.signal(); try await work.value
        let saved = try await library.state(book.id), pending = try await library.cloudMetadata(book.id)
        XCTAssertEqual(saved.anchor, state.anchor)
        XCTAssertTrue(pending.positionConflict, "A stale metadata snapshot cannot consume a choice published while its request was suspended")
        XCTAssertEqual(pending.remotePositionRevision, 8)
    }
    func testLegacyUnresolvedPositionChoiceNoLongerBlocksQuietShelfResume() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 3)
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata(); metadata.positionConflict = true
        metadata.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"); metadata.remotePositionRevision = 8
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        let bytes = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "revision": .number(8)]))
        CloudMockProtocol.handler = { _ in (200, bytes) }
        for pull in [false, true] {
            try await sync.synchronize(book.id, pull: pull)
            let saved = try await library.state(book.id), pending = try await library.cloudMetadata(book.id)
            XCTAssertEqual(saved.anchor, pull ? metadata.remoteAnchor : state.anchor)
            XCTAssertFalse(pending.positionConflict, "Legacy prompts cannot freeze the latest-position merge")
        }
    }
    func testPullAlreadyInFlightCannotReplaceStateAfterReaderTakesOwnership() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 3)
        try await library.saveState(state, bookID: book.id)
        let bytes = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "revision": .number(8)]))
        let started = expectation(description: "Pull is suspended at records"), release = DispatchSemaphore(value: 0)
        var first = true
        CloudMockProtocol.handler = { request in
            if request.url!.path.hasSuffix("records"), first {
                first = false; started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            }
            return (200, bytes)
        }
        let work = Task { try await sync.synchronize(book.id) }
        await fulfillment(of: [started], timeout: 3)
        await sync.claimReadingBook(book.id, token: UUID())
        release.signal(); try await work.value
        let saved = try await library.state(book.id)
        XCTAssertEqual(saved.anchor, state.anchor, "A late pull cannot move the active reader's durable anchor")
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertNotNil(metadata.remoteAnchor)
    }
    func testOpeningLookupIsReadOnlyAndSuppressesProgressUntilAcknowledged() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        state.lastActivityAt = Date(timeIntervalSince1970: 1000)
        try await library.saveState(state, bookID: book.id)
        let token = UUID(); await sync.claimReadingBook(book.id, token: token, opening: true)
        let remote = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(4), "observedAt": .string("2026-11-01T10:00:00Z")]))
        CloudMockProtocol.handler = { request in XCTAssertEqual(request.httpMethod, "GET", "Opening must not publish its stale checkpoint"); return (200, remote) }
        try await sync.synchronize(book.id, pull: false)
        let found = try await sync.openingPosition(book.id, token: token, checkpoint: state)
        let candidate = try XCTUnwrap(found)
        let before = try await library.state(book.id); XCTAssertEqual(before, state)
        var newer = state; newer.anchor = candidate.anchor; newer.lastActivityAt = candidate.activityAt
        try await library.saveState(newer, bookID: book.id)
        try await sync.finishOpening(book.id, token: token, accepted: candidate)
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(metadata.positionRevision, 4); XCTAssertEqual(metadata.lastSyncedAnchor, candidate.anchor); XCTAssertFalse(metadata.positionConflict)
    }
    func testOpeningPositionAdoptsANewerListeningLocatorWithoutAReadingPosition() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let token = UUID(); await sync.claimReadingBook(book.id, token: token, opening: true)
        let original = "A quiet page for reading."
        let offset = 7
        let context = ReadingLocator.context(for: original, utf16Offset: offset)
        let listening: CloudJSON = .object([
            "revision": .number(2), "contentVersion": .string("version-one"),
            "chapterId": .string("chapter-one"), "passageId": .string("passage-one"),
            "layer": .string("original"), "layerOffset": .number(Double(offset)),
            "layerFingerprint": .string(ReadingLocator.fingerprint(original)),
            "context": .object(["before": .string(context.before), "after": .string(context.after)]),
            "observedAt": .string("2026-11-02T10:00:00Z"), "offset": .number(0), "withinParagraph": .number(0),
            "mode": .string("en"), "variant": .string("literal")
        ])
        CloudMockProtocol.handler = { _ in (200, try self.records(position: .null, listening: listening)) }
        let found = try await sync.openingPosition(book.id, token: token, checkpoint: ReaderState())
        let candidate = try XCTUnwrap(found)
        XCTAssertEqual(candidate.anchor.layer, "original")
        XCTAssertEqual(candidate.anchor.layerOffset, offset)
        XCTAssertEqual(candidate.anchor.characterOffset, offset)
        XCTAssertEqual(candidate.anchor.layerFingerprint, ReadingLocator.fingerprint(original))
        XCTAssertEqual(candidate.revision, 0)
        XCTAssertEqual(candidate.origin, "remote")
    }
    func testOpeningWithoutAnAcceptedPositionKeepsTheExistingChoice() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let token = UUID()
        await sync.claimReadingBook(book.id, token: token, opening: true)
        var conflict = CloudSyncMetadata()
        conflict.positionRevision = 3
        conflict.positionConflict = true
        conflict.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        conflict.remotePositionRevision = 4
        conflict.noteErrors = ["unrelated-note": "An unrelated pending save"]
        try await library.saveCloudMetadata(conflict, bookID: book.id)
        try await sync.finishOpening(book.id, token: token)
        let retained = try await library.cloudMetadata(book.id)
        XCTAssertEqual(retained, conflict)
    }
    func testExplicitCloudChoiceRequiresTheSameDeferredRemotePosition() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        var local = ReaderState()
        local.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one")
        try await library.saveState(local, bookID: book.id)
        let choice = ReadingPositionRecovery(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2),
                                             activityAt: nil, revision: 4, origin: "remote")
        var metadata = CloudSyncMetadata()
        metadata.positionRevision = 3
        metadata.remoteAnchor = choice.anchor
        metadata.remotePositionRevision = choice.revision
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        var stale = choice; stale.revision -= 1
        do {
            try await sync.resolvePosition(book.id, useDevice: false, expectedRemote: stale)
            XCTFail("A choice must still identify the saved remote candidate.")
        } catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
        let retained = try await library.state(book.id)
        XCTAssertEqual(retained, local)

        try await sync.resolvePosition(book.id, useDevice: false, expectedRemote: choice)
        let accepted = try await library.state(book.id)
        let confirmed = try await library.cloudMetadata(book.id)
        XCTAssertEqual(accepted.anchor, choice.anchor)
        XCTAssertEqual(confirmed.lastSyncedAnchor, choice.anchor)
        XCTAssertEqual(confirmed.positionRevision, choice.revision)
    }

    func testOpeningLookupKeepsNewerLocalInteractionAndRejectsExpiredOwnership() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.lastActivityAt = try XCTUnwrap(ReadingTimeDate.parse("2026-11-01T11:00:00Z"))
        let token = UUID(); await sync.claimReadingBook(book.id, token: token, opening: true)
        let remote = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "revision": .number(4), "observedAt": .string("2026-11-01T10:00:00Z")]))
        CloudMockProtocol.handler = { _ in (200, remote) }
        let older = try await sync.openingPosition(book.id, token: token, checkpoint: state); XCTAssertNil(older)
        var metadata = CloudSyncMetadata(); metadata.positionRevision = 5
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        let stale = try await sync.openingPosition(book.id, token: token, checkpoint: ReaderState()); XCTAssertNil(stale, "Known newer revision must reject the candidate before the reader can move")
        await sync.releaseReadingBook(book.id, token: token)
        let expired = try await sync.openingPosition(book.id, token: token, checkpoint: ReaderState()); XCTAssertNil(expired)
    }

    private let owner = "11111111-1111-4111-8111-111111111111"
    private let other = "22222222-2222-4222-8222-222222222222"
    private var roots: [URL] = []
    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots = []; CloudMockProtocol.handler = nil
        super.tearDown()
    }
    private func library(_ account: String? = nil) throws -> OfflineLibrary {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        roots.append(root)
        return try OfflineLibrary(root: root, scope: account.map { .account(UUID(uuidString: $0)!) } ?? .device)
    }
    private func client() -> CloudLibraryClient {
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [CloudMockProtocol.self]
        return CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: CloudCredential(account: CloudAccount(id: owner, email: "reader@example.invalid"), token: "isolated-fixture-session"), configuration: configuration)
    }
    private func fixtureCopy() throws -> CloudReadingCopy {
        let identity = CloudBookIdentity(ownerID: owner, bookID: "book-one", contentVersion: "version-one", sourceFormat: "md")
        let sections: [CloudJSON] = [.object(["chapterId": .string("chapter-one"), "paragraphs": .array([.object(["id": .string("passage-one"), "original": .string("A quiet page for reading."), "translations": .object([:])])])])]
        return CloudReadingCopy(identity: identity, title: "Quiet book", author: "Author", chapters: [BookChapter(id: "chapter-one", title: "One", sourcePath: "chapter-one", passages: [Passage(id: "passage-one", text: "A quiet page for reading.")])], content: try CloudJSON.encode(["bookId": .string("book-one"), "contentVersion": .string("version-one"), "sections": .array(sections)]))
    }
    private func records(notes: [CloudJSON] = [], position: CloudJSON = .null, listening: CloudJSON = .null) throws -> Data {
        try CloudJSON.encode(["bookId": .string("book-one"), "contentVersion": .string("version-one"), "comments": .array(notes), "questions": .array([]), "position": position, "listeningPosition": listening])
    }
    private func note(_ text: String, deleted: Bool = false) -> CloudJSON {
        .object(["id": .string("web-note"), "origin": .string("user"), "passageId": .string("passage-one"), "text": .string(text), "quote": .string("quiet page"), "deletedAt": deleted ? .string("2026-10-29T01:00:00.000Z") : .null])
    }
    func testReadingTimeDrainsEvenWhenPositionConflictsAndNotesFail() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one")
        var state = ReaderState(); state.anchor = anchor; state.notes = [ReaderNote(anchor: anchor, quote: "quiet page", body: "Pending note")]
        try await library.saveState(state, bookID: book.id)
        let base = Date(timeIntervalSince1970: 1_793_491_200)
        var clock = ReadingActivityClock(); try clock.start(bookID: "book-one", contentVersion: "version-one", anchor: anchor, at: base)
        clock.tick(at: base.addingTimeInterval(2)); let row = try XCTUnwrap(clock.finish(at: base.addingTimeInterval(2)))
        try await library.retainReadingTime(row, bookID: book.id)
        let response = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "revision": .number(8)]))
        var sent = 0
        CloudMockProtocol.handler = { request in
            if request.url!.path.hasSuffix("reading-sessions") { sent += 1; return (201, try Self.body(request)) }
            return request.httpMethod == "POST" ? (503, Data("{}".utf8)) : (200, response)
        }
        try await sync.synchronize(book.id, pull: false)
        XCTAssertEqual(sent, 1)
        let pending = try await library.readingTimeLedger(bookID: book.id).pending
        XCTAssertTrue(pending.isEmpty)
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertFalse(metadata.positionConflict)
        XCTAssertNotNil(metadata.noteErrors.values.first)
    }
    func testMalformedTimeReceiptRetainsExactPendingSnapshotForRetry() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var clock = ReadingActivityClock(); let base = Date(timeIntervalSince1970: 1_793_491_200)
        try clock.start(bookID: "book-one", contentVersion: "version-one", anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"), at: base)
        clock.tick(at: base.addingTimeInterval(2)); let row = try XCTUnwrap(clock.finish(at: base.addingTimeInterval(2)))
        try await library.retainReadingTime(row, bookID: book.id)
        let response = try records()
        CloudMockProtocol.handler = { request in
            if request.url!.path.hasSuffix("reading-sessions") { var value = try CloudJSON.decode(Self.body(request)).object; value["contentVersion"] = .string("another"); return (201, try CloudJSON.encode(value)) }
            return (200, response)
        }
        try await sync.synchronize(book.id)
        let pending = try await library.readingTimeLedger(bookID: book.id).pending
        XCTAssertEqual(pending, [row])
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertNotNil(metadata.readingTimeError)
    }
    func testTimeAcknowledgementCannotRemoveCheckpointCreatedWhileRequestWasInFlight() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var clock = ReadingActivityClock(); let base = Date(timeIntervalSince1970: 1_793_491_200)
        try clock.start(bookID: "book-one", contentVersion: "version-one", anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"), at: base)
        clock.tick(at: base.addingTimeInterval(1)); let first = try XCTUnwrap(clock.snapshot(at: base.addingTimeInterval(1)))
        try await library.retainReadingTime(first, bookID: book.id)
        let response = try records(), started = expectation(description: "First time snapshot reached service"), release = DispatchSemaphore(value: 0)
        CloudMockProtocol.handler = { request in
            if request.url!.path.hasSuffix("reading-sessions") { started.fulfill(); guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }; return (201, try Self.body(request)) }
            return (200, response)
        }
        let work = Task { try await sync.synchronize(book.id, pull: false) }
        await fulfillment(of: [started], timeout: 3)
        clock.tick(at: base.addingTimeInterval(2)); let newer = try XCTUnwrap(clock.snapshot(at: base.addingTimeInterval(2)))
        try await library.retainReadingTime(newer, bookID: book.id)
        release.signal(); try await work.value
        let pending = try await library.readingTimeLedger(bookID: book.id).pending
        XCTAssertEqual(pending, [newer])
    }
    func testProgressPreservesActualOfflineInteractionTimeInsteadOfUploadTime() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"); state.lastActivityAt = Date(timeIntervalSince1970: 1_793_491_200)
        try await library.saveState(state, bookID: book.id)
        let response = try records(); var sent: CloudJSON = .null
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" { sent = try CloudJSON.decode(Self.body(request)); var receipt = sent.object; receipt["revision"] = .number(1); return (200, try CloudJSON.encode(receipt)) }
            return (200, response)
        }
        try await sync.synchronize(book.id)
        XCTAssertEqual(ReadingTimeDate.parse(sent["observedAt"].string), state.lastActivityAt)
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(metadata.lastSyncedActivityAt, state.lastActivityAt)
    }

    func testLostProgressReceiptConfirmsExactCheckpointWithoutRewritingIt() async throws {
        try await checkLostProgressReceipt(webOffset: false, pull: false)
    }

    func testPullConfirmsExactCheckpointWithoutDiscardingDeviceAnchorDetails() async throws {
        try await checkLostProgressReceipt(webOffset: false, pull: true)
    }

    func testSimilarRemoteProgressWithDifferentOffsetRemainsDeferred() async throws {
        try await checkLostProgressReceipt(webOffset: true, pull: false)
    }

    func testNativeProgressUsesExactSourceCoordinatesWhenTheAccountSupportsThem() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 15)
        var state = ReaderState()
        state.anchor = anchor
        try await library.saveState(state, bookID: book.id)
        let first = try CloudJSON.decode(records()).object
        let capable = try CloudJSON.encode(first.merging(["sourcePositionOffsets": .bool(true)], uniquingKeysWith: { _, new in new }))
        var sent: CloudJSON = .null
        CloudMockProtocol.handler = { request in
            guard request.httpMethod == "POST" else { return (200, capable) }
            sent = try CloudJSON.decode(Self.body(request))
            return (200, try Self.progressReceipt(request, revision: 1))
        }
        try await sync.synchronize(book.id, pull: false)
        XCTAssertEqual(sent["sourceCharacterOffset"].number, 15)
        XCTAssertEqual(sent["withinParagraph"].number, 0.6)

        let position = CloudJSON.object([
            "chapterId": .string(anchor.chapterID), "passageId": .string(anchor.passageID), "contentVersion": .string("version-one"),
            "sourceCharacterOffset": .number(15), "withinParagraph": .number(0.4)
        ])
        XCTAssertEqual(CloudBookSync.anchor(position, book: book), anchor)
        var foreign = position.object
        foreign["contentVersion"] = .string("another-edition")
        XCTAssertNil(CloudBookSync.anchor(.object(foreign), book: book), "A foreign edition must not silently become a source fraction")
        var legacyBook = book
        legacyBook.chapters[0].passages[0].text += "!"
        var legacy = position.object
        legacy.removeValue(forKey: "sourceCharacterOffset")
        legacy["withinParagraph"] = .number(15.0 / 26)
        XCTAssertEqual(CloudBookSync.anchor(.object(legacy), book: legacyBook)?.characterOffset, 15)
    }

    func testNativePositionOmitsExactCoordinatesForOlderServicesAndTranslation() async throws {
        for supportsOffset in [false, true] {
            let library = try library(owner), book = try await library.importCloud(fixtureCopy())
            let sync = CloudBookSync(client: client(), library: library)
            var state = ReaderState()
            state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
            if supportsOffset { state.preferences.viewMode = .translation }
            try await library.saveState(state, bookID: book.id)
            var initial = try CloudJSON.decode(records()).object
            if supportsOffset { initial["sourcePositionOffsets"] = .bool(true) }
            let response = try CloudJSON.encode(initial)
            CloudMockProtocol.handler = { request in
                guard request.httpMethod == "POST" else { return (200, response) }
                let position = try CloudJSON.decode(Self.body(request))
                XCTAssertEqual(position["sourceCharacterOffset"], .null)
                return (200, try Self.progressReceipt(request, revision: 1))
            }
            try await sync.synchronize(book.id, pull: false)
            let metadata = try await library.cloudMetadata(book.id)
            XCTAssertEqual(metadata.positionRevision, 1)
        }
    }

    private func checkLostProgressReceipt(webOffset: Bool, pull: Bool) async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 3, pageY: 24)
        var state = ReaderState()
        state.anchor = anchor
        state.preferences.viewMode = .parallel
        state.lastActivityAt = Date(timeIntervalSince1970: 1_793_491_200)
        try await library.saveState(state, bookID: book.id)
        let empty = try records()
        var receipt: Data?, writes = 0
        CloudMockProtocol.handler = { request in
            guard request.httpMethod == "POST" else { return (200, receipt ?? empty) }
            writes += 1
            var position = try CloudJSON.decode(Self.progressReceipt(request, revision: 1)).object
            if webOffset { position["offset"] = .number(128) }
            receipt = try self.records(position: .object(position))
            throw URLError(.networkConnectionLost)
        }

        do {
            try await sync.synchronize(book.id, pull: false)
            XCTFail("The first write's response was lost")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
        let unacknowledged = try await library.cloudMetadata(book.id)
        XCTAssertEqual(unacknowledged.positionRevision, 0)
        XCTAssertNil(unacknowledged.lastSyncedAnchor)
        XCTAssertNotNil(unacknowledged.lastError)

        // Use a new worker to exercise recovery after an app reconnect/restart.
        let reconnected = CloudBookSync(client: client(), library: library)
        try await reconnected.synchronize(book.id, pull: pull)
        if pull { try await reconnected.synchronize(book.id, pull: true) }
        let after = try await library.state(book.id)
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(after, state)
        XCTAssertFalse(metadata.positionConflict)
        XCTAssertEqual(metadata.positionRevision, webOffset ? 0 : 1)
        XCTAssertEqual(metadata.lastSyncedAnchor, webOffset ? nil : anchor)
        XCTAssertEqual(metadata.lastSyncedActivityAt, webOffset ? nil : state.lastActivityAt)
        XCTAssertEqual(metadata.lastSyncedViewMode, webOffset ? nil : "parallel")
        XCTAssertEqual(metadata.remotePositionRevision, webOffset ? 1 : nil)
    }
    func testPushDetectsRemoteOnlyPositionChangeWithoutJumpingLiveState() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one")
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata(); metadata.lastSyncedAnchor = state.anchor
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        let response = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(9)]))
        CloudMockProtocol.handler = { request in XCTAssertEqual(request.httpMethod, "GET"); return (200, response) }
        try await sync.synchronize(book.id, pull: false)
        let after = try await library.state(book.id), synced = try await library.cloudMetadata(book.id)
        XCTAssertEqual(after, state); XCTAssertFalse(synced.positionConflict); XCTAssertEqual(synced.remotePositionRevision, 9)
    }
    func testTranslatedNotesAndReadingModeSyncTheirActualLayers() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one")
        var state = ReaderState(); state.anchor = anchor
        state.preferences.viewMode = .parallel; state.preferences.translationVariant = .interpretive
        state.notes = [ReaderNote(anchor: anchor, quote: "译文引句", body: "自己的想法", quoteOrigin: "translation", quoteVariant: "interpretive")]
        try await library.saveState(state, bookID: book.id)
        let empty = try records()
        CloudMockProtocol.handler = { request in
            guard request.httpMethod == "POST" else { return (200, empty) }
            let value = try CloudJSON.decode(Self.body(request))
            if request.url?.path.hasSuffix("comments") == true {
                XCTAssertEqual(value["quoteOrigin"].string, "translation"); XCTAssertEqual(value["quoteLanguage"].string, "zh")
                XCTAssertEqual(value["quoteVariant"].string, "interpretive")
            } else {
                XCTAssertEqual(value["mode"].string, "parallel"); XCTAssertEqual(value["variant"].string, "interpretive")
            }
            return (200, try Self.progressReceipt(request, revision: 1))
        }
        try await sync.synchronize(book.id)
    }
    func testOlderChapterRefreshDoesNotReplaceReviewedTranslation() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        func row(_ text: String, status: String) -> CloudJSON {
            .object(["id":.string("passage-one"),"original":.string("A quiet page for reading."),"translations":.object(["literal":.object(["text":.string(text),"status":.string(status)]),"interpretive":.object(["text":.string("Independent meaning"),"status":.string(status)])])])
        }
        try await library.cacheCloudPassage(row("Reviewed wording", status: "reviewed"),bookID:book.id)
        try await library.cacheCloudPassages([row("Old draft",status:"draft")],bookID:book.id)
        let cached = try await library.readingTranslations(bookID:book.id)
        XCTAssertEqual(cached["passage-one"]?.literal,"Reviewed wording")
        XCTAssertEqual(cached["passage-one"]?.literalStatus,"reviewed")
    }
    func testChangingReadingModeAtTheSameAnchorStillSynchronizes() async throws {
        let library=try library(owner),book=try await library.importCloud(fixtureCopy()),sync=CloudBookSync(client:client(),library:library)
        let anchor=ReadingAnchor(chapterID:"chapter-one",passageID:"passage-one")
        var state=ReaderState();state.anchor=anchor;try await library.saveState(state,bookID:book.id)
        var revision=0,modes:[String]=[],variants:[String]=[]
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" {
                let value=try CloudJSON.decode(Self.body(request));revision += 1
                modes.append(value["mode"].string ?? "");variants.append(value["variant"].string ?? "")
                return (200,try Self.progressReceipt(request, revision: revision))
            }
            return (200,try self.records(position:.object(["chapterId":.string(anchor.chapterID),"passageId":.string(anchor.passageID),"contentVersion":.string("version-one"),"withinParagraph":.number(0),"revision":.number(Double(revision))])))
        }
        try await sync.synchronize(book.id)
        state.preferences.viewMode = .parallel;state.preferences.translationVariant = .interpretive
        // Display preferences now belong to the library profile; a per-book
        // progress snapshot cannot override that newer shared authority.
        try await library.saveReaderPreferences(state.preferences)
        try await library.saveState(state,bookID:book.id);try await sync.synchronize(book.id)
        XCTAssertEqual(modes,["en","parallel"]);XCTAssertEqual(variants,["literal","interpretive"])
    }
    func testCloudCopiesCannotEnterDeviceOrOtherAccount() async throws {
        let device = try library(), another = try library(other), value = try fixtureCopy()
        do { _ = try await device.importCloud(value); XCTFail("Device scope accepted private account content") } catch {}
        do { _ = try await another.importCloud(value); XCTFail("Wrong owner accepted private account content") } catch {}
        let own = try library(owner), book = try await own.importCloud(value)
        XCTAssertEqual(book.cloud?.ownerID, owner)
        XCTAssertEqual(book.chapters[0].passages[0].id, "passage-one")
        let verified = try await own.verify(book.id)
        XCTAssertTrue(verified)
    }
    func testCancelledCloudReplacementPreservesTheVerifiedCopyAndPersonalState() async throws {
        let library = try library(owner), copy = try fixtureCopy()
        let book = try await library.importCloud(copy)
        let passage = book.chapters[0].passages[0]
        let anchor = ReadingAnchor(chapterID: book.chapters[0].id, passageID: passage.id)
        var state = ReaderState()
        state.notes = [ReaderNote(anchor: anchor, quote: passage.text, body: "A local thought to preserve.")]
        state.drafts[anchor.key] = NoteDraft(anchor: anchor, quote: passage.text, body: "An unfinished local thought.")
        try await library.saveState(state, bookID: book.id)
        let folder = try await library.bookDirectory(book.id)
        let originalContent = try Data(contentsOf: folder.appendingPathComponent("cloud-content.json"))
        var replacement = copy
        var changed = try CloudJSON.decode(copy.content).object
        changed["acceptanceReplacement"] = .bool(true)
        replacement.content = try CloudJSON.encode(changed)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.importCloud(replacement, replaceExisting: true)
        }
        do { _ = try await cancelled.value; XCTFail("Cancelled replacement was published") }
        catch is CancellationError { }
        let actualState = try await library.state(book.id)
        let verified = try await library.verify(book.id)
        XCTAssertTrue(verified)
        XCTAssertEqual(actualState, state)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("cloud-content.json")), originalContent)
    }
    func testClientFencesWrongOwnerBeforeNetwork() async throws {
        CloudMockProtocol.handler = { _ in XCTFail("Wrong owner reached network"); return (200, Data("{}".utf8)) }
        do { _ = try await client().data(path: "/api/library", ownerID: other); XCTFail("Expected owner refusal") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
    }
    func testClientSuppliesOwnOriginAndOwnerAndPrivateCookie() async throws {
        CloudMockProtocol.handler = { [owner] request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://fixture.invalid")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "marginalia_session=isolated-fixture-session")
            return (200, Data("{}".utf8))
        }
        _ = try await client().data(path: "/api/library", ownerID: owner)
    }
    func testLateAccountResponseIsRejectedAfterSignOut() async throws {
        let client = client(), received = expectation(description: "Old account request started")
        let release = DispatchSemaphore(value: 0)
        CloudMockProtocol.handler = { request in
            if request.url!.path == "/api/library" {
                received.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            }
            return (200, Data("{}".utf8))
        }
        let read = Task { try await client.data(path: "/api/library", ownerID: owner) }
        await fulfillment(of: [received], timeout: 3)
        let logout = Task { await client.signOut() }
        try await Task.sleep(for: .milliseconds(80))
        let account = await client.activeAccount()
        XCTAssertNil(account)
        release.signal()
        do { _ = try await read.value; XCTFail("Stale account response escaped the generation fence") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
        await logout.value
    }
    func testOpenNotesReportLocalSyncStateEvenWhenTheAccountIsUnavailable() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one")
        let waiting = ReaderNote(anchor: anchor, quote: "quiet page", body: "Saved locally", quoteOrigin: "original")
        let failed = ReaderNote(anchor: anchor, quote: "quiet page", body: "A note that needs another sync", quoteOrigin: "original")
        let confirmed = ReaderNote(anchor: anchor, quote: "quiet page", body: "The service saved this note", quoteOrigin: "original")
        var state = ReaderState(); state.notes = [waiting, failed, confirmed]
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata()
        metadata.noteErrors[failed.id.uuidString] = "The last save was not confirmed."
        try await library.saveCloudMetadata(metadata, bookID: book.id)

        let token = UUID()
        await sync.claimReadingBook(book.id, token: token)
        let offlineResponse = Data("{}".utf8)
        CloudMockProtocol.handler = { _ in (503, offlineResponse) }
        let offline = try await sync.readingNotesPreview(book.id, token: token)
        XCTAssertEqual(offline.availability, .unavailable)
        XCTAssertEqual(offline.notes, state.notes)
        XCTAssertEqual(offline.syncStatus, [waiting.id: .pending, failed.id: .notConfirmed, confirmed.id: .pending])

        let saved: CloudJSON = .object([
            "id": .string(confirmed.id.uuidString.lowercased()), "bookId": .string("book-one"),
            "contentVersion": .string("version-one"), "passageId": .string(anchor.passageID),
            "text": .string(confirmed.body), "quote": .string(confirmed.quote), "quoteOrigin": .string("original"),
            "quoteLanguage": .string("en"), "origin": .string("user")
        ])
        let accountResponse = try records(notes: [saved])
        CloudMockProtocol.handler = { _ in (200, accountResponse) }
        let online = try await sync.readingNotesPreview(book.id, token: token)
        XCTAssertEqual(online.availability, .current)
        XCTAssertEqual(online.notes, state.notes)
        XCTAssertEqual(online.syncStatus, [waiting.id: .pending, failed.id: .notConfirmed])
        let durable = try await library.cloudMetadata(book.id)
        XCTAssertEqual(durable, metadata, "The preview is read-only.")
    }

    func testLostNoteReceiptIsConfirmedByTheSavedRecordWithoutAnotherWrite() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let note = ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2),
                              quote: "quiet page", body: "My offline note", quoteOrigin: "original")
        var state = ReaderState(); state.notes = [note]
        try await library.saveState(state, bookID: book.id)
        var saved: CloudJSON?, writes = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" {
                writes += 1
                saved = .object(try Self.noteReceipt(request))
                return (503, Data("{}".utf8))
            }
            return (200, try self.records(notes: saved.map { [$0] } ?? []))
        }
        try await sync.synchronize(book.id, pull: false)
        let unconfirmed = try await library.cloudMetadata(book.id)
        XCTAssertNil(unconfirmed.syncedNotes[note.id.uuidString])
        try await sync.synchronize(book.id, pull: false)
        let confirmed = try await library.cloudMetadata(book.id)
        XCTAssertEqual(confirmed.syncedNotes[note.id.uuidString], note.id.uuidString.lowercased())
        XCTAssertNil(confirmed.noteErrors[note.id.uuidString])
        XCTAssertEqual(writes, 1)
        let savedState = try await library.state(book.id)
        XCTAssertEqual(savedState.notes, [note])
    }

    func testMismatchedNoteReceiptDoesNotReplaceOrAcknowledgeTheLocalNote() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let note = ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"),
                              quote: "quiet page", body: "Keep my own words", quoteOrigin: "original")
        var state = ReaderState(); state.notes = [note]
        try await library.saveState(state, bookID: book.id)
        var remote: CloudJSON?, writes = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" {
                writes += 1
                var wrong = try Self.noteReceipt(request)
                wrong["text"] = .string("Different words under the same note identifier")
                remote = .object(wrong)
                return (201, try CloudJSON.encode(wrong))
            }
            return (200, try self.records(notes: remote.map { [$0] } ?? []))
        }
        try await sync.synchronize(book.id, pull: false)
        let unconfirmed = try await library.cloudMetadata(book.id)
        XCTAssertNil(unconfirmed.syncedNotes[note.id.uuidString])
        XCTAssertNotNil(unconfirmed.noteErrors[note.id.uuidString])
        try await sync.synchronize(book.id, pull: true)
        let final = try await library.cloudMetadata(book.id), savedState = try await library.state(book.id)
        XCTAssertEqual(savedState.notes, [note])
        XCTAssertNil(final.syncedNotes[note.id.uuidString])
        XCTAssertNotNil(final.noteErrors[note.id.uuidString])
        XCTAssertEqual(writes, 1)
    }

    func testFailedNoteUploadRemainsPendingAndRetryUsesSameID() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), client = client(), sync = CloudBookSync(client: client, library: library)
        var state = ReaderState()
        let note = ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"), quote: "quiet page", body: "My thought")
        state.notes = [note]; try await library.saveState(state, bookID: book.id)
        let records = try records()
        CloudMockProtocol.handler = { request in request.httpMethod == "POST" ? (503, Data("{}".utf8)) : (200, records) }
        try await sync.synchronize(book.id)
        let pending = try await library.cloudMetadata(book.id)
        XCTAssertNil(pending.syncedNotes[note.id.uuidString])
        XCTAssertNotNil(pending.noteErrors[note.id.uuidString])
        let assertionValue1 = try await library.state(book.id).notes
        XCTAssertEqual(assertionValue1, [note])
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" {
                let bytes = try Self.body(request), value = try CloudJSON.decode(bytes)
                XCTAssertEqual(value["id"].string, note.id.uuidString.lowercased())
                return (201, try CloudJSON.encode(Self.noteReceipt(request)))
            }
            return (200, records)
        }
        try await sync.synchronize(book.id)
        let assertionValue2 = try await library.cloudMetadata(book.id).syncedNotes[note.id.uuidString]
        XCTAssertEqual(assertionValue2, note.id.uuidString.lowercased())
    }
    func testRemoteNoteEditAndDeletionReachUnmodifiedLocalCopy() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var response = try records(notes: [note("First thought")])
        CloudMockProtocol.handler = { _ in (200, response) }
        try await sync.synchronize(book.id)
        let assertionValue3 = try await library.state(book.id).notes.first?.body
        XCTAssertEqual(assertionValue3, "First thought")
        response = try records(notes: [note("Edited on web")]); try await sync.synchronize(book.id)
        let assertionValue4 = try await library.state(book.id).notes.first?.body
        XCTAssertEqual(assertionValue4, "Edited on web")
        response = try records(notes: [note("Edited on web", deleted: true)]); try await sync.synchronize(book.id)
        let assertionValue5 = try await library.state(book.id).notes.isEmpty
        XCTAssertTrue(assertionValue5)
    }
    func testOversizeNoteDoesNotBlockOtherNotesOrProgress() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        let long = ReaderNote(anchor: anchor, quote: "quiet page", body: String(repeating: "🌿", count: 1001))
        let short = ReaderNote(anchor: anchor, quote: String(repeating: "q", count: 4001), body: "A bounded thought")
        var state = ReaderState(); state.notes = [long, short]; state.anchor = anchor
        try await library.saveState(state, bookID: book.id)
        let empty = try records()
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" {
                let value = try CloudJSON.decode(Self.body(request))
                if request.url!.path.hasSuffix("comments") {
                    XCTAssertEqual(value["text"].string, short.body)
                    XCTAssertEqual(value["quote"], .null)
                    return (201, try CloudJSON.encode(Self.noteReceipt(request)))
                }
                XCTAssertTrue(request.url!.path.hasSuffix("progress"))
                return (200, try Self.progressReceipt(request, revision: 1))
            }
            return (200, empty)
        }
        try await sync.synchronize(book.id)
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertNil(metadata.syncedNotes[long.id.uuidString])
        XCTAssertNotNil(metadata.noteErrors[long.id.uuidString])
        XCTAssertNotNil(metadata.syncedNotes[short.id.uuidString])
        XCTAssertEqual(metadata.positionRevision, 1)
        let saved = try await library.state(book.id)
        XCTAssertEqual(saved.notes, [long, short])
    }
    func testConcurrentNoteEditKeepsLocalVersionAndReportsConflict() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var response = try records(notes: [note("Baseline")])
        CloudMockProtocol.handler = { _ in (200, response) }
        try await sync.synchronize(book.id)
        var state = try await library.state(book.id); state.notes[0].body = "Local edit"; try await library.saveState(state, bookID: book.id)
        response = try records(notes: [note("Web edit")]); try await sync.synchronize(book.id)
        let assertionValue6 = try await library.state(book.id).notes.first?.body
        XCTAssertEqual(assertionValue6, "Local edit")
        let assertionValue7 = try await library.cloudMetadata(book.id).noteConflict
        XCTAssertTrue(assertionValue7)
    }
    func testExplicitDeviceChoiceIsNeverReversedByANewerRemoteRevision() async throws {
        for observedAt in [nil, "2026-11-01T11:00:00Z"] as [String?] {
            let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
            var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
            state.lastActivityAt = Date(timeIntervalSince1970: 1000)
            try await library.saveState(state, bookID: book.id)
            var metadata = CloudSyncMetadata(); metadata.positionConflict = true; metadata.remotePositionRevision = 4
            metadata.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
            try await library.saveCloudMetadata(metadata, bookID: book.id)
            var position: [String: CloudJSON] = ["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(5)]
            if let observedAt { position["observedAt"] = .string(observedAt) }
            var response = try records(position: .object(position))
            CloudMockProtocol.handler = { request in XCTAssertEqual(request.httpMethod, "GET", "An explicit choice cannot overwrite a revision that advanced after the choice"); return (200, response) }
            try await sync.resolvePosition(book.id, useDevice: true)
            let retained = try await library.state(book.id), pending = try await library.cloudMetadata(book.id)
            XCTAssertEqual(retained, state)
            XCTAssertTrue(pending.positionConflict)
            XCTAssertEqual(pending.remotePositionRevision, 5)
            XCTAssertEqual(pending.positionRevision, 4)
            XCTAssertTrue(pending.explicitDeviceChoice == true)
            response = try records(notes: [note("A remote thought while position choice is pending")], position: .object(position))
            try await sync.synchronize(book.id)
            let afterBackgroundPull = try await library.state(book.id)
            XCTAssertEqual(afterBackgroundPull.anchor, state.anchor, "A queued/background pull must respect the unresolved deliberate device choice")
            XCTAssertEqual(afterBackgroundPull.notes.first?.body, "A remote thought while position choice is pending")
            try await sync.resolvePosition(book.id, useDevice: false)
            let remoteChoice = try await library.cloudMetadata(book.id)
            XCTAssertNil(remoteChoice.explicitDeviceChoice)
        }
    }

    func testLegacyRemotePositionResumesQuietlyWithDeviceRecovery() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        try await library.saveState(state, bookID: book.id)
        let remote = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(4)]))
        CloudMockProtocol.handler = { request in XCTAssertEqual(request.httpMethod, "GET"); return (200, remote) }
        try await sync.synchronize(book.id)
        let resumed = try await library.state(book.id), metadata = try await library.cloudMetadata(book.id)
        XCTAssertNotEqual(resumed.anchor, state.anchor)
        XCTAssertFalse(metadata.positionConflict); XCTAssertEqual(metadata.positionRevision, 4)
        let recovery = try await library.positionRecoveries(book.id)
        XCTAssertEqual(recovery.map(\.anchor), [state.anchor!])
    }
    func testNewerRemoteReadingResumesBeforeOpeningAndRetainsOfflineCheckpoint() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        state.lastActivityAt = Date(timeIntervalSince1970: 1000)
        state.drafts[state.anchor!.key] = NoteDraft(anchor: state.anchor!, quote: "quiet", body: "Keep my draft")
        try await library.saveState(state, bookID: book.id)
        let remote = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(4), "observedAt": .string("2026-11-01T10:00:00Z")]))
        CloudMockProtocol.handler = { request in XCTAssertEqual(request.httpMethod, "GET"); return (200, remote) }
        try await sync.synchronize(book.id)
        let resumed = try await library.state(book.id), metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(resumed.anchor?.characterOffset, Int(Double(book.chapters[0].passages[0].text.unicodeScalars.count) * 0.8))
        XCTAssertEqual(resumed.drafts, state.drafts)
        XCTAssertFalse(metadata.positionConflict); XCTAssertEqual(metadata.positionRevision, 4)
        let recovered = try await library.positionRecoveries(book.id)
        XCTAssertEqual(recovered.map(\.anchor), [state.anchor!])
        try await sync.synchronize(book.id)
        let again = try await library.positionRecoveries(book.id)
        XCTAssertEqual(again, recovered)
        let otherLibrary = try self.library(other)
        do { _ = try await otherLibrary.positionRecoveries(book.id); XCTFail("Another account must not read this book recovery") } catch {}
    }

    func testRemoteReadingUpdateDoesNotJumpOrPromptInLiveReader() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        state.lastActivityAt = Date(timeIntervalSince1970: 1000)
        try await library.saveState(state, bookID: book.id)
        let remote = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(4), "observedAt": .string("2026-11-01T10:00:00Z")]))
        CloudMockProtocol.handler = { request in XCTAssertEqual(request.httpMethod, "GET"); return (200, remote) }
        try await sync.synchronize(book.id, pull: false)
        let unchanged = try await library.state(book.id), metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(unchanged, state); XCTAssertFalse(metadata.positionConflict); XCTAssertNil(metadata.lastError)
        try await sync.synchronize(book.id)
        let resumed = try await library.state(book.id)
        XCTAssertNotEqual(resumed.anchor, state.anchor)
    }

    func testNewerOfflineInteractionRebasesCASAndKeepsRemoteRecovery() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        state.lastActivityAt = try XCTUnwrap(ReadingRecency.date("2026-11-01T11:00:00Z"))
        try await library.saveState(state, bookID: book.id)
        let remote = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.1), "revision": .number(4), "observedAt": .string("2026-11-01T10:00:00Z")]))
        var writes = 0
        CloudMockProtocol.handler = { request in
            guard request.httpMethod == "POST" else { return (200, remote) }
            writes += 1; let payload = try CloudJSON.decode(Self.body(request))
            XCTAssertEqual(payload["baseRevision"].number, 4)
            XCTAssertEqual(payload["observedAt"].string, "2026-11-01T11:00:00.000Z")
            return (200, try Self.progressReceipt(request, revision: 5))
        }
        try await sync.synchronize(book.id)
        let actual = try await library.state(book.id), metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(actual, state); XCTAssertEqual(writes, 1); XCTAssertEqual(metadata.positionRevision, 5); XCTAssertFalse(metadata.positionConflict)
        let recovery = try await library.positionRecoveries(book.id)
        XCTAssertEqual(recovery.count, 1); XCTAssertEqual(recovery.first?.origin, "remote")
    }

    func testPositionWriteRaceRefetchesBeforePublishingTheNewerDeviceCheckpoint() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        let localAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        var state = ReaderState()
        state.anchor = localAnchor
        state.lastActivityAt = try XCTUnwrap(ReadingRecency.date("2026-11-01T11:00:00Z"))
        try await library.saveState(state, bookID: book.id)
        let first = try records()
        let concurrent = try records(position: .object([
            "chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "revision": .number(1),
            "withinParagraph": .number(0.4), "observedAt": .string("2026-11-01T10:00:00Z")
        ]))
        var attempted: [Double?] = []
        CloudMockProtocol.handler = { request in
            guard request.httpMethod == "POST" else { return (200, attempted.isEmpty ? first : concurrent) }
            let payload = try CloudJSON.decode(Self.body(request))
            attempted.append(payload["baseRevision"].number)
            if attempted.count == 1 { return (409, Data("{}".utf8)) }
            return (200, try Self.progressReceipt(request, revision: 2))
        }

        try await sync.synchronize(book.id, pull: false)

        let acknowledged = try await library.cloudMetadata(book.id)
        let recovery = try await library.positionRecoveries(book.id)
        XCTAssertEqual(attempted, [0, 1])
        XCTAssertEqual(acknowledged.positionRevision, 2)
        XCTAssertEqual(acknowledged.lastSyncedAnchor, localAnchor)
        XCTAssertEqual(recovery.map(\.revision), [1])
    }

    func testRepeatedPositionWriteRaceSurfacesPendingSyncWithoutAcknowledgingTheDevice() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        let sync = CloudBookSync(client: client(), library: library)
        var state = ReaderState()
        state.anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        try await library.saveState(state, bookID: book.id)
        let sameRevision = try records()
        var writes = 0
        CloudMockProtocol.handler = { request in
            guard request.httpMethod == "POST" else { return (200, sameRevision) }
            writes += 1
            return (409, Data("{}".utf8))
        }

        do {
            try await sync.synchronize(book.id, pull: false)
            XCTFail("A rejected write must not return a successful sync")
        } catch let error as CloudRequestError {
            XCTAssertEqual(error.status, 409)
        }
        let saved = try await library.state(book.id)
        let acknowledged = try await library.cloudMetadata(book.id)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(saved.anchor, state.anchor)
        XCTAssertNil(acknowledged.lastSyncedAnchor)
        XCTAssertNotNil(acknowledged.lastError)
    }

    func testTranslationCacheRetainsManifestIntegrityAndPrivateState() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy())
        var state = ReaderState(); state.notes = [ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"), quote: "quiet page", body: "Keep this thought")]
        try await library.saveState(state, bookID: book.id)
        try await library.cacheCloudPassage(.object(["id": .string("passage-one"), "original": .string("A quiet page for reading."), "translations": .object(["literal": .object(["text": .string("一页安静的阅读时光。"), "status": .string("draft")])])]), bookID: book.id)
        let assertionValue11 = try await library.verify(book.id)
        XCTAssertTrue(assertionValue11)
        let assertionValue12 = try await library.state(book.id)
        XCTAssertEqual(assertionValue12, state)
        let directory = try await library.bookDirectory(book.id)
        let cached = try CloudJSON.decode(Data(contentsOf: directory.appendingPathComponent("cloud-content.json")))
        XCTAssertEqual(cached["sections"].array[0]["paragraphs"].array[0]["translations"]["literal"]["text"].string, "一页安静的阅读时光。")
    }
    func testOpeningWaitsForExistingPullBeforeSavingReaderEdits() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let received = expectation(description: "First pull captured the old disk state")
        let openingStarted = expectation(description: "Second caller starts opening")
        let release = DispatchSemaphore(value: 0)
        let response = try records(notes: [note("Web thought")])
        CloudMockProtocol.handler = { _ in
            received.fulfill()
            guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            return (200, response)
        }
        let first = Task { try await sync.synchronize(book.id) }
        await fulfillment(of: [received], timeout: 3)
        let localNote = ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one"), quote: "quiet page", body: "Written after opening")
        let opening = Task {
            openingStarted.fulfill()
            try await sync.synchronize(book.id)
            var state = try await library.state(book.id)
            state.notes.append(localNote)
            try await library.saveState(state, bookID: book.id)
        }
        await fulfillment(of: [openingStarted], timeout: 3)
        // Give the old skip-on-running implementation a chance to write too early.
        try await Task.sleep(for: .milliseconds(80))
        release.signal()
        try await first.value; try await opening.value
        let state = try await library.state(book.id)
        XCTAssertTrue(state.notes.contains(localNote))
        XCTAssertTrue(state.notes.contains(where: { $0.body == "Web thought" }))
    }
    func testSynchronizationDrainsNewEditsAfterInFlightPush() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let first = ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2), quote: "quiet page", body: "First thought")
        let second = ReaderNote(anchor: first.anchor, quote: first.quote, body: "A later thought")
        var state = ReaderState(); state.notes = [first]; state.anchor = first.anchor
        try await library.saveState(state, bookID: book.id)
        let uploading = expectation(description: "The first snapshot is uploading")
        let release = DispatchSemaphore(value: 0)
        var remoteNotes: [CloudJSON] = [], remotePosition: CloudJSON = .null, revision = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod != "POST" { return (200, try self.records(notes: remoteNotes, position: remotePosition)) }
            let value = try CloudJSON.decode(Self.body(request))
            if request.url!.path.hasSuffix("comments") {
                if value["id"].string == first.id.uuidString.lowercased() {
                    uploading.fulfill()
                    guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
                }
                let record = try Self.noteReceipt(request)
                remoteNotes.append(.object(record)); return (201, try CloudJSON.encode(record))
            }
            revision += 1
            var position = value.object; position["revision"] = .number(Double(revision)); remotePosition = .object(position)
            return (200, try Self.progressReceipt(request, revision: revision))
        }
        let pushing = Task { try await sync.synchronize(book.id, pull: false) }
        await fulfillment(of: [uploading], timeout: 3)
        state.notes.append(second); state.anchor?.characterOffset = 8
        try await library.saveState(state, bookID: book.id)
        try await sync.synchronizeWhileReleasing(book.id, pull: false, release: release)
        try await pushing.value
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertEqual(metadata.syncedNotes[second.id.uuidString], second.id.uuidString.lowercased(), "An edit saved during a running upload must not wait for another lifecycle event")
        XCTAssertEqual(metadata.lastSyncedAnchor?.characterOffset, 8)
        XCTAssertEqual(remoteNotes.count, 2)
    }
    func testPullRequestedDuringPushIsNotLost() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let fetching = expectation(description: "The push has started reading remote records")
        let release = DispatchSemaphore(value: 0)
        let response = try records(notes: [note("A web thought")])
        var fetches = 0
        CloudMockProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            fetches += 1
            if fetches == 1 {
                fetching.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            }
            return (200, response)
        }
        let pushing = Task { try await sync.synchronize(book.id, pull: false) }
        await fulfillment(of: [fetching], timeout: 3)
        try await sync.synchronizeWhileReleasing(book.id, pull: true, release: release)
        try await pushing.value
        let state = try await library.state(book.id)
        XCTAssertEqual(state.notes.map(\.body), ["A web thought"])
        XCTAssertEqual(fetches, 2, "The upgraded pull should run once after the push")
    }
    func testSyncedOriginalNotesUseOnlyUniqueCurrentEditionSourcePoints() async throws {
        let library = try library(owner)
        var copy = try fixtureCopy()
        let prefix = "甲🚆e\u{0301} "
        copy.chapters[0].passages[0].text = prefix + "original quote. A repeat and another repeat."
        let book = try await library.importCloud(copy)
        let sync = CloudBookSync(client: client(), library: library)
        func entry(_ id: String, quote: String, layer: String = "original", edition: CloudJSON = .string("version-one")) -> CloudJSON {
            .object(["id": .string(id), "origin": .string("user"), "passageId": .string("passage-one"), "text": .string(id),
                     "quote": .string(quote), "quoteOrigin": .string(layer), "contentVersion": edition])
        }
        let bytes = try records(notes: [
            entry("unique", quote: "original quote"),
            entry("ambiguous", quote: "repeat"),
            entry("translated", quote: "original quote", layer: "translation"),
            entry("legacy", quote: "original quote", edition: .null)
        ])
        CloudMockProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, bytes)
        }
        let token = UUID()
        await sync.claimReadingBook(book.id, token: token)
        let expected = ["unique": prefix.unicodeScalars.count, "ambiguous": 0, "translated": 0, "legacy": 0]
        let preview = try await sync.readingNotesPreview(book.id, token: token)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: preview.notes.map { ($0.body, $0.anchor.characterOffset) }), expected)
        let whileReading = try await library.state(book.id)
        XCTAssertTrue(whileReading.notes.isEmpty)
        await sync.releaseReadingBook(book.id, token: token)
        try await sync.synchronize(book.id)
        let notes = try await library.state(book.id).notes
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: notes.map { ($0.body, $0.anchor.characterOffset) }), expected)
    }

    func testPullPreservesVerifiedLocalNoteOffset() async throws {
        let library = try library(owner)
        var copy = try fixtureCopy()
        copy.chapters[0].passages[0].text = "🌿 A quiet page for reading."
        let book = try await library.importCloud(copy), sync = CloudBookSync(client: client(), library: library)
        let local = ReaderNote(anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 4), quote: "quiet page", body: "An anchored thought")
        var state = ReaderState(); state.notes = [local]
        try await library.saveState(state, bookID: book.id)
        var remoteNotes: [CloudJSON] = []
        CloudMockProtocol.handler = { request in
            if request.httpMethod == "POST" {
                let record = try Self.noteReceipt(request)
                remoteNotes.append(.object(record)); return (201, try CloudJSON.encode(record))
            }
            return (200, try self.records(notes: remoteNotes))
        }
        try await sync.synchronize(book.id, pull: false)
        try await sync.synchronize(book.id)
        let pulled = try await library.state(book.id).notes
        XCTAssertEqual(pulled.count, 1)
        XCTAssertEqual(pulled.first?.anchor, local.anchor, "A cloud receipt without an offset must preserve the verified local selection")
        XCTAssertEqual(pulled.first?.quote, "quiet page")
    }
    func testPullDoesNotReuseLocalOffsetWhenRemoteQuoteChanges() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let local = ReaderNote(id: CloudBookSync.noteID("web-note"), anchor: ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2), quote: "quiet page", body: "A thought")
        var state = ReaderState(); state.notes = [local]
        try await library.saveState(state, bookID: book.id)
        var remote = note("A thought").object; remote["quote"] = .string("for reading.")
        let response = try records(notes: [.object(remote)])
        CloudMockProtocol.handler = { _ in (200, response) }
        try await sync.synchronize(book.id)
        let pulled = try await library.state(book.id).notes.first
        XCTAssertEqual(pulled?.quote, "for reading.")
        XCTAssertEqual(pulled?.anchor.characterOffset, 0, "An offset for a different quotation must not be reused")
    }
    func testFailedInFlightSynchronizationDoesNotAutomaticallyRetryPendingWork() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let fetching = expectation(description: "The first request is running")
        let release = DispatchSemaphore(value: 0)
        var requests = 0
        CloudMockProtocol.handler = { _ in
            requests += 1; fetching.fulfill()
            guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            return (503, Data("{}".utf8))
        }
        let first = Task { try await sync.synchronize(book.id, pull: false) }
        await fulfillment(of: [fetching], timeout: 3)
        do { try await sync.synchronizeWhileReleasing(book.id, pull: false, release: release); XCTFail("Expected the shared request failure") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 503) }
        do { try await first.value; XCTFail("Expected the first request failure") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 503) }
        XCTAssertEqual(requests, 1, "A failed worker must not automatically retry queued requests")
        let response = try records()
        CloudMockProtocol.handler = { _ in requests += 1; return (200, response) }
        try await sync.synchronize(book.id)
        XCTAssertEqual(requests, 2, "A later explicit retry must be allowed to start")
        let metadata = try await library.cloudMetadata(book.id)
        XCTAssertNil(metadata.lastError)
    }
    func testSynchronizationQueuedDuringPositionResolutionKeepsLatestDevicePosition() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let firstAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        var state = ReaderState(); state.anchor = firstAnchor
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata(); metadata.positionConflict = true; metadata.remotePositionRevision = 4
        metadata.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        let saving = expectation(description: "The explicit device position choice is uploading")
        let release = DispatchSemaphore(value: 0)
        var remotePosition: CloudJSON = .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.8), "revision": .number(4)])
        var writes = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod != "POST" { return (200, try self.records(position: remotePosition)) }
            writes += 1
            if writes == 1 {
                saving.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            }
            var position = try CloudJSON.decode(Self.body(request)).object
            position["revision"] = .number(Double(4 + writes)); remotePosition = .object(position)
            return (200, try Self.progressReceipt(request, revision: 4 + writes))
        }
        let resolving = Task { try await sync.resolvePosition(book.id, useDevice: true) }
        await fulfillment(of: [saving], timeout: 3)
        state.anchor?.characterOffset = 10
        try await library.saveState(state, bookID: book.id)
        try await sync.synchronizeWhileReleasing(book.id, pull: false, release: release)
        try await resolving.value
        try await sync.resolvePosition(book.id, useDevice: true)
        let saved = try await library.cloudMetadata(book.id)
        XCTAssertEqual(saved.lastSyncedAnchor?.characterOffset, 10)
        XCTAssertEqual(writes, 2, "The queued position is saved once; repeating a resolved choice must not write again")
        XCTAssertFalse(saved.positionConflict)
    }
    func testChoosingDevicePositionPublishesItEvenAfterReturningToLastSyncedAnchor() async throws {
        try await verifyDevicePositionChoice(opening: false)
    }
    func testChoosingDevicePositionPublishesBeforeTheOpeningReadFinishes() async throws {
        try await verifyDevicePositionChoice(opening: true)
    }
    private func verifyDevicePositionChoice(opening: Bool) async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let deviceAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        var state = ReaderState(); state.anchor = deviceAnchor
        state.lastActivityAt = ReadingTimeDate.parse("2026-11-19T12:00:00Z")
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata(); metadata.positionRevision = 1; metadata.lastSyncedAnchor = deviceAnchor
        metadata.positionConflict = true; metadata.remotePositionRevision = 4
        metadata.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        metadata.remoteActivityAt = ReadingTimeDate.parse("2026-11-20T12:00:00Z")
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        let token = UUID()
        if opening { await sync.claimReadingBook(book.id, token: token, opening: true) }
        let response = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"),
            "withinParagraph": .number(0.32), "revision": .number(4), "observedAt": .string("2026-11-20T12:00:00Z")]))
        var writes = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod != "POST" { return (200, response) }
            writes += 1
            let body = try CloudJSON.decode(Self.body(request))
            XCTAssertEqual(body["baseRevision"].number, 4)
            XCTAssertEqual(body["withinParagraph"].number, 0.08)
            return (200, try Self.progressReceipt(request, revision: 5))
        }
        if opening {
            let automatic = try await sync.openingPosition(book.id, token: token, checkpoint: state)
            XCTAssertNil(automatic, "An unresolved choice must not automatically open at the newer cloud point.")
        }
        try await sync.resolvePosition(book.id, useDevice: true, expectedRemote: metadata.pendingPositionChoice)
        let saved = try await library.state(book.id), resolved = try await library.cloudMetadata(book.id)
        XCTAssertEqual(saved.anchor, deviceAnchor, "Choosing this device must not pull the cloud anchor instead")
        XCTAssertEqual(resolved.lastSyncedAnchor, deviceAnchor)
        XCTAssertEqual(resolved.positionRevision, 5)
        XCTAssertFalse(resolved.positionConflict)
        XCTAssertEqual(writes, 1)
        if opening { await sync.releaseReadingBook(book.id, token: token) }
    }
    func testFailedDevicePositionChoiceKeepsConflictAndPendingDeviceAnchorForRetry() async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let deviceAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        var state = ReaderState(); state.anchor = deviceAnchor
        try await library.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata(); metadata.positionRevision = 1; metadata.lastSyncedAnchor = deviceAnchor
        metadata.positionConflict = true; metadata.remotePositionRevision = 4
        metadata.remoteAnchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 8)
        try await library.saveCloudMetadata(metadata, bookID: book.id)
        CloudMockProtocol.handler = { _ in (503, Data("{}".utf8)) }
        do { try await sync.resolvePosition(book.id, useDevice: true); XCTFail("Expected the failed cloud verification") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 503) }
        let failed = try await library.cloudMetadata(book.id)
        XCTAssertTrue(failed.positionConflict, "An unacknowledged device choice must retain its conflict context")
        XCTAssertEqual(failed.remotePositionRevision, 4)
        XCTAssertEqual(failed.remoteAnchor?.characterOffset, 8)
        XCTAssertNotEqual(failed.lastSyncedAnchor, deviceAnchor, "The device position must remain pending until acknowledged")
        let response = try records(position: .object(["chapterId": .string("chapter-one"), "passageId": .string("passage-one"), "withinParagraph": .number(0.32), "revision": .number(4)]))
        var writes = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod != "POST" { return (200, response) }
            writes += 1; return (200, try Self.progressReceipt(request, revision: 5))
        }
        try await sync.synchronize(book.id)
        let retried = try await library.cloudMetadata(book.id), saved = try await library.state(book.id)
        XCTAssertEqual(saved.anchor, deviceAnchor)
        XCTAssertEqual(retried.lastSyncedAnchor, deviceAnchor)
        XCTAssertFalse(retried.positionConflict)
        XCTAssertEqual(writes, 1)
    }
    func testFailedNoteUploadDoesNotAutomaticallyRetryQueuedSynchronization() async throws {
        try await checkQueuedNoteFailure(networkFailure: false)
    }
    func testLostNoteUploadReceiptDoesNotAutomaticallyRetryQueuedSynchronization() async throws {
        try await checkQueuedNoteFailure(networkFailure: true)
    }
    private func checkQueuedNoteFailure(networkFailure: Bool) async throws {
        let library = try library(owner), book = try await library.importCloud(fixtureCopy()), sync = CloudBookSync(client: client(), library: library)
        let anchor = ReadingAnchor(chapterID: "chapter-one", passageID: "passage-one", characterOffset: 2)
        let first = ReaderNote(anchor: anchor, quote: "quiet page", body: "The request with an unconfirmed receipt")
        let second = ReaderNote(anchor: anchor, quote: "quiet page", body: "A later thought")
        var state = ReaderState(); state.notes = [first]
        try await library.saveState(state, bookID: book.id)
        let uploading = expectation(description: "The first note request is running")
        let release = DispatchSemaphore(value: 0), response = try records()
        var writes = 0
        CloudMockProtocol.handler = { request in
            if request.httpMethod != "POST" { return (200, response) }
            writes += 1
            if writes == 1 {
                uploading.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
            }
            if networkFailure { throw URLError(.networkConnectionLost) }
            return (503, Data("{}".utf8))
        }
        let pushing = Task { try await sync.synchronize(book.id, pull: false) }
        await fulfillment(of: [uploading], timeout: 3)
        state.notes.append(second); try await library.saveState(state, bookID: book.id)
        try await sync.synchronizeWhileReleasing(book.id, pull: false, release: release)
        try await pushing.value
        XCTAssertEqual(writes, 1, "Queued work must not automatically resend a failed or unacknowledged note request")
        let failed = try await library.cloudMetadata(book.id)
        XCTAssertNil(failed.syncedNotes[first.id.uuidString])
        XCTAssertNotNil(failed.noteErrors[first.id.uuidString])
        CloudMockProtocol.handler = { request in
            if request.httpMethod != "POST" { return (200, response) }
            writes += 1; return (201, try CloudJSON.encode(Self.noteReceipt(request)))
        }
        try await sync.synchronize(book.id, pull: false)
        let retried = try await library.cloudMetadata(book.id)
        XCTAssertEqual(writes, 3, "A later explicit synchronization may retry the first note and upload the new one")
        XCTAssertNotNil(retried.syncedNotes[first.id.uuidString])
        XCTAssertNotNil(retried.syncedNotes[second.id.uuidString])
    }
    func testDownloadRejectsDuplicateParagraphIDs() async throws {
        let manifest = try CloudJSON.encode(["bookId": .string("book-one"), "contentVersion": .string("version-one"), "chapters": .array([.object(["id": .string("chapter-one"), "title": .string("One")])])])
        let passage = CloudJSON.object(["id": .string("duplicate"), "original": .string("Text")])
        let chapter = try CloudJSON.encode(["bookId": .string("book-one"), "contentVersion": .string("version-one"), "chapterId": .string("chapter-one"), "sections": .array([.object(["chapterId": .string("chapter-one"), "paragraphs": .array([passage, passage])])])])
        CloudMockProtocol.handler = { request in (200, request.url!.path.hasSuffix("reading-manifest") ? manifest : chapter) }
        do { _ = try await client().downloadReadingCopy(CloudShelfBook(id: "book-one", title: "Book", author: "", contentVersion: "version-one"), ownerID: owner); XCTFail("Duplicate IDs accepted") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
    }
    private static func noteReceipt(_ request: URLRequest) throws -> [String: CloudJSON] {
        var record = try CloudJSON.decode(body(request)).object
        record["bookId"] = .string("book-one")
        return record
    }

    private static func progressReceipt(_ request: URLRequest, revision: Int) throws -> Data {
        var position = try CloudJSON.decode(body(request)).object
        position.removeValue(forKey: "baseRevision"); position["revision"] = .number(Double(revision))
        return try CloudJSON.encode(position)
    }
    private static func body(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; data.append(buffer, count: count) }
        return data
    }
}

private extension CloudBookSync {
    /// This actor-inherited task releases the blocked transport only after synchronize
    /// has entered the actor and suspended on the existing worker. No timing sleep is needed.
    func synchronizeWhileReleasing(_ bookID: String, pull: Bool, release: DispatchSemaphore) async throws {
        let releasing = Task { [self] in _ = self; release.signal() }
        try await synchronize(bookID, pull: pull)
        await releasing.value
    }
}

final class CloudMockProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.lastPathComponent == "native-copy" {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self); return
        }
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (status, bytes) = try handler(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

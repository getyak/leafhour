import XCTest
import Foundation
import Observation
import UIKit
import LeafhourCore
@testable import Leafhour

@MainActor
final class LibraryActivityTests: XCTestCase {
    func testRestoredEmailMetadataKeepsTheSameAccountLibraryAndCachedShelf() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let owner = "00000000-0000-4000-8000-000000000344"
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        let library = try XCTUnwrap(model.library)
        let file = root.appendingPathComponent("Cached.txt")
        try Data("Synthetic source retained across account metadata changes.".utf8).write(to: file)
        let book = try await library.importFile(file)
        await model.loadCachedShelf()
        ActivityURLProtocol.respond = { _ in (0.05, ["user": ["id": owner, "email": "synthetic@example.invalid"]]) }
        await model.reload()
        XCTAssertTrue(library === model.library, "The account UID owns the library; refreshed email metadata must not recreate it")
        XCTAssertEqual(model.books.map(\.id), [book.id])
        XCTAssertEqual(model.account?.email, "synthetic@example.invalid")
    }

    func testUnchangedShelfRefreshDoesNotRepublishCloudBooks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let owner = "00000000-0000-4000-8000-000000000344"
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        ActivityURLProtocol.respond = { _ in (0, ["user": ["id": owner], "books": [["bookId": "saved", "title": "Saved", "contentVersion": "v1"]]]) }
        await model.synchronize(force: true)
        let changed = expectation(description: "Unchanged cloud shelf is not published")
        changed.isInverted = true
        withObservationTracking {
            _ = model.cloudBooks
            _ = model.accountShelf
        } onChange: { changed.fulfill() }
        await model.synchronize(force: true)
        await fulfillment(of: [changed], timeout: 0.05)
        XCTAssertEqual(model.cloudBooks.map(\.id), ["saved"])
    }
    func testForcedRefreshWaitsForTheInFlightShelfAndItsQueuedRecheck() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let owner = "00000000-0000-4000-8000-000000000344"
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        let started = expectation(description: "First shelf request started")
        let requestLock = NSLock(); var requestCount = 0
        ActivityURLProtocol.respond = { _ in
            let count = requestLock.withLock { requestCount += 1; return requestCount }
            if count == 1 { started.fulfill() }
            return (0.1, ["user": ["id": owner], "books": [["bookId": "saved", "title": "Saved", "contentVersion": "v1"]]])
        }
        let initial = Task { await model.synchronize() }
        await fulfillment(of: [started], timeout: 1)
        await model.synchronize(force: true)
        XCTAssertEqual(model.cloudBooks.map(\.id), ["saved"], "A refresh caller must not finish before the shared request")
        XCTAssertFalse(model.syncing, "A forced follow-up must finish before its caller resumes")
        await initial.value
        XCTAssertEqual(requestLock.withLock { requestCount }, 2, "The in-flight request and exactly one forced recheck both finish")
    }
    func testCachedShelfLoadsWithoutAuthenticationOrOpeningLastBook() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ActivityURLProtocol.self]
        ActivityURLProtocol.respond = { _ in XCTFail("Cache presentation must not wait on authentication"); return (0, ["user": NSNull()]) }
        let model = LibraryModel(root: root, cloud: CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, configuration: configuration), monitorNetwork: false)
        let file = root.appendingPathComponent("Cached.txt"); try Data("Saved source paragraph.".utf8).write(to: file)
        let library = try XCTUnwrap(model.library), book = try await library.importFile(file)
        try await library.setLastOpenedBook(book.id)
        await model.loadCachedShelf()
        XCTAssertEqual(model.books.map(\.id), [book.id]); XCTAssertNil(model.reader)
    }
    func testShelfReentryReusesThePresentedSnapshotUntilExplicitReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!)
        let model = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        let library = try XCTUnwrap(model.library)
        let first = root.appendingPathComponent("First.txt")
        try Data("A first synthetic book.".utf8).write(to: first)
        let book = try await library.importFile(first)
        await model.prepareCachedShelf()
        XCTAssertTrue(model.hasLoadedShelf)
        XCTAssertEqual(model.books.map(\.id), [book.id])

        let second = root.appendingPathComponent("Second.txt")
        try Data("A second synthetic book.".utf8).write(to: second)
        _ = try await library.importFile(second)
        await model.prepareCachedShelf()
        XCTAssertEqual(model.books.map(\.id), [book.id])
        await model.loadCachedShelf()
        XCTAssertEqual(model.books.count, 2)
    }

    func testAutomaticSyncReusesFreshShelfAndManualRefreshStillFetches() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let owner = "00000000-0000-4000-8000-000000000344"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "shelf-freshness-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        let lock = NSLock()
        var requests = 0
        ActivityURLProtocol.respond = { _ in
            lock.withLock { requests += 1 }
            return (0, ["user": ["id": owner], "books": [["bookId": "saved", "title": "Saved", "contentVersion": "v1"]]])
        }
        await model.synchronize()
        await model.prepareCachedShelf()
        await model.synchronize()
        XCTAssertEqual(lock.withLock { requests }, 1)
        await model.synchronize(force: true)
        XCTAssertEqual(lock.withLock { requests }, 2)
    }

    func testTwoCoverViewsShareTheDecodedThumbnailAndReadingItAgainReusesIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!)
        let model = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        let library = try XCTUnwrap(model.library)
        let source = root.appendingPathComponent("Illustrated.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 450))
        try renderer.writePDF(to: source) { context in
            context.beginPage()
            ("Synthetic cover" as NSString).draw(at: CGPoint(x: 24, y: 24), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }
        let book = try await library.importFile(source)
        let cover = model.coverResource(book)
        async let first = cover.load()
        async let second = cover.load()
        let (firstImage, secondImage) = await (first, second)
        let image = try XCTUnwrap(firstImage)
        XCTAssertTrue(secondImage === image)
        XCTAssertTrue(cover.cachedThumbnail === image)
        let reloaded = await model.coverResource(book).load()
        XCTAssertTrue(reloaded === image)
    }

    func testTwentyFourMiBTXTUploadReachesDuplicateLookup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let duplicateReached = expectation(description: "24 MiB TXT passes native model upload guard")
        ActivityURLProtocol.respond = { request in
            if request.url!.path == "/api/library/upload/duplicate" { duplicateReached.fulfill() }
            return (0, [:]) // Stop after duplicate lookup with no valid signed target.
        }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: "00000000-0000-4000-8000-000000000344", email: nil), token: "synthetic-upload-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://upload.test")!, credential: credential, configuration: config)
        let model = LibraryModel(root: root.appendingPathComponent("library"), cloud: cloud, credential: credential, monitorNetwork: false)
        let file = root.appendingPathComponent("Synthetic.txt")
        try Data(repeating: 97, count: 24 * 1024 * 1024).write(to: file)
        let library = try XCTUnwrap(model.library), book = try await library.importFile(file)
        await model.upload(book)
        await fulfillment(of: [duplicateReached], timeout: 2)
        XCTAssertFalse(model.busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testImportCompletesOnShelfWithoutAutomaticallyOpeningReader() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Quiet import.txt")
        try Data("An isolated source for the shelf completion check.".utf8).write(to: file)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ActivityURLProtocol.self]
        ActivityURLProtocol.respond = { _ in (0, ["user": NSNull(), "books": []]) }
        defer { ActivityURLProtocol.respond = nil }
        let model = LibraryModel(root: root.appendingPathComponent("library"), cloud: CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, configuration: configuration), monitorNetwork: false)
        await model.reload()
        model.receivePickedBook(.success(file), in: model.importAccountContext)
        let deadline = Date().addingTimeInterval(10)
        while model.busy && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.books.count, 1)
        XCTAssertNil(model.reader, "Completion must not interrupt another activity or leave the shelf")
    }

    func testLeavingAccountClearsItsImportFilenameAndCompletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ActivityURLProtocol.self]
        ActivityURLProtocol.respond = { _ in (0, ["user": NSNull(), "books": []]) }
        let credential = CloudCredential(account: CloudAccount(id: "00000000-0000-4000-8000-000000000344", email: nil), token: "isolated-account-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        let pickerContext = model.importAccountContext
        model.importActivity = LibraryImportActivity(filename: "Account A private filename.txt")
        await model.signOut()
        XCTAssertNil(model.account)
        XCTAssertNil(model.importActivity, "A prior account's source title must never appear in the device or another account's shelf")
        let lateFile = root.appendingPathComponent("Delayed selection.txt")
        try Data("The original owner chose this file.".utf8).write(to: lateFile)
        model.receivePickedBook(.success(lateFile), in: pickerContext)
        XCTAssertEqual(model.message, L("账号已切换，请回到自己的书房重新选择。"))
        XCTAssertFalse(model.busy, "A stale file picker must not start a device import")
        XCTAssertTrue(model.books.isEmpty)
        XCTAssertNil(model.importActivity)
    }

    func testExpiredStartupSessionClearsBusyImportAndItsFilename() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ActivityURLProtocol.self]
        ActivityURLProtocol.respond = { _ in (0, ["user": NSNull(), "books": []]) }
        let credential = CloudCredential(account: CloudAccount(id: "00000000-0000-4000-8000-000000000344", email: nil), token: "isolated-expired-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        model.busy = true; model.activityCanCancel = true
        model.importActivity = LibraryImportActivity(filename: "Expired account source.txt")
        await model.reload()
        XCTAssertNil(model.account)
        XCTAssertFalse(model.busy, "The new device library must not inherit a stale operation lock")
        XCTAssertFalse(model.activityCanCancel)
        XCTAssertNil(model.importActivity)
    }

    func testQueuedChapterProgressCannotRegressVerification() {
        let activity = LibraryImportActivity(filename: "Fixture.epub")
        activity.receive(ImportProgress(stage: .verifying))
        let verifiedStatus = activity.status
        activity.receive(ImportProgress(stage: .extracting, completed: 25, total: 100))
        XCTAssertEqual(activity.status, verifiedStatus)
        XCTAssertNil(activity.fraction)
    }

    private struct HistoryFixture {
        let root: URL
        let model: LibraryModel
        let library: OfflineLibrary
        let source: LocalBook
        let target: LocalBook
        let rows: [ReadingTimeSnapshot]
        let original: Data
        let state: ReaderState
        let probe: HistoryUploadProbe
    }
    private func historyUploadFixture() async throws -> HistoryFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = "00000000-0000-4000-8000-000000000344"
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { HistoryUploadProtocol.install(nil); try? FileManager.default.removeItem(at: root) }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [HistoryUploadProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-history-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://history.leafhour.test")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root.appendingPathComponent("library"), cloud: cloud, credential: credential, monitorNetwork: false)
        let library = try XCTUnwrap(model.library)
        let original = Data("A unique invented paragraph for the upload history boundary.".utf8)
        let file = root.appendingPathComponent("Synthetic history.txt"); try original.write(to: file)
        let source = try await library.importFile(file)
        let sourceChapter = try XCTUnwrap(source.chapters.first), passage = try XCTUnwrap(sourceChapter.passages.first)
        let anchor = ReadingAnchor(chapterID: sourceChapter.id, passageID: passage.id)
        let chapters = try JSONDecoder().decode([BookChapter].self, from: JSONSerialization.data(withJSONObject: [["id": "remote-chapter", "title": "Synthetic chapter", "sourcePath": "remote-chapter", "passages": [["id": "remote-passage", "text": passage.text, "heading": false]]]]))
        let identity = CloudBookIdentity(ownerID: owner, bookID: "uploaded-history", contentVersion: "history-v1", sourceFormat: "txt")
        let content: [String: Any] = ["bookId": identity.bookID, "contentVersion": identity.contentVersion, "source": ["format": "txt"], "sections": [["chapterId": "remote-chapter", "paragraphs": [["id": "remote-passage", "original": passage.text, "translations": [:]]]]]]
        // Pre-existing verified copy exercises the real upload/migration path
        // without conflating this queue test with the separate download tests.
        let target = try await library.importCloud(CloudReadingCopy(identity: identity, title: "Synthetic history", author: "", chapters: chapters, content: JSONSerialization.data(withJSONObject: content)))
        var rows: [ReadingTimeSnapshot] = []
        let base = Date(timeIntervalSince1970: 1_793_491_200)
        for index in 0..<25 {
            let started = base.addingTimeInterval(Double(index * 10))
            var clock = ReadingActivityClock()
            try clock.start(bookID: source.id, contentVersion: source.sourceVersion, anchor: anchor, timeZone: "UTC", at: started, id: String(format: "history-%02d", index))
            clock.tick(at: started.addingTimeInterval(2))
            let row = try XCTUnwrap(clock.finish(at: started.addingTimeInterval(2)))
            try await library.retainReadingTime(row, bookID: source.id); rows.append(row)
        }
        var state = try await library.state(source.id)
        state.anchor = anchor; state.lastActivityAt = rows.last?.endedAt
        state.drafts[anchor.key] = NoteDraft(anchor: anchor, quote: passage.text, body: "An unfinished synthetic draft stays with the source.")
        try await library.saveState(state, bookID: source.id)
        let probe = HistoryUploadProbe(owner: owner, library: library, targetID: target.id, original: original)
        HistoryUploadProtocol.install(probe)
        await model.reload()
        return HistoryFixture(root: root.appendingPathComponent("library"), model: model, library: library, source: source, target: target, rows: rows, original: original, state: state, probe: probe)
    }

    func testUploadingOriginalKeepsItsSourceReadableBeforeTransferCompletes() async throws {
        let fixture = try await historyUploadFixture(), gate = HistoryUploadGate()
        await fixture.probe.holdUpload(gate)
        let work = Task { await fixture.model.upload(fixture.source) }
        for _ in 0..<100 {
            if await gate.arrived { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let arrived = await gate.arrived
        let readableID = fixture.model.importActivity?.bookID
        let wasRunning = fixture.model.importActivity?.isRunning
        await fixture.model.open(fixture.source)
        let sourceWasOpened = fixture.model.reader?.book.id == fixture.source.id
        await gate.release(); await work.value
        XCTAssertTrue(arrived)
        XCTAssertEqual(wasRunning, true)
        XCTAssertEqual(readableID, fixture.source.id, "Upload progress must retain the already readable local source")
        XCTAssertTrue(sourceWasOpened, "Reading the local source must not await transfer or cloud-copy download")
    }

    func testUploadDefersMigrationWhileSourceReaderHasNewWork() async throws {
        let fixture = try await historyUploadFixture()
        await fixture.model.open(fixture.source)
        let session = try XCTUnwrap(fixture.model.reader)
        let anchor = try XCTUnwrap(session.currentAnchor)
        let note = ReaderNote(anchor: anchor, quote: fixture.source.chapters[0].passages[0].text, body: "New source work stays owned by this active reader.")
        session.state.notes.append(note); session.save()
        let saved = await session.flush(); XCTAssertTrue(saved.succeeded)
        await fixture.model.upload(fixture.source)
        let pending = try await fixture.library.pendingUpload(fixture.source.id, ownerID: "00000000-0000-4000-8000-000000000344", sourceVersion: fixture.source.sourceVersion)
        XCTAssertNotNil(pending?.bookID, "A receipt must stay pending until source reading ends and its latest work can migrate")
        XCTAssertTrue(fixture.model.reader === session)
        XCTAssertEqual(session.state.notes.last?.id, note.id)
        XCTAssertEqual(fixture.model.importActivity?.bookID, fixture.source.id, "Deferred upload keeps the actual readable local source, not a completed cloud migration")
        let target = try await fixture.library.state(fixture.target.id)
        XCTAssertFalse(target.notes.contains { $0.id == note.id }, "An active source cannot be migrated from an earlier snapshot")
    }

    private func reopenedUploadModel(_ fixture: HistoryFixture) async -> LibraryModel {
        let credential = CloudCredential(account: CloudAccount(id: "00000000-0000-4000-8000-000000000344", email: nil), token: "isolated-history-fixture")
        let model = LibraryModel(root: fixture.root, cloud: fixture.model.cloud, credential: credential, monitorNetwork: false)
        await model.reload()
        return model
    }
    func testLostUploadReceiptResumesFrozenKeepWithoutPromptAcrossRestart() async throws {
        let fixture = try await historyUploadFixture()
        await fixture.probe.loseNextReceipt()
        await fixture.model.upload(fixture.source)
        let model = await reopenedUploadModel(fixture)
        let retry = Task { await model.upload(fixture.source) }
        await Task.yield()
        for _ in 0..<100 {
            if model.duplicateRequest != nil { XCTFail("Retry must not offer a new choice"); model.resolveDuplicate(.keep) }
            if !model.busy { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await retry.value
        let requests = await fixture.probe.uploadIntents
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first, requests.last)
        XCTAssertEqual(requests.last?["policy"], "keep")
        let accepted = await fixture.probe.successfulIDs
        XCTAssertEqual(accepted, fixture.rows.map(\.id))
        let duplicateCalls = await fixture.probe.duplicateCalls
        XCTAssertEqual(duplicateCalls, 1)
    }
    func testSavedReceiptResumesFailedDownloadWithoutSendingOriginalAgain() async throws {
        let fixture = try await historyUploadFixture()
        let directory = try await fixture.library.bookDirectory(fixture.target.id)
        let backup = fixture.root.appendingPathComponent("target-recovery")
        try FileManager.default.moveItem(at: directory, to: backup)
        await fixture.model.reload()
        await fixture.model.upload(fixture.source)
        let pending = try await fixture.library.pendingUpload(fixture.source.id, ownerID: "00000000-0000-4000-8000-000000000344", sourceVersion: fixture.source.sourceVersion)
        XCTAssertEqual(pending?.bookID, "uploaded-history")
        try FileManager.default.moveItem(at: backup, to: directory)
        let model = await reopenedUploadModel(fixture)
        await model.upload(fixture.source)
        let requests = await fixture.probe.uploadIntents
        XCTAssertEqual(requests.count, 1, "A trusted saved receipt resumes download/migration directly")
        let accepted = await fixture.probe.successfulIDs
        XCTAssertEqual(accepted, fixture.rows.map(\.id))
    }
    func testExplicitNewRetryRetainsOperationThenNextDeliberateCopyGetsNewID() async throws {
        let fixture = try await historyUploadFixture()
        _ = try await fixture.library.beginUpload(fixture.source.id, ownerID: "00000000-0000-4000-8000-000000000344", sourceVersion: fixture.source.sourceVersion, policy: .new)
        await fixture.probe.loseNextReceipt()
        await fixture.model.upload(fixture.source)
        let model = await reopenedUploadModel(fixture)
        await model.upload(fixture.source)
        let firstRequests = await fixture.probe.uploadIntents
        XCTAssertEqual(firstRequests.count, 2)
        XCTAssertEqual(firstRequests.first, firstRequests.last)
        XCTAssertEqual(firstRequests.last?["policy"], "new")
        let next = Task { await model.upload(fixture.source) }
        for _ in 0..<200 {
            if model.duplicateRequest != nil { model.resolveDuplicate(.new); break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await next.value
        let all = await fixture.probe.uploadIntents
        XCTAssertEqual(all.count, 3)
        XCTAssertNotEqual(all.last?["operation"], all.first?["operation"])
        let targetState = try await fixture.library.state(fixture.target.id)
        XCTAssertNil(targetState.anchor, "Explicit new must not migrate the source's position")
    }
    func testUploadingWhileTargetIsOpenPreservesReaderSnapshotAndDefersMigration() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let fixture = try await historyUploadFixture()
        await fixture.model.open(fixture.target)
        let reader = try XCTUnwrap(fixture.model.reader)
        let before = try await fixture.library.state(fixture.target.id)
        await fixture.model.upload(fixture.source)
        XCTAssertTrue(fixture.model.reader === reader)
        let after = try await fixture.library.state(fixture.target.id)
        XCTAssertEqual(after, before)
        XCTAssertTrue(fixture.model.message?.contains("本次未迁移个人记录") == true)
        let retained = try await fixture.library.readingTimeLedger(bookID: fixture.source.id)
        XCTAssertEqual(retained.pending, fixture.rows)
    }

    func testUploadingTwentyFiveLocalSessionsDrainsBeforeTheTwentyFirstAndKeepsTheSource() async throws {
        let fixture = try await historyUploadFixture()
        await fixture.model.upload(fixture.source)
        let accepted = await fixture.probe.successfulIDs
        XCTAssertEqual(accepted, fixture.rows.map(\.id))
        XCTAssertEqual(Set(accepted).count, 25, "Every stable session ID must be transferred once")
        let firstPending = await fixture.probe.firstSendPendingCount, firstRetained = await fixture.probe.firstSendRetainedCount
        XCTAssertEqual(firstPending, 20)
        XCTAssertEqual(firstRetained, 20, "The first drain must run before the twenty-first target entry is retained")
        let target = try await fixture.library.readingTimeLedger(bookID: fixture.target.id)
        XCTAssertTrue(target.pending.isEmpty)
        XCTAssertEqual(target.snapshots.map(\.id), fixture.rows.map(\.id))
        XCTAssertTrue(target.snapshots.allSatisfy { $0.bookId == "uploaded-history" && $0.contentVersion == "history-v1" })
        XCTAssertEqual(target.snapshots.map(\.segments), fixture.rows.map(\.segments))
        let source = try await fixture.library.readingTimeLedger(bookID: fixture.source.id)
        XCTAssertEqual(source.pending, fixture.rows)
        let state = try await fixture.library.state(fixture.source.id), originalURL = try await fixture.library.originalURL(fixture.source.id)
        XCTAssertEqual(state, fixture.state)
        XCTAssertEqual(try Data(contentsOf: originalURL), fixture.original)
        XCTAssertFalse(fixture.model.message?.contains("尚未完成") == true, fixture.model.message ?? "")
    }

    func testPartialHistoryBatchFailureRetainsPendingAndSourceThenRetriesStableIDs() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let fixture = try await historyUploadFixture()
        await fixture.probe.failAfterSuccessfulWrites(10)
        await fixture.model.upload(fixture.source)
        let target = try await fixture.library.readingTimeLedger(bookID: fixture.target.id)
        XCTAssertEqual(target.pending.map(\.id), Array(fixture.rows.dropFirst(10)).map(\.id))
        XCTAssertEqual(target.snapshots.count, 25)
        let source = try await fixture.library.readingTimeLedger(bookID: fixture.source.id)
        XCTAssertEqual(source.pending, fixture.rows)
        let preservedState = try await fixture.library.state(fixture.source.id)
        XCTAssertEqual(preservedState, fixture.state)
        XCTAssertTrue(fixture.model.message?.contains("阅读时段待同步") == true, fixture.model.message ?? "No pending-history message")
        await fixture.probe.failAfterSuccessfulWrites(nil)
        await fixture.model.upload(fixture.source)
        let accepted = await fixture.probe.successfulIDs
        XCTAssertEqual(accepted, fixture.rows.map(\.id), "A partial retry must reuse stable IDs without re-uploading acknowledged rows")
        let completed = try await fixture.library.readingTimeLedger(bookID: fixture.target.id)
        XCTAssertTrue(completed.pending.isEmpty)
        let preservedRows = try await fixture.library.readingTimeLedger(bookID: fixture.source.id).pending
        let originalURL = try await fixture.library.originalURL(fixture.source.id)
        XCTAssertEqual(preservedRows, fixture.rows)
        XCTAssertEqual(try Data(contentsOf: originalURL), fixture.original)
    }
    func testStartupKeepsLatestActualReadingOnShelfUntilExplicitlyOpened() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(root: root, monitorNetwork: false), library = try XCTUnwrap(model.library)
        var imported: [LocalBook] = []
        for index in 0..<2 {
            let file = root.appendingPathComponent("book-\(index).txt")
            try Data("Unique synthetic book \(index). Source for startup continuity.".utf8).write(to: file)
            let book = try await library.importFile(file); imported.append(book)
            var state = try await library.state(book.id)
            state.anchor = ReadingAnchor(chapterID: book.chapters[0].id, passageID: book.chapters[0].passages[0].id, characterOffset: index + 2)
            state.lastActivityAt = Date(timeIntervalSince1970: Double(100 + index))
            try await library.saveState(state, bookID: book.id)
        }
        try await library.setLastOpenedBook(imported[0].id)
        await model.reload()
        XCTAssertNil(model.reader)
        XCTAssertEqual(model.recentShelfItem?.local?.id, imported[1].id)
        await model.open(imported[1])
        XCTAssertEqual(model.reader?.book.id, imported[1].id)
        XCTAssertEqual(model.reader?.currentAnchor?.characterOffset, 3)
        model.reader = nil
        await model.reload()
        XCTAssertNil(model.reader, "Returning to the shelf must never automatically reopen a book")
    }

    func testStartupRefreshesCloudShelfWithoutPresentingReaderUntilExplicitOpen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = "00000000-0000-4000-8000-000000000344"
        addTeardownBlock { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://leafhour.test")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        let library = try XCTUnwrap(model.library)
        var imported: [LocalBook] = []
        for id in ["older", "recent"] {
            let identity = CloudBookIdentity(ownerID: owner, bookID: id, contentVersion: "v1", sourceFormat: "text")
            let chapter = try JSONDecoder().decode(BookChapter.self, from: JSONSerialization.data(withJSONObject: ["id": "c1", "title": "One", "sourcePath": "one", "passages": [["id": "p1", "text": "A unique source paragraph for " + id + " reading continuity.", "heading": false]]]))
            let passage = chapter.passages[0]
            let content = try CloudJSON.encode(["bookId": .string(id), "contentVersion": .string("v1"), "sections": .array([.object(["chapterId": .string("c1"), "paragraphs": .array([.object(["id": .string("p1"), "original": .string(passage.text), "translations": .object([:])])])])])])
            imported.append(try await library.importCloud(CloudReadingCopy(identity: identity, title: id, author: "Fixture", chapters: [chapter], content: content)))
        }
        try await library.setLastOpenedBook(imported[0].id)
        ActivityURLProtocol.respond = { request in
            let path = request.url!.path
            if path == "/api/auth/session" { return (0, ["user": ["id": owner]]) }
            if path.hasSuffix("/records") {
                XCTAssertEqual(request.httpMethod, "GET")
                return (0, ["bookId": "recent", "contentVersion": "v1", "comments": [], "questions": [], "position": ["chapterId": "c1", "passageId": "p1", "withinParagraph": 0.5, "revision": 7, "observedAt": "2026-11-01T11:00:00Z"]])
            }
            XCTAssertEqual(path, "/api/library"); XCTAssertEqual(request.url?.query, "view=account")
            return (0, ["user": ["id": owner], "books": [["bookId": "older", "title": "older", "contentVersion": "v1", "lastReadAt": "2026-11-01T10:00:00Z"], ["bookId": "recent", "title": "recent", "contentVersion": "v1", "lastReadAt": "2026-11-01T11:00:00Z"]]])
        }
        await model.reload()
        await model.synchronize()
        XCTAssertNil(model.reader)
        XCTAssertEqual(model.recentShelfItem?.cloud?.id, "recent")
        await model.open(imported[1])
        let reader = try XCTUnwrap(model.reader)
        XCTAssertEqual(reader.book.cloud?.bookID, "recent")
        XCTAssertEqual(reader.currentAnchor?.characterOffset, reader.book.chapters[0].passages[0].text.unicodeScalars.count / 2)
        XCTAssertFalse(model.syncIssues[reader.book.id]?.positionConflict ?? true)
    }

    func testCompleteAccountSnapshotKeepsArchivedPinsStatusAndCloudOnlyRecentOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = "00000000-0000-4000-8000-000000000344"
        addTeardownBlock { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let wire: [String: Any] = [
            "kind": "leafhour-account-shelf-v1", "user": ["id": owner], "shelfRevision": 4,
            "shelf": ["revision": 4, "order": ["recent"], "archived": ["hidden": "2026-11-01T10:00:00Z"], "pinned": ["recent"], "pinsInitialized": true],
            "books": [["bookId": "recent", "contentVersion": "v1", "title": "Read on another device", "readingStateReady": true, "journey": ["status": "finished"], "lastReadAt": "2026-11-01T11:00:00Z", "resume": ["chapterId": "c1", "passageId": "p1", "label": "A saved chapter", "observedAt": "2026-11-01T11:00:00Z"]]],
            "archivedBooks": [["bookId": "hidden", "contentVersion": "v1", "title": "Hidden book"]]
        ]
        ActivityURLProtocol.respond = { _ in (0, wire) }
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://leafhour.test")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        await model.synchronize()
        XCTAssertEqual(model.accountShelf?.archivedBookIDs, ["hidden"])
        XCTAssertEqual(model.accountShelf?.pinnedBookIDs, ["recent"])
        XCTAssertEqual(model.cloudBooks.first?.readingStatus, .finished)
        XCTAssertNil(model.continuingShelfItem, "A finished book stays recent but is not the current Continue Reading target")
        XCTAssertEqual(model.recentShelfItem?.id, "cloud:recent")
        XCTAssertNil(model.recentShelfItem?.local)
        XCTAssertNil(model.reader, "Refreshing account metadata must not auto-download or open a book")
        ActivityURLProtocol.respond = nil
        let offline = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        await offline.reload()
        XCTAssertEqual(offline.accountShelf, model.accountShelf)
        XCTAssertEqual(offline.recentShelfItem?.cloud?.resume?.label, "A saved chapter")
        XCTAssertNil(offline.reader, "Account cold restoration must retain an explicit continuation choice")
    }
    func testShelfReloadKeepsRemoteCoverMetadataOffline() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner="00000000-0000-4000-8000-000000000344", path="/book-covers/alice-640.webp?v=abc123"
        addTeardownBlock { try? FileManager.default.removeItem(at:root);ActivityURLProtocol.respond=nil }
        ActivityURLProtocol.respond = { _ in (0,["user":["id":owner],"books":[["bookId":"alice","title":"Alice","author":"Carroll","contentVersion":"v1","coverImage":path]]]) }
        let configuration=URLSessionConfiguration.ephemeral;configuration.protocolClasses=[ActivityURLProtocol.self]
        let credential=CloudCredential(account:CloudAccount(id:owner,email:nil),token:"isolated-fixture")
        let cloud=CloudLibraryClient(baseURL:URL(string:"https://leafhour.test")!,credential:credential,configuration:configuration)
        let model=LibraryModel(root:root,cloud:cloud,credential:credential,monitorNetwork:false)
        await model.synchronize();await model.reload()
        XCTAssertEqual(model.cloudBooks.first?.coverPath,path,"A successful sync and its reload must retain the actual remote artwork URL")
    }

    func testShelfSyncPersistsAdditionDatesForOfflineReloadWithoutInventingLegacyDates() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = "00000000-0000-4000-8000-000000000344"
        let timestamp = "2026-10-31T00:30:00.125Z"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let expected = try XCTUnwrap(formatter.date(from: timestamp))
        addTeardownBlock { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        ActivityURLProtocol.respond = { _ in
            (0, ["user": ["id": owner], "books": [
                ["bookId": "legacy", "title": "Legacy cache", "author": "", "contentVersion": "v1"],
                ["bookId": "new", "title": "New arrival", "author": "", "contentVersion": "v1", "addedAt": timestamp]
            ]])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://leafhour.test")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        await model.synchronize()

        let library = try XCTUnwrap(model.library)
        let data = try await library.cloudView("shelf")
        let cached = try CloudShelfSnapshot(cacheData: XCTUnwrap(data), ownerID: owner)
        XCTAssertEqual(cached.books.last?.addedAt, expected)
        XCTAssertNil(cached.books.first?.addedAt)

        let reloaded = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        await reloaded.reload()
        XCTAssertEqual(reloaded.cloudBooks.last?.addedAt, expected)
        XCTAssertNil(reloaded.cloudBooks.first?.addedAt)
        XCTAssertEqual(LibraryPresentation.items(local: [], cloud: reloaded.cloudBooks).map(\.id), ["cloud:new", "cloud:legacy"])

        let other = try OfflineLibrary(root: root, scope: .account(UUID(uuidString: "00000000-0000-4000-8000-000000000345")!))
        let otherCache = try await other.cloudView("shelf")
        XCTAssertNil(otherCache, "Shelf metadata must remain in its original account's offline space")
    }

    func testCancellingCloudDownloadDoesNotPublishIncompleteBookOrShowAnError() async throws {
        let previousLanguage = UserDefaults.standard.object(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { UserDefaults.standard.set(previousLanguage, forKey: InterfaceLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("zh-Hans")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root); ActivityURLProtocol.respond = nil }
        let owner = "00000000-0000-4000-8000-000000000317"
        let chapterStarted = expectation(description: "chapter request started")
        ActivityURLProtocol.respond = { request in
            let path = request.url!.path
            if path == "/api/auth/session" { return (0, ["user": ["id": owner]]) }
            if path.hasSuffix("reading-manifest") {
                return (0, ["bookId": "quiet-book", "contentVersion": "v1", "title": "A Quiet Book", "chapters": [["id": "c1", "title": "One"]]])
            }
            if path.contains("/chapters/") {
                chapterStarted.fulfill()
                return (0.3, ["bookId": "quiet-book", "contentVersion": "v1", "chapterId": "c1", "sections": [["chapterId": "c1", "paragraphs": [["id": "p1", "original": "An isolated acceptance passage."]]]]])
            }
            if path == "/api/library" { return (0, ["user": ["id": owner], "books": []]) }
            return (0, ["bookId": "quiet-book", "contentVersion": "v1", "comments": [], "questions": []])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ActivityURLProtocol.self]
        let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "isolated-fixture")
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://leafhour.test")!, credential: credential, configuration: configuration)
        let model = LibraryModel(root: root, cloud: cloud, credential: credential, monitorNetwork: false)
        let work = Task { await model.download(CloudShelfBook(id: "quiet-book", title: "A Quiet Book", author: "", contentVersion: "v1"), openAfter: false) }
        await fulfillment(of: [chapterStarted], timeout: 5)
        model.cancelImport()
        await work.value
        XCTAssertTrue(model.books.isEmpty, "A cancelled partial download must never become an offline book")
        XCTAssertNil(model.message, "User cancellation should not become a failure alert")
        XCTAssertTrue(model.status.contains("取消"))
        XCTAssertFalse(model.busy)
    }
}

private actor HistoryUploadProbe {
    let owner: String
    let library: OfflineLibrary
    let targetID: String
    let original: Data
    private var position: [String: Any] = [:]
    private var published = false
    private var loseReceipt = false
    private var uploadGate: HistoryUploadGate?
    func holdUpload(_ gate: HistoryUploadGate) { uploadGate = gate }
    private(set) var uploadIntents: [[String: String]] = []
    private(set) var duplicateCalls = 0
    func loseNextReceipt() { loseReceipt = true }
    private var failureThreshold: Int?
    private(set) var successfulIDs: [String] = []
    private(set) var firstSendPendingCount: Int?
    private(set) var firstSendRetainedCount: Int?
    init(owner: String, library: OfflineLibrary, targetID: String, original: Data) { self.owner = owner; self.library = library; self.targetID = targetID; self.original = original }
    func failAfterSuccessfulWrites(_ count: Int?) { failureThreshold = count }
    func handle(_ request: URLRequest) async throws -> (Int, Data) {
        let path = request.url!.path
        func reply(_ status: Int, _ value: [String: Any]) throws -> (Int, Data) { (status, try JSONSerialization.data(withJSONObject: value)) }
        if path == "/api/auth/session" { return try reply(200, ["user": ["id": owner]]) }
        guard request.value(forHTTPHeaderField: "X-Reader-Owner") == owner else { return try reply(403, ["error": "Synthetic owner mismatch"]) }
        if path == "/api/library/upload/duplicate" {
            duplicateCalls += 1
            return try reply(200, ["duplicate": published ? ["bookId": "uploaded-history", "title": "Published synthetic source"] : NSNull()])
        }
        if path == "/api/library/upload/start" { return try reply(404, ["error": "Use the isolated legacy upload fixture"]) }
        let body = Self.requestBody(request)
        if path == "/api/library/upload" {
            if let uploadGate { await uploadGate.waitForRelease() }
            let value = try JSONSerialization.jsonObject(with: body) as! [String: Any]
            guard let base64 = value["base64"] as? String, Data(base64Encoded: base64) == original else { return try reply(400, ["error": "Synthetic original changed"]) }
            uploadIntents.append(["policy": value["duplicatePolicy"] as? String ?? "keep", "operation": value["operationId"] as? String ?? ""])
            published = true
            if loseReceipt { loseReceipt = false; throw URLError(.networkConnectionLost) }
            return try reply(200, ["bookId": "uploaded-history", "contentVersion": "history-v1"])
        }
        if path == "/api/library" {
            return try reply(200, ["kind": "leafhour-account-shelf-v1", "user": ["id": owner], "shelfRevision": 0,
                "shelf": ["revision": 0, "order": [], "archived": [:], "pinned": [], "pinsInitialized": true],
                "books": [["bookId": "uploaded-history", "contentVersion": "history-v1", "title": "Synthetic history", "readingStateReady": true]], "archivedBooks": []])
        }
        if path.hasSuffix("/reading-sessions") {
            let row = try ReadingTimeSnapshot(wireData: body)
            guard row.bookId == "uploaded-history", row.contentVersion == "history-v1" else { return try reply(409, ["error": "Synthetic version mismatch"]) }
            if firstSendPendingCount == nil {
                let ledger = try await library.readingTimeLedger(bookID: targetID)
                firstSendPendingCount = ledger.pending.count; firstSendRetainedCount = ledger.snapshots.count
            }
            if let threshold = failureThreshold, successfulIDs.count >= threshold { return try reply(503, ["error": "Synthetic batch interruption"]) }
            successfulIDs.append(row.id)
            return (201, body)
        }
        if path.hasSuffix("/records") {
            return try reply(200, ["bookId": "uploaded-history", "contentVersion": "history-v1", "comments": [], "questions": [], "position": position.isEmpty ? NSNull() : position])
        }
        if path.hasSuffix("/progress") {
            var value = try JSONSerialization.jsonObject(with: body) as! [String: Any]
            value.removeValue(forKey: "baseRevision"); value["revision"] = (position["revision"] as? Int ?? 0) + 1
            position = value; return try reply(200, value)
        }
        return try reply(404, ["error": "Unexpected synthetic route: " + path])
    }
    private static func requestBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; data.append(contentsOf: buffer.prefix(count)) }
        return data
    }
}

private actor HistoryUploadGate {
    private(set) var arrived = false
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?
    func waitForRelease() async {
        arrived = true
        if !released { await withCheckedContinuation { continuation = $0 } }
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}

private final class HistoryUploadProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var probe: HistoryUploadProbe?
    private var work: Task<Void, Never>?
    static func install(_ value: HistoryUploadProbe?) { lock.lock(); probe = value; lock.unlock() }
    private static func current() -> HistoryUploadProbe? { lock.lock(); defer { lock.unlock() }; return probe }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let probe = Self.current() else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
        work = Task {
            do {
                let (status, bytes) = try await probe.handle(request)
                guard !Task.isCancelled else { return }
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: bytes); client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
    }
    override func stopLoading() { work?.cancel() }
}

private final class ActivityURLProtocol: URLProtocol, @unchecked Sendable {
    static var respond: ((URLRequest) -> (TimeInterval, [String: Any]))?
    private let lock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let respond = Self.respond else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
        let (delay, json) = respond(request)
        let bytes = try! JSONSerialization.data(withJSONObject: json)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            lock.lock(); defer { lock.unlock() }
            guard !stopped else { return }
            let status = request.url!.path.hasSuffix("/native-copy") ? 404 : 200
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}

extension LibraryActivityTests {
    func testUnreadCloudOnlyBookDoesNotBecomeAnInventedStartupResume() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!)
        let model = LibraryModel(root: root, cloud: cloud, monitorNetwork: false)
        model.cloudBooks = [CloudShelfBook(id: "unread-cloud-only", title: "Synthetic unread book", author: "", contentVersion: "v1")]
        XCTAssertNil(model.recentShelfItem, "No saved position and no real reading activity must keep the user on the shelf")
    }
}

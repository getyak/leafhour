import AppKit
import LeafhourCore
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopReflectionsTests: XCTestCase {
    private func localLibrary(root: URL) async throws -> DesktopLibrary {
        let model = DesktopLibrary(root: root, cloud: CloudLibraryClient(baseURL: URL(string: "https://local.invalid")!))
        await model.start()
        return model
    }

    func testOfflineDraftAppendReviewAndMarkdownSurviveRemovalAndRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try await localLibrary(root: root)
        let store = try XCTUnwrap(model.reflections)
        let url = root.appendingPathComponent("lantern.txt")
        try Data("The lantern lit a northern road.".utf8).write(to: url)
        await model.importFile(url)
        let entry = try XCTUnwrap(model.entries.first)
        await model.open(entry)
        let reader = try XCTUnwrap(model.reader)
        let passage = try XCTUnwrap(reader.chapter.passages.first)
        let before = reader.currentAnchor
        var turn = DesktopTurn(engine: .leafhour, question: "Which road?", passageID: passage.id, answer: "A suggested route.")
        let noCitation = DesktopReflectionTarget.answer(turn, in: reader.book)
        XCTAssertNil(noCitation.mutation.passageId)
        turn.sources = [DesktopSource(bookID: reader.book.id, passageID: passage.id, layer: "original",
                                      quote: "northern road", chapterID: reader.chapter.id, contentVersion: reader.book.sourceVersion)]
        let original = DesktopReflectionTarget.answer(turn, in: reader.book)
        XCTAssertEqual(original.mutation.passageId, passage.id)
        XCTAssertEqual(original.mutation.quote, "northern road")
        XCTAssertEqual(original.mutation.text, "")
        var target = original
        target.mutation.text = "Incomplete"
        store.writeDraft(target)
        target.mutation.text = "My first idea."
        store.writeDraft(target)
        await store.flushDrafts()
        XCTAssertEqual(store.resume(original).mutation, target.mutation)
        XCTAssertEqual(reader.currentAnchor, before)
        try await model.closeReader()

        let reopened = try await localLibrary(root: root)
        let saved = try XCTUnwrap(reopened.reflections)
        XCTAssertEqual(saved.resume(original).mutation, target.mutation)
        let success = await saved.record(target)
        XCTAssertTrue(success)
        XCTAssertTrue(saved.snapshot.drafts.isEmpty)
        let item = try XCTUnwrap(saved.snapshot.items.first)
        let linked = await reopened.openReflectionSource(item, from: saved)
        XCTAssertTrue(linked)
        XCTAssertEqual(reopened.reader?.currentAnchor?.passageID, passage.id)
        XCTAssertGreaterThan(reopened.reader?.currentAnchor?.characterOffset ?? 0, 0)
        var older = reader.book
        older.sourceVersion += "-archived"
        XCTAssertNil(item.destination(in: older, local: true))
        XCTAssertNil(item.destination(in: reader.book, local: false))
        let next = saved.resume(original)
        XCTAssertEqual(next.mutation.reflectionId, target.id)
        var update = next
        update.mutation.text = "A different thought."
        saved.writeDraft(update)
        await saved.record(update)
        await saved.record(update)
        let thread = try XCTUnwrap(saved.snapshot.items.first)
        XCTAssertTrue(saved.snapshot.pending.isEmpty)
        XCTAssertTrue(saved.snapshot.drafts.isEmpty)
        XCTAssertEqual(thread.history.map(\.text), ["My first idea.", "A different thought."])
        XCTAssertTrue(thread.matches("different"))
        let markdown = DesktopReflectionMarkdown.render([thread], content: .withSources) { _ in "Lantern" }
        for part in ["Which road?", "northern road", "My first idea.", "A different thought.", thread.createdAt, thread.entries[0].createdAt] {
            XCTAssertTrue(markdown.contains(part), part)
        }
        XCTAssertFalse(markdown.contains(turn.answer))
        let personal = DesktopReflectionMarkdown.render([thread], content: .personal) { _ in "Lantern" }
        XCTAssertFalse(personal.contains(turn.answer))
        XCTAssertFalse(personal.contains("northern road"))
        XCTAssertFalse(personal.contains("Which road?"))
        XCTAssertTrue(personal.contains("My first idea."))
        XCTAssertTrue(personal.contains("A different thought."))
        XCTAssertTrue(DesktopReflectionMarkdown.render([thread], content: .withAI) { _ in "Lantern" }.contains("> " + turn.answer))
        try await reopened.closeReader()
        await reopened.setShelfVisibility(entry, removed: true)
        let archived = try await localLibrary(root: root)
        let finalStore = try XCTUnwrap(archived.reflections)
        XCTAssertEqual(finalStore.snapshot.items, [thread])
        let rejected = await archived.openReflectionSource(thread, from: finalStore)
        XCTAssertFalse(rejected)
        XCTAssertNil(archived.reader)
    }

    func testNotebookCaptureKeepsOnlyCurrentEditionAndSavedAttribution() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try await localLibrary(root: root)
        let url = root.appendingPathComponent("excerpts.txt")
        try Data("A single excerpt.".utf8).write(to: url)
        await model.importFile(url)
        var book = try XCTUnwrap(model.myShelfEntries.first?.local)
        let identity = CloudBookIdentity(ownerID: ReflectionShelfFixture.owner, bookID: "one", contentVersion: "v1", sourceFormat: "txt")
        book.cloud = identity
        let records = try CloudJSON.decode(Data(#"""
          {"bookId":"one","contentVersion":"v1","annotations":[
            {"id":"ai","bookId":"one","origin":"ai","passageId":"a","text":"Explanation","quote":"Source","quoteOrigin":"original"},
            {"id":"other","bookId":"two","origin":"ai","text":"Wrong book"},
            {"id":"stale","contentVersion":"v0","origin":"ai","text":"Old edition"}
          ],"highlights":[
            {"id":"h","origin":"user","parts":[{"text":"Translation","language":"zh","passageId":"b"}]},
            {"id":"removed","origin":"user","deletedAt":"2026-12-01T03:00:00Z","quote":"Removed"}
          ]}
          """#.utf8))
        let notes = try DesktopReflectionTarget.notebookSources(records, for: identity)
        XCTAssertEqual(notes.count, 2)
        let captures = notes.compactMap { DesktopReflectionTarget.notebookSource($0, in: book) }
        let ai = try XCTUnwrap(captures.first { $0.mutation.sourceKind == "annotation" })
        XCTAssertEqual(ai.mutation.excerpt, "Explanation")
        XCTAssertEqual(ai.mutation.quote, "Source")
        XCTAssertEqual(ai.mutation.text, "")
        XCTAssertFalse(ai.localOnly)
        let mark = try XCTUnwrap(captures.first { $0.mutation.sourceKind == "highlight" })
        XCTAssertEqual(mark.mutation.sourceId, "h")
        XCTAssertEqual(mark.mutation.excerpt, "Translation")
        XCTAssertEqual(mark.mutation.sourceLayer, "translation")
        XCTAssertEqual(mark.mutation.passageId, "b")
    }

    func testCloudShelfUsesExplicitMembershipAndPreservesLegacyRowsAndLocalPrivacy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReflectionShelfFixture.self]
        let client = CloudLibraryClient(baseURL: URL(string: "https://reflection-shelf.invalid")!, credential: .init(
            account: .init(id: ReflectionShelfFixture.owner, email: nil), token: "fixture"), configuration: config)
        let model = DesktopLibrary(root: root, cloud: client)
        await model.start()
        XCTAssertEqual(model.myShelfEntries.map(\.id), ["private", "legacy"])
        XCTAssertEqual(model.communityEntries.map(\.id), ["public", "legacy"])
        XCTAssertNil(model.recentEntry)
        let pick = try XCTUnwrap(model.communityEntries.first)
        await model.addToMyShelf(pick)
        XCTAssertEqual(model.myShelfEntries.map(\.id), ["private", "public", "legacy"])
        XCTAssertEqual(model.recentEntry?.id, "public")
        XCTAssertEqual(model.shelf?.revision, 2)
        let bookURL = root.appendingPathComponent("local-only.md")
        try Data("Keep this device copy.".utf8).write(to: bookURL)
        await model.importFile(bookURL)
        let local = try XCTUnwrap(model.myShelfEntries.first { $0.local != nil }?.local)
        let store = try XCTUnwrap(model.reflections)
        let note = ReaderNote(anchor: .init(chapterID: "one", passageID: "p"),
                              quote: "This is a translation", body: "A private comment",
                              quoteOrigin: "translation", quoteVariant: "literal")
        let target = DesktopReflectionTarget.note(note, in: local)
        XCTAssertEqual(target.mutation.sourceLayer, "literal")
        XCTAssertEqual(target.mutation.sourceKind, "comment")
        XCTAssertEqual(target.mutation.text, "")
        await store.record(target)
        XCTAssertTrue(store.snapshot.pending.isEmpty)
        XCTAssertTrue(store.snapshot.isLocal(target.id))
        try await model.signOut()
        XCTAssertTrue(model.reflections?.snapshot.items.isEmpty == true)
        XCTAssertTrue(model.myShelfEntries.isEmpty)
        let accountStore = try OfflineLibrary(root: root, scope: .account(UUID(uuidString: ReflectionShelfFixture.owner)!))
        let persisted = try await accountStore.reflectionSnapshot(ownerID: ReflectionShelfFixture.owner)
        XCTAssertEqual(persisted.items.first?.excerpt, note.body)
    }

    func testAcknowledgmentLostRestartsWithSameMutationAndKeepsLaterEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = ReflectionShelfFixture.owner
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReflectionShelfFixture.self]
        let client = CloudLibraryClient(baseURL: URL(string: "https://reflection-shelf.invalid")!, credential: .init(
            account: .init(id: owner, email: nil), token: "fixture"), configuration: config)
        let storage = try OfflineLibrary(root: root, scope: .account(UUID(uuidString: owner)!))
        let store = DesktopReflections(storage: storage, ownerID: owner, cloud: client)
        let create = ReflectionMutation.create(bookId: "public", contentVersion: "v1", passageId: "p1",
            sourceKind: "passage", excerpt: "Lantern", sourceLayer: "original", text: "A road.")
        ReflectionShelfFixture.resetRequests()
        await store.record(.init(mutation: create, localOnly: false))
        await store.waitForSync()
        XCTAssertTrue(store.syncFailed)
        XCTAssertEqual(store.snapshot.pending, [create])
        let recovered = DesktopReflections(storage: storage, ownerID: owner, cloud: client)
        await recovered.load()
        let item = try XCTUnwrap(recovered.snapshot.items.first)
        var later = recovered.review(item)
        later.mutation.text = "Leading nowhere."
        recovered.writeDraft(later)
        await recovered.flushDrafts()
        recovered.refresh()
        await recovered.waitForSync()
        XCTAssertFalse(recovered.syncFailed)
        XCTAssertEqual(ReflectionShelfFixture.requests, [create.id, create.id])
        XCTAssertEqual(recovered.snapshot.items.count, 1)
        XCTAssertTrue(recovered.snapshot.pending.isEmpty)
        XCTAssertEqual(recovered.snapshot.drafts, [later.mutation])
        XCTAssertEqual(recovered.review(item).mutation.id, later.id)
    }

    func testSecondSelectedOccurrenceResolvesOnlyWithMatchingEditionAndText() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try await localLibrary(root: root)
        let store = try XCTUnwrap(model.reflections)
        let url = root.appendingPathComponent("repeated.txt")
        let text = "Lamp 🪔 Lamp"
        try Data(text.utf8).write(to: url)
        await model.importFile(url)
        let book = try XCTUnwrap(model.myShelfEntries.first?.local)
        let passage = try XCTUnwrap(book.chapters.first?.passages.first)
        let target = DesktopReflectionTarget.capture(book, kind: "highlight", sourceID: "mac:original:8:4",
            passageID: passage.id, excerpt: "Lamp", layer: "original")
        await store.record(target)
        let item = try XCTUnwrap(store.snapshot.items.first)
        XCTAssertEqual(item.destination(in: book, local: true)?.characterOffset, 7)
        var changed = book
        changed.sourceVersion = "another-version"
        XCTAssertNil(item.destination(in: changed, local: true))
        let toggle = ReflectionMutation.revisit(reflectionId: item.id, revisit: false, bookId: item.bookId)
        await store.record(.init(mutation: toggle, localOnly: true))
        XCTAssertEqual(store.snapshot.items.first?.revisit, false)
        XCTAssertEqual(store.snapshot.items.first?.excerpt, "Lamp")
    }

    func testNativeReviewStartsWithAnEmptyEditorAndFitsSmallWindow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try await localLibrary(root: root)
        let store = try XCTUnwrap(model.reflections)
        let request = ReflectionMutation.create(bookId: "small", contentVersion: "1", sourceKind: "answer",
            excerpt: "An old answer.", question: "Which paths are left open?", text: "My earlier thought.")
        await store.record(.init(mutation: request, localOnly: true))
        let item = try XCTUnwrap(store.snapshot.items.first)
        let host = NSHostingView(rootView: DesktopReflectionEditor(library: model, store: store, palette: .light,
                                                                  target: store.review(item)))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 560, height: 515), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.display()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(host.fittingSize.width, 560)
        XCTAssertLessThanOrEqual(host.fittingSize.height, 515)
        XCTAssertEqual(store.review(item).mutation.text, "")
        if let path = ProcessInfo.processInfo.environment["LEAFHOUR_MAC_REVIEW_PREVIEW"],
           let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

private final class ReflectionShelfFixture: URLProtocol {
    static let owner = "10000000-0000-4000-8000-000000000361"
    private static let lock = NSLock()
    private static var added = false
    private static var attempts: [String] = []
    static func resetRequests() { lock.withLock { attempts = [] } }
    static var requests: [String] { lock.withLock { attempts } }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "reflection-shelf.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let user = #"{"id":"\#(Self.owner)"}"#
        let body: String
        switch url.path {
        case "/api/auth/session":
            Self.lock.withLock { Self.added = false }
            body = #"{"user":\#(user)}"#
        case "/api/library":
            let added = Self.lock.withLock { Self.added }
            body = #"""
                {"kind":"leafhour-account-shelf-v1","user":\#(user),"books":[
                    {"bookId":"private","visibility":"private","inMyShelf":true,"contentVersion":"v1"},
                    {"bookId":"public","visibility":"public","inMyShelf":\#(added),"contentVersion":"v1","lastReadAt":"2026-12-20T00:00:00Z"},
                    {"bookId":"legacy","visibility":"public","contentVersion":"v1"}
                ],"archivedBooks":[],"shelf":{"order":[],"archived":{},"pinned":[],"pinsInitialized":true,"revision":\#(added ? 2 : 1)}}
                """#
        case "/api/library/shelf/add":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "marginalia_session=fixture")
            Self.lock.withLock { Self.added = true }
            body = #"{"bookId":"public","inMyShelf":true,"shelfRevision":2}"#
        case "/api/library/reflections":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            if request.httpMethod == "POST" {
                guard let input = request.httpBodyStream ?? request.httpBody.map({ InputStream(data: $0) }) else {
                    client.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
                }
                input.open()
                defer { input.close() }
                guard let payload = try? JSONSerialization.jsonObject(with: input, options: []) as? [String: Any],
                      let id = payload["id"] as? String else {
                    client.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
                }
                let first = Self.lock.withLock { Self.attempts.append(id); return Self.attempts.count == 1 }
                if first {
                    client.urlProtocol(self, didFailWithError: URLError(.timedOut))
                    return
                }
                body = #"{"item":{"id":"\#(id)","bookId":"public","contentVersion":"v1","passageId":"p1","sourceKind":"passage","sourceLayer":"original","excerpt":"Lantern","text":"A road.","origin":"user","revisit":true,"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z","entries":[]}}"#
            } else {
                body = #"{"items":[]}"#
            }
        case "/api/auth/logout": body = "{}"
        default:
            XCTFail("Unexpected fixture request " + url.path)
            body = "{}"
        }
        client.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

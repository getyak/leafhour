import AppKit
import LeafhourCore
import Observation
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopShelfDownloadTests: XCTestCase {
    func testConcurrentDownloadProgressDoesNotInvalidateAnUnrelatedBook() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = await startLibrary(in: root)
        let first = try XCTUnwrap(model.entries.first?.remote)
        let second = try XCTUnwrap(model.entries.dropFirst().first?.remote)
        let unrelated = try XCTUnwrap(model.entries.last?.id)
        model.saveOffline(first)
        model.saveOffline(second)
        defer { model.offlineSaves.reset() }

        let invalidations = InvalidationCount()
        withObservationTracking {
            XCTAssertNil(model.offlineSaves.activity(for: unrelated))
        } onChange: { invalidations.record() }
        try await waitUntil {
            [first, second].allSatisfy { book in
                if case .saving(let fraction?) = model.offlineSaves.activity(for: book.id) { return fraction >= 0.25 }
                return false
            }
        }
        XCTAssertEqual(invalidations.value, 0, "Active downloads must leave unrelated tiles alone.")

        model.offlineSaves.cancel(first.id)
        XCTAssertNil(model.offlineSaves.activity(for: first.id))
        try await waitUntil { model.entries.first { $0.id == second.id }?.isOffline == true }
        XCTAssertFalse(model.entries.first { $0.id == first.id }?.isOffline ?? true)
        XCTAssertNil(model.offlineSaves.activity(for: second.id))
    }

    func testFailedOfflineSaveRemainsAvailableForRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = await startLibrary(in: root)
        let book = try XCTUnwrap(model.entries.first { $0.id == "book-3" }?.remote)
        defer { model.offlineSaves.reset() }
        ShelfDownloadProtocol.failNextArchiveRequest()
        model.saveOffline(book)
        try await waitUntil {
            if case .failed = model.offlineSaves.activity(for: book.id) { return true }
            return false
        }
        XCTAssertFalse(model.entries.first { $0.id == book.id }?.isOffline ?? true)
        model.saveOffline(book)
        try await waitUntil { model.entries.first { $0.id == book.id }?.isOffline == true }
        XCTAssertNil(model.offlineSaves.activity(for: book.id))
    }

    func testRelaunchResumesDurableOfflineSaveWithoutManualRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = await startLibrary(in: root)
        let book = try XCTUnwrap(first.entries.first { $0.id == "book-3" }?.remote)
        defer { first.offlineSaves.reset() }
        ShelfDownloadProtocol.failNextArchiveRequest()
        first.saveOffline(book)
        try await waitUntil {
            if case .failed = first.offlineSaves.activity(for: book.id) { return true }
            return false
        }
        XCTAssertFalse(first.entries.first { $0.id == book.id }?.isOffline ?? true)
        first.offlineSaves.reset()

        // A new model instance loads the same account root and resumes the
        // durable save without another user tap.
        let restarted = await startLibrary(in: root)
        defer { restarted.offlineSaves.reset() }
        try await waitUntil { restarted.entries.first { $0.id == book.id }?.isOffline == true }
        XCTAssertNil(restarted.offlineSaves.activity(for: book.id))
    }

    func testDownloadKeepsTileHeightAndShelfScrollableInBothLayouts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = await startLibrary(in: root)
        XCTAssertEqual(model.entries.count, 360)
        let entry = try XCTUnwrap(model.entries.first)
        let remote = try XCTUnwrap(entry.remote)
        let other = try XCTUnwrap(model.entries.dropFirst().first?.remote)
        let domain = "leafhour-shelf-download-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            model.offlineSaves.reset()
        }
        for compact in [false, true] {
            defaults.set(compact ? "list" : "grid", forKey: "libraryShelfLayout")
            let host = NSHostingView(rootView: DesktopShelf(library: model, page: .library,
                scrollPosition: ShelfScrollPosition(), filter: .constant(.all), search: .constant(""), openImporter: {},
                openLocalImporter: {}, showsConversation: .constant(false))
                .defaultAppStorage(defaults))
            let tile = NSHostingView(rootView: ShelfBookTile(entry: entry, library: model, palette: .light,
                compact: compact, pinned: false, removed: false, isInspected: false,
                open: {}, details: {}, sendGift: nil, preview: {}, remove: {}))
            tile.frame.size.width = compact ? 550 : 165
            let tileWindow = show(tile, width: compact ? 550 : 165, height: 280)
            let shelfWindow = show(host, width: 710, height: 520)
            defer { shelfWindow.close(); tileWindow.close() }
            try await waitUntil { Self.scrollView(in: host).map { $0.documentVisibleRect.height > 200 } ?? false }
            let scroller = try XCTUnwrap(Self.scrollView(in: host))
            let idleHeight = tile.fittingSize.height
            model.saveOffline(remote)
            model.saveOffline(other)
            try await waitUntil {
                [remote, other].allSatisfy { book in
                    if case .saving(.some) = model.offlineSaves.activity(for: book.id) { return true }
                    return false
                }
            }
            let activeHeight = tile.fittingSize.height
            XCTAssertEqual(activeHeight, idleHeight, accuracy: 1, "Starting a download must not move neighboring books.")

            // Exercise actual AppKit scroll layout throughout the download instead of
            // measuring how fast a synthetic array can be rendered offscreen.
            let clock = ContinuousClock()
            var gaps: [Double] = []
            for step in 1...28 {
                let started = clock.now
                let offset = CGFloat(step * 36)
                scroller.contentView.scroll(to: CGPoint(x: 0, y: offset))
                scroller.reflectScrolledClipView(scroller.contentView)
                try await Task.sleep(for: .milliseconds(8))
                let elapsed = (clock.now - started).components
                gaps.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
            }
            XCTAssertGreaterThan(scroller.documentVisibleRect.minY, 850)
            let position = scroller.documentVisibleRect.minY
            if compact {
                try await waitUntil { model.entries.first { $0.id == remote.id }?.isOffline == true }
            } else {
                model.offlineSaves.cancel(remote.id)
            }
            try await Task.sleep(for: .milliseconds(75))
            XCTAssertEqual(tile.fittingSize.height, idleHeight, accuracy: 1)
            XCTAssertEqual(scroller.documentVisibleRect.minY, position, accuracy: 2)
            print("Shelf download scroll \(compact ? "list" : "grid") steps=\(gaps.count) p95_ms=\(gaps.sorted()[26]) tile_height=\(idleHeight)->\(activeHeight)")
            model.offlineSaves.reset()
        }
    }

    func testIdleShelfTilesDeferNativeMenusUntilInspected() async throws {
        let assistiveControls = NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = await startLibrary(in: root)
        let entry = try XCTUnwrap(model.entries.first)
        func hasMenu(_ view: NSView) -> Bool {
            view is NSPopUpButton || view.subviews.contains(where: hasMenu)
        }

        for compact in [false, true] {
            func tile(inspected: Bool) -> ShelfBookTile {
                ShelfBookTile(entry: entry, library: model, palette: .light, compact: compact,
                    pinned: false, removed: false, isInspected: inspected, open: {}, details: {},
                    sendGift: nil, preview: {}, remove: {})
            }
            let host = NSHostingView(rootView: tile(inspected: false))
            let window = show(host, width: compact ? 550 : 165, height: 280)
            defer { window.close() }
            let height = host.fittingSize.height
            XCTAssertEqual(hasMenu(host), assistiveControls, "Only assistive access needs controls on idle tiles.")
            host.rootView = tile(inspected: true)
            try await waitUntil { hasMenu(host) }
            XCTAssertEqual(host.fittingSize.height, height, accuracy: 1)
            host.rootView = tile(inspected: false)
            try await waitUntil { hasMenu(host) == assistiveControls }
        }
    }

    private func startLibrary(in root: URL) async -> DesktopLibrary {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ShelfDownloadProtocol.self]
        let client = CloudLibraryClient(baseURL: URL(string: "https://shelf-download-fixture.invalid")!,
            credential: CloudCredential(account: CloudAccount(id: ShelfDownloadProtocol.owner, email: nil),
                                        token: "fixture"), configuration: configuration)
        let model = DesktopLibrary(root: root, cloud: client)
        await model.start()
        return model
    }

    private func show(_ view: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: width, height: height), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.display()
        window.orderBack(nil)
        return window
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(12))
        }
        throw URLError(.timedOut)
    }
}

private final class InvalidationCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func record() { lock.withLock { count += 1 } }
}

private final class ShelfDownloadProtocol: URLProtocol {
    static let owner = "50000000-0000-4000-8000-000000000360"
    private static let chapterIDs = (1...144).map { "chapter-\($0)" }
    private static let user: CloudJSON = .object(["id": .string(owner)])
    private static let lock = NSLock()
    private static var failArchive = false

    static func failNextArchiveRequest() { lock.withLock { failArchive = true } }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "shelf-download-fixture.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let path = url.pathComponents
        var status = 200
        let value: CloudJSON
        switch url.path {
        case "/api/auth/session":
            value = .object(["user": Self.user])
        case "/api/library":
            let books = (1...360).map { index in
                CloudJSON.object(["bookId": .string("book-\(index)"), "title": .string("Library Book \(index)"),
                                  "contentVersion": .string("v1"), "source": .object(["format": .string("txt")])])
            }
            value = .object(["user": Self.user, "books": .array(books)])
        case "/api/library/books/book-3/native-copy":
            let shouldFail = Self.lock.withLock {
                defer { Self.failArchive = false }
                return Self.failArchive
            }
            status = shouldFail ? 503 : 404
            value = .object(["error": .string("Fixture archive unavailable.")])
        default:
            let bookID = path.count > 4 ? path[4] : ""
            var book = ["bookId": CloudJSON.string(bookID), "contentVersion": .string("v1"),
                        "title": .string("Library Book"), "source": .object(["format": .string("txt")])]
            switch url.lastPathComponent {
            case "reading-manifest":
                book["chapters"] = .array(Self.chapterIDs.map { .object(["id": .string($0), "title": .string($0)]) })
            case let chapter where Self.chapterIDs.contains(chapter):
                Thread.sleep(forTimeInterval: 0.009)
                book["chapterId"] = .string(chapter)
                book["sections"] = .array([.object(["chapterId": .string(chapter), "paragraphs":
                    .array([.object(["id": .string(chapter + "-p"), "original": .string("An isolated reading fixture.")])])])])
            default:
                status = 404
            }
            value = .object(book)
        }
        do {
            let bytes = try JSONEncoder().encode(value)
            client.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: bytes)
            client.urlProtocolDidFinishLoading(self)
        } catch { client.urlProtocol(self, didFailWithError: error) }
    }

    override func stopLoading() {}
}

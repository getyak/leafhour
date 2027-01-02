import AppKit
import LeafhourCore
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class WeakNetworkOpeningTests: XCTestCase {
    func testWeakNetworkColdOpenAndCachedReopenReachSelectableTextWithinBudget() async throws {
        let owner = "00000000-0000-4000-8000-000000000904"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WeakNetworkMac-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared

        func model(at directory: URL) async -> DesktopLibrary {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [WeakNetworkMacProtocol.self]
            configuration.urlCache = nil
            let credential = CloudCredential(account: CloudAccount(id: owner, email: nil), token: "weak-network-mac-fixture")
            let client = CloudLibraryClient(baseURL: URL(string: "https://weak-network-mac.fixture.invalid")!, credential: credential, configuration: configuration)
            let model = DesktopLibrary(root: directory, cloud: client)
            await model.start()
            return model
        }

        func prose(in view: NSView) -> [DesktopProseTextView] {
            if let text = view as? DesktopProseTextView { return [text] }
            return view.subviews.flatMap(prose(in:))
        }

        func selectableProse(_ session: ReaderSession, conversation: DesktopConversation, library: DesktopLibrary) async throws -> (NSWindow, DesktopProseTextView) {
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 850, height: 640), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: DesktopReader(library: library, session: session, conversation: conversation, requestSignIn: {}))
            window.contentView = host
            window.display()
            window.orderBack(nil)
            var found: DesktopProseTextView?
            for _ in 0..<200 {
                if let text = prose(in: host).first(where: { $0.isSelectable && !$0.string.isEmpty && $0.string.contains("synthetic river") }) {
                    found = text; break
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let text = found else {
                window.close()
                throw NSError(domain: "weak-network-mac", code: 1, userInfo: [NSLocalizedDescriptionKey: "Selectable prose did not appear"])
            }
            return (window, text)
        }

        XCTAssertLessThanOrEqual(WeakNetworkMacProtocol.readingBody.count, 128 * 1024,
                                 "Target chapter response must stay within 128 KiB")
        print("WEAK_NETWORK_MAC target_chapter_bytes=\(WeakNetworkMacProtocol.readingBody.count)")
        // Cold open through the 3 Mbps / 150 ms fixture transport.
        WeakNetworkMacProtocol.offline = false
        var cold: [Double] = []
        for index in 0..<20 {
            let directory = root.appendingPathComponent("cold-\(index)")
            let library = await model(at: directory)
            let entry = try XCTUnwrap(library.entries.first { $0.remote?.id == WeakNetworkMacProtocol.bookID })
            let started = Date()
            await library.open(entry)
            let reader = try XCTUnwrap(library.reader, library.error ?? "Missing reader")
            let conversation = try XCTUnwrap(library.conversation)
            let (window, text) = try await selectableProse(reader, conversation: conversation, library: library)
            let elapsed = Date().timeIntervalSince(started) * 1000
            cold.append(elapsed)
            XCTAssertTrue(text.isSelectable)
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }
        let coldSorted = cold.sorted()
        let coldP95 = coldSorted[min(coldSorted.count - 1, Int(ceil(Double(cold.count) * 0.95)) - 1)]
        print("WEAK_NETWORK_MAC cold_p95_ms=\(coldP95) cold_max_ms=\(coldSorted.last ?? 0)")
        #if arch(x86_64)
        // Public macos-15-intel runners measure about 5x slower than Apple Silicon:
        // cold P95 ~1.5-2.0s and cached reopen P95 ~0.64-0.92s, versus ~0.7-1.0s and ~0.2s locally.
        let coldBudget = 4000.0
        let reopenBudget = 1500.0
        #else
        let coldBudget = 2500.0
        let reopenBudget = 500.0
        #endif
        XCTAssertLessThanOrEqual(coldP95, coldBudget)

        // Cached reopen with a fresh model and the fixture transport offline.
        let cachedRoot = root.appendingPathComponent("cached")
        WeakNetworkMacProtocol.offline = false
        let seed = await model(at: cachedRoot)
        let seedEntry = try XCTUnwrap(seed.entries.first { $0.remote?.id == WeakNetworkMacProtocol.bookID })
        await seed.open(seedEntry)
        XCTAssertNotNil(seed.reader)
        WeakNetworkMacProtocol.offline = true
        var reopen: [Double] = []
        for _ in 0..<20 {
            let library = await model(at: cachedRoot)
            let book = try XCTUnwrap(library.localBooks.first { $0.cloud?.bookID == WeakNetworkMacProtocol.bookID })
            let started = Date()
            await library.openSavedEdition(book)
            let reader = try XCTUnwrap(library.reader, library.error ?? "Missing cached reader")
            let conversation = try XCTUnwrap(library.conversation)
            let (window, text) = try await selectableProse(reader, conversation: conversation, library: library)
            let elapsed = Date().timeIntervalSince(started) * 1000
            reopen.append(elapsed)
            XCTAssertTrue(text.isSelectable)
            window.close()
        }
        let reopenSorted = reopen.sorted()
        let reopenP95 = reopenSorted[min(reopenSorted.count - 1, Int(ceil(Double(reopen.count) * 0.95)) - 1)]
        print("WEAK_NETWORK_MAC reopen_p95_ms=\(reopenP95) reopen_max_ms=\(reopenSorted.last ?? 0)")
        XCTAssertLessThanOrEqual(reopenP95, reopenBudget)
    }

}

private final class WeakNetworkMacProtocol: URLProtocol, @unchecked Sendable {
    static let bookID = "weak-network-book"
    static let ownerID = "00000000-0000-4000-8000-000000000904"
    static var offline = false
    static let readingBody: Data = {
        var paragraphs: [[String: Any]] = []
        let sentence = "The synthetic river keeps its quiet measured pace through the invented valley and past the observatory. "
        for index in 1...8 {
            let text = String(String(repeating: sentence, count: 15_000 / sentence.count + 1).prefix(15_000))
            paragraphs.append(["id": "c001-p\(index)", "original": text])
        }
        let reading: [String: Any] = [
            "bookId": bookID, "contentVersion": "v1", "title": "Synthetic 12 MiB", "author": "Fixture",
            "source": ["format": "txt"], "readingStart": ["chapterId": "c001", "passageId": "c001-p1"],
            "readingCache": ["snapshotId": String(repeating: "a", count: 64)],
            "chapters": [["id": "c001", "title": "Chapter 1"]],
            "reading": ["partial": true, "chapterOnly": true, "loadedChapters": ["c001"]],
            "sections": [["chapterId": "c001", "paragraphs": paragraphs]]
        ]
        return try! JSONSerialization.data(withJSONObject: reading)
    }()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "weak-network-mac.fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url?.path ?? ""
        let offline = Self.offline
        var status = 200
        var body = Data("{}".utf8)
        var paced = false
        if offline {
            status = 503; body = Data("{\"error\":\"offline\"}".utf8)
        } else if path.hasSuffix("/native-copy") {
            status = 404; body = Data("{}".utf8)
        } else if path.hasSuffix("/reading") {
            body = Self.readingBody; paced = true
        } else if path == "/api/auth/session" {
            body = Data("{\"user\":{\"id\":\"\(Self.ownerID)\"}}".utf8)
        } else if path == "/api/library" {
            let book: [String: Any] = ["bookId": Self.bookID, "title": "Synthetic 12 MiB", "author": "Fixture",
                "contentVersion": "v1", "source": ["format": "txt"], "visibility": "private", "inMyShelf": true]
            let value: [String: Any] = ["user": ["id": Self.ownerID], "books": [book]]
            body = try! JSONSerialization.data(withJSONObject: value)
        } else if path.hasSuffix("/records") {
            body = Data("{\"bookId\":\"weak-network-book\",\"contentVersion\":\"v1\",\"comments\":[],\"questions\":[],\"position\":null}".utf8)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if paced && !offline {
            Thread.sleep(forTimeInterval: 0.15)
            let started = Date()
            let chunk = 10_000
            var offset = 0
            while offset < body.count {
                let end = min(body.count, offset + chunk)
                let target = Double(end) / 375_000.0
                let elapsed = Date().timeIntervalSince(started)
                if target > elapsed { Thread.sleep(forTimeInterval: target - elapsed) }
                client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
                offset = end
            }
        } else {
            client?.urlProtocol(self, didLoad: body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

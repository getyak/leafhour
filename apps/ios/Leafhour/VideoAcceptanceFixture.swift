import Foundation
import UIKit
import Observation
import OSLog
import LeafhourCore
#if DEBUG
import ZIPFoundation
#endif

/// Synthetic local acceptance only. Production bundles cannot opt into this factory.
enum VideoAcceptanceFixture {
    static func traceReaderNavigation(_ event: String) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard Bundle.main.bundleIdentifier == "org.leafhour.reader.voice.testing",
              arguments.contains("--get317-acceptance"), arguments.contains("--reader-navigation-trace") else { return }
        Logger(subsystem: "org.leafhour.reader.acceptance", category: "navigation")
            .notice("READER_NAV_TRACE \(ProcessInfo.processInfo.systemUptime, privacy: .public) \(event, privacy: .public)")
        #endif
    }

    #if DEBUG
    @MainActor static func closedVoiceHost(root: URL) -> LibraryModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReaderVoiceHostClosedTransport.self]
        configuration.urlCache = nil; configuration.httpCookieStorage = nil; configuration.urlCredentialStorage = nil
        let client = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, configuration: configuration)
        // Supplying a client bypasses AccountCredentialStore.read/persistence.
        return LibraryModel(root: root, cloud: client, monitorNetwork: false)
    }
    #endif

    @MainActor static func makeModelIfRequested() -> LibraryModel? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? ""
        // Each managed CI attempt has a separate DEBUG app identity. Even a
        // prelaunch before XCTest attaches must avoid real account storage.
        if bundleIdentifier.range(of: #"^org\.leafhour\.ci\.native\.r[1-9][0-9]*\.a[1-9][0-9]*$"#, options: .regularExpression) != nil {
            do {
                let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                return closedVoiceHost(root: support.appendingPathComponent("NativeCIFixture", isDirectory: true))
            } catch { preconditionFailure("Isolated native CI storage unavailable") }
        }
        let hostedUnitTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil
        if bundleIdentifier == "org.leafhour.reader.voice.testing" {
            print("READER_FIXTURE_START pid=\(ProcessInfo.processInfo.processIdentifier) opted=\(arguments.contains("--get317-acceptance")) hosted=\(hostedUnitTest) trace=\(arguments.contains("--reader-navigation-trace"))")
            if !arguments.contains("--get317-acceptance"), !hostedUnitTest {
                // Xcode may prelaunch the host before injecting XCTest/arguments.
                // Keep that launch offline and separate from real credentials.
                do {
                    let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    return closedVoiceHost(root: support.appendingPathComponent("ReaderVoiceHostBootstrap", isDirectory: true))
                } catch { preconditionFailure("Isolated reader bootstrap storage unavailable") }
            }
        }
        let currentAcceptance = bundleIdentifier == "org.leafhour.get328.acceptance20261107"
        if currentAcceptance || arguments.contains("--get328-current-acceptance") {
            // This task identity must fail closed, never falling through to a
            // real credential store if its explicit synthetic opt-in is absent.
            guard currentAcceptance, arguments.contains("--get328-current-acceptance"),
                  arguments.contains("--get317-acceptance"), !arguments.contains("--get385-live") else {
                preconditionFailure("GET-328 requires its exact DEBUG identity and synthetic acceptance flags")
            }
        }
        if let selected = SelectedSourceAcceptanceFixture.makeModelIfRequested() { return selected }
        guard ["org.leafhour.get328.acceptance20261107", "org.leafhour.experience.testing", "org.leafhour.get317.testing", "org.leafhour.get341.testing", "org.leafhour.get352.testing", "org.leafhour.readingchat.testing", "org.leafhour.shelf-refinement", "org.leafhour.get358.testing", "org.leafhour.quiet.testing", "org.leafhour.craft.testing", "org.leafhour.get385.testing", "org.leafhour.get407.testing", "org.leafhour.get417.testing", "org.leafhour.get427.testing", "org.leafhour.reader.voice.testing", "org.leafhour.local.get408", "org.leafhour.readingtest20261105", "com.cubxxw.leafhour.chat20261102"].contains(bundleIdentifier) else { return nil }
        guard !arguments.contains("--get385-live") else { return nil }
        guard arguments.contains("--get317-acceptance") || hostedUnitTest else { return nil }
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let rootName = currentAcceptance ? "GET328CurrentAcceptance" : "GET317Acceptance"
            let root = support.appendingPathComponent(rootName, isDirectory: true)
            if (arguments.contains("--get317-reset") || hostedUnitTest), FileManager.default.fileExists(atPath: root.path) {
                // This exact child is the only location the reset flag can remove.
                guard root.lastPathComponent == rootName, root.deletingLastPathComponent() == support else {
                    preconditionFailure("GET317 fixture root failed its isolation check")
                }
                try FileManager.default.removeItem(at: root)
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if arguments.contains("--get460-shelf") {
                UserDefaults.standard.set("all", forKey: "leafhour.library.filter")
                UserDefaults.standard.set("grid", forKey: "leafhour.library.layout")
            }
            if currentAcceptance { GET328RuntimeTraitsRecorder.start(in: root) }
            try prepareSystemPickerDocuments(currentAcceptance: currentAcceptance)
            GET317Transport.configure(root: root, arguments: arguments)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [GET317Transport.self]
            configuration.urlCache = nil
            let startsSignedOut = arguments.contains("--gift-login-fixture")
            let testsReadingArrival = arguments.contains("--ios-first-reading")
            let credential = startsSignedOut ? nil :
                CloudCredential(account: CloudAccount(id: GET317Transport.owner, email: "get317-synthetic@example.invalid"), token: "get317-isolated-fixture")
            let cloud = CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!, credential: credential, configuration: configuration)
            // Supplying both objects bypasses credential-store reads and writes.
            let model = LibraryModel(root: root.appendingPathComponent("library", isDirectory: true), cloud: cloud, credential: credential,
                                     monitorNetwork: false, opensReadingOnArrival: testsReadingArrival)
            if testsReadingArrival, arguments.contains("--get317-reset") {
                UserDefaults.standard.removeObject(forKey: LibraryModel.firstReadingGuideKey(GET317Transport.owner))
            }
            if startsSignedOut || testsReadingArrival { return model }
            if arguments.contains("--get317-gated-download") { observeReaderForDownloadGate(model) }
            if arguments.contains("--reader-account-notes") {
                observeReaderForAccountNotes(model)
                NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                    GET317Transport.interruptReaderAccountNotes()
                }
            }
            if arguments.contains("--quiet-ai-saved-answer") {
                let tools = model.conversationTools(bookID: "get317-translated")
                tools.quickTargetID = "quiet-target-7"
                tools.turns = (0..<16).map { index in
                    ReaderConversationTurn(id: "quiet-target-\(index)", question: "Synthetic question \(index)",
                        answer: "SAVED_QUICK_ANSWER_\(index)\n\n" + String(repeating: "This is synthetic saved evidence, not a model request. ", count: 12),
                        status: "completed", contentVersion: "get317-v1")
                }
            }
            if arguments.contains("--get461-marginal") {
                let tools = model.conversationTools(bookID: "get317-translated")
                tools.turns = (0..<16).map { index in
                    ReaderConversationTurn(id: "get461-\(index)", question: "合成问题 \(index)：书页旁的这句话是什么意思？",
                        answer: index == 15 ? "这是最新的一条合成旁注。\n\n问题和回答应该一起出现；这些文字仅用于界面验收。" : String(repeating: "较早的合成回答，保留向上查看。\n\n", count: 12),
                        status: "completed", contentVersion: "get317-v1")
                }
            }
            Task { @MainActor in
                do {
                    let marker = root.appendingPathComponent("seed-v1.complete")
                    if !FileManager.default.fileExists(atPath: marker.path) {
                        guard let library = model.library else { throw LibraryError.invalid("GET317 合成书房未能打开") }
                        let sources = root.appendingPathComponent("sources", isDirectory: true)
                        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
                        // UI44 opts into a 70-CJK title without changing the
                        // default seed or adding a seventh book (224 UTF-8 bytes
                        // including .txt, within the source filename limit).
                        let textFilename = arguments.contains("--get317-long-title")
                            ? "GET317 · " + String(repeating: "长书名依然完整保留着", count: 7) + ".txt"
                            : "GET317 合成验收 · 本机文本.txt"
                        let text = sources.appendingPathComponent(textFilename)
                        let paragraphs = (1...35).map { index in
                            "GET317 synthetic paragraph \(index). This is invented acceptance material, not an uploaded book. A quiet reader keeps the selected words and the saved position together. The searchable marker ORCHARD_\(index) identifies this paragraph. " + String(repeating: "Reading this invented passage should not move another book's position. ", count: 3)
                        }
                        try Data(paragraphs.joined(separator: "\n\n").utf8).write(to: text, options: .atomic)
                        _ = try await library.importFile(text)
                        let markdown = sources.appendingPathComponent("GET317 合成验收 · Markdown.md")
                        let markdownText = "# GET317 synthetic Markdown\n\nAll material in this fixture is invented for UI acceptance.\n\n## A small orchard\n\nThe **bold orchard** and the *quiet river* are synthetic examples.\n\n- A synthetic first item\n- A synthetic second item\n\n" + paragraphs.prefix(8).joined(separator: "\n\n")
                        try Data(markdownText.utf8).write(to: markdown, options: .atomic)
                        _ = try await library.importFile(markdown)
                        let pdf = sources.appendingPathComponent("GET317 合成验收 · PDF.pdf")
                        let format = UIGraphicsPDFRendererFormat()
                        format.documentInfo = [kCGPDFContextTitle as String: "GET317 合成验收 · PDF", kCGPDFContextAuthor as String: "GET317 合成作者 PDF"]
                        let deepSearch = arguments.contains("--pdf-deep-search")
                        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: deepSearch ? 1320 : 595), format: format)
                        try renderer.writePDF(to: pdf) { context in
                            for page in 1...3 {
                                context.beginPage()
                                let content = "GET317 SYNTHETIC PDF\nPage \(page) of 3\n\nThis page is invented acceptance material.\nNo user book was copied.\n\n" + (page == 3 ? "GET317_SYNTHETIC_PDF_LAST_PAGE" : "GET317_SYNTHETIC_PDF_PAGE_\(page)")
                                let ink: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.black]
                                (content as NSString).draw(in: CGRect(x: 36, y: 48, width: 348, height: 480), withAttributes: ink)
                                if deepSearch && page == 2 {
                                    ("The violet lighthouse" as NSString).draw(at: CGPoint(x: 36, y: 1020), withAttributes: ink)
                                }
                            }
                        }
                        _ = try await library.importFile(pdf)
                        if arguments.contains("--book-feed-fixture") {
                            let url = sources.appendingPathComponent("Finite and Infinite Games.txt")
                            let text = """
                            A finite game is played for the purpose of winning, an infinite game for the purpose of continuing the play.

                            This is a synthetic passage for testing navigation and restoring the previous place.
                            """
                            try Data(text.utf8).write(to: url, options: .atomic)
                            let book = try await library.importFile(url)
                            UserDefaults.standard.removeObject(forKey: "leafhour.book-feed.v1.\(GET317Transport.owner).\(book.id).\(book.sourceVersion).carse-opening")
                        }
                        let remote = CloudShelfBook(id: "get317-translated", title: arguments.contains("--listening-design-preview") ? "河畔的一天" : "GET317 合成验收 · 双译", author: arguments.contains("--listening-design-preview") ? "听书排版示例 · 非真实书籍" : "GET317 合成作者甲", contentVersion: "get317-v1")
                        let copy = try await cloud.downloadReadingCopy(remote, ownerID: GET317Transport.owner)
                        let bilingual = try await library.importCloud(copy)
                        var bilingualState = try await library.state(bilingual.id)
                        bilingualState.translationSettings = BookTranslationSettings(targetLanguage: .zh)
                        if arguments.contains("--get358-journal") {
                            bilingualState.bookmarks = [ReaderBookmark(sourceVersion: bilingual.sourceVersion, contentVersion: bilingual.cloud?.contentVersion,
                                anchor: ReadingAnchor(chapterID: "c1", passageID: "c1-p1"), name: "开篇的书签")]
                        }
                        if arguments.contains("--reader-position-conflict") {
                            let device = ReadingAnchor(chapterID: "c1", passageID: "c1-p4")
                            bilingualState.anchor = device
                            bilingualState.lastActivityAt = Date()
                            var metadata = CloudSyncMetadata()
                            metadata.positionRevision = 2
                            metadata.lastSyncedAnchor = device
                            metadata.lastSyncedActivityAt = bilingualState.lastActivityAt
                            metadata.positionConflict = true
                            metadata.remoteAnchor = ReadingAnchor(chapterID: "c2", passageID: "c2-p4")
                            metadata.remotePositionRevision = 2
                            metadata.remoteActivityAt = Date().addingTimeInterval(-3600)
                            try await library.saveCloudMetadata(metadata, bookID: bilingual.id)
                        }
                        if arguments.contains("--reader-note-sync-status") {
                            bilingualState.notes.append(ReaderNote(
                                anchor: ReadingAnchor(chapterID: "c1", passageID: "c1-p1"),
                                quote: "GET317 SYNTHETIC c1 paragraph 1.", body: "这条笔记已保存在此设备。",
                                quoteOrigin: "original"))
                        }
                        try await library.saveState(bilingualState, bookID: bilingual.id)
                        if bundleIdentifier == "org.leafhour.reader.voice.testing", arguments.contains("--get628-voice-recovery"),
                           let identity = bilingual.cloud {
                            let sent = try await ReaderVoiceAcceptanceFixture.seedRecovery(in: library, identity: identity, source: sources.appendingPathComponent("synthetic-recovery.caf"))
                            try GET317Transport.seedVoiceReply(sent, bookID: identity.bookID)
                        }
                        try Data("Synthetic acceptance seeded through OfflineLibrary v1".utf8).write(to: marker, options: .atomic)
                    }
                    await model.reload()
                    await model.synchronize()
                    if arguments.contains("--ios-library-chat-duplicate") {
                        // Exercise the real model import/preflight/decision path, using only this fixture's retained source.
                        model.importFile(root.appendingPathComponent("sources/GET317 合成验收 · 本机文本.txt"))
                    }
                } catch {
                    model.message = "GET317 合成验收夹具未准备完成：" + error.localizedDescription
                }
            }
            return model
        } catch {
            // Never fall back to a real-account model after an opted-in fixture fails.
            preconditionFailure("GET317 isolated fixture could not initialize: \(error.localizedDescription)")
        }
        #else
        return nil
        #endif
    }

    #if DEBUG
    @MainActor private static func prepareSystemPickerDocuments(currentAcceptance: Bool) throws {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let sources = documents.appendingPathComponent(currentAcceptance ? "GET328AcceptanceSources" : "GET317AcceptanceSources", isDirectory: true)
        let exports = documents.appendingPathComponent(currentAcceptance ? "GET328AcceptanceExports" : "GET317AcceptanceExports", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let selectedFile = sources.appendingPathComponent("GET317-System-Picker-Import.txt")
        let bytes = Data("GET317_SYSTEM_PICKER_IMPORT_SUCCESS\n\nThis synthetic source is prepared for the real system Files picker. The fixture must not import this file into OfflineLibrary. Only the user-facing import action may create its readable book.\n\nGET317_SYSTEM_PICKER_IMPORT_END".utf8)
        if FileManager.default.fileExists(atPath: selectedFile.path) {
            guard try Data(contentsOf: selectedFile) == bytes else { throw LibraryError.invalid("GET317 系统导入样本路径已有其他内容，未覆盖。") }
        } else { try bytes.write(to: selectedFile, options: .atomic) }
        if ProcessInfo.processInfo.arguments.contains("--import-lifecycle-acceptance") {
            let large = sources.appendingPathComponent("document-20261102-2.epub")
            if !FileManager.default.fileExists(atPath: large.path) {
                let archive = try Archive(url: large, accessMode: .create)
                func add(_ name: String, _ text: String) throws {
                    let bytes = Data(text.utf8)
                    try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate) { offset, count in
                        bytes.subdata(in: Int(offset)..<min(Int(offset) + count, bytes.count))
                    }
                }
                try add("mimetype", "application/epub+zip")
                try add("META-INF/container.xml", "<container><rootfiles><rootfile full-path=\"OPS/book.opf\"/></rootfiles></container>")
                let items = (1...200).map { "<item id=\"c\($0)\" href=\"c\($0).xhtml\" media-type=\"application/xhtml+xml\"/>" }.joined()
                let spine = (1...200).map { "<itemref idref=\"c\($0)\"/>" }.joined()
                try add("OPS/book.opf", "<package><metadata><title>Untitled</title></metadata><manifest>" + items + "</manifest><spine>" + spine + "</spine></package>")
                for chapter in 1...200 {
                    let title = chapter == 1 ? "The Quiet Orchard" : "Chapter \(chapter)"
                    let body = (0..<500).map { "<p>Synthetic paragraph \(chapter)-\($0). " + String(repeating: "The orchard stays quiet while another book remains available for reading. ", count: 2) + "</p>" }.joined()
                    try add("OPS/c\(chapter).xhtml", "<html><body><h1>" + title + "</h1>" + body + "</body></html>")
                }
            }
        }
        // No export JSON is seeded here. UI35 must make the real fileExporter
        // write its own bytes into this otherwise fixture-owned destination.
    }

    @MainActor private static func observeReaderForAccountNotes(_ model: LibraryModel) {
        withObservationTracking {
            if model.reader?.book.cloud?.bookID == "get317-translated" {
                GET317Transport.makeReaderAccountNotesAvailable()
            }
        } onChange: { [weak model] in
            Task { @MainActor [weak model] in
                guard let model else { return }
                observeReaderForAccountNotes(model)
            }
        }
    }
    @MainActor private static func observeReaderForDownloadGate(_ model: LibraryModel) {
        withObservationTracking {
            if let reader = model.reader, reader.book.cloud == nil {
                GET317Transport.releaseGatedDownloads()
            }
        } onChange: { [weak model] in
            // Observation is one-shot and fires before the mutation commits.
            // Re-register on the main actor to inspect the actual new reader.
            Task { @MainActor [weak model] in
                guard let model else { return }
                observeReaderForDownloadGate(model)
            }
        }
    }
    #endif
}

#if DEBUG
final class ReaderVoiceHostClosedTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() { }
}

private final class GET317Transport: URLProtocol, @unchecked Sendable {
    static let owner = "00000000-0000-4000-8000-000000000317"
    private static let lock = NSLock()
    private static var root: URL?
    private static var arguments: [String] = []
    private static var downloadGateOpen = true
    private static var readerNotesAvailable = false
    private static var readerNotesInterrupted = false
    private static var pendingDownloads: [ObjectIdentifier: PendingDownload] = [:]
    private static var syntheticVoices: [String: [String: Any]] = [:]
    private static var narrationConsent = false
    private static var syntheticPins: Set<String> = []
    private static var syntheticShelfRevision = 0
    private let completionLock = NSLock()
    private var stopped = false

    static func configure(root: URL, arguments: [String]) {
        lock.lock(); defer { lock.unlock() }
        self.root = root; self.arguments = arguments
        downloadGateOpen = !arguments.contains("--get317-gated-download")
        readerNotesAvailable = false; readerNotesInterrupted = false
        pendingDownloads.removeAll()
        syntheticVoices.removeAll()
        narrationConsent = false
        syntheticPins.removeAll(); syntheticShelfRevision = 0
    }

    static func makeReaderAccountNotesAvailable() {
        lock.withLock { readerNotesAvailable = true }
    }

    static func interruptReaderAccountNotes() {
        lock.withLock { if readerNotesAvailable { readerNotesInterrupted = true } }
    }

    // Intercept every URL in this dedicated session, including unexpected hosts.
    // Unknown destinations fail closed instead of falling through to the network.
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let result = Self.response(for: request)
        guard !Self.holdIfGated(self, response: result) else { return }
        deliver(result)
    }
    private func deliver(_ result: Response) {
        let chunks = result.chunks.isEmpty ? [result.data] : result.chunks
        for (index, chunk) in chunks.enumerated() {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + result.delay + Double(index) * result.chunkInterval) { [self] in
                completionLock.lock(); defer { completionLock.unlock() }
                guard !stopped, let url = request.url else { return }
                if index == 0 {
                    guard let response = HTTPURLResponse(url: url, statusCode: result.status, httpVersion: "HTTP/1.1", headerFields: result.headers.merging(["Content-Type": result.mimeType]) { _, mime in mime }) else { return }
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                }
                client?.urlProtocol(self, didLoad: chunk)
                if index == chunks.count - 1 { client?.urlProtocolDidFinishLoading(self) }
            }
        }
    }
    override func stopLoading() {
        completionLock.lock(); stopped = true; completionLock.unlock()
        Self.removePendingDownload(self)
    }

    private struct Response: Sendable {
        var status: Int; var data: Data; var delay: TimeInterval
        var mimeType = "application/json"
        var headers: [String: String] = [:]
        var chunks: [Data] = []
        var chunkInterval: TimeInterval = 0
    }
    private final class PendingDownload {
        weak var transport: GET317Transport?
        let response: Response
        init(transport: GET317Transport, response: Response) { self.transport = transport; self.response = response }
    }
    private static func holdIfGated(_ transport: GET317Transport, response: Response) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !downloadGateOpen, arguments.contains("--get317-gated-download"), response.status == 200,
              transport.request.url?.host == "fixture.invalid",
              transport.request.url?.path.hasPrefix("/api/library/books/get317-slow/chapters/") == true else { return false }
        transport.completionLock.lock(); defer { transport.completionLock.unlock() }
        guard !transport.stopped else { return false }
        pendingDownloads[ObjectIdentifier(transport)] = PendingDownload(transport: transport, response: response)
        return true
    }
    private static func removePendingDownload(_ transport: GET317Transport) {
        lock.lock(); defer { lock.unlock() }
        pendingDownloads.removeValue(forKey: ObjectIdentifier(transport))
    }
    static func releaseGatedDownloads() {
        lock.lock()
        downloadGateOpen = true
        let ready = Array(pendingDownloads.values)
        pendingDownloads.removeAll()
        lock.unlock()
        // Client delivery runs after unlocking; a cancelled URLProtocol is also
        // guarded by its own stopped state. No session thread waits on the gate.
        for item in ready { item.transport?.deliver(item.response) }
    }
    private static func response(for request: URLRequest) -> Response {
        lock.lock(); defer { lock.unlock() }
        func reply(_ object: [String: Any], status: Int = 200, delay: TimeInterval = 0.03) -> Response {
            Response(status: status, data: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8), delay: delay)
        }
        guard request.url?.host == "fixture.invalid", request.url?.scheme == "https" else {
            return reply(["error": "GET317 blocked an unexpected destination"], status: 403)
        }
        let path = request.url!.path
        let method = request.httpMethod ?? "GET"
        if path == "/api/library/book-feed/turn", method == "POST",
           arguments.contains("--book-feed-agent-fixture") {
            let move = bodyObject(request)
            guard request.value(forHTTPHeaderField: "X-Reader-Owner") == owner,
                  move["packID"] as? String == "carse-opening",
                  move["cardID"] as? String == "purpose" else { return reply([:], status: 400) }
            if move["state"] as? String == "fixture-purpose-turn-1", move["move"] as? Int == 0 {
                return reply(["title": "小周来带新人", "scene": "你把空位让了出来。小周答应下次带两个新朋友来。",
                              "cue": "ending", "step": 2, "choices": [], "lens": "这一次，比分还重要吗？"], delay: 0.6)
            }
            if move["state"] == nil, move["move"] as? Int == 1 {
                return reply(["title": "球场只剩半块", "scene": "你下周再来时，隔壁队已经占了半块场。小周问你愿不愿意和新人拼队。",
                              "cue": "tension", "step": 1, "choices": ["给新人留位置", "先和隔壁队商量"],
                              "state": "fixture-purpose-turn-1"], delay: 2)
            }
            return reply([:], status: 400)
        }
        if arguments.contains("--reader-voice-ui"), path.hasPrefix("/api/library/chat-voice/") {
            let parts = path.split(separator: "/")
            guard parts.count == 5, method == "POST" else { return reply(["error": "Synthetic voice route unavailable"], status: 404) }
            let id = String(parts[3])
            switch parts[4] {
            case "start":
                let body = bodyObject(request); syntheticVoices[id] = body
                let count = ((body["bytes"] as? Int ?? 0) + 2097151) / 2097152
                return reply(["count": count, "partBytes": 2097152, "received": []])
            case "part": return reply(["ok": true])
            case "complete": return reply(syntheticVoices[id] ?? [:])
            default: return reply(["error": "Synthetic voice route unavailable"], status: 404)
            }
        }
        if arguments.contains("--get344-cover-fixtures"), path.hasPrefix("/book-covers/") {
            let name = request.url!.lastPathComponent
            guard ["alice-640.webp", "walden-640.webp", "meditations-640.webp"].contains(name),
                  let file = root?.deletingLastPathComponent().appendingPathComponent("GET344CoverFixtures").appendingPathComponent(name),
                  let bytes = try? Data(contentsOf: file), bytes.count <= 4 * 1024 * 1024 else { return reply(["error": "Synthetic cover fixture unavailable"], status: 404) }
            return Response(status: 200, data: bytes, delay: 0.03, mimeType: "image/webp")
        }
        if path == "/api/library/chat" || path == "/api/library/local-chat" {
            let body = bodyObject(request)
            let isLocal = path == "/api/library/local-chat"
            if isLocal && method == "GET" { return reply(["available": true]) }
            let conversation = isLocal ? "local-conversation-" + ((body["localBook"] as? [String: Any])?["bookId"] as? String ?? "missing") : "account-conversation"
            var records = record(conversation)
            var turns = records["syntheticTurns"] as? [[String: Any]] ?? []
            if !isLocal, turns.isEmpty {
                if arguments.contains("--global-chat-answer-source-slow") { turns = [answerWithSource(bookID: "get317-slow")] }
                else if arguments.contains("--global-chat-answer-source-download") { turns = [answerWithSource(bookID: "get317-cloud")] }
                else if arguments.contains("--global-chat-answer-source") { turns = [answerWithSource()] }
            }
            if method == "GET" {
                if arguments.contains("--ios-library-chat-fetched-offline") {
                    return reply(["error": "验收夹具：当前无法读取云端对话。"], status: 503)
                }
                if arguments.contains("--ios-library-chat-fetched") {
                    turns = [["id": "fetched-other-device", "text": "这条问题在另一台设备上发送。",
                              "status": "completed", "contentVersion": ReaderCloudTools.libraryChatVersion,
                              "answer": ["summary": "从其他设备同步的合成回答。"]]]
                }
                return reply(["available": true, "bookId": ReaderCloudTools.libraryChatID, "contentVersion": ReaderCloudTools.libraryChatVersion,
                    "context": NSNull(), "scope": ["mode": "library", "revision": 0], "turns": turns])
            }
            var turn: [String: Any] = ["id": body["id"] as? String ?? "missing-id", "text": body["text"] as? String ?? "",
                "status": "completed", "answer": ["summary": arguments.contains("--ios-library-chat-markdown")
                    ? "# 合成 Markdown 回答\n\n这是 **加粗** 正文。\n\n- 列表甲\n- 列表乙\n\n> 引用内容\n\n```swift\nlet orchard = 1\n```\n\n| 项目 | 数值 |\n| --- | --- |\n| 果园 | 1 |"
                    : "合成陪读回答：这是隔离验收夹具，没有调用模型。"]]
            if arguments.contains("--reading-craft-history") {
                let ordinal = (turns.firstIndex { ($0["id"] as? String) == (body["id"] as? String) } ?? turns.count) + 1
                turn["answer"] = ["summary": "合成回答开头\n\n" + (1...28).map { "合成段落 \($0)：回看这段时，新回答完成也应保留阅读位置。" }.joined(separator: "\n\n") + "\n\n合成回答末尾 · ROUND\(ordinal)END"]
            }
            if let source = body["quote"] { turn["quote"] = source }
            if var context = body["guideContext"] as? [String: Any] {
                context["opening"] = "合成阅读前导：这里展示界面验收用的固定样本，没有调用模型。"
                context["method"] = "先读开头一段，留意反复出现的词，再带着自己的问题继续。"
                context["readingQuestion"] = "这段原文中，哪个限定最值得回头核对？"
                turn["guideContext"] = context
            }
            turn["contentVersion"] = body["contentVersion"]
            turn["passageId"] = body["passageId"]
            turn["scopeRevision"] = body["scopeRevision"]
            turn["origin"] = "user"
            if let voice = body["voice"] { turn["voice"] = voice }
            if let reference = body["replyTo"] as? [String: String], let target = turns.first(where: { $0["id"] as? String == reference["turnId"] }) {
                let text = reference["role"] == "assistant" ? (target["answer"] as? [String: Any])?["summary"] as? String : target["text"] as? String
                turn["replyTo"] = ["turnId": reference["turnId"] ?? "", "role": reference["role"] ?? "", "text": text ?? ""]
            }
            if arguments.contains("--ios-library-chat-partial"), !isLocal {
                guard let id = body["id"] as? String, !id.isEmpty else { return reply(["error": "Missing fixture request ID"], status: 400) }
                if let previous = records["syntheticPartialRequestID"] as? String {
                    guard previous == id else { return reply(["error": "Retry used a different request ID"], status: 409) }
                    turn["answer"] = ["summary": "合成完整回答已恢复。"]
                } else {
                    records["syntheticPartialRequestID"] = id
                    persist(records, bookID: conversation)
                    let progress: [String: Any] = ["type": "progress", "id": id, "sequence": 1, "text": "The lighthouse is only the beginning."]
                    let chunk = ((try? JSONSerialization.data(withJSONObject: progress)) ?? Data()) + Data([10])
                    return Response(status: 200, data: Data(), delay: 0.03, mimeType: "application/x-ndjson", chunks: [chunk], chunkInterval: 0.4)
                }
            }
            if arguments.contains("--ios-library-chat-reconnect"), !isLocal {
                let submissions = (records["submissions"] as? Int ?? 0) + 1
                records["submissions"] = submissions
                turn["answer"] = ["summary": submissions == 1 ? "换回应用后恢复的合成回答。" : "合成测试收到重复提交。"]
                if let index = turns.firstIndex(where: { $0["id"] as? String == turn["id"] as? String }) { turns[index] = turn }
                else { turns.append(turn) }
                records["syntheticTurns"] = turns
                persist(records, bookID: conversation)
                return reply(["error": "合成测试：回答已保存，发送回执丢失。"], status: 503)
            }
            if !turns.contains(where: { $0["id"] as? String == turn["id"] as? String }) { turns.append(turn) }
            records["syntheticTurns"] = turns; persist(records, bookID: conversation)
            if arguments.contains("--reading-craft-history"), turns.count > 1 {
                let events: [[String: Any]] = (1...5).map { step in
                    ["type": "progress", "id": turn["id"] as? String ?? "", "sequence": step,
                     "text": "合成流式回答 · 第 \(step) 次更新\n\n" + String(repeating: "这段正在逐步生成，回看之前的回答时应保持阅读位置。\n\n", count: step)]
                } + [["type": "result", "turn": turn]]
                let chunks = events.map { ((try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys])) ?? Data()) + Data([10]) }
                return Response(status: 200, data: Data(), delay: 0.03, mimeType: "application/x-ndjson", chunks: chunks, chunkInterval: 3)
            }
            return reply(turn)
        }
        if arguments.contains("--gift-login-fixture"), path.hasPrefix("/api/auth/") {
            let token = String(repeating: "v", count: 43)
            let proof = String(repeating: "p", count: 43)
            let cookie = request.value(forHTTPHeaderField: "Cookie")
            let body = bodyObject(request)
            let user = ["id": owner, "email": "gift-reader@example.invalid"]
            if path == "/api/auth/session" {
                return reply(["user": cookie == "marginalia_session=" + token ? user as Any : NSNull(),
                              "passwordAvailable": true, "emailAvailable": true,
                              "nativeOAuth": ["version": 1], "providers": ["apple": true, "google": true],
                              "otp": ["digits": 6]])
            }
            if path == "/api/auth/native/start", method == "POST", cookie == nil,
               body["provider"] as? String == "apple", body["mode"] as? String == "sign-in" {
                return reply(["error": "合成验收：Apple 暂不可用"], status: 503)
            }
            if path == "/api/auth/code", body["purpose"] as? String == "signup", cookie == nil {
                return reply(["sent": true, "retryAfter": 60])
            }
            if path == "/api/auth/verify", body["purpose"] as? String == "signup",
               body["code"] as? String == "123456", cookie == nil {
                var response = reply(["user": user, "passwordSetup": true, "passwordSetupToken": proof])
                response.headers = ["Set-Cookie": "marginalia_session=\(token); Path=/; Secure; HttpOnly"]
                return response
            }
            if path == "/api/auth/password/setup", body["setupToken"] as? String == proof,
               cookie == "marginalia_session=" + token {
                return reply(["passwordUpdated": true, "user": user])
            }
            if ["/api/auth/session/activity", "/api/auth/identities"].contains(path) {
                return reply(["user": user, "identities": []])
            }
            return reply(["error": "Unexpected authentication for the gift fixture"], status: 400)
        }
        if path == "/api/auth/session" {
            var value: [String: Any] = ["user": ["id": owner, "email": "get317-synthetic@example.invalid"], "billing": ["enabled": false]]
            if arguments.contains("--get317-native-auth") {
                value["nativeOAuth"] = ["version": 1]
                value["providers"] = ["apple": true, "google": true]
            }
            return reply(value)
        }
        if arguments.contains("--get352-gift"), path == "/api/book-gifts/" + String(repeating: "a", count: 43), method == "GET" {
            guard request.value(forHTTPHeaderField: "Cookie") == nil, request.value(forHTTPHeaderField: "Authorization") == nil else {
                return reply(["error": "A public gift preview must not carry account credentials"], status: 403)
            }
            return reply(["token": String(repeating: "a", count: 43), "bookId": "get317-cloud", "title": "GET352 合成赠书", "author": "Synthetic author", "sender": "合成验收读者", "message": "Only this explicit preview can offer importing the synthetic book.", "includeTranslations": false])
        }
        guard request.value(forHTTPHeaderField: "X-Reader-Owner") == owner else { return reply(["error": "GET317 owner mismatch"], status: 403) }
        if arguments.contains("--reader-narration-consent") {
            let disclosure = AccountPrivacy.volcengineSpeechDisclosure
            if path == "/api/account/privacy" {
                if method == "POST" {
                    let input = bodyObject(request), grants = input["grants"] as? [String: Bool]
                    guard input["speechDisclosure"] as? String == disclosure,
                          input["stateVersion"] as? Int == 4, grants == ["readingAI": true, "speech": true, "transcription": false],
                          !narrationConsent else { return reply(["error": "Unexpected speech consent update"], status: 409) }
                    narrationConsent = true
                }
                return reply(["revision": AccountPrivacy.currentRevision, "stateVersion": narrationConsent ? 5 : 4,
                    "speechDisclosure": disclosure, "grants": ["readingAI": true, "speech": narrationConsent, "transcription": false]])
            }
            if path.hasSuffix("/book-audio-preferences") { return reply(["autoPrepareFirstChapter": false]) }
            let audio = "/api/library/books/get317-translated/audio/"
            if path == audio + "capabilities" {
                return reply(["speechAvailable": true, "naturalVoices": [
                    ["id": "natural-seed", "label": "Seed", "provider": NaturalNarrationVoice.volcengineProvider,
                     "model": "doubao-seed-tts-3.0", "languages": ["en", "zh"]],
                    ["id": "natural-qwen", "label": "Qwen", "provider": "qwen", "model": "qwen3-tts-flash", "languages": ["en", "zh"]],
                ], "bookAudio": ["available": true, "provider": NaturalNarrationVoice.volcengineProvider, "model": "doubao-seed-tts-3.0", "voice": "synthetic"]])
            }
            if path == audio + "editions/prepare" {
                if narrationConsent { return reply(["error": "合成验收已恢复云端请求"], status: 503) }
                return reply(["code": "ai_consent_required", "scope": "speech"], status: 428)
            }
            if path.hasPrefix(audio + "editions/requests/"), path.hasSuffix("/cancel") {
                return reply(["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!])
            }
        }
        if arguments.contains("--get599-gift-composer") {
            let token = String(repeating: "b", count: 43)
            let fixtureKey = "get599-sent-gift"
            if path == "/api/library/books/get317-cloud/gifts" {
                if method == "GET" {
                    let sent = record(fixtureKey)
                    return reply(["gifts": sent["token"] == nil ? [] : [sent]])
                }
                if method == "POST" {
                    let body = bodyObject(request)
                    let sent: [String: Any] = [
                        "token": token, "bookId": "get317-cloud", "title": "GET317 合成验收 · 云端未下载",
                        "sender": "合成验收读者", "recipient": body["recipient"] ?? "", "message": body["message"] ?? "",
                        "includeTranslations": body["includeTranslations"] ?? false, "shareUrl": "/gift/" + token,
                        "createdAt": "2026-11-24T12:00:00.000Z", "revoked": false
                    ]
                    persist(sent, bookID: fixtureKey)
                    return reply(sent, status: 201)
                }
            }
            if path == "/api/book-gifts/" + token + "/revoke", method == "POST" {
                var sent = record(fixtureKey)
                sent["revoked"] = true
                persist(sent, bookID: fixtureKey)
                return reply(["revoked": true])
            }
        }
        if path == "/api/library/reading-guide", method == "POST" {
            let body = bodyObject(request), local = body["sourceKind"] as? String == "local-device"
            let sample = ((body["context"] as? [String: Any])?["passages"] as? [[String: Any]])?.first
            let guide: [String: Any] = ["kind": "leafhour-reading-guide", "schemaVersion": 1,
                "id": "guide-" + (body["bookId"] as? String ?? "synthetic"), "bookId": body["bookId"] ?? "synthetic",
                "contentVersion": body["contentVersion"] ?? "get317-v1", "sourceKind": local ? "local-device" : "cloud", "locale": "zh-Hans",
                "origin": "ai", "status": "draft", "scope": "opening-sample",
                "opening": "合成阅读前导：这里展示界面验收用的固定样本，没有调用模型。",
                "method": "先读开头一段，留意反复出现的词，再带着自己的问题继续。",
                "readingQuestion": "这段原文中，哪个限定最值得回头核对？",
                "sampleRanges": [["passageId": sample?["id"] ?? "c1-p1", "chapterId": sample?["chapterId"] ?? "c1", "charOffset": 0,
                                  "charEnd": min(6000, (sample?["original"] as? String)?.unicodeScalars.count ?? 20)]],
                "model": "synthetic-ui-fixture", "createdAt": "2026-11-05T00:00:00Z"]
            return reply(["guide": guide, "available": true])
        }
        if arguments.contains("--get352-gift"), path == "/api/book-gifts/" + String(repeating: "a", count: 43) + "/accept", method == "POST" {
            return reply(["bookId": "get317-cloud", "alreadyOwned": false, "readUrl": "/read?book=get317-cloud"])
        }
        if path == "/api/auth/identities", arguments.contains("--get317-native-auth") {
            return reply(["user": ["id": owner], "identities": [["provider": "email", "email": "get317-synthetic@example.invalid", "emailVerified": true]]])
        }
        if path == "/api/auth/native/start", arguments.contains("--get317-native-auth") {
            let input = bodyObject(request)
            guard method == "POST", input["mode"] as? String == "link",
                  ["apple", "google"].contains(input["provider"] as? String ?? "") else {
                return reply(["error": "GET317 synthetic link request did not match the fixture"], status: 400)
            }
            // Reject before returning any launch URL. No browser or real OAuth
            // provider can be started by this declared-capability test scenario.
            return reply(["error": "GET317 合成账号关联被拒绝，原书房与登录账号仍保留。"], status: 403)
        }
        if arguments.contains("--get460-shelf"), path == "/api/library/pins", method == "POST" {
            let input = bodyObject(request)
            guard input["baseRevision"] as? Int == syntheticShelfRevision,
                  let ids = input["bookIds"] as? [String], let pinned = input["pinned"] as? Bool,
                  ids.allSatisfy({ id in shelf.contains { $0["bookId"] as? String == id } }) else {
                return reply(["error": "Synthetic shelf revision or book identity did not match"], status: 409)
            }
            if pinned { syntheticPins.formUnion(ids) } else { syntheticPins.subtract(ids) }
            syntheticShelfRevision += 1
            return reply(["revision": syntheticShelfRevision, "pinned": syntheticPins.sorted()])
        }
        if path == "/api/library" {
            if arguments.contains("--get317-cloud-error") { return reply(["error": "GET317 合成云书房读取失败"], status: 503) }
            var catalog = shelf
            if arguments.contains("--get328-cloud-update"),
               let index = catalog.firstIndex(where: { $0["bookId"] as? String == "get317-translated" }) {
                // Only the catalog advertises an update. The seeded offline
                // copy and reading manifest retain their actual v1 identity.
                catalog[index]["contentVersion"] = "get317-v2"
            }
            if arguments.contains("--get460-shelf") || arguments.contains("--ios-first-reading") {
                return reply(["kind": "leafhour-account-shelf-v1", "user": ["id": owner], "books": catalog, "archivedBooks": [],
                    "shelf": ["revision": syntheticShelfRevision, "order": [], "archived": [:], "pinned": syntheticPins.sorted(), "pinsInitialized": true]])
            }
            return reply(["user": ["id": owner], "books": catalog])
        }
        if path == "/api/library/notebook" || path == "/api/library/reading-summary" {
            if arguments.contains("--get317-records-error") { return reply(["error": "GET317 合成记录读取失败"], status: 503) }
            if path.hasSuffix("notebook") {
                if arguments.contains("--get358-journal") {
                    let stamp = ISO8601DateFormatter().string(from: Date())
                    let note: [String: Any] = ["id": "get358-note", "origin": "user", "clientPlatform": "web", "text": "慢下来，才开始看见生活里真正重要的东西。", "quote": "This invented orchard is acceptance material written solely for the test.", "quoteOrigin": "original", "createdAt": stamp, "passageId": "c1-p1", "chapterId": "c1", "contentVersion": "get317-v1"]
                    var notes = [note]
                    if arguments.contains("--journal-mac") {
                        var macNote = note
                        macNote["id"] = "journal-mac-note"
                        macNote["text"] = "在 Mac 上记下的想法。"
                        macNote["clientPlatform"] = "macos"
                        notes.append(macNote)
                    }
                    return reply(["entries": [["book": ["bookId": "get317-translated", "title": "合成阅读手账", "contentVersion": "get317-v1"], "records": ["contentVersion": "get317-v1", "comments": notes, "questions": []]]], "nextCursor": NSNull()])
                }
                let entries: [[String: Any]] = shelf.compactMap { book in
                    let records = record(book["bookId"] as! String)
                    let comments = records["comments"] as? [[String: Any]] ?? []
                    return comments.isEmpty ? nil : ["book": book, "records": records]
                }
                return reply(["entries": entries, "nextCursor": NSNull(), "completed": shelf.count, "total": shelf.count])
            }
            if arguments.contains("--get358-journal") { return reply(journalMonth(request, includesMac: arguments.contains("--journal-mac"))) }
            return reply(["allTime": ["durationSeconds": 0, "readingDays": 0], "books": []])
        }
        let components = path.split(separator: "/").map(String.init)
        guard components.count >= 5, components[0...2].elementsEqual(["api", "library", "books"]), shelf.contains(where: { $0["bookId"] as? String == components[3] }) else {
            return reply(["error": "GET317 fixture endpoint was not configured: " + path], status: 404)
        }
        let bookID = components[3], action = components[4]
        let body = bodyObject(request)
        switch action {
        case "reading-manifest": return reply(manifest(bookID))
        case "chapters":
            guard components.count == 6, let chapter = chapter(bookID, id: components[5]) else { return reply(["error": "Unknown synthetic chapter"], status: 404) }
            let deliberateDelay = arguments.contains("--global-chat-answer-source-slow") ? 5.0 : 2.0
            let delay: TimeInterval = arguments.contains("--get317-slow-download") && bookID == "get317-slow" ? deliberateDelay : 0.03
            return reply(chapter, delay: delay)
        case "records":
            if bookID == "get317-translated", arguments.contains("--reader-account-notes"), readerNotesAvailable {
                if readerNotesInterrupted { return reply(["error": "Synthetic records service unavailable"], status: 503) }
                var snapshot = record(bookID)
                var comments = snapshot["comments"] as? [[String: Any]] ?? []
                comments.append(["id": "reader-web-note", "origin": "user", "clientPlatform": "web", "bookId": bookID,
                                 "contentVersion": "get317-v1", "passageId": "c2-p4", "text": "这条笔记来自网页版。",
                                 "quoteOrigin": "original", "quote": "GET317 SYNTHETIC c2 paragraph 4.",
                                 "updatedAt": "2026-12-02T10:00:00Z"])
                snapshot["comments"] = comments
                return reply(snapshot)
            }
            return reply(record(bookID))
        case "progress":
            var records = record(bookID), saved = body
            let previous = records["position"] as? [String: Any] ?? [:]
            saved["revision"] = (previous["revision"] as? Int ?? 0) + 1
            records["position"] = saved; persist(records, bookID: bookID)
            return reply(saved)
        case "comments":
            if bookID == "get317-translated", arguments.contains("--reader-note-sync-status") {
                return reply(["error": "Synthetic note upload unavailable"], status: 503)
            }
            var records = record(bookID)
            var comments = records["comments"] as? [[String: Any]] ?? []
            if let existing = comments.first(where: { $0["id"] as? String == body["id"] as? String }) {
                guard existing["passageId"] as? String == body["passageId"] as? String,
                      existing["text"] as? String == body["text"] as? String else {
                    return reply(["error": "Synthetic note identifier conflict"], status: 409)
                }
                return reply(existing, status: 201)
            }
            var saved = body
            saved["bookId"] = bookID
            comments.append(saved)
            records["comments"] = comments; persist(records, bookID: bookID)
            return reply(saved, status: 201)
        case "introduction": return reply(["text": "GET317 合成验收导读。这里不包含真实书籍或模型结果。", "source": "editorial"])
        case "chat":
            var records = record(bookID)
            var turns = records["syntheticTurns"] as? [[String: Any]] ?? []
            if turns.isEmpty, arguments.contains("--chat-answer-source"), bookID == "get317-translated" {
                turns = [answerWithSource(),
                         ["id": "newer-answer", "text": "还有什么值得读？", "status": "completed",
                          "contentVersion": "get317-v1",
                          "answer": ["summary": "这是较新的回答。"]]]
            }
            if turns.isEmpty, arguments.contains("--quiet-ai-saved-answer"), bookID == "get317-translated" {
                turns = (0..<16).map { index in
                    ["id": "quiet-target-\(index)", "text": "Synthetic question \(index)", "status": "completed", "contentVersion": "get317-v1",
                     "answer": ["summary": "SAVED_QUICK_ANSWER_\(index)\n\n" + String(repeating: "This is synthetic saved evidence, not a model request. ", count: 12)]]
                }
            }
            if turns.isEmpty, arguments.contains("--get461-marginal"), bookID == "get317-translated" {
                turns = (0..<16).map { index in
                    ["id": "get461-\(index)", "text": "合成问题 \(index)：书页旁的这句话是什么意思？", "status": "completed", "contentVersion": "get317-v1",
                     "answer": ["summary": index == 15 ? "这是最新的一条合成旁注。\n\n问题和回答应该一起出现；这些文字仅用于界面验收。" : String(repeating: "较早的合成回答，保留向上查看。\n\n", count: 12)]]
                }
            }
            if method == "GET" { return reply(["available": true, "bookId": bookID, "contentVersion": "get317-v1", "context": ["passageId": "c1-p1", "chapterTitle": "GET317 合成第一章", "original": "GET317 SYNTHETIC chat context. Invented acceptance text; no model was called."], "scope": ["mode": "book", "revision": 0], "turns": turns]) }
            var turn: [String: Any] = ["id": body["id"] as? String ?? "missing-id", "text": body["text"] as? String ?? "", "status": "completed", "answer": ["summary": "GET317 合成 AI 回答样本：这是离线网络夹具返回的固定测试文字，未调用任何模型。\n\n" + String(repeating: "输入框应继续可见，原文位置应保持稳定。 ", count: 18)]]
            if var context = body["guideContext"] as? [String: Any] {
                context["opening"] = "合成阅读前导：这里展示界面验收用的固定样本，没有调用模型。"
                context["method"] = "先读开头一段，留意反复出现的词，再带着自己的问题继续。"
                context["readingQuestion"] = "这段原文中，哪个限定最值得回头核对？"
                turn["guideContext"] = context
            }
            turn["contentVersion"] = body["contentVersion"]
            if let voice = body["voice"] { turn["voice"] = voice }
            if !turns.contains(where: { $0["id"] as? String == turn["id"] as? String }) { turns.append(turn) }
            records["syntheticTurns"] = turns; persist(records, bookID: bookID)
            return reply(turn)
        case "translate":
            let passageID = body["passageId"] as? String ?? "c1-p1"
            let chapterID = String(passageID.split(separator: "-").first ?? "c1")
            guard let value = chapter(bookID, id: chapterID), let section = (value["sections"] as? [[String: Any]])?.first,
                  let paragraph = (section["paragraphs"] as? [[String: Any]])?.first(where: { $0["id"] as? String == passageID }) else { return reply(["error": "Synthetic passage not found"], status: 404) }
            var records = record(bookID)
            var generated = records["syntheticTranslations"] as? [String: Any] ?? [:]
            generated[passageID] = translations
            records["syntheticTranslations"] = generated; persist(records, bookID: bookID)
            var result = paragraph; result["translations"] = translations
            return reply(result)
        default: return reply(["error": "GET317 fixture endpoint was not configured: " + path], status: 404)
        }
    }

    private static var shelf: [[String: Any]] {
        if arguments.contains("--ios-first-reading") {
            return [["bookId": "gutenberg-alice", "title": "合成首次阅读样书", "author": "合成验收资料",
                     "contentVersion": "get317-v1", "visibility": "public", "readingStateReady": true]]
        }
        var rows: [[String: Any]] = [
            ["bookId": "get317-translated", "title": "GET317 合成验收 · 双译", "author": "GET317 合成作者甲", "contentVersion": "get317-v1"],
            ["bookId": "get317-cloud", "title": "GET317 合成验收 · 云端未下载", "author": "GET317 合成作者乙", "contentVersion": "get317-v1"],
            ["bookId": "get317-slow", "title": "GET317 合成验收 · 慢速下载", "author": "GET317 合成作者丙", "contentVersion": "get317-v1"]
        ]
        if arguments.contains("--listening-design-preview") {
            rows[0]["title"] = "河畔的一天"
            rows[0]["author"] = "听书排版示例 · 非真实书籍"
        }
        if arguments.contains("--get460-shelf") {
            for index in rows.indices { rows[index]["readingStateReady"] = true }
            rows[0]["journey"] = ["status": "finished"]
            rows[1]["lastReadAt"] = "2026-11-01T11:00:00Z"
        }
        if arguments.contains("--get344-cover-fixtures") {
            for (index, name) in ["alice", "walden", "meditations"].enumerated() { rows[index]["coverImage"] = "/book-covers/" + name + "-640.webp?v=get344" }
        }
        return rows
    }
    private static func manifest(_ id: String) -> [String: Any] {
        let metadata = shelf.first(where: { $0["bookId"] as? String == id })!
        var value = metadata
        value["source"] = ["format": "txt"]
        value["description"] = "明确标注的合成验收资料，未使用真实用户书籍。"
        value["chapters"] = (1...3).map { ["id": "c\($0)", "title": arguments.contains("--listening-design-preview") ? "第 \($0) 章 · 沿着河流" : "GET317 合成第 \($0) 章"] }
        // This isolated case exercises the normal downloaded-copy importer.
        // Default manifests and the six-book seed keep their existing content.
        if id == "get317-translated", arguments.contains("--get328-cloud-reading-start") {
            value["readingStart"] = ["chapterId": "c2", "passageId": "c2-p4"]
        }
        return value
    }
    private static var translations: [String: Any] {
        [
            "literal": ["text": "【GET317 合成直译样本 · 非真实书籍译文】\n\n" + String(repeating: "安静的果园是一段专门编写的测试资料，用来检查长译文是否完整、可滚动、可核对。", count: 28) + "\n\nGET317_LITERAL_END", "status": "draft"],
            "interpretive": ["text": "【GET317 合成意译样本 · 非真实书籍译文】\n\n" + String(repeating: "这里的河流和果园都只是测试场景，读者可以在原文与已保存样本之间来回核对。", count: 24) + "\n\nGET317_INTERPRETIVE_END", "status": "draft"]
        ]
    }
    private static func answerWithSource(bookID: String = "get317-translated") -> [String: Any] {
        let source: [String: Any] = [
            "bookId": bookID, "bookTitle": shelf.first { $0["bookId"] as? String == bookID }?["title"] ?? "", "contentVersion": "get317-v1",
            "chapterId": "c2", "chapterTitle": "GET317 合成第 2 章", "passageId": "c2-p3",
            "layer": "original", "quote": "GET317 SYNTHETIC c2 paragraph 3."
        ]
        return ["id": "answer-with-source", "text": "这段话出自哪里？", "status": "completed",
                "contentVersion": "get317-v1", "answer": ["summary": "出处在第二章。", "sourceRefs": [source]]]
    }

    private static func chapter(_ bookID: String, id: String) -> [String: Any]? {
        guard ["c1", "c2", "c3"].contains(id) else { return nil }
        if arguments.contains("--listening-design-preview"), bookID == "get317-translated" {
            // Original fictional prose for a local layout trial. No account data or model request.
            let samples = [
                ("The path followed the river through the trees. For a while, she walked without looking at the time. There was nowhere she needed to be, and nothing along the bank asked her to hurry.",
                 "小路穿过树林，沿着河流向前延伸。她走了一会儿，没有再看时间。此刻没有什么地方非去不可，岸边的一切也都不催促她。"),
                ("Across the water, someone was opening the windows of a small house. A curtain lifted in the morning air, then settled again. She stopped to watch the light move across the garden wall.",
                 "河对岸，有人正推开一座小屋的窗。窗帘被晨风轻轻托起，又落了下来。她停下脚步，看阳光缓缓移过花园的围墙。"),
                ("She had taken this road many times, but had never noticed the narrow steps leading down to the water. Today she sat there, close enough to hear the river moving over the stones.",
                 "这条路她走过许多次，却从未留意过通往水边的窄窄石阶。今天，她在阶上坐下来，近得可以听清河水流过石头的声音。")
            ]
            let paragraphs: [[String: Any]] = samples.enumerated().map { index, sample in
                ["id": "\(id)-p\(index + 1)", "original": sample.0,
                 "source": ["review": "extracted_unreviewed"],
                 "translations": ["literal": ["text": sample.1, "status": "draft"]]]
            }
            return ["bookId": bookID, "contentVersion": "get317-v1", "chapterId": id,
                    "sections": [["id": "\(id)-section", "chapterId": id, "paragraphs": paragraphs]]]
        }
        let generated = record(bookID)["syntheticTranslations"] as? [String: Any] ?? [:]
        let paragraphs: [[String: Any]] = (1...(arguments.contains("--get347-short-speech") ? 1 : 12)).map { number in
            var row: [String: Any] = ["id": "\(id)-p\(number)", "original": "GET317 SYNTHETIC \(id) paragraph \(number). This invented orchard is acceptance material written solely for the test. The stable search marker CLOUD_ORCHARD_\(id)_\(number) helps a reader return to exactly this passage. " + String(repeating: "The river stays beside the orchard while the tools open and close. ", count: 5), "source": ["review": "extracted_unreviewed"]]
            // UI47/UI59 need a unique visible witness inside every cropped body band.
            // The default fixture remains unchanged for the existing acceptance suite.
            if arguments.contains("--get341-unique-source") {
                row["original"] = "GET317 SYNTHETIC \(id) paragraph \(number). " + (1...12).map { sentence in
                    "Source witness \(id)-p\(number)-s\(sentence): the orchard and river identify this exact invented sentence."
                }.joined(separator: " ")
            }
            if arguments.contains("--get347-short-speech") {
                let name = ["c1": "one", "c2": "two", "c3": "three"][id] ?? id
                row["original"] = "Chapter \(name) first sentence. Chapter \(name) second sentence."
            }
            if bookID == "get317-translated" {
                var saved = translations
                if arguments.contains("--get417-unique-reader") {
                    let text = (1...60).map { line in "译文标记 \(id)-p\(number)-l\(line)：果园与河流只是验收样本，每句保留独立位置。" }.joined(separator: " ")
                    saved["literal"] = ["text": text, "status": "draft"]
                }
                row["translations"] = saved
            }
            else if let saved = generated["\(id)-p\(number)"] { row["translations"] = saved }
            return row
        }
        return ["bookId": bookID, "contentVersion": "get317-v1", "chapterId": id, "sections": [["id": "\(id)-section", "chapterId": id, "paragraphs": paragraphs]]]
    }
    static func seedVoiceReply(_ voice: ChatVoiceReceipt, bookID: String) throws {
        let encodedVoice = try JSONSerialization.jsonObject(with: JSONEncoder().encode(voice))
        let turn: [String: Any] = ["id": voice.id, "text": "这里为什么用了 send in？", "status": "completed",
                                   "answer": ["summary": "这里指派人进去。读下一段时，可以再留意人物的位置。"], "voice": encodedVoice]
        lock.lock(); defer { lock.unlock() }
        var records = record(bookID)
        records["syntheticTurns"] = [turn]
        persist(records, bookID: bookID)
    }
    private static func stateURL(_ bookID: String) -> URL { root!.appendingPathComponent("network-" + bookID + ".json") }
    private static func journalMonth(_ request: URLRequest, includesMac: Bool) -> [String: Any] {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let month = query.first { $0.name == "month" }?.value ?? ReadingJournal.monthKey(Date())
        let zone = query.first { $0.name == "timeZone" }?.value ?? TimeZone.current.identifier
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: zone) ?? .current
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone; formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        let start = formatter.date(from: month + "-01") ?? Date()
        let recent = ReadingJournal.lastSevenDays(ending: Date(), calendar: calendar)
        let samples = [18, 32, 25, 0, 45, 42, 42]
        let days: [[String: Any]] = ReadingJournal.monthDays(start, calendar: calendar).map { date in
            let index = recent.firstIndex { calendar.isDate($0, inSameDayAs: date) }
            let seconds = index.map { samples[$0] * 60 } ?? 0
            let a = calendar.startOfDay(for: date).addingTimeInterval(60), b = a.addingTimeInterval(Double(seconds))
            let intervals: [[String: String]] = seconds > 0 ? [["startedAt": ISO8601DateFormatter().string(from: a), "endedAt": ISO8601DateFormatter().string(from: b)]] : []
            let book: [String: Any] = ["bookId": "get317-translated", "title": "合成阅读手账", "author": "合成验收资料", "durationSeconds": seconds, "intervals": intervals, "source": ["chapterId": "c1", "passageId": "c1-p1"]]
            return ["date": ReadingJournal.dayKey(date, calendar: calendar), "durationSeconds": seconds, "intervals": intervals, "notes": calendar.isDateInToday(date) ? 1 : 0, "books": seconds > 0 ? [book] : [], "sourceDurationSeconds": ["reader_focus": seconds, "reader_estimate": 0]]
        }
        let value: [String: Any] = ["month": month, "timeZone": zone, "days": days, "allTime": ["durationSeconds": 12240, "readingDays": 6], "books": []]
        let iosDays = days.map { row -> [String: Any] in
            var row = row; row["durationSeconds"] = 0; row["intervals"] = []; row["books"] = []; row["notes"] = 0; return row
        }
        var platforms = ["web": value, "ios": ["month": month, "timeZone": zone, "days": iosDays]]
        // Both Web and Mac sessions cover the same intervals in this fixture.
        if includesMac { platforms["macos"] = value }
        return value.merging(["platforms": platforms, "platformCoverage": ["complete": true]]) { _, new in new }
    }
    private static func record(_ bookID: String) -> [String: Any] {
        if let data = try? Data(contentsOf: stateURL(bookID)), let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return value }
        let position: [String: Any] = bookID == "get317-translated" && arguments.contains("--reader-position-conflict") ? [
            "chapterId": "c2", "passageId": "c2-p4", "contentVersion": "get317-v1", "mode": "en", "variant": "literal",
            "offset": 0, "revision": 2, "observedAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3600))
        ] : [:]
        return ["bookId": bookID, "contentVersion": "get317-v1", "comments": [], "questions": [], "position": position]
    }
    private static func persist(_ record: [String: Any], bookID: String) {
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) { try? data.write(to: stateURL(bookID), options: .atomic) }
    }
    private static func bodyObject(_ request: URLRequest) -> [String: Any] {
        var bytes = request.httpBody ?? Data()
        if bytes.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                bytes.append(contentsOf: buffer.prefix(count))
            }
        }
        return (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] ?? [:]
    }
}
#endif

#if DEBUG
private struct GET328RuntimeTraitsSample: Encodable, Sendable {
    let sequence: Int
    let sampledAt: String
    let trigger: String
    let applicationCategory: String
    let applicationIsAccessibilityCategory: Bool
    let windowCategory: String?
    let windowIsAccessibilityCategory: Bool?
    let windowIsKey: Bool
    let sceneActivationState: String
    let status: String
    let issues: [String]

    private enum CodingKeys: String, CodingKey {
        case sequence, sampledAt, trigger, applicationCategory, applicationIsAccessibilityCategory
        case windowCategory, windowIsAccessibilityCategory, windowIsKey, sceneActivationState, status, issues
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sequence, forKey: .sequence)
        try values.encode(sampledAt, forKey: .sampledAt)
        try values.encode(trigger, forKey: .trigger)
        try values.encode(applicationCategory, forKey: .applicationCategory)
        try values.encode(applicationIsAccessibilityCategory, forKey: .applicationIsAccessibilityCategory)
        if let windowCategory { try values.encode(windowCategory, forKey: .windowCategory) }
        else { try values.encodeNil(forKey: .windowCategory) }
        if let windowIsAccessibilityCategory { try values.encode(windowIsAccessibilityCategory, forKey: .windowIsAccessibilityCategory) }
        else { try values.encodeNil(forKey: .windowIsAccessibilityCategory) }
        try values.encode(windowIsKey, forKey: .windowIsKey)
        try values.encode(sceneActivationState, forKey: .sceneActivationState)
        try values.encode(status, forKey: .status)
        try values.encode(issues, forKey: .issues)
    }
}

private struct GET328RuntimeTraitsReceipt: Encodable, Sendable {
    let schemaVersion = 1
    let bundleIdentifier: String
    let processIdentifier: Int32
    let launchIdentifier: String
    let samples: [GET328RuntimeTraitsSample]
}

/// Observes this exact synthetic App only; it never changes traits or layout.
@MainActor
private final class GET328RuntimeTraitsRecorder {
    private static var active: GET328RuntimeTraitsRecorder?
    private let bundleIdentifier: String
    private let processIdentifier = ProcessInfo.processInfo.processIdentifier
    private let launchIdentifier = UUID().uuidString
    private let destination: URL
    private let writer = DispatchQueue(label: "org.leafhour.get328.runtime-traits", qos: .utility)
    private var observers: [NSObjectProtocol] = []
    private var sequence = 0
    private var samples: [GET328RuntimeTraitsSample] = []

    static func start(in root: URL) {
        let arguments = ProcessInfo.processInfo.arguments
        guard Bundle.main.bundleIdentifier == "org.leafhour.get328.acceptance20261107",
              arguments.contains("--get328-current-acceptance"), arguments.contains("--get317-acceptance"),
              !arguments.contains("--get385-live"), root.lastPathComponent == "GET328CurrentAcceptance" else { return }
        if let active {
            // A model can be recreated in the same process; retain this launch's
            // identity and observer set, including after its fixture-root reset.
            active.sampleAndSettle(trigger: "startup")
            return
        }
        let recorder = GET328RuntimeTraitsRecorder(root: root)
        active = recorder
        recorder.observe(UIWindow.didBecomeKeyNotification, trigger: "window-became-key")
        recorder.observe(UIApplication.didBecomeActiveNotification, trigger: "application-active")
        recorder.observe(UIContentSizeCategory.didChangeNotification, trigger: "content-size-category-changed")
        recorder.sampleAndSettle(trigger: "startup")
    }

    private init(root: URL) {
        bundleIdentifier = Bundle.main.bundleIdentifier ?? ""
        destination = root.appendingPathComponent("Diagnostics", isDirectory: true)
            .appendingPathComponent("app-runtime-traits.json")
    }

    private func observe(_ name: Notification.Name, trigger: String) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleAndSettle(trigger: trigger) }
        })
    }

    private func sampleAndSettle(trigger: String) {
        sample(trigger: trigger)
        // Observe again after UIKit has had a chance to update window traits.
        // Every sample reads the live values; no notification payload is used.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.sample(trigger: trigger + "-settled") } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in MainActor.assumeIsolated { self?.sample(trigger: trigger + "-settled") } }
    }

    private func sample(trigger: String) {
        let application = UIApplication.shared
        let applicationCategory = application.preferredContentSizeCategory
        let connected = application.connectedScenes.compactMap { $0 as? UIWindowScene }
        let foreground = connected.filter {
            $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
        }
        let activeScenes = foreground.filter { $0.activationState == .foregroundActive }
        let scenes = activeScenes.isEmpty ? foreground : activeScenes
        let keyWindows = scenes.flatMap(\.windows).filter(\.isKeyWindow)
        let window = keyWindows.count == 1 ? keyWindows.first : nil
        let scene = window?.windowScene ?? (scenes.count == 1 ? scenes.first : nil)
            ?? (connected.count == 1 ? connected.first : nil)
        let windowCategory = window?.traitCollection.preferredContentSizeCategory
        var issues: [String] = []
        if applicationCategory == .unspecified { issues.append("application-category-unspecified") }
        if application.applicationState != .active { issues.append("application-not-active") }
        if scenes.isEmpty { issues.append("foreground-scene-unavailable") }
        if scene?.activationState != .foregroundActive { issues.append("foreground-scene-not-active") }
        if keyWindows.isEmpty { issues.append("foreground-key-window-unavailable") }
        if keyWindows.count > 1 { issues.append("foreground-key-window-ambiguous") }
        if let windowCategory {
            if windowCategory == .unspecified { issues.append("window-category-unspecified") }
            if windowCategory != applicationCategory { issues.append("application-window-category-mismatch") }
        }
        let windowIsKey = window?.isKeyWindow ?? false
        if window != nil && !windowIsKey { issues.append("foreground-window-not-key") }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        sequence += 1
        samples.append(GET328RuntimeTraitsSample(sequence: sequence, sampledAt: formatter.string(from: Date()), trigger: trigger,
            applicationCategory: applicationCategory.rawValue, applicationIsAccessibilityCategory: applicationCategory.isAccessibilityCategory,
            windowCategory: windowCategory?.rawValue, windowIsAccessibilityCategory: windowCategory?.isAccessibilityCategory,
            windowIsKey: windowIsKey, sceneActivationState: Self.activationName(scene?.activationState),
            status: issues.isEmpty ? "observed" : "unavailable", issues: issues))
        if samples.count > 64 { samples.removeFirst(samples.count - 64) }
        let receipt = GET328RuntimeTraitsReceipt(bundleIdentifier: bundleIdentifier, processIdentifier: processIdentifier,
                                                launchIdentifier: launchIdentifier, samples: samples)
        let destination = self.destination
        writer.async {
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(receipt).write(to: destination, options: .atomic)
            } catch {
                // Never write a fallback elsewhere or present an old sample as
                // a successful write. Host validation must reject stale files.
                NSLog("GET328 app runtime traits receipt write failed: %@", error.localizedDescription)
            }
        }
    }

    private static func activationName(_ value: UIScene.ActivationState?) -> String {
        guard let value else { return "unavailable" }
        switch value {
        case .foregroundActive: return "foregroundActive"
        case .foregroundInactive: return "foregroundInactive"
        case .background: return "background"
        case .unattached: return "unattached"
        @unknown default: return "unknown"
        }
    }
}
#endif

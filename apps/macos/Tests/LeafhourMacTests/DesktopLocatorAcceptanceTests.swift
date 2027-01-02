import XCTest
@testable import LeafhourCore
@testable import LeafhourMac

@MainActor
final class DesktopLocatorAcceptanceTests: XCTestCase {
    private struct CorpusBook: Decodable {
        struct PassageRow: Decodable { let id: String; let chapterId: String; let original: String; let literal: String; let interpretive: String }
        let bookId: String; let contentVersion: String; let chapterId: String; let passages: [PassageRow]
    }
    private struct LocatorContext: Decodable { let before: String; let after: String }
    private struct Sample: Decodable {
        let id: String; let passageId: String; let layer: String; let targetLanguage: String?
        let quote: String; let occurrence: Int; let expectedOffset: Int; let expectedFingerprint: String; let expectedContext: LocatorContext
    }
    private struct Changed: Decodable {
        let id: String; let kind: String; let expectedIssue: String; let expectedFallback: String
        let expectedFallbackOffset: Int; let passageId: String; let layer: String; let targetLanguage: String?
        let quote: String; let expectedOffset: Int; let expectedText: String; let payload: CloudJSON; let expectedCandidates: [Int]?
    }
    private struct DirectedRun: Decodable { let run: Int; let scenario: String; let sampleId: String }
    private struct Corpus: Decodable {
        let book: CorpusBook; let sameEdition: [Sample]; let changed: [Changed]; let directed: [String: [DirectedRun]]
    }
    private struct OriginEntry: Decodable {
        let run: Int; let scenario: String; let sampleId: String; let expectedText: String; let expectedOffset: Int
        let layer: String; let targetLanguage: String?; let syncVersion: String; let payload: CloudJSON
    }
    private let identityOwner = "00000000-0000-4000-8000-000000000001"

    private func fixtureDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/locator-handoff", isDirectory: true)
    }
    private func outputDirectory() throws -> URL {
        let directory: URL
        if let value = ProcessInfo.processInfo.environment["LEAFHOUR_LOCATOR_HANDOFF_DIR"], !value.isEmpty {
            directory = URL(fileURLWithPath: value, isDirectory: true)
        } else {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("leafhour-locator-handoff-mac", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    private func write(_ value: CloudJSON, to name: String) throws {
        try JSONEncoder().encode(value).write(to: try outputDirectory().appendingPathComponent(name), options: .atomic)
    }
    private func loadCorpus() throws -> Corpus {
        try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: fixtureDirectory().appendingPathComponent("corpus.json")))
    }
    private func loadOrigin(_ name: String, allowMissing: Bool) throws -> [String: [OriginEntry]]? {
        for url in [try outputDirectory().appendingPathComponent(name), fixtureDirectory().appendingPathComponent(name)] where FileManager.default.fileExists(atPath: url.path) {
            return try JSONDecoder().decode([String: [OriginEntry]].self, from: Data(contentsOf: url))
        }
        if allowMissing { return nil }
        XCTFail("Missing exchange fixture " + name)
        return nil
    }
    private func passage(_ row: CorpusBook.PassageRow) -> Passage { Passage(id: row.id, text: row.original) }
    private func translation(_ row: CorpusBook.PassageRow) -> ReadingTranslation {
        ReadingTranslation(original: row.original, literal: row.literal, interpretive: row.interpretive,
                           literalStatus: "ready", interpretiveStatus: "ready", targetLanguage: .zh)
    }
    private func row(_ corpus: Corpus, _ id: String) throws -> CorpusBook.PassageRow {
        try XCTUnwrap(corpus.book.passages.first { $0.id == id })
    }
    private func layerText(_ corpus: Corpus, _ row: CorpusBook.PassageRow, _ layer: String, _ target: String?) -> String? {
        let lang = layer == "original" ? nil : (target ?? "zh")
        return ReadingLocator.layerText(for: passage(row), layer: layer, targetLanguage: lang,
                                        translation: translation(row), currentTargetLanguage: lang)
    }
    private func localBook(_ corpus: Corpus) -> LocalBook {
        let chapter = BookChapter(id: corpus.book.chapterId, title: "One", sourcePath: corpus.book.chapterId,
                                  passages: corpus.book.passages.map { Passage(id: $0.id, text: $0.original) })
        let identity = CloudBookIdentity(ownerID: identityOwner, bookID: corpus.book.bookId,
                                         contentVersion: corpus.book.contentVersion, sourceFormat: "txt")
        return LocalBook(id: corpus.book.bookId, title: "Locator Handoff", author: "Fixture", kind: .txt,
                         sourceVersion: corpus.book.contentVersion, originalFilename: "handoff.txt",
                         importedAt: Date(timeIntervalSince1970: 0), chapters: [chapter], cloud: identity)
    }
    private func session(_ corpus: Corpus) throws -> (ReaderSession, LocalBook, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LeafhourMacLocator-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = try OfflineLibrary(root: root.appendingPathComponent("Library"), scope: .device)
        let book = localBook(corpus)
        var state = ReaderState()
        state.translationSettings = BookTranslationSettings(sourceLanguage: .en, targetLanguage: .zh)
        let first = book.chapters[0].passages[0]
        state.anchor = ReadingAnchor(chapterID: corpus.book.chapterId, passageID: first.id)
        let reader = ReaderSession(book: book, state: state, original: root.appendingPathComponent("handoff.txt"),
                                   directory: root, library: library)
        var rows: [String: ReadingTranslation] = [:]
        for p in corpus.book.passages { rows[p.id] = translation(p) }
        reader.updateTranslations(rows)
        return (reader, book, root)
    }
    private func preferences(_ layer: String) -> ReaderPreferences {
        var prefs = ReaderPreferences()
        if layer == "original" { prefs.viewMode = .source }
        else { prefs.viewMode = .translation; prefs.translationVariant = layer == "literal" ? .literal : .interpretive }
        return prefs
    }
    private func macPayload(anchor: ReadingAnchor, corpus: Corpus, row: CorpusBook.PassageRow, layer: String) -> CloudJSON {
        let identity = CloudBookIdentity(ownerID: identityOwner, bookID: corpus.book.bookId,
                                         contentVersion: corpus.book.contentVersion, sourceFormat: "txt")
        let fields = CloudBookSync.positionFields(anchor: anchor, identity: identity, preferences: preferences(layer),
                                                  count: row.original.unicodeScalars.count, observedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                  supportsSourceOffset: true)
        return .object(fields)
    }
    private func resolveMac(_ payload: CloudJSON, corpus: Corpus, book: LocalBook) throws -> (offset: Int, text: String, anchor: ReadingAnchor, message: String?) {
        let anchor = try XCTUnwrap(CloudBookSync.anchor(payload, book: book))
        let passageRow = try row(corpus, anchor.passageID)
        let text = try XCTUnwrap(layerText(corpus, passageRow, anchor.layer ?? "original", anchor.targetLanguage))
        if anchor.layer == "original" {
            let issue = ReadingLocator.inspect(anchor, passage: passage(passageRow), translation: nil, currentTargetLanguage: nil).issue
            XCTAssertNil(issue)
            let utf16 = try XCTUnwrap(ReadingLocator.utf16Offset(forScalarOffset: anchor.characterOffset, in: text))
            return (utf16, text, anchor, nil)
        }
        var message: String? = nil
        let variant = try XCTUnwrap(ReaderTranslationVariant(rawValue: anchor.layer ?? ""))
        let offset = DesktopReadingLocator.resolvedTranslationOffset(anchor: anchor, passage: passage(passageRow),
            translation: translation(passageRow), variant: variant, targetLanguage: .zh, onIssue: { message = $0 })
        return (offset ?? 0, text, anchor, message)
    }
    private func locateOccurrence(_ text: String, _ quote: String, _ occurrence: Int) -> Int? {
        let source = text as NSString
        var search = NSRange(location: 0, length: source.length), found = NSRange(location: NSNotFound, length: 0)
        for _ in 0..<max(1, occurrence) {
            found = source.range(of: quote, options: .literal, range: search)
            if found.location == NSNotFound { return nil }
            let next = found.location + 1
            if next > source.length { break }
            search = NSRange(location: next, length: source.length - next)
        }
        return found.location == NSNotFound ? nil : found.location
    }

    func testSameEditionLocatorSamplesResolveOnMacReceiver() throws {
        let corpus = try loadCorpus()
        let (reader, book, root) = try session(corpus)
        defer { try? FileManager.default.removeItem(at: root) }
        var hits = 0
        var records: [CloudJSON] = []
        for sample in corpus.sameEdition {
            let passageRow = try row(corpus, sample.passageId)
            let text = try XCTUnwrap(layerText(corpus, passageRow, sample.layer, sample.targetLanguage), sample.id)
            XCTAssertEqual(try XCTUnwrap(locateOccurrence(text, sample.quote, sample.occurrence)), sample.expectedOffset, sample.id)
            let target = sample.layer == "original" ? nil : ReadingLanguage.zh
            let anchor = try XCTUnwrap(DesktopReadingLocator.anchor(passage: passage(passageRow), session: reader, layer: sample.layer,
                                                                    targetLanguage: target, utf16Offset: sample.expectedOffset), sample.id)
            XCTAssertEqual(anchor.layer, sample.layer, sample.id)
            XCTAssertEqual(anchor.layerOffset, sample.expectedOffset, sample.id)
            XCTAssertEqual(anchor.layerFingerprint, sample.expectedFingerprint, sample.id)
            let payload = macPayload(anchor: anchor, corpus: corpus, row: passageRow, layer: sample.layer)
            let resolved = try resolveMac(payload, corpus: corpus, book: book)
            XCTAssertNil(resolved.message, sample.id)
            XCTAssertEqual(resolved.offset, sample.expectedOffset, sample.id)
            let actualText = (resolved.text as NSString).substring(with: NSRange(location: resolved.offset, length: sample.quote.utf16.count))
            XCTAssertEqual(actualText, sample.quote, sample.id)
            if actualText == sample.quote { hits += 1 }
            records.append(.object(["id": .string(sample.id), "layer": .string(sample.layer), "expectedText": .string(sample.quote),
                                    "actualText": .string(actualText), "actualOffset": .number(Double(resolved.offset)),
                                    "syncVersion": .string(corpus.book.contentVersion), "recoveryPath": .string("direct")]))
        }
        XCTAssertGreaterThanOrEqual(hits, 89)
        XCTAssertEqual(hits, 90)
        try write(.object(["platform": .string("mac"), "total": .number(Double(corpus.sameEdition.count)),
                           "hits": .number(Double(hits)), "records": .array(records)]), to: "mac-same-edition.json")
    }

    func testChangedAndAmbiguousSamplesPromptAndFallbackOnMacReceiver() throws {
        let corpus = try loadCorpus()
        let book = localBook(corpus)
        let identity = try XCTUnwrap(book.cloud)
        var prompted = 0, fallbacks = 0
        var records: [CloudJSON] = []
        for entry in corpus.changed {
            let passageRow = try row(corpus, entry.passageId)
            let text = try XCTUnwrap(layerText(corpus, passageRow, entry.layer, entry.targetLanguage), entry.id)
            var message: String? = nil, fallbackOffset = 0, recovery = "paragraph"
            var actualText = (text as NSString).substring(to: min(text.utf16.count, 48))
            if entry.kind == "version_changed" {
                XCTAssertNil(CloudBookSync.anchor(entry.payload, book: book), entry.id)
                var fields = entry.payload.object
                fields["revision"] = .number(1)
                let issue = CloudBookSync.remotePositionIssue(.object(fields), book: book, identity: identity, remoteAnchor: nil, awaitingRemoteChapter: false)
                XCTAssertEqual(issue, "version_changed", entry.id)
                message = CloudBookSync.positionIssueMessage(issue)
            } else {
                let anchor = try XCTUnwrap(CloudBookSync.anchor(entry.payload, book: book), entry.id)
                let variant = try XCTUnwrap(ReaderTranslationVariant(rawValue: entry.layer), entry.id)
                let inspection = ReadingLocator.inspect(anchor, passage: passage(passageRow), translation: translation(passageRow), currentTargetLanguage: entry.targetLanguage ?? "zh")
                if entry.expectedIssue == "ambiguous_context" { XCTAssertEqual(inspection.issue, .ambiguousContext, entry.id) }
                else { XCTAssertEqual(inspection.issue, .translationChanged, entry.id) }
                let offset = DesktopReadingLocator.resolvedTranslationOffset(anchor: anchor, passage: passage(passageRow), translation: translation(passageRow), variant: variant, targetLanguage: .zh, onIssue: { message = $0 })
                XCTAssertNotNil(message, entry.id)
                if entry.expectedFallback == "candidate" {
                    XCTAssertEqual(offset, entry.expectedFallbackOffset, entry.id)
                    fallbackOffset = offset ?? 0
                    recovery = "context-candidate"
                    actualText = (text as NSString).substring(with: NSRange(location: fallbackOffset, length: min(entry.quote.utf16.count, max(0, text.utf16.count - fallbackOffset))))
                    XCTAssertEqual(actualText, entry.quote, entry.id)
                } else {
                    XCTAssertNil(offset, entry.id)
                }
            }
            XCTAssertNotNil(message, entry.id)
            prompted += 1; fallbacks += 1
            records.append(.object(["id": .string(entry.id), "expectedIssue": .string(entry.expectedIssue),
                                    "expectedFallback": .string(entry.expectedFallback), "expectedText": .string(entry.expectedText),
                                    "actualText": .string(actualText), "actualOffset": .number(Double(fallbackOffset)),
                                    "syncVersion": .string(corpus.book.contentVersion), "recoveryPath": .string(recovery),
                                    "prompt": .string(message ?? "")]))
        }
        XCTAssertEqual(prompted, 30); XCTAssertEqual(fallbacks, 30)
        try write(.object(["platform": .string("mac"), "total": .number(Double(corpus.changed.count)),
                           "prompted": .number(Double(prompted)), "fallbacks": .number(Double(fallbacks)),
                           "records": .array(records)]), to: "mac-changed.json")
    }

    func testMacReceivesWebOriginDirectedHandoffs() throws {
        let corpus = try loadCorpus()
        let book = localBook(corpus)
        let origin = try XCTUnwrap(try loadOrigin("web-origin.json", allowMissing: true))
        let entries = try XCTUnwrap(origin["web->mac"])
        XCTAssertEqual(entries.count, 15)
        var records: [CloudJSON] = []
        for entry in entries {
            let resolved = try resolveMac(entry.payload, corpus: corpus, book: book)
            XCTAssertNil(resolved.message, entry.sampleId)
            XCTAssertEqual(resolved.offset, entry.expectedOffset, entry.sampleId)
            let actualText = (resolved.text as NSString).substring(with: NSRange(location: resolved.offset, length: entry.expectedText.utf16.count))
            XCTAssertEqual(actualText, entry.expectedText, entry.sampleId)
            records.append(.object(["run": .number(Double(entry.run)), "scenario": .string(entry.scenario), "sampleId": .string(entry.sampleId),
                                    "expectedText": .string(entry.expectedText), "actualText": .string(actualText),
                                    "actualOffset": .number(Double(resolved.offset)), "syncVersion": .string(entry.syncVersion),
                                    "recoveryPath": .string("direct")]))
        }
        try write(.object(["combo": .string("web->mac"), "total": .number(Double(entries.count)),
                           "passed": .number(Double(entries.count)), "records": .array(records)]), to: "web-to-mac.json")
    }

    func testMacReceivesIOSOriginDirectedHandoffs() throws {
        let corpus = try loadCorpus()
        let book = localBook(corpus)
        guard let origin = try loadOrigin("ios-origin.json", allowMissing: true), let entries = origin["ios->mac"] else {
            throw XCTSkip("ios-origin.json is created by the Core acceptance run")
        }
        XCTAssertEqual(entries.count, 15)
        var records: [CloudJSON] = []
        for entry in entries {
            let resolved = try resolveMac(entry.payload, corpus: corpus, book: book)
            XCTAssertNil(resolved.message, entry.sampleId)
            XCTAssertEqual(resolved.offset, entry.expectedOffset, entry.sampleId)
            let actualText = (resolved.text as NSString).substring(with: NSRange(location: resolved.offset, length: entry.expectedText.utf16.count))
            XCTAssertEqual(actualText, entry.expectedText, entry.sampleId)
            records.append(.object(["run": .number(Double(entry.run)), "scenario": .string(entry.scenario), "sampleId": .string(entry.sampleId),
                                    "expectedText": .string(entry.expectedText), "actualText": .string(actualText),
                                    "actualOffset": .number(Double(resolved.offset)), "syncVersion": .string(entry.syncVersion),
                                    "recoveryPath": .string("direct")]))
        }
        try write(.object(["combo": .string("ios->mac"), "total": .number(Double(entries.count)),
                           "passed": .number(Double(entries.count)), "records": .array(records)]), to: "ios-to-mac.json")
    }

    func testMacSenderProducesDirectedHandoffPayloads() throws {
        let corpus = try loadCorpus()
        let (reader, _, root) = try session(corpus)
        defer { try? FileManager.default.removeItem(at: root) }
        var roots: [String: [CloudJSON]] = [:]
        for combo in ["mac->web", "mac->ios"] {
            let runs = try XCTUnwrap(corpus.directed[combo]).filter { $0.scenario != "offline-conflict" }
            XCTAssertEqual(runs.count, 15)
            var entries: [CloudJSON] = []
            for run in runs {
                let sample = try XCTUnwrap(corpus.sameEdition.first { $0.id == run.sampleId })
                let passageRow = try row(corpus, sample.passageId)
                let text = try XCTUnwrap(layerText(corpus, passageRow, sample.layer, sample.targetLanguage), sample.id)
                let offset = try XCTUnwrap(locateOccurrence(text, sample.quote, sample.occurrence), sample.id)
                let target = sample.layer == "original" ? nil : ReadingLanguage.zh
                let anchor = try XCTUnwrap(DesktopReadingLocator.anchor(passage: passage(passageRow), session: reader, layer: sample.layer,
                                                                        targetLanguage: target, utf16Offset: offset), sample.id)
                XCTAssertEqual(anchor.layerOffset, offset, sample.id)
                XCTAssertEqual(anchor.layerFingerprint, sample.expectedFingerprint, sample.id)
                let payload = macPayload(anchor: anchor, corpus: corpus, row: passageRow, layer: sample.layer)
                XCTAssertEqual(payload["locatorVersion"].number, 2, sample.id)
                XCTAssertEqual(payload["layer"].string, sample.layer, sample.id)
                XCTAssertEqual(payload["layerOffset"].number, Double(offset), sample.id)
                if sample.layer != "original" { XCTAssertNil(payload["sourceCharacterOffset"].number, sample.id) }
                entries.append(.object(["run": .number(Double(run.run)), "scenario": .string(run.scenario), "sampleId": .string(sample.id),
                                        "expectedText": .string(sample.quote), "expectedOffset": .number(Double(offset)),
                                        "layer": .string(sample.layer), "targetLanguage": sample.targetLanguage.map { .string($0) } ?? .null,
                                        "syncVersion": .string(corpus.book.contentVersion), "payload": payload]))
            }
            roots[combo] = entries
        }
        try write(.object(["mac->web": .array(roots["mac->web"] ?? []), "mac->ios": .array(roots["mac->ios"] ?? [])]), to: "mac-origin.json")
    }
}

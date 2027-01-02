import XCTest
@testable import LeafhourCore

final class LocatorHandoffAcceptanceTests: XCTestCase {
    private struct CorpusBook: Decodable {
        struct PassageRow: Decodable { let id: String; let chapterId: String; let original: String; let literal: String; let interpretive: String }
        let bookId: String; let contentVersion: String; let chapterId: String; let passages: [PassageRow]
    }
    private struct LocatorContext: Decodable, Equatable { let before: String; let after: String }
    private struct Sample: Decodable {
        let id: String; let passageId: String; let layer: String; let targetLanguage: String?
        let quote: String; let occurrence: Int; let profile: String
        let expectedOffset: Int; let expectedFingerprint: String; let expectedContext: LocatorContext
    }
    private struct Changed: Decodable {
        let id: String; let kind: String; let expectedIssue: String; let expectedFallback: String
        let expectedFallbackOffset: Int; let passageId: String; let layer: String; let targetLanguage: String?
        let quote: String; let expectedOffset: Int; let expectedText: String; let expectedFingerprint: String
        let expectedContext: LocatorContext; let payload: CloudJSON; let currentVersion: String; let expectedCandidates: [Int]?
    }
    private struct DirectedRun: Decodable {
        let run: Int; let scenario: String; let sampleId: String; let newerSampleId: String?
        let expectedOutcome: String?; let recoveryPath: String?
    }
    private struct Corpus: Decodable {
        let version: Int; let book: CorpusBook; let sameEdition: [Sample]; let changed: [Changed]; let directed: [String: [DirectedRun]]
    }
    private struct OriginEntry: Decodable {
        let run: Int; let scenario: String; let sampleId: String; let expectedText: String; let expectedOffset: Int
        let layer: String; let targetLanguage: String?; let syncVersion: String; let payload: CloudJSON
    }

    private let identityOwner = "00000000-0000-4000-8000-000000000001"

    private func fixtureDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/locator-handoff", isDirectory: true)
    }
    private func outputDirectory() throws -> URL {
        let directory: URL
        if let value = ProcessInfo.processInfo.environment["LEAFHOUR_LOCATOR_HANDOFF_DIR"], !value.isEmpty {
            directory = URL(fileURLWithPath: value, isDirectory: true)
        } else {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("leafhour-locator-handoff-ios", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    private func loadCorpus(_ file: StaticString = #filePath, line: UInt = #line) throws -> Corpus {
        let url = fixtureDirectory().appendingPathComponent("corpus.json")
        return try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
    }
    private func loadOrigin(_ name: String, allowMissing: Bool, file: StaticString = #filePath, line: UInt = #line) throws -> [String: [OriginEntry]]? {
        let candidates = [try outputDirectory().appendingPathComponent(name), fixtureDirectory().appendingPathComponent(name)]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            return try JSONDecoder().decode([String: [OriginEntry]].self, from: Data(contentsOf: url))
        }
        if allowMissing { return nil }
        XCTFail("Missing exchange fixture " + name, file: file, line: line)
        return nil
    }
    private func write(_ value: CloudJSON, to name: String) throws {
        let data = try JSONEncoder().encode(value)
        try data.write(to: try outputDirectory().appendingPathComponent(name), options: .atomic)
    }

    private func passage(_ row: CorpusBook.PassageRow) -> Passage { Passage(id: row.id, text: row.original) }
    private func translation(_ row: CorpusBook.PassageRow) -> ReadingTranslation {
        ReadingTranslation(original: row.original, literal: row.literal, interpretive: row.interpretive,
                           literalStatus: "ready", interpretiveStatus: "ready", targetLanguage: .zh)
    }
    private func passageRow(_ corpus: Corpus, _ id: String) throws -> CorpusBook.PassageRow {
        try XCTUnwrap(corpus.book.passages.first { $0.id == id }, "missing passage " + id)
    }
    private func layerText(_ corpus: Corpus, _ row: CorpusBook.PassageRow, _ layer: String, _ targetLanguage: String?) -> String? {
        let lang = layer == "original" ? nil : (targetLanguage ?? "zh")
        return ReadingLocator.layerText(for: passage(row), layer: layer, targetLanguage: lang,
                                        translation: translation(row), currentTargetLanguage: lang)
    }
    private func book(_ corpus: Corpus) -> LocalBook {
        let chapter = BookChapter(id: corpus.book.chapterId, title: "One", sourcePath: corpus.book.chapterId,
                                  passages: corpus.book.passages.map { Passage(id: $0.id, text: $0.original) })
        let identity = CloudBookIdentity(ownerID: identityOwner, bookID: corpus.book.bookId,
                                         contentVersion: corpus.book.contentVersion, sourceFormat: "txt")
        return LocalBook(id: corpus.book.bookId, title: "Locator Handoff", author: "Fixture", kind: .txt,
                         sourceVersion: corpus.book.contentVersion, originalFilename: "handoff.txt",
                         importedAt: Date(timeIntervalSince1970: 0), chapters: [chapter], cloud: identity)
    }
    private func locateOccurrence(_ text: String, _ quote: String, _ occurrence: Int) -> Int? {
        let source = text as NSString
        var search = NSRange(location: 0, length: source.length)
        var found = NSRange(location: NSNotFound, length: 0)
        for _ in 0..<max(1, occurrence) {
            guard search.length > 0 || found.location != NSNotFound else { return nil }
            found = source.range(of: quote, options: .literal, range: search)
            if found.location == NSNotFound { return nil }
            let next = found.location + 1
            guard next <= source.length else { break }
            search = NSRange(location: next, length: source.length - next)
        }
        return found.location == NSNotFound ? nil : found.location
    }
    private func preferences(for layer: String) -> ReaderPreferences {
        var prefs = ReaderPreferences()
        if layer == "original" { prefs.viewMode = .source }
        else {
            prefs.viewMode = .translation
            prefs.translationVariant = layer == "literal" ? .literal : .interpretive
        }
        return prefs
    }
    private func cloudPayload(sample: Sample, text: String, corpus: Corpus) -> CloudJSON {
        let anchor = ReadingLocator.locatorAnchor(anchor: ReadingAnchor(chapterID: corpus.book.chapterId, passageID: sample.passageId),
                                                  layer: sample.layer, targetLanguage: sample.targetLanguage, text: text, utf16Offset: sample.expectedOffset)
        let identity = CloudBookIdentity(ownerID: identityOwner, bookID: corpus.book.bookId,
                                         contentVersion: corpus.book.contentVersion, sourceFormat: "txt")
        let row = corpus.book.passages.first { $0.id == sample.passageId }!
        let fields = CloudBookSync.positionFields(anchor: anchor, identity: identity, preferences: preferences(for: sample.layer),
                                                  count: row.original.unicodeScalars.count, observedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                  supportsSourceOffset: true)
        return .object(fields)
    }
    private func resolveIOS(payload: CloudJSON, corpus: Corpus, localBook: LocalBook) throws -> (offset: Int, text: String, anchor: ReadingAnchor, message: String?) {
        let anchor = try XCTUnwrap(CloudBookSync.anchor(payload, book: localBook), "CloudBookSync rejected locator")
        let row = try passageRow(corpus, anchor.passageID)
        let text = try XCTUnwrap(layerText(corpus, row, anchor.layer ?? "original", anchor.targetLanguage), "missing layer text")
        if anchor.layer == "original" {
            let issue = ReadingLocator.inspect(anchor, passage: passage(row), translation: nil, currentTargetLanguage: nil).issue
            XCTAssertNil(issue)
            let utf16 = try XCTUnwrap(ReadingLocator.utf16Offset(forScalarOffset: anchor.characterOffset, in: text))
            return (utf16, text, anchor, nil)
        }
        let variant = try XCTUnwrap(ReaderTranslationVariant(rawValue: anchor.layer ?? ""))
        let result = ReadingLocator.resolveTranslationOffset(anchor: anchor, passage: passage(row), translation: translation(row),
                                                             currentVariant: variant, currentTargetLanguage: anchor.targetLanguage ?? "zh")
        return (result.offset ?? 0, text, anchor, result.message)
    }

    func testSameEditionLocatorSamplesResolveOnIOSReceiver() throws {
        let corpus = try loadCorpus()
        let localBook = book(corpus)
        var hits = 0
        var records: [CloudJSON] = []
        for sample in corpus.sameEdition {
            let row = try passageRow(corpus, sample.passageId)
            let text = try XCTUnwrap(layerText(corpus, row, sample.layer, sample.targetLanguage), sample.id)
            let located = try XCTUnwrap(locateOccurrence(text, sample.quote, sample.occurrence), sample.id)
            XCTAssertEqual(located, sample.expectedOffset, sample.id)
            XCTAssertEqual(ReadingLocator.fingerprint(text), sample.expectedFingerprint, sample.id)
            let payload = cloudPayload(sample: sample, text: text, corpus: corpus)
            let resolved = try resolveIOS(payload: payload, corpus: corpus, localBook: localBook)
            XCTAssertNil(resolved.message, sample.id)
            XCTAssertEqual(resolved.offset, sample.expectedOffset, sample.id)
            XCTAssertEqual(resolved.anchor.layer, sample.layer, sample.id)
            XCTAssertEqual(resolved.anchor.layerOffset, sample.expectedOffset, sample.id)
            let actualText = (resolved.text as NSString).substring(with: NSRange(location: resolved.offset, length: sample.quote.utf16.count))
            XCTAssertEqual(actualText, sample.quote, sample.id)
            if sample.layer != "original" { XCTAssertNil(payload["sourceCharacterOffset"].number, sample.id) }
            if actualText == sample.quote { hits += 1 }
            records.append(.object(["id": .string(sample.id), "layer": .string(sample.layer),
                                    "expectedText": .string(sample.quote), "actualText": .string(actualText),
                                    "actualOffset": .number(Double(resolved.offset)), "syncVersion": .string(corpus.book.contentVersion),
                                    "recoveryPath": .string("direct")]))
        }
        XCTAssertGreaterThanOrEqual(hits, 89, "iOS receiver first-screen target sentence hits")
        XCTAssertEqual(hits, 90)
        try write(.object(["platform": .string("ios"), "total": .number(Double(corpus.sameEdition.count)),
                           "hits": .number(Double(hits)), "records": .array(records)]), to: "ios-same-edition.json")
    }

    func testChangedAndAmbiguousSamplesPromptAndFallbackOnIOSReceiver() throws {
        let corpus = try loadCorpus()
        let localBook = book(corpus)
        let identity = try XCTUnwrap(localBook.cloud)
        var prompted = 0, fallbacks = 0
        var records: [CloudJSON] = []
        for entry in corpus.changed {
            let row = try passageRow(corpus, entry.passageId)
            let text = try XCTUnwrap(layerText(corpus, row, entry.layer, entry.targetLanguage), entry.id)
            var message: String? = nil
            var fallbackOffset = 0
            var recovery = "paragraph"
            var actualText = (text as NSString).substring(to: min(text.utf16.count, 48))
            if entry.kind == "version_changed" {
                XCTAssertNil(CloudBookSync.anchor(entry.payload, book: localBook), entry.id)
                var remoteFields = entry.payload.object
                remoteFields["revision"] = .number(1)
                let issue = CloudBookSync.remotePositionIssue(.object(remoteFields), book: localBook, identity: identity,
                                                              remoteAnchor: nil, awaitingRemoteChapter: false)
                XCTAssertEqual(issue, "version_changed", entry.id)
                message = CloudBookSync.positionIssueMessage(issue)
                XCTAssertNotNil(message, entry.id)
            } else {
                let anchor = try XCTUnwrap(CloudBookSync.anchor(entry.payload, book: localBook), entry.id)
                let variant = try XCTUnwrap(ReaderTranslationVariant(rawValue: entry.layer), entry.id)
                let inspection = ReadingLocator.inspect(anchor, passage: passage(row), translation: translation(row),
                                                        currentTargetLanguage: entry.targetLanguage ?? "zh")
                switch entry.expectedIssue {
                case "translation_changed": XCTAssertEqual(inspection.issue, .translationChanged, entry.id)
                case "ambiguous_context":
                    XCTAssertEqual(inspection.issue, .ambiguousContext, entry.id)
                    XCTAssertGreaterThanOrEqual(inspection.candidates.count, 2, entry.id)
                default: XCTFail("unexpected issue " + entry.expectedIssue)
                }
                let resolution = ReadingLocator.resolveTranslationOffset(anchor: anchor, passage: passage(row),
                                                                         translation: translation(row), currentVariant: variant,
                                                                         currentTargetLanguage: entry.targetLanguage ?? "zh")
                message = resolution.message
                XCTAssertNotNil(message, entry.id + " must prompt before recovery")
                if entry.expectedFallback == "candidate" {
                    XCTAssertEqual(resolution.offset, entry.expectedFallbackOffset, entry.id)
                    XCTAssertTrue(resolution.recoveredFromContext, entry.id)
                    fallbackOffset = resolution.offset ?? 0
                    recovery = "context-candidate"
                    actualText = (text as NSString).substring(with: NSRange(location: fallbackOffset, length: min(entry.quote.utf16.count, max(0, text.utf16.count - fallbackOffset))))
                    XCTAssertEqual(actualText, entry.quote, entry.id)
                } else {
                    XCTAssertNil(resolution.offset, entry.id)
                    XCTAssertFalse(resolution.recoveredFromContext, entry.id)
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
        try write(.object(["platform": .string("ios"), "total": .number(Double(corpus.changed.count)),
                           "prompted": .number(Double(prompted)), "fallbacks": .number(Double(fallbacks)),
                           "records": .array(records)]), to: "ios-changed.json")
    }

    func testIOSReceivesWebOriginDirectedHandoffs() throws {
        let corpus = try loadCorpus()
        let localBook = book(corpus)
        let origin = try XCTUnwrap(try loadOrigin("web-origin.json", allowMissing: true))
        let entries = try XCTUnwrap(origin["web->ios"])
        XCTAssertEqual(entries.count, 15)
        var records: [CloudJSON] = []
        for entry in entries {
            let sample = try XCTUnwrap(corpus.sameEdition.first { $0.id == entry.sampleId })
            let resolved = try resolveIOS(payload: entry.payload, corpus: corpus, localBook: localBook)
            XCTAssertNil(resolved.message, entry.sampleId)
            XCTAssertEqual(resolved.offset, entry.expectedOffset, entry.sampleId)
            let actualText = (resolved.text as NSString).substring(with: NSRange(location: resolved.offset, length: entry.expectedText.utf16.count))
            XCTAssertEqual(actualText, entry.expectedText, entry.sampleId)
            XCTAssertEqual(resolved.anchor.layer, sample.layer, entry.sampleId)
            records.append(.object(["run": .number(Double(entry.run)), "scenario": .string(entry.scenario),
                                    "sampleId": .string(entry.sampleId), "expectedText": .string(entry.expectedText),
                                    "actualText": .string(actualText), "actualOffset": .number(Double(resolved.offset)),
                                    "syncVersion": .string(entry.syncVersion), "recoveryPath": .string("direct")]))
        }
        try write(.object(["combo": .string("web->ios"), "total": .number(Double(entries.count)),
                           "passed": .number(Double(entries.count)), "records": .array(records)]), to: "web-to-ios.json")
    }

    func testIOSSenderProducesDirectedHandoffPayloads() throws {
        let corpus = try loadCorpus()
        let identity = CloudBookIdentity(ownerID: identityOwner, bookID: corpus.book.bookId,
                                         contentVersion: corpus.book.contentVersion, sourceFormat: "txt")
        var roots: [String: [CloudJSON]] = [:]
        for combo in ["ios->web", "ios->mac"] {
            let runs = try XCTUnwrap(corpus.directed[combo]).filter { $0.scenario != "offline-conflict" }
            XCTAssertEqual(runs.count, 15)
            var entries: [CloudJSON] = []
            for run in runs {
                let sample = try XCTUnwrap(corpus.sameEdition.first { $0.id == run.sampleId })
                let row = try passageRow(corpus, sample.passageId)
                let text = try XCTUnwrap(layerText(corpus, row, sample.layer, sample.targetLanguage), sample.id)
                let offset = try XCTUnwrap(locateOccurrence(text, sample.quote, sample.occurrence), sample.id)
                XCTAssertEqual(offset, sample.expectedOffset, sample.id)
                let anchor = ReadingLocator.locatorAnchor(anchor: ReadingAnchor(chapterID: corpus.book.chapterId, passageID: sample.passageId),
                                                          layer: sample.layer, targetLanguage: sample.targetLanguage, text: text, utf16Offset: offset)
                let fields = CloudBookSync.positionFields(anchor: anchor, identity: identity, preferences: preferences(for: sample.layer),
                                                          count: row.original.unicodeScalars.count,
                                                          observedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(run.run)),
                                                          supportsSourceOffset: true)
                XCTAssertEqual(fields["locatorVersion"]?.number, 2, sample.id)
                XCTAssertEqual(fields["layer"]?.string, sample.layer, sample.id)
                XCTAssertEqual(fields["layerOffset"]?.number, Double(offset), sample.id)
                XCTAssertEqual(fields["layerFingerprint"]?.string, sample.expectedFingerprint, sample.id)
                let context = fields["context"] ?? .null
                XCTAssertEqual(context["before"].string, sample.expectedContext.before, sample.id)
                XCTAssertEqual(context["after"].string, sample.expectedContext.after, sample.id)
                XCTAssertEqual(fields["contentVersion"]?.string, corpus.book.contentVersion, sample.id)
                if sample.layer != "original" { XCTAssertNil(fields["sourceCharacterOffset"], sample.id) }
                else { XCTAssertNotNil(fields["sourceCharacterOffset"], sample.id) }
                entries.append(.object(["run": .number(Double(run.run)), "scenario": .string(run.scenario),
                                        "sampleId": .string(sample.id), "expectedText": .string(sample.quote),
                                        "expectedOffset": .number(Double(offset)), "layer": .string(sample.layer),
                                        "targetLanguage": sample.targetLanguage.map { .string($0) } ?? .null,
                                        "syncVersion": .string(corpus.book.contentVersion), "payload": .object(fields)]))
            }
            roots[combo] = entries
        }
        try write(.object(["ios->web": .array(roots["ios->web"] ?? []), "ios->mac": .array(roots["ios->mac"] ?? [])]), to: "ios-origin.json")
    }

    func testIOSReceivesMacOriginDirectedHandoffs() throws {
        let corpus = try loadCorpus()
        let localBook = book(corpus)
        guard let origin = try loadOrigin("mac-origin.json", allowMissing: true), let entries = origin["mac->ios"] else {
            throw XCTSkip("mac-origin.json is created by the Mac acceptance run")
        }
        XCTAssertEqual(entries.count, 15)
        var records: [CloudJSON] = []
        for entry in entries {
            let sample = try XCTUnwrap(corpus.sameEdition.first { $0.id == entry.sampleId })
            let resolved = try resolveIOS(payload: entry.payload, corpus: corpus, localBook: localBook)
            XCTAssertNil(resolved.message, entry.sampleId)
            XCTAssertEqual(resolved.offset, entry.expectedOffset, entry.sampleId)
            let actualText = (resolved.text as NSString).substring(with: NSRange(location: resolved.offset, length: entry.expectedText.utf16.count))
            XCTAssertEqual(actualText, entry.expectedText, entry.sampleId)
            XCTAssertEqual(resolved.anchor.layer, sample.layer, entry.sampleId)
            records.append(.object(["run": .number(Double(entry.run)), "scenario": .string(entry.scenario),
                                    "sampleId": .string(entry.sampleId), "expectedText": .string(entry.expectedText),
                                    "actualText": .string(actualText), "actualOffset": .number(Double(resolved.offset)),
                                    "syncVersion": .string(entry.syncVersion), "recoveryPath": .string("direct")]))
        }
        try write(.object(["combo": .string("mac->ios"), "total": .number(Double(entries.count)),
                           "passed": .number(Double(entries.count)), "records": .array(records)]), to: "mac-to-ios.json")
    }
}

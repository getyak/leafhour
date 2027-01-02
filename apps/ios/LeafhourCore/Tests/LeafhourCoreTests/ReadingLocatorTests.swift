import XCTest
@testable import LeafhourCore

final class ReadingLocatorTests: XCTestCase {
    func testFingerprintAndContextMatchTheSharedWebContract() {
        let text = "Translated sentence here."
        XCTAssertEqual(ReadingLocator.fingerprint(text), "620d5c532f29191d171ed5c841a971d952881298b1503805b7a3f4857da74f07")
        let context = ReadingLocator.context(for: text, utf16Offset: 11)
        XCTAssertEqual(context.before, "Translated ")
        XCTAssertEqual(context.after, "sentence here.")
        XCTAssertTrue(ReadingLocator.contextMatches(text: text, utf16Offset: 11, before: context.before, after: context.after))
        XCTAssertFalse(ReadingLocator.contextMatches(text: text, utf16Offset: 10, before: context.before, after: context.after))
    }

    func testUTF16AndScalarConversionsPreserveSurrogatePairs() {
        let text = "甲🚆乙 word"
        XCTAssertEqual(ReadingLocator.scalarOffset(forUTF16Offset: 3, in: text), 2)
        XCTAssertEqual(ReadingLocator.scalarOffset(forUTF16Offset: 4, in: text), 3)
        XCTAssertEqual(ReadingLocator.utf16Offset(forScalarOffset: 2, in: text), 3)
        XCTAssertNil(ReadingLocator.scalarOffset(forUTF16Offset: 2, in: text))
        XCTAssertNil(ReadingLocator.scalarOffset(forUTF16Offset: 99, in: text))
        // Multi-scalar grapheme clusters keep their true Unicode scalar count.
        let clustered = "A café 🐿️ e\u{0301} B"
        let reference = SourceTextOffsets(clustered)
        for scalar in 0...reference.scalarCount {
            let utf16 = reference.utf16Offset(forScalarOffset: scalar)
            XCTAssertEqual(ReadingLocator.utf16Offset(forScalarOffset: scalar, in: clustered), utf16, "scalar \(scalar)")
            if reference.scalarOffset(forUTF16Offset: utf16) == scalar {
                XCTAssertEqual(ReadingLocator.scalarOffset(forUTF16Offset: utf16, in: clustered), scalar, "utf16 \(utf16)")
            }
        }
        XCTAssertEqual(ReadingLocator.scalarOffset(forUTF16Offset: (clustered as NSString).range(of: "B").location, in: clustered), clustered.unicodeScalars.prefix { !String($0).contains("B") }.count)
    }

    func testLocatorInspectionDetectsChangedTranslationContextAndAmbiguity() {
        let original = "The first sentence. The repeated sentence. The repeated sentence."
        let translationText = "第一句。重复的句子。重复的句子。"
        let passage = Passage(id: "p1", text: original)
        let translation = ReadingTranslation(original: original, literal: translationText, targetLanguage: .zh)
        let offset = (translationText as NSString).range(of: "重复的句子", options: .backwards).location
        let anchor = ReadingLocator.locatorAnchor(anchor: ReadingAnchor(chapterID: "c1", passageID: "p1"),
                                                  layer: "literal", targetLanguage: "zh", text: translationText, utf16Offset: offset)
        XCTAssertEqual(anchor.locatorVersion, 2)
        XCTAssertEqual(anchor.layer, "literal")
        XCTAssertEqual(anchor.targetLanguage, "zh")
        XCTAssertEqual(anchor.layerOffset, offset)
        XCTAssertEqual(anchor.characterOffset, 0)
        XCTAssertNil(ReadingLocator.inspect(anchor, passage: passage, translation: translation, currentTargetLanguage: "zh").issue)

        let changed = ReadingTranslation(original: original, literal: "改了的第一句。", targetLanguage: .zh)
        XCTAssertEqual(ReadingLocator.inspect(anchor, passage: passage, translation: changed, currentTargetLanguage: "zh").issue, .translationChanged)
        XCTAssertEqual(ReadingLocator.inspect(anchor, passage: passage, translation: nil, currentTargetLanguage: "zh").issue, .translationMissing)

        var moved = anchor
        moved.layerOffset = (translationText as NSString).range(of: "第一句").location
        XCTAssertEqual(ReadingLocator.inspect(moved, passage: passage, translation: translation, currentTargetLanguage: "zh").issue, .contextMismatch)

        let repeated = "前缀。" + translationText + "中间。" + translationText
        let repeatedTranslation = ReadingTranslation(original: original, literal: repeated, targetLanguage: .zh)
        var ambiguous = anchor
        ambiguous.layerFingerprint = ReadingLocator.fingerprint(repeated)
        let inspection = ReadingLocator.inspect(ambiguous, passage: passage, translation: repeatedTranslation, currentTargetLanguage: "zh")
        XCTAssertEqual(inspection.issue, .ambiguousContext)
        XCTAssertGreaterThanOrEqual(inspection.candidates.count, 2)

        let literal = "First sentence. Second sentence. Third sentence."
        let interpretive = "第一句。第二句。第三句。"
        XCTAssertEqual(ReadingLocator.mappedSentenceOffset(from: literal, offset: 18, to: interpretive), (interpretive as NSString).range(of: "第二句").location)
        XCTAssertNil(ReadingLocator.mappedSentenceOffset(from: literal, offset: 0, to: "只有一句。"))
    }

    func testCloudAnchorRoundTripRejectsForeignEditionAndInvalidFingerprint() {
        let passage = Passage(id: "p1", text: "A quiet page for reading.")
        let book = LocalBook(id: "b1", title: "Book", author: "", kind: .txt, sourceVersion: "v1", originalFilename: "b.txt", importedAt: Date(timeIntervalSince1970: 0),
                             chapters: [BookChapter(id: "c1", title: "One", sourcePath: "c1", passages: [passage])],
                             cloud: CloudBookIdentity(ownerID: "owner", bookID: "b1", contentVersion: "v1", sourceFormat: "txt"))
        let text = "安静的一页，供阅读使用。"
        let offset = (text as NSString).range(of: "阅读").location
        let context = ReadingLocator.context(for: text, utf16Offset: offset)
        let value: CloudJSON = .object([
            "chapterId": .string("c1"), "passageId": .string("p1"), "contentVersion": .string("v1"),
            "locatorVersion": .number(2), "layer": .string("literal"), "targetLanguage": .string("zh"),
            "layerOffset": .number(Double(offset)), "layerFingerprint": .string(ReadingLocator.fingerprint(text)),
            "context": .object(["before": .string(context.before), "after": .string(context.after)])
        ])
        let anchor = CloudBookSync.anchor(value, book: book)
        XCTAssertEqual(anchor?.layer, "literal")
        XCTAssertEqual(anchor?.targetLanguage, "zh")
        XCTAssertEqual(anchor?.layerOffset, offset)
        XCTAssertEqual(anchor?.layerFingerprint, ReadingLocator.fingerprint(text))
        XCTAssertEqual(anchor?.characterOffset, 0)
        var foreign = value.object
        foreign["contentVersion"] = .string("v2")
        XCTAssertNil(CloudBookSync.anchor(.object(foreign), book: book))
        var malformedFingerprint = value.object
        malformedFingerprint["layerFingerprint"] = .string("not-a-digest")
        XCTAssertNil(CloudBookSync.anchor(.object(malformedFingerprint), book: book))
        let originalText = passage.text
        let originalOffset = 8
        let originalContext = ReadingLocator.context(for: originalText, utf16Offset: originalOffset)
        let originalValue: CloudJSON = .object([
            "chapterId": .string("c1"), "passageId": .string("p1"), "contentVersion": .string("v1"),
            "locatorVersion": .number(2), "layer": .string("original"), "layerOffset": .number(Double(originalOffset)),
            "layerFingerprint": .string(ReadingLocator.fingerprint(originalText)),
            "context": .object(["before": .string(originalContext.before), "after": .string(originalContext.after)]),
            "sourceCharacterOffset": .number(Double(originalOffset))
        ])
        let originalAnchor = CloudBookSync.anchor(originalValue, book: book)
        XCTAssertEqual(originalAnchor?.layer, "original")
        XCTAssertEqual(originalAnchor?.layerOffset, originalOffset)
        XCTAssertEqual(originalAnchor?.characterOffset, originalOffset)
        var staleOriginal = originalValue.object
        staleOriginal["layerFingerprint"] = .string(String(repeating: "0", count: 64))
        XCTAssertNil(CloudBookSync.anchor(.object(staleOriginal), book: book))
        var foreignOriginal = originalValue.object
        foreignOriginal["contentVersion"] = .string("v2")
        XCTAssertNil(CloudBookSync.anchor(.object(foreignOriginal), book: book))
    }

    func testListeningFieldsRoundTripPreserveLayerTargetContextAndOffset() {
        let identity = CloudBookIdentity(ownerID: "owner", bookID: "b1", contentVersion: "v1", sourceFormat: "txt")
        let passage = Passage(id: "p1", text: "A quiet page for reading. Another sentence.")
        let book = LocalBook(id: "b1", title: "Book", author: "", kind: .txt, sourceVersion: "v1", originalFilename: "b.txt", importedAt: Date(timeIntervalSince1970: 0),
                             chapters: [BookChapter(id: "c1", title: "One", sourcePath: "c1", passages: [passage])], cloud: identity)
        let text = passage.text
        let offset = (text as NSString).range(of: "Another").location
        let context = ReadingLocator.context(for: text, utf16Offset: offset)
        var preferences = ReaderPreferences(); preferences.viewMode = .source
        let listening = ReaderListeningPosition(sourceVersion: "v1", chapterID: "c1", passageID: "p1", layer: "original", utf16Offset: offset,
                                                textFingerprint: ReadingLocator.fingerprint(text), viewport: nil,
                                                targetLanguage: nil, contextBefore: context.before, contextAfter: context.after,
                                                observedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let fields = CloudBookSync.listeningFields(listening, identity: identity, preferences: preferences, observedAt: listening.observedAt)
        XCTAssertEqual(fields?["kind"], .string("listening"))
        XCTAssertEqual(fields?["layer"], .string("original"))
        XCTAssertEqual(fields?["layerOffset"]?.number, Double(offset))
        XCTAssertEqual(fields?["contentVersion"], .string("v1"))
        var stored = fields ?? [:]
        stored["revision"] = .number(3)
        stored["chapterId"] = .string("c1")
        stored["passageId"] = .string("p1")
        stored["observedAt"] = .string(ReadingTimeDate.string(listening.observedAt!))
        let parsed = CloudBookSync.listeningPosition(.object(stored), book: book, identity: identity)
        XCTAssertEqual(parsed?.layer, "original")
        XCTAssertEqual(parsed?.utf16Offset, offset)
        XCTAssertEqual(parsed?.textFingerprint, listening.textFingerprint)
        XCTAssertEqual(parsed?.contextBefore, context.before)
        XCTAssertEqual(parsed?.contextAfter, context.after)
        var changed = stored
        changed["layerFingerprint"] = .string(String(repeating: "0", count: 64))
        XCTAssertNil(CloudBookSync.listeningPosition(.object(changed), book: book, identity: identity))
    }

    @MainActor
    func testLookupOriginKeepsReadingProgressAndRestoresTheExactPosition() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LeafhourLookup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("lookup.txt")
        try Data("First source paragraph.\n\nSecond source paragraph.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root.appendingPathComponent("Library"), scope: .device)
        let book = try await library.importFile(source)
        let chapter = try XCTUnwrap(book.chapters.first)
        let first = try XCTUnwrap(chapter.passages.first)
        let second = try XCTUnwrap(chapter.passages.dropFirst().first)
        let origin = ReadingAnchor(chapterID: chapter.id, passageID: first.id, characterOffset: 4)
        let citation = ReadingAnchor(chapterID: chapter.id, passageID: second.id, characterOffset: 2)
        var state = ReaderState(); state.anchor = origin; state.preferences.viewMode = .source
        let session = ReaderSession(book: book, state: state, original: try await library.originalURL(book.id),
                                    directory: try await library.bookDirectory(book.id), library: library)
        session.save(); _ = await session.flush()
        session.beginLookup()
        session.go(to: 0, anchor: citation, inLookup: true)
        XCTAssertTrue(session.isInLookup)
        XCTAssertEqual(session.currentAnchor, citation)
        XCTAssertEqual(session.state.anchor, origin)
        var moved = citation; moved.characterOffset = 6
        session.moved(moved)
        XCTAssertEqual(session.state.anchor, origin, "Scrolling a citation lookup never rewrites reading progress")
        session.save(); _ = await session.flush()
        var disk = try await library.state(book.id)
        XCTAssertEqual(disk.anchor, origin)
        XCTAssertTrue(session.returnFromLookup())
        XCTAssertFalse(session.isInLookup)
        XCTAssertEqual(session.currentAnchor, origin)
        session.save(); _ = await session.flush()
        disk = try await library.state(book.id)
        XCTAssertEqual(disk.anchor, origin)

        session.beginLookup()
        session.go(to: 0, anchor: citation, inLookup: true)
        XCTAssertTrue(session.keepLookupPosition())
        XCTAssertEqual(session.state.anchor, citation)
        session.save(); _ = await session.flush()
        disk = try await library.state(book.id)
        XCTAssertEqual(disk.anchor, citation)
    }

    @MainActor
    func testResumeOpeningSelectsTheLocatorLayerAndTargetLanguage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LeafhourResumeLocator-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("resume.txt")
        try Data("First source paragraph.\n\nSecond source paragraph.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root.appendingPathComponent("Library"), scope: .device)
        let book = try await library.importFile(source)
        let chapter = try XCTUnwrap(book.chapters.first)
        let passage = try XCTUnwrap(chapter.passages.first)
        let text = "译文第一句。译文第二句。"
        let offset = (text as NSString).range(of: "译文第二句").location
        let context = ReadingLocator.context(for: text, utf16Offset: offset)
        let locator = ReadingAnchor(chapterID: chapter.id, passageID: passage.id, characterOffset: 0,
                                    layer: "interpretive", targetLanguage: "zh", layerOffset: offset,
                                    layerFingerprint: ReadingLocator.fingerprint(text),
                                    contextBefore: context.before, contextAfter: context.after)
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: chapter.id, passageID: passage.id, characterOffset: 1)
        let session = ReaderSession(book: book, state: state, original: try await library.originalURL(book.id),
                                    directory: try await library.bookDirectory(book.id), library: library)
        session.resumeOpening(ReadingPositionRecovery(anchor: locator, activityAt: nil, revision: 2, origin: "remote"))
        XCTAssertEqual(session.currentAnchor, locator)
        XCTAssertEqual(session.state.preferences.viewMode, .translation)
        XCTAssertEqual(session.state.preferences.translationVariant, .interpretive)
        XCTAssertEqual(session.translationSettings.targetLanguage, .zh)
    }
}

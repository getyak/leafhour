import XCTest
@testable import LeafhourCore

final class ReaderHighlightTests: XCTestCase {
    private let identity = CloudBookIdentity(ownerID: "owner", bookID: "cloud-book", contentVersion: "v1", sourceFormat: "text")

    func testCaptureUsesExactOriginalUTF16RangeAndSelectedOccurrence() throws {
        let source = "😀 first x, second x"
        let chapter = BookChapter(id: "ch", title: "", sourcePath: "", passages: [
            Passage(id: "p", text: source)
        ])
        let quote = SelectedQuote(anchor: .init(chapterID: "ch", passageID: "p", characterOffset: source.unicodeScalars.count - 1), text: "x")
        let id = UUID()
        let capture = try ReaderHighlightCapture(id: id, identity: identity, chapter: chapter, quotes: [quote], translations: [:], targetLanguage: .zh)
        XCTAssertEqual(capture.id, id.uuidString.lowercased())
        XCTAssertEqual(capture.bookId, identity.bookID)
        XCTAssertEqual(capture.contentVersion, identity.contentVersion)
        XCTAssertEqual(capture.parts[0].start, source.utf16.count - 1)
        XCTAssertEqual(capture.parts[0].end, source.utf16.count)
        XCTAssertEqual(capture.parts[0].text, "x")
    }

    func testCaptureUsesExactTranslationAndKeepsItsLanguage() throws {
        let chapter = BookChapter(id: "ch", title: "", sourcePath: "", passages: [Passage(id: "p", text: "原文")])
        let translation = ReadingTranslation(original: "原文", interpretive: "😀 saved text", targetLanguage: .en)
        let quote = SelectedQuote(anchor: .init(chapterID: "ch", passageID: "p"), text: "saved", origin: "translation", variant: "interpretive", translationOffset: 3)
        let capture = try ReaderHighlightCapture(id: UUID(), identity: identity, chapter: chapter, quotes: [quote], translations: ["p": translation], targetLanguage: .en)
        XCTAssertEqual(capture.parts[0].language, "zh", "The shared highlight wire distinguishes original from translation")
        XCTAssertEqual(capture.parts[0].targetLanguage, "en")
        XCTAssertEqual(capture.parts[0].start, 3)
        let wrong = SelectedQuote(anchor: quote.anchor, text: quote.text, origin: quote.origin, variant: quote.variant, translationOffset: 2)
        XCTAssertThrowsError(try ReaderHighlightCapture(id: UUID(), identity: identity, chapter: chapter, quotes: [wrong], translations: ["p": translation], targetLanguage: .en))
    }

    func testCaptureRejectsForeignMixedAndDuplicateSelections() {
        let chapter = BookChapter(id: "ch", title: "", sourcePath: "", passages: [Passage(id: "p", text: "first"), Passage(id: "q", text: "second")])
        let source = SelectedQuote(anchor: .init(chapterID: "ch", passageID: "p"), text: "first")
        let foreign = SelectedQuote(anchor: .init(chapterID: "other", passageID: "q"), text: "second")
        let translation = SelectedQuote(anchor: .init(chapterID: "ch", passageID: "q"), text: "second", origin: "translation", variant: "literal", translationOffset: 0)
        for quotes in [[foreign], [source, source], [source, translation]] {
            XCTAssertThrowsError(try ReaderHighlightCapture(id: UUID(), identity: identity, chapter: chapter, quotes: quotes, translations: ["q": .init(original: "second", literal: "second")], targetLanguage: .zh))
        }
    }
}

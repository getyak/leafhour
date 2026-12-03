import Foundation
import XCTest
@testable import LeafhourCore

final class CloudChapterCacheTests: XCTestCase {
    func testCachedChaptersAndWholeSaveKeepTheSameLocalRecords() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let library = try OfflineLibrary(root: root, scope: .account(owner))
        let identity = CloudBookIdentity(ownerID: owner.uuidString, bookID: "book", contentVersion: "v1", sourceFormat: "txt")
        let first = BookChapter(id: "c1", title: "First", sourcePath: "c1", passages: [Passage(id: "p1", text: "Already readable")])
        let outline = BookChapter(id: "c2", title: "Second", sourcePath: "c2", passages: [])
        let second = BookChapter(id: "c2", title: "Second", sourcePath: "c2", passages: [Passage(id: "p2", text: "Next chapter")])
        let initialPayload = Data(#"{"bookId":"book","contentVersion":"v1","sections":[{"chapterId":"c1","paragraphs":[{"id":"p1","original":"Already readable"}]}]}"#.utf8)
        let nextPayload = try CloudJSON.decode(Data(#"{"bookId":"book","contentVersion":"v1","chapterId":"c2","sections":[{"chapterId":"c2","paragraphs":[{"id":"p2","original":"Next chapter"}]}]}"#.utf8))
        let anchor = ReadingAnchor(chapterID: "c1", passageID: "p1", characterOffset: 3)
        let book = try await library.importCloud(.init(identity: identity, title: "Fixture", author: "", chapters: [first, outline],
            content: initialPayload, usesChapterCache: true, openingAnchor: anchor))
        XCTAssertTrue(book.hasOnlySomeChapters)
        XCTAssertEqual(book.cachedOpeningAnchor, anchor)
        var state = try await library.state(book.id)
        state.anchor = anchor
        state.notes = [ReaderNote(anchor: anchor, quote: "readable", body: "My own note")]
        try await library.saveState(state, bookID: book.id)
        let legacy = try await library.bookDirectory(book.id).appendingPathComponent("macos-reading-conversation.json")
        let conversation = Data("Draft and source attachment from earlier desktop install".utf8)
        try conversation.write(to: legacy)
        let cachedTranslation = try CloudJSON.decode(Data(#"{"id":"p1","original":"Already readable","translations":{"literal":{"text":"Personal literal","status":"reviewed"},"interpretive":{"text":"Different interpretation","status":"draft"}}}"#.utf8))
        try await library.cacheCloudPassage(cachedTranslation, bookID: book.id)

        let cached = try await library.cacheReadingChapter(nextPayload, bookID: book.id, chapterID: "c2", identity: identity)
        XCTAssertEqual(cached.id, book.id)
        XCTAssertEqual(cached.sourceVersion, book.sourceVersion, "Caching more chapters must preserve bookmarks and listening identity.")
        XCTAssertEqual(cached.chapters, [first, second])
        XCTAssertFalse(cached.hasOnlySomeChapters)
        let original = try await library.originalURL(book.id)
        XCTAssertTrue(try String(contentsOf: original, encoding: .utf8).contains("Next chapter"))

        let rows = try CloudJSON.decode(initialPayload)["sections"].array + nextPayload["sections"].array
        let content = try CloudJSON.encode(["bookId": .string("book"), "contentVersion": .string("v1"), "sections": .array(rows)])
        let whole = try await library.importCloud(.init(identity: identity, title: "Fixture", author: "", chapters: [first, second], content: content), replaceExisting: true)
        XCTAssertEqual(whole.id, book.id)
        XCTAssertEqual(whole.sourceVersion, book.sourceVersion)
        let archive = try await library.readingConversationArchive(book.id)
        XCTAssertEqual(try Data(contentsOf: archive), conversation)
        let translations = try await library.readingTranslations(bookID: book.id)
        XCTAssertEqual(translations["p1"]?.literal, "Personal literal")
        XCTAssertEqual(translations["p1"]?.interpretive, "Different interpretation")
        let reloaded = try OfflineLibrary(root: root, scope: .account(owner))
        let opening = try await reloaded.readingOpening(book.id)
        try await reloaded.verifyReadingOpening(opening)
        XCTAssertEqual(opening.state, state)
        XCTAssertEqual(opening.book.chapters, [first, second])
        let all = try await reloaded.books()
        XCTAssertEqual(all.map(\.id), [book.id])
    }
}

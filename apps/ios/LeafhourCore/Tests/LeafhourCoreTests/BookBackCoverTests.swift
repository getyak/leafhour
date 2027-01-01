import XCTest
@testable import LeafhourCore

final class BookBackCoverTests: XCTestCase {
    func testExplicitJacketIsLocalToOneProfileAndEditionAndCanBeCleared() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let library = try OfflineLibrary(root: root, scope: .account(owner))
        let other = try OfflineLibrary(root: root, scope: .account(UUID()))
        let edition = BookBackCover.Edition(cloudID: "shelf/book", contentVersion: "v1")
        let later = BookBackCover.Edition(cloudID: "shelf/book", contentVersion: "v2")
        let place = ReadingAnchor(chapterID: "chapter", passageID: "passage")
        let draft = BookBackCover(thought: "留下来的那句话。", anchors: [place])
        try await library.saveBackCover(draft, for: edition)
        let reopened = try OfflineLibrary(root: root, scope: .account(owner))
        let restored = try await reopened.backCover(for: edition)
        let changed = try await library.backCover(for: later)
        let separate = try await other.backCover(for: edition)
        XCTAssertEqual(restored, draft)
        XCTAssertEqual(changed, BookBackCover())
        XCTAssertEqual(separate, BookBackCover())
        try await library.saveBackCover(BookBackCover(), for: edition)
        let cleared = try await library.backCover(for: edition)
        XCTAssertEqual(cleared, BookBackCover())
    }

    func testLocationsUseVerifiedParagraphsAndDoNotIncludePrivateText() throws {
        let chapter = BookChapter(id: "c", title: "A chapter", sourcePath: "1",
                                  passages: [Passage(id: "p", text: "🎧 A"), Passage(id: "p2", text: "B")])
        let book = LocalBook(id: "b", title: "Book", author: "", kind: .txt, sourceVersion: "v1",
                             originalFilename: "b.txt", importedAt: .distantPast, chapters: [chapter])
        let location = ReadingAnchor(chapterID: "c", passageID: "p")
        let other = ReadingAnchor(chapterID: "c", passageID: "p2")
        var state = ReaderState()
        state.anchor = ReadingAnchor(chapterID: "c", passageID: "p", characterOffset: 1)
        state.notes = [ReaderNote(anchor: location, quote: "🎧", body: "private text")]
        state.bookmarks = [ReaderBookmark(sourceVersion: "v0", contentVersion: nil, anchor: other, name: "private bookmark")]
        let places = BookBackCover.places(book: book, state: state, selected: [])
        XCTAssertEqual(places.map(\.id), [location])
        XCTAssertEqual(places.first?.paragraph, 1)
        XCTAssertNil(BookBackCover.place(.init(chapterID: "c", passageID: "p", characterOffset: 4), in: book))
        XCTAssertNil(BookBackCover.place(.init(chapterID: "unloaded", passageID: "p"), in: book))
        XCTAssertEqual(BookBackCover.places(book: book, state: state, selected: [other]).map(\.paragraph), [2, 1])
        let export = try JSONEncoder().encode(BookBackCover(anchors: places.map(\.id)))
        XCTAssertFalse(String(decoding: export, as: UTF8.self).contains("private"))
    }
}

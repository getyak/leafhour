import XCTest
@testable import LeafhourCore

final class ReaderSessionPublicPresentationTests: XCTestCase {
    @MainActor func testPresentationRequiresMatchingPublicEditionAndNeverChangesSourceOrReaderState() throws {
        let chapter = BookChapter(id: "ch01", title: "掉进兔子洞", sourcePath: "ch01", passages: [Passage(id: "p1", text: "Original passage")])
        var book = LocalBook(id: "fixture-local", title: "爱丽丝梦游仙境", author: "Lewis Carroll", kind: .txt,
            sourceVersion: "local-version", originalFilename: "fixture.txt", importedAt: Date(timeIntervalSince1970: 0), chapters: [chapter])
        book.cloud = CloudBookIdentity(ownerID: "isolated-account", bookID: "gutenberg-alice", contentVersion: "v1", sourceFormat: "txt")
        var state = ReaderState(); state.anchor = ReadingAnchor(chapterID: chapter.id, passageID: "p1")
        state.notes = [ReaderNote(anchor: state.anchor!, quote: "Original passage", body: "My personal note")]
        let session = ReaderSession(book: book, state: state, original: URL(fileURLWithPath: "/tmp/fixture.txt"),
            directory: URL(fileURLWithPath: "/tmp/fixture-public-presentation"), library: PublicPresentationStateStore())
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let before = session.state, rawBook = try encoder.encode(session.book)
        XCTAssertEqual(session.displayIdentity(language: .english).title, book.title)
        var remote = CloudShelfBook(id: "gutenberg-alice", title: book.title, author: book.author, contentVersion: "v1")
        remote.visibility = "public"; remote.sourceStructure = "source_chapters"
        session.setPublicCatalogPresentation(remote)
        XCTAssertEqual(session.displayIdentity(language: .english).title, "Alice’s Adventures in Wonderland")
        XCTAssertEqual(session.displayIdentity(language: .japanese).author, "ルイス・キャロル")
        XCTAssertEqual(session.displayChapterTitle(chapter, language: .english), "Down the Rabbit-Hole")
        XCTAssertEqual(session.state, before)
        XCTAssertEqual(try encoder.encode(session.book), rawBook)
        for invalid in ["private", "unknown"] {
            var changed = remote; changed.visibility = invalid
            session.setPublicCatalogPresentation(changed)
            XCTAssertEqual(session.displayIdentity(language: .japanese).title, book.title)
            XCTAssertEqual(session.displayChapterTitle(chapter, language: .english), chapter.title)
        }
        var changed = remote; changed.contentVersion = "v2"
        session.setPublicCatalogPresentation(changed)
        XCTAssertNil(session.publicCatalogPresentation)
        changed = remote; changed.id = "gutenberg-meditations"
        session.setPublicCatalogPresentation(changed)
        XCTAssertNil(session.publicCatalogPresentation)
        session.setPublicCatalogPresentation(remote)
        session.setPublicCatalogPresentation(nil)
        XCTAssertEqual(session.displayIdentity(language: .english).title, book.title)
        XCTAssertEqual(session.state, before)
    }

    func testLegacyShelfCacheRemainsUnknownAndServerStructureIsOptional() throws {
        let legacy = Data(#"{"id":"gutenberg-alice","title":"爱丽丝梦游仙境","author":"Lewis Carroll","contentVersion":"v1"}"#.utf8)
        let cached = try JSONDecoder().decode(CloudShelfBook.self, from: legacy)
        XCTAssertNil(cached.visibility)
        XCTAssertNil(cached.sourceStructure)
        let server = try CloudJSON.decode(Data(#"{"bookId":"gutenberg-alice","title":{"zh":"爱丽丝梦游仙境"},"author":"Lewis Carroll","contentVersion":"v1","visibility":"public","source":{"structure":"source_chapters"}}"#.utf8))
        let current = try XCTUnwrap(CloudShelfBook(json: server))
        XCTAssertEqual(current.visibility, "public")
        XCTAssertEqual(current.sourceStructure, "source_chapters")
    }
}

private actor PublicPresentationStateStore: ReaderStateStore {
    func saveState(_ state: ReaderState, bookID: String) async throws {}
}

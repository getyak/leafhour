import XCTest
@testable import LeafhourCore

final class BookFeedTests: XCTestCase {
    private let verifiedSentence = "A finite game is played for the purpose of winning, an infinite game for the purpose of continuing the play."
    func testKnownScanPointsAtTheVerifiedPhysicalPage() throws {
        let pages = (0..<12).map { chapter("page-\($0 + 1)", "") }
        let scan = book(kind: .pdf, title: "Scan", version: "sha256-143bef992e8e5d8b1c9a7d7aa895baa8f3bc7be55a9b02cbceef12487a074354", chapters: pages)
        let entry = try XCTUnwrap(BookFeedCatalog.entry(for: scan))
        XCTAssertEqual(entry.source.chapterIndex, 9)
        XCTAssertEqual(entry.source.anchor.passageID, "page-10-passage")
        XCTAssertEqual(entry.source.pdfPageIndex, 9)
        XCTAssertNil(entry.source.excerpt)
        XCTAssertEqual(entry.id, "carse-opening")
    }

    func testTextEditionRequiresIdentityAndUniqueOpeningAndKeepsScalarOffset() throws {
        let opening = "🎯\n" + verifiedSentence
        let first = chapter("opening", opening)
        let edition = book(chapters: [first])
        let entry = try XCTUnwrap(BookFeedCatalog.entry(for: edition))
        XCTAssertEqual(entry.source.anchor.characterOffset, 2)
        XCTAssertEqual(entry.source.anchor.passageID, "opening-passage")
        XCTAssertEqual(entry.source.excerpt, verifiedSentence)
        XCTAssertNil(BookFeedCatalog.entry(for: book(title: "An Introduction to Games", chapters: [first])))
        XCTAssertNil(BookFeedCatalog.entry(for: book(author: "Another Author", chapters: [first])))
        XCTAssertNil(BookFeedCatalog.entry(for: book(chapters: [chapter("opening", "Some other opening.")])))
        XCTAssertNil(BookFeedCatalog.entry(for: book(chapters: [chapter("opening", verifiedSentence.replacingOccurrences(of: "winning", with: "cooperation"))])))
        XCTAssertNil(BookFeedCatalog.entry(for: book(chapters: [first, chapter("repeat", opening)])))
    }

    func testReadingStateRestoresByCardIDAndTogglesAStableFavorite() throws {
        var state = BookFeedProgress()
        let ids = ["first", "second", "third"]
        XCTAssertEqual(state.restoredCard(in: ids), "first")
        state.lastCardID = "second"
        state.toggleSaved("second")
        let restored = try JSONDecoder().decode(BookFeedProgress.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.restoredCard(in: ["new", "second", "first"]), "second")
        XCTAssertEqual(restored.restoredCard(in: ["new"]), "new")
        XCTAssertEqual(restored.savedCardIDs, ["second"])
        state.toggleSaved("second")
        XCTAssertTrue(state.savedCardIDs.isEmpty)
    }

    @MainActor
    func testContinuingFromVerifiedSourceCanRestoreThePreviousPosition() async throws {
        let edition = book(chapters: [
            chapter("first", verifiedSentence),
            chapter("later", "The position the reader was using.")
        ])
        let previous = ReadingAnchor(chapterID: "later", passageID: "later-passage", characterOffset: 6)
        var state = ReaderState()
        state.anchor = previous
        state.lastActivityAt = Date(timeIntervalSince1970: 1_704_067_200)
        let store = FeedStateStore()
        let directory = URL(fileURLWithPath: "/")
        let session = ReaderSession(book: edition, state: state, original: directory, directory: directory, library: store)
        let source = try XCTUnwrap(BookFeedCatalog.entry(for: edition)).source
        XCTAssertEqual(session.currentAnchor, previous)
        let before = await store.saved
        XCTAssertNil(before)

        XCTAssertTrue(session.followBookFeedSource(source))
        XCTAssertEqual(session.currentAnchor, source.anchor)
        XCTAssertEqual(session.bookFeedReturnAnchor, previous)
        let landed = await session.flush()
        XCTAssertTrue(landed.succeeded)
        let savedSource = await store.saved
        XCTAssertEqual(savedSource?.anchor, source.anchor)
        XCTAssertNotEqual(savedSource?.lastActivityAt, state.lastActivityAt)

        // Source → card → listen must preserve the *original* way back,
        // including when layout reported a nearby visible scalar in between.
        XCTAssertTrue(session.followBookFeedSource(source))
        XCTAssertEqual(session.bookFeedReturnAnchor, previous)
        session.recordVisible(ReadingAnchor(chapterID: "first", passageID: "first-passage", characterOffset: 2),
                              navigationID: session.navigationID)
        XCTAssertTrue(session.followBookFeedSource(source))
        XCTAssertEqual(session.currentAnchor, source.anchor)
        XCTAssertEqual(session.bookFeedReturnAnchor, previous)
        session.returnFromBookFeedSource()
        let restored = await session.flush()
        XCTAssertTrue(restored.succeeded)
        let returned = await store.saved
        XCTAssertEqual(returned?.anchor, previous)
        XCTAssertNil(session.bookFeedReturnAnchor)
    }

    func testLookingUpAnOriginalDoesNotInvalidateAnActiveReadingOpening() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Finite and Infinite Games.txt")
        try verifiedSentence.write(to: url, atomically: true, encoding: .utf8)
        let library = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await library.importFile(url)
        let opening = try await library.readingOpening(book.id)
        let preview = try await library.originalURL(book.id, matching: book)
        XCTAssertEqual(preview, opening.original)
        try await library.verifyReadingOpening(opening)
    }

    private func chapter(_ id: String, _ text: String) -> BookChapter {
        BookChapter(id: id, title: id, sourcePath: id, passages: [Passage(id: id + "-passage", text: text)])
    }

    private func book(kind: BookKind = .epub, title: String = "Finite and Infinite Games", author: String = "James P. Carse", version: String = "test-edition", chapters: [BookChapter]) -> LocalBook {
        LocalBook(id: "sample", title: title, author: author, kind: kind, sourceVersion: version, originalFilename: "sample." + kind.rawValue, importedAt: .distantPast, chapters: chapters)
    }
}

private actor FeedStateStore: ReaderStateStore {
    private(set) var saved: ReaderState?
    func saveState(_ state: ReaderState, bookID: String) { saved = state }
}

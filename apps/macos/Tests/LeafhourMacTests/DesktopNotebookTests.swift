import XCTest
@testable import LeafhourMac

final class DesktopNotebookTests: XCTestCase {
    func testSearchMatchesMarkdownQuotationAndChapterWithinSelectedChapter() {
        var selection = DesktopNotebookSelection(chapterID: "chapter-1")
        for query in [" rabbit ", "怀表", "Rabbit-hole"] {
            selection.query = query
            XCTAssertTrue(selection.matches(body: "The **Rabbit**", quote: "它掏出怀表", chapter: "Down the Rabbit-Hole", chapterID: "chapter-1"))
            XCTAssertFalse(selection.matches(body: "The **Rabbit**", quote: "它掏出怀表", chapter: "Down the Rabbit-Hole", chapterID: "chapter-2"))
        }
        selection.query = "tea"
        XCTAssertFalse(selection.matches(body: "The **Rabbit**", quote: "它掏出怀表", chapter: "Down the Rabbit-Hole", chapterID: "chapter-1"))
    }
}

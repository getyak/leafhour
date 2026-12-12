import LeafhourCore
import XCTest
@testable import LeafhourMac

final class DesktopReaderToolbarTests: XCTestCase {
    func testFindNavigatesBetweenPassagesAndResetsForAnotherQuery() async throws {
        let fixture = #"""
        [{"id":"one","title":"Chapter","sourcePath":"book.txt","passages":[
            {"id":"first","text":"A river","heading":false},
            {"id":"last","text":"The winding river","heading":false}
        ]}]
        """#
        let chapters = try JSONDecoder().decode([BookChapter].self, from: Data(fixture.utf8))
        let matches = try await BookSearch.matches(in: chapters, query: "river")
        var results = DesktopFindResults(query: "river", matches: matches)
        XCTAssertEqual(results.selected?.anchor.passageID, "first")
        results.move(forward: false)
        XCTAssertEqual(results.selected?.anchor.passageID, "last")
        results.move(forward: true)
        XCTAssertEqual(results.selected?.anchor.passageID, "first")
        results.move(forward: true)
        XCTAssertEqual(results.selected?.anchor, matches.last?.anchor)

        results = DesktopFindResults(query: "winding", matches: try await BookSearch.matches(in: chapters, query: "winding"))
        results.move(forward: false)
        XCTAssertEqual(results.index, 0)
        XCTAssertEqual(results.selected?.anchor.passageID, "last")
        for empty in [[], nil] as [[BookSearchResult]?] {
            results = DesktopFindResults(query: "ocean", matches: empty)
            results.move(forward: true)
            XCTAssertNil(results.selected)
        }
    }

    @MainActor func testToolbarRespondsToReadingDirectionAndIgnoresRestores() {
        let visibility = DesktopReaderToolbarVisibility()
        visibility.update(offset: 0, userDriven: false)
        visibility.update(offset: 420, userDriven: false)
        XCTAssertFalse(visibility.isDimmed, "Restoring a passage keeps the toolbar prominent.")

        visibility.update(offset: 453, userDriven: true)
        XCTAssertFalse(visibility.isDimmed, "Small adjustments do not change the toolbar.")
        visibility.update(offset: 482, userDriven: true)
        XCTAssertTrue(visibility.isDimmed)
        visibility.update(offset: 476, userDriven: true)
        XCTAssertTrue(visibility.isDimmed, "A slight reversal does not make the toolbar flicker.")
        visibility.update(offset: 450, userDriven: true)
        XCTAssertFalse(visibility.isDimmed)

        visibility.update(offset: 520, userDriven: true)
        XCTAssertTrue(visibility.isDimmed)
        visibility.update(offset: 8, userDriven: true)
        XCTAssertFalse(visibility.isDimmed, "Returning to the top restores the toolbar.")
    }
}

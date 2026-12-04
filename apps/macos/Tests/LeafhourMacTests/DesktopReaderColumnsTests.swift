import LeafhourCore
import XCTest
@testable import LeafhourMac

final class DesktopReaderColumnsTests: XCTestCase {
    func testColumnChoiceAppliesToEveryLanguageView() {
        var preferences = ReaderPreferences()
        preferences.parallelLayout = .columns
        for mode in ReaderViewMode.allCases {
            preferences.viewMode = mode
            XCTAssertTrue(DesktopTranslationViewport.usesColumns(width: 660, preferences: preferences), mode.rawValue)
            XCTAssertFalse(DesktopTranslationViewport.usesColumns(width: 460, preferences: preferences), mode.rawValue)
        }

        preferences.fontSize = 39
        XCTAssertFalse(DesktopTranslationViewport.usesColumns(width: 660, preferences: preferences))
        XCTAssertTrue(DesktopTranslationViewport.usesColumns(width: 1000, preferences: preferences))

        preferences.parallelLayout = .stack
        XCTAssertFalse(DesktopTranslationViewport.usesColumns(width: 1000, preferences: preferences))
    }

    func testSpreadsKeepPassageOrderAndLetHeadingsAndIllustrationsSpanThePage() throws {
        let fixture = """
        [
          {"id":"discarded","text":"Discarded","heading":false},
          {"id":"heading","text":"Heading","heading":true},
          {"id":"p1","text":"First","heading":false},
          {"id":"p2","text":"Second","heading":false},
          {"id":"illustration","text":"","heading":false,"resourcePath":"image.png"},
          {"id":"p3","text":"Third","heading":false}
        ]
        """
        var passages = try JSONDecoder().decode([Passage].self, from: Data(fixture.utf8))
        var body = passages[2]
        for number in 4...10 {
            body.id = "p\(number)"
            passages.append(body)
        }
        let spreads = DesktopReadingSpread.chapter(passages.dropFirst())
        XCTAssertEqual(spreads.map { $0.passages.map(\.id) }, [
            ["heading"], ["p1", "p2"], ["illustration"], ["p3", "p4", "p5", "p6", "p7", "p8"], ["p9", "p10"]
        ])
    }

    func testSplitBalancesRenderedHeightsWithoutReorderingParagraphs() {
        XCTAssertEqual(DesktopReadingSpreadLayout.split(heights: [170, 50, 60, 60], spacing: 20), 1)
        XCTAssertEqual(DesktopReadingSpreadLayout.split(heights: [40, 40, 40, 40], spacing: 20), 2)
        XCTAssertEqual(DesktopReadingSpreadLayout.split(heights: [1000, 40], spacing: 20), 1)
    }

    func testRowsKeepBothColumnsReadableWithinTheViewport() {
        let heights: [CGFloat] = [250, 250, 450, 150, 650, 100, 110]
        XCTAssertEqual(DesktopReadingSpreadLayout.rows(heights: heights, spacing: 20, heightLimit: 500), [
            0..<2, 2..<4, 4..<5, 5..<7
        ])
    }
}

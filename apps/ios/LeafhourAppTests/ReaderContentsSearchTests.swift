import XCTest
import LeafhourCore
@testable import Leafhour

@MainActor final class ReaderContentsSearchTests: XCTestCase {
    func testPDFNumbersMatchOneRealPageWithoutLocalizedSubstringMatches() throws {
        let pages = try chapters((1...113).map { "第 \($0) 页" })
        for (query, indices) in [("1", Set([0])), (" 13 ", Set([12])), ("113", Set([112])),
                                 ("114", Set<Int>()), ("0", Set<Int>()), ("-1", Set<Int>())] {
            var projected = false
            let matches = ReaderContentsPanel.titleMatchIndices(chapters: pages, kind: .pdf, query: query) {
                projected = true
                return $0.title
            }
            XCTAssertEqual(matches, indices, "Numeric PDF destinations must remain exact for \(query)")
            XCTAssertFalse(projected, "Known numeric pages need no localized title scan")
        }
    }

    func testNonNumericQueriesStillSearchBothSourceAndLocalizedTitlesAtTheirRealIndices() throws {
        let source = try chapters(["Intro", "A real source heading", "A third heading"])
        let localized = ["ch1": "導入", "ch2": "本当の見出し", "ch3": "第三章"]
        for (query, expected) in [("source", Set([1])), ("見出し", Set([1])), ("第三", Set([2]))] {
            let matches = ReaderContentsPanel.titleMatchIndices(chapters: source, kind: .pdf, query: query) { localized[$0.id] ?? $0.title }
            XCTAssertEqual(matches, expected)
        }
        let numbered = try chapters(["Chapter 1", "Chapter 10"])
        XCTAssertEqual(ReaderContentsPanel.titleMatchIndices(chapters: numbered, kind: .epub, query: "1") { $0.title }, [0, 1])
    }

    private func chapters(_ titles: [String]) throws -> [BookChapter] {
        let rows = titles.enumerated().map { index, title in
            ["id": "ch\(index + 1)", "title": title, "sourcePath": "page-\(index + 1)", "passages": []] as [String: Any]
        }
        return try JSONDecoder().decode([BookChapter].self, from: JSONSerialization.data(withJSONObject: rows))
    }
}

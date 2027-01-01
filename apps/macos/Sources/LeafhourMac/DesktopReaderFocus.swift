import Foundation
import LeafhourCore

struct DesktopPageTurn: Equatable {
    let id = UUID()
    let direction: Int
}

struct DesktopReadingProgress: Equatable {
    var chapter = ""
    var index = 0
    var pages = 0
    var fraction = 0.0
    var minutes = 0
}

struct DesktopChapterMeasure {
    private var chapterID = ""
    private var cumulative: [String: Int] = [:]
    private var total = 0

    init(_ chapter: BookChapter? = nil) {
        guard let chapter else { return }
        chapterID = chapter.id
        for passage in chapter.passages {
            cumulative[passage.id] = total
            total += max(1, passage.text.utf16.count)
        }
    }

    func progress(_ passage: String, index: Int = 0, pages: Int = 0) -> DesktopReadingProgress {
        let fraction = pages > 0 ? Double(index) / Double(pages) : Double(cumulative[passage] ?? 0) / Double(max(1, total))
        // Approximate using source length. This never contributes to recorded reading time.
        return .init(chapter: chapterID, index: index, pages: pages, fraction: fraction,
                     minutes: Int(ceil(Double(total) * (1 - fraction) / 850)))
    }
}

struct DesktopSentenceHit: Equatable {
    let index: Int
    let count: Int
    let translated: Bool

    static func at(_ point: Int, in narration: DesktopNarrationText, translated: Bool) -> Self? {
        guard let index = narration.sentences.firstIndex(where: { NSLocationInRange(point, $0.displayRange) }) else { return nil }
        return Self(index: index, count: narration.sentences.count, translated: translated)
    }

    func range(in narration: DesktopNarrationText, slice: NSRange, translated: Bool, linked: Bool) -> NSRange? {
        // Only hint at the corresponding ordinal when segmentation agrees.
        // Never use this heuristic as a saved selection or citation.
        guard (self.translated == translated || linked), count == narration.sentences.count,
              narration.sentences.indices.contains(index) else { return nil }
        let result = NSIntersectionRange(narration.sentences[index].displayRange, slice)
        return result.length > 0 ? NSRange(location: result.location - slice.location, length: result.length) : nil
    }
}

struct DesktopReaderFocus: Equatable {
    var passage: String
    var sentence: DesktopSentenceHit?

    static func initial(_ passages: ArraySlice<Passage>, requested: String?, backwards: Bool = false) -> String? {
        if backwards { return passages.last?.id }
        if let requested, passages.contains(where: { $0.id == requested }) { return requested }
        return passages.first?.id
    }
}

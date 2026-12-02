import Foundation
import PDFKit
public enum PDFTextAnchor {
    /// Resolve an original-text scalar only when PDFKit exposes the same text and a real glyph.
    public static func locate(_ anchor: ReadingAnchor, source: String, on page: PDFPage) -> ReadingAnchor? {
        guard let content = page.string, content.utf16.elementsEqual(source.utf16),
              anchor.characterOffset >= 0, anchor.characterOffset < content.unicodeScalars.count else { return nil }
        let scalars = content.unicodeScalars
        let start = scalars.index(scalars.startIndex, offsetBy: anchor.characterOffset)
        let offset = String(scalars[..<start]).utf16.count
        let range = (content as NSString).rangeOfComposedCharacterSequence(at: offset)
        guard range.length > 0, NSMaxRange(range) <= page.numberOfCharacters,
              let selection = page.selection(for: range), selection.numberOfTextRanges(on: page) == 1,
              NSLocationInRange(offset, selection.range(at: 0, on: page)) else { return nil }
        let glyph = selection.bounds(for: page).intersection(page.bounds(for: .cropBox))
        guard !glyph.isEmpty, glyph.maxY.isFinite else { return nil }
        var located = anchor
        located.pageY = Double(glyph.maxY)
        return located
    }

    public static func locate(_ anchor: ReadingAnchor, chapter: BookChapter, at index: Int, in original: URL) -> ReadingAnchor? {
        guard anchor.chapterID == chapter.id,
              let passage = chapter.passages.first(where: { $0.id == anchor.passageID }),
              let document = PDFDocument(url: original), let page = document.page(at: index) else { return nil }
        return locate(anchor, source: passage.text, on: page)
    }

    public static func make(selection: PDFSelection, page: PDFPage, chapterID: String, passageID: String) -> ReadingAnchor? {
        guard selection.numberOfTextRanges(on: page) == 1, let content = page.string else { return nil }
        let range = selection.range(at: 0, on: page)
        guard range.location != NSNotFound, range.location >= 0, range.length > 0, range.location <= (content as NSString).length - range.length else { return nil }
        let offset = (content as NSString).substring(to: range.location).unicodeScalars.count
        return ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: offset, pageY: Double(selection.bounds(for: page).maxY))
    }
}

import Foundation

public struct BookFeedSource: Equatable, Sendable {
    public let chapterIndex: Int
    public let anchor: ReadingAnchor
    public let excerpt: String?
    public let pdfPageIndex: Int?
}

public struct BookFeedEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let source: BookFeedSource
}

public enum BookFeedCatalog {
    // The 1986 Free Press scan documented in _briefs/content-contract.md.
    private static let verifiedScan = "sha256-143bef992e8e5d8b1c9a7d7aa895baa8f3bc7be55a9b02cbceef12487a074354"
    private static let openingScanPage = 9
    private static let openingPattern = #"\ba\s+finite\s+game\s+is\s+played\s+for\s+the\s+purpose\s+of\s+winning\s*[,;]\s*an\s+infinite\s+game\s+for\s+the\s+purpose\s+of\s+continuing\s+the\s+play\b[.!?]?"#

    public static func entry(for book: LocalBook) -> BookFeedEntry? {
        let exactScan = book.kind == .pdf && book.cloud == nil && book.sourceVersion == verifiedScan
        let title = book.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let titles = ["finite and infinite games", "有限与无限的游戏", "有限和无限的游戏", "有限與無限的遊戲"]
        let identifiedTitle = titles.contains { candidate in
            title == candidate || title.hasPrefix(candidate + ":") || title.hasPrefix(candidate + "：")
                || title.hasPrefix(candidate + " - ")
        }
        let author = book.author.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let identifiedAuthor = author.isEmpty || author.contains("carse") || author.contains("卡斯") || author.contains("卡爾斯")
        guard exactScan || (identifiedTitle && identifiedAuthor) else { return nil }

        var source: BookFeedSource?
        let chapterIndices = exactScan ? [openingScanPage] : Array(book.chapters.indices.prefix(24))
        for index in chapterIndices where book.chapters.indices.contains(index) {
            let chapter = book.chapters[index]
            for passage in chapter.passages {
                let text = passage.text
                guard let range = text.range(of: openingPattern, options: [.regularExpression, .caseInsensitive]) else { continue }
                guard source == nil,
                      text[range.upperBound...].range(of: openingPattern, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
                let anchor = ReadingAnchor(chapterID: chapter.id, passageID: passage.id,
                                           characterOffset: text[..<range.lowerBound].unicodeScalars.count)
                source = BookFeedSource(chapterIndex: index, anchor: anchor, excerpt: String(text[range]),
                                        pdfPageIndex: exactScan ? index : nil)
            }
        }
        if source == nil, exactScan, book.chapters.indices.contains(openingScanPage) {
            let chapter = book.chapters[openingScanPage]
            if let passage = chapter.passages.first {
                source = BookFeedSource(chapterIndex: openingScanPage,
                                        anchor: ReadingAnchor(chapterID: chapter.id, passageID: passage.id),
                                        excerpt: nil, pdfPageIndex: openingScanPage)
            }
        }
        return source.map { BookFeedEntry(id: "carse-opening", source: $0) }
    }
}

public struct BookFeedProgress: Codable, Equatable, Sendable {
    public var lastCardID: String?
    public private(set) var savedCardIDs: Set<String> = []

    public init() {}

    public func restoredCard(in cardIDs: [String]) -> String? {
        if let lastCardID, cardIDs.contains(lastCardID) { return lastCardID }
        return cardIDs.first
    }

    public mutating func toggleSaved(_ id: String) {
        if savedCardIDs.remove(id) == nil { savedCardIDs.insert(id) }
    }
}

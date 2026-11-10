import Foundation

/// Display-only labels for the checked-in public editions. Never write these
/// values back into a book, a saved position, an export or a user's notes.
public enum PublicBookPresentation {
    public struct Value: Equatable, Sendable {
        public let title: String
        public let author: String
        public let description: String
        public let scopeNote: String
        public let originalTitle: String
    }

    /// Each field is checked independently. A familiar ID cannot authorize
    /// replacing a private book, a custom title, an author override or AI copy.
    public static func project(bookID: String?, visibility: String?, title: String, author: String,
                               description: String = "", scopeNote: String = "",
                               language: InterfaceLanguage = .current()) -> Value {
        guard visibility == "public", let bookID, let edition = editions[bookID], let label = edition.labels[language.rawValue] else {
            return Value(title: title, author: author, description: description, scopeNote: scopeNote, originalTitle: "")
        }
        let matchesTitle = title == edition.title || title == edition.originalTitle
        let displayTitle = matchesTitle ? label.title : title
        return Value(title: displayTitle, author: author == edition.author ? label.author : author,
                     description: description == edition.description ? label.description : description,
                     scopeNote: scopeNote == edition.scopeNote ? label.scopeNote : scopeNote,
                     originalTitle: matchesTitle && displayTitle != edition.originalTitle ? edition.originalTitle : "")
    }

    /// A chapter ID alone is insufficient: public provenance, source structure
    /// and the actual saved source title must all match the known edition.
    /// Pass the current chapter IDs when available to reject ambiguous indexes.
    public static func chapterTitle(bookID: String?, visibility: String?, chapterID: String,
                                    originalTitle: String, structure: String?, chapterIDs: [String]? = nil,
                                    language: InterfaceLanguage = .current()) -> String {
        guard visibility == "public", let bookID, let edition = editions[bookID],
              chapterIDs.map({ $0.filter { $0 == chapterID }.count == 1 }) ?? true else { return originalTitle }
        let matches = edition.chapters.filter { $0.id == chapterID && $0.title == originalTitle && $0.structure == structure }
        guard matches.count == 1, let chapter = matches.first else { return originalTitle }
        return language == .chinese ? chapter.title : chapter.originalTitle
    }

    /// Saved/custom resume labels stay data. Only the edition's exact known
    /// editorial title or its generated chapter prefix can be projected.
    public static func resumeLabel(bookID: String?, visibility: String?, label: String, chapterID: String? = nil,
                                   structure: String?, language: InterfaceLanguage = .current()) -> String {
        guard visibility == "public", let bookID, let edition = editions[bookID] else { return label }
        func generated(_ chapter: Chapter, _ title: String) -> Bool {
            chapter.kind == "body" && title.range(of: "^第 .+ [章卷]$", options: .regularExpression) == nil
        }
        let candidates = edition.chapters.filter { chapter in
            chapter.structure == structure && (chapterID == nil || chapter.id == chapterID)
                && (label == chapter.title || label == chapter.originalTitle
                    || generated(chapter, chapter.title) && label == "第 \(chapter.number) 章 · \(chapter.title)")
        }
        guard candidates.count == 1, let chapter = candidates.first else { return label }
        let title = language == .chinese ? chapter.title : chapter.originalTitle
        guard generated(chapter, title) else { return title }
        let prefix: String
        switch language {
        case .chinese: prefix = "第 \(chapter.number) 章"
        case .japanese: prefix = "第\(chapter.number)章"
        case .english: prefix = "Chapter \(chapter.number)"
        }
        return prefix + " · " + title
    }

    private struct Label: Decodable, Sendable {
        let title: String, author: String, description: String, scopeNote: String
    }
    private struct Chapter: Decodable, Sendable {
        let id: String, title: String, originalTitle: String, structure: String
        let number: Int
        let kind: String
    }
    private struct Edition: Decodable, Sendable {
        let title: String, originalTitle: String, author: String, description: String, scopeNote: String
        let labels: [String: Label]
        let chapters: [Chapter]
    }
    // A malformed bundled table fails closed: source metadata remains visible.
    private static let editions = (try? JSONDecoder().decode([String: Edition].self, from: Data(PublicBookPresentationData.json.utf8))) ?? [:]
}

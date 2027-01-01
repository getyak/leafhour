import Foundation

/// Kept outside the reading state and its sync/export queues. Nothing on the
/// jacket is inferred from private notes, bookmark names, or conversation.
public struct BookBackCover: Codable, Equatable, Sendable {
    public var thought: String
    public var anchors: [ReadingAnchor]

    public init(thought: String = "", anchors: [ReadingAnchor] = []) {
        self.thought = thought
        self.anchors = anchors
    }

    public struct Edition: Sendable {
        let key: String
        public init(book: LocalBook) {
            if let cloud = book.cloud {
                self.init(cloudID: cloud.bookID, contentVersion: cloud.contentVersion)
            } else {
                self.init(["device", book.id, book.sourceVersion])
            }
        }
        public init(cloudID: String, contentVersion: String) {
            self.init(["cloud", cloudID, contentVersion])
        }
        private init(_ fields: [String]) {
            key = Disk.hash(Data(fields.map { "\($0.utf8.count):\($0)" }.joined().utf8))
        }
    }

    public struct Place: Identifiable, Sendable, Equatable {
        public let id: ReadingAnchor
        public let chapterTitle: String
        public let chapterNumber: Int
        public let paragraph: Int?
    }

    public static func place(_ anchor: ReadingAnchor, in book: LocalBook) -> Place? {
        guard let i = book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return nil }
        let chapter = book.chapters[i]
        guard let j = chapter.passages.firstIndex(where: { $0.id == anchor.passageID }),
              anchor.characterOffset >= 0,
              anchor.characterOffset <= chapter.passages[j].text.unicodeScalars.count else { return nil }
        return Place(id: ReadingAnchor(chapterID: chapter.id, passageID: anchor.passageID),
                     chapterTitle: chapter.title, chapterNumber: i + 1,
                     paragraph: book.kind == .pdf ? nil : j + 1)
    }

    public static func places(book: LocalBook, state: ReaderState, selected: [ReadingAnchor]) -> [Place] {
        let bookmarks = (state.bookmarks ?? []).filter { $0.isValid(in: book) }.map(\.anchor)
        let anchors = selected + [state.anchor].compactMap { $0 } + bookmarks + state.notes.map(\.anchor)
        var seen = Set<ReadingAnchor>()
        return anchors.compactMap { anchor in
            guard let place = place(anchor, in: book), seen.insert(place.id).inserted else { return nil }
            return place
        }
    }
}

extension OfflineLibrary {
    /// Validate and read inside one actor turn so an edition replacement cannot
    /// attach new private notes to an already displayed jacket.
    public func backCoverState(for book: LocalBook) throws -> ReaderState {
        let current = try shelfBook(book.id)
        guard current.sourceVersion == book.sourceVersion, current.cloud == book.cloud else {
            throw LibraryError.invalid("书籍版本已变化。")
        }
        return try state(book.id)
    }

    public func backCover(for edition: BookBackCover.Edition) throws -> BookBackCover {
        let url = root.appendingPathComponent("back-covers/\(edition.key).json")
        guard Disk.fm.fileExists(atPath: url.path) else { return BookBackCover() }
        return try Disk.read(BookBackCover.self, from: url)
    }

    public func saveBackCover(_ cover: BookBackCover, for edition: BookBackCover.Edition) throws {
        let folder = root.appendingPathComponent("back-covers", isDirectory: true)
        try Disk.directory(folder)
        let url = folder.appendingPathComponent(edition.key + ".json")
        if cover == BookBackCover() {
            if Disk.fm.fileExists(atPath: url.path) { try Disk.fm.removeItem(at: url) }
        } else {
            try Disk.write(cover, to: url)
        }
    }
}

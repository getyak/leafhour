import Foundation

/// A profile's last explicitly started audiobook. Exact text offsets stay in ReaderState.
public struct ListeningResume: Codable, Equatable, Sendable {
    public var bookID: String
    public var sourceVersion: String
    public var voiceID: String
    public var speed: Double

    public init(bookID: String, sourceVersion: String, voiceID: String, speed: Double) {
        self.bookID = bookID; self.sourceVersion = sourceVersion; self.voiceID = voiceID; self.speed = speed
    }
}

extension OfflineLibrary {
    public func listeningResume() throws -> ListeningResume? {
        let url = root.appendingPathComponent("listening-session.json")
        guard Disk.fm.fileExists(atPath: url.path) else { return nil }
        let value = try Disk.read(ListeningResume.self, from: url)
        try Disk.validID(value.bookID)
        let archived = try localArchivedBookIDs()
        guard !archived.contains(value.bookID), value.speed.isFinite, (0.5...5).contains(value.speed),
              let book = try? indexedBook(value.bookID, at: bookDirectory(value.bookID)), book.sourceVersion == value.sourceVersion else { return nil }
        return value
    }

    public func saveListeningResume(_ value: ListeningResume?) throws {
        let url = root.appendingPathComponent("listening-session.json")
        guard let value else {
            if Disk.fm.fileExists(atPath: url.path) { try Disk.fm.removeItem(at: url) }
            return
        }
        try Disk.validID(value.bookID)
        guard value.speed.isFinite, (0.5...5).contains(value.speed),
              try indexedBook(value.bookID, at: bookDirectory(value.bookID)).sourceVersion == value.sourceVersion else {
            throw LibraryError.invalid("听书位置与当前原件不匹配，未覆盖已有记录。")
        }
        try Disk.write(value, to: url)
    }
}

import Foundation
import CryptoKit

public struct ReadingPositionRecovery: Codable, Equatable, Sendable {
    public var anchor: ReadingAnchor
    public var activityAt: Date?
    public var revision: Int
    public var origin: String
    public init(anchor: ReadingAnchor, activityAt: Date?, revision: Int, origin: String) {
        self.anchor = anchor; self.activityAt = activityAt; self.revision = revision; self.origin = origin
    }
}

public struct CloudSyncMetadata: Codable, Equatable, Sendable {
    public var syncedNotes: [String: String] = [:]
    public var syncedNoteBodies: [String: String] = [:]
    public var noteConflict: Bool = false
    public var noteErrors: [String: String] = [:]
    public var positionRevision: Int = 0
    public var lastSyncedViewMode: String?
    public var lastSyncedTranslationVariant: String?
    public var lastSyncedAnchor: ReadingAnchor?
    public var lastSyncedActivityAt: Date?
    public var remoteActivityAt: Date?
    public var readingTimeError: String?
    public var positionConflict: Bool = false
    /// A deliberate device choice stays authoritative across queued/background pulls.
    public var explicitDeviceChoice: Bool?
    public var remoteAnchor: ReadingAnchor?
    public var remotePositionRevision: Int?
    public var lastError: String?
    /// Independent listening locator sync. Optional so existing metadata files
    /// decode without a migration; absent means zero.
    public var listeningPositionRevision: Int? = nil
    public var lastSyncedListeningPosition: ReaderListeningPosition?
    public var listeningConflict: Bool? = nil
    public var remoteListeningPosition: ReaderListeningPosition?
    public var remoteListeningPositionRevision: Int? = nil
    /// Set when a remote reading locator was rejected (wrong edition, changed
    /// translation, ambiguous context) instead of silently mapping fractions.
    public var positionIssue: String?
    public init() {}

    public var pendingPositionChoice: ReadingPositionRecovery? {
        guard positionConflict, let remoteAnchor, let remotePositionRevision else { return nil }
        return ReadingPositionRecovery(anchor: remoteAnchor, activityAt: remoteActivityAt,
                                       revision: remotePositionRevision, origin: "remote")
    }

    fileprivate func hasPendingPosition(_ state: ReaderState, book: LocalBook) -> Bool {
        let changedPreferences = state.preferences.viewMode.rawValue != (lastSyncedViewMode ?? "source")
            || state.preferences.translationVariant.rawValue != (lastSyncedTranslationVariant ?? "literal")
        // An untouched first-page hint has no observed reading event.
        let start = book.cachedOpeningAnchor ?? book.readingStartAnchor
        let untouchedStart = state.lastActivityAt == nil && lastSyncedAnchor == nil
            && start != nil && state.anchor == start && !positionConflict
        let changedAnchor = state.anchor != lastSyncedAnchor && !untouchedStart
        if state.listeningPosition != nil, state.listeningPosition != lastSyncedListeningPosition { return true }
        return changedAnchor || changedPreferences || state.lastActivityAt != lastSyncedActivityAt
    }
}

public struct ReadingNotesPreview: Sendable {
    public enum Availability: Equatable, Sendable { case current, cached, unavailable }
    public enum SyncStatus: Equatable, Sendable { case pending, notConfirmed }
    public let notes: [ReaderNote]
    public let availability: Availability
    public let syncStatus: [UUID: SyncStatus]
    public var isCached: Bool { availability == .cached }
}

public struct CloudReadingStartHint: Sendable {
    public var identity: CloudBookIdentity
    public var anchor: ReadingAnchor
    public init(identity: CloudBookIdentity, anchor: ReadingAnchor) { self.identity = identity; self.anchor = anchor }
}

public struct CloudReadingCopy: Sendable {
    public var identity: CloudBookIdentity
    public var title: String
    public var author: String
    public var chapters: [BookChapter]
    public var content: Data
    public var readingStart: CloudReadingStartHint?
    public var usesChapterCache: Bool
    public var openingAnchor: ReadingAnchor?
    public init(identity: CloudBookIdentity, title: String, author: String, chapters: [BookChapter], content: Data, readingStart: CloudReadingStartHint? = nil, usesChapterCache: Bool = false, openingAnchor: ReadingAnchor? = nil) {
        self.identity = identity; self.title = title; self.author = author; self.chapters = chapters; self.content = content
        self.readingStart = readingStart
        self.usesChapterCache = usesChapterCache
        self.openingAnchor = openingAnchor
    }
}

/// The service supplies only IDs, never an inferred heading or a source-file path.
enum CloudReadingStartResolver {
    static let maximumContentBytes = 32 * 1024 * 1024
    private static let maximumMetadataBytes = 16 * 1024
    static func validated(_ hint: CloudReadingStartHint?, identity: CloudBookIdentity, chapters: [BookChapter]) -> ReadingAnchor? {
        guard let hint, hint.identity == identity, hint.anchor.characterOffset == 0, hint.anchor.pageY == nil, hint.anchor.resourceY == nil,
              identity.ownerID.utf8.count + identity.bookID.utf8.count + identity.contentVersion.utf8.count + hint.anchor.chapterID.utf8.count + hint.anchor.passageID.utf8.count <= maximumMetadataBytes,
              let chapter = chapters.first(where: { $0.id == hint.anchor.chapterID }),
              chapter.passages.contains(where: { $0.id == hint.anchor.passageID }) else { return nil }
        return ReadingAnchor(chapterID: chapter.id, passageID: hint.anchor.passageID)
    }
    static func hint(from manifest: CloudJSON, identity: CloudBookIdentity, chapters: [BookChapter]) -> CloudReadingStartHint? {
        let start = manifest["readingStart"]
        guard manifest["bookId"].string == identity.bookID, manifest["contentVersion"].string == identity.contentVersion,
              Set(start.object.keys) == ["chapterId", "passageId"],
              let chapter = start["chapterId"].string, let passage = start["passageId"].string,
              identity.bookID.utf8.count + identity.contentVersion.utf8.count + chapter.utf8.count + passage.utf8.count <= maximumMetadataBytes else { return nil }
        let hint = CloudReadingStartHint(identity: identity, anchor: ReadingAnchor(chapterID: chapter, passageID: passage))
        return validated(hint, identity: identity, chapters: chapters) == nil ? nil : hint
    }
    /// Called on OfflineLibrary's actor after package verification. Only the
    /// small envelope is decoded; sections are not materialized as CloudJSON.
    static func legacy(at url: URL, identity: CloudBookIdentity, chapters: [BookChapter]) -> ReadingAnchor? {
        guard let size = try? Disk.size(url), size > 0, size <= Int64(maximumContentBytes),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
              metadata.bookId == identity.bookID, metadata.contentVersion == identity.contentVersion,
              let start = metadata.readingStart,
              metadata.bookId.utf8.count + metadata.contentVersion.utf8.count + start.chapterId.utf8.count + start.passageId.utf8.count <= maximumMetadataBytes else { return nil }
        return validated(CloudReadingStartHint(identity: identity, anchor: ReadingAnchor(chapterID: start.chapterId, passageID: start.passageId)), identity: identity, chapters: chapters)
    }
    private struct Metadata: Decodable {
        let bookId: String
        let contentVersion: String
        let readingStart: Start?
    }
    private struct Start: Decodable {
        let chapterId: String
        let passageId: String
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            guard Set(values.allKeys.map(\.stringValue)) == ["chapterId", "passageId"] else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unexpected reading-start fields"))
            }
            chapterId = try values.decode(String.self, forKey: Key(stringValue: "chapterId")!)
            passageId = try values.decode(String.self, forKey: Key(stringValue: "passageId")!)
        }
    }
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
}

public struct CloudDownloadProgress: Equatable, Sendable {
    public let completedChapters: Int
    public let totalChapters: Int
    public var fraction: Double { totalChapters > 0 ? Double(completedChapters) / Double(totalChapters) : 0 }
}

public extension CloudLibraryClient {
    func shelf(ownerID: String) async throws -> [CloudShelfBook] {
        let value = try CloudJSON.decode(await data(path: "/api/library?view=books", ownerID: ownerID))
        guard value["user"]["id"].string == ownerID else { throw CloudRequestError(status: 409, message: "账号已切换，未载入其他书房。") }
        return value["books"].array.compactMap(CloudShelfBook.init(json:))
    }
    func downloadReadingCopy(_ remote: CloudShelfBook, ownerID: String, chunkStore: NativeCopyChunkStore? = nil,
                             progress: (@Sendable (CloudDownloadProgress) async -> Void)? = nil) async throws -> CloudReadingCopy {
        try await downloadReadingCopy(remote, ownerID: ownerID, chunkStore: chunkStore, onArchiveProgress: nil, progress: progress)
    }

    func downloadReadingCopy(_ remote: CloudShelfBook, ownerID: String, chunkStore: NativeCopyChunkStore? = nil,
                             onArchiveProgress: (@Sendable (Double) async -> Void)?, progress: (@Sendable (CloudDownloadProgress) async -> Void)? = nil) async throws -> CloudReadingCopy {
        let marker = try readingDownloadGeneration(ownerID: ownerID)
        let copy: CloudReadingCopy
        if let prepared = try await downloadNativeReadingCopy(remote, ownerID: ownerID, chunkStore: chunkStore, onArchiveProgress: onArchiveProgress, progress: progress) {
            copy = prepared
        } else {
            copy = try await downloadLegacyReadingCopy(remote, ownerID: ownerID, progress: progress)
        }
        try validateReadingDownload(ownerID: ownerID, generation: marker)
        return copy
    }
    private func downloadLegacyReadingCopy(_ remote: CloudShelfBook, ownerID: String, progress: (@Sendable (CloudDownloadProgress) async -> Void)?) async throws -> CloudReadingCopy {
        let path = "/api/library/books/" + CloudJSON.component(remote.id)
        var manifest = try await readingJSON(path: path + "/reading-manifest", ownerID: ownerID)
        guard manifest["bookId"].string == remote.id, let version = manifest["contentVersion"].string else { throw CloudRequestError(status: 409, message: "书籍版本无法核对，请重新打开书房。") }
        guard manifest["chapters"].array.count <= 5000 else { throw CloudRequestError(status: 413, message: "章节较多，暂不能整本下载。原书仍保留在云端。") }
        var downloadBytes = try JSONEncoder().encode(manifest).count
        var passageIDs: Set<String> = [], chapterIDs: Set<String> = []
        var chapters: [BookChapter] = [], sections: [CloudJSON] = []
        let totalChapters = manifest["chapters"].array.count
        await progress?(CloudDownloadProgress(completedChapters: 0, totalChapters: totalChapters))
        for chapter in manifest["chapters"].array {
            try Task.checkCancellation()
            guard let chapterID = chapter["id"].string else { throw CloudRequestError(status: 409, message: "章节目录不完整，尚未标为离线可用。") }
            let value = try await readingJSON(path: path + "/chapters/" + CloudJSON.component(chapterID) + "?contentVersion=" + CloudJSON.component(version), ownerID: ownerID)
            guard value["bookId"].string == remote.id, value["contentVersion"].string == version, value["chapterId"].string == chapterID else { throw CloudRequestError(status: 409, message: "书籍已更新，请重新下载，现有副本仍保留。") }
            downloadBytes += try JSONEncoder().encode(value).count
            guard downloadBytes <= 32 * 1024 * 1024, chapterIDs.insert(chapterID).inserted else { throw CloudRequestError(status: 413, message: "书籍超过离线容量或目录重复，未标为下载完成。") }
            var passages: [Passage] = []
            for section in value["sections"].array {
                guard section["chapterId"].string == chapterID else { throw CloudRequestError(status: 409, message: "章节归属不一致，未保存离线副本。") }
                sections.append(section)
                for row in section["paragraphs"].array {
                    guard let id = row["id"].string, let text = row["original"].string else { throw CloudRequestError(status: 409, message: "正文尚未完整下载。") }
                    guard passageIDs.insert(id).inserted, passageIDs.count <= 100_000 else { throw CloudRequestError(status: 409, message: "正文段落标识重复或超出离线容量。") }
                    passages.append(Passage(id: id, text: text, heading: row["source"]["type"].string == "heading"))
                }
            }
            if !passages.isEmpty {
                chapters.append(BookChapter(id: chapterID, title: CloudShelfBook.title(chapter["title"]), sourcePath: chapterID,
                                            passages: passages, translationSourceTitle: chapter["titleOriginal"].string,
                                            titleTranslations: chapter["titleTranslations"].object.compactMapValues(\.string)))
            }
            await progress?(CloudDownloadProgress(completedChapters: chapterIDs.count, totalChapters: totalChapters))
            try Task.checkCancellation()
        }
        guard !chapters.isEmpty else { throw CloudRequestError(status: 409, message: "这本书暂时没有可下载的文字正文，请在网页查看原件。") }
        if let snapshot = manifest["readingCache"]["snapshotId"].string {
            let current = try await readingJSON(path: path + "/reading-manifest", ownerID: ownerID)
            guard current["contentVersion"].string == version, current["readingCache"]["snapshotId"].string == snapshot else { throw CloudRequestError(status: 409, message: "正文或译文刚刚更新，请重试下载。已有副本仍保留。") }
        }
        var object = manifest.object; object["sections"] = .array(sections); manifest = .object(object)
        try Task.checkCancellation()
        let identity = CloudBookIdentity(ownerID: ownerID, bookID: remote.id, contentVersion: version, sourceFormat: manifest["source"]["format"].string ?? "text")
        return CloudReadingCopy(identity: identity, title: CloudShelfBook.title(manifest["title"]), author: manifest["author"].string ?? remote.author, chapters: chapters, content: try JSONEncoder().encode(manifest), readingStart: CloudReadingStartResolver.hint(from: manifest, identity: identity, chapters: chapters))
    }
    func readingChapter(bookID: String, chapterID: String, contentVersion: String, ownerID: String, targetLanguage: ReadingLanguage = .zh) async throws -> CloudJSON {
        try await readingJSON(path: "/api/library/books/" + CloudJSON.component(bookID) + "/chapters/" + CloudJSON.component(chapterID) + "?contentVersion=" + CloudJSON.component(contentVersion) + (targetLanguage == .zh ? "" : "&targetLanguage=" + targetLanguage.rawValue), ownerID: ownerID)
    }
    /// The web transport switches to stable base64 parts for a chapter over its response limit.
    internal func readingJSON(path: String, ownerID: String) async throws -> CloudJSON {
        let first = try CloudJSON.decode(await data(path: path, ownerID: ownerID))
        guard first["kind"].string == "leafhour-book-transfer-v1" else { return first }
        guard let snapshot = first["snapshot"].string, snapshot.count == 64, let total = first["totalBytes"].number,
              total > 0, total <= 32 * 1024 * 1024, first["partBytes"].number == 1_048_576 else { throw CloudRequestError(status: 409, message: "章节分段回执不完整。") }
        var result = Data()
        while result.count < Int(total) {
            let offset = result.count
            let separator = path.contains("?") ? "&" : "?"
            let part = try CloudJSON.decode(await data(path: path + separator + "offset=\(offset)&snapshot=" + CloudJSON.component(snapshot), ownerID: ownerID))
            let expectedLength = min(1_048_576, Int(total) - offset)
            guard part["kind"].string == "leafhour-book-part-v1", part["snapshot"].string == snapshot, part["offset"].number == Double(offset), part["totalBytes"].number == total,
                  let encoded = part["data"].string, let bytes = Data(base64Encoded: encoded), bytes.count == expectedLength,
                  part["nextOffset"] == (offset + expectedLength < Int(total) ? .number(Double(offset + expectedLength)) : .null) else { throw CloudRequestError(status: 409, message: "章节版本已变化，未混合保存正文。") }
            result.append(bytes)
        }
        guard result.count == Int(total), Disk.hash(result) == snapshot else { throw CloudRequestError(status: 409, message: "章节尚未完整下载。") }
        return try CloudJSON.decode(result)
    }
}

/// Disk state is the durable outbox: only acknowledged note IDs and the last
/// acknowledged anchor are marked synced. A failed request leaves local edits pending.
public actor CloudBookSync {
    private let client: CloudLibraryClient
    private let library: OfflineLibrary
    private struct Work {
        var id: UUID
        var task: Task<Void, Error>
        var activePull: Bool?
        var pendingPull: Bool?
    }
    private struct PositionWriteRace: Error {}
    private var running: [String: Work] = [:]
    private var deferred: [String: Task<Void, Never>] = [:]
    private var readingBooks: [String: UUID] = [:]
    private var openingBooks: [String: UUID] = [:]
    public init(client: CloudLibraryClient, library: OfflineLibrary) { self.client = client; self.library = library }
    public func claimReadingBook(_ bookID: String, token: UUID, opening: Bool = false) async {
        readingBooks[bookID] = token
        if opening { openingBooks[bookID] = token }
        await library.claimReadingOwnership(bookID, token: token)
    }
    public func releaseReadingBook(_ bookID: String, token: UUID) async {
        if readingBooks[bookID] == token { readingBooks[bookID] = nil }
        if openingBooks[bookID] == token { openingBooks[bookID] = nil }
        await library.releaseReadingOwnership(bookID, token: token)
    }
    /// Read only: local first presentation never waits for the network. Ordinary
    /// workers may drain notes/time, but cannot publish an opening checkpoint.
    public func openingPosition(_ bookID: String, token: UUID, checkpoint: ReaderState) async throws -> ReadingPositionRecovery? {
        guard openingBooks[bookID] == token, readingBooks[bookID] == token else { return nil }
        var book = try await library.book(bookID)
        guard let identity = book.cloud else { return nil }
        let generation = try await client.readingDownloadGeneration(ownerID: identity.ownerID)
        let records = try CloudJSON.decode(await client.data(path: "/api/library/books/" + CloudJSON.component(identity.bookID) + "/records", ownerID: identity.ownerID))
        guard openingBooks[bookID] == token, readingBooks[bookID] == token else { return nil }
        guard records["bookId"].string == identity.bookID, records["contentVersion"].string == identity.contentVersion else { return nil }
        let metadata = try await library.cloudMetadata(bookID), position = records["position"]
        guard openingBooks[bookID] == token, readingBooks[bookID] == token else { return nil }
        let number: Double
        if position == .null { number = 0 } else {
            guard let value = position["revision"].number else { return nil }
            number = value
        }
        guard metadata.explicitDeviceChoice != true, metadata.pendingPositionChoice == nil,
              number.isFinite, number >= 0, number.rounded() == number, number < Double(Int.max) else { return nil }
        let revision = Int(number)
        guard revision >= metadata.positionRevision, revision >= (metadata.remotePositionRevision ?? 0) else { return nil }
        let activity = position == .null ? nil : ReadingTimeDate.parse(position["observedAt"].string ?? position["updatedAt"].string)
        // A newer listening sentence from another device can hand off the opening
        // view without writing a fabricated reading fraction into the source layer.
        let listeningJSON = records["listeningPosition"]
        let listeningNumber = listeningJSON["revision"].number ?? 0
        if listeningNumber.isFinite, listeningNumber > 0, listeningNumber.rounded() == listeningNumber, listeningNumber < Double(Int.max),
           let listening = Self.listeningPosition(listeningJSON, book: book, identity: identity),
           let listeningAt = ReadingTimeDate.parse(listeningJSON["observedAt"].string ?? listeningJSON["updatedAt"].string),
           activity == nil || listeningAt > activity!,
           !(checkpoint.lastActivityAt.map { listeningAt <= $0 } ?? false),
           !(checkpoint.listeningPosition?.observedAt.map { $0 >= listeningAt } ?? false),
           let chapter = book.chapters.first(where: { $0.id == listening.chapterID }),
           let passage = chapter.passages.first(where: { $0.id == listening.passageID }) {
            let scalar = listening.layer == "original" ? (ReadingLocator.scalarOffset(forUTF16Offset: listening.utf16Offset, in: passage.text) ?? 0) : 0
            let anchor = ReadingAnchor(chapterID: listening.chapterID, passageID: listening.passageID, characterOffset: scalar,
                layer: listening.layer, targetLanguage: listening.layer == "original" ? nil : listening.targetLanguage,
                layerOffset: listening.utf16Offset, layerFingerprint: listening.textFingerprint,
                contextBefore: listening.contextBefore, contextAfter: listening.contextAfter)
            return ReadingPositionRecovery(anchor: anchor, activityAt: listeningAt, revision: revision, origin: "remote")
        }
        if let local = checkpoint.lastActivityAt, let activity, local >= activity { return nil }
        if activity == nil, revision == metadata.positionRevision { return nil }
        if book.hasOnlySomeChapters, let chapterID = position["chapterId"].string,
           book.chapters.contains(where: { $0.id == chapterID && $0.passages.isEmpty }) {
            let chapter = try await client.readingChapter(bookID: identity.bookID, chapterID: chapterID,
                                                          contentVersion: identity.contentVersion, ownerID: identity.ownerID)
            try await client.validateReadingDownload(ownerID: identity.ownerID, generation: generation)
            guard openingBooks[bookID] == token, readingBooks[bookID] == token else { return nil }
            book = try await library.cacheReadingChapter(chapter, bookID: bookID, chapterID: chapterID, identity: identity)
        }
        guard openingBooks[bookID] == token, readingBooks[bookID] == token, let anchor = Self.anchor(position, book: book) else { return nil }
        return ReadingPositionRecovery(anchor: anchor, activityAt: activity, revision: revision, origin: "remote")
    }
    /// Acknowledge only an exact locally persisted candidate, while this opening
    /// still owns the book. New local work remains pending for the next CAS.
    public func finishOpening(_ bookID: String, token: UUID, accepted: ReadingPositionRecovery? = nil) async throws {
        while let current = running[bookID] { _ = try? await current.task.value }
        guard openingBooks[bookID] == token, readingBooks[bookID] == token else { return }
        let marker = UUID()
        let work = Task {
            defer {
                if openingBooks[bookID] == token { openingBooks[bookID] = nil }
                finishWork(bookID, marker: marker)
            }
            try await library.acknowledgeOpeningPosition(bookID, token: token, accepted: accepted)
            if openingBooks[bookID] == token { openingBooks[bookID] = nil }
            try await drainSynchronization(bookID, marker: marker, firstPull: nextSynchronization(bookID, marker: marker))
        }
        running[bookID] = Work(id: marker, task: work, activePull: nil)
        try await work.value
        schedule(bookID)
    }
    public func schedule(_ bookID: String) {
        deferred[bookID]?.cancel()
        deferred[bookID] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)); try Task.checkCancellation(); try await self?.synchronize(bookID, pull: false) } catch {}
        }
    }
    /// Discovers edits that survived a restart without the in-memory scheduler.
    public func hasPendingChanges(_ book: LocalBook) async throws -> Bool {
        guard book.cloud != nil else { return false }
        let state = try await library.state(book.id)
        let metadata = try await library.cloudMetadata(book.id)
        if state.anchor != nil, metadata.hasPendingPosition(state, book: book) { return true }
        if state.listeningPosition != nil, state.listeningPosition != metadata.lastSyncedListeningPosition { return true }
        if state.notes.contains(where: { metadata.syncedNotes[$0.id.uuidString] == nil }) { return true }
        return try await !library.readingTimeLedger(bookID: book.id).pending.isEmpty
    }
    public func synchronize(_ bookID: String, pull: Bool = true) async throws {
        if var current = running[bookID] {
            // A push represents a new disk checkpoint. Merge checkpoints arriving
            // after this worker captured its snapshot into one subsequent pass.
            // Concurrent callers of an already running pull can share that pull.
            if !pull || current.activePull != true {
                current.pendingPull = (current.pendingPull ?? false) || pull
                running[bookID] = current
            }
            try await current.task.value
            return
        }
        let marker = UUID()
        let work = Task {
            defer { finishWork(bookID, marker: marker) }
            try await drainSynchronization(bookID, marker: marker, firstPull: pull)
        }
        running[bookID] = Work(id: marker, task: work, activePull: pull)
        try await work.value
    }
    private func finishWork(_ bookID: String, marker: UUID) {
        if running[bookID]?.id == marker { running.removeValue(forKey: bookID) }
    }
    private func nextSynchronization(_ bookID: String, marker: UUID) -> Bool? {
        guard var current = running[bookID], current.id == marker else { return nil }
        let next = current.pendingPull
        current.pendingPull = nil; current.activePull = next
        running[bookID] = current
        return next
    }
    private func drainSynchronization(_ bookID: String, marker: UUID, firstPull: Bool?) async throws {
        var next = firstPull
        while let pull = next {
            // Failure ends this worker and reaches every waiter. Pending disk
            // edits stay in the outbox until a later explicit or scheduled retry.
            guard try await synchronizeWithPositionRetry(bookID, pull: pull) else { return }
            next = nextSynchronization(bookID, marker: marker)
        }
    }
    private func synchronizeWithPositionRetry(_ bookID: String, pull: Bool, explicitDeviceResolution: Bool = false) async throws -> Bool {
        do {
            return try await performSynchronization(bookID, pull: pull, explicitDeviceResolution: explicitDeviceResolution, retryPositionWrite: true)
        } catch is PositionWriteRace {
            // The CAS write was rejected. Read a fresh account snapshot and apply
            // the same position rules once, including newer activity on either device.
            return try await performSynchronization(bookID, pull: pull, explicitDeviceResolution: explicitDeviceResolution, retryPositionWrite: false)
        }
    }
    private func performSynchronization(_ bookID: String, pull: Bool, explicitDeviceResolution: Bool = false, retryPositionWrite: Bool) async throws -> Bool {
        let book = try await library.book(bookID)
        guard let identity = book.cloud else { return true }
        var metadata = try await library.cloudMetadata(bookID)
        var canDrain = true
        do {
            let path = "/api/library/books/" + CloudJSON.component(identity.bookID)
            // Time is its own durable stream. Note or bookmark conflicts cannot
            // prevent already captured intervals from reaching the account.
            do {
                for submitted in try await library.readingTimeLedger(bookID: bookID).pending {
                    let bytes = try await client.data(path: path + "/reading-sessions", method: "POST", body: submitted.wireData(), ownerID: identity.ownerID)
                    try await library.acknowledgeReadingTime(ReadingTimeSnapshot(wireData: bytes), submitted: submitted, bookID: bookID, ownerID: identity.ownerID)
                }
                metadata.readingTimeError = nil
            } catch let error as CloudRequestError where error.status == 401 || error.status == 403 { throw error }
            catch { metadata.readingTimeError = error.localizedDescription; canDrain = false }
            let records = try CloudJSON.decode(await client.data(path: path + "/records", ownerID: identity.ownerID))
            guard records["bookId"].string == identity.bookID, records["contentVersion"].string == identity.contentVersion else { throw CloudRequestError(status: 409, message: "书籍内容已更新，旧副本与个人记录仍保留，请重新下载新版。") }
            let pull = pull && (explicitDeviceResolution || readingBooks[bookID] == nil)
            if metadata.explicitDeviceChoice != true { metadata.positionConflict = false }
            var state = try await library.state(bookID)
            let snapshot = state
            let byID = try Self.syncPassages(book)
            if pull { Self.mergeAuthoredNotes(records, identity: identity, passages: byID, notes: &state.notes, metadata: &metadata) }
            metadata.noteErrors = [:]
            let pendingNotes = snapshot.notes.filter { metadata.syncedNotes[$0.id.uuidString] == nil }
            let existingComments = pendingNotes.isEmpty ? [:] : Self.commentsByUUID(records)
            for note in pendingNotes {
                let key = note.id.uuidString, id = key.lowercased()
                guard (note.body as NSString).length <= 2000 else {
                    metadata.noteErrors[key] = "这条笔记超过云端 2000 字元上限，完整内容仍保存在设备，可从书籍详情导出。"
                    continue
                }
                let payload = Self.noteSubmission(note, identity: identity)
                do {
                    if let existing = existingComments[note.id] {
                        guard existing.count == 1, let record = existing.first,
                              Self.matchesNoteReceipt(record, submitted: payload, identity: identity) else {
                            throw CloudRequestError(status: 409, message: "云端已有同标识笔记，无法核对原文与正文。本机笔记仍保留。")
                        }
                    } else {
                        let receipt = try CloudJSON.decode(await client.data(path: path + "/comments", method: "POST",
                            body: CloudJSON.encode(payload), ownerID: identity.ownerID))
                        guard Self.matchesNoteReceipt(receipt, submitted: payload, identity: identity) else {
                            throw CloudRequestError(status: 502, message: "书房尚未确认这条笔记，本机笔记仍保留。")
                        }
                    }
                    metadata.syncedNotes[key] = id; metadata.syncedNoteBodies[key] = note.body
                    metadata = try await library.saveSynchronizationMetadata(metadata, bookID: bookID, preservePositionChoice: !explicitDeviceResolution)
                } catch let error as CloudRequestError {
                    if error.status == 401 || error.status == 403 { throw error }
                    canDrain = false
                    metadata.noteErrors[key] = "这条笔记尚未同步：" + error.localizedDescription
                    if error.status >= 500 { break }
                } catch {
                    canDrain = false
                    metadata.noteErrors[key] = "这条笔记尚未同步，内容仍保存在设备。"
                    break
                }
            }
            // Opening can acquire ownership while an older pull awaits a note
            // POST. Re-read as push before adopting any remote records/position.
            if pull, !explicitDeviceResolution, readingBooks[bookID] != nil { return try await performSynchronization(bookID, pull: false, retryPositionWrite: retryPositionWrite) }
            // Opening defers ordinary writes, but a verified explicit choice
            // can commit while the initial read is still in flight.
            if openingBooks[bookID] == nil || explicitDeviceResolution {
            let position = records["position"]
            let revisionNumber = position["revision"].number ?? 0
            guard revisionNumber >= 0, revisionNumber.rounded() == revisionNumber, revisionNumber < Double(Int.max) else {
                throw CloudRequestError(status: 502, message: "书房的阅读位置版本无法核对，本机记录仍保留。")
            }
            let remoteRevision = Int(revisionNumber)
            let remoteAnchor = Self.anchor(position, book: book)
            let remoteActivity = ReadingTimeDate.parse(position["observedAt"].string ?? position["updatedAt"].string)
            let awaitingRemoteChapter = book.hasOnlySomeChapters && remoteAnchor == nil
                && book.chapters.contains { $0.id == position["chapterId"].string && $0.passages.isEmpty }
            let remoteIssue = Self.remotePositionIssue(position, book: book, identity: identity,
                                                         remoteAnchor: remoteAnchor, awaitingRemoteChapter: awaitingRemoteChapter)
            var pendingPosition = metadata.hasPendingPosition(snapshot, book: book)
            if let remoteIssue {
                metadata.positionIssue = remoteIssue
                metadata.positionRevision = max(metadata.positionRevision, remoteRevision)
                metadata.positionConflict = false
                metadata.remoteAnchor = nil
                metadata.remotePositionRevision = remoteRevision
                metadata.remoteActivityAt = remoteActivity
            } else {
                metadata.positionIssue = nil
            }
            let checkpoint = snapshot.anchor.map { anchor in
                Self.positionFields(anchor: anchor, identity: identity, preferences: snapshot.preferences,
                                    count: byID[anchor.passageID]?.text.unicodeScalars.count ?? 0,
                                    observedAt: snapshot.lastActivityAt ?? metadata.lastSyncedActivityAt,
                                    supportsSourceOffset: records["sourcePositionOffsets"] == .bool(true))
            }
            let confirmedPosition = pendingPosition && checkpoint.map { fields in
                fields["observedAt"] != nil && Self.matchesPositionReceipt(position, fields: fields, baseRevision: metadata.positionRevision)
            } == true
            var deferredRemote = false
            // The response can be lost after the account commits the write. Match
            // the exact next revision and a known local observation before resuming or rebasing.
            if awaitingRemoteChapter {
                // A newer cross-device checkpoint can target a chapter we have
                // never read. Keep both the local checkpoint and cloud revision.
            } else if confirmedPosition {
                Self.confirmPosition(snapshot, revision: remoteRevision, metadata: &metadata)
                pendingPosition = false
            } else if !explicitDeviceResolution, metadata.explicitDeviceChoice != true, remoteRevision != metadata.positionRevision, let remoteAnchor {
                if pendingPosition, snapshot.anchor != nil, let localActivity = snapshot.lastActivityAt, let remoteActivity, localActivity > remoteActivity {
                    // A real newer offline reading event wins. Retain the displaced
                    // remote checkpoint before rebasing the CAS to this exact GET.
                    try await library.retainPositionRecovery(ReadingPositionRecovery(anchor: remoteAnchor, activityAt: remoteActivity, revision: remoteRevision, origin: "remote"), bookID: bookID)
                    metadata.positionRevision = remoteRevision; metadata.positionConflict = false
                } else if pull {
                    // Legacy records may lack an interaction timestamp. Their
                    // authoritative remote revision is the deterministic fallback;
                    // preserve the device candidate before adopting it quietly.
                    if pendingPosition, let localAnchor = snapshot.anchor, localAnchor != remoteAnchor {
                        try await library.retainPositionRecovery(ReadingPositionRecovery(anchor: localAnchor, activityAt: snapshot.lastActivityAt, revision: metadata.positionRevision, origin: "device"), bookID: bookID)
                    }
                    state.anchor = remoteAnchor; state.lastActivityAt = remoteActivity
                    metadata.lastSyncedAnchor = remoteAnchor; metadata.lastSyncedActivityAt = remoteActivity
                    metadata.lastSyncedViewMode = snapshot.preferences.viewMode.rawValue
                    metadata.lastSyncedTranslationVariant = snapshot.preferences.translationVariant.rawValue
                    metadata.positionRevision = remoteRevision; metadata.positionConflict = false
                    metadata.remoteAnchor = nil; metadata.remotePositionRevision = nil; metadata.remoteActivityAt = nil
                    pendingPosition = false
                } else {
                    // A live reader never jumps or presents an ordinary sync update
                    // as a conflict. Keep the durable baseline until next opening or
                    // an actual newer local interaction, without uploading stale state.
                    metadata.remoteAnchor = remoteAnchor; metadata.remotePositionRevision = remoteRevision; metadata.remoteActivityAt = remoteActivity
                    metadata.positionConflict = false; pendingPosition = false; deferredRemote = true
                }
            }
            if !awaitingRemoteChapter, pendingPosition, var fields = checkpoint {
                if remoteRevision != metadata.positionRevision {
                    metadata.positionConflict = true; metadata.remoteAnchor = remoteAnchor; metadata.remotePositionRevision = remoteRevision; metadata.remoteActivityAt = remoteActivity
                } else {
                    if fields["observedAt"] == nil, let remoteActivity {
                        fields["observedAt"] = .string(ReadingTimeDate.string(remoteActivity))
                    }
                    var payload = fields
                    payload["baseRevision"] = .number(Double(metadata.positionRevision))
                    let body = try CloudJSON.encode(payload)
                    do {
                        let saved = try CloudJSON.decode(await client.data(path: path + "/progress", method: "POST", body: body, ownerID: identity.ownerID))
                        guard Self.matchesPositionReceipt(saved, fields: fields, baseRevision: remoteRevision) else {
                            throw CloudRequestError(status: 502, message: "书房尚未确认阅读位置，本机记录仍保留。")
                        }
                        Self.confirmPosition(snapshot, revision: remoteRevision + 1, metadata: &metadata)
                    } catch let error as CloudRequestError where error.status == 409 {
                        if retryPositionWrite, canDrain { throw PositionWriteRace() }
                        throw error
                    }
                }
            } else if !awaitingRemoteChapter, remoteIssue == nil, pull, !confirmedPosition, remoteRevision != metadata.positionRevision || metadata.lastSyncedAnchor == nil {
                state.anchor = remoteAnchor; state.lastActivityAt = remoteActivity; metadata.lastSyncedAnchor = remoteAnchor; metadata.lastSyncedActivityAt = remoteActivity; metadata.positionRevision = remoteRevision; metadata.positionConflict = false
            } else if !awaitingRemoteChapter, remoteRevision != metadata.positionRevision && !deferredRemote {
                metadata.positionConflict = true; metadata.remoteAnchor = remoteAnchor; metadata.remotePositionRevision = remoteRevision; metadata.remoteActivityAt = remoteActivity
            }
            // Independent listening locator: its revision never moves the reading position.
            let listeningJSON = records["listeningPosition"]
            let remoteListeningNumber = listeningJSON["revision"].number ?? 0
            let remoteListeningRevision = remoteListeningNumber.isFinite && remoteListeningNumber >= 0 && remoteListeningNumber.rounded() == remoteListeningNumber && remoteListeningNumber < Double(Int.max) ? Int(remoteListeningNumber) : 0
            let remoteListening = remoteListeningRevision > 0 ? Self.listeningPosition(listeningJSON, book: book, identity: identity) : nil
            let remoteListeningAt = ReadingTimeDate.parse(listeningJSON["observedAt"].string ?? listeningJSON["updatedAt"].string)
            let currentListeningRevision = metadata.listeningPositionRevision ?? 0
            let localListening = snapshot.listeningPosition
            var pendingListening = localListening != nil && localListening != metadata.lastSyncedListeningPosition
            if remoteListeningRevision > 0, remoteListeningRevision != currentListeningRevision {
                var adoptedRemote = false
                if pull {
                    if let remoteListening {
                        if pendingListening, let localListening, let localAt = localListening.observedAt, let remoteAt = remoteListeningAt, localAt > remoteAt {
                            metadata.listeningPositionRevision = remoteListeningRevision
                            metadata.remoteListeningPosition = remoteListening
                            metadata.remoteListeningPositionRevision = remoteListeningRevision
                        } else {
                            state.listeningPosition = remoteListening
                            metadata.lastSyncedListeningPosition = remoteListening
                            metadata.listeningPositionRevision = remoteListeningRevision
                            metadata.remoteListeningPosition = nil
                            metadata.remoteListeningPositionRevision = nil
                            metadata.listeningConflict = false
                            pendingListening = false
                            adoptedRemote = true
                        }
                    } else if !pendingListening {
                        metadata.listeningPositionRevision = max(currentListeningRevision, remoteListeningRevision)
                    }
                } else {
                    metadata.remoteListeningPosition = remoteListening
                    metadata.remoteListeningPositionRevision = remoteListeningRevision
                }
                if !adoptedRemote, let remoteListening, pendingListening, let localListening, let localAt = localListening.observedAt, let remoteAt = remoteListeningAt, localAt > remoteAt {
                    metadata.listeningPositionRevision = remoteListeningRevision
                }
            } else if remoteListeningRevision > 0, currentListeningRevision == 0, !pendingListening {
                metadata.listeningPositionRevision = remoteListeningRevision
            }
            if pendingListening, let localListening, localListening.sourceVersion == book.sourceVersion,
               let fields = Self.listeningFields(localListening, identity: identity, preferences: snapshot.preferences, observedAt: localListening.observedAt ?? Date()) {
                var payload = fields
                let baseListeningRevision = metadata.listeningPositionRevision ?? 0
                payload["baseRevision"] = .number(Double(baseListeningRevision))
                do {
                    let body = try CloudJSON.encode(payload)
                    let saved = try CloudJSON.decode(await client.data(path: path + "/progress", method: "POST", body: body, ownerID: identity.ownerID))
                    let savedRevision = saved["revision"].number ?? 0
                    guard savedRevision == Double(baseListeningRevision + 1),
                          saved["layerOffset"].number == Double(localListening.utf16Offset),
                          saved["layerFingerprint"].string == localListening.textFingerprint,
                          saved["contentVersion"].string == identity.contentVersion else {
                        throw CloudRequestError(status: 502, message: "书房尚未确认听书位置，本机记录仍保留。")
                    }
                    metadata.lastSyncedListeningPosition = localListening
                    metadata.listeningPositionRevision = Int(savedRevision)
                    metadata.listeningConflict = false
                } catch let error as CloudRequestError where error.status == 409 {
                    if retryPositionWrite && canDrain { throw PositionWriteRace() }
                } catch let error as CloudRequestError {
                    if error.status == 401 || error.status == 403 { throw error }
                    canDrain = false
                    metadata.lastError = "听书位置待同步：" + error.localizedDescription
                } catch {}
            }
            }
            // Pull is used only while no reader owns this book. Push never rewrites its live state.
            if pull, !explicitDeviceResolution, readingBooks[bookID] != nil { return try await performSynchronization(bookID, pull: false, retryPositionWrite: retryPositionWrite) }
            if pull && state != snapshot {
                let saved = try await (explicitDeviceResolution
                    ? library.saveStateIfUnchanged(state, bookID: bookID, expected: snapshot)
                    : library.savePulledStateIfUnchanged(state, bookID: bookID, expected: snapshot))
                if !saved, await library.hasReadingOwnership(bookID), !explicitDeviceResolution { return try await performSynchronization(bookID, pull: false, retryPositionWrite: retryPositionWrite) }
                guard saved else {
                    throw LibraryError.invalid("本机阅读记录刚有更新，已保留最新内容，请稍后重试同步。")
                }
            }
            var issues: [String] = []
            if metadata.positionConflict { issues.append("阅读位置在另一台设备有更新，请选择从哪里继续。") }
            if let message = Self.positionIssueMessage(metadata.positionIssue) { issues.append(message) }
            if metadata.noteConflict { issues.append("部分笔记在两处有修改；本机版本已保留，请在网页核对云端版本。") }
            if let error = metadata.noteErrors.values.sorted().first { issues.append(error) }
            if let error = metadata.readingTimeError { issues.append("阅读时段待同步：" + error) }
            metadata.lastError = issues.isEmpty ? nil : issues.joined(separator: " ")
            metadata = try await library.saveSynchronizationMetadata(metadata, bookID: bookID, preservePositionChoice: !explicitDeviceResolution)
            return canDrain
        } catch let race as PositionWriteRace {
            throw race
        } catch {
            metadata.lastError = error.localizedDescription
            _ = try? await library.saveSynchronizationMetadata(metadata, bookID: bookID, preservePositionChoice: !explicitDeviceResolution)
            throw error
        }
    }
    /// Project the account's latest authored notes without writing a live reader's
    /// position, drafts or synchronization metadata.
    public func readingNotes(_ bookID: String, token: UUID) async throws -> [ReaderNote] {
        try await readingNotesPreview(bookID, token: token, useCacheOnFailure: false).notes
    }

    public func readingNotesPreview(_ bookID: String, token: UUID, useCacheOnFailure: Bool = true) async throws -> ReadingNotesPreview {
        guard readingBooks[bookID] == token else { throw CancellationError() }
        let book = try await library.book(bookID)
        guard let identity = book.cloud else { throw CancellationError() }
        let path = "/api/library/books/" + CloudJSON.component(identity.bookID) + "/records"
        let records: CloudJSON
        let availability: ReadingNotesPreview.Availability
        do {
            let fresh = try CloudJSON.decode(await client.data(path: path, ownerID: identity.ownerID, timeout: 15))
            try Task.checkCancellation()
            guard readingBooks[bookID] == token else { throw CancellationError() }
            guard fresh["bookId"].string == identity.bookID, fresh["contentVersion"].string == identity.contentVersion else {
                throw CloudRequestError(status: 409, message: "The notes belong to another edition.")
            }
            records = fresh
            availability = .current
        } catch {
            try Task.checkCancellation()
            guard useCacheOnFailure, Self.canUseCachedNotes(error) else { throw error }
            if let cache = try? await library.cachedOpenReaderNotes(bookID, token: token, identity: identity) {
                records = cache.records
                availability = .cached
            } else {
                records = .object([:])
                availability = .unavailable
            }
        }
        if availability == .current {
            let rows = Dictionary(uniqueKeysWithValues: ["comments", "questions"].map { key in
                (key, CloudJSON.array(records[key].array.filter { Self.isAuthoredNote($0, identity: identity) }))
            })
            let cache = OfflineLibrary.OpenReaderNoteCache(identity: identity, records: .object(rows))
            try? await library.cacheOpenReaderNotes(cache, bookID: bookID, token: token)
        }
        guard var snapshot = try await library.openReaderNoteSnapshot(bookID, token: token),
              readingBooks[bookID] == token, !Task.isCancelled else { throw CancellationError() }
        let localStatus = Self.noteSyncStatus(snapshot.notes, metadata: snapshot.metadata, records: records, identity: identity)
        Self.mergeAuthoredNotes(records, identity: identity, passages: try Self.syncPassages(book),
                                notes: &snapshot.notes, metadata: &snapshot.metadata)
        return ReadingNotesPreview(notes: snapshot.notes, availability: availability, syncStatus: localStatus)
    }

    private static func canUseCachedNotes(_ error: Error) -> Bool {
        if let request = error as? CloudRequestError { return (500...599).contains(request.status) }
        guard let network = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
                .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed].contains(network.code)
    }

    private static func isAuthoredNote(_ row: CloudJSON, identity: CloudBookIdentity) -> Bool {
        row["origin"].string == "user"
            && (row["bookId"] == .null || row["bookId"].string == identity.bookID)
            && (row["contentVersion"] == .null || row["contentVersion"].string == identity.contentVersion)
    }

    private typealias SyncPassages = [String: (chapterID: String, text: String, isTextual: Bool)]

    private static func syncPassages(_ book: LocalBook) throws -> SyncPassages {
        var byID: SyncPassages = [:]
        for chapter in book.chapters {
            for passage in chapter.passages {
                guard byID[passage.id] == nil else {
                    throw CloudRequestError(status: 409, message: "离线段落标识重复，未上传记录。")
                }
                byID[passage.id] = (chapter.id, passage.text, book.kind != .pdf && passage.resourcePath == nil)
            }
        }
        return byID
    }

    private static func mergeAuthoredNotes(_ records: CloudJSON, identity: CloudBookIdentity,
                                           passages byID: SyncPassages,
                                           notes: inout [ReaderNote], metadata: inout CloudSyncMetadata) {
        metadata.noteConflict = false
        let rows = records["comments"].array.map { ($0, false) } + records["questions"].array.map { ($0, true) }
        for (row, question) in rows {
            guard isAuthoredNote(row, identity: identity), let remoteID = row["id"].string,
                  let passageID = row["passageId"].string, let passage = byID[passageID], let text = row["text"].string else { continue }
            let id = Self.noteID(question ? "question:" + remoteID : remoteID), key = id.uuidString
            let existing = notes.firstIndex(where: { $0.id == id })
            // A local UUID is still pending. Only the upload path can confirm
            // that a server record with that ID contains the submitted note.
            if !question, existing != nil, metadata.syncedNotes[key] == nil, UUID(uuidString: remoteID) != nil { continue }
            let localChanged = existing.map { metadata.syncedNoteBodies[key] != nil && notes[$0].body != metadata.syncedNoteBodies[key] } ?? false
            if row["deletedAt"] != .null {
                if let existing { if localChanged { metadata.noteConflict = true } else { notes.remove(at: existing) } }
                metadata.syncedNotes[key] = remoteID
                continue
            }
            let explicitQuote = row["quote"].string
            let quote = explicitQuote ?? String(passage.text.prefix(200))
            let origin = row["quoteOrigin"].string.flatMap { ["original", "translation"].contains($0) ? $0 : nil }
            var anchor = ReadingAnchor(chapterID: passage.chapterID, passageID: passageID)
            if let existing {
                let local = notes[existing]
                // Cloud comments do not carry a character offset. The
                // same note/quote in this verified content version keeps
                // its local selection, including formatted Markdown text.
                if local.anchor.chapterID == passage.chapterID, local.anchor.passageID == passageID, local.quote == quote,
                   (0...passage.text.unicodeScalars.count).contains(local.anchor.characterOffset) {
                    anchor = local.anchor
                }
            }
            if anchor.characterOffset == 0, anchor.pageY == nil, anchor.resourceY == nil, passage.isTextual,
               origin == "original", row["contentVersion"].string == identity.contentVersion, let explicitQuote,
               let offset = SourceTextOffsets.uniqueScalarOffset(of: explicitQuote, in: passage.text) {
                anchor.characterOffset = offset
            }
            let remoteNote = ReaderNote(id: id, anchor: anchor, quote: quote, body: text,
                                        modifiedAt: Self.date(row["updatedAt"].string ?? row["createdAt"].string),
                                        quoteOrigin: origin, quoteVariant: row["quoteVariant"].string, clientPlatform: row["clientPlatform"].string)
            if let existing {
                if localChanged && notes[existing].body != text { metadata.noteConflict = true }
                else { notes[existing] = remoteNote }
            } else { notes.append(remoteNote) }
            metadata.syncedNotes[key] = remoteID
            if !localChanged { metadata.syncedNoteBodies[key] = text }
        }
    }

    private static func commentsByUUID(_ records: CloudJSON) -> [UUID: [CloudJSON]] {
        var comments: [UUID: [CloudJSON]] = [:]
        for row in records["comments"].array {
            if let id = row["id"].string.flatMap(UUID.init(uuidString:)) { comments[id, default: []].append(row) }
        }
        return comments
    }

    private static func noteSubmission(_ note: ReaderNote, identity: CloudBookIdentity) -> [String: CloudJSON] {
        let translated = note.quoteOrigin == "translation"
        var payload: [String: CloudJSON] = [
            "id": .string(note.id.uuidString.lowercased()), "passageId": .string(note.anchor.passageID),
            "contentVersion": .string(identity.contentVersion), "text": .string(note.body), "origin": .string("user"),
            "quoteOrigin": .string(translated ? "translation" : "original"), "quoteLanguage": .string(translated ? "zh" : "en")
        ]
        if (note.quote as NSString).length <= 4000 { payload["quote"] = .string(note.quote) }
        if let variant = note.quoteVariant, ["literal", "interpretive"].contains(variant) { payload["quoteVariant"] = .string(variant) }
        return payload
    }

    private static func noteSyncStatus(_ notes: [ReaderNote], metadata: CloudSyncMetadata, records: CloudJSON,
                                       identity: CloudBookIdentity) -> [UUID: ReadingNotesPreview.SyncStatus] {
        let pending = notes.filter { metadata.syncedNotes[$0.id.uuidString] == nil }
        guard !pending.isEmpty else { return [:] }
        let comments = commentsByUUID(records)
        var status: [UUID: ReadingNotesPreview.SyncStatus] = [:]
        for note in pending {
            if let matches = comments[note.id], matches.count == 1, let record = matches.first,
               matchesNoteReceipt(record, submitted: noteSubmission(note, identity: identity), identity: identity) { continue }
            status[note.id] = metadata.noteErrors[note.id.uuidString] == nil ? .pending : .notConfirmed
        }
        return status
    }

    private static func matchesNoteReceipt(_ record: CloudJSON, submitted: [String: CloudJSON], identity: CloudBookIdentity) -> Bool {
        guard record["bookId"].string == identity.bookID, record["deletedAt"] == .null,
              ["id", "contentVersion", "passageId", "origin"].allSatisfy({ submitted[$0] == record[$0] }),
              let body = submitted["text"]?.string, let returnedBody = record["text"].string,
              body.utf8.elementsEqual(returnedBody.utf8) else { return false }
        guard let quote = submitted["quote"]?.string else { return record["quote"] == .null }
        return record["quote"].string.map { quote.utf8.elementsEqual($0.utf8) } == true
            && ["quoteOrigin", "quoteLanguage"].allSatisfy { submitted[$0] == record[$0] }
            && (submitted["quoteOrigin"] != .string("translation") || (submitted["quoteVariant"] ?? .null) == record["quoteVariant"])
    }

    /// Explain why a remote position cannot be adopted without touching the
    /// reader's current local position. Shared by synchronization and tests so
    /// changed editions or malformed locators always surface a prompt.
    public static func remotePositionIssue(_ position: CloudJSON, book: LocalBook, identity: CloudBookIdentity,
                                           remoteAnchor: ReadingAnchor?, awaitingRemoteChapter: Bool) -> String? {
        let present = position != .null && position["revision"].number != nil
        guard present, !awaitingRemoteChapter, remoteAnchor == nil else { return nil }
        if let version = position["contentVersion"].string, version != identity.contentVersion { return "version_changed" }
        if position["locatorVersion"].number != nil || position["layer"].string != nil { return "invalid_locator" }
        return position["chapterId"].string == nil || position["passageId"].string == nil ? "invalid_position" : nil
    }
    public static func positionIssueMessage(_ issue: String?) -> String? {
        guard let issue else { return nil }
        if issue == "version_changed" { return "另一台设备的阅读位置来自不同版本，已保留本机位置。" }
        return "另一台设备的阅读位置与当前译本或上下文不一致，已保留本机位置。"
    }
    static func positionFields(anchor: ReadingAnchor, identity: CloudBookIdentity, preferences: ReaderPreferences,
                               count: Int, observedAt: Date?, supportsSourceOffset: Bool) -> [String: CloudJSON] {
        let locator = anchor.locatorVersion == ReadingLocator.version && anchor.layer != nil && anchor.layerOffset != nil
            && anchor.layerFingerprint != nil && anchor.contextBefore != nil && anchor.contextAfter != nil
        let layer = locator ? (anchor.layer ?? "original") : nil
        let translationLayer = layer != nil && layer != "original"
        let targetLanguage = translationLayer ? anchor.targetLanguage : nil
        let validLocator = locator && (layer == "original" || (targetLanguage != nil && isTranslationTarget(targetLanguage)))
        let modeValue: String
        let variantValue: String
        if let layer, validLocator {
            modeValue = layer == "original" ? (preferences.viewMode == .source ? "en" : "parallel")
                : (preferences.viewMode == .parallel ? "parallel" : "zh")
            variantValue = layer == "original" ? preferences.translationVariant.rawValue : layer
        } else {
            modeValue = preferences.viewMode.webMode
            variantValue = preferences.translationVariant.rawValue
        }
        var fields: [String: CloudJSON] = [
            "chapterId": .string(anchor.chapterID), "passageId": .string(anchor.passageID),
            "contentVersion": .string(identity.contentVersion), "offset": .number(0),
            "withinParagraph": .number(count > 0 ? min(1, Double(anchor.characterOffset) / Double(count)) : 0),
            "mode": .string(modeValue), "variant": .string(variantValue)
        ]
        if let observedAt { fields["observedAt"] = .string(ReadingTimeDate.string(observedAt)) }
        if validLocator, let layer, let layerOffset = anchor.layerOffset, let fingerprint = anchor.layerFingerprint,
           let before = anchor.contextBefore, let after = anchor.contextAfter {
            if translationLayer {
                guard let targetLanguage else { return fields }
                fields["locatorVersion"] = .number(Double(ReadingLocator.version))
                fields["layer"] = .string(layer)
                fields["targetLanguage"] = .string(targetLanguage)
                fields["layerOffset"] = .number(Double(layerOffset))
                fields["layerFingerprint"] = .string(fingerprint)
                fields["context"] = .object(["before": .string(before), "after": .string(after)])
            } else if layer == "original" {
                fields["locatorVersion"] = .number(Double(ReadingLocator.version))
                fields["layer"] = .string("original")
                fields["layerOffset"] = .number(Double(layerOffset))
                fields["layerFingerprint"] = .string(fingerprint)
                fields["context"] = .object(["before": .string(before), "after": .string(after)])
            }
        }
        // A translated position has a passage boundary but no corresponding
        // author-text character. Only publish a source coordinate actually known here.
        if supportsSourceOffset, count > 0, (0...count).contains(anchor.characterOffset),
           anchor.resourceY == nil, anchor.pageY == nil,
           anchor.layer == nil || anchor.layer == "original",
           preferences.viewMode == .source || (preferences.viewMode == .parallel && anchor.characterOffset > 0) {
            fields["sourceCharacterOffset"] = .number(Double(anchor.characterOffset))
        }
        return fields
    }

    private static func matchesPositionReceipt(_ receipt: CloudJSON, fields: [String: CloudJSON], baseRevision: Int) -> Bool {
        baseRevision >= 0 && baseRevision < Int.max && receipt["revision"].number == Double(baseRevision + 1)
            && fields.allSatisfy { receipt[$0.key] == $0.value }
    }

    private static func confirmPosition(_ state: ReaderState, revision: Int, metadata: inout CloudSyncMetadata) {
        metadata.positionRevision = revision
        metadata.lastSyncedAnchor = state.anchor
        metadata.lastSyncedActivityAt = state.lastActivityAt
        metadata.lastSyncedViewMode = state.preferences.viewMode.rawValue
        metadata.lastSyncedTranslationVariant = state.preferences.translationVariant.rawValue
        metadata.positionConflict = false
        metadata.positionIssue = nil
        metadata.explicitDeviceChoice = nil
        metadata.remoteAnchor = nil
        metadata.remotePositionRevision = nil
        metadata.remoteActivityAt = nil
    }

    public func resolvePosition(_ bookID: String, useDevice: Bool, expectedRemote: ReadingPositionRecovery? = nil) async throws {
        // Recheck after suspension: another resolver may have acquired this book
        // while multiple callers were waiting for the previous worker.
        while let current = running[bookID] { try await current.task.value }
        let marker = UUID()
        let work = Task {
            defer { finishWork(bookID, marker: marker) }
            guard try await performPositionResolution(bookID, useDevice: useDevice, expectedRemote: expectedRemote) else { return }
            try await drainSynchronization(bookID, marker: marker, firstPull: nextSynchronization(bookID, marker: marker))
        }
        running[bookID] = Work(id: marker, task: work, activePull: nil)
        try await work.value
    }
    private func performPositionResolution(_ bookID: String, useDevice: Bool, expectedRemote: ReadingPositionRecovery?) async throws -> Bool {
        var metadata = try await library.cloudMetadata(bookID)
        if let expectedRemote {
            // Background sync can clear the notice while its exact remote candidate
            // is still available. An explicit tap applies only to that candidate.
            guard expectedRemote.revision >= metadata.positionRevision,
                  metadata.remoteAnchor == expectedRemote.anchor, metadata.remotePositionRevision == expectedRemote.revision,
                  metadata.remoteActivityAt == expectedRemote.activityAt else {
                throw CloudRequestError(status: 409, message: "云端阅读位置已变化，请重新核对后选择。")
            }
        } else if !metadata.positionConflict {
            return true
        }
        guard let revision = metadata.remotePositionRevision else { return true }
        if useDevice {
            guard try await library.state(bookID).anchor != nil else { throw CloudRequestError(status: 409, message: "此设备暂没有可同步的阅读位置，请选择云端位置。") }
            // Choosing this device is an explicit write, even if the user has
            // returned to the previously acknowledged anchor. Keep the conflict
            // context until its CAS write succeeds so failed verification is retryable.
            metadata.positionRevision = revision; metadata.lastSyncedAnchor = nil; metadata.explicitDeviceChoice = true
            try await library.saveCloudMetadata(metadata, bookID: bookID)
            return try await synchronizeWithPositionRetry(bookID, pull: true, explicitDeviceResolution: true)
        } else {
            var state = try await library.state(bookID); state.anchor = metadata.remoteAnchor; state.lastActivityAt = metadata.remoteActivityAt
            metadata.lastSyncedAnchor = metadata.remoteAnchor; metadata.lastSyncedActivityAt = metadata.remoteActivityAt; metadata.positionRevision = revision; metadata.positionConflict = false; metadata.explicitDeviceChoice = nil; metadata.lastError = nil
            try await library.saveState(state, bookID: bookID); try await library.saveCloudMetadata(metadata, bookID: bookID)
            return true
        }
    }
    public static func noteID(_ value: String) -> UUID {
        if let id = UUID(uuidString: value) { return id }
        let bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
    public static func anchor(_ value: CloudJSON, book: LocalBook) -> ReadingAnchor? {
        guard let chapterID = value["chapterId"].string, let passageID = value["passageId"].string,
              let passage = book.chapters.first(where: { $0.id == chapterID })?.passages.first(where: { $0.id == passageID }) else { return nil }
        let currentVersion = book.cloud?.contentVersion ?? book.sourceVersion
        if let version = value["contentVersion"].string, version != currentVersion { return nil }
        let count = passage.text.unicodeScalars.count
        if value["locatorVersion"].number == Double(ReadingLocator.version) {
            guard let layer = value["layer"].string, ReadingLocator.layers.contains(layer),
                  let offset = value["layerOffset"].number, offset.isFinite, offset >= 0, offset.rounded() == offset, offset < Double(Int.max),
                  let fingerprint = value["layerFingerprint"].string, fingerprint.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
                  let before = value["context"]["before"].string, let after = value["context"]["after"].string,
                  ReadingLocator.validContext(before: before, after: after) else { return nil }
            let target = value["targetLanguage"].string
            if layer == "original" {
                guard target == nil, passage.resourcePath == nil else { return nil }
                guard ReadingLocator.fingerprint(passage.text) == fingerprint,
                      ReadingLocator.contextMatches(text: passage.text, utf16Offset: Int(offset), before: before, after: after),
                      let scalar = ReadingLocator.scalarOffset(forUTF16Offset: Int(offset), in: passage.text) else { return nil }
                return ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: scalar,
                                     layer: layer, layerOffset: Int(offset), layerFingerprint: fingerprint, contextBefore: before, contextAfter: after)
            }
            guard let target, isTranslationTarget(target) else { return nil }
            return ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: 0,
                                 layer: layer, targetLanguage: target, layerOffset: Int(offset), layerFingerprint: fingerprint,
                                 contextBefore: before, contextAfter: after)
        }
        if passage.resourcePath == nil, let offset = value["sourceCharacterOffset"].number, (0...Double(count)).contains(offset), offset.rounded() == offset {
            return ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: Int(offset))
        }
        let fallback = value["withinParagraph"].number ?? 0
        let ratio = fallback.isFinite ? min(1, max(0, fallback)) : 0
        // Multiplying an old native fraction can fall one floating-point step below its source integer.
        let projected = min(Double(count), (Double(count) * ratio).nextUp)
        return ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: Int(projected))
    }

    public static func listeningFields(_ listening: ReaderListeningPosition, identity: CloudBookIdentity, preferences: ReaderPreferences,
                                       observedAt: Date?) -> [String: CloudJSON]? {
        guard ReadingLocator.layers.contains(listening.layer), listening.utf16Offset >= 0,
              listening.textFingerprint.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let before = listening.contextBefore, let after = listening.contextAfter,
              ReadingLocator.validContext(before: before, after: after) else { return nil }
        let translation = listening.layer != "original"
        let target = translation ? listening.targetLanguage : nil
        if translation, target == nil || !isTranslationTarget(target) { return nil }
        if !translation, listening.targetLanguage != nil { return nil }
        var fields: [String: CloudJSON] = [
            "kind": .string("listening"),
            "chapterId": .string(listening.chapterID), "passageId": .string(listening.passageID),
            "contentVersion": .string(identity.contentVersion), "offset": .number(0), "withinParagraph": .number(0),
            "mode": .string(translation ? "zh" : "en"),
            "variant": .string(translation ? listening.layer : preferences.translationVariant.rawValue),
            "locatorVersion": .number(Double(ReadingLocator.version)),
            "layer": .string(listening.layer),
            "layerOffset": .number(Double(listening.utf16Offset)),
            "layerFingerprint": .string(listening.textFingerprint),
            "context": .object(["before": .string(before), "after": .string(after)])
        ]
        if let target { fields["targetLanguage"] = .string(target) }
        if let observedAt { fields["observedAt"] = .string(ReadingTimeDate.string(observedAt)) }
        return fields
    }

    public static func listeningPosition(_ value: CloudJSON, book: LocalBook, identity: CloudBookIdentity) -> ReaderListeningPosition? {
        guard value["revision"].number != nil, value["contentVersion"].string == identity.contentVersion,
              let chapterID = value["chapterId"].string, let passageID = value["passageId"].string,
              let passage = book.chapters.first(where: { $0.id == chapterID })?.passages.first(where: { $0.id == passageID }),
              passage.resourcePath == nil,
              let layer = value["layer"].string, ReadingLocator.layers.contains(layer),
              let offset = value["layerOffset"].number, offset.isFinite, offset >= 0, offset.rounded() == offset, offset < Double(Int.max),
              let fingerprint = value["layerFingerprint"].string, fingerprint.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let before = value["context"]["before"].string, let after = value["context"]["after"].string,
              ReadingLocator.validContext(before: before, after: after) else { return nil }
        let target = value["targetLanguage"].string
        if layer == "original" {
            guard target == nil, ReadingLocator.fingerprint(passage.text) == fingerprint,
                  ReadingLocator.contextMatches(text: passage.text, utf16Offset: Int(offset), before: before, after: after) else { return nil }
        } else if target == nil || !isTranslationTarget(target) { return nil }
        let observed = ReadingTimeDate.parse(value["observedAt"].string ?? value["updatedAt"].string)
        return ReaderListeningPosition(sourceVersion: book.sourceVersion, chapterID: chapterID, passageID: passageID,
            layer: layer, utf16Offset: Int(offset), textFingerprint: fingerprint, viewport: nil,
            targetLanguage: layer == "original" ? nil : target, contextBefore: before, contextAfter: after, observedAt: observed)
    }
    private static func date(_ string: String?) -> Date {
        guard let string else { return .distantPast }
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string) ?? ISO8601DateFormatter().date(from: string) ?? .distantPast
    }
}

public actor CloudReaderStateStore: ReaderStateStore, ReadingTimeStore {
    private let library: OfflineLibrary
    private let sync: CloudBookSync
    public init(library: OfflineLibrary, sync: CloudBookSync) { self.library = library; self.sync = sync }
    public func saveState(_ state: ReaderState, bookID: String) async throws {
        try await library.saveState(state, bookID: bookID)
        await sync.schedule(bookID)
    }
    public func recoverReadingTime(bookID: String) async throws { try await library.recoverReadingTime(bookID: bookID); await sync.schedule(bookID) }
    public func retainReadingTime(_ snapshot: ReadingTimeSnapshot, bookID: String) async throws { try await library.retainReadingTime(snapshot, bookID: bookID); await sync.schedule(bookID) }
}

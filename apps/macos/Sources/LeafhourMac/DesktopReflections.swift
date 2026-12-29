import Foundation
import LeafhourCore
import Observation

/// A draft always retains the edition and storage scope it was started in.
struct DesktopReflectionTarget: Identifiable {
    var mutation: ReflectionMutation
    let localOnly: Bool
    // Full answers are available to select from while capturing. Never persist
    // the rest of a conversation in a reflection or draft.
    var fullAnswer: String?

    var id: String { mutation.id }

    static func capture(_ book: LocalBook, kind: String, sourceID: String? = nil, passageID: String?,
                        excerpt: String, question: String? = nil, layer: String? = nil, quote: String? = nil) -> Self {
        let mutation = ReflectionMutation.create(
            bookId: book.cloud?.bookID ?? book.id, contentVersion: book.cloud?.contentVersion ?? book.sourceVersion,
            passageId: passageID, sourceKind: kind, sourceId: sourceID,
            excerpt: ReflectionMutation.excerpt(excerpt), question: question.flatMap(ReflectionMutation.excerpt),
            sourceLayer: layer, quote: quote.flatMap(ReflectionMutation.excerpt), text: "")
        return Self(mutation: mutation, localOnly: book.cloud == nil)
    }

    static func answer(_ turn: DesktopTurn, in book: LocalBook) -> Self {
        // The passage active when a question was sent is not proof of a citation.
        let source = turn.sources.first { $0.destination(in: book) != nil }
        var target = capture(book, kind: "answer", sourceID: turn.id, passageID: source?.passageID,
                             excerpt: turn.answer, question: turn.question, layer: source?.layer, quote: source?.quote)
        target.fullAnswer = turn.answer
        return target
    }

    static func note(_ note: ReaderNote, in book: LocalBook) -> Self {
        capture(book, kind: "comment", sourceID: note.id.uuidString.lowercased(), passageID: note.anchor.passageID,
                excerpt: note.body, layer: note.quoteOrigin == "translation" ? note.quoteVariant ?? "translation" : note.quoteOrigin,
                quote: note.quote)
    }

    static func notebookSources(_ records: CloudJSON, for identity: CloudBookIdentity) throws -> [ReadingJournal.Note] {
        guard records["bookId"].string == identity.bookID, records["contentVersion"].string == identity.contentVersion,
              case .array = records["annotations"], case .array = records["highlights"] else {
            throw LibraryError.invalid(String(localized: "This source couldn’t be located in the book."))
        }
        let book: CloudJSON = .object(["bookId": .string(identity.bookID), "contentVersion": .string(identity.contentVersion)])
        let fields = ["annotations", "highlights"].map { field in
            let rows = records[field].array.filter { row in
                (row["bookId"] == .null || row["bookId"].string == identity.bookID)
                    && row["origin"].string == (field == "annotations" ? "ai" : "user")
            }
            return (field, CloudJSON.array(rows))
        }
        return ReadingJournal.cloudNotes([.object(["book": book, "records": .object(Dictionary(uniqueKeysWithValues: fields))])])
            .filter { $0.contentVersion == identity.contentVersion }
    }

    static func notebookSource(_ note: ReadingJournal.Note, in book: LocalBook) -> Self? {
        guard let identity = book.cloud, identity.bookID == note.bookID, identity.contentVersion == note.contentVersion,
              ["annotation", "highlight"].contains(note.kind) else { return nil }
        let raw = String(note.id.dropFirst(note.bookID.count + note.kind.count + 2))
        let layer = note.quoteAttribution == "作者原文" ? "original" : note.quoteAttribution == "译文引用" ? "translation" : nil
        let excerpt = note.text.isEmpty ? note.quote : note.text
        return capture(book, kind: note.kind, sourceID: raw, passageID: note.passageID,
                       excerpt: excerpt, layer: layer, quote: note.quote == excerpt ? nil : note.quote)
    }

    func matches(_ book: LocalBook, snapshot: ReflectionSnapshot) -> Bool {
        if let parentID = mutation.reflectionId {
            return snapshot.items.first { $0.id == parentID }?.belongs(to: book, local: localOnly) == true
        }
        return localOnly == (book.cloud == nil) && mutation.bookId == (book.cloud?.bookID ?? book.id)
            && mutation.contentVersion == (book.cloud?.contentVersion ?? book.sourceVersion)
    }
}

extension ReadingReflection {
    func belongs(to book: LocalBook, local: Bool) -> Bool {
        local == (book.cloud == nil) && bookId == (book.cloud?.bookID ?? book.id)
            && contentVersion == (book.cloud?.contentVersion ?? book.sourceVersion)
    }

    func destination(in book: LocalBook, local: Bool) -> ReadingAnchor? {
        guard belongs(to: book, local: local), let passageId else { return nil }
        let matches = book.chapters.filter { chapter in chapter.passages.contains { $0.id == passageId } }
        guard matches.count == 1, let chapter = matches.first,
              let passage = chapter.passages.first(where: { $0.id == passageId }) else { return nil }
        var offset = 0
        let address = sourceId?.split(separator: ":") ?? []
        if sourceKind == "highlight", sourceLayer == "original", address.count == 4,
           address[0] == "mac", address[1] == "original", let start = Int(address[2]), let length = Int(address[3]),
           start >= 0, start <= passage.text.utf16.count, length > 0, length <= passage.text.utf16.count - start,
           let range = Range(NSRange(location: start, length: length), in: passage.text),
           ReflectionMutation.excerpt(String(passage.text[range])) == excerpt {
            offset = passage.text[..<range.lowerBound].unicodeScalars.count
        } else if sourceLayer == "original", let fragment = quote ?? excerpt,
           let range = passage.text.range(of: fragment, options: .literal),
           range == passage.text.range(of: fragment, options: [.literal, .backwards]) {
            offset = passage.text[..<range.lowerBound].unicodeScalars.count
        }
        return ReadingAnchor(chapterID: chapter.id, passageID: passage.id, characterOffset: offset)
    }
}

@MainActor @Observable
final class DesktopReflections {
    private let storage: OfflineLibrary
    private let ownerID: String?
    private let cloud: CloudLibraryClient
    private(set) var snapshot = ReflectionSnapshot()
    private(set) var syncFailed = false
    private(set) var syncing = false
    private(set) var diskError: String?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var pendingDrafts: [String: DesktopReflectionTarget] = [:]
    @ObservationIgnored private var draftTask: Task<Void, Never>?

    init(storage: OfflineLibrary, ownerID: String?, cloud: CloudLibraryClient) {
        self.storage = storage
        self.ownerID = ownerID
        self.cloud = cloud
    }

    func load() async {
        do { snapshot = try await storage.reflectionSnapshot(ownerID: ownerID) }
        catch { diskError = error.localizedDescription }
    }

    func refresh() {
        guard let ownerID else { return }
        guard syncTask == nil else { syncAgain = true; return }
        syncing = true
        syncTask = Task {
            defer { syncTask = nil; syncing = false }
            repeat {
                syncAgain = false
                do {
                    snapshot = try await storage.syncReflections(ownerID: ownerID, client: cloud)
                    syncFailed = false
                } catch {
                    syncFailed = true
                    await load()
                }
            } while syncAgain && !Task.isCancelled
        }
    }

    func notebookSources(in book: LocalBook) async throws -> [ReadingJournal.Note] {
        guard let ownerID, let identity = book.cloud, identity.ownerID == ownerID,
              NativeBookLink.isContentID(identity.bookID) else { throw CancellationError() }
        let bytes = try await cloud.data(path: "/api/library/books/" + identity.bookID + "/records?notebook=1", ownerID: ownerID)
        try Task.checkCancellation()
        return try DesktopReflectionTarget.notebookSources(CloudJSON.decode(bytes), for: identity)
    }

    func endSession() { syncTask?.cancel() }

    func review(_ item: ReadingReflection) -> DesktopReflectionTarget {
        let change = snapshot.drafts.first { $0.reflectionId == item.id }
            ?? .append(reflectionId: item.id, text: "", bookId: item.bookId)
        return DesktopReflectionTarget(mutation: change, localOnly: snapshot.isLocal(item.id))
    }

    func resume(_ target: DesktopReflectionTarget) -> DesktopReflectionTarget {
        let m = target.mutation
        guard m.action == "create" else { return target }
        if let existing = snapshot.items.first(where: {
            snapshot.isLocal($0.id) == target.localOnly && $0.bookId == m.bookId && $0.contentVersion == m.contentVersion
                && $0.passageId == m.passageId && $0.sourceKind == m.sourceKind && $0.sourceId == m.sourceId
                && $0.sourceLayer == m.sourceLayer && $0.excerpt == m.excerpt
        }) {
            return review(existing)
        }
        let draft = snapshot.drafts.first {
            snapshot.isLocal($0.id) == target.localOnly && $0.bookId == m.bookId && $0.contentVersion == m.contentVersion
                && $0.passageId == m.passageId && $0.sourceKind == m.sourceKind && $0.sourceId == m.sourceId
                && $0.sourceLayer == m.sourceLayer && $0.excerpt == m.excerpt
        }
        return DesktopReflectionTarget(mutation: draft ?? m, localOnly: target.localOnly, fullAnswer: target.fullAnswer)
    }

    // Coalesce keystrokes while retaining ordered writes. A late draft must
    // never resurrect the text after an atomic save or discard.
    func writeDraft(_ target: DesktopReflectionTarget) {
        pendingDrafts[target.id] = target
        guard draftTask == nil else { return }
        draftTask = Task {
            defer { draftTask = nil }
            while let next = pendingDrafts.values.first {
                pendingDrafts[next.id] = nil
                do {
                    if next.mutation.text.isEmpty {
                        try await storage.discardReflectionDraft(next.id, ownerID: ownerID)
                    } else {
                        try await storage.saveReflectionDraft(next.mutation, ownerID: ownerID, localOnly: next.localOnly)
                    }
                    diskError = nil
                    if pendingDrafts.isEmpty { await load() }
                } catch { diskError = error.localizedDescription }
            }
        }
    }

    func flushDrafts() async { await draftTask?.value }
    func waitForSync() async { await syncTask?.value }

    @discardableResult
    func record(_ target: DesktopReflectionTarget) async -> Bool {
        await flushDrafts()
        do {
            snapshot = try await storage.recordReflection(target.mutation, ownerID: ownerID, localOnly: target.localOnly)
            diskError = nil
            if !target.localOnly { refresh() }
            return true
        } catch {
            diskError = error.localizedDescription
            return false
        }
    }
}

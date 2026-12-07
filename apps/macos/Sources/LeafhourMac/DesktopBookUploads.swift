import Foundation
import LeafhourCore
import Observation

@MainActor @Observable
final class DesktopBookUploads {
    enum Activity: Equatable {
        case pending
        case uploading
        case failed(String)
        case synced(CloudUploadIntent)

    }

    private(set) var activities: [String: Activity] = [:]
    var hasPendingUploads: Bool { !books.isEmpty }
    @ObservationIgnored private var queued: [String] = []
    @ObservationIgnored private var books: [String: LocalBook] = [:]
    @ObservationIgnored private var retryOnRefresh: Set<String> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var scope = UUID()

    func reset() {
        scope = UUID()
        worker?.cancel()
        worker = nil
        queued.removeAll()
        books.removeAll()
        retryOnRefresh.removeAll()
        activities.removeAll()
    }

    func restore(_ localBooks: [LocalBook], owner: String, library: OfflineLibrary) async {
        let marker = scope
        for book in localBooks where book.cloud == nil {
            guard marker == scope else { return }
            guard activities[book.id] == nil else { continue }
            let restored = try? await library.pendingUpload(book.id, ownerID: owner, sourceVersion: book.sourceVersion)
            guard marker == scope, activities[book.id] == nil, let restored else { continue }
            if restored.bookID != nil {
                activities[book.id] = .synced(restored)
            } else {
                activities[book.id] = .pending
                books[book.id] = book
            }
        }
    }

    func enqueue(_ book: LocalBook, owner: String, library: OfflineLibrary) async {
        switch activities[book.id] {
        case .pending, .uploading, .synced: return
        case .failed, nil: break
        }
        let marker = scope
        activities[book.id] = .pending
        do {
            let intent = try await library.beginUpload(book.id, ownerID: owner, sourceVersion: book.sourceVersion, policy: .keep)
            guard marker == scope else { return }
            if intent.bookID != nil {
                activities[book.id] = .synced(intent)
            } else {
                books[book.id] = book
            }
        } catch {
            guard marker == scope else { return }
            activities[book.id] = .failed(error.localizedDescription)
        }
    }

    func resume(owner: String, library: OfflineLibrary, cloud: CloudLibraryClient, archived: Set<String>,
                didUpload: @escaping @MainActor () -> Void) {
        let ready = books.values.filter {
            !archived.contains($0.id) && (activities[$0.id] == .pending || retryOnRefresh.contains($0.id))
        }.sorted { $0.importedAt < $1.importedAt }
        for book in ready where !queued.contains(book.id) {
            queued.append(book.id)
            activities[book.id] = .pending
            retryOnRefresh.remove(book.id)
        }
        guard worker == nil, !queued.isEmpty else { return }
        let marker = scope
        worker = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { if marker == scope { worker = nil } }
            while marker == scope, !Task.isCancelled, !queued.isEmpty {
                let id = queued.removeFirst()
                guard let book = books[id] else { continue }
                activities[id] = .uploading
                do {
                    if try await library.localArchivedBookIDs().contains(id) {
                        guard marker == scope else { return }
                        activities[id] = .pending
                        continue
                    }
                    let receipt = try await Self.upload(book, owner: owner, library: library, cloud: cloud)
                    guard marker == scope else { return }
                    activities[id] = .synced(receipt)
                    books[id] = nil
                    didUpload()
                } catch {
                    guard marker == scope, !Task.isCancelled else { return }
                    activities[id] = .failed(error.localizedDescription)
                    if error is URLError || (error as? CloudRequestError).map({ $0.status == 429 || $0.status >= 500 }) == true {
                        retryOnRefresh.insert(id)
                    }
                }
            }
        }
    }

    private static func upload(_ book: LocalBook, owner: String, library: OfflineLibrary,
                               cloud: CloudLibraryClient) async throws -> CloudUploadIntent {
        guard let intent = try await library.pendingUpload(book.id, ownerID: owner, sourceVersion: book.sourceVersion) else {
            throw LibraryError.invalid(String(localized: "The book is no longer queued for sync."))
        }
        if intent.bookID != nil { return intent }
        let bytes = try await library.originalUploadData(for: book)
        try Task.checkCancellation()
        let result = try await cloud.uploadOriginal(bytes, filename: book.originalFilename, ownerID: owner,
                                                    duplicatePolicy: intent.policy, operationID: intent.operationID)
        guard let id = result["bookId"].string, let version = result["contentVersion"].string else {
            throw LibraryError.invalid(String(localized: "The cloud library did not confirm the upload."))
        }
        return try await library.retainUploadReceipt(intent, localBookID: book.id, bookID: id, contentVersion: version)
    }
}

import Foundation
import Observation

@MainActor @Observable
public final class OfflineBookSaves {
    public enum Activity: Equatable {
        case saving(Double?)
        case failed(String)
    }

    @MainActor @Observable
    fileprivate final class BookActivity {
        var value: Activity
        init(_ value: Activity) { self.value = value }
    }

    private struct Job {
        let id: UUID
        let task: Task<Void, Never>
        var removePendingOnCancel = false
    }

    // Membership changes when a save starts or ends. Progress changes only
    // the observed state for its own book.
    private var activityByBook: [String: BookActivity] = [:]
    @ObservationIgnored private var jobs: [String: Job] = [:]

    public init() {}

    public var activities: [String: Activity] { activityByBook.mapValues(\.value) }

    public func activity(for bookID: String) -> Activity? {
        activityByBook[bookID]?.value
    }

    public func save(_ remote: CloudShelfBook, ownerID: String, client: CloudLibraryClient, library: OfflineLibrary,
                     onSaved: @escaping @MainActor (LocalBook) async -> Void) {
        guard jobs[remote.id] == nil else { return }
        let marker = UUID()
        let activity = BookActivity(.saving(nil))
        activityByBook[remote.id] = activity
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.jobs[remote.id]?.id == marker {
                    self.jobs[remote.id] = nil
                    if case .saving = self.activity(for: remote.id) { self.activityByBook[remote.id] = nil }
                }
            }
            do {
                try await library.recordPendingOfflineSave(PendingOfflineSave(
                    bookID: remote.id, title: remote.title, author: remote.author,
                    contentVersion: remote.contentVersion, ownerID: ownerID))
                let chunkStore = try await library.nativeCopyChunkStore(ownerID: ownerID)
                let copy = try await client.downloadReadingCopy(remote, ownerID: ownerID, chunkStore: chunkStore, onArchiveProgress: { [weak self] fraction in
                    await self?.report(fraction, for: remote.id, marker: marker)
                }) { [weak self] progress in
                    await self?.report(progress.totalChapters > 0 ? progress.fraction : nil, for: remote.id, marker: marker)
                }
                try Task.checkCancellation()
                guard self.jobs[remote.id]?.id == marker, await client.activeAccount()?.id == ownerID else { return }
                guard copy.identity.ownerID == ownerID, copy.identity.bookID == remote.id,
                      copy.identity.contentVersion == remote.contentVersion else {
                    throw CloudRequestError(status: 409, message: "书籍已更新，请刷新书房后重试。")
                }
                let book = try await library.importCloud(copy, replaceExisting: true)
                await chunkStore.clear(ownerID: ownerID, bookID: remote.id, contentVersion: remote.contentVersion)
                try? await library.removePendingOfflineSave(ownerID: ownerID, bookID: remote.id, contentVersion: remote.contentVersion)
                guard self.jobs[remote.id]?.id == marker else { return }
                self.activityByBook[remote.id] = nil
                await onSaved(book)
            } catch {
                guard self.jobs[remote.id]?.id == marker else { return }
                if Task.isCancelled || error is CancellationError {
                    if self.jobs[remote.id]?.removePendingOnCancel == true {
                        try? await library.removePendingOfflineSave(ownerID: ownerID, bookID: remote.id, contentVersion: remote.contentVersion)
                    }
                    self.activityByBook[remote.id] = nil
                } else {
                    // Keep the durable intent and verified parts so a retry,
                    // relaunch or reconnect resumes only the missing parts.
                    activity.value = .failed(error.localizedDescription)
                }
            }
        }
        jobs[remote.id] = Job(id: marker, task: task)
    }

    /// Restart or reconnect: resume every durable save for this account. The
    /// active-job check makes repeated calls idempotent.
    public func resumePending(ownerID: String, client: CloudLibraryClient, library: OfflineLibrary,
                              onSaved: @escaping @MainActor (LocalBook) async -> Void) async {
        guard let pending = try? await library.pendingOfflineSaves(ownerID: ownerID) else { return }
        for item in pending where item.ownerID.caseInsensitiveCompare(ownerID) == .orderedSame {
            guard jobs[item.bookID] == nil else { continue }
            let remote = CloudShelfBook(id: item.bookID, title: item.title, author: item.author,
                                        contentVersion: item.contentVersion)
            save(remote, ownerID: ownerID, client: client, library: library, onSaved: onSaved)
        }
    }

    private func report(_ fraction: Double?, for bookID: String, marker: UUID) {
        guard jobs[bookID]?.id == marker, jobs[bookID]?.task.isCancelled == false,
              let activity = activityByBook[bookID] else { return }
        if case .saving(let current?) = activity.value, fraction.map({ $0 <= current }) ?? true { return }
        let next = Activity.saving(fraction)
        if activity.value != next { activity.value = next }
    }

    public func cancel(_ bookID: String) {
        jobs[bookID]?.removePendingOnCancel = true
        jobs[bookID]?.task.cancel()
        activityByBook[bookID] = nil
    }

    /// Called when the account scope changes. Cancelling work keeps durable
    /// pending records and verified chunks for the next launch/reconnect.
    public func reset() {
        for job in jobs.values { job.task.cancel() }
        jobs = [:]
        activityByBook = [:]
    }
}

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

    // Membership changes when a save starts or ends. Progress changes only
    // the observed state for its own book.
    private var activityByBook: [String: BookActivity] = [:]
    @ObservationIgnored private var jobs: [String: (id: UUID, task: Task<Void, Never>)] = [:]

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
                let copy = try await client.downloadReadingCopy(remote, ownerID: ownerID, onArchiveProgress: { [weak self] fraction in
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
                guard self.jobs[remote.id]?.id == marker else { return }
                self.activityByBook[remote.id] = nil
                await onSaved(book)
            } catch {
                guard self.jobs[remote.id]?.id == marker else { return }
                if Task.isCancelled || error is CancellationError {
                    self.activityByBook[remote.id] = nil
                } else {
                    activity.value = .failed(error.localizedDescription)
                }
            }
        }
        jobs[remote.id] = (marker, task)
    }

    private func report(_ fraction: Double?, for bookID: String, marker: UUID) {
        guard jobs[bookID]?.id == marker, jobs[bookID]?.task.isCancelled == false,
              let activity = activityByBook[bookID] else { return }
        if case .saving(let current?) = activity.value, fraction.map({ $0 <= current }) ?? true { return }
        let next = Activity.saving(fraction)
        if activity.value != next { activity.value = next }
    }

    public func cancel(_ bookID: String) {
        jobs[bookID]?.task.cancel()
        activityByBook[bookID] = nil
    }

    public func reset() {
        for job in jobs.values { job.task.cancel() }
        jobs = [:]
        activityByBook = [:]
    }
}

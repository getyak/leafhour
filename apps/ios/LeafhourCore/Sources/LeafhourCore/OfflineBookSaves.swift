import Foundation
import Observation

@MainActor @Observable
public final class OfflineBookSaves {
    public enum Activity: Equatable {
        case saving(Double?)
        case failed(String)
    }

    public private(set) var activities: [String: Activity] = [:]
    @ObservationIgnored private var jobs: [String: (id: UUID, task: Task<Void, Never>)] = [:]

    public init() {}

    public func save(_ remote: CloudShelfBook, ownerID: String, client: CloudLibraryClient, library: OfflineLibrary,
                     onSaved: @escaping @MainActor (LocalBook) async -> Void) {
        guard jobs[remote.id] == nil else { return }
        let marker = UUID()
        activities[remote.id] = .saving(nil)
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.jobs[remote.id]?.id == marker {
                    self.jobs[remote.id] = nil
                    if case .saving = self.activities[remote.id] { self.activities[remote.id] = nil }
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
                self.activities[remote.id] = nil
                await onSaved(book)
            } catch {
                guard self.jobs[remote.id]?.id == marker else { return }
                self.activities[remote.id] = Task.isCancelled || error is CancellationError ? nil : .failed(error.localizedDescription)
            }
        }
        jobs[remote.id] = (marker, task)
    }

    private func report(_ fraction: Double?, for bookID: String, marker: UUID) {
        guard jobs[bookID]?.id == marker, jobs[bookID]?.task.isCancelled == false else { return }
        if case .saving(let current?) = activities[bookID], let fraction, fraction < current { return }
        activities[bookID] = .saving(fraction)
    }

    public func cancel(_ bookID: String) {
        jobs[bookID]?.task.cancel()
        activities[bookID] = nil
    }

    public func reset() {
        for job in jobs.values { job.task.cancel() }
        jobs = [:]
        activities = [:]
    }
}

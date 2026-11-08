import Foundation

/// One recognition request owns one finalizer, so a retired request cannot
/// resume the next capture's waiter. Silence is not treated as a final result.
@MainActor public final class VoiceRecognitionFinalizer {
    public private(set) var isComplete = false
    private var cancelled = false
    private var waiter: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?
    public init() { }

    public func complete() {
        guard !cancelled else { return }
        isComplete = true
        resolve()
    }

    public func cancel() {
        cancelled = true
        timeout?.cancel(); timeout = nil
        waiter?.resume(throwing: CancellationError()); waiter = nil
    }

    public func wait() async throws {
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
        if isComplete { return }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !cancelled, !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                waiter = continuation
                // A final callback can be absent after interruption. Retain the
                // original and latest real transcript after the existing bound.
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(3)) }
                    catch { return }
                    self?.resolve()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
        try Task.checkCancellation()
    }

    private func resolve() {
        timeout?.cancel(); timeout = nil
        waiter?.resume(); waiter = nil
    }
}

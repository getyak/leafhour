import XCTest
@testable import LeafhourCore

@MainActor final class VoiceRecognitionFinalizerTests: XCTestCase {
    func testTerminalRecognitionBeforeReleaseDoesNotWaitForATimeout() async throws {
        let finalizer = VoiceRecognitionFinalizer()
        finalizer.complete()
        let released = expectation(description: "A terminal result already owns the final transcript")
        let finishing = Task { @MainActor in
            try await finalizer.wait()
            released.fulfill()
        }
        await fulfillment(of: [released], timeout: 0.5)
        try await finishing.value
    }

    func testWaitingForTerminalRecognitionRetainsLateFinalWords() async throws {
        let finalizer = VoiceRecognitionFinalizer()
        var composition = ChatVoiceComposition()
        composition.begin(draft: "")
        _ = composition.transcribe("Explain")
        var handedOff = false
        let finishing = Task { @MainActor in
            try await finalizer.wait()
            handedOff = true
        }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertFalse(handedOff, "A partial transcript is not proof that the final word arrived")
        _ = composition.transcribe("Explain the final word")
        finalizer.complete()
        try await finishing.value
        XCTAssertEqual(composition.finish(), "Explain the final word")
    }

    func testUserCancellationReleasesFinalizationAndCannotCompleteTheNextRecording() async {
        let cancelled = VoiceRecognitionFinalizer(), next = VoiceRecognitionFinalizer()
        let finishing = Task { try await cancelled.wait() }
        await Task.yield()
        cancelled.cancel()
        do { try await finishing.value; XCTFail("Cancelled finalization must not hand off audio") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(next.isComplete)
        cancelled.complete()
        XCTAssertFalse(next.isComplete, "The next capture has a separate finalizer identity")
    }

    func testCancellingTheWaitingTaskDoesNotWaitThreeSeconds() async {
        let finalizer = VoiceRecognitionFinalizer()
        let released = expectation(description: "Cancelled finalization unwinds promptly")
        let finishing = Task { @MainActor in
            defer { released.fulfill() }
            do { try await finalizer.wait(); XCTFail("Cancelled tasks must not hand off audio") }
            catch { XCTAssertTrue(error is CancellationError) }
        }
        await Task.yield()
        finishing.cancel()
        await fulfillment(of: [released], timeout: 0.5)
    }

    func testAlreadyCancelledWaitCannotInstallAnOrphanedContinuation() async {
        let finalizer = VoiceRecognitionFinalizer()
        finalizer.cancel()
        do { try await finalizer.wait(); XCTFail("Retired capture cannot begin waiting") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}

import XCTest
import SwiftUI
import UIKit
import LeafhourCore
@testable import Leafhour

@MainActor final class ReaderListeningActivityTests: XCTestCase {
    func testActivityPositionRemainsOptionalAndRejectsNonFiniteValues() throws {
        var state = ListeningActivityAttributes.ContentState(title: "Synthetic", chapter: "A page", phase: .paused, speed: 1)
        XCTAssertNil(state.normalizedPassageProgress)
        state.passageProgress = 0.42; XCTAssertEqual(state.normalizedPassageProgress, 0.42)
        XCTAssertNil(state.compactProgress, "A paused activity shows pause even with a saved position")
        state.phase = .preparing
        XCTAssertNil(state.compactProgress)
        state.phase = .playing
        XCTAssertEqual(state.compactProgress, 0.42)
        state.passageProgress = .infinity; XCTAssertNil(state.normalizedPassageProgress)
        state.passageProgress = -0.1; XCTAssertNil(state.normalizedPassageProgress)
        state.passageProgress = 1.1; XCTAssertNil(state.normalizedPassageProgress)
        let legacy = Data(#"{"title":"Synthetic","phase":"paused","speed":1,"elapsedOutputSeconds":0}"#.utf8)
        let restored = try JSONDecoder().decode(ListeningActivityAttributes.ContentState.self, from: legacy)
        XCTAssertNil(restored.normalizedPassageProgress)
        XCTAssertNil(restored.canNextChapter)
    }

    func testInterfaceLanguageIsOptionalForOldActivitiesAndPreservesBookIdentity() throws {
        let legacy = Data(#"{"title":"Original 日本語 {0}","phase":"paused","speed":1,"elapsedOutputSeconds":0}"#.utf8)
        var state = try JSONDecoder().decode(ListeningActivityAttributes.ContentState.self, from: legacy)
        XCTAssertNil(state.interfaceLanguage)
        state.interfaceLanguage = "ja"
        let restored = try JSONDecoder().decode(ListeningActivityAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.interfaceLanguage, "ja")
        XCTAssertEqual(restored.title, "Original 日本語 {0}")
        XCTAssertEqual(ListeningActivityAttributes.Phase.playing.localizedLabel(language: "ja"), "再生中")
        XCTAssertEqual(ListeningActivityAttributes.Phase.preparing.localizedLabel(language: "en"), "Preparing audio")
        XCTAssertEqual(ListeningCopy.text("继续朗读", language: "ja"), "読み上げを再開")
    }

    func testListeningMarkChangesWithRealPositionButStaysStillWhenMotionIsReducedOrPaused() throws {
        func image(_ progress: Double?, phase: ListeningActivityAttributes.Phase = .playing) throws -> Data {
            let content = ListeningReadingMark(phase: phase, progress: progress)
                .frame(width: 40, height: 40).background(.black)
            let renderer = ImageRenderer(content: content); renderer.scale = 2
            return try XCTUnwrap(XCTUnwrap(renderer.uiImage).pngData())
        }
        XCTAssertNotEqual(try image(0), try image(0.5), "Real spoken positions produce different subtle mark frames")
        XCTAssertEqual(ListeningReadingMark.presentationOpacity(phase: .playing, progress: 0, reduceMotion: true), ListeningReadingMark.presentationOpacity(phase: .playing, progress: 0.5, reduceMotion: true), "Reduce Motion keeps the mark visually steady")
        XCTAssertEqual(try image(0, phase: .paused), try image(0.5, phase: .paused), "Paused playback never pulses with position changes")
        XCTAssertEqual(try image(nil), try image(.nan), "An unknown position cannot manufacture animation")
    }

    func testReadingActivityPreviewsAtNarrowAndAccessibilitySizes() throws {
        var state = ListeningActivityAttributes.ContentState(title: "A synthetic book", chapter: "掉进兔子洞", phase: .paused, speed: 1, elapsedOutputSeconds: 1)
        state.passageProgress = 0.42
        for size in [DynamicTypeSize.large, .accessibility5] {
            let content = ListeningReadingSummary(sessionID: "synthetic", state: state, island: true)
                .frame(width: 300).foregroundStyle(.white).background(.black).environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: content); renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size.width, 300, accuracy: 1)
            XCTAssertLessThan(image.size.height, 160, "One heading and native actions must fit the expanded region")
            let attachment = XCTAttachment(image: image); attachment.name = "GET431-expanded-" + String(describing: size); attachment.lifetime = .keepAlways; add(attachment)
        }
        let compact = HStack(spacing: 55) {
            ListeningReadingMark(phase: .paused)
            ListeningReadingCompactPosition(state: state)
        }.padding(8).foregroundStyle(.white).background(.black)
        let renderer = ImageRenderer(content: compact); renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image: image); attachment.name = "GET431-compact"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testActivityLinkKeepsTheExistingReaderRouteWithoutImporting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(root: root, cloud: CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!), monitorNetwork: false)
        model.receiveIncomingURL(URL(string: "leafhour://listening")!)
        XCTAssertNil(model.incomingBookRequest)
        XCTAssertNil(model.message)
    }

    func testForegroundReconciliationEndsPreviousProcessActivitiesWithoutStartingPlayback() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        backend.active = ["previous-process", "another-orphan"]
        publisher.reconcile()
        await publisher.flush()
        XCTAssertTrue(backend.active.isEmpty)
        XCTAssertEqual(Set(backend.ends), ["previous-process", "another-orphan"])
        XCTAssertTrue(backend.starts.isEmpty)
        XCTAssertTrue(backend.updates.isEmpty)
    }

    func testForegroundReconciliationKeepsCurrentPlaybackAndDoesNotRepublishIt() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        publisher.publish(sessionID: "current", state: .init(title: "Book", phase: .playing, speed: 1))
        await publisher.flush()
        backend.active.insert("orphan")
        publisher.reconcile()
        publisher.reconcile()
        await publisher.flush()
        XCTAssertEqual(backend.active, ["current"])
        XCTAssertEqual(backend.starts, ["current"])
        XCTAssertEqual(backend.ends, ["orphan"])
        XCTAssertTrue(backend.updates.isEmpty)
    }

    func testOnlyChangedPresentationUpdatesAndDismissedSessionDoesNotRestart() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        let state = ListeningActivityAttributes.ContentState(title: "Synthetic", chapter: "One", phase: .playing, speed: 1)
        publisher.publish(sessionID: "first", state: state)
        await publisher.flush()
        XCTAssertEqual(backend.starts, ["first"])
        publisher.publish(sessionID: "first", state: state)
        await publisher.flush()
        XCTAssertTrue(backend.updates.isEmpty)
        backend.active.remove("first") // The person dismissed the card.
        var paused = state; paused.phase = .paused
        publisher.publish(sessionID: "first", state: paused)
        await publisher.flush()
        XCTAssertEqual(backend.starts, ["first"])
        XCTAssertTrue(backend.updates.isEmpty)
    }

    func testStopDuringSuspendedCreationEndsLateCardInsteadOfResurrectingIt() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        backend.suspendCreation = true
        let started = expectation(description: "Activity creation suspended")
        backend.creationStarted = { started.fulfill() }
        publisher.publish(sessionID: "old", state: .init(title: "Old", chapter: nil, phase: .preparing, speed: 1))
        await fulfillment(of: [started], timeout: 2)
        publisher.end(sessionID: "old")
        backend.completeCreation()
        await publisher.flush()
        XCTAssertTrue(backend.active.isEmpty)
        XCTAssertTrue(backend.ends.contains("old"))
    }

    func testReplacementSurvivesDelayedOldCleanupAndOldOrphansAreEnded() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        backend.active.insert("previous-process")
        publisher.publish(sessionID: "first", state: .init(title: "First", chapter: nil, phase: .playing, speed: 1))
        await publisher.flush()
        publisher.publish(sessionID: "second", state: .init(title: "Second", chapter: nil, phase: .paused, speed: 2))
        publisher.end(sessionID: "first")
        await publisher.flush()
        XCTAssertEqual(backend.active, ["second"])
        XCTAssertTrue(backend.ends.contains("previous-process"))
        XCTAssertEqual(backend.states["second"]?.title, "Second")
    }

    func testDisabledOrFailedActivityDoesNotRetryEachAudioUpdate() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        backend.areActivitiesEnabled = false
        publisher.publish(sessionID: "disabled", state: .init(title: "Book", chapter: nil, phase: .preparing, speed: 1))
        await publisher.flush()
        publisher.publish(sessionID: "disabled", state: .init(title: "Book", chapter: nil, phase: .playing, speed: 1))
        await publisher.flush()
        XCTAssertTrue(backend.starts.isEmpty)
        backend.areActivitiesEnabled = true; backend.failCreation = true
        publisher.publish(sessionID: "failed", state: .init(title: "Book", chapter: nil, phase: .preparing, speed: 1))
        await publisher.flush()
        publisher.publish(sessionID: "failed", state: .init(title: "Book", chapter: nil, phase: .playing, speed: 1))
        await publisher.flush()
        XCTAssertEqual(backend.starts, ["failed"])
    }

    func testActivityCanStartWhenAStillPlayingSessionReturnsToTheForeground() async {
        let backend = ActivityBackendProbe(), publisher = ReaderListeningActivityPublisher(backend: backend)
        backend.canStartInCurrentState = false
        publisher.publish(sessionID: "background", state: .init(title: "Book", phase: .playing, speed: 1))
        await publisher.flush()
        XCTAssertTrue(backend.starts.isEmpty)
        backend.canStartInCurrentState = true
        publisher.reconcile()
        await publisher.flush()
        XCTAssertEqual(backend.starts, ["background"])
        backend.active.removeAll()
        publisher.reconcile()
        await publisher.flush()
        XCTAssertEqual(backend.starts, ["background"], "Reconciliation must respect a person's dismissal")
    }
}

@MainActor private final class ActivityBackendProbe: ReaderListeningActivityBackend {
    var areActivitiesEnabled = true
    var canStartInCurrentState = true
    var active: Set<String> = []
    var starts: [String] = [], updates: [String] = [], ends: [String] = []
    var states: [String: ListeningActivityAttributes.ContentState] = [:]
    var suspendCreation = false, failCreation = false
    var creationStarted: (() -> Void)?
    private var continuation: CheckedContinuation<Void, Never>?
    func existingSessionIDs() -> [String] { Array(active) }
    func isActive(sessionID: String) -> Bool { active.contains(sessionID) }
    func start(sessionID: String, state: ListeningActivityAttributes.ContentState) async throws {
        starts.append(sessionID)
        if failCreation { throw NSError(domain: "Synthetic activity error", code: 1) }
        if suspendCreation { await withCheckedContinuation { continuation = $0; creationStarted?() } }
        active.insert(sessionID); states[sessionID] = state
    }
    func update(sessionID: String, state: ListeningActivityAttributes.ContentState) async {
        updates.append(sessionID); states[sessionID] = state
    }
    func end(sessionID: String) async { ends.append(sessionID); active.remove(sessionID); states[sessionID] = nil }
    func completeCreation() { continuation?.resume(); continuation = nil; suspendCreation = false }
}

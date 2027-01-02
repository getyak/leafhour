import AppKit
import LeafhourCore
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopReadingClockTests: XCTestCase {
    func testVisibleReaderRecordsSteadyReadingAndPausesWhenTheWindowLosesFocus() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("river.txt")
        try "The river was bright as the clouds moved away.".write(to: original, atomically: true, encoding: .utf8)
        let store = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await store.importFile(original)
        let session = ReaderSession(book: book, state: try await store.state(book.id), original: original,
                                    directory: try await store.bookDirectory(book.id), library: store)
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reading-clock-fixture.invalid")!)
        let library = DesktopLibrary(root: root.appendingPathComponent("desktop"), cloud: cloud)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-desktop-clock-" + UUID().uuidString))
        let conversation = DesktopConversation(session: session, cloud: cloud, settings: AgentSettings(defaults: defaults), ownerID: nil)
        let reader = DesktopReader(library: library, session: session, conversation: conversation, requestSignIn: {})
            .environment(\.scenePhase, .active)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 700, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("reading-room")
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: reader)
        window.display()
        window.orderBack(nil)
        defer { window.close() }

        for _ in 0..<30 where session.readingTimePhase != .active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(session.readingTimePhase, .active)
        for _ in 0..<28 where session.readingTimeDurationSeconds < 5 { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertGreaterThanOrEqual(session.readingTimeDurationSeconds, 5, "Ordinary reading should accumulate without scrolling.")

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        for _ in 0..<20 where session.readingTimePhase != .paused { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(session.readingTimePhase, .paused)
        let paused = session.readingTimeDurationSeconds
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(session.readingTimeDurationSeconds, paused)

        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        // A trailing resignation from a dismissed toolbar panel must not
        // deactivate the reader that just regained keyboard focus.
        let settings = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: settings)
        for _ in 0..<30 where session.readingTimeDurationSeconds <= paused { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertGreaterThan(session.readingTimeDurationSeconds, paused)
        session.finishReadingTime()
        let flushed = await session.flushReadingTime()
        XCTAssertTrue(flushed)
        let ledger = try await store.readingTimeLedger(bookID: book.id)
        XCTAssertEqual(ledger.snapshots.first?.durationSeconds, session.readingTimeDurationSeconds)
    }
}

import AppKit
import LeafhourCore
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopConversationViewportTests: XCTestCase {
    func testScrollingBackAfterALazyHeightCorrectionStopsFollowing() {
        func viewport(_ height: CGFloat, _ offset: CGFloat) -> ConversationPane.TranscriptViewport {
            .init(contentHeight: height, visible: CGRect(x: 0, y: offset, width: 380, height: 400))
        }
        let atEnd = viewport(5400, 5000)
        let measured = viewport(5600, 5000)
        let history = viewport(5620, 205)
        XCTAssertNil(measured.followChange(from: atEnd), "Layout alone must not stop following.")
        XCTAssertEqual(history.followChange(from: measured), false)
        XCTAssertNil(viewport(6000, 205).followChange(from: history))
        XCTAssertEqual(viewport(6000, 5600).followChange(from: history), true)
    }

    func testIncomingReplyKeepsOlderMessagesInViewAndFollowsAtTheEnd() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("conversation.txt")
        try Data("The river carried the travelers onward.".utf8).write(to: source)
        let library = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await library.importFile(source)
        let session = ReaderSession(book: book, state: try await library.state(book.id), original: source,
                                    directory: try await library.bookDirectory(book.id), library: library)
        let passageID = try XCTUnwrap(session.chapter.passages.first?.id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-conversation-viewport-" + UUID().uuidString))
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://conversation-fixture.invalid")!)
        let conversation = DesktopConversation(session: session, cloud: cloud, settings: AgentSettings(defaults: defaults), ownerID: nil)
        let body = String(repeating: "The travelers followed the river around the bend. ", count: 8)
        conversation.turns = (1...14).map { index in
            DesktopTurn(engine: .leafhour, question: "Exchange \(index)", passageID: passageID, answer: body)
        }
        conversation.draft = "An unsent follow-up stays here."
        let pane = ConversationPane(conversation: conversation, palette: ReadingPalette(theme: "paper", appearance: .light),
                                    isActive: true, openSource: { _ in }, requestSignIn: {}, close: {})
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 380, height: 550), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: pane)
        window.contentView = host
        window.display()
        window.orderBack(nil)
        defer { window.close() }
        try await waitForLayout { Self.scrollView(in: host)?.documentVisibleRect.minY ?? 0 > 700 }
        let scroll = try XCTUnwrap(Self.scrollView(in: host))

        scroll.contentView.scroll(to: CGPoint(x: 0, y: 205))
        scroll.reflectScrolledClipView(scroll.contentView)
        // AppKit can revise a lazy stack's estimated height as these older
        // rows materialize. Measure the established position before appending.
        try await waitForLayout { scroll.documentVisibleRect.minY < 700 && Self.distanceFromLatest(scroll) > 700 }
        let historicalOffset = scroll.documentVisibleRect.minY
        let historyHeight = scroll.documentView?.frame.height ?? 0
        conversation.turns.append(DesktopTurn(engine: .leafhour, question: "Question on another device",
                                              passageID: passageID, answer: body))
        try await waitForLayout { (scroll.documentView?.frame.height ?? 0) > historyHeight + 40 }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(scroll.documentVisibleRect.minY, historicalOffset, accuracy: 8, "A new reply must preserve the historical viewport.")
        XCTAssertEqual(conversation.draft, "An unsent follow-up stays here.")

        let pending = DesktopTurn(engine: .leafhour, question: "New question from here", passageID: passageID)
        conversation.turns.append(pending)
        conversation.activeID = pending.id
        try await waitForLayout { abs(Self.distanceFromLatest(scroll)) < 30 }
        conversation.turns[conversation.turns.count - 1].answer = "Answer from the riverbank. " + body
        conversation.activeID = nil
        try await waitForLayout { abs(Self.distanceFromLatest(scroll)) < 30 }
        XCTAssertLessThan(Self.distanceFromLatest(scroll), 30, "New text stays in the latest viewport.")
    }

    private func waitForLayout(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<60 {
            if condition() {
                // Give the SwiftUI transaction that updates the scroll position a display pass as well.
                try await Task.sleep(for: .milliseconds(100))
                if condition() { return }
            }
            try await Task.sleep(for: .milliseconds(35))
        }
        XCTFail("The transcript did not finish laying out.", file: file, line: line)
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { Self.scrollView(in: $0) }.first
    }

    private static func distanceFromLatest(_ scroll: NSScrollView) -> CGFloat {
        (scroll.documentView?.frame.height ?? 0) - scroll.documentVisibleRect.maxY
    }
}

import AppKit
import CoreGraphics
import LeafhourCore
import PDFKit
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopPDFReadingTests: XCTestCase {
    func testOriginalPDFKeepsTheVisiblePositionWhenReopened() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("long-pages.pdf")
        try Self.makePDF(at: source)
        let store = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await store.importFile(source)
        let directory = try await store.bookDirectory(book.id)
        XCTAssertEqual(book.chapters.count, 2)
        let session = ReaderSession(book: book, state: try await store.state(book.id), original: source,
                                    directory: directory, library: store)
        let first = Self.host(session)
        defer { first.close() }
        let pdf = try await pdfView(in: first)
        let initial = try XCTUnwrap(Self.visibleY(in: pdf))
        let scroll = try XCTUnwrap(pdf.documentView?.enclosingScrollView)
        let clip = scroll.contentView
        var desired = clip.bounds
        desired.origin.y += clip.isFlipped ? 175 : -175
        clip.scroll(to: clip.constrainBoundsRect(desired).origin)
        scroll.reflectScrolledClipView(clip)
        let moved = try XCTUnwrap(Self.visibleY(in: pdf))
        XCTAssertGreaterThan(initial - moved, 50, "The native viewport must advance within the original page.")
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)

        for _ in 0..<30 where session.currentAnchor?.pageY == nil { try await Task.sleep(for: .milliseconds(40)) }
        let capture = try XCTUnwrap(session.currentAnchor)
        XCTAssertEqual(capture.chapterID, book.chapters[0].id)
        XCTAssertEqual(try XCTUnwrap(capture.pageY), moved, accuracy: 3)
        let receipt = await session.flush()
        XCTAssertTrue(session.isCurrent(receipt))
        let saved = try await store.state(book.id)
        XCTAssertEqual(saved.anchor, capture)

        let reopened = ReaderSession(book: book, state: saved, original: source, directory: directory, library: store)
        let second = Self.host(reopened)
        defer { second.close() }
        let restored = try await pdfView(in: second)
        var restoredY = try XCTUnwrap(Self.visibleY(in: restored))
        for _ in 0..<40 where abs(restoredY - moved) > 12 {
            try await Task.sleep(for: .milliseconds(40))
            restoredY = Self.visibleY(in: restored) ?? restoredY
        }
        XCTAssertEqual(restoredY, moved, accuracy: 12, "The same portion of the PDF page must be readable after reopening.")
        XCTAssertEqual(reopened.state.lastActivityAt, saved.lastActivityAt)
    }

    private static func makePDF(at source: URL) throws {
        var page = CGRect(x: 0, y: 0, width: 430, height: 1_440)
        let context = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &page, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.setStrokeColor(NSColor.black.cgColor)
            for y in stride(from: 50, through: 1_380, by: 30) {
                context.move(to: CGPoint(x: 48, y: y))
                context.addLine(to: CGPoint(x: 382, y: y))
            }
            context.strokePath()
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func host(_ session: ReaderSession) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 515, height: 450), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NativePDF(session: session))
        window.display()
        window.orderBack(nil)
        return window
    }

    private func pdfView(in window: NSWindow) async throws -> PDFView {
        for _ in 0..<40 {
            if let content = window.contentView, let pdf = Self.findPDF(in: content), pdf.documentView?.enclosingScrollView != nil,
               Self.visibleY(in: pdf) != nil {
                return pdf
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw LibraryError.invalid("The native PDF is not laid out.")
    }

    private static func findPDF(in view: NSView) -> PDFView? {
        (view as? PDFView) ?? view.subviews.lazy.compactMap { findPDF(in: $0) }.first
    }

    private static func visibleY(in view: PDFView) -> CGFloat? {
        let bounds = view.bounds
        let top = CGPoint(x: bounds.midX, y: view.isFlipped ? bounds.minY + 1 : bounds.maxY - 1)
        guard let page = view.page(for: top, nearest: true) else { return nil }
        return view.convert(top, to: page).y
    }
}

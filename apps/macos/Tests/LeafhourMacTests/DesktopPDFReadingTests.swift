import AppKit
import CoreGraphics
import CoreText
import LeafhourCore
import PDFKit
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopPDFReadingTests: XCTestCase {
    func testOriginalPDFSearchShowsTheMatchedLineOnTheCurrentPage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("searchable.pdf")
        let phrase = "The lantern was still burning."
        try Self.makePDF(at: source, text: [
            (1_350, "Café on the hill"),
            (1_270, "The first paragraph stays near the beginning."),
            (740, phrase),
            (110, "End of the page.")
        ])
        let store = try OfflineLibrary(root: root.appendingPathComponent("library"), scope: .device)
        let book = try await store.importFile(source)
        let directory = try await store.bookDirectory(book.id)
        let session = ReaderSession(book: book, state: try await store.state(book.id), original: source,
                                    directory: directory, library: store)
        let window = Self.host(session)
        defer { window.close() }
        let pdf = try await pdfView(in: window)
        let start = try XCTUnwrap(Self.visibleY(in: pdf))
        XCTAssertGreaterThan(start, 1_100)

        let matches = try await BookSearch.matches(in: book.chapters, query: phrase)
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(match.chapterIndex, 0)
        XCTAssertGreaterThan(match.anchor.characterOffset, 0)
        let page = try XCTUnwrap(pdf.document?.page(at: 0))
        let passage = try XCTUnwrap(book.chapters[0].passages.first)
        let selection = try XCTUnwrap(page.selection(for: (passage.text as NSString).range(of: phrase)))
        pdf.setCurrentSelection(selection, animate: false)
        let beforeCapture = session.currentAnchor
        let target = try XCTUnwrap(NativePDF.selectedExcerpt(in: pdf, book: book))
        XCTAssertEqual(target.mutation.excerpt, phrase)
        XCTAssertEqual(target.mutation.passageId, passage.id)
        XCTAssertEqual(target.mutation.sourceLayer, "original")
        XCTAssertEqual(session.currentAnchor, beforeCapture)
        var changed = book
        changed.chapters[0].passages[0].text = "Changed layer"
        XCTAssertNil(NativePDF.selectedExcerpt(in: pdf, book: changed))
        pdf.clearSelection()
        XCTAssertNil(NativePDF.selectedExcerpt(in: pdf, book: book))
        XCTAssertNil(PDFTextAnchor.locate(match.anchor, source: "A different text layer", on: page))
        var invalid = match.anchor
        invalid.characterOffset = passage.text.unicodeScalars.count
        XCTAssertNil(PDFTextAnchor.locate(invalid, source: passage.text, on: page))
        let resolved = try XCTUnwrap(PDFTextAnchor.locate(match.anchor, source: passage.text, on: page))
        XCTAssertEqual(resolved.characterOffset, match.anchor.characterOffset)
        session.go(to: match.chapterIndex, anchor: match.anchor)

        var visible = try XCTUnwrap(Self.visibleY(in: pdf))
        for _ in 0..<30 where !(740...775).contains(visible) {
            try await Task.sleep(for: .milliseconds(40))
            visible = Self.visibleY(in: pdf) ?? visible
        }
        XCTAssertTrue((740...775).contains(visible), "The visible top should align with the matched text, got \(visible).")
        XCTAssertEqual(session.currentAnchor, match.anchor)
    }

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

    private static func makePDF(at source: URL, text: [(CGFloat, String)] = []) throws {
        var page = CGRect(x: 0, y: 0, width: 430, height: 1_440)
        let context = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &page, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 17, nil)
        let attributes = [kCTFontAttributeName: font] as CFDictionary
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.setStrokeColor(NSColor.black.cgColor)
            for y in stride(from: 50, through: 1_380, by: 30) {
                context.move(to: CGPoint(x: 48, y: y))
                context.addLine(to: CGPoint(x: 382, y: y))
            }
            context.strokePath()
            for (y, value) in text {
                let attributed = try XCTUnwrap(CFAttributedStringCreate(nil, value as CFString, attributes))
                context.textPosition = CGPoint(x: 54, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            }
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

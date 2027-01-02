import Foundation
import LeafhourCore
import SwiftUI

enum DesktopSourceLine {
    static let contentSpace = "LeafhourChapterContent"

    struct Request: Equatable, Sendable {
        let navigationID: UUID
        let anchor: ReadingAnchor
        var translatedUTF16Offset: Int?
    }

    struct Position: Equatable, Sendable {
        let request: Request
        let y: CGFloat
    }

    struct Reflow: Equatable {
        let id = UUID()
        let delta: CGFloat
    }

    struct LinePosition: PreferenceKey {
        static var defaultValue: Position? { nil }
        static func reduce(value: inout Position?, nextValue: () -> Position?) {
            value = nextValue() ?? value
        }
    }
}

@available(macOS 15, *)
struct DesktopSourceLineScroller: ViewModifier {
    let request: DesktopSourceLine.Request?
    var reflow: DesktopSourceLine.Reflow?
    let didRestore: (DesktopSourceLine.Request) -> Void
    @State private var scrollPosition = ScrollPosition()
    @State private var visibleRect = CGRect.zero

    func body(content: Content) -> some View {
        content.scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in visibleRect = rect }
            .onChange(of: reflow) { _, reflow in
                guard let reflow else { return }
                scrollPosition.scrollTo(y: max(0, visibleRect.minY + reflow.delta))
            }
            .onPreferenceChange(DesktopSourceLine.LinePosition.self) { position in
                guard let position, position.request == request, position.y.isFinite else { return }
                scrollPosition.scrollTo(y: max(0, position.y - 28))
                didRestore(position.request)
            }
    }
}

/// Sample the mounted TextKit line at the end of a user scroll. In particular,
/// this distinguishes positions within a single passage many screens high.
@MainActor final class DesktopVisibleText {
    private let originals = NSHashTable<DesktopProseTextView>.weakObjects()

    func track(_ view: DesktopProseTextView, passage: String?) {
        view.sourcePassage = passage
        if passage != nil { originals.add(view) } else { originals.remove(view) }
    }

    private func displayedOffset(in view: DesktopProseTextView) -> Int? {
        guard let manager = view.layoutManager, let container = view.textContainer,
            view.visibleRect.minY > 0, manager.numberOfGlyphs > 0 else { return nil }
        let point = CGPoint(x: 1, y: min(view.visibleRect.maxY - 1, view.visibleRect.minY + 20))
        let glyph = manager.glyphIndex(for: point, in: container)
        guard glyph < manager.numberOfGlyphs else { return nil }
        return manager.characterIndexForGlyph(at: glyph)
    }

    func sourceOffsets(in passage: Passage, markdown: Bool) -> (utf16: Int, scalar: Int)? {
        guard let view = originals.allObjects.first(where: {
            $0.sourcePassage == passage.id && $0.window != nil && !$0.visibleRect.isEmpty
        }), let displayed = displayedOffset(in: view) else { return nil }
        let raw = markdown ? MarkdownDocument(source: passage.text).sourceUTF16Offset(at: displayed) : displayed
        let bounded = min(max(0, raw), passage.text.utf16.count)
        return (bounded, SourceTextOffsets(passage.text).scalarOffset(forUTF16Offset: bounded))
    }

    func offset(in passage: Passage, markdown: Bool) -> Int? {
        sourceOffsets(in: passage, markdown: markdown)?.scalar
    }

    func translationOffset(in passageID: String, text: String) -> Int? {
        guard let view = originals.allObjects.first(where: {
            $0.sourcePassage == passageID && $0.window != nil && !$0.visibleRect.isEmpty
        }), let displayed = displayedOffset(in: view) else { return nil }
        return min(max(0, displayed), text.utf16.count)
    }
}

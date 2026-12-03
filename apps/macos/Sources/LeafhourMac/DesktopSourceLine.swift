import Foundation
import LeafhourCore
import SwiftUI

enum DesktopSourceLine {
    static let contentSpace = "LeafhourChapterContent"

    struct Request: Equatable, Sendable {
        let navigationID: UUID
        let anchor: ReadingAnchor
        var followIfOffscreen = false
    }

    struct Fragments {
        let prefix: String
        let focus: String
        let suffix: String
    }

    static func fragments(original: String, displayed: String, scalarOffset: Int, markdown: Bool = false) -> Fragments? {
        guard scalarOffset > 0, !displayed.isEmpty else { return nil }
        let offsets = SourceTextOffsets(original)
        guard scalarOffset <= offsets.scalarCount else { return nil }
        let sourceOffset = offsets.utf16Offset(forScalarOffset: scalarOffset)
        let displayOffset: Int
        if original.utf8.elementsEqual(displayed.utf8) {
            displayOffset = sourceOffset
        } else if markdown {
            let projection = MarkdownDocument(source: original)
            // The Markdown projection can append a paragraph separator that
            // the inline reader does not render. All visible text must agree.
            let matching = projection.text.utf8.elementsEqual(displayed.utf8)
                || (projection.text.last == "\n" && projection.text.dropLast().utf8.elementsEqual(displayed.utf8))
            guard matching else { return nil }
            displayOffset = projection.displayedUTF16Offset(forSourceUTF16Offset: sourceOffset)
            // A position inside markup has no displayed character of its own.
            guard projection.sourceUTF16Offset(at: displayOffset) == sourceOffset else { return nil }
        } else {
            return nil
        }
        let text = displayed as NSString
        let position = min(displayOffset, text.length - 1)
        let range = text.rangeOfComposedCharacterSequence(at: position)
        let start = String.Index(utf16Offset: range.location, in: displayed)
        let end = String.Index(utf16Offset: NSMaxRange(range), in: displayed)
        return Fragments(prefix: String(displayed[..<start]), focus: String(displayed[start..<end]), suffix: String(displayed[end...]))
    }

    @available(macOS 15, *)
    static func markedText(_ fragments: Fragments, displayed: AttributedString? = nil) -> Text {
        let text = displayed ?? AttributedString(fragments.prefix + fragments.focus + fragments.suffix)
        let start = text.characters.index(text.startIndex, offsetBy: fragments.prefix.count)
        let end = text.characters.index(start, offsetBy: fragments.focus.count)
        let prefix = Text(AttributedString(text[..<start]))
        let focus = Text(AttributedString(text[start..<end])).customAttribute(SourceMarker())
        let suffix = Text(AttributedString(text[end...]))
        return Text("\(prefix)\(focus)\(suffix)")
    }

    @available(macOS 15, *)
    static func markLine(_ content: some View, request: Request) -> some View {
        content.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            GeometryReader { geometry in
                let line = layouts.lazy.compactMap { anchored -> CGFloat? in
                    guard !anchored.layout.isTruncated,
                          let line = anchored.layout.first(where: { line in
                              line.contains { $0[SourceMarker.self] != nil }
                          }) else { return nil }
                    return geometry.frame(in: .named(contentSpace)).minY
                        + geometry[anchored.origin].y + line.typographicBounds.rect.minY
                }.first
                Color.clear.preference(key: LinePosition.self, value: line.map { Position(request: request, y: $0) })
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @available(macOS 15, *)
    private struct SourceMarker: TextAttribute {}

    struct Position: Equatable, Sendable {
        let request: Request
        let y: CGFloat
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
    let didRestore: (DesktopSourceLine.Request) -> Void
    @State private var scrollPosition = ScrollPosition()
    @State private var visibleRect = CGRect.zero

    func body(content: Content) -> some View {
        content.scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in visibleRect = rect }
            .onPreferenceChange(DesktopSourceLine.LinePosition.self) { position in
                guard let position, position.request == request, position.y.isFinite else { return }
                let lineInView = position.y >= visibleRect.minY + 22 && position.y <= visibleRect.maxY - 55
                if !position.request.followIfOffscreen || !lineInView {
                    scrollPosition.scrollTo(y: max(0, position.y - 28))
                }
                didRestore(position.request)
            }
    }
}

import Foundation
import LeafhourCore
import SwiftUI

enum DesktopSourceLine {
    static let contentSpace = "LeafhourChapterContent"

    struct Request: Equatable, Sendable {
        let navigationID: UUID
        let anchor: ReadingAnchor
    }

    struct Fragments {
        let prefix: String
        let focus: String
        let suffix: String
    }

    static func fragments(original: String, displayed: String, scalarOffset: Int) -> Fragments? {
        guard scalarOffset > 0, original.utf8.elementsEqual(displayed.utf8) else { return nil }
        let offsets = SourceTextOffsets(original)
        guard scalarOffset <= offsets.scalarCount else { return nil }
        let position = min(offsets.utf16Offset(forScalarOffset: scalarOffset), offsets.utf16Count - 1)
        let range = (original as NSString).rangeOfComposedCharacterSequence(at: position)
        let start = String.Index(utf16Offset: range.location, in: original)
        let end = String.Index(utf16Offset: NSMaxRange(range), in: original)
        return Fragments(prefix: String(original[..<start]), focus: String(original[start..<end]), suffix: String(original[end...]))
    }

    @available(macOS 15, *)
    static func markedText(_ fragments: Fragments) -> Text {
        let prefix = Text(verbatim: fragments.prefix)
        let focus = Text(verbatim: fragments.focus).customAttribute(SourceMarker())
        let suffix = Text(verbatim: fragments.suffix)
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

    func body(content: Content) -> some View {
        content.scrollPosition($scrollPosition)
            .onPreferenceChange(DesktopSourceLine.LinePosition.self) { position in
                guard let position, position.request == request, position.y.isFinite else { return }
                scrollPosition.scrollTo(y: max(0, position.y - 20))
                didRestore(position.request)
            }
    }
}

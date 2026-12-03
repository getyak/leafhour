import SwiftUI

enum DesktopSentenceTarget {
    static func range(in text: AttributedString, displayRange: NSRange) -> Range<AttributedString.Index>? {
        range(in: text, displayed: String(text.characters), displayRange: displayRange)
    }

    private static func range(in text: AttributedString, displayed: String, displayRange: NSRange) -> Range<AttributedString.Index>? {
        guard let range = Range(displayRange, in: displayed),
              let start = AttributedString.Index(range.lowerBound, within: text),
              let end = AttributedString.Index(range.upperBound, within: text) else { return nil }
        return start..<end
    }

    @available(macOS 15, *)
    static func text(_ display: AttributedString, sentences: [DesktopSpokenSentence]) -> Text {
        var rendered = Text(verbatim: "")
        var end = display.startIndex
        let displayed = String(display.characters)
        for sentence in sentences {
            guard let range = range(in: display, displayed: displayed, displayRange: sentence.displayRange), range.lowerBound >= end else { continue }
            let gap = Text(AttributedString(display[end..<range.lowerBound]))
            let line = Text(AttributedString(display[range])).customAttribute(Marker(id: sentence.id))
            rendered = Text("\(rendered)\(gap)\(line)")
            end = range.upperBound
        }
        return Text("\(rendered)\(Text(AttributedString(display[end...])))")
    }

    @available(macOS 15, *)
    private struct Marker: TextAttribute { let id: Int }

    @available(macOS 15, *)
    struct HitTest: ViewModifier {
        @Binding var sentence: Int?
        @State private var point: CGPoint?

        func body(content: Content) -> some View {
            content
                .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                    GeometryReader { geometry in
                        let hit = point.flatMap { location in
                            layouts.lazy.compactMap { layout -> Int? in
                                let origin = geometry[layout.origin]
                                let relative = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
                                for line in layout.layout {
                                    for run in line where run.typographicBounds.rect.contains(relative) {
                                        if let marker = run[Marker.self] { return marker.id }
                                    }
                                }
                                return nil
                            }.first
                        }
                        Color.clear.preference(key: HoveredSentence.self, value: hit)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .onPreferenceChange(HoveredSentence.self) { if let hit = $0 { sentence = hit } }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location): point = location
                    case .ended: point = nil
                    }
                }
        }
    }

    private struct HoveredSentence: PreferenceKey {
        static let defaultValue: Int? = nil
        static func reduce(value: inout Int?, nextValue: () -> Int?) { value = nextValue() ?? value }
    }
}

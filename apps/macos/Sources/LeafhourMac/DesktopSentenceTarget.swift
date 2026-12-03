import SwiftUI

enum DesktopSentenceTarget {
    static func range(in text: AttributedString, displayRange: NSRange) -> Range<AttributedString.Index>? {
        let displayed = String(text.characters)
        guard let range = Range(displayRange, in: displayed),
              let start = AttributedString.Index(range.lowerBound, within: text),
              let end = AttributedString.Index(range.upperBound, within: text) else { return nil }
        return start..<end
    }
}

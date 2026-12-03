import Foundation
import LeafhourCore

struct DesktopSpokenSentence: Equatable, Identifiable {
    let text: String
    let quote: String
    let displayRange: NSRange
    let sourceOffset: Int

    var id: Int { sourceOffset }
}

/// A natural narration clip has block-level timing in one verified text layer.
struct DesktopSpokenClip: Equatable {
    let source: String
    let variant: ReaderTranslationVariant?
    let sourceRange: NSRange

    func displayRange(in narration: DesktopNarrationText, source actual: String, variant: ReaderTranslationVariant?) -> NSRange? {
        guard self.variant == variant, source.utf8.elementsEqual(actual.utf8) else { return nil }
        let start = narration.displayOffset(sourceRange.location)
        let end = narration.displayOffset(NSMaxRange(sourceRange))
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }
}

/// The player speaks the readable text and saves offsets in the unchanged source.
struct DesktopNarrationText {
    let text: String
    let sentences: [DesktopSpokenSentence]
    let markdown: MarkdownDocument?

    init(_ source: String, usesMarkdown: Bool) {
        let projection = usesMarkdown ? MarkdownDocument(source: source) : nil
        let text = projection?.text ?? source
        self.text = text
        markdown = projection
        let raw = source as NSString
        let display = text as NSString
        var sentences: [DesktopSpokenSentence] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
            let full = NSRange(range, in: text)
            let visible = CharacterSet.whitespacesAndNewlines.inverted
            let first = display.rangeOfCharacter(from: visible, range: full)
            guard first.location != NSNotFound else { return }
            let last = display.rangeOfCharacter(from: visible, options: .backwards, range: full)
            let spoken = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
            let start = projection?.sourceUTF16Offset(at: spoken.location) ?? spoken.location
            // The exclusive projection can skip markup and whitespace before the next sentence.
            let lastSource = projection?.sourceUTF16Offset(at: NSMaxRange(spoken) - 1) ?? (NSMaxRange(spoken) - 1)
            guard start >= 0, start <= lastSource, lastSource < raw.length else { return }
            let end = NSMaxRange(raw.rangeOfComposedCharacterSequence(at: lastSource))
            sentences.append(.init(text: display.substring(with: spoken),
                                   quote: raw.substring(with: NSRange(location: start, length: end - start)),
                                   displayRange: spoken, sourceOffset: start))
        }
        self.sentences = sentences
    }

    /// A selection uses its actual starting offset, even when the same words recur.
    func sourceSelection(_ range: NSRange, in source: String) -> DesktopSpokenSentence? {
        let displayed = text as NSString, raw = source as NSString
        guard range.location >= 0, range.length > 0, range.location <= displayed.length,
              range.length <= displayed.length - range.location,
              displayed.rangeOfComposedCharacterSequences(for: range) == range else { return nil }
        let quote = displayed.substring(with: range)
        guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let start = sourceOffset(range.location)
        let last = sourceOffset(NSMaxRange(range) - 1)
        guard start >= 0, last >= start, last < raw.length else { return nil }
        let end = NSMaxRange(raw.rangeOfComposedCharacterSequence(at: last))
        let sourceRange = NSRange(location: start, length: end - start)
        guard Range(sourceRange, in: source) != nil else { return nil }
        return DesktopSpokenSentence(text: quote, quote: raw.substring(with: sourceRange), displayRange: range, sourceOffset: start)
    }

    func displayOffset(_ sourceOffset: Int) -> Int {
        markdown?.displayedUTF16Offset(forSourceUTF16Offset: sourceOffset) ?? sourceOffset
    }

    func sourceOffset(_ displayOffset: Int) -> Int {
        markdown?.sourceUTF16Offset(at: displayOffset) ?? displayOffset
    }

    func sentence(at displayOffset: Int) -> DesktopSpokenSentence? {
        sentences.first { NSLocationInRange(displayOffset, $0.displayRange) }
            ?? sentences.last { $0.displayRange.location <= displayOffset }
            ?? sentences.first
    }

    func spokenSentence(at displayOffset: Int, startingAt start: Int) -> DesktopSpokenSentence? {
        guard let sentence = sentence(at: displayOffset) else { return nil }
        guard start > sentence.displayRange.location, NSLocationInRange(start, sentence.displayRange) else { return sentence }
        let range = NSRange(location: start, length: NSMaxRange(sentence.displayRange) - start)
        return DesktopSpokenSentence(text: (text as NSString).substring(with: range), quote: sentence.quote,
                                     displayRange: range, sourceOffset: sentence.sourceOffset)
    }
}

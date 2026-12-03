import Foundation
import NaturalLanguage
import CryptoKit
import LeafhourCore

struct ReaderSpeechLocation: Equatable {
    let chapterID: String
    let passageID: String
    let layer: String
    let snapshot: String
    let utf16Offset: Int
}

struct ReaderSpeechHighlight: Equatable {
    let location: ReaderSpeechLocation
    let sentenceRange: NSRange
    let wordRange: NSRange
}

struct ReaderSpokenSentenceQuote {
    let selection: SelectedQuote
    let translatedPart: ReaderChatQuotePart?
}

/// Spoken/displayed text and raw-layer offsets share the reader's full Markdown
/// parse, including cross-paragraph references and retained-source boundaries.
struct ReaderSpeechContent {
    let chapterID: String
    let passageID: String
    let layer: String
    let source: String
    let text: String
    let fingerprint: String
    let sentences: [NSRange]
    private let document: MarkdownDocument?
    private let documentStart: Int
    private let sourceStart: Int

    init(chapterID: String, passage: Passage, variant: ReaderTranslationVariant?, translation: ReadingTranslation?, markdown: MarkdownChapterLayout? = nil, markdownDocument: MarkdownChapterDocument? = nil, passageIndex: Int = 0, canonicalMarkdownAudio: Bool = false) {
        self.chapterID = chapterID; passageID = passage.id
        if !passage.heading, let variant, let translation, translation.original == passage.text, let translated = translation.text(variant) {
            layer = variant.rawValue; source = translated; text = translated
            document = nil; documentStart = 0; sourceStart = 0
        } else {
            layer = "original"; source = passage.text
            let parsed = markdownDocument?.document ?? markdown?.document
            let ranges = markdownDocument?.sourceRanges ?? markdown?.sourceRanges
            if canonicalMarkdownAudio {
                // Standard editions canonicalize each immutable passage, not
                // the current display mode or its chapter-wide translation UI.
                let audio = MarkdownDocument(source: passage.text, gfmExtensions: false)
                text = audio.text; document = audio; documentStart = 0; sourceStart = 0
            } else if let parsed, let ranges, ranges.indices.contains(passageIndex) {
                let raw = ranges[passageIndex]
                let start = parsed.displayedUTF16Offset(forSourceUTF16Offset: raw.location)
                let end = parsed.displayedUTF16Offset(forSourceUTF16Offset: NSMaxRange(raw))
                text = (parsed.text as NSString).substring(with: NSRange(location: start, length: max(0, end - start)))
                document = parsed; documentStart = start; sourceStart = raw.location
            } else {
                text = passage.text; document = nil; documentStart = 0; sourceStart = 0
            }
        }
        fingerprint = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        sentences = Self.sentenceRanges(text)
    }
    static func sentenceRanges(_ text: String) -> [NSRange] {
        let tokenizer = NLTokenizer(unit: .sentence); tokenizer.string = text
        var result: [NSRange] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            var start = range.lowerBound, end = range.upperBound
            while start < end && text[start].isWhitespace { start = text.index(after: start) }
            while end > start && text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
            if start < end { result.append(NSRange(start..<end, in: text)) }
            return true
        }
        return result
    }
    func sentence(at offset: Int) -> NSRange? {
        sentences.first { NSMaxRange($0) > offset } ?? sentences.last
    }
    func sourceOffset(at spokenOffset: Int) -> Int {
        let bounded = min(max(0, spokenOffset), text.utf16.count)
        return min(source.utf16.count, max(0, document.map { $0.sourceUTF16Offset(at: documentStart + bounded) - sourceStart } ?? bounded))
    }
    func spokenOffset(at sourceOffset: Int) -> Int {
        let bounded = min(max(0, sourceOffset), source.utf16.count)
        return min(text.utf16.count, max(0, document.map { $0.displayedUTF16Offset(forSourceUTF16Offset: sourceStart + bounded) - documentStart } ?? bounded))
    }
    func sourceRange(_ spokenRange: NSRange) -> NSRange {
        let start = sourceOffset(at: spokenRange.location), end = sourceOffset(at: NSMaxRange(spokenRange))
        return NSRange(location: start, length: max(0, end - start))
    }
    func location(at spokenOffset: Int) -> ReaderSpeechLocation {
        ReaderSpeechLocation(chapterID: chapterID, passageID: passageID, layer: layer, snapshot: source, utf16Offset: sourceOffset(at: spokenOffset))
    }

    func sentenceQuote(at spokenOffset: Int, passage: Passage, translation: ReadingTranslation?, targetLanguage: ReadingLanguage) -> ReaderSpokenSentenceQuote? {
        guard passage.id == passageID, let sentence = sentence(at: spokenOffset) else { return nil }
        let displayed = (text as NSString).substring(with: sentence)
        let raw = sourceRange(sentence)
        guard raw.length > 0, raw.location >= 0, NSMaxRange(raw) <= source.utf16.count else { return nil }
        if layer == "original" {
            guard source == passage.text else { return nil }
            let offset = SourceTextOffsets(source).scalarOffset(forUTF16Offset: raw.location)
            return ReaderSpokenSentenceQuote(selection: SelectedQuote(
                anchor: ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: offset),
                text: displayed, sourceText: (source as NSString).substring(with: raw)), translatedPart: nil)
        }
        guard let variant = ReaderTranslationVariant(rawValue: layer), let translation,
              translation.original == passage.text, translation.text(variant) == source,
              (translation.targetLanguage ?? targetLanguage) == targetLanguage else { return nil }
        let selection = SelectedQuote(anchor: ReadingAnchor(chapterID: chapterID, passageID: passageID),
            text: displayed, sourceText: passage.text, origin: "translation", variant: layer, translationOffset: raw.location)
        // The current Agent quote contract covers the default Chinese layer.
        // Other targets retain the exact displayed sentence with its paragraph anchor.
        let part = targetLanguage == .zh ? ReaderChatQuotePart(passageID: passageID, variant: variant, range: raw,
            text: displayed, status: translation.status(variant)) : nil
        return ReaderSpokenSentenceQuote(selection: selection, translatedPart: part)
    }
}

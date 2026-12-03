import AVFoundation
import LeafhourCore
import NaturalLanguage
import Observation

/// Preview frames are cumulative and the final receipt can revise the preview.
/// Keep only the sentences that have already begun speaking immutable.
struct AnswerSentenceBuffer {
    struct Sentence: Equatable {
        let text: String
        let displayRange: NSRange
    }

    private var sentences: [Sentence] = []
    private var started = 0
    private(set) var isFinal = false
    var lastStarted: Sentence? { started > 0 ? sentences[started - 1] : nil }

    mutating func update(_ markdown: String, isFinal: Bool) -> Bool {
        let updated = Self.sentences(in: MarkdownDocument(source: markdown).text, isFinal: isFinal)
        guard updated.count >= started,
              zip(sentences.prefix(started), updated.prefix(started)).allSatisfy({
                  Self.spokenPrefix($0.text) == Self.spokenPrefix($1.text)
              }) else { return false }
        sentences = updated
        self.isFinal = isFinal
        return true
    }

    mutating func next() -> Sentence? {
        guard started < sentences.count else { return nil }
        defer { started += 1 }
        return sentences[started]
    }

    private static let closers: Set<Character> = ["”", "’", "»", "\"", "'", "」", "』", "）", ")", "]", "】"]
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "。", "！", "？", "؟", "।", "॥"]
    private static let abbreviations: Set<String> = ["dr", "mr", "mrs", "ms", "prof", "sr", "jr", "st", "vs", "fig", "no", "etc"]

    private static func spokenPrefix(_ sentence: String) -> String {
        String(sentence.reversed().drop(while: { closers.contains($0) }).reversed())
    }

    private static func sentence(in text: String, within range: Range<String.Index>) -> Sentence? {
        let trimmedStart = text[range].drop(while: \.isWhitespace)
        guard let last = trimmedStart.lastIndex(where: { !$0.isWhitespace }) else { return nil }
        let visible = trimmedStart.startIndex..<text.index(after: last)
        return Sentence(text: String(text[visible]), displayRange: NSRange(visible, in: text))
    }

    private static func sentences(in text: String, isFinal: Bool) -> [Sentence] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        let ranges = tokenizer.tokens(for: text.startIndex..<text.endIndex)
        var start = text.startIndex
        var sentences: [Sentence] = []

        for (index, range) in ranges.enumerated() {
            let token = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            let plain = spokenPrefix(token)
            guard let end = plain.last, sentenceEnds.contains(end) else { continue }
            if !isFinal && index == ranges.count - 1 && end == "." {
                // A period at the stream edge can belong to an abbreviation or a decimal.
                let word = plain.dropLast().reversed().prefix { $0.isLetter || $0.isNumber || $0 == "." }
                let tail = String(word.reversed())
                if tail.count == 1 || tail.last?.isNumber == true || tail.contains(".")
                    || abbreviations.contains(tail.lowercased()) { continue }
            }
            if let sentence = sentence(in: text, within: start..<range.upperBound) { sentences.append(sentence) }
            start = range.upperBound
        }
        if isFinal, let remainder = sentence(in: text, within: start..<text.endIndex) {
            sentences.append(remainder)
        }
        return sentences
    }
}

@MainActor @Observable
final class DesktopAnswerAudio: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var turnID: String?
    private(set) var spokenSentence: AnswerSentenceBuffer.Sentence?
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private var current: AVSpeechUtterance?
    @ObservationIgnored private var buffer = AnswerSentenceBuffer()

    override init() {
        super.init()
        speaker.delegate = self
    }

    func start(turnID: String, text: String, isFinal: Bool) {
        stop()
        self.turnID = turnID
        update(text, turnID: turnID, isFinal: isFinal)
    }

    func update(_ text: String, turnID: String, isFinal: Bool) {
        guard self.turnID == turnID, !buffer.isFinal else { return }
        guard buffer.update(text, isFinal: isFinal) else {
            stop()
            return
        }
        if current == nil {
            speakNext()
        } else if spokenSentence != nil {
            spokenSentence = buffer.lastStarted
        }
    }

    func stop(turnID: String? = nil) {
        guard let active = self.turnID, turnID == nil || active == turnID else { return }
        self.turnID = nil
        spokenSentence = nil
        current = nil
        buffer = AnswerSentenceBuffer()
        speaker.stopSpeaking(at: .immediate)
    }

    private func speakNext() {
        guard current == nil else { return }
        spokenSentence = nil
        guard let sentence = buffer.next() else {
            if buffer.isFinal { stop() }
            return
        }
        let utterance = AVSpeechUtterance(string: sentence.text)
        if let language = NLLanguageRecognizer.dominantLanguage(for: sentence.text) {
            utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        current = utterance
        speaker.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.current === utterance else { return }
            self.spokenSentence = self.buffer.lastStarted
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.current === utterance else { return }
            self.current = nil
            self.speakNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.current === utterance else { return }
            self.stop()
        }
    }
}

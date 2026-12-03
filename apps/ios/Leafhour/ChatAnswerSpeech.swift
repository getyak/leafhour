import AVFoundation
import NaturalLanguage
import Observation
import LeafhourCore

/// The server publishes cumulative previews. Commit only completed sentences
/// before the final receipt, and drop queued audio if a committed prefix changes.
struct ChatAnswerSentenceBuffer {
    private var committed = ""

    mutating func receive(_ snapshot: String, final: Bool) -> [String]? {
        let text = MarkdownDocument(source: snapshot).text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(committed) else { return nil }
        let suffix = (text as NSString).substring(from: committed.utf16.count)
        let sentences = ReaderSpeechContent.sentenceRanges(suffix)
        var next = 0
        var ready: [String] = []
        let source = suffix as NSString
        for (index, sentence) in sentences.enumerated() {
            let value = source.substring(with: sentence)
            let end = NSMaxRange(sentence)
            // A trailing English period may still become a decimal or an
            // abbreviation. Wait for the next token or the final receipt.
            guard final || Self.endsSentence(value, trailing: index == sentences.count - 1) else { continue }
            let complete = source.substring(with: NSRange(location: next, length: end - next))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !complete.isEmpty { ready.append(complete) }
            next = end
        }
        if final, next < source.length {
            let last = source.substring(from: next).trimmingCharacters(in: .whitespacesAndNewlines)
            if !last.isEmpty { ready.append(last) }
            next = source.length
        }
        committed += source.substring(to: next)
        return ready
    }

    private static func endsSentence(_ text: String, trailing: Bool) -> Bool {
        let closers = "\"'”’」』》）)]"
        guard let end = text.reversed().first(where: { !closers.contains($0) }) else { return false }
        return "。！？?!".contains(end) || (!trailing && end == ".")
    }
}

@MainActor @Observable final class ChatAnswerSpeech: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var turnID: String?
    @ObservationIgnored var onError: (() -> Void)?
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var lease: ChatAudioSessionLease?
    @ObservationIgnored private var utterance: AVSpeechUtterance?
    @ObservationIgnored private var buffer = ChatAnswerSentenceBuffer()
    @ObservationIgnored private var pending: ArraySlice<String> = []
    @ObservationIgnored private var final = false
    @ObservationIgnored private var audioActive = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func start(turnID: String, text: String, final: Bool) {
        stop()
        self.turnID = turnID
        lease = ChatAudioSessionLease(onSuperseded: { [weak self] in self?.stop() })
        receive(turnID: turnID, text: text, final: final)
    }

    func receive(turnID: String, text: String, final: Bool) {
        guard self.turnID == turnID else { return }
        guard let sentences = buffer.receive(text, final: final) else { stop(); return }
        pending.append(contentsOf: sentences)
        self.final = final
        advance()
    }

    func stop() {
        turnID = nil
        utterance = nil
        pending = []
        buffer = ChatAnswerSentenceBuffer()
        final = false
        audioActive = false
        synthesizer.stopSpeaking(at: .immediate)
        lease?.release()
        lease = nil
    }

    private func advance() {
        guard utterance == nil, let lease, lease.isCurrent else { return }
        guard let sentence = pending.popFirst() else {
            if final { stop() }
            return
        }
        if pending.isEmpty { pending = [] }
        if !audioActive {
            do {
                try lease.activate(category: .playback, mode: .spokenAudio, options: [])
                audioActive = true
            } catch {
                stop()
                onError?()
                return
            }
        }
        let value = AVSpeechUtterance(string: sentence)
        if let language = NLLanguageRecognizer.dominantLanguage(for: sentence) {
            value.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        utterance = value
        synthesizer.speak(value)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.utterance === utterance else { return }
            self.utterance = nil
            self.advance()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.utterance === utterance else { return }
            self.stop()
        }
    }
}

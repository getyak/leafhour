import AVFoundation
import LeafhourCore
import NaturalLanguage
import Observation

@MainActor @Observable
final class DesktopListening: NSObject, AVSpeechSynthesizerDelegate {
    enum Phase { case stopped, playing, paused }
    var phase: Phase = .stopped
    var passageID: String?
    var preview = ""
    var speed = 1.0 {
        didSet { if speed != oldValue { changeSpeed() } }
    }
    var followAlong = true
    var error: String?
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private weak var reader: ReaderSession?
    @ObservationIgnored private var cursor: NarrationCursor?
    @ObservationIgnored private var current: AVSpeechUtterance?
    @ObservationIgnored private var spokenOffset = 0
    @ObservationIgnored private var baseOffset = 0

    override init() {
        super.init()
        speaker.delegate = self
    }

    func toggle(_ session: ReaderSession) {
        switch phase {
        case .stopped: play(session)
        case .playing:
            if speaker.pauseSpeaking(at: .immediate) { phase = .paused; checkpoint() }
        case .paused:
            if speaker.continueSpeaking() { phase = .playing }
            else { speak() }
        }
    }

    func play(_ session: ReaderSession, passageID: String? = nil) {
        stop()
        reader = session
        let target = passageID ?? session.currentAnchor?.passageID
        if passageID == nil,
           let resume = session.state.listeningPosition, resume.sourceVersion == session.book.sourceVersion,
           let chapter = session.book.chapters.firstIndex(where: { $0.id == resume.chapterID }),
           let index = session.book.chapters[chapter].passages.firstIndex(where: { $0.id == resume.passageID }),
           resume.layer == "original",
           resume.textFingerprint == ReaderBookmarkPresentation.fingerprint(session.book.chapters[chapter].passages[index].text) {
            cursor = NarrationCursor(chapter: chapter, passage: index)
            spokenOffset = resume.utf16Offset
        } else {
            cursor = NarrationCursor(chapter: session.chapterIndex,
                                     passage: session.chapter.passages.firstIndex { $0.id == target } ?? 0)
        }
        error = nil
        seek()
    }

    var anchor: ReadingAnchor? {
        guard let reader, let cursor, let passageID else { return nil }
        return ReadingAnchor(chapterID: reader.book.chapters[cursor.chapter].id, passageID: passageID)
    }

    func checkpoint() {
        if phase != .stopped { persistPosition() }
    }

    func stop() {
        checkpoint()
        current = nil
        speaker.stopSpeaking(at: .immediate)
        phase = .stopped
        passageID = nil
        preview = ""
        cursor = nil
        spokenOffset = 0
        reader = nil
    }

    func skip(_ direction: Int) {
        guard let reader, let cursor,
              let next = cursor.moving(direction, in: reader.book.chapters) else { return }
        current = nil
        speaker.stopSpeaking(at: .immediate)
        self.cursor = next
        spokenOffset = 0
        seek()
    }

    private func changeSpeed() {
        guard current != nil else { return }
        current = nil
        speaker.stopSpeaking(at: .immediate)
        if phase == .playing { speak() }
    }

    private func seek() {
        guard let reader, let cursor, let valid = cursor.readable(in: reader.book.chapters) else {
            if phase == .stopped { error = String(localized: "There is no selectable text to read aloud here.") }
            let finished = phase == .playing
            stop()
            if let reader, finished { reader.state.listeningPosition = nil; reader.save() }
            return
        }
        if cursor != valid { spokenOffset = 0 }
        self.cursor = valid
        speak()
    }

    private func speak() {
        guard let reader, let cursor else { return }
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        let source = passage.text as NSString
        guard source.length > 0 else { return }
        let offset = min(max(spokenOffset, 0), source.length - 1)
        baseOffset = source.rangeOfComposedCharacterSequence(at: offset).location
        let utterance = AVSpeechUtterance(string: source.substring(from: baseOffset))
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, Float(speed) * AVSpeechUtteranceDefaultSpeechRate)
        let language = reader.detectedSourceLanguage?.rawValue ?? NLLanguageRecognizer.dominantLanguage(for: passage.text)?.rawValue
        if let language { utterance.voice = AVSpeechSynthesisVoice(language: language) }
        current = utterance
        passageID = passage.id
        preview = passage.text
        phase = .playing
        persistPosition()
        speaker.speak(utterance)
    }

    private func persistPosition(save: Bool = true) {
        guard let reader, let cursor else { return }
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        reader.state.listeningPosition = ReaderListeningPosition(
            sourceVersion: reader.book.sourceVersion, chapterID: chapter.id, passageID: passage.id,
            layer: "original", utf16Offset: spokenOffset,
            textFingerprint: ReaderBookmarkPresentation.fingerprint(passage.text), viewport: reader.currentAnchor)
        if save { reader.save() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.current === utterance, let reader, let selfCursor = self.cursor else { return }
            self.current = nil
            let nextIndex = selfCursor.chapter + 1
            if reader.book.hasOnlySomeChapters, selfCursor.passage + 1 == reader.book.chapters[selfCursor.chapter].passages.count,
               reader.book.chapters.indices.contains(nextIndex), reader.book.chapters[nextIndex].passages.isEmpty {
                let loaded = await reader.loadChapterForListening(nextIndex)
                guard self.reader === reader, self.cursor == selfCursor, self.phase == .playing, self.current == nil else { return }
                guard loaded else {
                    self.stop()
                    self.error = String(localized: "Connect to continue listening to the next chapter.")
                    return
                }
            }
            self.spokenOffset = 0
            self.cursor = selfCursor.moving(1, in: reader.book.chapters)
            self.seek()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.current === utterance else { return }
            self.spokenOffset = self.baseOffset + characterRange.location
            self.persistPosition(save: false)
        }
    }
}

struct NarrationCursor: Equatable {
    let chapter: Int
    let passage: Int

    func moving(_ step: Int, in chapters: [BookChapter]) -> Self? {
        guard chapters.indices.contains(chapter), step == 1 || step == -1 else { return nil }
        let candidate = passage + step
        if chapters[chapter].passages.indices.contains(candidate) { return Self(chapter: chapter, passage: candidate) }
        var index = chapter + step
        while chapters.indices.contains(index) {
            if !chapters[index].passages.isEmpty {
                return Self(chapter: index, passage: step == 1 ? 0 : chapters[index].passages.count - 1)
            }
            index += step
        }
        return nil
    }

    func readable(in chapters: [BookChapter]) -> Self? {
        var cursor: Self? = self
        while let current = cursor, chapters.indices.contains(current.chapter) {
            if chapters[current.chapter].passages.indices.contains(current.passage),
               !chapters[current.chapter].passages[current.passage].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return current
            }
            cursor = current.moving(1, in: chapters)
        }
        return nil
    }
}

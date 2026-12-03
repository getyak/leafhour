import AVFoundation
import LeafhourCore
import MediaPlayer
import NaturalLanguage
import Observation

@MainActor @Observable
final class DesktopListening: NSObject, AVSpeechSynthesizerDelegate {
    enum Phase { case stopped, playing, paused }
    var phase: Phase = .stopped
    var passageID: String?
    private(set) var sentence: DesktopSpokenSentence?
    private(set) var preview = ""
    var speed = 1.0 {
        didSet { if speed != oldValue { changeSpeed() } }
    }
    var followAlong = true
    var error: String?
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private(set) var reader: ReaderSession?
    @ObservationIgnored var willPlay: (ReaderSession) -> Void = { _ in }
    @ObservationIgnored private var narration: DesktopNarrationText?
    @ObservationIgnored private var systemControls: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var cursor: NarrationCursor?
    @ObservationIgnored private var current: AVSpeechUtterance?
    @ObservationIgnored private var spokenOffset = 0
    @ObservationIgnored private var baseOffset = 0

    override init() {
        super.init()
        speaker.delegate = self
    }

    func toggle(_ session: ReaderSession) {
        guard reader === session else { play(session); return }
        switch phase {
        case .stopped: play(session)
        case .playing: pause()
        case .paused: resume()
        }
    }

    func pause() {
        guard phase == .playing else { return }
        if !speaker.pauseSpeaking(at: .immediate) {
            current = nil
            speaker.stopSpeaking(at: .immediate)
        }
        phase = .paused
        checkpoint()
        updateNowPlaying()
    }

    func resume() {
        guard let reader, phase == .paused else { return }
        willPlay(reader)
        if speaker.continueSpeaking() {
            phase = .playing
            updateNowPlaying()
        } else { speak() }
    }

    /// The explicit source point takes precedence over a saved listening bookmark.
    func play(_ session: ReaderSession, passageID: String? = nil, sourceOffset: Int? = nil) {
        stop()
        willPlay(session)
        reader = session
        followAlong = true
        let target = passageID ?? session.currentAnchor?.passageID
        if passageID == nil, sourceOffset == nil,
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
            if let sourceOffset { spokenOffset = sourceOffset }
            else if passageID == nil, let anchor = session.currentAnchor,
                    let source = session.chapter.passages.first(where: { $0.id == anchor.passageID })?.text {
                let offset = SourceTextOffsets(source).utf16Offset(forScalarOffset: anchor.characterOffset)
                let text = DesktopNarrationText(source, usesMarkdown: session.book.rendersMarkdown)
                spokenOffset = text.sentence(at: text.displayOffset(offset))?.sourceOffset ?? offset
            }
        }
        error = nil
        seek()
    }

    var anchor: ReadingAnchor? {
        guard let reader, let cursor, let passageID else { return nil }
        let chapter = reader.book.chapters[cursor.chapter]
        let source = chapter.passages[cursor.passage].text
        return ReadingAnchor(chapterID: chapter.id, passageID: passageID,
                             characterOffset: SourceTextOffsets(source).scalarOffset(forUTF16Offset: sentence?.sourceOffset ?? 0))
    }

    var title: String { reader?.displayTitle ?? "" }

    var chapterTitle: String {
        guard let reader, let cursor else { return "" }
        return reader.displayChapterTitle(reader.book.chapters[cursor.chapter])
    }

    func enableSystemControls() {
        guard systemControls.isEmpty else { return }
        let commands = MPRemoteCommandCenter.shared()
        func register(_ command: MPRemoteCommand, perform: @escaping @MainActor (DesktopListening) -> Void) {
            let token = command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { perform(self) } }
                return .success
            }
            systemControls.append((command, token))
        }
        register(commands.playCommand) { $0.resume() }
        register(commands.pauseCommand) { $0.pause() }
        register(commands.togglePlayPauseCommand) { listening in
            if let reader = listening.reader { listening.toggle(reader) }
        }
        register(commands.previousTrackCommand) { $0.skip(-1) }
        register(commands.nextTrackCommand) { $0.skip(1) }
    }

    private func updateNowPlaying() {
        guard !systemControls.isEmpty else { return }
        let center = MPNowPlayingInfoCenter.default()
        if phase == .stopped {
            center.playbackState = .stopped
            center.nowPlayingInfo = nil
        } else {
            center.nowPlayingInfo = [MPMediaItemPropertyTitle: chapterTitle, MPMediaItemPropertyAlbumTitle: title,
                                     MPNowPlayingInfoPropertyPlaybackRate: phase == .playing ? speed : 0,
                                     MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue]
            center.playbackState = phase == .playing ? .playing : .paused
        }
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
        sentence = nil
        preview = ""
        narration = nil
        cursor = nil
        spokenOffset = 0
        reader = nil
        updateNowPlaying()
    }

    func skip(_ direction: Int) {
        guard let reader, let cursor,
              let next = cursor.moving(direction, in: reader.book.chapters) else { return }
        willPlay(reader)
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
        let narration = DesktopNarrationText(passage.text, usesMarkdown: reader.book.rendersMarkdown)
        let source = narration.text as NSString
        guard source.length > 0 else {
            spokenOffset = 0
            self.cursor = cursor.moving(1, in: reader.book.chapters)
            seek()
            return
        }
        self.narration = narration
        let offset = min(max(narration.displayOffset(spokenOffset), 0), source.length - 1)
        baseOffset = source.rangeOfComposedCharacterSequence(at: offset).location
        let utterance = AVSpeechUtterance(string: source.substring(from: baseOffset))
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, Float(speed) * AVSpeechUtteranceDefaultSpeechRate)
        let language = reader.detectedSourceLanguage?.rawValue ?? NLLanguageRecognizer.dominantLanguage(for: passage.text)?.rawValue
        if let language { utterance.voice = AVSpeechSynthesisVoice(language: language) }
        current = utterance
        passageID = passage.id
        sentence = narration.sentence(at: baseOffset)
        preview = sentence?.text ?? narration.text
        phase = .playing
        persistPosition()
        updateNowPlaying()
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
            guard self.phase == .playing, self.current === utterance,
                  let reader, let selfCursor = self.cursor else { return }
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
            guard let narration = self.narration else { return }
            let offset = self.baseOffset + characterRange.location
            self.spokenOffset = narration.sourceOffset(offset)
            if let sentence = narration.sentence(at: offset), self.sentence != sentence {
                self.sentence = sentence
                self.preview = sentence.text
            }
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

import AVFoundation
import LeafhourCore
import MediaPlayer
import NaturalLanguage
import Observation

@MainActor @Observable
final class DesktopListening: NSObject, AVSpeechSynthesizerDelegate {
    enum Phase { case stopped, playing, paused }
    enum VoiceChoice: Hashable { case mac(String?), local(DesktopLocalListeningVoice), online(String) }
    private enum Voice { case automatic, mac, local(DesktopLocalListeningVoice), online(NaturalNarrationVoice, CloudBookIdentity) }
    private enum GeneratedVoice {
        case online(CloudLibraryClient, CloudBookIdentity, NaturalNarrationVoice)
        case local(DesktopLocalListeningVoice)
    }
    private struct AudioPassage {
        let source: DesktopBookAudioPassage
        let chapterID: String
        let passageID: String
    }
    var phase: Phase = .stopped
    var passageID: String?
    private(set) var sentence: DesktopSpokenSentence?
    private(set) var preview = ""
    var speed = 1.0 {
        didSet { if speed != oldValue { changeSpeed() } }
    }
    var followAlong = true
    var error: String?
    private var voice = Voice.automatic
    private var macVoiceID: String?
    private var speechLanguage: String?
    private(set) var checkingOnlineVoice = false
    private(set) var voiceSwitchNotice: String?
    private(set) var onlineVoiceNeedsSignIn = false
    var canSelectOnlineVoice: Bool {
        guard let reader else { return false }
        return cloud != nil && (reader.book.cloud != nil || classicAudio != nil)
            && !reader.packageVerificationPending && reader.packageVerificationError == nil
    }
    var macVoices: [AVSpeechSynthesisVoice] {
        guard let language = Self.languageCode(speechLanguage ?? AVSpeechSynthesisVoice(language: nil)?.language) else { return [] }
        return installedMacVoices.filter { Self.languageCode($0.language) == language }
    }
    var voiceChoice: VoiceChoice {
        if case .local(let voice) = voice { return .local(voice) }
        if case .online(let model, _) = voice { return .online(model.id) }
        return .mac(selectedMacVoice?.identifier)
    }
    var macVoiceName: String? { selectedMacVoice?.name }
    var localVoice: DesktopLocalListeningVoice? {
        if case .local(let voice) = voice { return voice }
        return nil
    }
    private(set) var customVoice: DesktopCustomListeningVoice?
    private(set) var preferredLocalVoice: DesktopLocalListeningVoice? {
        didSet { defaults?.set(preferredLocalVoice.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.preferredLocalVoiceKey) }
    }
    private var selectedMacVoice: AVSpeechSynthesisVoice? {
        macVoices.first { $0.identifier == macVoiceID }
    }
    var onlineVoice: NaturalNarrationVoice? {
        if !readingUnmatchedCatalogPassage, case .online(let voice, _) = voice { return voice }
        return nil
    }
    private(set) var preparingOnline = false
    private(set) var waitingForMoreAudio = false
    private(set) var usingPreviousDownload = false
    private(set) var needsSpeechPermission = false
    private(set) var spokenClip: DesktopSpokenClip?
    private var playbackUTF16Offset: Int?
    struct ChapterPreparation {
        enum State { case preparing, ready, failed(String) }
        let reader: ReaderSession
        let chapterID: String
        var completed = 0
        var total: Int
        var state = State.preparing
    }
    private(set) var chapterPreparation: ChapterPreparation?
    var isPreparingChapter: Bool {
        if case .preparing? = chapterPreparation?.state { return true }
        return false
    }
    @ObservationIgnored private var chapterPreparationID = UUID()
    @ObservationIgnored private var chapterTask: Task<Void, Never>?
    var textLayerLabel: String? {
        if let variant = activeSource?.variant {
            return variant == .literal ? String(localized: "Literal translation") : String(localized: "Interpretive translation")
        }
        return preferredTranslation != nil ? String(localized: "Original") : nil
    }
    var speechPrivacyURL: URL? {
        guard needsSpeechPermission, let cloud else { return nil }
        return URL(string: "/library?settings=data", relativeTo: cloud.baseURL)?.absoluteURL
    }
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private lazy var installedMacVoices = AVSpeechSynthesisVoice.speechVoices()
        .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    @ObservationIgnored private(set) var reader: ReaderSession?
    @ObservationIgnored var willPlay: (ReaderSession) -> Void = { _ in }
    @ObservationIgnored private var narration: DesktopNarrationText?
    @ObservationIgnored private var systemControls: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var systemCheckpoint: Task<Void, Never>?
    @ObservationIgnored private let cloud: CloudLibraryClient?
    @ObservationIgnored private let resources: Bundle
    private var classicAudio: DesktopClassicAudio?
    private var readingUnmatchedCatalogPassage = false
    @ObservationIgnored private let bookAudio = DesktopBookAudio()
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let localNarrator: DesktopLocalNarrator
    private static let preferredLocalVoiceKey = "desktop.preferredLocalListeningVoice"
    private static let customVoiceKey = "desktop.customListeningVoice"
    @ObservationIgnored private var capabilityTask: Task<Void, Never>?
    @ObservationIgnored private var retryMacOnOnlineFailure = false
    @ObservationIgnored private var passageAdvance: Task<Void, Never>?
    @ObservationIgnored private var playbackID = UUID()
    @ObservationIgnored private var onlineOutputActive = false
    @ObservationIgnored private var cursor: NarrationCursor?
    @ObservationIgnored private var current: AVSpeechUtterance?
    @ObservationIgnored private var spokenOffset = 0
    @ObservationIgnored private var baseOffset = 0
    @ObservationIgnored private var pendingResume: ReaderListeningPosition?
    @ObservationIgnored private var timedClipText: DesktopNarrationText?
    @ObservationIgnored private var timedStart: Int?
    @ObservationIgnored private var forceOriginal = false
    private var preferredTranslation: ReaderTranslationVariant?
    private var activeSource: DesktopBookAudioPassage?

    init(cloud: CloudLibraryClient? = nil, resources: Bundle = .main, defaults: UserDefaults? = nil,
         localNarrator: DesktopLocalNarrator = DesktopLocalNarrator()) {
        self.cloud = cloud
        self.resources = resources
        self.defaults = defaults
        self.localNarrator = localNarrator
        self.preferredLocalVoice = defaults?.data(forKey: Self.preferredLocalVoiceKey)
            .flatMap { try? JSONDecoder().decode(DesktopLocalListeningVoice.self, from: $0) }
        self.customVoice = defaults?.data(forKey: Self.customVoiceKey)
            .flatMap { try? JSONDecoder().decode(DesktopCustomListeningVoice.self, from: $0) }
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

    func togglePlayback() {
        switch phase {
        case .playing: pause()
        case .paused: resume()
        case .stopped: break
        }
    }

    func pause() {
        guard phase == .playing else { return }
        if preparingOnline, !checkingOnlineVoice { capabilityTask?.cancel(); capabilityTask = nil }
        if !bookAudio.pause(), !speaker.pauseSpeaking(at: .immediate) {
            current = nil
            speaker.stopSpeaking(at: .immediate)
        }
        preparingOnline = false
        phase = .paused
        checkpoint()
        updateNowPlaying()
    }

    func resume() {
        guard let reader, phase == .paused else { return }
        if chapterTask != nil { cancelChapterPreparation() }
        willPlay(reader)
        phase = .playing
        defer { updateNowPlaying() }
        guard passageAdvance == nil else { return }
        if !bookAudio.resume(), current == nil || !speaker.continueSpeaking() { speak() }
    }

    func selectVoice(_ choice: VoiceChoice) {
        guard reader != nil, cursor != nil, phase != .stopped else { return }
        switch choice {
        case .mac(let identifier):
            if case .mac = voice, macVoiceID == identifier, !checkingOnlineVoice { return }
            macVoiceID = identifier
            preferredLocalVoice = nil
            switchVoice(to: .mac)
        case .local(let selection):
            useLocalVoice(selection)
        case .online(let id):
            requestOnlineVoice(id)
        }
    }

    func useLocalVoice(_ selection: DesktopLocalListeningVoice) {
        preferredLocalVoice = selection
        guard phase != .stopped, voiceChoice != .local(selection) || checkingOnlineVoice else { return }
        switchVoice(to: .local(selection))
    }

    func useAutomaticVoice() {
        preferredLocalVoice = nil
        if phase != .stopped { switchVoice(to: .automatic) }
    }

    func saveCustomVoice(_ configuration: DesktopCustomListeningVoice) {
        customVoice = configuration
        defaults?.set(try? JSONEncoder().encode(configuration), forKey: Self.customVoiceKey)
        useLocalVoice(.custom(configuration))
    }

    private func switchVoice(to voice: Voice, retryMac: Bool = false) {
        let wasLocal = localVoice != nil
        retireGeneratedPlayback()
        stopMacOutput()
        self.voice = voice
        readingUnmatchedCatalogPassage = false
        if wasLocal, localVoice == nil { releaseLocalModel() }
        retryMacOnOnlineFailure = retryMac
        error = nil
        voiceSwitchNotice = nil
        if phase == .playing, let reader {
            willPlay(reader)
            speak()
        }
        updateNowPlaying()
    }

    private func requestOnlineVoice(_ voiceID: String) {
        guard canSelectOnlineVoice, voiceChoice != .online(voiceID) else { return }
        guard capabilityTask == nil || checkingOnlineVoice else { return }
        capabilityTask?.cancel()
        let id = playbackID
        checkingOnlineVoice = true
        voiceSwitchNotice = nil
        // Keep the current voice playing while checking the requested model.
        capabilityTask = Task { [weak self] in
            let choices = await self?.onlineVoiceOptions()
            guard let self, !Task.isCancelled, playbackID == id else { return }
            capabilityTask = nil
            checkingOnlineVoice = false
            guard let (identity, voices) = choices, let voice = voices.first(where: { $0.id == voiceID }) else {
                voiceSwitchNotice = String(localized: "Online voice unavailable")
                return
            }
            preferredLocalVoice = nil
            switchVoice(to: .online(voice, identity), retryMac: true)
        }
    }

    /// Explicit source points belong to the original and override the saved checkpoint.
    func play(_ session: ReaderSession, passageID: String? = nil, sourceOffset: Int? = nil) {
        let previousVoice = reader === session ? voice : preferredLocalVoice.map(Voice.local) ?? .automatic
        stop()
        voice = previousVoice
        willPlay(session)
        reader = session
        classicAudio = DesktopClassicAudio.bundled(for: session.book, in: resources)
        followAlong = true
        forceOriginal = sourceOffset != nil
        preferredTranslation = Self.translationPreference(session.state.preferences)
        let target = passageID ?? session.currentAnchor?.passageID
        if passageID == nil, sourceOffset == nil,
           let resume = session.state.listeningPosition, resume.sourceVersion == session.book.sourceVersion,
           let chapter = session.book.chapters.firstIndex(where: { $0.id == resume.chapterID }),
           let index = session.book.chapters[chapter].passages.firstIndex(where: { $0.id == resume.passageID }),
           canRestore(resume, for: session.book.chapters[chapter].passages[index], in: session) {
            cursor = NarrationCursor(chapter: chapter, passage: index)
            pendingResume = resume
            if resume.layer == "original" { spokenOffset = resume.utf16Offset }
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
        guard let reader, let cursor, let passageID, reader.book.chapters.indices.contains(cursor.chapter) else { return nil }
        let chapter = reader.book.chapters[cursor.chapter]
        guard chapter.passages.indices.contains(cursor.passage), chapter.passages[cursor.passage].id == passageID else { return nil }
        let source = chapter.passages[cursor.passage].text
        let sentenceStart = sentence.flatMap { narration?.sourceOffset($0.displayRange.location) }
        let originalClipStart = spokenClip.flatMap { $0.variant == nil ? $0.sourceRange.location : nil }
        let originalOffset = activeSource?.variant == nil ? spokenOffset : 0
        return ReadingAnchor(chapterID: chapter.id, passageID: passageID,
                             characterOffset: SourceTextOffsets(source).scalarOffset(forUTF16Offset: sentenceStart ?? originalClipStart ?? originalOffset))
    }

    func playbackOffset(in text: String, variant: ReaderTranslationVariant?) -> Int? {
        guard let playbackUTF16Offset, let activeSource, activeSource.variant == variant,
              activeSource.source.utf8.elementsEqual(text.utf8) else { return nil }
        return playbackUTF16Offset
    }

    var pageLocation: DesktopPageLocation? {
        guard let anchor else { return nil }
        guard let activeSource else { return .init(anchor: anchor) }
        return .playback(anchor, source: activeSource.source, variant: activeSource.variant,
                         word: playbackUTF16Offset, clipStart: spokenClip?.sourceRange.location)
    }

    func locationRequest() -> DesktopSourceLine.Request? {
        guard let anchor else { return nil }
        let translationOffset = spokenClip.flatMap { $0.variant == nil ? nil : $0.sourceRange.location }
        return DesktopSourceLine.Request(navigationID: UUID(), anchor: anchor, translatedUTF16Offset: translationOffset)
    }

    var title: String {
        guard let reader else { return "" }
        return DesktopClassic.matching(reader.book)?.title ?? reader.displayTitle
    }

    var chapterTitle: String {
        guard let reader, let cursor else { return "" }
        return reader.displayChapterTitle(reader.book.chapters[cursor.chapter])
    }

    struct CompanionRow: Identifiable {
        let isTranslation: Bool
        let text: String?
        let isNarrated: Bool
        var id: Bool { isTranslation }
    }

    var companionShowsComparison: Bool {
        reader?.state.preferences.viewMode == .parallel
    }

    var companionExcerpt: [CompanionRow] {
        guard phase != .stopped, let reader, let cursor, let anchor else { return [] }
        let passage = reader.book.chapters[cursor.chapter].passages[cursor.passage]
        guard passage.id == anchor.passageID else { return [] }

        let preferences = reader.state.preferences
        let spokenVariant = activeSource?.variant
        let spoken = activeSource != nil && !preview.isEmpty ? preview : nil
        let hasPosition = companionReplayOffset != nil
        let original = CompanionRow(isTranslation: false,
                                    text: (spokenVariant == nil ? spoken : nil) ?? DesktopNarrationText(
                                        passage.text, usesMarkdown: reader.book.rendersMarkdown).text,
                                    isNarrated: spokenVariant == nil && hasPosition)
        let translated = CompanionRow(isTranslation: true,
                                      text: spokenVariant == nil ? DesktopBookAudioPassage.translation(
                                        reader.translations[passage.id], of: passage, variant: preferences.translationVariant,
                                        targetLanguage: reader.translationSettings.targetLanguage
                                      ) : spoken,
                                      isNarrated: spokenVariant != nil && hasPosition)
        if companionShowsComparison {
            return preferences.parallelOrder == .sourceFirst ? [original, translated] : [translated, original]
        }
        return [spokenVariant == nil ? original : translated]
    }

    private var companionReplayOffset: Int? {
        if let clip = spokenClip { return clip.sourceRange.location }
        return sentence.flatMap { narration?.sourceOffset($0.displayRange.location) }
    }

    var canReplayCompanionExcerpt: Bool {
        phase != .stopped && companionReplayOffset != nil && !preparingOnline && !waitingForMoreAudio
    }

    func replayCompanionExcerpt() {
        guard canReplayCompanionExcerpt, let reader, let offset = companionReplayOffset else { return }
        willPlay(reader)
        retireGeneratedPlayback()
        stopMacOutput()
        spokenOffset = offset
        seek()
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
        register(commands.togglePlayPauseCommand) { $0.togglePlayback() }
        register(commands.previousTrackCommand) { $0.skip(-1) }
        register(commands.nextTrackCommand) { $0.skip(1) }
        systemCheckpoint = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
                guard let self else { return }
                self.checkpoint()
            }
        }
    }

    deinit { systemCheckpoint?.cancel() }

    private func updateNowPlaying() {
        guard !systemControls.isEmpty else { return }
        let center = MPNowPlayingInfoCenter.default()
        if phase == .stopped {
            center.playbackState = .stopped
            center.nowPlayingInfo = nil
        } else {
            let outputPlaying = phase == .playing && (current != nil || onlineOutputActive)
            center.nowPlayingInfo = [MPMediaItemPropertyTitle: chapterTitle, MPMediaItemPropertyAlbumTitle: title,
                                     MPNowPlayingInfoPropertyPlaybackRate: outputPlaying ? speed : 0,
                                     MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue]
            center.playbackState = outputPlaying ? .playing : .paused
        }
    }

    func checkpoint() {
        if phase != .stopped { persistPosition() }
    }

    func stop() {
        cancelChapterPreparation()
        checkpoint()
        retireGeneratedPlayback()
        if localVoice != nil { releaseLocalModel() }
        needsSpeechPermission = false
        voiceSwitchNotice = nil
        voice = .automatic
        classicAudio = nil
        readingUnmatchedCatalogPassage = false
        onlineVoiceNeedsSignIn = false
        speechLanguage = nil
        forceOriginal = false
        preferredTranslation = nil
        clearPassagePosition()
        stopMacOutput()
        phase = .stopped
        passageID = nil
        sentence = nil
        preview = ""
        narration = nil
        cursor = nil
        reader = nil
        updateNowPlaying()
    }

    func skip(_ direction: Int) {
        guard let reader, let cursor,
              let next = cursor.moving(direction, in: reader.book.chapters) else { return }
        if chapterTask != nil { cancelChapterPreparation() }
        willPlay(reader)
        retireGeneratedPlayback()
        stopMacOutput()
        self.cursor = next
        error = nil
        clearPassagePosition()
        seek()
    }

    private func changeSpeed() {
        bookAudio.setSpeed(speed)
        defer { updateNowPlaying() }
        guard current != nil else { return }
        stopMacOutput()
        if phase == .playing { speak() }
    }

    private func stopMacOutput() {
        current = nil
        speaker.stopSpeaking(at: .immediate)
    }

    private func seek() {
        guard let reader, let cursor, let valid = cursor.readable(in: reader.book.chapters) else {
            if phase == .stopped { error = String(localized: "There is no selectable text to read aloud here.") }
            let finished = phase == .playing
            stop()
            if let reader, finished { reader.state.listeningPosition = nil; reader.save() }
            return
        }
        if cursor != valid { clearPassagePosition() }
        self.cursor = valid
        speak()
    }

    private func speak() {
        guard let reader, let cursor else { return }
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        let source = bookAudioSource(passage, in: reader)
        speechLanguage = source.targetLanguage?.rawValue ?? reader.detectedSourceLanguage?.rawValue
            ?? NLLanguageRecognizer.dominantLanguage(for: passage.text)?.rawValue
        readingUnmatchedCatalogPassage = false
        if let localVoice {
            let target = AudioPassage(source: source, chapterID: chapter.id, passageID: passage.id)
            playGeneratedAudio(.local(localVoice), reader: reader, cursor: cursor, target: target)
            return
        }
        if let cloud, !reader.packageVerificationPending, reader.packageVerificationError == nil {
            switch voice {
            case .automatic:
                if reader.book.cloud != nil {
                    discoverBookVoice(passage: passage)
                    return
                }
            case .online(let model, let identity):
                if Self.supports(model, language: speechLanguage) {
                    if let target = onlinePassage(reader: reader, cursor: cursor, identity: identity, source: source) {
                        playGeneratedAudio(.online(cloud, identity, model), reader: reader, cursor: cursor, target: target)
                        return
                    }
                    // Generated section headings and license notices can exist
                    // only in the bundled copy. Keep the selected online model
                    // for the next matching passage while reading these locally.
                    readingUnmatchedCatalogPassage = reader.book.cloud == nil && classicAudio != nil
                }
                if !readingUnmatchedCatalogPassage { voiceSwitchNotice = String(localized: "Online voice unavailable") }
            case .mac, .local:
                break
            }
        }
        if !readingUnmatchedCatalogPassage { voice = .mac }
        adoptSource(source)
        let narration = DesktopNarrationText(source.source, usesMarkdown: source.variant == nil && reader.book.rendersMarkdown)
        let text = narration.text as NSString
        let offset = min(max(narration.displayOffset(spokenOffset), 0), text.length)
        if text.length == 0 || spokenOffset >= source.source.utf16.count || offset >= text.length {
            phase = .playing
            advance(after: cursor, reader: reader)
            return
        }
        self.narration = narration
        baseOffset = text.rangeOfComposedCharacterSequence(at: offset).location
        let utterance = AVSpeechUtterance(string: text.substring(from: baseOffset))
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, Float(speed) * AVSpeechUtteranceDefaultSpeechRate)
        utterance.voice = selectedMacVoice ?? AVSpeechSynthesisVoice(language: speechLanguage)
        current = utterance
        passageID = passage.id
        playbackUTF16Offset = narration.sourceOffset(baseOffset)
        showMacSentence(at: baseOffset, in: narration)
        phase = .playing
        persistPosition()
        updateNowPlaying()
        speaker.speak(utterance)
    }

    private func retireGeneratedPlayback() {
        playbackID = UUID()
        capabilityTask?.cancel()
        capabilityTask = nil
        checkingOnlineVoice = false
        retryMacOnOnlineFailure = false
        passageAdvance?.cancel()
        passageAdvance = nil
        bookAudio.stop()
        onlineOutputActive = false
        preparingOnline = false
        waitingForMoreAudio = false
        usingPreviousDownload = false
        timedClipText = nil
        timedStart = nil
    }

    private func releaseLocalModel() {
        _ = bookAudio.serialize { [weak self] in
            // A new local playback may already have taken over before this queued
            // release runs; keep its model instead of unloading it under playback.
            guard let self, self.localVoice == nil else { return }
            await self.localNarrator.unload()
        }
    }

    private func clearPassagePosition() {
        playbackUTF16Offset = nil
        activeSource = nil
        spokenClip = nil
        narration = nil
        sentence = nil
        preview = ""
        pendingResume = nil
        spokenOffset = 0
    }

    private func adoptSource(_ source: DesktopBookAudioPassage) {
        let changed = activeSource?.layer != source.layer || activeSource?.fingerprint != source.fingerprint
        if let pendingResume {
            spokenOffset = source.matches(pendingResume) ? pendingResume.utf16Offset : 0
        } else if changed && (activeSource != nil || source.variant != nil) {
            spokenOffset = 0
        }
        if changed {
            playbackUTF16Offset = nil
            sentence = nil
            narration = nil
            spokenClip = nil
            preview = source.text as String
        }
        pendingResume = nil
        activeSource = source
    }

    private static func languageCode(_ tag: String?) -> String? {
        tag.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
    }

    private func showMacSentence(at offset: Int, in narration: DesktopNarrationText) {
        guard let source = activeSource, let spoken = narration.spokenSentence(at: offset, startingAt: baseOffset) else {
            sentence = nil
            spokenClip = nil
            preview = narration.text
            return
        }
        if let variant = source.variant {
            sentence = nil
            spokenClip = DesktopSpokenClip(source: source.source, variant: variant, sourceRange: spoken.displayRange)
        } else {
            sentence = spoken
            spokenClip = nil
        }
        preview = spoken.text
    }

    private func bookAudioSource(_ passage: Passage, in reader: ReaderSession) -> DesktopBookAudioPassage {
        if !forceOriginal, let preferredTranslation {
            let language = reader.translationSettings.targetLanguage
            if let translation = DesktopBookAudioPassage.translation(reader.translations[passage.id], of: passage,
                                                                      variant: preferredTranslation, targetLanguage: language) {
                return DesktopBookAudioPassage(translation, usesMarkdown: false, variant: preferredTranslation, targetLanguage: language)
            }
        }
        return DesktopBookAudioPassage(passage.text, usesMarkdown: reader.book.rendersMarkdown)
    }

    static func translationPreference(_ preferences: ReaderPreferences) -> ReaderTranslationVariant? {
        if preferences.viewMode == .translation || (preferences.viewMode == .parallel && preferences.parallelOrder == .translationFirst) {
            return preferences.translationVariant
        }
        return nil
    }

    func readingLayerChanged(in session: ReaderSession) {
        if chapterPreparation?.reader === session { cancelChapterPreparation() }
        guard reader === session, phase != .stopped, cursor != nil else { return }
        let choice = Self.translationPreference(session.state.preferences)
        let hadChoice = forceOriginal ? nil : preferredTranslation
        guard choice != hadChoice || (activeSource?.targetLanguage != nil &&
              activeSource?.targetLanguage != session.translationSettings.targetLanguage) else { return }
        let playing = phase == .playing
        retireGeneratedPlayback()
        stopMacOutput()
        clearPassagePosition()
        preferredTranslation = choice
        forceOriginal = false
        if playing { seek() }
    }

    func prepareChapter(in session: ReaderSession) {
        guard phase != .playing, chapterTask == nil, let cloud, let identity = session.book.cloud,
              !session.packageVerificationPending, session.packageVerificationError == nil else { return }
        let chapter = session.chapter
        let preferred = Self.translationPreference(session.state.preferences)
        let language = session.translationSettings.targetLanguage
        let passages = chapter.passages.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !passages.isEmpty else { return }
        var sources: [(Passage, DesktopBookAudioPassage)] = []
        for passage in passages {
            if let preferred, !passage.heading, passage.resourcePath == nil {
                guard let translated = DesktopBookAudioPassage.translation(session.translations[passage.id], of: passage,
                    variant: preferred, targetLanguage: language) else {
                    chapterPreparation = .init(reader: session, chapterID: chapter.id, total: passages.count,
                        state: .failed(String(localized: "Some translations in this chapter are not available yet.")))
                    return
                }
                sources.append((passage, DesktopBookAudioPassage(translated, usesMarkdown: false,
                    variant: preferred, targetLanguage: language)))
            } else {
                sources.append((passage, DesktopBookAudioPassage(passage.text, usesMarkdown: session.book.rendersMarkdown)))
            }
        }
        let id = UUID()
        chapterPreparationID = id
        chapterPreparation = .init(reader: session, chapterID: chapter.id, total: sources.count)
        chapterTask = bookAudio.serialize { [weak self, weak session] in
            guard let self, let session else { return }
            defer { if chapterPreparationID == id { chapterTask = nil } }
            do {
                guard await cloud.activeAccount()?.id == identity.ownerID,
                      let voice = try await cloud.naturalNarrationVoices(identity: identity).first(where: {
                          $0.id == "natural-auto" && $0.usesBookAudioEdition == true &&
                          $0.provider == NaturalNarrationVoice.volcengineProvider
                      }) else { throw LibraryError.invalid(String(localized: "Online voice is unavailable.")) }
                for (index, entry) in sources.enumerated() {
                    let (passage, source) = entry
                    var start = 0
                    while start < source.text.length {
                        try Task.checkCancellation()
                        guard chapterPreparationID == id, session.book.cloud == identity,
                              !session.packageVerificationPending, session.packageVerificationError == nil,
                              session.book.chapters.first(where: { $0.id == chapter.id })?.passages.first(where: { $0.id == passage.id })?.text.utf8.elementsEqual(passage.text.utf8) == true
                        else { throw CancellationError() }
                        if let variant = source.variant {
                            guard session.translationSettings.targetLanguage == language,
                                  DesktopBookAudioPassage.translation(session.translations[passage.id], of: passage,
                                    variant: variant, targetLanguage: language)?.utf8.elementsEqual(source.source.utf8) == true
                            else { throw CancellationError() }
                        }
                        let selection = source.selection(identity: identity, chapterID: chapter.id, passageID: passage.id,
                                                         start: start, voice: voice)
                        let progress = ChapterDownloadProgress(start)
                        try await cloud.streamNaturalNarration(selection, voiceID: voice.id, requestID: UUID(), layer: source.layer) { clip in
                            guard !clip.isOfflineEditionFallback else {
                                throw LibraryError.invalid("The requested edition is unavailable offline.")
                            }
                            await progress.accept(clip)
                        }
                        guard progress.end > start else { throw LibraryError.invalid("No new audio was delivered.") }
                        start = progress.end
                    }
                    guard chapterPreparationID == id, !Task.isCancelled else { return }
                    chapterPreparation?.completed = index + 1
                }
                chapterPreparation?.state = .ready
            } catch {
                guard chapterPreparationID == id, !Task.isCancelled else { return }
                let message = (error as? CloudRequestError)?.status == 428
                    ? String(localized: "Online voice needs permission")
                    : String(localized: "Chapter audio could not finish. You can retry.")
                chapterPreparation?.state = .failed(message)
            }
        }
    }

    func cancelChapterPreparation() {
        chapterPreparationID = UUID()
        chapterTask?.cancel()
        chapterTask = nil
        chapterPreparation = nil
    }

    @MainActor private final class ChapterDownloadProgress {
        private(set) var end: Int
        init(_ end: Int) { self.end = end }
        func accept(_ clip: NaturalNarrationClip) { end = max(end, NSMaxRange(clip.range)) }
    }

    private func canRestore(_ checkpoint: ReaderListeningPosition, for passage: Passage, in reader: ReaderSession) -> Bool {
        if checkpoint.layer == "original" {
            return checkpoint.textFingerprint == ReaderBookmarkPresentation.fingerprint(passage.text)
                && (0...passage.text.utf16.count).contains(checkpoint.utf16Offset)
        }
        return bookAudioSource(passage, in: reader).matches(checkpoint)
    }

    private func discoverBookVoice(passage: Passage) {
        guard capabilityTask == nil else { return }
        let id = playbackID
        passageID = passage.id
        sentence = nil
        narration = nil
        preview = passage.text
        phase = .playing
        preparingOnline = true
        updateNowPlaying()
        capabilityTask = Task { [weak self] in
            let options = await self?.onlineVoiceOptions()
            guard let self, !Task.isCancelled, playbackID == id else { return }
            capabilityTask = nil
            if let (identity, voices) = options, let standard = voices.first(where: {
                $0.usesBookAudioEdition == true && $0.provider == NaturalNarrationVoice.volcengineProvider
            }) {
                voice = .online(standard, identity)
            } else {
                voice = .mac
            }
            preparingOnline = false
            speak()
        }
    }

    func availableOnlineVoices() async -> [NaturalNarrationVoice] {
        await onlineVoiceOptions()?.1 ?? []
    }

    private func onlineVoiceOptions() async -> (CloudBookIdentity, [NaturalNarrationVoice])? {
        guard canSelectOnlineVoice, let cloud, let reader else { return nil }
        let account = await cloud.activeAccount()
        guard self.reader === reader, !Task.isCancelled else { return nil }
        onlineVoiceNeedsSignIn = account == nil
        guard let account,
              let identity = reader.book.cloud ?? classicAudio?.identity(ownerID: account.id),
              identity.ownerID == account.id,
              let voices = try? await cloud.naturalNarrationVoices(identity: identity),
              !Task.isCancelled, self.reader === reader, canSelectOnlineVoice else { return nil }
        let supported = voices.filter { Self.supports($0, language: speechLanguage) }
        let standard = supported.first { $0.id == "natural-auto" && $0.usesBookAudioEdition == true }
        let alternatives = supported.filter {
            ["natural-qwen", "natural-minimax", "natural-elevenlabs", "natural-seed"].contains($0.id)
                && !($0.provider == standard?.provider && $0.model == standard?.model)
        }
        return (identity, [standard].compactMap { $0 } + alternatives)
    }

    private static func supports(_ voice: NaturalNarrationVoice, language: String?) -> Bool {
        voice.languages == nil || voice.supports(language: language)
    }

    private func onlinePassage(reader: ReaderSession, cursor: NarrationCursor, identity: CloudBookIdentity,
                               source: DesktopBookAudioPassage) -> AudioPassage? {
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        if reader.book.cloud == identity {
            return AudioPassage(source: source, chapterID: chapter.id, passageID: passage.id)
        }
        guard reader.book.cloud == nil, let classicAudio, classicAudio.localSourceVersion == reader.book.sourceVersion,
              classicAudio.identity(ownerID: identity.ownerID) == identity,
              source.variant == nil, let match = classicAudio.match(passage, in: chapter) else { return nil }
        return AudioPassage(source: DesktopBookAudioPassage(localSource: passage.text, catalogText: match.text),
                             chapterID: match.chapterID, passageID: match.passageID)
    }

    private func playGeneratedAudio(_ voice: GeneratedVoice, reader: ReaderSession, cursor: NarrationCursor,
                                    target: AudioPassage, continuingAt: Int? = nil) {
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        let source = target.source
        adoptSource(source)
        let start = continuingAt ?? source.displayOffset(spokenOffset)
        let id = playbackID
        if start >= source.text.length || source.text.substring(from: start).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            advance(after: cursor, reader: reader)
            return
        }
        passageID = passage.id
        phase = .playing
        usingPreviousDownload = false
        error = nil
        needsSpeechPermission = false
        persistPosition()
        let window = audioWindow(target, start: start, voice: voice, reader: reader, cursor: cursor, id: id)
        bookAudio.start(window, speed: speed) { [weak self, weak reader] event in
            guard let self, let reader, self.reader === reader, playbackID == id else { return }
            defer { updateNowPlaying() }
            switch event {
            case .preparing:
                preparingOnline = true
                waitingForMoreAudio = waitingForMoreAudio || onlineOutputActive
                onlineOutputActive = false
            case .started(let clip):
                let range = clip.range
                preparingOnline = false
                waitingForMoreAudio = false
                onlineOutputActive = true
                retryMacOnOnlineFailure = false
                usingPreviousDownload = clip.isOfflineEditionFallback
                sentence = nil
                narration = nil
                timedClipText = clip.timings.isEmpty ? nil : DesktopNarrationText(clip.text, usesMarkdown: false)
                let displayedStart = max(start, range.location)
                timedStart = displayedStart
                preview = clip.text
                spokenOffset = source.sourceOffset(displayedStart)
                playbackUTF16Offset = spokenOffset
                spokenClip = nil
                let raw = source.source as NSString
                if displayedStart < NSMaxRange(range), NSMaxRange(range) <= source.text.length {
                    preview = source.text.substring(with: NSRange(location: displayedStart, length: NSMaxRange(range) - displayedStart))
                    let last = source.sourceOffset(NSMaxRange(range) - 1)
                    if spokenOffset >= 0, last >= spokenOffset, last < raw.length {
                        let end = NSMaxRange(raw.rangeOfComposedCharacterSequence(at: last))
                        spokenClip = DesktopSpokenClip(source: source.source, variant: source.variant,
                            sourceRange: NSRange(location: spokenOffset, length: end - spokenOffset))
                    }
                }
                persistPosition()
            case .timed(let clip, let timing):
                spokenOffset = source.sourceOffset(timing.range.location)
                playbackUTF16Offset = spokenOffset
                timedStart = min(timedStart ?? timing.range.location, timing.range.location)
                if let sentence = timedClipText?.sentence(at: timing.range.location - clip.range.location) {
                    let lower = max(clip.range.location + sentence.displayRange.location, timedStart ?? 0)
                    let upper = clip.range.location + NSMaxRange(sentence.displayRange)
                    if lower < upper {
                        let sentenceStart = source.sourceOffset(lower)
                        let sentenceEnd = source.sourceOffset(upper)
                        if sentenceEnd > sentenceStart {
                            let highlight = DesktopSpokenClip(source: source.source, variant: source.variant,
                                sourceRange: NSRange(location: sentenceStart, length: sentenceEnd - sentenceStart))
                            if spokenClip != highlight {
                                spokenClip = highlight
                                preview = source.text.substring(with: NSRange(location: lower, length: upper - lower))
                            }
                        }
                    }
                }
                persistPosition(save: false)
            case .finishedClip(let end):
                onlineOutputActive = false
                waitingForMoreAudio = true
                spokenOffset = source.sourceOffset(end)
                persistPosition()
            case .finishedWindow(let end):
                if end < source.text.length {
                    playGeneratedAudio(voice, reader: reader, cursor: cursor, target: target, continuingAt: end)
                } else {
                    advance(after: cursor, reader: reader)
                }
            case .failed(let failure):
                preparingOnline = false
                waitingForMoreAudio = false
                onlineOutputActive = false
                guard window.isCurrent() else {
                    self.cursor = nil
                    stop()
                    error = String(localized: "The source changed while preparing listening audio.")
                    return
                }
                if case .local = voice {
                    phase = .paused
                    error = (failure as? DesktopLocalSpeechError)?.localizedDescription
                        ?? String(localized: "Local narration could not play. Try again or use Mac voice.")
                    checkpoint()
                    return
                }
                if (failure as? CloudRequestError)?.status == 428 {
                    needsSpeechPermission = true
                    switchVoice(to: .mac)
                    return
                }
                let connectionLost = (failure as? URLError).map {
                    [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains($0.code)
                } ?? false
                if retryMacOnOnlineFailure || connectionLost {
                    switchVoice(to: .mac)
                    voiceSwitchNotice = String(localized: "Online voice unavailable")
                    return
                }
                phase = .paused
                error = String(localized: "Online voice is unavailable. Try again or use Mac voice.")
                checkpoint()
            }
        }
    }

    private func audioWindow(_ target: AudioPassage, start: Int, voice: GeneratedVoice,
                             reader: ReaderSession, cursor: NarrationCursor, id: UUID) -> DesktopBookAudio.Window {
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        let source = target.source
        let bookID = reader.book.id, version = reader.book.sourceVersion
        let matchesSource: @MainActor () -> Bool = { [weak self, weak reader] in
            guard let self, let reader, self.reader === reader, playbackID == id,
                  reader.book.id == bookID, reader.book.sourceVersion == version,
                  reader.book.chapters.indices.contains(cursor.chapter) else { return false }
            if case .online(_, let identity, _) = voice {
                let usesClassic = reader.book.cloud == nil && classicAudio?.localSourceVersion == version
                    && classicAudio?.identity(ownerID: identity.ownerID) == identity
                guard reader.book.cloud == identity || usesClassic,
                      reader.packageVerificationError == nil, !reader.packageVerificationPending else { return false }
            }
            let current = reader.book.chapters[cursor.chapter]
            guard current.id == chapter.id, current.passages.indices.contains(cursor.passage) else { return false }
            let currentPassage = current.passages[cursor.passage]
            guard currentPassage.id == passage.id, currentPassage.text.utf8.elementsEqual(passage.text.utf8) else { return false }
            if let variant = source.variant, let language = source.targetLanguage {
                guard reader.translationSettings.targetLanguage == language,
                      let translation = DesktopBookAudioPassage.translation(reader.translations[passage.id], of: currentPassage,
                                                                             variant: variant, targetLanguage: language) else { return false }
                return translation.utf8.elementsEqual(source.source.utf8)
            }
            return true
        }
        func key(_ range: NSRange) -> DesktopBookAudio.Window.Key {
            .init(playbackID: id, chapterID: chapter.id, passageID: passage.id, layer: source.layer,
                  sourceFingerprint: source.fingerprint, range: range)
        }
        let next: @MainActor (Int) async -> DesktopBookAudio.Window? = { [weak self, weak reader] end in
            guard let self, let reader, matchesSource() else { return nil }
            return await nextAudioWindow(after: end, target: target, voice: voice, reader: reader, cursor: cursor, id: id)
        }
        switch voice {
        case .online(let cloud, let identity, let voice):
            let selection = source.selection(identity: identity, chapterID: target.chapterID, passageID: target.passageID,
                                             start: start, voice: voice)
            return DesktopBookAudio.Window(key: key(selection.sourceRange), isCurrent: matchesSource, next: next) { receive in
                try await cloud.streamNaturalNarration(selection, voiceID: voice.id, requestID: UUID(), layer: source.layer) { clip in
                    guard clip.isOfflineEditionFallback || (clip.provider == voice.provider && clip.model == voice.model) else {
                        throw LibraryError.invalid(String(localized: "The online narration voice changed. Try again."))
                    }
                    let offset = selection.editionSourceText == nil ? selection.sourceRange.location : 0
                    let range = NSRange(location: offset + clip.range.location, length: clip.range.length)
                    try await receive(.init(bytes: clip.bytes, range: range, text: clip.text, durationSeconds: clip.durationSeconds,
                                            timings: clip.timings, isOfflineEditionFallback: clip.isOfflineEditionFallback))
                }
            }
        case .local(let model):
            let range = source.localAudioRange(start: start)
            let text = source.text.substring(with: range)
            let language = source.targetLanguage?.rawValue ?? reader.detectedSourceLanguage?.rawValue
                ?? NLLanguageRecognizer.dominantLanguage(for: passage.text)?.rawValue
            return DesktopBookAudio.Window(key: key(range), isCurrent: matchesSource, next: next) { [localNarrator] receive in
                let audio = try await localNarrator.audio(for: text, voice: model, language: language)
                try receive(.init(bytes: audio, range: range, text: text))
            }
        }
    }

    private func nextAudioWindow(after end: Int, target: AudioPassage, voice: GeneratedVoice,
                                 reader: ReaderSession, cursor: NarrationCursor, id: UUID) async -> DesktopBookAudio.Window? {
        guard playbackID == id, self.reader === reader, phase == .playing else { return nil }
        let source = target.source
        if end < source.text.length, !source.text.substring(from: end).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return audioWindow(target, start: end, voice: voice, reader: reader, cursor: cursor, id: id)
        }
        let chapters = reader.book.chapters, nextChapter = cursor.chapter + 1
        if cursor.passage + 1 == chapters[cursor.chapter].passages.count,
           chapters.indices.contains(nextChapter), chapters[nextChapter].passages.isEmpty {
            guard await reader.loadChapterForListening(nextChapter), !Task.isCancelled,
                  playbackID == id, self.reader === reader, phase == .playing else { return nil }
        }
        guard let next = cursor.moving(1, in: reader.book.chapters)?.readable(in: reader.book.chapters) else { return nil }
        let passage = reader.book.chapters[next.chapter].passages[next.passage]
        let nextSource = bookAudioSource(passage, in: reader)
        // A not-yet-visible translation may be loaded as the reader enters this chapter.
        guard preferredTranslation == nil || forceOriginal || nextSource.variant != nil else { return nil }
        let nextTarget: AudioPassage
        switch voice {
        case .online(_, let identity, _):
            guard let match = onlinePassage(reader: reader, cursor: next, identity: identity, source: nextSource) else { return nil }
            nextTarget = match
        case .local:
            nextTarget = AudioPassage(source: nextSource, chapterID: chapters[next.chapter].id, passageID: passage.id)
        }
        return audioWindow(nextTarget, start: 0, voice: voice, reader: reader, cursor: next, id: id)
    }

    private func persistPosition(save: Bool = true) {
        guard let reader, let cursor else { return }
        let chapter = reader.book.chapters[cursor.chapter]
        let passage = chapter.passages[cursor.passage]
        let text = activeSource?.source ?? passage.text
        let offset = min(max(0, spokenOffset), text.utf16.count)
        let context = ReadingLocator.context(for: text, utf16Offset: offset)
        let layer = activeSource?.layer ?? "original"
        let target = layer == "original" ? nil : activeSource?.targetLanguage?.rawValue
        reader.state.listeningPosition = ReaderListeningPosition(
            sourceVersion: reader.book.sourceVersion, chapterID: chapter.id, passageID: passage.id,
            layer: layer, utf16Offset: offset,
            textFingerprint: activeSource?.fingerprint ?? ReaderBookmarkPresentation.fingerprint(passage.text),
            viewport: reader.currentAnchor,
            targetLanguage: target, contextBefore: context.before, contextAfter: context.after, observedAt: Date())
        if save { reader.save() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.phase == .playing, self.current === utterance,
                  let reader, let selfCursor = self.cursor else { return }
            self.current = nil
            self.spokenOffset = self.activeSource?.source.utf16.count ?? self.spokenOffset
            self.updateNowPlaying()
            self.advance(after: selfCursor, reader: reader)
        }
    }

    private func advance(after cursor: NarrationCursor, reader: ReaderSession) {
        guard self.reader === reader, self.cursor == cursor, phase == .playing, passageAdvance == nil else { return }
        let id = playbackID
        passageAdvance = Task { [weak self, weak reader] in
            guard let self, let reader, playbackID == id, !Task.isCancelled else { return }
            guard phase == .playing else { passageAdvance = nil; return }
            let nextIndex = cursor.chapter + 1
            var loaded = true
            if reader.book.hasOnlySomeChapters, cursor.passage + 1 == reader.book.chapters[cursor.chapter].passages.count,
               reader.book.chapters.indices.contains(nextIndex), reader.book.chapters[nextIndex].passages.isEmpty {
                preparingOnline = onlineVoice != nil
                loaded = await reader.loadChapterForListening(nextIndex)
            }
            guard self.reader === reader, self.cursor == cursor, playbackID == id, !Task.isCancelled else { return }
            passageAdvance = nil
            guard phase == .playing, current == nil else { return }
            if !loaded {
                stop()
                error = String(localized: "Connect to continue listening to the next chapter.")
                return
            }
            clearPassagePosition()
            self.cursor = cursor.moving(1, in: reader.book.chapters)
            seek()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.current === utterance else { return }
            guard self.phase == .playing, let narration = self.narration else { return }
            let offset = self.baseOffset + characterRange.location
            self.spokenOffset = narration.sourceOffset(offset)
            self.playbackUTF16Offset = self.spokenOffset
            self.showMacSentence(at: offset, in: narration)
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

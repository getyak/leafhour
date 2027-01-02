import AVFoundation
import NaturalLanguage
import Observation
import UIKit
import LeafhourCore

@MainActor
protocol ReaderSpeechSynthesizing: AnyObject {
    var delegate: (any AVSpeechSynthesizerDelegate)? { get set }
    var playbackRate: Float { get set }
    var isOutputPlaying: Bool { get }
    var onOutputStateChange: (@MainActor (Bool) -> Void)? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool
    func continueSpeaking() -> Bool
}

extension ReaderSpeechSynthesizing {
    var isOutputPlaying: Bool { false }
    var onOutputStateChange: (@MainActor (Bool) -> Void)? { get { nil } set {} }
}

@MainActor
protocol ReaderSpeechAudioSession: AnyObject {
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions) throws
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws
}
extension AVAudioSession: ReaderSpeechAudioSession { }

/// One passage is queued at a time. Actual synthesis callbacks own the cursor;
/// local sentence ranges provide display semantics, never an invented timer.
@MainActor @Observable
final class ReaderSpeech: NSObject, AVSpeechSynthesizerDelegate {
    @ObservationIgnored var onPlaybackStarted: (() -> Void)?
    @ObservationIgnored var onListeningEnded: (() -> Bool)?
    @ObservationIgnored var flushListeningEnd: (() async -> Void)?
    private(set) var playing = false
    private(set) var paused = false
    private(set) var isOutputPlaying = false
    private(set) var bookCoverImage: UIImage?
    private(set) var lockScreenArtwork: UIImage?
    private(set) var passageID: String?
    private(set) var text = ""
    private(set) var activeSentence = ""
    private(set) var spokenWordRange: NSRange?
    private(set) var highlight: ReaderSpeechHighlight? {
        didSet { if highlight == nil { canonicalHighlight = nil } }
    }
    private var canonicalHighlight: ReaderSpeechHighlight?
    var inlineHighlight: ReaderSpeechHighlight? { canonicalHighlight ?? highlight }
    private(set) var playbackCommandRevision: UInt = 0
    private var quickResumeOwnership: (revision: UInt, generation: UInt, audioIntent: UInt)?
    private(set) var position = 0
    private(set) var count = 0
    var prefersIndependentListeningResume = false
    var following = true
    private(set) var boosting = false
    var speed = 1.0 {
        didSet {
            let valid = speed.isFinite ? min(5, max(0.5, speed)) : 1
            if speed != valid { speed = valid }
            outputSynthesizer.playbackRate = Float(valid)
            refreshNowPlaying()
        }
    }
    var voiceID = ""
    private(set) var naturalVoices: [NaturalNarrationVoice] = []
    private(set) var naturalVoiceNotice: String?
    private(set) var activeNaturalProvider: String?
    private var voiceChoiceMade = false
    private(set) var requiresSpeechConsent = false
    private(set) var bookAudioAutoPrepareFirstChapter = false
    private(set) var bookAudioPreferenceAvailable = false
    private(set) var bookAudioPreferenceSaving = false
    private(set) var bookAudioPreferenceNotice: String?
    @ObservationIgnored private var cloudNarrationClient: CloudLibraryClient?
    @ObservationIgnored private let naturalPlayer = ReaderNaturalSpeechPlayer()
    @ObservationIgnored private var cloudPlaybackActive = false
    private var usingSystemFallback = false
    @ObservationIgnored private var pendingGeminiFallback: (position: Int, offset: Int)?
    @ObservationIgnored private var allowsAutomaticSystemVoiceFallback = false
    @ObservationIgnored private var naturalIdentity: CloudBookIdentity?
    @ObservationIgnored private var naturalConfiguration = UUID()
    @ObservationIgnored private var utteranceEnd = 0
    private var outputSynthesizer: any ReaderSpeechSynthesizing { cloudPlaybackActive ? naturalPlayer : synthesizer }
    var usesBookAudioEdition: Bool { voiceID == "natural-auto" && naturalVoices.first(where: { $0.id == voiceID })?.usesBookAudioEdition == true }
    var voiceLabel: String {
        if usingSystemFallback { return L("系统声音") }
        if voiceID == "natural-auto", let activeNaturalProvider {
            return naturalVoices.first(where: { $0.provider == activeNaturalProvider })?.displayLabel ?? activeNaturalProvider
        }
        if let voice = naturalVoices.first(where: { $0.id == voiceID }) { return voice.displayLabel }
        return voiceID.isEmpty ? L("系统声音") : (AVSpeechSynthesisVoice(identifier: voiceID)?.name ?? L("系统声音"))
    }
    func chooseVoice(_ id: String) {
        voiceChoiceMade = true
        guard voiceID != id || usingSystemFallback else { return }
        playbackCommandRevision &+= 1
        requiresSpeechConsent = false
        if paused { message = nil }
        usingSystemFallback = false; pendingGeminiFallback = nil
        voiceID = id; restartVoice()
    }

    func continueWithSystemVoice() {
        guard let session, paused, content != nil else { return }
        chooseVoice("")
        toggle(session)
    }

    func speechConsentAccount(for session: ReaderSession) -> (cloud: CloudLibraryClient, ownerID: String)? {
        guard requiresSpeechConsent, paused, self.session === session,
              let identity = naturalIdentity, session.book.cloud == identity, let cloudNarrationClient else { return nil }
        return (cloudNarrationClient, identity.ownerID)
    }

    func resumeAfterSpeechConsent(_ session: ReaderSession, revision: UInt) {
        guard playbackCommandRevision == revision, speechConsentAccount(for: session) != nil else { return }
        toggle(session)
    }

    func prepareNaturalVoices(_ session: ReaderSession, cloud: CloudLibraryClient?) async {
        let marker = UUID(); naturalConfiguration = marker
        bookAudioPreferenceAvailable = false; bookAudioPreferenceSaving = false
        if naturalIdentity != session.book.cloud {
            naturalPlayer.cancelPreparedNext()
            if cloudPlaybackActive, playing || paused { stop() }
        }
        guard let identity = session.book.cloud, let cloud, await cloud.activeAccount()?.id == identity.ownerID else {
            naturalVoices = []; naturalIdentity = nil; cloudNarrationClient = nil
            bookAudioAutoPrepareFirstChapter = false
            naturalVoiceNotice = L("本机书籍可使用离线系统声音。")
            if NaturalNarrationVoice.isNatural(voiceID) { voiceID = ""; restartVoice() }
            return
        }
        cloudNarrationClient = cloud
        do {
            let voices = try await cloud.naturalNarrationVoices(identity: identity)
            guard !Task.isCancelled, naturalConfiguration == marker, session.book.cloud == identity,
                  await cloud.activeAccount()?.id == identity.ownerID else { return }
            naturalIdentity = identity; naturalPlayer.client = cloud; naturalVoices = voices
            naturalVoiceNotice = voices.isEmpty ? L("自然朗读暂不可用，系统声音可继续使用。") : nil
            if !voiceChoiceMade, !playing, !paused {
                voiceID = Self.defaultVoiceID(language: narrationLanguage(for: session), voices: availableNaturalVoices(for: session))
            }
            if let enabled = try? await cloud.bookAudioPreferences(ownerID: identity.ownerID), naturalConfiguration == marker {
                bookAudioAutoPrepareFirstChapter = enabled; bookAudioPreferenceAvailable = true; bookAudioPreferenceNotice = nil
            }
        } catch {
            guard naturalConfiguration == marker else { return }
            naturalVoices = []; naturalVoiceNotice = L("联网后可选择自然朗读；系统声音可离线使用。")
        }
    }
    func setBookAudioAutoPrepareFirstChapter(_ enabled: Bool) {
        guard bookAudioPreferenceAvailable, !bookAudioPreferenceSaving, let cloud = cloudNarrationClient, let identity = naturalIdentity else { return }
        let marker = naturalConfiguration, previous = bookAudioAutoPrepareFirstChapter
        bookAudioAutoPrepareFirstChapter = enabled; bookAudioPreferenceSaving = true; bookAudioPreferenceNotice = nil
        Task { [weak self] in
            do {
                let saved = try await cloud.setBookAudioPreferences(autoPrepareFirstChapter: enabled, ownerID: identity.ownerID)
                guard let self, self.naturalConfiguration == marker, self.naturalIdentity == identity else { return }
                self.bookAudioAutoPrepareFirstChapter = saved; self.bookAudioPreferenceSaving = false
            } catch {
                guard let self, self.naturalConfiguration == marker, self.naturalIdentity == identity else { return }
                self.bookAudioAutoPrepareFirstChapter = previous; self.bookAudioPreferenceSaving = false
                self.bookAudioPreferenceNotice = L("首章声音的准备设置未保存，请联网后重试。")
            }
        }
    }
    var message: String?
    /// Render only recognized service errors; keep the original receipt observable.
    var displayMessage: String? { message.map { NarrationErrorPresentation.text($0) } }
    @ObservationIgnored private let synthesizer: any ReaderSpeechSynthesizing
    @ObservationIgnored private let audioSession: any ReaderSpeechAudioSession
    @ObservationIgnored private let audioOwnershipID = UUID()
    @ObservationIgnored private var wasSuperseded = false
    @ObservationIgnored private weak var session: ReaderSession?
    @ObservationIgnored private var passages: [(chapter: Int, passage: Int)] = []
    @ObservationIgnored private var chapterRanges: [Int: Range<Int>] = [:]
    @ObservationIgnored private var chapterStarts: [Int: Int] = [:]
    @ObservationIgnored private var unavailableChapters: Set<Int> = []
    @ObservationIgnored private var content: ReaderSpeechContent?
    @ObservationIgnored private var visible: ReaderSpeechLocation?
    private var manuallyMoved = false
    @ObservationIgnored var readerIsInteracting = false
    @ObservationIgnored private var variant: ReaderTranslationVariant?
    @ObservationIgnored private var markdown: (chapter: Int, layout: MarkdownChapterLayout)?
    @ObservationIgnored private var probeMarkdown: [Int: MarkdownChapterLayout] = [:]
    @ObservationIgnored private var utterance: AVSpeechUtterance?
    @ObservationIgnored private var utteranceStart = 0
    @ObservationIgnored private var spokenOffset = 0
    @ObservationIgnored private var voiceChangePending = false
    @ObservationIgnored private var lastCheckpoint = Date.distantPast
    @ObservationIgnored private var interruption: NSObjectProtocol?
    @ObservationIgnored private var speedBeforeBoost: Double?
    @ObservationIgnored private var routeChange: NSObjectProtocol?
    @ObservationIgnored private var microphoneStart: NSObjectProtocol?
    @ObservationIgnored private var clockChange: NSObjectProtocol?
    @ObservationIgnored private let nowPlayingCenter: ReaderNowPlayingCenter?
    @ObservationIgnored private var nowPlaying: ReaderNowPlayingController?
    @ObservationIgnored private let coverLoader: any ReaderListeningCoverLoading
    @ObservationIgnored private weak var presentationSession: ReaderSession?
    @ObservationIgnored private var artworkOwnerID: String?
    @ObservationIgnored private var artworkGeneration = UUID()
    @ObservationIgnored private var artworkTask: Task<UIImage?, Never>?
    @ObservationIgnored private var artworkTraits = UITraitCollection(userInterfaceStyle: .light)

    override convenience init() {
        self.init(synthesizer: ReaderSpeechAudioPlayer(), audioSession: AVAudioSession.sharedInstance(), nowPlayingCenter: .shared)
    }
    init(synthesizer: any ReaderSpeechSynthesizing, audioSession: any ReaderSpeechAudioSession,
         nowPlayingCenter: ReaderNowPlayingCenter? = nil, coverLoader: (any ReaderListeningCoverLoading)? = nil) {
        self.synthesizer = synthesizer; self.audioSession = audioSession; self.nowPlayingCenter = nowPlayingCenter
        self.coverLoader = coverLoader ?? ReaderListeningCoverLoader()
        super.init(); synthesizer.delegate = self
        synthesizer.onOutputStateChange = { [weak self] value in self?.outputChanged(value) }
        naturalPlayer.delegate = self
        naturalPlayer.onOutputStateChange = { [weak self] value in self?.outputChanged(value) }
        naturalPlayer.onProviderChange = { [weak self] provider, _ in self?.activeNaturalProvider = provider }
        naturalPlayer.nextEditionSelection = { [weak self] selection, end, layer in
            self?.naturalEditionSuccessor(after: selection, end: end, layer: layer)
        }
        naturalPlayer.onWindowPrepared = { [weak self] selection, end in
            guard let self, self.usesBookAudioEdition, self.playing, !self.paused,
                  self.content?.chapterID == selection.chapterID, self.content?.passageID == selection.passageID,
                  self.text == selection.expectedText else { return }
            self.utteranceEnd = end
            self.prepareNaturalNext()
        }
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == nil || type == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor [weak self] in self?.pause() }
        }
        routeChange = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            guard notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor [weak self] in self?.pause() }
        }
        microphoneStart = NotificationCenter.default.addObserver(forName: .leafhourChatMicrophoneWillStart, object: nil, queue: .main) { [weak self] _ in
            // The recorder posts before claiming AVAudioSession. Complete this
            // handoff now, so a deferred pause cannot deactivate its capture.
            MainActor.assumeIsolated { self?.microphoneWillStart() }
        }
        clockChange = NotificationCenter.default.addObserver(forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Reproject the system timer from monotonic output time, without a
            // polling timer or counting a wall-clock adjustment as listening.
            MainActor.assumeIsolated { self?.refreshNowPlaying() }
        }
    }
    deinit {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if let routeChange { NotificationCenter.default.removeObserver(routeChange) }
        if let microphoneStart { NotificationCenter.default.removeObserver(microphoneStart) }
        if let clockChange { NotificationCenter.default.removeObserver(clockChange) }
        artworkTask?.cancel()
        let audio = audioSession, owner = audioOwnershipID
        Task { @MainActor in
            if ReaderSpeechAudioOwnership.release(audio, owner: owner) {
                try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }
    var voices: [AVSpeechSynthesisVoice] { AVSpeechSynthesisVoice.speechVoices().sorted { ($0.language, $0.name) < ($1.language, $1.name) } }
    func systemVoices(for session: ReaderSession) -> [AVSpeechSynthesisVoice] {
        let language = narrationLanguage(for: session)
        return voices.filter { Self.voiceLanguage($0.language, matches: language) }
    }
    func availableNaturalVoices(for session: ReaderSession) -> [NaturalNarrationVoice] {
        let language = narrationLanguage(for: session)
        return naturalVoices.filter { $0.supports(language: language) }
    }
    static func visibleNaturalVoices(_ voices: [NaturalNarrationVoice]) -> [NaturalNarrationVoice] {
        guard voices.contains(where: { $0.id == "natural-auto" && $0.provider == NaturalNarrationVoice.volcengineProvider
            && $0.usesBookAudioEdition == true }) else { return voices }
        return voices.filter { $0.id != "natural-seed" || $0.provider != NaturalNarrationVoice.volcengineProvider }
    }
    func reconcileVoiceChoice(for session: ReaderSession) {
        let available = availableNaturalVoices(for: session)
        let valid = voiceID.isEmpty || available.contains(where: { $0.id == voiceID })
            || systemVoices(for: session).contains(where: { $0.identifier == voiceID })
        guard !valid else { return }
        // Changing an incompatible choice in settings must not start a new
        // cloud request. Playback remains paused until the person resumes it.
        if playing { pause() }
        voiceChoiceMade = false
        voiceID = Self.defaultVoiceID(language: narrationLanguage(for: session), voices: available)
        restartVoice()
    }
    static func voiceLanguage(_ voice: String, matches language: String?) -> Bool {
        guard let language, !language.isEmpty else { return false }
        return voice.lowercased().split(separator: "-").first == language.lowercased().split(separator: "-").first
    }
    private func matchingSystemVoice(for language: String?) -> AVSpeechSynthesisVoice? {
        guard let language else { return nil }
        if let voice = AVSpeechSynthesisVoice(language: language),
           Self.voiceLanguage(voice.language, matches: language) { return voice }
        return voices.first { Self.voiceLanguage($0.language, matches: language) }
    }
    static func defaultVoiceID(language: String?, voices: [NaturalNarrationVoice]) -> String {
        if let seed = voices.first(where: { $0.id == "natural-auto" && $0.provider == NaturalNarrationVoice.volcengineProvider }) { return seed.id }
        if let seed = voices.first(where: { $0.id == "natural-seed" && $0.provider == NaturalNarrationVoice.volcengineProvider }) { return seed.id }
        if voiceLanguage("zh", matches: language), voices.contains(where: { $0.id == "natural-minimax" }) { return "natural-minimax" }
        return voices.contains(where: { $0.id == "natural-auto" }) ? "natural-auto" : ""
    }
    private func selectDefaultVoice(for session: ReaderSession, content: ReaderSpeechContent) {
        guard !voiceChoiceMade else { return }
        let language = narrationLanguage(for: session, current: content)
        let configured = session.book.cloud != nil && naturalIdentity == session.book.cloud ? naturalVoices : []
        voiceID = Self.defaultVoiceID(language: language, voices: configured.filter { $0.supports(language: language) })
    }
    private static func detectedLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer(); recognizer.processString(String(text.prefix(4000)))
        return recognizer.dominantLanguage?.rawValue
    }
    func narrationLanguage(for session: ReaderSession) -> String? {
        let current = self.session === session && (playing || paused) ? content : nil
        return narrationLanguage(for: session, current: current ?? independentResumeContent(for: session))
    }
    private func independentResumeContent(for session: ReaderSession) -> ReaderSpeechContent? {
        guard prefersIndependentListeningResume, let saved = session.state.listeningPosition,
              saved.sourceVersion == session.book.sourceVersion,
              saved.layer == "original" || ReaderTranslationVariant(rawValue: saved.layer) != nil,
              let chapter = session.book.chapters.first(where: { $0.id == saved.chapterID }),
              let passage = chapter.passages.first(where: { $0.id == saved.passageID }) else { return nil }
        let value = ReaderSpeechContent(chapterID: chapter.id, passage: passage,
            variant: ReaderTranslationVariant(rawValue: saved.layer), translation: session.translations[passage.id])
        guard value.layer == saved.layer, value.fingerprint == saved.textFingerprint,
              (0...value.source.utf16.count).contains(saved.utf16Offset) else { return nil }
        return value
    }
    private func narrationLanguage(for session: ReaderSession, current: ReaderSpeechContent?) -> String? {
        let chapter = current.flatMap { value in session.book.chapters.first { $0.id == value.chapterID } } ?? session.chapter
        let passageID = current?.passageID
            ?? visible.flatMap { $0.chapterID == chapter.id ? $0.passageID : nil } ?? session.currentAnchor?.passageID
        let start = chapter.passages.firstIndex { $0.id == passageID } ?? 0
        let variant: ReaderTranslationVariant?
        if let current { variant = ReaderTranslationVariant(rawValue: current.layer) }
        else {
            variant = session.state.preferences.viewMode == .translation
                || (session.state.preferences.viewMode == .parallel && visible?.layer == session.state.preferences.translationVariant.rawValue)
                ? session.state.preferences.translationVariant : nil
        }
        // Chapter numbers and short headings have no reliable detected language.
        // Use nearby local text in the actual spoken layer, never the UI locale.
        let sample = chapter.passages.dropFirst(max(0, start - 2)).prefix(6).compactMap { passage -> String? in
            guard !passage.heading else { return nil }
            let value = ReaderSpeechContent(chapterID: chapter.id, passage: passage, variant: variant, translation: session.translations[passage.id])
            guard value.layer == (current?.layer ?? variant?.rawValue ?? "original") else { return nil }
            return value.text
        }.joined(separator: "\n")
        let configured = variant == nil ? session.translationSettings.sourceLanguage?.rawValue : session.translationSettings.targetLanguage.rawValue
        if sample.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 4,
           let detected = Self.detectedLanguage(sample) { return detected }
        return configured ?? current.flatMap { Self.detectedLanguage($0.text) }
            ?? AVSpeechSynthesisVoice(identifier: voiceID)?.language ?? AVSpeechSynthesisVoice.currentLanguageCode()
    }
    var canPrevious: Bool { position > 0 }
    var canNext: Bool { position + 1 < count }
    var canPreviousChapter: Bool { chapterTarget(-1) != nil }
    var canNextChapter: Bool { chapterTarget(1) != nil }
    var chapterID: String? { content?.chapterID }
    var layerTitle: String { content?.layer == "literal" ? L("直译") : content?.layer == "interpretive" ? L("意译") : L("原文") }
    var displayOffset: Int { spokenWordRange?.location ?? spokenOffset }
    var layer: String { content?.layer ?? "original" }
    var requestedLayer: String { variant?.rawValue ?? "original" }
    var allowsPositionResume: Bool { !manuallyMoved }
    var savedSpeed: Double { speedBeforeBoost ?? speed }
    func beginSpeedBoost() {
        guard playing, speedBeforeBoost == nil else { return }
        speedBeforeBoost = speed; boosting = true; speed = min(5, max(2, speed + 0.5))
    }
    func increaseSpeedBoost() { if speedBeforeBoost != nil { speed = min(5, speed + 0.25) } }
    func endSpeedBoost() {
        guard let previous = speedBeforeBoost else { return }
        speedBeforeBoost = nil; boosting = false; speed = previous
    }
    /// Validate a transcript's immutable source before interrupting live audio.
    @discardableResult func seek(_ session: ReaderSession, to location: ReaderSpeechLocation) -> Bool {
        guard session.packageVerificationError == nil else { return false }
        session.protectOpeningPosition()
        playbackCommandRevision &+= 1
        guard let chapterIndex = session.book.chapters.firstIndex(where: { $0.id == location.chapterID }),
              let passageIndex = session.book.chapters[chapterIndex].passages.firstIndex(where: { $0.id == location.passageID }),
              location.layer == "original" || ReaderTranslationVariant(rawValue: location.layer) != nil else { return false }
        let passage = session.book.chapters[chapterIndex].passages[passageIndex]
        guard passage.resourcePath == nil else { return false }
        var requestedVariant = ReaderTranslationVariant(rawValue: location.layer)
        if location.layer == "original" {
            let activeVariant = self.session === session && (playing || paused) ? variant : nil
            let preferred = activeVariant ?? (session.state.preferences.viewMode == .translation ? session.state.preferences.translationVariant : nil)
            if let preferred {
                let fallback = ReaderSpeechContent(chapterID: location.chapterID, passage: passage, variant: preferred, translation: session.translations[passage.id])
                // A heading or missing translation can display original text
                // while the narration still requests the configured variant.
                // A real translated counterpart keeps an explicit original seek.
                if fallback.layer == "original", fallback.source == location.snapshot { requestedVariant = preferred }
            }
        }
        let candidate = ReaderSpeechContent(chapterID: location.chapterID, passage: passage, variant: requestedVariant, translation: session.translations[passage.id])
        guard candidate.layer == location.layer, candidate.source == location.snapshot,
              location.utf16Offset >= 0, location.utf16Offset < candidate.source.utf16.count,
              SourceTextOffsets(candidate.source).utf16Offset(forScalarOffset: SourceTextOffsets(candidate.source).scalarOffset(forUTF16Offset: location.utf16Offset)) == location.utf16Offset else { return false }
        stop(); self.session = session; bindPresentation(session); variant = requestedVariant; markdown = nil
        passages = session.book.chapters.enumerated().flatMap { chapter, value in
            value.passages.enumerated().compactMap { index, item in
                item.resourcePath == nil && !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (chapter, index) : nil
            }
        }
        indexChapters()
        guard let index = passages.firstIndex(where: { $0.chapter == chapterIndex && $0.passage == passageIndex }) else { return false }
        count = passages.count; position = index; following = true; manuallyMoved = false
        speakCurrent(sourceOffset: location.utf16Offset)
        return playing
    }
    func hasResumePosition(_ session: ReaderSession) -> Bool {
        guard !manuallyMoved, let saved = session.state.listeningPosition,
              saved.sourceVersion == session.book.sourceVersion, saved.viewport == session.currentAnchor,
              saved.layer == "original" || (session.state.preferences.viewMode != .source && saved.layer == session.state.preferences.translationVariant.rawValue),
              let chapter = session.book.chapters.first(where: { $0.id == saved.chapterID }),
              let passage = chapter.passages.first(where: { $0.id == saved.passageID }) else { return false }
        let chosen: ReaderTranslationVariant? = session.state.preferences.viewMode == .source ? nil
            : session.state.preferences.viewMode == .parallel && saved.layer == "original" ? nil : session.state.preferences.translationVariant
        let current = ReaderSpeechContent(chapterID: chapter.id, passage: passage, variant: chosen, translation: session.translations[passage.id])
        return current.layer == saved.layer && current.fingerprint == saved.textFingerprint && (0...current.source.utf16.count).contains(saved.utf16Offset)
    }
    func updateVisible(_ location: ReaderSpeechLocation) { visible = location }
    func startFromVisibleSentence(_ session: ReaderSession) {
        start(session, useSavedPosition: false, preferVisibleLayer: true)
    }

    func currentSentenceQuote(in session: ReaderSession) -> ReaderSpokenSentenceQuote? {
        guard self.session === session, session.packageVerificationError == nil, !session.packageVerificationPending,
              highlight != nil, let content,
              let passage = session.book.chapters.first(where: { $0.id == content.chapterID })?.passages.first(where: { $0.id == content.passageID }) else { return nil }
        return content.sentenceQuote(at: spokenOffset, passage: passage, translation: session.translations[passage.id],
                                     targetLanguage: session.translationSettings.targetLanguage)
    }
    func userNavigated() {
        // Browsing changes the viewport, not the source selected for playback.
        playbackCommandRevision &+= 1; manuallyMoved = true
        if playing || paused { following = false }
    }

    func resumeListening(_ session: ReaderSession) {
        manuallyMoved = false
        start(session, independentPosition: true)
    }
    func start(_ session: ReaderSession, useSavedPosition: Bool = true, independentPosition: Bool = false, preferVisibleLayer: Bool = false) {
        guard session.packageVerificationError == nil else { stop(); return }
        session.protectOpeningPosition()
        playbackCommandRevision &+= 1
        stop(); self.session = session; bindPresentation(session); message = nil; following = true; markdown = nil
        let anchor = session.currentAnchor
        let saved = useSavedPosition && !manuallyMoved ? session.state.listeningPosition : nil
        let location = visible.flatMap { $0.chapterID == session.chapter.id && (anchor == nil || $0.passageID == anchor?.passageID) ? $0 : nil }
        switch session.state.preferences.viewMode {
        case .source: variant = nil
        case .translation: variant = session.state.preferences.translationVariant
        case .parallel: variant = location?.layer == session.state.preferences.translationVariant.rawValue ? session.state.preferences.translationVariant : nil
        }
        if preferVisibleLayer, location?.layer == "original" { variant = nil }
        if independentPosition, let saved { variant = ReaderTranslationVariant(rawValue: saved.layer) }
        passages = session.book.chapters.enumerated().flatMap { chapter, value in
            value.passages.enumerated().compactMap { passage, item in
                item.resourcePath == nil && !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (chapter, passage) : nil
            }
        }
        indexChapters()
        count = passages.count
        guard count > 0 else { message = L("这一页还没有可朗读的文字。扫描 PDF 可以继续看原页。"); return }
        let currentPassageIndex = session.chapter.passages.firstIndex { $0.id == (location?.passageID ?? anchor?.passageID) } ?? 0
        let initialPosition = passages.firstIndex { ref in
            let chapter = session.book.chapters[ref.chapter]
            return chapter.id == session.chapter.id && chapter.passages[ref.passage].id == (location?.passageID ?? anchor?.passageID)
        } ?? passages.firstIndex { $0.chapter > session.chapterIndex || ($0.chapter == session.chapterIndex && $0.passage >= currentPassageIndex) }
        guard let initialPosition else {
            count = 0; passages = []; content = nil; text = ""; activeSentence = ""
            message = L("当前位置之后没有可朗读的文字。原页仍可继续阅读。"); return
        }
        position = initialPosition
        let readingPosition = position
        if let saved, saved.sourceVersion == session.book.sourceVersion, (independentPosition || saved.viewport == anchor),
           saved.layer == "original" || (independentPosition && ReaderTranslationVariant(rawValue: saved.layer) != nil) || saved.layer == session.state.preferences.translationVariant.rawValue,
           let resumeIndex = passages.firstIndex(where: { ref in
               let chapter = session.book.chapters[ref.chapter]
               return chapter.id == saved.chapterID && chapter.passages[ref.passage].id == saved.passageID
           }) {
            let previousVariant = variant
            if independentPosition || session.state.preferences.viewMode == .parallel { variant = ReaderTranslationVariant(rawValue: saved.layer) }
            position = resumeIndex; content = makeContent()
            if let content, content.layer == saved.layer, content.fingerprint == saved.textFingerprint,
               (0...content.source.utf16.count).contains(saved.utf16Offset) {
                manuallyMoved = false; selectDefaultVoice(for: session, content: content); speakCurrent(sourceOffset: saved.utf16Offset); return
            }
            variant = previousVariant; position = readingPosition
        }
        if independentPosition, saved != nil {
            message = L("上次听书的文字已更新，请在听书页选择新的开始位置。")
            return
        }
        content = makeContent()
        guard let content else { return }
        let offset = location.flatMap { $0.snapshot == content.source && $0.layer == content.layer ? $0.utf16Offset : nil }
            ?? (content.layer == "original" ? SourceTextOffsets(content.source).utf16Offset(forScalarOffset: anchor?.characterOffset ?? 0) : 0)
        manuallyMoved = false
        selectDefaultVoice(for: session, content: content)
        speakCurrent(sourceOffset: offset)
    }
    func toggle(_ session: ReaderSession) {
        guard session.packageVerificationError == nil else { stop(); return }
        playbackCommandRevision &+= 1
        if playing { pause(); return }
        guard paused, self.session === session else { start(session, independentPosition: prefersIndependentListeningResume); return }
        if let pending = pendingGeminiFallback, pending.position == position, let content,
           matchingSystemVoice(for: narrationLanguage(for: session, current: content)) != nil {
            resumeGeminiWithSystemVoice(at: pending.offset, content: content)
            return
        }
        if voiceChangePending { speakCurrent(sourceOffset: content?.sourceOffset(at: spokenOffset) ?? 0); return }
        do {
            claimAudioSession()
            try audioSession.setActive(true, options: [])
            // Cloud resume can ask for the next source window synchronously.
            playing = true; paused = false
            if outputSynthesizer.continueSpeaking() { message = nil; isOutputPlaying = outputSynthesizer.isOutputPlaying; refreshNowPlaying() }
            else { speakCurrent(sourceOffset: content?.sourceOffset(at: spokenOffset) ?? 0) }
        } catch { deactivateAudioSession(); message = L("声音暂时无法继续，请检查音频设备后重试。") }
    }
    func pause() {
        playbackCommandRevision &+= 1
        endSpeedBoost()
        guard playing else { return }
        if cloudPlaybackActive, let offset = naturalPlayer.fallbackSpokenOffset, let content {
            pendingGeminiFallback = (position, offset)
            spokenOffset = min(offset, content.text.utf16.count)
        }
        checkpoint(force: true); paused = true; playing = false
        if !outputSynthesizer.pauseSpeaking(at: .immediate) {
            utterance = nil; outputSynthesizer.stopSpeaking(at: .immediate); voiceChangePending = true
        }
        isOutputPlaying = false; refreshNowPlaying()
        deactivateAudioSession()
    }
    func stop() {
        playbackCommandRevision &+= 1
        requiresSpeechConsent = false
        endSpeedBoost()
        checkpoint(force: true)
        utterance = nil; voiceChangePending = false
        playing = false; paused = false; isOutputPlaying = false; highlight = nil; spokenWordRange = nil
        outputSynthesizer.stopSpeaking(at: .immediate)
        usingSystemFallback = false; pendingGeminiFallback = nil
        nowPlaying?.clear(); nowPlaying = nil
        deactivateAudioSession()
    }
    private func endListening() {
        if onListeningEnded?() != true { stop() }
    }
    func move(_ delta: Int) {
        playbackCommandRevision &+= 1
        let next = position + delta
        if let missing = missingPlaybackChapter(after: position, direction: delta) {
            Task { await continueIntoChapter(missing, forward: delta > 0, continuing: false) }
            return
        }
        guard passages.indices.contains(next) else { return }
        checkpoint(force: true); position = next; content = nil; following = true
        speakCurrent(sourceOffset: 0)
    }
    func moveChapter(_ delta: Int) {
        guard let session, let next = chapterTarget(delta) else { return }
        selectChapter(session.book.chapters[passages[next].chapter].id)
    }
    func chapterID(adjacentTo chapterID: String, delta: Int) -> String? {
        guard let session, let chapter = session.book.chapters.firstIndex(where: { $0.id == chapterID }),
              let next = chapterTarget(delta, from: chapter) else { return nil }
        return session.book.chapters[passages[next].chapter].id
    }
    @discardableResult func selectChapter(_ chapterID: String) -> Bool {
        playbackCommandRevision &+= 1
        guard playing || paused, !wasSuperseded, nowPlaying?.isCurrentOwner != false,
              let session, presentationSession === session,
              let chapter = session.book.chapters.firstIndex(where: { $0.id == chapterID }),
              let next = chapterStart(chapter) else { return false }
        let continuesPlayback = playing
        pendingGeminiFallback = nil
        checkpoint(force: true); position = next; content = nil; following = true
        if continuesPlayback { speakCurrent(sourceOffset: 0); return playing }
        // A paused destination owns no audio output. Discard the previous
        // chapter's buffer and prepare the new cursor for explicit resume.
        utterance = nil; voiceChangePending = true
        outputSynthesizer.stopSpeaking(at: .immediate)
        content = makeContent()
        guard let content, let sentence = content.sentences.first else { return false }
        text = content.text; passageID = content.passageID
        utteranceStart = sentence.location; spokenOffset = sentence.location
        activeSentence = (text as NSString).substring(with: sentence)
        highlight = nil; spokenWordRange = nil; isOutputPlaying = false; message = nil
        checkpoint(force: true); refreshNowPlaying()
        return true
    }
    func applicationDidBackground() {
        endSpeedBoost()
        checkpoint(force: true)
    }
    func releasePresentation() {
        stop()
        artworkGeneration = UUID(); artworkTask?.cancel(); artworkTask = nil
        bookCoverImage = nil; lockScreenArtwork = nil
        presentationSession = nil; artworkOwnerID = nil; session = nil; probeMarkdown = [:]
    }
    func prepareArtwork(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?, traits: UITraitCollection) async {
        guard !Task.isCancelled else { return }
        if let current = self.session, current !== session, playing || paused { stop() }
        bindPresentation(session)
        artworkGeneration = UUID(); let request = artworkGeneration
        artworkTask?.cancel(); artworkTask = nil
        artworkTraits = traits
        let accountID = await cloud?.activeAccount()?.id
        guard !Task.isCancelled, artworkGeneration == request, presentationSession === session else { return }
        if let owner = session.book.cloud?.ownerID, cloud != nil, owner != accountID {
            releasePresentation(); return
        }
        let owner = session.book.cloud?.ownerID ?? accountID
        artworkOwnerID = owner
        lockScreenArtwork = ReaderListeningArtwork.render(title: session.displayTitle, author: session.displayAuthor,
            cover: bookCoverImage, preferences: session.state.preferences, traits: traits)
        refreshNowPlaying()
        let loader = coverLoader, book = session.book, original = session.original, directory = session.directory
        let task = Task { await loader.load(book: book, original: original, directory: directory, cloud: cloud, library: library) }
        artworkTask = task
        let image = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard !Task.isCancelled, !task.isCancelled, artworkGeneration == request, presentationSession === session else { return }
        if let cloud {
            guard await cloud.activeAccount()?.id == accountID,
                  !Task.isCancelled, artworkGeneration == request, presentationSession === session else { return }
        }
        artworkTask = nil; bookCoverImage = image
        lockScreenArtwork = ReaderListeningArtwork.render(title: session.displayTitle, author: session.displayAuthor,
            cover: image, preferences: session.state.preferences, traits: traits)
        refreshNowPlaying()
    }
    func restartVoice() {
        naturalPlayer.cancelPreparedNext()
        if playing { speakCurrent(sourceOffset: content?.sourceOffset(at: spokenOffset) ?? 0) }
        else if paused { voiceChangePending = true }
    }
    func contentChanged() {
        markdown = nil; probeMarkdown = [:]; chapterStarts = [:]; unavailableChapters = []
        guard playing || paused, let current = content else { return }
        guard let fresh = makeContent(), current.source == fresh.source,
              current.layer == fresh.layer, current.text == fresh.text else {
            stop(); message = L("当前正文或译文已更新，已暂停听书。可以从当前书页重新开始。")
            return
        }
        guard cloudPlaybackActive, let session, let identity = session.book.cloud else { return }
        naturalPlayer.revalidatePreparedWindows { selection, layer in
            guard let index = self.narrationPosition(of: selection, in: session),
                  let latest = self.makeContent(at: index) else { return false }
            return self.matchesNaturalSelection(selection, identity: identity, content: latest, layer: layer,
                end: NSMaxRange(selection.sourceRange), targetLanguage: session.translationSettings.targetLanguage.rawValue)
        }
    }
    private func makeContent(at requestedPosition: Int? = nil) -> ReaderSpeechContent? {
        let position = requestedPosition ?? self.position
        guard let session, passages.indices.contains(position) else { return nil }
        let ref = passages[position], chapter = session.book.chapters[ref.chapter], passage = chapter.passages[ref.passage]
        let usesMarkdown = session.book.rendersMarkdown && (variant == nil
            || !chapter.passages.contains { session.translations[$0.id]?.text(variant ?? session.state.preferences.translationVariant) != nil })
        var layout: MarkdownChapterLayout?
        if usesMarkdown {
            if markdown?.chapter == ref.chapter { layout = markdown?.layout }
            else {
                let prepared = probeMarkdown[ref.chapter]
                    ?? MarkdownChapterLayout(book: session.book, chapter: chapter, original: session.original)
                if requestedPosition == nil { markdown = (ref.chapter, prepared) }
                else { probeMarkdown[ref.chapter] = prepared }
                layout = prepared
            }
        }
        return ReaderSpeechContent(chapterID: chapter.id, passage: passage, variant: variant,
            translation: session.translations[passage.id], markdown: layout, passageIndex: ref.passage,
            canonicalMarkdownAudio: usesBookAudioEdition && session.book.rendersMarkdown)
    }
    private func speakCurrent(sourceOffset: Int, exactSpokenOffset: Int? = nil, continuing: Bool = false) {
        requiresSpeechConsent = false
        pendingGeminiFallback = nil
        guard session?.packageVerificationError == nil else { stop(); return }
        let naturalContinuation = continuing && cloudPlaybackActive && NaturalNarrationVoice.isNatural(voiceID)
        utterance = nil; isOutputPlaying = false
        if !naturalContinuation { outputSynthesizer.stopSpeaking(at: .immediate) }
        content = makeContent()
        while let current = content, current.sentences.isEmpty, canNext { position += 1; content = makeContent() }
        guard let content, let sentence = content.sentence(at: exactSpokenOffset ?? content.spokenOffset(at: sourceOffset)) else {
            self.content = nil; stop(); message = L("当前位置之后没有可朗读的正文。"); return
        }
        do {
            claimAudioSession()
            // Long-form listening owns primary media playback. duckOthers
            // implicitly enables mixing and makes the app ineligible for the
            // system's Now Playing presentation (including its native motion).
            try audioSession.setCategory(.playback, mode: .spokenAudio, options: [])
            try audioSession.setActive(true, options: [])
        } catch { message = L("声音暂时无法播放，请检查当前音频设备后重试。"); playing = false; paused = false; nowPlaying?.clear(); nowPlaying = nil; deactivateAudioSession(); return }
        cloudPlaybackActive = !usingSystemFallback && NaturalNarrationVoice.isNatural(voiceID)
        // A fresh request starts at a sentence anchor. Automatic continuation
        // can begin inside a sentence and must retain the existing recovery UI.
        allowsAutomaticSystemVoiceFallback = !continuing && usesBookAudioEdition && !voiceChoiceMade
        activeNaturalProvider = nil
        message = nil; text = content.text; passageID = content.passageID
        let requestedStart = exactSpokenOffset ?? sentence.location
        // Standard editions return stable canonical ranges. The utterance is
        // the unchanged full passage, so a containing-block snap has real offsets.
        utteranceStart = usesBookAudioEdition ? 0 : requestedStart
        spokenOffset = requestedStart
        utteranceEnd = cloudPlaybackActive && !usesBookAudioEdition ? Self.naturalWindowEnd(text, start: utteranceStart, maxLength: continuing ? 1000 : 120) : text.utf16.count
        activeSentence = (text as NSString).substring(with: sentence)
        highlight = nil; spokenWordRange = nil
        let value = AVSpeechUtterance(string: (text as NSString).substring(with: NSRange(location: utteranceStart, length: utteranceEnd - utteranceStart)))
        if cloudPlaybackActive {
            guard let session, let identity = session.book.cloud, identity == naturalIdentity,
                  naturalVoices.contains(where: { $0.id == voiceID && $0.supports(language: narrationLanguage(for: session, current: content)) }) else {
                message = L("请联网确认自然朗读，或在声音设置中选择系统声音。")
                playing = false; paused = true; deactivateAudioSession(); return
            }
            naturalPlayer.selection = NaturalNarrationSelection(identity: identity, chapterID: content.chapterID,
                passageID: content.passageID,
                sourceRange: NSRange(location: usesBookAudioEdition ? requestedStart : utteranceStart, length: utteranceEnd - (usesBookAudioEdition ? requestedStart : utteranceStart)),
                expectedText: value.speechString, nativePlainText: session.book.rendersMarkdown && content.layer == "original",
                editionSourceText: usesBookAudioEdition ? content.source : nil,
                targetLanguage: content.layer == "original" ? nil : session.translationSettings.targetLanguage.rawValue,
                editionModel: usesBookAudioEdition ? naturalVoices.first(where: { $0.id == voiceID })?.model : nil,
                editionVoiceID: usesBookAudioEdition ? naturalVoices.first(where: { $0.id == voiceID })?.editionVoiceID : nil,
                sourceFingerprint: content.fingerprint)
            naturalPlayer.voiceID = voiceID; naturalPlayer.layer = content.layer
        }
        // Synthesize at one stable baseline. AVAudioUnitTimePitch applies the
        // actual multiplier without hitting AVSpeechUtterance's rate ceiling.
        value.rate = AVSpeechUtteranceDefaultSpeechRate
        outputSynthesizer.playbackRate = Float(speed)
        if !cloudPlaybackActive {
            let language = session.map { narrationLanguage(for: $0, current: content) } ?? Self.detectedLanguage(value.speechString)
            let voice = usingSystemFallback || voiceID.isEmpty
                ? matchingSystemVoice(for: language) : AVSpeechSynthesisVoice(identifier: voiceID)
            guard let voice, Self.voiceLanguage(voice.language, matches: language) else {
                message = voiceID.isEmpty ? L("此设备没有与正文语言匹配的系统声音。")
                    : L("请选择与当前正文语言匹配的声音。")
                playing = false; paused = true; voiceChangePending = true; refreshNowPlaying(); deactivateAudioSession(); return
            }
            value.voice = voice
        }
        utterance = value; voiceChangePending = false; paused = false; playing = true
        if cloudPlaybackActive {
            naturalPlayer.speak(value, continuing: naturalContinuation)
            prepareNaturalNext()
        } else { outputSynthesizer.speak(value) }
        isOutputPlaying = outputSynthesizer.isOutputPlaying; refreshNowPlaying()
        onPlaybackStarted?()
    }
    private func prepareNaturalNext() {
        guard cloudPlaybackActive, playing, !paused, let session, let identity = session.book.cloud,
              identity == naturalIdentity, let content else { return }
        if usesBookAudioEdition, naturalPlayer.currentPreparedEnd == nil { return }
        let upcoming: ReaderSpeechContent, start: Int
        if let continuation = Self.naturalContinuation(in: content.text, after: utteranceEnd) {
            upcoming = content; start = continuation
        } else {
            guard missingPlaybackChapter(after: position) == nil else { return }
            var nextPosition = position + 1
            var candidate = makeContent(at: nextPosition)
            while let current = candidate, current.sentences.isEmpty, nextPosition + 1 < count {
                nextPosition += 1; candidate = makeContent(at: nextPosition)
            }
            guard let candidate, let sentence = candidate.sentences.first else { return }
            upcoming = candidate; start = sentence.location
        }
        let end = usesBookAudioEdition ? upcoming.text.utf16.count : Self.naturalWindowEnd(upcoming.text, start: start)
        guard end > start else { return }
        naturalPlayer.prepareNext(NaturalNarrationSelection(identity: identity, chapterID: upcoming.chapterID,
            passageID: upcoming.passageID, sourceRange: NSRange(location: start, length: end - start),
            expectedText: usesBookAudioEdition ? upcoming.text : (upcoming.text as NSString).substring(with: NSRange(location: start, length: end - start)),
            nativePlainText: session.book.rendersMarkdown && upcoming.layer == "original",
            editionSourceText: usesBookAudioEdition ? upcoming.source : nil,
            targetLanguage: upcoming.layer == "original" ? nil : session.translationSettings.targetLanguage.rawValue,
            editionModel: usesBookAudioEdition ? naturalVoices.first(where: { $0.id == voiceID })?.model : nil,
            editionVoiceID: usesBookAudioEdition ? naturalVoices.first(where: { $0.id == voiceID })?.editionVoiceID : nil,
            sourceFingerprint: upcoming.fingerprint), layer: upcoming.layer)
    }
    /// Resolve only the next source window from the current local book. The
    /// player asks again after measuring the actual downloaded audio duration.
    private func naturalEditionSuccessor(after previous: NaturalNarrationSelection, end: Int, layer: String) -> (selection: NaturalNarrationSelection, layer: String)? {
        guard playing, !paused, let session, let identity = session.book.cloud,
              identity == naturalIdentity, identity == previous.identity,
              let index = narrationPosition(of: previous, in: session), let current = makeContent(at: index),
              matchesNaturalSelection(previous, identity: identity, content: current, layer: layer,
                end: end, targetLanguage: session.translationSettings.targetLanguage.rawValue) else { return nil }
        let edition = usesBookAudioEdition
        let upcoming: ReaderSpeechContent, start: Int
        if let offset = Self.naturalContinuation(in: current.text, after: end) { upcoming = current; start = offset }
        else {
            guard missingPlaybackChapter(after: index) == nil else { return nil }
            var nextIndex = index + 1
            var candidate = makeContent(at: nextIndex)
            while let value = candidate, value.sentences.isEmpty, nextIndex + 1 < count {
                nextIndex += 1; candidate = makeContent(at: nextIndex)
            }
            guard let candidate, let first = candidate.sentences.first else { return nil }
            upcoming = candidate; start = first.location
        }
        let nextEnd = edition ? upcoming.text.utf16.count : Self.naturalWindowEnd(upcoming.text, start: start)
        guard nextEnd > start else { return nil }
        return (NaturalNarrationSelection(identity: identity, chapterID: upcoming.chapterID, passageID: upcoming.passageID,
            sourceRange: NSRange(location: start, length: nextEnd - start),
            expectedText: edition ? upcoming.text : (upcoming.text as NSString).substring(with: NSRange(location: start, length: nextEnd - start)),
            nativePlainText: session.book.rendersMarkdown && upcoming.layer == "original", editionSourceText: edition ? upcoming.source : nil,
            targetLanguage: upcoming.layer == "original" ? nil : session.translationSettings.targetLanguage.rawValue,
            editionModel: previous.editionModel, editionVoiceID: previous.editionVoiceID,
            sourceFingerprint: upcoming.fingerprint), upcoming.layer)
    }
    private func narrationPosition(of selection: NaturalNarrationSelection, in session: ReaderSession) -> Int? {
        passages.firstIndex { reference in
            let chapter = session.book.chapters[reference.chapter]
            return chapter.id == selection.chapterID && chapter.passages[reference.passage].id == selection.passageID
        }
    }

    private func matchesNaturalSelection(_ selection: NaturalNarrationSelection, identity: CloudBookIdentity,
                                         content: ReaderSpeechContent, layer: String, end: Int, targetLanguage: String) -> Bool {
        let language = layer == "original" ? nil : targetLanguage
        if usesBookAudioEdition {
            return selection.identity == identity && selection.chapterID == content.chapterID && selection.passageID == content.passageID
                && content.layer == layer && selection.targetLanguage == language
                && end > selection.sourceRange.location && end <= content.text.utf16.count
                && selection.editionSourceText == content.source && selection.expectedText == content.text
        }
        return Self.naturalSelectionMatches(selection, identity: identity, content: content, layer: layer, end: end, targetLanguage: language)
    }

    static func naturalSelectionMatches(_ previous: NaturalNarrationSelection, identity: CloudBookIdentity,
                                        content: ReaderSpeechContent, layer: String, end: Int, targetLanguage: String?) -> Bool {
        let range = previous.sourceRange, length = content.text.utf16.count
        guard previous.identity == identity, previous.chapterID == content.chapterID, previous.passageID == content.passageID,
              content.layer == layer, previous.editionSourceText == nil, previous.sourceFingerprint == content.fingerprint,
              range.location >= 0, range.location <= length, range.length > 0, range.length <= length - range.location,
              NSMaxRange(range) == end, previous.targetLanguage == targetLanguage else { return false }
        return (content.text as NSString).substring(with: range) == previous.expectedText
    }
    static var systemAudioGeneration: UInt { ReaderSpeechAudioOwnership.generation(AVAudioSession.sharedInstance()) }
    static func audioGeneration(for session: any ReaderSpeechAudioSession) -> UInt { ReaderSpeechAudioOwnership.generation(session) }
    static func prepareExternalAudio(_ session: any ReaderSpeechAudioSession) {
        // Detach before pausing so an old reader cannot deactivate the claimant.
        ReaderSpeechAudioOwnership.takeReader(for: session)?.microphoneWillStart()
    }
    func suspendForQuickQuestion() -> UInt? {
        guard playing else { return nil }
        microphoneWillStart()
        quickResumeOwnership = (playbackCommandRevision, ReaderSpeechAudioOwnership.generation(audioSession), ChatAudioSessionLease.latestIntent(for: audioSession))
        return playbackCommandRevision
    }
    func resumeAfterQuickQuestion(revision: UInt, session: ReaderSession, audioIntent: UInt? = nil) {
        guard revision == playbackCommandRevision, paused, !playing, self.session === session,
              !ChatAudioSessionLease.hasOwner(audioSession),
              (audioIntent ?? quickResumeOwnership?.audioIntent) == ChatAudioSessionLease.latestIntent(for: audioSession),
              quickResumeOwnership?.revision == revision,
              quickResumeOwnership?.generation == ReaderSpeechAudioOwnership.generation(audioSession) else { return }
        quickResumeOwnership = nil
        toggle(session)
    }
    private func microphoneWillStart() {
        guard !wasSuperseded, playing || paused else { return }
        pause()
        wasSuperseded = true
        utterance = nil; voiceChangePending = true
        outputSynthesizer.stopSpeaking(at: .immediate)
        nowPlaying?.clear(); nowPlaying = nil
    }
    private func claimAudioSession() {
        wasSuperseded = false
        if nowPlaying?.isCurrentOwner == false { nowPlaying = nil }
        let previous = ReaderSpeechAudioOwnership.claim(audioSession, owner: audioOwnershipID, reader: self)
        ChatAudioSessionLease.interruptNarration(audioSession)
        guard let previous else { return }
        // The lease changes before pausing: the old reader must release only its
        // engine, without deactivating the replacement's shared audio session.
        previous.pause()
        previous.wasSuperseded = true
        previous.nowPlaying?.clear(); previous.nowPlaying = nil
    }
    private func deactivateAudioSession() {
        guard ReaderSpeechAudioOwnership.release(audioSession, owner: audioOwnershipID) else { return }
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
    }
    private func indexChapters() {
        chapterRanges = [:]; chapterStarts = [:]; unavailableChapters = []; probeMarkdown = [:]
        for index in passages.indices {
            let chapter = passages[index].chapter
            chapterRanges[chapter] = (chapterRanges[chapter]?.lowerBound ?? index)..<(index + 1)
        }
    }
    private func chapterTarget(_ delta: Int, from chapter: Int? = nil) -> Int? {
        guard let session, delta == -1 || delta == 1, passages.indices.contains(position) else { return nil }
        var candidate = (chapter ?? passages[position].chapter) + delta
        while session.book.chapters.indices.contains(candidate) {
            if let target = chapterStart(candidate) { return target }
            candidate += delta
        }
        return nil
    }
    private func chapterStart(_ chapter: Int) -> Int? {
        if let cached = chapterStarts[chapter] { return cached }
        guard !unavailableChapters.contains(chapter), let range = chapterRanges[chapter] else { return nil }
        for index in range {
            if let candidate = makeContent(at: index), !candidate.sentences.isEmpty {
                chapterStarts[chapter] = index; return index
            }
        }
        unavailableChapters.insert(chapter)
        return nil
    }
    private func bindPresentation(_ session: ReaderSession) {
        guard presentationSession !== session else { return }
        artworkGeneration = UUID(); artworkTask?.cancel(); artworkTask = nil
        nowPlaying?.clear(); nowPlaying = nil
        presentationSession = session; artworkOwnerID = session.book.cloud?.ownerID; probeMarkdown = [:]
        bookCoverImage = nil
        lockScreenArtwork = ReaderListeningArtwork.render(title: session.book.title, author: session.book.author,
            cover: nil, preferences: session.state.preferences, traits: artworkTraits)
    }
    private func outputChanged(_ output: Bool) {
        let active = output && playing && utterance != nil && presentationSession === session
        guard isOutputPlaying != active else { return }
        isOutputPlaying = active; refreshNowPlaying()
    }
    /// Reproject only local presentation. In particular, a paused player must
    /// not resume, reload audio, change voices or move its saved position.
    func refreshInterfaceLanguage() {
        guard !wasSuperseded, nowPlaying?.isCurrentOwner != false,
              let session, presentationSession === session, playing || paused else { return }
        lockScreenArtwork = ReaderListeningArtwork.render(title: session.displayTitle, author: session.displayAuthor,
            cover: bookCoverImage, preferences: session.state.preferences, traits: artworkTraits)
        refreshNowPlaying()
    }
    private func refreshNowPlaying() {
        guard !wasSuperseded, nowPlaying?.isCurrentOwner != false,
              let center = nowPlayingCenter, let session, presentationSession === session,
              playing || paused, let content else { return }
        let identity = ReaderNowPlayingIdentity(accountID: artworkOwnerID ?? session.book.cloud?.ownerID,
            bookID: session.book.id, sourceVersion: session.book.sourceVersion)
        var snapshot = ReaderNowPlayingSnapshot(identity: identity, title: session.displayTitle, author: session.displayAuthor,
            chapterTitle: session.book.chapters.first { $0.id == content.chapterID }.map { session.displayChapterTitle($0) },
            isPlaying: playing && isOutputPlaying, playbackRate: speed, artwork: lockScreenArtwork,
            canPreviousChapter: canPreviousChapter, canNextChapter: canNextChapter)
        snapshot.isPreparing = playing && !isOutputPlaying
        if !content.text.isEmpty {
            snapshot.passageProgress = min(1, max(0, Double(displayOffset) / Double(content.text.utf16.count)))
        }
        if nowPlaying?.identity != identity {
            nowPlaying?.clear()
            let controller = ReaderNowPlayingController(identity: identity, center: center,
                play: { [weak self] in
                    guard let self, !self.playing, let session = self.session, self.presentationSession === session else { return }
                    self.toggle(session)
                }, pause: { [weak self] in self?.pause() },
                previousChapter: { [weak self] in self?.moveChapter(-1) }, nextChapter: { [weak self] in self?.moveChapter(1) },
                stop: { [weak self] in self?.endListening() },
                finishStopping: flushListeningEnd ?? { [weak session] in
                    if let session { await session.flush() }
                })
            nowPlaying = controller; controller.publish(snapshot)
        } else {
            nowPlaying?.update(snapshot)
        }
    }
    private func checkpoint(force: Bool = false) {
        guard !wasSuperseded, nowPlaying?.isCurrentOwner != false,
              let session, let content, playing || paused,
              force || Date().timeIntervalSince(lastCheckpoint) >= 5 else { return }
        let offset = content.sourceOffset(at: spokenOffset)
        let context = ReadingLocator.context(for: content.source, utf16Offset: offset)
        let target = content.layer == "original" ? nil : session.translationSettings.targetLanguage.rawValue
        let value = ReaderListeningPosition(sourceVersion: session.book.sourceVersion, chapterID: content.chapterID, passageID: content.passageID,
            layer: content.layer, utf16Offset: offset, textFingerprint: content.fingerprint, viewport: session.currentAnchor,
            targetLanguage: target, contextBefore: context.before, contextAfter: context.after, observedAt: Date())
        guard value != session.state.listeningPosition else { return }
        lastCheckpoint = Date(); session.state.listeningPosition = value; session.save()
        refreshNowPlaying()
    }
    private var usesParagraphSpeechHighlight: Bool {
        usesBookAudioEdition && session?.book.rendersMarkdown == true && content?.layer == "original"
    }
    func transcriptSentenceRange(for displayed: ReaderSpeechContent) -> NSRange? {
        guard let content, content.chapterID == displayed.chapterID, content.passageID == displayed.passageID,
              content.layer == displayed.layer, content.source == displayed.source else { return nil }
        if usesParagraphSpeechHighlight || displayed.text != text { return NSRange(location: 0, length: displayed.text.utf16.count) }
        return displayed.sentence(at: displayOffset)
    }
    private func spoken(_ range: NSRange, utterance: AVSpeechUtterance) {
        guard self.utterance === utterance, playing, !paused, let content,
              range.location >= 0, range.length > 0, range.location <= utterance.speechString.utf16.count - range.length else { return }
        let word = NSRange(location: utteranceStart + range.location, length: range.length)
        // A standard edition can begin at the start of the canonical block
        // containing the requested offset. Accept that snap only on first output.
        guard word.location >= spokenOffset || (usesBookAudioEdition && highlight == nil),
              let sentence = content.sentence(at: word.location) else { return }
        spokenOffset = word.location
        activeSentence = (content.text as NSString).substring(with: sentence)
        let precise = ReaderSpeechHighlight(location: content.location(at: word.location),
            sentenceRange: content.sourceRange(sentence), wordRange: content.sourceRange(word))
        if usesParagraphSpeechHighlight {
            // The listening transcript may show raw Markdown. The reader can
            // project the canonical audio offsets through its source map.
            canonicalHighlight = precise
            spokenWordRange = nil
            let paragraph = NSRange(location: 0, length: content.source.utf16.count)
            highlight = ReaderSpeechHighlight(location: content.location(at: 0), sentenceRange: paragraph, wordRange: paragraph)
        } else {
            spokenWordRange = word
            highlight = precise
        }
        checkpoint()
    }
    static func naturalContinuation(in text: String, after end: Int) -> Int? {
        guard end >= 0, end < text.utf16.count,
              !(text as NSString).substring(from: end).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // Rendered entity expansions can share a raw source anchor. Continue in
        // this unchanged spoken text; a raw/display round trip would repeat it.
        return end
    }
    static func naturalWindowEnd(_ text: String, start: Int, maxLength: Int = 1000) -> Int {
        let count = text.utf16.count, length = min(1000, max(2, maxLength)), limit = min(count, start + length)
        guard limit < count else { return count }
        if let sentence = ReaderSpeechContent.sentenceRanges(text).last(where: { NSMaxRange($0) > start && NSMaxRange($0) <= limit }) {
            return NSMaxRange(sentence)
        }
        let raw = text as NSString
        var end = limit
        if end > start, (0xDC00...0xDFFF).contains(raw.character(at: end)) { end -= 1 }
        let window = raw.substring(with: NSRange(location: start, length: end - start)) as NSString
        let space = window.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards)
        if space.location != NSNotFound, space.location > length / 2 { end = start + NSMaxRange(space) }
        return end
    }
    static func spokenText(_ source: String, kind: BookKind) -> String { kind == .markdown ? MarkdownDocument(source: source).text : source }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.spoken(characterRange, utterance: utterance) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.utterance === utterance, self.playing else { return }
            let blockedByConsent = self.cloudPlaybackActive && self.naturalPlayer.failureStatus == 428
            if self.cloudPlaybackActive, !blockedByConsent, let exactOffset = self.naturalPlayer.fallbackSpokenOffset,
               let session = self.session, let content = self.content,
               self.matchingSystemVoice(for: self.narrationLanguage(for: session, current: content)) != nil {
                self.resumeGeminiWithSystemVoice(at: exactOffset, content: content)
                return
            }
            let creditsExhausted = self.naturalPlayer.failureStatusBeforeAudio == 402
            if self.cloudPlaybackActive, self.allowsAutomaticSystemVoiceFallback,
               creditsExhausted || self.naturalPlayer.offlineBeforeAudio,
               let session = self.session, let content = self.content,
               self.matchingSystemVoice(for: self.narrationLanguage(for: session, current: content)) != nil {
                let sourceOffset = content.sourceOffset(at: self.spokenOffset)
                self.voiceID = ""
                self.speakCurrent(sourceOffset: sourceOffset)
                if self.playing {
                    self.message = creditsExhausted ? L("云端朗读额度不足，已改用系统声音。") : L("云端朗读暂不可用，已改用系统声音。")
                }
                return
            }
            self.checkpoint(force: true); self.utterance = nil; self.playing = false; self.paused = true; self.voiceChangePending = true
            self.requiresSpeechConsent = blockedByConsent
            self.endSpeedBoost(); self.isOutputPlaying = false; self.refreshNowPlaying()
            self.message = self.cloudPlaybackActive ? (self.naturalPlayer.errorNotice ?? L("自然朗读已中断，可重试或切换系统声音。")) : L("系统声音未能读出当前文字，请更换声音后重试。")
            self.deactivateAudioSession()
        }
    }
    private func resumeGeminiWithSystemVoice(at offset: Int, content: ReaderSpeechContent) {
        pendingGeminiFallback = nil
        usingSystemFallback = true
        if let unread = Self.naturalContinuation(in: content.text, after: offset) {
            speakCurrent(sourceOffset: 0, exactSpokenOffset: unread)
        } else if canNext {
            spokenOffset = min(offset, content.text.utf16.count)
            checkpoint(force: true)
            position += 1; self.content = nil
            speakCurrent(sourceOffset: 0)
        } else {
            spokenOffset = min(offset, content.text.utf16.count)
            stop()
        }
        if playing { message = L("云端朗读暂不可用，已改用系统声音。") }
    }

    private func missingPlaybackChapter(after position: Int, direction: Int = 1) -> Int? {
        guard let session, passages.indices.contains(position), session.book.hasOnlySomeChapters else { return nil }
        let current = passages[position].chapter, next = position + direction
        if passages.indices.contains(next), passages[next].chapter == current { return nil }
        let chapter = current + direction
        guard session.book.chapters.indices.contains(chapter), session.book.chapters[chapter].passages.isEmpty else { return nil }
        return chapter
    }

    private func continueIntoChapter(_ index: Int, forward: Bool, continuing: Bool) async {
        guard let session else { return }
        let intent = playbackCommandRevision
        let loaded = await session.loadChapterForListening(index)
        guard self.session === session, playbackCommandRevision == intent, playing else { return }
        guard loaded else {
            stop()
            message = L("下一章尚未保存，请联网后继续朗读。")
            return
        }
        passages = session.book.chapters.enumerated().flatMap { chapter, value in
            value.passages.enumerated().compactMap { passage, row in
                row.resourcePath == nil && !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (chapter, passage) : nil
            }
        }
        count = passages.count; indexChapters()
        let next = forward ? passages.firstIndex { $0.chapter == index } : passages.lastIndex { $0.chapter == index }
        guard let next else { stop(); return }
        position = next; content = nil
        speakCurrent(sourceOffset: 0, continuing: continuing)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.utterance === utterance else { return }
            if self.paused { self.utterance = nil; self.voiceChangePending = true; return }
            guard self.playing else { return }
            self.checkpoint(force: true)
            if self.cloudPlaybackActive, let content = self.content,
               let next = Self.naturalContinuation(in: content.text, after: self.utteranceEnd) {
                self.speakCurrent(sourceOffset: 0, exactSpokenOffset: next, continuing: true)
                return
            }
            if let missing = self.missingPlaybackChapter(after: self.position) {
                await self.continueIntoChapter(missing, forward: true, continuing: true)
            } else if self.canNext { self.position += 1; self.content = nil; self.speakCurrent(sourceOffset: 0, continuing: true) }
            else {
                if let content = self.content { self.spokenOffset = content.text.utf16.count }
                self.endListening()
            }
        }
    }
}

/// AVAudioSession is app-wide in production; isolated test sessions retain their
/// own ownership. Weak readers and immutable lease IDs make late teardown safe.
@MainActor private enum ReaderSpeechAudioOwnership {
    private final class Entry {
        let owner: UUID
        weak var reader: ReaderSpeech?
        init(owner: UUID, reader: ReaderSpeech) { self.owner = owner; self.reader = reader }
    }
    private static var owners: [ObjectIdentifier: Entry] = [:]
    private static var generations: [ObjectIdentifier: UInt] = [:]
    static func generation(_ session: any ReaderSpeechAudioSession) -> UInt { generations[ObjectIdentifier(session)] ?? 0 }
    static func takeReader(for session: any ReaderSpeechAudioSession) -> ReaderSpeech? {
        owners.removeValue(forKey: ObjectIdentifier(session))?.reader
    }

    static func claim(_ session: any ReaderSpeechAudioSession, owner: UUID, reader: ReaderSpeech) -> ReaderSpeech? {
        let key = ObjectIdentifier(session)
        guard owners[key]?.owner != owner else { return nil }
        let previous = owners[key]?.reader
        generations[key, default: 0] &+= 1
        owners[key] = Entry(owner: owner, reader: reader)
        return previous
    }
    static func release(_ session: any ReaderSpeechAudioSession, owner: UUID) -> Bool {
        let key = ObjectIdentifier(session)
        guard owners[key]?.owner == owner else { return false }
        owners[key] = nil
        return true
    }
}

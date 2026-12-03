import AVFoundation
import LeafhourCore

/// A book edition indexes canonical visible text. Desktop checkpoints index
/// the raw original or the exact, independently stored translation.
struct DesktopBookAudioPassage {
    let text: NSString
    let source: String
    let variant: ReaderTranslationVariant?
    let targetLanguage: ReadingLanguage?
    let fingerprint: String
    var layer: String { variant?.rawValue ?? "original" }
    private let markdown: MarkdownDocument?

    init(_ source: String, usesMarkdown: Bool, variant: ReaderTranslationVariant? = nil, targetLanguage: ReadingLanguage? = nil) {
        self.source = source
        self.variant = variant
        self.targetLanguage = targetLanguage
        fingerprint = ReaderBookmarkPresentation.fingerprint(source)
        markdown = usesMarkdown ? MarkdownDocument(source: source, gfmExtensions: false) : nil
        text = (markdown?.text ?? source) as NSString
    }

    init(localSource: String, catalogText: String) {
        source = localSource
        text = catalogText as NSString
        fingerprint = ReaderBookmarkPresentation.fingerprint(localSource)
        variant = nil
        targetLanguage = nil
        markdown = nil
    }

    static func translation(_ value: ReadingTranslation?, of passage: Passage,
                            variant: ReaderTranslationVariant, targetLanguage: ReadingLanguage) -> String? {
        guard !passage.heading, passage.resourcePath == nil, let value,
              value.original.utf8.elementsEqual(passage.text.utf8),
              (value.targetLanguage ?? .zh) == targetLanguage else { return nil }
        return value.text(variant)
    }

    func matches(_ checkpoint: ReaderListeningPosition) -> Bool {
        checkpoint.layer == layer && checkpoint.textFingerprint == fingerprint
            && (0...source.utf16.count).contains(checkpoint.utf16Offset)
    }

    func displayOffset(_ sourceOffset: Int) -> Int {
        if sourceOffset >= source.utf16.count { return text.length }
        let offset = markdown?.displayedUTF16Offset(forSourceUTF16Offset: sourceOffset) ?? sourceOffset
        let bounded = min(max(0, offset), text.length)
        if bounded == text.length { return bounded }
        return text.rangeOfComposedCharacterSequence(at: bounded).location
    }

    func sourceOffset(_ displayOffset: Int) -> Int {
        markdown?.sourceUTF16Offset(at: displayOffset) ?? displayOffset
    }

    func selection(identity: CloudBookIdentity, chapterID: String, passageID: String, start: Int,
                   voice: NaturalNarrationVoice) -> NaturalNarrationSelection {
        let edition = voice.usesBookAudioEdition == true
        let end = edition ? text.length : onlineWindowEnd(startingAt: start)
        let range = NSRange(location: start, length: end - start)
        return NaturalNarrationSelection(identity: identity, chapterID: chapterID, passageID: passageID,
                                         sourceRange: range, expectedText: edition ? text as String : text.substring(with: range),
                                         nativePlainText: markdown != nil,
                                         editionSourceText: edition ? (markdown == nil ? text as String : source) : nil,
                                         targetLanguage: targetLanguage?.rawValue, editionModel: voice.model,
                                         editionVoiceID: voice.editionVoiceID, sourceFingerprint: fingerprint)
    }

    private func onlineWindowEnd(startingAt start: Int) -> Int {
        let limit = start + 1_000
        guard limit < text.length else { return text.length }
        // The online selection API accepts bounded UTF-16 ranges. Prefer a
        // nearby sentence or word boundary and preserve the exact source text.
        let end = text.rangeOfComposedCharacterSequence(at: limit).location
        let search = NSRange(location: start + 500, length: max(0, end - start - 500))
        let punctuation = CharacterSet(charactersIn: ".!?。！？\n")
        for boundaries in [punctuation, .whitespacesAndNewlines] {
            let boundary = text.rangeOfCharacter(from: boundaries, options: .backwards, range: search)
            if boundary.location != NSNotFound { return NSMaxRange(boundary) }
        }
        return end
    }
}

@MainActor
final class DesktopBookAudio: NSObject, AVAudioPlayerDelegate {
    enum Event {
        case preparing
        case started(NaturalNarrationClip, NSRange)
        case timed(NaturalNarrationClip, NaturalNarrationTiming)
        case finishedClip(Int)
        case finishedWindow(Int)
        case failed(any Error)
    }

    struct Window {
        let selection: NaturalNarrationSelection
        let layer: String
        let isCurrent: @MainActor () -> Bool

        func matches(_ other: Window) -> Bool {
            let a = selection, b = other.selection
            return layer == other.layer && a.identity == b.identity && a.chapterID == b.chapterID
                && a.passageID == b.passageID && a.sourceRange == b.sourceRange
                && a.targetLanguage == b.targetLanguage && a.editionModel == b.editionModel
                && a.editionVoiceID == b.editionVoiceID && a.sourceFingerprint == b.sourceFingerprint
        }
    }

    private final class Download {
        let window: Window
        var clips: [(audio: NaturalNarrationClip, range: NSRange)] = []
        var fetchedThrough: Int
        var finished = false
        var error: (any Error)?
        var task: Task<Void, Never>?

        init(_ window: Window) {
            self.window = window
            fetchedThrough = window.selection.sourceRange.location
        }

        func cancel() {
            task?.cancel()
            task = nil
            finished = true
        }
    }

    private var serialDownload: Task<Void, Never>?
    private var active: Download?
    private var prepared: Download?
    private var lookahead: Task<Void, Never>?
    private var receive: (@MainActor (Event) -> Void)?
    private var nextWindow: (@MainActor (Int) async -> Window?)?
    private var client: CloudLibraryClient?
    private var voice: NaturalNarrationVoice?
    private var player: AVAudioPlayer?
    private var playingClip: NaturalNarrationClip?
    private var timingTask: Task<Void, Never>?
    private var timingRange: NSRange?
    private var activeClipEnd: Int?
    private var playedThrough = 0
    private var paused = false
    private var speed = 1.0

    func start(_ window: Window, client: CloudLibraryClient, voice: NaturalNarrationVoice, speed: Double,
               next: @escaping @MainActor (Int) async -> Window?, receive: @escaping @MainActor (Event) -> Void) {
        let ready = prepared.flatMap {
            $0.window.matches(window) && $0.window.isCurrent() && $0.error == nil ? $0 : nil
        }
        if ready == nil { prepared?.cancel() }
        prepared = nil
        lookahead?.cancel()
        lookahead = nil
        active?.cancel()
        clearTiming()
        player?.stop()
        player = nil
        activeClipEnd = nil
        self.receive = receive
        self.nextWindow = next
        self.client = client
        self.voice = voice
        self.speed = speed
        paused = false
        playedThrough = window.selection.sourceRange.location
        active = ready ?? download(window, using: client, voice: voice)
        playNext()
    }

    func pause() -> Bool {
        guard let active, receive != nil else { return false }
        paused = true
        player?.pause()
        publishTiming()
        timingTask?.cancel()
        timingTask = nil
        discardLookahead()
        active.cancel()
        return true
    }

    func resume() -> Bool {
        guard let active, receive != nil else { return false }
        guard active.window.isCurrent() else {
            fail(Self.sourceChanged())
            return true
        }
        paused = false
        if let player {
            if player.play() { monitorTiming(); considerLookahead() }
            else { fail(LibraryError.invalid(String(localized: "The online audio could not play."))) }
        } else {
            playNext()
        }
        return true
    }

    func setSpeed(_ speed: Double) {
        self.speed = speed
        player?.rate = Float(speed)
        considerLookahead()
    }

    func stop() {
        discardLookahead()
        active?.cancel()
        active = nil
        clearTiming()
        player?.stop()
        player = nil
        activeClipEnd = nil
        receive = nil
        nextWindow = nil
        client = nil
        voice = nil
        paused = false
    }

    /// Chapter preparation shares the same serial cloud request slot as playback.
    func serialize(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let preceding = serialDownload
        let task = Task {
            await preceding?.value
            guard !Task.isCancelled else { return }
            await operation()
        }
        serialDownload = task
        return task
    }

    private func discardLookahead() {
        lookahead?.cancel()
        lookahead = nil
        prepared?.cancel()
        prepared = nil
    }

    private func download(_ window: Window, using client: CloudLibraryClient, voice: NaturalNarrationVoice) -> Download {
        let result = Download(window)
        let preceding = serialDownload
        let task = Task { [weak self, weak result] in
            // The shared client releases its per-account request slot after cancellation reconciliation.
            await preceding?.value
            guard let self, let result, !Task.isCancelled else { return }
            do {
                guard window.isCurrent() else { throw Self.sourceChanged() }
                try await client.streamNaturalNarration(window.selection, voiceID: voice.id, requestID: UUID(), layer: window.layer) { [weak self, weak result] clip in
                    guard let self, let result else { throw CancellationError() }
                    try await self.enqueue(clip, into: result, voice: voice)
                }
            } catch {
                guard !Task.isCancelled else { return }
                result.error = error
            }
            guard !Task.isCancelled else { return }
            result.task = nil
            result.finished = true
            if self.active === result {
                self.playNext()
                self.considerLookahead()
            }
        }
        result.task = task
        serialDownload = task
        return result
    }

    private func enqueue(_ clip: NaturalNarrationClip, into download: Download, voice: NaturalNarrationVoice) throws {
        guard !Task.isCancelled, download === active || download === prepared else { throw CancellationError() }
        guard download.window.isCurrent() else { throw Self.sourceChanged() }
        guard clip.isOfflineEditionFallback || (clip.provider == voice.provider && clip.model == voice.model) else {
            throw LibraryError.invalid(String(localized: "The online narration voice changed. Try again."))
        }
        // Edition clips carry passage coordinates. On-demand model clips
        // report offsets relative to their verified selection window.
        let start = download.window.selection.editionSourceText == nil ? download.window.selection.sourceRange.location : 0
        let range = NSRange(location: start + clip.range.location, length: clip.range.length)
        download.fetchedThrough = NSMaxRange(range)
        download.clips.append((clip, range))
        if download === active { playNext() }
    }

    private func considerLookahead() {
        guard !paused, let active, active.finished, active.error == nil, player != nil,
              active.fetchedThrough > active.window.selection.sourceRange.location,
              lookahead == nil, prepared == nil, let nextWindow, let client, let voice else { return }
        lookahead = Task { [weak self, weak active] in
            guard let self, let active else { return }
            // Leave one verified window in reserve. A faster speed reduces the
            // remaining wall-clock listening time and moves preparation earlier.
            while let player, self.active === active, !Task.isCancelled {
                let queued = active.clips.reduce(0) { $0 + ($1.audio.durationSeconds ?? 0) }
                if (max(0, player.duration - player.currentTime) + queued) / speed <= 45 { break }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            guard self.active === active, !paused, !Task.isCancelled else { return }
            let next = await nextWindow(active.fetchedThrough)
            guard self.active === active, !paused, !Task.isCancelled else { return }
            lookahead = nil
            guard let next, next.isCurrent() else { return }
            prepared = download(next, using: client, voice: voice)
        }
    }

    private func playNext() {
        guard let active, let receive, player == nil, !paused else { return }
        guard active.window.isCurrent() else {
            fail(Self.sourceChanged())
            return
        }
        guard !active.clips.isEmpty else {
            if !active.finished {
                receive(.preparing)
            } else if let error = active.error {
                fail(error)
            } else {
                receive(.finishedWindow(playedThrough))
            }
            return
        }
        let (clip, range) = active.clips.removeFirst()
        do {
            let next = try AVAudioPlayer(data: clip.bytes)
            next.delegate = self
            next.enableRate = true
            next.rate = Float(speed)
            if playedThrough > range.location,
               let timing = clip.timings.first(where: { NSMaxRange($0.range) > playedThrough }),
               timing.startTime < next.duration {
                next.currentTime = timing.startTime
            }
            guard next.prepareToPlay(), next.play() else {
                throw LibraryError.invalid(String(localized: "The online audio could not play."))
            }
            player = next
            playingClip = clip
            activeClipEnd = NSMaxRange(range)
            receive(.started(clip, range))
            monitorTiming()
            considerLookahead()
        } catch {
            fail(error)
        }
    }

    private func monitorTiming() {
        guard playingClip?.timings.isEmpty == false else { return }
        publishTiming()
        timingTask?.cancel()
        timingTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                guard let self else { return }
                self.publishTiming()
            }
        }
    }

    private func publishTiming() {
        guard let player, let clip = playingClip, active?.window.isCurrent() == true,
              let timing = clip.timings.last(where: { $0.startTime <= player.currentTime }),
              timing.range != timingRange else { return }
        timingRange = timing.range
        receive?(.timed(clip, timing))
    }

    private func clearTiming() {
        timingTask?.cancel()
        timingTask = nil
        timingRange = nil
        playingClip = nil
    }

    private func fail(_ error: any Error) {
        let receive = self.receive
        stop()
        receive?(.failed(error))
    }

    private static func sourceChanged() -> LibraryError {
        .invalid(String(localized: "The source changed while preparing online audio."))
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player, let active, let end = activeClipEnd else { return }
            guard active.window.isCurrent() else {
                fail(Self.sourceChanged())
                return
            }
            guard flag else {
                fail(LibraryError.invalid(String(localized: "The online audio could not play.")))
                return
            }
            self.player = nil
            activeClipEnd = nil
            clearTiming()
            playedThrough = end
            receive?(.finishedClip(end))
            playNext()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            fail(error ?? LibraryError.invalid(String(localized: "The online audio could not play.")))
        }
    }
}

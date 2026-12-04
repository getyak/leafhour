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

    func localAudioRange(start: Int, limit: Int = 200) -> NSRange {
        let remaining = NSRange(location: start, length: text.length - start)
        let first = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, range: remaining)
        guard first.location != NSNotFound else { return remaining }
        let cap = min(first.location + limit, text.length)
        guard cap < text.length else { return NSRange(location: start, length: cap - start) }
        let boundary = text.rangeOfComposedCharacterSequence(at: cap)
        let end = max(start, boundary.location)
        let searchStart = min(first.location + limit / 3, end)
        let search = NSRange(location: searchStart, length: end - searchStart)
        for separators in [CharacterSet(charactersIn: ".!?。！？\n"), .whitespacesAndNewlines] {
            let separator = text.rangeOfCharacter(from: separators, options: .backwards, range: search)
            if separator.location != NSNotFound {
                return NSRange(location: start, length: NSMaxRange(separator) - start)
            }
        }
        return NSRange(location: start, length: (end == start ? NSMaxRange(boundary) : end) - start)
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
        case started(Clip)
        case timed(Clip, NaturalNarrationTiming)
        case finishedClip(Int)
        case finishedWindow(Int)
        case failed(any Error)
    }

    struct Clip: Sendable {
        let bytes: Data
        let range: NSRange
        let text: String
        var durationSeconds: Double?
        var timings: [NaturalNarrationTiming] = []
        var isOfflineEditionFallback = false
    }

    struct Window {
        struct Key: Equatable {
            let playbackID: UUID
            let chapterID: String
            let passageID: String
            let layer: String
            let sourceFingerprint: String
            let range: NSRange
        }

        let key: Key
        let isCurrent: @MainActor () -> Bool
        let next: @MainActor (Int) async -> Window?
        let load: @MainActor (@escaping @MainActor @Sendable (Clip) throws -> Void) async throws -> Void
    }

    private final class Download {
        let window: Window
        var clips: [Clip] = []
        var fetchedThrough: Int
        var finished = false
        var error: (any Error)?
        var task: Task<Void, Never>?

        init(_ window: Window) {
            self.window = window
            fetchedThrough = window.key.range.location
        }

        func cancel() {
            task?.cancel()
            task = nil
            finished = true
        }
    }

    private var serialDownload: Task<Void, Never>?
    private var active: Download?
    private var prepared: [Download] = []
    private var lookahead: Task<Void, Never>?
    private var lookaheadExhausted = false
    private var receive: (@MainActor (Event) -> Void)?
    private var player: AVAudioPlayer?
    private var playingClip: Clip?
    private var timingTask: Task<Void, Never>?
    private var timingRange: NSRange?
    private var activeClipEnd: Int?
    private var playedThrough = 0
    private var paused = false
    private var speed = 1.0
    private let upcomingClipTarget = 5
    private let bufferSecondsTarget = 90.0

    func start(_ window: Window, speed: Double, receive: @escaping @MainActor (Event) -> Void) {
        let ready: Download?
        if let first = prepared.first, first.window.key == window.key, first.window.isCurrent(), first.error == nil {
            ready = prepared.removeFirst()
            lookahead?.cancel()
            lookahead = nil
            lookaheadExhausted = false
        } else {
            discardLookahead()
            ready = nil
        }
        active?.cancel()
        clearTiming()
        player?.stop()
        player = nil
        activeClipEnd = nil
        self.receive = receive
        self.speed = speed
        paused = false
        playedThrough = window.key.range.location
        active = ready ?? download(window)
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
            else { fail(LibraryError.invalid(String(localized: "The listening audio could not play."))) }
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
        for download in prepared { download.cancel() }
        prepared.removeAll()
        lookaheadExhausted = false
    }

    private func download(_ window: Window) -> Download {
        let result = Download(window)
        let preceding = serialDownload
        let task = Task { [weak self, weak result] in
            // The shared client releases its per-account request slot after cancellation reconciliation.
            await preceding?.value
            guard let self, let result, !Task.isCancelled else { return }
            do {
                guard window.isCurrent() else { throw Self.sourceChanged() }
                try await window.load { [weak self, weak result] clip in
                    guard let self, let result else { throw CancellationError() }
                    try enqueue(clip, into: result)
                }
            } catch {
                guard !Task.isCancelled else { return }
                result.error = error
            }
            guard !Task.isCancelled else { return }
            result.task = nil
            result.finished = true
            if self.active === result { self.playNext() }
            self.considerLookahead()
        }
        result.task = task
        serialDownload = task
        return result
    }

    private func enqueue(_ clip: Clip, into download: Download) throws {
        guard !Task.isCancelled, download === active || prepared.contains(where: { $0 === download }) else {
            throw CancellationError()
        }
        guard download.window.isCurrent() else { throw Self.sourceChanged() }
        download.fetchedThrough = NSMaxRange(clip.range)
        download.clips.append(clip)
        if download === active { playNext() }
    }

    private func considerLookahead() {
        guard !paused, let active, player != nil, lookahead == nil, !lookaheadExhausted else { return }
        let tail = prepared.last ?? active
        guard tail.finished, tail.error == nil, tail.window.isCurrent(),
              tail.fetchedThrough > tail.window.key.range.location else { return }
        let futureClips = prepared.flatMap(\.clips)
        guard active.clips.count + futureClips.count < upcomingClipTarget else { return }
        let futureSeconds = futureClips.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        lookahead = Task { [weak self, weak active] in
            guard let self, let active else { return }
            // Refill from the last verified window. Long clips already provide
            // a reserve, measured at the rate the listener is using.
            while let player, self.active === active, !Task.isCancelled {
                let queued = active.clips.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                let remaining = max(0, player.duration - player.currentTime) + queued + futureSeconds
                if remaining / speed <= bufferSecondsTarget { break }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            guard self.active === active, !paused, !Task.isCancelled else { return }
            let next = await tail.window.next(tail.fetchedThrough)
            guard self.active === active, !paused, !Task.isCancelled else { return }
            lookahead = nil
            guard tail.window.isCurrent(), let next, next.isCurrent() else {
                lookaheadExhausted = true
                return
            }
            prepared.append(download(next))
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
        let clip = active.clips.removeFirst()
        let range = clip.range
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
                throw LibraryError.invalid(String(localized: "The listening audio could not play."))
            }
            player = next
            playingClip = clip
            activeClipEnd = NSMaxRange(range)
            receive(.started(clip))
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
        .invalid(String(localized: "The source changed while preparing listening audio."))
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player, let active, let end = activeClipEnd else { return }
            guard active.window.isCurrent() else {
                fail(Self.sourceChanged())
                return
            }
            guard flag else {
                fail(LibraryError.invalid(String(localized: "The listening audio could not play.")))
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
            fail(error ?? LibraryError.invalid(String(localized: "The listening audio could not play.")))
        }
    }
}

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
        NaturalNarrationSelection(identity: identity, chapterID: chapterID, passageID: passageID,
                                  sourceRange: NSRange(location: start, length: text.length - start),
                                  expectedText: text as String, nativePlainText: markdown != nil,
                                  editionSourceText: source, targetLanguage: targetLanguage?.rawValue, editionModel: voice.model,
                                  editionVoiceID: voice.editionVoiceID,
                                  sourceFingerprint: fingerprint)
    }
}

@MainActor
final class DesktopBookAudio: NSObject, AVAudioPlayerDelegate {
    enum Event {
        case preparing
        case started(NaturalNarrationClip)
        case finishedClip(Int)
        case finishedWindow(Int)
        case failed(any Error)
    }

    private var task: Task<Void, Never>?
    private var downloadID: UUID?
    private var receive: (@MainActor (Event) -> Void)?
    private var isCurrent: (@MainActor () -> Bool)?
    private var queued: [NaturalNarrationClip] = []
    private var player: AVAudioPlayer?
    private var activeClipEnd: Int?
    private var playedThrough = 0
    private var streamError: (any Error)?
    private var paused = false
    private var speed = 1.0

    func start(_ selection: NaturalNarrationSelection, layer: String, client: CloudLibraryClient, voice: NaturalNarrationVoice,
               speed: Double, isCurrent: @escaping @MainActor () -> Bool, receive: @escaping @MainActor (Event) -> Void) {
        stop()
        self.receive = receive
        self.isCurrent = isCurrent
        self.speed = speed
        playedThrough = selection.sourceRange.location
        let id = UUID()
        downloadID = id
        // Core reconciles cancellation for the preceding request. Wait for it
        // to release the owner gate before starting or seeking to another window.
        let retiring = task
        task = Task { [weak self] in
            await retiring?.value
            guard !Task.isCancelled else { return }
            guard isCurrent() else {
                self?.downloadEnded(id: id, error: Self.sourceChanged())
                return
            }
            do {
                try await client.streamNaturalNarration(selection, voiceID: voice.id, requestID: id, layer: layer) { [weak self] clip in
                    guard try await self?.enqueue(clip, id: id, voice: voice) == true else {
                        throw CancellationError()
                    }
                }
                self?.downloadEnded(id: id)
            } catch {
                self?.downloadEnded(id: id, error: error)
            }
        }
        receive(.preparing)
    }

    func pause() -> Bool {
        guard receive != nil else { return false }
        paused = true
        player?.pause()
        cancelDownload()
        return true
    }

    func resume() -> Bool {
        guard receive != nil else { return false }
        guard isCurrent?() == true else {
            fail(Self.sourceChanged())
            return true
        }
        paused = false
        if let player {
            if !player.play() { fail(LibraryError.invalid(String(localized: "The online audio could not play."))) }
        } else {
            playNext()
        }
        return true
    }

    func setSpeed(_ speed: Double) {
        self.speed = speed
        player?.rate = Float(speed)
    }

    func stop() {
        cancelDownload()
        player?.stop()
        player = nil
        activeClipEnd = nil
        queued.removeAll()
        receive = nil
        isCurrent = nil
        streamError = nil
        paused = false
    }

    private func cancelDownload() {
        downloadID = nil
        task?.cancel()
    }

    private func enqueue(_ clip: NaturalNarrationClip, id: UUID, voice: NaturalNarrationVoice) throws -> Bool {
        guard downloadID == id, !Task.isCancelled else { return false }
        guard isCurrent?() == true else { throw Self.sourceChanged() }
        guard clip.isOfflineEditionFallback || (clip.provider == voice.provider && clip.model == voice.model) else {
            throw LibraryError.invalid(String(localized: "The online narration voice changed. Try again."))
        }
        queued.append(clip)
        playNext()
        return true
    }

    private func downloadEnded(id: UUID, error: (any Error)? = nil) {
        guard downloadID == id else { return }
        downloadID = nil
        streamError = error
        playNext()
    }

    private func playNext() {
        guard let receive, player == nil, !paused else { return }
        guard isCurrent?() == true else {
            fail(Self.sourceChanged())
            return
        }
        guard !queued.isEmpty else {
            if downloadID != nil {
                receive(.preparing)
            } else if let streamError {
                fail(streamError)
            } else {
                self.receive = nil
                isCurrent = nil
                receive(.finishedWindow(playedThrough))
            }
            return
        }
        let clip = queued.removeFirst()
        do {
            let next = try AVAudioPlayer(data: clip.bytes)
            next.delegate = self
            next.enableRate = true
            next.rate = Float(speed)
            guard next.prepareToPlay(), next.play() else {
                throw LibraryError.invalid(String(localized: "The online audio could not play."))
            }
            player = next
            activeClipEnd = NSMaxRange(clip.range)
            receive(.started(clip))
        } catch {
            fail(error)
        }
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
            guard let self, self.player === player, let end = activeClipEnd else { return }
            guard self.isCurrent?() == true else {
                fail(Self.sourceChanged())
                return
            }
            guard flag else {
                fail(LibraryError.invalid(String(localized: "The online audio could not play.")))
                return
            }
            self.player = nil
            activeClipEnd = nil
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

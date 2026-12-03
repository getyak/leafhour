import AVFoundation
import LeafhourCore

protocol NaturalSpeechLoading: Sendable {
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws
}
extension CloudLibraryClient: NaturalSpeechLoading { }

/// Downloaded clips are scheduled ahead on one player timeline. Only actual
/// played-sample callbacks move the reading cursor; no word timing is invented.
@MainActor final class ReaderNaturalSpeechPlayer: NSObject, ReaderSpeechSynthesizing {
    weak var delegate: (any AVSpeechSynthesizerDelegate)?
    var onOutputStateChange: (@MainActor (Bool) -> Void)?
    var onProviderChange: ((String?, String?) -> Void)?
    var onWindowPrepared: ((NaturalNarrationSelection, Int) -> Void)?
    var nextEditionSelection: ((NaturalNarrationSelection, Int, String) -> (selection: NaturalNarrationSelection, layer: String)?)?
    var currentPreparedEnd: Int? { active.flatMap { $0.finished ? $0.receivedRanges.map(NSMaxRange).max() : nil } }
    var playbackRate: Float = 1 { didSet { pitch.rate = min(5, max(0.5, playbackRate)); prepareNextIfPossible() } }
    private(set) var isOutputPlaying = false {
        didSet { if oldValue != isOutputPlaying { onOutputStateChange?(isOutputPlaying) } }
    }
    private(set) var errorNotice: String?
    private(set) var failureStatus: Int?
    private(set) var failureStatusBeforeAudio: Int?
    private(set) var offlineBeforeAudio = false
    private(set) var fallbackSpokenOffset: Int?
    var client: (any NaturalSpeechLoading)?
    var selection: NaturalNarrationSelection?
    var voiceID = "natural-auto"
    var layer = "original"
    private let callbackSynth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private var connectedFormat: AVAudioFormat?
    private var retiredLoad: Task<Void, Never>?
    private var loadTasks: [UUID: Task<Void, Never>] = [:]
    private var generation = UUID()
    private var utterance: AVSpeechUtterance?
    private var active: Window?
    private var preparedWindows: [Window] = []
    private var next: Window? { preparedWindows.first }
    private var lookaheadAllowed = true
    private var refilling = false
    private var lookaheadExhausted = false
    private let maximumBufferedBlocks: Int
    private let maximumBufferedSourceCharacters = 32_000
    private var scheduled: [AudioClip] = []
    private var outputClip: AudioClip?
    private var paused = false
    private var scheduledFrameEnd: AVAudioFramePosition = 0
    private var prefetchMonitor: Task<Void, Never>?

    @MainActor private final class Window {
        let selection: NaturalNarrationSelection
        let voice: String, layer: String
        var usesGemini: Bool { NaturalNarrationVoice.isGemini(voice) }
        var playedLength = 0
        var task: Task<Void, Never>?
        var loadingID = UUID()
        var clips: [AudioClip] = []
        var receivedRanges: Set<NSRange> = []
        var finished = false
        var error: (notice: String, status: Int?, offline: Bool)?
        init(selection: NaturalNarrationSelection, voice: String, layer: String) {
            self.selection = selection; self.voice = voice; self.layer = layer
        }
        func matches(_ other: NaturalNarrationSelection, voice: String, layer: String) -> Bool {
            selection.identity == other.identity && selection.chapterID == other.chapterID
                && selection.passageID == other.passageID && selection.sourceRange == other.sourceRange
                && selection.expectedText == other.expectedText && selection.nativePlainText == other.nativePlainText
                && selection.editionSourceText == other.editionSourceText && selection.targetLanguage == other.targetLanguage
                && selection.editionModel == other.editionModel && selection.editionVoiceID == other.editionVoiceID
                && selection.sourceFingerprint == other.sourceFingerprint
                && self.voice == voice && self.layer == layer
        }
    }
    private final class AudioClip {
        let clip: NaturalNarrationClip
        let file: AVAudioFile
        let url: URL
        var firstSamplePlayed = false
        init(_ clip: NaturalNarrationClip) throws {
            self.clip = clip
            url = FileManager.default.temporaryDirectory.appendingPathComponent("leafhour-natural-" + UUID().uuidString)
                .appendingPathExtension(clip.mimeType == "audio/wav" ? "wav" : "mp3")
            do {
                try clip.bytes.write(to: url, options: .atomic)
                file = try AVAudioFile(forReading: url)
                guard file.length > 1, file.length <= AVAudioFramePosition(UInt32.max) else {
                    throw LibraryError.invalid(L("声音文件尚未完整准备好。"))
                }
            } catch { try? FileManager.default.removeItem(at: url); throw error }
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    init(maximumBufferedBlocks: Int = 480) {
        precondition(maximumBufferedBlocks > 0)
        self.maximumBufferedBlocks = maximumBufferedBlocks
        super.init(); engine.attach(player); engine.attach(pitch)
    }
    deinit { prefetchMonitor?.cancel(); for task in loadTasks.values { task.cancel() } }

    func speak(_ utterance: AVSpeechUtterance) { speak(utterance, continuing: false) }
    func speak(_ utterance: AVSpeechUtterance, continuing: Bool) {
        // Detach the exact prepared window before clearing any old playback.
        // An in-progress request keeps its original identity on adoption.
        let allowsLookahead = continuing ? lookaheadAllowed : true
        let prepared = continuing && self.utterance == nil && scheduled.isEmpty
            ? next.flatMap { window in selection.flatMap { window.matches($0, voice: voiceID, layer: layer) ? window : nil } } : nil
        if prepared != nil { prefetchMonitor?.cancel(); prefetchMonitor = nil; preparedWindows.removeFirst() }
        if let prepared {
            retire(active); active = prepared; paused = false
        } else {
            _ = stopSpeaking(at: .immediate)
        }
        lookaheadAllowed = allowsLookahead
        self.utterance = utterance; errorNotice = nil; failureStatus = nil; failureStatusBeforeAudio = nil; offlineBeforeAudio = false; fallbackSpokenOffset = nil
        guard let client, let selection, selection.expectedText == utterance.speechString else {
            fail(L("请先同步这本书，再使用自然朗读；系统声音可离线使用。")); return
        }
        if active == nil { active = Window(selection: selection, voice: voiceID, layer: layer) }
        guard let active else { return }
        if active.usesGemini, continuing, active.clips.isEmpty, !active.finished {
            failAtGeminiBoundary(active)
            return
        }
        if let error = active.error, !active.usesGemini { fail(error.notice, status: error.status, offline: error.offline); return }
        if active.task == nil, !active.finished, active.error == nil { startLoading(active, client: client) }
        publishPreparedWindow(active)
        scheduleAvailable(); finishIfNeeded()
    }

    /// Seed the next exact window. Verified local successors extend the queue
    /// serially using measured audio duration, without delaying initial output.
    func prepareNext(_ selection: NaturalNarrationSelection, layer requestedLayer: String? = nil) {
        let nextLayer = requestedLayer ?? layer
        guard utterance != nil, !paused, lookaheadAllowed, let active,
              !selection.expectedText.isEmpty, selection.editionSourceText != nil || selection.expectedText.utf16.count <= 1000,
              selection.identity == active.selection.identity,
              active.selection.editionSourceText == nil || (selection.editionSourceText != nil
                && selection.editionModel == active.selection.editionModel && selection.editionVoiceID == active.selection.editionVoiceID) else { return }
        if selection.chapterID == active.selection.chapterID, selection.passageID == active.selection.passageID,
           let fingerprint = active.selection.sourceFingerprint, selection.sourceFingerprint != fingerprint { return }
        if next?.matches(selection, voice: voiceID, layer: nextLayer) != true {
            clearPreparedWindows()
            preparedWindows = [Window(selection: selection, voice: voiceID, layer: nextLayer)]
        }
        prepareNextIfPossible()
    }
    func cancelPreparedNext() { lookaheadAllowed = false; clearPreparedWindows() }

    /// Keep the verified prefix. A changed window also invalidates its queued
    /// successors because their playback order and offsets were derived from it.
    func revalidatePreparedWindows(_ isCurrent: (NaturalNarrationSelection, String) -> Bool) {
        if let stale = preparedWindows.firstIndex(where: { !isCurrent($0.selection, $0.layer) }) {
            retirePreparedWindows(from: stale)
        }
        lookaheadExhausted = false
        prepareNextIfPossible()
    }

    private func retirePreparedWindows(from index: Int) {
        for window in preparedWindows[index...] { retire(window) }
        preparedWindows.removeSubrange(index...)
    }

    private func clearPreparedWindows() {
        prefetchMonitor?.cancel(); prefetchMonitor = nil
        retirePreparedWindows(from: 0)
        refilling = false; lookaheadExhausted = false
    }

    private func startLoading(_ window: Window, client: any NaturalSpeechLoading) {
        let marker = generation, requestID = UUID(), previous = retiredLoad
        retiredLoad = nil; window.loadingID = requestID
        window.task = Task { [weak self] in
            do {
                // Cancelled work must settle first. The client then reconciles
                // its durable unknown request before another paid submission.
                await previous?.value
                try Task.checkCancellation()
                try await client.streamNaturalNarration(window.selection, voiceID: window.voice, requestID: requestID, layer: window.layer) { [weak self] clip in
                    try Task.checkCancellation()
                    try await self?.enqueue(clip, window: window, generation: marker, requestID: requestID)
                }
                guard let self, self.owns(window, generation: marker, requestID: requestID) else { return }
                window.finished = true; window.task = nil; self.loadTasks[requestID] = nil
                if self.active === window {
                    self.publishPreparedWindow(window)
                    self.finishIfNeeded()
                }
                self.prepareNextIfPossible()
            } catch {
                guard let self, self.owns(window, generation: marker, requestID: requestID), !Task.isCancelled else { return }
                window.task = nil; self.loadTasks[requestID] = nil
                let failure = (notice: error.localizedDescription, status: (error as? CloudRequestError)?.status,
                               offline: (error as? URLError)?.code == .notConnectedToInternet)
                window.error = failure
                if self.active === window {
                    if window.usesGemini { self.finishIfNeeded() }
                    else { self.fail(failure.notice, status: failure.status, offline: failure.offline) }
                }
            }
        }
        loadTasks[requestID] = window.task
    }
    private func owns(_ window: Window, generation marker: UUID, requestID: UUID) -> Bool {
        generation == marker && window.loadingID == requestID && (active === window || preparedWindows.contains(where: { $0 === window }))
    }
    private func publishPreparedWindow(_ window: Window) {
        guard active === window, window.finished, window.selection.editionSourceText != nil,
              let end = window.receivedRanges.map(NSMaxRange).max() else { return }
        onWindowPrepared?(window.selection, end)
    }
    /// Remaining duration comes from scheduled samples and decoded files. It
    /// never advances a source anchor or invents per-word playback timestamps.
    var bufferedPlaybackSeconds: Double {
        var seconds = 0.0
        if let format = connectedFormat {
            let played = player.lastRenderTime.flatMap({ player.playerTime(forNodeTime: $0) })?.sampleTime ?? 0
            seconds = max(0, Double(scheduledFrameEnd - played) / format.sampleRate)
        }
        seconds += (active?.clips ?? []).reduce(0) { $0 + Double($1.file.length) / $1.file.processingFormat.sampleRate }
        seconds += preparedWindows.flatMap(\.clips).reduce(0) { $0 + Double($1.file.length) / $1.file.processingFormat.sampleRate }
        return seconds / Double(max(0.5, playbackRate))
    }
    private func prepareNextIfPossible() {
        guard !paused, lookaheadAllowed, utterance != nil, let active, active.finished, active.task == nil, let client else { return }
        let refillThreshold = active.usesGemini ? 45.0 : 120.0
        let bufferTarget = active.usesGemini ? 60.0 : 180.0
        let adaptive = nextEditionSelection != nil && (active.selection.editionSourceText != nil || active.selection.sourceFingerprint != nil)
        if !adaptive {
            guard let next, next.task == nil, !next.finished, next.error == nil else { return }
            if bufferedPlaybackSeconds > refillThreshold { monitorPrefetch(); return }
            prefetchMonitor?.cancel(); prefetchMonitor = nil
            startLoading(next, client: client)
            return
        }
        if bufferedPlaybackSeconds < refillThreshold { refilling = true }
        if bufferedPlaybackSeconds >= bufferTarget { refilling = false }
        if lookaheadExhausted { prefetchMonitor?.cancel(); prefetchMonitor = nil; return }
        monitorPrefetch()
        guard refilling, !preparedWindows.contains(where: { $0.task != nil }),
              !preparedWindows.contains(where: { $0.error != nil }) else { return }
        if let pending = preparedWindows.first(where: { !$0.finished }) {
            guard canPrepare(pending.selection) else { return }
            startLoading(pending, client: client)
            return
        }
        let tail = preparedWindows.last ?? active
        guard tail.finished, let end = sourceEnd(of: tail),
              let successor = nextEditionSelection?(tail.selection, end, tail.layer) else {
            lookaheadExhausted = true; prefetchMonitor?.cancel(); prefetchMonitor = nil; return
        }
        let candidate = successor.selection
        let edition = active.selection.editionSourceText != nil
        guard candidate.identity == active.selection.identity, (candidate.editionSourceText != nil) == edition,
              candidate.editionModel == active.selection.editionModel, candidate.editionVoiceID == active.selection.editionVoiceID,
              edition || (candidate.sourceFingerprint != nil && candidate.expectedText.utf16.count <= 1000),
              !candidate.expectedText.isEmpty, ["original", "literal", "interpretive"].contains(successor.layer),
              !([active] + preparedWindows).contains(where: { $0.matches(candidate, voice: active.voice, layer: successor.layer) }) else {
            lookaheadExhausted = true; return
        }
        if candidate.chapterID == tail.selection.chapterID, candidate.passageID == tail.selection.passageID {
            guard candidate.sourceRange.location == end,
                  (!edition || candidate.expectedText == tail.selection.expectedText),
                  candidate.editionSourceText == tail.selection.editionSourceText,
                  candidate.sourceFingerprint == tail.selection.sourceFingerprint, successor.layer == tail.layer,
                  candidate.targetLanguage == tail.selection.targetLanguage else { lookaheadExhausted = true; return }
        }
        guard canPrepare(candidate) else { return }
        let window = Window(selection: candidate, voice: active.voice, layer: successor.layer)
        preparedWindows.append(window)
        startLoading(window, client: client)
    }
    private func sourceEnd(of window: Window) -> Int? {
        guard let end = window.receivedRanges.map(NSMaxRange).max() else { return nil }
        if window.selection.editionSourceText != nil { return end }
        // Legacy clips are relative to the selected substring. Editions use
        // absolute canonical passage offsets. Do not mix these coordinates.
        guard end == window.selection.expectedText.utf16.count,
              end == window.selection.sourceRange.length else { return nil }
        return NSMaxRange(window.selection.sourceRange)
    }
    private func canPrepare(_ selection: NaturalNarrationSelection) -> Bool {
        let clips = scheduled + (active?.clips ?? []) + preparedWindows.flatMap(\.clips)
        // A server window contains at most twelve 1200-unit blocks. Reserve
        // that upper bound before submission, including a possible block snap.
        let reservedCharacters = min(selection.expectedText.utf16.count, 12 * 1200)
        // Legacy verification accepts at most twenty service clips per request;
        // even a <=1000-unit substring can contain several 200-unit blocks.
        let reservedBlocks = selection.editionSourceText == nil ? 20 : (selection.expectedText.utf16.count <= 1200 ? 1 : 12)
        if selection.editionSourceText == nil, preparedWindows.count >= 12 { return false }
        return clips.count + reservedBlocks <= maximumBufferedBlocks
            && clips.reduce(0, { $0 + $1.clip.text.utf16.count }) + reservedCharacters <= maximumBufferedSourceCharacters
    }
    private func monitorPrefetch() {
        guard prefetchMonitor == nil else { return }
        let marker = generation
        prefetchMonitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, self.generation == marker, self.utterance != nil, !self.paused, self.lookaheadAllowed else { return }
                self.prepareNextIfPossible()
            }
        }
    }
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        generation = UUID(); retire(active); cancelPreparedNext(); active = nil; utterance = nil
        player.stop(); engine.stop(); engine.reset()
        scheduled = []; outputClip = nil; scheduledFrameEnd = 0; paused = false; isOutputPlaying = false
        return true
    }
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        guard utterance != nil else { return false }
        paused = true; player.pause(); engine.pause(); isOutputPlaying = false
        retire(active)
        lookaheadAllowed = false
        prefetchMonitor?.cancel(); prefetchMonitor = nil
        if let unfinished = preparedWindows.firstIndex(where: { !$0.finished }) {
            retirePreparedWindows(from: unfinished)
            lookaheadExhausted = false
        }
        return true
    }
    func continueSpeaking() -> Bool {
        guard utterance != nil, paused else { return false }
        paused = false; lookaheadAllowed = true
        if let active, !active.finished, active.error == nil, active.task == nil, let client { startLoading(active, client: client) }
        do {
            if !scheduled.isEmpty {
                try engine.start(); player.play()
                if let outputClip, outputClip.firstSamplePlayed { publishBoundary(outputClip) }
            }
            scheduleAvailable(); prepareNextIfPossible(); finishIfNeeded()
            return true
        } catch { fail(L("自然朗读暂时无法播放，可切换系统声音继续。")); return false }
    }
    private func enqueue(_ clip: NaturalNarrationClip, window: Window, generation marker: UUID, requestID: UUID) throws {
        guard owns(window, generation: marker, requestID: requestID), !window.receivedRanges.contains(clip.range) else { return }
        let prepared = try AudioClip(clip)
        window.receivedRanges.insert(clip.range); window.clips.append(prepared)
        if active === window { scheduleAvailable() }
    }
    private func scheduleAvailable() {
        guard !paused, let active, utterance != nil else { return }
        do {
            while let item = active.clips.first {
                let format = item.file.processingFormat
                if connectedFormat?.isEqual(format) != true {
                    // A route/provider format change is safe only after the
                    // previous scheduled audio has actually finished.
                    guard scheduled.isEmpty else { break }
                    player.stop(); engine.stop()
                    engine.disconnectNodeOutput(player); engine.disconnectNodeOutput(pitch)
                    engine.connect(player, to: pitch, format: format)
                    engine.connect(pitch, to: engine.mainMixerNode, format: format)
                    connectedFormat = format; scheduledFrameEnd = 0
                }
                if scheduled.isEmpty, let time = player.lastRenderTime.flatMap({ player.playerTime(forNodeTime: $0) }) {
                    scheduledFrameEnd = max(scheduledFrameEnd, time.sampleTime)
                }
                scheduledFrameEnd += item.file.length
                active.clips.removeFirst(); scheduled.append(item)
                let marker = generation
                pitch.rate = playbackRate
                player.scheduleSegment(item.file, startingFrame: 0, frameCount: 1, at: nil, completionCallbackType: .dataPlayedBack) { [weak self, weak item] _ in
                    Task { @MainActor [weak self, weak item] in
                        guard let self, let item, self.generation == marker, self.scheduled.contains(where: { $0 === item }) else { return }
                        item.firstSamplePlayed = true; self.outputClip = item
                        if !self.paused { self.publishBoundary(item) }
                    }
                }
                player.scheduleSegment(item.file, startingFrame: 1, frameCount: AVAudioFrameCount(item.file.length - 1), at: nil, completionCallbackType: .dataPlayedBack) { [weak self, weak item] _ in
                    Task { @MainActor [weak self, weak item] in
                        guard let self, let item, self.generation == marker else { return }
                        if let window = self.active, window.usesGemini {
                            // The output node plays these queued clips in order.
                            // A played-back end also confirms all earlier frames.
                            window.playedLength = max(window.playedLength, NSMaxRange(item.clip.range))
                        }
                        self.scheduled.removeAll { $0 === item }
                        if self.outputClip === item { self.outputClip = nil }
                        if self.scheduled.isEmpty { self.isOutputPlaying = false }
                        if !self.paused { self.scheduleAvailable(); self.finishIfNeeded() }
                    }
                }
            }
            if !scheduled.isEmpty, !player.isPlaying { try engine.start(); player.play() }
        } catch { fail(L("自然朗读音频暂时无法播放，可重试或切换系统声音。")) }
    }
    private func publishBoundary(_ item: AudioClip) {
        guard let utterance else { return }
        isOutputPlaying = true
        onProviderChange?(item.clip.provider, item.clip.model)
        delegate?.speechSynthesizer?(callbackSynth, willSpeakRangeOfSpeechString: item.clip.range, utterance: utterance)
    }
    private func finishIfNeeded() {
        guard let active, active.clips.isEmpty, scheduled.isEmpty, !paused, let utterance else { return }
        if active.usesGemini, active.error != nil || (!active.finished && active.playedLength > 0
            && active.playedLength < active.selection.sourceRange.length) {
            failAtGeminiBoundary(active)
            return
        }
        guard active.finished else { return }
        // Preserve the graph and bounded prepared queue for automatic advance.
        // Manual commands still stop both generation and queued output.
        self.active = nil; self.utterance = nil; outputClip = nil; isOutputPlaying = false
        delegate?.speechSynthesizer?(callbackSynth, didFinish: utterance)
    }
    private func failAtGeminiBoundary(_ window: Window) {
        let offset = window.selection.sourceRange.location + window.playedLength
        fail(window.error?.notice ?? L("自然朗读已中断，可重试或切换系统声音。"),
             status: window.error?.status, fallbackOffset: offset)
    }

    private func fail(_ message: String, status: Int? = nil, fallbackOffset: Int? = nil, offline: Bool = false) {
        guard let utterance else { return }
        let failedBeforeReceivingAudio = active?.receivedRanges.isEmpty == true
        _ = stopSpeaking(at: .immediate)
        errorNotice = message
        failureStatus = status
        fallbackSpokenOffset = fallbackOffset
        failureStatusBeforeAudio = failedBeforeReceivingAudio ? status : nil
        offlineBeforeAudio = failedBeforeReceivingAudio && offline
        delegate?.speechSynthesizer?(callbackSynth, didCancel: utterance)
    }
    private func retire(_ window: Window?) {
        guard let window, let pending = window.task else { return }
        loadTasks[window.loadingID] = nil
        window.loadingID = UUID(); window.task = nil; pending.cancel()
        let previous = retiredLoad
        retiredLoad = Task { await previous?.value; await pending.value }
    }
}

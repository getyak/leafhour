import AVFoundation
import LeafhourCore

protocol NaturalSpeechLoading: Sendable {
    func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID, layer: String,
                                onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws
}
extension CloudLibraryClient: NaturalSpeechLoading { }

/// Cloud clips retain real playback boundaries. Providers without alignment do
/// not acquire invented per-word timestamps from text length or a wall clock.
@MainActor final class ReaderNaturalSpeechPlayer: NSObject, ReaderSpeechSynthesizing {
    weak var delegate: (any AVSpeechSynthesizerDelegate)?
    var onOutputStateChange: (@MainActor (Bool) -> Void)?
    var onProviderChange: ((String?, String?) -> Void)?
    var playbackRate: Float = 1 { didSet { pitch.rate = min(5, max(0.5, playbackRate)) } }
    private(set) var isOutputPlaying = false {
        didSet { if oldValue != isOutputPlaying { onOutputStateChange?(isOutputPlaying) } }
    }
    private(set) var errorNotice: String?
    var client: (any NaturalSpeechLoading)?
    var selection: NaturalNarrationSelection?
    var voiceID = "natural-auto"
    var layer = "original"
    private let callbackSynth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private var task: Task<Void, Never>?
    private var retiredLoad: Task<Void, Never>?
    private var generation = UUID()
    private var loadingID = UUID()
    private var receivedRanges: Set<NSRange> = []
    private var reloadOnResume = false
    private var utterance: AVSpeechUtterance?
    private var queue: [NaturalNarrationClip] = []
    private var current: NaturalNarrationClip?
    private var file: AVAudioFile?
    private var fileURL: URL?
    private var paused = false
    private var loadingFinished = false
    private var firstSamplePlayed = false

    override init() {
        super.init(); engine.attach(player); engine.attach(pitch)
    }
    deinit {
        task?.cancel()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
    func speak(_ utterance: AVSpeechUtterance) {
        _ = stopSpeaking(at: .immediate)
        self.utterance = utterance; errorNotice = nil
        guard let client, let selection else { fail("请先同步这本书，再使用自然朗读；系统声音可离线使用。"); return }
        startLoading(client: client, selection: selection)
    }
    private func startLoading(client: any NaturalSpeechLoading, selection: NaturalNarrationSelection) {
        let marker = generation, requestID = UUID(), voice = voiceID, layer = layer
        let previous = retiredLoad; retiredLoad = nil
        loadingID = requestID; reloadOnResume = false
        task = Task { [weak self] in
            do {
                // Retire local work first. The client separately reconciles
                // durable pending requests before any replacement generation.
                await previous?.value
                try Task.checkCancellation()
                try await client.streamNaturalNarration(selection, voiceID: voice, requestID: requestID, layer: layer) { [weak self] clip in
                    try Task.checkCancellation()
                    await self?.enqueue(clip, generation: marker, loadingID: requestID)
                }
                guard let self, self.generation == marker, self.loadingID == requestID else { return }
                self.loadingFinished = true; self.task = nil; self.finishIfNeeded()
            } catch {
                guard let self, self.generation == marker, self.loadingID == requestID, !Task.isCancelled else { return }
                self.fail(error.localizedDescription)
            }
        }
    }
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        generation = UUID(); retirePreparation(); utterance = nil
        player.stop(); engine.stop(); engine.reset()
        queue = []; receivedRanges = []; reloadOnResume = false; current = nil; file = nil; removeFile()
        paused = false; loadingFinished = false; firstSamplePlayed = false; isOutputPlaying = false
        return true
    }
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        guard utterance != nil else { return false }
        paused = true; player.pause(); engine.pause(); isOutputPlaying = false
        if !loadingFinished {
            retirePreparation(); reloadOnResume = true
        }
        return true
    }
    func continueSpeaking() -> Bool {
        guard utterance != nil, paused else { return false }
        paused = false
        if reloadOnResume, let client, let selection { startLoading(client: client, selection: selection) }
        do {
            if current != nil {
                try engine.start(); player.play()
                if firstSamplePlayed { publishCurrentBoundary() }
            } else { startNext() }
            return true
        } catch { fail("自然朗读暂时无法播放，可切换系统声音继续。"); return false }
    }
    private func enqueue(_ clip: NaturalNarrationClip, generation marker: UUID, loadingID requestID: UUID) {
        guard generation == marker, loadingID == requestID, utterance != nil, receivedRanges.insert(clip.range).inserted else { return }
        queue.append(clip)
        if current == nil, !paused { startNext() }
    }
    private func startNext() {
        guard !paused, current == nil, utterance != nil else { return }
        guard !queue.isEmpty else { finishIfNeeded(); return }
        let clip = queue.removeFirst(), marker = generation
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("leafhour-natural-" + UUID().uuidString).appendingPathExtension(clip.mimeType == "audio/wav" ? "wav" : "mp3")
            fileURL = url
            try clip.bytes.write(to: url, options: .atomic)
            let file = try AVAudioFile(forReading: url)
            guard file.length > 1, file.length <= AVAudioFramePosition(UInt32.max) else { throw LibraryError.invalid("声音文件尚未完整准备好。") }
            self.file = file; current = clip; firstSamplePlayed = false
            engine.stop(); engine.disconnectNodeOutput(player); engine.disconnectNodeOutput(pitch)
            engine.connect(player, to: pitch, format: file.processingFormat)
            engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            pitch.rate = playbackRate
            player.scheduleSegment(file, startingFrame: 0, frameCount: 1, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == marker else { return }
                    self.firstSamplePlayed = true
                    if !self.paused { self.publishCurrentBoundary() }
                }
            }
            player.scheduleSegment(file, startingFrame: 1, frameCount: AVAudioFrameCount(file.length - 1), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == marker else { return }
                    self.current = nil; self.file = nil; self.isOutputPlaying = false; self.removeFile()
                    if !self.paused { self.startNext() }
                }
            }
            try engine.start(); player.play()
        } catch { fail("自然朗读音频暂时无法播放，可重试或切换系统声音。") }
    }
    private func publishCurrentBoundary() {
        guard let current, let utterance else { return }
        isOutputPlaying = true
        onProviderChange?(current.provider, current.model)
        delegate?.speechSynthesizer?(callbackSynth, willSpeakRangeOfSpeechString: current.range, utterance: utterance)
    }
    private func finishIfNeeded() {
        guard loadingFinished, queue.isEmpty, current == nil, !paused, let utterance else { return }
        _ = stopSpeaking(at: .immediate)
        delegate?.speechSynthesizer?(callbackSynth, didFinish: utterance)
    }
    private func fail(_ message: String) {
        guard let utterance else { return }
        _ = stopSpeaking(at: .immediate); errorNotice = message
        delegate?.speechSynthesizer?(callbackSynth, didCancel: utterance)
    }
    private func removeFile() {
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
    }
    private func retirePreparation() {
        loadingID = UUID()
        guard let pending = task else { return }
        task = nil; pending.cancel()
        let previous = retiredLoad
        retiredLoad = Task { await previous?.value; await pending.value }
    }
}

import AVFoundation
import Speech
import Observation
import LeafhourCore
import UIKit

struct ChatRecordedVoice: Codable {
    let id: UUID
    let url: URL
    let durationMs: Int
    let transcript: String
    var transcription: ChatVoiceTranscription? = nil
    var ownerID: String? = nil
}

/// Session retirement belongs to the latest explicit Chat audio intent.
/// A late Speech callback must never deactivate a newer microphone or player.
@MainActor final class ChatAudioSessionLease {
    private final class Owner {
        weak var lease: ChatAudioSessionLease?
        init(_ lease: ChatAudioSessionLease) { self.lease = lease }
    }
    private static var owners: [ObjectIdentifier: Owner] = [:]
    private static var intents: [ObjectIdentifier: UInt] = [:]
    private let session: any ReaderSpeechAudioSession
    private let readerGeneration: UInt
    let intentRevision: UInt
    private var released = false
    private let onSuperseded: (() -> Void)?
    init(session: any ReaderSpeechAudioSession = AVAudioSession.sharedInstance(), onSuperseded: (() -> Void)? = nil) {
        self.session = session
        self.onSuperseded = onSuperseded
        ReaderSpeech.prepareExternalAudio(session)
        readerGeneration = ReaderSpeech.audioGeneration(for: session)
        let key = ObjectIdentifier(session)
        Self.intents[key, default: 0] &+= 1
        intentRevision = Self.intents[key]!
        let previous = Self.owners[key]?.lease
        Self.owners[key] = Owner(self)
        previous?.onSuperseded?()
    }
    static func interruptNarration(_ session: any ReaderSpeechAudioSession) {
        owners[ObjectIdentifier(session)]?.lease?.onSuperseded?()
    }
    var isCurrent: Bool { !released && Self.owners[ObjectIdentifier(session)]?.lease === self && readerGeneration == ReaderSpeech.audioGeneration(for: session) }
    static func hasOwner(_ session: any ReaderSpeechAudioSession) -> Bool { owners[ObjectIdentifier(session)]?.lease?.isCurrent == true }
    static func latestIntent(for session: any ReaderSpeechAudioSession) -> UInt { intents[ObjectIdentifier(session)] ?? 0 }
    func activate(category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions) throws {
        guard isCurrent else { throw CancellationError() }
        try session.setCategory(category, mode: mode, options: options)
        guard isCurrent else { throw CancellationError() }
        try session.setActive(true, options: [])
    }
    func release() {
        guard !released else { return }; released = true
        let key = ObjectIdentifier(session)
        guard Self.owners[key]?.lease === self else { return }
        Self.owners[key] = nil
        guard readerGeneration == ReaderSpeech.audioGeneration(for: session) else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Keep the original locally and stream a bounded PCM derivative during
/// capture. Signed-in recordings never use the Apple provisional transcript.
@MainActor @Observable
final class ChatSpeechRecorder {
    private(set) var recording = false
    private(set) var preparing = false
    private(set) var finishing = false
    private(set) var transcript = ""
    private(set) var inputLevel: Double = 0
    private(set) var startedAt: Date?
    private(set) var audioIntentRevision: UInt?
    var error: String?
    var isActive: Bool { recording || preparing || finishing }
    var needsCaptureRecovery: Bool { recording && engine?.isRunning != true }
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var identity = UUID()
    @ObservationIgnored private var composition = ChatVoiceComposition()
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var finalizer: VoiceRecognitionFinalizer?
    @ObservationIgnored private var inputMeter: VoiceInputLevelMeter?
    @ObservationIgnored private var audioLease: ChatAudioSessionLease?
    @ObservationIgnored private var update: ((String) -> Void)?
    @ObservationIgnored private var originalDraft = ""
    @ObservationIgnored private var cloudRecognitionExpected = false
    @ObservationIgnored private var liveAudio: ChatLiveVoiceAudio?
    @ObservationIgnored private var liveTask: Task<ChatLiveVoiceOutcome, Never>?
    @ObservationIgnored private var recordingOwnerID: String?
    private(set) var liveTranscribing = false
    @ObservationIgnored private var applicationActive = UIApplication.shared.applicationState == .active
    @ObservationIgnored private var applicationBackground = UIApplication.shared.applicationState == .background
    @ObservationIgnored private var foregroundWaiter: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []

    init() {
        // A recorder can also be used by the ordinary Chat composer, without a
        // ReaderQuickCapture owner forwarding scene changes.
        for name in [UIApplication.willResignActiveNotification, UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification] {
            lifecycleObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if notification.name == UIApplication.willResignActiveNotification {
                        self.applicationStateChanged(active: false, background: false)
                    } else {
                        let state = UIApplication.shared.applicationState
                        self.applicationStateChanged(active: state == .active, background: state == .background)
                    }
                }
            })
        }
    }
    deinit { lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) } }

    func applicationStateChanged(active: Bool, background: Bool) {
        applicationActive = active && !background; applicationBackground = background
        if background && preparing { _ = cancel(); return }
        if !applicationActive && (recording || finishing) { liveAudio?.discard(); liveTask?.cancel() }
        if applicationActive {
            let waiter = foregroundWaiter; foregroundWaiter = nil
            waiter?.resume(returning: true)
        }
    }

    private func awaitForeground(marker: UUID) async -> Bool {
        guard identity == marker, audioLease?.isCurrent == true, !applicationBackground else { return false }
        // Read the platform state too: permission can return before SwiftUI's
        // scene notification has propagated to the capture owner.
        if applicationActive && UIApplication.shared.applicationState == .active { return true }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard identity == marker, !Task.isCancelled else { continuation.resume(returning: false); return }
                foregroundWaiter = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.identity == marker else { return }
                _ = self.cancel()
            }
        }
    }

    func start(draft: String, update: @escaping (String) -> Void) async {
        await start(draft: draft, contextualStrings: [], update: update)
    }

    func start(draft: String, contextualStrings: [String], update: @escaping (String) -> Void) async {
        await start(draft: draft, contextualStrings: contextualStrings, cloud: nil, update: update)
    }

    func start(draft: String, contextualStrings: [String], cloud: CloudLibraryClient?, update: @escaping (String) -> Void) async {
        await start(draft: draft, contextualStrings: contextualStrings, cloud: cloud, ownerID: nil, update: update)
    }

    func start(draft: String, contextualStrings: [String], cloud: CloudLibraryClient?, ownerID: String?, update: @escaping (String) -> Void) async {
        guard !isActive, !applicationBackground, UIApplication.shared.applicationState != .background else { return }
        let marker = UUID(); identity = marker; preparing = true; error = nil; transcript = ""; startedAt = nil; inputLevel = 0
        audioLease = ChatAudioSessionLease()
        audioIntentRevision = audioLease?.intentRevision
        NotificationCenter.default.post(name: .leafhourChatMicrophoneWillStart, object: nil)
        composition.begin(draft: draft); self.update = update; originalDraft = draft
        // Capture never waits on a provider connection or Speech permission.
        cloudRecognitionExpected = cloud != nil
        recordingOwnerID = ownerID
        let authorization = SFSpeechRecognizer.authorizationStatus()
        let permitted = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard identity == marker else { return }
        guard !Task.isCancelled else { _ = cancel(); return }
        guard audioLease?.isCurrent == true else { _ = cancel(); return }
        guard permitted else { fail(L("请在系统设置中允许使用麦克风，仍可继续打字。"), marker: marker); return }
        guard await awaitForeground(marker: marker), identity == marker else {
            if identity == marker { _ = cancel() }
            return
        }
        guard !Task.isCancelled, !applicationBackground, applicationActive,
              UIApplication.shared.applicationState == .active, audioLease?.isCurrent == true else {
            if identity == marker { _ = cancel() }
            return
        }
        // Locale.current may be en-SG while the user's effective App language
        // is Chinese. Locale.preferredLanguages also respects per-App overrides.
        let recognizer = cloud == nil && authorization == .authorized ? Self.localRecognizer() : nil
        do {
            guard identity == marker, preparing, applicationActive, !applicationBackground,
                  UIApplication.shared.applicationState == .active else { throw CancellationError() }
            try audioLease?.activate(category: .playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
            let engine = AVAudioEngine(), request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true; request.addsPunctuation = true
            request.requiresOnDeviceRecognition = true
            request.taskHint = .dictation
            request.contextualStrings = VoiceRecognitionSettings.contextualStrings(contextualStrings)
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw LibraryError.invalid(L("麦克风暂不可用。")) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("leafhour-voice-" + marker.uuidString + ".caf")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let meter = VoiceInputLevelMeter(), finalizer = VoiceRecognitionFinalizer()
            let previewRequest = recognizer?.isAvailable == true && recognizer?.supportsOnDeviceRecognition == true ? request : nil
            let liveAudio = cloud != nil && ownerID != nil ? ChatLiveVoiceAudio(input: format) : nil
            self.engine = engine; self.request = previewRequest; self.file = file; self.url = url
            self.inputMeter = meter; self.finalizer = finalizer
            self.liveAudio = liveAudio
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                previewRequest?.append(buffer)
                do {
                    try file.write(from: buffer)
                    liveAudio?.append(buffer)
                }
                catch { Task { @MainActor [weak self] in self?.fail(L("录音未能保存，已识别文字留在草稿中，尚未发送。"), marker: marker) } }
                if let level = meter.sample(rootMeanSquare: Self.rootMeanSquare(buffer), at: ProcessInfo.processInfo.systemUptime) {
                    Task { @MainActor [weak self] in
                        guard let self, self.identity == marker, self.recording else { return }
                        self.inputLevel = level
                    }
                }
            }
            engine.prepare()
            guard identity == marker, audioLease?.isCurrent == true, applicationActive, !applicationBackground,
                  UIApplication.shared.applicationState == .active else { throw CancellationError() }
            try engine.start()
            started = Date(); startedAt = started; preparing = false; recording = true
            if let liveAudio, let cloud, let ownerID {
                liveTask = Task { [weak self] in
                    let outcome = await liveAudio.transcribe(cloud: cloud, ownerID: ownerID) { [weak self] text in
                        guard let self, self.identity == marker, self.recording || self.finishing else { return }
                        self.liveTranscribing = true
                        guard let text else { return }
                        self.transcript = text
                        self.update?(self.composition.transcribe(text))
                    }
                    if let self, self.identity == marker {
                        self.liveTranscribing = false
                        if self.recording, outcome.interrupted {
                            self.error = L("文字识别暂时中断，录音仍在继续。")
                        }
                    }
                    return outcome
                }
            }
            if let previewRequest, let recognizer {
                task = recognizer.recognitionTask(with: previewRequest) { [weak self] result, failure in
                    Task { @MainActor in
                        guard let self, self.identity == marker else { return }
                        if let result {
                            self.transcript = result.bestTranscription.formattedString
                            self.update?(self.composition.transcribe(self.transcript))
                        }
                        if result?.isFinal == true || failure != nil {
                            finalizer.complete()
                            if failure != nil && self.recording { self.error = L("文字识别暂时中断，录音仍在继续。") }
                        }
                    }
                }
            } else {
                finalizer.complete()
            }
        } catch is CancellationError { if identity == marker { _ = cancel() } }
        catch { fail(error.localizedDescription, marker: marker) }
    }

    func finish() async throws -> ChatRecordedVoice {
        guard recording, let url else { throw LibraryError.invalid(L("录音尚未准备好。")) }
        let marker = identity, duration = max(1, Int(Date().timeIntervalSince(started) * 1000))
        let capturedLiveTask = liveTask, capturedLiveAudio = liveAudio
        recording = false; finishing = true
        stopCapture(); request?.endAudio(); task?.finish()
        liveAudio?.closeInput()
        if cloudRecognitionExpected { finalizer?.complete(); releaseAudio() }
        do { try await finalizer?.wait() }
        catch {
            if identity == marker { _ = cancel() }
            throw error
        }
        guard identity == marker else { throw CancellationError() }
        let liveOutcome = await withTaskCancellationHandler {
            await capturedLiveTask?.value
        } onCancel: {
            capturedLiveAudio?.discard()
            capturedLiveTask?.cancel()
        }
        // A cancelled A may resume after B has begun. It cannot touch B's state.
        guard identity == marker else { throw CancellationError() }
        guard !Task.isCancelled else { _ = cancel(); throw CancellationError() }
        finalizer = nil
        let ownerID = recordingOwnerID
        var transcription = ChatVoiceTranscription(originalDraft: originalDraft, localFinalizationRequired: true)
        switch liveOutcome {
        case .completed(let result):
            if (try? transcription.resolve(result, fallback: originalDraft)) != nil, let text = result.text {
                transcript = text
                _ = composition.transcribe(text)
            } else {
                transcription.markLiveOutcomeUnconfirmed()
            }
        case .unconfirmed: transcription.markLiveOutcomeUnconfirmed()
        case .deferLegacy: transcription.deferTranscriptionUntilRetry()
        case nil, .useLegacy: break
        }
        if !applicationActive && !transcription.canSend && transcription.permitsTranscriptionRetry {
            transcription.deferTranscriptionUntilRetry()
        }
        let draft = composition.finish()
        let savedTranscript = transcription.permitsTranscriptionRetry ? draft : originalDraft
        // Cancelling Speech while releasing its resources can itself schedule a
        // final callback. It no longer owns the composer's draft after handoff.
        identity = UUID(); update = nil
        releaseAudio(); finishing = false; self.url = nil; startedAt = nil
        liveTask = nil; liveAudio = nil; liveTranscribing = false; recordingOwnerID = nil
        return ChatRecordedVoice(id: marker, url: url, durationMs: duration, transcript: savedTranscript, transcription: transcription, ownerID: ownerID)
    }

    @discardableResult func cancel() -> String {
        let draft = composition.cancel(); identity = UUID()
        let waiter = foregroundWaiter; foregroundWaiter = nil; waiter?.resume(returning: false)
        finalizer?.cancel(); finalizer = nil
        liveAudio?.discard(); liveTask?.cancel(); liveTask = nil; liveAudio = nil
        liveTranscribing = false; recordingOwnerID = nil
        stopCapture(); releaseAudio()
        if let url { try? FileManager.default.removeItem(at: url) }; url = nil
        recording = false; preparing = false; finishing = false; update = nil; error = nil; transcript = ""; startedAt = nil
        return draft
    }
    private func fail(_ message: String, marker: UUID) {
        guard identity == marker else { return }
        // System/file failures keep actual recognized words. Only the user's
        // explicit cancellation should restore the pre-recording draft.
        let notify = update, recognized = transcript, recovered = composition.finish()
        _ = cancel()
        transcript = recognized; error = message; notify?(recovered)
    }
    private func stopCapture() {
        inputMeter?.invalidate(); inputMeter = nil; inputLevel = 0
        engine?.stop(); engine?.inputNode.removeTap(onBus: 0); engine = nil; file = nil
    }

    private nonisolated static func rootMeanSquare(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0, buffer.format.channelCount > 0 else { return 0 }
        let frames = Int(buffer.frameLength), channelCount = Int(buffer.format.channelCount), stride = buffer.stride
        var squared = 0.0
        for channel in 0..<channelCount {
            let samples = buffer.format.isInterleaved ? channels[0].advanced(by: channel) : channels[channel]
            for frame in 0..<frames {
                let sample = Double(samples[frame * stride])
                squared += sample * sample
            }
        }
        return sqrt(squared / Double(frames * channelCount))
    }
    private func releaseAudio() {
        task?.cancel(); task = nil; request = nil
        audioLease?.release(); audioLease = nil
    }

    private static func localRecognizer() -> SFSpeechRecognizer? {
        let preferred = [InterfaceLanguage.current().rawValue] + Bundle.main.preferredLocalizations + Locale.preferredLanguages
        guard let locale = VoiceRecognitionSettings.localeIdentifier(preferredLanguages: preferred,
                  supportedIdentifiers: SFSpeechRecognizer.supportedLocales().map(\.identifier), fallbackIdentifier: Locale.current.identifier) else { return nil }
        return SFSpeechRecognizer(locale: Locale(identifier: locale))
    }

    /// Used only after the server explicitly reports that cloud ASR is not
    /// configured. Permission UI can no longer interrupt the original capture.
    static func transcribeRetainedOriginal(_ original: URL) async throws -> String {
        let authorization = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard authorization == .authorized else { throw LibraryError.invalid(L("在线识别未配置，请在系统设置中允许语音识别后重试；原录音已保留。")) }
        guard let recognizer = localRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw LibraryError.invalid(L("本机语音识别暂不可用，原录音已保留；可稍后重试云端转录。"))
        }
        return try await ChatAppleFileTranscription().recognize(original, with: recognizer)
    }
}

private enum ChatLiveVoiceOutcome: Sendable {
    case useLegacy, deferLegacy, completed(CloudChatVoiceTranscription), unconfirmed
    var interrupted: Bool {
        switch self {
        case .deferLegacy, .unconfirmed: return true
        case .useLegacy, .completed: return false
        }
    }
}

/// The audio tap owns no network tasks. Keep at most five seconds of pending
/// PCM and let one consumer await each acknowledgement in sequence.
private final class ChatLiveVoiceAudio: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let output: AVAudioPCMBuffer
    private var pending = Data()
    private var total = 0
    private var closed = false
    private var invalid = false

    init?(input: AVAudioFormat) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { return nil }
        self.converter = converter
        self.output = output
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, !invalid else { return }
        var supplied = false
        convert { _, status in
            guard !supplied else { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
    }

    func closeInput() {
        lock.lock(); defer { lock.unlock() }
        guard !closed, !invalid else { return }
        closed = true
        convert { _, status in status.pointee = .endOfStream; return nil }
    }

    func discard() {
        lock.lock(); defer { lock.unlock() }
        invalid = true
        pending.removeAll()
    }

    private func convert(_ input: @escaping AVAudioConverterInputBlock) {
        var error: NSError?
        let status = converter.convert(to: output, error: &error, withInputFrom: input)
        if status == .error || error != nil { invalid = true; pending.removeAll(); return }
        guard output.frameLength > 0, let samples = output.int16ChannelData else { return }
        let byteCount = Int(output.frameLength) * MemoryLayout<Int16>.size
        guard total <= 3_040_000 - byteCount, pending.count <= 160_000 - byteCount else {
            invalid = true; pending.removeAll(); return
        }
        pending.append(UnsafeRawPointer(samples[0]).assumingMemoryBound(to: UInt8.self), count: byteCount)
        total += byteCount
    }

    private func nextChunk() throws -> (audio: Data, final: Bool)? {
        lock.lock(); defer { lock.unlock() }
        if invalid { throw CancellationError() }
        guard closed || pending.count >= 6_400 else { return nil }
        let count = min(32_000, pending.count)
        let audio = Data(pending.prefix(count))
        pending.removeFirst(count)
        return (audio, closed && pending.isEmpty)
    }

    @MainActor func transcribe(cloud: CloudLibraryClient, ownerID: String, update: (String?) -> Void) async -> ChatLiveVoiceOutcome {
        var admitted: LiveChatVoiceSession?
        var handedOffPCM = false
        defer { discard() }
        do {
            try Task.checkCancellation()
            guard let session = try await cloud.beginLiveChatVoiceTranscription(ownerID: ownerID) else { return .useLegacy }
            admitted = session
            try Task.checkCancellation()
            update(nil)
            while true {
                try Task.checkCancellation()
                guard let chunk = try nextChunk() else {
                    try await Task.sleep(for: .milliseconds(40))
                    continue
                }
                if !chunk.audio.isEmpty {
                    // Once handed to transport, a failed response cannot prove
                    // that the server or provider did not receive the audio.
                    handedOffPCM = true
                }
                let result = try await cloud.sendLiveChatVoiceChunk(chunk.audio, final: chunk.final, session: session)
                try Task.checkCancellation()
                if chunk.final { return .completed(result) }
                if let text = result.text, !text.isEmpty { update(text) }
            }
        } catch {
            if let admitted { Task { await cloud.cancelLiveChatVoiceTranscription(admitted) } }
            return handedOffPCM ? .unconfirmed : .deferLegacy
        }
    }
}

/// File recognition has no microphone/audio-session ownership. Its single
/// continuation retires on final text, failure, timeout or cancellation.
/// Source: https://developer.apple.com/documentation/speech/sfspeechurlrecognitionrequest
@MainActor private final class ChatAppleFileTranscription {
    private var task: SFSpeechRecognitionTask?
    private var waiter: CheckedContinuation<String, Error>?
    private var timeout: Task<Void, Never>?
    func recognize(_ original: URL, with recognizer: SFSpeechRecognizer) async throws -> String {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiter = continuation
                let request = SFSpeechURLRecognitionRequest(url: original)
                request.shouldReportPartialResults = false; request.addsPunctuation = true
                request.requiresOnDeviceRecognition = true; request.taskHint = .dictation
                task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    Task { @MainActor in
                        if let result, result.isFinal {
                            let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                            self?.complete(text.isEmpty ? .failure(LibraryError.invalid(L("未识别到内容，原录音已保留。"))) : .success(text))
                        } else if let error { self?.complete(.failure(error)) }
                    }
                }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(45)) }
                    catch { return }
                    self?.complete(.failure(LibraryError.invalid(L("系统识别尚未完成，原录音已保留，可稍后重试。"))))
                }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.complete(.failure(CancellationError())) } }
    }
    private func complete(_ result: Result<String, Error>) {
        guard let waiter else { return }; self.waiter = nil
        timeout?.cancel(); timeout = nil; task?.cancel(); task = nil
        waiter.resume(with: result)
    }
}

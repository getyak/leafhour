import AVFoundation
import Foundation
import LeafhourCore
import Observation
import Speech

@MainActor @Observable
final class DesktopVoiceDraft {
    enum Phase { case idle, preparing, recording, finishing }

    private(set) var phase: Phase = .idle
    private(set) var error: String?
    var isActive: Bool { phase != .idle }

    @ObservationIgnored private var windowActive = false
    @ObservationIgnored private var captureID: UUID?
    @ObservationIgnored private var transcript = ""
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var finishTimeout: Task<Void, Never>?

    func setWindowActive(_ active: Bool) {
        windowActive = active
        if !active, phase == .recording { stop() }
    }

    func start(willRecord: () -> Void, update: @escaping (String) -> Void) async {
        guard phase == .idle, windowActive else { return }
        let id = UUID()
        captureID = id
        transcript = ""
        error = nil
        phase = .preparing

        let canRecord = await AVCaptureDevice.requestAccess(for: .audio)
        guard captureID == id else { return }
        guard canRecord else {
            fail(String(localized: "Allow microphone access in System Settings to use voice input."))
            return
        }
        let authorization = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard captureID == id else { return }
        guard authorization == .authorized else {
            fail(String(localized: "Allow Speech Recognition in System Settings to use voice input."))
            return
        }
        // A system permission prompt can briefly take focus from the reader.
        if !windowActive { try? await Task.sleep(for: .milliseconds(300)) }
        guard captureID == id else { return }
        guard windowActive, !Task.isCancelled else { cancel(); return }
        guard let recognizer = Self.localRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail(String(localized: "On-device speech recognition is unavailable for the current language."))
            return
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail(String(localized: "The microphone is unavailable."))
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        self.engine = engine
        self.recognizer = recognizer
        self.request = request
        willRecord()
        do {
            try engine.start()
            phase = .recording
            recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let finished = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor [weak self] in
                    guard let self, self.captureID == id else { return }
                    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.transcript = text
                        update(text)
                    }
                    if failed || finished { self.finish(interrupted: failed) }
                }
            }
        } catch {
            fail(String(localized: "The microphone could not start."))
        }
    }

    func stop() {
        guard let id = captureID, phase == .recording else { return }
        phase = .finishing
        stopMicrophone()
        request?.endAudio()
        finishTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.captureID == id else { return }
            self.finish(interrupted: false)
        }
    }

    func cancel() {
        captureID = nil
        finishTimeout?.cancel()
        finishTimeout = nil
        stopMicrophone()
        request = nil
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        transcript = ""
        phase = .idle
    }

    func clearError() { error = nil }

    private func finish(interrupted: Bool) {
        let message: String?
        if interrupted && phase == .recording {
            message = String(localized: "Voice input was interrupted.")
        } else if transcript.isEmpty {
            message = String(localized: "No speech was recognized.")
        } else {
            message = nil
        }
        cancel()
        error = message
    }

    private func fail(_ message: String) {
        cancel()
        error = message
    }

    private func stopMicrophone() {
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }

    private static func localRecognizer() -> SFSpeechRecognizer? {
        let preferred = [InterfaceLanguage.current().rawValue] + Bundle.main.preferredLocalizations + Locale.preferredLanguages
        guard let locale = VoiceRecognitionSettings.localeIdentifier(
            preferredLanguages: preferred,
            supportedIdentifiers: SFSpeechRecognizer.supportedLocales().map(\.identifier),
            fallbackIdentifier: Locale.current.identifier
        ) else { return nil }
        return SFSpeechRecognizer(locale: Locale(identifier: locale))
    }
}

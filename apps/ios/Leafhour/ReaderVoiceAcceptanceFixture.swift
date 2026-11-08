#if DEBUG
import Foundation
import AVFoundation

/// A synthetic recognizer for native gesture/UI verification. It never requests
/// microphone access and cannot activate in the normal development/release app.
@MainActor enum ReaderVoiceAcceptanceFixture {
    static func recorderIfRequested() -> (any ReaderVoiceRecording)? {
        guard Bundle.main.bundleIdentifier == "org.leafhour.reader.voice.testing",
              ProcessInfo.processInfo.arguments.contains("--get317-acceptance"),
              ProcessInfo.processInfo.arguments.contains("--reader-voice-ui") else { return nil }
        return SyntheticReaderVoiceRecorder()
    }
}

@MainActor private final class SyntheticReaderVoiceRecorder: ReaderVoiceRecording {
    private(set) var recording = false
    private(set) var error: String?
    private var identity = UUID()
    private var updates: Task<Void, Never>?
    private var update: ((String) -> Void)?
    private var original: URL?

    func start(draft: String, update: @escaping (String) -> Void) async {
        _ = cancel()
        let marker = identity
        self.update = update
        do {
            try await Task.sleep(for: .milliseconds(100))
            guard marker == identity else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-voice-\(marker).caf")
            let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3_200)!
            buffer.frameLength = 3_200
            if let data = buffer.floatChannelData { data[0].initialize(repeating: 0, count: 3_200) }
            try file.write(from: buffer)
            original = url
            recording = true
            updates = Task { [weak self] in
                if ProcessInfo.processInfo.arguments.contains("--reader-voice-ui-failure") {
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    guard let self, self.identity == marker, self.recording else { return }
                    self.recording = false
                    self.error = "合成验收：录音保存失败，转写草稿尚未发送。"
                    if let original = self.original { try? FileManager.default.removeItem(at: original) }
                    self.original = nil
                    update("合成语音：我想知道这段话的意思，也想对照原文，留下自己的问题。")
                    return
                }
                for words in ["合成语音：我想知道", "合成语音：我想知道这段话的意思。", "合成语音：我想知道这段话的意思，也想对照原文。"] {
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    guard let self, self.identity == marker, self.recording else { return }
                    update(words)
                }
            }
        } catch { if marker == identity { self.error = error.localizedDescription } }
    }

    func finish() async throws -> ChatRecordedVoice {
        guard recording, let original else { throw CancellationError() }
        let marker = identity
        recording = false
        updates?.cancel(); updates = nil
        update?("合成语音：我想知道这段话的意思，也想对照原文。")
        // Keep a visible finalization interval for the explicit cancel UI test.
        try await Task.sleep(for: .seconds(6))
        guard marker == identity else { throw CancellationError() }
        self.original = nil; update = nil
        return ChatRecordedVoice(id: marker, url: original, durationMs: 1_200,
                                 transcript: "合成语音：我想知道这段话的意思，也想对照原文。")
    }

    @discardableResult func cancel() -> String {
        identity = UUID(); recording = false; updates?.cancel(); updates = nil; update = nil
        if let original { try? FileManager.default.removeItem(at: original) }
        original = nil
        return ""
    }
}
#endif

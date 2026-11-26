#if DEBUG
import Foundation
import AVFoundation
import LeafhourCore

/// A synthetic recognizer for native gesture/UI verification. It never requests
/// microphone access and cannot activate in the normal development/release app.
@MainActor enum ReaderVoiceAcceptanceFixture {
    static func recorderIfRequested() -> (any ReaderVoiceRecording)? {
        guard Bundle.main.bundleIdentifier == "org.leafhour.reader.voice.testing",
              ProcessInfo.processInfo.arguments.contains("--get317-acceptance"),
              ProcessInfo.processInfo.arguments.contains("--reader-voice-ui") else { return nil }
        return SyntheticReaderVoiceRecorder()
    }

    static func seedRecovery(in library: OfflineLibrary, identity: CloudBookIdentity, source: URL) async throws -> ChatVoiceReceipt {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000)!
        buffer.frameLength = 16_000
        buffer.floatChannelData?[0].initialize(repeating: 0, count: 16_000)
        try AVAudioFile(forWriting: source, settings: format.settings).write(from: buffer)
        var voices = [ChatVoiceReceipt]()
        for _ in 0..<4 {
            voices.append(try await library.retainChatVoice(source, id: UUID(), ownerID: identity.ownerID, durationMs: 1_000))
        }
        let context = ReaderChatContext(identity: identity, passageID: "c1-p1", chapterTitle: "", original: "")
        let drafts = voices.dropFirst().map { ReaderQuickVoiceDraft(id: $0.id, context: context, voice: $0, text: "", sendAfterRetention: false) }
        struct SavedConversation: Encodable {
            var question = ""
            let quickVoice: ReaderQuickVoiceDraft
            let quickVoiceOutbox: [ReaderQuickVoiceDraft]
        }
        let data = try JSONEncoder().encode(SavedConversation(quickVoice: drafts[0], quickVoiceOutbox: Array(drafts.dropFirst())))
        try await library.saveConversationDraft(data, bookID: identity.bookID, ownerID: identity.ownerID)
        return voices[0]
    }
}

@MainActor private final class SyntheticReaderVoiceRecorder: ReaderVoiceRecording {
    private(set) var recording = false
    var liveTranscribing: Bool { recording }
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
        // Exercise asynchronous final recognition after the reader bar closes.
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

import Foundation
import Observation
import UIKit
import LeafhourCore

@MainActor protocol ReaderVoiceRecording: AnyObject {
    var recording: Bool { get }
    var error: String? { get }
    var recognitionNotice: String? { get }
    var liveTranscribing: Bool { get }
    var inputLevel: Double { get }
    var audioIntentRevision: UInt? { get }
    func start(draft: String, update: @escaping (String) -> Void) async
    func start(draft: String, contextualStrings: [String], update: @escaping (String) -> Void) async
    func start(draft: String, contextualStrings: [String], cloud: CloudLibraryClient?, update: @escaping (String) -> Void) async
    func start(draft: String, contextualStrings: [String], cloud: CloudLibraryClient?, ownerID: String?, update: @escaping (String) -> Void) async
    func applicationStateChanged(active: Bool, background: Bool)
    func finish() async throws -> ChatRecordedVoice
    @discardableResult func cancel() -> String
}
extension ReaderVoiceRecording { var audioIntentRevision: UInt? { nil } }

extension ReaderVoiceRecording {
    var inputLevel: Double { 0 }
    var recognitionNotice: String? { error }
    var liveTranscribing: Bool { false }
    func applicationStateChanged(active: Bool, background: Bool) { }
    func start(draft: String, contextualStrings: [String], update: @escaping (String) -> Void) async {
        await start(draft: draft, update: update)
    }
    func start(draft: String, contextualStrings: [String], cloud: CloudLibraryClient?, update: @escaping (String) -> Void) async {
        await start(draft: draft, contextualStrings: contextualStrings, update: update)
    }
    func start(draft: String, contextualStrings: [String], cloud: CloudLibraryClient?, ownerID: String?, update: @escaping (String) -> Void) async {
        await start(draft: draft, contextualStrings: contextualStrings, cloud: cloud, update: update)
    }
}

extension ChatSpeechRecorder: ReaderVoiceRecording { }

/// Owns capture independently of a chat view. A release during permission UI
/// invalidates both our callback and the recorder's pending authorization.
@MainActor @Observable final class ReaderQuickCapture {
    enum Phase { case idle, preparing, recording, finishing }
    enum EntryMode { case held, latched }
    private(set) var phase = Phase.idle
    private(set) var entryMode = EntryMode.held
    private(set) var finishingSendIntent: Bool?
    private(set) var transcript = ""
    private(set) var error: String?
    private(set) var cancellationArmed = false
    private(set) var startedAt: Date?
    private(set) var isPressed = false
    var isCapturing: Bool { phase == .preparing || phase == .recording }
    var canBegin: Bool { phase == .idle }
    var inputLevel: Double { phase == .recording ? recorder.inputLevel : 0 }
    var liveTranscribing: Bool { phase == .recording && recorder.liveTranscribing }
    var recognitionNotice: String? { phase == .recording || phase == .finishing ? recorder.recognitionNotice : nil }
    @ObservationIgnored private let recorder: any ReaderVoiceRecording
    @ObservationIgnored private var intentBeforeStart: UInt?
    var audioIntentRevision: UInt? {
        guard let current = recorder.audioIntentRevision, current != intentBeforeStart else { return nil }
        return current
    }
    @ObservationIgnored private var identity = UUID()
    @ObservationIgnored private var applicationActive = true
    @ObservationIgnored private var applicationBackground = false
    @ObservationIgnored private var transferredOriginals = Set<URL>()
    @ObservationIgnored private var completion: ((ChatRecordedVoice, Bool) async -> Void)?
    init(recorder: (any ReaderVoiceRecording)? = nil) {
        if let recorder { self.recorder = recorder }
        else {
            #if DEBUG
            self.recorder = ReaderVoiceAcceptanceFixture.recorderIfRequested() ?? ChatSpeechRecorder()
            #else
            self.recorder = ChatSpeechRecorder()
            #endif
        }
    }

    func start(contextualStrings: [String] = [], cloud: CloudLibraryClient? = nil, ownerID: String? = nil, entryMode: EntryMode = .held, beforeStart: () -> Void = {}, onFinish: @escaping (ChatRecordedVoice, Bool) async -> Void) {
        guard phase == .idle, applicationActive, !applicationBackground else { return }
        let marker = UUID(); identity = marker
        self.entryMode = entryMode; finishingSendIntent = nil
        intentBeforeStart = recorder.audioIntentRevision
        phase = .preparing; error = nil; transcript = ""; completion = onFinish
        cancellationArmed = false; startedAt = nil
        recorder.applicationStateChanged(active: applicationActive, background: applicationBackground)
        beforeStart()
        Task { [self] in
            guard identity == marker, phase == .preparing else { return }
            await recorder.start(draft: "", contextualStrings: VoiceRecognitionSettings.contextualStrings(contextualStrings), cloud: cloud, ownerID: ownerID) { [weak self] text in
                guard let self, self.identity == marker, self.phase != .idle else { return }
                self.transcript = text
                if self.phase != .finishing, !self.recorder.recording, let error = self.recorder.error {
                    self.phase = .idle; self.startedAt = nil; self.cancellationArmed = false
                    self.completion = nil; self.error = error
                }
            }
            guard identity == marker else { return }
            phase = recorder.recording ? .recording : .idle
            startedAt = recorder.recording ? Date() : nil
            if phase == .idle { cancellationArmed = false }
            error = recorder.error
            if phase == .idle { completion = nil }
            else if !applicationActive || applicationBackground { finish(send: false) }
        }
    }
    func finish(send: Bool = true) {
        guard phase == .recording else {
            if phase == .preparing { cancel() }
            return
        }
        guard recorder.recording else {
            phase = .idle; completion = nil; cancellationArmed = false; startedAt = nil
            error = recorder.error ?? "录音已中断，尚未送出，请重试。"
            return
        }
        let marker = identity, callback = completion
        finishingSendIntent = send
        phase = .finishing; completion = nil; cancellationArmed = false
        Task { [self] in
            guard identity == marker, phase == .finishing else { return }
            do {
                let voice = try await recorder.finish()
                guard identity == marker else {
                    // The recorder may complete after its cancellation callback.
                    // Ownership never reached retention, so discard its temp file.
                    if !transferredOriginals.contains(voice.url) { try? FileManager.default.removeItem(at: voice.url) }
                    return
                }
                transcript = voice.transcript
                phase = .idle; startedAt = nil
                transferredOriginals.insert(voice.url)
                await callback?(voice, send)
            } catch {
                if identity == marker { phase = .idle; startedAt = nil; self.error = error.localizedDescription }
            }
        }
    }
    func setCancellationArmed(_ armed: Bool) {
        guard isCapturing else { return }
        cancellationArmed = armed
    }
    func setPressed(_ pressed: Bool) { isPressed = pressed }
    func applicationStateChanged(active: Bool, background: Bool) {
        applicationActive = active; applicationBackground = background
        recorder.applicationStateChanged(active: active, background: background)
        guard !active || background else { return }
        isPressed = false
        if phase == .preparing {
            if background || entryMode == .held { cancel() }
        } else if phase == .recording { finish(send: false) }
        // Explicit finishing already owns its send/retain intent. A scene or
        // source change cannot revoke it while the final words are retained.
    }
    func invalidateSource() {
        isPressed = false
        switch phase {
        case .preparing: cancel()
        case .recording: finish(send: false)
        case .idle, .finishing: break
        }
    }
    /// Filters delayed work carrying the lease captured at notification receipt.
    /// AVAudioSession notifications themselves do not contain a recording epoch.
    func interrupt(audioIntentRevision: UInt?) {
        guard audioIntentRevision == self.audioIntentRevision else { return }
        invalidateSource()
    }
    func reportUnavailable(_ message: String) {
        guard phase == .idle else { return }
        transcript = ""; error = message
    }
    func cancel() {
        // Once idle, the original may already belong to the retention service.
        guard phase != .idle else { return }
        identity = UUID(); completion = nil; _ = recorder.cancel(); phase = .idle; transcript = ""; finishingSendIntent = nil
        cancellationArmed = false; startedAt = nil
    }
    func dismissError() { error = nil }
    func editRecoveredTranscript(_ text: String) {
        guard phase == .idle, error != nil else { return }
        transcript = text
    }
}

/// Value snapshot taken at touch/hold entry, before permission or network awaits.
struct ReaderQuickQuestionContext: Codable {
    var book: LocalBook
    let chapterID: String
    let chapterTitle: String
    let passageID: String
    let original: String
    let quote: SelectedQuote?
    let ownerID: String
    private enum CodingKeys: String, CodingKey { case book, chapterID, chapterTitle, passageID, original, quote, ownerID }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        var identityOnly = book; identityOnly.chapters = []
        try values.encode(identityOnly, forKey: .book)
        try values.encode(chapterID, forKey: .chapterID); try values.encode(chapterTitle, forKey: .chapterTitle)
        try values.encode(passageID, forKey: .passageID); try values.encode(original, forKey: .original)
        try values.encodeIfPresent(quote, forKey: .quote); try values.encode(ownerID, forKey: .ownerID)
    }
    @MainActor init?(session: ReaderSession, quote: SelectedQuote?, ownerID: String? = nil, includeQuote: Bool = true) {
        guard let owner = session.book.cloud?.ownerID ?? ownerID else { return nil }
        guard let passage = ReaderCloudTools.currentPassage(session, selection: quote),
              let chapter = session.book.chapters.first(where: { $0.passages.contains { $0.id == passage.id } }) else { return nil }
        book = session.book; chapterID = chapter.id; chapterTitle = chapter.title
        passageID = passage.id; original = passage.text; self.quote = includeQuote ? quote : nil
        self.ownerID = owner
    }
}

struct ReaderPendingQuickRecording: Codable {
    var recording: ChatRecordedVoice
    var context: ReaderQuickQuestionContext
    // Missing legacy intent is retain-only; recovery must never infer consent
    // to send from the existence of a nonempty transcript.
    var sendAfterRetention: Bool? = nil
}

struct ReaderQuickVoiceDraft: Codable {
    let id: String
    let context: ReaderChatContext
    let voice: ChatVoiceReceipt
    var text: String
    var sendAfterRetention: Bool? = nil
    var transcription: ChatVoiceTranscription? = nil
}

enum ReaderQuickQuestionStatus: Equatable { case idle, pending, ready, attention }

/// The short background allowance is a courtesy for sending/checkpointing, not
/// a promise of unlimited device execution. The original request stays on disk.
@MainActor final class ReaderQuickBackgroundLease {
    private var token = UIBackgroundTaskIdentifier.invalid
    func begin() {
        token = UIApplication.shared.beginBackgroundTask(withName: "Leafhour voice question") { [weak self] in self?.end() }
    }
    func end() {
        guard token != .invalid else { return }
        UIApplication.shared.endBackgroundTask(token); token = .invalid
    }
}

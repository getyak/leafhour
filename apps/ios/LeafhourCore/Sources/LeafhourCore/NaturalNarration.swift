import Foundation
import CryptoKit

public struct NaturalNarrationVoice: Codable, Equatable, Identifiable, Sendable {
    public static let volcengineProvider = "volcengine-seed-tts-3.0"
    public let id: String
    public let label: String
    public let provider: String
    public let model: String
    public let usesBookAudioEdition: Bool?
    public let editionVoiceID: String?
    public let voiceName: String?
    public let languages: [String]?
    public func supports(language: String?) -> Bool {
        guard let language else { return false }
        // Older servers did not publish language capabilities. Preserve their
        // working choices until their advertised metadata becomes available.
        guard let languages else { return true }
        func base(_ value: String) -> String {
            let code = String(value.lowercased().split(separator: "-").first ?? "")
            return code == "nb" ? "no" : code == "tl" ? "fil" : code
        }
        return languages.contains { base($0) == base(language) }
    }
    public var displayLabel: String {
        let name: String
        switch provider {
        case Self.volcengineProvider: return "Seed TTS 3.0"
        case "minimax": name = "MiniMax"
        case "qwen": name = "Qwen"
        case "elevenlabs": name = "ElevenLabs"
        default: return label
        }
        let modelName: String
        switch model {
        case "speech-2.8-hd": modelName = "Speech 2.8 HD"
        case "speech-2.8-turbo": modelName = "Speech 2.8 Turbo"
        case "qwen3-tts-flash": modelName = "Qwen3 TTS Flash"
        case "eleven_v4_turbo": modelName = "Eleven v4 Turbo"
        case "eleven_v4": modelName = "Eleven v4"
        default: modelName = model
        }
        return name + " · " + modelName
    }
    public static func isGemini(_ id: String) -> Bool {
        ["Sulafat", "Charon", "Puck", "Kore"].contains(id)
    }
    public static func isNatural(_ id: String) -> Bool {
        isGemini(id) || ["natural-auto", "natural-qwen", "natural-minimax", "natural-elevenlabs", "natural-seed"].contains(id)
    }
}

public struct NaturalNarrationSelection: Sendable {
    public let identity: CloudBookIdentity
    public let chapterID: String
    public let passageID: String
    /// Offsets belong to server-derived visible text when nativePlainText is set.
    public let sourceRange: NSRange
    public let expectedText: String
    public let nativePlainText: Bool
    /// Full raw source for the selected layer. Present only for standard, stable book editions.
    public let editionSourceText: String?
    public let targetLanguage: String?
    public let editionModel: String?
    public let editionVoiceID: String?
    /// Local immutable layer fingerprint. It is never added to provider input.
    public let sourceFingerprint: String?
    public init(identity: CloudBookIdentity, chapterID: String, passageID: String, sourceRange: NSRange, expectedText: String, nativePlainText: Bool, editionSourceText: String? = nil, targetLanguage: String? = nil, editionModel: String? = nil, editionVoiceID: String? = nil, sourceFingerprint: String? = nil) {
        self.identity = identity; self.chapterID = chapterID; self.passageID = passageID
        self.sourceRange = sourceRange; self.expectedText = expectedText; self.nativePlainText = nativePlainText
        self.editionSourceText = editionSourceText; self.targetLanguage = targetLanguage
        self.editionModel = editionModel; self.editionVoiceID = editionVoiceID
        self.sourceFingerprint = sourceFingerprint
    }
    var path: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return "/api/library/books/" + (identity.bookID.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "/audio/"
    }
    var input: [String: CloudJSON] {
        ["mode": .string("selection"), "contentVersion": .string(identity.contentVersion), "chapterId": .string(chapterID),
         "language": .string("en"), "nativePlainText": .bool(nativePlainText),
         "parts": .array([.object(["passageId": .string(passageID), "start": .number(Double(sourceRange.location)), "end": .number(Double(NSMaxRange(sourceRange)))])])]
    }
}

public struct NaturalNarrationTiming: Sendable {
    /// UTF-16 range in the verified display text for the passage.
    public let range: NSRange
    public let startTime: Double
    public let endTime: Double
}

public struct NaturalNarrationClip: Sendable {
    public let bytes: Data
    public let mimeType: String
    /// Range in the unchanged expected spoken text, not a guessed word timestamp.
    public let range: NSRange
    public let text: String
    public let provider: String?
    public let model: String?
    public let durationSeconds: Double?
    public let timings: [NaturalNarrationTiming]
    /// A verified local copy from an earlier edition, chosen while disconnected.
    public let isOfflineEditionFallback: Bool

    init(bytes: Data, mimeType: String, range: NSRange, text: String, provider: String?, model: String?,
         isOfflineEditionFallback: Bool = false, durationSeconds: Double? = nil, timings: [NaturalNarrationTiming] = []) {
        self.bytes = bytes; self.mimeType = mimeType; self.range = range; self.text = text
        self.provider = provider; self.model = model; self.isOfflineEditionFallback = isOfflineEditionFallback
        self.durationSeconds = durationSeconds
        self.timings = timings
    }
}

extension CloudLibraryClient {
    public func naturalNarrationVoices(identity: CloudBookIdentity) async throws -> [NaturalNarrationVoice] {
        let marker = try readingDownloadGeneration(ownerID: identity.ownerID)
        let selection = NaturalNarrationSelection(identity: identity, chapterID: "", passageID: "", sourceRange: NSRange(location: 0, length: 0), expectedText: "", nativePlainText: false)
        var value: CloudJSON
        do {
            value = try CloudJSON.decode(await data(path: selection.path + "capabilities", ownerID: identity.ownerID))
            try validateReadingDownload(ownerID: identity.ownerID, generation: marker)
            try? bookAudioDownloads.saveCapability(value["bookAudio"], identity: identity)
        } catch {
            try validateReadingDownload(ownerID: identity.ownerID, generation: marker)
            guard (error as NSError).domain == NSURLErrorDomain,
                  let saved = bookAudioDownloads.capabilities(identity: identity).first(where: { $0["available"] == .bool(true) }) else { throw error }
            value = .object(["bookAudio": saved])
        }
        var voices = value["speechAvailable"] == .bool(true)
            ? try JSONDecoder().decode([NaturalNarrationVoice].self, from: JSONEncoder().encode(value["naturalVoices"].array)).filter { NaturalNarrationVoice.isNatural($0.id) } : []
        if value["bookAudio"]["available"] == .bool(true), let model = value["bookAudio"]["model"].string {
            voices.removeAll { $0.id == "natural-auto" }
            let provider = value["bookAudio"]["provider"].string ?? "elevenlabs"
            let languages = provider == NaturalNarrationVoice.volcengineProvider ? nil : voices.first { $0.provider == provider }?.languages
            voices.insert(NaturalNarrationVoice(id: "natural-auto", label: "书籍标准朗读", provider: provider,
                model: model, usesBookAudioEdition: true, editionVoiceID: value["bookAudio"]["voice"].string,
                voiceName: nil, languages: languages), at: 0)
        }
        return voices
    }

    @discardableResult public func cancelNaturalNarration(_ selection: NaturalNarrationSelection, requestID: UUID) async -> NaturalNarrationCancellation {
        do {
            _ = try readingDownloadGeneration(ownerID: selection.identity.ownerID)
            guard let request = try naturalNarrationJournal.pending(ownerID: selection.identity.ownerID),
                  request.requestID == requestID, request.bookID == selection.identity.bookID else { return .unknown }
            return await cancelNaturalNarrationRequest(request, authenticatedOwnerID: selection.identity.ownerID)
        } catch { return .unknown }
    }

    func cancelNaturalNarrationRequest(_ request: NaturalNarrationPendingRequest, authenticatedOwnerID owner: String) async -> NaturalNarrationCancellation {
        do {
            let marker = try readingDownloadGeneration(ownerID: owner)
            guard UUID(uuidString: owner)?.uuidString.lowercased() == request.ownerID else { return .unknown }
            if naturalNarrationOwnersInFlight[request.ownerID] == request.requestID { naturalNarrationRetiredRequests.insert(request.requestID) }
            let receipt = try CloudJSON.decode(await data(path: request.cancellationPath, method: "POST", body: Data("{}".utf8), ownerID: owner))
            try validateReadingDownload(ownerID: owner, generation: marker)
            guard receipt["status"].string == "cancelled", receipt["idempotencyKey"].string == request.requestID.uuidString.lowercased() else { return .unknown }
            // A duplicate acknowledgement may arrive after the first one. It
            // must never remove a newer request installed during the await.
            if try naturalNarrationJournal.pending(ownerID: owner) == request { try naturalNarrationJournal.remove(request) }
            return .confirmed
        } catch { return .unknown }
    }

    public func streamNaturalNarration(_ selection: NaturalNarrationSelection, voiceID: String, requestID: UUID,
                                      layer: String = "original", onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void) async throws {
        if voiceID == "natural-auto", selection.editionSourceText != nil {
            try await streamBookAudioEdition(selection, requestID: requestID, layer: layer, onClip: onClip)
            return
        }
        let owner = selection.identity.ownerID, marker = try readingDownloadGeneration(ownerID: selection.identity.ownerID)
        guard NaturalNarrationVoice.isNatural(voiceID), ["original", "literal", "interpretive"].contains(layer),
              !selection.expectedText.isEmpty, selection.expectedText.utf16.count <= 1200,
              selection.sourceRange.location >= 0, selection.sourceRange.length > 0 else { throw LibraryError.invalid("请选择一小段正文开始自然朗读。") }
        let request = try NaturalNarrationPendingRequest(ownerID: owner, bookID: selection.identity.bookID, requestID: requestID)
        // Hold this gate across all awaits. Taking one pending snapshot alone
        // would let two reentrant streams both submit a paid session.
        guard naturalNarrationOwnersInFlight[request.ownerID] == nil else { throw NaturalNarrationRequestJournal.unavailable() }
        naturalNarrationOwnersInFlight[request.ownerID] = requestID
        defer { naturalNarrationOwnersInFlight.removeValue(forKey: request.ownerID); naturalNarrationRetiredRequests.remove(requestID) }
        if let pending = try naturalNarrationJournal.pending(ownerID: owner) {
            guard await cancelNaturalNarrationRequest(pending, authenticatedOwnerID: owner) == .confirmed else { throw NaturalNarrationRequestJournal.unavailable() }
            try validateReadingDownload(ownerID: owner, generation: marker)
        }
        var input = selection.input
        if layer != "original" {
            input["language"] = .string("zh")
            input["variant"] = .string(layer)
            if let target = selection.targetLanguage, target != "zh" { input["targetLanguage"] = .string(target) }
        }
        let prepared = try CloudJSON.decode(await data(path: selection.path + "prepare", method: "POST", body: CloudJSON.encode(input), ownerID: owner))
        try validateReadingDownload(ownerID: owner, generation: marker)
        let expected = prepared["clips"].array
        guard !expected.isEmpty, expected.count <= 20, expected.map({ $0["text"].string ?? "" }).joined() == selection.expectedText else {
            throw LibraryError.invalid("云端正文与当前书页尚未对齐，可切换系统声音继续。")
        }
        var sourceEnd = selection.sourceRange.location
        for clip in expected {
            let length = (clip["text"].string ?? "").utf16.count
            guard clip["passageId"].string == selection.passageID, clip["start"].number == Double(sourceEnd),
                  clip["end"].number == Double(sourceEnd + length) else { throw LibraryError.invalid("自然朗读的出处尚未对齐。") }
            sourceEnd += length
        }
        guard sourceEnd == NSMaxRange(selection.sourceRange) else { throw LibraryError.invalid("自然朗读的选文范围发生变化。") }
        input["voice"] = .string(voiceID); input["idempotencyKey"] = .string(requestID.uuidString.lowercased())
        let submitted = input
        try validateReadingDownload(ownerID: owner, generation: marker)
        try naturalNarrationJournal.record(request)
        try await withTaskCancellationHandler {
            var cancellationRequired = true
            do {
                var value = try CloudJSON.decode(await data(path: selection.path + "sessions", method: "POST", body: CloudJSON.encode(submitted), ownerID: owner))
                var next = 0, lastProgress = Date()
                try validateReadingDownload(ownerID: owner, generation: marker)
                if value["status"].string == "cancelled", value["idempotencyKey"].string == requestID.uuidString.lowercased() {
                    if try naturalNarrationJournal.pending(ownerID: owner) == request { try naturalNarrationJournal.remove(request) }
                    cancellationRequired = false
                    throw CancellationError()
                }
                guard let sessionID = value["id"].string, Self.naturalComponent(sessionID) else { throw LibraryError.invalid("自然朗读回执尚未确认。") }
                while true {
                    try validateReadingDownload(ownerID: owner, generation: marker)
                    guard !naturalNarrationRetiredRequests.contains(requestID) else { throw CancellationError() }
                    guard value["bookId"].string == selection.identity.bookID, value["contentVersion"].string == selection.identity.contentVersion else {
                        throw LibraryError.invalid("书籍版本已变化，请重新选择朗读位置。")
                    }
                    let clips = value["clips"].array
                    guard clips.count == expected.count else { throw LibraryError.invalid("自然朗读范围发生变化。") }
                    for (index, clip) in clips.enumerated() {
                        let original = expected[index]
                        guard ["text", "passageId", "start", "end", "sourceHash", "textRepresentation"].allSatisfy({ clip[$0] == original[$0] }),
                              clip["voice"].string == voiceID else { throw LibraryError.invalid("自然朗读的文字或声音发生变化。") }
                    }
                    while next < clips.count, clips[next]["status"].string == "ready" {
                        let clip = clips[next]
                        guard let id = clip["id"].string, Self.naturalComponent(id),
                              let count = clip["bytes"].number, count >= 1, count <= 4_000_000,
                              let checksum = clip["sha256"].string, checksum.count == 64,
                              let mime = clip["mimeType"].string, ["audio/wav", "audio/mpeg"].contains(mime) else { throw LibraryError.invalid("自然朗读的音频信息无法核对。") }
                        let bytes = try await data(path: selection.path + "clips/" + id, ownerID: owner)
                        try validateReadingDownload(ownerID: owner, generation: marker)
                        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                        guard bytes.count == Int(count), hash == checksum else { throw LibraryError.invalid("自然朗读音频校验失败，请重新开始。") }
                        let location = expected.prefix(next).reduce(0) { $0 + ($1["text"].string ?? "").utf16.count }
                        let text = clip["text"].string ?? ""
                        try await onClip(NaturalNarrationClip(bytes: bytes, mimeType: mime, range: NSRange(location: location, length: text.utf16.count), text: text, provider: clip["provider"].string, model: clip["model"].string))
                        try validateReadingDownload(ownerID: owner, generation: marker)
                        next += 1; lastProgress = Date()
                    }
                    if next == clips.count, value["status"].string == "ready" {
                        guard value["idempotencyKey"].string == requestID.uuidString.lowercased() else { throw LibraryError.invalid("自然朗读的完成回执尚未确认。") }
                        try naturalNarrationJournal.remove(request)
                        cancellationRequired = false
                        return
                    }
                    guard value["status"].string == "generating", Date().timeIntervalSince(lastProgress) < 90 else {
                        throw CloudRequestError(status: 503, message: value["error"]["message"].string ?? "自然朗读尚未准备好，可重试或使用系统声音。")
                    }
                    try await Task.sleep(for: .milliseconds(350))
                    value = try CloudJSON.decode(await data(path: selection.path + "sessions/" + sessionID, ownerID: owner))
                }
            } catch {
                // A separate task can finish the tombstone even when this task is cancelled.
                if cancellationRequired {
                    let cancellation = Task { await self.cancelNaturalNarration(selection, requestID: requestID) }
                    _ = await cancellation.value
                }
                throw error
            }
        } onCancel: {
            Task { await self.cancelNaturalNarration(selection, requestID: requestID) }
        }
    }
    private static func naturalComponent(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 128 && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_")).contains($0) }
    }
}

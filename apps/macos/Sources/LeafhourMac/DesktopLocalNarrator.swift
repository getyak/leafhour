import Foundation
import TTSKit

protocol DesktopLocalSpeechEngine: AnyObject, Sendable {
    var modelFolder: URL? { get }
    var sampleRate: Int { get }
    func synthesize(text: String, voice: String, language: String) async throws -> [Float]
    func unloadModels() async
}

extension TTSKit: DesktopLocalSpeechEngine {
    func synthesize(text: String, voice: String, language: String) async throws -> [Float] {
        try await generate(text: text, voice: voice, language: language,
                           options: GenerationOptions(concurrentWorkerCount: 1)).audio
    }
}

enum DesktopQwenListeningModel: String, CaseIterable, Codable, Sendable {
    case compact, full

    var name: String { self == .compact ? "Qwen3-TTS 0.6B" : "Qwen3-TTS 1.7B" }
    var downloadSize: String { self == .compact ? "~1 GB" : "~2.2 GB" }
    var variant: TTSModelVariant { self == .compact ? .qwen3TTS_0_6b : .qwen3TTS_1_7b }

    static var isSupported: Bool {
        #if arch(arm64)
        if #available(macOS 15.0, *) { return true }
        #endif
        return false
    }
}

enum DesktopLocalListeningVoice: Codable, Hashable, Sendable {
    case qwen(DesktopQwenListeningModel)
    case custom(DesktopCustomListeningVoice)

    var name: String {
        switch self {
        case .qwen(let model): model.name
        case .custom(let settings): settings.model
        }
    }
}

struct DesktopCustomListeningVoice: Codable, Hashable, Sendable {
    let endpoint: URL
    let model: String
    let voice: String

    init(endpoint: String, model: String, voice: String) throws {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, model.utf8.count <= 256, !voice.isEmpty, voice.utf8.count <= 256 else {
            throw DesktopLocalSpeechError.invalidModel
        }
        guard var components = URLComponents(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host?.lowercased(),
              ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.port.map({ (1...65_535).contains($0) }) ?? true else {
            throw DesktopLocalSpeechError.invalidEndpoint
        }
        if host == "localhost" { components.host = "127.0.0.1" }
        if components.path.isEmpty || components.path == "/" { components.path = "/v1/audio/speech" }
        guard let url = components.url else { throw DesktopLocalSpeechError.invalidEndpoint }
        self.endpoint = url
        self.model = model
        self.voice = voice
    }

    func request(for text: String) throws -> URLRequest {
        // Validate again when restoring data saved by a previous app version.
        let configuration = try Self(endpoint: endpoint.absoluteString, model: model, voice: voice)
        var request = URLRequest(url: configuration.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/wav", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(SpeechRequest(model: configuration.model, input: text, voice: configuration.voice))
        return request
    }

    private struct SpeechRequest: Encodable {
        let model: String
        let input: String
        let voice: String
        let response_format = "wav"
    }
}

enum DesktopLocalSpeechError: LocalizedError {
    case unsupportedMac, unsupportedLanguage, invalidEndpoint, invalidModel, localService, download, synthesis

    var errorDescription: String? {
        switch self {
        case .unsupportedMac: String(localized: "Qwen narration requires an Apple silicon Mac with macOS 15 or later.")
        case .unsupportedLanguage: String(localized: "This language is unavailable for Qwen narration.")
        case .invalidEndpoint: String(localized: "Enter an HTTP address on this Mac, such as http://127.0.0.1:8000.")
        case .invalidModel: String(localized: "Enter both the model and voice names used by your local service.")
        case .localService: String(localized: "The local voice service did not return audio. Check the service, model, and voice.")
        case .download: String(localized: "Qwen could not prepare its model files. Check your connection and free storage, then try again.")
        case .synthesis: String(localized: "Qwen could not generate this audio. Try again or choose another voice.")
        }
    }
}

/// Serializes local model work because actors are reentrant across awaits.
/// Two Qwen model sets loading, or an unload during synthesis, causes
/// multi-gigabyte memory spikes.
private actor LocalSpeechWorkGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        guard !waiters.isEmpty else {
            busy = false
            return
        }
        waiters.removeFirst().resume()
    }
}

actor DesktopLocalNarrator {
    typealias EngineLoader = @Sendable (DesktopQwenListeningModel, URL) async throws -> any DesktopLocalSpeechEngine

    private let modelDirectory: URL
    private let engineLoader: EngineLoader
    private let gate = LocalSpeechWorkGate()
    private var loaded: (preset: DesktopQwenListeningModel, engine: any DesktopLocalSpeechEngine)?

    init(modelDirectory: URL = URL.applicationSupportDirectory.appendingPathComponent("Leafhour/ListeningModels", isDirectory: true),
         engineLoader: EngineLoader? = nil) {
        self.modelDirectory = modelDirectory
        self.engineLoader = engineLoader ?? Self.loadQwenEngine
    }

    func unload() async {
        await gate.acquire()
        await unloadWhileHoldingGate()
        await gate.release()
    }

    func audio(for text: String, voice: DesktopLocalListeningVoice, language: String?) async throws -> Data {
        try Task.checkCancellation()
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        await gate.acquire()
        do {
            try Task.checkCancellation()
            let audio = try await audioWhileHoldingGate(for: input, voice: voice, language: language)
            await gate.release()
            return audio
        } catch {
            await gate.release()
            throw error
        }
    }

    private func audioWhileHoldingGate(for input: String, voice: DesktopLocalListeningVoice,
                                       language: String?) async throws -> Data {
        switch voice {
        case .custom(let configuration):
            await unloadWhileHoldingGate()
            return try await Self.requestAudio(input, configuration: configuration)
        case .qwen(let preset):
            guard DesktopQwenListeningModel.isSupported else { throw DesktopLocalSpeechError.unsupportedMac }
            guard let language = Self.qwenLanguage(language) else { throw DesktopLocalSpeechError.unsupportedLanguage }
            let engine = try await loadWhileHoldingGate(preset)
            do {
                let speaker = language == "chinese" ? "vivian" : "ryan"
                let samples = try await engine.synthesize(text: input, voice: speaker, language: language)
                try Task.checkCancellation()
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let file = try await AudioOutput.saveAudio(samples, toFolder: directory, filename: "reading.wav",
                                                           sampleRate: engine.sampleRate, format: .wav)
                try Task.checkCancellation()
                return try Data(contentsOf: file)
            } catch {
                try Task.checkCancellation()
                throw DesktopLocalSpeechError.synthesis
            }
        }
    }

    /// Callers hold the gate, so at most one CoreML model set is loading,
    /// resident, or being released at a time.
    private func loadWhileHoldingGate(_ preset: DesktopQwenListeningModel) async throws -> any DesktopLocalSpeechEngine {
        if let loaded, loaded.preset == preset { return loaded.engine }
        await unloadWhileHoldingGate()
        var created: (any DesktopLocalSpeechEngine)?
        do {
            let engine = try await engineLoader(preset, modelDirectory)
            created = engine
            try Task.checkCancellation()
            loaded = (preset, engine)
            created = nil
            return engine
        } catch {
            if let created { await created.unloadModels() }
            try Task.checkCancellation()
            if error is DesktopLocalSpeechError { throw error }
            throw DesktopLocalSpeechError.download
        }
    }

    private func unloadWhileHoldingGate() async {
        guard let current = loaded else { return }
        loaded = nil
        await current.engine.unloadModels()
    }

    private static func loadQwenEngine(_ preset: DesktopQwenListeningModel,
                                       modelDirectory: URL) async throws -> any DesktopLocalSpeechEngine {
        // Point TTSKit directly at previously installed assets so a fresh app
        // launch can synthesize without querying Hugging Face.
        let receipt = modelDirectory.appendingPathComponent(preset.rawValue + "-v1.json")
        let installed = (try? Data(contentsOf: receipt)).flatMap { try? JSONDecoder().decode(URL.self, from: $0) }
            .flatMap { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        var created: TTSKit?
        do {
            let tokenizerFolder = try await prepareTokenizer(in: modelDirectory)
            let config = TTSKitConfig(model: preset.variant, modelFolder: installed, downloadBase: modelDirectory,
                                      tokenizerFolder: tokenizerFolder, verbose: false,
                                      downloadRevision: "065712357592bc0d194cf7cd91852c5cde3eb1b8", download: installed == nil,
                                      prewarm: true, load: true)
            let engine = try await TTSKit(config)
            created = engine
            try Task.checkCancellation()
            if installed == nil, let folder = engine.modelFolder {
                try JSONEncoder().encode(folder).write(to: receipt, options: .atomic)
            }
            return engine
        } catch {
            if let created { await created.unloadModels() }
            try Task.checkCancellation()
            if installed != nil { try? FileManager.default.removeItem(at: receipt) }
            throw DesktopLocalSpeechError.download
        }
    }

    private static func prepareTokenizer(in modelDirectory: URL) async throws -> URL {
        let folder = modelDirectory.appendingPathComponent("qwen3-tokenizer-v1", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = URL(string: "https://huggingface.co/Qwen/Qwen3-0.6B/resolve/c1899de289a04d12100db370d81485cdf75e47ca")!
        for name in ["config.json", "tokenizer_config.json", "tokenizer.json"] {
            let target = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            let (data, response) = try await URLSession.shared.data(from: base.appendingPathComponent(name))
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty, data.count <= 24 * 1024 * 1024 else {
                throw DesktopLocalSpeechError.download
            }
            try data.write(to: target, options: .atomic)
        }
        return folder
    }

    static func qwenLanguage(_ tag: String?) -> String? {
        let code = tag.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        return switch code {
        case "zh": "chinese"
        case "en", nil: "english"
        case "ja": "japanese"
        case "ko": "korean"
        case "de": "german"
        case "fr": "french"
        case "ru": "russian"
        case "pt": "portuguese"
        case "es": "spanish"
        case "it": "italian"
        default: nil
        }
    }

    private static func requestAudio(_ text: String, configuration: DesktopCustomListeningVoice) async throws -> Data {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 45
        settings.timeoutIntervalForResource = 90
        settings.httpShouldSetCookies = false
        settings.urlCredentialStorage = nil
        settings.connectionProxyDictionary = [:]
        let session = URLSession(configuration: settings, delegate: LocalSpeechSessionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (body, response) = try await session.bytes(for: configuration.request(for: text))
            let limit = 12 * 1024 * 1024
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  http.expectedContentLength <= Int64(limit),
                  http.mimeType.map({ $0.hasPrefix("audio/") || $0 == "application/octet-stream" }) == true else {
                throw DesktopLocalSpeechError.localService
            }
            var audio = Data()
            for try await byte in body {
                guard audio.count < limit else { throw DesktopLocalSpeechError.localService }
                audio.append(byte)
            }
            guard !audio.isEmpty else { throw DesktopLocalSpeechError.localService }
            return audio
        } catch {
            try Task.checkCancellation()
            throw DesktopLocalSpeechError.localService
        }
    }
}

private final class LocalSpeechSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

import AVFoundation
import Foundation
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopLocalNarrationTests: XCTestCase {
    func testCustomVoiceSendsOnlyTheSelectedTextAndModel() throws {
        let configuration = try DesktopCustomListeningVoice(endpoint: "http://localhost:8880", model: " kokoro ", voice: "af_heart")
        let request = try configuration.request(for: "山路 continues.")
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:8880/v1/audio/speech")
        XCTAssertEqual(request.httpMethod, "POST")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(payload, ["input": "山路 continues.", "model": "kokoro", "voice": "af_heart", "response_format": "wav"])
    }

    func testCustomVoiceAcceptsOnlyLoopbackWithoutCredentials() throws {
        for endpoint in ["http://192.168.1.20:8000", "https://external.example/v1/audio/speech",
                         "http://127.0.0.1@external.example", "http://name@localhost:8880",
                         "http://localhost:8880?token=example", "http://localhost:65536", "file:///tmp/model"] {
            XCTAssertThrowsError(try DesktopCustomListeningVoice(endpoint: endpoint, model: "model", voice: "voice"), endpoint)
        }
        let v6 = try DesktopCustomListeningVoice(endpoint: "http://[::1]:8880/my/speech", model: "model", voice: "voice")
        XCTAssertEqual(v6.endpoint.absoluteString, "http://[::1]:8880/my/speech")
    }

    func testDefaultLocalVoiceAndEditedCustomModelSurviveRelaunch() throws {
        let suite = "Leafhour.tests.listening.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let custom = try DesktopCustomListeningVoice(endpoint: "http://localhost:8880", model: "local-voice", voice: "narrator")
        let first = DesktopListening(defaults: defaults)
        first.saveCustomVoice(custom)
        let second = DesktopListening(defaults: defaults)
        XCTAssertEqual(second.preferredLocalVoice, .custom(custom))
        second.useLocalVoice(.qwen(.compact))
        XCTAssertEqual(DesktopListening(defaults: defaults).preferredLocalVoice, .qwen(.compact))
        second.useAutomaticVoice()
        let relaunched = DesktopListening(defaults: defaults)
        XCTAssertNil(relaunched.preferredLocalVoice)
        XCTAssertEqual(relaunched.customVoice, custom)
    }

    func testLocalRangesPreferPunctuationAndKeepComposedTextAndSourceOffsets() {
        let passage = DesktopBookAudioPassage("前面 **山路** 还有一段。继续🗺️。最后一段。", usesMarkdown: true)
        let first = passage.localAudioRange(start: 0, limit: 13)
        XCTAssertEqual(passage.text.substring(with: first), "前面 山路 还有一段。")
        let start = NSMaxRange(first)
        let second = passage.localAudioRange(start: start, limit: 3)
        XCTAssertEqual(passage.text.substring(with: second), "继续")
        let third = passage.localAudioRange(start: NSMaxRange(second), limit: 2)
        XCTAssertEqual(passage.text.substring(with: third), "🗺️")
        XCTAssertEqual(passage.sourceOffset(start), (passage.source as NSString).range(of: "继续").location)
    }

    func testQwenGeneratesPlayableLocalFileWhenRequested() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["LEAFHOUR_QWEN_SMOKE_ROOT"],
              let rawModel = environment["LEAFHOUR_QWEN_SMOKE_PRESET"],
              let model = DesktopQwenListeningModel(rawValue: rawModel) else {
            throw XCTSkip("Requires an explicit model download directory and Qwen preset.")
        }
        let narrator = DesktopLocalNarrator(modelDirectory: URL(fileURLWithPath: root, isDirectory: true))
        for (language, text) in [("en", "The path crossed a quiet garden."), ("zh", "清晨的山路穿过一座安静的花园。") ] {
            let start = ContinuousClock.now
            let data = try await narrator.audio(for: text, voice: .qwen(model), language: language)
            let audio = try AVAudioPlayer(data: data)
            XCTAssertGreaterThan(audio.duration, 0.4)
            XCTAssertLessThan(audio.duration, 15)
            print("Qwen \(model.name) \(language): \(audio.duration)s of decoded audio in \(start.duration(to: .now))")
        }
        await narrator.unload()
    }

#if arch(arm64)
    func testConcurrentLocalRequestsLoadOneModelAndReuseIt() async throws {
        let log = FakeLocalSpeechLog()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafhour-narration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let narrator = DesktopLocalNarrator(modelDirectory: directory) { _, _ in
            FakeLocalSpeechEngine(id: await log.nextEngineID(), log: log, delay: .milliseconds(80))
        }
        async let english = narrator.audio(for: "The path crossed a quiet garden.", voice: .qwen(.compact), language: "en")
        async let chinese = narrator.audio(for: "清晨的山路穿过一座安静的花园。", voice: .qwen(.compact), language: "zh")
        let (first, second) = try await (english, chinese)
        XCTAssertFalse(first.isEmpty)
        XCTAssertFalse(second.isEmpty)
        let created = await log.created
        let events = await log.events
        XCTAssertEqual(created, 1)
        XCTAssertEqual(events.filter { $0.hasSuffix("-start") }.count, 2)
        XCTAssertEqual(events.filter { $0.hasSuffix("-end") }.count, 2)
        XCTAssertFalse(events.contains { $0.hasPrefix("unload") })

        await narrator.unload()
        let finalEvents = await log.events
        XCTAssertEqual(finalEvents.last, "unload-1")
    }

    func testUnloadWaitsForActiveSynthesisAndReloadsAfterward() async throws {
        let log = FakeLocalSpeechLog()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafhour-narration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let narrator = DesktopLocalNarrator(modelDirectory: directory) { _, _ in
            FakeLocalSpeechEngine(id: await log.nextEngineID(), log: log, delay: .milliseconds(160))
        }
        let audio = Task { try await narrator.audio(for: "Hello", voice: .qwen(.compact), language: "en") }
        try await Task.sleep(for: .milliseconds(40))
        let release = Task { await narrator.unload() }
        _ = try await audio.value
        await release.value
        var events = await log.events
        XCTAssertEqual(events, ["synthesize-1-start", "synthesize-1-end", "unload-1"])

        _ = try await narrator.audio(for: "Again", voice: .qwen(.compact), language: "en")
        let created = await log.created
        events = await log.events
        XCTAssertEqual(created, 2)
        XCTAssertEqual(events.last, "synthesize-2-end")
    }

    func testSwitchingPresetUnloadsThePreviousEngine() async throws {
        let log = FakeLocalSpeechLog()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafhour-narration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let narrator = DesktopLocalNarrator(modelDirectory: directory) { _, _ in
            FakeLocalSpeechEngine(id: await log.nextEngineID(), log: log, delay: .milliseconds(20))
        }
        _ = try await narrator.audio(for: "Hello", voice: .qwen(.compact), language: "en")
        _ = try await narrator.audio(for: "Hello", voice: .qwen(.full), language: "en")
        let created = await log.created
        let events = await log.events
        XCTAssertEqual(created, 2)
        XCTAssertEqual(events, ["synthesize-1-start", "synthesize-1-end",
                                "unload-1", "synthesize-2-start", "synthesize-2-end"])
    }
#endif
}

private actor FakeLocalSpeechLog {
    private(set) var created = 0
    private(set) var events: [String] = []

    func nextEngineID() -> Int {
        created += 1
        return created
    }

    func record(_ event: String) {
        events.append(event)
    }
}

private final class FakeLocalSpeechEngine: DesktopLocalSpeechEngine, @unchecked Sendable {
    let modelFolder: URL? = nil
    let sampleRate = 24_000
    private let id: Int
    private let log: FakeLocalSpeechLog
    private let delay: Duration

    init(id: Int, log: FakeLocalSpeechLog, delay: Duration) {
        self.id = id
        self.log = log
        self.delay = delay
    }

    func synthesize(text: String, voice: String, language: String) async throws -> [Float] {
        await log.record("synthesize-\(id)-start")
        do {
            try await Task.sleep(for: delay)
        } catch {
            await log.record("synthesize-\(id)-cancelled")
            throw error
        }
        await log.record("synthesize-\(id)-end")
        return [0, 0.1, 0.2, 0.3]
    }

    func unloadModels() async {
        await log.record("unload-\(id)")
    }
}

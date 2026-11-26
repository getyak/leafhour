import XCTest
import AVFoundation
@testable import LeafhourCore

final class ChatVoiceTranscriptionTests: XCTestCase {
    private let owner = "00000000-0000-4000-8000-000000000548"
    override func tearDown() { VoiceTranscriptionProtocol.handler = nil; super.tearDown() }
    private func client(_ handler: @escaping (URLRequest, Data) throws -> (Int, [String: Any])) -> CloudLibraryClient {
        VoiceTranscriptionProtocol.handler = handler
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [VoiceTranscriptionProtocol.self]
        return CloudLibraryClient(baseURL: URL(string: "https://voice.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-voice-session"), configuration: config)
    }
    private var receipt: ChatVoiceReceipt { ChatVoiceReceipt(id: "00000000-0000-4000-8000-000000000549", mimeType: "audio/x-caf", bytes: 80, sha256: String(repeating: "a", count: 64), durationMs: 1200) }

    func testCloudWordsReplaceWrongLanguagePreviewAndKeepOnlyPreexistingDraft() throws {
        var state = ChatVoiceTranscription(originalDraft: "已有问题")
        XCTAssertFalse(state.canSend)
        let text = try state.resolve(CloudChatVoiceTranscription(available: true, text: "请解释一下这句话。", provider: "doubao", model: "volc.seedasr.sauc.duration"), fallback: "已有问题\nplease enter later")
        XCTAssertEqual(text, "已有问题\n请解释一下这句话。")
        XCTAssertTrue(state.canSend)
        let roundTrip = try JSONDecoder().decode(ChatVoiceTranscription.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(roundTrip, state)
    }
    func testUnavailableCloudPreservesLocalPreviewButEmptyCloudNeverUsesIt() throws {
        var unavailable = ChatVoiceTranscription(originalDraft: "")
        XCTAssertEqual(try unavailable.resolve(CloudChatVoiceTranscription(available: false), fallback: "实际的系统识别文字"), "实际的系统识别文字")
        var configured = ChatVoiceTranscription(originalDraft: "")
        XCTAssertThrowsError(try configured.resolve(CloudChatVoiceTranscription(available: true, text: "", provider: "doubao", model: "volc.seedasr.sauc.duration"), fallback: "incorrect preview"))
        configured.markFailed()
        XCTAssertFalse(configured.canSend, "A failed cloud operation cannot silently send the Apple preview")
        XCTAssertThrowsError(try configured.resolve(CloudChatVoiceTranscription(available: false), fallback: "incorrect preview"), "Losing provider configuration after a failed attempt must never silently downgrade to Apple")
    }
    func testTranscriptionBindsOriginalHashAndOwnerAndNeverSendsHistoryOrLanguage() async throws {
        let wav = Data("RIFF-synthetic-converted-audio".utf8)
        let cloud = client { [self] request, body in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            XCTAssertEqual(request.url?.path, "/api/library/chat-voice/" + receipt.id + "/transcription")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
            XCTAssertEqual(Set(object.keys), ["sourceSha256", "audio"])
            XCTAssertEqual(object["sourceSha256"], receipt.sha256)
            XCTAssertEqual(object["audio"], wav.base64EncodedString())
            return (200, ["available": true, "text": "中文 and English", "provider": "doubao", "model": "volc.seedasr.sauc.duration"])
        }
        let result = try await cloud.transcribeChatVoice(receipt, wav: wav, ownerID: owner)
        XCTAssertEqual(result.text, "中文 and English")
    }
    func testLiveChunksPreserveChineseAndDoNotSendContextOrLanguage() async throws {
        let id = "00000000-0000-4000-8000-000000000551"
        let route = "/api/library/voice-transcription-live"
        let pcm = Data([4, 6, 8, 0])
        let cloud = client { [owner] request, body in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            if request.url?.path == route {
                XCTAssertTrue(input.isEmpty)
                return (200, ["id": id])
            }
            XCTAssertEqual(request.url?.path, route + "/" + id + "/chunk")
            XCTAssertEqual(Set(input.keys), ["audio", "final"])
            let final = try XCTUnwrap(input["final"] as? Bool)
            XCTAssertEqual(input["audio"] as? String, final ? "" : pcm.base64EncodedString())
            return (200, ["text": final ? "请帮我读下一页。" : "请帮我", "final": final,
                          "provider": "doubao", "model": "volc.seedasr.sauc.duration"])
        }
        let started = try await cloud.beginLiveChatVoiceTranscription(ownerID: owner)
        let live = try XCTUnwrap(started)
        let partial = try await cloud.sendLiveChatVoiceChunk(pcm, final: false, session: live)
        XCTAssertEqual(partial.text, "请帮我")
        let final = try await cloud.sendLiveChatVoiceChunk(Data(), final: true, session: live)
        XCTAssertEqual(final.text, "请帮我读下一页。")
    }

    func testMissingIndependentLiveGrantUsesOnlyTheAfterStopPath() async throws {
        let cloud = client { request, body in
            XCTAssertEqual(request.url?.path, "/api/library/voice-transcription-live")
            XCTAssertEqual(try JSONSerialization.jsonObject(with: body) as? [String: String], [:])
            return (412, ["error": "Independent live grant required"])
        }
        let live = try await cloud.beginLiveChatVoiceTranscription(ownerID: owner)
        XCTAssertNil(live)
    }

    func testLivePrivacyUsesTheSeparateVersionedGrant() async throws {
        let cloud = client { [owner] request, body in
            XCTAssertEqual(request.url?.path, "/api/account/live-voice-privacy")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            let allowed = request.httpMethod == "POST"
            if allowed {
                let choice = try JSONDecoder().decode(LiveVoicePrivacy.self, from: body)
                XCTAssertEqual(choice.revision, LiveVoicePrivacy.currentRevision)
                XCTAssertTrue(choice.allowed)
                XCTAssertEqual(choice.stateVersion, 3)
            }
            return (200, ["revision": LiveVoicePrivacy.currentRevision, "allowed": allowed, "stateVersion": allowed ? 4 : 3])
        }
        let initial = try await cloud.liveVoicePrivacy(ownerID: owner)
        let current = try XCTUnwrap(initial)
        XCTAssertEqual(current.allowed, false)
        let saved = try await cloud.saveLiveVoicePrivacy(true, stateVersion: current.stateVersion, ownerID: owner)
        XCTAssertTrue(saved.allowed)
        XCTAssertEqual(saved.stateVersion, 4)
    }

    func testLiveSessionRejectsChunksAfterTheSameOwnerSignsInAgain() async throws {
        let id = "00000000-0000-4000-8000-000000000552"
        let route = "/api/library/voice-transcription-live"
        let cloud = client { [owner] request, _ in
            if request.url?.path == "/api/auth/password" { return (200, ["user": ["id": owner]]) }
            XCTAssertEqual(request.url?.path, route, "A retired capture must never send audio to a new credential")
            return (200, ["id": id])
        }
        let started = try await cloud.beginLiveChatVoiceTranscription(ownerID: owner)
        let live = try XCTUnwrap(started)
        _ = try await cloud.signIn(email: "voice-fixture@example.com", password: "fixture")
        do {
            _ = try await cloud.sendLiveChatVoiceChunk(Data([2, 4]), final: false, session: live)
            XCTFail("A recording cannot cross two login sessions")
        } catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
        await cloud.cancelLiveChatVoiceTranscription(live)
    }
    func testUnknownProviderRequestIsNotRetriedAndForeignOwnerNeverLeavesDevice() async throws {
        var requests = 0
        let cloud = client { _, _ in requests += 1; return (409, ["error": "Transcription state unknown; original retained"] ) }
        do { _ = try await cloud.transcribeChatVoice(receipt, wav: Data([1, 2]), ownerID: owner); XCTFail("Unknown state must remain recoverable") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
        XCTAssertEqual(requests, 1)
        do { _ = try await cloud.transcribeChatVoice(receipt, wav: Data([1, 2]), ownerID: UUID().uuidString); XCTFail("Wrong owner must fail") } catch { }
        XCTAssertEqual(requests, 1)
    }
    func testCapabilitiesMustExplicitlyReportAvailability() async throws {
        let cloud = client { request, _ in
            XCTAssertEqual(request.url?.path, "/api/library/voice-transcription-capabilities")
            return (200, ["available": false])
        }
        let available = try await cloud.chatVoiceTranscriptionAvailable(ownerID: owner)
        XCTAssertFalse(available)
    }
    func testMissingCapabilityRouteKeepsLegacyServerVoiceInputAvailable() async throws {
        let cloud = client { [self] request, _ in
            XCTAssertEqual(request.url?.path, "/api/library/voice-transcription-capabilities")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            return (404, ["error": "Unknown route"])
        }
        let available = try await cloud.chatVoiceTranscriptionAvailable(ownerID: owner)
        XCTAssertFalse(available, "An older server can still use explicit local file recognition")
    }
    func testCapabilityAuthorizationAndServiceFailuresNeverSelectLocalFallback() async throws {
        for status in [401, 409, 500] {
            let cloud = client { _, _ in (status, ["error": "Synthetic capability failure"]) }
            do {
                _ = try await cloud.chatVoiceTranscriptionAvailable(ownerID: owner)
                XCTFail("Only an absent route or explicit unconfigured response can select local recognition")
            } catch let error as CloudRequestError {
                XCTAssertEqual(error.status, status)
            }
        }
    }
    func testConversionProducesMono16kPCM16WAVWithoutChangingOriginal() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)); buffer.frameLength = 4800
        for channel in 0..<2 { for frame in 0..<4800 { buffer.floatChannelData![channel][frame] = sin(Float(frame) * 0.1) * 0.25 } }
        do { let file = try AVAudioFile(forWriting: url, settings: format.settings); try file.write(from: buffer) }
        let original = try Data(contentsOf: url), wav = try ChatVoiceWAV.convert(url)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        func little(_ start: Int, _ length: Int) -> UInt32 { wav[start..<(start + length)].enumerated().reduce(0) { $0 | UInt32($1.element) << ($1.offset * 8) } }
        XCTAssertEqual(little(20, 2), 1); XCTAssertEqual(little(22, 2), 1)
        XCTAssertEqual(little(24, 4), 16_000); XCTAssertEqual(little(34, 2), 16)
        XCTAssertEqual(little(40, 4), UInt32(wav.count - 44))
        XCTAssertEqual(Double(wav.count - 44) / 32_000, 0.1, accuracy: 0.015)
        XCTAssertTrue(wav.dropFirst(44).contains { $0 != 0 }, "Actual recording samples must reach the request")
    }
}

private final class VoiceTranscriptionProtocol: URLProtocol {
    static var handler: ((URLRequest, Data) throws -> (Int, [String: Any]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            var body = request.httpBody ?? Data()
            if request.httpBody == nil, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 65536)
                while stream.hasBytesAvailable { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; body.append(contentsOf: buffer.prefix(count)) }
            }
            let (status, json) = try XCTUnwrap(Self.handler)(request, body)
            var headers = ["Content-Type": "application/json"]
            if request.url?.path == "/api/auth/password" { headers["Set-Cookie"] = "marginalia_session=new-owner-session; Path=/; Secure" }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: json)); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

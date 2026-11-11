import XCTest
import CryptoKit
@testable import LeafhourCore

final class NaturalNarrationTests: XCTestCase {
    private let owner = "8d18d846-32a1-4f8e-a430-8e9dc4c83568"
    private func client() -> CloudLibraryClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NaturalSpeechProtocol.self]
        return CloudLibraryClient(baseURL: URL(string: "https://speech.test")!, credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "synthetic-test"), configuration: config)
    }
    private func selection() -> NaturalNarrationSelection {
        NaturalNarrationSelection(identity: CloudBookIdentity(ownerID: owner, bookID: "sample", contentVersion: "v1", sourceFormat: "txt"), chapterID: "ch1", passageID: "p1", sourceRange: NSRange(location: 0, length: 8), expectedText: "Read 😀.", nativePlainText: false)
    }
    func testPreparedWordsMustMatchNativeSourceBeforeAnyPaidSession() async throws {
        var created = false
        NaturalSpeechProtocol.handler = { request in
            if request.url!.path.hasSuffix("/sessions") { created = true }
            return (200, Data(#"{"clips":[{"text":"Different words"}]}"#.utf8))
        }
        defer { NaturalSpeechProtocol.handler = nil }
        do {
            try await client().streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in XCTFail("No mismatched audio") }
            XCTFail("Source mismatch must fail")
        } catch { XCTAssertFalse(created) }
    }
    func testDownloadsOnlyMatchingSourceAndChecksAudioHash() async throws {
        let bytes = Data([1, 2, 3, 4]), hash = SHA256.hash(data: Data([1, 2, 3, 4])).map { String(format: "%02x", $0) }.joined()
        let clip: [String: Any] = ["id": "clip-1", "text": "Read 😀.", "passageId": "p1", "start": 0, "end": 8, "voice": "natural-auto", "status": "ready", "bytes": bytes.count, "sha256": hash, "mimeType": "audio/wav"]
        let collector = NaturalClipCollector()
        NaturalSpeechProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), self.owner)
            let path = request.url!.path
            if path.hasSuffix("/prepare") { return (200, try JSONSerialization.data(withJSONObject: ["clips": [clip]])) }
            if path.hasSuffix("/clips/clip-1") { return (200, bytes) }
            let input = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
            return (202, try JSONSerialization.data(withJSONObject: ["id": "session-1", "bookId": "sample", "contentVersion": "v1", "idempotencyKey": input["idempotencyKey"]!, "status": "ready", "clips": [clip]]))
        }
        defer { NaturalSpeechProtocol.handler = nil }
        try await client().streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { clip in await collector.append(clip) }
        let observed = await collector.clips
        XCTAssertEqual(observed.count, 1)
        XCTAssertEqual(observed.first?.bytes, bytes)
        XCTAssertEqual(observed.first?.range, NSRange(location: 0, length: 8))
    }
    func testTamperedAudioDoesNotReachPlayback() async throws {
        let clip: [String: Any] = ["id": "clip-1", "text": "Read 😀.", "passageId": "p1", "start": 0, "end": 8, "voice": "natural-auto", "status": "ready", "bytes": 4, "sha256": String(repeating: "a", count: 64), "mimeType": "audio/wav"]
        NaturalSpeechProtocol.handler = { request in
            if request.url!.path.hasSuffix("/cancel") { return (200, try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": request.url!.pathComponents.dropLast().last!])) }
            if request.url!.path.hasSuffix("/clips/clip-1") { return (200, Data([1, 2, 3, 4])) }
            if request.url!.path.hasSuffix("/prepare") { return (200, try JSONSerialization.data(withJSONObject: ["clips": [clip]])) }
            let input = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
            return (202, try JSONSerialization.data(withJSONObject: ["id": "session-1", "bookId": "sample", "contentVersion": "v1", "idempotencyKey": input["idempotencyKey"]!, "status": "ready", "clips": [clip]]))
        }
        defer { NaturalSpeechProtocol.handler = nil }
        do {
            try await client().streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: UUID()) { _ in XCTFail("Tampered audio") }
            XCTFail("Hash mismatch must fail")
        } catch { }
    }
    func testCloudVoiceIDsRejectArbitraryServiceOrSystemVoice() {
        XCTAssertTrue(NaturalNarrationVoice.isNatural("natural-auto"))
        for voice in ["Sulafat", "Charon", "Puck", "Kore"] {
            XCTAssertTrue(NaturalNarrationVoice.isNatural(voice), "Advertised Gemini choices use the same verified cloud path")
        }
        XCTAssertFalse(NaturalNarrationVoice.isNatural("gemini-https://other.test"))
        XCTAssertFalse(NaturalNarrationVoice.isNatural("UnknownGeminiVoice"))
        XCTAssertFalse(NaturalNarrationVoice.isNatural("natural-https://other.test"))
        XCTAssertFalse(NaturalNarrationVoice.isNatural("com.apple.voice.en-US"))
    }

    func testCapabilityChoicesRequireAvailabilityAndRejectUnknownGeminiIDs() async throws {
        let voices = ["Sulafat", "Charon", "Puck", "Kore", "UnknownGeminiVoice"].map {
            ["id": $0, "label": "Gemini · " + $0, "provider": "gemini", "model": "synthetic-tts"]
        }
        for available in [false, true] {
            NaturalSpeechProtocol.handler = { request in
                XCTAssertTrue(request.url!.path.hasSuffix("/capabilities"), "Loading choices must not generate speech")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), self.owner)
                return (200, try JSONSerialization.data(withJSONObject: ["speechAvailable": available, "naturalVoices": voices]))
            }
            defer { NaturalSpeechProtocol.handler = nil }
            let choices = try await client().naturalNarrationVoices(identity: selection().identity)
            XCTAssertEqual(choices.map(\.id), available ? ["Sulafat", "Charon", "Puck", "Kore"] : [])
            XCTAssertTrue(choices.allSatisfy { $0.displayLabel == "Gemini · " + $0.id })
        }
    }

    func testGeminiChoiceDownloadsOnlyVerifiedSourceWithTheExplicitVoice() async throws {
        let bytes = Data([1, 2, 3, 4])
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let clip: [String: Any] = ["id": "gemini-clip", "text": "Read 😀.", "passageId": "p1", "start": 0, "end": 8,
            "voice": "Sulafat", "provider": "gemini", "model": "gemini-synthetic-tts", "status": "ready", "bytes": bytes.count, "sha256": hash, "mimeType": "audio/wav"]
        let collector = NaturalClipCollector()
        NaturalSpeechProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), self.owner)
            if request.url!.path.hasSuffix("/prepare") { return (200, try JSONSerialization.data(withJSONObject: ["clips": [clip]])) }
            if request.url!.path.hasSuffix("/clips/gemini-clip") { return (200, bytes) }
            let input = try JSONSerialization.jsonObject(with: NaturalNarrationTestTransport.body(request)) as! [String: Any]
            XCTAssertEqual(input["voice"] as? String, "Sulafat")
            return (202, try JSONSerialization.data(withJSONObject: ["id": "gemini-session", "bookId": "sample", "contentVersion": "v1", "idempotencyKey": input["idempotencyKey"]!, "status": "ready", "clips": [clip]]))
        }
        defer { NaturalSpeechProtocol.handler = nil }
        try await client().streamNaturalNarration(selection(), voiceID: "Sulafat", requestID: UUID()) { clip in await collector.append(clip) }
        let observed = await collector.clips
        XCTAssertEqual(observed.count, 1)
        XCTAssertEqual(observed.first?.bytes, bytes)
        XCTAssertEqual(observed.first?.provider, "gemini")
        XCTAssertEqual(observed.first?.model, "gemini-synthetic-tts")
        XCTAssertEqual(observed.first?.range, NSRange(location: 0, length: 8))
    }
    func testCancellationDuringCreationCancelsByTheOriginalRequestKey() async throws {
        let created = expectation(description: "Session creation reached transport"), cancelled = expectation(description: "Original request tombstoned")
        let requestID = UUID(), client = client()
        let notificationLock = NSLock()
        var cancellationNotified = false
        let clip: [String: Any] = ["id": "clip-1", "text": "Read 😀.", "passageId": "p1", "start": 0, "end": 8, "voice": "natural-auto", "status": "pending"]
        NaturalSpeechProtocol.handler = { request in
            if request.url!.path.hasSuffix("/requests/" + requestID.uuidString.lowercased() + "/cancel") {
                notificationLock.lock()
                if !cancellationNotified { cancellationNotified = true; cancelled.fulfill() }
                notificationLock.unlock()
                return (200, try JSONSerialization.data(withJSONObject: ["status": "cancelled", "idempotencyKey": requestID.uuidString.lowercased()]))
            }
            if request.url!.path.hasSuffix("/prepare") { return (200, try JSONSerialization.data(withJSONObject: ["clips": [clip]])) }
            created.fulfill()
            Thread.sleep(forTimeInterval: 0.2)
            return (202, try JSONSerialization.data(withJSONObject: ["id": "session-1", "bookId": "sample", "contentVersion": "v1", "status": "generating", "clips": [clip]]))
        }
        defer { NaturalSpeechProtocol.handler = nil }
        let operation = Task { try await client.streamNaturalNarration(selection(), voiceID: "natural-auto", requestID: requestID) { _ in XCTFail("Cancelled audio") } }
        await fulfillment(of: [created], timeout: 3)
        operation.cancel()
        await fulfillment(of: [cancelled], timeout: 3)
        switch await operation.result { case .success: XCTFail("Cancelled request must not succeed"); case .failure: break }
    }
}

private actor NaturalClipCollector {
    var clips: [NaturalNarrationClip] = []
    func append(_ clip: NaturalNarrationClip) { clips.append(clip) }
}

private final class NaturalSpeechProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, bytes) = try Self.handler!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

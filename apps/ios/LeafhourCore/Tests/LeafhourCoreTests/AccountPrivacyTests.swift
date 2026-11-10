import XCTest
@testable import LeafhourCore

final class AccountPrivacyTests: XCTestCase {
    private func privacy(revision: String = "2026-11-10", reading: Bool = false, speech: Bool = false, transcription: Bool = false, deletion: String = "null") throws -> AccountPrivacy {
        let json = """
        {"revision":"\(revision)","grants":{"readingAI":\(reading),"speech":\(speech),"transcription":\(transcription)},"deletion":\(deletion)}
        """
        return try JSONDecoder().decode(AccountPrivacy.self, from: Data(json.utf8))
    }
    func testFirstUseAndIndependentScopesNeverImplyReadingPermission() throws {
        XCTAssertFalse(try privacy().permitsReadingAI)
        XCTAssertFalse(try privacy(speech: true, transcription: true).permitsReadingAI)
        XCTAssertTrue(try privacy(reading: true).permitsReadingAI)
        XCTAssertFalse(try privacy(revision: "old", reading: true).permitsReadingAI)
    }
    func testDeletionPausesNewAIAndPreservesDurableReceipt() throws {
        let receipt = #"{"requestId":"receipt-1","status":"requested","requestedAt":"2026-11-10T00:00:00Z","completeBy":"2026-12-10T00:00:00Z"}"#
        let value = try privacy(reading: true, deletion: receipt)
        XCTAssertFalse(value.permitsReadingAI)
        XCTAssertEqual(value.deletion?.requestId, "receipt-1")
        XCTAssertEqual(value.deletion?.status, "requested")
        XCTAssertEqual(value.deletion?.completeBy, "2026-12-10T00:00:00Z")
    }
    func testStateVersionRoundTripsAndOldFixtureDefaultsToZero() throws {
        XCTAssertEqual(try privacy().stateVersion, 0)
        let data = Data(#"{"revision":"2026-11-10","stateVersion":7,"grants":{"readingAI":true,"speech":false,"transcription":false},"deletion":null}"#.utf8)
        let value = try JSONDecoder().decode(AccountPrivacy.self, from: data)
        XCTAssertEqual(value.stateVersion, 7)
        let encoded = try JSONDecoder().decode(AccountPrivacy.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(encoded.stateVersion, 7)
    }
    func testMissingScopeFailsClosedInsteadOfInferringConsent() {
        let incomplete = #"{"revision":"2026-11-10","grants":{"readingAI":true},"deletion":null}"#
        XCTAssertThrowsError(try JSONDecoder().decode(AccountPrivacy.self, from: Data(incomplete.utf8)))
    }
}

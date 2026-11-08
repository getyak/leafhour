import XCTest
@testable import Leafhour

@MainActor final class NaturalSpeechWindowTests: XCTestCase {
    func testShortFirstWindowPreservesTheNextWordAndUnicodeBoundary() {
        let text = String(repeating: "读", count: 119) + "😀 later words."
        let end = ReaderSpeech.naturalWindowEnd(text, start: 0, maxLength: 120)
        XCTAssertEqual(end, 119)
        XCTAssertEqual((text as NSString).substring(from: end), "😀 later words.")
        let sentence = "Hello. Later text."
        let sentenceEnd = ReaderSpeech.naturalWindowEnd(sentence, start: 0, maxLength: 12)
        XCTAssertEqual(sentenceEnd, 6)
        XCTAssertEqual((sentence as NSString).substring(from: sentenceEnd), " Later text.")
    }
    func testWindowEndsAtAnActualSentenceAndPreservesAllFollowingText() {
        let sentence = String(repeating: "A", count: 300) + ". "
        let text = String(repeating: sentence, count: 8)
        var at = 0, restored = ""
        while at < text.utf16.count {
            let end = ReaderSpeech.naturalWindowEnd(text, start: at)
            XCTAssertGreaterThan(end, at); XCTAssertLessThanOrEqual(end - at, 1000)
            restored += (text as NSString).substring(with: NSRange(location: at, length: end - at)); at = end
        }
        XCTAssertEqual(restored, text)
    }
    func testLongUnpunctuatedUnicodeWindowNeverSplitsASurrogate() {
        let text = String(repeating: "读😀", count: 800)
        var at = 0, restored = ""
        while at < text.utf16.count {
            let end = ReaderSpeech.naturalWindowEnd(text, start: at)
            let part = (text as NSString).substring(with: NSRange(location: at, length: end - at))
            XCTAssertFalse(part.contains("�")); XCTAssertLessThanOrEqual(end - at, 1000)
            restored += part; at = end
        }
        XCTAssertEqual(restored, text)
    }
    func testTrailingWhitespaceFinishesThePassageWithoutAnotherCloudRequest() {
        let text = String(repeating: "A", count: 999) + ".\n"
        let end = ReaderSpeech.naturalWindowEnd(text, start: 0)
        XCTAssertEqual(end, 1000)
        XCTAssertNil(ReaderSpeech.naturalContinuation(in: text, after: end))
    }
    func testDecodedEntitiesContinueAtTheKnownSpokenOffset() {
        let text = "a" + String(repeating: "≂̸", count: 800)
        let end = ReaderSpeech.naturalWindowEnd(text, start: 0)
        XCTAssertEqual(end, 1000)
        XCTAssertEqual(ReaderSpeech.naturalContinuation(in: text, after: end), end)
        let first = (text as NSString).substring(to: end)
        let second = (text as NSString).substring(from: end)
        XCTAssertEqual(first + second, text)
    }
}

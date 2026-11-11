import XCTest
import LeafhourCore
@testable import Leafhour

@MainActor final class NaturalSpeechWindowTests: XCTestCase {
    func testLegacySuccessorRequiresTheExactSourceAndAbsoluteEnd() throws {
        let passage = try JSONDecoder().decode(Passage.self, from: Data(#"{"id":"p1","text":"Prefix. Hello 🙂 world. Tail.","heading":false}"#.utf8))
        let content = ReaderSpeechContent(chapterID: "c1", passage: passage, variant: nil, translation: nil)
        let identity = CloudBookIdentity(ownerID: "isolated", bookID: "source-check", contentVersion: "v1", sourceFormat: "txt")
        let range = NSRange(location: 8, length: 15)
        func make(identity selectedIdentity: CloudBookIdentity? = nil, chapter: String = "c1", passage: String = "p1",
                  selectedRange: NSRange? = nil, text: String? = nil, fingerprint: String? = nil) -> NaturalNarrationSelection {
            NaturalNarrationSelection(identity: selectedIdentity ?? identity, chapterID: chapter, passageID: passage, sourceRange: selectedRange ?? range,
                expectedText: text ?? (content.text as NSString).substring(with: range), nativePlainText: false,
                sourceFingerprint: fingerprint ?? content.fingerprint)
        }
        let selection = make()
        func matches(_ value: NaturalNarrationSelection, end: Int = 23, layer: String = "original", target: String? = nil) -> Bool {
            ReaderSpeech.naturalSelectionMatches(value, identity: identity, content: content, layer: layer, end: end, targetLanguage: target)
        }
        XCTAssertTrue(matches(selection))
        XCTAssertFalse(matches(selection, end: range.length), "A clip-relative offset cannot become a source anchor")
        XCTAssertFalse(matches(selection, layer: "literal"))
        XCTAssertFalse(matches(selection, target: "ja"))
        var changedIdentity = identity; changedIdentity.contentVersion = "v2"
        XCTAssertFalse(matches(make(identity: changedIdentity)))
        changedIdentity = identity; changedIdentity.ownerID = "another-isolated-owner"
        XCTAssertFalse(matches(make(identity: changedIdentity)))
        XCTAssertFalse(matches(make(chapter: "c2")))
        XCTAssertFalse(matches(make(passage: "p2")))
        XCTAssertFalse(matches(make(fingerprint: String(repeating: "0", count: 64))))
        XCTAssertFalse(matches(make(text: "Different source.")))
        XCTAssertFalse(matches(make(selectedRange: NSRange(location: Int.max, length: Int.max))), "Reject overflow before computing a range end or slicing")
    }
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

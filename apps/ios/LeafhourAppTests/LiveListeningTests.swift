import Foundation
@testable import LeafhourCore
import XCTest
@testable import Leafhour

final class LiveListeningTests: XCTestCase {
    func testAnswerAudioWaitsForSentencesAndFlushesFinalTailOnce() {
        var buffer = ChatAnswerSentenceBuffer()
        XCTAssertEqual(buffer.receive("**First** sente", final: false), [])
        XCTAssertEqual(buffer.receive("**First** sentence. Sec", final: false), ["First sentence."])
        XCTAssertEqual(buffer.receive("**First** sentence. Second sentence. The", final: false), ["Second sentence."])
        XCTAssertEqual(buffer.receive("**First** sentence. Second sentence. The ending", final: true), ["The ending"])
        XCTAssertEqual(buffer.receive("**First** sentence. Second sentence. The ending", final: true), [])
    }

    func testAnswerAudioRecognizesChinesePunctuationAndRejectsCommittedRewrites() {
        var buffer = ChatAnswerSentenceBuffer()
        XCTAssertEqual(buffer.receive("开头还没写完", final: false), [])
        XCTAssertEqual(buffer.receive("开头还没写完。第二句", final: false), ["开头还没写完。"])
        XCTAssertNil(buffer.receive("改过的开头。第二句", final: false))
        var final = ChatAnswerSentenceBuffer()
        XCTAssertEqual(final.receive("“第一句！”", final: false), ["“第一句！”"])
        XCTAssertEqual(final.receive("“第一句！”第二句。", final: false), ["第二句。"])
    }

    func testSpokenSentenceUsesImmutableSourceOffsets() throws {
        let passage = Passage(id: "p1", text: "👋 The first sentence! The second sentence.")
        let content = ReaderSpeechContent(chapterID: "ch", passage: passage, variant: nil, translation: nil)
        let second = (passage.text as NSString).range(of: "The second")
        let spoken = try XCTUnwrap(content.sentenceQuote(at: second.location, passage: passage, translation: nil, targetLanguage: .en))
        XCTAssertEqual(spoken.selection.text, "The second sentence.")
        XCTAssertEqual(spoken.selection.anchor.characterOffset, second.location - 1)
        let part = try XCTUnwrap(ReaderChatQuotePart(spoken.selection, in: passage.text))
        XCTAssertEqual(part.start, second.location)
        XCTAssertEqual(part.translationStatus, nil)
        XCTAssertNil(content.sentenceQuote(at: second.location, passage: Passage(id: passage.id, text: "Changed"),
                                          translation: nil, targetLanguage: .en))
    }

    func testSpokenTranslationNeverInventsAnOriginalOffset() throws {
        let passage = Passage(id: "p1", text: "A single original paragraph can contain unrelated sentence boundaries.")
        let translation = ReadingTranslation(original: passage.text, literal: "第一句。第二句。", literalStatus: "reviewed", targetLanguage: .zh)
        let content = ReaderSpeechContent(chapterID: "ch", passage: passage, variant: .literal, translation: translation)
        let spoken = try XCTUnwrap(content.sentenceQuote(at: 4, passage: passage, translation: translation, targetLanguage: .zh))
        XCTAssertEqual(spoken.selection.text, "第二句。")
        XCTAssertEqual(spoken.selection.anchor.characterOffset, 0)
        XCTAssertEqual(spoken.selection.translationOffset, 4)
        XCTAssertEqual(spoken.translatedPart?.translationStatus, "reviewed")
        XCTAssertEqual(spoken.translatedPart?.start, 4)
        let foreign = ReadingTranslation(original: passage.text, literal: "Une phrase. La suivante.", literalStatus: "draft", targetLanguage: .fr)
        let otherContent = ReaderSpeechContent(chapterID: "ch", passage: passage, variant: .literal, translation: foreign)
        let other = try XCTUnwrap(otherContent.sentenceQuote(at: 12, passage: passage, translation: foreign, targetLanguage: .fr))
        XCTAssertEqual(other.selection.text, "La suivante.")
        XCTAssertEqual(other.selection.sourceText, passage.text)
        XCTAssertNil(other.translatedPart)
    }
}

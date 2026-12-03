import LeafhourCore
import XCTest
@testable import LeafhourMac

final class DesktopAnswerAudioTests: XCTestCase {
    func testCumulativePreviewReleasesOnlyCompletedSentencesAndFlushesTheFinalTail() {
        var buffer = AnswerSentenceBuffer()
        XCTAssertTrue(buffer.update("The answer starts with", isFinal: false))
        XCTAssertNil(buffer.next())
        XCTAssertTrue(buffer.update("The answer starts with **one claim.**", isFinal: false))
        XCTAssertEqual(buffer.next()?.text, "The answer starts with one claim.")
        let full = "The answer starts with **one claim.** Here is a fragment"
        XCTAssertTrue(buffer.update(full, isFinal: false))
        XCTAssertNil(buffer.next())
        XCTAssertTrue(buffer.update(full, isFinal: true))
        let remainder = buffer.next()
        let displayed = MarkdownDocument(source: full).text as NSString
        XCTAssertEqual(remainder?.text, "Here is a fragment")
        XCTAssertEqual(remainder?.displayRange, displayed.range(of: "Here is a fragment"))
        XCTAssertEqual(buffer.lastStarted, remainder)
        XCTAssertNil(buffer.next())
        XCTAssertTrue(buffer.isFinal)
    }

    func testAbbreviationAndDecimalWaitButChineseTerminatorsSpeakImmediately() {
        var buffer = AnswerSentenceBuffer()
        XCTAssertTrue(buffer.update("Dr.", isFinal: false))
        XCTAssertNil(buffer.next())
        XCTAssertTrue(buffer.update("Dr. Chen measured 3.", isFinal: false))
        XCTAssertNil(buffer.next())
        XCTAssertTrue(buffer.update("Dr. Chen measured 3.5 volts. The next", isFinal: false))
        XCTAssertEqual(buffer.next()?.text, "Dr. Chen measured 3.5 volts.")
        XCTAssertNil(buffer.next())

        var chinese = AnswerSentenceBuffer()
        XCTAssertTrue(chinese.update("第一句说完了。第二句", isFinal: false))
        XCTAssertEqual(chinese.next()?.text, "第一句说完了。")
        XCTAssertNil(chinese.next())
        XCTAssertTrue(chinese.update("第一句说完了。第二句也说完了！", isFinal: false))
        XCTAssertEqual(chinese.next()?.text, "第二句也说完了！")
    }

    func testFinalTextCanReplaceUnspokenSentencesButCannotContinueAfterARewrittenPrefix() {
        var buffer = AnswerSentenceBuffer()
        XCTAssertTrue(buffer.update("The first sentence stands. The second is provisional.", isFinal: false))
        XCTAssertEqual(buffer.next()?.text, "The first sentence stands.")
        XCTAssertTrue(buffer.update("The first sentence stands. A corrected second sentence.", isFinal: true))
        XCTAssertEqual(buffer.next()?.text, "A corrected second sentence.")
        XCTAssertFalse(buffer.update("The first sentence changed. A corrected second sentence.", isFinal: true))
    }

    @MainActor
    func testStoppingWhileWaitingDiscardsLaterFramesAndOtherTurnsCannotStopTheCurrentAnswer() {
        let audio = DesktopAnswerAudio()
        audio.start(turnID: "first", text: "Waiting for a complete", isFinal: false)
        audio.stop(turnID: "another")
        XCTAssertEqual(audio.turnID, "first")
        audio.stop()
        audio.update("This first answer arrived too late.", turnID: "first", isFinal: true)
        XCTAssertNil(audio.turnID)

        audio.start(turnID: "second", text: "", isFinal: false)
        audio.update("An older answer arrived.", turnID: "first", isFinal: true)
        XCTAssertEqual(audio.turnID, "second")
        audio.stop()
    }
}

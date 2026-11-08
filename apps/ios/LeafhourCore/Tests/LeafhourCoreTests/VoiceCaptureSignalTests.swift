import XCTest
@testable import LeafhourCore

final class VoiceCaptureSignalTests: XCTestCase {
    func testChineseAppLanguageWinsOverEnglishRegionalLocale() {
        XCTAssertEqual(VoiceRecognitionSettings.localeIdentifier(
            preferredLanguages: ["zh-Hans-SG", "en-SG"],
            supportedIdentifiers: ["en-US", "zh-TW", "zh-CN"], fallbackIdentifier: "en-SG"), "zh-CN")
    }

    func testTraditionalChineseDoesNotFallBackToSimplifiedWhenItsScriptIsAvailable() {
        XCTAssertEqual(VoiceRecognitionSettings.localeIdentifier(
            preferredLanguages: ["zh-Hant-HK"], supportedIdentifiers: ["zh-CN", "zh-TW", "zh-HK"],
            fallbackIdentifier: "en-US"), "zh-HK")
    }

    func testExactUserDialectWinsAndUnsupportedLanguagesUseTheNextUserPreference() {
        XCTAssertEqual(VoiceRecognitionSettings.localeIdentifier(
            preferredLanguages: ["en-GB"], supportedIdentifiers: ["en-US", "en-GB"], fallbackIdentifier: "en-US"), "en-GB")
        XCTAssertEqual(VoiceRecognitionSettings.localeIdentifier(
            preferredLanguages: ["xx-XX", "fr-CA"], supportedIdentifiers: ["en-US", "fr-FR", "fr-CA"],
            fallbackIdentifier: "en-US"), "fr-CA")
        XCTAssertNil(VoiceRecognitionSettings.localeIdentifier(
            preferredLanguages: ["xx-XX"], supportedIdentifiers: [], fallbackIdentifier: "en-US"))
    }

    func testRecognitionVocabularyUsesOnlyBoundedProvidedPhrases() {
        let input = ["", "  Leafhour  ", "leafhour", "有限与无限的游戏", "Chapter\n One", String(repeating: "字", count: 81)]
        XCTAssertEqual(VoiceRecognitionSettings.contextualStrings(input), ["Leafhour", "有限与无限的游戏", "Chapter One"])
        XCTAssertTrue(VoiceRecognitionSettings.contextualStrings([]).isEmpty, "No context must stay empty")
        let bounded = VoiceRecognitionSettings.contextualStrings((0..<100).map { "term \($0)" })
        XCTAssertEqual(bounded.count, 32)
        XCTAssertLessThanOrEqual(VoiceRecognitionSettings.contextualStrings((0..<100).map { String(repeating: "字", count: 70) + "\($0)" }).joined().utf16.count, 640)
    }

    func testMicrophoneLevelRepresentsSilenceAndRealSignalWithoutInventedMotion() throws {
        let meter = VoiceInputLevelMeter()
        XCTAssertEqual(try XCTUnwrap(meter.sample(rootMeanSquare: 0, at: 0)), 0)
        XCTAssertEqual(try XCTUnwrap(meter.sample(rootMeanSquare: 0.01, at: 0.1)), 0.4, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(meter.sample(rootMeanSquare: 0.1, at: 0.2)), 0.8, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(meter.sample(rootMeanSquare: 0, at: 0.3)), 0)
        XCTAssertEqual(try XCTUnwrap(meter.sample(rootMeanSquare: .nan, at: 0.4)), 0)
        XCTAssertEqual(try XCTUnwrap(meter.sample(rootMeanSquare: 2, at: 0.5)), 1)
    }

    func testAudioCallbacksPublishNoMoreThanFifteenTimesPerSecond() {
        let meter = VoiceInputLevelMeter()
        var publishedTimes: [Double] = []
        for millisecond in 0..<1000 {
            let time = Double(millisecond) / 1000
            if meter.sample(rootMeanSquare: 0.01, at: time) != nil { publishedTimes.append(time) }
        }
        XCTAssertEqual(publishedTimes.count, 15)
        for pair in zip(publishedTimes, publishedTimes.dropFirst()) {
            XCTAssertGreaterThanOrEqual(pair.1 - pair.0, 1.0 / 15.0)
        }
    }

    func testRetiredAudioTapCannotPublishIntoAnotherRecording() {
        let meter = VoiceInputLevelMeter()
        XCTAssertNotNil(meter.sample(rootMeanSquare: 0.1, at: 0))
        meter.invalidate()
        XCTAssertNil(meter.sample(rootMeanSquare: 0.5, at: 1), "Stopping retires the meter even if a callback was already in flight")
    }
}

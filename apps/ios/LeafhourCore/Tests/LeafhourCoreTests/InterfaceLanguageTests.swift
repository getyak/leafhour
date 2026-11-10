import XCTest
@testable import LeafhourCore

final class InterfaceLanguageTests: XCTestCase {
    func testSystemLanguageMatchesPreferredSupportedLanguage() {
        XCTAssertEqual(InterfaceLanguage.resolve(selection: "system", preferred: ["ja-JP", "en-US"]), .japanese)
        XCTAssertEqual(InterfaceLanguage.resolve(selection: "system", preferred: ["zh-Hant-TW", "en-US"]), .chinese)
        XCTAssertEqual(InterfaceLanguage.resolve(selection: "system", preferred: ["fr-FR", "en-US"]), .english)
        XCTAssertEqual(InterfaceLanguage.resolve(selection: "system", preferred: ["fr-FR"]), .english)
        XCTAssertEqual(InterfaceLanguage.resolve(selection: "ja", preferred: ["zh-CN"]), .japanese)
        XCTAssertEqual(InterfaceLanguage.resolve(selection: "invalid", preferred: ["en-US"]), .english)
    }

    func testExplicitChoicePersistsWithoutChangingAppleLanguagesOrBookSettings() {
        let suite = "InterfaceLanguageTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["zh-Hans"], forKey: "AppleLanguages")
        defaults.set("en", forKey: "book.targetLanguage")
        InterfaceLanguage.saveSelection("ja", defaults: defaults)
        XCTAssertEqual(InterfaceLanguage.current(defaults: defaults, preferred: ["zh-CN"]), .japanese)
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["zh-Hans"])
        XCTAssertEqual(defaults.string(forKey: "book.targetLanguage"), "en")
        InterfaceLanguage.saveSelection("system", defaults: defaults)
        XCTAssertEqual(InterfaceLanguage.current(defaults: defaults, preferred: ["zh-CN"]), .chinese)
    }

    func testOnlyDeclaredCopyIsLocalizedAndInterpolationStaysOpaque() {
        let title = "书房 {0} \"日本語\" 100%"
        let value: InterfaceText = "正在下载《\(title)》…"
        XCTAssertEqual(value.key, "正在下载《{0}》…")
        XCTAssertEqual(value.render(template: "Downloading {0}…"), "Downloading \(title)…")
        XCTAssertEqual(value.render(template: "{0} / {0}"), title + " / " + title)
        XCTAssertEqual(InterfaceCopy.text("an unknown key", language: .japanese), "an unknown key")
        XCTAssertEqual(InterfaceText(stringLiteral: title).render(template: title), title)
    }
}

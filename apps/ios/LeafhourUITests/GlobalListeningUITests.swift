import XCTest

/// Invented, isolated fixture; does not claim real-account or physical audio acceptance.
final class GlobalListeningUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUpWithError() throws { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    override func tearDownWithError() throws { capture("final"); app.terminate() }

    func testShelfPlaybackCapsuleTabsAndSilentRelaunch() throws {
        guard Bundle.main.bundleIdentifier?.hasPrefix("org.leafhour.reader.voice.testing.") == true else {
            throw XCTSkip("Use the isolated org.leafhour.reader.voice.testing build for synthetic library UI acceptance")
        }
        app.launchArguments = ["--get317-acceptance", "--get317-reset", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let searchButton = app.buttons["搜索书房"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 30)); searchButton.tap()
        let search = app.textFields["library-search-field"]
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("GET317 合成验收 · 本机文本")
        if app.keyboards.buttons["搜索"].exists { app.keyboards.buttons["搜索"].tap() }
        else if app.keyboards.buttons["Search"].exists { app.keyboards.buttons["Search"].tap() }
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "阅读，GET317 合成验收 · 本机文本")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 10)); book.press(forDuration: 1)
        let details = app.buttons["书籍详情"]
        XCTAssertTrue(details.waitForExistence(timeout: 5)); details.tap()
        XCTAssertTrue(app.navigationBars["书籍详情"].waitForExistence(timeout: 5))
        let continueReading = app.buttons["book-details-read"]
        XCTAssertTrue(continueReading.isHittable); continueReading.tap()
        let reader = app.textViews["leafhour-epub-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 15))
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let listen = app.buttons["reader-listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5)); listen.tap()
        let play = app.buttons["reader-speech-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10)); play.tap()
        XCTAssertTrue(app.buttons["暂停朗读"].waitForExistence(timeout: 10))
        app.buttons["reader-listening-return"].tap()
        let mini = app.buttons["listening-mini-play"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10)); XCTAssertEqual(mini.label, "暂停听书")
        XCTAssertTrue(app.tabBars.buttons["书房"].isSelected)
        XCTAssertFalse(app.navigationBars["书籍详情"].exists, "Returning from listening must also clear a previously pushed book detail")
        XCTAssertTrue(app.buttons["搜索书房"].exists)
        capture("shelf-full-player")
        app.swipeLeft()
        let chatTab = app.tabBars.buttons["松鼠 AI"]
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: chatTab)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(mini.waitForExistence(timeout: 5)); XCTAssertEqual(mini.label, "暂停听书")
        app.buttons["listening-mini-collapse"].tap()
        XCTAssertEqual(app.buttons["listening-mini-collapse"].label, "展开播放条")
        capture("chat-player-capsule")
        app.buttons["listening-mini-open"].tap()
        XCTAssertTrue(app.buttons["reader-listening-return"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["暂停朗读"].exists, "Expansion reuses live playback")
        app.buttons["reader-listening-return"].tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 10)); XCTAssertTrue(app.tabBars.buttons["书房"].isSelected)
        mini.tap(); XCTAssertEqual(mini.label, "继续听")
        capture("paused-capsule")
        app.terminate()
        app.launchArguments.removeAll { $0 == "--get317-reset" }
        app.launch()
        XCTAssertTrue(mini.waitForExistence(timeout: 30)); XCTAssertEqual(mini.label, "继续听")
        XCTAssertTrue(app.tabBars.buttons["书房"].isSelected)
        XCTAssertEqual(app.buttons["listening-mini-collapse"].label, "收成小胶囊", "A cold launch defaults to the full player")
        capture("silent-relaunch-continue-listening")
        mini.tap()
        let playing = NSPredicate(format: "label == %@", "暂停听书")
        expectation(for: playing, evaluatedWith: mini)
        waitForExpectations(timeout: 5)
        app.tabBars.buttons["松鼠 AI"].tap()
        let wakeComposer = app.buttons["chat-wake-composer"]
        if wakeComposer.exists && wakeComposer.isHittable { wakeComposer.tap() }
        let question = app.textViews["reader-question"].exists ? app.textViews["reader-question"] : app.textFields["reader-question"]
        XCTAssertTrue(question.waitForExistence(timeout: 10)); question.tap()
        let dismiss = app.buttons["chat-dismiss-keyboard"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
        question.typeText("Check playback while typing")
        XCTAssertEqual(question.value as? String, "Check playback while typing")
        XCTAssertTrue(mini.waitForNonExistence(timeout: 5), "The player is hidden while the composer has focus")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists && !keyboard.frame.isEmpty {
            XCTAssertLessThanOrEqual(question.frame.maxY, keyboard.frame.minY + 1)
        }
        capture("typing-hides-player-and-keeps-composer-visible")
        dismiss.tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertEqual(mini.label, "暂停听书", "Hiding the player keeps audio playing")
        mini.tap()
        app.terminate(); app.launch()
        XCTAssertTrue(mini.waitForExistence(timeout: 30)); XCTAssertEqual(mini.label, "继续听")
        app.buttons["listening-mini-open"].tap()
        XCTAssertTrue(app.buttons["reader-listening-settings"].waitForExistence(timeout: 10))
        app.buttons["reader-listening-settings"].tap()
        let stop = app.buttons["结束听书"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5)); stop.tap()
        app.buttons["reader-listening-return"].tap()
        XCTAssertTrue(app.buttons["搜索书房"].waitForExistence(timeout: 10))
        XCTAssertFalse(mini.exists)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["搜索书房"].waitForExistence(timeout: 30))
        XCTAssertFalse(mini.exists, "An explicitly ended session stays dismissed")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

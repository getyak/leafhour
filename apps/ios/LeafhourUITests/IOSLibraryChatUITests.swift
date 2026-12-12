import XCTest
import Vision
import UIKit

/// Isolated DEBUG fixture acceptance; no real account, paid model, microphone hardware or production claims.
final class IOSLibraryChatUITests: XCTestCase {
    private let app = XCUIApplication()
    private let textTitle = "GET317 合成验收 · 本机文本"
    private let markdownTitle = "GET317 合成验收 · Markdown"
    private var reader: XCUIElement { app.textViews["leafhour-epub-reader"] }

    override func setUpWithError() throws { continueAfterFailure = false }
    override func tearDownWithError() throws { capture(name); app.terminate() }

    private func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func require(_ element: XCUIElement, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Missing UI: \(element)\n\(app.debugDescription)", file: file, line: line)
    }
    private func menuAction(_ title: String) -> XCUIElement {
        let item = app.menuItems[title].firstMatch
        return item.waitForExistence(timeout: 1) ? item : app.buttons[title].firstMatch
    }
    private func launch(_ flags: [String] = []) {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--get317-acceptance", "--get317-reset", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + flags
        app.launch()
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.height > self.app.frame.width }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 10), .completed)
        if flags.contains("--ios-library-chat-duplicate") {
            require(app.buttons["保留原书"].firstMatch, timeout: 30)
        } else {
            // A full-screen reader retains the underlying shelf in accessibility.
            // Wait for actual seeded, interactive shelf readiness before tapping its controls.
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
                app.staticTexts["6 本书"].exists && app.buttons["书房显示与排序"].isHittable && !reader.exists
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed, "Expected a fully seeded, uncovered shelf.\n" + app.debugDescription)
        }
    }
    private func layoutList() {
        app.buttons["书房显示与排序"].tap()
        let option = app.buttons["列表"].firstMatch
        if !option.waitForExistence(timeout: 1) { app.buttons["显示方式"].firstMatch.tap() }
        require(option); option.tap()
    }
    private func filter(_ label: String) {
        app.buttons["书房范围"].tap()
        let choice = app.buttons[label].firstMatch; require(choice); choice.tap()
    }
    private func search(_ value: String) {
        if !app.textFields["library-search-field"].exists { app.buttons["搜索书房"].tap() }
        let field = app.textFields["library-search-field"]; require(field)
        if app.buttons["library-search-clear"].exists { app.buttons["library-search-clear"].tap() }
        field.tap(); field.typeText(value)
        let keyboard = app.keyboards.firstMatch
        if keyboard.buttons["搜索"].exists { keyboard.buttons["搜索"].tap() }
        else if keyboard.buttons["Search"].exists { keyboard.buttons["Search"].tap() }
    }
    private func book(_ title: String, selecting: Bool = false) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", (selecting ? "选择，" : "阅读，") + title)).firstMatch
    }
    private func confirmRemoval() {
        let confirm = app.buttons["移除，保留个人记录"].firstMatch
        require(confirm); confirm.tap()
    }

    func testGlobalChatKeyboardComposerAndDirectMarkdownAnswer() {
        launch(["--ios-library-chat-markdown"])
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"], microphone = app.buttons["chat-microphone"], send = app.buttons["reader-question-send"]
        require(input); require(microphone); require(send)
        XCTAssertGreaterThanOrEqual(input.frame.height, 44, "The editable text view includes its resting vertical padding")
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        input.tap(); input.typeText("Show the synthetic Markdown answer.")
        require(app.keyboards.firstMatch)
        XCTAssertTrue(input.isHittable); XCTAssertTrue(send.isHittable)
        XCTAssertLessThan(microphone.frame.midX, input.frame.midX)
        XCTAssertLessThan(input.frame.midX, send.frame.midX)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 2)
        capture("Chat · keyboard keeps growing composer visible")
        send.tap()
        // A rendered text view proves submission completed without interacting with another confirmation.
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成 Markdown 回答")).firstMatch
        require(answer)
        XCTAssertTrue(answer.label.contains("列表甲")); XCTAssertTrue(answer.label.contains("引用内容"))
        XCTAssertTrue(answer.label.contains("let orchard = 1")); XCTAssertTrue(answer.label.contains("果园"))
        XCTAssertFalse(answer.label.contains("**")); XCTAssertFalse(answer.label.contains("```"))
        XCTAssertFalse(app.buttons["确认生成"].exists)
        capture("Chat · native Markdown direct answer")
    }

    func testGlobalAnswerSourceOpensTheDownloadedBookAndReturnsToChat() {
        launch(["--global-chat-answer-source"])
        app.buttons["library-companion"].tap()
        let sources = app.descendants(matching: .any)["chat-answer-sources"].firstMatch
        require(sources); sources.tap()

        let quote = app.staticTexts["GET317 SYNTHETIC c2 paragraph 3."]
        require(quote)
        let jump = app.buttons["在书中查看"].firstMatch
        require(jump); jump.tap()
        require(reader)
        XCTAssertTrue((reader.value as? String)?.contains("CLOUD_ORCHARD_c2_3") == true)

        let returnButton = app.buttons["返回对话"].firstMatch
        if !returnButton.isHittable {
            reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        require(returnButton); returnButton.tap()
        XCTAssertTrue(reader.waitForNonExistence(timeout: 10))
        require(app.navigationBars["松鼠 AI"])
        require(quote)
    }

    func testFetchedHistorySurvivesColdOfflineLaunchWithoutEditingTheDraft() {
        launch(["--ios-library-chat-fetched"])
        app.tabBars.buttons["松鼠 AI"].tap()
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "从其他设备同步的合成回答。")).firstMatch
        require(answer)

        app.terminate()
        app.launchArguments.removeAll { $0 == "--get317-reset" || $0 == "--ios-library-chat-fetched" }
        app.launchArguments.append("--ios-library-chat-fetched-offline")
        app.launch()
        let tab = app.tabBars.buttons["松鼠 AI"]
        require(tab); tab.tap()
        require(app.staticTexts["验收夹具：当前无法读取云端对话。"])
        require(answer, timeout: 6)
    }

    func testInterruptedPartialReplySurvivesRelaunchAndIsReplacedByTheFullReply() {
        launch(["--ios-library-chat-partial"])
        app.tabBars.buttons["松鼠 AI"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input); input.tap(); input.typeText("Explain the lighthouse in this fixture.")
        app.buttons["reader-question-send"].tap()
        let retry = app.buttons["chat-retry-pending-send"]
        require(retry)

        app.terminate()
        app.launchArguments.removeAll { $0 == "--get317-reset" }
        app.launch()
        let tab = app.tabBars.buttons["松鼠 AI"]
        require(tab); tab.tap()
        require(retry)
        let partial = app.staticTexts["The lighthouse is only the beginning."]
        require(partial)
        require(app.staticTexts["回答未完成 · 暂存片段"])
        XCTAssertFalse(app.textViews.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-assistant-message-")).firstMatch.exists)

        retry.tap()
        let full = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成完整回答已恢复")).firstMatch
        require(full)
        XCTAssertFalse(partial.exists)
        XCTAssertFalse(retry.exists)
    }

    func testReturningToAppRecoversAnAlreadySavedReplyWithoutSendingAgain() {
        launch(["--ios-library-chat-reconnect"])
        app.tabBars.buttons["松鼠 AI"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input)
        input.tap()
        input.typeText("Verify recovery after returning to the app.")
        app.buttons["reader-question-send"].tap()
        let retry = app.buttons["chat-retry-pending-send"]
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "换回应用后恢复的合成回答")).firstMatch
        require(retry)
        XCTAssertFalse(answer.exists)

        XCUIDevice.shared.press(.home)
        app.activate()

        require(answer)
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成测试收到重复提交")).firstMatch.exists)
    }

    func testGlobalAnswerSourceOpensTheMatchingEditionAndParagraph() {
        launch(["--global-chat-answer-source-download"])
        app.buttons["library-companion"].tap()
        let sources = app.descendants(matching: .any)["chat-answer-sources"].firstMatch
        require(sources); sources.tap()
        let quote = app.staticTexts["GET317 SYNTHETIC c2 paragraph 3."]
        require(quote)
        let download = app.buttons["在书中查看"].firstMatch
        require(download); download.tap()

        require(reader)
        XCTAssertTrue((reader.value as? String)?.contains("CLOUD_ORCHARD_c2_3") == true)
        let back = app.buttons["返回对话"].firstMatch
        if !back.isHittable { reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        require(back); back.tap()
        XCTAssertTrue(reader.waitForNonExistence(timeout: 10))
        require(quote)
        require(app.buttons["在书中查看"].firstMatch)
    }

    func testCancellingAnAnswerSourceOpenKeepsTheConversationAvailable() {
        launch(["--global-chat-answer-source-slow", "--get317-slow-download"])
        app.buttons["library-companion"].tap()
        let sources = app.descendants(matching: .any)["chat-answer-sources"].firstMatch
        require(sources); sources.tap()
        let download = app.buttons["在书中查看"].firstMatch
        require(download); download.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "chat-source-open-cancel", "取消")).firstMatch
        require(cancel); cancel.tap()

        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        XCTAssertFalse(reader.exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        require(app.staticTexts["GET317 SYNTHETIC c2 paragraph 3."])
        XCTAssertTrue(download.isEnabled)
    }

    func testGlobalChatReturnSendsTheCurrentDraft() {
        launch(["--ios-library-chat-markdown"])
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        let keyboard = app.keyboards.firstMatch
        let sendKey = keyboard.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label ==[c] %@ OR label == %@", "Send", "send", "发送"
        )).firstMatch
        let send = app.buttons["reader-question-send"]
        require(input)
        input.tap()
        input.typeText("   ")
        require(sendKey)
        XCTAssertFalse(send.isEnabled)
        if sendKey.isEnabled {
            sendKey.tap()
            XCTAssertEqual(input.value as? String, "   ")
        }

        let draft = "我当前看过哪些书？"
        input.typeText(draft)
        XCTAssertTrue(send.isEnabled)
        sendKey.tap()
        require(app.textViews.matching(NSPredicate(format: "label CONTAINS %@", draft)).firstMatch)
        require(app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成 Markdown 回答")).firstMatch)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    func testBottomAITabKeepsDraftWhenSwitchingTabs() {
        launch()
        XCTAssertEqual(app.tabBars.buttons.count, 3)
        XCTAssertTrue(app.tabBars.buttons["松鼠 AI"].exists)
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input)
        XCTAssertLessThan(app.navigationBars["松鼠 AI"].frame.minY, app.frame.height * 0.15)
        input.tap(); input.typeText("回到这句话再想一想")
        require(app.keyboards.firstMatch)
        XCTAssertTrue(input.isHittable)
        app.buttons["chat-dismiss-keyboard"].tap()
        app.tabBars.buttons["书房"].tap()
        require(app.buttons["library-companion"])
        app.buttons["library-companion"].tap(); require(input)
        XCTAssertEqual(input.value as? String, "回到这句话再想一想")
        capture("Bottom AI tab · restored draft")
    }

    func testShortChatStopsAtTheSameBoundaryAfterRepeatedSwipes() {
        launch(); app.tabBars.buttons["松鼠 AI"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input); input.tap(); input.typeText("检查短对话底部")
        app.buttons["reader-question-send"].tap()
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成陪读回答")).firstMatch
        require(answer)
        let history = app.scrollViews["reader-conversation-history"]
        history.swipeUp()
        let boundary = answer.frame
        for _ in 0..<6 { history.swipeUp() }
        XCTAssertEqual(answer.frame.minY, boundary.minY, accuracy: 2)
        XCTAssertTrue(answer.isHittable)
        XCTAssertLessThanOrEqual(answer.frame.maxY, app.buttons["chat-wake-composer"].frame.minY + 1)
        capture("Short conversation · finite bottom")
    }

    func testLongQuestionCanFoldExpandAndCopyItsCompleteSource() {
        launch()
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input); input.tap()
        let original = "GET385 长问题。" + String(repeating: "想慢一点把眼前的问题辨认清楚，不急着给出答案。", count: 20) + "GET385-QUESTION-END"
        input.typeText(original); app.buttons["reader-question-send"].tap()
        require(app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成陪读回答")).firstMatch)
        let expand = app.buttons["chat-question-expand"].firstMatch
        require(expand); XCTAssertTrue(expand.isHittable)
        XCTAssertGreaterThanOrEqual(expand.frame.height + 0.01, 44)
        let question = app.textViews.matching(NSPredicate(format: "label BEGINSWITH %@", "GET385 长问题。")).firstMatch
        require(question)
        question.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2)).press(forDuration: 1.1)
        let copy = app.buttons["复制"].firstMatch; require(copy); copy.tap()
        let wake = app.buttons["chat-wake-composer"]; require(wake); wake.tap()
        require(input); input.tap(); input.press(forDuration: 1.1)
        let paste = app.menuItems.matching(NSPredicate(format: "label == %@ OR label == %@", "粘贴", "Paste")).firstMatch
        require(paste); paste.tap()
        XCTAssertTrue((input.value as? String) == original, "Copy and native paste must preserve the entire folded question")
        app.scrollViews["reader-conversation-history"].swipeDown()
        for _ in 0..<6 where !expand.isHittable { app.scrollViews["reader-conversation-history"].swipeDown() }
        expand.tap()
        XCTAssertTrue(question.label.contains("GET385-QUESTION-END"))
        let fold = app.buttons["chat-question-expand"].firstMatch
        XCTAssertEqual(fold.label, "收起问题"); fold.tap()
        XCTAssertFalse(question.label.contains("GET385-QUESTION-END"))
        capture("long-question-fold-and-complete-copy")
    }

    func testMessageLongPressQuotesLikesAndWakesTheQuietComposer() {
        launch()
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input); input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { input.tap() }
        require(app.keyboards.firstMatch); input.typeText("第一句问题")
        app.buttons["reader-question-send"].tap()
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成陪读回答")).firstMatch
        require(answer)
        require(app.buttons["chat-wake-composer"])
        answer.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).press(forDuration: 1.1)
        let quote = menuAction("引用"); require(quote); quote.tap()
        require(app.descendants(matching: .any)["chat-message-reference"].firstMatch)
        require(input); input.tap(); require(app.keyboards.firstMatch)
        input.typeText("接着解释一下")
        app.buttons["reader-question-send"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "回复 松鼠")).firstMatch
        require(saved); XCTAssertTrue(saved.label.contains("合成陪读回答"))
        capture("message-reference-follow-up")
        let latest = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成陪读回答")).allElementsBoundByIndex.last!
        latest.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).press(forDuration: 1.1)
        let reactions = menuAction("表情"); require(reactions); reactions.tap()
        let like = menuAction("👍"); require(like); like.tap()
        let badge = app.buttons["已标记 👍，点按取消"].firstMatch
        require(badge); badge.tap()
        XCTAssertFalse(badge.exists)
        app.buttons["chat-wake-composer"].tap(); require(input); XCTAssertTrue(input.isHittable)
        capture("quiet-composer-woken")
    }

    func testMessageReactionMultiselectAndArtisticSharePreview() {
        launch()
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input); input.tap(); input.typeText("把这段想法留下来")
        app.buttons["reader-question-send"].tap()
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成陪读回答")).firstMatch
        require(answer)
        capture("Chat · asymmetric bubbles")
        answer.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).press(forDuration: 1.1)
        let reactions = app.menuItems["表情"].firstMatch
        if reactions.waitForExistence(timeout: 3) { reactions.tap() } else { app.buttons["表情"].firstMatch.tap() }
        let insight = app.menuItems["💡"].firstMatch
        if insight.waitForExistence(timeout: 3) { insight.tap() } else { app.buttons["💡"].firstMatch.tap() }
        require(app.buttons["已标记 💡，点按取消"].firstMatch)
        capture("Chat · reaction stays attached to its message")
        answer.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).press(forDuration: 1.1)
        let select = app.menuItems["多选"].firstMatch
        if select.waitForExistence(timeout: 3) { select.tap() } else { app.buttons["多选"].firstMatch.tap() }
        require(app.staticTexts["已选 1 条"])
        app.buttons["分享 / 转发"].firstMatch.tap()
        require(app.navigationBars["分享对话"])
        require(app.images["chat-share-preview"])
        let context = app.switches["chat-share-context"]
        require(context); context.tap()
        for style in ["书页", "划线", "墨色"] {
            app.segmentedControls["chat-share-style"].buttons[style].tap()
            capture("Chat share · " + style + " · explicit adjacent context")
        }
        XCTAssertTrue(app.buttons["chat-share-long-image"].isEnabled)
        app.buttons["完成"].firstMatch.tap()
        app.buttons["全选"].firstMatch.tap()
        require(app.staticTexts["已选 2 条"])
        XCTAssertLessThanOrEqual(app.buttons["分享 / 转发"].firstMatch.frame.maxY, app.tabBars.firstMatch.frame.minY + 1, "Message actions must remain entirely above the native tab bar")
        capture("Chat · ordered multiple selection")
        app.buttons["复制"].firstMatch.tap()
        app.buttons["取消"].firstMatch.tap()
        require(app.buttons["chat-wake-composer"])
    }

    func testBrowsingHistoryKeepsItsPositionWhenReplyFinishesAndCanReturnToLatest() {
        verifyLatestNavigation()
    }

    func testAccessibleDarkChatKeepsLatestNavigationAboveTheComposer() {
        verifyLatestNavigation(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "-AppleInterfaceStyle", "Dark"])
    }

    func testLandscapeHistoryKeepsLatestAndDraftInOneTypingRow() {
        launch(["--reading-craft-history", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["library-companion"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.width > self.app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed)
        let input = app.descendants(matching: .any)["reader-question"], send = app.buttons["reader-question-send"]
        require(input); input.tap(); input.typeText("第一句合成问题"); send.tap()
        require(app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成回答末尾")).firstMatch)
        let history = app.scrollViews["reader-conversation-history"], latest = app.buttons["chat-latest"]
        // The full tab's landscape viewport includes the overlaid navigation
        // bar. Keep this drag inside the visible history, above the composer.
        history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 0.05,
            thenDragTo: history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
        require(latest)
        app.buttons["chat-wake-composer"].tap(); require(input); input.tap(); input.typeText("保留横屏草稿")
        let dismiss = app.buttons["chat-dismiss-keyboard"]; require(dismiss); dismiss.tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !self.app.keyboards.firstMatch.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 8), .completed)
        require(latest)
        XCTAssertEqual(latest.frame.midY, send.frame.midY, accuracy: 1)
        XCTAssertGreaterThanOrEqual(latest.frame.height, 44)
        XCTAssertLessThanOrEqual(send.frame.maxY, history.frame.maxY + 1)
        XCTAssertEqual(input.value as? String, "保留横屏草稿")
        capture("landscape-history-latest-and-draft")
        latest.tap()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !latest.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed)
        XCTAssertEqual(input.value as? String, "保留横屏草稿")
    }

    private func verifyLatestNavigation(extra: [String] = []) {
        launch(["--reading-craft-history"] + extra)
        app.buttons["library-companion"].tap()
        let input = app.descendants(matching: .any)["reader-question"]
        require(input); input.tap(); input.typeText("第一句合成问题")
        app.buttons["reader-question-send"].tap()
        let wake = app.buttons["chat-wake-composer"], latest = app.buttons["chat-latest"]
        require(wake)
        let history = app.scrollViews["reader-conversation-history"]
        // Wait for the fixture's delayed final response before browsing.
        let answer = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成回答末尾")).firstMatch
        require(answer)
        // Normalize any restored history position before browsing explicitly.
        if latest.exists {
            latest.tap()
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !latest.exists }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 8), .completed)
        }
        let oldAnswer = app.textViews.matching(identifier: answer.identifier)
            .matching(NSPredicate(format: "label CONTAINS %@", "合成回答末尾")).firstMatch
        history.swipeDown()
        require(latest)
        XCTAssertTrue(latest.isHittable)
        XCTAssertGreaterThanOrEqual(latest.frame.height, 44)
        XCTAssertGreaterThanOrEqual(latest.frame.minX, wake.frame.maxX - 1)
        XCTAssertLessThanOrEqual(latest.frame.maxY, wake.frame.maxY + 1)
        capture("history-latest-control")
        latest.tap()
        let atLatest = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !latest.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [atLatest], timeout: 8), .completed)
        wake.tap(); require(input); input.tap(); input.typeText("第二句合成问题")
        app.buttons["reader-question-send"].tap()
        require(app.buttons["停止回答"].firstMatch)
        history.swipeDown()
        require(latest)
        for _ in 0..<4 where !oldAnswer.exists || !oldAnswer.isHittable { history.swipeDown() }
        XCTAssertTrue(oldAnswer.isHittable, "Browse to the same earlier answer before recording its position")
        let oldAnswerY = oldAnswer.frame.minY
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !self.app.buttons["停止回答"].firstMatch.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 20), .completed)
        XCTAssertTrue(latest.exists, "Reply completion must not pull the reader to the bottom")
        XCTAssertEqual(oldAnswer.frame.minY, oldAnswerY, accuracy: 3, "The same earlier answer must stay in the same place through streaming and completion")
        if extra.isEmpty {
            wake.tap(); require(input); input.tap(); require(app.keyboards.firstMatch)
            XCTAssertEqual(oldAnswer.frame.minY, oldAnswerY, accuracy: 3, "Waking the keyboard while browsing must preserve the passage")
            history.swipeDown()
        }
        capture("completed-reply-preserves-browsing")
        latest.tap()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !latest.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed)
        XCTAssertTrue(wake.isHittable || input.isHittable)
        XCTAssertTrue(answer.exists, "Returning to latest must retain the actual answer text")
        if extra.isEmpty {
            if wake.exists { wake.tap() }
            require(input); input.tap(); input.typeText("第三句合成问题")
            app.buttons["reader-question-send"].tap(); require(app.buttons["停止回答"].firstMatch)
            let completed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !self.app.buttons["停止回答"].firstMatch.exists }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 25), .completed)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate; request.recognitionLanguages = ["zh-Hans", "en-US"]
            do {
                let image = XCUIScreen.main.screenshot().image
                let cgImage = try XCTUnwrap(image.cgImage)
                try VNImageRequestHandler(cgImage: cgImage).perform([request])
                let visible = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined().uppercased()
                    .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
                XCTAssertTrue(visible.contains("ROUND3END"), "The newest reply's ending must be physically visible, not merely present in accessibility.\n" + visible)
            } catch { XCTFail("Could not verify the visible reply ending: \(error)") }
            let newest = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "ROUND3END")).firstMatch
            require(newest)
            let bottomFrame = newest.frame
            for _ in 0..<6 { history.swipeUp() }
            XCTAssertEqual(newest.frame.minY, bottomFrame.minY, accuracy: 3, "Repeated bottom gestures must not grow blank space after older replies enter lazy history")
            XCTAssertLessThanOrEqual(newest.frame.maxY, app.buttons["chat-wake-composer"].frame.minY + 1)
            capture("third-exchange-latest-ending-visible")
            for _ in 0..<12 where !oldAnswer.exists || !oldAnswer.isHittable { history.swipeDown() }
            XCTAssertTrue(oldAnswer.isHittable, "The first exchange must remain reachable after it moves into older history")
            capture("older-history-remains-readable")
            require(latest); latest.tap()
        }
    }

    func testSingleAndMultipleLocalRemovalRemainRecoverable() {
        launch(); layoutList(); filter("全部"); search(textTitle)
        let actions = app.buttons["书籍操作，" + textTitle]; require(actions); actions.tap()
        app.buttons["从书架移除"].firstMatch.tap(); confirmRemoval()
        filter("已移除")
        let recovery = app.buttons["书籍操作，" + textTitle]; require(recovery); recovery.tap()
        app.buttons["恢复到书架"].firstMatch.tap()
        filter("全部"); require(book(textTitle))
        search("GET317 合成验收")
        app.buttons["library-select-books"].tap()
        for title in [markdownTitle, textTitle] {
            let selected = book(title, selecting: true)
            for _ in 0..<4 where !selected.isHittable {
                if app.collectionViews.firstMatch.exists { app.collectionViews.firstMatch.swipeUp() }
                else { app.swipeUp() }
            }
            require(selected); selected.tap()
        }
        let remove = app.buttons["library-selection-remove-restore"]; require(remove); remove.tap(); confirmRemoval()
        filter("已移除"); require(app.staticTexts["2 本书"])
        capture("Library · removed collection keeps two local books")
        app.buttons["library-select-books"].tap()
        for title in [markdownTitle, textTitle] { let selected = book(title, selecting: true); require(selected); selected.tap() }
        let restore = app.buttons["library-selection-remove-restore"]; require(restore); restore.tap()
        require(app.staticTexts["0 本书"])
        app.buttons["完成"].firstMatch.tap()
        filter("全部"); search(textTitle); require(book(textTitle))
        search(markdownTitle); require(book(markdownTitle))
    }

    func testDuplicateLocalImportOffersAllThreeChoicesThroughRealImportPipeline() {
        for (choice, expectedCount) in [("保留原书", "6 本书"), ("替换书籍", "6 本书"), ("作为新书添加", "7 本书")] {
            launch(["--ios-library-chat-duplicate"])
            for label in ["保留原书", "替换书籍", "作为新书添加"] { require(app.buttons[label].firstMatch) }
            capture("Duplicate source · " + choice)
            app.buttons[choice].firstMatch.tap()
            require(app.buttons["library-import-open"], timeout: 30)
            filter("全部"); require(app.staticTexts[expectedCount])
            app.terminate()
        }
    }

    func testSystemStatusBarHidesOnlyWhileReading() {
        launch(); layoutList(); filter("全部"); search(textTitle)
        let visibleClock = clockInk()
        XCTAssertGreaterThan(visibleClock, 30, "The library screenshot must contain the visible clock")
        book(textTitle).tap(); require(reader)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.clockInk() < visibleClock / 10 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed, "The clock's actual pixels must disappear while reading")
        capture("Quiet reader · system time and status bar hidden")
        let back = app.buttons["返回书房"]
        if !back.isHittable { reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        require(back); back.tap()
        require(app.buttons["书房显示与排序"])
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.clockInk() > 30 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
        capture("Library · ordinary status bar restored")
    }
    // iOS 26 draws the clock outside the app's accessibility hierarchy. Check
    // the real top-left clock pixels on this portrait iPhone fixture instead.
    private func clockInk() -> Int {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return 0 }
        let rect = CGRect(x: Double(image.width) * 0.08, y: Double(image.height) * 0.02,
                          width: Double(image.width) * 0.22, height: Double(image.height) * 0.035).integral
        guard let clock = image.cropping(to: rect) else { return 0 }
        var pixels = [UInt8](repeating: 0, count: clock.width * clock.height * 4)
        guard let context = CGContext(data: &pixels, width: clock.width, height: clock.height, bitsPerComponent: 8,
                                      bytesPerRow: clock.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(clock, in: CGRect(x: 0, y: 0, width: clock.width, height: clock.height))
        return stride(from: 0, to: pixels.count, by: 4).reduce(0) { count, index in
            count + (pixels[index] < 100 && pixels[index + 1] < 100 && pixels[index + 2] < 100 && pixels[index + 3] > 200 ? 1 : 0)
        }
    }
}

import XCTest
import UIKit
import Vision

/// Isolated synthetic books; no account, paid AI or physical audio acceptance.
final class ImmersiveReaderUITests: XCTestCase {
    private let app = XCUIApplication()
    private var reader: XCUIElement {
        let text = app.textViews["leafhour-epub-reader"]
        return text.exists ? text : app.descendants(matching: .any)["leafhour-pdf-reader"].firstMatch
    }
    override func setUpWithError() throws { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    override func tearDownWithError() throws { capture("final"); XCUIDevice.shared.orientation = .portrait; app.terminate() }
    private func require(_ element: XCUIElement, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), app.debugDescription, file: file, line: line)
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); attachment.name = "Immersive-" + name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func open(_ style: String = "Light", extra: [String] = [], title: String = "GET317 合成验收 · 本机文本", searchForBook: Bool = true) {
        app.launchArguments = ["--get317-acceptance", "--get317-reset", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-AppleInterfaceStyle", style] + extra
        app.launch()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.reader.exists || self.app.buttons["书房显示与排序"].exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 25), .completed)
        if reader.exists { wake(); app.buttons["返回书房"].tap() }
        require(app.buttons["书房显示与排序"], timeout: 25)
        if searchForBook {
            app.buttons["搜索书房"].tap()
            let search = app.textFields["library-search-field"]; require(search); search.tap(); search.typeText(title)
            if app.keyboards.buttons["搜索"].exists { app.keyboards.buttons["搜索"].tap() }
            else if app.keyboards.buttons["Search"].exists { app.keyboards.buttons["Search"].tap() }
        }
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "阅读，" + title)).firstMatch
        require(book); book.tap()
        // Resolve the native kind after the book opens, not while both views
        // are still absent during the library transition.
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.reader.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 15), .completed)
        require(reader)
    }
    private func wake() {
        let contents = app.buttons["reader-contents"]
        if contents.exists && contents.isHittable { return }
        let grip = app.buttons["显示阅读进度、目录、搜索与记录"]
        if grip.exists && grip.isHittable { grip.tap() }
        else { reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        require(contents)
    }
    private func select() {
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).press(forDuration: 1.2)
        require(app.descendants(matching: .any)["reader-selection-dock"].firstMatch)
    }
    func testAccountNotesAppearInTheReaderAndRemainAvailableOffline() {
        open(extra: ["--reader-account-notes"], title: "GET317 合成验收 · 双译")
        func openRecords() {
            wake()
            let tools = app.buttons["reader-more"]
            require(tools); tools.tap()
            let records = app.buttons["我的记录"]
            require(records); records.tap()
        }
        let note = app.staticTexts["这条笔记来自网页版。"]
        openRecords()
        require(note)
        let close = app.buttons["reader-tool-continue"]
        require(close); close.tap()
        require(reader)

        XCUIDevice.shared.press(.home)
        app.activate()
        openRecords()
        require(app.staticTexts["离线显示此前同步的笔记"])
        require(note)
        let source = app.buttons["回到原句"]
        require(source); source.tap()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !note.exists && (self.reader.value as? String)?.contains("GET317 SYNTHETIC c2") == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed, app.debugDescription)
    }

    func testChooseCloudProgressWhileTheReaderIsOpen() throws {
        open(extra: ["--reader-position-conflict"], title: "GET317 合成验收 · 双译")
        let choice = app.buttons["reader-position-choice"]
        require(choice, timeout: 8)
        let cloudLocation = app.descendants(matching: .any)["reader-position-cloud-location"].firstMatch
        require(cloudLocation)
        XCTAssertTrue((cloudLocation.value as? String)?.contains("第 4 段") == true)
        XCTAssertTrue((reader.value as? String)?.contains("GET317 SYNTHETIC c1") == true)
        choice.tap()
        let cloud = app.buttons["从云端位置继续"]
        require(cloud); cloud.tap()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (self.reader.value as? String)?.contains("GET317 SYNTHETIC c2") == true && !choice.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed, app.debugDescription)
    }

    func testKeepCurrentDeviceProgressWhileTheReaderIsOpen() throws {
        open(extra: ["--reader-position-conflict"], title: "GET317 合成验收 · 双译")
        let choice = app.buttons["reader-position-choice"]
        require(choice, timeout: 8)
        XCTAssertTrue((reader.value as? String)?.contains("GET317 SYNTHETIC c1") == true)
        choice.tap()
        let local = app.buttons["使用此设备的位置"]
        require(local); local.tap()
        let kept = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (self.reader.value as? String)?.contains("GET317 SYNTHETIC c1") == true && !choice.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [kept], timeout: 10), .completed, app.debugDescription)
    }

    func testAccountNotesIdentifyTheNoteThatRemainsOnThisDevice() {
        open(extra: ["--reader-account-notes", "--reader-note-sync-status"], title: "GET317 合成验收 · 双译")
        wake()
        let tools = app.buttons["reader-more"]
        require(tools); tools.tap()
        let records = app.buttons["我的记录"]
        require(records); records.tap()
        let recent = app.staticTexts["这条笔记已保存在此设备。"]
        let older = app.staticTexts["这条笔记来自网页版。"]
        require(recent)
        require(older)
        XCTAssertLessThan(recent.frame.minY, older.frame.minY, "The newer saved note comes before older account history.")
        let status = app.descendants(matching: .any).matching(identifier: "reader-note-sync-status").firstMatch
        require(status)
        XCTAssertTrue(status.label.contains("已保存在此设备"), status.debugDescription)
        XCTAssertTrue(status.label.contains("等待同步") || status.label.contains("同步未确认"))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "reader-note-sync-status").count, 1)
    }

    func testOriginalAccountNoteRevealsItsPassageWhileReadingATranslation() {
        open(extra: ["--reader-account-notes"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: true, vertical: true)
        wake()
        let tools = app.buttons["reader-more"]
        require(tools); tools.tap()
        let records = app.buttons["我的记录"]
        require(records); records.tap()
        let note = app.staticTexts["这条笔记来自网页版。"]
        require(note)

        let source = app.buttons["回到原句"]
        require(source); source.tap()
        let revealed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let text = self.reader.value as? String ?? ""
            return !note.exists && text.contains("GET317 SYNTHETIC c2 paragraph 4.")
                && text.contains("收起") && text.contains("GET317 合成直译")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [revealed], timeout: 10), .completed, app.debugDescription)
    }

    func testParagraphSelectionKeepsItsActionsAndCountWhileTurningPages() throws {
        open(extra: ["--reader-navigation-trace"])
        let readerFrame = reader.frame
        select()
        let begin = app.buttons["reader-selection-multiple"]
        require(begin); begin.tap()

        let count = app.staticTexts["reader-paragraph-count"]
        require(count)
        XCTAssertEqual(count.label, "已选 1 段")
        let before = try settledBody()
        let next = app.buttons["reader-paragraph-next"]
        require(next); next.tap()
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let body = try? self.bodyImage() else { return false }
            return body != before
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 8), .completed)
        _ = try settledBody()
        XCTAssertEqual(count.label, "已选 1 段")

        let origin = app.coordinate(withNormalizedOffset: .zero)
        let nextParagraph = origin.withOffset(CGVector(dx: readerFrame.minX + readerFrame.width * 0.35,
                                                       dy: readerFrame.minY + readerFrame.height * 0.3))
        nextParagraph.press(forDuration: 1.2)
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "已选 2 段"), object: count)
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["reader-paragraph-copy"].isHittable)
        XCTAssertTrue(app.buttons["reader-paragraph-share"].isHittable)
        XCTAssertTrue(app.buttons["reader-paragraph-ai"].isHittable)
        capture("two-selected-paragraphs")
        app.buttons["reader-paragraph-copy"].tap()
        XCTAssertEqual(app.buttons["reader-paragraph-copy"].label, "已复制")
        app.buttons["reader-paragraph-share"].tap()
        require(app.buttons["book-share-copy-text"])
        let closeShare = app.buttons["book-share-complete"]
        require(closeShare); closeShare.tap()
        require(count)
        XCTAssertEqual(count.label, "已选 2 段")
        app.buttons["reader-paragraph-ai"].tap()
        require(app.descendants(matching: .any)["chat-source-context"].firstMatch)
        let quoteCount = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "引用的原文 · 2 段")).firstMatch
        require(quoteCount)
        app.buttons["reader-chat-return"].tap()
        require(count)
        app.buttons["reader-paragraph-done"].tap()
        XCTAssertFalse(count.exists)
    }

    func testBookIdeasPageChoiceSaveAndSourceRoundTrip() {
        open(extra: ["--book-feed-fixture", "--book-feed-agent-fixture"], title: "Finite and Infinite Games", searchForBook: false)
        wake()
        app.buttons["reader-contents"].tap()
        let entry = app.buttons["reader-book-feed"]
        require(entry); entry.tap()
        require(app.staticTexts["book-feed-position-purpose"])
        XCTAssertFalse(app.buttons["book-feed-option-purpose-1"].exists)
        capture("book-feed-quiet")
        app.buttons["book-feed-exercise-purpose"].tap()
        let firstChoice = app.buttons["book-feed-option-purpose-1"]
        require(firstChoice); firstChoice.tap()
        let pending = app.buttons["book-feed-agent-cancel-purpose"]
        require(pending)
        pending.tap()
        require(firstChoice); firstChoice.tap()
        require(pending)
        require(app.staticTexts["球场只剩半块"])
        capture("book-feed-agent-first-scene")
        let nextMove = app.buttons["book-feed-agent-option-purpose-0"]
        require(nextMove); nextMove.tap()
        require(app.staticTexts["小周来带新人"])
        capture("book-feed-first")
        let replay = app.buttons["book-feed-agent-replay-purpose"]
        require(replay); replay.tap()
        require(firstChoice)

        app.buttons["book-feed-exercise-purpose"].tap()
        let feed = app.scrollViews["book-feed-pages"]
        require(feed); feed.swipeUp()
        require(app.staticTexts["book-feed-position-levels"])
        feed.swipeUp()
        require(app.staticTexts["book-feed-position-rules"])
        app.buttons["book-feed-exercise-rules"].tap()
        let option = app.buttons["book-feed-option-rules-1"]
        require(option); option.tap()
        let feedback = app.staticTexts["book-feed-feedback-rules-1"]
        require(feedback)
        require(app.staticTexts["book-feed-agent-error-rules"])
        capture("book-feed-choice")

        let save = app.buttons["book-feed-save-rules"]
        require(save); save.tap()
        app.buttons["book-feed-index"].tap()
        let saved = app.buttons["book-feed-saved-rules"]
        require(saved); saved.tap()
        require(app.staticTexts["book-feed-position-rules"])
        let deep = app.buttons["book-feed-deep-rules"]
        require(deep); deep.tap()
        require(app.staticTexts["book-feed-interpretation-rules"])
        let source = app.buttons["book-feed-source-rules"]
        require(source); source.tap()
        require(app.textViews["leafhour-epub-reader"])
        XCTAssertFalse(app.buttons["book-feed-continue"].exists)
        XCTAssertFalse(app.buttons["reader-back-to-feed"].isHittable)
        XCTAssertTrue((reader.value as? String)?.contains("A finite game is played") == true)
        capture("book-feed-source")
        wake()
        let back = app.buttons["reader-back-to-feed"]
        require(back); back.tap()
        require(app.staticTexts["book-feed-position-rules"])
        require(feedback)
        require(app.staticTexts["book-feed-interpretation-rules"])
        app.buttons["book-feed-close"].tap()
        require(reader)

        wake()
        app.buttons["返回书房"].tap()
        let shelfBook = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "阅读，Finite and Infinite Games")).firstMatch
        require(shelfBook); shelfBook.press(forDuration: 1)
        let ideas = app.buttons["shelf-book-feed"]
        require(ideas); ideas.tap()
        require(app.staticTexts["book-feed-position-rules"])
        XCTAssertFalse(app.buttons["root-tab-2"].isHittable)
        capture("book-feed-shelf-fullscreen")
        require(source); source.tap()
        let openedSource = app.textViews["leafhour-epub-reader"]
        require(openedSource)
        XCTAssertTrue((openedSource.value as? String)?.contains("A finite game is played") == true)
    }
    func testBookroomBackCoverAndListeningReturn() {
        open(extra: ["--book-feed-fixture"], title: "Finite and Infinite Games", searchForBook: false)
        wake()
        app.buttons["返回书房"].tap()
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "阅读，Finite and Infinite Games")).firstMatch
        require(book)
        capture("bookroom-shelf")
        func openCover() {
            book.press(forDuration: 1)
            let cover = app.buttons["shelf-back-cover"]
            require(cover); cover.tap()
            require(app.buttons["back-cover-share"])
        }
        openCover()
        let thought = app.descendants(matching: .any)["back-cover-thought"].firstMatch
        require(thought); thought.tap(); thought.typeText("Keep playing.")
        let save = app.buttons["back-cover-save"]
        require(save); save.tap()
        require(book)
        openCover()
        XCTAssertEqual(thought.value as? String, "Keep playing.")
        capture("bookroom-back-cover")
        app.buttons["关闭"].firstMatch.tap()
        require(book)
        book.press(forDuration: 1)
        let ideas = app.buttons["shelf-book-feed"]
        require(ideas); ideas.tap()
        let listen = app.buttons["book-feed-listen-purpose"]
        require(listen); listen.tap()
        require(app.buttons["reader-speech-play"])
        capture("bookroom-listening")
        let read = app.buttons["reader-listening-read"]
        require(read); read.tap()
        require(app.textViews["leafhour-epub-reader"])
        XCTAssertTrue((reader.value as? String)?.contains("A finite game is played") == true)
        wake()
        let back = app.buttons["reader-back-to-feed"]
        require(back); back.tap()
        require(app.staticTexts["book-feed-position-purpose"])
    }

    private func expandListeningTray() {
        let reveal = app.buttons["reader-listening-reveal"]
        if reveal.exists && reveal.isHittable { reveal.tap() }
        require(app.buttons["reader-listening-hide"])
    }
    func testCloudNarrationConsentAndVoiceChoicesStayInThePlayer() {
        open(extra: ["--reader-narration-consent"], title: "GET317 合成验收 · 双译")
        XCTAssertFalse(app.buttons["reader-inline-listen"].exists)
        capture("reading-without-a-player")
        wake()
        app.buttons["reader-listen"].tap()
        let play = app.buttons["reader-speech-play"]; require(play)
        play.tap()
        let review = app.buttons["reader-speech-consent-open"]; require(review)
        capture("listening-consent-recovery")
        review.tap()
        require(app.staticTexts["使用豆包朗读时，待朗读的文字会发送到火山引擎中国区。"])
        capture("listening-speech-consent")
        app.buttons["reader-speech-consent-cancel"].tap()
        require(review); review.tap()
        let consent = app.buttons["reader-speech-consent-confirm"]; require(consent); consent.tap()
        require(app.staticTexts["合成验收已恢复云端请求"])
        let menu = app.buttons["reader-listening-settings"]; require(menu); menu.tap()
        let settings = app.buttons["声音与语速"]
        require(settings); settings.tap()
        let voices = app.buttons["reader-speech-voice-settings"]; require(voices); voices.tap()
        let standard = app.buttons["reader-speech-voice-natural-auto"]; require(standard)
        XCTAssertFalse(app.buttons["reader-speech-voice-natural-seed"].exists)
        require(app.buttons["reader-speech-voice-natural-qwen"])
        require(app.buttons["reader-speech-voice-system"])
        capture("grouped-narration-voices")
    }
    private func scrollListeningTextUp(_ transcript: XCUIElement, beside tray: XCUIElement, above ceiling: CGFloat) {
        let frame = transcript.frame
        XCTAssertGreaterThan(ceiling - frame.minY, 32, "An exposed strip of transcript must remain available for scrolling")
        let gutterX: CGFloat = 8
        let landscape = XCUIDevice.shared.orientation.isLandscape
        let canSwipeBesideTray = landscape && frame.minX + gutterX < tray.frame.minX
        let safeBottom = landscape ? frame.maxY - 44 : frame.minY + frame.height * 0.76
        let bottom = canSwipeBesideTray ? safeBottom : min(ceiling, safeBottom)
        let startY = bottom - frame.minY - 12
        let origin = transcript.coordinate(withNormalizedOffset: .zero)
        // A swipe in the gutter cannot become native text selection when the simulator is busy.
        origin.withOffset(CGVector(dx: gutterX, dy: startY)).press(forDuration: 0.01,
            thenDragTo: origin.withOffset(CGVector(dx: gutterX, dy: 8)), withVelocity: .fast, thenHoldForDuration: 0)
    }
    func testReadingGuideShowsThreeDirectFollowUpsAndKeepsThemAfterAnAnswer() {
        open(title: "GET317 合成验收 · 双译")
        XCTAssertFalse(app.buttons["reader-reading-guide-open"].exists)
        wake()
        let companion = app.buttons["reader-ai"]; require(companion); companion.tap()
        require(app.navigationBars["旁注"])
        require(app.otherElements["reader-reading-guide-content"])
        XCTAssertTrue(app.staticTexts["阅读前导"].isHittable)
        capture("reading-guide-in-companion")
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-follow-up-"))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in choices.count == 3 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        let history = app.scrollViews["reader-conversation-history"]
        for _ in 0..<10 {
            let frame = choices.element(boundBy: 0).frame
            let source = app.otherElements["chat-source-context"]
            let bottom = source.exists ? min(history.frame.maxY, source.frame.minY) : history.frame.maxY
            if frame.minY >= history.frame.minY && frame.maxY <= bottom { break }
            history.swipeUp()
        }
        let source = app.otherElements["chat-source-context"]
        let bottom = source.exists ? min(history.frame.maxY, source.frame.minY) : history.frame.maxY
        XCTAssertGreaterThanOrEqual(choices.element(boundBy: 0).frame.minY, history.frame.minY)
        XCTAssertLessThanOrEqual(choices.element(boundBy: 0).frame.maxY, bottom + 2)
        capture("reading-guide-three-choices")
        choices.element(boundBy: 0).tap(); require(app.navigationBars["旁注"])
        let answer = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-assistant-message-")).firstMatch
        require(answer)
        XCTAssertGreaterThanOrEqual(choices.count, 3)
        let lastChoice = choices.element(boundBy: choices.count - 1)
        for _ in 0..<8 { if lastChoice.isHittable { break }; history.swipeUp() }
        XCTAssertTrue(lastChoice.isHittable)
        XCTAssertTrue(app.otherElements["reader-reading-guide-content"].exists)
        capture("answer-three-followups")
    }
    func testContentsSearchPlacesBodyHitsUnderTheirRealChapter() {
        open(); wake(); app.buttons["reader-contents"].tap(); require(app.navigationBars["目录"])
        let search = app.searchFields.firstMatch; require(search); search.tap(); search.typeText("ORCHARD_3")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reader-contents-hit-")).firstMatch
        require(hit); capture("contents-body-hit")
        hit.tap(); require(reader)
        XCTAssertTrue((reader.value as? String ?? "").contains("ORCHARD_3"))
        capture("contents-body-precise-return")
    }

    func testContentsSearchOpensTheNativePDFAtTheMatchingPage() throws {
        open(title: "GET317 合成验收 · PDF")
        wake()
        app.buttons["reader-contents"].tap()
        require(app.navigationBars["目录"])

        let marker = "Page 2 of 3"
        let search = app.searchFields.firstMatch
        require(search)
        search.tap()
        search.typeText(marker)
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reader-contents-hit-")).firstMatch
        require(hit)
        hit.tap()
        require(reader)

        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let screenshot = XCUIScreen.main.screenshot().image.cgImage else { return false }
            let recognition = VNRecognizeTextRequest()
            guard (try? VNImageRequestHandler(cgImage: screenshot).perform([recognition])) != nil else { return false }
            return recognition.results?.contains { $0.topCandidates(1).first?.string.contains(marker) == true } == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed)
    }

    func testWholeBookSearchRevealsTheMatchingLineOfATallPDFPage() throws {
        open(extra: ["--pdf-deep-search"], title: "GET317 合成验收 · PDF")
        configureUnifiedReader(translated: false, vertical: true)
        wake()
        let more = app.buttons["reader-more"]
        require(more); more.tap()
        let searchTool = app.buttons["搜索原文"]
        require(searchTool); searchTool.tap()
        require(app.navigationBars["书内搜索"])

        let marker = "violet lighthouse"
        let search = app.searchFields.firstMatch
        require(search); search.tap(); search.typeText(marker)
        let match = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", marker)).firstMatch
        require(match); match.tap()
        XCTAssertTrue(app.navigationBars["书内搜索"].waitForNonExistence(timeout: 8))
        require(reader)

        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let image = XCUIScreen.main.screenshot().image.cgImage else { return false }
            let recognition = VNRecognizeTextRequest()
            guard (try? VNImageRequestHandler(cgImage: image).perform([recognition])) != nil else { return false }
            return recognition.results?.contains {
                $0.boundingBox.midY > 0.5 && $0.topCandidates(1).first?.string.contains(marker) == true
            } == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed, "The matching line must be visible in the upper half of the PDF reader.")
    }

    private func configureUnifiedReader(translated: Bool, vertical: Bool) {
        wake(); app.buttons["reader-typography"].tap()
        let categories = app.segmentedControls["reading-style-categories"]; require(categories); categories.buttons["阅读"].tap()
        let content = app.otherElements["reader-content-mode"]; require(content)
        app.buttons[translated ? "reader-content-mode-translation" : "reader-content-mode-source"].tap()
        let navigation = app.segmentedControls["reader-navigation-mode"]
        for _ in 0..<8 where !navigation.isHittable { app.swipeUp() }
        require(navigation); navigation.buttons[vertical ? "上下翻页" : "左右翻页"].tap()
        let back = app.buttons["reader-panel-return"]; require(back); back.tap(); require(reader)
    }
    private func bodyImage() throws -> Data {
        let shot = XCUIScreen.main.screenshot().image
        let cg = try XCTUnwrap(shot.cgImage)
        let body = try XCTUnwrap(cg.cropping(to: CGRect(x: CGFloat(cg.width) * 0.1, y: CGFloat(cg.height) * 0.28, width: CGFloat(cg.width) * 0.8, height: CGFloat(cg.height) * 0.38)))
        return try XCTUnwrap(UIImage(cgImage: body).pngData())
    }
    private func settledBody() throws -> Data {
        var previous: Data?, settled: Data?
        let stable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let current = try? self.bodyImage() else { return false }
            if current == previous { settled = current; return true }
            previous = current; return false
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stable], timeout: 8), .completed, "Compare the paper after its native transition settles")
        return try XCTUnwrap(settled)
    }
    private func tenContacts(translated: Bool, vertical: Bool) throws {
        open(extra: ["--get341-unique-source", "--get417-unique-reader"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: translated, vertical: vertical)
        // Dismiss the tools without changing content before taking the first body image.
        wake(); app.buttons["reader-read"].tap()
        let before = try settledBody()
        let frame = reader.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let point = origin.withOffset(CGVector(dx: frame.minX + frame.width * (vertical ? 0.5 : 0.9), dy: frame.minY + frame.height * (vertical ? 0.85 : 0.5)))
        var previous = before
        for _ in 0..<10 {
            point.tap()
            let current = try settledBody()
            XCTAssertNotEqual(current, previous, "Each reference contact must advance the actual body")
            previous = current
        }
        let expectedTenTurns = previous
        let reverse = origin.withOffset(CGVector(dx: frame.minX + frame.width * (vertical ? 0.5 : 0.1), dy: frame.minY + frame.height * (vertical ? 0.15 : 0.5)))
        for _ in 0..<10 { reverse.tap() }
        XCTAssertEqual(try settledBody(), before, "Ten reverse contacts must restore the initial body")
        for _ in 0..<5 { point.doubleTap() }
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (try? self.bodyImage()) == expectedTenTurns }, object: nil)
        let result = XCTWaiter.wait(for: [reached], timeout: 10)
        if result != .completed {
            capture("rapid-reference-mismatch")
            let reference = XCTAttachment(data: expectedTenTurns, uniformTypeIdentifier: "public.png"); reference.name = "ten-reference-body"; reference.lifetime = .keepAlways; add(reference)
            let actual = XCTAttachment(data: try bodyImage(), uniformTypeIdentifier: "public.png"); actual.name = "ten-rapid-body"; actual.lifetime = .keepAlways; add(actual)
            let hierarchy = XCTAttachment(string: app.debugDescription); hierarchy.name = "ten-rapid-hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertEqual(result, .completed, "Rapid ten contacts must reach exactly the same body as ten reference contacts")
        XCTAssertFalse(app.descendants(matching: .any)["reader-selection-dock"].firstMatch.exists)
        XCTAssertFalse(app.menuItems["复制"].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertNotEqual(try bodyImage(), before, "Ten real touch contacts must advance the displayed body")
        capture("ten-contacts-" + (translated ? "translation" : "source") + (vertical ? "-vertical" : "-horizontal"))
        // After a native long press, blank contact clears selection; the following burst still turns.
        let afterBurst = try settledBody()
        origin.withOffset(CGVector(dx: frame.minX + frame.width * 0.35, dy: frame.minY + frame.height * 0.35)).press(forDuration: 1.2)
        let selection = app.descendants(matching: .any)["reader-selection-dock"].firstMatch
        require(selection)
        origin.withOffset(CGVector(dx: frame.minX + frame.width * 0.02, dy: frame.minY + frame.height * 0.5)).tap()
        XCTAssertFalse(selection.exists, "A blank contact must clear selection")
        XCTAssertEqual(try settledBody(), afterBurst, "That clearing contact must not turn a page or screen")
        for _ in 0..<5 { point.doubleTap() }
        XCTAssertFalse(app.descendants(matching: .any)["reader-selection-dock"].firstMatch.exists)
    }
    func testUnifiedOriginalHorizontalTenContacts() throws { try tenContacts(translated: false, vertical: false) }
    func testUnifiedOriginalVerticalTenContacts() throws { try tenContacts(translated: false, vertical: true) }
    func testUnifiedTranslationHorizontalTenContacts() throws { try tenContacts(translated: true, vertical: false) }
    func testUnifiedTranslationVerticalTenContacts() throws { try tenContacts(translated: true, vertical: true) }
    func testOriginalTranslationFloatsAndLeavesAMarkWithoutAppendingIt() {
        open(title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: false)
        select()
        let translate = app.buttons["reader-selection-translate"]; require(translate); translate.tap()
        require(app.navigationBars["译文"])
        require(app.descendants(matching: .any)["reader-paragraph-translation-text"].firstMatch)
        capture("paragraph-translation-floating")
        app.buttons["reader-panel-return"].tap(); require(reader)
        XCTAssertFalse((reader.value as? String ?? "").contains("GET317 合成直译"))
        let mark = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reader-translation-mark-")).firstMatch
        require(mark); XCTAssertTrue(mark.isHittable)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let image = XCUIScreen.main.screenshot().image
            guard let source = image.cgImage else { return false }
            let scale = CGFloat(source.width) / self.app.frame.width
            let crop = mark.frame.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            guard let glyph = source.cropping(to: crop) else { return false }
            var pixels = [UInt8](repeating: 255, count: 16 * 32)
            guard let context = CGContext(data: &pixels, width: 16, height: 32, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.draw(glyph, in: CGRect(x: 0, y: 0, width: 16, height: 32))
            return pixels.filter { $0 < 160 }.count > 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed, "The translation mark must draw visible ink in the paper margin")
        capture("original-with-translation-mark")
        mark.tap(); require(app.navigationBars["译文"])
    }
    func testTranslatedParagraphShowsOnlyExplicitOriginalAndNoTranslateAction() {
        open(title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: true, vertical: false)
        XCTAssertFalse((reader.value as? String ?? "").contains("CLOUD_ORCHARD"))
        select()
        XCTAssertFalse(app.buttons["reader-selection-translate"].exists)
        let source = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "显示原文")).firstMatch
        require(source); source.tap()
        XCTAssertTrue((reader.value as? String ?? "").contains("CLOUD_ORCHARD"))
        capture("translation-explicit-source")
    }

    func testTranslationModeReturnsDirectlyAndComparisonAdjustmentsStayCollapsed() {
        open(title: "GET317 合成验收 · 双译"); wake(); app.buttons["reader-page-translation"].tap()
        require(app.navigationBars["阅读翻译"])
        require(app.buttons["reader-target-language"])
        XCTAssertFalse(app.textFields["reader-target-language-intent"].exists)
        let content = app.otherElements["reader-content-mode"]; require(content)
        XCTAssertEqual(content.buttons.count, 3)
        XCTAssertFalse(app.switches["reader-parallel-display"].exists)
        app.buttons["reader-content-mode-parallel"].tap(); require(reader)
        XCTAssertFalse(app.navigationBars["阅读翻译"].exists)
        wake(); app.buttons["reader-page-translation"].tap()
        require(app.navigationBars["阅读翻译"])
        XCTAssertFalse(app.buttons["reader-follow-translation-stop"].exists, "Switching display does not enable following")
        XCTAssertFalse(app.sliders["reader-parallel-source-scale"].isHittable)
        let typography = app.buttons["对照排版"]
        for _ in 0..<4 where !typography.isHittable { app.swipeUp() }
        require(typography); typography.tap()
        let scale = app.sliders["reader-parallel-source-scale"]
        for _ in 0..<4 where !scale.isHittable { app.swipeUp() }
        require(scale); scale.adjust(toNormalizedSliderPosition: 0.25)
        capture("translation-compact-comparison-controls")
        app.buttons["reader-follow-translation-close"].tap(); require(reader)
        wake(); app.buttons["reader-page-translation"].tap()
        require(app.navigationBars["阅读翻译"])
        // Display changes return to the reader without starting a translation.
        app.buttons["reader-content-mode-parallel"].tap(); require(reader)
        XCTAssertFalse(app.navigationBars["阅读翻译"].exists)
    }
    func testPullBookmarkCanChangeColorAndReturnToReading() {
        open(); let start = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        let bookmark = app.buttons["reader-bookmark"]; require(bookmark)
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in bookmark.label == "编辑本页书签" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        bookmark.tap(); require(app.buttons["reader-bookmark-color-A66A13"])
        app.buttons["reader-bookmark-color-A66A13"].tap()
        capture("bookmark-colors-and-name")
        let name = app.textFields["reader-bookmark-name"]; require(name); name.tap(); name.typeText("Return here")
        app.buttons["reader-bookmark-done"].tap(); require(reader)
        require(bookmark); XCTAssertEqual(bookmark.value as? String, "琥珀")
        capture("bookmark-colored-page-marker")
        // Pulling again at this exact page must retain the existing color/name.
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 0.05, thenDragTo: reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        bookmark.tap(); require(name)
        XCTAssertEqual(name.value as? String, "Return here")
        let count = app.staticTexts["本书书签 · 1"]
        for _ in 0..<4 { if count.exists { break }; app.swipeUp() }
        XCTAssertTrue(count.exists)
        capture("bookmark-repeat-preserves-name-and-color")
    }

    func testShortPullDoesNotCreateBookmarkOrChangeReadingText() {
        open()
        let before = reader.value as? String
        let start = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 30)))
        wake()
        let bookmark = app.buttons["reader-bookmark"]; require(bookmark)
        XCTAssertEqual(bookmark.label, "添加当前位置书签")
        XCTAssertEqual(reader.value as? String, before)
        capture("bookmark-short-pull-cancelled")
    }

    func testBookmarkConfigurationAtAccessibilityTextSize() {
        open(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        wake(); let bookmark = app.buttons["reader-bookmark"]; require(bookmark); bookmark.tap()
        capture("bookmark-accessibility-saved-feedback")
        require(app.buttons["reader-bookmark-quick-edit"]); app.buttons["reader-bookmark-quick-edit"].tap()
        let firstColor = app.buttons["reader-bookmark-color-35745A"]; require(firstColor)
        XCTAssertTrue(firstColor.isHittable)
        capture("bookmark-accessibility-colors")
        app.swipeUp()
        require(app.textFields["reader-bookmark-name"])
        capture("bookmark-accessibility-name")
    }
    func testAccessibilitySizeKeepsQuietReadingAndRevealsAIOnlyWithToolsOrSelection() {
        open(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        wake(); app.buttons["reader-read"].tap()
        XCTAssertFalse(app.buttons["reader-time-capsule"].exists)
        XCTAssertFalse(app.buttons["reader-ai"].exists)
        XCTAssertFalse(app.buttons["显示阅读进度、目录、搜索与记录"].exists)
        capture("accessibility-pure-reading")
        wake(); let ai = app.buttons["reader-ai"]; require(ai)
        XCTAssertTrue(ai.isHittable)
        XCTAssertGreaterThanOrEqual(ai.frame.minX, 0)
        XCTAssertLessThanOrEqual(ai.frame.maxX, app.frame.width)
        app.buttons["reader-read"].tap()
        select(); require(app.buttons["reader-selection-copy"])
        XCTAssertTrue(app.buttons["reader-selection-copy"].isHittable)
        XCTAssertTrue(ai.isHittable)
        capture("accessibility-selection-dock")
    }
    func testQuietReaderHasNoFooterAndRapidTapsDoNotSelectText() {
        open(); wake(); capture("awake-quiet-toolbar"); app.buttons["reader-read"].tap()
        XCTAssertFalse(app.buttons["reader-ai"].exists)
        XCTAssertFalse(app.buttons["reader-time-capsule"].exists)
        XCTAssertFalse(app.staticTexts["reader-progress-caption"].exists)
        let page = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
        page.doubleTap()
        XCTAssertFalse(app.descendants(matching: .any)["reader-selection-dock"].firstMatch.exists)
        XCTAssertFalse(app.buttons["reader-ai"].exists)
        capture("pure-reading-after-rapid-taps")
        wake(); let progress = app.staticTexts["reader-progress-caption"]; require(progress)
        XCTAssertTrue(progress.label.contains("%"), progress.label)
        XCTAssertFalse(progress.label.contains("屏"), progress.label)

    }

    func testPagedTextStaysStillWhenReadingToolsOpenAndClose() throws {
        open(extra: ["--get341-unique-source", "--get417-unique-reader"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: false)
        let firstPage = try settledBody()
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertNotEqual(try settledBody(), firstPage, "Start the comparison after a real page turn")
        try verifyReadingToolsPreservePage()
    }

    func testPDFStaysStillWhenReadingToolsOpenAndClose() throws {
        open(title: "GET317 合成验收 · PDF")
        try verifyReadingToolsPreservePage()
    }

    func testScrollingTextStaysStillWhenReadingToolsOpenAndClose() throws {
        open(extra: ["--get341-unique-source", "--get417-unique-reader"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: true)
        let firstScreen = try settledBody()
        reader.swipeUp()
        XCTAssertNotEqual(try settledBody(), firstScreen, "Start the comparison after scrolling the text")
        try verifyReadingToolsPreservePage()
    }

    private func verifyReadingToolsPreservePage() throws {
        let before = try settledBody()
        let frame = reader.frame
        let center = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let contents = app.buttons["reader-contents"]

        for closeWithButton in [false, true] {
            center.tap()
            require(contents)
            XCTAssertTrue(contents.isHittable)
            XCTAssertEqual(reader.frame, frame, "The visible tools must not resize the native reader")
            XCTAssertEqual(try settledBody(), before, "Opening the toolbar must preserve the rendered reading position")

            reader.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: 12)).tap()
            app.staticTexts["reader-progress-caption"].tap()
            XCTAssertTrue(contents.isHittable, "A tap inside the toolbar must stay in the toolbar")
            XCTAssertEqual(try settledBody(), before)

            if closeWithButton { app.buttons["reader-read"].tap() }
            else { center.tap() }
            XCTAssertTrue(contents.waitForNonExistence(timeout: 3))
            XCTAssertEqual(reader.frame, frame)
            XCTAssertEqual(try settledBody(), before, "Closing the toolbar must reveal the same page")
        }

        let caption = app.staticTexts["reader-progress-caption"]
        center.tap(); require(contents)
        let readingProgress = caption.label
        contents.tap()
        let close = app.buttons["reader-contents-close"]; require(close); close.tap()
        require(contents)
        XCTAssertEqual(caption.label, readingProgress)
        XCTAssertEqual(reader.frame, frame)
        XCTAssertEqual(try settledBody(), before, "Visiting the contents without selecting an entry must preserve the page")
    }

    func testExpandedQuoteKeepsComposerVisibleAndRemovalShowsTheCapturedParagraph() {
        open(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        select(); app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
        let quote = app.descendants(matching: .any)["chat-source-context"].firstMatch; require(quote)
        quote.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
        let question = app.descendants(matching: .any)["reader-question"]; require(question); question.tap(); question.typeText("为什么")
        XCTAssertTrue(question.isHittable)
        let remove = app.buttons["chat-remove-source"]; require(remove); XCTAssertTrue(remove.isHittable)
        capture("expanded-quote-keyboard-accessibility")
        remove.tap(); XCTAssertFalse(app.staticTexts["当前段落 · 未附加选文"].exists)
        XCTAssertFalse(remove.exists)
        XCTAssertTrue(question.isHittable)
        capture("removed-excerpt-keeps-captured-paragraph")
    }

    func testLandscapeAccessibleQuotedQuestionKeepsTypingAndReturnReachable() {
        open(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        select(); app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
        XCUIDevice.shared.orientation = .landscapeLeft
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.width > self.app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed, "The interface itself must be landscape before this counts as landscape acceptance")
        let question = app.descendants(matching: .any)["reader-question"], send = app.buttons["reader-question-send"]
        require(question)
        XCTAssertGreaterThan(question.frame.width, app.frame.width * 0.5, "Short-height chat should use the available landscape width")
        question.tap(); question.typeText("横屏合成问题")
        let keyboard = app.keyboards.firstMatch; require(keyboard)
        XCTAssertTrue(question.isHittable)
        XCTAssertTrue(send.isHittable)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        XCTAssertGreaterThanOrEqual(send.frame.width, 44)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 2)
        let back = app.buttons["reader-chat-return"]; require(back)
        XCTAssertTrue(back.isHittable)
        capture("landscape-accessible-quote-keyboard")
        // The keyboard's AX frame can omit its Chinese candidate bar. The actual
        // resized chat viewport must contain each entire input control.
        let available = app.scrollViews["reader-conversation-history"].frame
        let attachments = app.buttons["chat-inspect-attachments"]; require(attachments)
        for control in [attachments, app.buttons["chat-dismiss-keyboard"], send] {
            XCTAssertGreaterThanOrEqual(control.frame.minY, app.navigationBars["旁注"].frame.maxY)
            XCTAssertLessThanOrEqual(control.frame.maxY, available.maxY + 1)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        }
        attachments.tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !keyboard.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 8), .completed)
        XCTAssertEqual(question.value as? String, "横屏合成问题")
        let reference = app.descendants(matching: .any)["chat-source-context"].firstMatch; require(reference)
        XCTAssertTrue(app.buttons["chat-remove-source"].isHittable)
        capture("landscape-reference-detail-keeps-draft")
        back.tap(); require(reader)
        XCTAssertFalse(app.buttons["reader-ai"].exists)
    }

    func testLandscapeLongQuotedDraftKeepsSendingAndAllText() {
        open(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        select(); app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
        XCUIDevice.shared.orientation = .landscapeLeft
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.width > self.app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed)
        let question = app.descendants(matching: .any)["reader-question"], send = app.buttons["reader-question-send"]
        let draft = (1...8).map { "横屏合成草稿第 \($0) 行，文字必须完整保留。" }.joined(separator: "\n")
        let pasteboard = UIPasteboard.general
        pasteboard.string = draft
        let pasteboardChange = pasteboard.changeCount
        defer { if pasteboard.changeCount == pasteboardChange { pasteboard.items = [] } }
        require(question); question.tap()
        question.typeText("x" + XCUIKeyboardKey.delete.rawValue)
        question.press(forDuration: 1.1)
        let paste = app.menuItems.matching(NSPredicate(format: "label == %@ OR label == %@", "粘贴", "Paste")).firstMatch
        require(paste); paste.tap()
        let keyboard = app.keyboards.firstMatch; require(keyboard)
        XCTAssertEqual(question.value as? String, draft)
        XCTAssertTrue(send.isHittable)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        XCTAssertGreaterThanOrEqual(send.frame.width, 44)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 2)
        XCTAssertTrue(app.buttons["chat-inspect-attachments"].isHittable)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.scrollViews["reader-conversation-history"].frame.maxY + 1)
        XCTAssertTrue(app.buttons["reader-chat-return"].isHittable)
        capture("landscape-long-draft-keyboard")
        let inspect = app.buttons["chat-inspect-attachments"]; require(inspect); inspect.tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !keyboard.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 8), .completed)
        XCTAssertEqual(question.value as? String, draft)
        XCTAssertTrue(send.isHittable)
        XCTAssertTrue(app.buttons["chat-remove-source"].isHittable)
        let expandedSource = app.descendants(matching: .any)["chat-source-context"].firstMatch
        XCTAssertGreaterThanOrEqual(expandedSource.frame.minY, app.navigationBars["旁注"].frame.maxY)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.scrollViews["reader-conversation-history"].frame.maxY + 1)
        capture("landscape-long-draft-retained")
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.height > self.app.frame.width }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 10), .completed)
        XCTAssertEqual(question.value as? String, draft)
        XCTAssertTrue(send.isHittable)
        let back = app.buttons["reader-chat-return"]; require(back); XCTAssertTrue(back.isHittable)
        capture("portrait-long-draft-after-rotation")
        back.tap(); require(reader)
    }
    func testListeningShowsParagraphComparisonAndCanHideControlsWithoutStoppingAudio() {
        open(title: "GET317 合成验收 · 双译")
        XCTAssertFalse(app.buttons["reader-inline-listen"].exists)
        wake()
        XCTAssertFalse(app.buttons["reader-inline-listen"].exists)
        app.buttons["reader-listen"].tap()
        let transcript = app.scrollViews["reader-listening-transcript"]; require(transcript)
        let comparison = transcript.textViews["reader-listening-comparison"].firstMatch; require(comparison)
        let toggle = app.buttons["reader-listening-comparison-toggle"]; require(toggle)
        XCTAssertEqual(toggle.value as? String, "开启")
        toggle.tap(); XCTAssertFalse(comparison.exists)
        XCTAssertFalse(app.buttons["暂停朗读"].exists, "Comparison must not autoplay")
        toggle.tap(); require(comparison)
        let play = app.buttons["reader-speech-play"]; require(play); play.tap(); require(app.buttons["暂停朗读"])
        let viewport = transcript.frame
        expandListeningTray()
        app.buttons["reader-listening-hide"].tap()
        require(app.buttons["reader-listening-reveal"])
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(play.label, "暂停朗读", "Contracting the tray must preserve playback")
        XCTAssertEqual(transcript.frame, viewport, "The player is an overlay, not a resizing footer")
        capture("contracted-bilingual-player")
        app.buttons["reader-listening-reveal"].tap(); require(app.buttons["reader-contents"])
        XCTAssertEqual(transcript.frame, viewport)
        play.tap(); require(app.buttons["继续朗读"])
        let text = app.textViews["reader-listening-active-sentence"].firstMatch; require(text)
        text.press(forDuration: 1.1)
        XCTAssertTrue(app.menuItems.firstMatch.waitForExistence(timeout: 3) || app.buttons["复制"].exists || app.buttons["Copy"].exists, app.debugDescription)
        capture("inline-comparison-native-selection")
    }

    func testReadingChapterButtonsReturnToThePreviousChapter() {
        open(title: "GET317 合成验收 · 双译"); wake()
        let progress = app.staticTexts["reader-progress-caption"], next = app.buttons["reader-next-chapter"]
        require(next); XCTAssertTrue(next.isEnabled)
        let initial = progress.label
        next.tap(); wake(); XCTAssertNotEqual(progress.label, initial)
        let previous = app.buttons["reader-previous-chapter"]; require(previous); XCTAssertTrue(previous.isEnabled)
        previous.tap(); wake(); XCTAssertEqual(progress.label, initial)
        capture("explicit-chapter-navigation")
    }

    func testListeningPairsShareTheTranscriptAndTrayDoesNotResizeIt() {
        open(extra: ["--listening-design-preview"], title: "河畔的一天"); wake(); app.buttons["reader-listen"].tap()
        let transcript = app.scrollViews["reader-listening-transcript"], tray = app.otherElements["reader-listening-player-tray"]
        require(transcript); require(tray)
        require(transcript.textViews["reader-listening-comparison"].firstMatch)
        expandListeningTray()
        let viewport = transcript.frame, expanded = tray.frame
        XCTAssertGreaterThan(transcript.frame.maxY, tray.frame.minY, "Text continues behind the floating player")
        app.buttons["reader-listening-hide"].tap(); require(app.buttons["reader-listening-reveal"])
        XCTAssertLessThan(tray.frame.height, expanded.height)
        XCTAssertLessThan(tray.frame.width, expanded.width)
        XCTAssertLessThanOrEqual(app.frame.maxY - tray.frame.maxY, 70, "The compact player stays near the bottom")
        XCTAssertEqual(transcript.frame, viewport)
        app.buttons["reader-listening-reveal"].tap(); require(app.buttons["reader-contents"])
        XCTAssertEqual(transcript.frame, viewport)
        capture("floating-tray-expanded-inline-comparison")
    }

    func testExpandedTrayLetsTheFinalTranslationScrollAboveItAtLargeTypeAndInLandscape() {
        open(extra: ["--listening-design-preview", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], title: "河畔的一天")
        wake(); app.buttons["reader-listen"].tap()
        let transcript = app.scrollViews["reader-listening-transcript"], tray = app.otherElements["reader-listening-player-tray"]
        require(transcript); require(tray)
        app.buttons["reader-speech-play"].tap(); require(app.buttons["暂停朗读"])
        app.buttons["reader-speech-play"].tap(); require(app.buttons["继续朗读"])
        let last = transcript.textViews.matching(NSPredicate(format: "identifier == %@ AND value CONTAINS %@", "reader-listening-comparison", "这条路她走过许多次")).firstMatch
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            require(app.buttons["reader-listening-reveal"], timeout: 12)
            XCTAssertEqual(app.buttons["reader-speech-play"].label, "继续朗读")
            for _ in 0..<24 {
                // The scroll view extends behind the tray. Start on exposed
                // text so the gesture scrolls, rather than dragging the tray.
                let locate = app.buttons["reader-listening-locate"]
                let ceiling = locate.exists ? min(tray.frame.minY, locate.frame.minY) : tray.frame.minY
                scrollListeningTextUp(transcript, beside: tray, above: ceiling)
                if last.exists && locate.exists && last.frame.maxY < locate.frame.minY - 8 { break }
            }
            let reveal = app.buttons["reader-listening-reveal"]
            if reveal.exists && reveal.isHittable { reveal.tap() }
            require(app.buttons["reader-listening-hide"])
            require(last)
            let locate = app.buttons["reader-listening-locate"]; require(locate)
            // Expansion adds scrollable clearance without moving the current
            // text. The user can then scroll the newly exposed tail distance.
            for _ in 0..<4 where last.frame.maxY > locate.frame.minY - 8 {
                scrollListeningTextUp(transcript, beside: tray, above: locate.frame.minY)
            }
            XCTAssertLessThanOrEqual(last.frame.maxY, locate.frame.minY - 8, "The final translation must clear the whole overlay, including return to narration")
            capture(orientation == .portrait ? "last-translation-large-type" : "last-translation-large-type-landscape")
        }
    }

    func testChapterInteractionRestartsTheTrayIdleInterval() {
        open(extra: ["--listening-design-preview"], title: "河畔的一天"); wake(); app.buttons["reader-listen"].tap()
        require(app.buttons["reader-speech-next-chapter"])
        _ = XCTWaiter.wait(for: [expectation(description: "Near the first quiet interval")], timeout: 3)
        app.buttons["reader-speech-next-chapter"].tap()
        _ = XCTWaiter.wait(for: [expectation(description: "The original interval has elapsed")], timeout: 3)
        XCTAssertTrue(app.buttons["reader-contents"].isHittable, "A chapter action must start a fresh quiet interval")
        require(app.buttons["reader-listening-reveal"], timeout: 8)
        XCTAssertTrue(app.buttons["reader-speech-play"].isHittable)
        XCTAssertFalse(app.buttons["暂停朗读"].exists)
        capture("idle-after-chapter-interaction")
    }

    func testReadingControllerHasChapterAndPageTranslationActions() {
        open(title: "GET317 合成验收 · 双译"); wake()
        let ids = ["reader-previous-chapter", "reader-next-chapter", "reader-page-translation"]
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier IN %@", ids)).count, ids.count, app.debugDescription)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier IN %@", ["reader-previous-page", "reader-next-page"])).count, 0)
        let initial = app.staticTexts["reader-progress-caption"].label
        app.buttons["reader-next-chapter"].tap()
        XCTAssertNotEqual(app.staticTexts["reader-progress-caption"].label, initial)
        app.buttons["reader-previous-chapter"].tap()
        XCTAssertEqual(app.staticTexts["reader-progress-caption"].label, initial)
        app.buttons["reader-page-translation"].tap()
        require(app.navigationBars["阅读翻译"])
        capture("reading-chapter-and-page-translation-controller")
    }

    func testListeningStartsAtChapterChosenWhileIdle() {
        open(title: "GET317 合成验收 · 双译"); wake(); app.buttons["reader-listen"].tap()
        require(app.buttons["reader-speech-play"])
        app.buttons["reader-contents"].firstMatch.tap()
        let next = app.buttons["reader-contents-entry-1"]; require(next); next.tap()
        let chapter = app.staticTexts["reader-listening-chapter-title"]; require(chapter)
        let selected = chapter.label
        XCTAssertTrue(selected.contains("2"), selected)
        app.buttons["reader-speech-play"].tap()
        let status = app.buttons["reader-speech-play"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (status.value as? String)?.contains("正在朗读") == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        XCTAssertEqual(chapter.label, selected)
        capture("listen-from-selected-chapter")
    }

    func testListeningContinuesInBackgroundWithSystemMediaArtwork() {
        open(); wake(); app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"])
        app.buttons["reader-speech-play"].tap()
        let status = app.buttons["reader-speech-play"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (status.value as? String)?.contains("正在朗读") == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        let before = status.value as? String
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.01)).press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.72)))
        _ = XCTWaiter.wait(for: [expectation(description: "Observe ongoing local output for five seconds")], timeout: 5)
        capture("system-media-artwork-background")
        XCUIDevice.shared.press(.home); app.activate()
        if app.buttons["reader-listening-reveal"].exists { app.buttons["reader-listening-reveal"].tap() }
        require(app.buttons["暂停朗读"])
        XCTAssertTrue((status.value as? String)?.contains("正在朗读") == true, app.debugDescription)
        XCTAssertNotEqual(status.value as? String, before)
        capture("background-audio-continued")
    }

    func testControlCenterPublishesListeningIdentityWhenSystemControlsAreAvailable() throws {
        open(); wake(); app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"])
        app.buttons["reader-speech-play"].tap()
        let status = app.buttons["reader-speech-play"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (status.value as? String)?.contains("正在朗读") == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.01)).press(forDuration: 0.1,
            thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.72)))
        capture("control-center-system-availability")
        // Some iOS 26.4 Simulator images render an entirely empty system panel,
        // including no Wi-Fi, brightness or volume controls. That cannot prove
        // either presence or absence of the app's system media tile.
        let folder = springboard.otherElements["cc-root-folder-view"].firstMatch
        try XCTSkipIf(folder.exists && folder.buttons.count == 0 && folder.sliders.count == 0,
            "Simulator Control Center has no system controls; verify system media presentation on a physical device")
        let media = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "GET317 合成验收")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 10), "Control Center must publish the actual listening identity: " + springboard.debugDescription)
    }

    func testListeningActivityPausesResumesAndEndsWithoutOpeningTheApp() {
        open(); wake(); app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"])
        app.buttons["reader-speech-play"].tap()
        let status = app.buttons["reader-speech-play"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (status.value as? String)?.contains("正在朗读") == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        XCTAssertEqual(app.buttons["reader-speech-play"].label, "暂停朗读")
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01)).press(forDuration: 0.1,
            thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)))
        let end = springboard.buttons["结束听书"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 10), springboard.debugDescription)
        let pause = springboard.buttons["暂停"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 5), springboard.debugDescription)
        let elapsed = springboard.descendants(matching: .any).matching(identifier: "listening-output-elapsed").firstMatch
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5), springboard.debugDescription)
        let initialTime = elapsed.label
        let advancing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in elapsed.label != initialTime }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 5), .completed, "The system-owned listening timer must advance while the app is in background")
        capture("live-activity-playing")
        pause.tap()
        let resume = springboard.buttons["继续"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10), springboard.debugDescription)
        XCTAssertNotEqual(app.state, .runningForeground)
        let pausedTime = elapsed.label
        let changedWhilePaused = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in elapsed.label != pausedTime }, object: nil)
        changedWhilePaused.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [changedWhilePaused], timeout: 2), .completed)
        capture("live-activity-paused")
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 10), springboard.debugDescription)
        end.tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !end.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 10), .completed)
        capture("live-activity-ended")
        XCUIDevice.shared.press(.home); app.activate()
        if app.buttons["reader-listening-reveal"].exists { app.buttons["reader-listening-reveal"].tap() }
        require(app.buttons["reader-speech-play"])
        XCTAssertFalse(app.buttons["reader-listening-stop"].exists)
        XCTAssertFalse(app.buttons["暂停朗读"].exists)
    }

    func testLargeTextListeningKeepsPlaybackAndSharedReadingActionReachable() {
        open(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        wake(); app.buttons["reader-listen"].tap()
        let play = app.buttons["reader-speech-play"]; require(play); play.tap()
        let read = app.buttons["reader-read"].firstMatch; require(read); read.tap()
        require(reader)
        XCTAssertFalse(app.buttons["暂停朗读"].exists)
        capture("large-text-player-returned-to-reading")
    }

    func testListeningWithoutTranslationUsesTheWholeSourceArea() {
        open(); wake(); app.buttons["reader-listen"].tap()
        require(app.buttons["reader-speech-play"])
        let ids = ["reader-listening-comparison-region", "reader-listening-missing-comparison", "reader-listening-comparison-toggle"]
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ids)).count, 0, app.debugDescription)
        let source = app.scrollViews["reader-listening-transcript"], tray = app.otherElements["reader-listening-player-tray"]
        XCTAssertGreaterThan(source.frame.maxY, tray.frame.minY, "Source-only listening has no reserved translation or footer viewport")
        capture("listening-source-only-no-empty-translation")
    }

    func testLocateReturnsToTheLiveSentenceWithoutPausingPlayback() {
        open(); wake(); app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"])
        app.buttons["reader-speech-play"].tap()
        let status = app.buttons["reader-speech-play"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (status.value as? String)?.contains("正在朗读") == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        let transcript = app.scrollViews["reader-listening-transcript"]
        transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.01,
            thenDragTo: transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)), withVelocity: .fast, thenHoldForDuration: 0)
        let locate = app.buttons["reader-listening-locate"]; require(locate); locate.tap()
        require(app.buttons["暂停朗读"])
        XCTAssertTrue((status.value as? String)?.contains("正在朗读") == true)
        XCTAssertFalse(locate.exists)
        capture("locate-current-audio-without-restart")
    }

    func testListeningSideControlsSelectChapterWithoutStartingIdleAudio() {
        open(title: "GET317 合成验收 · 双译"); wake(); app.buttons["reader-listen"].tap()
        let next = app.buttons["reader-speech-next-chapter"]; require(next); next.tap()
        let chapter = app.staticTexts["reader-listening-chapter-title"]; require(chapter)
        XCTAssertTrue(chapter.label.contains("2"), chapter.label)
        XCTAssertFalse(app.buttons["暂停朗读"].exists)
        let previous = app.buttons["reader-speech-previous-chapter"]; require(previous); previous.tap()
        XCTAssertTrue(chapter.label.contains("1"), chapter.label)
        capture("chapter-transport-no-idle-autoplay")
    }

    func testListeningJumpDoesNotResumeReadingTime() {
        open(); wake(); app.buttons["reader-listen"].tap()
        require(app.buttons["reader-speech-play"]); app.buttons["reader-speech-play"].tap()
        app.buttons["reader-listening-read"].tap(); require(reader)
        wake(); app.buttons["reader-contents"].tap()
        let current = app.buttons["reader-contents-entry-0"]; require(current); current.tap()
        XCTAssertFalse(app.buttons["reader-time-capsule"].exists)
        XCTAssertTrue(app.buttons["reader-ai"].isHittable, "Returning from contents restores the reading menu")
        XCTAssertFalse(app.buttons["reader-speech-toggle"].exists)
        capture("listening-jump-reading-paused")
    }

    // The host selects the actual simulator appearance before each method;
    // AppleInterfaceStyle launch defaults do not set iOS system appearance.
    func testEveryPaperMatchesNativeGlassInLightSystemAppearance() { verifyThemes("Light") }
    func testEveryPaperMatchesNativeGlassInDarkSystemAppearance() { verifyThemes("Dark") }
    private func verifyThemes(_ style: String) {
        executionTimeAllowance = 300
        open()
        for paper in ["纯白", "青苔", "雾蓝", "麦色", "浅杏", "暮色", "夜读", "系统", "暖纸"] {
            wake(); app.buttons["reader-appearance"].tap()
            let choice = app.buttons[paper == "系统" ? "跟随系统" : paper]; require(choice)
            for _ in 0..<4 where !choice.isHittable { app.swipeUp() }
            XCTAssertTrue(choice.isHittable); choice.tap()
            app.buttons["继续读"].firstMatch.tap(); wake()
            for id in ["reader-contents", "reader-read", "reader-listen", "reader-appearance", "reader-typography"] {
                let control = app.buttons[id]; XCTAssertTrue(control.isHittable, id); XCTAssertGreaterThanOrEqual(control.frame.height, 44)
            }
            capture(style + "-" + paper)
        }
    }
    func testSelectionAIButtonOpensAttributedChatAndReturnsToSameBook() {
        open(); select(); capture("selected-dock")
        XCTAssertEqual(app.buttons["reader-ai"].label, "AI 引用")
        app.buttons["reader-ai"].tap()
        require(app.navigationBars["旁注"])
        XCTAssertGreaterThan(app.navigationBars["旁注"].frame.minY, app.frame.height * 0.35, "The resting note must leave the book visible above it")
        require(app.descendants(matching: .any)["chat-source-context"].firstMatch)
        require(app.descendants(matching: .any)["reader-question"])
        capture("selected-chat")
        let question = app.descendants(matching: .any)["reader-question"]; question.tap(); question.typeText("这句话是什么意思")
        app.buttons["reader-question-send"].tap()
        require(app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "合成陪读回答")).firstMatch)
        require(app.buttons["chat-wake-composer"])
        capture("margin-note-reply")
        app.buttons["reader-chat-return"].tap(); require(reader)
        XCTAssertFalse(app.descendants(matching: .any)["reader-selection-dock"].firstMatch.exists)
    }

    func testAnswerSourceOpensTheCitedPassageInTheReader() {
        verifyReturningFromCitedPassage(readsTranslation: false)
    }

    func testAnswerSourceRevealsTheOriginalWhileReadingATranslation() {
        verifyReturningFromCitedPassage(readsTranslation: true)
    }

    private func verifyReturningFromCitedPassage(readsTranslation: Bool) {
        open(extra: ["--chat-answer-source"], title: "GET317 合成验收 · 双译")
        if readsTranslation { configureUnifiedReader(translated: true, vertical: true) }
        wake()
        let companion = app.buttons["reader-ai"]
        require(companion); companion.tap()

        let history = app.scrollViews["reader-conversation-history"].firstMatch
        require(history)
        let sources = app.descendants(matching: .any)["chat-answer-sources"].firstMatch
        if !sources.isHittable { history.swipeDown() }
        require(sources); sources.tap()
        let quote = app.staticTexts["GET317 SYNTHETIC c2 paragraph 3."]
        require(quote)
        let jump = app.buttons["在书中查看"].firstMatch
        require(jump); jump.tap()

        let anchored = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            let text = reader.value as? String ?? ""
            return !jump.exists && text.contains("CLOUD_ORCHARD_c2_3")
                && (!readsTranslation || (text.contains("收起") && text.contains("GET317 合成直译")))
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [anchored], timeout: 10), .completed, app.debugDescription)
        capture("answer-source-target")

        let backToAnswer = app.buttons["reader-back-to-answer"]
        require(backToAnswer); backToAnswer.tap()
        require(quote)
        XCTAssertTrue(quote.isHittable, "The earlier answer reopens with its own evidence expanded")
        require(jump); jump.tap()
        let keepReading = app.buttons["reader-keep-source"]
        require(keepReading); keepReading.tap()
        XCTAssertFalse(backToAnswer.exists)
        XCTAssertTrue((reader.value as? String)?.contains("CLOUD_ORCHARD_c2_3") == true)
    }

    func testDraggingExcerptToAIOpensChatWithoutSubmitting() {
        open(); select()
        let chip = app.descendants(matching: .any)["reader-selection-drag"].firstMatch
        require(chip)
        chip.press(forDuration: 1, thenDragTo: app.buttons["reader-ai"], withVelocity: .slow, thenHoldForDuration: 1)
        require(app.navigationBars["旁注"])
        require(app.descendants(matching: .any)["chat-source-context"].firstMatch)
        XCTAssertFalse(app.staticTexts["GET317 合成 AI 回答样本"].exists)
        capture("dragged-quote-chat")
    }
    func testNativeSelectedTextCanBeDraggedDirectlyIntoAI() {
        open(); select()
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3))
            .press(forDuration: 1, thenDragTo: app.buttons["reader-ai"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 1)
        require(app.navigationBars["旁注"])
        require(app.descendants(matching: .any)["chat-source-context"].firstMatch)
        capture("native-selection-drag-chat")
    }
    func testListeningStaysFullScreenAndSupportsRotationSpeedAndPause() {
        open(); wake(); app.buttons["reader-listen"].tap()
        require(app.otherElements["reader-listening-portrait"])
        let play = app.buttons["reader-speech-play"]; require(play)
        XCTAssertFalse(app.buttons["暂停朗读"].exists)
        app.buttons["reader-listening-speed-open"].tap()
        let speed = app.sliders["reader-speech-speed"]; require(speed)
        speed.adjust(toNormalizedSliderPosition: 1)
        app.buttons["设为5倍"].tap()
        XCTAssertEqual(app.staticTexts["reader-speech-speed-value"].label, "5×")
        speed.adjust(toNormalizedSliderPosition: 0)
        app.buttons["设为0.5倍"].tap()
        XCTAssertEqual(app.staticTexts["reader-speech-speed-value"].label, "0.5×")
        app.buttons["完成"].tap(); XCTAssertFalse(app.buttons["暂停朗读"].exists)
        play.tap(); require(app.buttons["暂停朗读"])
        let boost = app.buttons["reader-listening-speed-open"]
        boost.press(forDuration: 1.2)
        XCTAssertEqual(boost.value as? String, "0.5倍")
        XCTAssertFalse(app.sliders["reader-speech-speed"].exists, "A hold must not also open settings")
        require(app.textViews["reader-listening-active-sentence"].firstMatch)
        capture("listening-portrait")
        play.tap(); require(app.buttons["继续朗读"])
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        require(app.otherElements["reader-listening-player-tray"])
        XCTAssertTrue(play.isHittable)
        capture("listening-landscape")
        XCUIDevice.shared.press(.home); app.activate()
        require(app.buttons["继续朗读"])
        app.buttons["reader-listening-read"].tap(); require(reader)
    }
    func testQuietAutomaticTimeRemainsAvailableInReadingTools() {
        open(); wake(); app.buttons["reader-read"].tap()
        XCTAssertFalse(app.buttons["reader-time-capsule"].exists)
        wake(); app.buttons["reader-more"].tap()
        let time = app.buttons["阅读计时"]; require(time)
        for _ in 0..<3 where !time.isHittable { app.swipeUp() }
        time.tap(); require(app.buttons["暂停计时"])
        app.buttons["暂停计时"].tap(); require(app.buttons["继续计时"])
        capture("time-in-tools-only")
    }
    func testSavedQuickReplyOpensItsExactAnswerAndClearsOnlyAfterDisplay() {
        open(extra: ["--quiet-ai-saved-answer"], title: "GET317 合成验收 · 双译"); wake()
        let ai = app.buttons["reader-ai"]; require(ai)
        XCTAssertEqual(ai.value as? String, "有新回复")
        ai.tap(); require(app.navigationBars["旁注"])
        let answer = app.descendants(matching: .any)["chat-assistant-message-quiet-target-7"].firstMatch
        require(answer)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in answer.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 8), .completed)
        capture("quiet-saved-target-fullscreen")
        app.buttons["reader-chat-return"].tap(); require(reader); wake(); require(ai)
        XCTAssertEqual(ai.value as? String, "")
    }

    func testAIVisibilityFollowsTheReaderAndListeningMenus() {
        open(title: "GET317 合成验收 · 双译")
        XCTAssertFalse(app.buttons["reader-ai"].isHittable, "Sleeping chrome must leave the source free of a floating AI button")
        wake(); XCTAssertTrue(app.buttons["reader-ai"].isHittable)
        let asleep = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !(self.app.buttons["reader-contents"].exists && self.app.buttons["reader-contents"].isHittable) && !(self.app.buttons["reader-ai"].exists && self.app.buttons["reader-ai"].isHittable)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [asleep], timeout: 9), .completed)
        wake(); app.buttons["reader-listen"].tap()
        let play = app.buttons["reader-speech-play"]; require(play); play.tap()
        let listeningAsleep = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !(self.app.buttons["reader-contents"].exists && self.app.buttons["reader-contents"].isHittable) && !(self.app.buttons["reader-ai"].exists && self.app.buttons["reader-ai"].isHittable)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [listeningAsleep], timeout: 8), .completed)
        XCTAssertTrue(play.isHittable, "Sleeping menus must keep playback available")
        app.buttons["reader-listening-reveal"].tap()
        XCTAssertTrue(app.buttons["reader-ai"].isHittable)
        capture("menus-and-ai-visible-together")
    }

    func testListeningRoundTripReturnsToShelfPromptlyAndKeepsPosition() throws {
        open(title: "GET317 合成验收 · 双译"); wake()
        let expected = try settledBody()
        for iteration in 0..<3 {
            let began = Date()
            app.buttons["reader-listen"].tap()
            require(app.buttons["reader-speech-play"], timeout: 3)
            XCTAssertLessThan(Date().timeIntervalSince(began), 5)
            app.buttons["reader-read"].tap(); require(reader)
            XCTAssertEqual(try settledBody(), expected)
            let back = app.buttons["返回书房"]; require(back)
            let leaving = Date()
            back.tap(); require(app.buttons["书房显示与排序"], timeout: 3)
            XCTAssertLessThan(Date().timeIntervalSince(leaving), 5,
                              "A local save must not wake the hidden listening transcript")
            capture("prompt-shelf-return-\(iteration)")
            let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "阅读，GET317 合成验收 · 双译")).firstMatch
            require(book); book.tap(); require(reader); wake()
            XCTAssertEqual(try settledBody(), expected, "The durable viewport must survive leaving and reopening")
        }
    }

    func testNavigationHoldAndDragOutDoNotFlashOrChangeMode() {
        open(title: "GET317 合成验收 · 双译"); wake()
        let read = app.buttons["reader-read"]; require(read)
        // The full press interval is captured in the external simulator video;
        // a screenshot after release cannot establish absence of a press flash.
        let source = read.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        source.press(forDuration: 7.2, thenDragTo: source.withOffset(CGVector(dx: 0, dy: -100)),
                     withVelocity: .slow, thenHoldForDuration: 0.6)
        require(reader); XCTAssertTrue(app.buttons["reader-contents"].isHittable)
        capture("navigation-hold-cancelled")
        app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"])
        let listen = app.buttons["reader-read"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        listen.press(forDuration: 1.2, thenDragTo: listen.withOffset(CGVector(dx: 0, dy: -100)),
                     withVelocity: .slow, thenHoldForDuration: 0.6)
        require(app.buttons["reader-speech-play"])
        capture("listening-hold-cancelled")
    }

    private func pullVoice(distance: CGFloat) {
        let origin = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: -distance)),
                     withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    func testMarginNotesKeepUnsentVoicePlayersCollapsedUntilRequested() {
        open(extra: ["--get628-voice-recovery"], title: "GET317 合成验收 · 双译")
        wake()
        let ai = app.buttons["reader-ai"]; require(ai); ai.tap()
        require(app.navigationBars["旁注"])
        let recovery = app.buttons["chat-unsent-voice"]
        require(recovery, timeout: 5)
        XCTAssertTrue(recovery.label.contains("3"))
        XCTAssertGreaterThanOrEqual(recovery.frame.height, 44)
        let recordings = app.buttons.matching(NSPredicate(format: "label == %@", "播放语音"))
        XCTAssertEqual(recordings.count, 1, "Only the sent voice has a player in the collapsed conversation")
        capture("GET628-voice-collapsed")

        recovery.tap()
        XCTAssertEqual(recordings.count, 4, "All three retained originals are available after user expansion")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label == %@", "未识别到内容，未发送")).firstMatch.exists)
        capture("GET628-voice-expanded")

        let history = app.scrollViews["reader-conversation-history"]
        if !recovery.isHittable { history.swipeDown() }
        XCTAssertTrue(recovery.isHittable)
        recovery.tap()
        XCTAssertEqual(recordings.count, 1)
    }
    func testPullVoiceContinuesAfterReleaseAndExplicitSendCreatesOneMessage() {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: false)
        let originalPage = reader.value as? String
        pullVoice(distance: 160)
        let send = app.buttons["voice-capture-send"]; require(send)
        let recording = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in send.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [recording], timeout: 5), .completed)
        require(app.buttons["voice-capture-cancel"])
        let status = app.staticTexts["voice-capture-status"]; require(status)
        XCTAssertEqual(status.label, "豆包实时转写")
        XCTAssertTrue(app.staticTexts["voice-capture-hint"].isHittable)
        let text = app.staticTexts["voice-capture-transcript"]
        let live = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in text.label.contains("合成语音") }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [live], timeout: 5), .completed)
        XCTAssertFalse(app.navigationBars["旁注"].exists)
        capture("GET454-latched-live-transcript")
        send.tap()
        // The native reader remains mounted underneath final recognition.
        // Its AX existence is not proof that the drawer has finished closing.
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !self.app.buttons["voice-capture-cancel"].exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 15), .completed)
        require(reader, timeout: 15)
        XCTAssertEqual(reader.value as? String, originalPage)
        wake(); app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
        let voice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-voice-"))
        require(voice.firstMatch, timeout: 20)
        XCTAssertEqual(voice.count, 1, "One explicit send owns one retained original")
        capture("GET454-explicit-send-message")
    }
    func testShortPullDoesNotRecordAndOpenDrawerCancelsWithoutMovingPage() {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: false)
        let originalPage = reader.value as? String
        pullVoice(distance: 35)
        XCTAssertFalse(app.buttons["voice-capture-send"].exists)
        XCTAssertEqual(reader.value as? String, originalPage)
        pullVoice(distance: 150)
        let cancel = app.buttons["voice-capture-cancel"]; require(cancel)
        XCTAssertEqual(cancel.label, "取消本次录音")
        XCTAssertTrue(cancel.isHittable); XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        cancel.tap()
        require(reader)
        XCTAssertFalse(app.buttons["voice-capture-send"].exists)
        XCTAssertEqual(reader.value as? String, originalPage)
        capture("GET454-cancel-keeps-page")
    }
    func testOpenVoiceDrawerSurvivesRotationAtMaximumTypeWithReachableActions() {
        open(extra: ["--reader-voice-ui", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: false)
        pullVoice(distance: 150)
        let portraitSend = app.buttons["voice-capture-send"], portraitCancel = app.buttons["voice-capture-cancel"]
        require(portraitSend); require(portraitCancel)
        XCTAssertTrue(portraitSend.isHittable); XCTAssertTrue(portraitCancel.isHittable)
        XCTAssertGreaterThanOrEqual(portraitSend.frame.height, 44); XCTAssertGreaterThanOrEqual(portraitCancel.frame.height, 44)
        let elapsed = app.staticTexts["voice-capture-elapsed"]; require(elapsed)
        XCTAssertLessThan(elapsed.frame.height, elapsed.frame.width, "The elapsed time remains one readable line at maximum type")
        capture("GET454-portrait-maximum-type")
        XCUIDevice.shared.orientation = .landscapeLeft
        let send = app.buttons["voice-capture-send"], cancel = app.buttons["voice-capture-cancel"]
        require(cancel)
        XCTAssertTrue(cancel.isHittable); XCTAssertTrue(send.isHittable)
        XCTAssertEqual(cancel.label, "取消本次录音")
        XCTAssertEqual(send.label, "结束录音并发送语音和文字")
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44); XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        let recording = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in send.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [recording], timeout: 5), .completed)
        capture("GET454-landscape-maximum-type")
        cancel.tap(); require(reader)
    }

    func testFittedPDFPullOpensVoiceWithoutChangingItsSourcePage() throws {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · PDF")
        configureUnifiedReader(translated: false, vertical: false)
        let before = try settledBody()
        pullVoice(distance: 160)
        let cancel = app.buttons["voice-capture-cancel"]; require(cancel)
        XCTAssertTrue(cancel.isHittable); cancel.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !self.app.buttons["voice-capture-cancel"].exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        XCTAssertEqual(try settledBody(), before)
        capture("GET454-PDF-cancel-keeps-page")
    }
    func testPDFPinchKeepsNativeZoomAndZoomedPullDoesNotOpenVoice() throws {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · PDF")
        configureUnifiedReader(translated: false, vertical: false)
        let before = try settledBody()
        reader.pinch(withScale: 1.7, velocity: 1)
        XCTAssertNotEqual(try settledBody(), before, "The real PDFKit gesture changes rendered scale")
        XCTAssertFalse(app.buttons["voice-capture-send"].exists)
        pullVoice(distance: 130)
        XCTAssertFalse(app.buttons["voice-capture-send"].exists, "Zoomed PDF keeps its own pan")
        capture("GET454-PDF-native-pinch")
    }
    func testContinuousTextKeepsNativeScrollingWithoutStartingVoice() throws {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · 双译")
        configureUnifiedReader(translated: false, vertical: true)
        let before = try settledBody()
        pullVoice(distance: 160)
        XCTAssertFalse(app.buttons["voice-capture-send"].exists)
        XCTAssertNotEqual(try settledBody(), before, "The existing scroll pan keeps moving the source")
        capture("GET454-continuous-scroll-stays-native")
    }

    func testReleasedVoiceAppearsInChatWithoutAConfirmationOrSupplementaryEditor() {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · 双译"); wake()
        let ai = app.buttons["reader-ai"]; require(ai)
        ai.press(forDuration: 1.6)
        XCTAssertFalse(app.buttons["voice-capture-cancel"].exists, "Release commits the message; final recognition must not present a second cancel workflow")
        XCTAssertFalse(app.otherElements["voice-capture-bar"].exists)
        require(reader)
        XCTAssertFalse(app.navigationBars["旁注"].exists, "An asynchronous question leaves the reader in place")
        ai.tap(); require(app.navigationBars["旁注"])
        let voice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-voice-")).firstMatch
        require(voice, timeout: 15)
        let answer = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-assistant-message-")).firstMatch
        require(answer, timeout: 15)
        XCTAssertFalse(app.textFields["quick-voice-transcript"].exists)
        XCTAssertFalse(app.buttons["取消这条语音"].exists)
        XCTAssertFalse(app.buttons["发送这条语音"].exists)
        XCTAssertFalse(app.staticTexts["转写文字"].exists)
        XCTAssertFalse(app.otherElements["reader-reading-guide-content"].exists)
        XCTAssertFalse(app.otherElements["chat-saved-quote"].exists, "Implicit reading position is context, not a quotation the user selected")
        let history = app.scrollViews["reader-conversation-history"]
        history.swipeDown(); history.swipeDown()
        let user = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-user-message-")).firstMatch
        require(user)
        XCTAssertTrue(user.frame.intersects(history.frame), "Capture the actual user's words, not only the later answer")
        XCTAssertTrue(voice.frame.intersects(history.frame))
        XCTAssertTrue(voice.isHittable)
        capture("voice-ordinary-chat-message")
    }

    func testVoiceFailureDraftCanBeClearedAndRewrittenInAccessibilityLandscape() {
        open(extra: ["--reader-voice-ui", "--reader-voice-ui-failure", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             title: "GET317 合成验收 · 双译"); wake()
        XCUIDevice.shared.orientation = .landscapeLeft
        let ai = app.buttons["reader-ai"]; require(ai)
        ai.press(forDuration: 1.4)
        let dismiss = app.buttons["voice-capture-dismiss-error"]; require(dismiss, timeout: 2)
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertGreaterThanOrEqual(dismiss.frame.minY, app.frame.minY)
        capture("voice-failure-accessibility-landscape")
        XCUIDevice.shared.orientation = .portrait
        let draft = app.textViews["voice-capture-recovered-transcript"].exists
            ? app.textViews["voice-capture-recovered-transcript"] : app.textFields["voice-capture-recovered-transcript"]
        require(draft); draft.tap()
        let text = draft.value as? String ?? ""
        draft.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
        XCTAssertTrue(draft.exists, "Clearing the recovered words must keep their editor available")
        draft.typeText("A rewritten question")
        XCTAssertTrue((draft.value as? String ?? "").contains("A rewritten question"))
        capture("voice-recovered-draft-rewritten")
    }

    func testVoiceReleaseAtAccessibilitySizeInLandscapeReturnsToReading() {
        open(extra: ["--reader-voice-ui", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
             title: "GET317 合成验收 · 双译"); wake()
        XCUIDevice.shared.orientation = .landscapeLeft
        let ai = app.buttons["reader-ai"]; require(ai)
        ai.press(forDuration: 1.4)
        XCTAssertFalse(app.otherElements["voice-capture-bar"].exists)
        XCTAssertFalse(app.buttons["voice-capture-cancel"].exists)
        require(reader)
        XCTAssertTrue(ai.isHittable)
        XCTAssertGreaterThanOrEqual(ai.frame.height, 44)
        capture("voice-release-accessibility-landscape")
    }

    func testHeldVoiceSlidingUpCancelsWithoutSending() {
        open(extra: ["--reader-voice-ui"], title: "GET317 合成验收 · 双译"); wake()
        let ai = app.buttons["reader-ai"]; require(ai)
        let source = ai.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        source.press(forDuration: 1.5, thenDragTo: source.withOffset(CGVector(dx: 0, dy: -140)),
                     withVelocity: .slow, thenHoldForDuration: 0.7)
        require(reader)
        XCTAssertFalse(app.buttons["voice-capture-cancel"].exists)
        XCTAssertFalse(app.navigationBars["旁注"].exists)
        capture("voice-slide-cancelled")
    }

    func testReadingListeningAndContentsSwitchWithoutBlankWaitOrLostMenus() throws {
        open(extra: ["--reader-navigation-trace"], title: "GET317 合成验收 · 双译"); wake()
        capture("navigation-before-listening")
        let originalBody = try settledBody()
        let started = Date()
        app.buttons["reader-listen"].tap()
        let play = app.buttons["reader-speech-play"]; require(play, timeout: 3)
        XCTAssertFalse(play.label.contains("暂停"), "Opening the player must not start playback")
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "Bounded readiness includes XCTest event and polling overhead")
        capture("navigation-listening-ready")
        let read = app.buttons["reader-read"]; require(read); read.tap(); require(reader)
        let returnedMenu = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.reader.exists && self.reader.isEnabled && self.app.buttons["reader-read"].isSelected && self.app.buttons["reader-contents"].exists && self.app.buttons["reader-contents"].isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returnedMenu], timeout: 2), .completed, "Explicitly returning to reading must preserve the navigation controls")
        XCTAssertTrue(app.buttons["reader-ai"].isHittable)
        XCTAssertEqual(try settledBody(), originalBody, "Changing local mode must retain the actual source viewport")
        let contentsStart = Date()
        app.buttons["reader-contents"].tap(); require(app.navigationBars["目录"], timeout: 3)
        require(app.buttons["reader-contents-entry-0"], timeout: 3)
        XCTAssertLessThan(Date().timeIntervalSince(contentsStart), 5)
        capture("navigation-contents-ready")
        app.buttons["reader-contents-close"].tap(); require(reader)
        XCTAssertTrue(app.buttons["reader-contents"].isHittable)
        app.buttons["reader-listen"].tap(); require(play)
        XCTAssertFalse(play.label.contains("暂停"), "Switching local modes must not start playback")
        app.buttons["reader-contents"].tap(); require(app.navigationBars["目录"])
        app.buttons["reader-contents-close"].tap(); require(play)
        XCTAssertTrue(app.buttons["reader-read"].isHittable)
        capture("navigation-contents-returns-to-listening")
    }

    func testNightPaperContentsAndListeningKeepTheirSurface() throws {
        open(title: "GET317 合成验收 · 双译"); wake()
        app.buttons["reader-appearance"].tap()
        let night = app.buttons["夜读"]; require(night); night.tap()
        app.buttons["继续读"].firstMatch.tap(); wake()
        let original = try settledBody()
        app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"], timeout: 3)
        capture("night-listening")
        app.buttons["reader-contents"].tap(); require(app.buttons["reader-contents-entry-0"], timeout: 3)
        capture("night-contents")
        // A dark paper drawer must not expose a system-white list or navigation surface.
        let shot = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .high
        context.draw(shot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertLessThan((Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3, 100, "Night contents should retain the dark paper")
        app.buttons["reader-contents-close"].tap(); require(app.buttons["reader-read"])
        app.buttons["reader-read"].tap(); require(reader)
        XCTAssertTrue(app.buttons["reader-contents"].isHittable)
        XCTAssertEqual(try settledBody(), original)
        capture("night-returned-to-reading")
    }

    func testPDFListeningAndContentsReturnToTheSamePage() throws {
        open(title: "GET317 合成验收 · PDF"); wake()
        app.buttons["reader-next-chapter"].tap()
        let marker = "GET317_SYNTHETIC_PDF_PAGE_2"
        func renderedWords() throws -> String {
            let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        }
        let pageReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? renderedWords().contains(marker)) == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [pageReady], timeout: 8), .completed)
        capture("pdf-before-local-mode-switch"); wake()
        app.buttons["reader-listen"].tap(); require(app.buttons["reader-speech-play"], timeout: 3)
        app.buttons["reader-contents"].tap(); require(app.buttons["reader-contents-close"], timeout: 3)
        app.buttons["reader-contents-close"].tap(); require(app.buttons["reader-read"])
        app.buttons["reader-read"].tap(); require(reader)
        XCTAssertTrue(app.buttons["reader-contents"].isHittable)
        XCTAssertTrue(app.buttons["reader-ai"].isHittable)
        // PDFKit may refit its page by a few pixels when shown again. Verify the
        // actual rendered source marker, rather than binary PNG identity.
        XCTAssertTrue(try renderedWords().contains(marker), "Returning must show the actual second PDF page")
        capture("pdf-local-mode-return")
    }

    func testMarginalNoteOpensAndReopensAtLatestQuestionAndAnswer() {
        open(extra: ["--get461-marginal"], title: "GET317 合成验收 · 双译"); wake()
        func verifyLatest() {
            app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
            let history = app.scrollViews["reader-conversation-history"]; require(history)
            let question = app.descendants(matching: .any)["chat-user-message-get461-15"].firstMatch
            let answer = app.descendants(matching: .any)["chat-assistant-message-get461-15"].firstMatch
            require(question); require(answer)
            XCTAssertTrue(question.isHittable); XCTAssertTrue(answer.isHittable)
            XCTAssertGreaterThanOrEqual(question.frame.minY, history.frame.minY - 2)
            XCTAssertLessThan(answer.frame.minY, history.frame.maxY)
            XCTAssertFalse(app.staticTexts["你问"].exists)
            capture("get461-latest-pair")
            let followUps = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-follow-up-get461-15"))
            XCTAssertEqual(followUps.count, 3)
            XCTAssertEqual(followUps.element(boundBy: 0).frame.midY, followUps.element(boundBy: 1).frame.midY, accuracy: 2)
        }
        verifyLatest()
        app.scrollViews["reader-conversation-history"].swipeDown()
        app.buttons["reader-chat-return"].tap(); require(reader); wake()
        verifyLatest()
        let firstFollowUp = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat-follow-up-get461-15")).element(boundBy: 0)
        let sentText = firstFollowUp.label
        firstFollowUp.tap()
        let sent = app.textViews.matching(NSPredicate(format: "label == %@", sentText)).firstMatch
        require(sent)
        let newAnswer = app.textViews.matching(NSPredicate(format: "label BEGINSWITH %@", "GET317 合成 AI 回答样本")).firstMatch
        require(newAnswer)
        XCTAssertTrue(sent.isHittable); XCTAssertTrue(newAnswer.isHittable)
        capture("get461-new-exchange")
    }

    func testBrowsingChatDoesNotCollapseTheComposerOrCreateAnEmptyTail() {
        open(extra: ["--quiet-ai-saved-answer"], title: "GET317 合成验收 · 双译"); wake()
        app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
        let history = app.scrollViews["reader-conversation-history"]; require(history)
        let wakeComposer = app.buttons["chat-wake-composer"]; require(wakeComposer); wakeComposer.tap()
        let dismissKeyboard = app.buttons["chat-dismiss-keyboard"]; require(dismissKeyboard); dismissKeyboard.tap()
        let input = app.descendants(matching: .any)["reader-question"].firstMatch; require(input)
        let height = history.frame.height
        history.swipeDown()
        XCTAssertTrue(input.exists, "Browsing must not remove or resize the expanded composer")
        XCTAssertEqual(history.frame.height, height, accuracy: 2)
        let latest = app.buttons["chat-latest"]; require(latest); latest.tap()
        let last = app.descendants(matching: .any)["chat-assistant-message-quiet-target-15"].firstMatch; require(last)
        for _ in 0..<3 { history.swipeUp() }
        let settled = last.frame
        history.swipeUp()
        XCTAssertEqual(last.frame.minY, settled.minY, accuracy: 3, "The final message must stop moving when the history reaches its end")
        XCTAssertTrue(last.frame.intersects(history.frame), "The last message must not scroll away into an empty tail")
        capture("chat-stable-composer-and-bottom")
    }

    func testQuietAIOnlyShowsWithChromeAndOpensFullScreen() throws {
        open(title: "GET317 合成验收 · 双译")
        let before = try settledBody()
        XCTAssertFalse(app.buttons["reader-ai"].exists)
        wake(); let ai = app.buttons["reader-ai"]; require(ai); ai.tap()
        require(app.navigationBars["旁注"])
        let history = app.scrollViews["reader-conversation-history"]; require(history)
        XCTAssertGreaterThan(history.frame.height, app.frame.height * 0.65)
        capture("quiet-ai-fullscreen")
        app.buttons["reader-chat-return"].tap(); require(reader)
        XCTAssertEqual(try settledBody(), before)
        XCTAssertFalse(app.buttons["reader-ai"].exists)
        wake(); XCTAssertTrue(app.buttons["reader-ai"].isHittable)
    }

    func testListeningIslandExpandsBelowTheCameraAndKeepsPlaybackActionsReachable() {
        open(); wake(); app.buttons["reader-listen"].tap()
        let play = app.buttons["reader-speech-play"]; require(play)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in play.isEnabled && play.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 3), .completed)
        play.tap()
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in play.label == "暂停朗读" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 3), .completed)
        XCUIDevice.shared.press(.home)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        capture("listening-island-compact")
        let island = system.images.matching(NSPredicate(format: "label == %@", "听书中")).firstMatch
        XCTAssertTrue(island.waitForExistence(timeout: 5), system.debugDescription)
        island.press(forDuration: 1.2)
        let stop = system.buttons["结束听书"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5), system.debugDescription)
        XCTAssertGreaterThan(stop.frame.minY, 60, "Expanded playback controls must sit below the camera")
        XCTAssertLessThanOrEqual(stop.frame.maxY, system.frame.maxY)
        XCTAssertTrue(stop.isHittable)
        capture("listening-island-expanded")
        stop.tap()
    }

    func testListeningNavigationSleepsButPlayerStaysAvailable() {
        open(extra: ["--listening-design-preview"], title: "河畔的一天"); wake(); app.buttons["reader-listen"].tap()
        let play = app.buttons["reader-speech-play"]; require(play); play.tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.buttons["reader-listening-reveal"].exists && !self.app.buttons["reader-contents"].isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 10), .completed)
        XCTAssertTrue(play.isHittable)
        XCTAssertFalse(app.buttons["reader-ai"].exists)
        app.buttons["reader-listening-reveal"].tap(); require(app.buttons["reader-ai"])
        app.buttons["reader-ai"].tap(); require(app.navigationBars["旁注"])
        app.buttons["reader-chat-return"].tap(); require(play)
        XCTAssertEqual(play.label, "暂停朗读", "Opening and closing a reply preserves live playback")
        expandListeningTray()
        app.buttons["reader-listening-hide"].tap(); require(app.buttons["reader-listening-reveal"])
        XCTAssertTrue(play.isHittable); play.tap()
        XCTAssertEqual(play.label, "继续朗读")
        XCTAssertFalse(app.buttons["reader-ai"].exists, "The contracted player leaves secondary actions in its expanded tray")
        app.buttons["reader-listening-reveal"].tap(); require(app.buttons["reader-ai"])
        XCTAssertEqual(play.label, "继续朗读")
        capture("quiet-player-contraction-and-reply")
    }


}

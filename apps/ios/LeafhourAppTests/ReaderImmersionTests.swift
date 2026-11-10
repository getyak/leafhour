import XCTest
import SwiftUI
import LeafhourCore
@testable import Leafhour

@MainActor final class ReaderImmersionTests: XCTestCase {
    func testNativeSpeedButtonRetainsContactBeforeBoostRecognitionAndReleasesOnCancel() async throws {
        let speech = ReaderSpeech()
        var contacts: [Bool] = [], openedSettings = false
        let host = UIHostingController(rootView: ReaderListeningBoostButton(speech: speech,
            onSettings: { openedSettings = true }, onPressChange: { contacts.append($0) }))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 100, height: 60)
        window.rootViewController = host; window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
        func button(in view: UIView) -> UIButton? {
            if let value = view as? UIButton, value.accessibilityIdentifier == "reader-listening-speed-open" { return value }
            return view.subviews.lazy.compactMap { button(in: $0) }.first
        }
        let control = try XCTUnwrap(button(in: host.view))
        control.sendActions(for: .touchDown)
        XCTAssertEqual(contacts, [true], "Touch-down must retain the tray before the 0.35-second hold recognizer starts")
        XCTAssertFalse(speech.boosting)
        speech.speed = 1.2
        for _ in 0..<3 { await Task.yield() }
        host.view.layoutIfNeeded()
        XCTAssertEqual(contacts, [true], "Updating an idle speed button must not release a real held contact")
        control.sendActions(for: .touchCancel)
        XCTAssertEqual(contacts, [true, false])
        XCTAssertFalse(openedSettings, "A cancelled contact must not open settings")
    }

    func testListeningFollowWaitsForLayoutAndKeepsTheParagraphPairAboveThePlayer() async throws {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        scroll.contentSize = CGSize(width: 320, height: 2200)
        let view = UITextView(frame: .zero); view.isScrollEnabled = false
        scroll.addSubview(view)
        var parent = ReaderListeningText(text: "One synthetic sentence. Another sentence.", preferences: ReaderPreferences(),
            active: true, sentenceRange: NSRange(location: 0, length: 23), follows: true, paragraphHeight: 150, bottomClearance: 180)
        let coordinator = ReaderListeningText.Coordinator(parent)
        coordinator.update(view, category: .large)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(scroll.contentOffset.y, 0, "No layout means no consumed follow request")
        view.frame = CGRect(x: 0, y: 1000, width: 300, height: 70)
        coordinator.requestFollow(in: view)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertGreaterThan(scroll.contentOffset.y, 800)
        XCTAssertGreaterThanOrEqual(view.frame.minY, scroll.contentOffset.y)
        XCTAssertLessThanOrEqual(view.frame.minY + 150, scroll.contentOffset.y + 320, "The original and translation pair must fit above the player")
        let beforeExpansion = scroll.contentOffset.y
        parent.bottomClearance = 300; coordinator.parent = parent
        coordinator.update(view, category: .large)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertGreaterThan(scroll.contentOffset.y, beforeExpansion + 10, "An unchanged sentence must avoid a newly expanded player")
        parent.follows = false; coordinator.parent = parent
        coordinator.update(view, category: .large)
        scroll.setContentOffset(.zero, animated: false)
        coordinator.requestFollow(in: view)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(scroll.contentOffset.y, 0, "Paused playback/manual browsing cannot be pulled back by layout")
        parent.follows = true; parent.followRevision = UUID(); coordinator.parent = parent
        coordinator.update(view, category: .large)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertGreaterThan(scroll.contentOffset.y, 800, "Explicit resume follows the actual narration anchor")
    }

    func testListeningComparisonUsesExactParagraphTranslationWithoutInventedSentenceAlignment() throws {
        let previousLanguage = UserDefaults.standard.string(forKey: InterfaceLanguage.preferenceKey)
        InterfaceLanguage.saveSelection("zh-Hans")
        defer {
            if let previousLanguage { InterfaceLanguage.saveSelection(previousLanguage) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        let passage = try JSONDecoder().decode(Passage.self, from: Data(#"{"id":"p","text":"First sentence. Second sentence.","heading":false}"#.utf8))
        let translation = ReadingTranslation(original: passage.text, literal: "这是整段的直译。", interpretive: "这是意译。")
        let row = ReaderListeningPassage(chapterID: "c", passage: passage, variant: nil, translation: translation)
        XCTAssertEqual(row.content.text, passage.text)
        XCTAssertEqual(row.comparison, "这是整段的直译。")
        XCTAssertEqual(row.comparisonLabel, "直译 · 段落对照")
        let translated = ReaderListeningPassage(chapterID: "c", passage: passage, variant: .interpretive, translation: translation)
        XCTAssertEqual(translated.content.text, "这是意译。")
        XCTAssertEqual(translated.comparison, passage.text)
        XCTAssertEqual(translated.comparisonLabel, "原文 · 段落对照")
        let stale = ReaderListeningPassage(chapterID: "c", passage: passage, variant: nil, translation: ReadingTranslation(original: "another version", literal: "不可使用"))
        XCTAssertNil(stale.comparison)
    }

    func testNativeListeningPaintPreservesSelectedTextAndUsesReaderTypography() {
        var preferences = ReaderPreferences(); preferences.fontSize = 28; preferences.fontStyle = .sans
        let source = "A quiet 🙂 sentence remains selectable."
        var changes: [Bool] = []
        let initial = ReaderListeningText(text: source, preferences: preferences, active: false, onSelection: { changes.append($0) })
        let coordinator = ReaderListeningText.Coordinator(initial), view = UITextView()
        view.isEditable = false; view.delegate = coordinator
        coordinator.update(view, category: .large)
        let selected = (source as NSString).range(of: "quiet 🙂")
        view.selectedRange = selected
        let eventCount = changes.count
        coordinator.parent = ReaderListeningText(text: source, preferences: preferences, wordRange: (source as NSString).range(of: "sentence"), active: true, onSelection: { changes.append($0) })
        coordinator.update(view, category: .large)
        XCTAssertEqual(view.attributedText.string, source)
        XCTAssertEqual(view.selectedRange, selected)
        XCTAssertEqual(changes.count, eventCount, "Speech paint must not produce selection lifecycle changes")
        let font = view.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.pointSize, ReaderTypography.font(style: .sans, size: 28, traits: UITraitCollection(preferredContentSizeCategory: .large)).pointSize)
    }

    func testRepeatedListeningUpdatesDoNotEditTextOrReplaceAccessibilityActions() throws {
        let source = "A quiet 🙂 sentence remains selectable."
        let parent = ReaderListeningText(text: source, preferences: ReaderPreferences(), onSeek: { _ in })
        let coordinator = ReaderListeningText.Coordinator(parent), view = UITextView()
        view.isEditable = false; view.isScrollEnabled = false; view.delegate = coordinator
        let edits = ListeningTextEditingProbe(); view.textStorage.delegate = edits
        coordinator.update(view, category: .large)
        _ = coordinator.size(view, width: 320)
        let action = try XCTUnwrap(view.accessibilityCustomActions?.first)
        let selected = (source as NSString).range(of: "quiet 🙂")
        view.selectedRange = selected
        let initialEdits = edits.count
        XCTAssertGreaterThan(initialEdits, 0)

        for _ in 0..<8 {
            coordinator.prepareMeasurement(view, category: .large)
            _ = coordinator.size(view, width: 320)
            coordinator.update(view, category: .large)
            _ = coordinator.size(view, width: 320)
        }

        XCTAssertEqual(edits.count, initialEdits, "Unchanged representable updates and layout proposals must not invalidate TextKit again")
        XCTAssertTrue(view.accessibilityCustomActions?.first === action, "An unchanged accessibility action must retain its identity")
        XCTAssertEqual(view.selectedRange, selected)
        XCTAssertEqual(view.attributedText.string, source)
    }

    func testListeningActiveStateDoesNotRepaintButNewSentenceAndWordDo() {
        let source = "One sentence. Another sentence."
        var parent = ReaderListeningText(text: source, preferences: ReaderPreferences())
        let coordinator = ReaderListeningText.Coordinator(parent), view = UITextView()
        let edits = ListeningTextEditingProbe(); view.textStorage.delegate = edits
        coordinator.update(view, category: .large)
        let initialEdits = edits.count

        parent.active = true; coordinator.parent = parent
        coordinator.update(view, category: .large)
        XCTAssertEqual(edits.count, initialEdits, "Accessibility state alone does not change text attributes")
        XCTAssertEqual(view.accessibilityIdentifier, "reader-listening-active-sentence")

        parent.sentenceRange = (source as NSString).range(of: "One sentence.")
        parent.wordRange = (source as NSString).range(of: "sentence")
        coordinator.parent = parent; coordinator.update(view, category: .large)
        XCTAssertGreaterThan(edits.count, initialEdits, "A new spoken emphasis still repaints")
        let paintedEdits = edits.count
        coordinator.update(view, category: .large)
        XCTAssertEqual(edits.count, paintedEdits)
        XCTAssertEqual(view.attributedText.string, source)
    }

    func testListeningActionLanguageChangesOnceWithoutEditingTextOrLosingSelection() throws {
        let previousLanguage = UserDefaults.standard.string(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { InterfaceLanguage.saveSelection(previousLanguage) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        InterfaceLanguage.saveSelection("en")
        let parent = ReaderListeningText(text: "Keep this selection.", preferences: ReaderPreferences(), onSeek: { _ in })
        let coordinator = ReaderListeningText.Coordinator(parent), view = UITextView()
        let edits = ListeningTextEditingProbe(); view.textStorage.delegate = edits
        coordinator.update(view, category: .large)
        let first = try XCTUnwrap(view.accessibilityCustomActions?.first)
        let originalEdits = edits.count
        view.selectedRange = NSRange(location: 0, length: 4)
        InterfaceLanguage.saveSelection("ja")
        coordinator.update(view, category: .large)
        let japanese = try XCTUnwrap(view.accessibilityCustomActions?.first)
        XCTAssertFalse(first === japanese)
        XCTAssertNotEqual(first.name, japanese.name)
        XCTAssertEqual(edits.count, originalEdits)
        XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 4))
        coordinator.update(view, category: .large)
        XCTAssertTrue(view.accessibilityCustomActions?.first === japanese)
        XCTAssertEqual(edits.count, originalEdits)
    }

    func testOnlyAnExplicitLocateDismissalClearsNativeListeningSelection() async throws {
        let source = "A quiet 🙂 sentence remains selectable."
        let selected = (source as NSString).range(of: "quiet 🙂")
        let dismissal = UUID()
        var changes: [Bool] = []
        let initial = ReaderListeningText(text: source, preferences: ReaderPreferences(), selectionDismissalID: dismissal, onSelection: { changes.append($0) })
        let coordinator = ReaderListeningText.Coordinator(initial), view = UITextView()
        view.isEditable = false; view.delegate = coordinator
        coordinator.update(view, category: .large)
        view.selectedRange = selected
        coordinator.parent = ReaderListeningText(text: source, preferences: ReaderPreferences(), wordRange: NSRange(location: 0, length: 1), active: true,
            follows: true, followRevision: UUID(), selectionDismissalID: dismissal, onSelection: { changes.append($0) })
        coordinator.update(view, category: .large)
        XCTAssertEqual(view.selectedRange, selected, "Automatic sentence/follow updates keep native handles and copy intact")

        let explicitLocate = UUID(), eventCount = changes.count
        coordinator.parent.selectionDismissalID = explicitLocate
        coordinator.update(view, category: .large)
        XCTAssertEqual(view.selectedRange.length, 0, "An explicit locate releases native selection so the current sentence can be shown")
        XCTAssertEqual(view.attributedText.string, source)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(Array(changes.dropFirst(eventCount)), [false])

        view.selectedRange = selected
        coordinator.update(view, category: .large)
        XCTAssertEqual(view.selectedRange, selected, "Reusing the dismissal event must not clear a newly made selection")
    }

    func testDropKeepsExactCurrentSelectionAndRejectsExternalOrMultipleQuotes() {
        let quote = SelectedQuote(anchor: .init(chapterID: "chapter", passageID: "paragraph"), text: "中文🙂 selected source", origin: "translation", variant: "literal", translationOffset: 3)
        XCTAssertTrue(ReaderSelectionDrop.accepts([quote.text], quote: quote))
        XCTAssertFalse(ReaderSelectionDrop.accepts(["unrelated external text"], quote: quote))
        XCTAssertFalse(ReaderSelectionDrop.accepts([quote.text, quote.text], quote: quote))
        XCTAssertFalse(ReaderSelectionDrop.accepts([""], quote: quote))
    }

    func testSelectionDockFitsNarrowAndAccessibilityProposalsWithoutClippingActions() throws {
        let quote = SelectedQuote(anchor: .init(chapterID: "c", passageID: "p"), text: "A selected sentence remains available in full to Chat.")
        for width in [CGFloat(240), 320, 378] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let dock = ReaderSelectionDock(quote: quote, paper: .white, onAI: {}, onNote: {}, onTranslate: {}, onShare: {}, onClear: {})
                    .environment(\.dynamicTypeSize, size)
                let host = UIHostingController(rootView: dock)
                let fitting = host.sizeThatFits(in: CGSize(width: width, height: 2000))
                XCTAssertLessThanOrEqual(fitting.width, width + 0.5, "Actions must fit inside the proposed reader width")
                XCTAssertGreaterThan(fitting.height, 80, "The quote and real touch targets need their full height")
            }
        }
    }

    func testTranscriptUsesDisplayedUTF16WordsAcrossEmojiAndSentences() throws {
        let text = "中文🙂，慢慢读。下一句继续。"
        let word = (text as NSString).range(of: "下一句")
        let transcript = ReaderListeningTranscript(text: text, wordRange: word)
        XCTAssertEqual(transcript.lines.map(\.text), ["中文🙂，慢慢读。", "下一句继续。"])
        XCTAssertEqual(transcript.activeID, 1)
        XCTAssertEqual(transcript.lines[1].beforeWord, "")
        XCTAssertEqual(transcript.lines[1].word, "下一句")
        XCTAssertEqual(transcript.lines[1].afterWord, "继续。")
        XCTAssertNil(ReaderListeningTranscript(text: text, wordRange: NSRange(location: 900, length: 1)).activeID)
    }
}

private final class ListeningTextEditingProbe: NSObject, NSTextStorageDelegate {
    var count = 0
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        count += 1
    }
}

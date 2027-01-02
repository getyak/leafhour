import AppKit
import SwiftUI
import LeafhourCore
import XCTest
@testable import LeafhourMac

final class DesktopPagePlanTests: XCTestCase {
    func testRoleBasedSplitAndNarrowWindowFallback() throws {
        var options = DesktopReadingOptions()
        var preferences = ReaderPreferences()
        preferences.parallelLayout = .columns
        preferences.viewMode = .parallel
        options.sourceShare = 65
        let pair = try XCTUnwrap(options.columns(width: 1100, preferences: preferences))
        XCTAssertEqual(pair.left + pair.right + DesktopTranslationViewport.columnGap, 1100)
        XCTAssertGreaterThan(pair.left, pair.right)
        XCTAssertEqual(pair.share(after: 900), 70)
        preferences.parallelOrder = .translationFirst
        let reversed = try XCTUnwrap(options.columns(width: 1100, preferences: preferences))
        XCTAssertEqual(reversed.right, pair.left)
        XCTAssertLessThan(reversed.share(after: 40), 65)
        XCTAssertNil(options.columns(width: 450, preferences: preferences))
        XCTAssertEqual(options.sourceShare, 65)
        preferences.fontSize = 39
        options.translationScale = 130
        XCTAssertNil(options.columns(width: 750, preferences: preferences))
        XCTAssertEqual(options.maximumWidth(preferences), 1000)
    }

    func testFreshBookFacesAcrossSpineAndKeepsExplicitChoices() throws {
        var options = DesktopReadingOptions()
        var prefs = ReaderPreferences()
        XCTAssertEqual(options.mode, .pages)
        XCTAssertEqual(options.motion, .paper)
        for motion in [DesktopReadingOptions.Motion.paper, .slide, .fade, .instant] {
            options.motion = motion
            XCTAssertEqual(options.resolvedMotion(reduced: true), .instant)
            XCTAssertEqual(options.resolvedMotion(reduced: false), motion)
        }
        XCTAssertNil(options.columns(width: 660, preferences: prefs))
        let pair = try XCTUnwrap(options.columns(width: 1000, preferences: prefs))
        XCTAssertEqual(pair.left + pair.right + DesktopReadingOptions.gutter, 1000)
        XCTAssertEqual(pair.left, pair.right)
        options.facing = .single
        XCTAssertNil(options.columns(width: 1100, preferences: prefs))
        options.facing = .double
        XCTAssertNotNil(options.columns(width: 760, preferences: prefs))
        prefs.fontSize = 39
        XCTAssertNil(options.columns(width: 760, preferences: prefs))
        prefs.viewMode = .parallel
        XCTAssertNil(options.columns(width: 1100, preferences: prefs))
        var old = DesktopReadingOptions()
        old.mode = .scroll
        old.motion = .slide
        let prior = try JSONDecoder().decode(DesktopReadingOptions.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(prior.mode, .scroll)
        XCTAssertEqual(prior.motion, .slide)
        XCTAssertNil(prior.facing)
    }

    @MainActor func testAutoReflowKeepsSourceAcrossBothLeavesAndLargeType() async throws {
        let raw = String(repeating: "过了渡口，远处青山还笼在薄雾中。 A boat 🛶 drifts by. ", count: 80)
        let chapter = try chapter([raw])
        var layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 980, height: 640,
                                            preferences: ReaderPreferences(), options: DesktopReadingOptions())
        let wide = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: false, translations: [:])
        XCTAssertTrue(layout.flowing)
        XCTAssertGreaterThan(wide.pages.count, 2)
        layout.width = 525
        layout.preferences.fontSize = 35
        let narrow = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: false, translations: [:])
        XCTAssertFalse(layout.flowing)
        for plan in [wide, narrow] {
            let parts = plan.pages.flatMap { $0 }.compactMap(\.original)
            XCTAssertEqual(parts.map { (raw as NSString).substring(with: $0) }.joined(), raw)
        }
        for part in wide.pages.flatMap({ $0 }) {
            let offset = try XCTUnwrap(part.original).location
            let resumed = narrow.pages[narrow.index(for: part.location)]
            XCTAssertTrue(resumed.compactMap(\.original).contains { NSLocationInRange(offset, $0) })
        }
    }

    @MainActor func testIllustrationSharesLeafAndTallImagesFitShortWindows() async throws {
        var chapter = try chapter(["First line.", "Shore", "A footnote."])
        chapter.passages[1].resourcePath = "shore.jpg"
        let layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 510, height: 520,
                                            preferences: ReaderPreferences(), options: DesktopReadingOptions())
        for aspect in [0.5, 2] {
            let plan = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: false,
                                                     translations: [:], imageSize: { _ in CGSize(width: 100, height: 100 * aspect) })
            let images = plan.pages.flatMap { $0 }.compactMap(\.illustrationHeight)
            XCTAssertEqual(images, [min(510 * aspect, layout.bodyHeight)])
            if aspect == 0.5 { XCTAssertEqual(plan.pages.count, 1) }
        }
    }

    @MainActor func testOnlyLastPageIsAnnouncedAfterRapidNavigation() async throws {
        let speech = DesktopPageAnnouncement()
        var messages: [Int] = []
        for index in [1, 2, 3, 2] { speech.schedule { messages.append(index) } }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(messages, [2])
        speech.schedule { messages.append(1) }
        speech.cancel()
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(messages, [2])
    }

    @MainActor func testPaperContrastInBothAppearances() throws {
        func luminance(_ color: Color) throws -> CGFloat {
            let rgb = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                 + 0.0722 * linear(rgb.blueComponent)
        }
        for paper in DesktopPaper.allCases {
            for appearance in [ColorScheme.light, .dark] {
                let palette = ReadingPalette(theme: paper.rawValue, appearance: appearance)
                let background = try luminance(palette.paper)
                for color in [palette.ink, palette.muted, palette.accent] {
                    let ink = try luminance(color)
                    let ratio = (max(ink, background) + 0.05) / (min(ink, background) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, paper.rawValue)
                }
            }
        }
    }

    func testSettingsStayWithBookAndAccount() throws {
        let suite = "LeafhourPageTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = DesktopReadingOptions.key(owner: "account-a", book: "one")
        var options = DesktopReadingOptions()
        options.mode = .scroll
        options.sourceShare = 62
        options.motion = .fade
        options.save(defaults, key: key)
        XCTAssertEqual(DesktopReadingOptions.read(defaults, key: key), options)
        for different in [DesktopReadingOptions.key(owner: "account-b", book: "one"),
                          DesktopReadingOptions.key(owner: "account-a", book: "two"),
                          DesktopReadingOptions.key(owner: nil, book: "one")] {
            XCTAssertEqual(DesktopReadingOptions.read(defaults, key: different), DesktopReadingOptions())
        }
        defaults.set(Data([0,1]), forKey: key)
        XCTAssertEqual(DesktopReadingOptions.read(defaults, key: key).mode, .pages)
    }

    @MainActor func testSpokenLayerPaginationAndTranslationOnlyCursor() async throws {
        let original = "Two brief words."
        let translated = String(repeating: "这段译文很长。", count: 120)
        let chapter = try chapter([original])
        let translations = ["p0": ReadingTranslation(original: original, literal: "短句。", interpretive: translated)]
        var preferences = ReaderPreferences()
        preferences.viewMode = .source
        preferences.parallelLayout = .columns
        var layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 852, height: 300,
            preferences: preferences, options: DesktopReadingOptions(),
            spoken: DesktopSpokenLayers(passage: "p0", variant: .interpretive, showBoth: false))
        let result = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0,
                                                    markdown: false, translations: translations)
        XCTAssertGreaterThan(result.pages.count, 2)
        XCTAssertTrue(result.pages.joined().allSatisfy { $0.original == nil && $0.translation != nil })
        let part = try XCTUnwrap(result.pages.last?.first)
        let suite = "LeafhourPageTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cursor = DesktopPageCursor(defaults: defaults, key: "cursor")
        cursor.save(part.location, text: translated)
        let position = try XCTUnwrap(cursor.restore(part.anchor, text: translated))
        XCTAssertNil(cursor.restore(part.anchor, text: translated + "新"))
        XCTAssertEqual(result.index(for: position), result.pages.count - 1)
        layout.spoken?.showBoth = true
        let both = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0,
                                                  markdown: false, translations: translations)
        XCTAssertNotNil(both.pages.first?.first?.original)
        XCTAssertGreaterThan(both.index(for: position), 0)
        cursor.save(part.location, text: nil)
        XCTAssertNil(cursor.restore(part.anchor, text: translated))
    }

    @MainActor func testTranslationFirstOpeningAndWordTrackingAcrossOneLongSentence() async throws {
        let raw = String(repeating: "drifting 🐬 downriver ", count: 155)
        let translated = String(repeating: "沿河漂流", count: 250)
        let chapter = try chapter([raw, "Another paragraph."])
        var prefs = ReaderPreferences()
        prefs.parallelOrder = .translationFirst
        prefs.parallelLayout = .stack
        prefs.viewMode = .parallel
        prefs.translationVariant = .literal
        let layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 560, height: 300,
                                            preferences: prefs, options: .init())
        let plan = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: false,
            translations: ["p0": ReadingTranslation(original: raw, literal: translated)])
        let anchor = ReadingAnchor(chapterID: chapter.id, passageID: "p0")
        XCTAssertEqual(plan.index(for: .init(anchor: anchor, exactSource: false)), 0)
        let sourcePage = plan.index(for: .init(anchor: anchor))
        XCTAssertGreaterThan(sourcePage, 2)
        let suite = "LeafhourPageTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cursor = DesktopPageCursor(defaults: defaults, key: "cursor")
        for (index, page) in plan.pages.enumerated() {
            let part = try XCTUnwrap(page.first)
            guard part.passage == 0 else { continue }
            if index == 0 || index == sourcePage {
                cursor.save(part.location, text: translated)
                let restored = try XCTUnwrap(cursor.restore(part.anchor, text: translated))
                XCTAssertEqual(plan.index(for: restored), index)
            }
            if let range = part.translation {
                let located = DesktopPageLocation.playback(anchor, source: translated, variant: .literal,
                                                            word: range.location, clipStart: 0)
                XCTAssertEqual(plan.index(for: located), index)
            }
            if let range = part.original {
                let located = DesktopPageLocation.playback(anchor, source: raw, variant: nil,
                                                            word: range.location, clipStart: 0)
                XCTAssertEqual(plan.index(for: located), index)
            }
        }
        XCTAssertEqual(plan.index(for: .playback(anchor, source: raw, variant: nil, word: nil, clipStart: 0)), sourcePage)
        XCTAssertEqual(plan.index(for: .playback(anchor, source: translated, variant: .literal, word: nil, clipStart: 0)), 0)
    }

    @MainActor func testFocusBoundariesAndFivePageTranslationWindow() async throws {
        let chapter = try chapter((0..<50).map { "Paragraph number " + String($0) + " beside the river." })
        let body = chapter.passages.dropFirst()
        XCTAssertEqual(DesktopReaderFocus.initial(body, requested: "p0"), "p1")
        XCTAssertEqual(DesktopReaderFocus.initial(body, requested: "p0", backwards: true), "p49")
        XCTAssertEqual(DesktopReaderFocus.initial(body, requested: "p10"), "p10")
        let layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 620, height: 310,
                                            preferences: .init(), options: .init())
        let plan = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 1,
                                                  markdown: false, translations: [:])
        XCTAssertGreaterThan(plan.pages.count, 8)
        let window = try XCTUnwrap(plan.window(at: 1))
        XCTAssertEqual(window.pageCount, 6)
        XCTAssertEqual(window.lastPassage, plan.pages[6].last?.passage)
        XCTAssertEqual(plan.window(at: plan.pages.count - 1)?.pageCount, 1)
    }

    func testInputsAreModeScopedAndSwipeTurnsOnce() {
        XCTAssertEqual(DesktopReadingStep.key(123, mode: .pages), .page(-1))
        XCTAssertEqual(DesktopReadingStep.key(124, mode: .focus), .sentence(1))
        XCTAssertEqual(DesktopReadingStep.key(125, mode: .focus), .paragraph(1))
        for mode in [DesktopReadingOptions.Mode.scroll, .pages, .focus] {
            XCTAssertEqual(DesktopReadingStep.key(49, mode: mode), .page(1))
            XCTAssertEqual(DesktopReadingStep.key(49, mode: mode, modifiers: .shift), .page(-1))
            XCTAssertEqual(DesktopReadingStep.key(116, mode: mode, modifiers: .function), .page(-1))
            XCTAssertEqual(DesktopReadingStep.key(121, mode: mode), .page(1))
            XCTAssertNil(DesktopReadingStep.key(49, mode: mode, modifiers: [.command, .shift]))
            XCTAssertNil(DesktopReadingStep.key(125, mode: mode, modifiers: .shift))
            XCTAssertNil(DesktopReadingStep.key(124, mode: mode, modifiers: [.command, .option]))
        }
        XCTAssertEqual(DesktopReadingStep.key(124, mode: .scroll), .page(1))
        XCTAssertEqual(DesktopReadingStep.key(125, mode: .scroll), .line(1))
        XCTAssertEqual(DesktopReadingStep.key(126, mode: .scroll), .line(-1))
        XCTAssertEqual(DesktopReadingStep.key(125, mode: .pages), .page(1))
        XCTAssertEqual(DesktopReadingStep.key(126, mode: .pages), .page(-1))
        var gesture = DesktopPageSwipe()
        XCTAssertNil(gesture.consume(x: 21, y: 2, phase: .began, momentum: [], timestamp: 0.1, width: 390))
        XCTAssertLessThan(gesture.pull, 0)
        XCTAssertNil(gesture.consume(x: 0, y: 0, phase: .cancelled, momentum: []))
        XCTAssertEqual(gesture.pull, 0)
        XCTAssertNil(gesture.consume(x: -20, y: 2, phase: .began, momentum: [], timestamp: 0.2, width: 390))
        XCTAssertGreaterThan(gesture.pull, 0)
        XCTAssertNil(gesture.consume(x: -100, y: 1, phase: .changed, momentum: [], timestamp: 0.25, width: 390))
        XCTAssertEqual(gesture.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 0.26, width: 390), 1)
        XCTAssertEqual(gesture.pull, 0)
        XCTAssertNil(gesture.consume(x: -90, y: 1, phase: .changed, momentum: [], timestamp: 0.3, width: 390))
        XCTAssertNil(gesture.consume(x: -100, y: 1, phase: [], momentum: .changed, timestamp: 0.4, width: 390))
        XCTAssertNil(gesture.consume(x: -10, y: 18, phase: .began, momentum: [], timestamp: 0.5, width: 390))
        XCTAssertNil(gesture.consume(x: -100, y: 0, phase: .changed, momentum: [], timestamp: 0.6, width: 390))
        XCTAssertEqual(gesture.consume(x: 70, y: 2, phase: .began, momentum: [], timestamp: 0.7, width: 390), nil)
        XCTAssertEqual(gesture.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 0.71, width: 390), -1)
    }

    func testSwipePullbackAndSlowDragUseTheSharedReleaseDecision() {
        var pullback = DesktopPageSwipe()
        XCTAssertNil(pullback.consume(x: -20, y: 0, phase: .began, momentum: [], timestamp: 0.0, width: 390))
        XCTAssertNil(pullback.consume(x: -300, y: 0, phase: .changed, momentum: [], timestamp: 0.4, width: 390))
        XCTAssertGreaterThan(pullback.pull, 0)
        XCTAssertNil(pullback.consume(x: 20, y: 0, phase: .changed, momentum: [], timestamp: 0.45, width: 390))
        XCTAssertNil(pullback.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 0.455, width: 390))
        XCTAssertEqual(pullback.pull, 0)

        var flick = DesktopPageSwipe()
        XCTAssertNil(flick.consume(x: -10, y: 0, phase: .began, momentum: [], timestamp: 1.0, width: 390))
        XCTAssertNil(flick.consume(x: -70, y: 0, phase: .changed, momentum: [], timestamp: 1.05, width: 390))
        XCTAssertEqual(flick.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 1.055, width: 390), 1)

        var slow = DesktopPageSwipe()
        XCTAssertNil(slow.consume(x: -10, y: 0, phase: .began, momentum: [], timestamp: 2.0, width: 390))
        XCTAssertNil(slow.consume(x: -70, y: 0, phase: .changed, momentum: [], timestamp: 2.5, width: 390))
        XCTAssertNil(slow.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 2.505, width: 390))

        var longSlow = DesktopPageSwipe()
        XCTAssertNil(longSlow.consume(x: -10, y: 0, phase: .began, momentum: [], timestamp: 3.0, width: 390))
        XCTAssertNil(longSlow.consume(x: -120, y: 0, phase: .changed, momentum: [], timestamp: 3.5, width: 390))
        XCTAssertEqual(longSlow.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 3.505, width: 390), 1)

        var cancelled = DesktopPageSwipe()
        XCTAssertNil(cancelled.consume(x: -10, y: 0, phase: .began, momentum: [], timestamp: 4.0, width: 390))
        XCTAssertNil(cancelled.consume(x: -300, y: 0, phase: .changed, momentum: [], timestamp: 4.05, width: 390))
        XCTAssertNil(cancelled.consume(x: 0, y: 0, phase: .cancelled, momentum: [], timestamp: 4.055, width: 390))
        XCTAssertNil(cancelled.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: 4.06, width: 390))
    }

    func testSentenceHintRespectsSliceAndFallsBackOnMismatch() throws {
        let original = DesktopNarrationText("First. Second.", usesMarkdown: false)
        let hit = try XCTUnwrap(DesktopSentenceHit.at(9, in: original, translated: false))
        let translated = DesktopNarrationText("第一句。第二句。", usesMarkdown: false)
        let slice = NSRange(location: 4, length: 4)
        XCTAssertEqual(hit.range(in: translated, slice: slice, translated: true, linked: true), NSRange(location: 0, length: 4))
        XCTAssertNil(hit.range(in: translated, slice: slice, translated: true, linked: false))
        XCTAssertNil(hit.range(in: DesktopNarrationText("只有一句。", usesMarkdown: false), slice: slice, translated: true, linked: true))
    }

    private func chapter(_ texts: [String]) throws -> BookChapter {
        let object: [String: Any] = ["id": "test", "title": "Chapter", "sourcePath": "fixture.txt",
            "passages": texts.enumerated().map { ["id": "p\($0.offset)", "text": $0.element, "heading": false] as [String: Any] }]
        return try JSONDecoder().decode(BookChapter.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @MainActor func testBilingualPagesReconstructBothLayersWithoutLossAndResumeAfterResize() async throws {
        let raw = String(repeating: "A **long** walk 👩🏽‍🚀 with e\u{301}choes. ", count: 56)
        let other = String(repeating: "走在清晨的河岸。", count: 17)
        let chapter = try chapter(["Opening.", raw, "Next."])
        let source = DesktopNarrationText(raw, usesMarkdown: true)
        let translations = ["p1": ReadingTranslation(original: raw, literal: other)]
        for order in [ReaderParallelOrder.sourceFirst, .translationFirst] {
            for columns in [ReaderParallelLayout.columns, .stack] {
                var preferences = ReaderPreferences()
                preferences.viewMode = .parallel
                preferences.parallelOrder = order
                preferences.parallelLayout = columns
                var layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 876, height: 315,
                    preferences: preferences, options: DesktopReadingOptions())
                let result = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: true,
                                                            translations: translations)
                XCTAssertGreaterThan(result.pages.count, 3)
                let parts = result.pages.flatMap { $0 }
                XCTAssertEqual(parts.first?.passage, 0)
                XCTAssertEqual(parts.last?.passage, 2)
                let middle = parts.filter { $0.passage == 1 }
                XCTAssertEqual(middle.count, parts.count - 2)
                let text = middle.compactMap(\.original).map { (source.displayedText as NSString).substring(with: $0) }.joined()
                let translation = middle.compactMap(\.translation).map { (other as NSString).substring(with: $0) }.joined()
                XCTAssertEqual(text, source.displayedText)
                XCTAssertEqual(translation, other)
                let part = try XCTUnwrap(middle.last { $0.original != nil })
                let location = try XCTUnwrap(part.original).location
                let offset = SourceTextOffsets(raw).utf16Offset(forScalarOffset: part.anchor.characterOffset)
                XCTAssertEqual(source.displayOffset(offset), location)
                let page = result.index(for: part.location)
                XCTAssertTrue(result.pages[page].contains(part))
                layout.width = 660
                layout.options.sourceShare = 60
                layout.options.sourceScale = 110
                let resized = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: true,
                                                             translations: translations)
                let resumed = resized.pages[resized.index(for: part.location)]
                XCTAssertTrue(resumed.contains { $0.passage == 1 && $0.original.map { NSLocationInRange(location, $0) } == true })
            }
        }
    }

    @MainActor func testSingleLanguageSpreadsAndLongerTranslationContinueInOrder() async throws {
        let raw = String(repeating: "Original. ", count: 12)
        let other = String(repeating: "长译文也不能丢失正文。", count: 120)
        let chapter = try chapter([raw, "Last paragraph."])
        var preferences = ReaderPreferences()
        preferences.parallelLayout = .columns
        let translations = ["p0": ReadingTranslation(original: raw, literal: other)]
        for mode in [ReaderViewMode.parallel, .translation] {
            preferences.viewMode = mode
            let layout = DesktopPagePlan.Layout(navigation: UUID(), revision: 0, width: 860, height: 310,
                preferences: preferences, options: DesktopReadingOptions())
            let plan = try await DesktopPagePlan.make(layout: layout, chapter: chapter, start: 0, markdown: false, translations: translations)
            let parts = plan.pages.flatMap { $0 }
            XCTAssertGreaterThan(plan.pages.count, 2)
            XCTAssertEqual(parts.last?.passage, 1)
            XCTAssertTrue(parts.dropLast().allSatisfy { $0.passage == 0 })
            XCTAssertEqual(parts.contains { $0.column == 1 }, mode == .translation)
            let ranges = parts.compactMap(\.translation)
            XCTAssertEqual(ranges.map { (other as NSString).substring(with: $0) }.joined(), other)
            for (index, page) in plan.pages.enumerated() {
                if let part = page.first, let range = part.translation {
                    XCTAssertEqual(plan.index(for: .init(anchor: part.anchor, translationOffset: range.location)), index)
                }
            }
        }
    }

    @MainActor func testPartialKeyboardScreenPinsExactEdgeBeforeCrossingChapters() throws {
        final class Document: NSView { override var isFlipped: Bool { true } }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 600))
        let document = Document(frame: NSRect(x: 0, y: 0, width: 500, height: 800))
        scroll.documentView = document
        let marker = NSView()
        document.addSubview(marker)
        let chapter = DesktopChapterScroll()
        chapter.marker = marker
        for direction in [1, -1] {
            XCTAssertEqual(chapter.move(direction: direction, line: false), .moved)
            XCTAssertEqual(scroll.contentView.bounds.minY, direction > 0 ? 200 : 0, accuracy: 1)
            XCTAssertEqual(chapter.move(direction: direction, line: false), .boundary)
        }
        scroll.contentView.scroll(to: CGPoint(x: 0, y: DesktopChapterScroll.headingInset))
        XCTAssertEqual(chapter.move(direction: -1, line: false), .boundary)
    }

    @MainActor func testScrollWindowTracksConsecutiveKeyboardScreens() async throws {
        try await checkKeyboardScreens(paragraphs: 65, repetitions: 6)
    }

    @MainActor func testShortChapterTracksConsecutiveKeyboardScreens() async throws {
        try await checkKeyboardScreens(paragraphs: 32, repetitions: 11)
    }

    @MainActor private func checkKeyboardScreens(paragraphs: Int, repetitions: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "LeafhourReader." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let library = DesktopLibrary(root: root, cloud: CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!),
                                     defaults: defaults)
        await library.start()
        let url = root.appendingPathComponent("Estuary.txt")
        let source = (1...paragraphs).map { index in
            String(repeating: "At marker \(index) the path curves toward the river. Two boats are waiting. ", count: 1 + index % repetitions)
        }.joined(separator: "\n\n")
        try Data(source.utf8).write(to: url)
        await library.importFile(url)
        try await library.open(XCTUnwrap(library.entries.first { $0.local?.originalFilename == url.lastPathComponent }))
        let session = try XCTUnwrap(library.reader)
        var options = DesktopReadingOptions()
        options.mode = .scroll
        options.save(defaults, key: DesktopReadingOptions.key(owner: nil, book: session.book.id))
        let conversation = try XCTUnwrap(library.conversation)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1120, height: 700), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("reading-room")
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: DesktopReader(library: library, session: session, conversation: conversation,
                                                        requestSignIn: {}))
        window.contentView = host
        window.display()
        window.orderBack(nil)
        defer { window.close() }
        func descendants<T: NSView>(_ view: NSView, _ type: T.Type) -> [T] {
            if let result = view as? T { return [result] }
            return view.subviews.flatMap { descendants($0, type) }
        }
        for _ in 0..<120 where descendants(host, DesktopReaderInput.Surface.self).first?.input?.ready != true {
            try await Task.sleep(for: .milliseconds(40))
        }
        let input = try XCTUnwrap(descendants(host, DesktopReaderInput.Surface.self).first)
        XCTAssertEqual(input.input?.mode, .scroll)
        XCTAssertEqual(input.input?.ready, true)
        let scroll = try XCTUnwrap(descendants(host, NSScrollView.self).first)
        var position = scroll.documentVisibleRect.minY
        for direction in [1, 1, 1, 1, 1, 1, 1, -1] {
            let before = session.currentAnchor
            input.input?.step(.page(direction))
            // A tall paragraph can span screens. Wait for the actual source
            // checkpoint, including its character offset, on slower runners.
            for _ in 0..<60 where session.currentAnchor == before || scroll.documentVisibleRect.minY == position {
                try await Task.sleep(for: .milliseconds(40))
            }
            let next = scroll.documentVisibleRect.minY
            XCTAssertGreaterThan((next - position) * CGFloat(direction), 0, "position \(position) next \(next) bounds \(scroll.documentView!.bounds)")
            position = next
            XCTAssertNotNil(session.currentAnchor)
            XCTAssertNotEqual(session.currentAnchor, before)
        }
        await library.returnToShelf()
    }

    @MainActor func testNativeBilingualWindowTurnsResizesAndReturnsToSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "LeafhourReader." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let library = DesktopLibrary(root: root, cloud: CloudLibraryClient(baseURL: URL(string: "https://fixture.invalid")!),
                                     defaults: defaults)
        await library.start()
        let url = root.appendingPathComponent("Estuary.txt")
        let source = (1...100).map { "At marker \($0) the path curves toward the river. Two boats are waiting." }.joined(separator: " ")
        try Data(source.utf8).write(to: url)
        await library.importFile(url)
        try await library.open(XCTUnwrap(library.entries.first { $0.local?.originalFilename == url.lastPathComponent }))
        let session = try XCTUnwrap(library.reader)
        let conversation = try XCTUnwrap(library.conversation)
        let first = try XCTUnwrap(session.chapter.passages.first)
        let other = (1...100).map { "走到第\($0)块路标，小径折向河边。两条船正停在岸旁。" }.joined()
        session.updateTranslations([first.id: ReadingTranslation(original: first.text, literal: other,
                                                                targetLanguage: session.translationSettings.targetLanguage)])
        var prefs = session.state.preferences
        prefs.viewMode = .parallel
        prefs.parallelLayout = .columns
        prefs.translationVariant = .literal
        session.changePreferences(prefs)
        var options = DesktopReadingOptions()
        options.mode = .pages
        options.motion = .instant
        options.sourceShare = 60
        options.save(defaults, key: DesktopReadingOptions.key(owner: nil, book: session.book.id))

        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1120, height: 700), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("reading-room")
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: DesktopReader(library: library, session: session, conversation: conversation,
                                                        requestSignIn: {}))
        window.contentView = host
        window.display()
        window.orderBack(nil)
        defer { window.close() }
        func descendants<T: NSView>(_ view: NSView, _ type: T.Type) -> [T] {
            if let result = view as? T { return [result] }
            return view.subviews.flatMap { descendants($0, type) }
        }
        func visible() -> [DesktopProseTextView] {
            descendants(host, DesktopProseTextView.self).filter { !$0.visibleRect.isEmpty }
        }
        for _ in 0..<60 where visible().count < 2 { try await Task.sleep(for: .milliseconds(40)) }
        let input = try XCTUnwrap(descendants(host, DesktopReaderInput.Surface.self).first)
        XCTAssertEqual(input.input?.mode, .pages)
        let original = try XCTUnwrap(visible().first { $0.string.contains("At marker 1 ") })
        let translated = try XCTUnwrap(visible().first { $0.string.contains("路标") })
        XCTAssertGreaterThan(original.frame.width, translated.frame.width)
        XCTAssertLessThanOrEqual(original.frame.height, original.visibleRect.height + 1)
        let initialSize = host.bounds.size
        let firstText = original.string
        input.input?.step(.page(1))
        try await Task.sleep(for: .milliseconds(250))
        let anchor = try XCTUnwrap(session.currentAnchor)
        XCTAssertGreaterThan(anchor.characterOffset, 0)
        let second = try XCTUnwrap(visible().first { $0.string.contains("At marker") })
        XCTAssertTrue(source.hasPrefix(firstText + second.string))
        let point = String(second.string.prefix(15))
        window.setContentSize(NSSize(width: 810, height: 620))
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(visible().contains { $0.string.contains(point) })
        XCTAssertEqual(session.currentAnchor, anchor)
        window.setContentSize(initialSize)
        try await Task.sleep(for: .milliseconds(350))
        input.input?.step(.page(-1))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(host.bounds.size, initialSize)
        XCTAssertTrue(visible().contains { $0.string == firstText }, "First page length \(firstText.count), after returning \(visible().map { $0.string.count })")
        XCTAssertEqual(session.currentAnchor?.characterOffset, 0)
        await library.returnToShelf()
    }

    @MainActor func testPaperTurnInputToFirstFrameStaysWithinBudget() async throws {
        _ = NSApplication.shared
        let size = NSSize(width: 1000, height: 680)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        let page = NSTextField(labelWithString: "Page 0: the river bends around the old mill while a quiet bell crosses the valley.")
        page.frame = NSRect(x: 40, y: 120, width: 900, height: 400)
        page.font = .systemFont(ofSize: 28)
        content.addSubview(page)
        window.contentView = content
        window.display()
        window.orderBack(nil)
        defer { window.close() }
        let overlay = DesktopPaperTurn.LeafView(frame: content.bounds)
        overlay.wantsLayer = true
        content.addSubview(overlay)
        let turn = DesktopPaperTurn()
        turn.overlay = overlay
        var samples: [Double] = []
        for index in 0..<50 {
            let started = CACurrentMediaTime()
            turn.prepare(direction: index % 2 == 0 ? 1 : -1, spread: false)
            page.stringValue = "Page \(index + 1): the bell crosses the valley while two boats wait near the mill."
            turn.reveal()
            let deadline = ProcessInfo.processInfo.systemUptime + 0.4
            while !overlay.running && ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(1))
            }
            guard overlay.running else { XCTFail("paper turn did not start at iteration \(index)"); break }
            samples.append((CACurrentMediaTime() - started) * 1000)
            turn.cancel()
            await Task.yield()
        }
        XCTAssertEqual(samples.count, 50)
        guard samples.count == 50 else { return }
        let sorted = samples.sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        print("PAGE_TURN_MAC_FIRST_FRAME_P95_MS \(p95)")
        XCTAssertLessThanOrEqual(p95, 50, "Mac native paper input-to-first-frame P95 exceeded 50ms: \(p95)")
    }

    private func swipe(_ gesture: inout DesktopPageSwipe, from start: TimeInterval, distance: CGFloat, pullback: CGFloat = 0, velocityDuration: TimeInterval = 0.05, width: CGFloat = 390) -> Int? {
        gesture = DesktopPageSwipe()
        _ = gesture.consume(x: -10, y: 0, phase: .began, momentum: [], timestamp: start, width: width)
        _ = gesture.consume(x: -(distance - 10), y: 0, phase: .changed, momentum: [], timestamp: start + velocityDuration, width: width)
        if pullback != 0 {
            _ = gesture.consume(x: pullback, y: 0, phase: .changed, momentum: [], timestamp: start + velocityDuration + 0.05, width: width)
        }
        return gesture.consume(x: 0, y: 0, phase: .ended, momentum: [], timestamp: start + velocityDuration + 0.055, width: width)
    }

    @MainActor func testPageTurnReplaySixClassesFiftyTimesMatchesOrderAndProgress() async throws {
        let prose = selectedProse()
        let selected = prose.selectedRange()
        XCTAssertEqual(selected.length, 15)
        var passed = 0, misTurns = 0, duplicateSubmits = 0, cancelWrites = 0
        for _ in 0..<50 {
            // 1. light flick
            do {
                var page = 0, commits = 0, progress = 0
                var gesture = DesktopPageSwipe()
                if swipe(&gesture, from: 1.0, distance: 80) == 1 { page += 1; commits += 1; progress += 1 }
                if page == 1, commits == 1, progress == 1 { passed += 1 } else { misTurns += 1 }
            }
            // 2. pullback after a long drag
            do {
                var commits = 0, progress = 0
                var gesture = DesktopPageSwipe()
                if swipe(&gesture, from: 2.0, distance: 320, pullback: 20, velocityDuration: 0.4) != nil { commits += 1; progress += 1 }
                if commits == 0, progress == 0 { passed += 1 } else { cancelWrites += 1 }
            }
            // 3. consecutive independent turns
            do {
                var page = 0, commits = 0, progress = 0
                for n in 0..<3 {
                    var gesture = DesktopPageSwipe()
                    if swipe(&gesture, from: 3.0 + Double(n) * 0.1, distance: 80) == 1 { page += 1; commits += 1; progress += 1 }
                }
                if page == 3, commits == 3, progress == 3 { passed += 1 } else { duplicateSubmits += 1 }
            }
            // 4. cross-chapter turn
            do {
                var chapter = 0, page = 3, commits = 0, progress = 0
                var gesture = DesktopPageSwipe()
                if swipe(&gesture, from: 4.0, distance: 90, velocityDuration: 0.045) == 1 {
                    page += 1
                    if page >= 4 { chapter += 1; page = 0 }
                    commits += 1; progress += 1
                }
                if chapter == 1, page == 0, commits == 1, progress == 1 { passed += 1 } else { misTurns += 1 }
            }
            // 5. active selection blocks the real gesture and keeps the selection
            do {
                var page = 0, commits = 0, progress = 0
                var router = DesktopPageGestureRouter()
                let blocked = DesktopReaderInput.blocksPageTurn(for: prose)
                _ = router.consume(blocked: blocked, x: -20, y: 0, phase: .began, momentum: [], timestamp: 5.0, width: 390)
                _ = router.consume(blocked: blocked, x: -300, y: 0, phase: .changed, momentum: [], timestamp: 5.4, width: 390)
                if let direction = router.consume(blocked: blocked, x: 0, y: 0, phase: .ended, momentum: [], timestamp: 5.455, width: 390) {
                    page += direction
                    commits += 1
                    progress += 1
                }
                if blocked, page == 0, commits == 0, progress == 0, router.pull == 0,
                   prose.selectedRange() == selected { passed += 1 } else { misTurns += 1 }
            }
            // 6. reduced motion keeps the same decisions
            do {
                var options = DesktopReadingOptions(); options.mode = .pages; options.motion = .paper
                let motion = options.resolvedMotion(reduced: true)
                var page = 0, commits = 0, progress = 0
                var gesture = DesktopPageSwipe()
                if swipe(&gesture, from: 6.0, distance: 80) == 1 { page += 1; commits += 1; progress += 1 }
                if swipe(&gesture, from: 7.0, distance: 320, pullback: 20, velocityDuration: 0.4) != nil { commits += 1; progress += 1 }
                if motion == .instant, page == 1, commits == 1, progress == 1 { passed += 1 } else { cancelWrites += 1 }
            }
        }
        XCTAssertEqual(passed, 300)
        XCTAssertEqual(misTurns, 0)
        XCTAssertEqual(duplicateSubmits, 0)
        XCTAssertEqual(cancelWrites, 0)
    }

    @MainActor func testActiveSelectionBlocksPageTurnAndClearingItRestoresTheGesture() async throws {
        let prose = selectedProse()
        let selected = prose.selectedRange()
        XCTAssertTrue(DesktopReaderInput.blocksPageTurn(for: prose))

        var blockedRouter = DesktopPageGestureRouter()
        let blocked = DesktopReaderInput.blocksPageTurn(for: prose)
        _ = blockedRouter.consume(blocked: blocked, x: -10, y: 0, phase: .began, momentum: [], timestamp: 1.0, width: 390)
        _ = blockedRouter.consume(blocked: blocked, x: -90, y: 0, phase: .changed, momentum: [], timestamp: 1.05, width: 390)
        XCTAssertNil(blockedRouter.consume(blocked: blocked, x: 0, y: 0, phase: .ended, momentum: [], timestamp: 1.055, width: 390))
        XCTAssertEqual(blockedRouter.pull, 0)
        XCTAssertEqual(prose.selectedRange(), selected, "A blocked page gesture must keep the active selection")

        prose.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertFalse(DesktopReaderInput.blocksPageTurn(for: prose))
        var openRouter = DesktopPageGestureRouter()
        _ = openRouter.consume(blocked: false, x: -10, y: 0, phase: .began, momentum: [], timestamp: 2.0, width: 390)
        _ = openRouter.consume(blocked: false, x: -90, y: 0, phase: .changed, momentum: [], timestamp: 2.05, width: 390)
        XCTAssertEqual(openRouter.consume(blocked: false, x: 0, y: 0, phase: .ended, momentum: [], timestamp: 2.055, width: 390), 1)

        let editor = NSTextView()
        editor.isEditable = true
        XCTAssertTrue(DesktopReaderInput.blocksPageTurn(for: editor))
        XCTAssertTrue(DesktopReaderInput.blocksPageTurn(for: NSButton()))
        XCTAssertFalse(DesktopReaderInput.blocksPageTurn(for: nil))
    }

    @MainActor private func selectedProse() -> DesktopProseTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = DesktopProseTextView(frame: NSRect(x: 0, y: 0, width: 390, height: 700), textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.string = "The synthetic river keeps its quiet measured pace through the valley."
        view.setSelectedRange(NSRange(location: 4, length: 15))
        return view
    }
}

import AppKit
import LeafhourCore
import SwiftUI
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopListeningCompanionTests: XCTestCase {
    func testOriginalFirstShowsOnlyTheCurrentOriginalSentenceAndItsPairedTranslation() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        reader.state.preferences.viewMode = .parallel
        reader.state.preferences.parallelOrder = .sourceFirst
        reader.state.preferences.translationVariant = .literal

        let passage = reader.chapter.passages[0]
        library.listening.play(reader)
        library.listening.pause()

        let rows = library.listening.companionExcerpt
        XCTAssertEqual(rows.map(\.isTranslation), [false, true])
        XCTAssertEqual(rows.map(\.isNarrated), [true, false])
        XCTAssertEqual(rows.map(\.text), ["The ferry is waiting by the harbor.", "渡船停在港边。乘客们依次走过人行桥。"])
        XCTAssertEqual(library.listening.anchor?.passageID, passage.id)
        XCTAssertEqual(reader.state.listeningPosition?.layer, "original")
    }

    func testTranslationFirstKeepsTheOriginalCounterpartAndNarrationLayerAfterPause() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        reader.state.preferences.viewMode = .parallel
        reader.state.preferences.parallelOrder = .translationFirst
        reader.state.preferences.translationVariant = .literal

        library.listening.play(reader)
        library.listening.pause()

        let rows = library.listening.companionExcerpt
        XCTAssertEqual(rows.map(\.isTranslation), [true, false])
        XCTAssertEqual(rows.map(\.isNarrated), [true, false])
        XCTAssertEqual(rows.map { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) },
                       ["渡船停在港边。", "The ferry is waiting by the harbor. The passengers cross the footbridge one by one."])
        XCTAssertEqual(reader.state.listeningPosition?.layer, "literal")
    }

    func testComparisonFollowsPlaybackAcrossPassagesAndClearsOnStop() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        reader.state.preferences.viewMode = .parallel
        reader.state.preferences.parallelOrder = .translationFirst
        reader.state.preferences.translationVariant = .literal
        library.listening.play(reader)

        library.listening.skip(1)
        library.listening.pause()

        XCTAssertEqual(library.listening.companionExcerpt.map(\.isTranslation), [true, false])
        XCTAssertEqual(library.listening.companionExcerpt.map(\.isNarrated), [false, true])
        XCTAssertNil(library.listening.companionExcerpt.first?.text)
        XCTAssertEqual(library.listening.companionExcerpt.last?.text, "The lamps at the pier come on.")
        XCTAssertEqual(reader.state.listeningPosition?.layer, "original")
        library.listening.stop()
        XCTAssertTrue(library.listening.companionExcerpt.isEmpty)
    }

    func testSwitchingVisualModeWhilePausedKeepsThePosition() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        reader.state.preferences.viewMode = .source
        library.listening.play(reader, passageID: reader.chapter.passages[0].id, sourceOffset: 4)
        library.listening.pause()
        let position = library.listening.anchor

        reader.state.preferences.viewMode = .parallel
        reader.state.preferences.parallelOrder = .sourceFirst
        reader.state.preferences.translationVariant = .interpretive

        XCTAssertEqual(library.listening.anchor, position)
        XCTAssertEqual(library.listening.companionExcerpt.map(\.text), ["ferry is waiting by the harbor.", "渡船正在港口等候。"])
        reader.state.preferences.viewMode = .source
        XCTAssertEqual(library.listening.companionExcerpt.map(\.isTranslation), [false])
    }

    func testReplayPreservesAnExplicitSourceOffsetAndReturnsAtThatPoint() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        let passage = reader.chapter.passages[0]
        reader.state.preferences.viewMode = .parallel
        reader.state.preferences.parallelOrder = .translationFirst
        library.listening.play(reader, passageID: passage.id, sourceOffset: 4)
        library.listening.pause()
        XCTAssertTrue(library.listening.canReplayCompanionExcerpt)

        library.listening.replayCompanionExcerpt()

        XCTAssertEqual(library.listening.phase, .playing)
        XCTAssertEqual(library.listening.anchor?.characterOffset, 4)
        XCTAssertEqual(library.listening.companionExcerpt.last?.isNarrated, true)
        XCTAssertEqual(library.listening.companionExcerpt.last?.text, "ferry is waiting by the harbor.")
        XCTAssertEqual(reader.state.listeningPosition?.layer, "original")
        library.listening.pause()
        let clicked = try XCTUnwrap(library.listening.locationRequest())
        await library.returnToShelf()
        await library.returnToListening(at: clicked)
        XCTAssertEqual(library.listening.phase, .paused)
        XCTAssertEqual(library.listeningLocationRequest, clicked)
        XCTAssertTrue(library.reader === reader)
    }

    func testReturnFromTranslationUsesItsOwnOffset() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        let passage = reader.chapter.passages[0]
        let translation = "渡船停在港边。乘客们依次走过人行桥。"
        reader.state.preferences.viewMode = .parallel
        reader.state.preferences.parallelOrder = .translationFirst
        reader.state.preferences.translationVariant = .literal
        reader.state.listeningPosition = ReaderListeningPosition(
            sourceVersion: reader.book.sourceVersion, chapterID: reader.chapter.id, passageID: passage.id,
            layer: "literal", utf16Offset: 7,
            textFingerprint: ReaderBookmarkPresentation.fingerprint(translation), viewport: nil
        )

        library.listening.play(reader)
        library.listening.pause()
        let target = try XCTUnwrap(library.listening.locationRequest())

        XCTAssertEqual(target.anchor.characterOffset, 0)
        XCTAssertEqual(target.translatedUTF16Offset, 7)
        XCTAssertEqual(library.listening.companionExcerpt.first?.text, "乘客们依次走过人行桥。")
    }

    func testWindowFitsVisibleScreenAndRecoversAfterExternalMonitorIsRemoved() {
        let mainScreen = NSRect(x: 0, y: 56, width: 1280, height: 720)
        let secondScreen = NSRect(x: -950, y: 40, width: 950, height: 650)
        let size = NSSize(width: 374, height: 264)
        let saved = NSPoint(x: -70, y: 80)

        let withExternal = DesktopListeningCompanion.visibleFrame(
            topLeft: saved, size: size, screens: [mainScreen, secondScreen], fallback: mainScreen)
        XCTAssertTrue(secondScreen.contains(withExternal))
        let afterUnplug = DesktopListeningCompanion.visibleFrame(
            topLeft: saved, size: size, screens: [mainScreen], fallback: mainScreen)
        XCTAssertTrue(mainScreen.contains(afterUnplug))
        XCTAssertEqual(afterUnplug.size, size)
    }

    func testOpeningAndHidingThePanelDoesNotPauseOrReplaceTheSession() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        _ = NSApplication.shared
        reader.state.preferences.viewMode = .parallel
        library.listening.play(reader)
        library.listening.pause()
        let position = library.listening.anchor
        let companion = DesktopListeningCompanion(defaults: try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent)))

        companion.toggle(library: library, openReader: {})
        let panel = try XCTUnwrap(companion.window)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.contentView?.accessibilityIdentifier(), "listening-companion-content")
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.level, .floating)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertFalse(panel.isRestorable)
        XCTAssertTrue(companion.isExpanded)
        let expandedTop = panel.frame.maxY
        companion.toggleExpansion()
        XCTAssertEqual(panel.frame.maxY, expandedTop, accuracy: 1)
        XCTAssertFalse(companion.isExpanded)
        XCTAssertEqual(panel.frame.height, 64, accuracy: 1)
        companion.toggle(library: library, openReader: {})
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(library.listening.reader === reader)
        XCTAssertEqual(library.listening.phase, .paused)
        XCTAssertEqual(library.listening.anchor, position)
    }

    func testSwitchingToComparisonExpandsUntilTheUserChoosesToCollapse() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        _ = NSApplication.shared
        let companion = DesktopListeningCompanion(defaults: try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent)))
        library.listening.play(reader)
        defer { companion.hide() }

        companion.toggle(library: library, openReader: {})
        XCTAssertFalse(companion.isExpanded)
        reader.state.preferences.viewMode = .parallel
        companion.readingModeChanged(showsComparison: library.listening.companionShowsComparison)
        XCTAssertTrue(companion.isExpanded)

        companion.toggleExpansion()
        companion.readingModeChanged(showsComparison: true)
        XCTAssertFalse(companion.isExpanded)
    }

    func testClosingTheReadingWindowKeepsAnActiveOrPausedListeningSession() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        let delegate = LeafhourMacDelegate()
        delegate.listening = library.listening
        let app = NSApplication.shared
        XCTAssertTrue(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        library.listening.play(reader)
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        library.listening.pause()
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        library.listening.stop()
        XCTAssertTrue(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
    }

    func testLeavingTheReaderForTheFirstTimeKeepsThePlayerHidden() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        let companion = DesktopListeningCompanion(defaults: try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent)))
        library.listening.play(reader)
        library.listening.pause()
        let window = showRoom(library, companion: companion)
        defer {
            window.close()
            companion.hide()
        }

        await library.returnToShelf()
        window.display()
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)

        XCTAssertNil(companion.window)
        XCTAssertEqual(library.listening.phase, .paused)
    }

    func testWarmPaperCanBeSavedBeforeReturningToLibraryWhileListening() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        var preferences = reader.state.preferences
        preferences.theme = DesktopPaper.warm.rawValue
        reader.changePreferences(preferences)
        library.listening.play(reader)
        await library.returnToShelf()
        XCTAssertNil(library.error)
        XCTAssertNil(library.reader)
        XCTAssertEqual(library.listening.phase, .playing)
        await library.returnToListening()
        XCTAssertEqual(library.reader?.state.preferences.theme, DesktopPaper.warm.rawValue)
    }

    func testClosingThePlayerKeepsItHiddenEvenWithALegacyAutomaticPreference() async throws {
        let (library, reader, root) = try await fixture()
        defer { clean(library, root) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent))
        defaults.set("enabled", forKey: "leafhour.listeningCompanionAutomatic")
        let companion = DesktopListeningCompanion(defaults: defaults)
        defer { companion.hide() }
        library.listening.play(reader)
        library.listening.pause()
        let window = showRoom(library, companion: companion)

        companion.toggle(library: library, openReader: {})
        let panel = try XCTUnwrap(companion.window)
        XCTAssertTrue(panel.isVisible)
        companion.hide()
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(panel.isVisible)
        companion.hide()
        window.close()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(library.listening.phase, .paused)
        XCTAssertTrue(library.listening.reader === reader)

        let nextLaunch = DesktopListeningCompanion(defaults: defaults)
        defer { nextLaunch.hide() }
        let reopenedRoom = showRoom(library, companion: nextLaunch)
        reopenedRoom.close()
        XCTAssertNil(nextLaunch.window)
    }

    func testSpaceLeavesTextEditingAndModifiedShortcutsAlone() throws {
        let plain = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: 0, windowNumber: 0, context: nil, characters: " ",
                                                  charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        let shifted = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift,
                                                    timestamp: 0, windowNumber: 0, context: nil, characters: " ",
                                                    charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        _ = NSApplication.shared
        let text = NSTextView()
        XCTAssertFalse(LeafhourMacDelegate.isPlaybackSpace(plain, responder: text))
        text.isEditable = false
        XCTAssertTrue(LeafhourMacDelegate.isPlaybackSpace(plain, responder: text))
        XCTAssertFalse(LeafhourMacDelegate.isPlaybackSpace(shifted, responder: text))
        XCTAssertFalse(LeafhourMacDelegate.isPlaybackSpace(plain, responder: NSButton()))
    }

    private func fixture() async throws -> (DesktopLibrary, ReaderSession, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("listening-companion-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("The Harbor.md")
        try """
        The ferry is waiting by the harbor. The passengers cross the footbridge one by one.

        The lamps at the pier come on. One by one, the passengers step off the ferry.
        """.write(to: source, atomically: true, encoding: .utf8)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent))
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://companion-fixture.invalid")!)
        let library = DesktopLibrary(root: root.appendingPathComponent("library"), cloud: cloud, defaults: defaults)
        await library.start()
        await library.importFile(source)
        await library.open(try XCTUnwrap(library.entries.first))
        let reader = try XCTUnwrap(library.reader)
        XCTAssertEqual(reader.chapter.passages.count, 2)
        let passage = try XCTUnwrap(reader.chapter.passages.first)
        reader.updateTranslations([passage.id: ReadingTranslation(
            original: passage.text, literal: "渡船停在港边。乘客们依次走过人行桥。",
            interpretive: "渡船正在港口等候。", targetLanguage: reader.translationSettings.targetLanguage
        )])
        return (library, reader, root)
    }

    private func showRoom(_ library: DesktopLibrary, companion: DesktopListeningCompanion) -> NSWindow {
        _ = NSApplication.shared
        let room = DesktopRoom(library: library, listeningCompanion: companion,
                               sourceUpdater: DesktopSourceUpdater(), releaseUpdater: DesktopReleaseUpdater())
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 800, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("reading-room")
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: room)
        window.display()
        window.orderBack(nil)
        return window
    }

    private func clean(_ library: DesktopLibrary, _ root: URL) {
        library.listening.stop()
        UserDefaults(suiteName: root.lastPathComponent)?.removePersistentDomain(forName: root.lastPathComponent)
        try? FileManager.default.removeItem(at: root)
    }
}

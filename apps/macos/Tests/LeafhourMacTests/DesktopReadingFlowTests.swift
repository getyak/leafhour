import AppKit
import Foundation
import SwiftUI
import LeafhourCore
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopReadingFlowTests: XCTestCase {
    func testPasswordLoginCloudShelfOpeningAndResumeAreAccountScoped() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!, configuration: configuration)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-test-" + UUID().uuidString))
        let model = DesktopLibrary(root: directory, cloud: cloud, defaults: defaults)
        await model.start()
        XCTAssertNil(model.account)
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        XCTAssertEqual(model.account?.id, DesktopFlowProtocol.owner)

        let remote = try XCTUnwrap(model.entries.first { $0.remote?.id == "fixture-novel" })
        await model.open(remote)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertEqual(reader.book.cloud?.ownerID, DesktopFlowProtocol.owner)
        XCTAssertEqual(reader.chapter.passages.first?.text, "A brisk passage on the river.")
        let next = try XCTUnwrap(reader.chapter.passages.last)
        let anchor = ReadingAnchor(chapterID: reader.chapter.id, passageID: next.id, characterOffset: 3)
        reader.protectOpeningPosition()
        reader.moved(anchor)
        try await model.closeReader()
        let downloaded = try XCTUnwrap(model.entries.first { $0.remote?.id == "fixture-novel" })
        XCTAssertNotNil(downloaded.local)
        await model.open(downloaded)
        XCTAssertEqual(model.reader?.currentAnchor, anchor)
        let conversation = try XCTUnwrap(model.conversation)
        conversation.settings.selected = .leafhour
        conversation.draft = "What moved the travelers?"
        conversation.send()
        for _ in 0..<100 {
            if conversation.activeID == nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(conversation.activeID)
        let reply = try XCTUnwrap(conversation.turns.last)
        XCTAssertEqual(reply.passageID, "passage-2")
        XCTAssertEqual(reply.answer, "The current carried them onward.", reply.error ?? "")
        XCTAssertEqual(reply.sources.first?.passageID, "passage-2")
        let current = try XCTUnwrap(model.reader?.book)
        let currentSource = try XCTUnwrap(reply.sources.first)
        XCTAssertEqual(currentSource.location, "A Novel · The River")
        XCTAssertEqual(currentSource.destination(in: current), ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2"))
        var longer = current
        let prefix = "甲🚆e\u{0301} Along the river. "
        longer.chapters[0].passages[1].text = prefix + currentSource.quote
        XCTAssertEqual(currentSource.destination(in: longer)?.characterOffset, prefix.unicodeScalars.count)
        longer.chapters[0].passages[1].text += " " + currentSource.quote
        XCTAssertEqual(currentSource.destination(in: longer)?.characterOffset, 0, "Repeated quotations retain paragraph placement")
        XCTAssertEqual(reply.sources.count, 2)
        XCTAssertNil(reply.sources.last?.destination(in: current), "An old answer can reuse the current passage ID")
        let legacy = try JSONDecoder().decode(DesktopSource.self, from: Data(#"{"bookID":"fixture-novel","passageID":"passage-2","layer":"original","quote":"The river carried them onward."}"#.utf8))
        XCTAssertEqual(legacy.quote, currentSource.quote)
        XCTAssertNil(legacy.destination(in: current), "An archived excerpt without edition metadata stays readable")
        XCTAssertEqual(reply.followUps, ["How does the author describe the river?"])

        let citationReader = conversation.session
        var translationOnly = citationReader.state.preferences
        translationOnly.viewMode = .translation
        translationOnly.translationVariant = .literal
        citationReader.changePreferences(translationOnly)
        let destination = try XCTUnwrap(currentSource.destination(in: citationReader.book))
        conversation.openSourceInReader(destination)
        XCTAssertNil(conversation.revealedOriginal, "Without a translation, the original is already visible.")
        let citedPassage = try XCTUnwrap(citationReader.chapter.passages.first { $0.id == destination.passageID })
        citationReader.updateTranslations([
            destination.passageID: ReadingTranslation(original: citedPassage.text, literal: "The current carried them onward.",
                                                      targetLanguage: citationReader.translationSettings.targetLanguage)
        ])
        conversation.openSourceInReader(destination)
        XCTAssertEqual(conversation.revealedOriginal, destination)
        XCTAssertEqual(citationReader.currentAnchor, destination)
        XCTAssertEqual(citationReader.state.preferences, translationOnly)
        conversation.showTranslationAtSource()
        XCTAssertNil(conversation.revealedOriginal)
        XCTAssertEqual(citationReader.currentAnchor, destination)
        XCTAssertEqual(citationReader.state.preferences, translationOnly)
        conversation.openSourceInReader(destination)
        let other = ReadingAnchor(chapterID: citationReader.chapter.id, passageID: "passage-1")
        citationReader.go(to: citationReader.chapterIndex, anchor: other)
        XCTAssertNil(conversation.revealedOriginal, "A later navigation supersedes the citation presentation.")

        try await model.signOut()
        XCTAssertNil(model.reader)
        XCTAssertNil(model.account)
        XCTAssertFalse(model.entries.contains { $0.remote?.id == "fixture-novel" || $0.local?.cloud != nil })
    }

    func testOfflineImportAndNarrationCursorCanCrossChapterBoundaries() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bookURL = directory.appendingPathComponent("fixture.md")
        try Data("# River\n\nFirst paragraph.\n\nSecond paragraph.\n\n# Hill\n\nLast paragraph.".utf8).write(to: bookURL)
        let model = DesktopLibrary(root: directory.appendingPathComponent("library"),
                                   cloud: CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!))
        await model.start()
        await model.importFile(bookURL)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertGreaterThanOrEqual(reader.book.chapters.count, 2)
        let chapter = reader.book.chapters[0]
        let cursor = NarrationCursor(chapter: 0, passage: chapter.passages.count - 1)
        let next = try XCTUnwrap(cursor.moving(1, in: reader.book.chapters))
        XCTAssertEqual(next.chapter, 1)
        XCTAssertEqual(next.moving(-1, in: reader.book.chapters), cursor)
        try await model.closeReader()
        XCTAssertNotNil(model.recentEntry)
    }

    func testReadingNoteKeepsItsDraftAndSyncsWithTheSameAccountAndPassage() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://note-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first { $0.remote?.id == "fixture-novel" }))
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        let anchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2")
        let quote = try XCTUnwrap(DesktopReadingNotes.originalQuote(in: reader, at: anchor))
        XCTAssertEqual(quote.text, "The river carried them onward.")

        let id = UUID()
        let body = "The river takes over the action."
        reader.keepNoteDraft(quote, text: body, submissionID: id)
        try await model.closeReader()
        let scope = try XCTUnwrap(UUID(uuidString: DesktopFlowProtocol.owner))
        let library = try OfflineLibrary(root: directory, scope: .account(scope))
        let onDisk = try await library.state(reader.book.id)
        XCTAssertEqual(onDisk.drafts[quote.id]?.body, body)
        XCTAssertTrue(onDisk.notes.isEmpty)

        await model.open(try XCTUnwrap(model.entries.first { $0.local?.id == reader.book.id }))
        let reopened = try XCTUnwrap(model.reader, model.error ?? "")
        let resumedQuote = try XCTUnwrap(DesktopReadingNotes.originalQuote(in: reopened, at: anchor))
        XCTAssertEqual(resumedQuote, quote)
        let uploaded = expectation(description: "Book note arrives at the account service")
        DesktopFlowProtocol.onNoteUpload = { row in
            XCTAssertEqual(row["id"].string, id.uuidString.lowercased())
            XCTAssertEqual(row["passageId"].string, anchor.passageID)
            XCTAssertEqual(row["contentVersion"].string, "v1")
            XCTAssertEqual(row["quote"].string, quote.text)
            XCTAssertEqual(row["quoteOrigin"].string, "original")
            XCTAssertEqual(row["text"].string, body)
            uploaded.fulfill()
        }
        defer { DesktopFlowProtocol.onNoteUpload = nil }
        let saved = await reopened.saveNote(resumedQuote, text: body, id: id, clientPlatform: nil)
        XCTAssertTrue(saved)
        await fulfillment(of: [uploaded], timeout: 6)
        try await model.closeReader()

        let savedState = try await library.state(reader.book.id)
        XCTAssertNil(savedState.drafts[quote.id])
        let note = try XCTUnwrap(savedState.notes.first)
        XCTAssertEqual(note.id, id)
        XCTAssertEqual(note.anchor, anchor)
        XCTAssertEqual(note.body, body)
        XCTAssertNil(note.clientPlatform)
    }

    func testReadingNotesIncludeSameEditionAccountNotesWithoutChangingTheLiveReader() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://account-notes-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first { $0.remote?.id == "fixture-novel" }))
        let reader = try XCTUnwrap(model.reader)
        let anchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2", characterOffset: 4)
        reader.go(to: 0, anchor: anchor)
        let quote = try XCTUnwrap(DesktopReadingNotes.originalQuote(in: reader, at: anchor))
        let saved = await reader.saveNote(quote, text: "A local note.", clientPlatform: nil)
        XCTAssertTrue(saved)
        reader.draft(quote, text: "A local draft.")

        let notes = try await model.readingNotes(for: reader)
        let displayed = try XCTUnwrap(notes)
        XCTAssertEqual(Set(displayed.map(\.body)), Set(["A local note.", "A note from the Web.", "A note from the iPhone."]))
        let web = try XCTUnwrap(displayed.first { $0.clientPlatform == "web" })
        XCTAssertEqual(web.anchor.passageID, anchor.passageID)
        XCTAssertEqual(web.quote, quote.text)
        XCTAssertEqual(web.quoteOrigin, "original")
        XCTAssertEqual(reader.currentAnchor, anchor)
        XCTAssertEqual(reader.state.drafts[quote.id]?.body, "A local draft.")
        XCTAssertEqual(reader.state.notes.map(\.body), ["A local note."])
        try await model.closeReader()
    }

    func testRejectedSavedSessionKeepsCachedAccountBooksClosedAndRestoresDeviceShelf() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let privateFile = directory.appendingPathComponent("private-book.md")
        let deviceFile = directory.appendingPathComponent("device-book.md")
        try Data("# Private book\n\nAn account-only paragraph.".utf8).write(to: privateFile)
        try Data("# Device book\n\nAn offline paragraph.".utf8).write(to: deviceFile)
        let owner = try XCTUnwrap(UUID(uuidString: DesktopFlowProtocol.owner))
        let privateLibrary = try OfflineLibrary(root: directory, scope: .account(owner))
        let deviceLibrary = try OfflineLibrary(root: directory, scope: .device)
        let cachedBook = try await privateLibrary.importFile(privateFile)
        let deviceBook = try await deviceLibrary.importFile(deviceFile)
        let account = CloudAccount(id: DesktopFlowProtocol.owner, email: "reader@example.invalid", displayName: nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!,
                                       credential: CloudCredential(account: account, token: "expired-fixture"),
                                       configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        let startup = Task { await model.start() }
        var verifying = false
        for _ in 0..<100 {
            if DesktopFlowProtocol.expiredRestoreStarted.wait(timeout: .now()) == .success {
                verifying = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(verifying)
        XCTAssertFalse(model.entries.contains { $0.local?.id == cachedBook.id })
        await model.open(ShelfEntry(id: cachedBook.id, local: cachedBook, remote: nil))
        XCTAssertNil(model.reader)
        DesktopFlowProtocol.finishExpiredRestore.signal()
        await startup.value

        let signedIn = await cloud.activeAccount()
        XCTAssertNil(signedIn)
        XCTAssertNil(model.account)
        XCTAssertNil(model.reader)
        XCTAssertNil(model.conversation)
        XCTAssertEqual(model.entries.compactMap(\.local?.id), [deviceBook.id])
        let deviceEntry = try XCTUnwrap(model.entries.first)
        await model.open(deviceEntry)
        XCTAssertEqual(model.reader?.book.id, deviceBook.id)
    }

    func testContinueReadingUsesCrossDeviceActivityAndIgnoresAnUntouchedLocalOpening() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://recency-fixture.invalid")!, configuration: configuration)
        let libraryURL = directory.appendingPathComponent("library")
        let model = DesktopLibrary(root: libraryURL, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")

        let file = directory.appendingPathComponent("paper.txt")
        try Data("A passage that was opened on this Mac.".utf8).write(to: file)
        await model.importFile(file)
        let untouched = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertNil(untouched.state.lastActivityAt)
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.remote?.id, "fixture-novel")

        let local = try XCTUnwrap(model.entries.first { $0.remote == nil })
        await model.open(local)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        reader.setReadingVisible(true)
        reader.recordReadingInteraction()
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.id, local.id)

        let second = directory.appendingPathComponent("unread.txt")
        try Data("An unread book opened after the real reading session.".utf8).write(to: second)
        await model.importFile(second)
        let unread = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertNil(unread.state.lastActivityAt)
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.id, local.id)
    }

    func testOverlappingShelfRefreshesShareTheAccountRequest() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        let lock = NSLock()
        var requests = 0
        let requested = expectation(description: "Cloud shelf refresh started")
        let release = DispatchSemaphore(value: 0)
        DesktopFlowProtocol.onShelfRequest = {
            let count = lock.withLock { requests += 1; return requests }
            guard count == 2 else { return nil }
            requested.fulfill()
            return release
        }
        defer { DesktopFlowProtocol.onShelfRequest = nil }
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")

        let first = Task { await model.refresh() }
        await fulfillment(of: [requested], timeout: 3)
        let joined = expectation(description: "Second refresh entered the model")
        let second = Task {
            joined.fulfill()
            await model.refresh()
        }
        await fulfillment(of: [joined], timeout: 3)
        release.signal()
        await first.value
        await second.value

        XCTAssertEqual(lock.withLock { requests }, 2)
        XCTAssertEqual(model.shelf?.books.first?.id, "fixture-novel")
    }

    func testSourceLocationMarksTheDisplayedGraphemeWithoutChangingTheOriginalText() throws {
        let original = "甲🚆e\u{0301}乙"
        let point = try XCTUnwrap(DesktopSourceLine.fragments(original: original, displayed: original, scalarOffset: 3))
        XCTAssertEqual(point.focus, "e\u{0301}")
        XCTAssertEqual(point.prefix + point.focus + point.suffix, original)
        XCTAssertEqual(DesktopSourceLine.fragments(original: original, displayed: original, scalarOffset: 5)?.focus, "乙")
        XCTAssertNil(DesktopSourceLine.fragments(original: original, displayed: original, scalarOffset: 6))
        XCTAssertNil(DesktopSourceLine.fragments(original: original, displayed: original, scalarOffset: 0))
        XCTAssertNil(DesktopSourceLine.fragments(original: original, displayed: "Translated passage", scalarOffset: 3))
        XCTAssertNil(DesktopSourceLine.fragments(original: original, displayed: "甲🚆é乙", scalarOffset: 3))
        let markdown = "甲🚆**灯火**"
        XCTAssertEqual(DesktopSourceLine.fragments(original: markdown, displayed: "甲🚆灯火", scalarOffset: 4, markdown: true)?.focus, "灯")
        XCTAssertNil(DesktopSourceLine.fragments(original: markdown, displayed: "甲🚆灯火", scalarOffset: 3, markdown: true))
        XCTAssertNil(DesktopSourceLine.fragments(original: markdown, displayed: "甲🚆灯塔", scalarOffset: 4, markdown: true))
    }

    func testMacTextLayoutReportsTheMarkedLineBelowTheParagraphStart() async throws {
        guard #available(macOS 15, *) else { throw XCTSkip("Native text layout preferences require macOS 15 or later") }
        let prefix = String(repeating: "They followed the train along the north bank. ", count: 22)
        let source = prefix + "SAVED ORIGINAL LINE. It was still raining."
        let fragments = try XCTUnwrap(DesktopSourceLine.fragments(original: source, displayed: source,
                                                                  scalarOffset: prefix.unicodeScalars.count))
        let request = DesktopSourceLine.Request(navigationID: UUID(), anchor: ReadingAnchor(chapterID: "one", passageID: "p",
                                                                                           characterOffset: prefix.unicodeScalars.count))
        let loaded = expectation(description: "Native layout supplies the marked line")
        loaded.assertForOverFulfill = false
        let content = DesktopSourceLine.markLine(DesktopSourceLine.markedText(fragments)
            .font(.system(size: 20)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled), request: request)
            .frame(width: 390)
            .coordinateSpace(name: DesktopSourceLine.contentSpace)
            .onPreferenceChange(DesktopSourceLine.LinePosition.self) { position in
                guard let position, position.request == request else { return }
                XCTAssertGreaterThan(position.y, 200)
                loaded.fulfill()
            }
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 500), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.display()
        window.orderBack(nil)
        defer { window.close() }
        await fulfillment(of: [loaded], timeout: 3)
    }

    func testMacReaderOpensAtTheSavedLineInsideOneLongPassage() async throws {
        try await verifyMacOriginalLine(markdown: false)
    }

    func testMacFindOpensTheOriginalLineInFormattedSourceFromTranslation() async throws {
        try await verifyMacOriginalLine(markdown: true)
    }

    private func verifyMacOriginalLine(markdown: Bool) async throws {
        guard #available(macOS 15, *) else { throw XCTSkip("Source line restore requires macOS 15 or later") }
        let root = try testDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent(markdown ? "source-position.md" : "source-position.txt")
        let prefix = String(repeating: "They followed the lanterns 🚆 along the north bank toward the bridge. ", count: 38)
        let suffix = String(repeating: "Downstream the water was still and the cottages were quiet. ", count: 38)
        let quote = "SAVED ORIGINAL LINE."
        let printed = markdown ? "**" + quote + "** " : quote + " "
        try Data((prefix + printed + suffix).utf8).write(to: source)
        let store = try OfflineLibrary(root: root.appendingPathComponent("offline"), scope: .device)
        let book = try await store.importFile(source)
        let session = ReaderSession(book: book, state: try await store.state(book.id), original: source,
                                    directory: try await store.bookDirectory(book.id), library: store)
        let found = try await BookSearch.matches(in: book.chapters, query: quote, markdown: book.rendersMarkdown)
        let hit = try XCTUnwrap(found.first)
        let chapter = session.book.chapters[hit.chapterIndex]
        let passage = try XCTUnwrap(chapter.passages.first { $0.id == hit.anchor.passageID })
        let point = hit.anchor
        XCTAssertEqual(point.characterOffset, prefix.unicodeScalars.count + (markdown ? 2 : 0))
        session.go(to: hit.chapterIndex, anchor: point)
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!)
        let library = DesktopLibrary(root: root.appendingPathComponent("desktop"), cloud: cloud)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-source-line-" + UUID().uuidString))
        let conversation = DesktopConversation(session: session, cloud: cloud, settings: AgentSettings(defaults: defaults), ownerID: nil)
        let reader = DesktopReader(library: library, session: session, conversation: conversation)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 850, height: 640), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: reader)
        window.contentView = host
        window.display()
        window.orderBack(nil)
        defer { window.close() }

        var viewport: CGFloat = 0
        for _ in 0..<60 where viewport < 500 {
            try await Task.sleep(for: .milliseconds(35))
            viewport = Self.scrollView(in: host)?.documentVisibleRect.minY ?? 0
        }
        XCTAssertGreaterThan(viewport, 500, "Opening must advance the viewport inside the saved passage.")
        XCTAssertEqual(session.currentAnchor, point, "The restore must retain the original text coordinate.")

        let sourceQuote = DesktopSource(bookID: book.id, passageID: passage.id, layer: "original", quote: "SAVED ORIGINAL LINE.",
                                        chapterID: session.chapter.id, contentVersion: book.sourceVersion)
        let citation = try XCTUnwrap(sourceQuote.destination(in: book))
        XCTAssertEqual(citation, point)
        let originalDestination = markdown ? hit.anchor : citation
        var translated = session.state.preferences
        translated.viewMode = .translation
        translated.translationVariant = .literal
        session.updateTranslations([
            passage.id: ReadingTranslation(original: passage.text, literal: "The saved line in translation.",
                                            targetLanguage: session.translationSettings.targetLanguage)
        ])
        session.changePreferences(translated)
        session.go(to: hit.chapterIndex, anchor: ReadingAnchor(chapterID: point.chapterID, passageID: point.passageID))
        for _ in 0..<60 where viewport >= 100 {
            try await Task.sleep(for: .milliseconds(35))
            viewport = Self.scrollView(in: host)?.documentVisibleRect.minY ?? 0
        }
        XCTAssertLessThan(viewport, 100, "The short translated passage uses its own layout.")
        conversation.openSourceInReader(originalDestination)
        XCTAssertEqual(conversation.revealedOriginal, originalDestination)
        for _ in 0..<60 where viewport < 500 {
            try await Task.sleep(for: .milliseconds(35))
            viewport = Self.scrollView(in: host)?.documentVisibleRect.minY ?? 0
        }
        XCTAssertGreaterThan(viewport, 500, "The original line must scroll into view in Translation mode.")
        XCTAssertEqual(session.state.preferences, translated)
        conversation.showTranslationAtSource()
        for _ in 0..<60 where viewport >= 100 {
            try await Task.sleep(for: .milliseconds(35))
            viewport = Self.scrollView(in: host)?.documentVisibleRect.minY ?? 0
        }
        XCTAssertLessThan(viewport, 100, "Show Translation restores the translated passage.")
        XCTAssertEqual(session.state.preferences, translated)
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { Self.scrollView(in: $0) }.first
    }

    private func testDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}

private final class DesktopFlowProtocol: URLProtocol {
    static let owner = "60000000-0000-4000-8000-000000001001"
    static var onShelfRequest: (() -> DispatchSemaphore?)?
    static var onNoteUpload: ((CloudJSON) -> Void)?
    static let expiredRestoreStarted = DispatchSemaphore(value: 0)
    static let finishExpiredRestore = DispatchSemaphore(value: 0)
    override class func canInit(with request: URLRequest) -> Bool {
        ["reader-fixture.invalid", "recency-fixture.invalid", "note-fixture.invalid", "account-notes-fixture.invalid"].contains(request.url?.host ?? "")
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let client else { return }
        var status = 200
        var headers = ["Content-Type": "application/json"]
        let user = #"{"id":"\#(Self.owner)","email":"reader@example.invalid"}"#
        let activity = url.host == "recency-fixture.invalid" ? #","lastReadAt":"2026-10-10T10:00:00Z""# : ""
        let book = #"{"bookId":"fixture-novel","title":"A Novel","author":"R. Reader","contentVersion":"v1","source":{"format":"txt"},"visibility":"public"\#(activity)}"#
        let body: String
        switch url.path {
        case "/api/auth/password":
            XCTAssertEqual(request.httpMethod, "POST")
            headers["Set-Cookie"] = "marginalia_session=isolated-fixture; Path=/; Secure; HttpOnly"
            body = #"{"user":\#(user)}"#
        case "/api/library":
            if let release = Self.onShelfRequest?() { _ = release.wait(timeout: .now() + 5) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "marginalia_session=isolated-fixture")
            body = #"{"user":\#(user),"books":[\#(book)],"kind":"leafhour-account-shelf-v1","archivedBooks":[],"shelf":{"order":["fixture-novel"],"archived":{},"pinned":[],"pinsInitialized":true,"revision":1}}"#
        case "/api/library/books/fixture-novel/native-copy":
            status = 404
            body = #"{"error":"No prepared copy"}"#
        case "/api/library/books/fixture-novel/reading-manifest":
            body = #"{"bookId":"fixture-novel","title":"A Novel","author":"R. Reader","contentVersion":"v1","chapters":[{"id":"chapter-1","title":"The River"}],"source":{"format":"txt"}}"#
        case "/api/library/books/fixture-novel/chapters/chapter-1":
            body = #"{"bookId":"fixture-novel","chapterId":"chapter-1","contentVersion":"v1","sections":[{"chapterId":"chapter-1","paragraphs":[{"id":"passage-1","original":"A brisk passage on the river."},{"id":"passage-2","original":"The river carried them onward."}]}]}"#
        case "/api/library/books/fixture-novel/records" where url.host == "account-notes-fixture.invalid":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            body = """
            {"bookId":"fixture-novel","contentVersion":"v1","comments":[
              {"id":"web-note","origin":"user","clientPlatform":"web","passageId":"passage-2","contentVersion":"v1","text":"A note from the Web.","quote":"The river carried them onward.","quoteOrigin":"original"},
              {"id":"ios-note","origin":"user","clientPlatform":"ios","passageId":"passage-1","contentVersion":"v1","text":"A note from the iPhone."},
              {"id":"old-note","origin":"user","passageId":"passage-2","contentVersion":"v0","text":"An older edition."},
              {"id":"ai-record","origin":"ai","passageId":"passage-2","contentVersion":"v1","text":"An AI result."},
              {"id":"removed-note","origin":"user","passageId":"passage-2","contentVersion":"v1","deletedAt":"2026-12-02T10:00:00Z","text":"A deleted note."}
            ]}
            """
        case "/api/library/books/fixture-novel/records":
            body = #"{"bookId":"fixture-novel","contentVersion":"v1","notes":[],"comments":[],"records":{"notes":[],"comments":[]},"revision":0}"#
        case "/api/library/books/fixture-novel/comments" where url.host == "note-fixture.invalid":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            guard let payload = requestBody(), let row = try? CloudJSON.decode(payload) else {
                XCTFail("Expected a reading note body")
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            Self.onNoteUpload?(row)
            body = String(decoding: payload, as: UTF8.self)
        case "/api/auth/session":
            if request.value(forHTTPHeaderField: "Cookie") == "marginalia_session=expired-fixture" {
                Self.expiredRestoreStarted.signal()
                _ = Self.finishExpiredRestore.wait(timeout: .now() + 5)
                status = 401
                body = #"{"error":"Expired session"}"#
            } else {
                body = #"{"user":\#(user),"billing":{"enabled":false}}"#
            }
        case "/api/account/privacy":
            body = #"{"revision":"2026-11-10","stateVersion":1,"grants":{"readingAI":true,"speech":false,"transcription":false}}"#
        case "/api/library/books/fixture-novel/chat":
            if request.httpMethod == "POST" {
                if let payload = requestBody(),
                   let decoded = try? CloudJSON.decode(payload), let id = decoded["id"].string {
                    XCTAssertEqual(decoded["passageId"].string, "passage-2")
                    XCTAssertEqual(decoded["text"].string, "What moved the travelers?")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/x-ndjson")
                    headers["Content-Type"] = "application/x-ndjson"
                    body = [
                        #"{"type":"progress","id":"\#(id)","sequence":1,"text":"The current"}"#,
                        #"{"type":"result","turn":{"id":"\#(id)","status":"completed","contentVersion":"v1","answer":{"summary":"The current carried them onward.","sourceRefs":[{"bookId":"fixture-novel","bookTitle":"A Novel","chapterId":"chapter-1","chapterTitle":"The River","contentVersion":"v1","passageId":"passage-2","layer":"original","quote":"The river carried them onward."},{"bookId":"fixture-novel","chapterId":"chapter-1","contentVersion":"v0","passageId":"passage-2","layer":"original","quote":"The river carried them onward."}],"followUps":[{"text":"How does the author describe the river?"}]}}}"#
                    ].joined(separator: "\n") + "\n"
                } else {
                    status = 400
                    body = #"{"error":"Expected a reading question body"}"#
                }
            } else {
                body = #"{"scope":{"mode":"book","revision":0},"turns":[],"available":true}"#
            }
        case "/api/auth/logout":
            body = #"{"ok":true}"#
        default:
            status = 404
            body = "{}"
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
    private func requestBody() -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { return output }
            output.append(contentsOf: buffer.prefix(count))
        }
    }
    override func stopLoading() {}
}

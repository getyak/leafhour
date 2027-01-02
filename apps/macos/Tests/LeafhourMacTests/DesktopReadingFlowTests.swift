import AppKit
import CryptoKit
import Foundation
import SwiftUI
import LeafhourCore
import XCTest
@testable import LeafhourMac

@MainActor
final class DesktopReadingFlowTests: XCTestCase {
    func testShelfActionsUseAccountRevisionsAndReadBackConfirmedChanges() async throws {
        let directory = try testDirectory()
        let server = ShelfMutationFixture()
        DesktopFlowProtocol.shelfMutation = server
        defer {
            DesktopFlowProtocol.shelfMutation = nil
            try? FileManager.default.removeItem(at: directory)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://shelf-mutation-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let entry = try XCTUnwrap(model.entries.first)
        XCTAssertEqual(model.shelf?.revision, 1)
        await model.refreshIfNeeded()
        XCTAssertEqual(server.readCount, 1, "An immediate re-entry reuses the confirmed shelf.")

        server.advanceRevision()
        await model.changeAccountShelf(.pin(bookID: entry.id, pinned: true))
        XCTAssertEqual(model.shelf?.revision, 2)
        XCTAssertFalse(model.shelf?.pinnedBookIDs.contains(entry.id) ?? false)
        let conflict = try XCTUnwrap(model.shelfActions.first)
        XCTAssertTrue(conflict.conflict)

        await model.retryShelfAction(conflict)
        XCTAssertTrue(model.shelf?.pinnedBookIDs.contains(entry.id) ?? false)
        XCTAssertEqual(model.shelf?.revision, 3)
        XCTAssertTrue(model.shelfActions.isEmpty)

        await model.setShelfVisibility(entry, removed: true)
        XCTAssertEqual(model.removedEntries.map(\.id), [entry.id])
        XCTAssertTrue(model.entries.isEmpty)
        await model.setShelfVisibility(try XCTUnwrap(model.removedEntries.first), removed: false)
        XCTAssertEqual(model.entries.map(\.id), [entry.id])
        XCTAssertEqual(model.shelf?.revision, 5)
        XCTAssertTrue(model.shelf?.pinnedBookIDs.contains(entry.id) ?? false)
        XCTAssertTrue(model.removedEntries.isEmpty)
    }

    func testRemoveLocalBookKeepsOriginalAndSurvivesRestart() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        let original = directory.appendingPathComponent("lanterns.txt")
        let text = Data("The lanterns lit the northern road.".utf8)
        try text.write(to: original)
        try await importAndOpen(original, in: model)
        try await model.closeReader()
        let entry = try XCTUnwrap(model.entries.first)
        await model.setShelfVisibility(entry, removed: true)
        XCTAssertTrue(model.entries.isEmpty)

        let reopened = DesktopLibrary(root: directory, cloud: cloud)
        await reopened.start()
        let removed = try XCTUnwrap(reopened.removedEntries.first)
        let book = try XCTUnwrap(removed.local)
        let retained = await reopened.localBookFile(book, cover: false)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(retained)), text)
        await reopened.setShelfVisibility(removed, removed: false)
        XCTAssertEqual(reopened.entries.first?.id, entry.id)
    }

    func testSignInFromAnOpenBookSavesTheDeviceConversationAndReadingPosition() async throws {
        let directory = try testDirectory()
        let domain = "leafhour-open-book-sign-in-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud, defaults: defaults)
        await model.start()

        let original = directory.appendingPathComponent("device-book.md")
        try Data("# River\n\nThe ferry crossed the river.\n\n# Hill\n\nThey followed the lanterns up the hill.".utf8).write(to: original)
        try await importAndOpen(original, in: model)
        let reader = try XCTUnwrap(model.reader)
        let conversation = try XCTUnwrap(model.conversation)
        XCTAssertEqual(conversation.engineBlocker, .signIn)
        let chapter = try XCTUnwrap(reader.book.chapters.last)
        let passage = try XCTUnwrap(chapter.passages.first)
        let anchor = ReadingAnchor(chapterID: chapter.id, passageID: passage.id)
        reader.go(to: reader.book.chapters.count - 1, anchor: anchor)
        let draft = "Why did they follow the lanterns?"
        conversation.draft = draft

        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        XCTAssertEqual(model.account?.id, DesktopFlowProtocol.owner)
        XCTAssertNil(model.reader)
        XCTAssertNil(model.conversation)
        XCTAssertNil(model.shelfConversation?.engineBlocker)
        XCTAssertFalse(model.entries.contains { $0.id == reader.book.id })

        try await model.signOut()
        await model.open(try XCTUnwrap(model.entries.first { $0.id == reader.book.id }))
        XCTAssertEqual(model.reader?.currentAnchor?.passageID, passage.id)
        XCTAssertEqual(model.conversation?.draft, draft)
    }

    func testReadingModeTranslatesVisiblePassagesThenFiveViewportsAndChapterTitle() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        DesktopFlowProtocol.resetTranslationRequests()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://translation-mode-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first))
        let reader = try XCTUnwrap(model.reader)
        var preferences = reader.state.preferences
        preferences.viewMode = .parallel
        reader.changePreferences(preferences)
        reader.changeTranslationSettings(.init(sourceLanguage: .en, targetLanguage: .zh))

        let frames = Dictionary(uniqueKeysWithValues: reader.chapter.passages.enumerated().map { index, passage in
            let y = index < 2 ? CGFloat(index * 60) : CGFloat(130 + (index - 2) * 120)
            return (passage.id, CGRect(x: 0, y: y, width: 450, height: 48))
        })
        let viewport = DesktopTranslationViewport(height: 120, width: 450, frames: frames)
        let translation = DesktopReadingTranslation()
        defer { translation.cancel() }
        translation.request(viewport, session: reader, library: model)
        XCTAssertTrue(DesktopFlowProtocol.translationRequests.isEmpty, "A saved reading appearance cannot start generation.")

        translation.activate()
        translation.request(viewport, session: reader, library: model)
        XCTAssertEqual(translation.pending, ["passage-1", "passage-2"])
        for _ in 0..<90 where reader.translations["passage-7"]?.literal == nil {
            try await Task.sleep(for: .milliseconds(30))
        }
        let requests = DesktopFlowProtocol.translationRequests
        XCTAssertEqual(Set(requests.prefix(2)), ["passage-1", "passage-2"])
        XCTAssertEqual(requests.dropFirst(2).first, "chapter-title:chapter-1")
        XCTAssertEqual(Set(requests.dropFirst(3)), Set((3...7).map { "passage-\($0)" }))
        XCTAssertEqual(reader.translations["passage-1"]?.literal, "译文 passage-1")
        XCTAssertEqual(translation.title(reader.chapter, in: reader, library: model), "The River\n译文 chapter-title:chapter-1")
        XCTAssertTrue(translation.pending.isEmpty)
    }

    func testDeviceTimeUsesAccountSummaryAndRetriesTheLocalOutbox() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = DeviceTimeFixture()
        DesktopFlowProtocol.deviceTime = fixture
        defer { DesktopFlowProtocol.deviceTime = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://device-time-fixture.invalid")!, configuration: configuration)
        let account = try await cloud.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let listing = try await cloud.accountShelf(ownerID: account.id)
        let remote = try XCTUnwrap(listing.books.first)
        let owner = try XCTUnwrap(UUID(uuidString: account.id))
        let storage = try OfflineLibrary(root: directory, scope: .account(owner))
        let book = try await storage.importCloud(try await cloud.openingReadingCopy(remote, ownerID: account.id))
        XCTAssertEqual(book.usesChapterCache, true, "Use the same chapter-first package as the Mac reader.")
        let chapter = try XCTUnwrap(book.chapters.first)
        let passage = try XCTUnwrap(chapter.passages.first)
        let anchor = ReadingAnchor(chapterID: chapter.id, passageID: passage.id)
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-04T02:00:00Z"))
        var clock = ReadingActivityClock()
        try clock.start(bookID: "fixture-novel", contentVersion: "v1", anchor: anchor,
                        source: .estimate, timeZone: "Asia/Singapore", at: start, id: "fixture-time")
        for seconds in stride(from: 5, through: 55, by: 5) {
            clock.tick(at: start.addingTimeInterval(Double(seconds)))
        }
        let session = try XCTUnwrap(clock.finish(at: start.addingTimeInterval(60)))
        try await storage.retainReadingTime(session, bookID: book.id)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        XCTAssertEqual(model.account?.id, account.id)
        let startupUploads = fixture.uploads.count

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Singapore"))
        let unsent = try await model.deviceReadingTime(retryUploads: true)
        XCTAssertEqual(unsent.pending, 1)
        XCTAssertEqual(unsent.day(on: start, calendar: calendar).seconds, 60)
        XCTAssertEqual(Array(fixture.uploads.dropFirst(startupUploads)), ["fixture-time"])

        fixture.acceptUploads()
        let confirmed = try await model.deviceReadingTime(retryUploads: true)
        XCTAssertEqual(confirmed.pending, 0)
        XCTAssertEqual(confirmed.day(on: start, calendar: calendar).seconds, 60)
        _ = try await model.deviceReadingTime(retryUploads: true)
        XCTAssertEqual(Array(fixture.uploads.dropFirst(startupUploads)), ["fixture-time", "fixture-time"])
        let month = try await model.accountReadingTime(month: "2026-12", calendar: calendar, ownerID: DesktopFlowProtocol.owner)
        XCTAssertEqual(DesktopReadingSource.macos.day(in: month, on: start, calendar: calendar)?.seconds, 60)
        XCTAssertEqual(DesktopReadingSource.web.day(in: month, on: start, calendar: calendar)?.seconds, 20)
        XCTAssertEqual(DesktopReadingSource.ios.day(in: month, on: start, calendar: calendar)?.seconds, 30)
        XCTAssertEqual(DesktopReadingSource.all.day(in: month, on: start, calendar: calendar)?.seconds, 110)
        XCTAssertNil(DesktopReadingSource.macos.day(in: month["platforms"]["ios"], on: start, calendar: calendar))

        try await model.signOut()
        let signedOut = try await model.deviceReadingTime(retryUploads: true)
        XCTAssertEqual(signedOut.day(on: start, calendar: calendar).seconds, 0)
        do {
            _ = try await model.accountReadingTime(month: "2026-12", calendar: calendar, ownerID: DesktopFlowProtocol.owner)
            XCTFail("A signed-out Mac must not read its prior account’s time.")
        } catch is CancellationError {}
    }

    func testShelfConversationUsesAccountHistoryWithoutAnOpenBook() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://shelf-chat-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        XCTAssertNil(model.shelfConversation)
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let conversation = try XCTUnwrap(model.shelfConversation)
        XCTAssertNil(conversation.session)
        XCTAssertNil(model.reader)
        await conversation.updateScope()
        XCTAssertEqual(conversation.turns.map(\.id), ["web-question"])
        XCTAssertEqual(conversation.turns.first?.answer, "Start with the river scene.")

        conversation.draft = "Where does the author describe the river?"
        conversation.send()
        for _ in 0..<100 where conversation.activeID != nil { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertNil(conversation.activeID)
        let answer = try XCTUnwrap(conversation.turns.last)
        XCTAssertEqual(answer.answer, "Read the first chapter of A Novel.", answer.error ?? "")
        XCTAssertNil(model.reader)
        XCTAssertNil(model.conversation)
        let source = try XCTUnwrap(answer.sources.first)
        var stale = source
        stale.contentVersion = "v0"
        let openedStale = await model.openShelfSource(stale)
        XCTAssertFalse(openedStale)
        let opened = await model.openShelfSource(source)
        XCTAssertTrue(opened, model.error ?? "")
        XCTAssertEqual(model.reader?.currentAnchor, ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2"))
        XCTAssertFalse(try XCTUnwrap(model.conversation).isLibrary)
        try await model.closeReader()
        XCTAssertTrue(model.shelfConversation === conversation)

        conversation.draft = "An unsent shelf follow-up."
        try await model.signOut()
        XCTAssertNil(model.shelfConversation)
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        XCTAssertEqual(model.shelfConversation?.turns.last?.answer, answer.answer)
        XCTAssertEqual(model.shelfConversation?.draft, "An unsent shelf follow-up.")
    }

    func testUnsentConversationAndItsPassageRecoverWithoutClosingTheWindow() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("draft-fixture.md")
        try Data("# River\n\nThe ferry crossed the river.\n\n# Hill\n\nThey followed the lanterns up the hill.".utf8).write(to: original)
        let store = try OfflineLibrary(root: directory.appendingPathComponent("library"), scope: .device)
        let book = try await store.importFile(original)
        let bookDirectory = try await store.bookDirectory(book.id)
        let session = ReaderSession(book: book, state: try await store.state(book.id), original: original,
                                    directory: bookDirectory, library: store)
        let otherChapter = try XCTUnwrap(book.chapters.last)
        let passage = try XCTUnwrap(otherChapter.passages.last)
        let attachment = ReadingAnchor(chapterID: otherChapter.id, passageID: passage.id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "leafhour-test-" + UUID().uuidString))
        let settings = AgentSettings(defaults: defaults)
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://draft-fixture.invalid")!)

        let opened = DesktopConversation(session: session, cloud: cloud, settings: settings, ownerID: nil)
        let draft = "What does the lantern scene tell us? 🚆"
        opened.draft = draft
        opened.attachment = attachment
        let archive = bookDirectory.appendingPathComponent("macos-reading-conversation.json")
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: archive.path) {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path), "Typing should save without closing the pane.")
        let reopened = DesktopConversation(session: session, cloud: cloud, settings: settings, ownerID: nil)
        XCTAssertEqual(reopened.draft, draft)
        XCTAssertEqual(reopened.attachment, attachment)
        XCTAssertEqual(reopened.attachedText, passage.text)
        XCTAssertTrue(reopened.turns.isEmpty)

        reopened.draft = "A later draft without an explicit passage."
        reopened.attachment = nil
        reopened.flushComposer()
        let latest = DesktopConversation(session: session, cloud: cloud, settings: settings, ownerID: nil)
        XCTAssertEqual(latest.draft, reopened.draft)
        XCTAssertNil(latest.attachment)
        XCTAssertTrue(latest.turns.isEmpty)
    }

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

        let citationReader = try XCTUnwrap(conversation.session)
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

    func testReturningToShelfKeepsTheListeningSessionAndItsPlace() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("listening-fixture.txt")
        try Data(("A quiet sentence by the harbor. " + String(repeating: "The waves rolled past the lighthouse. ", count: 40)).utf8).write(to: url)
        let model = DesktopLibrary(root: directory.appendingPathComponent("library"),
                                   cloud: CloudLibraryClient(baseURL: URL(string: "https://listening-fixture.invalid")!))
        await model.start()
        try await importAndOpen(url, in: model)
        let reader = try XCTUnwrap(model.reader, model.error ?? "")
        let passage = try XCTUnwrap(reader.chapter.passages.first)
        let text = DesktopNarrationText(passage.text, usesMarkdown: false)
        let second = try XCTUnwrap(text.sentences.dropFirst().first)
        model.listening.play(reader, passageID: passage.id, sourceOffset: second.sourceOffset)
        defer { model.listening.stop() }
        let position = try XCTUnwrap(model.listening.anchor)
        XCTAssertEqual(position.characterOffset, "A quiet sentence by the harbor. ".unicodeScalars.count)
        XCTAssertEqual(model.listening.preview, "The waves rolled past the lighthouse.")

        await model.returnToShelf()

        XCTAssertNil(model.reader)
        XCTAssertEqual(model.listening.phase, .playing)
        XCTAssertEqual(model.listening.anchor?.passageID, position.passageID)
        await model.returnToListening()
        XCTAssertNotNil(model.listeningLocationRequest)
        XCTAssertTrue(model.reader === reader, "The shelf must reopen the same writer for the playing edition.")
        XCTAssertEqual(model.listening.phase, .playing)
    }

    func testImportAddsAnOfflineBookWithoutReplacingTheCurrentReader() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DesktopLibrary(root: directory.appendingPathComponent("library"),
                                   cloud: CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!))
        await model.start()
        let first = directory.appendingPathComponent("river.txt")
        try Data("The river passed below the bridge.".utf8).write(to: first)
        await model.importFile(first)
        await model.open(try XCTUnwrap(model.entries.first))
        let currentReader = try XCTUnwrap(model.reader)

        let second = directory.appendingPathComponent("hill.txt")
        try Data("A light shone on the hill.".utf8).write(to: second)
        await model.importFile(second)

        XCTAssertTrue(model.reader === currentReader)
        let imported = try XCTUnwrap(model.entries.first { $0.local?.originalFilename == "hill.txt" })
        XCTAssertTrue(imported.isOffline)
        await model.open(imported)
        XCTAssertEqual(model.reader?.book.chapters.first?.passages.first?.text, "A light shone on the hill.")
        try await model.closeReader()
    }

    func testBookRemainsReadableWhileCloudSyncFailsAndResumesAfterRestart() async throws {
        let directory = try testDirectory()
        let original = directory.appendingPathComponent("lanterns.txt")
        let bytes = Data("The lanterns lit the northern road.".utf8)
        try bytes.write(to: original)
        let fixture = BookUploadFixture(bytes: bytes)
        DesktopFlowProtocol.bookUpload = fixture
        defer {
            fixture.finishFirstUpload.signal()
            DesktopFlowProtocol.bookUpload = nil
            try? FileManager.default.removeItem(at: directory)
        }
        let account = CloudAccount(id: DesktopFlowProtocol.owner, email: "reader@example.invalid", displayName: nil)
        let credential = CloudCredential(account: account, token: "isolated-fixture")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let base = try XCTUnwrap(URL(string: "https://book-upload-fixture.invalid"))
        let cloud = CloudLibraryClient(baseURL: base, credential: credential, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        await model.importFile(original, syncToShelf: true)

        let local = try XCTUnwrap(model.entries.first { $0.local?.originalFilename == "lanterns.txt" })
        let book = try XCTUnwrap(local.local)
        XCTAssertTrue(local.isOffline)
        let started = await waitForBookUpload { fixture.operations.count == 1 }
        XCTAssertTrue(started, "The upload should be waiting for the server while the local book is already visible.")
        await model.open(local)
        let reader = try XCTUnwrap(model.reader)
        XCTAssertEqual(reader.book.chapters.first?.passages.first?.text, "The lanterns lit the northern road.")

        fixture.finishFirstUpload.signal()
        let failed = await waitForBookUpload {
            if case .failed = model.bookUploads.activities[book.id] { return true }
            return false
        }
        XCTAssertTrue(failed)
        XCTAssertTrue(model.reader === reader)
        XCTAssertNil(model.error)
        try await model.closeReader()

        let restartedCloud = CloudLibraryClient(baseURL: base, credential: credential, configuration: configuration)
        let restarted = DesktopLibrary(root: directory, cloud: restartedCloud)
        await restarted.start()
        let synced = await waitForBookUpload { restarted.entries.contains { $0.remote?.id == fixture.bookID } }
        XCTAssertTrue(synced)
        let operations = fixture.operations
        XCTAssertEqual(operations.count, 2)
        XCTAssertEqual(Set(operations).count, 1, "A restart must reuse the original operation.")
        let entries = restarted.entries.filter { $0.local?.id == book.id || $0.remote?.id == fixture.bookID }
        XCTAssertEqual(entries.count, 1, "The cloud receipt should join the same local book to the shelf.")
        let joined = try XCTUnwrap(entries.first)
        XCTAssertEqual(joined.local?.id, book.id)
        XCTAssertTrue(joined.isOffline)
        await restarted.open(joined)
        XCTAssertEqual(restarted.reader?.book.id, book.id)
        try await restarted.closeReader()
    }

    func testOfflineImportAndNarrationCursorCanCrossChapterBoundaries() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bookURL = directory.appendingPathComponent("fixture.md")
        try Data("# River\n\nFirst paragraph.\n\nSecond paragraph.\n\n# Hill\n\nLast paragraph.".utf8).write(to: bookURL)
        let model = DesktopLibrary(root: directory.appendingPathComponent("library"),
                                   cloud: CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!))
        await model.start()
        try await importAndOpen(bookURL, in: model)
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

        let notes = try await model.readingNotesPreview(for: reader)
        let displayed = try XCTUnwrap(notes?.notes)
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

    func testAccountNotesRemainAvailableOfflineAfterReopeningTheReader() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        defer { DesktopFlowProtocol.notesStatus = 200 }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://account-notes-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first))
        let first = try XCTUnwrap(model.reader)
        let live = try await model.readingNotesPreview(for: first)
        XCTAssertEqual(live?.isCached, false)
        XCTAssertEqual(Set(live?.notes.map(\.body) ?? []), Set(["A note from the Web.", "A note from the iPhone."]))
        try await model.closeReader()

        DesktopFlowProtocol.notesStatus = 503
        await model.open(try XCTUnwrap(model.entries.first))
        let reopened = try XCTUnwrap(model.reader)
        let prior = reopened.currentAnchor
        let cached = try await model.readingNotesPreview(for: reopened)
        XCTAssertEqual(cached?.isCached, true)
        XCTAssertEqual(cached?.notes, live?.notes)
        XCTAssertEqual(reopened.currentAnchor, prior)
        XCTAssertTrue(reopened.state.drafts.isEmpty)

        DesktopFlowProtocol.notesStatus = 403
        do {
            _ = try await model.readingNotesPreview(for: reopened)
            XCTFail("An account access refusal cannot show the old note preview.")
        } catch let error as CloudRequestError {
            XCTAssertEqual(error.status, 403)
        }
        try await model.closeReader()
    }

    func testCachedShelfOpensBeforeVerificationAndClosesWhenSessionIsRejected() async throws {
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
        XCTAssertNil(model.working)
        let filePanelScope = model.scopeID
        XCTAssertEqual(model.entries.compactMap(\.local?.id), [cachedBook.id])
        await model.open(ShelfEntry(id: cachedBook.id, local: cachedBook, remote: nil))
        XCTAssertEqual(model.reader?.book.id, cachedBook.id)
        let importURL = directory.appendingPathComponent("offline-import.txt")
        try Data("An import while the connection is stalled.".utf8).write(to: importURL)
        try await importAndOpen(importURL, in: model)
        let importedID = model.reader?.book.id
        XCTAssertNotNil(importedID)
        DesktopFlowProtocol.finishExpiredRestore.signal()
        await startup.value

        let savedBooks = try await privateLibrary.books()
        XCTAssertTrue(savedBooks.contains { $0.id == importedID })

        let signedIn = await cloud.activeAccount()
        XCTAssertNil(signedIn)
        XCTAssertNil(model.account)
        XCTAssertNil(model.reader)
        XCTAssertNil(model.conversation)
        XCTAssertEqual(model.entries.compactMap(\.local?.id), [deviceBook.id])
        await model.importFile(importURL, syncToShelf: true, expectedScope: filePanelScope)
        XCTAssertNotNil(model.error, "A file chosen in a rejected account must not land in the device library.")
        let deviceBooks = try await deviceLibrary.books()
        XCTAssertEqual(deviceBooks.map(\.id), [deviceBook.id])
        model.error = nil
        let deviceEntry = try XCTUnwrap(model.entries.first)
        await model.open(deviceEntry)
        XCTAssertEqual(model.reader?.book.id, deviceBook.id)
    }

    func testSavedCloudBookReopensOfflineAndRefreshesWhenTheServerReturns() async throws {
        let directory = try testDirectory()
        defer {
            DesktopFlowProtocol.savedSessionOffline = false
            try? FileManager.default.removeItem(at: directory)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://saved-session-fixture.invalid")!, configuration: configuration)
        let account = try await cloud.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let owner = try XCTUnwrap(UUID(uuidString: account.id))
        let store = try OfflineLibrary(root: directory, scope: .account(owner))
        let snapshot = try await cloud.accountShelf(ownerID: account.id)
        let remote = try XCTUnwrap(snapshot.books.first)
        let copy = try await cloud.downloadReadingCopy(remote, ownerID: account.id)
        let saved = try await store.importCloud(copy)
        try await store.cacheCloudView("shelf", data: snapshot.cacheData())

        DesktopFlowProtocol.savedSessionOffline = true
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        XCTAssertNil(model.working)
        XCTAssertNotNil(model.status)
        XCTAssertEqual(model.account?.id, account.id)
        let entry = try XCTUnwrap(model.entries.first)
        XCTAssertTrue(entry.isOffline)
        XCTAssertEqual(entry.remote?.id, remote.id)
        await model.open(entry)
        let reader = try XCTUnwrap(model.reader)
        XCTAssertEqual(reader.book.id, saved.id)
        XCTAssertEqual(reader.chapter.passages.first?.text, "A brisk passage on the river.")

        DesktopFlowProtocol.savedSessionOffline = false
        await model.refresh()
        XCTAssertNil(model.status)
        XCTAssertTrue(model.reader === reader)
        try await model.closeReader()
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
        try await importAndOpen(file, in: model)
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
        try await importAndOpen(second, in: model)
        let unread = try XCTUnwrap(model.reader, model.error ?? "")
        XCTAssertNil(unread.state.lastActivityAt)
        try await model.closeReader()
        XCTAssertEqual(model.recentEntry?.id, local.id)
    }

    func testContinueReadingKeepsTheWorkedInEditionAfterOpeningANewerCopy() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = DesktopFlowProtocol.owner
        let storage = try OfflineLibrary(root: directory, scope: .account(try XCTUnwrap(UUID(uuidString: owner))))
        let original = try JSONDecoder().decode(BookChapter.self, from: Data(#"{"id":"chapter-older","title":"Saved source","sourcePath":"older.txt","passages":[{"id":"passage-older","text":"Place saved on the older edition.","heading":false}]}"#.utf8))
        let identity = CloudBookIdentity(ownerID: owner, bookID: "fixture-novel", contentVersion: "v1", sourceFormat: "txt")
        let copy = CloudReadingCopy(identity: identity, title: "A Novel", author: "R. Reader",
            chapters: [original], content: Data(#"{"contentVersion":"v1","sections":[]}"#.utf8))
        let saved = try await storage.importCloud(copy)
        let savedAnchor = ReadingAnchor(chapterID: original.id, passageID: original.passages[0].id, characterOffset: 19)
        var state = try await storage.state(saved.id)
        state.anchor = savedAnchor
        state.lastActivityAt = Date(timeIntervalSinceNow: -60)
        try await storage.saveState(state, bookID: saved.id)
        try await storage.setLastOpenedBook(saved.id)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://edition-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let newEntry = try XCTUnwrap(model.entries.first(where: { $0.remote?.contentVersion == "v2" }))
        await model.open(newEntry)
        XCTAssertEqual(model.reader?.book.cloud?.contentVersion, "v1")
        XCTAssertEqual(model.reader?.currentAnchor, savedAnchor)
        try await model.closeReader()
        await model.openCurrentEdition(newEntry)
        XCTAssertEqual(model.reader?.book.cloud?.contentVersion, "v2", model.error ?? "")
        XCTAssertNil(model.reader?.state.lastActivityAt)
        try await model.closeReader()

        let continuation = try XCTUnwrap(model.recentEntry)
        XCTAssertEqual(continuation.local?.id, saved.id)
        XCTAssertEqual(continuation.remote?.contentVersion, "v2")
        XCTAssertTrue(model.resumesSavedEdition(continuation))
        await model.resume(continuation)
        XCTAssertEqual(model.reader?.book.cloud?.contentVersion, "v1")
        XCTAssertEqual(model.reader?.currentAnchor, savedAnchor)
        try await model.closeReader()

        await model.openCurrentEdition(continuation)
        XCTAssertEqual(model.reader?.book.cloud?.contentVersion, "v2")
        try await model.closeReader()
        let retained = try await storage.state(saved.id)
        XCTAssertEqual(retained.anchor, savedAnchor)

        var currentShelf = try XCTUnwrap(model.shelf)
        currentShelf.books[0].lastReadAt = Date(timeIntervalSinceNow: 1)
        model.shelf = currentShelf
        let currentContinuation = try XCTUnwrap(model.recentEntry)
        XCTAssertFalse(model.resumesSavedEdition(currentContinuation))
        XCTAssertEqual(currentContinuation.local?.cloud?.contentVersion, "v2")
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

    func testShelfRefreshUploadsAnOfflinePositionWithoutReopeningTheBook() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = try XCTUnwrap(UUID(uuidString: DesktopFlowProtocol.owner))
        let library = try OfflineLibrary(root: directory, scope: .account(owner))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reconnect-fixture.invalid")!, configuration: configuration)
        let account = try await cloud.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let listing = try await cloud.accountShelf(ownerID: account.id)
        let remote = try XCTUnwrap(listing.books.first)
        let copy = try await cloud.downloadReadingCopy(remote, ownerID: account.id)
        let book = try await library.importCloud(copy)
        let anchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2", characterOffset: 3)
        let observedAt = Date(timeIntervalSince1970: 1_790_000_000)
        var state = try await library.state(book.id)
        state.anchor = anchor
        state.lastActivityAt = observedAt
        try await library.saveState(state, bookID: book.id)
        // Seed a durable checkpoint without ever enqueuing it in a sync actor.
        let server = ReconnectingProgress()
        DesktopFlowProtocol.reconnectingProgress = server
        defer { DesktopFlowProtocol.reconnectingProgress = nil }
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        XCTAssertNil(model.reader)
        let pending = try await library.cloudMetadata(book.id)
        XCTAssertNil(pending.lastSyncedAnchor)
        XCTAssertEqual(server.attempts, 1)
        XCTAssertNotNil(model.status)

        server.reconnect()
        await model.refresh()
        let synced = try await library.cloudMetadata(book.id)
        XCTAssertEqual(synced.lastSyncedAnchor, anchor)
        XCTAssertEqual(synced.positionRevision, 1)
        XCTAssertEqual(server.position?["passageId"].string, anchor.passageID)
        XCTAssertEqual(server.position?["baseRevision"].number, 0)
        XCTAssertEqual(model.recentEntry?.remote?.activityAt, observedAt)
        XCTAssertNil(model.reader)
        XCTAssertNil(model.status)
        await model.refresh()
        XCTAssertEqual(server.attempts, 2, "A clean cached book needs no records request")
        let records = try CloudJSON.decode(await cloud.data(path: "/api/library/books/fixture-novel/records", ownerID: account.id))
        XCTAssertEqual(CloudBookSync.anchor(records["position"], book: book), anchor)
    }

    func testCloudResumeOffersThePriorMacPosition() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = try XCTUnwrap(UUID(uuidString: DesktopFlowProtocol.owner))
        let storage = try OfflineLibrary(root: directory, scope: .account(owner))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reconnect-fixture.invalid")!, configuration: configuration)
        let account = try await cloud.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let listing = try await cloud.accountShelf(ownerID: account.id)
        let remote = try XCTUnwrap(listing.books.first)
        let copy = try await cloud.downloadReadingCopy(remote, ownerID: account.id)
        let book = try await storage.importCloud(copy)
        let deviceAnchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-1")
        let newerAnchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2")
        let deviceActivity = Date(timeIntervalSince1970: 1_790_000_000)
        var state = try await storage.state(book.id)
        state.anchor = deviceAnchor
        state.lastActivityAt = deviceActivity
        try await storage.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata()
        metadata.lastSyncedAnchor = deviceAnchor
        metadata.lastSyncedActivityAt = deviceActivity
        try await storage.saveCloudMetadata(metadata, bookID: book.id)

        let server = ReconnectingProgress()
        server.save(.object(["chapterId": .string(newerAnchor.chapterID), "passageId": .string(newerAnchor.passageID),
                             "observedAt": .string("2026-11-01T00:00:00.000Z"), "contentVersion": .string("v1")]))
        server.reconnect()
        DesktopFlowProtocol.reconnectingProgress = server
        defer { DesktopFlowProtocol.reconnectingProgress = nil }
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        let entry = try XCTUnwrap(model.entries.first)
        await model.open(entry)
        let reader = try XCTUnwrap(model.reader)
        for _ in 0..<100 where reader.openingPositionUndo == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(reader.currentAnchor, newerAnchor)
        XCTAssertEqual(reader.openingPositionUndo, deviceAnchor)
        reader.undoOpeningPosition()
        XCTAssertEqual(reader.currentAnchor, deviceAnchor)
        XCTAssertNil(reader.openingPositionUndo)
        try await model.closeReader()
        let saved = try await storage.state(book.id)
        XCTAssertEqual(saved.anchor, deviceAnchor)
    }

    func testConversationRefreshInterleavesMacAndCloudTurnsWithoutDroppingTheDraft() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://history-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let entry = try XCTUnwrap(model.entries.first)
        await model.open(entry)
        let conversation = try XCTUnwrap(model.conversation)
        let passage = "passage-1"
        conversation.turns = [
            DesktopTurn(id: "legacy-mac", engine: .codex, question: "Older archived question", passageID: passage, answer: "Still available."),
            DesktopTurn(id: "mac-between", engine: .codex, question: "Middle question", passageID: passage,
                        createdAt: ReadingRecency.date("2026-11-02T00:00:00Z"), answer: "A local answer."),
            DesktopTurn(id: "cloud-first", engine: .leafhour, question: "Stale cached copy", passageID: passage),
            DesktopTurn(id: "mac-latest", engine: .codex, question: "Most recent local question", passageID: passage,
                        createdAt: ReadingRecency.date("2026-11-04T00:00:00Z"), answer: "Latest local answer.")
        ]
        conversation.draft = "An unsent follow-up."
        await conversation.updateScope()
        XCTAssertEqual(conversation.turns.map(\.id), ["legacy-mac", "cloud-first", "mac-between", "cloud-later", "mac-latest"])
        XCTAssertEqual(conversation.turns[1].answer, "Read about the river.")
        XCTAssertEqual(conversation.draft, "An unsent follow-up.")
        let reopened = DesktopConversation(session: try XCTUnwrap(conversation.session), cloud: cloud, settings: conversation.settings, ownerID: model.account?.id, archive: conversation.archiveURL)
        XCTAssertEqual(reopened.turns.map(\.id), conversation.turns.map(\.id))
        XCTAssertEqual(reopened.draft, conversation.draft)
    }

    func testAnInterruptedCloudReplyKeepsTheStreamedTextWithoutConfirmingAnAnswer() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://partial-reply-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first))
        let conversation = try XCTUnwrap(model.conversation)
        conversation.attachment = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2")
        conversation.draft = "What moved the travelers?"
        conversation.send()
        for _ in 0..<100 where conversation.activeID != nil { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertNil(conversation.activeID)
        let stopped = try XCTUnwrap(conversation.turns.first)
        XCTAssertEqual(stopped.error, "The fixture cut the connection.")
        XCTAssertEqual(stopped.answer, "")
        XCTAssertEqual(stopped.replyText, "The current")
        XCTAssertTrue(stopped.sources.isEmpty)
        XCTAssertTrue(stopped.followUps.isEmpty)
        XCTAssertNotNil(stopped.request)

        let archive = conversation.archiveURL
        let saved = try String(contentsOf: archive, encoding: .utf8)
        XCTAssertTrue(saved.contains("The current"), "The streamed text must survive closing the reading window.")
        let reopened = DesktopConversation(session: try XCTUnwrap(conversation.session), cloud: cloud, settings: conversation.settings, ownerID: model.account?.id, archive: conversation.archiveURL)
        XCTAssertEqual(reopened.turns.first?.answer, "")
        XCTAssertEqual(reopened.turns.first?.replyText, "The current")
        XCTAssertNotNil(reopened.turns.first?.error)
        XCTAssertEqual(reopened.turns.first?.request, stopped.request)
    }

    func testConversationRecoversOnlyTheMatchingSubmittedQuestionAndKeepsTheNextDraft() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://receipt-fixture.invalid")!, configuration: configuration)
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        try await model.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        await model.open(try XCTUnwrap(model.entries.first))
        let conversation = try XCTUnwrap(model.conversation)
        func pending(_ id: String, text: String, scope: Double = 2) throws -> DesktopTurn {
            let request = try CloudJSON.encode([
                "id": .string(id), "text": .string(text), "passageId": .string("passage-1"),
                "contentVersion": .string("v1"), "scopeRevision": .number(scope)
            ])
            return DesktopTurn(id: id, engine: .leafhour, question: text, passageID: "passage-1",
                               error: "The connection dropped.", request: request)
        }
        var matching = try pending("matching", text: "Will this arrive?")
        matching.answer = "Preview stored by an earlier Mac build."
        matching.error = nil
        let changedText = try pending("different-text", text: "My original question")
        let changedScope = try pending("different-scope", text: "Will this arrive?", scope: 3)
        let cancelled = try pending("cancelled", text: "Can I stop this?")
        conversation.turns = [matching, changedText, changedScope, cancelled]
        conversation.draft = "An unsent follow-up."
        conversation.persist()

        let reopened = DesktopConversation(session: try XCTUnwrap(conversation.session), cloud: cloud, settings: conversation.settings, ownerID: model.account?.id, archive: conversation.archiveURL)
        XCTAssertEqual(reopened.turns.first?.answer, "")
        XCTAssertEqual(reopened.turns.first?.replyText, matching.answer)
        XCTAssertNotNil(reopened.turns.first?.error)
        await reopened.updateScope()

        let byID = Dictionary(uniqueKeysWithValues: reopened.turns.map { ($0.id, $0) })
        XCTAssertEqual(byID.count, 4)
        XCTAssertEqual(byID[matching.id]?.answer, "The saved answer arrived.")
        XCTAssertNil(byID[matching.id]?.partialReply)
        XCTAssertNil(byID[matching.id]?.request)
        XCTAssertNil(byID[matching.id]?.error)
        XCTAssertEqual(byID[changedText.id]?.request, changedText.request)
        XCTAssertEqual(byID[changedText.id]?.question, changedText.question)
        XCTAssertEqual(byID[changedScope.id]?.request, changedScope.request)
        XCTAssertTrue(byID[cancelled.id]?.terminalCloudFailure == true)
        XCTAssertNil(byID[cancelled.id]?.request)
        XCTAssertEqual(reopened.draft, "An unsent follow-up.")
    }

    func testListeningShowsTheMatchingTranslationBelowTheSpokenSource() async throws {
        let root = try testDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("comparison-fixture.txt")
        let source = "The ferry is waiting by the harbor. The passengers cross the footbridge one by one."
        let translation = "渡船停在港边。乘客们依次走过人行桥。"
        try Data(source.utf8).write(to: url)
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reader-fixture.invalid")!)
        let library = DesktopLibrary(root: root.appendingPathComponent("library"), cloud: cloud)
        await library.start()
        try await importAndOpen(url, in: library)
        let reader = try XCTUnwrap(library.reader)
        let conversation = try XCTUnwrap(library.conversation)
        let passage = try XCTUnwrap(reader.chapter.passages.first)
        XCTAssertEqual(reader.state.preferences.viewMode, .source)
        reader.updateTranslations([passage.id: ReadingTranslation(original: passage.text, literal: translation,
            interpretive: translation, targetLanguage: reader.translationSettings.targetLanguage)])
        library.listening.play(reader, passageID: passage.id, sourceOffset: 4)
        defer { library.listening.stop() }

        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 850, height: 640), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: DesktopReader(library: library, session: reader, conversation: conversation,
                                                        requestSignIn: {}))
        window.contentView = host
        window.display()
        window.orderBack(nil)
        defer { window.close() }

        func prose(in view: NSView) -> [DesktopProseTextView] {
            if let text = view as? DesktopProseTextView { return [text] }
            return view.subviews.flatMap(prose(in:))
        }
        var blocks = [DesktopProseTextView]()
        for _ in 0..<30 where blocks.count < 2 {
            try await Task.sleep(for: .milliseconds(40))
            blocks = prose(in: host)
        }
        let original = try XCTUnwrap(blocks.first { $0.string == source })
        let translated = try XCTUnwrap(blocks.first { $0.string == translation })
        let originalFrame = original.convert(original.bounds, to: host)
        let translatedFrame = translated.convert(translated.bounds, to: host)
        XCTAssertTrue(host.isFlipped ? originalFrame.midY < translatedFrame.midY : originalFrame.midY > translatedFrame.midY)
        XCTAssertNil(original.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil))
        XCTAssertEqual(original.playbackPoint, 4)
        XCTAssertNil(translated.playbackPoint)
        XCTAssertNil(original.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 4, effectiveRange: nil))
        XCTAssertNil(translated.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 4, effectiveRange: nil))
        XCTAssertEqual(library.listening.anchor?.characterOffset, 4)
        XCTAssertEqual(reader.state.preferences.viewMode, .source)
    }

    func testSelectedOriginalUsesTheSecondOccurrenceAndTheExactStartingOffset() throws {
        let source = "🚆 First **light**. And **light** again."
        let narration = DesktopNarrationText(source, usesMarkdown: true)
        let selected = (narration.text as NSString).range(of: "light", options: .backwards)
        let quote = try XCTUnwrap(narration.sourceSelection(selected, in: source))
        XCTAssertEqual(quote.text, "light")
        XCTAssertEqual(quote.quote, "light")
        XCTAssertEqual(quote.sourceOffset, (source as NSString).range(of: "light", options: .backwards).location)
        XCTAssertNil(narration.sourceSelection(NSRange(location: 1, length: 1), in: source))
    }

    func testRenderedOriginalPreservesGraphemesAndProjectsTheSavedSourceOffset() {
        let source = "甲🚆**灯火**"
        let narration = DesktopNarrationText(source, usesMarkdown: true)
        let document = DesktopProseDocument(narration: narration, font: NSFont.systemFont(ofSize: 20),
                                             lineSpacing: 6, color: .labelColor)
        XCTAssertEqual(document.text.string, "甲🚆灯火")
        XCTAssertEqual(narration.displayOffset((source as NSString).range(of: "灯").location),
                       (document.text.string as NSString).range(of: "灯").location)
        XCTAssertEqual(narration.sourceSelection(NSRange(location: 1, length: 2), in: source)?.quote, "🚆")
        XCTAssertNil(narration.sourceSelection(NSRange(location: 2, length: 1), in: source))
    }

    func testMacTextLayoutReportsTheMarkedLineBelowTheParagraphStart() async throws {
        let prefix = String(repeating: "They followed the train along the north bank. ", count: 22)
        let source = prefix + "SAVED ORIGINAL LINE. It was still raining."
        let loaded = expectation(description: "Native layout supplies the marked line")
        loaded.assertForOverFulfill = false
        let text = NSAttributedString(string: source, attributes: [.font: NSFont.systemFont(ofSize: 20)])
        let content = DesktopSelectableProse(text: text, sourcePoint: prefix.utf16.count, playbackPoint: nil,
                                             followsPlayback: false, onSelection: { _ in }, onSourceLine: { y in
            guard let y else { return }
            XCTAssertGreaterThan(y, 200)
            loaded.fulfill()
        }, onPlaybackLine: { _ in }).frame(width: 390)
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

    func testPlaybackFollowsALaterLineInTheSamePassage() async throws {
        let sentence = "They followed the train along the north bank. "
        let prefix = String(repeating: sentence, count: 26)
        let text = NSAttributedString(string: prefix + "SPOKEN LINE. " + prefix, attributes: [.font: NSFont.systemFont(ofSize: 20)])
        let point = prefix.utf16.count

        func page(point: Int, follow: Bool) -> some View {
            ScrollView {
                DesktopSelectableProse(text: text, sourcePoint: nil, playbackPoint: point,
                                        followsPlayback: follow, onSelection: { _ in }, onSourceLine: { _ in },
                                        onPlaybackLine: { _ in })
                    .frame(width: 390)
            }
        }

        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 420, height: 500), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: page(point: 0, follow: true))
        window.contentView = host
        window.display()
        window.orderBack(nil)
        defer { window.close() }
        let scroll = try XCTUnwrap(Self.scrollView(in: host))
        let original = scroll.documentVisibleRect.minY

        host.rootView = page(point: point, follow: false)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(scroll.documentVisibleRect.minY, original, accuracy: 1)

        host.rootView = page(point: point, follow: true)
        for _ in 0..<30 where scroll.documentVisibleRect.minY < original + 200 {
            try await Task.sleep(for: .milliseconds(35))
        }
        XCTAssertGreaterThan(scroll.documentVisibleRect.minY, original + 200)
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
        let suite = "leafhour-source-line-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = DesktopLibrary(root: root.appendingPathComponent("desktop"), cloud: cloud, defaults: defaults)
        var options = DesktopReadingOptions()
        options.mode = .scroll
        options.save(defaults, key: DesktopReadingOptions.key(owner: nil, book: book.id))
        let conversation = DesktopConversation(session: session, cloud: cloud, settings: AgentSettings(defaults: defaults), ownerID: nil)
        let reader = DesktopReader(library: library, session: session, conversation: conversation, requestSignIn: {})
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

        let note = ReaderNote(anchor: point, quote: sourceQuote.quote, body: "A saved account note.",
                              quoteOrigin: "original", clientPlatform: "web")
        reader.openSavedNoteSource(note)
        for _ in 0..<60 where viewport < 500 {
            try await Task.sleep(for: .milliseconds(35))
            viewport = Self.scrollView(in: host)?.documentVisibleRect.minY ?? 0
        }
        XCTAssertGreaterThan(viewport, 500, "The saved original quotation must be visible from Translation mode.")
        XCTAssertEqual(conversation.revealedOriginal, point)
        XCTAssertEqual(session.state.preferences, translated)
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { Self.scrollView(in: $0) }.first
    }

    func testOpenMacReaderCanUseTheCloudPosition() async throws { try await verifyActivePositionChoice(useDevice: false) }
    func testOpenMacReaderCanKeepItsDevicePosition() async throws { try await verifyActivePositionChoice(useDevice: true) }

    private func verifyActivePositionChoice(useDevice: Bool) async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = try XCTUnwrap(UUID(uuidString: DesktopFlowProtocol.owner))
        let storage = try OfflineLibrary(root: directory, scope: .account(owner))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DesktopFlowProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://reconnect-fixture.invalid")!, configuration: configuration)
        let account = try await cloud.signIn(email: "reader@example.invalid", password: "isolated-fixture")
        let listing = try await cloud.accountShelf(ownerID: account.id)
        let remote = try XCTUnwrap(listing.books.first)
        let book = try await storage.importCloud(try await cloud.downloadReadingCopy(remote, ownerID: account.id))
        let deviceAnchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-1")
        let remoteAnchor = ReadingAnchor(chapterID: "chapter-1", passageID: "passage-2")
        let deviceActivity = try XCTUnwrap(ReadingRecency.date("2026-11-20T12:00:00Z"))
        let cloudActivity = try XCTUnwrap(ReadingRecency.date("2026-11-21T12:00:00Z"))
        var state = try await storage.state(book.id)
        state.anchor = deviceAnchor
        state.lastActivityAt = deviceActivity
        state.preferences.theme = "night"
        try await storage.saveState(state, bookID: book.id)
        var metadata = CloudSyncMetadata()
        metadata.lastSyncedAnchor = deviceAnchor
        metadata.lastSyncedActivityAt = deviceActivity
        metadata.positionConflict = true
        metadata.remoteAnchor = remoteAnchor
        metadata.remotePositionRevision = 1
        metadata.remoteActivityAt = cloudActivity
        try await storage.saveCloudMetadata(metadata, bookID: book.id)

        let server = ReconnectingProgress()
        server.save(.object([
            "chapterId": .string(remoteAnchor.chapterID), "passageId": .string(remoteAnchor.passageID),
            "contentVersion": .string("v1"), "observedAt": .string(ISO8601DateFormatter().string(from: cloudActivity))
        ]))
        server.reconnect()
        DesktopFlowProtocol.reconnectingProgress = server
        defer { DesktopFlowProtocol.reconnectingProgress = nil }
        let model = DesktopLibrary(root: directory, cloud: cloud)
        await model.start()
        await model.open(try XCTUnwrap(model.entries.first))
        let reader = try XCTUnwrap(model.reader)
        await model.refreshActivePosition(for: reader)
        XCTAssertEqual(model.readerPositionConflict?.remoteAnchor, remoteAnchor)
        XCTAssertEqual(reader.currentAnchor, deviceAnchor)
        let cloudLocation = try XCTUnwrap(reader.readingPositionLocation(remoteAnchor))
        XCTAssertEqual(cloudLocation.chapterTitle, "The River")
        XCTAssertEqual(cloudLocation.paragraphNumber, 2)
        XCTAssertNil(reader.readingPositionLocation(ReadingAnchor(chapterID: "chapter-1", passageID: "old-passage")))
        let viewPreferences = reader.state.preferences
        await model.resolveActivePosition(useDevice: useDevice)
        XCTAssertTrue(model.reader === reader)
        XCTAssertNil(model.readerPositionConflict)
        XCTAssertEqual(reader.currentAnchor, useDevice ? deviceAnchor : remoteAnchor)
        XCTAssertEqual(reader.state.preferences, viewPreferences)

        if useDevice {
            XCTAssertEqual(server.position?["baseRevision"].number, 1)
            XCTAssertEqual(server.position?["passageId"].string, deviceAnchor.passageID)
        } else {
            let recovery = try await storage.positionRecoveries(book.id)
            XCTAssertTrue(recovery.contains { $0.anchor == deviceAnchor && $0.origin == "device" })
            XCTAssertEqual(server.position?["passageId"].string, remoteAnchor.passageID)
        }
    }

    private func waitForBookUpload(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    private func importAndOpen(_ url: URL, in model: DesktopLibrary) async throws {
        await model.importFile(url)
        let entry = try XCTUnwrap(model.entries.first { $0.local?.originalFilename == url.lastPathComponent }, model.error ?? "")
        await model.open(entry)
    }

    private func testDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}

private final class BookUploadFixture {
    let bytes: Data
    let bookID = "private-upload-fixture"
    let finishFirstUpload = DispatchSemaphore(value: 0)
    private let version: String
    private let lock = NSLock()
    private var received: [String] = []
    private var published = false

    init(bytes: Data) {
        self.bytes = bytes
        version = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    var operations: [String] { lock.withLock { received } }

    func complete(operationID: String) -> (Int, String) {
        let attempt = lock.withLock {
            received.append(operationID)
            return received.count
        }
        if attempt == 1 {
            _ = finishFirstUpload.wait(timeout: .now() + 8)
            return (503, #"{"error":"The fixture could not finish the upload."}"#)
        }
        lock.withLock { published = true }
        return (201, #"{"bookId":"\#(bookID)","contentVersion":"\#(version)"}"#)
    }

    func snapshot(user: String) -> String {
        let visible = lock.withLock { published }
        let book = #"{"bookId":"\#(bookID)","contentVersion":"\#(version)","title":"Lanterns","visibility":"private","source":{"format":"txt"}}"#
        return #"{"user":\#(user),"books":[\#(visible ? book : "")],"kind":"leafhour-account-shelf-v1","archivedBooks":[],"shelf":{"order":[],"archived":{},"pinned":[],"pinsInitialized":true,"revision":1}}"#
    }
}

private final class DesktopFlowProtocol: URLProtocol {
    static let owner = "60000000-0000-4000-8000-000000001001"
    static var onShelfRequest: (() -> DispatchSemaphore?)?
    static var deviceTime: DeviceTimeFixture?
    static var onNoteUpload: ((CloudJSON) -> Void)?
    static var reconnectingProgress: ReconnectingProgress?
    static var shelfMutation: ShelfMutationFixture?
    static var bookUpload: BookUploadFixture?
    private static let mocks = NSLock()
    private static var sentTranslations: [String] = []
    static var translationRequests: [String] { mocks.withLock { sentTranslations } }
    static func resetTranslationRequests() { mocks.withLock { sentTranslations = [] } }
    private static let translationFixtureSources = ["A brisk passage on the river.", "The river carried them onward."]
        + (3...9).map { "The walkers began the \($0) stage of their journey." }
    private static var recordStatus = 200
    static var notesStatus: Int {
        get { mocks.withLock { recordStatus } }
        set { mocks.withLock { recordStatus = newValue } }
    }
    private static var sessionUnavailable = false
    static var savedSessionOffline: Bool {
        get { mocks.withLock { sessionUnavailable } }
        set { mocks.withLock { sessionUnavailable = newValue } }
    }
    static let expiredRestoreStarted = DispatchSemaphore(value: 0)
    static let finishExpiredRestore = DispatchSemaphore(value: 0)
    override class func canInit(with request: URLRequest) -> Bool {
        ["reader-fixture.invalid", "recency-fixture.invalid", "reconnect-fixture.invalid", "history-fixture.invalid",
         "note-fixture.invalid", "account-notes-fixture.invalid", "receipt-fixture.invalid", "partial-reply-fixture.invalid",
         "edition-fixture.invalid", "shelf-chat-fixture.invalid", "translation-mode-fixture.invalid", "device-time-fixture.invalid",
         "shelf-mutation-fixture.invalid", "saved-session-fixture.invalid", "book-upload-fixture.invalid"]
            .contains(request.url?.host ?? "")
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let client else { return }
        if url.host == "saved-session-fixture.invalid", Self.savedSessionOffline {
            client.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var status = 200
        var headers = ["Content-Type": "application/json"]
        let user = #"{"id":"\#(Self.owner)","email":"reader@example.invalid"}"#
        let retry = url.host == "reconnect-fixture.invalid" ? Self.reconnectingProgress : nil
        let activity: String
        if let stamp = retry?.position?["observedAt"].string { activity = #","lastReadAt":"\#(stamp)""# }
        else { activity = url.host == "recency-fixture.invalid" ? #","lastReadAt":"2026-10-10T10:00:00Z""# : "" }
        let version = url.host == "edition-fixture.invalid" ? "v2" : "v1"
        let book = #"{"bookId":"fixture-novel","title":"A Novel","author":"R. Reader","contentVersion":"\#(version)","source":{"format":"txt"},"visibility":"public"\#(activity)}"#
        let body: String
        switch url.path {
        case "/api/auth/session" where url.host == "book-upload-fixture.invalid",
             "/api/auth/session" where url.host == "device-time-fixture.invalid":
            body = #"{"user":\#(user)}"#
        case "/api/auth/password":
            XCTAssertEqual(request.httpMethod, "POST")
            headers["Set-Cookie"] = "marginalia_session=isolated-fixture; Path=/; Secure; HttpOnly"
            body = #"{"user":\#(user)}"#
        case "/api/library":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Leafhour-Client-Platform"), "ios")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Leafhour-Native-Platform"), "macos")
            if let release = Self.onShelfRequest?() { _ = release.wait(timeout: .now() + 5) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "marginalia_session=isolated-fixture")
            if let fixture = Self.bookUpload, url.host == "book-upload-fixture.invalid" {
                body = fixture.snapshot(user: user)
            } else if url.host == "shelf-mutation-fixture.invalid", let fixture = Self.shelfMutation {
                body = fixture.snapshot(user: user, book: book)
            } else {
                body = #"{"user":\#(user),"books":[\#(book)],"kind":"leafhour-account-shelf-v1","archivedBooks":[],"shelf":{"order":["fixture-novel"],"archived":{},"pinned":[],"pinsInitialized":true,"revision":1}}"#
            }
        case "/api/library/upload/start" where url.host == "book-upload-fixture.invalid":
            body = #"{"id":"fixture","url":"https://book-upload-fixture.invalid/storage/v1/object/upload/sign/fixture"}"#
        case "/storage/v1/object/upload/sign/fixture" where url.host == "book-upload-fixture.invalid":
            XCTAssertEqual(request.httpMethod, "PUT")
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Reader-Owner"))
            XCTAssertEqual(requestBody(), Self.bookUpload?.bytes)
            body = "{}"
        case "/api/library/upload/complete" where url.host == "book-upload-fixture.invalid":
            if let payload = requestBody(), let operationID = try? CloudJSON.decode(payload)["operationId"].string,
               let fixture = Self.bookUpload {
                (status, body) = fixture.complete(operationID: operationID)
            } else {
                status = 400
                body = "{}"
            }
        case "/api/library/pins", "/api/library/books/fixture-novel/archive", "/api/library/books/fixture-novel/restore":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(request.httpMethod, "POST")
            if let payload = requestBody(), let input = try? CloudJSON.decode(payload), let fixture = Self.shelfMutation {
                (status, body) = fixture.change(url.lastPathComponent, input: input)
            } else {
                status = 400
                body = "{}"
            }
        case "/api/library/books/fixture-novel/reading-sessions" where url.host == "device-time-fixture.invalid":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Leafhour-Native-Platform"), "macos")
            if let payload = requestBody(), Self.deviceTime?.submit(payload) == true {
                status = 201
                body = String(decoding: payload, as: UTF8.self)
            } else {
                status = 503
                body = #"{"error":"Synthetic network unavailable"}"#
            }
        case "/api/library/reading-summary" where url.host == "device-time-fixture.invalid":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "month", value: "2026-12"), URLQueryItem(name: "timeZone", value: "Asia/Singapore")])
            body = Self.deviceTime?.summary() ?? "{}"
        case "/api/library/books/fixture-novel/native-copy":
            if url.host == "reader-fixture.invalid" { XCTFail("Opening a cloud book must not request the complete offline archive.") }
            status = 404
            body = #"{"error":"No prepared copy"}"#
        case "/api/library/books/fixture-novel/reading-manifest":
            body = #"{"bookId":"fixture-novel","title":"A Novel","author":"R. Reader","contentVersion":"\#(version)","chapters":[{"id":"chapter-1","title":"The River"}],"source":{"format":"txt"}}"#
        case "/api/library/books/fixture-novel/chapters/chapter-1" where url.host == "translation-mode-fixture.invalid":
            let rows = Self.translationFixtureSources.enumerated().map { index, original in
                CloudJSON.object(["id": .string("passage-\(index + 1)"), "original": .string(original)])
            }
            let response = try! CloudJSON.encode(["bookId": .string("fixture-novel"), "contentVersion": .string("v1"),
                "chapterId": .string("chapter-1"), "sections": .array([.object(["chapterId": .string("chapter-1"), "paragraphs": .array(rows)])])])
            body = String(decoding: response, as: UTF8.self)
        case "/api/library/books/fixture-novel/translate" where url.host == "translation-mode-fixture.invalid":
            guard let payload = requestBody(), let input = try? CloudJSON.decode(payload), let id = input["passageId"].string else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            XCTAssertEqual(input["contentVersion"].string, "v1")
            XCTAssertEqual(input["targetLanguage"].string, "zh")
            XCTAssertEqual(input["fillMissing"], .bool(true))
            Self.mocks.withLock { Self.sentTranslations.append(id) }
            let original = id == "chapter-title:chapter-1" ? "The River"
                : Self.translationFixtureSources[(Int(id.dropFirst("passage-".count)) ?? 1) - 1]
            let pair = #"{"text":"译文 \#(id)","sourceVersion":"v1","targetLanguage":"zh","status":"draft"}"#
            body = #"{"id":"\#(id)","original":"\#(original)","translations":{"literal":\#(pair),"interpretive":\#(pair)}}"#
        case "/api/library/books/fixture-novel/chapters/chapter-1":
            body = #"{"bookId":"fixture-novel","chapterId":"chapter-1","contentVersion":"\#(version)","sections":[{"chapterId":"chapter-1","paragraphs":[{"id":"passage-1","original":"A brisk passage on the river."},{"id":"passage-2","original":"The river carried them onward."}]}]}"#
        case "/api/library/books/fixture-novel/records" where url.host == "account-notes-fixture.invalid":
            status = Self.notesStatus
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
            if retry?.readRecords() == false {
                status = 503
                body = #"{"error":"Synthetic network unavailable"}"#
            } else if let position = retry?.receipt,
                      let data = try? CloudJSON.encode(["bookId": .string("fixture-novel"), "contentVersion": .string("v1"), "position": .object(position)]) {
                body = String(decoding: data, as: UTF8.self)
            } else {
                body = #"{"bookId":"fixture-novel","contentVersion":"\#(version)","notes":[],"comments":[],"records":{"notes":[],"comments":[]},"revision":0}"#
            }
        case "/api/library/books/fixture-novel/progress" where retry != nil:
            let position = try? requestBody().map(CloudJSON.decode)
            retry?.save(position)
            if let receipt = retry?.receipt, let data = try? CloudJSON.encode(receipt) {
                body = String(decoding: data, as: UTF8.self)
            } else {
                status = 400
                body = "{}"
            }
        case "/api/library/books/fixture-novel/comments" where url.host == "note-fixture.invalid":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            guard let payload = requestBody(), let row = try? CloudJSON.decode(payload) else {
                XCTFail("Expected a reading note body")
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            Self.onNoteUpload?(row)
            var receipt = row.object
            receipt["bookId"] = .string("fixture-novel")
            body = String(decoding: (try? CloudJSON.encode(receipt)) ?? Data(), as: UTF8.self)
            status = 201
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
        case "/api/library/chat":
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
            if request.httpMethod == "POST" {
                guard let payload = requestBody(), let input = try? CloudJSON.decode(payload), let id = input["id"].string else {
                    XCTFail("Expected an account conversation request.")
                    client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                    return
                }
                XCTAssertEqual(input["passageId"].string, "conversation")
                XCTAssertEqual(input["contentVersion"].string, "library-chat-v1")
                XCTAssertEqual(input["text"].string, "Where does the author describe the river?")
                XCTAssertEqual(input["localBook"], .null)
                XCTAssertEqual(input["quote"], .null)
                headers["Content-Type"] = "application/x-ndjson"
                body = #"{"type":"result","turn":{"id":"\#(id)","status":"completed","passageId":"conversation","contentVersion":"library-chat-v1","text":"Where does the author describe the river?","answer":{"summary":"Read the first chapter of A Novel.","sourceRefs":[{"bookId":"fixture-novel","chapterId":"chapter-1","contentVersion":"v1","passageId":"passage-2","layer":"original","quote":"The river carried them onward."}]}}}"# + "\n"
            } else {
                body = #"{"bookId":"leafhour-library-chat","contentVersion":"library-chat-v1","scope":{"mode":"library","revision":0},"turns":[{"id":"web-question","origin":"user","text":"What should I read?","passageId":"conversation","contentVersion":"library-chat-v1","status":"completed","createdAt":"2026-11-01T00:00:00Z","answer":{"summary":"Start with the river scene."}}]}"#
            }
        case "/api/library/books/fixture-novel/chat":
            if url.host == "receipt-fixture.invalid" {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), Self.owner)
                body = """
                {"scope":{"mode":"book","revision":2},"available":true,"turns":[
                  {"id":"matching","origin":"user","text":"Will this arrive?","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"completed","answer":{"summary":"The saved answer arrived."}},
                  {"id":"different-text","origin":"user","text":"A different question","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"completed","answer":{"summary":"The wrong answer."}},
                  {"id":"different-scope","origin":"user","text":"Will this arrive?","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"completed","answer":{"summary":"The wrong scope."}},
                  {"id":"cancelled","origin":"user","text":"Can I stop this?","contentVersion":"v1","passageId":"passage-1","scopeRevision":2,"status":"cancelled"}
                ]}
                """
            } else if request.httpMethod == "POST" {
                if let payload = requestBody(),
                   let decoded = try? CloudJSON.decode(payload), let id = decoded["id"].string {
                    XCTAssertEqual(decoded["passageId"].string, "passage-2")
                    XCTAssertEqual(decoded["text"].string, "What moved the travelers?")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/x-ndjson")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Leafhour-Client-Platform"), "ios")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Leafhour-Native-Platform"), "macos")
                    headers["Content-Type"] = "application/x-ndjson"
                    let progress = #"{"type":"progress","id":"\#(id)","sequence":1,"text":"The current"}"#
                    let finish = url.host == "partial-reply-fixture.invalid"
                        ? #"{"type":"error","status":503,"error":"The fixture cut the connection."}"#
                        : #"{"type":"result","turn":{"id":"\#(id)","status":"completed","contentVersion":"v1","answer":{"summary":"The current carried them onward.","sourceRefs":[{"bookId":"fixture-novel","bookTitle":"A Novel","chapterId":"chapter-1","chapterTitle":"The River","contentVersion":"v1","passageId":"passage-2","layer":"original","quote":"The river carried them onward."},{"bookId":"fixture-novel","chapterId":"chapter-1","contentVersion":"v0","passageId":"passage-2","layer":"original","quote":"The river carried them onward."}],"followUps":[{"text":"How does the author describe the river?"}]}}}"#
                    body = [progress, finish].joined(separator: "\n") + "\n"
                } else {
                    status = 400
                    body = #"{"error":"Expected a reading question body"}"#
                }
            } else if url.host == "history-fixture.invalid" {
                body = """
                {"scope":{"mode":"book","revision":0},"available":true,"turns":[
                  {"id":"cloud-first","text":"Where did I leave off?","contentVersion":"v1","passageId":"passage-1","createdAt":"2026-11-01T00:00:00.000Z","status":"completed","answer":{"summary":"Read about the river."}},
                  {"id":"cloud-later","text":"What is the setting?","contentVersion":"v1","passageId":"passage-1","createdAt":"2026-11-03T00:00:00Z","status":"completed","answer":{"summary":"The next scene is on the river."}},
                  {"id":"old-edition","text":"What was in the old book?","contentVersion":"v0","passageId":"passage-1","createdAt":"2026-11-03T00:00:00Z","status":"completed","answer":{"summary":"This is from another edition."}}
                ]}
                """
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

private final class DeviceTimeFixture {
    private let lock = NSLock()
    private var online = false
    private var submissions: [String] = []
    private var savedSeconds = 0

    var uploads: [String] { lock.withLock { submissions } }

    func acceptUploads() { lock.withLock { online = true } }

    func submit(_ payload: Data) -> Bool {
        guard let session = try? ReadingTimeSnapshot(wireData: payload) else { return false }
        return lock.withLock {
            submissions.append(session.id)
            if online { savedSeconds = session.durationSeconds }
            return online
        }
    }

    func summary() -> String {
        let mac = lock.withLock { savedSeconds }
        func month(_ seconds: Int) -> [String: CloudJSON] {
            let days = (1...31).map { day in
                let value = day == 4 ? seconds : 0
                let book = CloudJSON.object(["bookId": .string("fixture-novel"), "title": .string("A Novel"),
                    "durationSeconds": .number(Double(value))])
                return CloudJSON.object(["date": .string(String(format: "2026-12-%02d", day)),
                    "durationSeconds": .number(Double(value)), "books": .array(value == 0 ? [] : [book])])
            }
            return ["month": .string("2026-12"), "timeZone": .string("Asia/Singapore"), "days": .array(days)]
        }
        var total = month(mac + 50)
        total["platforms"] = .object(["macos": .object(month(mac)), "web": .object(month(20)), "ios": .object(month(30))])
        return String(decoding: (try? CloudJSON.encode(total)) ?? Data(), as: UTF8.self)
    }
}

private final class ReconnectingProgress {
    private let lock = NSLock()
    private var reachable = false
    private var recordsRequests = 0
    private var saved: CloudJSON?

    var attempts: Int { lock.withLock { recordsRequests } }
    var position: CloudJSON? { lock.withLock { saved } }
    var receipt: [String: CloudJSON]? {
        guard var fields = position?.object else { return nil }
        let priorRevision = fields.removeValue(forKey: "baseRevision")?.number ?? 0
        fields["revision"] = .number(priorRevision + 1)
        return fields
    }
    func reconnect() { lock.withLock { reachable = true } }
    func save(_ value: CloudJSON?) { lock.withLock { saved = value } }
    func readRecords() -> Bool {
        lock.withLock {
            recordsRequests += 1
            return reachable
        }
    }
}

private final class ShelfMutationFixture {
    private let lock = NSLock()
    private var revision = 1
    private var archived = false
    private var pinned = false
    private var reads = 0

    var readCount: Int { lock.withLock { reads } }

    func advanceRevision() { lock.withLock { revision += 1 } }

    private var shelf: String {
        let archives = archived ? #"{"fixture-novel":"2026-12-06T00:00:00Z"}"# : "{}"
        let pins = pinned ? #"["fixture-novel"]"# : "[]"
        return #"{"order":["fixture-novel"],"archived":\#(archives),"pinned":\#(pins),"pinsInitialized":true,"revision":\#(revision)}"#
    }

    func snapshot(user: String, book: String) -> String {
        lock.withLock {
            reads += 1
            return #"{"user":\#(user),"kind":"leafhour-account-shelf-v1","books":[\#(archived ? "" : book)],"archivedBooks":[\#(archived ? book : "")],"shelf":\#(shelf)}"#
        }
    }

    func change(_ operation: String, input: CloudJSON) -> (Int, String) {
        lock.withLock {
            guard input["baseRevision"].number == Double(revision) else { return (409, #"{"error":"Shelf revision changed"}"#) }
            switch operation {
            case "pins":
                guard input["bookIds"].array == [.string("fixture-novel")], input["pinned"] == .bool(true) else { return (400, "{}") }
                pinned = true
            case "archive": archived = true
            case "restore": archived = false
            default: return (400, "{}")
            }
            revision += 1
            return (200, shelf)
        }
    }
}

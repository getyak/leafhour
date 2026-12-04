import XCTest
import LeafhourCore
@testable import Leafhour

@MainActor final class TranslationFollowingAppTests: XCTestCase {
    private func fixture() async throws -> (ReaderSession, CloudLibraryClient, OfflineLibrary) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), ownerID = owner.uuidString.lowercased()
        let library = try OfflineLibrary(root: root, scope: .account(owner))
        let chapters = try JSONDecoder().decode([BookChapter].self, from: Data(#"[{"id":"c","title":"章","sourcePath":"c","passages":[{"id":"p1","text":"这是供测试使用的第一段中文原文。","heading":false},{"id":"p2","text":"这是供测试使用的第二段中文原文。","heading":false}]},{"id":"next","title":"下一章","sourcePath":"next","passages":[{"id":"p3","text":"这是下一章供测试使用的第三段中文原文。","heading":false}]}]"#.utf8))
        let identity = CloudBookIdentity(ownerID: ownerID, bookID: "synthetic", contentVersion: "v1", sourceFormat: "txt")
        let sections: [[String: Any]] = chapters.map { chapter in
            ["chapterId": chapter.id, "paragraphs": chapter.passages.map { ["id": $0.id, "original": $0.text, "translations": [:]] as [String: Any] }]
        }
        let content = try JSONSerialization.data(withJSONObject: ["bookId": "synthetic", "contentVersion": "v1", "sections": sections])
        let book = try await library.importCloud(CloudReadingCopy(identity: identity, title: "Synthetic", author: "", chapters: chapters, content: content))
        let session = ReaderSession(book: book, state: try await library.state(book.id), original: try await library.originalURL(book.id), directory: try await library.bookDirectory(book.id), library: library)
        session.changeTranslationSettings(.init(sourceLanguage: .zh, targetLanguage: .en))
        var preferences = session.state.preferences; preferences.viewMode = .parallel; session.changePreferences(preferences)
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [TranslationFollowingProtocol.self]
        let cloud = CloudLibraryClient(baseURL: URL(string: "https://translation.test")!, credential: CloudCredential(account: CloudAccount(id: ownerID, email: nil), token: "isolated-translation-test"), configuration: configuration)
        TranslationFollowingProtocol.reset()
        return (session, cloud, library)
    }

    func testExplicitModeSelectionWaitsForFreshViewportAndCanBeCancelled() async throws {
        let (session, cloud, library) = try await fixture()
        TranslationFollowingProtocol.setImmediateReplies(true)
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout(), marker = UUID()
        let stale = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        var preferences = session.state.preferences; preferences.viewMode = .translation; session.changePreferences(preferences)
        reading.armFollowing(session)
        XCTAssertTrue(reading.isFollowing)
        await reading.follow(session, cloud: cloud, library: library, page: stale, userNavigationID: marker)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 0)
        let page = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        reading.loading = true
        await reading.follow(session, cloud: cloud, library: library, page: page, userNavigationID: marker)
        XCTAssertTrue(reading.isFollowing)
        XCTAssertNil(reading.error)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 0)
        reading.loading = false
        await reading.follow(session, cloud: cloud, library: library, page: page, userNavigationID: marker)
        for _ in 0..<200 { if !reading.running { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2)
        reading.armFollowing(session); reading.stopFollowing(session)
        await reading.follow(session, cloud: cloud, library: library, page: page, userNavigationID: UUID())
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2)
        reading.setForeground(false); reading.armFollowing(session)
        XCTAssertFalse(reading.isFollowing)
    }

    func testShortcutArmsItsNewTargetWithoutRevivingAStaleTarget() async throws {
        let (session, _, _) = try await fixture()
        let reading = ReaderReadingContent()
        reading.armFollowing(session)

        session.changeTranslationSettings(.init(sourceLanguage: .vi, targetLanguage: .zh))
        reading.translationSettingsChanged(session)
        XCTAssertFalse(reading.isFollowing)

        reading.armFollowing(session)
        reading.translationSettingsChanged(session)
        XCTAssertTrue(reading.isFollowing)

        session.changeTranslationSettings(.init(sourceLanguage: .vi, targetLanguage: .en))
        reading.armFollowing(session)
        reading.translationSettingsChanged(session)
        XCTAssertTrue(reading.isFollowing)
        XCTAssertEqual(session.translationSettings.targetLanguage, .en)
    }

    func testModeChoiceTranslatesThePageConcurrentlyBeforeItsFivePageLookahead() async throws {
        let (session, cloud, library) = try await fixture()
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout(), marker = UUID()
        let visible = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1", "p2"],
            followingPages: [["p2"], [], [], [], ["p3"], ["unapproved"]], layout: layout))
        XCTAssertEqual(visible.followingPages.count, 5)
        reading.followAutomatically(visible, navigation: marker, session: session, cloud: cloud, library: library)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 0)

        reading.chooseAutomaticMode(.parallel, session: session)
        reading.followAutomatically(visible, navigation: marker, session: session, cloud: cloud, library: library)
        for _ in 0..<200 where TranslationFollowingProtocol.translationRequests < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.pendingIDs, ["p1", "p2"])
        TranslationFollowingProtocol.releaseTranslation("p2")
        for _ in 0..<200 where session.translations["p2"]?.literal == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.translations["p2"]?.literal, "Literal English.")
        XCTAssertNil(session.translations["p1"]?.literal)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2)
        TranslationFollowingProtocol.releaseTranslation("p1")
        for _ in 0..<200 where TranslationFollowingProtocol.translationRequests < 3 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.pendingIDs, ["p3"])
        TranslationFollowingProtocol.releaseTranslation("p3")
        for _ in 0..<200 where session.translations["p3"]?.literal == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.translations["p3"]?.literal, "Literal English.")
        let cached = try await library.readingTranslations(bookID: session.book.id, targetLanguage: .en)
        XCTAssertEqual(Set(cached.compactMap { $0.value.literal == "Literal English." ? $0.key : nil }), ["p1", "p2", "p3"])
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 3)
        reading.cancelAutomatic(disarm: true)
    }

    func testReturningToOriginalCancelsTheModeTranslationWindow() async throws {
        let (session, cloud, library) = try await fixture()
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout()
        let visible = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"],
                                                     followingPages: [["p3"]], layout: layout))
        reading.chooseAutomaticMode(.parallel, session: session)
        reading.followAutomatically(visible, navigation: UUID(), session: session, cloud: cloud, library: library)
        for _ in 0..<200 where TranslationFollowingProtocol.translationRequests == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.pendingIDs, ["p1"])
        var preferences = session.state.preferences; preferences.viewMode = .source; session.changePreferences(preferences)
        reading.chooseAutomaticMode(.source, session: session)
        for _ in 0..<200 where !TranslationFollowingProtocol.cancelled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(TranslationFollowingProtocol.cancelled)
        XCTAssertTrue(reading.automaticPending.isEmpty)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1)
        XCTAssertNil(session.translations["p1"]?.literal)
    }

    func testExplicitStartDuringRealRefreshWaitsAndReusesCachedTranslation() async throws {
        let (session, cloud, library) = try await fixture()
        let row = try CloudJSON.decode(Data(#"{"id":"p1","original":"这是供测试使用的第一段中文原文。","translations":{"literal":{"text":"Cached literal.","targetLanguage":"en","status":"draft"},"interpretive":{"text":"Cached interpretation.","targetLanguage":"en","status":"draft"}}}"#.utf8))
        try await library.cacheCloudPassages([row], bookID: session.book.id, targetLanguage: .en)
        TranslationFollowingProtocol.setImmediateReplies(true)
        TranslationFollowingProtocol.setRefreshPaused(true)
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout()
        let refresh = Task { await reading.refresh(session, cloud: cloud, library: library) }
        for _ in 0..<200 { if TranslationFollowingProtocol.hasPausedRefresh { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(TranslationFollowingProtocol.hasPausedRefresh)
        XCTAssertEqual(session.translations["p1"]?.literal, "Cached literal.")
        reading.armFollowing(session)
        XCTAssertTrue(reading.refreshing, "Stopping a prior run cannot clear refresh readiness")
        let marker = UUID(), page = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: page, userNavigationID: marker)
        XCTAssertTrue(reading.isFollowing); XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 0)
        TranslationFollowingProtocol.releaseRefresh()
        await refresh.value
        XCTAssertFalse(reading.refreshing)
        let current = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: current, userNavigationID: marker)
        for _ in 0..<200 { if !reading.running { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1, "Only the uncached second paragraph may generate")
        reading.stopFollowing(session)
    }

    func testForegroundResumesAfterRecoveringTheOriginalRequest() async throws {
        let (session, cloud, library) = try await fixture()
        let book = session.book
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout()
        let page = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: page, userNavigationID: UUID())
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 0, "Position updates cannot enable generation")
        await reading.startFollowing(session, cloud: cloud, library: library, page: page, userNavigationID: UUID())
        for _ in 0..<200 {
            if TranslationFollowingProtocol.pendingBody != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let body = try XCTUnwrap(TranslationFollowingProtocol.pendingBody)
        reading.setForeground(false)
        for _ in 0..<200 {
            if !reading.running && TranslationFollowingProtocol.cancelled { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(reading.isFollowing)
        XCTAssertTrue(TranslationFollowingProtocol.cancelled)
        XCTAssertTrue(session.translations.isEmpty)
        let pending = try await library.pendingReadingTranslation(bookID: book.id, targetLanguage: .en)
        let saved = try XCTUnwrap(pending)
        let run = try JSONDecoder().decode(ReaderTranslationRun.self, from: saved)
        XCTAssertEqual(run.pending?.body, body)
        XCTAssertEqual(run.next, 0)
        _ = await session.flush()
        let optedIn = try await library.state(book.id)
        XCTAssertNotNil(optedIn.followingTranslation)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1)
        TranslationFollowingProtocol.setImmediateReplies(true)
        TranslationFollowingProtocol.setSavedPassages(["p1"])
        reading.setForeground(true)
        let nextMarker = UUID()
        let nextPage = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p2"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: nextPage, userNavigationID: nextMarker)
        for _ in 0..<200 {
            if !reading.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(reading.isFollowing, "Returning should restore the book's explicit opt-in")
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1, "Saved output is reconciled with a read-only request")
        XCTAssertEqual(Set(session.translations.keys), ["p1"])
        XCTAssertFalse(nextPage.isCurrent(session), "The recovered translation can reflow the old viewport")

        await reading.follow(session, cloud: cloud, library: library, page: nextPage, userNavigationID: nextMarker)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1, "An obsolete viewport must not start a new range")
        let reflowedPage = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p2"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: reflowedPage, userNavigationID: nextMarker)
        for _ in 0..<200 {
            if !reading.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2)
        XCTAssertEqual(Set(session.translations.keys), ["p1", "p2"])
    }

    func testInterruptedUnconfirmedPassageDoesNotBlockNewPageOrReplayOldRequest() async throws {
        let (session, cloud, library) = try await fixture()
        let book = session.book
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout()
        let firstPage = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.startFollowing(session, cloud: cloud, library: library, page: firstPage, userNavigationID: UUID())
        for _ in 0..<200 {
            if TranslationFollowingProtocol.pendingBody != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let oldBody = try XCTUnwrap(TranslationFollowingProtocol.pendingBody)
        layout.invalidate()
        reading.suspendForUserNavigation()
        TranslationFollowingProtocol.setImmediateReplies(true)
        let newPage = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p2"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: newPage, userNavigationID: UUID())
        for _ in 0..<200 {
            if !reading.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(reading.isFollowing)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2)
        XCTAssertEqual(Set(session.translations.keys), ["p2"])
        let journal = try await library.pendingReadingTranslation(bookID: book.id, targetLanguage: .en, journal: .interrupted)
        let interrupted = try JSONDecoder().decode([ReaderTranslationRun].self, from: XCTUnwrap(journal))
        XCTAssertEqual(interrupted.map { $0.pending?.body }, [oldBody])

        reading.stopFollowing(session)
        _ = await session.flush()
        let state = try await library.state(book.id)
        XCTAssertNil(state.followingTranslation)
        let retained = try await library.pendingReadingTranslation(bookID: book.id, targetLanguage: .en, journal: .interrupted)
        XCTAssertEqual(retained, journal, "Turning off automatic translation must preserve an unresolved request")
        let retryPage = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.prepare(session, cloud: cloud, library: library, scope: .page, page: retryPage)
        XCTAssertEqual(reading.proposed?.pending?.body, oldBody, "Manual preparation must offer the original request")
        XCTAssertEqual(reading.proposed?.recoverPendingOnly, true)

        let tools = ReaderCloudTools()
        tools.configure(library: library, localBookID: book.id)
        let passage = try XCTUnwrap(session.chapter.passages.first)
        let quote = SelectedQuote(anchor: ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id), text: passage.text)
        await tools.prepare("translation", session: session, cloud: cloud, selection: quote)
        let newIntent = try XCTUnwrap(tools.consent)
        XCTAssertNotEqual(newIntent.body, oldBody)
        await tools.perform(newIntent, cloud: cloud)
        XCTAssertNotNil(tools.error)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2, "The single-paragraph confirmation must not send a duplicate")
    }

    func testBacktrackingRechecksALateSavedTranslationWithoutResubmittingIt() async throws {
        try await verifyLateSavedTranslation(metered: false)
    }

    func testBacktrackingDisplaysALateSavedTranslationWithoutRetiringItsBillingIntent() async throws {
        try await verifyLateSavedTranslation(metered: true)
    }

    private func verifyLateSavedTranslation(metered: Bool) async throws {
        let (session, cloud, library) = try await fixture()
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout()
        defer { reading.stopFollowing(session) }
        let start = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.startFollowing(session, cloud: cloud, library: library, page: start, userNavigationID: UUID())
        for _ in 0..<200 {
            if TranslationFollowingProtocol.pendingBody != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1)

        reading.suspendForUserNavigation(); layout.invalidate(); session.go(to: 1)
        TranslationFollowingProtocol.setImmediateReplies(true)
        let forward = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "next", passageIDs: ["p3"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: forward, userNavigationID: UUID())
        for _ in 0..<200 {
            if !reading.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(session.translations["p3"])
        if metered {
            var interrupted = try await ReaderReadingContent.interruptedTranslations(bookID: session.book.id, library: library, language: .en)
            XCTAssertEqual(interrupted.count, 1)
            let original = try XCTUnwrap(interrupted.first?.pending)
            var input = try XCTUnwrap(JSONSerialization.jsonObject(with: original.body) as? [String: Any])
            input["billing"] = ["quoteId": "synthetic-unconfirmed-quote"]
            interrupted[0].pending = ReaderGenerationConsent(id: original.id, title: original.title, explanation: original.explanation,
                path: original.path, ownerID: original.ownerID, body: try JSONSerialization.data(withJSONObject: input),
                action: original.action, passageID: original.passageID)
            try await library.savePendingReadingTranslation(JSONEncoder().encode(interrupted), bookID: session.book.id, targetLanguage: .en, journal: .interrupted)
        }

        reading.suspendForUserNavigation(); layout.invalidate(); session.go(to: 0)
        let back = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: back, userNavigationID: UUID())
        XCTAssertNil(session.translations["p1"], "The server has not saved the first result at the time of the back turn")
        XCTAssertTrue(reading.visibleTranslationNeedsCheck)
        TranslationFollowingProtocol.setSavedPassages(["p1"])
        for _ in 0..<200 {
            if session.translations["p1"] != nil && !reading.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.translations["p1"]?.literal, "Literal English.")
        XCTAssertEqual(session.translations["p1"]?.interpretive, "Interpretive English.")
        XCTAssertEqual(reading.visibleTranslationNeedsCheck, metered)
        let unresolved = try await ReaderReadingContent.interruptedTranslations(bookID: session.book.id, library: library, language: .en)
        XCTAssertEqual(unresolved.compactMap { $0.pending?.passageID }, metered ? ["p1"] : [],
                       "Reading saved text cannot settle a billing receipt")
        XCTAssertNotNil(session.translations["p2"], "The unrelated missing paragraph still generates")
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 3, "Each of p1, p2 and p3 is submitted exactly once")
    }

    func testUserNavigationCancelsPendingAuthorizationBeforeNewViewportExists() async throws {
        let (session, cloud, library) = try await fixture()
        TranslationFollowingProtocol.setAuthPaused(true)
        TranslationFollowingProtocol.setImmediateReplies(true)
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout(), oldMarker = UUID()
        let page = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        let originalNavigation = session.navigationID
        await reading.startFollowing(session, cloud: cloud, library: library, page: page, userNavigationID: oldMarker)
        for _ in 0..<200 {
            if TranslationFollowingProtocol.authRequests > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(TranslationFollowingProtocol.authRequests, 1)
        layout.invalidate()
        reading.suspendForUserNavigation()
        XCTAssertTrue(reading.isFollowing)
        XCTAssertEqual(session.navigationID, originalNavigation, "A long same-chapter drag does not need to change the session navigation ID")
        for _ in 0..<200 {
            if !reading.running && TranslationFollowingProtocol.authCancelled { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(TranslationFollowingProtocol.authCancelled)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 0, "The old window cannot submit while its viewport is invalid")
        let settled = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p2"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: settled, userNavigationID: oldMarker)
        XCTAssertEqual(TranslationFollowingProtocol.authRequests, 1)
        let newMarker = UUID()
        await reading.follow(session, cloud: cloud, library: library, page: nil, userNavigationID: newMarker)
        XCTAssertEqual(TranslationFollowingProtocol.authRequests, 1)
        TranslationFollowingProtocol.setAuthPaused(false)
        await reading.follow(session, cloud: cloud, library: library, page: settled, userNavigationID: newMarker)
        for _ in 0..<200 { if !reading.running { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 1)
        XCTAssertEqual(Set(session.translations.keys), ["p2"])
        reading.stopFollowing(session)
    }

    func testChapterNavigationRetainsSwitchButNeedsNewUserMarkerAndRealPage() async throws {
        let (session, cloud, library) = try await fixture()
        TranslationFollowingProtocol.setImmediateReplies(true)
        let reading = ReaderReadingContent(), layout = ReaderVisiblePageLayout(), oldMarker = UUID()
        let page = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "c", passageIDs: ["p1"], layout: layout))
        await reading.startFollowing(session, cloud: cloud, library: library, page: page, userNavigationID: oldMarker)
        for _ in 0..<200 { if !reading.running { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(reading.isFollowing)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2, "Completing a chapter must not automatically request the next one")
        session.go(to: 1); reading.enteredChapter("next")
        XCTAssertTrue(reading.isFollowing)
        let next = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "next", passageIDs: ["p3"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: next, userNavigationID: oldMarker)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2, "A reflow with the revoked marker cannot plan another chapter")
        let newMarker = UUID()
        await reading.follow(session, cloud: cloud, library: library, page: nil, userNavigationID: newMarker)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 2, "A navigation marker alone cannot substitute for a real visible page")
        await reading.follow(session, cloud: cloud, library: library, page: next, userNavigationID: newMarker)
        for _ in 0..<200 { if !reading.running { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 3)
        XCTAssertEqual(session.translations["p3"]?.literal, "Literal English.")
        let reflow = try XCTUnwrap(ReaderVisiblePage(session: session, chapterID: "next", passageIDs: ["p3"], layout: layout))
        await reading.follow(session, cloud: cloud, library: library, page: reflow, userNavigationID: newMarker)
        XCTAssertEqual(TranslationFollowingProtocol.translationRequests, 3)
        reading.setForeground(false)
        XCTAssertFalse(reading.isFollowing)
    }

}

private final class TranslationFollowingProtocol: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    private static var savedBody: Data?
    private static var wasCancelled = false
    private static var count = 0
    private static var immediateReplies = false
    private static var pendingTranslations: [String: TranslationFollowingProtocol] = [:]
    static var pendingIDs: Set<String> { lock.lock(); defer { lock.unlock() }; return Set(pendingTranslations.keys) }
    static func releaseTranslation(_ id: String) {
        lock.lock(); let pending = pendingTranslations.removeValue(forKey: id); lock.unlock()
        pending?.respondTranslation(id)
    }
    private static var savedPassages = Set<String>()
    static func setSavedPassages(_ value: Set<String>) { lock.lock(); savedPassages = value; lock.unlock() }
    private static var pauseAuth = false
    private static var authCount = 0
    private static var wasAuthCancelled = false
    private static var pauseRefresh = false
    private static var pausedRefresh: TranslationFollowingProtocol?
    static var hasPausedRefresh: Bool { lock.lock(); defer { lock.unlock() }; return pausedRefresh != nil }
    static func setRefreshPaused(_ value: Bool) { lock.lock(); defer { lock.unlock() }; pauseRefresh = value }
    static func releaseRefresh() {
        lock.lock(); let pending = pausedRefresh; pausedRefresh = nil; pauseRefresh = false; lock.unlock()
        pending?.respondChapter()
    }
    static var pendingBody: Data? { lock.lock(); defer { lock.unlock() }; return savedBody }
    static var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return wasCancelled }
    static var translationRequests: Int { lock.lock(); defer { lock.unlock() }; return count }
    static var authRequests: Int { lock.lock(); defer { lock.unlock() }; return authCount }
    static var authCancelled: Bool { lock.lock(); defer { lock.unlock() }; return wasAuthCancelled }
    static func reset() {
        lock.lock(); defer { lock.unlock() }; savedPassages = []; savedBody = nil; wasCancelled = false; count = 0; immediateReplies = false; pendingTranslations = [:]; pauseAuth = false; authCount = 0; wasAuthCancelled = false; pauseRefresh = false; pausedRefresh = nil }
    static func setImmediateReplies(_ value: Bool) { lock.lock(); defer { lock.unlock() }; immediateReplies = value }
    static func setAuthPaused(_ value: Bool) { lock.lock(); defer { lock.unlock() }; pauseAuth = value }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path.contains("/chapters/") == true {
            Self.lock.lock(); let paused = Self.pauseRefresh
            if paused { Self.pausedRefresh = self }; Self.lock.unlock()
            if !paused { respondChapter() }; return
        }
        if request.url?.path == "/api/auth/session" {
            Self.lock.lock(); Self.authCount += 1; let paused = Self.pauseAuth; Self.lock.unlock()
            if paused { return }
        }
        if request.url?.path == "/api/account/privacy" {
            respond(["revision": AccountPrivacy.currentRevision, "grants": ["readingAI": true, "speech": false, "transcription": false]])
            return
        }
        if request.url?.path.hasSuffix("/translate") == true {
            var body = request.httpBody
            if body == nil, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var bytes = Data(), buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; bytes.append(buffer, count: n) }
                body = bytes
            }
            let id = body.flatMap { (try? CloudJSON.decode($0))?["passageId"].string }
            Self.lock.lock()
            Self.savedBody = body; Self.count += 1
            let immediate = Self.immediateReplies
            if !immediate, let id { Self.pendingTranslations[id] = self }
            Self.lock.unlock()
            if immediate, let id { respondTranslation(id) }
            return
        }
        let value: [String: Any] = ["user": ["id": request.value(forHTTPHeaderField: "X-Reader-Owner") ?? ""], "billing": ["enabled": false]]
        respond(value)
    }
    private func respondTranslation(_ id: String) {
        let original = ["p1": "这是供测试使用的第一段中文原文。", "p2": "这是供测试使用的第二段中文原文。", "p3": "这是下一章供测试使用的第三段中文原文。"][id] ?? ""
        respond(["id": id, "original": original, "translations": ["literal": ["text": "Literal English.", "targetLanguage": "en", "status": "draft"], "interpretive": ["text": "Interpretive English.", "targetLanguage": "en", "status": "draft"]]])
    }
    private func respondChapter() {
        Self.lock.lock(); let saved = Self.savedPassages; Self.lock.unlock()
        let translations = ["literal": ["text": "Literal English.", "targetLanguage": "en", "status": "draft"],
                            "interpretive": ["text": "Interpretive English.", "targetLanguage": "en", "status": "draft"]]
        let chapter = request.url?.lastPathComponent ?? "c"
        let ids = chapter == "c" ? ["p1", "p2"] : ["p3"]
        let originals = ["p1": "这是供测试使用的第一段中文原文。", "p2": "这是供测试使用的第二段中文原文。", "p3": "这是下一章供测试使用的第三段中文原文。"]
        respond(["bookId": "synthetic", "contentVersion": "v1", "chapterId": chapter,
                 "sections": [["paragraphs": ids.map { ["id": $0, "original": originals[$0]!, "translations": saved.contains($0) ? translations : [:]] as [String: Any] }]]])
    }
    private func respond(_ value: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: value)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        if request.url?.path == "/api/auth/session" {
            Self.lock.lock(); Self.wasAuthCancelled = true; Self.lock.unlock(); return
        }
        guard request.url?.path.hasSuffix("/translate") == true else { return }
        Self.lock.lock()
        Self.wasCancelled = true
        Self.pendingTranslations = Self.pendingTranslations.filter { $0.value !== self }
        Self.lock.unlock()
    }
}

import Foundation
import CryptoKit
import Observation
import LeafhourCore

struct ReaderTranslationRun: Codable {
    var plan: ReadingTranslationPlan
    var next = 0
    var pending: ReaderGenerationConsent?
    var completed: [CloudJSON] = []
    var recoverPendingOnly: Bool? = nil
    var remainingParagraphCount: Int {
        recoverPendingOnly == true ? (pending == nil ? 0 : 1) : max(0, plan.passageIDs.count - next)
    }
}

/// One foreground, explicitly confirmed budget. Navigation never expands it.
@MainActor @Observable
final class ReaderReadingContent {
    var loading = false
    private(set) var refreshing = false
    var running = false
    var status: String?
    var error: String?
    var proposed: ReaderTranslationRun?
    var completedCount = 0
    var totalCount = 0
    var offerFirstPassage = false
    private(set) var isFollowing = false
    private(set) var followingContinuation = UUID()
    private(set) var visibleTranslationNeedsCheck = false
    private var retryInterrupted = false
    @ObservationIgnored var requestFollowingPreparation: (() -> Void)?
    @ObservationIgnored var requestPreparation: (() -> Void)?
    @ObservationIgnored var requestPassagePreparation: (() -> Void)?
    @ObservationIgnored var confirmPreparation: ((ReaderTranslationRun) -> Void)?
    private var task: Task<Void, Never>?
    @ObservationIgnored private var visibleCheckTask: Task<Void, Never>?
    private var refreshID = UUID()
    private var generation = UUID()
    private var taskID: UUID?
    private var followNavigationID: UUID?
    private var revokedNavigationID: UUID?
    private var followSession: ObjectIdentifier?
    private var followIdentity: CloudBookIdentity?
    private var followSourceVersion: String?
    private var followLanguages: BookTranslationSettings?
    private var activeChapterIDs: [String] = []
    private var foreground = true
    private var proposedPage: ReaderVisiblePage?
    private(set) var automaticEnabled = false
    private(set) var automaticPending = Set<String>()
    private(set) var automaticArrivals = Set<String>()
    @ObservationIgnored private var automaticTask: Task<Void, Never>?
    @ObservationIgnored private var automaticGeneration = UUID()
    @ObservationIgnored private var automaticNavigation: UUID?
    @ObservationIgnored private var automaticAwaitingChapter: Int?
    @ObservationIgnored private var automaticDeferredPage: ReaderVisiblePage?
    @ObservationIgnored private var automaticTitles: [String] = []
    @ObservationIgnored private var automaticAttempted = Set<String>()

    func chooseAutomaticMode(_ mode: ReaderViewMode, session: ReaderSession) {
        stopFollowing(session)
        cancelAutomatic(disarm: true)
        guard mode != .source else { return }
        session.changeTranslationSettings(session.translationSettings.forReading(detected: session.detectedSourceLanguage))
        automaticEnabled = session.book.cloud != nil
        error = nil
        offerFirstPassage = false
    }

    func needsAutomaticPagePreview(_ session: ReaderSession, navigation: UUID) -> Bool {
        guard automaticEnabled, foreground else { return false }
        if automaticNavigation != navigation { return true }
        return automaticAwaitingChapter.map {
            session.book.chapters.indices.contains($0) && !session.book.chapters[$0].passages.isEmpty
        } ?? false
    }

    func cancelAutomatic(disarm: Bool = false) {
        automaticGeneration = UUID()
        automaticTask?.cancel()
        automaticTask = nil
        automaticNavigation = nil
        automaticAwaitingChapter = nil
        automaticDeferredPage = nil
        automaticPending = []
        automaticTitles = []
        if disarm { automaticEnabled = false; automaticArrivals = []; automaticAttempted = [] }
    }

    func followAutomatically(_ page: ReaderVisiblePage, navigation: UUID, session: ReaderSession,
                             cloud: CloudLibraryClient?, library: OfflineLibrary?) {
        guard automaticEnabled, foreground, page.measuredLookahead, page.isCurrent(session), session.state.preferences.viewMode != .source,
              let cloud, let library, let identity = session.book.cloud,
              session.translationSettings.isValid(detected: session.detectedSourceLanguage),
              !session.packageVerificationPending, session.packageVerificationError == nil else { return }
        if navigation == automaticNavigation {
            guard let index = automaticAwaitingChapter,
                  session.book.chapters.indices.contains(index), !session.book.chapters[index].passages.isEmpty else { return }
            if automaticTask != nil { automaticDeferredPage = page; return }
        } else {
            cancelAutomatic()
            automaticAttempted = []
        }
        automaticNavigation = navigation
        automaticAwaitingChapter = page.nextUnloadedChapter
        let marker = automaticGeneration, language = session.translationSettings.targetLanguage
        automaticPending = Set(page.passageIDs.filter { session.translations[$0]?.text(session.state.preferences.translationVariant) == nil })
        automaticTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if automaticGeneration == marker {
                    automaticPending = []
                    automaticTask = nil
                    if let deferred = automaticDeferredPage, deferred.isCurrent(session) {
                        automaticDeferredPage = nil
                        followAutomatically(deferred, navigation: navigation, session: session, cloud: cloud, library: library)
                    } else {
                        startAutomaticTitles(session: session, cloud: cloud)
                    }
                }
            }
            do {
                // Let a page-turn gesture finish before submitting its snapshot.
                try await Task.sleep(for: .milliseconds(110))
                guard page.isCurrent(session) else { throw CancellationError() }
                let cached = try await library.readingTranslations(bookID: session.book.id, targetLanguage: language)
                try validateAutomatic(marker, session, identity, language)
                session.updateTranslations(cached)
                let requested = Set(page.passageIDs + page.followingPages.flatMap { $0 })
                var originals: [String: String] = [:]
                for chapter in session.book.chapters {
                    for passage in chapter.passages where requested.contains(passage.id) { originals[passage.id] = passage.text }
                    if originals.count == requested.count { break }
                }
                let foregroundIDs = missingAutomatic(page.passageIDs, session: session, originals: originals)
                let backgroundIDs = missingAutomatic(page.followingPages.flatMap { $0 }, session: session, originals: originals)
                automaticPending.formIntersection(foregroundIDs)
                guard !foregroundIDs.isEmpty || !backgroundIDs.isEmpty || page.nextUnloadedChapter != nil else { return }
                try await authorizeAutomatic(cloud, owner: identity.ownerID)
                try validateAutomatic(marker, session, identity, language)
                guard await self.translateAutomatic(foregroundIDs, originals: originals, marker: marker, identity: identity,
                                                    language: language, session: session, cloud: cloud, library: library) else { return }
                try validateAutomatic(marker, session, identity, language)
                if let index = page.nextUnloadedChapter {
                    _ = await session.loadChapterForListening(index)
                    try validateAutomatic(marker, session, identity, language)
                }
                await self.translateAutomatic(backgroundIDs, originals: originals, marker: marker, identity: identity,
                                              language: language, session: session, cloud: cloud, library: library)
            } catch is CancellationError {
                if automaticGeneration == marker && !Task.isCancelled && !page.isCurrent(session) && automaticAwaitingChapter == page.nextUnloadedChapter {
                    automaticNavigation = nil
                    followingContinuation = UUID()
                }
            } catch {
                if automaticGeneration == marker && !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func requestAutomaticTitle(_ chapter: BookChapter, session: ReaderSession, cloud: CloudLibraryClient?) {
        guard automaticEnabled, foreground, session.state.preferences.viewMode != .source,
              !session.packageVerificationPending, session.packageVerificationError == nil,
              let cloud, session.book.cloud != nil,
              !(chapter.translationSourceTitle ?? chapter.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              session.translatedChapterTitle(chapter, targetLanguage: session.translationSettings.targetLanguage) == nil else { return }
        let id = "chapter-title:" + chapter.id
        if !automaticAttempted.contains(id), !automaticTitles.contains(id) { automaticTitles.append(id) }
        startAutomaticTitles(session: session, cloud: cloud)
    }

    private func startAutomaticTitles(session: ReaderSession, cloud: CloudLibraryClient) {
        guard automaticTask == nil, !automaticTitles.isEmpty, let identity = session.book.cloud else { return }
        let marker = automaticGeneration, language = session.translationSettings.targetLanguage
        automaticTask = Task { [weak self] in
            guard let self else { return }
            defer { if automaticGeneration == marker { automaticTask = nil } }
            do {
                try await authorizeAutomatic(cloud, owner: identity.ownerID)
                while !automaticTitles.isEmpty {
                    try validateAutomatic(marker, session, identity, language)
                    let titles = Array(automaticTitles.prefix(2))
                    automaticTitles.removeFirst(titles.count)
                    await translateAutomatic(titles, originals: [:], marker: marker, identity: identity, language: language,
                                             session: session, cloud: cloud, library: nil)
                }
            } catch is CancellationError { }
            catch {
                if automaticGeneration == marker && !Task.isCancelled { automaticTitles = []; self.error = error.localizedDescription }
            }
        }
    }

    private func missingAutomatic(_ ids: [String], session: ReaderSession, originals: [String: String]) -> [String] {
        var unique = Set<String>()
        return ids.filter { id in
            originals[id] != nil && unique.insert(id).inserted && !automaticAttempted.contains(id)
                && session.translations[id]?.text(session.state.preferences.translationVariant) == nil
        }
    }

    private func authorizeAutomatic(_ cloud: CloudLibraryClient, owner: String) async throws {
        let auth = try CloudJSON.decode(await cloud.data(path: "/api/auth/session", ownerID: owner))
        guard auth["user"]["id"].string == owner else { throw LibraryError.invalid(L("账号已变化，请重新打开自己的书房。")) }
        guard auth["billing"]["enabled"] != .bool(true) || auth["billing"]["usagePolicy"].string == "beta" else {
            throw LibraryError.invalid(L("此账号需要确认翻译所用的阅读点。"))
        }
        guard try await cloud.accountPrivacy(ownerID: owner).permitsReadingAI else {
            throw CloudRequestError(status: 428, message: "")
        }
    }

    private func validateAutomatic(_ marker: UUID, _ session: ReaderSession, _ identity: CloudBookIdentity,
                                   _ language: ReadingLanguage) throws {
        try Task.checkCancellation()
        guard marker == automaticGeneration, foreground, automaticEnabled, session.book.cloud == identity,
              session.translationSettings.targetLanguage == language, session.state.preferences.viewMode != .source else { throw CancellationError() }
    }

    private enum AutomaticOutcome: Sendable {
        case result(String, CloudJSON)
        case failure(String, String, blocked: Bool)
    }

    @discardableResult
    private func translateAutomatic(_ ids: [String], originals: [String: String], marker: UUID, identity: CloudBookIdentity,
                                    language: ReadingLanguage, session: ReaderSession, cloud: CloudLibraryClient, library: OfflineLibrary?) async -> Bool {
        // Keep both slots available to this page as each result is returned.
        // A second window cannot use them until this one has drained.
        let remaining = ids.filter { automaticAttempted.insert($0).inserted }
        var iterator = remaining.makeIterator()
        return await withTaskGroup(of: AutomaticOutcome.self, returning: Bool.self) { tasks in
            let pending = library != nil
            @MainActor func enqueue() {
                guard let id = iterator.next() else { return }
                if pending { automaticPending.insert(id) }
                tasks.addTask { await Self.requestAutomatic(id, identity: identity, language: language, cloud: cloud) }
            }
            enqueue(); enqueue()
            for await outcome in tasks {
                guard (try? validateAutomatic(marker, session, identity, language)) != nil else { tasks.cancelAll(); return false }
                switch outcome {
                case .result(let id, let row):
                    automaticPending.remove(id)
                    enqueue()
                    if let source = originals[id], row["original"].string == source,
                       let translation = ReadingTranslation(row, targetLanguage: language),
                       translation.text(session.state.preferences.translationVariant) != nil {
                        session.updateTranslations([id: translation])
                        automaticArrivals.insert(id)
                        if let library { try? await library.cacheCloudPassages([row], bookID: session.book.id, targetLanguage: language) }
                    } else if library == nil {
                        session.applyChapterTitle(row, targetLanguage: language)
                    }
                case .failure(let id, let message, let blocked):
                    automaticPending.remove(id)
                    if pending || blocked { self.error = message }
                    if blocked {
                        automaticPending.subtract(remaining)
                        tasks.cancelAll()
                        return false
                    }
                    enqueue()
                }
            }
            return true
        }
    }

    private nonisolated static func requestAutomatic(_ id: String, identity: CloudBookIdentity, language: ReadingLanguage,
                                                     cloud: CloudLibraryClient) async -> AutomaticOutcome {
        // The same scoped identifier survives transient admission failures and
        // page turns, so an uncertain network response never needs a new intent.
        let key = [identity.ownerID, identity.bookID, identity.contentVersion, language.rawValue, id].joined(separator: "\u{0}")
        let requestID = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        do {
            let response: CloudJSON
            do {
                response = try await cloud.translateReadingUnit(bookID: identity.bookID, contentVersion: identity.contentVersion,
                    passageID: id, targetLanguage: language, ownerID: identity.ownerID, requestID: requestID)
            } catch let issue as CloudRequestError where issue.status == 429 || issue.status == 409 && issue.messageID == "translation_busy" {
                try await Task.sleep(for: .seconds(min(5, max(1, issue.retryAfter ?? 1))))
                response = try await cloud.translateReadingUnit(bookID: identity.bookID, contentVersion: identity.contentVersion,
                    passageID: id, targetLanguage: language, ownerID: identity.ownerID, requestID: requestID)
            }
            return .result(id, response)
        } catch {
            return .failure(id, error.localizedDescription, blocked: [401, 402, 403, 428].contains((error as? CloudRequestError)?.status ?? 0))
        }
    }

    func refresh(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?) async {
        guard !session.packageVerificationPending, session.packageVerificationError == nil else { return }
        let marker = UUID(); refreshID = marker
        refreshing = true
        defer { if refreshID == marker { refreshing = false } }
        let language = session.translationSettings.targetLanguage
        if let library, let cached = try? await library.readingTranslations(bookID: session.book.id, targetLanguage: language) {
            guard !Task.isCancelled, marker == refreshID, language == session.translationSettings.targetLanguage else { return }
            session.updateTranslations(cached)
            if let data = try? await library.pendingReadingTranslation(bookID: session.book.id, targetLanguage: language),
               let saved = try? JSONDecoder().decode(ReaderTranslationRun.self, from: data),
               (try? Self.validate(saved, session: session)) != nil {
                session.updateTranslations(Self.translations(saved.completed, targetLanguage: language))
            }
        }
        guard session.state.preferences.viewMode != .source, let identity = session.book.cloud, let cloud else { return }
        loading = true; error = nil
        defer { if refreshID == marker { loading = false } }
        do {
            for chapter in session.book.chapters.dropFirst(session.chapterIndex).prefix(2) where !chapter.passages.isEmpty {
                let value = try await cloud.readingChapter(bookID: identity.bookID, chapterID: chapter.id, contentVersion: identity.contentVersion, ownerID: identity.ownerID, targetLanguage: language)
                try Task.checkCancellation()
                guard marker == refreshID, language == session.translationSettings.targetLanguage else { return }
                let rows = try Self.validatedRows(value, chapter: chapter, identity: identity)
                session.updateTranslations(Self.translations(rows, targetLanguage: language))
                if let library, !running { try await library.cacheCloudPassages(rows.filter { !$0["translations"].object.isEmpty }, bookID: session.book.id, targetLanguage: language) }
            }
        } catch is CancellationError { }
        catch { if marker == refreshID { self.error = L("暂时无法更新译文，已保留原文与此设备上的译文。\n") + error.localizedDescription } }
    }

    static func validatedRows(_ value: CloudJSON, chapter: BookChapter, identity: CloudBookIdentity) throws -> [CloudJSON] {
        guard value["bookId"].string == identity.bookID, value["contentVersion"].string == identity.contentVersion,
              value["chapterId"].string == chapter.id else { throw LibraryError.invalid(L("章节版本已变化，请重新同步书房。")) }
        let source = Dictionary(uniqueKeysWithValues: chapter.passages.map { ($0.id, $0.text) })
        let rows = value["sections"].array.flatMap { $0["paragraphs"].array }
        var ids = Set<String>()
        for row in rows {
            guard let id = row["id"].string, ids.insert(id).inserted, source[id] == row["original"].string else { throw LibraryError.invalid(L("译文无法对应这份原文，尚未显示。")) }
        }
        guard ids == Set(source.keys) else { throw LibraryError.invalid(L("章节尚未完整返回，已保留本机内容。")) }
        return rows
    }
    static func translations(_ rows: [CloudJSON], targetLanguage: ReadingLanguage = .zh) -> [String: ReadingTranslation] {
        var result: [String: ReadingTranslation] = [:]
        for row in rows { if let id = row["id"].string, let translation = ReadingTranslation(row, targetLanguage: targetLanguage) { result[id] = translation } }
        return result
    }

    func prepare(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?, scope: ReadingTranslationScope = .currentAndNext, page: ReaderVisiblePage? = nil) async {
        proposed = nil; proposedPage = nil
        guard !session.packageVerificationPending, session.packageVerificationError == nil else { error = L("书籍文件正在校验，请稍后重试。"); return }
        guard (scope != .page && scope != .following) || page?.isCurrent(session) == true else { error = L("当前页范围尚未确定，请等书页排版完成后重试。"); return }
        guard !running, !loading, let identity = session.book.cloud, let cloud, let library else { error = L("请先登录并同步这本书，再准备译文。"); return }
        let languages = session.translationSettings, language = languages.targetLanguage
        guard languages.isValid(detected: session.detectedSourceLanguage) else { error = session.detectedSourceLanguage == nil ? L("暂时无法识别当前原文语言，尚未提交翻译。") : L("原文与目标语言相同，请修改目标语言。"); return }
        let chapterIndex = session.chapterIndex, navigation = session.navigationID, marker = generation
        let passageID = session.currentAnchor?.passageID
        error = nil; loading = true
        defer { if generation == marker { loading = false } }
        func validatePreparation() throws {
            try Task.checkCancellation()
            guard marker == generation, identity == session.book.cloud, navigation == session.navigationID, chapterIndex == session.chapterIndex, languages == session.translationSettings,
                  (scope != .page && scope != .following) || page?.isCurrent(session) == true else { throw LibraryError.invalid(L("书页或翻译设置已变化，请从当前页重新准备译文。")) }
        }
        do {
            guard await cloud.activeAccount()?.id == identity.ownerID else { throw LibraryError.invalid(L("账号已变化，请重新打开书房。")) }
            try validatePreparation()
            let data = try await library.pendingReadingTranslation(bookID: session.book.id, targetLanguage: language)
            try validatePreparation()
            let previous = try data.map { try JSONDecoder().decode(ReaderTranslationRun.self, from: $0) }
            let matchingPrevious = previous.flatMap { Self.matchesTranslationScope($0, session: session) ? $0 : nil }
            if let matchingPrevious { try Self.validate(matchingPrevious, session: session) }
            var excluded = Set<String>()
            if scope == .following, let page {
                let (interrupted, verified) = try await reconcileInterruptedTranslations(
                    previous, session: session, cloud: cloud, library: library, visiblePassageIDs: page.passageIDs, validate: validatePreparation
                )
                if previous != nil {
                    if let matchingPrevious {
                        try await library.cacheCloudPassages(matchingPrevious.completed, bookID: session.book.id, targetLanguage: language)
                        try validatePreparation()
                    }
                    guard try await library.replacePendingReadingTranslation(data, with: nil, bookID: session.book.id, targetLanguage: language) else { throw CancellationError() }
                    try validatePreparation()
                }
                session.updateTranslations(Self.translations((matchingPrevious?.completed ?? []) + verified, targetLanguage: language))
                if !page.isCurrent(session) {
                    continueFollowing()
                    return
                }
                if retryInterrupted {
                    retryInterrupted = false
                    if var retry = interrupted.first(where: { run in
                        run.pending.map { page.passageIDs.contains($0.passageID) } == true
                    }) {
                        retry.recoverPendingOnly = true
                        proposed = retry
                        return
                    }
                }
                excluded = Set(interrupted.compactMap { $0.pending?.passageID })
                visibleTranslationNeedsCheck = page.passageIDs.contains(where: excluded.contains)
            } else if var saved = matchingPrevious {
                let samePage = scope != .page || saved.plan.visiblePassageIDs == page?.passageIDs
                saved.recoverPendingOnly = nil
                if saved.pending != nil || (saved.next > 0 && saved.plan.chapterIDs.contains(session.chapter.id) && saved.plan.scope == scope && samePage) {
                    if saved.pending != nil, scope == .page,
                       saved.plan.scope != .page || !samePage || saved.plan.chapterIDs != [page?.chapterID ?? ""] {
                        saved.recoverPendingOnly = true
                    }
                    if scope == .page && saved.pending == nil { proposedPage = page }
                    proposed = saved; return
                }
                // A new explicit request replaces only unsubmitted work.
                try await library.cacheCloudPassages(saved.completed, bookID: session.book.id, targetLanguage: language)
                try validatePreparation()
                session.updateTranslations(Self.translations(saved.completed, targetLanguage: language))
                guard try await library.replacePendingReadingTranslation(data, with: nil, bookID: session.book.id, targetLanguage: language) else { throw CancellationError() }
                try validatePreparation()
            } else if let previous {
                _ = try await reconcileInterruptedTranslations(previous, session: session, cloud: cloud, library: library, visiblePassageIDs: [], validate: validatePreparation)
                guard try await library.replacePendingReadingTranslation(data, with: nil, bookID: session.book.id, targetLanguage: language) else { throw CancellationError() }
                try validatePreparation()
            }
            if scope != .following {
                let interrupted = try await Self.interruptedTranslations(bookID: session.book.id, library: library, language: language)
                try validatePreparation()
                if var retry = interrupted.first(where: { run in
                    guard Self.matchesTranslationScope(run, session: session), let pending = run.pending else { return false }
                    switch scope {
                    case .page: return page?.passageIDs.contains(pending.passageID) == true
                    case .passage: return pending.passageID == passageID
                    case .chapter: return session.chapter.passages.contains { $0.id == pending.passageID }
                    case .currentAndNext:
                        return session.book.chapters.dropFirst(chapterIndex).prefix(2).contains { chapter in
                            chapter.passages.contains { $0.id == pending.passageID }
                        }
                    case .following: return false
                    }
                }) {
                    try Self.validate(retry, session: session)
                    retry.recoverPendingOnly = true
                    proposed = retry
                    return
                }
            }
            try validatePreparation()
            let plan = try ReadingTranslationPlan.make(book: session.book, chapterIndex: chapterIndex, translations: session.translations, scope: scope, passageID: passageID, languages: languages, visiblePassageIDs: (scope == .page || scope == .following) ? page?.passageIDs : nil, excludingPassageIDs: excluded)
            guard !plan.passageIDs.isEmpty else {
                status = scope == .passage ? L("当前段的双译已准备好。") : L("本次范围的双译已准备好。")
                return
            }
            proposedPage = (scope == .page || scope == .following) ? page : nil
            proposed = ReaderTranslationRun(plan: plan)
        } catch { if generation == marker && !Task.isCancelled { self.error = error.localizedDescription } }
    }
    static func interruptedTranslations(bookID: String, library: OfflineLibrary, language: ReadingLanguage) async throws -> [ReaderTranslationRun] {
        guard let data = try await library.pendingReadingTranslation(bookID: bookID, targetLanguage: language, journal: .interrupted) else { return [] }
        return try JSONDecoder().decode([ReaderTranslationRun].self, from: data)
    }

    private func retireInterruptedTranslation(_ requestID: String, bookID: String, library: OfflineLibrary, language: ReadingLanguage, validate: () throws -> Void) async throws {
        guard let original = try await library.pendingReadingTranslation(bookID: bookID, targetLanguage: language, journal: .interrupted) else { return }
        var interrupted = try JSONDecoder().decode([ReaderTranslationRun].self, from: original)
        try validate()
        guard let index = interrupted.firstIndex(where: { $0.pending?.id == requestID }) else { return }
        interrupted.remove(at: index)
        let data = interrupted.isEmpty ? nil : try JSONEncoder().encode(interrupted)
        guard try await library.replacePendingReadingTranslation(original, with: data, bookID: bookID, targetLanguage: language, journal: .interrupted) else { throw CancellationError() }
        try validate()
    }

    private func reconcileInterruptedTranslations(
        _ previous: ReaderTranslationRun?, session: ReaderSession, cloud: CloudLibraryClient,
        library: OfflineLibrary, visiblePassageIDs: [String], validate: @MainActor () throws -> Void
    ) async throws -> ([ReaderTranslationRun], [CloudJSON]) {
        let language = session.translationSettings.targetLanguage
        let bookID = session.book.id
        let original = try await library.pendingReadingTranslation(bookID: bookID, targetLanguage: language, journal: .interrupted)
        var interrupted = try original.map { try JSONDecoder().decode([ReaderTranslationRun].self, from: $0) } ?? []
        try validate()
        let recorded = interrupted.count
        if var previous {
            if Self.matchesTranslationScope(previous, session: session) { previous.completed = [] }
            if (previous.pending != nil || !previous.completed.isEmpty), !interrupted.contains(where: {
                $0.plan == previous.plan && $0.next == previous.next && $0.pending?.id == previous.pending?.id
            }) {
                interrupted.append(previous)
            }
        }
        let compatible = interrupted.filter { Self.matchesTranslationScope($0, session: session) }
        for run in compatible { try Self.validate(run, session: session) }
        // A missing result does not prove provider cancellation. Only check
        // stored output automatically, then hold the old intent apart from new windows.
        let pending = compatible.compactMap(\.pending)
        let unmetered = try pending.filter { try CloudJSON.decode($0.body)["billing"].object.isEmpty }
        let unmeteredIDs = Set(unmetered.map(\.id))
        var resolved = Set(unmetered.filter { Self.hasCompleteTranslation(session.translations[$0.passageID]) }.map(\.id))
        let unresolved = pending.filter {
            !Self.hasCompleteTranslation(session.translations[$0.passageID])
                && (unmeteredIDs.contains($0.id) || visiblePassageIDs.contains($0.passageID))
        }
        var verified: [CloudJSON] = []
        if let identity = session.book.cloud,
           let lookup = unresolved.first(where: { $0.id == previous?.pending?.id || visiblePassageIDs.contains($0.passageID) }),
           let chapter = session.book.chapters.first(where: { $0.passages.contains { $0.id == lookup.passageID } }),
           let value = try? await cloud.readingChapter(bookID: identity.bookID, chapterID: chapter.id, contentVersion: identity.contentVersion, ownerID: identity.ownerID, targetLanguage: language) {
            try validate()
            let rows = try Self.validatedRows(value, chapter: chapter, identity: identity)
            let wanted = Set(unresolved.map(\.passageID))
            verified = rows.filter { row in
                guard let id = row["id"].string, wanted.contains(id) else { return false }
                return Self.hasCompleteTranslation(ReadingTranslation(row, targetLanguage: language))
            }
            let verifiedIDs = Set(verified.compactMap { $0["id"].string })
            resolved.formUnion(unmetered.filter { verifiedIDs.contains($0.passageID) }.map(\.id))
            try await library.cacheCloudPassages(verified, bookID: bookID, targetLanguage: language)
        }
        try validate()
        let recovered = compatible.flatMap(\.completed)
        if !recovered.isEmpty {
            try await library.cacheCloudPassages(recovered, bookID: bookID, targetLanguage: language)
            try validate()
            verified.insert(contentsOf: recovered, at: 0)
        }
        let beforeRemoval = interrupted.count
        interrupted.removeAll { run in
            run.pending.map { resolved.contains($0.id) } == true
                || (run.pending == nil && Self.matchesTranslationScope(run, session: session))
        }
        if interrupted.count != beforeRemoval || interrupted.count != recorded {
            let data = interrupted.isEmpty ? nil : try JSONEncoder().encode(interrupted)
            guard try await library.replacePendingReadingTranslation(original, with: data, bookID: bookID, targetLanguage: language, journal: .interrupted) else { throw CancellationError() }
            try validate()
        }
        return (interrupted.filter { Self.matchesTranslationScope($0, session: session) }, verified)
    }

    private static func hasCompleteTranslation(_ translation: ReadingTranslation?) -> Bool {
        translation?.text(.literal) != nil && translation?.text(.interpretive) != nil
    }

    private static func matchesTranslationScope(_ run: ReaderTranslationRun, session: ReaderSession) -> Bool {
        guard let identity = session.book.cloud else { return false }
        return run.plan.ownerID == identity.ownerID && run.plan.bookID == identity.bookID && run.plan.contentVersion == identity.contentVersion
            && (run.plan.targetLanguage ?? .zh) == session.translationSettings.targetLanguage
            && (run.plan.sourceLanguage == nil || run.plan.sourceLanguage == session.translationSettings.resolvedSource(detected: session.detectedSourceLanguage))
    }

    private func continueFollowing() {
        guard isFollowing else { return }
        followNavigationID = nil
        followingContinuation = UUID()
    }

    static func validate(_ run: ReaderTranslationRun, session: ReaderSession) throws {
        guard (run.plan.targetLanguage ?? .zh) == session.translationSettings.targetLanguage,
              run.plan.sourceLanguage == nil || run.plan.sourceLanguage == session.translationSettings.resolvedSource(detected: session.detectedSourceLanguage),
              let identity = session.book.cloud, run.plan.ownerID == identity.ownerID, run.plan.bookID == identity.bookID,
              run.plan.contentVersion == identity.contentVersion, (0...run.plan.passageIDs.count).contains(run.next),
              run.plan.passageIDs.count <= 100, (1...2).contains(run.plan.chapterIDs.count),
              let start = session.book.chapters.firstIndex(where: { $0.id == run.plan.chapterIDs.first }),
              Array(session.book.chapters.dropFirst(start).prefix(run.plan.chapterIDs.count)).map(\.id) == run.plan.chapterIDs else {
            throw LibraryError.invalid(L("预译恢复记录与这本书不一致，尚未提交。"))
        }
        guard run.plan.scope != .passage || (run.plan.chapterIDs.count == 1 && run.plan.passageIDs.count <= 1),
              run.plan.scope != .chapter || run.plan.chapterIDs.count == 1,
              run.plan.scope != .page || run.plan.chapterIDs.count == 1,
              run.plan.scope != .following || (run.plan.chapterIDs.count == 1 && run.plan.passageIDs.count <= 12) else {
            throw LibraryError.invalid(L("预译恢复记录超过了确认的范围，尚未提交。"))
        }
        let ids = Set(session.book.chapters.filter { run.plan.chapterIDs.contains($0.id) }.flatMap(\.passages).map(\.id))
        guard Set(run.plan.passageIDs).count == run.plan.passageIDs.count, Set(run.plan.passageIDs).isSubset(of: ids),
              run.completed.allSatisfy({ ids.contains($0["id"].string ?? "") }) else { throw LibraryError.invalid(L("预译范围无法核对。")) }
        if run.plan.scope == .page {
            guard let visible = run.plan.visiblePassageIDs, !visible.isEmpty, visible.count <= 100,
                  Set(visible).count == visible.count else { throw LibraryError.invalid(L("当前页恢复记录缺少原始确认范围。")) }
            let source = session.book.chapters[start].passages
            let selected = Set(visible), pending = Set(run.plan.passageIDs)
            let eligible = source.filter { selected.contains($0.id) && ReadingTranslationPlan.isPageText($0, in: session.book) }
            let completed = Set(run.plan.passageIDs.prefix(run.next))
            guard eligible.map(\.id) == visible, pending.isSubset(of: selected),
                  eligible.filter({ pending.contains($0.id) }).map(\.id) == run.plan.passageIDs,
                  Set(run.completed.compactMap { $0["id"].string }).count == run.completed.count,
                  run.completed.allSatisfy({ row in completed.contains(row["id"].string ?? "") && source.first(where: { $0.id == row["id"].string })?.text == row["original"].string }) else {
                throw LibraryError.invalid(L("当前页恢复记录超过了确认的原文范围。"))
            }
        }
        if run.plan.scope == .following {
            guard let visible = run.plan.visiblePassageIDs, !visible.isEmpty else { throw LibraryError.invalid(L("随读恢复记录缺少可核对的当前页。")) }
            let windowIDs = try ReadingTranslationPlan.followingWindow(book: session.book, chapterIndex: start, visiblePassageIDs: visible).map(\.id)
            let pendingIDs = Set(run.plan.passageIDs), completedIDs = Set(run.plan.passageIDs.prefix(run.next))
            let originals = Dictionary(uniqueKeysWithValues: session.book.chapters[start].passages.map { ($0.id, $0.text) })
            guard windowIDs.filter({ pendingIDs.contains($0) }) == run.plan.passageIDs,
                  Set(run.completed.compactMap { $0["id"].string }).count == run.completed.count,
                  run.completed.allSatisfy({ completedIDs.contains($0["id"].string ?? "") && originals[$0["id"].string ?? ""] == $0["original"].string }) else {
                throw LibraryError.invalid(L("随读恢复记录超过了原先可见页及紧邻两段，尚未提交。"))
            }
        }
        if let pending = run.pending {
            guard run.next < run.plan.passageIDs.count, pending.ownerID == identity.ownerID,
                  pending.passageID == run.plan.passageIDs[run.next], pending.action == "translation",
                  pending.path == "/api/library/books/" + CloudJSON.component(identity.bookID) + "/translate",
                  let body = try? CloudJSON.decode(pending.body), body["id"].string == pending.id,
                  body["passageId"].string == pending.passageID, body["contentVersion"].string == identity.contentVersion,
                  (body["targetLanguage"].string ?? "zh") == (run.plan.targetLanguage ?? .zh).rawValue,
                  run.plan.sourceLanguage == nil || body["sourceLanguage"].string == run.plan.sourceLanguage?.rawValue else { throw LibraryError.invalid(L("未完成的预译请求无法核对，尚未重试。")) }
        }
    }
    func confirm(_ run: ReaderTranslationRun, session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?) {
        guard !session.packageVerificationPending, session.packageVerificationError == nil else { error = L("书籍文件正在校验，请稍后重试。"); return }
        guard !running, foreground, session.state.preferences.viewMode != .source, let cloud, let library else { return }
        if (run.plan.scope == .page || run.plan.scope == .following), run.pending == nil {
            guard let proposedPage, proposedPage.isCurrent(session), proposedPage.passageIDs == run.plan.visiblePassageIDs else {
                proposed = nil; self.proposedPage = nil; error = L("书页已变化，请从当前页重新准备译文。"); return
            }
        }
        guard run.pending != nil || run.plan.chapterIDs.contains(session.chapter.id) else { proposed = nil; error = L("已切换章节，请从当前章重新准备译文。"); return }
        let pageAtConfirmation = proposedPage
        proposed = nil; proposedPage = nil; running = true; error = nil; activeChapterIDs = run.plan.chapterIDs
        completedCount = run.next; totalCount = run.next + run.remainingParagraphCount
        let marker = UUID(); generation = marker; taskID = marker
        task = Task { await execute(run, page: pageAtConfirmation, session: session, cloud: cloud, library: library, marker: marker) }
    }

    /// The language selection is explicit even if the settings sheet is covering the page.
    func armFollowing(_ session: ReaderSession, retry: Bool = false) {
        cancelAutomatic(disarm: true)
        stop()
        guard session.book.cloud != nil, session.state.preferences.viewMode != .source,
              session.translationSettings.isValid(detected: session.detectedSourceLanguage) else { return }
        session.setFollowingTranslationEnabled(true)
        error = nil; status = nil; retryInterrupted = retry
        if foreground { restoreFollowing(session) }
    }

    private func restoreFollowing(_ session: ReaderSession) {
        isFollowing = true
        followSession = ObjectIdentifier(session); followIdentity = session.book.cloud
        followSourceVersion = session.book.sourceVersion; followLanguages = session.translationSettings
    }

    /// Called only by the explicit switch; a display change cannot opt the book in.
    func startFollowing(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?, page: ReaderVisiblePage?, userNavigationID: UUID) async {
        guard foreground, page?.isCurrent(session) == true, session.state.preferences.viewMode != .source else {
            error = L("请先选择译文或对照，并等当前页稳定后开启。"); return
        }
        armFollowing(session)
        await follow(session, cloud: cloud, library: library, page: page, userNavigationID: userNavigationID)
    }

    /// userNavigationID changes only on navigation. Ordinary translation reflow
    /// does not get a new budget. Explicit recovery may resume that same window once.
    func follow(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?, page: ReaderVisiblePage?, userNavigationID: UUID) async {
        guard foreground, let page, page.isCurrent(session), let cloud, let library,
              session.state.preferences.viewMode != .source, !session.packageVerificationPending,
              session.packageVerificationError == nil else { return }
        if !isFollowing, (!running || task?.isCancelled == true), proposed == nil, session.followingTranslationEnabled { restoreFollowing(session) }
        guard isFollowing else { return }
        guard followSession == ObjectIdentifier(session), followIdentity == session.book.cloud,
              followSourceVersion == session.book.sourceVersion, followLanguages == session.translationSettings else { stop(); return }
        guard followNavigationID != userNavigationID, revokedNavigationID != userNavigationID, !loading, !refreshing else { return }
        let observedGeneration = generation
        // A quick run of successive page turns should not submit each transient page.
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        guard observedGeneration == generation, foreground, isFollowing, !loading, !refreshing, page.isCurrent(session) else { return }
        let marker = UUID(); generation = marker
        visibleCheckTask?.cancel()
        let previous = task; previous?.cancel()
        await previous?.value
        guard generation == marker, isFollowing, foreground, !loading, !refreshing, page.isCurrent(session) else { return }
        followNavigationID = userNavigationID; revokedNavigationID = nil
        await prepare(session, cloud: cloud, library: library, scope: .following, page: page)
        guard generation == marker, isFollowing else { return }
        let run = proposed
        if let run {
            confirm(run, session: session, cloud: cloud, library: library)
        } else if followNavigationID == userNavigationID && !page.isCurrent(session) {
            continueFollowing()
        }
        if visibleTranslationNeedsCheck, error == nil, run?.recoverPendingOnly != true, page.isCurrent(session) {
            recheckVisibleTranslations(session, cloud: cloud, library: library, passageIDs: page.passageIDs, generation: generation)
        }
    }

    private func recheckVisibleTranslations(
        _ session: ReaderSession, cloud: CloudLibraryClient, library: OfflineLibrary, passageIDs: [String], generation: UUID
    ) {
        let navigation = session.navigationID
        let language = session.translationSettings.targetLanguage
        visibleCheckTask = Task { @MainActor [weak self] in
            // A quick return may beat the server commit. Recheck stored results
            // for this viewport and keep unresolved intents out of generation.
            for delay in [Duration.milliseconds(500), .seconds(1), .seconds(2)] {
                do {
                    try await Task.sleep(for: delay)
                    guard let self, self.visibleTranslationNeedsCheck else { return }
                    @MainActor func validate() throws {
                        try Task.checkCancellation()
                        guard self.generation == generation, self.isFollowing, self.foreground,
                              session.navigationID == navigation, session.state.preferences.viewMode != .source,
                              self.followIdentity == session.book.cloud, self.followSourceVersion == session.book.sourceVersion,
                              self.followLanguages == session.translationSettings,
                              !session.packageVerificationPending, session.packageVerificationError == nil else { throw CancellationError() }
                    }
                    try validate()
                    let (interrupted, rows) = try await self.reconcileInterruptedTranslations(
                        nil, session: session, cloud: cloud, library: library, visiblePassageIDs: passageIDs, validate: validate
                    )
                    try validate()
                    session.updateTranslations(Self.translations(rows, targetLanguage: language))
                    let visiblePendingIDs = interrupted.compactMap { $0.pending?.passageID }.filter { passageIDs.contains($0) }
                    self.visibleTranslationNeedsCheck = !visiblePendingIDs.isEmpty
                    // The saved text may be available while a billed receipt is still pending.
                    if visiblePendingIDs.allSatisfy({ Self.hasCompleteTranslation(session.translations[$0]) }) { return }
                } catch is CancellationError {
                    return
                } catch {
                    // The original intent remains available for explicit recovery.
                }
            }
        }
    }

    func translationSettingsChanged(_ session: ReaderSession) {
        // A language shortcut both switches the target and expressly arms
        // following. This notification must only revoke old-language work.
        if isFollowing, followLanguages == session.translationSettings { return }
        stop()
        cancelAutomatic()
        automaticArrivals = []
        automaticAttempted = []
    }

    func stopFollowing(_ session: ReaderSession) {
        session.setFollowingTranslationEnabled(false)
        stop()
    }
    func stop() {
        generation = UUID(); isFollowing = false; followNavigationID = nil; revokedNavigationID = nil; proposed = nil; proposedPage = nil
        retryInterrupted = false; visibleTranslationNeedsCheck = false
        task?.cancel(); visibleCheckTask?.cancel()
        if loading { loading = false }
        if running { status = L("已停止后续翻译，当前请求的停止结果待核对。") }
    }
    func setForeground(_ active: Bool) { foreground = active; if !active { stop(); cancelAutomatic() } }

    /// The user's drag/turn invalidates the old window immediately, before a
    /// settled replacement page exists. Keep only the explicit switch/identity.
    func suspendForUserNavigation() {
        cancelAutomatic()
        guard isFollowing else { if running { stop() }; return }
        generation = UUID(); revokedNavigationID = followNavigationID ?? revokedNavigationID; followNavigationID = nil
        task?.cancel(); visibleCheckTask?.cancel(); proposed = nil; proposedPage = nil; loading = false; visibleTranslationNeedsCheck = false
        status = L("旧范围翻译已停止，等待新的当前页。")
    }

    func enteredChapter(_ id: String) {
        guard !activeChapterIDs.contains(id) else { return }
        if isFollowing { suspendForUserNavigation() }
        else if running { stop() }
    }

    private func execute(_ saved: ReaderTranslationRun, page: ReaderVisiblePage?, session: ReaderSession, cloud: CloudLibraryClient, library: OfflineLibrary, marker: UUID) async {
        var run = saved
        let recoverPendingOnly = saved.recoverPendingOnly == true
        var pageSubmissionStarted = saved.pending != nil
        // Only this execution can prove a newly prepared intent has never
        // entered perform. A recovered pending request is always uncertain.
        var freshlyPreparedIntentID: String?
        let language = run.plan.targetLanguage ?? .zh
        let worker = ReaderCloudTools()
        let identity = session.book.cloud, sourceVersion = session.book.sourceVersion, original = session.original
        let languages = session.translationSettings, navigation = session.navigationID, localBookID = session.book.id
        defer { if taskID == marker { running = false; task = nil; taskID = nil } }
        func validateExecution() throws {
            try Task.checkCancellation()
            guard generation == marker, foreground, identity == session.book.cloud,
                  sourceVersion == session.book.sourceVersion, original == session.original,
                  languages == session.translationSettings, navigation == session.navigationID,
                  session.state.preferences.viewMode != .source else { throw CancellationError() }
        }
        func persist() async throws {
            try validateExecution()
            try await library.savePendingReadingTranslation(JSONEncoder().encode(run), bookID: localBookID, targetLanguage: language)
            try validateExecution()
        }
        func flush() async throws {
            guard !run.completed.isEmpty else { return }
            try validateExecution()
            try await library.cacheCloudPassages(run.completed, bookID: session.book.id, targetLanguage: language)
            try validateExecution()
            run.completed = []; try await persist()
        }
        do {
            try validateExecution()
            try Self.validate(run, session: session)
            try await persist()
            try validateExecution()
            session.updateTranslations(Self.translations(run.completed, targetLanguage: language))
            try await flush()
            while run.next < run.plan.passageIDs.count {
                try validateExecution()
                guard foreground, language == session.translationSettings.targetLanguage, session.state.preferences.viewMode != .source, (run.plan.chapterIDs.contains(session.chapter.id) || run.pending != nil),
                      await cloud.activeAccount()?.id == run.plan.ownerID else { throw CancellationError() }
                if (run.plan.scope == .page || run.plan.scope == .following), !pageSubmissionStarted, page?.isCurrent(session) != true {
                    throw LibraryError.invalid(L("书页已变化，本页翻译尚未提交，请重新准备。"))
                }
                try validateExecution()
                let id = run.plan.passageIDs[run.next]
                guard let chapter = session.book.chapters.first(where: { $0.passages.contains { $0.id == id } }),
                      let passage = chapter.passages.first(where: { $0.id == id }) else { throw LibraryError.invalid(L("原文段落已变化，预译已停止。")) }
                if run.plan.scope == .following { try ReadingTranslationPlan.validateFollowingContext(book: session.book, passageID: id) }
                if run.pending == nil {
                    if (run.plan.scope == .page || run.plan.scope == .following), let existing = session.translations[id],
                       existing.original != passage.text || (existing.text(.literal) != nil) != (existing.text(.interpretive) != nil) {
                        throw LibraryError.invalid(L("原文或已有译文已变化，本页翻译已停止，未覆盖已有内容。"))
                    }
                    // Refresh may have brought a complete result from another device.
                    if let existing = session.translations[id], existing.original == passage.text,
                       existing.text(.literal) != nil, existing.text(.interpretive) != nil {
                        run.next += 1; completedCount = run.next; try await persist(); continue
                    }
                    await worker.prepare("translation", session: session, cloud: cloud,
                        selection: SelectedQuote(anchor: ReadingAnchor(chapterID: chapter.id, passageID: id), text: passage.text))
                    try validateExecution()
                    guard let intent = worker.consent else { throw LibraryError.invalid(worker.error ?? L("预译暂时无法开始。")) }
                    freshlyPreparedIntentID = intent.id
                    run.pending = intent
                    try await persist() // Durable idempotency key before the first submission.
                }
                try Task.checkCancellation()
                guard let intent = run.pending else { break }
                if (run.plan.scope == .page || run.plan.scope == .following), !pageSubmissionStarted, page?.isCurrent(session) != true {
                    throw LibraryError.invalid(L("书页已变化，本页翻译尚未提交，请重新准备。"))
                }
                try Task.checkCancellation()
                pageSubmissionStarted = true
                status = recoverPendingOnly ? L("正在核对上次未确认的一段") : L("正在翻译第 \(run.next + 1) 段，共 \(run.plan.passageIDs.count) 段")
                freshlyPreparedIntentID = nil
                await worker.perform(intent, cloud: cloud)
                try validateExecution()
                guard let result = worker.completedTranslation else {
                    // Only a scoped terminal billing receipt can retire a durable
                    // request. Authentication/rate-limit failures during recovery say
                    // nothing about whether an earlier submission executed.
                    if worker.generationTerminalStatus != nil && !Task.isCancelled {
                        if recoverPendingOnly {
                            try await retireInterruptedTranslation(intent.id, bookID: localBookID, library: library, language: language, validate: validateExecution)
                        }
                        run.pending = nil
                        try await persist()
                    }
                    throw LibraryError.invalid(worker.error ?? L("已停止后续预译；当前请求的结果仍可恢复核对。"))
                }
                guard result["id"].string == id, result["original"].string == passage.text,
                      let translated = ReadingTranslation(result, targetLanguage: language), translated.text(.literal) != nil, translated.text(.interpretive) != nil else {
                    throw LibraryError.invalid(L("译文结果无法对应原文，已保留请求供核对。"))
                }
                try validateExecution()
                run.completed.append(result); run.pending = nil; run.next += 1
                try await persist() // Completed results survive even before a cache batch flush.
                try validateExecution()
                completedCount = run.next
                session.updateTranslations([id: translated])
                if recoverPendingOnly {
                    run.recoverPendingOnly = nil
                    try await flush()
                    try await retireInterruptedTranslation(intent.id, bookID: localBookID, library: library, language: language, validate: validateExecution)
                    if isFollowing || run.next == run.plan.passageIDs.count {
                        try await library.savePendingReadingTranslation(nil, bookID: session.book.id, targetLanguage: language)
                        try validateExecution()
                    } else { try await persist() }
                    status = L("上次翻译已核对。")
                    continueFollowing()
                    return
                }
                if run.completed.count >= 4 { try await flush() }
                if !run.plan.chapterIDs.contains(session.chapter.id) {
                    try await flush()
                    try await library.savePendingReadingTranslation(nil, bookID: session.book.id, targetLanguage: language)
                    status = L("上次请求已核对，可以准备当前章与下一章。")
                    return
                }
            }
            try await flush()
            try await library.savePendingReadingTranslation(nil, bookID: session.book.id, targetLanguage: language)
            try validateExecution()
            status = saved.plan.scope == .following ? L("当前页及紧邻范围已准备好，等待你继续阅读。") : L("本次译文已准备好。")
        } catch {
            if let freshlyPreparedIntentID, run.pending?.id == freshlyPreparedIntentID {
                // Package validation also checks cancellation. Finish this
                // required local retirement in an uncancelled child operation.
                run.pending = nil
                do {
                    let data = try JSONEncoder().encode(run), bookID = localBookID
                    try await Task.detached {
                        try await library.savePendingReadingTranslation(data, bookID: bookID, targetLanguage: language)
                    }.value
                }
                catch {
                    if generation == marker {
                        status = nil
                        self.error = L("本次段落尚未提交，但本机恢复记录未能更新。\n") + error.localizedDescription
                    }
                    return
                }
            }
            // Transport cancellation reaches the server/provider. Keep the exact
            // durable envelope until a scoped terminal receipt resolves it.
            try? await flush()
            if generation == marker {
                if saved.plan.scope == .following, !pageSubmissionStarted, let page, !page.isCurrent(session) {
                    continueFollowing()
                    return
                }
                status = Task.isCancelled ? L("已停止后续翻译，当前请求的停止结果待核对。") : nil
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

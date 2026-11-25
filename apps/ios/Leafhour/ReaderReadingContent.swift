import Foundation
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
    @ObservationIgnored var requestFollowingPreparation: (() -> Void)?
    @ObservationIgnored var requestPreparation: (() -> Void)?
    @ObservationIgnored var requestPassagePreparation: (() -> Void)?
    @ObservationIgnored var confirmPreparation: ((ReaderTranslationRun) -> Void)?
    private var task: Task<Void, Never>?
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
            for chapter in session.book.chapters.dropFirst(session.chapterIndex).prefix(2) {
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
            if let data {
                var saved = try JSONDecoder().decode(ReaderTranslationRun.self, from: data)
                try Self.validate(saved, session: session)
                let samePage = (scope != .page && scope != .following) || saved.plan.visiblePassageIDs == page?.passageIDs
                saved.recoverPendingOnly = nil
                if saved.pending != nil || (scope != .following && saved.next > 0 && saved.plan.chapterIDs.contains(session.chapter.id) && saved.plan.scope == scope && samePage) {
                    if saved.pending != nil, scope == .following { saved.recoverPendingOnly = true }
                    if saved.pending != nil, scope == .page,
                       saved.plan.scope != .page || !samePage || saved.plan.chapterIDs != [page?.chapterID ?? ""] {
                        saved.recoverPendingOnly = true
                    }
                    if scope == .page && saved.pending == nil { proposedPage = page }
                    proposed = saved; return
                }
                // A new explicit request replaces only unsubmitted work. Preserve
                // completed results; an uncertain request always goes through recovery.
                try await library.cacheCloudPassages(saved.completed, bookID: session.book.id, targetLanguage: language)
                try validatePreparation()
                session.updateTranslations(Self.translations(saved.completed, targetLanguage: language))
                try await library.savePendingReadingTranslation(nil, bookID: session.book.id, targetLanguage: language)
                try validatePreparation()
            }
            try validatePreparation()
            let plan = try ReadingTranslationPlan.make(book: session.book, chapterIndex: chapterIndex, translations: session.translations, scope: scope, passageID: passageID, languages: languages, visiblePassageIDs: (scope == .page || scope == .following) ? page?.passageIDs : nil)
            guard !plan.passageIDs.isEmpty else { status = scope == .passage ? L("当前段的双译已准备好。") : L("本次范围的双译已准备好。"); return }
            proposedPage = (scope == .page || scope == .following) ? page : nil
            proposed = ReaderTranslationRun(plan: plan)
        } catch { if generation == marker && !Task.isCancelled { self.error = error.localizedDescription } }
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

    /// An explicit target-language choice enables following; only a newly observed
    /// current viewport may plan work after the display has reflowed.
    func armFollowing(_ session: ReaderSession) {
        stop()
        guard foreground, session.state.preferences.viewMode != .source,
              session.translationSettings.isValid(detected: session.detectedSourceLanguage) else { return }
        error = nil; status = nil
        isFollowing = true; followNavigationID = nil; revokedNavigationID = nil
        followSession = ObjectIdentifier(session); followIdentity = session.book.cloud
        followSourceVersion = session.book.sourceVersion; followLanguages = session.translationSettings
    }

    /// Called only by the explicit switch; a view-mode change never enables it.
    func startFollowing(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?, page: ReaderVisiblePage?, userNavigationID: UUID) async {
        stop()
        let marker = generation, previous = task
        await previous?.value
        guard marker == generation, foreground else { return }
        guard let page, page.isCurrent(session), session.state.preferences.viewMode != .source else {
            error = L("请先选择译文或对照，并等当前页稳定后开启。"); return
        }
        isFollowing = true; followNavigationID = nil; revokedNavigationID = nil
        followSession = ObjectIdentifier(session); followIdentity = session.book.cloud
        followSourceVersion = session.book.sourceVersion; followLanguages = session.translationSettings
        await follow(session, cloud: cloud, library: library, page: page, userNavigationID: userNavigationID)
    }

    /// userNavigationID must change only after a real user page/scroll action.
    /// A translation arriving or typography reflowing must keep the same ID.
    func follow(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?, page: ReaderVisiblePage?, userNavigationID: UUID) async {
        guard isFollowing else { return }
        guard foreground, followSession == ObjectIdentifier(session), followIdentity == session.book.cloud,
              followSourceVersion == session.book.sourceVersion, followLanguages == session.translationSettings,
              session.state.preferences.viewMode != .source else { stop(); return }
        guard followNavigationID != userNavigationID, revokedNavigationID != userNavigationID, let page, page.isCurrent(session) else { return }
        // Refresh owns `loading`; do not consume the navigation marker or
        // disable explicit following while cached translations are arriving.
        guard !loading, !refreshing else { return }
        let marker = UUID(); generation = marker
        let previous = task; previous?.cancel()
        await previous?.value
        guard generation == marker, isFollowing, foreground, !loading, !refreshing, page.isCurrent(session) else { return }
        followNavigationID = userNavigationID; revokedNavigationID = nil
        await prepare(session, cloud: cloud, library: library, scope: .following, page: page)
        guard generation == marker, isFollowing else { return }
        guard let run = proposed else {
            if error != nil { isFollowing = false }
            return
        }
        confirm(run, session: session, cloud: cloud, library: library)
    }

    func translationSettingsChanged(_ session: ReaderSession) {
        // A language shortcut both switches the target and expressly arms
        // following. This notification must only revoke old-language work.
        if isFollowing, followLanguages == session.translationSettings { return }
        stop()
    }

    func stopFollowing() { stop() }
    func stop() {
        generation = UUID(); isFollowing = false; followNavigationID = nil; revokedNavigationID = nil; proposed = nil; proposedPage = nil
        task?.cancel()
        if loading { loading = false }
        if running { status = L("已停止后续翻译，当前请求的停止结果待核对。") }
    }
    func setForeground(_ active: Bool) { foreground = active; if !active { stop() } }

    /// The user's drag/turn invalidates the old window immediately, before a
    /// settled replacement page exists. Keep only the explicit switch/identity.
    func suspendForUserNavigation() {
        guard isFollowing else { if running { stop() }; return }
        generation = UUID(); revokedNavigationID = followNavigationID ?? revokedNavigationID; followNavigationID = nil
        task?.cancel(); proposed = nil; proposedPage = nil; loading = false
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
                if run.plan.scope == .page, !pageSubmissionStarted, page?.isCurrent(session) != true {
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
                if run.plan.scope == .page, !pageSubmissionStarted, page?.isCurrent(session) != true {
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
                    if worker.generationTerminalStatus != nil && !Task.isCancelled { run.pending = nil; try await persist() }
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
                    if run.next == run.plan.passageIDs.count { try await library.savePendingReadingTranslation(nil, bookID: session.book.id, targetLanguage: language) }
                    else { try await persist() }
                    if generation == marker { isFollowing = false; status = L("上次未确认的一段已核对。请重新开启当前页的随读翻译。") }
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
                isFollowing = false
                status = Task.isCancelled ? L("已停止后续翻译，当前请求的停止结果待核对。") : nil
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

import Foundation
import CryptoKit
import Observation

/// The reading session can persist to the local library or another explicitly supplied state store.
public protocol ReaderStateStore: Sendable {
    func saveState(_ state: ReaderState, bookID: String) async throws
}

extension OfflineLibrary: ReaderStateStore {}

/// Preferences belong to this library profile, independent of a book's records.
public protocol ReaderPreferencesStore: Sendable {
    func saveReaderPreferences(_ preferences: ReaderPreferences) async throws
}

extension OfflineLibrary: ReaderPreferencesStore {}

public struct ReaderSaveReceipt: Equatable, Sendable {
    public let revision: Int
    public let persistedRevision: Int
    public let succeeded: Bool
}

@MainActor @Observable
public final class ReaderSession: Identifiable {
    public private(set) var book: LocalBook
    /// Memory-only display provenance supplied by the current account shelf.
    /// Never infer public identity from a familiar book ID or saved title.
    public private(set) var publicCatalogPresentation: CloudShelfBook?
    public func setPublicCatalogPresentation(_ remote: CloudShelfBook?) {
        guard let remote, remote.visibility == "public", let identity = book.cloud,
              remote.id == identity.bookID, remote.contentVersion == identity.contentVersion else {
            publicCatalogPresentation = nil; return
        }
        publicCatalogPresentation = remote
    }
    public func displayIdentity(language: InterfaceLanguage = .current()) -> PublicBookPresentation.Value {
        PublicBookPresentation.project(bookID: publicCatalogPresentation?.id, visibility: publicCatalogPresentation?.visibility,
                                       title: book.title, author: book.author, language: language)
    }
    public var displayTitle: String { displayIdentity().title }
    public var displayAuthor: String { displayIdentity().author }
    public func displayChapterTitle(_ chapter: BookChapter, language: InterfaceLanguage = .current()) -> String {
        PublicBookPresentation.chapterTitle(bookID: publicCatalogPresentation?.id, visibility: publicCatalogPresentation?.visibility,
            chapterID: chapter.id, originalTitle: chapter.title, structure: publicCatalogPresentation?.sourceStructure,
            chapterIDs: book.chapters.map(\.id), language: language)
    }

    private var generatedChapterTitles: [ReadingLanguage: [String: String]] = [:]

    public func translatedChapterTitle(_ chapter: BookChapter, targetLanguage: ReadingLanguage) -> String? {
        generatedChapterTitles[targetLanguage]?[chapter.id] ?? chapter.titleTranslations?[targetLanguage.rawValue]
    }

    public func applyChapterTitle(_ row: CloudJSON, targetLanguage: ReadingLanguage) {
        guard packageVerificationError == nil, let identity = book.cloud,
              let id = row["id"].string,
              let chapter = book.chapters.first(where: { "chapter-title:" + $0.id == id }),
              row["original"].string == (chapter.translationSourceTitle ?? chapter.title),
              let text = [row["translations"]["interpretive"], row["translations"]["literal"]].first(where: {
                  $0["sourceVersion"].string == identity.contentVersion
                      && $0["targetLanguage"].string == targetLanguage.rawValue
                      && $0["text"].string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
              })?["text"].string else { return }
        generatedChapterTitles[targetLanguage, default: [:]][chapter.id] = text
    }

    public func readingPositionLocation(_ anchor: ReadingAnchor) -> (chapterTitle: String, paragraphNumber: Int?)? {
        guard let chapter = book.chapters.first(where: { $0.id == anchor.chapterID }),
              let index = chapter.passages.firstIndex(where: { $0.id == anchor.passageID }) else { return nil }
        return (displayChapterTitle(chapter), chapter.passages.count > 1 ? index + 1 : nil)
    }
    public let original: URL
    public let directory: URL
    private let library: any ReaderStateStore
    @ObservationIgnored private let preferencesStore: (any ReaderPreferencesStore)?
    @ObservationIgnored private var pendingPreferences: ReaderPreferences?
    public nonisolated let id: String
    public var state: ReaderState
    public var chapterIndex: Int
    public var navigationID = UUID()
    public private(set) var openingIntentRevision = 0
    public var openingPositionUndo: ReadingAnchor?
    public var bookFeedReturnAnchor: ReadingAnchor?
    /// A temporary citation/footnote lookup keeps its own origin so reading
    /// progress never follows the lookup and can return to the exact layer.
    public private(set) var lookupOrigin: ReadingAnchor?
    private var lookupPreferences: ReaderPreferences?
    private var presentationAnchor: ReadingAnchor?
    public var isInLookup: Bool { lookupOrigin != nil }
    public func protectOpeningPosition() { openingIntentRevision += 1 }
    public internal(set) var bookmarkNavigation: ReaderBookmarkNavigation?
    public var message: String?
    public private(set) var loadingChapter = false
    public private(set) var chapterLoadError: String?
    @ObservationIgnored private var chapterLoader: CloudChapterLoader?
    @ObservationIgnored private var chapterRequest: Task<Void, Never>?
    @ObservationIgnored private var chapterLookahead: Task<Void, Never>?
    @ObservationIgnored private var chapterIntent = UUID()
    @ObservationIgnored private var requestedChapter: (id: String, anchor: ReadingAnchor?)?
    public var saveMessage: String?
    public var saving = false
    public var saveError: String?
    public private(set) var readingTimePhase: ReadingTimePhase = .idle
    public private(set) var readingTimeDurationSeconds = 0
    public private(set) var readingTimeSource: ReadingTimeSource = .focus
    public private(set) var readingTimeWantsRunning = false
    public private(set) var readingTimeError: String?
    @ObservationIgnored private var readingClock = ReadingActivityClock()
    @ObservationIgnored private var timePersistence: Task<Void, Never>?
    @ObservationIgnored private var timePrepared = false
    @ObservationIgnored private var timeRevision = 0
    @ObservationIgnored private var timePersistedRevision = 0
    @ObservationIgnored private var lastTimeCheckpoint = Date.distantPast
    @ObservationIgnored private var lastActivitySave = Date.distantPast
    @ObservationIgnored private var readingVisible = true
    @ObservationIgnored private var activityNeedsSave = false
    public private(set) var translations: [String: ReadingTranslation] = [:]
    public let detectedSourceLanguage: ReadingLanguage?
    @ObservationIgnored public let preparedTextWindow: ReadingTextWindow?
    public var translationSettings: BookTranslationSettings { state.resolvedTranslationSettings(detected: detectedSourceLanguage) }
    public func changeTranslationSettings(_ value: BookTranslationSettings) {
        guard packageVerificationError == nil, value != translationSettings else { return }
        state.translationSettings = value
        translations = [:]; contentRevision += 1; selection = nil; save()
    }
    public var followingTranslationEnabled: Bool {
        guard let preference = state.followingTranslation else { return false }
        return preference.identity == book.cloud && preference.languages == translationSettings
    }
    public func setFollowingTranslationEnabled(_ enabled: Bool) {
        guard packageVerificationError == nil else { return }
        let preference = enabled ? book.cloud.map { FollowingTranslationPreference(identity: $0, languages: translationSettings) } : nil
        guard preference != state.followingTranslation else { return }
        state.followingTranslation = preference
        save()
    }
    public private(set) var contentRevision = 0
    public func updateTranslations(_ rows: [String: ReadingTranslation]) {
        guard packageVerificationError == nil, !rows.isEmpty else { return }
        var needed = Set(rows.keys), sources: [String: String] = [:]
        sourceScan: for chapter in book.chapters {
            for passage in chapter.passages where needed.contains(passage.id) {
                sources[passage.id] = passage.text; needed.remove(passage.id)
                if needed.isEmpty { break sourceScan }
            }
        }
        var updated = translations
        for (id, value) in rows where sources[id] == value.original && (value.targetLanguage ?? .zh) == translationSettings.targetLanguage {
            var incoming = value
            if let prior = updated[id], prior.original == value.original {
                if incoming.text(.literal) == nil || (prior.literalStatus == "reviewed" && incoming.literalStatus != "reviewed") { incoming.literal = prior.literal; incoming.literalStatus = prior.literalStatus }
                if incoming.text(.interpretive) == nil || (prior.interpretiveStatus == "reviewed" && incoming.interpretiveStatus != "reviewed") { incoming.interpretive = prior.interpretive; incoming.interpretiveStatus = prior.interpretiveStatus }
            }
            updated[id] = incoming
        }
        if updated != translations { translations = updated; contentRevision += 1 }
    }
    public var selection: SelectedQuote?
    public var noteEditorID: UUID?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var persistedRevision = 0
    @ObservationIgnored private var persistedState: ReaderState
    @ObservationIgnored private var noteSubmission: ReaderNote?
    @ObservationIgnored private var noteSubmissionWasPersisted = false
    @ObservationIgnored private var visibleAnchor: ReadingAnchor?
    public private(set) var packageVerificationPending = false
    public private(set) var packageVerificationError: String?
    public private(set) var packageRecoveryRetained = false
    @ObservationIgnored private var frozenOpeningRecovery: ReaderState?
    public var openingRecoverySnapshot: ReaderState {
        if let frozenOpeningRecovery { return frozenOpeningRecovery }
        var value = state; value.anchor = currentAnchor; return value
    }
    public func failPackageVerification(_ message: String, recoveryRetained: Bool = false) {
        if frozenOpeningRecovery == nil { frozenOpeningRecovery = openingRecoverySnapshot }
        pending?.cancel()
        packageRecoveryRetained = recoveryRetained
        packageVerificationError = message
        setReadingVisible(false)
    }
    @ObservationIgnored private var openingVerifiedResources: Set<String> = []
    public func canReadResource(_ path: String) -> Bool { packageVerificationError == nil && (!packageVerificationPending || openingVerifiedResources.contains(path)) }
    /// Resolves a book-local path after its opening integrity check.
    public func readableResourceURL(_ path: String) -> URL? {
        guard canReadResource(path) else { return nil }
        return try? Disk.url(directory.appendingPathComponent("assets", isDirectory: true), path)
    }

    /// The model calls this only after the exact opening's full pass succeeds.
    public func completePackageVerification() {
        guard packageVerificationPending, packageVerificationError == nil else { return }
        packageVerificationPending = false; contentRevision += 1
    }
    public init(book: LocalBook, state: ReaderState, original: URL, directory: URL, library: any ReaderStateStore, preferencesStore: (any ReaderPreferencesStore)? = nil, preparation: ReaderOpeningPreparation? = nil) {
        if let window = preparation?.textWindow,
           let chapter = book.chapters.first(where: { $0.id == window.chapterID }), window.matchesSource(chapter) {
            preparedTextWindow = window
        } else { preparedTextWindow = nil }
        if let preparation {
            detectedSourceLanguage = preparation.sourceLanguage
            packageVerificationPending = true; openingVerifiedResources = preparation.verifiedResourcePaths
        } else { detectedSourceLanguage = ReadingLanguage.detect(in: book) }
        var restored = state
        if restored.anchor == nil { restored.anchor = book.cachedOpeningAnchor }
        let initialChapter: Int
        if let anchor = restored.anchor, let index = book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) {
            initialChapter = index
            let chapter = book.chapters[index]
            if let passage = chapter.passages.first(where: { $0.id == anchor.passageID }) {
                restored.anchor?.characterOffset = min(max(0, anchor.characterOffset), passage.text.unicodeScalars.count)
                if anchor.pageY?.isFinite == false { restored.anchor?.pageY = nil }
                if let y = anchor.resourceY, !y.isFinite || !(0...1).contains(y) || passage.resourcePath == nil || book.kind == .pdf || anchor.pageY != nil || anchor.characterOffset != 0 {
                    restored.anchor?.resourceY = nil
                }
            } else {
                // An old passage must not send an otherwise known chapter back
                // to the new-book entry point, including a saved cover chapter.
                restored.anchor = chapter.passages.first.map { ReadingAnchor(chapterID: chapter.id, passageID: $0.id) }
            }
        } else {
            let start = Self.readingStart(for: book, directory: directory)
            initialChapter = book.chapters.firstIndex { $0.id == start?.chapterID }
                ?? book.chapters.firstIndex { !$0.passages.isEmpty } ?? 0
            restored.anchor = start
        }
        self.id = book.id; self.book = book; self.state = restored; self.original = original; self.directory = directory; self.library = library
        self.preferencesStore = preferencesStore ?? (library as? any ReaderPreferencesStore)
        persistedState = restored
        chapterIndex = initialChapter
    }
    public var chapter: BookChapter { book.chapters[chapterIndex] }
    /// Scroll checkpoints are immediate, while observed state and disk writes remain coalesced.
    public var currentAnchor: ReadingAnchor? { visibleAnchor ?? presentationAnchor ?? state.anchor }
    private var savedAnchorTarget: ReadingAnchor? { lookupOrigin == nil ? currentAnchor : state.anchor }
    /// Entering a visible reader opts into a labeled estimate, never a focus session.
    /// Existing paused/finished sessions are owned by the reader's explicit choice.
    public func startAutomaticReadingTimeIfNeeded() {
        guard readingVisible, state.preferences.automaticReadingTime, readingTimePhase == .idle else { return }
        startReadingTime(source: .estimate)
    }
    public func startReadingTime(source: ReadingTimeSource = .focus) {
        guard packageVerificationError == nil else { return }
        guard let anchor = currentAnchor ?? chapter.passages.first.map({ ReadingAnchor(chapterID: chapter.id, passageID: $0.id) }) else { return }
        do {
            try readingClock.start(bookID: book.cloud?.bookID ?? book.id, contentVersion: book.cloud?.contentVersion ?? book.sourceVersion, anchor: anchor, source: source, at: Date())
            if source != .estimate { recordReadingInteraction() }
            checkpointReadingTime(); updateReadingTime()
        } catch { readingTimeError = error.localizedDescription }
    }
    public func pauseReadingTime() { readingClock.pause(at: Date()); checkpointReadingTime(); updateReadingTime() }
    public func resumeReadingTime() { guard packageVerificationError == nil else { return }; readingClock.resume(at: Date()); checkpointReadingTime(); updateReadingTime() }
    public func finishReadingTime() {
        if let anchor = currentAnchor { readingClock.setContext(anchor) }
        if let snapshot = readingClock.finish(at: Date()) { persistReadingTime(snapshot) }
        updateReadingTime()
    }
    public func setReadingVisible(_ visible: Bool) {
        let visible = visible && packageVerificationError == nil
        readingVisible = visible; readingClock.setVisible(visible, at: Date()); checkpointReadingTime(); updateReadingTime()
    }
    /// Call only for a real reader gesture. Restoring, saving or speech navigation
    /// deliberately do not call this method or manufacture a recent-reading event.
    public func recordReadingInteraction() {
        guard packageVerificationError == nil, readingVisible else { return }
        protectOpeningPosition()
        let now = Date(); state.lastActivityAt = ReadingTimeDate.stamp(now); activityNeedsSave = true
        readingClock.interact(at: now)
        if let anchor = currentAnchor { readingClock.setContext(anchor) }
        if now.timeIntervalSince(lastActivitySave) >= 1 { lastActivitySave = now; save() }
        updateReadingTime()
    }
    public func tickReadingTime() {
        let before = readingClock.phase, now = Date(); readingClock.tick(at: now)
        if let anchor = currentAnchor { readingClock.setContext(anchor) }
        if now.timeIntervalSince(lastTimeCheckpoint) >= 30 || readingClock.phase != before { checkpointReadingTime() }
        updateReadingTime()
    }
    @discardableResult public func flushReadingTime() async -> Bool {
        checkpointReadingTime()
        while true {
            let revision = timeRevision, task = timePersistence; await task?.value
            if revision == timeRevision { return timePersistedRevision == revision && readingTimeError == nil }
        }
    }
    private func updateReadingTime() {
        readingTimePhase = readingClock.phase; readingTimeDurationSeconds = readingClock.durationSeconds; readingTimeSource = readingClock.source; readingTimeWantsRunning = readingClock.wantsRunning
    }
    private func checkpointReadingTime() {
        if let anchor = currentAnchor { readingClock.setContext(anchor) }
        if let snapshot = readingClock.snapshot(at: Date()) { persistReadingTime(snapshot) }
    }
    private func persistReadingTime(_ snapshot: ReadingTimeSnapshot) {
        guard let store = library as? any ReadingTimeStore else { readingTimeError = "此阅读空间暂不支持保存计时。"; readingClock.pause(at: Date()); updateReadingTime(); return }
        lastTimeCheckpoint = Date(); timeRevision += 1
        let revision = timeRevision, previous = timePersistence
        timePersistence = Task {
            await previous?.value
            do {
                if !timePrepared { try await store.recoverReadingTime(bookID: book.id); timePrepared = true }
                try await store.retainReadingTime(snapshot, bookID: book.id)
                timePersistedRevision = revision
                if revision == timeRevision { readingTimeError = nil }
            } catch {
                if revision == timeRevision { readingTimeError = error.localizedDescription; readingClock.pause(at: Date()); updateReadingTime() }
            }
        }
    }
    /// A read-only destination for an explicit “start reading” action. A valid
    /// saved cover position is never changed merely by asking for this hint.
    /// Call once on presentation or on demand, not from a repeatedly evaluated body.
    public func declaredReadingStart() -> ReadingAnchor? { Self.readingStart(for: book, directory: directory) }
    private static func readingStart(for book: LocalBook, directory: URL) -> ReadingAnchor? {
        guard book.kind == .epub || book.cloud != nil else { return nil }
        func validated(_ candidate: ReadingAnchor?) -> ReadingAnchor? {
            guard var candidate, let chapter = book.chapters.first(where: { $0.id == candidate.chapterID }),
                  let passage = chapter.passages.first(where: { $0.id == candidate.passageID }) else { return nil }
            candidate.characterOffset = min(max(0, candidate.characterOffset), passage.text.unicodeScalars.count)
            if candidate.pageY?.isFinite == false { candidate.pageY = nil }
            if let y = candidate.resourceY, !y.isFinite || !(0...1).contains(y) || passage.resourcePath == nil || book.kind == .pdf || candidate.pageY != nil || candidate.characterOffset != 0 {
                candidate.resourceY = nil
            }
            return candidate
        }
        if let start = validated(book.readingStartAnchor) { return start }
        // Cloud caches prepare their hint on OfflineLibrary's actor. Never
        // decode cloud-content.json from this main-actor session or SwiftUI body.
        guard book.kind == .epub else { return nil }
        if let start = validated(BookParser.legacyReadingStart(for: book, directory: directory)) { return start }
        if let chapter = book.chapters.first(where: { $0.id == book.readingStartChapterID }), let passage = chapter.passages.first {
            return ReadingAnchor(chapterID: chapter.id, passageID: passage.id)
        }
        return nil
    }
    /// A tool's selected excerpt is temporary; returning to reading must follow the visible passage.
    public func clearTransientSelection() { selection = nil }
    public func recordVisible(_ anchor: ReadingAnchor, navigationID: UUID) {
        guard packageVerificationError == nil, navigationID == self.navigationID, anchor.chapterID == chapter.id else { return }
        visibleAnchor = anchor
    }
    public func save() {
        guard packageVerificationError == nil else { return }
        if lookupOrigin == nil, state.anchor != currentAnchor { state.anchor = currentAnchor }
        activityNeedsSave = false
        revision += 1
        let version = revision, snapshot = state, previous = pending, sharedPreferences = pendingPreferences
        saving = true
        pending = Task {
            await previous?.value
            // Every snapshot is complete. Keep an in-flight durable write, but
            // let the latest queued snapshot carry superseded edits together.
            guard version == revision else { return }
            guard !Task.isCancelled, packageVerificationError == nil else { if version == revision { saving = false }; return }
            do {
                if let sharedPreferences {
                    try await preferencesStore?.saveReaderPreferences(sharedPreferences)
                    if pendingPreferences == sharedPreferences { pendingPreferences = nil }
                }
                // Cloud state stores may schedule synchronization here. The
                // shared authority must already expose this preference change.
                guard version == revision else { return }
                guard !Task.isCancelled, packageVerificationError == nil else { if version == revision { saving = false }; return }
                try await library.saveState(snapshot, bookID: book.id)
                persistedState = snapshot
                if let noteSubmission, snapshot.notes.contains(noteSubmission) { noteSubmissionWasPersisted = true }
                persistedRevision = version
                if version == revision { saving = false; saveError = nil; saveMessage = nil }
            } catch {
                if version == revision {
                    saveError = error.localizedDescription
                    saveMessage = "记录尚未保存：\(error.localizedDescription)"
                    saving = false
                }
            }
        }
    }
    @discardableResult public func flush() async -> ReaderSaveReceipt {
        while true {
            if packageVerificationError != nil { return ReaderSaveReceipt(revision: revision, persistedRevision: persistedRevision, succeeded: false) }
            if state.anchor != savedAnchorTarget || activityNeedsSave { save() }
            let version = revision, task = pending
            await task?.value
            if version == revision && state.anchor == savedAnchorTarget && !activityNeedsSave {
                return ReaderSaveReceipt(revision: version, persistedRevision: persistedRevision, succeeded: version == persistedRevision && saveError == nil)
            }
        }
    }
    public func isCurrent(_ receipt: ReaderSaveReceipt) -> Bool {
        receipt.revision == revision && receipt.succeeded && !saving && saveError == nil && !activityNeedsSave && state.anchor == savedAnchorTarget
    }
    public func isBookmarkPersisted(id: UUID) -> Bool {
        guard let bookmark = state.bookmarks?.first(where: { $0.id == id }) else { return false }
        return persistedState.bookmarks?.contains(bookmark) == true
    }
    public func isNotePersisted(id: UUID, body: String) -> Bool {
        persistedState.notes.contains { $0.id == id && $0.body == body }
    }
    public func moved(_ anchor: ReadingAnchor) {
        guard packageVerificationError == nil else { return }
        recordVisible(anchor, navigationID: navigationID)
        guard lookupOrigin == nil else { return }
        guard anchor != state.anchor else { return }
        state.anchor = anchor; save()
    }
    public func beginLookup() {
        guard packageVerificationError == nil, lookupOrigin == nil else { return }
        let origin = currentAnchor ?? state.anchor
        lookupOrigin = origin
        lookupPreferences = state.preferences
        presentationAnchor = origin
    }
    @discardableResult public func returnFromLookup() -> Bool {
        guard let origin = lookupOrigin else { return false }
        let preferences = lookupPreferences
        lookupOrigin = nil; presentationAnchor = nil; lookupPreferences = nil
        if let preferences { state.preferences = preferences }
        guard let index = book.chapters.firstIndex(where: { $0.id == origin.chapterID }) else { return false }
        go(to: index, anchor: origin)
        return true
    }
    @discardableResult public func keepLookupPosition() -> Bool {
        guard lookupOrigin != nil else { return false }
        let anchor = visibleAnchor ?? presentationAnchor ?? state.anchor
        lookupOrigin = nil; presentationAnchor = nil; lookupPreferences = nil
        state.anchor = anchor
        save()
        return true
    }
    public func clearLookup() {
        lookupOrigin = nil; presentationAnchor = nil; lookupPreferences = nil
    }
    public func setChapterLoader(_ loader: CloudChapterLoader) { chapterLoader = loader }

    public func stopLoadingChapters() {
        clearChapterRequest()
        chapterLookahead?.cancel()
        chapterLookahead = nil
        if let chapterLoader { Task { await chapterLoader.cancel() } }
    }

    public func prefetchNextChapter() {
        chapterLookahead?.cancel()
        guard !packageVerificationPending, packageVerificationError == nil, !loadingChapter, let chapterLoader,
              book.chapters.indices.contains(chapterIndex + 1) else { return }
        let next = book.chapters[chapterIndex + 1]
        guard next.passages.isEmpty else { return }
        chapterLookahead = Task(priority: .utility) { _ = try? await chapterLoader.load(next.id) }
    }

    /// Listening may reach a chapter boundary independently of the viewport.
    /// Loading its text must preserve the visible reading position.
    public func loadChapterForListening(_ index: Int) async -> Bool {
        guard packageVerificationError == nil, !packageVerificationPending,
              book.chapters.indices.contains(index) else { return false }
        let id = book.chapters[index].id
        if !book.chapters[index].passages.isEmpty { return true }
        guard let chapterLoader, let loaded = try? await chapterLoader.load(id),
              !Task.isCancelled, loaded.id == book.id, loaded.cloud == book.cloud,
              loaded.chapters.map(\.id) == book.chapters.map(\.id),
              loaded.chapters.contains(where: { $0.id == id && !$0.passages.isEmpty }) else { return false }
        book = loaded
        return true
    }

    public func retryChapter() {
        guard let requestedChapter, let index = book.chapters.firstIndex(where: { $0.id == requestedChapter.id }) else { return }
        go(to: index, anchor: requestedChapter.anchor)
    }

    private func clearChapterRequest() {
        chapterRequest?.cancel()
        chapterRequest = nil
        chapterIntent = UUID()
        requestedChapter = nil
        loadingChapter = false
        chapterLoadError = nil
    }

    public func go(to index: Int, anchor: ReadingAnchor? = nil, inLookup: Bool = false) {
        guard packageVerificationError == nil, book.chapters.indices.contains(index) else { return }
        let target = book.chapters[index]
        clearChapterRequest()
        protectOpeningPosition()
        if !inLookup, lookupOrigin != nil { clearLookup() }
        if let chapterLoader, target.passages.isEmpty {
            let intent = chapterIntent
            requestedChapter = (target.id, anchor)
            loadingChapter = true
            chapterLookahead?.cancel()
            chapterRequest = Task { [weak self] in
                do {
                    await chapterLoader.cancel(except: target.id)
                    let loaded = try await chapterLoader.load(target.id)
                    guard let self, self.chapterIntent == intent, !Task.isCancelled else { return }
                    guard loaded.cloud == self.book.cloud, loaded.id == self.book.id,
                          let index = loaded.chapters.firstIndex(where: { $0.id == target.id }),
                          !loaded.chapters[index].passages.isEmpty,
                          anchor == nil || loaded.chapters[index].passages.contains(where: { $0.id == anchor?.passageID }) else {
                        throw CloudChapterReading.invalidChapter
                    }
                    self.book = loaded
                    self.chapterRequest = nil
                    self.moveToLoadedChapter(index, anchor: anchor, inLookup: inLookup && self.lookupOrigin != nil)
                    if self.translationSettings.targetLanguage == .zh, let rows = try? await chapterLoader.translations() {
                        self.updateTranslations(self.translations.merging(rows) { _, new in new })
                    }
                } catch {
                    guard let self, self.chapterIntent == intent, !Task.isCancelled else { return }
                    self.loadingChapter = false
                    self.chapterLoadError = error.localizedDescription
                }
            }
        } else {
            moveToLoadedChapter(index, anchor: anchor, inLookup: inLookup && lookupOrigin != nil)
        }
    }

    private func moveToLoadedChapter(_ index: Int, anchor: ReadingAnchor?, inLookup: Bool = false) {
        clearChapterRequest()
        bookFeedReturnAnchor = nil
        visibleAnchor = nil
        chapterIndex = index
        if inLookup, lookupOrigin != nil {
            presentationAnchor = anchor ?? ReadingAnchor(chapterID: chapter.id, passageID: chapter.passages.first?.id ?? "page", characterOffset: 0)
            navigationID = UUID()
            selection = nil
            prefetchNextChapter()
            return
        }
        presentationAnchor = nil; lookupPreferences = nil
        state.anchor = anchor ?? ReadingAnchor(chapterID: chapter.id, passageID: chapter.passages.first?.id ?? "page", characterOffset: 0)
        navigationID = UUID()
        selection = nil
        save()
        prefetchNextChapter()
    }
    @discardableResult
    public func followBookFeedSource(_ source: BookFeedSource) -> Bool {
        guard packageVerificationError == nil, BookFeedCatalog.entry(for: book)?.source == source else { return false }
        // Repeated visits through cards share one way back. A normal
        // chapter jump or the undo below clears it in moveToLoadedChapter.
        let previous = bookFeedReturnAnchor ?? currentAnchor ?? chapter.passages.first.map {
            ReadingAnchor(chapterID: chapter.id, passageID: $0.id)
        }
        // This is an explicit navigation from a tool, even before the reader's
        // clock becomes visible. Use its timestamp for cloud position ordering.
        state.lastActivityAt = ReadingTimeDate.stamp(Date())
        go(to: source.chapterIndex, anchor: source.anchor)
        bookFeedReturnAnchor = previous == source.anchor ? nil : previous
        return true
    }

    public func returnFromBookFeedSource() {
        guard packageVerificationError == nil, let anchor = bookFeedReturnAnchor,
              let index = book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return }
        state.lastActivityAt = ReadingTimeDate.stamp(Date())
        go(to: index, anchor: anchor)
    }
    public func canResumeOpening(_ checkpoint: ReaderState, intent: Int) -> Bool {
        openingIntentRevision == intent && selection == nil && noteEditorID == nil && packageVerificationError == nil
            && state.notes == checkpoint.notes && state.drafts == checkpoint.drafts
    }
    public func loadOpeningPositionChapter(_ position: ReadingPositionRecovery, from storage: OfflineLibrary,
                                           checkpoint: ReaderState, intent: Int) async -> Bool {
        guard canResumeOpening(checkpoint, intent: intent) else { return false }
        if book.chapters.contains(where: { $0.id == position.anchor.chapterID && !$0.passages.isEmpty }) { return true }
        guard book.hasOnlySomeChapters, let loaded = try? await storage.book(book.id), loaded.cloud == book.cloud,
              loaded.chapters.contains(where: { $0.id == position.anchor.chapterID && !$0.passages.isEmpty }),
              canResumeOpening(checkpoint, intent: intent), !Task.isCancelled else { return false }
        book = loaded
        return true
    }

    public func resumeOpening(_ position: ReadingPositionRecovery) {
        guard let index = book.chapters.firstIndex(where: { $0.id == position.anchor.chapterID }) else { return }
        if let layer = position.anchor.layer {
            var preferences = state.preferences
            if layer == "original" {
                if preferences.viewMode == .translation { preferences.viewMode = .source }
            } else if let variant = ReaderTranslationVariant(rawValue: layer) {
                preferences.viewMode = .translation
                preferences.translationVariant = variant
                if let target = position.anchor.targetLanguage.flatMap(ReadingLanguage.init(rawValue:)) {
                    var settings = translationSettings
                    settings.targetLanguage = target
                    if settings != translationSettings {
                        state.translationSettings = settings
                        translations = [:]
                        contentRevision += 1
                        selection = nil
                    }
                }
            }
            if preferences != state.preferences { state.preferences = preferences }
        }
        state.lastActivityAt = position.activityAt
        go(to: index, anchor: position.anchor)
    }

    public func resolveOpenCloudPosition(_ conflict: CloudSyncMetadata, useDevice: Bool, storage: OfflineLibrary,
                                         sync: CloudBookSync, isCurrent: () -> Bool) async throws -> CloudSyncMetadata? {
        guard isCurrent(), packageVerificationError == nil, let choice = conflict.pendingPositionChoice else { return nil }
        protectOpeningPosition()
        let intent = openingIntentRevision
        let navigation = navigationID
        let receipt = await flush()
        guard isCurrent(), self.isCurrent(receipt), openingIntentRevision == intent else { return nil }
        if !useDevice, let anchor = currentAnchor {
            try await storage.retainPositionRecovery(
                ReadingPositionRecovery(anchor: anchor, activityAt: state.lastActivityAt,
                                        revision: conflict.positionRevision, origin: "device"), bookID: book.id)
            guard isCurrent(), self.isCurrent(receipt), openingIntentRevision == intent else { return nil }
        }
        try await sync.resolvePosition(book.id, useDevice: useDevice, expectedRemote: choice)
        let metadata = try await storage.cloudMetadata(book.id)
        guard isCurrent() else { return nil }
        if !useDevice, !metadata.positionConflict,
           metadata.positionRevision == choice.revision, metadata.lastSyncedAnchor == choice.anchor {
            if navigationID == navigation, openingIntentRevision == intent {
                resumeOpening(choice)
            } else {
                // A reading action that happened during verification owns the live place.
                save()
            }
        }
        return metadata
    }
    public func undoOpeningPosition() {
        guard let anchor = openingPositionUndo, let index = book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return }
        openingPositionUndo = nil
        state.lastActivityAt = ReadingTimeDate.stamp(Date())
        go(to: index, anchor: anchor); recordReadingInteraction(); save()
    }
    public func changePreferences(_ value: ReaderPreferences) {
        guard packageVerificationError == nil else { return }
        var normalized = value
        normalized.speechSpeed = ReaderPreferences.normalizedSpeechSpeed(value.speechSpeed)
        normalized.autoPageInterval = ReaderPreferences.normalizedAutoPageInterval(value.autoPageInterval)
        guard normalized != state.preferences else { return }
        state.preferences = normalized; pendingPreferences = normalized; save()
    }
    public func draft(_ quote: SelectedQuote, text: String) {
        guard packageVerificationError == nil else { return }
        state.drafts[quote.id] = NoteDraft(anchor: quote.anchor, quote: quote.text, body: text, quoteOrigin: quote.origin, quoteVariant: quote.variant, quoteOffset: quote.translationOffset); save()
    }
    public func keepNoteDraft(_ quote: SelectedQuote, text: String, submissionID: UUID) {
        guard packageVerificationError == nil else { return }
        let draft = NoteDraft(anchor: quote.anchor, quote: quote.text, body: text, quoteOrigin: quote.origin, quoteVariant: quote.variant, quoteOffset: quote.translationOffset)
        let confirmed = persistedState.notes.first { $0.id == submissionID && $0.anchor == quote.anchor && $0.quote == quote.text && $0.body == text }
        if let confirmed, state.notes.contains(confirmed) {
            if state.drafts[quote.id] == draft { state.drafts.removeValue(forKey: quote.id) }
            save()
        } else {
            self.draft(quote, text: text)
        }
    }
    @discardableResult public func saveNote(_ quote: SelectedQuote, text: String, id: UUID = UUID(), clientPlatform: String? = "ios") async -> Bool {
        guard packageVerificationError == nil, noteSubmission == nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let previous = state.notes.first { $0.id == id }
        let note = ReaderNote(id: id, anchor: quote.anchor, quote: quote.text, body: text,
                              quoteOrigin: quote.origin, quoteVariant: quote.variant, clientPlatform: clientPlatform)
        noteSubmission = note; noteSubmissionWasPersisted = false
        defer { noteSubmission = nil; noteSubmissionWasPersisted = false }
        if let index = state.notes.firstIndex(where: { $0.id == id }) { state.notes[index] = note }
        else { state.notes.append(note) }
        state.drafts.removeValue(forKey: quote.id)
        save()
        while true {
            let receipt = await flush()
            if packageVerificationError != nil { return false }
            guard receipt.revision == revision && state.anchor == currentAnchor else { continue }
            if isCurrent(receipt) { return true }
            // A later failure must not undo a note that an earlier successful snapshot already confirmed.
            if !noteSubmissionWasPersisted {
                if let index = state.notes.firstIndex(where: { $0 == note }) {
                    if let previous { state.notes[index] = previous } else { state.notes.remove(at: index) }
                }
                if state.drafts[quote.id] == nil {
                    state.drafts[quote.id] = NoteDraft(anchor: quote.anchor, quote: quote.text, body: text, quoteOrigin: quote.origin, quoteVariant: quote.variant, quoteOffset: quote.translationOffset)
                }
            }
            return false
        }
    }
}
public struct SelectedQuote: Identifiable, Codable, Hashable {
    public let anchor: ReadingAnchor
    public let text: String
    /// Exact underlying source for a formatted selection, independent of its displayed characters.
    public let sourceText: String?
    public let origin: String?
    public let variant: String?
    public let translationOffset: Int?
    public init(anchor: ReadingAnchor, text: String, sourceText: String? = nil, origin: String? = nil, variant: String? = nil, translationOffset: Int? = nil) {
        self.anchor = anchor; self.text = text; self.sourceText = sourceText; self.origin = origin; self.variant = variant; self.translationOffset = translationOffset
    }
    public var id: String {
        guard origin == "translation" else { return anchor.key }
        let digest = SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return anchor.key + ":translation:" + (variant ?? "literal") + ":" + String(translationOffset ?? 0) + ":" + digest
    }
}

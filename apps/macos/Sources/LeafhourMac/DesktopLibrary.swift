import Foundation
import Observation
import LeafhourCore

enum DesktopClassic: String, CaseIterable, Identifiable {
    case alice, meditations, walden
    var id: String { rawValue }
    var resourceName: String { "leafhour-classic-" + id }

    static func matching(_ book: LocalBook?) -> DesktopClassic? {
        guard let book, book.cloud == nil else { return nil }
        return allCases.first { book.originalFilename == $0.resourceName + ".md" }
    }
    func firstProse(in chapter: BookChapter) -> Passage? {
        // The prepared edition begins each body section with the navigation
        // heading and the publisher's original heading, followed by the prose.
        chapter.passages.dropFirst(2).first { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var title: String {
        switch self {
        case .alice: "Alice’s Adventures in Wonderland"
        case .meditations: "Meditations"
        case .walden: "Walden"
        }
    }
    var author: String {
        switch self {
        case .alice: "Lewis Carroll"
        case .meditations: "Marcus Aurelius"
        case .walden: "Henry David Thoreau"
        }
    }
}

struct ShelfEntry: Identifiable {
    let id: String
    let local: LocalBook?
    let remote: CloudShelfBook?
    var classic: DesktopClassic? = nil
    var localActivityAt: Date? = nil
    var bundledClassic: DesktopClassic? {
        classic ?? (remote == nil ? DesktopClassic.matching(local) : nil)
    }
    var title: String { bundledClassic?.title ?? remote?.title ?? local?.title ?? "" }
    var author: String { bundledClassic?.author ?? remote?.author ?? local?.author ?? "" }
    var presentation: PublicBookPresentation.Value {
        PublicBookPresentation.project(bookID: remote?.id, visibility: remote?.visibility, title: title,
            author: author, description: remote?.description ?? "", scopeNote: remote?.scopeNote ?? "")
    }
    var activityAt: Date? {
        let addedAt = remote?.addedAt ?? (local?.cloud == nil ? local?.importedAt : nil)
        return ReadingRecency.maximum([localActivityAt, remote?.activityAt, addedAt])
    }
    var belongsToMyShelf: Bool { remote?.belongsToMyShelf ?? true }
    var isOffline: Bool { bundledClassic != nil || local?.hasOnlySomeChapters == false }
    var readingStatus: CloudBookReadingStatus {
        if remote?.readingStatus == .finished { return .finished }
        if localActivityAt != nil { return .reading }
        if let remote { return remote.readingStatus }
        return local?.cloud == nil ? .unread : .pending
    }
    var isOlderEdition: Bool {
        guard let local, let remote else { return false }
        if let identity = local.cloud { return identity.contentVersion != remote.contentVersion }
        return local.sourceVersion != "sha256-" + remote.contentVersion
    }
    var publicURL: URL? { remote?.publicReadingURL() }
    var giftBookID: String? {
        let catalogID = bundledClassic.map { "gutenberg-" + $0.id }
        guard let id = remote?.id ?? catalogID, NativeBookLink.isContentID(id) else { return nil }
        return id
    }
    var giftUsesPublicEdition: Bool { remote?.visibility == "public" || bundledClassic != nil }
    static func sample(_ classic: DesktopClassic) -> Self {
        Self(id: "classic-" + classic.id, local: nil, remote: nil, classic: classic)
    }
}

struct DesktopBookImport {
    let id = UUID()
    let filename: String
    var progress = ImportProgress(stage: .retaining)
}

@MainActor @Observable
final class DesktopLibrary {
    let cloud: CloudLibraryClient
    let listening: DesktopListening
    let atmosphere: DesktopAtmosphere
    private(set) var listeningLocationRequest: DesktopSourceLine.Request?
    private(set) var account: CloudAccount?
    private(set) var reflections: DesktopReflections?
    var reader: ReaderSession?
    private(set) var readerPositionConflict: CloudSyncMetadata?
    private(set) var resolvingReaderPosition = false
    var conversation: DesktopConversation?
    private(set) var shelfConversation: DesktopConversation?
    private var openReadingNotesOnEntry = false
    var localBooks: [LocalBook] = []
    var shelf: CloudShelfSnapshot?
    var recentID: String?
    private var localReadingActivity: [String: Date] = [:]
    var status: String?
    var error: String?
    private(set) var working: String? = String(localized: "Opening library…")
    private(set) var openingEntryID: String?
    private(set) var shelfActions: [PendingAccountShelfAction] = []
    private(set) var changingShelf = false
    private var localArchivedIDs: Set<String> = []
    let offlineSaves = OfflineBookSaves()
    let bookUploads = DesktopBookUploads()
    private(set) var bookImport: DesktopBookImport?
    let readingDefaults: UserDefaults
    let agentSettings: AgentSettings
    let covers: CloudCoverCache
    let shelfThumbnails = ShelfThumbnails()
    private let desktopTranslationCache: DesktopEditionTranslationCache
    @ObservationIgnored private var classicTranslationIndex: DesktopClassicAudio?
    @ObservationIgnored private let resources: Bundle
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private var library: OfflineLibrary?
    @ObservationIgnored private var sync: CloudBookSync?
    @ObservationIgnored private var readerToken: UUID?
    @ObservationIgnored private var detachedListening: (session: ReaderSession, token: UUID?)?
    @ObservationIgnored private var releasedListening: Task<Void, Never>?
    @ObservationIgnored private var positionRefreshID = UUID()
    @ObservationIgnored private(set) var scopeID = UUID()
    @ObservationIgnored private var shelfRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastShelfRefresh: Date?
    @ObservationIgnored private var didStart = false
    @ObservationIgnored private var loadingInitialScope = true
    @ObservationIgnored private var needsSessionVerification = false
    @ObservationIgnored private var signingOut = false

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("Leafhour", isDirectory: true),
         cloud: CloudLibraryClient? = nil, resources: Bundle = .main, defaults: UserDefaults = .standard) {
        self.root = root
        self.resources = resources
        self.readingDefaults = defaults
        self.agentSettings = AgentSettings(defaults: defaults)
        self.atmosphere = DesktopAtmosphere(defaults: defaults, resources: resources)
        self.covers = CloudCoverCache(directory: root.appendingPathComponent("Covers", isDirectory: true))
        self.desktopTranslationCache = DesktopEditionTranslationCache(directory: root.appendingPathComponent("ReadingTranslations", isDirectory: true))
        self.persist = cloud == nil
        var credential: CloudCredential?
        if cloud == nil {
            do { credential = try DesktopCredential.read() }
            catch { self.status = error.localizedDescription }
        }
        let client = cloud ?? CloudLibraryClient(
            credential: credential,
            naturalNarrationJournalDirectory: root.appendingPathComponent("natural-audio-requests", isDirectory: true))
        self.cloud = client
        self.listening = DesktopListening(cloud: client, resources: resources, defaults: defaults,
                                          localNarrator: DesktopLocalNarrator(modelDirectory: root.appendingPathComponent("ListeningModels", isDirectory: true)))
        listening.willPlay = { [weak self] session in
            guard let self else { return }
            self.atmosphere.stop()
            self.conversation?.stopAnswerAudio()
            self.shelfConversation?.stopAnswerAudio()
            if let detached = self.detachedListening, detached.session !== session {
                self.releaseDetachedListening()
            }
        }
    }

    private var downloadedEditions: [String: [LocalBook]] {
        var result: [String: [LocalBook]] = [:]
        for book in localBooks {
            guard let identity = book.cloud, identity.ownerID == account?.id else { continue }
            result[identity.bookID, default: []].append(book)
        }
        return result
    }

    var entries: [ShelfEntry] {
        let remote = shelf?.books ?? []
        let archived = shelf?.archivedBooks ?? []
        let linked = linkedOriginals(for: remote + archived)
        let linkedIDs = Set(linked.values.map(\.id))
        let cloudIDs = Set(remote.map(\.id)).union(shelf?.archivedBookIDs ?? [])
        let device = localBooks.filter {
            guard !localArchivedIDs.contains($0.id), !linkedIDs.contains($0.id) else { return false }
            guard let identity = $0.cloud else { return true }
            return identity.ownerID == account?.id && shelf?.isAuthoritative != true && !cloudIDs.contains(identity.bookID)
        }.map { ShelfEntry(id: $0.id, local: $0, remote: nil, localActivityAt: localReadingActivity[$0.id]) }
        return device + accountEntries(remote, linked: linked)
    }

    var myShelfEntries: [ShelfEntry] { entries.filter(\.belongsToMyShelf) }

    var communityEntries: [ShelfEntry] {
        entries.filter { $0.remote?.visibility == "public" }
    }

    var removedEntries: [ShelfEntry] {
        let archived = shelf?.archivedBooks ?? []
        return accountEntries(archived, linked: linkedOriginals(for: archived)) + localBooks.filter {
            $0.cloud == nil && localArchivedIDs.contains($0.id)
        }.map { ShelfEntry(id: $0.id, local: $0, remote: nil, localActivityAt: localReadingActivity[$0.id]) }
    }

    private func linkedOriginals(for remote: [CloudShelfBook]) -> [String: LocalBook] {
        let versions = Dictionary(remote.map { ($0.id, $0.contentVersion) }, uniquingKeysWith: { current, _ in current })
        var linked: [String: LocalBook] = [:]
        for book in localBooks where book.cloud == nil && !localArchivedIDs.contains(book.id) {
            guard case .synced(let receipt) = bookUploads.activities[book.id], receipt.ownerID == account?.id,
                  receipt.sourceVersion == book.sourceVersion, let id = receipt.bookID, let version = receipt.contentVersion,
                  versions[id] == version, linked[id] == nil else { continue }
            linked[id] = book
        }
        return linked
    }

    private func accountEntries(_ remote: [CloudShelfBook], linked: [String: LocalBook]) -> [ShelfEntry] {
        let editions = downloadedEditions
        return remote.map { book in
            let copies = editions[book.id] ?? []
            let saved = linked[book.id] ?? copies.first { $0.cloud?.contentVersion == book.contentVersion }
                ?? copies.max { $0.importedAt < $1.importedAt }
            return ShelfEntry(id: book.id, local: saved, remote: book,
                              localActivityAt: saved.flatMap { localReadingActivity[$0.id] })
        }
    }

    func start() async {
        guard !didStart else { return }
        didStart = true
        let knownAccount = await cloud.savedCredential()?.account
        let saved = knownAccount.flatMap { UUID(uuidString: $0.id) == nil ? nil : $0 }
        var notice = status
        if let knownAccount, saved == nil {
            await cloud.forgetRejectedSession(ownerID: knownAccount.id)
            if persist { try? DesktopCredential.write(nil) }
            notice = String(localized: "Your session expired. Sign in to reconnect your library.")
        }
        do {
            // The saved login identifies the on-disk profile. Network requests still
            // go through the server's account and session checks.
            try await setScope(saved)
            try await loadDisk()
            status = notice
        } catch { status = error.localizedDescription }
        needsSessionVerification = saved != nil
        loadingInitialScope = false
        working = nil
        await refresh()
        await resumePendingOfflineSaves()
    }

    func signIn(email: String, password: String, code: String? = nil) async throws {
        try await signIn {
            let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
            let user: CloudAccount
            if let code { user = try await cloud.verifyCode(email: email, code: code) }
            else { user = try await cloud.signIn(email: email, password: password) }
            do {
                if persist { try DesktopCredential.write(await cloud.savedCredential()) }
            } catch {
                await cloud.signOut()
                if persist { try? DesktopCredential.write(nil) }
                throw error
            }
            return user
        }
    }

    func completeProviderSignIn(flowID: UUID, callback: URL) async throws {
        try await signIn {
            try await cloud.completeNativeOAuth(flowID: flowID, callbackURL: callback, persist: persistSignIn)
        }
    }

    func completePairingSignIn(flowID: UUID) async throws {
        try await signIn {
            try await cloud.completeDesktopPairing(flowID: flowID, persist: persistSignIn)
        }
    }

    private func signIn(using authenticate: () async throws -> CloudAccount) async throws {
        try checkSignInAvailability()
        do {
            working = String(localized: "Signing in…")
            defer { working = nil }
            let user = try await authenticate()
            try await openSignedInLibrary(user)
        }
        await refresh()
        await resumePendingOfflineSaves()
    }

    private func checkSignInAvailability() throws {
        guard account == nil, working == nil, openingEntryID == nil else {
            throw LibraryError.invalid(String(localized: "Sign-in is unavailable right now."))
        }
    }

    private var persistSignIn: (@Sendable (CloudCredential) throws -> Void)? {
        guard persist else { return nil }
        return { try DesktopCredential.write($0) }
    }

    private func openSignedInLibrary(_ user: CloudAccount) async throws {
        do {
            try await closeReader()
            try await setScope(user)
        } catch {
            await cloud.signOut()
            if persist { try? DesktopCredential.write(nil) }
            throw error
        }
        do { try await loadDisk() }
        catch { status = error.localizedDescription }
    }

    func signOut() async throws {
        guard working == nil else { return }
        signingOut = true
        working = String(localized: "Signing out…")
        defer { signingOut = false; working = nil }
        try await closeReader()
        if persist { try DesktopCredential.write(nil) }
        do { try await setScope(nil) }
        catch {
            await cloud.signOut()
            throw error
        }
        await cloud.signOut()
        try await loadDisk()
    }

    private func setScope(_ user: CloudAccount?, rejectedOwner: String? = nil) async throws {
        let previousReader = reader, previousConversation = conversation, previousShelfConversation = shelfConversation
        let previousSync = sync, previousToken = readerToken
        reflections?.endSession()
        reflections = nil
        scopeID = UUID()
        openingEntryID = nil
        openReadingNotesOnEntry = false
        offlineSaves.reset()
        bookUploads.reset()
        bookImport = nil
        shelfThumbnails.reset()
        previousReader?.stopLoadingChapters()
        shelfRefresh?.cancel()
        shelfRefresh = nil
        lastShelfRefresh = nil
        needsSessionVerification = false
        shelfActions = []
        changingShelf = false
        listening.stop()
        releaseDetachedListening()
        listeningLocationRequest = nil
        reader = nil
        readerPositionConflict = nil
        resolvingReaderPosition = false
        conversation = nil
        shelfConversation = nil
        readerToken = nil
        library = nil
        sync = nil
        account = nil
        shelf = nil
        localBooks = []
        localArchivedIDs = []
        recentID = nil
        localReadingActivity = [:]
        status = nil
        error = nil
        if let rejectedOwner { await cloud.forgetRejectedSession(ownerID: rejectedOwner) }
        await releasedListening?.value
        var saveError: String?
        if rejectedOwner != nil, let previousReader {
            do { try await saveReadingPosition(previousReader) }
            catch { saveError = error.localizedDescription }
        }
        await previousConversation?.stop()
        await previousShelfConversation?.stop()
        if let reader = previousReader, let sync = previousSync, let token = previousToken {
            await sync.releaseReadingBook(reader.book.id, token: token)
        }
        let scope: LibraryScope
        if let user {
            guard let id = UUID(uuidString: user.id) else { throw LibraryError.invalid("The account ID is invalid.") }
            scope = .account(id)
        } else { scope = .device }
        let library = try OfflineLibrary(root: root, scope: scope)
        self.library = library
        let reflections = DesktopReflections(storage: library, ownerID: user?.id, cloud: cloud)
        await reflections.load()
        self.reflections = reflections
        sync = user == nil ? nil : CloudBookSync(client: cloud, library: library)
        if let user {
            shelfConversation = DesktopConversation(libraryOwnerID: user.id, cloud: cloud, settings: agentSettings,
                                                    archive: await library.libraryConversationArchive())
        }
        account = user
        error = saveError
    }

    private func loadDisk() async throws {
        guard let library else { return }
        let marker = scopeID, owner = account?.id
        let books = try await library.books()
        let opened = try await library.lastOpenedBook()
        var activity: [String: Date] = [:]
        for book in books {
            if let observedAt = try? await library.state(book.id).lastActivityAt { activity[book.id] = observedAt }
        }
        let archived = try await library.localArchivedBookIDs()
        guard marker == scopeID, owner == account?.id else { return }
        localBooks = books
        localArchivedIDs = archived
        recentID = opened
        localReadingActivity = activity
        if let owner {
            await bookUploads.restore(books, owner: owner, library: library)
            let cached = try? await library.cloudView("shelf")
            let actions = try? await library.accountActions(ownerID: owner)
            guard marker == scopeID else { return }
            if let actions { shelfActions = actions }
            if let cached, shelf == nil {
                shelf = try? CloudShelfSnapshot(cacheData: cached, ownerID: owner)
            }
        }
    }

    private func verifySavedSession(owner: String, marker: UUID) async -> Bool {
        let restored: CloudAccount?
        do { restored = try await cloud.restore() }
        catch let error as CloudRequestError where error.status == 401 || error.status == 403 { restored = nil }
        catch {
            if marker == scopeID, !signingOut, !Task.isCancelled {
                status = String(localized: "Couldn’t verify the session. Showing the saved library.")
            }
            return false
        }
        guard marker == scopeID, !signingOut, !Task.isCancelled else { return false }
        if let restored, restored.id == owner {
            account = restored
            needsSessionVerification = false
            return true
        }

        working = String(localized: "Opening library…")
        defer { working = nil }
        // The refresh that received the rejection owns this transition.
        shelfRefresh = nil
        var notice = String(localized: "Your session expired. Sign in to reconnect your library.")
        do { if persist { try DesktopCredential.write(nil) } }
        catch { notice = error.localizedDescription }
        do {
            try await setScope(nil, rejectedOwner: owner)
            try await loadDisk()
            status = notice
        } catch { status = error.localizedDescription }
        return false
    }

    func refreshIfNeeded() async {
        await refresh(reuseRecentSnapshot: true)
    }

    func refresh(reuseRecentSnapshot: Bool = false) async {
        guard !loadingInitialScope, !signingOut, let owner = account?.id, let library, let sync else { return }
        if let shelfRefresh {
            await shelfRefresh.value
            return
        }
        let marker = scopeID
        let useCache = reuseRecentSnapshot && status == nil && shelfActions.isEmpty &&
            lastShelfRefresh.map { (0..<90).contains(Date().timeIntervalSince($0)) } == true
        let refresh = Task { [weak self] in
            guard let self else { return }
            defer { if marker == scopeID { shelfRefresh = nil } }
            if needsSessionVerification, !(await verifySavedSession(owner: owner, marker: marker)) { return }
            resumeBookUploads()
            if reflections?.snapshot.pending.isEmpty == false { reflections?.refresh() }
            do {
                if !useCache {
                    var value = try await cloud.accountShelf(ownerID: owner)
                    guard marker == scopeID, owner == account?.id else { return }
                    if value.isAuthoritative, try await syncShelfActions(owner: owner, library: library, marker: marker) {
                        value = try await cloud.accountShelf(ownerID: owner)
                    }
                    guard marker == scopeID, owner == account?.id else { return }
                    shelf = value
                    lastShelfRefresh = Date()
                    status = nil
                    try await library.cacheCloudView("shelf", data: value.cacheData())
                }
                try await retryPendingReadingChanges(owner: owner, marker: marker, library: library, sync: sync)
            } catch {
                guard marker == scopeID, owner == account?.id else { return }
                status = String(localized: "Couldn’t refresh the cloud library. \(error.localizedDescription)")
            }
        }
        shelfRefresh = refresh
        await refresh.value
    }

    private func syncShelfActions(owner: String, library: OfflineLibrary, marker: UUID) async throws -> Bool {
        var changed = false
        while let action = try await library.accountActions(ownerID: owner).first(where: { !$0.conflict }) {
            guard marker == scopeID else { return changed }
            do {
                let revision = try await cloud.performAccountAction(action)
                try await library.acknowledgeAccountAction(action, revision: revision)
                changed = true
            } catch {
                let conflict = (error as? CloudRequestError)?.status == 409
                try await library.failAccountAction(action, conflict: conflict, message: error.localizedDescription)
                break
            }
        }
        let pending = try await library.accountActions(ownerID: owner)
        if marker == scopeID { shelfActions = pending }
        return changed
    }

    func addToMyShelf(_ entry: ShelfEntry) async {
        guard !changingShelf, let owner = account?.id, let library, let remote = entry.remote,
              !entry.belongsToMyShelf, remote.visibility == "public" else { return }
        let marker = scopeID
        changingShelf = true
        defer { if marker == scopeID { changingShelf = false } }
        await shelfRefresh?.value
        guard marker == scopeID, let shelf, shelf.ownerID == owner,
              shelf.books.contains(where: { $0.id == remote.id && !$0.belongsToMyShelf }) else { return }
        do {
            _ = try await cloud.addToShelf(bookID: remote.id, ownerID: owner)
            await shelfRefresh?.value
            guard marker == scopeID, var updated = self.shelf,
                  let index = updated.books.firstIndex(where: { $0.id == remote.id }) else { return }
            // The receipt confirms membership, but only a full refresh can confirm
            // concurrent edits to the rest of the shelf and its new revision.
            updated.books[index].inMyShelf = true
            self.shelf = updated
            try await library.cacheCloudView("shelf", data: updated.cacheData())
            if marker == scopeID { await refresh() }
        } catch { if marker == scopeID { status = error.localizedDescription } }
    }

    func changeAccountShelf(_ action: AccountShelfAction) async {
        guard !changingShelf, let owner = account?.id, let library,
              let shelf, shelf.isAuthoritative, shelf.ownerID == owner else { return }
        let marker = scopeID
        changingShelf = true
        defer { if marker == scopeID { changingShelf = false } }
        do {
            // Let any earlier snapshot finish before queuing a change against its revision.
            await shelfRefresh?.value
            guard marker == scopeID, let revision = self.shelf?.revision else { return }
            try await library.enqueueAccountAction(ownerID: owner, action: action, baseRevision: revision)
            let pending = try await library.accountActions(ownerID: owner)
            guard marker == scopeID else { return }
            shelfActions = pending
            await refresh()
        } catch { if marker == scopeID { status = error.localizedDescription } }
    }

    func retryShelfAction(_ action: PendingAccountShelfAction) async {
        guard action.ownerID == account?.id, shelfActions.contains(where: { $0.id == action.id }) else { return }
        if action.conflict { await changeAccountShelf(action.action) }
        else { await refresh() }
    }

    func cancelShelfAction(_ action: PendingAccountShelfAction) async {
        guard !changingShelf, let library, action.ownerID == account?.id else { return }
        let marker = scopeID
        changingShelf = true
        defer { if marker == scopeID { changingShelf = false } }
        do {
            await shelfRefresh?.value
            guard marker == scopeID else { return }
            try await library.discardAccountAction(action.id, ownerID: action.ownerID)
            let pending = try await library.accountActions(ownerID: action.ownerID)
            if marker == scopeID { shelfActions = pending }
        } catch { if marker == scopeID { status = error.localizedDescription } }
    }

    func setShelfVisibility(_ entry: ShelfEntry, removed: Bool) async {
        if let remote = entry.remote {
            await changeAccountShelf(removed ? .archive(bookID: remote.id) : .restore(bookID: remote.id))
        } else if let book = entry.local, book.cloud == nil, let library,
                  bookUploads.activities[book.id] != .uploading {
            let marker = scopeID
            do {
                try await library.setLocalArchived([book.id], archived: removed)
                let archived = try await library.localArchivedBookIDs()
                if marker == scopeID {
                    localArchivedIDs = archived
                    if !removed { resumeBookUploads() }
                }
            } catch { if marker == scopeID { status = error.localizedDescription } }
        }
    }

    func localBookFile(_ book: LocalBook, cover: Bool) async -> URL? {
        guard let library, book.cloud == nil else { return nil }
        let marker = scopeID
        let url: URL?
        if cover { url = try? await library.localCoverURL(book.id) }
        else { url = try? await library.originalURL(book.id, matching: book) }
        return marker == scopeID ? url : nil
    }

    private func retryPendingReadingChanges(owner: String, marker: UUID, library: OfflineLibrary, sync: CloudBookSync) async throws {
        var refreshedRecords = false
        var syncProblem: String?
        for book in localBooks where book.cloud?.ownerID == owner {
            guard marker == scopeID, !Task.isCancelled else { return }
            do {
                guard try await sync.hasPendingChanges(book), marker == scopeID, !Task.isCancelled else { continue }
                try await sync.synchronize(book.id)
                refreshedRecords = true
                let metadata = try await library.cloudMetadata(book.id)
                syncProblem = syncProblem ?? metadata.lastError
            } catch {
                syncProblem = syncProblem ?? error.localizedDescription
            }
        }
        guard marker == scopeID, !Task.isCancelled else { return }
        if refreshedRecords {
            if reader == nil { try await loadDisk() }
            guard marker == scopeID, !Task.isCancelled else { return }
            let updated = try await cloud.accountShelf(ownerID: owner)
            guard marker == scopeID, !Task.isCancelled else { return }
            shelf = updated
            lastShelfRefresh = Date()
            try await library.cacheCloudView("shelf", data: updated.cacheData())
        }
        guard marker == scopeID, !Task.isCancelled, let syncProblem else { return }
        status = "Some reading changes haven’t synced. " + syncProblem
    }

    func importFile(_ url: URL, syncToShelf: Bool = false, expectedScope: UUID? = nil) async {
        // Verification can reject a saved session while the native file panel
        // is open. Never redirect the selection to a different library.
        if let expectedScope, expectedScope != scopeID {
            error = String(localized: "Your library changed. Choose the file again to import it here.")
            return
        }
        guard working == nil, bookImport == nil, let library else { return }
        let marker = scopeID
        let activity = DesktopBookImport(filename: url.lastPathComponent)
        bookImport = activity
        defer { if bookImport?.id == activity.id { bookImport = nil } }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let book = try await library.importFile(url) { [weak self] progress in
                Task { @MainActor in
                    guard let self, let current = self.bookImport, current.id == activity.id,
                          progress.stage.rawValue > current.progress.stage.rawValue ||
                            (progress.stage == current.progress.stage && progress.completed >= current.progress.completed)
                    else { return }
                    self.bookImport?.progress = progress
                }
            }
            guard marker == scopeID else { return }
            publishLocalBook(book)
            if syncToShelf { await syncBookToShelf(book) }
        } catch is CancellationError { }
        catch { if marker == scopeID { self.error = error.localizedDescription } }
    }

    func syncBookToShelf(_ book: LocalBook) async {
        guard let owner = account?.id, let library, book.cloud == nil, DesktopClassic.matching(book) == nil,
              localBooks.contains(where: { $0.id == book.id && $0.sourceVersion == book.sourceVersion }),
              !localArchivedIDs.contains(book.id) else { return }
        let marker = scopeID
        await bookUploads.enqueue(book, owner: owner, library: library)
        if marker == scopeID { resumeBookUploads() }
    }

    private func resumeBookUploads() {
        guard !needsSessionVerification, !signingOut, let owner = account?.id, let library else { return }
        let marker = scopeID
        bookUploads.resume(owner: owner, library: library, cloud: cloud, archived: localArchivedIDs) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                await self.shelfRefresh?.value
                if marker == self.scopeID { await self.refresh() }
            }
        }
    }

    func open(_ entry: ShelfEntry, currentEdition: Bool = false, readingNotes: Bool = false) async {
        guard working == nil, openingEntryID == nil, let library else { return }
        let marker = scopeID
        openingEntryID = entry.id
        openReadingNotesOnEntry = readingNotes
        defer {
            if marker == scopeID {
                openingEntryID = nil
                if reader == nil { openReadingNotesOnEntry = false }
            }
        }
        do {
            if let classic = entry.classic {
                guard let url = resources.url(forResource: classic.resourceName, withExtension: "md") else {
                    throw LibraryError.invalid("The sample book is missing from this installation.")
                }
                let book = try await library.importFile(url)
                guard marker == scopeID else { return }
                publishLocalBook(book)
                try await openLocal(book, classic: classic)
            } else if let local = entry.local, !currentEdition || !entry.isOlderEdition {
                try await openLocal(local)
            } else if let remote = entry.remote, let owner = account?.id {
                let book = try await prepareChapter(remote, owner: owner, library: library, scope: marker)
                try await openLocal(book)
            }
        } catch is CancellationError { }
        catch { if marker == scopeID { self.error = error.localizedDescription } }
    }

    func takeReadingNotesRequest() -> Bool {
        defer { openReadingNotesOnEntry = false }
        return openReadingNotesOnEntry
    }

    func openReflectionSource(_ item: ReadingReflection, from store: DesktopReflections) async -> Bool {
        guard store === reflections, working == nil, openingEntryID == nil, let library,
              let passageID = item.passageId else { return false }
        let marker = scopeID, local = store.snapshot.isLocal(item.id), session = reader
        guard session == nil || session.map({ item.belongs(to: $0.book, local: local) }) == true else { return false }
        openingEntryID = item.bookId
        defer { if marker == scopeID { openingEntryID = nil } }
        do {
            let book: LocalBook
            if let current = session?.book, item.destination(in: current, local: local) != nil {
                book = current
            } else if let saved = localBooks.first(where: {
                !localArchivedIDs.contains($0.id) && $0.cloud?.ownerID == (local ? nil : account?.id)
                    && item.destination(in: $0, local: local) != nil
            }), local || shelf?.isAuthoritative != true ||
                    shelf?.books.contains(where: { $0.id == item.bookId && $0.contentVersion == item.contentVersion }) == true {
                book = saved
            } else if !local, let owner = account?.id, let remote = shelf?.books.first(where: {
                $0.id == item.bookId && $0.contentVersion == item.contentVersion
            }) {
                let copy = try await cloud.openingReadingCopy(remote, ownerID: owner, passageID: passageID)
                guard scopeID == marker, reader === session else { return false }
                book = try await library.importCloud(copy)
                guard scopeID == marker, reader === session else { return false }
                publishLocalBook(book)
            } else { return false }
            guard let anchor = item.destination(in: book, local: local) else { return false }
            if session == nil {
                try await openLocal(book)
            } else if let session, item.destination(in: session.book, local: local) == nil {
                guard let index = session.book.chapters.firstIndex(where: { $0.id == anchor.chapterID }),
                      await session.loadChapterForListening(index), reader === session else { return false }
            }
            guard scopeID == marker, let reader, reader.packageVerificationError == nil,
                  let verified = item.destination(in: reader.book, local: local) else { return false }
            if listening.reader === reader { listening.followAlong = false }
            conversation?.openSourceInReader(verified)
            return true
        } catch { return false }
    }

    func canOpenShelfSource(_ source: DesktopSource) -> Bool {
        guard account != nil, source.layer == "original", source.chapterID != nil,
              let version = source.contentVersion, !source.quote.isEmpty else { return false }
        return downloadedEditions[source.bookID]?.contains { source.destination(in: $0) != nil } == true
            || shelf?.books.contains { $0.id == source.bookID && $0.contentVersion == version } == true
    }

    func openShelfSource(_ source: DesktopSource) async -> Bool {
        guard reader == nil, working == nil, openingEntryID == nil, let library,
              let owner = account?.id, let chapterID = source.chapterID, canOpenShelfSource(source) else { return false }
        let marker = scopeID
        openingEntryID = source.bookID
        defer { if marker == scopeID { openingEntryID = nil } }
        do {
            let book: LocalBook
            if let cached = downloadedEditions[source.bookID]?.first(where: { source.destination(in: $0) != nil }) {
                book = cached
            } else if let remote = shelf?.books.first(where: { $0.id == source.bookID && $0.contentVersion == source.contentVersion }) {
                let requested = ReadingAnchor(chapterID: chapterID, passageID: source.passageID)
                book = try await prepareChapter(remote, owner: owner, library: library, scope: marker, destination: requested)
            } else { return false }
            guard marker == scopeID, source.destination(in: book) != nil else { return false }
            try await openLocal(book, source: source)
            return marker == scopeID && reader?.book.id == book.id
        } catch is CancellationError { return false }
        catch {
            if marker == scopeID { self.error = error.localizedDescription }
            return false
        }
    }

    private func prepareChapter(_ remote: CloudShelfBook, owner: String, library: OfflineLibrary, scope: UUID,
                                destination: ReadingAnchor? = nil) async throws -> LocalBook {
        let copy = try await cloud.openingReadingCopy(remote, ownerID: owner, destination: destination)
        try Task.checkCancellation()
        guard scope == scopeID else { throw CancellationError() }
        let book = try await library.importCloud(copy)
        guard scope == scopeID else { throw CancellationError() }
        publishLocalBook(book)
        return book
    }

    func saveOffline(_ remote: CloudShelfBook) {
        guard let owner = account?.id, let library else { return }
        let marker = scopeID
        offlineSaves.save(remote, ownerID: owner, client: cloud, library: library) { [weak self] book in
            guard let self, self.scopeID == marker else { return }
            self.publishLocalBook(book)
        }
    }

    /// Resume durable offline saves after launch, sign-in or reconnect.
    func resumePendingOfflineSaves() async {
        guard let owner = account?.id, let library else { return }
        let marker = scopeID
        await offlineSaves.resumePending(ownerID: owner, client: cloud, library: library) { [weak self] book in
            guard let self, self.scopeID == marker else { return }
            self.publishLocalBook(book)
        }
    }

    private func publishLocalBook(_ book: LocalBook) {
        if let index = localBooks.firstIndex(where: { $0.id == book.id }) { localBooks[index] = book }
        else { localBooks.insert(book, at: 0) }
    }

    func savedEditions(for entry: ShelfEntry) -> [LocalBook] {
        guard let remote = entry.remote else { return [] }
        return (downloadedEditions[remote.id] ?? []).filter { $0.id != entry.local?.id }
            .sorted { $0.importedAt > $1.importedAt }
    }

    func openSavedEdition(_ book: LocalBook) async {
        guard book.cloud?.ownerID == account?.id else { return }
        await open(ShelfEntry(id: book.id, local: book, remote: nil))
    }

    var recentEntry: ShelfEntry? {
        let editions = downloadedEditions
        let available = myShelfEntries.map { entry in
            guard let remote = entry.remote, let copies = editions[remote.id] else { return entry }
            let latest = ReadingRecency.latest(copies.map { .init(id: $0.id, activityAt: localReadingActivity[$0.id]) })
            guard let saved = copies.first(where: { $0.id == (latest?.id ?? recentID) }) else { return entry }
            let alternate = ShelfEntry(id: entry.id, local: saved, remote: remote)
            return resumesSavedEdition(alternate) ? alternate : entry
        }
        let lastOpened = recentID.flatMap { id in available.first { $0.id == id || $0.local?.id == id } }
        let candidates = available.map { entry in
            let localActivity = entry.local.flatMap { localReadingActivity[$0.id] }
            return ReadingRecency.Candidate(id: entry.id, activityAt: ReadingRecency.maximum([entry.remote?.activityAt, localActivity]))
        }
        guard let newest = ReadingRecency.latest(candidates) else { return lastOpened }
        return available.first { $0.id == newest.id }
    }

    func localShelfDiscussion() async -> DesktopShelfDiscussion? {
        let marker = scopeID
        guard let entry = recentEntry, let book = entry.local, book.cloud == nil, let library,
              let state = try? await library.state(book.id), let at = state.lastActivityAt,
              let chapter = book.chapters.first(where: { $0.id == state.anchor?.chapterID }),
              marker == scopeID else { return nil }
        return DesktopShelfDiscussion(context: .init(bookId: entry.id, title: entry.presentation.title,
                                                     chapter: chapter.title, readAt: at.ISO8601Format()),
                                      questions: [String(localized: "What is worth revisiting in this chapter?"),
                                                  String(localized: "What question does this chapter leave open?")],
                                      generated: false)
    }

    func resumesSavedEdition(_ entry: ShelfEntry) -> Bool {
        guard let local = entry.local, let identity = local.cloud, let remote = entry.remote,
              identity.ownerID == account?.id, identity.bookID == remote.id,
              identity.contentVersion != remote.contentVersion else { return false }
        guard let localDate = localReadingActivity[local.id] else { return remote.activityAt == nil && recentID == local.id }
        return remote.activityAt.map { localDate >= $0 } ?? true
    }

    func resume(_ entry: ShelfEntry) async {
        if resumesSavedEdition(entry) {
            await open(ShelfEntry(id: entry.id, local: entry.local, remote: nil))
        } else {
            await open(entry)
        }
    }

    func openCurrentEdition(_ entry: ShelfEntry) async {
        guard let current = entries.first(where: { $0.id == entry.id }) else { return }
        await open(current, currentEdition: true)
    }

    var readerClassic: DesktopClassic? { DesktopClassic.matching(reader?.book) }

    private func bundledEdition(_ session: ReaderSession) -> DesktopClassicAudio? {
        guard reader === session, session.book.cloud == nil else { return nil }
        if classicTranslationIndex?.localSourceVersion == session.book.sourceVersion { return classicTranslationIndex }
        classicTranslationIndex = DesktopClassicAudio.bundled(for: session.book, in: resources)
        return classicTranslationIndex
    }

    func bundledTranslationTitle(_ chapter: BookChapter, in session: ReaderSession, language: ReadingLanguage) -> String? {
        bundledEdition(session)?.chapter(matching: chapter)?.titleTranslations?[language.rawValue]
    }

    func desktopTranslationAccess(for session: ReaderSession) -> DesktopReadingTranslation.Access? {
        guard reader === session, let owner = account?.id, let library else { return nil }
        let classic = bundledEdition(session)
        guard let identity = session.book.cloud ?? classic?.identity(ownerID: owner), identity.ownerID == owner else { return nil }
        return .init(identity: identity, cloud: cloud, classic: classic, storage: library, cache: desktopTranslationCache)
    }

    func readSavedDesktopTranslations(for session: ReaderSession, language: ReadingLanguage) async -> DesktopEditionTranslationCache.Rows {
        guard reader === session else { return .init() }
        let book = session.book
        let classic = bundledEdition(session)
        var result = DesktopEditionTranslationCache.Rows(passages: classic?.publishedTranslations(for: book, target: language) ?? [:])
        guard let access = desktopTranslationAccess(for: session) else { return result }
        let stored = await access.cache.read(identity: access.identity, language: language)
        if classic != nil {
            result.passages.merge(stored.passages) { first, saved in
                first.literalStatus == "reviewed" || first.interpretiveStatus == "reviewed" ? first : saved
            }
        } else {
            result.passages = (try? await access.storage.readingTranslations(bookID: book.id, targetLanguage: language)) ?? [:]
        }
        result.titles = stored.titles
        return result
    }

    private func openLocal(_ book: LocalBook, classic: DesktopClassic? = nil, source: DesktopSource? = nil) async throws {
        guard let library else { return }
        if reader?.book.id == book.id, reader?.book.sourceVersion == book.sourceVersion { return }
        let marker = scopeID, owner = account?.id
        func checkScope() throws {
            try Task.checkCancellation()
            guard marker == scopeID, owner == account?.id else { throw CancellationError() }
        }
        try await closeReader()
        await releasedListening?.value
        try checkScope()
        listeningLocationRequest = nil
        if let detached = detachedListening, detached.session.book.id == book.id,
           detached.session.book.sourceVersion == book.sourceVersion {
            let sourceAnchor = try source.map { try verifiedSource($0, in: detached.session.book) }
            let archive = try await library.readingConversationArchive(book.id)
            try checkScope()
            try await library.setLastOpenedBook(book.id)
            try checkScope()
            detachedListening = nil
            recentID = book.id
            readerToken = detached.token
            readerPositionConflict = nil
            resolvingReaderPosition = false
            reader = detached.session
            conversation = DesktopConversation(session: detached.session, cloud: cloud, settings: agentSettings,
                                               ownerID: owner, archive: archive)
            if let sourceAnchor {
                detached.session.protectOpeningPosition()
                conversation?.openSourceInReader(sourceAnchor)
            }
            return
        }
        let opening = try await library.readingOpening(book.id)
        let archive = try await library.readingConversationArchive(book.id)
        try await library.verifyReadingOpening(opening)
        try checkScope()
        guard opening.book.cloud?.ownerID == nil || opening.book.cloud?.ownerID == owner else {
            throw LibraryError.invalid("This book belongs to a different account.")
        }
        guard !opening.book.chapters.isEmpty else { throw LibraryError.invalid("This book does not have readable chapters.") }
        let sourceAnchor = try source.map { try verifiedSource($0, in: opening.book) }
        let store: any ReaderStateStore
        let openingSync = opening.book.cloud == nil ? nil : sync
        let token = UUID()
        if let openingSync {
            await openingSync.claimReadingBook(book.id, token: token, opening: true)
            store = CloudReaderStateStore(library: library, sync: openingSync)
        } else { store = library }

        let session = ReaderSession(book: opening.book, state: opening.state, original: opening.original,
                                    directory: opening.directory, library: store, preferencesStore: library,
                                    preparation: opening.preparation)
        session.completePackageVerification()
        if opening.book.usesChapterCache == true {
            session.setChapterLoader(CloudChapterLoader(client: cloud, library: library, book: opening.book))
        }
        do {
            try checkScope()
            session.updateTranslations((try? await library.readingTranslations(bookID: book.id, targetLanguage: session.translationSettings.targetLanguage)) ?? [:])
            try checkScope()
            try await library.setLastOpenedBook(book.id)
            try checkScope()
        } catch {
            if let openingSync { await openingSync.releaseReadingBook(book.id, token: token) }
            throw error
        }
        session.setPublicCatalogPresentation(shelf?.books.first { $0.id == opening.book.cloud?.bookID })
        if let classic, opening.state.anchor == nil, session.book.chapters.count > 1 {
            let chapter = session.book.chapters[1]
            let start = classic.firstProse(in: chapter) ?? chapter.passages.first
            session.go(to: 1, anchor: start.map { ReadingAnchor(chapterID: chapter.id, passageID: $0.id) })
        }
        recentID = book.id
        readerToken = token
        readerPositionConflict = nil
        resolvingReaderPosition = false
        reader = session
        conversation = DesktopConversation(session: session, cloud: cloud, settings: agentSettings, ownerID: owner, archive: archive)
        if let sourceAnchor {
            session.protectOpeningPosition()
            conversation?.openSourceInReader(sourceAnchor)
        }
        session.prefetchNextChapter()
        if let openingSync {
            let checkpoint = session.state
            let intent = session.openingIntentRevision
            Task {
                let position = try? await openingSync.openingPosition(book.id, token: token, checkpoint: checkpoint)
                guard self.reader === session else { return }
                var accepted: ReadingPositionRecovery?
                if sourceAnchor == nil, let position,
                   await session.loadOpeningPositionChapter(position, from: library, checkpoint: checkpoint, intent: intent),
                   self.reader === session {
                    session.resumeOpening(position)
                    let receipt = await session.flush()
                    if self.reader === session, session.isCurrent(receipt),
                       session.currentAnchor == position.anchor, session.state.lastActivityAt == position.activityAt {
                        accepted = position
                        if let anchor = checkpoint.anchor,
                           anchor.chapterID != position.anchor.chapterID || anchor.passageID != position.anchor.passageID
                           || abs(anchor.characterOffset - position.anchor.characterOffset) > 240 {
                            session.openingPositionUndo = anchor
                        }
                    }
                }
                try? await openingSync.finishOpening(book.id, token: token, accepted: accepted)
                await refreshActivePosition(for: session)
            }
        }
    }

    private func verifiedSource(_ source: DesktopSource, in book: LocalBook) throws -> ReadingAnchor {
        guard let anchor = source.destination(in: book) else {
            throw LibraryError.invalid(String(localized: "This source couldn’t be located in the book."))
        }
        return anchor
    }

    func closeReader() async throws {
        guard let session = reader else { return }
        let keepListening = listening.reader === session && listening.phase != .stopped
        if keepListening { listening.checkpoint() } else { session.stopLoadingChapters() }
        try await saveReadingPosition(session)
        guard reader === session else { return }
        localReadingActivity[session.book.id] = session.state.lastActivityAt
        if session.book.usesChapterCache == true, let library,
           let saved = try? await library.shelfBook(session.book.id), reader === session {
            publishLocalBook(saved)
        }
        guard reader === session else { return }
        await conversation?.stop()
        guard reader === session else { return }
        if keepListening {
            detachedListening = (session, readerToken)
        } else if let token = readerToken, let sync {
            await sync.releaseReadingBook(session.book.id, token: token)
        }
        guard reader === session else { return }
        readerToken = nil
        listeningLocationRequest = nil
        conversation = nil
        reader = nil
        readerPositionConflict = nil
        resolvingReaderPosition = false
    }

    private func saveReadingPosition(_ session: ReaderSession) async throws {
        session.finishReadingTime()
        let timeSaved = await session.flushReadingTime()
        let receipt = await session.flush()
        guard timeSaved, session.isCurrent(receipt) else {
            throw LibraryError.invalid(session.saveError ?? "Your place hasn’t been saved. Try returning to the library again.")
        }
    }

    private func releaseDetachedListening() {
        guard let detached = detachedListening else { return }
        detachedListening = nil
        detached.session.stopLoadingChapters()
        let previous = releasedListening
        let sync = self.sync
        releasedListening = Task {
            await previous?.value
            _ = await detached.session.flush()
            if let token = detached.token, let sync {
                await sync.releaseReadingBook(detached.session.book.id, token: token)
            }
        }
    }

    func returnToListening(at position: DesktopSourceLine.Request? = nil) async {
        guard let active = listening.reader, let destination = position ?? listening.locationRequest(),
              openingEntryID == nil, working == nil else { return }
        if reader !== active {
            let scope = scopeID
            openingEntryID = active.book.id
            defer { if scope == scopeID { openingEntryID = nil } }
            do { try await openLocal(active.book) }
            catch is CancellationError { return }
            catch { self.error = error.localizedDescription; return }
        }
        guard reader === active, listening.reader === active else { return }
        listeningLocationRequest = destination
    }

    func refreshActivePosition(for session: ReaderSession) async {
        guard !resolvingReaderPosition, reader === session, let owner = account?.id,
              session.book.cloud?.ownerID == owner, let library, let token = readerToken else { return }
        let marker = scopeID
        let refresh = UUID()
        positionRefreshID = refresh
        guard let metadata = try? await library.cloudMetadata(session.book.id),
              marker == scopeID, reader === session, readerToken == token, !resolvingReaderPosition,
              positionRefreshID == refresh, !Task.isCancelled else { return }
        readerPositionConflict = metadata.pendingPositionChoice == nil ? nil : metadata
    }

    func resolveActivePosition(useDevice: Bool) async {
        guard let session = reader, let conflict = readerPositionConflict, let library, let sync,
              let token = readerToken, !resolvingReaderPosition else { return }
        let marker = scopeID
        let isCurrent = { self.scopeID == marker && self.reader === session && self.readerToken == token }
        positionRefreshID = UUID()
        resolvingReaderPosition = true
        defer {
            if isCurrent() { resolvingReaderPosition = false }
        }
        do {
            if !useDevice, listening.reader === session { listening.stop() }
            if let metadata = try await session.resolveOpenCloudPosition(conflict, useDevice: useDevice, storage: library,
                                                                         sync: sync, isCurrent: isCurrent) {
                readerPositionConflict = metadata.pendingPositionChoice == nil ? nil : metadata
            }
        } catch {
            if isCurrent() { self.error = error.localizedDescription }
        }
    }

    func readingTimeOnMac(for session: ReaderSession) async throws -> [ReadingJournal.Interval] {
        guard reader === session, let library else { throw CancellationError() }
        let marker = scopeID
        let ledger = try await library.readingTimeLedger(bookID: session.book.id)
        try checkReadingTimeScope(marker)
        guard reader === session else { throw CancellationError() }
        return ledger.snapshots.flatMap { $0.journalIntervals(bookID: session.book.id) }
    }

    func deviceReadingTime(retryUploads: Bool) async throws -> DesktopDeviceReadingTime {
        guard let library else { throw CancellationError() }
        let marker = scopeID, owner = account?.id
        var result = DesktopDeviceReadingTime()
        for book in try await library.books() {
            try checkReadingTimeScope(marker)
            do {
                var ledger = try await library.readingTimeLedger(bookID: book.id)
                try checkReadingTimeScope(marker)
                let cloudBound = owner != nil && book.cloud?.ownerID == owner
                if cloudBound, retryUploads, !ledger.pending.isEmpty, let sync {
                    // The shared worker preserves session identity and confirms every write against its receipt.
                    try? await sync.synchronize(book.id, pull: false)
                    try checkReadingTimeScope(marker)
                    ledger = try await library.readingTimeLedger(bookID: book.id)
                }
                if cloudBound { result.pending += ledger.pending.count }
                result.books.append(.init(id: book.id, title: book.title,
                    intervals: ledger.snapshots.flatMap { $0.journalIntervals(bookID: book.id) }))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.incomplete = true
            }
        }
        try checkReadingTimeScope(marker)
        return result
    }

    func syncReadingTime(for session: ReaderSession) async throws -> Bool {
        guard reader === session, let library else { throw CancellationError() }
        guard let identity = session.book.cloud, account?.id == identity.ownerID, let sync else { return true }
        let marker = scopeID
        let ledger = try await library.readingTimeLedger(bookID: session.book.id)
        try checkReadingTimeScope(marker)
        guard reader === session else { throw CancellationError() }
        guard !ledger.pending.isEmpty else { return true }
        try? await sync.synchronize(session.book.id, pull: false)
        try checkReadingTimeScope(marker)
        let pending = try await library.readingTimeLedger(bookID: session.book.id).pending
        try checkReadingTimeScope(marker)
        guard reader === session else { throw CancellationError() }
        return pending.isEmpty
    }

    func accountReadingTime(month: String, calendar: Calendar, ownerID: String) async throws -> CloudJSON {
        let marker = scopeID
        guard account?.id == ownerID else { throw CancellationError() }
        let zone = CloudJSON.component(calendar.timeZone.identifier)
        let data = try await cloud.data(path: "/api/library/reading-summary?month=" + month + "&timeZone=" + zone,
                                        ownerID: ownerID)
        try checkReadingTimeScope(marker)
        let result = try CloudJSON.decode(data)
        try ReadingJournal.validateMonth(result, month: month, calendar: calendar)
        return result
    }

    private func checkReadingTimeScope(_ marker: UUID) throws {
        guard marker == scopeID, !Task.isCancelled else { throw CancellationError() }
    }

    func readingNotesPreview(for session: ReaderSession) async throws -> ReadingNotesPreview? {
        guard let owner = account?.id, session.book.cloud?.ownerID == owner,
              reader === session, let sync, let token = readerToken else { return nil }
        let marker = scopeID
        let notes = try await sync.readingNotesPreview(session.book.id, token: token)
        guard marker == scopeID, reader === session, readerToken == token, !Task.isCancelled else {
            throw CancellationError()
        }
        return notes
    }

    func returnToShelf() async {
        guard working == nil else { return }
        let marker = scopeID
        working = String(localized: "Saving reading position…")
        defer { if marker == scopeID { working = nil } }
        do { try await closeReader() }
        catch { if marker == scopeID { self.error = error.localizedDescription } }
    }
}

private extension ReadingTimeSnapshot {
    func journalIntervals(bookID: String) -> [ReadingJournal.Interval] {
        segments.map { .init(bookID: bookID, start: $0.startedAt, end: $0.endedAt) }
    }
}

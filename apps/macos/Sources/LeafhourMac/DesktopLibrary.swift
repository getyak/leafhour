import Foundation
import Observation
import LeafhourCore

enum DesktopClassic: String, CaseIterable, Identifiable {
    case alice, meditations, walden
    var id: String { rawValue }
    var resourceName: String { "leafhour-classic-" + id }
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
    var bundledClassic: DesktopClassic? {
        classic ?? DesktopClassic.allCases.first { remote == nil && local?.originalFilename == $0.resourceName + ".md" }
    }
    var title: String { bundledClassic?.title ?? remote?.title ?? local?.title ?? "" }
    var author: String { bundledClassic?.author ?? remote?.author ?? local?.author ?? "" }
    static func sample(_ classic: DesktopClassic) -> Self {
        Self(id: "classic-" + classic.id, local: nil, remote: nil, classic: classic)
    }
}

@MainActor @Observable
final class DesktopLibrary {
    let cloud: CloudLibraryClient
    let listening = DesktopListening()
    var account: CloudAccount?
    var reader: ReaderSession?
    var conversation: DesktopConversation?
    var localBooks: [LocalBook] = []
    var shelf: CloudShelfSnapshot?
    var recentID: String?
    var status: String?
    var error: String?
    var working: String?
    var download: Double?
    let agentSettings: AgentSettings
    let covers: CloudCoverCache
    @ObservationIgnored private let resources: Bundle
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private var library: OfflineLibrary?
    @ObservationIgnored private var sync: CloudBookSync?
    @ObservationIgnored private var readerToken: UUID?
    @ObservationIgnored private var didStart = false

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("Leafhour", isDirectory: true),
         cloud: CloudLibraryClient? = nil, resources: Bundle = .main, defaults: UserDefaults = .standard) {
        self.root = root
        self.resources = resources
        self.agentSettings = AgentSettings(defaults: defaults)
        self.covers = CloudCoverCache(directory: root.appendingPathComponent("Covers", isDirectory: true))
        self.persist = cloud == nil
        var credential: CloudCredential?
        if cloud == nil {
            do { credential = try DesktopCredential.read() }
            catch { self.status = error.localizedDescription }
        }
        self.cloud = cloud ?? CloudLibraryClient(credential: credential)
        self.account = credential?.account
    }

    var entries: [ShelfEntry] {
        let remote = shelf?.books ?? []
        let cloudIDs = Set(remote.map(\.id)).union(shelf?.archivedBookIDs ?? [])
        return remote.map {
            let book = $0
            let copies = localBooks.filter { $0.cloud?.bookID == book.id }
            let saved = copies.first { $0.cloud?.contentVersion == book.contentVersion }
                ?? copies.max { $0.importedAt < $1.importedAt }
            return ShelfEntry(id: book.id, local: saved, remote: book)
        } + localBooks.filter {
            guard let identity = $0.cloud else { return true }
            return shelf?.isAuthoritative != true && !cloudIDs.contains(identity.bookID)
        }.map { ShelfEntry(id: $0.id, local: $0, remote: nil) }
    }

    func start() async {
        guard !didStart else { return }
        didStart = true
        do {
            try setScope(account)
            try await loadDisk()
            if account != nil {
                if let restored = try await cloud.restore() { account = restored; await refresh() }
                else {
                    try? DesktopCredential.write(nil)
                    try setScope(nil)
                    try await loadDisk()
                    status = "Your session expired. Sign in to reconnect your library."
                }
            }
        } catch { status = error.localizedDescription }
    }

    func signIn(email: String, password: String, code: String? = nil) async throws {
        guard reader == nil, account == nil, working == nil else { throw LibraryError.invalid("Close the book before signing in.") }
        working = "Signing in…"
        defer { working = nil }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let user: CloudAccount
        if let code { user = try await cloud.verifyCode(email: email, code: code) }
        else { user = try await cloud.signIn(email: email, password: password) }
        do {
            if persist { try DesktopCredential.write(await cloud.savedCredential()) }
            try setScope(user)
        } catch {
            await cloud.signOut()
            if persist { try? DesktopCredential.write(nil) }
            throw error
        }
        do { try await loadDisk() }
        catch { status = error.localizedDescription }
        await refresh()
    }

    func signOut() async throws {
        guard working == nil else { return }
        working = "Signing out…"
        defer { working = nil }
        try await closeReader()
        listening.stop()
        if persist { try DesktopCredential.write(nil) }
        try setScope(nil)
        await cloud.signOut()
        try await loadDisk()
    }

    private func setScope(_ user: CloudAccount?) throws {
        let scope: LibraryScope
        if let user {
            guard let id = UUID(uuidString: user.id) else { throw LibraryError.invalid("The account ID is invalid.") }
            scope = .account(id)
        } else { scope = .device }
        let library = try OfflineLibrary(root: root, scope: scope)
        self.library = library
        sync = user == nil ? nil : CloudBookSync(client: cloud, library: library)
        account = user
        shelf = nil
        localBooks = []
        recentID = nil
    }

    private func loadDisk() async throws {
        guard let library else { return }
        let owner = account?.id
        let books = try await library.books()
        let opened = try await library.lastOpenedBook()
        let cached = try await library.cloudView("shelf")
        guard owner == account?.id else { return }
        localBooks = books
        recentID = opened
        if let owner, let cached, shelf == nil {
            shelf = try CloudShelfSnapshot(cacheData: cached, ownerID: owner)
        }
    }

    func refresh() async {
        guard let owner = account?.id, let library else { return }
        do {
            let value = try await cloud.accountShelf(ownerID: owner)
            guard owner == account?.id else { return }
            shelf = value
            status = nil
            try await library.cacheCloudView("shelf", data: value.cacheData())
        } catch {
            guard owner == account?.id else { return }
            status = "Couldn’t refresh the cloud library. \(error.localizedDescription)"
        }
    }

    func importFile(_ url: URL) async {
        guard working == nil, let library else { return }
        working = "Importing book…"
        defer { working = nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let book = try await library.importFile(url)
            try await loadDisk()
            try await openLocal(book)
        } catch { self.error = error.localizedDescription }
    }

    func open(_ entry: ShelfEntry) async {
        guard working == nil, let library else { return }
        working = "Opening book…"
        defer { working = nil; download = nil }
        do {
            if let classic = entry.classic {
                guard let url = resources.url(forResource: classic.resourceName, withExtension: "md") else {
                    throw LibraryError.invalid("The sample book is missing from this installation.")
                }
                let book = try await library.importFile(url)
                try await loadDisk()
                try await openLocal(book, classic: classic)
            } else if let local = entry.local, entry.remote == nil || local.cloud?.contentVersion == entry.remote?.contentVersion {
                try await openLocal(local)
            } else if let remote = entry.remote, let owner = account?.id {
                do {
                    working = "Downloading \(remote.title)…"
                    let copy = try await cloud.downloadReadingCopy(remote, ownerID: owner) { [weak self] progress in
                        await self?.recordDownload(progress)
                    }
                    try Task.checkCancellation()
                    guard copy.identity.ownerID == owner, copy.identity.bookID == remote.id,
                          copy.identity.contentVersion == remote.contentVersion else {
                        throw LibraryError.invalid("This edition changed. Refresh the library and open it again.")
                    }
                    let book = try await library.importCloud(copy, replaceExisting: entry.local != nil)
                    try await loadDisk()
                    try await openLocal(book)
                } catch is CancellationError { return }
                catch {
                    if let local = entry.local {
                        try await openLocal(local)
                        status = "The current edition could not be downloaded. Opened your saved copy."
                    } else { throw error }
                }
            }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func recordDownload(_ progress: CloudDownloadProgress) {
        download = progress.totalChapters > 0 ? progress.fraction : nil
    }

    var recentEntry: ShelfEntry? {
        entries.first { $0.id == recentID || $0.local?.id == recentID }
            ?? entries.filter { $0.remote?.activityAt != nil }
                .max { ($0.remote?.activityAt ?? .distantPast) < ($1.remote?.activityAt ?? .distantPast) }
    }

    var readerClassic: DesktopClassic? {
        guard let book = reader?.book, book.cloud == nil else { return nil }
        return DesktopClassic.allCases.first { book.originalFilename == $0.resourceName + ".md" }
    }

    private func openLocal(_ book: LocalBook, classic: DesktopClassic? = nil) async throws {
        guard let library else { return }
        if reader?.book.id == book.id, reader?.book.sourceVersion == book.sourceVersion { return }
        try await closeReader()
        let opening = try await library.readingOpening(book.id)
        try await library.verifyReadingOpening(opening)
        try Task.checkCancellation()
        guard opening.book.cloud?.ownerID == nil || opening.book.cloud?.ownerID == account?.id else {
            throw LibraryError.invalid("This book belongs to a different account.")
        }
        guard !opening.book.chapters.isEmpty else { throw LibraryError.invalid("This book does not have readable chapters.") }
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
        session.updateTranslations((try? await library.readingTranslations(bookID: book.id, targetLanguage: session.translationSettings.targetLanguage)) ?? [:])
        session.setPublicCatalogPresentation(shelf?.books.first { $0.id == opening.book.cloud?.bookID })
        do { try await library.setLastOpenedBook(book.id) }
        catch {
            if let openingSync { await openingSync.releaseReadingBook(book.id, token: token) }
            throw error
        }
        if let classic, opening.state.anchor == nil, session.book.chapters.count > 1 {
            let chapter = session.book.chapters[1]
            let start = classic.firstProse(in: chapter) ?? chapter.passages.first
            session.go(to: 1, anchor: start.map { ReadingAnchor(chapterID: chapter.id, passageID: $0.id) })
        }
        recentID = book.id
        readerToken = token
        reader = session
        conversation = DesktopConversation(session: session, cloud: cloud, settings: agentSettings, ownerID: account?.id)
        if let openingSync {
            let checkpoint = session.state
            let intent = session.openingIntentRevision
            Task {
                let position = try? await openingSync.openingPosition(book.id, token: token, checkpoint: checkpoint)
                guard self.reader === session else { return }
                if let position, session.canResumeOpening(checkpoint, intent: intent) {
                    session.resumeOpening(position)
                    _ = await session.flush()
                    try? await openingSync.finishOpening(book.id, token: token, accepted: position)
                } else { try? await openingSync.finishOpening(book.id, token: token) }
            }
        }
    }

    func closeReader() async throws {
        guard let session = reader else { return }
        listening.stop()
        session.finishReadingTime()
        let timeSaved = await session.flushReadingTime()
        let receipt = await session.flush()
        guard timeSaved, session.isCurrent(receipt) else {
            throw LibraryError.invalid(session.saveError ?? "Your place hasn’t been saved. Try returning to the library again.")
        }
        await conversation?.stop()
        if let token = readerToken, let sync { await sync.releaseReadingBook(session.book.id, token: token) }
        readerToken = nil
        conversation = nil
        reader = nil
    }

    func returnToShelf() async {
        guard working == nil else { return }
        working = "Saving reading position…"
        defer { working = nil }
        do { try await closeReader() }
        catch { self.error = error.localizedDescription }
    }
}

import SwiftUI
import UIKit
import Network
import LeafhourCore

@main
struct LeafhourApp: App {
    @AppStorage(InterfaceLanguage.preferenceKey) private var interfaceLanguage = "system"
    @State private var model = VideoAcceptanceFixture.makeModelIfRequested() ?? LibraryModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            LeafhourEntryScreen(model: model).tint(.leafInk)
                .environment(\.locale, InterfaceLanguage.resolve(selection: interfaceLanguage, preferred: Locale.preferredLanguages).locale)
                .onChange(of: InterfaceLanguage.resolve(selection: interfaceLanguage, preferred: Locale.preferredLanguages)) { _, _ in
                    // Listening can remain paused after its reader is dismissed.
                    model.listening.speech?.refreshInterfaceLanguage()
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    model.setSessionActivityForeground(phase == .active)
                    if phase == .active { ReaderNowPlayingCenter.shared.reconcileActivities() }
                }
        }
    }
}

extension Color {
    static let leafFill = Color(red: 0.24, green: 0.40, blue: 0.31)
    static let leafInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 181.0 / 255, green: 205.0 / 255, blue: 189.0 / 255, alpha: 1)
            : UIColor(red: 0.24, green: 0.40, blue: 0.31, alpha: 1)
    })
    static let shelfPaper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.07, alpha: 1) : UIColor(red: 0.985, green: 0.981, blue: 0.965, alpha: 1)
    })
    static let shelfTile = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.122, blue: 0.11, alpha: 1)
            : UIColor(red: 1, green: 0.998, blue: 0.986, alpha: 1)
    })
    static let readingPaper = Color(red: 0.97, green: 0.96, blue: 0.92)
}

extension ReaderPreferences {
    /// Read the system appearance outside the reader's presentation overrides.
    func colorScheme(following system: ColorScheme) -> ColorScheme {
        theme == "system" ? system : (ReaderPaper(rawValue: theme)?.isDark == true ? .dark : .light)
    }
}

enum AccountRecordsState: Equatable {
    case idle
    case loading
    case ready
    case partial(String)
    case cached(String)
    case failed(String)
    var isLoading: Bool { self == .loading }
    var hasSnapshot: Bool {
        switch self {
        case .ready, .partial, .cached: true
        default: false
        }
    }
}

@MainActor @Observable
final class LibraryModel {
    let opensReadingOnArrival: Bool
    private(set) var firstReadingGuideSessionID: ReaderSession.ID?
    @ObservationIgnored private var chatWorkspaces: [String: ReaderCloudTools] = [:]
    func conversationTools(bookID: String) -> ReaderCloudTools {
        let key = (account?.id ?? "device") + ":" + bookID
        if let tools = chatWorkspaces[key] { return tools }
        let tools = ReaderCloudTools(); chatWorkspaces[key] = tools; return tools
    }
    var books: [LocalBook] = []
    var localArchivedIDs: Set<String> = []
    var cloudBooks: [CloudShelfBook] = []
    var accountShelf: CloudShelfSnapshot?
    var accountActions: [PendingAccountShelfAction] = []
    var localActivity: [String: Date] = [:]
    private var lastOpenedLocalID: String?
    var jobs: [ImportJob] = []
    var duplicateRequest: DuplicateImportRequest?
    var importActivity: LibraryImportActivity?
    var message: String?
    var busy = false
    var status = ""
    private(set) var openingCloudBookID: String?
    let offlineSaves = OfflineBookSaves()
    var activeBookID: String?
    var activityProgress: Double?
    var activityCanCancel = false
    var syncing = false
    var syncStatus = ""
    var syncHasWarning = false
    var account: CloudAccount?
    private(set) var readingJournalRevision: UInt = 0
    let listening = ListeningPlayback()
    var readerSurfaceMode = ReaderSurfaceMode.reading
    var listeningOpensContents = false
    @ObservationIgnored private var listeningRestoreAttempted = false
    @ObservationIgnored private var listeningRestoreTask: Task<Void, Never>?
    var shelfBookFeed: ShelfBookFeedRequest?
    var shelfBookFeedContinuation: ShelfBookFeedRequest?
    private(set) var readerFeedVisit: BookFeedVisit?
    private(set) var readerOpensFromAnswer = false
    var reader: ReaderSession? {
        didSet {
            guard oldValue !== reader else { return }
            if let closed = oldValue, reader == nil {
                if closed.packageVerificationError == nil, closed.saveError == nil, !closed.saving,
                   let activity = closed.state.lastActivityAt, activity > (localActivity[closed.book.id] ?? .distantPast) {
                    localActivity[closed.book.id] = activity
                }
                if closed.book.usesChapterCache == true {
                    refreshChapterAvailability(closed.book.id)
                }
                readerOpensFromAnswer = false
                readerFeedVisit = nil
                firstReadingGuideSessionID = nil
                readingJournalRevision &+= 1
            }
            if let oldValue, !listening.retains(oldValue) {
                openingMaintenance?.cancel()
                oldValue.stopLoadingChapters()
            }
            releaseUnusedReadingOwnerships()
        }
    }
    var incomingBookRequest: IncomingBookRequest?
    var queuedBookRequests: [IncomingBookRequest] = []
    var importAccountContext: UUID { contextID }
    var summary: CloudJSON = .null
    var notebookEntries: [CloudJSON] = []
    var notebookCursor: String?
    var notebookState: AccountRecordsState = .idle
    var summaryState: AccountRecordsState = .idle
    private var summaryRequested = false
    private var summaryRefreshRequested = false
    private var summaryWorkerID: UUID?
    @ObservationIgnored private var summaryWorker: Task<Void, Never>?
    private var notebookIncomplete = false
    var syncIssues: [String: CloudSyncMetadata] = [:]
    var nativeAuthenticating = false
    private(set) var signingOut = false
    var nativeAuthStatus: NativeAuthenticationStatus?
    var linkedIdentities: [CloudLinkedIdentity] = []
    var nativeAuthMessage: String?
    let cloud: CloudLibraryClient
    @ObservationIgnored private let foregroundSessionActivity: ForegroundSessionActivity
    private(set) var library: OfflineLibrary?
    private var sync: CloudBookSync?
    private var root: URL?
    private var importTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private var downloadOperationID: UUID?
    private var didRestoreAccount = false
    private var lastSuccessfulSync: ContinuousClock.Instant?
    private var loadedShelfContext: UUID?
    var hasLoadedShelf: Bool { loadedShelfContext == contextID }
    private let persistCredential: Bool
    private var contextID = UUID()
    private var openingBookID: String?
    private struct ReadingOwnership { let bookID: String; let token: UUID; let sync: CloudBookSync }
    @ObservationIgnored private var readerOwnerships: [String: ReadingOwnership] = [:]
    @ObservationIgnored private var openingMaintenance: Task<Void, Never>?
    private var migratingBookIDs: Set<String> = []
    private var syncRequested = false
    @ObservationIgnored private var shelfSyncTask: Task<Void, Never>?
    @ObservationIgnored private var shelfSyncContext: UUID?
    @ObservationIgnored private var shelfSnapshotGeneration: UInt = 0
    private var reloadID = UUID()
    private var nativeOperationID = UUID()
    @ObservationIgnored private weak var activeNativeBrowser: NativeProviderAuthentication?
    @ObservationIgnored private var networkMonitor: NWPathMonitor?

    init(root: URL? = nil, cloud: CloudLibraryClient? = nil, credential: CloudCredential? = nil, monitorNetwork: Bool = true,
         opensReadingOnArrival: Bool = true) {
        self.opensReadingOnArrival = opensReadingOnArrival
        persistCredential = cloud == nil
        let saved = credential ?? (cloud == nil ? AccountCredentialStore.read() : nil)
        let base = root ?? URL.applicationSupportDirectory.appendingPathComponent(NativeBackendConfiguration.supportDirectoryName, isDirectory: true)
        let client = cloud ?? CloudLibraryClient(baseURL: NativeBackendConfiguration.origin, credential: saved, naturalNarrationJournalDirectory: base.appendingPathComponent("natural-audio-requests", isDirectory: true))
        self.cloud = client
        foregroundSessionActivity = ForegroundSessionActivity(client: client)
        self.account = saved?.account
        do {
            self.root = base
            try configureLibrary()
        } catch { message = error.localizedDescription }
        guard monitorNetwork else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                await self?.resumePendingOfflineSaves()
                self?.reader?.prefetchNextChapter()
                await self?.synchronize()
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility)); networkMonitor = monitor
    }
    deinit { networkMonitor?.cancel() }
    func setSessionActivityForeground(_ active: Bool) {
        foregroundSessionActivity.setForeground(active)
        if active { recordSessionActivity() }
        else { listening.speech?.applicationDidBackground(); listening.persist() }
    }
    /// Network recovery and background synchronization deliberately never call this.
    func recordSessionActivity() {
        guard foregroundSessionActivity.isForeground, let owner = account?.id else { return }
        let marker = contextID
        Task { @MainActor [weak self] in
            guard let self, marker == self.contextID, owner == self.account?.id else { return }
            // This receipt changes no offline data or sync-success state. A failed
            // attempt remains subject to the client's cooldown until real activity.
            _ = try? await self.foregroundSessionActivity.record(ownerID: owner)
        }
    }
    private func resetBookActivity() {
        reader?.stopLoadingChapters()
        reader = nil; firstReadingGuideSessionID = nil
        offlineSaves.reset()
        openingCloudBookID = nil
        listeningRestoreTask?.cancel(); listeningRestoreTask = nil
        listening.reset(); listeningRestoreAttempted = false
        shelfSyncTask?.cancel(); shelfSyncTask = nil; shelfSyncContext = nil; syncRequested = false
        loadedShelfContext = nil; lastSuccessfulSync = nil; lastOpenedLocalID = nil
        resolveDuplicate(nil)
        importTask?.cancel(); downloadTask?.cancel()
        importTask = nil; downloadTask = nil; downloadOperationID = nil
        importActivity = nil; migratingBookIDs = []; busy = false
        activeBookID = nil; activityCanCancel = false; activityProgress = nil; status = ""
    }
    private func configureLibrary() throws {
        listening.onSessionChanged = { [weak self] in self?.releaseUnusedReadingOwnerships() }
        localArchivedIDs = []
        guard let root else { return }
        let scope: LibraryScope
        if let account {
            guard let id = UUID(uuidString: account.id) else { throw LibraryError.invalid(L("账号标识无效，未打开其他书房。")) }
            scope = .account(id)
        } else { scope = .device }
        let value = try OfflineLibrary(root: root, scope: scope)
        library = value; sync = CloudBookSync(client: cloud, library: value)
    }
    func legacyDeviceLibrary() throws -> OfflineLibrary? {
        guard let root, account != nil else { return nil }
        return try OfflineLibrary.existingDeviceLibrary(root: root)
    }
    func reload(loadShelf: Bool = true) async {
        var changedScope = false
        if !didRestoreAccount {
            didRestoreAccount = true
            let marker = contextID
            do {
                let restored = try await cloud.restore()
                guard marker == contextID else { return }
                if restored?.id != account?.id {
                    changedScope = true
                    contextID = UUID(); resetBookActivity(); account = restored
                    books = []; cloudBooks = []; accountShelf = nil; accountActions = []; localActivity = [:]; syncIssues = [:]; syncing = false; syncStatus = ""; syncHasWarning = false
                    notebookEntries = []; notebookCursor = nil; notebookIncomplete = false; notebookState = .idle
                    resetReadingSummary()
                    linkedIdentities = []; nativeAuthStatus = nil; nativeAuthMessage = nil
                    try configureLibrary()
                } else if restored != account { account = restored }
                if persistCredential { try AccountCredentialStore.write(await cloud.savedCredential()) }
            } catch {
                if marker == contextID { syncHasWarning = true; syncStatus = account == nil ? L("可先在本机阅读，联网后登录书房。") : L("暂时离线，已保留此账号的书籍与记录。") }
            }
        }
        if loadShelf || changedScope { await loadCachedShelf() }
        await resumePendingOfflineSaves()
    }
    func prepareCachedShelf() async {
        guard !hasLoadedShelf else { return }
        await loadCachedShelf()
    }

    /// Presents this profile's durable shelf without waiting on authentication.
    func loadCachedShelf() async {
        guard let library else { return }
        let marker = contextID, owner = account?.id, request = UUID(), snapshotGeneration = shelfSnapshotGeneration
        reloadID = request
        do {
            let local = try await library.books(), imports = try await library.jobs().filter { $0.phase != .complete }
            let opened = try await library.lastOpenedBook()
            let archivedIDs = try await library.localArchivedBookIDs()
            var snapshot: CloudShelfSnapshot?
            var pending = accountActions
            var warning: String?
            do {
                if let owner, let data = try await library.cloudView("shelf") { snapshot = try CloudShelfSnapshot(cacheData: data, ownerID: owner) }
            } catch { warning = L("此设备的书架缓存暂时无法读取，已保留文件。请联网重试同步。") }
            if let owner {
                do { pending = try await library.accountActions(ownerID: owner) }
                catch { warning = error.localizedDescription }
            }
            var events: [String: Date] = [:]
            for book in local { if let event = try? await library.state(book.id).lastActivityAt { events[book.id] = event } }
            var issues: [String: CloudSyncMetadata] = [:]
            for book in local where book.cloud != nil { issues[book.id] = try? await library.cloudMetadata(book.id) }
            guard marker == contextID, owner == account?.id, request == reloadID else { return }
            if books != local { books = local }
            if localArchivedIDs != archivedIDs { localArchivedIDs = archivedIDs }
            if jobs != imports { jobs = imports }
            if lastOpenedLocalID != opened { lastOpenedLocalID = opened }
            if localActivity != events { localActivity = events }
            if syncIssues != issues { syncIssues = issues }
            if accountActions != pending { accountActions = pending }
            if let snapshot, snapshotGeneration == shelfSnapshotGeneration { publishAccountShelf(snapshot, fromCache: true) }
            if let warning, message == nil { message = warning }
            loadedShelfContext = marker
            reconcileListeningVisibility()
            if listeningRestoreTask == nil, !listeningRestoreAttempted {
                listeningRestoreTask = Task { [weak self] in await self?.restoreListeningIfNeeded() }
            }
        } catch { if marker == contextID, request == reloadID { message = error.localizedDescription } }
    }
    /// Keep identical observations quiet and fence cache reads that predate a network receipt.
    @discardableResult
    private func publishAccountShelf(_ snapshot: CloudShelfSnapshot, fromCache: Bool = false) -> Bool {
        guard snapshot.ownerID == account?.id else { return false }
        if !fromCache { shelfSnapshotGeneration &+= 1 }
        let changed = accountShelf != snapshot
        if changed { accountShelf = snapshot }
        if cloudBooks != snapshot.books { cloudBooks = snapshot.books }
        if let reader { configurePublicCatalogPresentation(reader) }
        if let session = listening.session, session !== reader { configurePublicCatalogPresentation(session) }
        return changed
    }
    private func configurePublicCatalogPresentation(_ session: ReaderSession) {
        guard let identity = session.book.cloud, identity.ownerID == account?.id else {
            session.setPublicCatalogPresentation(nil); return
        }
        session.setPublicCatalogPresentation(cloudBooks.first {
            $0.id == identity.bookID && $0.contentVersion == identity.contentVersion && $0.visibility == "public"
        })
    }
    func signIn(email: String, password: String, code: String? = nil) async throws {
        guard !signingOut, !nativeAuthenticating, !busy, reader == nil, openingBookID == nil else { throw LibraryError.invalid(L("请先回到书房，再切换账号。")) }
        let user: CloudAccount
        if let code { user = try await cloud.verifyCode(email: email, code: code) }
        else { user = try await cloud.signIn(email: email, password: password) }
        try await adoptSignedInAccount(user)
    }
    func finishPasswordSetup(_ password: String, verificationID: UUID) async throws {
        guard account == nil, !signingOut, !nativeAuthenticating, !busy, reader == nil, openingBookID == nil else {
            throw LibraryError.invalid(L("请先回到书房，再切换账号。"))
        }
        let user = try await cloud.saveVerifiedPassword(password, verificationID: verificationID)
        try await adoptSignedInAccount(user)
    }
    private func adoptSignedInAccount(_ authenticated: CloudAccount) async throws {
        let previousContext = contextID
        let canonical = try await cloud.restore(), credential = await cloud.savedCredential()
        guard let user = canonical, user.id == authenticated.id, credential?.account.id == authenticated.id,
              previousContext == contextID else { throw CancellationError() }
        if persistCredential { try AccountCredentialStore.write(credential) }
        contextID = UUID(); resetBookActivity(); account = user; books = []; cloudBooks = []; accountShelf = nil; accountActions = []; localActivity = [:]; syncIssues = [:]; notebookEntries = []; notebookCursor = nil; notebookState = .idle; notebookIncomplete = false; syncing = false
        let adoptedContext = contextID
        resetReadingSummary()
        linkedIdentities = []
        try configureLibrary()
        recordSessionActivity()
        await reload()
        guard contextID == adoptedContext, account?.id == user.id else { throw CancellationError() }
        // Authentication is complete. Shelf transfer continues in the existing
        // session-fenced synchronizer without keeping the login form busy.
        let marker = adoptedContext
        Task { [weak self] in
            guard let self, self.contextID == marker else { return }
            await self.synchronize()
        }
    }
    func saveDisplayName(_ name: String) async throws {
        guard let owner = account?.id else { throw LibraryError.invalid(L("请先登录。")) }
        let marker = contextID
        let saved = try await cloud.saveDisplayName(name, ownerID: owner)
        let credential = await cloud.savedCredential()
        guard marker == contextID, account?.id == owner, credential?.account.id == owner else { throw CancellationError() }
        if persistCredential { try AccountCredentialStore.write(credential) }
        account = saved
    }
    func loadAuthenticationOptions() async {
        let marker = contextID, owner = account?.id
        do {
            let status = try await cloud.nativeAuthenticationStatus()
            guard marker == contextID, owner == account?.id else { return }
            nativeAuthStatus = status
            nativeAuthMessage = status.available ? nil : L("当前书房版本尚未开放 Apple 与 Google 登录，可以继续使用邮箱。")
            if let owner, status.available {
                let identities = try await cloud.linkedIdentities(ownerID: owner)
                guard marker == contextID, owner == account?.id else { return }
                linkedIdentities = identities
            }
        } catch { if marker == contextID { nativeAuthMessage = L("暂时无法核对登录方式，请联网后刷新。") } }
    }
    func authenticate(provider: NativeOAuthProvider, browser: NativeProviderAuthentication) async throws {
        guard !signingOut, !nativeAuthenticating, !busy, openingBookID == nil,
              nativeAuthStatus?.available == true, nativeAuthStatus?.providers.contains(provider) == true else { throw LibraryError.invalid(L("这个登录方式暂不可用，请稍后重试或使用邮箱。")) }
        let mode: NativeOAuthMode = account == nil ? .signIn : .link
        guard mode == .link || reader == nil else { throw LibraryError.invalid(L("请先回到书房再登录。")) }
        let operation = UUID(), marker = contextID, owner = account?.id
        nativeOperationID = operation; nativeAuthenticating = true; nativeAuthMessage = nil; activeNativeBrowser = browser
        defer { if nativeOperationID == operation { nativeAuthenticating = false; activeNativeBrowser = nil } }
        var flowID: UUID?
        do {
            let flow = try await cloud.beginNativeOAuth(provider: provider, mode: mode)
            flowID = flow.id
            guard nativeOperationID == operation, marker == contextID, owner == account?.id else { await cloud.cancelNativeOAuth(flowID: flow.id); throw CancellationError() }
            let callback = try await browser.authenticate(flow)
            guard nativeOperationID == operation, marker == contextID, owner == account?.id else { await cloud.cancelNativeOAuth(flowID: flow.id); throw CancellationError() }
            let persistence: (@Sendable (CloudCredential) throws -> Void)?
            if persistCredential {
                persistence = { @Sendable (credential: CloudCredential) throws -> Void in
                    try AccountCredentialStore.write(credential)
                }
            } else { persistence = nil }
            let user = try await cloud.completeNativeOAuth(flowID: flow.id, callbackURL: callback, persist: persistence)
            guard nativeOperationID == operation, marker == contextID, owner == account?.id else { throw CancellationError() }
            if mode == .link {
                guard user.id == owner else { throw LibraryError.invalid(L("关联回程的账号已变化，原书房仍保留。")) }
                let canonicalProfile = try await cloud.restore(), credential = await cloud.savedCredential()
                guard let canonical = canonicalProfile, canonical.id == owner, credential?.account.id == owner,
                      nativeOperationID == operation, marker == contextID, owner == account?.id else { throw CancellationError() }
                if persistCredential { try AccountCredentialStore.write(credential) }
                account = canonical // Preserve the account profile rather than replacing it with provider metadata.
                nativeAuthMessage = L("登录方式已关联到这间书房。")
                await loadAuthenticationOptions()
            } else { try await adoptSignedInAccount(user) }
        } catch {
            if let flowID { await cloud.cancelNativeOAuth(flowID: flowID) }
            else if nativeOperationID == operation { await cloud.cancelNativeOAuth() }
            if nativeOperationID == operation {
                nativeAuthMessage = error is CancellationError ? (mode == .link ? L("已关闭登录窗口。本次关联尚未确认，可以刷新登录方式查看。") : L("已关闭登录窗口。")) : error.localizedDescription
            }
            throw error
        }
    }
    func cancelNativeAuthentication() async {
        nativeOperationID = UUID(); nativeAuthenticating = false
        activeNativeBrowser?.cancel(); activeNativeBrowser = nil
        await cloud.cancelNativeOAuth()
    }
    func signOut() async {
        guard !signingOut, !busy, reader == nil, openingBookID == nil else { message = L("正在打开书籍，请先回到书房，等待本机保存完成后再退出。"); return }
        signingOut = true
        defer { signingOut = false }
        do {
            await cancelNativeAuthentication()
            if persistCredential { try AccountCredentialStore.write(nil) }
            contextID = UUID(); resetBookActivity(); account = nil; books = []; cloudBooks = []; accountShelf = nil; accountActions = []; localActivity = [:]; syncIssues = [:]; notebookEntries = []; notebookCursor = nil; notebookState = .idle; notebookIncomplete = false; linkedIdentities = []; nativeAuthStatus = nil; syncing = false
            resetReadingSummary()
            await cloud.signOut(); try configureLibrary(); await reload()
            syncHasWarning = false; syncStatus = L("已退出，账号书籍与记录保留在各自的离线空间。")
        } catch { message = error.localizedDescription }
    }
    func addRecommendation(_ book: CloudShelfBook) async {
        guard let owner = account?.id, book.visibility == "public", book.inMyShelf == false else { return }
        let marker = contextID
        do {
            _ = try await cloud.addToShelf(bookID: book.id, ownerID: owner)
        } catch {
            // A timeout may still have committed. Check membership before suggesting a retry.
        }
        guard marker == contextID else { return }
        await synchronize(force: true)
        if marker == contextID, !cloudBooks.contains(where: { $0.id == book.id && $0.inMyShelf == true }) {
            message = L("暂时无法确认已加入书架，请刷新后重试。")
        }
    }

    func synchronize(force: Bool = false) async {
        guard account != nil, library != nil else { return }
        let marker = contextID
        if let owner = account?.id, let library {
            Task {
                guard let current = try? await library.reflectionSnapshot(ownerID: owner), !current.pending.isEmpty else { return }
                _ = try? await library.syncReflections(ownerID: owner, client: cloud)
            }
        }
        if let task = shelfSyncTask, shelfSyncContext == marker {
            if force { syncRequested = true }
            await task.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.synchronizeOnce(force: force)
            while self.contextID == marker, !Task.isCancelled, self.syncRequested {
                self.syncRequested = false
                await self.synchronizeOnce(force: true)
            }
            if self.shelfSyncContext == marker {
                self.shelfSyncTask = nil; self.shelfSyncContext = nil
            }
        }
        shelfSyncContext = marker; shelfSyncTask = task
        await task.value
    }
    private func synchronizeOnce(force: Bool) async {
        guard let account, let library, let sync else { return }
        let needsRetry = !accountActions.isEmpty || syncIssues.values.contains { $0.lastError != nil || $0.readingTimeError != nil || !$0.noteErrors.isEmpty }
        let hasNewActivity = books.contains { book in
            guard let activity = localActivity[book.id], book.cloud != nil else { return false }
            return activity > (syncIssues[book.id]?.lastSyncedActivityAt ?? .distantPast)
        }
        if !force, !syncHasWarning, !needsRetry, !hasNewActivity, let lastSuccessfulSync,
           lastSuccessfulSync.duration(to: .now) < .seconds(120) { return }
        let marker = contextID; syncing = true; syncHasWarning = false; syncStatus = L("正在同步书房…")
        defer {
            if marker == contextID {
                syncing = false
            }
        }
        do {
            let shelf = try await cloud.accountShelf(ownerID: account.id)
            guard marker == contextID else { return }
            publishAccountShelf(shelf)
            try await library.cacheCloudView("shelf", data: shelf.cacheData())
            if shelf.isAuthoritative { await drainAccountActions(ownerID: account.id, library: library, marker: marker) }
            var errors: [String] = []
            for book in books where book.cloud != nil {
                do { try await sync.synchronize(book.id, pull: reader?.book.id != book.id && listening.session?.book.id != book.id && openingBookID != book.id) }
                catch { errors.append(error.localizedDescription) }
                guard marker == contextID else { return }
                let metadata = try await library.cloudMetadata(book.id)
                if syncIssues[book.id] != metadata { syncIssues[book.id] = metadata }
            }
            if books.contains(where: { $0.cloud != nil }) {
                let refreshed = try await cloud.accountShelf(ownerID: account.id)
                guard marker == contextID else { return }
                publishAccountShelf(refreshed)
                try await library.cacheCloudView("shelf", data: refreshed.cacheData())
            }
            syncHasWarning = !errors.isEmpty || !accountActions.isEmpty || syncIssues.values.contains { $0.lastError != nil }
            syncStatus = errors.first ?? accountActions.first?.error ?? syncIssues.values.compactMap(\.lastError).first ?? (accountActions.isEmpty ? L("书房已同步") : L("书架调整待同步"))
            lastSuccessfulSync = .now
            readingJournalRevision &+= 1
            if reader == nil { await loadCachedShelf() }
        } catch { if marker == contextID { syncHasWarning = true; syncStatus = L("暂未同步：\(error.localizedDescription) 本机书籍与更改仍保留。") } }
        if marker == contextID, summaryRequested || summary != .null || summaryState.hasSnapshot {
            await loadReadingSummary(account: account, library: library, marker: marker)
        }
    }
    func openCloudBook(_ remote: CloudShelfBook, passageID: String? = nil, anchor: ReadingAnchor? = nil,
                       isCurrent: () -> Bool = { true }) async {
        await openCloudBook(remote, destination: anchor.map(ReaderOpeningDestination.passage),
                            passageID: anchor == nil ? passageID : nil, isCurrent: isCurrent)
    }

    private func openCloudBook(_ remote: CloudShelfBook, destination: ReaderOpeningDestination?, passageID: String? = nil,
                               introducesReading: Bool = false, isCurrent: () -> Bool = { true }) async {
        guard openingCloudBookID == nil, openingBookID == nil, let owner = account?.id, let library else { return }
        let marker = contextID
        openingCloudBookID = remote.id
        defer { if marker == contextID { openingCloudBookID = nil } }
        do {
            let copy = try await cloud.openingReadingCopy(remote, ownerID: owner, destination: destination?.requestedAnchor, passageID: passageID)
            try Task.checkCancellation()
            guard marker == contextID, reader == nil, isCurrent() else { return }
            let book = try await library.importCloud(copy)
            guard marker == contextID, reader == nil, isCurrent() else { return }
            publishLocalBook(book)
            let target = destination ?? passageID.flatMap { id in
                copy.chapters.first { chapter in chapter.passages.contains { $0.id == id } }
                    .map { ReaderOpeningDestination.passage(ReadingAnchor(chapterID: $0.id, passageID: id)) }
            }
            await open(book, destination: target, introducesReading: introducesReading, isCurrent: isCurrent)
        } catch is CancellationError { }
        catch { if marker == contextID, isCurrent() { message = L("暂时无法打开《\(remote.title)》：\(error.localizedDescription)") } }
    }

    func prepareNewEdition(_ remote: CloudShelfBook) async {
        guard let owner = account?.id, let library,
              !books.contains(where: { $0.cloud?.bookID == remote.id && $0.cloud?.contentVersion == remote.contentVersion }) else { return }
        let marker = contextID
        do {
            let copy = try await cloud.openingReadingCopy(remote, ownerID: owner)
            guard marker == contextID, !Task.isCancelled else { return }
            let book = try await library.importCloud(copy)
            if marker == contextID { publishLocalBook(book) }
        } catch { /* The currently open edition stays readable. */ }
    }

    func saveOffline(_ remote: CloudShelfBook) {
        guard let owner = account?.id, let library else { return }
        let marker = contextID
        offlineSaves.save(remote, ownerID: owner, client: cloud, library: library) { [weak self] book in
            guard let self, self.contextID == marker else { return }
            self.publishLocalBook(book)
        }
    }

    /// Relaunch and network recovery resume durable offline saves with only
    /// the missing verified parts; the active-job check keeps this idempotent.
    func resumePendingOfflineSaves() async {
        guard let owner = account?.id, let library else { return }
        let marker = contextID
        await offlineSaves.resumePending(ownerID: owner, client: cloud, library: library) { [weak self] book in
            guard let self, self.contextID == marker else { return }
            self.publishLocalBook(book)
        }
    }

    private func refreshChapterAvailability(_ id: String) {
        guard let library, let listed = books.first(where: { $0.id == id }) else { return }
        let marker = contextID
        Task {
            guard let updated = try? await library.shelfBook(id), updated != listed,
                  contextID == marker, books.first(where: { $0.id == id }) == listed else { return }
            publishLocalBook(updated)
        }
    }

    private func publishLocalBook(_ book: LocalBook) {
        if let index = books.firstIndex(where: { $0.id == book.id }) { books[index] = book }
        else { books.insert(book, at: 0) }
    }

    func download(_ remote: CloudShelfBook, openAfter: Bool = true, refresh: Bool = false, holdBusy: Bool = false) async {
        await download(remote, openAfter: openAfter, refresh: refresh, holdBusy: holdBusy, destination: nil)
    }
    private func download(_ remote: CloudShelfBook, openAfter: Bool, refresh: Bool, holdBusy: Bool,
                          destination: ReaderOpeningDestination?) async {
        guard !busy || holdBusy, let account, let library, let sync else { return }
        if !refresh, let existing = books.first(where: {
            $0.cloud?.ownerID == account.id && $0.cloud?.bookID == remote.id && $0.cloud?.contentVersion == remote.contentVersion
        }) {
            if openAfter && reader == nil && openingBookID == nil { await open(existing, destination: destination) }
            return
        }
        let marker = contextID, operation = UUID()
        downloadOperationID = operation
        busy = true; activeBookID = remote.id; activityProgress = nil; activityCanCancel = true
        status = L("正在下载《\(remote.title)》…")
        defer {
            if downloadOperationID == operation {
                downloadTask = nil; downloadOperationID = nil
                if marker == contextID { busy = holdBusy; activeBookID = nil; activityProgress = nil; activityCanCancel = false }
            }
        }
        let work = Task { @MainActor [self] in
            do {
                try Task.checkCancellation()
                let chunkStore = try await library.nativeCopyChunkStore(ownerID: account.id)
                let copy = try await cloud.downloadReadingCopy(remote, ownerID: account.id, chunkStore: chunkStore) { [weak self] progress in
                    await MainActor.run {
                        guard let self, self.contextID == marker, self.downloadOperationID == operation else { return }
                        self.activityProgress = progress.totalChapters > 0 ? progress.fraction : nil
                        self.status = progress.completedChapters == progress.totalChapters
                            ? L("《\(remote.title)》已接收全部章节，正在核对完整性…")
                            : L("正在下载《\(remote.title)》· \(progress.completedChapters) / \(progress.totalChapters) 章")
                    }
                }
                try Task.checkCancellation()
                guard marker == contextID else { return }
                status = L("正在保存《\(remote.title)》的离线副本…")
                let book = try await library.importCloud(copy, replaceExisting: refresh)
                try? await chunkStore.clear(ownerID: account.id, bookID: remote.id, contentVersion: remote.contentVersion)
                // Once the verified package has been published, cancellation cannot undo it.
                activityCanCancel = false
                guard marker == contextID else { return }
                if let index = books.firstIndex(where: { $0.id == book.id }) { books[index] = book }
                else { books.insert(book, at: 0) }
                status = Task.isCancelled ? L("下载已停止，完整保存的副本仍可阅读。") : L("正文和已有译文已保存在此设备")
                if openAfter {
                    // Opening owns its deferred record sync. Never put /records
                    // between an atomically published source and its first page.
                    if !Task.isCancelled && reader == nil && openingBookID == nil { await open(book, destination: destination) }
                } else if !Task.isCancelled {
                    // Upload migration needs the existing remote records before
                    // merging, but the local shelf entry is already readable.
                    do { try await sync.synchronize(book.id) }
                    catch { syncHasWarning = true; syncStatus = L("正文已保存，笔记与位置稍后同步。") }
                }
            } catch {
                guard marker == contextID else { return }
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    status = L("下载已取消，已有副本与云端原件仍保留。")
                } else { message = L("下载尚未完成：\(error.localizedDescription) 已有副本与原件仍保留。") }
                await reload()
            }
        }
        downloadTask = work
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
    func loadAccountRecords(more: Bool = false) async {
        guard let account, let library else { return }
        let marker = contextID
        if more {
            await loadNotebook(more: true, account: account, library: library, marker: marker)
        } else {
            async let notes: Void = loadNotebook(more: false, account: account, library: library, marker: marker)
            async let reading: Void = loadReadingSummary(account: account, library: library, marker: marker)
            _ = await (notes, reading)
        }
    }
    func loadNotebookRecords(more: Bool = false, refresh: Bool = false) async {
        guard let account, let library else { return }
        if !more && !refresh && (notebookState.hasSnapshot || !notebookEntries.isEmpty || notebookCursor != nil) { return }
        await loadNotebook(more: more, account: account, library: library, marker: contextID, preservePages: refresh)
    }
    private func loadNotebook(more: Bool, account: CloudAccount, library: OfflineLibrary, marker: UUID, preservePages: Bool = false) async {
        guard marker == contextID, !notebookState.isLoading, !more || notebookCursor != nil else { return }
        let previous = notebookState
        let hadSnapshot = previous.hasSnapshot || !notebookEntries.isEmpty || notebookCursor != nil
        let requestedCursor = more ? notebookCursor : nil
        notebookState = .loading
        do {
            let query = "?limit=12" + (requestedCursor.map { "&cursor=" + CloudJSON.component($0) } ?? "")
            let data = try await cloud.data(path: "/api/library/notebook" + query, ownerID: account.id)
            try Task.checkCancellation()
            let notebook = try CloudJSON.decode(data)
            guard case .array = notebook["entries"], notebook["nextCursor"] == .null || notebook["nextCursor"].string != nil else { throw LibraryError.invalid(L("返回的笔记记录暂时无法读取。")) }
            guard marker == contextID else { return }
            let incoming = notebook["entries"].array
            if preservePages, hadSnapshot {
                let ids = Set(incoming.compactMap { $0["book"]["bookId"].string })
                notebookEntries = incoming + notebookEntries.filter { !ids.contains($0["book"]["bookId"].string ?? "") }
                notebookCursor = notebookCursor ?? notebook["nextCursor"].string
            } else if more {
                let ids = Set(incoming.compactMap { $0["book"]["bookId"].string })
                notebookEntries = notebookEntries.filter { !ids.contains($0["book"]["bookId"].string ?? "") } + incoming
                notebookCursor = notebook["nextCursor"].string
            } else { notebookEntries = incoming; notebookCursor = notebook["nextCursor"].string }
            notebookIncomplete = ((more || preservePages) && notebookIncomplete) || !notebook["failed"].array.isEmpty
            notebookState = notebookIncomplete ? .partial(L("部分书籍的记录暂未读取，当前列表可能不完整。请重试读取笔记。")) : .ready
            let snapshot: [String: CloudJSON] = ["entries": .array(notebookEntries), "nextCursor": notebookCursor.map(CloudJSON.string) ?? .null, "incomplete": .bool(notebookIncomplete)]
            do { try await library.cacheCloudView("notebook", data: CloudJSON.encode(snapshot)) }
            catch { if marker == contextID { notebookState = .partial(L("最新笔记已读取，但此设备暂未保存离线副本。请联网时重试。")) } }
        } catch {
            guard marker == contextID else { return }
            if Task.isCancelled || error is CancellationError { notebookState = previous; return }
            if hadSnapshot {
                notebookState = .cached(more ? L("下一页暂未读取，已载入的内容和翻页位置仍保留。\n") + error.localizedDescription : L("暂时无法更新，当前保留此前载入的笔记记录。\n") + error.localizedDescription)
            } else if let data = try? await library.cloudView("notebook"), let cached = try? CloudJSON.decode(data), case .array = cached["entries"] {
                guard marker == contextID else { return }
                notebookEntries = cached["entries"].array; notebookCursor = cached["nextCursor"].string
                notebookIncomplete = cached["incomplete"] == .bool(true)
                notebookState = .cached(L("暂时无法更新，当前显示此账号此前保存的笔记记录。") + (notebookIncomplete ? L("部分书籍记录仍待核对。") : "") + "\n" + error.localizedDescription)
            } else {
                guard marker == contextID else { return }
                notebookState = .failed(L("此设备没有可显示的离线笔记记录。读取失败不代表书房里没有笔记。\n") + error.localizedDescription)
            }
        }
    }
    private func resetReadingSummary() {
        summaryWorker?.cancel(); summaryWorker = nil; summaryWorkerID = nil
        summaryRequested = false; summaryRefreshRequested = false
        summary = .null; summaryState = .idle
    }
    private func loadReadingSummary(account: CloudAccount, library: OfflineLibrary, marker: UUID) async {
        guard marker == contextID else { return }
        summaryRequested = true; summaryRefreshRequested = true
        if let worker = summaryWorker { await worker.value; return }
        let id = UUID(); summaryWorkerID = id
        // The worker outlives an individual sheet task. A foreground refresh
        // during an older response sets one dirty bit and joins its follow-up.
        let worker = Task { @MainActor [weak self] in
            guard let self else { return }
            while self.contextID == marker, self.summaryWorkerID == id,
                  self.summaryRefreshRequested, !Task.isCancelled {
                self.summaryRefreshRequested = false
                await self.fetchReadingSummary(account: account, library: library, marker: marker)
            }
            if self.contextID == marker, self.summaryWorkerID == id { self.summaryWorker = nil; self.summaryWorkerID = nil }
        }
        summaryWorker = worker
        await worker.value
    }
    private func fetchReadingSummary(account: CloudAccount, library: OfflineLibrary, marker: UUID) async {
        guard marker == contextID, !summaryState.isLoading else { return }
        let previous = summaryState, hadSnapshot = summary != .null
        summaryState = .loading
        do {
            let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM"; formatter.locale = Locale(identifier: "en_US_POSIX")
            let query = "?month=" + formatter.string(from: Date()) + "&timeZone=" + CloudJSON.component(TimeZone.current.identifier)
            let data = try await cloud.data(path: "/api/library/reading-summary" + query, ownerID: account.id)
            try Task.checkCancellation()
            let value = try CloudJSON.decode(data)
            guard case .array = value["books"], value["allTime"]["durationSeconds"].number != nil else { throw LibraryError.invalid(L("返回的阅读记录暂时无法读取。")) }
            guard marker == contextID else { return }
            summary = value; summaryState = .ready
            do { try await library.cacheCloudView("summary", data: data) }
            catch { if marker == contextID { summaryState = .partial(L("最新阅读记录已读取，但此设备暂未保存离线副本。请联网时重试。")) } }
        } catch {
            guard marker == contextID else { return }
            if Task.isCancelled || error is CancellationError { summaryState = previous; return }
            if hadSnapshot { summaryState = .cached(L("暂时无法更新，当前保留此前载入的阅读记录。\n") + error.localizedDescription) }
            else if let data = try? await library.cloudView("summary"), let cached = try? CloudJSON.decode(data), case .array = cached["books"], cached["allTime"]["durationSeconds"].number != nil {
                guard marker == contextID else { return }
                summary = cached; summaryState = .cached(L("暂时无法更新，当前显示此账号此前保存的阅读记录。\n") + error.localizedDescription)
            } else {
                guard marker == contextID else { return }
                summaryState = .failed(L("此设备没有可显示的离线阅读记录，请重试读取。\n") + error.localizedDescription)
            }
        }
    }
    func readingNotesPreview(for session: ReaderSession) async throws -> ReadingNotesPreview? {
        guard reader === session, let owner = account?.id, session.book.cloud?.ownerID == owner,
              let ownership = readerOwnerships[session.book.id] else { return nil }
        let marker = contextID
        let preview = try await ownership.sync.readingNotesPreview(ownership.bookID, token: ownership.token)
        guard contextID == marker, reader === session, readerOwnerships[session.book.id]?.token == ownership.token,
              !Task.isCancelled else { throw CancellationError() }
        return preview
    }

    func resolvePosition(_ book: LocalBook, useDevice: Bool) async {
        guard reader == nil, openingBookID == nil, let sync else { return }
        let marker = contextID
        openingBookID = book.id
        defer { openingBookID = nil }
        do { try await sync.resolvePosition(book.id, useDevice: useDevice); if marker == contextID { await reload() } }
        catch { if marker == contextID { message = error.localizedDescription } }
    }
    func resolveActivePosition(useDevice: Bool) async {
        guard let current = reader, let library, let sync, let conflict = syncIssues[current.book.id] else { return }
        let marker = contextID
        let isCurrent = { self.contextID == marker && self.reader === current }
        do {
            if let confirmed = try await current.resolveOpenCloudPosition(conflict, useDevice: useDevice, storage: library,
                                                                           sync: sync, isCurrent: isCurrent) {
                syncIssues[current.book.id] = confirmed
            }
        } catch {
            if isCurrent() { current.message = error.localizedDescription }
        }
    }
    func upload(_ book: LocalBook) async {
        guard let account, let library, !busy, book.cloud == nil else { return }
        let marker = contextID; busy = true; status = L("正在上传原件到自己的书房…")
        let activity = LibraryImportActivity(filename: book.originalFilename)
        activity.allowReading(book); importActivity = activity
        activeBookID = book.id; activityCanCancel = false; activityProgress = nil
        defer { if marker == contextID { busy = false; migratingBookIDs = []; activeBookID = nil; activityCanCancel = false; activityProgress = nil } }
        do {
            let source = try await library.originalURL(book.id), attributes = try FileManager.default.attributesOfItem(atPath: source.path)
            let limit = CloudOriginalUploadPolicy.maximumBytes(filename: book.originalFilename)
            guard let size = attributes[.size] as? NSNumber, size.int64Value <= limit else { throw LibraryError.invalid(L("此格式的云端上传上限为 \(limit / 1024 / 1024) MB。本机原件与记录已保留，可继续离线阅读。")) }
            let read = Task.detached(priority: .utility) { try Task.checkCancellation(); return try Data(contentsOf: source, options: .mappedIfSafe) }
            let bytes = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
            var intent = try await library.pendingUpload(book.id, ownerID: account.id, sourceVersion: book.sourceVersion)
            if intent == nil {
                var policy = DuplicateImportPolicy.keep
                if let duplicate = try await cloud.duplicateOriginal(bytes, ownerID: account.id) {
                    guard marker == contextID else { return }
                    guard let choice = await chooseDuplicate(title: duplicate["title"].string ?? book.title) else { activity.stop(cancelled: true, message: L("已取消上传")); return }
                    guard marker == contextID else { return }
                    policy = choice
                    if choice == .keep { activity.finish(book: book); message = L("已保留云端原书，本机书籍与记录也仍保留。"); return }
                }
                intent = try await library.beginUpload(book.id, ownerID: account.id, sourceVersion: book.sourceVersion, policy: policy)
            }
            guard var transaction = intent, marker == contextID else { return }
            let duplicatePolicy = transaction.policy
            if transaction.bookID == nil {
                let result = try await cloud.uploadOriginal(bytes, filename: book.originalFilename, ownerID: account.id, duplicatePolicy: transaction.policy, operationID: transaction.operationID) { [weak self, weak activity] phase in
                    await MainActor.run {
                        guard let self, self.contextID == marker else { return }
                        switch phase {
                        case .preparing: activity?.showStatus(L("正在准备上传…"))
                        case .sending: activity?.showStatus(L("正在上传原件…"))
                        case .processing: activity?.showStatus(L("原件已传送，正在整理云端书籍…"))
                        }
                    }
                }
                guard marker == contextID, let id = result["bookId"].string, let version = result["contentVersion"].string else { throw LibraryError.invalid(L("上传回执不完整，请重新同步书架核对。")) }
                transaction = try await library.retainUploadReceipt(transaction, localBookID: book.id, bookID: id, contentVersion: version)
            }
            guard let id = transaction.bookID, let version = transaction.contentVersion else { throw LibraryError.invalid(L("上传恢复回执不完整。")) }
            func migrationNeedsReaderToClose(_ targetID: String?) -> Bool {
                let ids = Set([book.id] + (targetID.map { [$0] } ?? []))
                return reader.map { ids.contains($0.book.id) } == true || listening.session.map { ids.contains($0.book.id) } == true || openingBookID.map { ids.contains($0) } == true
            }
            func deferMigration() {
                activity.stop(cancelled: false, message: L("本机可继续阅读 · 阅读记录待迁移"))
                message = L("原件已上传，本次未迁移个人记录。请回到书房后重试上传，继续同步最新笔记、草稿和阅读位置；原件不会重复上传。")
            }
            let existingTargetID = books.first { $0.cloud?.bookID == id && $0.cloud?.contentVersion == version }?.id
            if duplicatePolicy != .new, migrationNeedsReaderToClose(existingTargetID) { deferMigration(); return }
            activity.showStatus(L("云端正文已就绪，正在同步阅读副本…"))
            await synchronize()
            await download(CloudShelfBook(id: id, title: book.title, author: book.author, contentVersion: version), openAfter: false, holdBusy: true)
            guard marker == contextID else { return }
            guard let target = books.first(where: { $0.cloud?.bookID == id && $0.cloud?.contentVersion == version }) else {
                activity.stop(cancelled: false, message: L("原件已上传，阅读副本待同步"))
                message = L("原件已上传，正文副本尚未下载完成。本机笔记与草稿仍保留，请同步书房后重试下载。"); return
            }
            if duplicatePolicy != .new, migrationNeedsReaderToClose(target.id) { deferMigration(); return }
            if duplicatePolicy == .new {
                try await library.finishUpload(transaction, localBookID: book.id)
                activity.finish(book: target)
                message = L("已作为新书加入云端，阅读记录独立保存。")
                return
            }
            // Reserve both identities before the next actor hop. A reader
            // cannot begin between the source snapshot and migration commit.
            migratingBookIDs = [book.id, target.id]
            let sourceState = try await library.state(book.id)
            let pendingTime = try await library.readingTimeLedger(bookID: book.id).pending
            guard marker == contextID else { return }
            let migration = try await library.migrateUploadedRecords(source: book, sourceState: sourceState, destination: target, readingTime: pendingTime)
            guard marker == contextID else { return }
            for row in migration.readingTimeSnapshots {
                if try await library.readingTimeLedger(bookID: target.id).pending.count >= 20 {
                    if let sync { try await sync.synchronize(target.id) }
                    guard marker == contextID else { return }
                    guard try await library.readingTimeLedger(bookID: target.id).pending.count < 20 else {
                        throw LibraryError.invalid(L("已有阅读时段尚未同步，请联网后重试上传。完整历史仍保留在原来的本机书中。"))
                    }
                }
                try await library.retainReadingTime(row, bookID: target.id)
                guard marker == contextID else { return }
            }
            if let sync { try await sync.synchronize(target.id) }
            guard marker == contextID else { return }
            let pendingReadingTime = try await library.readingTimeLedger(bookID: target.id).pending.count
            await reload()
            guard marker == contextID else { return }
            if pendingReadingTime > 0 {
                activity.finish(book: target)
                message = L("原件已加入云端书房，还有 \(pendingReadingTime) 个阅读时段待同步。完整历史、笔记与草稿仍保留在原来的本机书中。")
                return
            }
            if migration.unresolvedCount == 0 { try await library.finishUpload(transaction, localBookID: book.id) }
            activity.finish(book: target)
            if migration.unresolvedCount > 0 {
                message = L("原件已上传，能核对原句的记录已同步；还有 \(migration.unresolvedCount) 条引用需要核对，已完整保留在原来的本机书中。")
            }
        } catch {
            if marker == contextID {
                activity.stop(cancelled: false, message: L("尚未完成上传：\(error.localizedDescription)"))
                message = L("尚未完成上传：\(error.localizedDescription)")
            }
        }
    }
    func chooseDuplicate(title: String) async -> DuplicateImportPolicy? {
        await withCheckedContinuation { continuation in
            duplicateRequest = DuplicateImportRequest(title: title, completion: { continuation.resume(returning: $0) })
        }
    }
    func resolveDuplicate(_ choice: DuplicateImportPolicy?) {
        let request = duplicateRequest; duplicateRequest = nil; request?.completion(choice)
    }
    func importFile(_ url: URL) {
        guard !busy, let library else { return }
        let access = IncomingBookFile(url), marker = contextID
        busy = true
        Task {
            do {
                let existing = try await library.duplicate(for: url)
                guard marker == contextID else { return }
                let choice: DuplicateImportPolicy
                if let existing {
                    guard let selected = await chooseDuplicate(title: existing.title) else { busy = false; return }
                    choice = selected
                } else { choice = .keep }
                guard marker == contextID else { return }
                busy = false
                let operationID = UUID()
                startImport(filename: url.lastPathComponent) { library, progress in
                    defer { withExtendedLifetime(access) {} }
                    return try await library.importFile(url, duplicatePolicy: choice, operationID: operationID, progress: progress)
                }
            } catch {
                if marker == contextID { busy = false; message = error.localizedDescription }
            }
        }
    }
    private func startImport(filename: String, operation: @escaping @Sendable (OfflineLibrary, @escaping @Sendable (ImportProgress) -> Void) async throws -> LocalBook) {
        guard !busy, let library else { return }
        let activity = LibraryImportActivity(filename: filename)
        importActivity = activity
        busy = true; status = L("正在保留原件…"); activityCanCancel = true; activeBookID = nil; activityProgress = nil
        let marker = contextID
        importTask = Task {
            defer {
                if marker == contextID { busy = false; importTask = nil; activityCanCancel = false; activityProgress = nil }
            }
            do {
                let book = try await operation(library) { [weak activity] update in
                    Task { @MainActor in activity?.receive(update) }
                }
                guard marker == contextID else { return }
                // Publication is complete. A late cancellation cannot undo it.
                activityCanCancel = false
                await reload()
                guard marker == contextID else { return }
                if !books.contains(where: { $0.id == book.id }) { books.insert(book, at: 0) }
                activity.finish(book: book)
            } catch {
                guard marker == contextID else { return }
                activity.stop(cancelled: Task.isCancelled || error is CancellationError, message: error.localizedDescription)
                await reload()
            }
        }
    }
    func cancelImport() {
        guard activityCanCancel else { return }
        importTask?.cancel(); downloadTask?.cancel()
    }
    func retry(_ job: ImportJob) {
        startImport(filename: job.filename) { library, progress in
            try await library.retry(job.id, progress: progress)
        }
    }
    func presentShelfBookFeed(_ book: LocalBook) {
        guard reader == nil, shelfBookFeed == nil, shelfBookFeedContinuation == nil, openingBookID == nil,
              let current = books.first(where: { $0.id == book.id && $0.sourceVersion == book.sourceVersion }),
              current.cloud?.ownerID == nil || current.cloud?.ownerID == account?.id,
              let entry = BookFeedCatalog.entry(for: current) else { return }
        shelfBookFeed = ShelfBookFeedRequest(book: current, entry: entry, contextID: contextID, owner: account?.id ?? "device")
    }

    func openBookFeedSource(_ source: BookFeedSource, book: LocalBook) async -> Bool {
        let marker = contextID
        guard openingBookID == nil else { return false }
        await open(book, destination: .bookFeed(source))
        return marker == contextID && reader?.book.id == book.id && reader?.currentAnchor == source.anchor
    }

    enum AnswerSourceAccess {
        case downloaded(LocalBook)
        case downloadable(CloudShelfBook)
    }

    func answerSourceAccess(_ source: ChatAnswerSource) -> AnswerSourceAccess? {
        guard let owner = account?.id else { return nil }
        let copies = books.filter { book in
            guard let identity = book.cloud, identity.ownerID == owner else { return false }
            return source.matches(bookID: identity.bookID, version: identity.contentVersion)
        }
        if let cached = copies.first(where: { source.destination(in: $0) != nil }) { return .downloaded(cached) }
        if copies.contains(where: { !$0.hasOnlySomeChapters }) { return nil }
        return cloudBooks.first { source.matches(bookID: $0.id, version: $0.contentVersion) }.map(AnswerSourceAccess.downloadable)
    }

    func openAnswerSource(_ source: ChatAnswerSource) async -> Bool {
        guard reader == nil, !busy, let access = answerSourceAccess(source) else { return false }
        let marker = contextID
        switch access {
        case .downloaded(let book):
            await open(book, destination: .answer(source))
        case .downloadable(let remote):
            await openCloudBook(remote, destination: .answer(source))
        }
        guard marker == contextID, readerOpensFromAnswer, let openedBook = reader?.book else { return false }
        return source.destination(in: openedBook) != nil
    }

    func openReflection(_ item: ReadingReflection, localOnly: Bool) async -> Bool {
        guard let passage = item.passageId, reader == nil, !busy else { return false }
        let marker = contextID
        let destination = ReaderOpeningDestination.reflection(item, localOnly)
        if let local = books.first(where: destination.canOpen) {
            await open(local, destination: destination)
        } else if !localOnly, let remote = (cloudBooks + (accountShelf?.archivedBooks ?? [])).first(where: {
            $0.id == item.bookId && $0.contentVersion == item.contentVersion
        }) {
            await openCloudBook(remote, destination: destination, passageID: passage,
                isCurrent: { self.contextID == marker && !Task.isCancelled })
        } else { return false }
        return marker == contextID && reader?.currentAnchor?.passageID == passage
    }

    private enum ReaderOpeningDestination {
        case bookFeed(BookFeedSource)
        case answer(ChatAnswerSource)
        case passage(ReadingAnchor)
        case reflection(ReadingReflection, Bool)

        var requestedAnchor: ReadingAnchor? {
            switch self {
            case .bookFeed(let source): source.anchor
            case .answer(let source): source.requestedAnchor
            case .passage(let anchor): anchor
            case .reflection: nil
            }
        }

        var continuesShelfFeed: Bool {
            if case .bookFeed = self { return true }
            return false
        }
        var opensFromAnswer: Bool {
            if case .answer = self { return true }
            return false
        }

        func canOpen(_ book: LocalBook) -> Bool {
            switch self {
            case .bookFeed(let source): BookFeedCatalog.entry(for: book)?.source == source
            case .answer(let source): source.destination(in: book) != nil
            case .reflection(let item, let local): item.reflectionAnchor(in: book, localOnly: local) != nil
            case .passage(let anchor):
                book.chapters.contains { chapter in
                    chapter.id == anchor.chapterID && chapter.passages.contains {
                        $0.id == anchor.passageID && (0...$0.text.unicodeScalars.count).contains(anchor.characterOffset)
                    }
                }
            }
        }

        @MainActor func go(in session: ReaderSession) -> Bool {
            switch self {
            case .bookFeed(let source): return session.followBookFeedSource(source)
            case .answer(let source):
                guard let target = source.destination(in: session.book) else { return false }
                session.go(to: target.chapterIndex, anchor: target.anchor)
                return true
            case .reflection(let item, let local):
                guard let target = item.reflectionAnchor(in: session.book, localOnly: local) else { return false }
                session.go(to: target.index, anchor: target.anchor)
                return true
            case .passage(let anchor):
                guard canOpen(session.book), let index = session.book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return false }
                session.go(to: index, anchor: anchor)
                return true
            }
        }
    }

    func open(_ book: LocalBook) async {
        await open(book, destination: nil)
    }

    private func open(_ book: LocalBook, destination: ReaderOpeningDestination?, introducesReading: Bool = false,
                      isCurrent: () -> Bool = { true }) async {
        guard isCurrent(), let library, openingBookID == nil, shelfBookFeed == nil,
              shelfBookFeedContinuation == nil || destination?.continuesShelfFeed == true else { return }
        guard !migratingBookIDs.contains(book.id) else { message = L("正在同步这本书的个人记录，完成后即可打开。其他书籍仍可阅读。"); return }
        readerSurfaceMode = .reading; listeningOpensContents = false
        if let retained = listening.session, retained.book.id == book.id, retained.book.sourceVersion == book.sourceVersion {
            if let destination {
                guard retained.book.cloud == book.cloud, destination.go(in: retained) else { return }
                // Keep narration playing at its own position after an explicit
                // reading jump from the shelf.
                listening.speech?.userNavigated()
            } else if listening.opensInReader {
                listening.speech?.following = true
            }
            configurePublicCatalogPresentation(retained)
            readerOpensFromAnswer = destination?.opensFromAnswer == true
            readerFeedVisit = destination?.continuesShelfFeed == true ? shelfBookFeedContinuation?.visit : nil
            reader = retained
            return
        }
        let marker = contextID
        openingBookID = book.id
        defer { openingBookID = nil }
        if let current = reader {
            current.finishReadingTime()
            guard await current.flushReadingTime() else { return }
            let receipt = await current.flush()
            guard marker == contextID, current.isCurrent(receipt) else { return }
        }
        let token = UUID(), sync = self.sync
        var presented = false
        if let sync { await sync.claimReadingBook(book.id, token: token, opening: true) }
        defer { if !presented, let sync { Task { await sync.releaseReadingBook(book.id, token: token) } } }
        do {
            let opening = try await library.readingOpening(book.id), verified = opening.book
            guard marker == contextID, !Task.isCancelled, isCurrent() else { return }
            guard verified.cloud?.ownerID == nil || verified.cloud?.ownerID == account?.id else { throw LibraryError.invalid(L("这本书不属于当前账号。")) }
            if let destination {
                guard verified.cloud == book.cloud,
                      verified.cloud != nil || verified.sourceVersion == book.sourceVersion,
                      destination.canOpen(verified) else { return }
            }
            let metadata = try await library.cloudMetadata(book.id)
            guard marker == contextID, !Task.isCancelled, isCurrent() else { return }
            syncIssues[book.id] = metadata
            try await library.setLastOpenedBook(book.id)
            guard marker == contextID else { return }
            lastOpenedLocalID = book.id
            let store: any ReaderStateStore = verified.cloud != nil && sync != nil ? CloudReaderStateStore(library: library, sync: sync!) : library
            guard marker == contextID, !Task.isCancelled, isCurrent() else { return }
            let session = ReaderSession(book: verified, state: opening.state, original: opening.original, directory: opening.directory,
                                        library: store, preferencesStore: library, preparation: opening.preparation)
            if verified.usesChapterCache == true {
                session.setChapterLoader(CloudChapterLoader(client: cloud, library: library, book: verified))
            }
            if let destination, !destination.go(in: session) { return }
            configurePublicCatalogPresentation(session)
            let openingIntent = session.openingIntentRevision
            readerOpensFromAnswer = destination?.opensFromAnswer == true
            if introducesReading, let owner = account?.id {
                firstReadingGuideSessionID = session.id
                UserDefaults.standard.set(true, forKey: Self.firstReadingGuideKey(owner))
            }
            readerFeedVisit = destination?.continuesShelfFeed == true ? shelfBookFeedContinuation?.visit : nil
            reader = session
            if let sync { readerOwnerships[book.id] = ReadingOwnership(bookID: book.id, token: token, sync: sync) }
            presented = true
            openingMaintenance = Task { [weak self, weak session] in
                // Let the published local reader reach presentation before
                // unrelated package work and cloud requests begin.
                await Task.yield()
                guard let self, let session else { return }
                do {
                    try await library.verifyReadingOpening(opening)
                    guard !Task.isCancelled, marker == self.contextID, (self.reader === session || self.listening.retains(session)) else { return }
                    session.completePackageVerification()
                    session.prefetchNextChapter()
                } catch is CancellationError { return }
                catch {
                    guard !Task.isCancelled, marker == self.contextID, (self.reader === session || self.listening.retains(session)) else { return }
                    let failure = error.localizedDescription
                    // Freeze the exact live snapshot before the actor hop so a
                    // late viewport/note callback cannot alter recovery work.
                    session.failPackageVerification(failure)
                    // ReaderScreen may already be gone while the app keeps listening.
                    if self.listening.retains(session) { self.listening.stop() }
                    var retained = false
                    do { try await library.retainReaderOpeningRecovery(session.openingRecoverySnapshot, opening: opening); retained = true }
                    catch { /* Keep the exact session in memory; repair UI offers an export before exit. */ }
                    guard marker == self.contextID else { return }
                    session.failPackageVerification(failure, recoveryRetained: retained)
                    return
                }
                guard let identity = verified.cloud, let sync, marker == self.contextID, (self.reader === session || self.listening.retains(session)),
                      await self.cloud.activeAccount()?.id == identity.ownerID else { return }
                var accepted: ReadingPositionRecovery?
                do {
                    if destination == nil, let position = try await sync.openingPosition(book.id, token: token, checkpoint: opening.state),
                       !Task.isCancelled, marker == self.contextID, (self.reader === session || self.listening.retains(session)),
                       await session.loadOpeningPositionChapter(position, from: library, checkpoint: opening.state, intent: openingIntent),
                       !Task.isCancelled, marker == self.contextID, (self.reader === session || self.listening.retains(session)) {
                        let deviceAnchor = session.currentAnchor
                        if let anchor = deviceAnchor, anchor != position.anchor {
                            try await library.retainPositionRecovery(ReadingPositionRecovery(anchor: anchor, activityAt: opening.state.lastActivityAt, revision: 0, origin: "device"), bookID: book.id)
                        }
                        guard !Task.isCancelled, marker == self.contextID, (self.reader === session || self.listening.retains(session)),
                              session.canResumeOpening(opening.state, intent: openingIntent) else {
                            try await sync.finishOpening(book.id, token: token); return
                        }
                        session.resumeOpening(position)
                        let receipt = await session.flush()
                        if marker == self.contextID, (self.reader === session || self.listening.retains(session)), session.isCurrent(receipt),
                           session.currentAnchor == position.anchor, session.state.lastActivityAt == position.activityAt {
                            accepted = position
                            // Small differences need no announcement. The original
                            // checkpoint remains recoverable even without a notice.
                            if let anchor = deviceAnchor,
                               anchor.chapterID != position.anchor.chapterID || anchor.passageID != position.anchor.passageID || abs(anchor.characterOffset - position.anchor.characterOffset) > 240 {
                                session.openingPositionUndo = anchor
                            }
                        }
                    }
                    try await sync.finishOpening(book.id, token: token, accepted: accepted)
                } catch {
                    try? await sync.finishOpening(book.id, token: token)
                    // Offline/auth/invalid responses leave the local page intact.
                }
                guard !Task.isCancelled, marker == self.contextID, (self.reader === session || self.listening.retains(session)) else { return }
                self.syncIssues[book.id] = try? await library.cloudMetadata(book.id)

            }
        } catch { if marker == contextID { message = L("暂时无法打开这本书：\(error.localizedDescription) 可在书籍详情中校验或修复。") } }
    }

    private func releaseUnusedReadingOwnerships() {
        let released = readerOwnerships.values.filter { owner in
            reader?.book.id != owner.bookID && listening.session?.book.id != owner.bookID
        }
        for owner in released {
            readerOwnerships[owner.bookID] = nil
            Task { await owner.sync.releaseReadingBook(owner.bookID, token: owner.token) }
        }
    }
    private func listeningBookIsVisible(_ id: String) -> Bool {
        LibraryPresentation.items(local: books, cloud: cloudBooks, snapshot: accountShelf,
            localArchivedIDs: localArchivedIDs, pendingActions: accountActions, includeCatalog: true).contains { $0.local?.id == id }
    }
    private func reconcileListeningVisibility() {
        if let session = listening.session, !listeningBookIsVisible(session.book.id) { listening.stop() }
    }
    func awaitListeningRestoration() async { await listeningRestoreTask?.value }
    private func restoreListeningIfNeeded() async {
        guard !listeningRestoreAttempted, listening.session == nil, let library else { return }
        listeningRestoreAttempted = true
        let marker = contextID, intent = listening.intentRevision
        do {
            guard let resume = try await library.listeningResume(), listeningBookIsVisible(resume.bookID) else { return }
            guard marker == contextID, intent == listening.intentRevision, reader == nil, openingBookID == nil else { return }
            let opening = try await library.readingOpening(resume.bookID)
            try await library.verifyReadingOpening(opening)
            guard marker == contextID, intent == listening.intentRevision, reader == nil, openingBookID == nil,
                  listening.session == nil, listeningBookIsVisible(resume.bookID),
                  opening.book.sourceVersion == resume.sourceVersion,
                  opening.book.cloud?.ownerID == nil || opening.book.cloud?.ownerID == account?.id else { return }
            let token = UUID(), sync = self.sync
            let store: any ReaderStateStore = opening.book.cloud != nil && sync != nil
                ? CloudReaderStateStore(library: library, sync: sync!) : library
            let session = ReaderSession(book: opening.book, state: opening.state, original: opening.original,
                directory: opening.directory, library: store, preferencesStore: library, preparation: opening.preparation)
            configurePublicCatalogPresentation(session)
            session.completePackageVerification()
            // Cached translations are read locally; restoration never starts generation.
            if let rows = try? await library.readingTranslations(bookID: opening.book.id, targetLanguage: session.translationSettings.targetLanguage) {
                session.updateTranslations(rows)
            }
            guard !Task.isCancelled, marker == contextID, intent == listening.intentRevision,
                  reader == nil, openingBookID == nil, listening.session == nil, listeningBookIsVisible(resume.bookID) else { return }
            if let sync { await sync.claimReadingBook(resume.bookID, token: token) }
            var retained = false
            defer { if !retained, let sync { Task { await sync.releaseReadingBook(resume.bookID, token: token) } } }
            guard !Task.isCancelled, marker == contextID, intent == listening.intentRevision,
                  reader == nil, openingBookID == nil, listening.session == nil, listeningBookIsVisible(resume.bookID) else { return }
            if let sync { readerOwnerships[resume.bookID] = ReadingOwnership(bookID: resume.bookID, token: token, sync: sync) }
            retained = true
            listening.restore(session, speech: ReaderSpeech(), resume: resume, library: library)
        } catch {
            // Optional startup work leaves the saved listening position available
            // for a later open. An explicit open can surface an actionable failure.
        }
    }

    var recentShelfItem: LibraryShelfItem? { latestShelfItem(includingFinished: true) }
    var continuingShelfItem: LibraryShelfItem? { latestShelfItem(includingFinished: false) }

    static func firstReadingGuideKey(_ owner: String) -> String { "leafhour.reading.arrival.v1." + owner }

    /// Cached reading can resume before the network. An unopened sample requires a complete account shelf.
    @discardableResult
    func openReadingOnArrival(allowCloud: Bool, isCurrent: () -> Bool) async -> Bool {
        guard opensReadingOnArrival, isCurrent(), let owner = account?.id, reader == nil, !busy,
              incomingBookRequest == nil, openingBookID == nil, openingCloudBookID == nil else { return false }
        if let recent = continuingShelfItem {
            if let local = recent.local {
                await open(local, destination: nil, isCurrent: isCurrent)
                return true
            }
            if allowCloud, let remote = recent.cloud {
                await openCloudBook(remote, isCurrent: isCurrent)
                return true
            }
            return false
        }
        guard allowCloud, let shelf = accountShelf, shelf.ownerID == owner, shelf.isAuthoritative,
              !UserDefaults.standard.bool(forKey: Self.firstReadingGuideKey(owner)),
              books.isEmpty, jobs.isEmpty, shelf.archivedBooks.isEmpty,
              shelf.books.allSatisfy({ $0.inMyShelf == nil && $0.visibility == "public" && $0.readingStatus == .unread }),
              let sample = shelf.books.first(where: { $0.id == "gutenberg-alice" }) else { return false }
        await openCloudBook(sample, destination: nil, introducesReading: true, isCurrent: isCurrent)
        return true
    }

    private func latestShelfItem(includingFinished: Bool) -> LibraryShelfItem? {
        let items = LibraryPresentation.items(local: books, cloud: cloudBooks, snapshot: accountShelf, localArchivedIDs: localArchivedIDs, pendingActions: accountActions).filter { includingFinished || $0.readingStatus != .finished }
        let candidates = items.map { item in ReadingRecency.Candidate(id: item.id, activityAt: ReadingRecency.maximum([item.cloud?.activityAt, item.local.flatMap { localActivity[$0.id] }])) }
        guard let recent = ReadingRecency.latest(candidates) else {
            guard let lastOpenedLocalID else { return nil }
            return items.first { $0.local?.id == lastOpenedLocalID }
        }
        return items.first { $0.id == recent.id }
    }
    /// Reuses the durable account queue; a bulk change drains only once.
    func changeShelfVisibility(_ items: [LibraryShelfItem], archived: Bool) async {
        guard let library, !busy else { return }
        let marker = contextID
        var accountArchived = accountShelf?.archivedBookIDs ?? []
        for pending in accountActions where !pending.conflict {
            switch pending.action {
            case .archive(let id): accountArchived.insert(id)
            case .restore(let id): accountArchived.remove(id)
            default: break
            }
        }
        // An older downloaded copy can also be hidden by its account book's
        // archive. Recovering that copy must recover the account entry too.
        let cloudIDs = Set(items.filter {
            !$0.isAdditionalVersion || (!archived && $0.accountBookID.map { accountArchived.contains($0) } == true)
        }.compactMap(\.accountBookID))
        let localIDs = Set(items.filter { $0.isAdditionalVersion || $0.accountBookID == nil }.compactMap { $0.local?.id })
        do {
            if !cloudIDs.isEmpty {
                guard let owner = account?.id, let shelf = accountShelf, shelf.isAuthoritative else {
                    throw LibraryError.invalid(L("请先连接书房，读取此账号的最新书架。"))
                }
                for id in cloudIDs.sorted() {
                    guard marker == contextID else { return }
                    try await library.enqueueAccountAction(ownerID: owner, action: archived ? .archive(bookID: id) : .restore(bookID: id), baseRevision: shelf.revision)
                }
                guard marker == contextID else { return }
                accountActions = try await library.accountActions(ownerID: owner)
            }
            guard marker == contextID else { return }
            if !localIDs.isEmpty { try await library.setLocalArchived(localIDs, archived: archived) }
            guard marker == contextID else { return }
            localArchivedIDs = try await library.localArchivedBookIDs()
            if archived, let active = listening.session?.book,
               localIDs.contains(active.id) || active.cloud.map({ cloudIDs.contains($0.bookID) }) == true {
                listening.stop()
            }
            if !cloudIDs.isEmpty { await synchronize() }
        } catch { if marker == contextID { message = error.localizedDescription } }
    }
    func changeAccountShelf(_ action: AccountShelfAction) async {
        guard let owner = account?.id, let library, let shelf = accountShelf, shelf.isAuthoritative else { message = L("请先连接书房，读取此账号的最新书架。"); return }
        let marker = contextID
        do {
            try await library.enqueueAccountAction(ownerID: owner, action: action, baseRevision: shelf.revision)
            guard marker == contextID else { return }
            accountActions = try await library.accountActions(ownerID: owner)
            await synchronize()
        } catch { if marker == contextID { message = error.localizedDescription } }
    }
    func retryAccountShelf(_ action: PendingAccountShelfAction) async {
        guard let owner = account?.id, action.ownerID == owner, let library else { return }
        let marker = contextID
        do {
            let latest = try await cloud.accountShelf(ownerID: owner)
            guard marker == contextID, latest.isAuthoritative else { return }
            publishAccountShelf(latest)
            try await library.cacheCloudView("shelf", data: latest.cacheData())
            try await library.retryAccountAction(action.id, ownerID: owner, baseRevision: latest.revision)
            accountActions = try await library.accountActions(ownerID: owner)
            await synchronize()
        } catch { if marker == contextID { message = error.localizedDescription } }
    }
    func discardAccountShelf(_ action: PendingAccountShelfAction) async {
        guard let owner = account?.id, action.ownerID == owner, let library else { return }
        let marker = contextID
        do {
            try await library.discardAccountAction(action.id, ownerID: owner)
            guard marker == contextID else { return }
            accountActions = try await library.accountActions(ownerID: owner)
        } catch { if marker == contextID { message = error.localizedDescription } }
    }
    private func drainAccountActions(ownerID: String, library: OfflineLibrary, marker: UUID) async {
        do {
            guard !(try await library.accountActions(ownerID: ownerID)).isEmpty else { return }
            while let pending = try await library.accountActions(ownerID: ownerID).first(where: { !$0.conflict }) {
                guard marker == contextID else { return }
                do {
                    let revision = try await cloud.performAccountAction(pending)
                    guard marker == contextID else { return }
                    try await library.acknowledgeAccountAction(pending, revision: revision)
                } catch {
                    guard marker == contextID else { return }
                    try await library.failAccountAction(pending, conflict: (error as? CloudRequestError)?.status == 409, message: error.localizedDescription)
                    break
                }
            }
            guard marker == contextID else { return }
            accountActions = try await library.accountActions(ownerID: ownerID)
            let latest = try await cloud.accountShelf(ownerID: ownerID)
            guard marker == contextID else { return }
            publishAccountShelf(latest)
            try await library.cacheCloudView("shelf", data: latest.cacheData())
        } catch { if marker == contextID { syncHasWarning = true; syncStatus = L("书架调整仍保存在此设备：") + error.localizedDescription } }
    }
}

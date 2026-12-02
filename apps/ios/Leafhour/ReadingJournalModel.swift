import SwiftUI
import LeafhourCore

enum JournalScope: String, CaseIterable, Identifiable {
    case all, account, device, macOS
    var id: Self { self }
    var title: String {
        switch self {
        case .all: L("全部")
        case .account: L("网页")
        case .device: "iOS"
        case .macOS: "macOS"
        }
    }
    var platform: String? {
        switch self {
        case .all: nil
        case .account: "web"
        case .device: "ios"
        case .macOS: "macos"
        }
    }
    var includesLocal: Bool { self == .all || self == .device }
}

struct JournalBookmark: Identifiable {
    let book: LocalBook
    let bookmark: ReaderBookmark
    var id: String { book.id + ":" + bookmark.id.uuidString }
    var title: String { bookmark.name ?? book.chapters.first { $0.id == bookmark.anchor.chapterID }?.title ?? L("书签") }
}

@MainActor @Observable final class ReadingJournalModel {
    private(set) var months: [String: CloudJSON] = [:]
    private(set) var state: AccountRecordsState = .idle
    private(set) var localNotes: [ReadingJournal.Note] = []
    private(set) var localBooks: [LocalBook] = []
    private(set) var savedBookmarks: [JournalBookmark] = []
    private var hasAccount = false
    private(set) var intervals: [ReadingJournal.Interval] = []
    private var hasDeviceSnapshot = false
    private var availableTimeBooks: Set<String> = []
    private(set) var hasCompleteDeviceNotes = false
    private var context: UUID?
    private var scope: JournalScope?
    private var request = UUID()
    private(set) var calendar = Calendar.current

    @ObservationIgnored private var worker: Task<Void, Never>?
    private var workerKey: String?
    private var fetchedAt: [String: Date] = [:]
    private var freshnessDay: String?
    private var freshnessRevision: UInt = 0
    private var diskCache: [String: CloudJSON] = [:]
    private var loadedDiskCache = false
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let timeZone: () -> TimeZone

    init(now: @escaping () -> Date = Date.init, timeZone: @escaping () -> TimeZone = { .current }) {
        self.now = now; self.timeZone = timeZone
    }

    func load(_ model: LibraryModel, scope: JournalScope, month: Date, recent: Bool, refresh: Bool = false) async {
        let marker = model.importAccountContext, zone = timeZone(), instant = now()
        hasAccount = model.account != nil
        if context != marker || calendar.timeZone.identifier != zone.identifier {
            worker?.cancel(); worker = nil; workerKey = nil
            months = [:]; localNotes = []; localBooks = []; savedBookmarks = []; intervals = []; state = .idle
            hasDeviceSnapshot = false; availableTimeBooks = []; hasCompleteDeviceNotes = false
            fetchedAt = [:]; diskCache = [:]; loadedDiskCache = false; freshnessDay = nil
            context = marker; self.scope = scope
        }
        calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let day = ReadingJournal.dayKey(instant, calendar: calendar)
        if freshnessDay != day || freshnessRevision != model.readingJournalRevision {
            fetchedAt = [:]; freshnessDay = day; freshnessRevision = model.readingJournalRevision
        }
        var wanted = Set([ReadingJournal.monthKey(month, calendar: calendar)])
        if recent { wanted.formUnion(ReadingJournal.lastSevenDays(ending: instant, calendar: calendar).map { ReadingJournal.monthKey($0, calendar: calendar) }) }
        let keys = ["device"] + (hasAccount ? wanted.sorted() : [])
        let key = marker.uuidString + scope.rawValue + zone.identifier + day + String(freshnessRevision) + keys.joined(separator: ",")
        if !refresh, workerKey == key, let worker { await worker.value; return }
        if !refresh, keys.allSatisfy({ key in
            guard let date = fetchedAt[key] else { return false }
            let elapsed = instant.timeIntervalSince(date)
            return elapsed >= 0 && elapsed < 30
        }) { return }
        worker?.cancel()
        let request = UUID(); self.request = request; workerKey = key
        let task = Task { @MainActor in
            await self.loadSnapshot(model, scope: scope, wanted: wanted, marker: marker, request: request)
        }
        worker = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if self.request == request { worker = nil; workerKey = nil }
    }

    private func loadSnapshot(_ model: LibraryModel, scope: JournalScope, wanted: Set<String>, marker: UUID, request: UUID) async {
        let previous = state
        // Existing measurements stay visible during refresh. Loading chrome is only for an unknown first read.
        let hasVisibleSnapshot = hasDeviceSnapshot && (!hasAccount || wanted.allSatisfy { months[$0] != nil })
        if !hasVisibleSnapshot { state = .loading }
        guard let library = model.library else { state = .failed(L("书房尚未打开，请稍后重试。")); return }
        func current() -> Bool { self.request == request && model.importAccountContext == marker && !Task.isCancelled }
        var deviceFailed = false
        do {
                let books = try await library.books()
                var notes: [ReadingJournal.Note] = [], bookmarks: [JournalBookmark] = [], rows: [ReadingJournal.Interval] = [], failed = 0
                var available = Set<String>(), missingTime = false, missingNotes = false
                for book in books {
                    guard current() else { return }
                    do {
                        let state = try await library.state(book.id)
                        let metadata = try await library.cloudMetadata(book.id)
                        notes += ReadingJournal.localNotes(book: book, state: state, remoteNoteIDs: metadata.syncedNotes)
                        bookmarks += (state.bookmarks ?? []).map { JournalBookmark(book: book, bookmark: $0) }
                    } catch { failed += 1; missingNotes = true; notes += localNotes.filter { $0.bookID == book.id }; bookmarks += savedBookmarks.filter { $0.book.id == book.id } }
                    do {
                        for snapshot in try await library.readingTimeLedger(bookID: book.id).snapshots {
                            rows += snapshot.segments.map { ReadingJournal.Interval(bookID: book.cloud?.bookID ?? book.id, start: $0.startedAt, end: $0.endedAt) }
                        }
                        available.insert(book.cloud?.bookID ?? book.id)
                    } catch {
                        failed += 1; rows += intervals.filter { $0.bookID == (book.cloud?.bookID ?? book.id) }
                        if availableTimeBooks.contains(book.cloud?.bookID ?? book.id) { available.insert(book.cloud?.bookID ?? book.id) } else { missingTime = true }
                    }
                }
                guard current() else { return }
                localBooks = books; savedBookmarks = bookmarks.sorted { $0.bookmark.modifiedAt > $1.bookmark.modifiedAt }; localNotes = notes.sorted { ($0.date ?? .distantFuture) > ($1.date ?? .distantFuture) }; intervals = rows
                availableTimeBooks = available; hasDeviceSnapshot = !missingTime; hasCompleteDeviceNotes = !missingNotes
                deviceFailed = failed > 0
                state = failed > 0 ? .partial(L("部分本机记录暂未读取，原文件仍保留。")) : .ready
                if failed == 0 { fetchedAt["device"] = now() }
        } catch {
            deviceFailed = true
            if current() { state = previous.hasSnapshot ? .cached(L("暂时无法更新，保留此前载入的记录。")) : .failed(L("暂时无法读取阅读记录，请重试。")) }
        }
        guard let account = model.account else { return }
        let zone = calendar.timeZone.identifier, validationCalendar = calendar
        if !loadedDiskCache {
            if let data = try? await library.cloudView("journal"), let saved = try? CloudJSON.decode(data) {
                guard current() else { return }
                diskCache = saved.object
            }
            guard current() else { return }
            loadedDiskCache = true
        }
        // Publish all available months together before starting either network read.
        for month in wanted {
            if months[month] == nil, let cached = diskCache[zone + ":" + month],
               (try? ReadingJournal.validateMonth(cached, month: month, calendar: validationCalendar)) != nil { months[month] = cached }
        }
        if wanted.allSatisfy({ months[$0] != nil }) { state = .ready }
        var failed = false
        let cloud = model.cloud
        await withTaskGroup(of: (String, CloudJSON?).self) { group in
            for month in wanted.sorted() {
                group.addTask {
                    do {
                        let data = try await cloud.data(path: "/api/library/reading-summary?month=" + month + "&timeZone=" + CloudJSON.component(zone), ownerID: account.id)
                        let value = try CloudJSON.decode(data)
                        try ReadingJournal.validateMonth(value, month: month, calendar: validationCalendar)
                        return (month, value)
                    } catch { return (month, nil) }
                }
            }
            for await (month, value) in group {
                guard current() else { group.cancelAll(); continue }
                if let value {
                    months[month] = value; diskCache[zone + ":" + month] = value; fetchedAt[month] = now()
                    if wanted.allSatisfy({ months[$0] != nil }) { state = .ready }
                } else { failed = true }
            }
        }
        guard current() else { return }
        let available = wanted.contains { months[$0] != nil }
        if deviceFailed {
            state = .partial(failed ? L("部分 iOS 与云端记录暂未读取，原文件与已载入内容仍保留。") : L("部分 iOS 记录暂未读取，已保留载入的内容。"))
        } else {
            state = failed ? (available ? .cached(L("部分阅读日历暂未更新，保留已载入的记录。")) : .failed(L("暂时无法读取阅读日历，请重试。"))) : .ready
        }
        let kept = Dictionary(uniqueKeysWithValues: diskCache.keys.sorted().suffix(24).compactMap { key in diskCache[key].map { (key, $0) } })
        do { try await library.cacheCloudView("journal", data: JSONEncoder().encode(CloudJSON.object(kept))) }
        catch { if current(), !failed { state = .partial(L("记录已读取，此设备的离线副本暂未保存。")) } }
    }
    func matches(_ model: LibraryModel) -> Bool { context == model.importAccountContext }
    func notes(_ model: LibraryModel, scope: JournalScope) -> [ReadingJournal.Note] {
        guard matches(model) else { return [] }
        let ids = Dictionary(uniqueKeysWithValues: localBooks.map { ($0.id, $0.cloud?.bookID ?? $0.id) })
        let versions = Dictionary(uniqueKeysWithValues: localBooks.map { ($0.id, $0.cloud?.contentVersion ?? $0.sourceVersion) })
        let rows = ReadingJournal.mergedNotes(cloud: model.account == nil ? [] : ReadingJournal.cloudNotes(model.notebookEntries), device: localNotes, bookIDs: ids, bookVersions: versions)
        return scope.platform.map { platform in rows.filter { $0.platform == platform } } ?? rows
    }
    func bookmarks(scope: JournalScope) -> [JournalBookmark] { scope.includesLocal ? savedBookmarks : [] }
    func seconds(on date: Date, scope: JournalScope, bookID: String? = nil) -> Int? {
        if !hasAccount {
            guard scope.includesLocal else { return nil }
            let known = bookID.map { availableTimeBooks.contains($0) } ?? hasDeviceSnapshot
            return known ? ReadingJournal.seconds(intervals, on: date, bookID: bookID, calendar: calendar) : nil
        }
        guard !scope.includesLocal || hasDeviceSnapshot else { return nil }
        guard let day = cloudDay(date, scope: scope) else { return nil }
        let row: CloudJSON
        if let bookID { row = day["books"].array.first { $0["bookId"].string == bookID } ?? .object(["durationSeconds": .number(0), "intervals": .array([])]) }
        else { row = day }
        let local = scope.includesLocal ? intervals.filter { bookID == nil || $0.bookID == bookID } : []
        guard let cloud = ReadingJournal.cloudIntervals(row, bookID: bookID ?? "cloud") else {
            // Older servers cannot prove overlap; never add local totals blindly.
            return local.isEmpty ? row["durationSeconds"].number.map(Int.init) : nil
        }
        return ReadingJournal.seconds(cloud + local, on: date, calendar: calendar)
    }
    func cloudDay(_ date: Date, scope: JournalScope = .all) -> CloudJSON? {
        guard let month = months[ReadingJournal.monthKey(date, calendar: calendar)] else { return nil }
        let value = scope.platform.map { month["platforms"][$0] } ?? month
        return value["days"].array.first { $0["date"].string == ReadingJournal.dayKey(date, calendar: calendar) }
    }
    func bookIDs(on date: Date, scope: JournalScope) -> [String] {
        var ids = Set(cloudDay(date, scope: scope)?["books"].array.filter { ($0["durationSeconds"].number ?? 0) > 0 }.compactMap { $0["bookId"].string } ?? [])
        if scope.includesLocal {
            for book in localBooks {
                let id = book.cloud?.bookID ?? book.id
                if (seconds(on: date, scope: scope, bookID: id) ?? 0) > 0 { ids.insert(id) }
            }
        }
        return ids.sorted()
    }
    func title(_ id: String, on date: Date, scope: JournalScope) -> String {
        if let book = localBooks.first(where: { ($0.cloud?.bookID ?? $0.id) == id }) { return book.title }
        return CloudShelfBook.title(cloudDay(date, scope: scope)?["books"].array.first { $0["bookId"].string == id }?["title"] ?? .null)
    }
    var hasUnknownPlatformRecords: Bool { months.values.contains { $0["platformCoverage"]["complete"] != .bool(true) } }
}

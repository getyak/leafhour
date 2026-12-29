import SwiftUI
import LeafhourCore

private enum JournalRoute: Hashable { case day(Date), note(String), reflections }

struct MyReadingScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var model: LibraryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.rootNavigationDepthChanged) private var rootNavigationDepthChanged
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var journal = ReadingJournalModel()
    @State private var section: JournalSection = .overview
    @State private var scope: JournalScope = .all
    @State private var month = Date()
    @State private var query = ""
    @State private var kind = "all"
    @State private var settings = false
    @State private var showStatistics = false
    @State private var bookmarkBusy = false
    @State private var bookmarkError: String?
    @State private var path: [JournalRoute] = []
    @State private var openedNotes: [String: ReadingJournal.Note] = [:]
    @FocusState private var searchFocused: Bool
    private var effectiveScope: JournalScope { model.account == nil ? .device : scope }
    private var notes: [ReadingJournal.Note] { journal.notes(model, scope: effectiveScope) }
    private var bookmarks: [JournalBookmark] { journal.matches(model) ? journal.bookmarks(scope: effectiveScope) : [] }
    private var requestKey: String { model.importAccountContext.uuidString + effectiveScope.rawValue + ReadingJournal.monthKey(month) + (section == .overview ? "recent" : "month") }
    private var days: [Date] { ReadingJournal.lastSevenDays(ending: Date(), calendar: journal.calendar) }

    var body: some View {
        let _ = interfaceLocale
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.account != nil {
                        Menu {
                            Picker(L("记录来源"), selection: $scope) { ForEach(JournalScope.allCases) { Text($0.title).tag($0) } }
                        } label: { HStack(spacing: 6) { Text(effectiveScope.title); Image(systemName: "chevron.down").font(.caption2) }.font(.footnote).frame(minHeight: 44) }
                            .accessibilityIdentifier("journal-scope")
                    }
                    JournalSectionPicker(selection: $section)
                    if section == .overview { overview }
                    else if section == .calendar { JournalCalendar(month: $month, journal: journal, scope: effectiveScope, notes: notes) { path.append(.day($0)) } }
                    else if section == .notes { notebook }
                    else { bookmarkList }
                    if effectiveScope != .all, journal.hasUnknownPlatformRecords {
                        Text(L("部分旧记录未注明来源，可在“全部”中查看。"))
                            .font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
                    }
                    AccountRecordsStatus(state: journal.state, title: L("阅读记录")) { Task { await refresh(explicit: true) } }.padding(.top, 20)
                    if model.account != nil {
                        AccountRecordsStatus(state: model.notebookState, title: L("笔记")) { Task { await model.loadNotebookRecords(refresh: true) } }.padding(.top, 12)
                    }
                }.padding(.horizontal, 24).padding(.bottom, 32).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            }.accessibilityIdentifier("journal-history").scrollDismissesKeyboard(.interactively).scrollBounceBehavior(.always, axes: .vertical).background(Color.shelfPaper)
                .navigationTitle(L("我的阅读")).navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        ProfileSettingsButton(owner: model.account?.id ?? "device", identifier: "journal-settings") { settings = true }
                    }
                }
                .navigationDestination(for: JournalRoute.self) { route in
                    switch route {
                    case .reflections: ReflectionList(model: model)
                    case .day(let date): JournalDayDetail(date: date, journal: journal, scope: effectiveScope, notes: notes, openNote: showNote)
                    case .note(let id):
                        if let note = openedNotes[id], journal.matches(model) { JournalNoteDetail(note: note) { await openSource(note) } }
                        else { ContentUnavailableView(L("笔记暂不可用"), systemImage: "text.book.closed") }
                    }
                }
                .sheet(isPresented: $settings) { AppSettingsScreen(model: model, presented: true) }
                .task(id: requestKey) { await refresh() }
                .task(id: model.importAccountContext) { await model.loadNotebookRecords() }
                .onChange(of: model.importAccountContext) { _, _ in path = []; openedNotes = [:]; bookmarkError = nil; query = ""; searchFocused = false }
                .onChange(of: model.readingJournalRevision) { _, _ in Task { await refresh() } }
                .onAppear { rootNavigationDepthChanged(!path.isEmpty) }
                .onChange(of: path.isEmpty) { _, empty in rootNavigationDepthChanged(!empty) }
                .refreshable { await refresh(explicit: true) }
                .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await refresh() } } }
                .sensoryFeedback(.selection, trigger: path)
        }.accessibilityIdentifier("my-reading-screen")
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                let values = days.map { journal.matches(model) ? journal.seconds(on: $0, scope: effectiveScope) : nil }
                HStack(spacing: 8) {
                    let layout = textSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        Text(L("最近七天")).foregroundStyle(.secondary)
                        Text(values.allSatisfy { $0 != nil } ? ReadingJournal.duration(values.compactMap { $0 }.reduce(0, +)) : "—")
                            .font(.headline).monospacedDigit()
                            .contentTransition(.numericText()).accessibilityIdentifier("journal-week-duration")
                    }.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showStatistics.toggle() } } label: {
                        Image(systemName: showStatistics ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L("阅读时长详情")).accessibilityIdentifier("journal-statistics-toggle")
                        .accessibilityValue(showStatistics ? L("已展开") : L("已收起"))
                }.font(.subheadline).frame(minHeight: 44)
                if showStatistics { JournalSpines(dates: days, values: values) { path.append(.day($0)) } }
            }.padding(.top, 12)
            Divider()
            Button { path.append(.reflections) } label: {
                HStack {
                    Label(L("我的思考"), systemImage: "text.book.closed").font(.system(.title3, design: .serif).weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("journal-reflections")
            Divider()
            overviewHeading(L("最近的想法"), destination: .notes, actionLabel: L("全部笔记"),
                            identifier: "journal-all-notes")
            ForEach(Array(notes.prefix(3))) { note in
                Button { showNote(note) } label: { JournalNotePreview(note: note) }.buttonStyle(JournalPressStyle())
            }
            if notes.isEmpty, notesReady { Text(L("还没有笔记")).font(.body).foregroundStyle(.secondary).padding(.vertical, 12) }
            Divider()
            overviewHeading(L("书签"), destination: .bookmarks, actionLabel: L("全部书签"),
                            identifier: "journal-all-bookmarks")
            ForEach(Array(bookmarks.prefix(3))) { row in bookmarkRow(row) }
            if bookmarks.isEmpty, journal.hasCompleteDeviceNotes {
                Text(L("还没有书签")).font(.body).foregroundStyle(.secondary).padding(.vertical, 12)
            }
            if let bookmarkError { Text(bookmarkError).font(.footnote).foregroundStyle(.secondary) }
        }
    }
    private func overviewHeading(_ title: String, destination: JournalSection, actionLabel: String, identifier: String) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(.title3, design: .serif).weight(.medium))
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { section = destination } label: {
                HStack(spacing: 4) {
                    Text(L("全部")).font(.subheadline)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(actionLabel).accessibilityIdentifier(identifier)
        }
    }

    private var bookmarkList: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(bookmarks) { row in bookmarkRow(row); Divider() }
            if bookmarks.isEmpty, journal.hasCompleteDeviceNotes {
                ContentUnavailableView(L("还没有书签"), systemImage: "bookmark", description: Text(L("在书页留下的书签会出现在这里。")))
            }
            if let bookmarkError { Text(bookmarkError).font(.footnote).foregroundStyle(.secondary) }
        }.padding(.top, 24)
    }
    private func bookmarkRow(_ row: JournalBookmark) -> some View {
        Button {
            bookmarkBusy = true; bookmarkError = nil
            Task { bookmarkError = await openBookmark(row); bookmarkBusy = false }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "bookmark.fill").foregroundStyle(Color.leafInk).font(.subheadline)
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.title).font(.body).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    Text(row.book.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight: 44).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(JournalPressStyle()).disabled(bookmarkBusy)
            .accessibilityIdentifier("journal-bookmark-" + row.bookmark.id.uuidString)
    }
    private func openBookmark(_ row: JournalBookmark) async -> String? {
        let marker = model.importAccountContext
        await model.open(row.book)
        guard marker == model.importAccountContext, let session = model.reader, session.book.id == row.book.id else { return L("书房已切换，请重新打开书签。") }
        return session.goToBookmark(id: row.bookmark.id) ? nil : session.message ?? L("这处书签暂时无法定位，原记录仍保留。")
    }
    private var notebook: some View {
        VStack(alignment: .leading, spacing: 18) {
            LibrarySearchField(prompt: L("搜索书名、笔记与摘录"), query: $query, focus: $searchFocused,
                               identifier: "journal-note-search", clearIdentifier: "journal-note-search-clear")
            HStack {
                Picker(L("笔记类型"), selection: $kind) { Text(L("全部类型")).tag("all"); Text(L("笔记")).tag("note"); Text(L("提问")).tag("question"); Text(L("摘录")).tag("highlight"); Text(L("AI 内容")).tag("annotation"); Text(L("草稿")).tag("draft") }.pickerStyle(.menu)
                Spacer()
                if model.account != nil { NavigationLink(L("阅读摘要")) { SavedReadingSummariesScreen(model: model) }.font(.subheadline) }
            }
            let filtered = notes.filter { $0.matches(query) && (kind == "all" || $0.kind == kind) }
            ForEach(filtered) { note in
                Button { showNote(note) } label: { JournalNotePreview(note: note, query: query) }.buttonStyle(JournalPressStyle()).accessibilityIdentifier("journal-note-" + note.id)
                Divider()
            }
            if filtered.isEmpty, notesReady {
                ContentUnavailableView(query.isEmpty ? L("还没有这类笔记") : L("已载入的笔记中没有匹配内容"), systemImage: "text.book.closed", description: Text(L("书里的想法、提问与摘录会留在这里。")))
            }
            if model.account != nil, model.notebookCursor != nil {
                Button(L("载入更多笔记")) { Task { await model.loadNotebookRecords(more: true) } }.frame(minHeight: 44).disabled(model.notebookState.isLoading).accessibilityIdentifier("journal-more-notes")
                Text(L("搜索范围是已载入的笔记。")).font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.top, 24)
    }
    private var notesReady: Bool {
        switch effectiveScope {
        case .all: journal.hasCompleteDeviceNotes && (model.account == nil || model.notebookState.hasSnapshot)
        case .account, .macOS: model.notebookState.hasSnapshot
        case .device: journal.hasCompleteDeviceNotes && (model.account == nil || model.notebookState.hasSnapshot)
        }
    }
    private func refresh(explicit: Bool = false) async {
        // Notebook pagination and latency never hold back the seven-day measurements.
        if explicit {
            async let notes: Void = model.loadNotebookRecords(refresh: true)
            await journal.load(model, scope: effectiveScope, month: month, recent: section == .overview, refresh: true)
            _ = await notes
        } else {
            await journal.load(model, scope: effectiveScope, month: month, recent: section == .overview)
        }
    }
    private func showNote(_ note: ReadingJournal.Note) { openedNotes[note.id] = note; path.append(.note(note.id)) }
    private func openSource(_ note: ReadingJournal.Note) async -> String? {
        let marker = model.importAccountContext, selectedScope = effectiveScope
        let sourceScope: JournalScope = note.deviceLocal ? .device : .account
        func current() -> Bool { marker == model.importAccountContext && selectedScope == effectiveScope && path.last == .note(note.id) && !Task.isCancelled }
        guard let version = note.contentVersion, let passage = note.passageID else { return L("这条记录尚未保存可核对的原文位置。") }
        let book = model.books.first { sourceScope == .device ? $0.id == note.bookID : $0.cloud?.bookID == note.bookID && $0.cloud?.contentVersion == version }
        let passageIsCached = book?.chapters.contains { $0.passages.contains { $0.id == passage } } == true
        if !passageIsCached, sourceScope == .account {
            let catalog = model.cloudBooks + (model.accountShelf?.archivedBooks ?? [])
            guard let remote = catalog.first(where: { $0.id == note.bookID && $0.contentVersion == version }) else { return L("原文版本暂不可用，笔记仍保留在这里。") }
            guard current() else { return L("书房已切换，请重新打开。") }
            await model.openCloudBook(remote, passageID: passage, anchor: note.anchor, isCurrent: current)
            guard current(), let session = model.reader, session.book.cloud?.bookID == note.bookID,
                  session.currentAnchor?.passageID == passage else { return L("暂时无法打开原文，请稍后重试。") }
            return nil
        }
        guard let book, (sourceScope == .device ? book.sourceVersion : book.cloud?.contentVersion) == version,
              let index = book.chapters.firstIndex(where: { chapter in chapter.passages.contains { $0.id == passage } && (note.anchor == nil || chapter.id == note.anchor?.chapterID) }) else { return L("原文位置暂时无法核对，笔记与草稿都已保留。") }
        guard current() else { return L("书房已切换，请重新打开。") }
        await model.open(book)
        guard marker == model.importAccountContext, let session = model.reader, session.book.id == book.id else { return L("暂时无法打开原文，请稍后重试。") }
        session.go(to: index, anchor: note.anchor ?? ReadingAnchor(chapterID: book.chapters[index].id, passageID: passage))
        return nil
    }
}

import SwiftUI
import UniformTypeIdentifiers
import LeafhourCore

struct LibraryScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var model: LibraryModel
    var rootReturnID: UUID? = nil
    var allowsArrival: () -> Bool = { true }
    @Environment(\.rootNavigationDepthChanged) private var rootNavigationDepthChanged
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("leafhour.library.filter") private var filterRaw = LibraryShelfFilter.all.rawValue
    @AppStorage("leafhour.library.sort") private var sortRaw = LibraryShelfSort.recent.rawValue
    @AppStorage("leafhour.library.layout") private var layoutRaw = LibraryShelfLayout.grid.rawValue
    @AppStorage("leafhour.library.pins.v1") private var pinData = Data()
    @State private var removalItems: [LibraryShelfItem] = []
    @State private var confirmingRemoval = false
    @State private var selecting = false
    @State private var community = false
    @State private var addingID: String?
    @State private var selectedIDs: Set<String> = []
    @State private var sharing: ShelfShareSelection?
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @State private var importing = false
    @State private var importContext: UUID?
    @State private var info = false
    @State private var path: [String] = []
    @State private var query = ""
    @State private var didLoad = false
    @State private var interactedWithShelf = false
    @State private var resumeBookID: String?
    @State private var resumeChapter: String?
    @State private var resumeLoadID = UUID()
    @State private var resumeOwnerKey: String?
    @State private var pendingAdjustments = false
    @State private var pinMigrationOwner: String?

    private var filter: LibraryShelfFilter { LibraryShelfFilter(rawValue: filterRaw) ?? .all }
    private var sort: LibraryShelfSort { LibraryShelfSort(rawValue: sortRaw) ?? .recent }
    private var layout: LibraryShelfLayout { LibraryShelfLayout(rawValue: layoutRaw) ?? .grid }
    private var pinOwner: String { model.account?.id ?? "device" }
    private var canPresentIncomingBook: Bool {
        model.reader == nil && model.shelfBookFeed == nil && model.shelfBookFeedContinuation == nil
            && !info && !pendingAdjustments && sharing == nil
    }
    private var pins: LibraryShelfPins { (try? JSONDecoder().decode(LibraryShelfPins.self, from: pinData)) ?? LibraryShelfPins() }
    private var pinnedIDs: Set<String> {
        let saved = pins.ids(owner: pinOwner)
        var ids = saved
        if let shelf = model.accountShelf, shelf.isAuthoritative, shelf.pinsInitialized {
            ids = Set(saved.filter { $0.hasPrefix("local:") })
            ids.formUnion(shelf.pinnedBookIDs.map { "cloud:" + $0 })
        }
        for pending in model.accountActions where !pending.conflict {
            if case .pin(let bookID, let pinned) = pending.action {
                if pinned { ids.insert("cloud:" + bookID) } else { ids.remove("cloud:" + bookID) }
            }
        }
        return ids
    }
    private var selectedItems: [LibraryShelfItem] { visibleItems.filter { selectedIDs.contains($0.id) } }
    private var selectionIsPinned: Bool { !selectedIDs.isEmpty && selectedIDs.isSubset(of: pinnedIDs) }
    private var allItems: [LibraryShelfItem] {
        LibraryPresentation.items(local: model.books, cloud: model.account == nil ? [] : model.cloudBooks, snapshot: model.accountShelf, localArchivedIDs: model.localArchivedIDs, pendingActions: model.accountActions)
    }
    private var hasCatalog: Bool {
        model.account != nil && model.cloudBooks.contains { $0.visibility == "public" && $0.inMyShelf != nil }
    }
    private var recommendations: [LibraryShelfItem] {
        LibraryPresentation.items(local: model.books, cloud: model.cloudBooks, query: query, sort: .added,
            snapshot: model.accountShelf, localArchivedIDs: model.localArchivedIDs, pendingActions: model.accountActions,
            includeCatalog: true).filter { $0.cloud?.visibility == "public" }
    }
    private var visibleItems: [LibraryShelfItem] {
        LibraryPresentation.items(local: model.books, cloud: model.account == nil ? [] : model.cloudBooks, query: query, filter: filter, sort: sort, pinnedIDs: pinnedIDs, snapshot: model.accountShelf, localActivity: model.localActivity, localArchivedIDs: model.localArchivedIDs, pendingActions: model.accountActions)
    }
    private var filterBinding: Binding<LibraryShelfFilter> { Binding(get: { filter }, set: { filterRaw = $0.rawValue }) }
    private var sortBinding: Binding<LibraryShelfSort> { Binding(get: { sort }, set: { sortRaw = $0.rawValue }) }
    private var layoutBinding: Binding<LibraryShelfLayout> { Binding(get: { layout }, set: { layoutRaw = $0.rawValue }) }
    private var shelfColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), alignment: .top)]
            : [GridItem(.adaptive(minimum: dynamicTypeSize >= .xxLarge ? 132 : 101, maximum: 168), spacing: 14, alignment: .top)]
    }
    private var resumeItem: LibraryShelfItem? { model.continuingShelfItem }
    private var visibleResumeItem: LibraryShelfItem? {
        guard !selecting, filter == .all, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return resumeItem
    }
    private var resumeLookupKey: String { (model.account?.id ?? "device") + ":" + (resumeItem?.id ?? "") + ":" + String(describing: resumeItem?.cloud?.activityAt) }
    private var activeItem: LibraryShelfItem? { allItems.first(where: isActive) }

    var body: some View {
        let _ = interfaceLocale
        NavigationStack(path: $path) {
            shelfScaffold
            .task { await openShelf() }
            .simultaneousGesture(TapGesture().onEnded { interactedWithShelf = true })
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in interactedWithShelf = true })
            .onChange(of: path.isEmpty) { _, empty in rootNavigationDepthChanged(!empty) }
            .onAppear { rootNavigationDepthChanged(!path.isEmpty) }
            .task(id: resumeLookupKey) { await loadResume() }
            .refreshable {
                if model.account == nil { await model.loadCachedShelf() }
                else { await model.synchronize(force: true) }
            }
            .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.synchronize() } } }
            .onChange(of: model.account?.id) { _, _ in path = []; community = false; addingID = nil; closeSearch(); selecting = false; selectedIDs = []; sharing = nil; confirmingRemoval = false; removalItems = [] }
            .onChange(of: model.accountShelf?.pinsInitialized) { _, _ in Task { await migrateCloudPinsIfNeeded() } }
            .onChange(of: visibleItems.map(\.id)) { _, ids in selectedIDs.formIntersection(Set(ids)) }
            .onChange(of: model.reader?.id) { _, current in if current == nil { Task { await loadResume() } } }
            .confirmationDialog(L("从书架移除 \(removalItems.count) 本书？"), isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button(L("移除，保留个人记录"), role: .destructive) {
                    let items = removalItems
                    Task { await model.changeShelfVisibility(items, archived: true) }
                    selecting = false; selectedIDs = []
                }
                Button(L("取消"), role: .cancel) { removalItems = [] }
            } message: {
                Text(L("书籍会进入「已移除」，可随时恢复。原件、阅读位置、笔记、草稿和阅读时间均保留。云端书籍的移除会同步到当前账号；本机书籍只影响此设备。"))
            }
            .sheet(isPresented: $info) { AppSettingsScreen(model: model, presented: true) }
            .sheet(isPresented: $pendingAdjustments) { AccountShelfPendingScreen(model: model) }
            .sheet(item: $sharing) { selection in ShelfSharePanel(selection: selection, model: model) }
            .sheet(item: Binding(get: { canPresentIncomingBook ? model.incomingBookRequest : nil }, set: {
                if $0 == nil { model.dismissIncomingBookPresentation(presentationAvailable: canPresentIncomingBook) }
            }), onDismiss: { model.nextIncomingBook() }) { request in
                IncomingBookImportPanel(request: request, model: model)
            }
            .duplicateImportPrompt(model)
            .alert(L("书房提示"), isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button(L("知道了")) { model.message = nil }
            } message: { Text(model.message ?? "") }
        }
        .onChange(of: rootReturnID) { _, _ in path = []; rootNavigationDepthChanged(false) }
    }

    private func openShelf() async {
        let firstAppearance = !didLoad
        let marker = model.importAccountContext
        let canOpenReading = {
            !Task.isCancelled && marker == model.importAccountContext && allowsArrival() && !interactedWithShelf &&
            path.isEmpty && !searching && !importing && !selecting && canPresentIncomingBook && model.incomingBookRequest == nil
        }
        await model.prepareCachedShelf()
        guard !Task.isCancelled else { return }
        didLoad = true
        let attempted = firstAppearance ? await model.openReadingOnArrival(allowCloud: false, isCurrent: canOpenReading) : false
        await model.reload(loadShelf: false)
        await model.synchronize()
        if firstAppearance, !attempted {
            await model.openReadingOnArrival(allowCloud: true, isCurrent: canOpenReading)
        }
        await migrateCloudPinsIfNeeded()
    }

    // Keep the shelf structure separate from lifecycle modifiers so the
    // minimum supported Xcode compiler can type-check each expression.
    private var shelfScaffold: some View {
        Group {
            if !didLoad && !model.hasLoadedShelf {
                ProgressView(L("正在打开书房…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if community && hasCatalog {
                communityShelf
            } else if allItems.isEmpty && (model.accountShelf?.archivedBooks.isEmpty ?? true) && model.localArchivedIDs.isEmpty && model.jobs.isEmpty {
                emptyLibrary
            } else if layout == .list {
                listShelf
            } else {
                gridShelf
            }
        }
        .background(Color.shelfPaper)
        .scrollBounceBehavior(.always, axes: .vertical)
        .navigationDestination(for: String.self) { id in
            if let book = model.books.first(where: { $0.id == id }) { BookDetailScreen(book: book, model: model) }
            else { ContentUnavailableView(L("书籍暂不可用"), systemImage: "book.closed") }
        }
        .navigationTitle(L("我的书房"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ProfileSettingsButton(owner: model.account?.id ?? "device", identifier: "library-avatar") { info = true }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(L("搜索书房"), systemImage: "magnifyingglass") {
                    if searching { closeSearch() }
                    else { searching = true; searchFocused = true }
                }
                .labelStyle(.iconOnly)
                .accessibilityAddTraits(searching ? .isSelected : [])
                Button(L("导入书籍"), systemImage: "plus", action: beginImport).labelStyle(.iconOnly).disabled(model.busy)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let activity = model.importActivity {
                LibraryImportActivityView(activity: activity, canCancel: model.activityCanCancel, cancel: { model.cancelImport() }, dismiss: { model.importActivity = nil }, open: { id in
                    if let book = model.books.first(where: { $0.id == id }) { Task { await model.open(book) } }
                })
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if hasCatalog {
                    Picker(L("书房范围"), selection: $community) {
                        Text(L("我的书架")).tag(false)
                        Text(L("社区推荐")).tag(true)
                    }.pickerStyle(.segmented).disabled(selecting)
                        .padding(.horizontal, 16).padding(.vertical, 6).background(Color.shelfPaper)
                        .accessibilityIdentifier("library-collection")
                }
                if searching {
                    shelfSearch
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionToolbar }
            else if model.busy && activeItem == nil && model.importActivity?.isRunning != true { activityBar }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.epub, .pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
            model.receivePickedBook(result, in: importContext)
            importContext = nil
        }
    }

    private func beginImport() {
        importContext = model.importAccountContext
        importing = true
    }

    private func closeSearch() {
        searchFocused = false
        searching = false
        query = ""
    }

    private var shelfSearch: some View {
        HStack(spacing: 12) {
            LibrarySearchField(prompt: L("书名或作者"), query: $query, focus: $searchFocused,
                               identifier: "library-search-field", clearIdentifier: "library-search-clear")
            Button(action: closeSearch) {
                Text(L("取消")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("library-search-cancel")
        }
        .padding(.horizontal, 16).padding(.vertical, 6).background(Color.shelfPaper)
    }

    private var shelfHeader: some View {
        let count = visibleItems.count
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                shelfScope(count: count)
                Spacer(minLength: 0)
                shelfActions(count: count)
            }
            VStack(alignment: .leading, spacing: 2) {
                shelfScope(count: count)
                shelfActions(count: count)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.foregroundStyle(Color.primary)
    }

    private func shelfScope(count: Int) -> some View {
        HStack(spacing: 8) {
            Menu {
                Picker(L("书房范围"), selection: filterBinding) {
                    ForEach(LibraryShelfFilter.allCases, id: \.rawValue) { Text($0.title).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(filter == .all ? L("全部书籍") : filter.title).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel(L("书房范围")).accessibilityValue(filter.title)
            Text(L("\(count) 本书")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func shelfActions(count: Int) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if !model.accountActions.isEmpty {
                Button { pendingAdjustments = true } label: {
                    Text(L("待同步 \(model.accountActions.count)")).font(.caption)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            if selecting {
                let allSelected = count > 0 && selectedIDs.count == count
                Button {
                    selectedIDs = allSelected ? [] : Set(visibleItems.map(\.id))
                } label: {
                    Text(allSelected ? L("取消全选") : L("全选"))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.disabled(count == 0)
                Button { selecting = false; selectedIDs = [] } label: {
                    Text(L("完成")).fontWeight(.semibold).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
            } else {
                Button { selecting = true; selectedIDs = [] } label: {
                    Text(L("选择")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .disabled(count == 0)
                .accessibilityIdentifier("library-select-books")
                presentationMenu(canSelect: count > 0).labelStyle(.iconOnly)
            }
        }.font(.subheadline)
    }

    private func presentationMenu(canSelect: Bool) -> some View {
        Menu {
            Button(L("选择多本"), systemImage: "checkmark.circle") { selecting = true; selectedIDs = [] }
                .disabled(!canSelect)
            if !model.accountActions.isEmpty { Button(L("待同步调整（\(model.accountActions.count)）"), systemImage: "arrow.triangle.2.circlepath") { pendingAdjustments = true } }
            Picker(L("显示方式"), selection: layoutBinding) {
                ForEach(LibraryShelfLayout.allCases, id: \.rawValue) { Text($0.title).tag($0) }
            }
            Picker(L("排列书籍"), selection: sortBinding) {
                ForEach(LibraryShelfSort.allCases, id: \.rawValue) { Text($0.title).tag($0) }
            }
            if sort == .added { Text(L("云端书籍沿用书房顺序")) }
        } label: {
            Label(L("书房显示与排序"), systemImage: layout == .grid ? "square.grid.3x3" : "list.bullet")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityValue(L("\(layout.title)，按\(sort.title)排列"))
    }

    private var communityShelf: some View {
        let items = recommendations
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if items.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(items) { item in
                    if let book = item.cloud {
                        HStack(alignment: .top, spacing: 18) {
                            Button { open(item) } label: {
                                ShelfBookCover(title: item.displayTitle, author: item.displayAuthor, compact: false,
                                               resource: model.coverResource(item)).frame(width: 94, height: 136)
                            }.buttonStyle(.plain).accessibilityLabel(item.displayTitle)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.displayTitle).font(.system(.headline, design: .serif))
                                if !item.displayAuthor.isEmpty { Text(item.displayAuthor).font(.subheadline).foregroundStyle(.secondary) }
                                if let summary = book.description, !summary.isEmpty {
                                    Text(summary).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                                }
                                ViewThatFits {
                                    HStack(spacing: 16) { recommendationActions(item, book) }.fixedSize()
                                    VStack(alignment: .leading) { recommendationActions(item, book) }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Divider()
                    }
                }
            }.frame(maxWidth: 640).padding(20).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively).accessibilityIdentifier("library-community")
    }
    @ViewBuilder private func recommendationActions(_ item: LibraryShelfItem, _ book: CloudShelfBook) -> some View {
        Button { open(item) } label: {
            if model.openingCloudBookID == book.id { ProgressView() }
            else { Text(L("阅读")).frame(minHeight: 44) }
        }.disabled(model.openingCloudBookID != nil)
        if book.belongsToMyShelf {
            Label(L("已在书架"), systemImage: "checkmark").font(.footnote).foregroundStyle(.secondary)
        } else {
            Button {
                addingID = book.id
                Task {
                    await model.addRecommendation(book)
                    if addingID == book.id { addingID = nil }
                }
            } label: {
                if addingID == book.id { ProgressView() }
                else { Label(L("加入书架"), systemImage: "plus").frame(minHeight: 44) }
            }.disabled(addingID != nil).accessibilityIdentifier("library-add-" + book.id)
        }
    }

    private var listShelf: some View {
        List {
            if let item = visibleResumeItem {
                resumeCard(item)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section {
                if visibleItems.isEmpty { filteredEmptyState.listRowBackground(Color.clear) }
                else {
                    ForEach(visibleItems) { item in
                        LibraryShelfRow(item: item, downloadUnavailable: model.busy, opening: item.cloud?.id != nil && item.cloud?.id == model.openingCloudBookID, offline: offlineControl(item), isActive: isActive(item), progress: model.activityProgress, status: model.status, resource: model.coverResource(item), cancel: model.activityCanCancel ? { model.cancelImport() } : nil, selecting: selecting, selected: selectedIDs.contains(item.id), pinned: pinnedIDs.contains(item.id), select: { beginSelection(item) }, togglePin: { setPins([item.id], pinned: !pinnedIDs.contains(item.id)) }, share: { sharing = ShelfShareSelection(items: [item]) }, visibilityAction: { changeVisibility([item]) }, accountAction: model.accountShelf?.isAuthoritative == true ? { action in Task { await model.changeAccountShelf(action) } } : nil, open: { open(item) }, details: { details(item) }, ideas: ideas(item))
                            .listRowBackground(Color.clear)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    shelfHeader
                    LibraryShelfSyncStatus(model: model)
                }.textCase(nil)
            }
            if !model.jobs.isEmpty { Section(L("待继续的导入")) { importRows } }

        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("library-shelf-list")
    }

    private var gridShelf: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let item = visibleResumeItem {
                    resumeCard(item)
                }
                shelfHeader
                LibraryShelfSyncStatus(model: model)
                if visibleItems.isEmpty { filteredEmptyState.frame(maxWidth: .infinity) }
                else {
                    LazyVGrid(columns: shelfColumns, alignment: .leading, spacing: 20) {
                        ForEach(visibleItems) { item in
                            LibraryShelfTile(item: item, downloadUnavailable: model.busy, opening: item.cloud?.id != nil && item.cloud?.id == model.openingCloudBookID, offline: offlineControl(item), isActive: isActive(item), progress: model.activityProgress, status: model.status, resource: model.coverResource(item), cancel: model.activityCanCancel ? { model.cancelImport() } : nil, selecting: selecting, selected: selectedIDs.contains(item.id), pinned: pinnedIDs.contains(item.id), select: { beginSelection(item) }, togglePin: { setPins([item.id], pinned: !pinnedIDs.contains(item.id)) }, share: { sharing = ShelfShareSelection(items: [item]) }, visibilityAction: { changeVisibility([item]) }, accountAction: model.accountShelf?.isAuthoritative == true ? { action in Task { await model.changeAccountShelf(action) } } : nil, open: { open(item) }, details: { details(item) }, ideas: ideas(item))
                        }
                    }
                }
                if !model.jobs.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(L("待继续的导入")).font(.headline)
                        importRows
                    }
                    .padding().frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .frame(maxWidth: 1100)
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("library-shelf-grid")
    }

    @ViewBuilder private var filteredEmptyState: some View {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView {
                Label(L("没有找到这本书"), systemImage: "magnifyingglass")
            } description: {
                Text(filter == .downloaded ? L("试试其他书名、作者，或在全部书籍中查找。") : L("试试其他书名或作者。"))
            } actions: {
                Button(L("清除搜索")) { query = "" }
                if filter == .downloaded { Button(L("查看全部书籍")) { filterRaw = LibraryShelfFilter.all.rawValue } }
            }
        } else if filter == .archived {
            ContentUnavailableView(L("没有已移除的书籍"), systemImage: "archivebox", description: Text(L("移除的书籍会保留在这里，可随时恢复。")))
        } else {
            ContentUnavailableView {
                Label(filterEmptyTitle, systemImage: filter == .favorites ? "star" : "book.closed")
            } description: {
                Text(filter == .favorites ? L("长按封面可以收藏一本书。") : filter == .downloaded ? L("下载一本书，断网也能继续读。") : L("可以从全部书籍中继续选择。"))
            } actions: {
                Button(L("查看全部书籍")) { filterRaw = LibraryShelfFilter.all.rawValue }
            }
        }
    }

    private var filterEmptyTitle: String {
        switch filter {
        case .favorites: L("还没有收藏的书")
        case .reading: L("还没有正在读的书")
        case .finished: L("还没有读完的书")
        case .unread: L("没有未读的书")
        case .downloaded: L("还没有离线书籍")
        default: L("还没有这类书籍")
        }
    }

    private var emptyLibrary: some View {
        GeometryReader { viewport in
            ScrollView {
                emptyLibraryContent
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
        }
    }

    private var emptyLibraryContent: some View {
        VStack(spacing: 16) {
            Image(systemName: "leaf").font(.system(size: 52, weight: .light)).foregroundStyle(Color.leafInk).accessibilityHidden(true)
            Text(model.syncing ? L("正在同步书房") : L("给自己留一页安静"))
                .font(.system(.title2, design: .serif).weight(.semibold)).accessibilityAddTraits(.isHeader)
            if model.syncing { ProgressView() }
            Text(hasCatalog ? L("导入自己的书，或从社区推荐中加入书架。") : (model.account == nil ? L("带一本自己的书来。\n保存在这台设备，断网也能继续读。") : L("登录后，网页与 iOS 共用自己的书房。\n同步书房，或导入一本书。")))
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button(L("选择一本书"), systemImage: "plus", action: beginImport)
                .buttonStyle(.borderedProminent).tint(.leafFill).foregroundStyle(.white).controlSize(.large).disabled(model.busy)
            Text("EPUB · PDF · TXT · Markdown").font(.footnote).foregroundStyle(.secondary)
            if model.account == nil {
                Button(L("登录并同步自己的书房"), systemImage: "person.crop.circle") { info = true }
            } else {
                Button(L("同步书房"), systemImage: "arrow.triangle.2.circlepath") { Task { await model.synchronize(force: true) } }.disabled(model.syncing)
                if !model.syncStatus.isEmpty { Text(model.syncStatus).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
        }
        .multilineTextAlignment(.center).padding(28)
    }

    private var importRows: some View {
        ForEach(model.jobs.filter { $0.phase != .processing }) { job in
            VStack(alignment: .leading, spacing: 8) {
                Text(job.filename).font(.headline)
                Text(job.error ?? L("导入中断，原件仍保留。")).font(.footnote).foregroundStyle(.secondary)
                Button(L("从原件重试"), systemImage: "arrow.clockwise") { model.retry(job) }.disabled(model.busy)
            }.padding(.vertical, 6)
        }
    }

    private var activityBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if let item = activeItem { Text(item.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1) }
                if let progress = model.activityProgress {
                    ProgressView(value: min(1, max(0, progress))).accessibilityLabel(L("书籍处理进度"))
                }
                HStack(spacing: 8) {
                    if model.activityProgress == nil { ProgressView().controlSize(.small) }
                    Text(model.status).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.activityCanCancel {
                Button { model.cancelImport() } label: {
                    Text(L("取消")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("library-activity-cancel")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.regularMaterial).accessibilityIdentifier("library-global-activity")
    }

    private func resumeCard(_ item: LibraryShelfItem) -> some View {
        let chapter = item.cloud?.resume?.label ?? (item.local?.id == resumeBookID && resumeOwnerKey == pinOwner ? resumeChapter : nil)
        return Button { open(item) } label: {
            HStack(spacing: 17) {
                VStack(alignment: .leading, spacing: 7) {
                    Label(L("继续读"), systemImage: "bookmark.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(red: 0.92, green: 0.82, blue: 0.61))
                    Text(item.displayTitle)
                        .font(.title3.weight(.semibold))
                        .fontDesign(.serif)
                        .foregroundStyle(Color.white)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let chapter {
                        Text(item.displayResumeLabel(chapter)).font(.caption)
                            .foregroundStyle(Color.white.opacity(0.78))
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !dynamicTypeSize.isAccessibilitySize {
                    ShelfBookCover(title: item.displayTitle, author: item.displayAuthor, compact: true, resource: model.coverResource(item))
                        .environment(\.colorScheme, .dark)
                        .frame(width: 65, height: 98)
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.18)) }
                        .shadow(color: .black.opacity(0.38), radius: 7, x: 2, y: 6)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.75)).accessibilityHidden(true)
            }
            .padding(16)
            .frame(minHeight: 119)
            .background(Color(red: 0.13, green: 0.26, blue: 0.21), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("继续阅读，\(item.displayTitle)"))
        .accessibilityValue(chapter.map { item.displayResumeLabel($0) } ?? "")
    }

    private func loadResume() async {
        let requestID = UUID()
        resumeLoadID = requestID
        let owner = model.account?.id
        guard let library = model.library else { resumeBookID = nil; resumeChapter = nil; return }
        let savedID = resumeItem?.local?.id
        guard resumeItem?.cloud?.resume?.label == nil else { return }
        guard !Task.isCancelled, owner == model.account?.id, resumeLoadID == requestID, savedID == resumeItem?.local?.id else { return }
        guard let savedID, let book = model.books.first(where: { $0.id == savedID }) else {
            resumeBookID = nil; resumeChapter = nil; return
        }
        let state = try? await library.state(book.id)
        guard !Task.isCancelled, owner == model.account?.id, resumeLoadID == requestID, savedID == resumeItem?.local?.id else { return }
        resumeOwnerKey = owner ?? "device"
        resumeBookID = book.id
        resumeChapter = state?.anchor.flatMap { anchor in book.chapters.first(where: { $0.id == anchor.chapterID })?.title }
    }

    private func isActive(_ item: LibraryShelfItem) -> Bool {
        guard model.busy, let id = model.activeBookID else { return false }
        return item.local?.id == id || (!item.isAdditionalVersion && (item.cloud?.id == id || item.local?.cloud?.bookID == id))
    }

    private func open(_ item: LibraryShelfItem) {
        if selecting {
            if !selectedIDs.insert(item.id).inserted { selectedIDs.remove(item.id) }
            return
        }
        if item.isArchived { changeVisibility([item]); return }
        if let book = item.local {
            Task {
                await model.open(book)
                if item.hasCloudUpdate, let remote = item.cloud { await model.prepareNewEdition(remote) }
            }
        } else if let book = item.cloud {
            Task { await model.openCloudBook(book) }
        }
    }

    private func offlineControl(_ item: LibraryShelfItem) -> ShelfOfflineControl? {
        guard let remote = item.cloud, !item.isArchived, !item.isAdditionalVersion else { return nil }
        let activity = model.offlineSaves.activity(for: remote.id)
        guard activity != nil || !item.isDownloaded || item.hasCloudUpdate else { return nil }
        return ShelfOfflineControl(activity: activity, save: { model.saveOffline(remote) },
                                   cancel: { model.offlineSaves.cancel(remote.id) },
                                   openCurrent: item.hasCloudUpdate ? { Task { await model.openCloudBook(remote) } } : nil)
    }

    private func details(_ item: LibraryShelfItem) {
        if let book = item.local { path.append(book.id) }
    }

    private func ideas(_ item: LibraryShelfItem) -> (() -> Void)? {
        guard !item.isArchived, let book = item.local, BookFeedCatalog.entry(for: book) != nil else { return nil }
        return { model.presentShelfBookFeed(book) }
    }

    private func beginSelection(_ item: LibraryShelfItem) { selecting = true; selectedIDs.insert(item.id) }
    private func setPins(_ ids: Set<String>, pinned: Bool) {
        let cloudIDs = ids.filter { $0.hasPrefix("cloud:") }.map { String($0.dropFirst(6)) }
        let localIDs = Set(ids.filter { !$0.hasPrefix("cloud:") })
        var value = pins; value.set(localIDs, pinned: pinned, owner: pinOwner)
        if let data = try? JSONEncoder().encode(value) { pinData = data }
        Task { for id in cloudIDs { await model.changeAccountShelf(.pin(bookID: id, pinned: pinned)) } }
    }
    private func migrateCloudPinsIfNeeded() async {
        guard let shelf = model.accountShelf, shelf.isAuthoritative, !shelf.pinsInitialized, pinMigrationOwner != pinOwner else { return }
        pinMigrationOwner = pinOwner
        let available = Set(shelf.books.map(\.id)).union(shelf.archivedBookIDs)
        let hasPendingPins = model.accountActions.contains { if case .pin = $0.action { return true }; return false }
        let legacy = pins.cloudMigrationIDs(owner: pinOwner, available: available, pinsInitialized: shelf.pinsInitialized, hasPendingPins: hasPendingPins)
        for id in legacy.sorted() {
            await model.changeAccountShelf(.pin(bookID: id, pinned: true))
            if model.accountActions.contains(where: \.conflict) { break }
        }
    }
    private func changeVisibility(_ items: [LibraryShelfItem]) {
        if filter == .archived {
            Task { await model.changeShelfVisibility(items, archived: false) }
        } else {
            removalItems = items; confirmingRemoval = true
        }
    }

    private var selectionToolbar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("已选 \(selectedIDs.count) 本")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack { selectionActions }
                VStack(alignment: .leading, spacing: 0) { selectionActions }
            }
        }.padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library-selection-toolbar")
    }

    @ViewBuilder private var selectionActions: some View {
        Button { changeVisibility(selectedItems) } label: {
            Label(filter == .archived ? L("恢复") : L("移除"), systemImage: filter == .archived ? "arrow.uturn.backward" : "archivebox")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.disabled(selectedItems.isEmpty || model.busy).accessibilityIdentifier("library-selection-remove-restore")
        Button { setPins(selectedIDs, pinned: !selectionIsPinned) } label: {
            Label(selectionIsPinned ? L("取消收藏") : L("收藏"), systemImage: selectionIsPinned ? "star.slash" : "star")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.disabled(selectedIDs.isEmpty)
        Button { sharing = ShelfShareSelection(items: selectedItems) } label: {
            Label(L("分享"), systemImage: "square.and.arrow.up").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.disabled(selectedItems.isEmpty)
    }

}

/// Sync text observes its own small subtree instead of invalidating all shelf items.
private struct LibraryShelfSyncStatus: View {
    @Environment(\.locale) private var interfaceLocale
    let model: LibraryModel
    var body: some View {
        let _ = interfaceLocale
        if model.syncHasWarning && !model.syncStatus.isEmpty {
            Text(model.syncStatus).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct BookCover: View {
    @Environment(\.locale) private var interfaceLocale
    let book: LocalBook
    var resource: BookCoverResource? = nil
    var body: some View {
        let _ = interfaceLocale
        ShelfBookCover(title: book.title, author: book.author, compact: true, resource: resource).frame(width: 58, height: 80)
    }
}
struct LocalLibraryInfo: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            List {
                Section(L("在此设备上")) { Text(L("书籍、阅读位置、笔记和草稿保存在应用本机目录。导入不需要 Apple 登录，也不上传到云端。")); Text(L("删除应用可能移除本机数据。请用书籍详情里的导出入口保留原件和个人记录。")) }
                Section(L("云端账号")) { Text(L("当前尚未连接 Leafhour 云端书房。本机导入的书籍和记录尚未同步到任何云端账号。")) }
                Section(L("阅读与来源")) { Text(L("原文保留自己的来源版本。缺少译文时继续显示原文；扫描 PDF 保持原页，不伪造文字或翻译。")) }
            }.navigationTitle(L("这间书房")).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
        }
    }
}

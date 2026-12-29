import AppKit
import LeafhourCore
import QuickLook
import SwiftUI

enum ShelfPage: Hashable {
    case library, reflections, community, classics, devices

    var title: LocalizedStringKey {
        switch self {
        case .library: "My Shelf"
        case .reflections: "My Reflections"
        case .community: "Community Picks"
        case .classics: "Classics"
        case .devices: "Devices"
        }
    }
}

enum ShelfFilter: String, CaseIterable, Identifiable {
    case all, reading, unread, finished, pinned, offline, removed
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All Books"
        case .reading: "In Progress"
        case .unread: "Unread"
        case .finished: "Finished"
        case .pinned: "Pinned"
        case .offline: "Downloaded"
        case .removed: "Removed Books"
        }
    }

    func includes(_ book: ShelfEntry, pinned: Bool) -> Bool {
        switch self {
        case .all, .removed: true
        case .reading: book.readingStatus == .reading
        case .unread: book.readingStatus == .unread
        case .finished: book.readingStatus == .finished
        case .pinned: pinned
        case .offline: book.isOffline
        }
    }
}

private enum ShelfSort: String, CaseIterable, Identifiable {
    case shelf, recent, title, author
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .shelf: "Shelf Order"
        case .recent: "Recent Activity"
        case .title: "Title"
        case .author: "Author"
        }
    }
}

private enum ShelfLayout: String, CaseIterable, Identifiable {
    case grid, list
    var id: Self { self }
    var title: LocalizedStringKey { self == .grid ? "Grid" : "List" }
    var symbol: String { self == .grid ? "square.grid.2x2" : "list.bullet" }
}

struct DesktopShelf: View {
    let library: DesktopLibrary
    let page: ShelfPage
    let scrollPosition: ShelfScrollPosition
    @Binding var filter: ShelfFilter
    @Binding var search: String
    let openImporter: () -> Void
    let openLocalImporter: () -> Void
    @Binding var showsConversation: Bool
    var requestSignIn: () -> Void = {}
    var onOpenConversationSource: () -> Void = {}

    @Environment(\.colorScheme) private var appearance
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("libraryShelfLayout") private var layout: ShelfLayout = .grid
    @AppStorage("libraryShelfSort") private var sort: ShelfSort = .shelf
    @State private var showingSearch = false
    @State private var narrowList = false
    @State private var inspectorBookID: String?
    @State private var removal: ShelfEntry?
    @State private var previewURL: URL?
    @State private var giftSelection: DesktopGiftSelection?

    private var palette: ReadingPalette { appearance == .dark ? .dark : .light }
    private var isLibrary: Bool { page == .library }
    private var isRemoved: Bool { isLibrary && filter == .removed }
    private var showsOpening: Bool { isLibrary && filter == .all && searchQuery.isEmpty }
    private var searchQuery: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var allBooks: [ShelfEntry] {
        if page == .community, library.account != nil { return library.communityEntries }
        if !isLibrary { return DesktopClassic.allCases.map(ShelfEntry.sample) }
        return isRemoved ? library.removedEntries : library.myShelfEntries
    }
    private var pins: Set<String> { isLibrary ? library.shelf?.pinnedBookIDs ?? [] : [] }

    private var results: [ShelfEntry] {
        // Compute localized labels once per shelf pass, not inside the sort comparator.
        let query = searchQuery
        let entries = allBooks.compactMap { entry -> (ShelfEntry, String, String)? in
            guard !isLibrary || filter.includes(entry, pinned: pins.contains(entry.id)) else { return nil }
            let display = entry.presentation
            let searchText = [display.title, display.author, entry.title, entry.author, display.originalTitle].joined(separator: "\n")
            guard query.isEmpty || searchText.localizedStandardContains(query) else { return nil }
            return (entry, display.title, display.author)
        }
        let ordered = switch sort {
        case .shelf: entries
        case .recent: entries.sorted { ($0.0.activityAt ?? .distantPast) > ($1.0.activityAt ?? .distantPast) }
        case .title: entries.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
        case .author: entries.sorted {
            if $0.2.isEmpty != $1.2.isEmpty { return !$0.2.isEmpty }
            let order = $0.2.localizedStandardCompare($1.2)
            return order == .orderedSame ? $0.1.localizedStandardCompare($1.1) == .orderedAscending : order == .orderedAscending
        }
        }
        let books = ordered.map(\.0)
        return isRemoved || pins.isEmpty ? books : books.filter { pins.contains($0.id) } + books.filter { !pins.contains($0.id) }
    }

    private var inspectedBook: ShelfEntry? {
        guard let inspectorBookID else { return nil }
        return allBooks.first { $0.id == inspectorBookID }
    }

    private var conversationSelected: Bool { isLibrary && showsConversation && library.shelfConversation != nil }

    var body: some View {
        let books = results
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                shelfNotice
                if showsOpening {
                    DesktopShelfOpening(library: library, palette: palette, openImporter: openImporter, showDetails: showDetails)
                }
                if !isLibrary {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(page.title).font(bookFont(40)).accessibilityAddTraits(.isHeader)
                        if page == .community {
                            if library.account == nil {
                                Button("Sign in to browse the full catalog and add books to your shelf", action: requestSignIn)
                                    .buttonStyle(.link)
                            } else {
                                Text("Public editions to explore. Add the books you want to keep.")
                                    .foregroundStyle(palette.muted)
                            }
                        } else {
                            Text("Public-domain editions ready to read or listen to on this Mac.")
                                .foregroundStyle(palette.muted)
                        }
                    }
                }
                if isLibrary {
                    if !books.isEmpty || !showsOpening || !library.removedEntries.isEmpty {
                        shelfHeader(count: books.count)
                    }
                }
                else { shelfControls }
                bookCollection(books)
            }
            .frame(maxWidth: 1260, alignment: .leading)
            .padding(.horizontal, 30)
            .padding(.top, 27)
            .padding(.bottom, 66)
            .frame(maxWidth: .infinity)
            .background { ShelfScrollAnchor(position: scrollPosition).frame(width: 0, height: 0) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { libraryWork }
        .background(palette.paper)
        .foregroundStyle(palette.ink)
        .overlay {
            if isLibrary && !conversationSelected {
                GeometryReader { geometry in
                    DesktopShelfAgent(library: library, palette: palette, availableSize: geometry.size,
                                      signIn: requestSignIn, dock: dockConversation)
                }
            }
        }
        .searchable(text: $search, isPresented: $showingSearch, placement: .toolbar, prompt: "Find a book")
        .onChange(of: search) { _, _ in scrollPosition.reset() }
        .onChange(of: sort) { _, _ in scrollPosition.reset() }
        .onChange(of: filter) { _, _ in clearSelection() }
        .onChange(of: page) { _, _ in clearSelection() }
        .onChange(of: library.account?.id) { _, _ in clearSelection() }
        .toolbar {
            ToolbarItemGroup {
                Picker("Library Layout", selection: $layout) {
                    ForEach(ShelfLayout.allCases) { item in Label(item.title, systemImage: item.symbol).tag(item) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Library Layout")

                importControl
            }
        }
        .inspector(isPresented: Binding(get: { conversationSelected || inspectedBook != nil }, set: { if !$0 { closeInspector() } })) {
            inspectorContent
                .inspectorColumnWidth(min: 278, ideal: 369, max: 544)
        }
        .quickLookPreview($previewURL)
        .sheet(item: $giftSelection) { selection in
            DesktopBookGift(selection: selection, library: library, palette: palette)
        }
        .confirmationDialog("Remove from Shelf?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { entry in
            Button("Remove from Shelf", role: .destructive) {
                Task { await library.setShelfVisibility(entry, removed: true) }
            }
        } message: { entry in
            removalMessage(for: entry)
        }
    }

    @ViewBuilder private var inspectorContent: some View {
        if conversationSelected, let conversation = library.shelfConversation {
            ConversationPane(conversation: conversation, palette: palette, isActive: scenePhase == .active,
                             pauseBookAudio: { library.listening.pause() }, librarySourceAction: sourceAction,
                             openSource: { _ in }, requestSignIn: requestSignIn, close: closeInspector,
                             shelfPresentation: .inspector(bookDetails: inspectedBook == nil ? nil : showInspectedBook))
                .desktopSidebarReveal(from: .trailing)
                .background(palette.paper)
                .id(library.account?.id)
        } else if let entry = inspectedBook {
            VStack(spacing: 0) {
                DesktopShelfInspectorHeader(palette: palette, conversationSelected: false, showBook: nil,
                                            showConversation: isLibrary && library.shelfConversation != nil
                                            ? { dockConversation(nil) } : nil, close: closeInspector)
                ShelfBookInspector(entry: entry, palette: palette, library: library,
                                   pinned: pins.contains(entry.id), removed: isRemoved, open: { open(entry) },
                                   sendGift: giftAction(for: entry),
                                   showOriginal: { preview(entry) }, requestRemoval: { removal = entry })
                    .id(entry.id)
            }
        }
    }

    private func dockConversation(_ bookID: String?) {
        guard library.shelfConversation != nil else { return }
        if inspectorBookID == nil, let bookID, allBooks.contains(where: { $0.id == bookID }) { inspectorBookID = bookID }
        withAnimation(reduceMotion ? nil : .desktopSidebarReveal) { showsConversation = true }
    }

    private func closeInspector() {
        showsConversation = false
        inspectorBookID = nil
    }

    private func showInspectedBook() { showsConversation = false }

    private func sourceAction(_ source: DesktopSource) -> (() -> Void)? {
        guard library.openingEntryID == nil, library.canOpenShelfSource(source) else { return nil }
        return {
            Task {
                if await library.openShelfSource(source) {
                    onOpenConversationSource()
                } else if !Task.isCancelled, library.error == nil {
                    library.error = String(localized: "This source couldn’t be located in the book.")
                }
            }
        }
    }

    private func removalMessage(for entry: ShelfEntry) -> Text {
        let title = entry.presentation.title
        return Text("You can restore “\(title)” from Removed Books. Its reading records will be kept.")
    }

    private func clearSelection() {
        scrollPosition.reset()
        inspectorBookID = nil
        previewURL = nil
        removal = nil
        giftSelection = nil
    }

    @ViewBuilder private var importControl: some View {
        Group {
            if library.account != nil {
                Menu {
                    Button("Import on This Mac Only", action: openLocalImporter)
                } label: {
                    Label("Import and Sync Book", systemImage: "plus")
                } primaryAction: {
                    openImporter()
                }
                .help("Read on this Mac first and sync to your cloud library in the background")
            } else {
                Button(action: openImporter) { Label("Import Book", systemImage: "plus") }
                    .help("Import a PDF, EPUB, text or Markdown file")
            }
        }
        .disabled(library.working != nil || library.bookImport != nil || library.openingEntryID != nil)
    }

    @ViewBuilder private var libraryWork: some View {
        if let work = library.working {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(work)
                Spacer()
            }.padding(13).background(.bar)
        } else if let activity = library.bookImport {
            HStack(spacing: 10) {
                if activity.progress.total > 0 {
                    ProgressView(value: Double(activity.progress.completed), total: Double(activity.progress.total))
                        .frame(width: 62)
                } else {
                    ProgressView().controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.filename).lineLimit(1).truncationMode(.middle).help(activity.filename)
                    Text(importStage(activity.progress.stage)).font(.caption).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 40)
            }.padding(13).background(.bar)
        }
    }

    private func importStage(_ stage: ImportProgress.Stage) -> LocalizedStringKey {
        switch stage {
        case .retaining: "Saving the original on this Mac…"
        case .extracting: "Preparing the book for reading…"
        case .verifying: "Checking the offline copy…"
        }
    }

    @ViewBuilder private var shelfNotice: some View {
        if isLibrary || page == .community, let message = library.status {
            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                Text(message).frame(maxWidth: .infinity, alignment: .leading)
                if library.account != nil { Button("Retry") { Task { await library.refresh() } } }
            }
            .font(.callout).foregroundStyle(palette.muted)
        }
        if isLibrary, let pending = library.shelfActions.first {
            pendingNotice(pending)
        }
    }

    private func pendingNotice(_ pending: PendingAccountShelfAction) -> some View {
        let title: LocalizedStringKey = pending.conflict ? "Shelf changed on another device" : "Shelf changes waiting to sync"
        let symbol = pending.conflict ? "exclamationmark.circle" : "arrow.triangle.2.circlepath"
        return HStack(spacing: 9) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry") { Task { await library.retryShelfAction(pending) } }
            Button("Cancel Change") { Task { await library.cancelShelfAction(pending) } }
        }
        .font(.callout)
        .controlSize(.small)
        .disabled(library.changingShelf)
    }

    private func shelfHeader(count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                shelfTitle(count)
                Spacer(minLength: 0)
                shelfControls
            }
            VStack(alignment: .leading, spacing: 11) {
                shelfTitle(count)
                shelfControls
            }
        }
    }

    private func shelfTitle(_ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(isRemoved ? "Removed Books" : "Your books")
                .font(bookFont(29)).accessibilityAddTraits(.isHeader)
            Text(count, format: .number).font(.callout.monospacedDigit()).foregroundStyle(palette.muted)
                .accessibilityLabel(Text("Book count"))
                .accessibilityValue(Text(count, format: .number))
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var shelfControls: some View {
        ViewThatFits(in: .horizontal) {
            shelfMenus
            shelfMenus.labelStyle(.iconOnly)
        }
    }

    private var shelfMenus: some View {
        HStack(spacing: 9) {
            if isLibrary {
                Menu {
                    Picker("Filter Books", selection: $filter) {
                        ForEach(ShelfFilter.allCases) { option in Text(option.title).tag(option) }
                    }
                } label: { Label(filter.title, systemImage: "line.3.horizontal.decrease") }
                .help("Filter Books")
                .accessibilityValue(Text(filter.title))
                .accessibilityIdentifier("mac-shelf-filter")
            }
            Menu {
                Picker("Sort Books", selection: $sort) {
                    ForEach(ShelfSort.allCases) { option in Text(option.title).tag(option) }
                }
            } label: { Label(sort.title, systemImage: "arrow.up.arrow.down") }
            .help("Sort Books")
            .accessibilityValue(Text(sort.title))
            .accessibilityIdentifier("mac-shelf-sort")
        }
        .controlSize(.small)
        .fixedSize()
    }

    @ViewBuilder private func bookCollection(_ books: [ShelfEntry]) -> some View {
        if !books.isEmpty {
            if layout == .grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145, maximum: 237), spacing: 14)],
                          alignment: .leading, spacing: 20) {
                    ForEach(books) { book in tile(book, compact: false) }
                }
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(books) { book in tile(book, compact: true) }
                }
                .onGeometryChange(for: Bool.self) { $0.size.width < 400 } action: { narrowList = $0 }
            }
        } else if !searchQuery.isEmpty {
            VStack(spacing: 8) {
                ContentUnavailableView.search(text: searchQuery)
                HStack {
                    Button("Clear Search") { search = "" }
                    if isLibrary && filter != .all {
                        Button("Show All Books") { filter = .all }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        } else if page == .community {
            ContentUnavailableView {
                Label("No Community Picks Available", systemImage: "book.closed")
            } actions: {
                Button("Refresh Library") { Task { await library.refresh() } }
            }
        } else if filter != .all && isLibrary {
            ContentUnavailableView {
                Label("No Books Here", systemImage: "books.vertical")
            } actions: {
                Button("Show All Books") { filter = .all }
            }
        }
    }

    @ViewBuilder private func tile(_ entry: ShelfEntry, compact: Bool) -> some View {
        let tile = ShelfBookTile(entry: entry, library: library, palette: palette, compact: compact,
                      pinned: pins.contains(entry.id), removed: isRemoved,
                      isInspected: inspectorBookID == entry.id, open: { open(entry) },
                      details: { showDetails(entry) },
                      sendGift: giftAction(for: entry),
                      preview: { preview(entry) }, remove: { removal = entry }, narrowList: compact && narrowList)
            .id(entry.id)
        if page == .community, entry.remote != nil {
            let layout = compact ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 4))
            layout {
                tile
                Group {
                    if entry.belongsToMyShelf {
                        Label("On My Shelf", systemImage: "checkmark").foregroundStyle(palette.muted)
                    } else {
                        Button("Add to My Shelf", systemImage: "plus") {
                            Task { await library.addToMyShelf(entry) }
                        }
                        .disabled(library.changingShelf || library.account == nil)
                        .accessibilityIdentifier("mac-community-add")
                    }
                }
                .controlSize(.small)
                .font(.callout)
                .frame(minHeight: 24)
                .padding(.horizontal, 6)
            }
        } else { tile }
    }

    private func open(_ book: ShelfEntry) {
        if isRemoved { showDetails(book); return }
        Task { await library.open(book) }
    }

    private func showDetails(_ book: ShelfEntry) {
        inspectorBookID = book.id
        showsConversation = false
    }

    private func giftAction(for entry: ShelfEntry) -> (() -> Void)? {
        guard !isRemoved, let bookID = entry.giftBookID else { return nil }
        return {
            guard let account = library.account else { requestSignIn(); return }
            giftSelection = DesktopGiftSelection(entry: entry, bookID: bookID, ownerID: account.id)
        }
    }

    private func preview(_ entry: ShelfEntry) {
        guard let book = entry.local else { return }
        Task {
            if let url = await library.localBookFile(book, cover: false) { previewURL = url }
        }
    }
}

// The shelf view is recreated when the reader closes. Keep the clip view's
// actual origin in the window so a rebuilt lazy grid can resume at that point.
@MainActor
final class ShelfScrollPosition {
    fileprivate weak var anchor: ShelfScrollAnchor.AnchorView?
    fileprivate var origin = CGPoint.zero

    func reset() {
        origin = .zero
        anchor?.restore(.zero)
    }
}

private struct ShelfScrollAnchor: NSViewRepresentable {
    let position: ShelfScrollPosition

    func makeNSView(context: Context) -> AnchorView { AnchorView(position: position) }
    func updateNSView(_ view: AnchorView, context: Context) {}

    final class AnchorView: NSView {
        private let position: ShelfScrollPosition
        private weak var scroll: NSScrollView?
        private var restoring = false

        init(position: ShelfScrollPosition) {
            self.position = position
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            scroll = nil
            if position.anchor === self { position.anchor = nil }
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        private func attach() {
            guard window != nil, let scroll = enclosingScrollView else { return }
            self.scroll = scroll
            position.anchor = self
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipMoved(_:)),
                                                   name: NSView.boundsDidChangeNotification, object: clip)
            restore(position.origin)
        }

        fileprivate func restore(_ target: CGPoint) {
            guard let scroll else { return }
            restoring = true
            defer { restoring = false }
            scroll.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            clip.scroll(to: target)
            scroll.reflectScrolledClipView(clip)
            position.origin = clip.bounds.origin
        }

        @objc private func clipMoved(_ notification: Notification) {
            guard !restoring, window != nil, position.anchor === self, let scroll else { return }
            position.origin = scroll.contentView.bounds.origin
        }
    }
}

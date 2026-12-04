import AppKit
import SwiftUI

enum ShelfPage: Hashable { case library, classics, devices }

struct DesktopShelf: View {
    let library: DesktopLibrary
    var page: ShelfPage
    var openImporter: () -> Void
    @Environment(\.colorScheme) private var appearance
    @State private var search = ""
    @State private var showingSearch = false

    private var palette: ReadingPalette { appearance == .dark ? .dark : .light }
    private var shelves: [ShelfEntry] {
        let items = page == .classics ? DesktopClassic.allCases.map(ShelfEntry.sample) : library.entries
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? items : items.filter { ($0.title + " " + $0.author).localizedStandardContains(query) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if let message = library.status {
                    HStack {
                        Image(systemName: "info.circle")
                        Text(message).frame(maxWidth: .infinity, alignment: .leading)
                        if library.account != nil {
                            Button("Retry") { Task { await library.refresh() } }
                        }
                    }
                    .font(.callout).foregroundStyle(palette.muted)
                }
                if page == .library, search.isEmpty { libraryOpening }
                if page == .classics {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Classics").font(bookFont(46))
                        Text("Public-domain editions ready to read or listen to on this Mac.")
                            .foregroundStyle(palette.muted).font(.system(size: 14))
                    }
                }
                if !shelves.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        if page == .library { Text("Your books").font(bookFont(25)) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 164), spacing: 24)], alignment: .leading, spacing: 27) {
                            ForEach(shelves) { entry in
                                VStack(alignment: .leading, spacing: 5) {
                                    Button { open(entry) } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            ShelfCover(entry: entry, library: library, palette: palette)
                                                .frame(height: 164)
                                            Text(entry.title)
                                                .font(.system(size: 13, weight: .semibold))
                                                .lineLimit(2).multilineTextAlignment(.leading)
                                            Text(entry.author).font(.system(size: 11))
                                                .foregroundStyle(palette.muted).lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text("Open \(entry.title)"))
                                    .accessibilityValue(entry.local?.hasOnlySomeChapters == false ? Text("Available offline") : Text(""))
                                    .contextMenu {
                                        Button("Reading Notes", systemImage: "note.text") {
                                            Task { await library.open(entry, readingNotes: true) }
                                        }
                                        if let remote = entry.remote {
                                            if entry.local == nil || entry.local?.hasOnlySomeChapters == true || entry.local?.cloud?.contentVersion != remote.contentVersion {
                                                Button("Save for Offline Reading") { library.saveOffline(remote) }
                                            }
                                            if entry.local?.cloud?.contentVersion != remote.contentVersion, entry.local != nil {
                                                Button("Open current edition") { Task { await library.openCurrentEdition(entry) } }
                                            }
                                            let saved = library.savedEditions(for: entry)
                                            if !saved.isEmpty {
                                                Menu("Saved Editions") {
                                                    ForEach(saved) { book in
                                                        Button(book.importedAt.formatted(date: .abbreviated, time: .shortened)) {
                                                            Task { await library.openSavedEdition(book) }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    bookActivity(entry)
                                }
                            }
                        }
                    }
                } else if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .frame(maxWidth: 1050, alignment: .leading)
            .padding(.horizontal, 43)
            .padding(.top, 38).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
            .disabled(library.working != nil)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let work = library.working {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(work)
                    Spacer()
                }.padding(13).background(.bar)
            }
        }
        .background(palette.paper)
        .foregroundStyle(palette.ink)
        .searchable(text: $search, isPresented: $showingSearch, placement: .toolbar, prompt: "Find a book")
        .onChange(of: page) { _, _ in search = "" }
        .toolbar {
            ToolbarItem {
                Button(action: openImporter) { Label("Import Book", systemImage: "plus") }
                    .keyboardShortcut("o", modifiers: .command).disabled(library.working != nil)
                    .help("Import a PDF, EPUB, text or Markdown file")
            }
        }
    }

    @ViewBuilder private func bookActivity(_ entry: ShelfEntry) -> some View {
        if library.openingEntryID == entry.id {
            ProgressView("Opening book…").controlSize(.small)
        } else if let remote = entry.remote, let activity = library.offlineSaves.activities[remote.id] {
            switch activity {
            case .saving(let progress):
                HStack {
                    if let progress { ProgressView(value: progress) }
                    else { ProgressView().controlSize(.small) }
                    Button("Cancel") { library.offlineSaves.cancel(remote.id) }.buttonStyle(.link)
                }
                .accessibilityLabel("Saving for offline reading")
            case .failed:
                Button("Retry Offline Save") { library.saveOffline(remote) }.buttonStyle(.link).font(.caption)
            }
        }
    }

    private var libraryOpening: some View {
        let recent = library.recentEntry
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                openingCopy(recent)
                    .frame(minWidth: 270, maxWidth: .infinity, alignment: .leading)
                heroImage
                    .frame(width: 300, height: 241)
            }
            openingCopy(recent)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.line))
    }

    private func openingCopy(_ recent: ShelfEntry?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let recent {
                Label("Continue reading", systemImage: "bookmark").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text(recent.title).font(bookFont(36)).lineLimit(3)
                if !recent.author.isEmpty { Text(recent.author).foregroundStyle(palette.muted) }
                let savedEdition = library.resumesSavedEdition(recent)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { continuationActions(recent, savedEdition: savedEdition) }
                    VStack(alignment: .leading, spacing: 8) { continuationActions(recent, savedEdition: savedEdition) }
                }.padding(.top, 6)
            } else {
                Text("A room for reading").font(bookFont(42))
                    .accessibilityAddTraits(.isHeader)
                Text("Open a classic or bring a book of your own.").foregroundStyle(palette.muted).font(.system(size: 14))
                HStack(spacing: 9) {
                    Button("Read Alice") { open(.sample(.alice)) }
                        .buttonStyle(DesktopActionStyle(palette: palette))
                    Button("Import a Book", action: openImporter)
                        .buttonStyle(DesktopActionStyle(palette: palette, prominent: false))
                }.padding(.top, 8)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(26)
    }

    @ViewBuilder private func continuationActions(_ entry: ShelfEntry, savedEdition: Bool) -> some View {
        Button { Task { await library.resume(entry) } } label: {
            Label(savedEdition ? String(localized: "Resume saved edition") : String(localized: "Resume Reading"), systemImage: "arrow.right")
        }.buttonStyle(DesktopActionStyle(palette: palette))
        if savedEdition {
            Button("Open current edition") { Task { await library.openCurrentEdition(entry) } }
                .buttonStyle(.link)
        }
    }

    @ViewBuilder private var heroImage: some View {
        if let image = desktopImage("reading-window") {
            GeometryReader { geometry in
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }.accessibilityHidden(true)
        }
    }

    private func open(_ entry: ShelfEntry) { Task { await library.open(entry) } }
}

private struct ShelfCover: View {
    var entry: ShelfEntry
    let library: DesktopLibrary
    var palette: ReadingPalette
    @State private var remoteImage: NSImage?

    var body: some View {
        GeometryReader { geometry in
            let match = entry.bundledClassic
            if let image = remoteImage ?? match.flatMap({ desktopImage($0.id + "-320") }) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            } else {
                CoverPlaceholder(title: entry.title, author: entry.author, palette: palette)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
        .task(id: (library.account?.id ?? "") + (entry.remote?.coverPath ?? "")) {
            remoteImage = nil
            guard let path = entry.remote?.coverPath, let owner = library.account?.id,
                  let data = try? await library.covers.data(path: path, ownerID: owner, client: library.cloud),
                  !Task.isCancelled else { return }
            remoteImage = NSImage(data: data)
        }
    }
}

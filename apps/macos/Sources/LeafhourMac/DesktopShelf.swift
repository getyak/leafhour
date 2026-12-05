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
            VStack(alignment: .leading, spacing: 28) {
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
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 184), spacing: 18)], alignment: .leading, spacing: 18) {
                            ForEach(shelves) { entry in
                                VStack(alignment: .leading, spacing: 5) {
                                    Button { open(entry) } label: {
                                        VStack(alignment: .leading, spacing: 9) {
                                            ShelfCover(entry: entry, library: library, palette: palette)
                                                .frame(width: 95, height: 142)
                                                .shadow(color: .black.opacity(0.15), radius: 7, x: 2, y: 5)
                                                .frame(maxWidth: .infinity, minHeight: 162)
                                                .background(palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(entry.title).font(.system(size: 13, weight: .semibold))
                                                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                                Text(entry.author).font(.system(size: 11))
                                                    .foregroundStyle(palette.muted).lineLimit(1)
                                            }
                                            .padding(.horizontal, 4).padding(.bottom, 3)
                                        }
                                    }
                                    .buttonStyle(ShelfTileStyle(palette: palette))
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
        let featured = recent ?? .sample(.alice)
        let stage = ShelfArtwork(entry: featured, library: library) { cover in
            DesktopBookStage(entry: featured, cover: cover)
                .frame(height: 254)
                .contentShape(Rectangle())
                .onTapGesture { openFeatured(recent) }
                .accessibilityHidden(true)
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                openingCopy(recent).frame(minWidth: 280, maxWidth: .infinity, alignment: .leading)
                stage.frame(width: 312)
            }
            VStack(alignment: .leading, spacing: 0) {
                openingCopy(recent).frame(maxWidth: .infinity, alignment: .leading)
                stage.frame(height: 206).clipped()
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 17).fill(
                LinearGradient(colors: [Color(hex: 0x13251f), Color(hex: 0x233d32)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.15)) }
        .shadow(color: .black.opacity(appearance == .dark ? 0.30 : 0.16), radius: 18, x: 0, y: 9)
    }

    private func openingCopy(_ recent: ShelfEntry?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let recent {
                Label("Continue reading", systemImage: "bookmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xe5cb8d))
                Text(recent.title).font(bookFont(42)).lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
                if !recent.author.isEmpty { Text(recent.author).foregroundStyle(ReadingPalette.dark.muted) }
                let savedEdition = library.resumesSavedEdition(recent)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { continuationActions(recent, savedEdition: savedEdition) }
                    VStack(alignment: .leading, spacing: 8) { continuationActions(recent, savedEdition: savedEdition) }
                }.padding(.top, 8)
            } else {
                Text("A room for reading").font(bookFont(48))
                    .accessibilityAddTraits(.isHeader)
                Text("Open a classic or bring a book of your own.")
                    .foregroundStyle(ReadingPalette.dark.muted).font(.system(size: 14))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) { arrivalActions }
                    VStack(alignment: .leading, spacing: 8) { arrivalActions }
                }.padding(.top, 8)
            }
        }
        .foregroundStyle(ReadingPalette.dark.ink)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28).padding(.vertical, 25)
    }

    @ViewBuilder private var arrivalActions: some View {
        Button("Read Alice") { openFeatured(nil) }
            .buttonStyle(DesktopActionStyle(palette: .dark))
        Button("Import a Book", action: openImporter)
            .buttonStyle(DesktopActionStyle(palette: .dark, prominent: false))
    }

    @ViewBuilder private func continuationActions(_ entry: ShelfEntry, savedEdition: Bool) -> some View {
        Button { openFeatured(entry) } label: {
            Label(savedEdition ? String(localized: "Resume saved edition") : String(localized: "Resume Reading"), systemImage: "arrow.right")
        }.buttonStyle(DesktopActionStyle(palette: .dark))
        if savedEdition {
            Button("Open current edition") { Task { await library.openCurrentEdition(entry) } }
                .buttonStyle(.link).tint(ReadingPalette.dark.accent)
        }
    }

    private func openFeatured(_ entry: ShelfEntry?) {
        if let entry { Task { await library.resume(entry) } }
        else { open(.sample(.alice)) }
    }

    private func open(_ entry: ShelfEntry) { Task { await library.open(entry) } }
}

private struct ShelfTileStyle: ButtonStyle {
    let palette: ReadingPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(hovered ? palette.accent.opacity(0.55) : palette.line) }
            .contentShape(RoundedRectangle(cornerRadius: 11))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .offset(y: hovered && !reduceMotion ? -2 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovered)
            .onHover { hovered = $0 }
    }
}

private struct ShelfCover: View {
    let entry: ShelfEntry
    let library: DesktopLibrary
    let palette: ReadingPalette

    var body: some View {
        ShelfArtwork(entry: entry, library: library) { image in
            GeometryReader { geometry in
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    CoverPlaceholder(title: entry.title, author: entry.author, palette: palette)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
        }
    }
}

private struct ShelfArtwork<Content: View>: View {
    let entry: ShelfEntry
    let library: DesktopLibrary
    @ViewBuilder var content: (NSImage?) -> Content
    @State private var loaded: (Request, NSImage)?

    private struct Request: Equatable {
        let owner: String?
        let path: String?
        let classic: DesktopClassic?
    }

    var body: some View {
        let request = Request(owner: library.account?.id, path: entry.remote?.coverPath, classic: entry.bundledClassic)
        content(loaded?.0 == request ? loaded?.1 : nil)
            .task(id: request) {
                if let classic = request.classic, let image = desktopImage(classic.id + "-320") {
                    loaded = (request, image)
                } else if let path = request.path, let owner = request.owner,
                          let data = try? await library.covers.data(path: path, ownerID: owner, client: library.cloud),
                          let image = NSImage(data: data), !Task.isCancelled {
                    loaded = (request, image)
                }
            }
    }
}

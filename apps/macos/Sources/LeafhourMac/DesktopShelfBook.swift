import AppKit
import ImageIO
import LeafhourCore
import PDFKit
import SwiftUI

struct ShelfBookTile: View {
    let entry: ShelfEntry
    let library: DesktopLibrary
    let palette: ReadingPalette
    let compact: Bool
    let pinned: Bool
    let removed: Bool
    let isInspected: Bool
    let open: () -> Void
    let details: () -> Void
    let sendGift: (() -> Void)?
    let preview: () -> Void
    let remove: () -> Void
    var narrowList = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focus: Focus?
    @State private var hovered = false

    private enum Focus: Hashable { case book, info, menu }
    private var highlighted: Bool { hovered || focus != nil || isInspected }
    private var showActions: Bool { highlighted || voiceOver || switchControl }
    private var sideStatus: Bool { compact && !narrowList }
    private var opening: Bool { library.openingEntryID == entry.id }
    private var display: PublicBookPresentation.Value { entry.presentation }
    private let actionsWidth: CGFloat = 90
    private let statusHeight: CGFloat = 16
    private let compactStatusWidth: CGFloat = 106

    var body: some View {
        bookFace
            .overlay(alignment: sideStatus ? .trailing : .bottomLeading) {
                ShelfBookStatus(entry: entry, library: library, palette: palette, opening: opening, showPin: compact && pinned)
                    .frame(width: sideStatus ? compactStatusWidth : nil, height: statusHeight,
                           alignment: sideStatus ? .trailing : .leading)
                    .padding(.trailing, compact ? actionsWidth : 12)
                    .padding(.leading, compact ? (narrowList ? 55 : 0) : 12)
                    .padding(.bottom, compact ? (narrowList ? 7 : 0) : 10)
            }
            .overlay(alignment: compact ? .trailing : .topTrailing) {
                // A transparent Menu still installs native controls and tracking areas.
                // Keep the book button focusable and mount its controls only on demand.
                if showActions { actions.transition(.opacity) }
            }
            .background(palette.accent.opacity(isInspected ? 0.11 : highlighted ? 0.06 : 0), in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(palette.accent.opacity(focus != nil ? 1 : isInspected || (highlighted && contrast == .increased) ? 0.65 : 0),
                                  lineWidth: focus == nil ? 1 : 2)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect(cornerRadius: 8))
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted)
            .accessibilityElement(children: .contain)
    }

    private var bookFace: some View {
        Button(action: open) {
            Group {
                if compact {
                    HStack(spacing: 13) {
                        cover(width: 32, height: 46)
                        identity
                        if sideStatus {
                            Color.clear.frame(width: compactStatusWidth, height: statusHeight).accessibilityHidden(true)
                        }
                    }
                    .padding(.leading, 10).padding(.trailing, actionsWidth)
                    .padding(.vertical, 7)
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        cover(width: 96, height: 142)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8).padding(.bottom, 4)
                            .overlay(alignment: .topLeading) { if pinned { ShelfBookPin(palette: palette).padding(2) } }
                        identity
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .focused($focus, equals: .book)
        .onKeyPress(keys: ["i"]) { press in
            guard press.modifiers == .command else { return .ignored }
            details()
            return .handled
        }
        .disabled(library.working != nil || opening)
        .accessibilityLabel(removed ? Text("Book Details: \(display.title)") : Text("Open \(display.title)"))
        .accessibilityValue(entry.isOffline ? Text("Available offline") : Text(""))
        .accessibilityAddTraits(isInspected ? .isSelected : [])
        .help(display.title)
        .accessibilityAction(named: Text("Book Details")) { details() }
        .contextMenu { bookMenu }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(display.title)
                .font(compact ? .system(size: 13, weight: .medium) : bookFont(15, weight: .semibold))
                .lineLimit(compact ? 1 : 2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            Text(display.author)
                .font(.caption)
                .foregroundStyle(palette.muted)
                .lineLimit(1, reservesSpace: true)
            if !sideStatus {
                Color.clear.frame(width: 1, height: statusHeight).accessibilityHidden(true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cover(width: CGFloat, height: CGFloat) -> some View {
        ShelfCover(entry: entry, library: library, palette: palette)
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(highlighted ? 0.22 : 0.15), radius: highlighted ? 8 : 5, x: 2, y: 4)
            .offset(y: !compact && hovered && !reduceMotion ? -2 : 0)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button(action: details) { Image(systemName: "info.circle") }
                .buttonStyle(.borderless)
                .focused($focus, equals: .info)
                .help("Book Details")
                .accessibilityLabel("Book Details: \(display.title)")
            Menu { bookMenu } label: { Image(systemName: "ellipsis").imageScale(.medium) }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .focused($focus, equals: .menu)
                .help("More Book Actions")
                .accessibilityLabel("More Actions: \(display.title)")
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background { if !compact { Capsule().fill(.regularMaterial).allowsHitTesting(false) } }
        .padding(compact ? 10 : 7)
    }

    private var bookMenu: some View {
        ShelfBookActions(entry: entry, library: library, pinned: pinned, removed: removed,
                         showDetails: details, sendGift: sendGift, showOriginal: preview, requestRemoval: remove)
    }
}

private struct ShelfBookPin: View {
    let palette: ReadingPalette

    var body: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(palette.accent)
            .frame(width: 22, height: 22)
            .background(.thinMaterial, in: .circle)
            .accessibilityLabel("Pinned")
            .help("Pinned")
    }
}

// The tile reserves this slot even when it has no status. Updating the
// progress bar must not change the lazy grid or list's row heights.
private struct ShelfBookStatus: View {
    let entry: ShelfEntry
    let library: DesktopLibrary
    let palette: ReadingPalette
    let opening: Bool
    let showPin: Bool

    var body: some View {
        Group {
            if opening {
                HStack(spacing: 5) {
                    ProgressView().accessibilityHidden(true)
                    Text("Opening book…")
                }
                .allowsHitTesting(false)
            } else if let book = entry.local, let activity = library.bookUploads.activities[book.id],
                      entry.remote == nil {
                switch activity {
                case .pending:
                    Label("Sync Pending", systemImage: "arrow.triangle.2.circlepath")
                case .uploading:
                    HStack(spacing: 5) {
                        ProgressView().accessibilityHidden(true)
                        Text("Syncing…")
                    }
                case .failed(let message):
                    Button("Retry Sync") { Task { await library.syncBookToShelf(book) } }
                        .buttonStyle(.link).help(message)
                case .synced:
                    Label("Synced", systemImage: "checkmark.icloud")
                }
            } else if let remote = entry.remote, let activity = library.offlineSaves.activity(for: remote.id) {
                switch activity {
                case .saving(let progress):
                    HStack(spacing: 7) {
                        if let progress { ProgressView(value: progress).frame(minWidth: 24, maxWidth: 58) }
                        else { ProgressView() }
                        Button("Cancel") { library.offlineSaves.cancel(remote.id) }.buttonStyle(.link)
                    }.accessibilityLabel("Saving for offline reading")
                case .failed(let message):
                    Button("Retry Offline Save") { library.saveOffline(remote) }.buttonStyle(.link).help(message)
                }
            } else {
                HStack(spacing: 7) {
                    if showPin { ShelfBookPin(palette: palette) }
                    if entry.readingStatus == .finished {
                        Label("Finished", systemImage: "checkmark.circle")
                    } else if entry.readingStatus == .reading {
                        Label("In Progress", systemImage: "bookmark")
                    } else if entry.isOffline && entry.bundledClassic == nil {
                        Label("Downloaded", systemImage: "arrow.down.circle")
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .controlSize(.mini)
        .foregroundStyle(palette.muted)
        .font(.caption2)
        .lineLimit(1)
    }
}

private struct ShelfBookActions: View {
    let entry: ShelfEntry
    let library: DesktopLibrary
    let pinned: Bool
    let removed: Bool
    var showDetails: (() -> Void)? = nil
    var sendGift: (() -> Void)? = nil
    let showOriginal: () -> Void
    let requestRemoval: () -> Void

    private var canChangeAccountShelf: Bool {
        (removed || entry.belongsToMyShelf) && entry.remote != nil && library.shelf?.isAuthoritative == true && library.account != nil
    }
    private var hasLocalOriginal: Bool { entry.local?.cloud == nil && entry.local != nil && entry.bundledClassic == nil }

    var body: some View {
        if let showDetails { Button("Book Details", systemImage: "info.circle", action: showDetails) }
        if removed {
            if canChangeAccountShelf || hasLocalOriginal {
                Button("Restore to Shelf", systemImage: "arrow.uturn.backward") {
                    Task { await library.setShelfVisibility(entry, removed: false) }
                }.disabled(library.changingShelf)
            }
        } else {
            if !entry.belongsToMyShelf {
                Button("Add to My Shelf", systemImage: "plus") { Task { await library.addToMyShelf(entry) } }
                    .disabled(library.changingShelf)
            }
            if let sendGift {
                Button("Send as a Gift", systemImage: "envelope", action: sendGift)
            }
            Button("Reading Notes", systemImage: "note.text") {
                Task { await library.open(entry, readingNotes: true) }
            }
            if hasLocalOriginal, let book = entry.local {
                Button("Quick Look at Original", systemImage: "eye", action: showOriginal)
                if entry.remote == nil, library.account != nil, library.bookUploads.activities[book.id] == nil {
                    Button("Sync to Library", systemImage: "arrow.up.icloud") {
                        Task { await library.syncBookToShelf(book) }
                    }
                }
            }
            if let url = entry.publicURL {
                ShareLink(item: url) { Label("Share Book Link", systemImage: "square.and.arrow.up") }
            }
            if let remote = entry.remote {
                Divider()
                if !entry.isOffline || entry.isOlderEdition {
                    Button("Save for Offline Reading", systemImage: "arrow.down.circle") { library.saveOffline(remote) }
                }
                if entry.isOlderEdition {
                    Button("Open current edition", systemImage: "book.closed") { Task { await library.openCurrentEdition(entry) } }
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
                if canChangeAccountShelf {
                    Button(pinned ? "Unpin from Shelf" : "Pin to Shelf", systemImage: pinned ? "pin.slash" : "pin") {
                        Task { await library.changeAccountShelf(.pin(bookID: remote.id, pinned: !pinned)) }
                    }.disabled(library.changingShelf)
                    if remote.readingStateReady == true {
                        let finished = entry.readingStatus == .finished
                        Button(finished ? "Mark as Unfinished" : "Mark as Finished", systemImage: finished ? "bookmark" : "checkmark.circle") {
                            Task {
                                await library.changeAccountShelf(.mark(bookID: remote.id, contentVersion: remote.contentVersion, finished: !finished))
                            }
                        }.disabled(library.changingShelf)
                    }
                }
            }
            if canChangeAccountShelf || hasLocalOriginal {
                Divider()
                Button("Remove from Shelf…", systemImage: "archivebox", role: .destructive, action: requestRemoval)
                    .disabled(library.changingShelf || entry.local.map { library.bookUploads.activities[$0.id] == .uploading } == true)
            }
        }
    }
}

struct ShelfBookInspector: View {
    let entry: ShelfEntry
    let palette: ReadingPalette
    let library: DesktopLibrary
    let pinned: Bool
    let removed: Bool
    let open: () -> Void
    let sendGift: (() -> Void)?
    let showOriginal: () -> Void
    let requestRemoval: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ShelfCover(entry: entry, library: library, palette: palette)
                    .frame(width: 102, height: 151)
                    .shadow(color: .black.opacity(0.18), radius: 10, x: 2, y: 7)
                    .padding(.vertical, 19)
                    .frame(maxWidth: .infinity)
                    .background(palette.accent.opacity(0.055), in: .rect(cornerRadius: 12))
                bookIdentity
                actions
                metadata
            }
            .padding(20)
        }
        .background(palette.paper)
        .foregroundStyle(palette.ink)
    }

    private var bookIdentity: some View {
        let book = entry.presentation
        return VStack(alignment: .leading, spacing: 5) {
            Text(book.title).font(bookFont(25)).accessibilityAddTraits(.isHeader)
            if !book.author.isEmpty { Text(book.author).font(.callout).foregroundStyle(palette.muted) }
            if !book.originalTitle.isEmpty { Text(book.originalTitle).font(.caption).foregroundStyle(palette.muted) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metadata: some View {
        let book = entry.presentation
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            if let chapter = entry.remote?.resume?.label, !entry.isOlderEdition, !chapter.isEmpty {
                let title = PublicBookPresentation.resumeLabel(bookID: entry.remote?.id, visibility: entry.remote?.visibility,
                    label: chapter, chapterID: entry.remote?.resume?.chapterID, structure: entry.remote?.sourceStructure)
                Label(title, systemImage: "bookmark")
            }
            if let count = entry.remote?.chapterCount ?? entry.local?.chapters.count, count > 0 {
                Label { Text("Chapters: \(count)") } icon: { Image(systemName: "list.bullet") }
            }
            if entry.isOffline {
                Label("Available offline", systemImage: "arrow.down.circle")
            } else if entry.local?.hasOnlySomeChapters == true {
                Label("Saved chapters available offline", systemImage: "arrow.down.circle")
            } else if entry.remote != nil {
                Label("Requires a connection", systemImage: "wifi")
            }
            if let kind = entry.local?.kind, entry.remote == nil, kind != .unknown {
                Label(kind.rawValue.uppercased(), systemImage: "doc")
            }
            if entry.remote?.visibility == "public" || entry.bundledClassic != nil {
                Label("Public-domain edition", systemImage: "globe")
            } else if entry.remote?.visibility == "private" {
                Label("Private Book", systemImage: "lock")
            }
            if !book.description.isEmpty {
                Text(book.description).foregroundStyle(palette.ink).textSelection(.enabled)
            }
            if !book.scopeNote.isEmpty {
                Text(book.scopeNote).font(.caption).textSelection(.enabled)
            }
        }.font(.callout).foregroundStyle(palette.muted)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sendGift {
                Button(action: sendGift) {
                    HStack(spacing: 11) {
                        Image(systemName: "envelope")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 37, height: 39)
                            .background(palette.accent.opacity(0.12), in: .rect(cornerRadius: 4))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Send as a Gift").font(bookFont(17, weight: .medium))
                            Text("Send this book with a personal note.")
                                .font(.caption).foregroundStyle(palette.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(palette.accent)
                    .padding(9)
                }
                .buttonStyle(ShelfGiftButtonStyle(palette: palette))
                .accessibilityLabel("Send as a Gift")
                .accessibilityHint("Send this book with a personal note.")
                .accessibilityIdentifier("mac-shelf-send-gift")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { standardActions }
                VStack(alignment: .leading, spacing: 8) { standardActions }
            }
            .controlSize(.large)
        }
    }

    @ViewBuilder private var standardActions: some View {
        if !removed {
            if sendGift == nil {
                openButton.buttonStyle(.borderedProminent)
            } else {
                openButton.buttonStyle(.bordered)
            }
        }
        Menu {
            ShelfBookActions(entry: entry, library: library, pinned: pinned, removed: removed,
                             showOriginal: showOriginal, requestRemoval: requestRemoval)
        } label: { Text("More Actions") }
        .help("More Book Actions")
        .accessibilityIdentifier("mac-shelf-more-actions")
    }

    private var openButton: some View {
        Button(action: open) { Label("Open Book", systemImage: "book") }
    }
}

private struct ShelfGiftButtonStyle: ButtonStyle {
    let palette: ReadingPalette
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        configuration.label
            .background(palette.accent.opacity(configuration.isPressed ? 0.18 : hovered ? 0.12 : 0.06), in: shape)
            .overlay { shape.strokeBorder(palette.accent.opacity(0.28)).allowsHitTesting(false) }
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}

struct ShelfCover: View {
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
                    let display = entry.presentation
                    CoverPlaceholder(title: display.title, author: display.author, palette: palette)
                }
            }
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
        }
    }
}

@MainActor
final class ShelfThumbnails {
    private let images = NSCache<NSString, NSImage>()
    private var pending: [String: Task<NSImage?, Never>] = [:]
    private var generation = UUID()
    init() {
        images.countLimit = 96
        images.totalCostLimit = 48 * 1024 * 1024
    }

    func image(_ id: String) -> NSImage? { images.object(forKey: id as NSString) }

    func load(_ key: String, read: @escaping @MainActor () async -> NSImage?) async -> NSImage? {
        if let cached = image(key) { return cached }
        if let inFlight = pending[key] { return await inFlight.value }
        let marker = generation
        let work = Task {
            let image = await read()
            guard !Task.isCancelled, marker == generation else { return nil as NSImage? }
            if let image { insert(image, key: key) }
            pending[key] = nil
            return image
        }
        pending[key] = work
        return await work.value
    }

    private func insert(_ image: NSImage, key: String) {
        let size = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh * 4 } ?? 0
        images.setObject(image, forKey: key as NSString, cost: size)
    }

    func reset() {
        generation = UUID()
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        images.removeAllObjects()
    }
}

struct ShelfArtwork<Content: View>: View {
    let entry: ShelfEntry
    let library: DesktopLibrary
    @ViewBuilder var content: (NSImage?) -> Content
    @State private var loaded: (String, NSImage)?

    var body: some View {
        let classic = entry.bundledClassic
        let owner = library.account?.id
        let local = entry.local
        let path = entry.remote?.coverPath
        let key = [owner, classic?.id, path, local?.id, local?.sourceVersion, entry.remote?.contentVersion]
            .map { $0 ?? "" }.joined(separator: "\u{1f}")
        content(library.shelfThumbnails.image(key) ?? (loaded?.0 == key ? loaded?.1 : nil))
            .task(id: key) {
                if library.shelfThumbnails.image(key) != nil { return }
                let image = await library.shelfThumbnails.load(key) {
                    await readArtwork(classic: classic, owner: owner, path: path, local: local)
                }
                guard let image, !Task.isCancelled, owner == library.account?.id else { return }
                loaded = (key, image)
            }
    }

    private func readArtwork(classic: DesktopClassic?, owner: String?, path: String?, local: LocalBook?) async -> NSImage? {
        if let classic { return desktopImage(classic.id + "-320") }
        if let path, let owner, let bytes = try? await library.covers.data(path: path, ownerID: owner, client: library.cloud) {
            return await Task.detached(priority: .utility) { Self.thumbnail(data: bytes) }.value
        }
        guard let local, local.cloud == nil, local.kind == .epub || local.kind == .pdf else { return nil }
        let isPDF = local.kind == .pdf
        let url = await library.localBookFile(local, cover: !isPDF)
        return await Task.detached(priority: .utility) {
            guard let url else { return nil }
            if isPDF {
                return PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 320, height: 480), for: .mediaBox)
            }
            return (try? Data(contentsOf: url)).flatMap { Self.thumbnail(data: $0) }
        }.value
    }

    nonisolated private static func thumbnail(data: Data) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 640
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
    }
}

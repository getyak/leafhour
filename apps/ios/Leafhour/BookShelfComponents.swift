import SwiftUI
import LeafhourCore

struct LibrarySearchField: View {
    let prompt: String
    @Binding var query: String
    let focus: FocusState<Bool>.Binding
    let identifier: String
    let clearIdentifier: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $query).focused(focus)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .onSubmit { focus.wrappedValue = false }
                .accessibilityIdentifier(identifier)
            if !query.isEmpty {
                Button { query = ""; focus.wrappedValue = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L("清除搜索")).accessibilityIdentifier(clearIdentifier)
            }
        }
        .padding(.leading, 12).padding(.trailing, query.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ShelfBookCover: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.scenePhase) private var scenePhase
    let title: String
    let author: String
    var compact = false
    var resource: BookCoverResource? = nil
    var finished = false
    var pinned = false
    @State private var artwork: UIImage?
    @State private var loadedKey: String?
    @State private var retryRevision = 0
    @ScaledMetric(relativeTo: .caption) private var fallbackTitleSize = 14.0

    var body: some View {
        let _ = interfaceLocale
        let image = (loadedKey == resource?.key ? artwork : nil) ?? resource?.cachedThumbnail
        GeometryReader { geometry in
            let slot = geometry.size
            let ratio = image.map { $0.size.width / max(1, $0.size.height) } ?? 0.69
            let width = min(slot.width, slot.height * ratio)
            let height = min(slot.height, width / max(ratio, 0.01))
            let depth = min(width * 0.036, compact ? 2 : 5)
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    fallback
                }
            }
            .frame(width: width, height: height)
            .modifier(BookBinding(depth: depth, spineOnRight: false, hardback: resource?.book?.kind != .pdf))
            .overlay(alignment: .topLeading) {
                if finished {
                    Image(systemName: "bookmark.fill").font(.system(size: 14))
                        .foregroundStyle(Color(red: 0.71, green: 0.29, blue: 0.18))
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                        .padding(.leading, 9).offset(y: -3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if pinned {
                    Image(systemName: "star.fill").font(.caption2).padding(5)
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 2)
                }
            }
            .frame(width: slot.width, height: slot.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
        .task(id: (resource?.key ?? "") + ":" + String(retryRevision)) {
            let key = resource?.key
            if loadedKey == key && artwork != nil { return }
            let image = await resource?.load()
            guard !Task.isCancelled, key == resource?.key else { return }
            artwork = image; loadedKey = key
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && resource != nil && resource?.cachedThumbnail == nil
                && (loadedKey != resource?.key || artwork == nil) { retryRevision += 1 }
        }
    }
    private var fallback: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 9) {
            Rectangle().frame(height: compact ? 0.6 : 1)
            Text(title)
                .font(.system(size: compact ? 9 : fallbackTitleSize, weight: .medium, design: .serif))
                .lineLimit(4).minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            if !author.isEmpty {
                Text(author).font(.system(size: compact ? 6 : 10)).lineLimit(2)
            }
        }
        .foregroundStyle(Color.readingPaper)
        .padding(.leading, compact ? 3 : 6)
        .padding(compact ? 6 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(BookBinding.cloth(title))
    }
}

/// The gutter follows the spine. The fore edge and contact shadow share a
/// light direction even when the book is turned over.
struct BookBinding: ViewModifier {
    let depth: CGFloat
    let spineOnRight: Bool
    let hardback: Bool

    static func cloth(_ title: String) -> Color {
        let palette = [Color(red: 0.18, green: 0.29, blue: 0.24), Color(red: 0.23, green: 0.28, blue: 0.35),
                       Color(red: 0.48, green: 0.25, blue: 0.17), Color(red: 0.35, green: 0.30, blue: 0.23)]
        return palette[title.utf8.reduce(0) { ($0 + Int($1)) % palette.count }]
    }

    func body(content: Content) -> some View {
        let corner = hardback ? depth * 0.44 : 0.7
        let shape = RoundedRectangle(cornerRadius: corner)
        content
            .overlay(alignment: spineOnRight ? .trailing : .leading) {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.28), location: 0),
                    .init(color: .white.opacity(0.23), location: 0.16),
                    .init(color: .clear, location: 0.36),
                    .init(color: .black.opacity(hardback ? 0.2 : 0.07), location: 0.58),
                    .init(color: .white.opacity(0.12), location: 0.68),
                    .init(color: .clear, location: 1)
                ], startPoint: spineOnRight ? .trailing : .leading, endPoint: spineOnRight ? .leading : .trailing)
                .frame(width: depth * 2.2)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
            .background {
                shape.fill(Color(red: 0.87, green: 0.84, blue: 0.76))
                    .overlay { shape.strokeBorder(.black.opacity(0.2), lineWidth: 0.5) }
                    .padding(.horizontal, 0.6)
                    .offset(x: (spineOnRight ? -1 : 1) * depth * 0.46, y: depth * 0.55)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.16), radius: depth * 0.38, x: 0, y: depth * 0.7)
            .shadow(color: .black.opacity(0.11), radius: depth * 1.25, x: depth * 0.68, y: depth * 1.45)
    }
}

private struct ShelfBackCoverLink: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(JacketCopy(language: .current())("翻看封底", "Back cover", "裏表紙を見る"))
                .font(.system(.caption, design: .serif)).foregroundStyle(Color.leafInk)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("shelf-open-back-cover")
    }
}

struct ShelfBookActivity: View {
    @Environment(\.locale) private var interfaceLocale
    let progress: Double?
    let status: String
    var cancel: (() -> Void)? = nil
    var body: some View {
        let _ = interfaceLocale
        HStack(spacing: 10) {
            Group {
                if let progress { ProgressView(value: min(1, max(0, progress))) }
                else { ProgressView().controlSize(.mini) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(L("书籍处理进度")).accessibilityValue(status)
            .accessibilityIdentifier("library-book-progress")
            if let cancel {
                Button(action: cancel) { Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L("取消下载"))
                    .accessibilityIdentifier("library-activity-cancel")
            }
        }
    }
}

private extension LibraryShelfItem {
    var readingAccessibilityLabel: String {
        if isArchived { return L("恢复到书架") + " " + displayTitle }
        return L("阅读，") + displayTitle + (isAdditionalVersion ? (isDownloaded ? L("，其他离线版本，个人记录保留") : L("，其他本地版本")) : hasCloudUpdate ? L("，云端有更新") : isDownloaded ? L("，已下载可离线阅读") : "") + (readingStatus == .finished ? L("，已读完") : "")
    }
}

struct ShelfOfflineControl {
    let activity: OfflineBookSaves.Activity?
    let save: () -> Void
    let cancel: () -> Void
    let openCurrent: (() -> Void)?
}

private struct ShelfOfflineActivity: View {
    let control: ShelfOfflineControl
    var body: some View {
        switch control.activity {
        case .saving(let value):
            ShelfBookActivity(progress: value, status: L("正在保存离线副本…"), cancel: control.cancel)
        case .failed:
            Button(L("重试离线保存"), systemImage: "arrow.clockwise", action: control.save)
                .font(.caption).buttonStyle(.borderless).frame(minHeight: 44)
        case nil: EmptyView()
        }
    }
}

struct LibraryShelfRow: View {
    @Environment(\.locale) private var interfaceLocale
    let item: LibraryShelfItem
    let downloadUnavailable: Bool
    var opening = false
    var offline: ShelfOfflineControl? = nil
    var isActive = false
    var progress: Double? = nil
    var status = ""
    var resource: BookCoverResource? = nil
    var cancel: (() -> Void)? = nil
    var selecting = false
    var selected = false
    var pinned = false
    var select: (() -> Void)? = nil
    var togglePin: (() -> Void)? = nil
    var share: (() -> Void)? = nil
    var backCover: (() -> Void)? = nil
    var visibilityAction: (() -> Void)? = nil
    var accountAction: ((AccountShelfAction) -> Void)? = nil
    let open: () -> Void
    let details: () -> Void
    var ideas: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                HStack(spacing: 16) {
                    ShelfBookCover(title: item.displayTitle, author: item.displayAuthor, compact: true, resource: resource, finished: item.readingStatus == .finished)
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? 48 : 58, height: dynamicTypeSize.isAccessibilitySize ? 68 : 84)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(item.displayTitle).font(.system(.headline, design: .serif, weight: .medium)).foregroundStyle(.primary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !item.displayAuthor.isEmpty {
                            Text(item.displayAuthor).font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if selecting { ShelfSelectionMark(selected: selected) }
                    else if pinned { Image(systemName: "star.fill").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!selecting && (opening || (isActive && item.local?.cloud != nil) || (item.local == nil && downloadUnavailable)))
            .accessibilityLabel(selecting ? L("选择，") + item.displayTitle : item.readingAccessibilityLabel).accessibilityValue(item.displayAuthor)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu { ShelfBookActions(item: item, pinned: pinned, select: select, togglePin: togglePin, share: share, backCover: backCover, visibilityAction: visibilityAction, accountAction: accountAction, details: details, ideas: ideas, offline: offline) }
            .accessibilityAction(named: Text(L("选择多本"))) { select?() }
            .accessibilityAction(named: Text(pinned ? L("取消收藏") : L("收藏"))) { togglePin?() }
            .accessibilityAction(named: Text(L("分享本书"))) { share?() }
            .accessibilityAction(named: Text(JacketCopy(language: .current())("我的封底", "My back cover", "私の裏表紙"))) { backCover?() }
            .accessibilityAction(named: Text(L("书籍详情"))) { if item.local != nil { details() } }
            if !selecting, !item.isArchived, item.readingStatus == .finished, let backCover { ShelfBackCoverLink(action: backCover) }
            if opening { ProgressView(L("正在打开…")).font(.caption) }
            if !selecting, let offline { ShelfOfflineActivity(control: offline) }
            if isActive { ShelfBookActivity(progress: progress, status: status, cancel: cancel) }
        }
        .padding(.vertical, 8)
    }
}

struct LibraryShelfTile: View {
    @Environment(\.locale) private var interfaceLocale
    let item: LibraryShelfItem
    let downloadUnavailable: Bool
    var opening = false
    var offline: ShelfOfflineControl? = nil
    var isActive = false
    var progress: Double? = nil
    var status = ""
    var resource: BookCoverResource? = nil
    var cancel: (() -> Void)? = nil
    var selecting = false
    var selected = false
    var pinned = false
    var select: (() -> Void)? = nil
    var togglePin: (() -> Void)? = nil
    var share: (() -> Void)? = nil
    var backCover: (() -> Void)? = nil
    var visibilityAction: (() -> Void)? = nil
    var accountAction: ((AccountShelfAction) -> Void)? = nil
    let open: () -> Void
    let details: () -> Void
    var ideas: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let _ = interfaceLocale
        if dynamicTypeSize.isAccessibilitySize {
            LibraryShelfRow(item: item, downloadUnavailable: downloadUnavailable, opening: opening, offline: offline, isActive: isActive, progress: progress, status: status, resource: resource, cancel: cancel, selecting: selecting, selected: selected, pinned: pinned, select: select, togglePin: togglePin, share: share, backCover: backCover, visibilityAction: visibilityAction, accountAction: accountAction, open: open, details: details, ideas: ideas)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 9) {
                        ShelfBookCover(title: item.displayTitle, author: item.displayAuthor, resource: resource,
                                       finished: item.readingStatus == .finished, pinned: pinned && !selecting)
                            .aspectRatio(2.0 / 3, contentMode: .fit)
                            .padding(.bottom, 6)
                            .overlay {
                                if selecting && selected {
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(Color.leafInk, lineWidth: 3)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if selecting { ShelfSelectionMark(selected: selected).padding(7) }
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.displayTitle).font(.system(.footnote, design: .serif, weight: .medium)).foregroundStyle(.primary)
                                .lineLimit(2, reservesSpace: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(item.displayAuthor)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1, reservesSpace: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!selecting && (opening || (isActive && item.local?.cloud != nil) || (item.local == nil && downloadUnavailable)))
                .accessibilityLabel(selecting ? L("选择，") + item.displayTitle : item.readingAccessibilityLabel).accessibilityValue(item.displayAuthor)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .contextMenu { ShelfBookActions(item: item, pinned: pinned, select: select, togglePin: togglePin, share: share, backCover: backCover, visibilityAction: visibilityAction, accountAction: accountAction, details: details, ideas: ideas, offline: offline) }
                .accessibilityAction(named: Text(L("选择多本"))) { select?() }
                .accessibilityAction(named: Text(pinned ? L("取消收藏") : L("收藏"))) { togglePin?() }
                .accessibilityAction(named: Text(L("分享本书"))) { share?() }
                .accessibilityAction(named: Text(JacketCopy(language: .current())("我的封底", "My back cover", "私の裏表紙"))) { backCover?() }
                .accessibilityAction(named: Text(L("书籍详情"))) { if item.local != nil { details() } }
                if !selecting, !item.isArchived, item.readingStatus == .finished, let backCover { ShelfBackCoverLink(action: backCover) }
                if opening { ProgressView(L("正在打开…")).font(.caption) }
                if !selecting, let offline { ShelfOfflineActivity(control: offline) }
                if isActive { ShelfBookActivity(progress: progress, status: status, cancel: cancel) }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

private struct ShelfSelectionMark: View {
    @Environment(\.locale) private var interfaceLocale
    let selected: Bool
    var body: some View {
        let _ = interfaceLocale
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 24, weight: .medium)).foregroundStyle(selected ? Color.leafInk : Color.secondary)
            .background(Color(uiColor: .systemBackground), in: Circle()).accessibilityHidden(true)
    }
}

private struct ShelfBookActions: View {
    @Environment(\.locale) private var interfaceLocale
    let item: LibraryShelfItem
    let pinned: Bool
    let select: (() -> Void)?
    let togglePin: (() -> Void)?
    let share: (() -> Void)?
    let backCover: (() -> Void)?
    let visibilityAction: (() -> Void)?
    let accountAction: ((AccountShelfAction) -> Void)?
    let details: () -> Void
    var ideas: (() -> Void)? = nil
    var offline: ShelfOfflineControl? = nil
    var body: some View {
        let _ = interfaceLocale
        if let select { Button(L("选择多本"), systemImage: "checkmark.circle", action: select) }
        if let togglePin { Button(pinned ? L("取消收藏") : L("收藏"), systemImage: pinned ? "star.slash" : "star", action: togglePin) }
        if let backCover, !item.isArchived {
            Button(JacketCopy(language: .current())("我的封底", "My back cover", "私の裏表紙"), systemImage: "book.closed", action: backCover)
                .accessibilityIdentifier("shelf-back-cover")
        }
        if let share { Button(L("分享本书"), systemImage: "square.and.arrow.up", action: share) }
        if let visibilityAction {
            Button(item.isArchived ? L("恢复到书架") : L("从书架移除"), systemImage: item.isArchived ? "arrow.uturn.backward" : "archivebox", action: visibilityAction)
        }
        if let ideas {
            let language = interfaceLocale.language.languageCode?.identifier == "zh" ? InterfaceLanguage.chinese : .english
            Button(BookFeedText("书中思想", "Book Ideas")(language), systemImage: "text.book.closed", action: ideas)
                .accessibilityIdentifier("shelf-book-feed")
        }
        if let offline {
            if let openCurrent = offline.openCurrent { Button(L("打开当前版本"), systemImage: "book", action: openCurrent) }
            if case .saving = offline.activity { Button(L("取消离线保存"), systemImage: "xmark.circle", action: offline.cancel) }
            else { Button(L("保存供离线阅读"), systemImage: "arrow.down.circle", action: offline.save) }
        }
        if item.local != nil { Button(L("书籍详情"), systemImage: "info.circle", action: details) }
        if let accountAction, let book = item.cloud, !item.isAdditionalVersion {
            Divider()
            Button(item.readingStatus == .finished ? L("重新阅读") : L("标为已读完"), systemImage: item.readingStatus == .finished ? "book" : "checkmark.circle") { accountAction(.mark(bookID: book.id, contentVersion: book.contentVersion, finished: item.readingStatus != .finished)) }
        }
    }
}

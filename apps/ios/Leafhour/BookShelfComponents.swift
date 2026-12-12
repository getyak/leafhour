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
    @State private var artwork: UIImage?
    @State private var loadedKey: String?
    @State private var retryRevision = 0
    @ScaledMetric(relativeTo: .caption) private var fallbackTitleSize = 14.0

    var body: some View {
        let _ = interfaceLocale
        ZStack {
            if let image = (loadedKey == resource?.key ? artwork : nil) ?? resource?.cachedThumbnail {
                GeometryReader { geometry in
                    Image(uiImage: image).resizable().scaledToFit().frame(width: geometry.size.width, height: geometry.size.height)
                        .background(Color.shelfTile).clipped()
                }
            } else {
                fallback
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: compact ? 4 : 6))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 4 : 6)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                .allowsHitTesting(false)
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
        VStack(alignment: .leading, spacing: compact ? 5 : 12) {
            Capsule().fill(Color.leafInk.opacity(0.55)).frame(width: compact ? 15 : 28, height: 2)
            if compact {
                Image(systemName: "book.closed")
                    .font(.system(size: 22, weight: .light))
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Text(title)
                    .font(.system(size: fallbackTitleSize, weight: .semibold, design: .serif))
                    .lineLimit(5)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 2)
            if !compact && !author.isEmpty {
                Text(author).font(.caption).lineLimit(2)
            }
        }
        .foregroundStyle(Color.leafInk)
        .padding(compact ? 8 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.leafInk.opacity(0.10))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1).fill(Color.leafInk.opacity(0.12)).frame(width: 3).padding(.leading, compact ? 3 : 5)
        }
        .accessibilityHidden(true)
    }
}

private struct ShelfBookCompletion: View {
    @Environment(\.locale) private var interfaceLocale
    let item: LibraryShelfItem
    var body: some View {
        let _ = interfaceLocale
        if item.readingStatus == .finished {
            Image(systemName: "leaf.fill").font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.leafInk).padding(6)
                .background(.ultraThinMaterial, in: Circle()).padding(5)
                .accessibilityHidden(true)
        }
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
                    ShelfBookCover(title: item.displayTitle, author: item.displayAuthor, compact: true, resource: resource)
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? 48 : 58, height: dynamicTypeSize.isAccessibilitySize ? 68 : 84)
                        .overlay(alignment: .topLeading) { ShelfBookCompletion(item: item) }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(item.displayTitle).font(.headline).foregroundStyle(.primary)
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
            .contextMenu { ShelfBookActions(item: item, pinned: pinned, select: select, togglePin: togglePin, share: share, visibilityAction: visibilityAction, accountAction: accountAction, details: details, ideas: ideas, offline: offline) }
            .accessibilityAction(named: Text(L("选择多本"))) { select?() }
            .accessibilityAction(named: Text(pinned ? L("取消收藏") : L("收藏"))) { togglePin?() }
            .accessibilityAction(named: Text(L("分享本书"))) { share?() }
            .accessibilityAction(named: Text(L("书籍详情"))) { if item.local != nil { details() } }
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
    var visibilityAction: (() -> Void)? = nil
    var accountAction: ((AccountShelfAction) -> Void)? = nil
    let open: () -> Void
    let details: () -> Void
    var ideas: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let _ = interfaceLocale
        if dynamicTypeSize.isAccessibilitySize {
            LibraryShelfRow(item: item, downloadUnavailable: downloadUnavailable, opening: opening, offline: offline, isActive: isActive, progress: progress, status: status, resource: resource, cancel: cancel, selecting: selecting, selected: selected, pinned: pinned, select: select, togglePin: togglePin, share: share, visibilityAction: visibilityAction, accountAction: accountAction, open: open, details: details, ideas: ideas)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 9) {
                        ShelfBookCover(title: item.displayTitle, author: item.displayAuthor, resource: resource)
                            .aspectRatio(2.0 / 3, contentMode: .fit)
                            .shadow(color: .black.opacity(0.07), radius: 5, x: 0, y: 3)
                            .overlay {
                                if selecting && selected {
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(Color.leafInk, lineWidth: 3)
                                }
                            }
                            .overlay(alignment: .topLeading) { ShelfBookCompletion(item: item) }
                            .overlay(alignment: .topTrailing) {
                                if selecting { ShelfSelectionMark(selected: selected).padding(7) }
                                else if pinned {
                                    Image(systemName: "star.fill").font(.caption).padding(6).background(.regularMaterial, in: Circle()).padding(6).accessibilityHidden(true)
                                }
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.displayTitle).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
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
                .contextMenu { ShelfBookActions(item: item, pinned: pinned, select: select, togglePin: togglePin, share: share, visibilityAction: visibilityAction, accountAction: accountAction, details: details, ideas: ideas, offline: offline) }
                .accessibilityAction(named: Text(L("选择多本"))) { select?() }
                .accessibilityAction(named: Text(pinned ? L("取消收藏") : L("收藏"))) { togglePin?() }
                .accessibilityAction(named: Text(L("分享本书"))) { share?() }
                .accessibilityAction(named: Text(L("书籍详情"))) { if item.local != nil { details() } }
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
    let visibilityAction: (() -> Void)?
    let accountAction: ((AccountShelfAction) -> Void)?
    let details: () -> Void
    var ideas: (() -> Void)? = nil
    var offline: ShelfOfflineControl? = nil
    var body: some View {
        let _ = interfaceLocale
        if let select { Button(L("选择多本"), systemImage: "checkmark.circle", action: select) }
        if let togglePin { Button(pinned ? L("取消收藏") : L("收藏"), systemImage: pinned ? "star.slash" : "star", action: togglePin) }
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

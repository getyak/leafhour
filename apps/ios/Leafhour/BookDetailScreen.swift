import SwiftUI
import UniformTypeIdentifiers
import LeafhourCore

struct BookDetailScreen: View {
    @Environment(\.locale) private var interfaceLocale
    let book: LocalBook
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRemoval = false
    @State private var original: URL?
    @State private var integrity = L("等待校验")
    @State private var checking = false
    @State private var exporting = false
    @State private var replacingOriginal = false
    @State private var export: RecordsDocument?
    @State private var openingRecoveries: [ReaderOpeningRecovery] = []
    private var shelfItem: LibraryShelfItem {
        let active = LibraryPresentation.items(local: model.books, cloud: model.cloudBooks, snapshot: model.accountShelf, localArchivedIDs: model.localArchivedIDs, pendingActions: model.accountActions)
        let removed = LibraryPresentation.items(local: model.books, cloud: model.cloudBooks, filter: .archived, snapshot: model.accountShelf, localArchivedIDs: model.localArchivedIDs, pendingActions: model.accountActions)
        return (active + removed).first { $0.local?.id == book.id }
            ?? LibraryShelfItem(id: "local:" + book.id, local: book, cloud: nil)
    }
    var body: some View {
        let _ = interfaceLocale
        List {
            Section {
                HStack(spacing: 18) { ShelfBookCover(title: shelfItem.displayTitle, author: shelfItem.displayAuthor, compact: true, resource: model.coverResource(book)).frame(width: 58, height: 80); VStack(alignment: .leading, spacing: 8) { Text(shelfItem.displayTitle).font(.title3).bold(); Text(shelfItem.displayAuthor).foregroundStyle(.secondary); Text("\(book.chapters.count) \(book.kind == .pdf ? L("页") : L("章")) · \(book.kind.rawValue.uppercased())").font(.footnote).foregroundStyle(.secondary) } }.padding(.vertical, 12)
                Button {
                    Task { await model.open(book) }
                } label: {
                    Label(L("继续阅读"), systemImage: "book")
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("book-details-read")
                if BookFeedCatalog.entry(for: book) != nil {
                    Button {
                        model.presentShelfBookFeed(book)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "text.book.closed").foregroundStyle(Color.leafInk)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(BookFeedText("书中思想", "Book Ideas")(feedLanguage)).font(.headline)
                                Text(BookFeedText("第一章 · 六个思想", "Chapter 1 · Six ideas")(feedLanguage))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 5)
                    }.accessibilityIdentifier("book-details-feed")
                }
            }
            Section(L("离线文件")) {
                Label(book.cloud == nil ? L("原件已保存在此设备") : book.hasOnlySomeChapters ? L("已保存部分章节") : L("可离线阅读整本书"), systemImage: "iphone")
                Text(integrity).font(.footnote).foregroundStyle(.secondary)
                Button(book.hasOnlySomeChapters ? L("校验已保存章节") : L("校验整本书"), systemImage: "checkmark.shield") { check(repair: false) }.disabled(checking)
                if let identity = book.cloud {
                    let remote = CloudShelfBook(id: identity.bookID, title: book.title, author: book.author, contentVersion: identity.contentVersion)
                    if case .saving(let value) = model.offlineSaves.activity(for: identity.bookID) {
                        ShelfBookActivity(progress: value, status: L("正在保存离线副本…"), cancel: { model.offlineSaves.cancel(identity.bookID) })
                    } else {
                        Button(book.hasOnlySomeChapters ? L("保存供离线阅读") : L("重新下载正文与已有译文"), systemImage: "icloud.and.arrow.down") {
                            model.saveOffline(remote)
                        }
                        if case .failed(let message) = model.offlineSaves.activity(for: identity.bookID) {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Button(L("从本机原件修复"), systemImage: "arrow.clockwise") { check(repair: true) }.disabled(checking)
                    Button(L("重新选择原始文件修复"), systemImage: "doc.badge.arrow.up") { replacingOriginal = true }.disabled(checking)
                }
                if checking { ProgressView(L("正在检查全部章节和文件…")) }
                Text(book.cloud == nil ? L("校验包含原件、全部章节索引及资源。修复保留阅读位置、书签、笔记与草稿；若原件本身损坏，需要重新选择原始文件。") : book.hasOnlySomeChapters ? L("断网时可阅读已保存的章节。保存整本后可以离线翻阅全部正文。") : L("这是文字阅读副本，保留原段落与引用。上传的 EPUB、PDF 和图片原件保存在云端。")).font(.footnote).foregroundStyle(.secondary)
            }
            Section(L("带走自己的书与记录")) {
                if let original { ShareLink(item: original) { Label(book.cloud == nil ? L("导出原件") : book.hasOnlySomeChapters ? L("导出已保存的正文") : L("导出正文阅读副本"), systemImage: "square.and.arrow.up") } }
                Button(L("导出我的书签、笔记与草稿"), systemImage: "doc.text") {
                    Task {
                        guard let library = model.library else { return }
                        do {
                            let state = try await library.state(book.id)
                            let time = try await library.readingTimeLedger(bookID: book.id).snapshots
                            export = RecordsDocument(data: try JSONEncoder().encode(RecordsBackup(book: book, state: state, readingTime: time)))
                            exporting = true
                        } catch { model.message = error.localizedDescription }
                    }
                }
            }
            if !openingRecoveries.isEmpty {
                Section(L("修复前保留的记录")) {
                    Text(L("校验中断时单独保留的阅读位置、书签、笔记与草稿，可在修复后继续导出。它们与当前记录分开保存。"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(L("导出修复前的记录"), systemImage: "doc.badge.arrow.up") {
                        do { export = RecordsDocument(data: try JSONEncoder().encode(openingRecoveries)); exporting = true }
                        catch { model.message = error.localizedDescription }
                    }.accessibilityIdentifier("book-export-opening-recovery")
                }
            }
            if let identity = book.cloud {
                Section(L("云端同步")) {
                    Label(L("已连接自己的书房"), systemImage: "checkmark.icloud")
                    Text(L("笔记与阅读位置先保存在设备，联网后同步。草稿仍保留在此设备。")).font(.footnote).foregroundStyle(.secondary)
                    if let issue = model.syncIssues[book.id], let error = issue.lastError { Text(error).font(.footnote).foregroundStyle(.secondary) }
                    if model.syncIssues[book.id]?.positionConflict == true {
                        Button(L("从云端位置继续")) { Task { await model.resolvePosition(book, useDevice: false) } }
                        Button(L("使用此设备的位置")) { Task { await model.resolvePosition(book, useDevice: true) } }
                    }
                    Button(L("同步此账号"), systemImage: "arrow.triangle.2.circlepath") { Task { await model.synchronize(force: true) } }.disabled(model.syncing)
                    Link(L("在网页查看原件与完整书房"), destination: URL(string: "https://leafhour.com/library")!)
                    Text(L("原件格式 · ") + identity.sourceFormat.uppercased()).font(.footnote).foregroundStyle(.secondary)
                }
            } else if model.account != nil {
                Section(L("上传到自己的书房")) {
                    Text(L("这本书目前只保存在此设备。上传会把原件加入当前登录账号；本机记录仍保留在原书中。")).font(.footnote).foregroundStyle(.secondary)
                    Button(L("上传原件到我的书房"), systemImage: "icloud.and.arrow.up") { Task { await model.upload(book) } }.disabled(model.busy)
                }
            }
            Section(L("书架管理")) {
                if shelfItem.isArchived {
                    Button(L("恢复到书架"), systemImage: "arrow.uturn.backward") { Task { await model.changeShelfVisibility([shelfItem], archived: false); dismiss() } }.disabled(model.busy)
                } else {
                    Button(L("从书架移除"), systemImage: "archivebox") { confirmingRemoval = true }.disabled(model.busy)
                }
                Text(L("移入「已移除」后可恢复。原件、阅读位置、笔记、草稿与阅读时间保留。移除云端书籍会同步到当前账号。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section(L("来源与归属")) {
                Text(book.originalFilename)
                LabeledContent(L("原文版本"), value: String(book.sourceVersion.prefix(19))).font(.footnote)
                Text(book.cloud == nil ? L("此设备的原件、个人笔记与草稿分别保留。导入不会自动生成译文或 AI 回答。") : L("此账号的原文阅读副本、已有译文与个人笔记分别保留。只有主动选择翻译或对话才会生成新的内容。")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("book-details-list")
        .navigationTitle(L("书籍详情")).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(L("从书架移除这本书？"), isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button(L("移除，保留个人记录"), role: .destructive) {
                let item = shelfItem
                Task { await model.changeShelfVisibility([item], archived: true); if model.message == nil { dismiss() } }
            }
            Button(L("取消"), role: .cancel) {}
        }
        .task {
            guard let library = model.library else { return }
            do { openingRecoveries = try await library.readerOpeningRecoveries(book.id) }
            catch { model.message = error.localizedDescription }
            original = try? await library.originalURL(book.id)
        }
        .fileImporter(isPresented: $replacingOriginal, allowedContentTypes: [.epub, .pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
            switch result {
            case .failure(let error): integrity = error.localizedDescription
            case .success(let url):
                guard let library = model.library else { return }
                checking = true
                Task {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() }; checking = false }
                    do { _ = try await library.repair(book.id, usingOriginal: url); integrity = L("整本文件已修复，个人记录保留"); await model.reload() }
                    catch { integrity = error.localizedDescription }
                }
            }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "Leafhour-records") { result in
            if case .failure(let error) = result { model.message = error.localizedDescription }
        }
    }

    private var feedLanguage: InterfaceLanguage {
        interfaceLocale.language.languageCode?.identifier == "zh" ? .chinese : .english
    }
    private func check(repair: Bool) {
        guard let library = model.library else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                if repair { _ = try await library.repair(book.id) }
                _ = try await library.verify(book.id)
                integrity = L("整本文件校验通过，可离线阅读")
            } catch { integrity = L("尚不能确认完整离线：\(error.localizedDescription)") }
        }
    }
}
struct RecordsBackup: Encodable {
    let format = "leafhour-native-records-v1"
    let bookID: String
    let sourceVersion: String
    let title: String
    let state: ReaderState
    let readingTime: [ReadingTimeSnapshot]?
    init(book: LocalBook, state: ReaderState, readingTime: [ReadingTimeSnapshot]? = nil) { bookID = book.id; sourceVersion = book.sourceVersion; title = book.title; self.state = state; self.readingTime = readingTime }
}
struct RecordsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct ShelfShareSelection: Identifiable {
    let id = UUID()
    let items: [LibraryShelfItem]
    var backCover = false
}

struct ShelfSharePanel: View {
    @Environment(\.locale) private var interfaceLocale
    let selection: ShelfShareSelection
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var ordinaryShare = false
    @State private var preparation = ShelfShareFilePreparation()
    @State private var folder: URL?
    var body: some View {
        let _ = interfaceLocale
        if !ordinaryShare, selection.items.count == 1, let item = selection.items.first,
           selection.backCover || item.readingStatus == .finished {
            BookBackCoverPanel(item: item, model: model, otherSharing: { ordinaryShare = true })
        } else {
            shareOptions
        }
    }
    private var shareOptions: some View {
        let first = selection.items.first
        let single = selection.items.count == 1
        let content = NativeShareContent(title: single ? first?.title ?? L("书籍") : L("\(selection.items.count) 本书"), author: single ? first?.author ?? "" : "",
            text: single ? "" : selection.items.map(\.shareText).joined(separator: "\n\n"), attribution: L("书籍信息"), location: "", url: single ? first?.cloud?.publicReadingURL(origin: model.cloud.baseURL) : nil)
        return NativeBookSharePanel(initial: content, cloud: model.account == nil ? nil : model.cloud,
            cloudBookID: single ? first?.cloud?.id ?? first?.local?.cloud?.bookID : nil,
            contentVersion: single ? first?.cloud?.contentVersion ?? first?.local?.cloud?.contentVersion : nil,
            allowsGift: single, giftCover: single ? first.map { model.coverResource($0) } : nil, files: preparation.files,
            fileNotice: preparation.notice, retryFiles: preparation.error == nil ? nil : { Task { await prepareFiles() } })
            .task { await prepareFiles() }
            .onDisappear { if let folder { try? FileManager.default.removeItem(at: folder) } }
    }
    private func prepareFiles() async {
        guard let library = model.library, selection.items.allSatisfy(\.isDownloaded) else {
            preparation.fail(L("下载到此设备后，可以分享书籍文件。")); return
        }
        await preparation.prepare(ids: selection.items.map(\.id), scope: model.importAccountContext, currentScope: { model.importAccountContext }) { id, index in
            guard let item = selection.items.first(where: { $0.id == id }), let book = item.local else { throw LibraryError.invalid(L("此书尚未下载到设备。")) }
            if book.cloud == nil { return try await library.originalURL(book.id) }
            guard book.chapters.flatMap(\.passages).contains(where: { $0.resourcePath == nil && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw LibraryError.invalid(L("此副本没有可分享的原文，请从网页导出原件。"))
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Leafhour-share-" + selection.id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            folder = directory
            let file = directory.appendingPathComponent("Leafhour-book-\(index + 1).txt")
            try Data(item.sourceShareText.utf8).write(to: file, options: .atomic)
            return file
        }
    }
}

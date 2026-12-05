import SwiftUI
import LeafhourCore

final class IncomingBookFile: @unchecked Sendable {
    let url: URL
    private let scoped: Bool
    init(_ url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

struct IncomingBookRequest: Identifiable {
    let id = UUID()
    let link: NativeBookLink?
    let file: IncomingBookFile?
    var identity: String { link?.id ?? file?.url.absoluteString ?? id.uuidString }
    init(url: URL, origin: URL) throws {
        if url.isFileURL {
            guard ["epub", "pdf", "txt", "md", "markdown"].contains(url.pathExtension.lowercased()) else { throw LibraryError.invalid(L("请选择 EPUB、PDF、TXT 或 Markdown 文件。")) }
            link = nil; file = IncomingBookFile(url)
        } else { link = try NativeBookLink(url, origin: origin); file = nil }
    }
}

@MainActor extension LibraryModel {
    func receiveIncomingURL(_ url: URL) {
        if url.scheme == "leafhour", url.host == "listening" {
            if let token = UUID(uuidString: url.lastPathComponent),
               ReaderNowPlayingCenter.shared.matchesListeningSession(token) {
                showListening(preferListening: true)
            }
            return
        }
        #if DEBUG
        if Bundle.main.bundleIdentifier == "org.leafhour.selectedsource.testing", url.absoluteString == "leafhour://selected-source-acceptance",
           let input = try? SelectedSourceAcceptanceFixture.input() {
            receiveIncomingURL(input.source); return
        }
        #endif
        // ASWebAuthenticationSession owns this callback. It must not be consumed by the import router.
        if url.scheme == "com.cubxxw.reader", url.host == "auth" { return }
        do {
            let request = try IncomingBookRequest(url: url, origin: cloud.baseURL)
            guard incomingBookRequest?.identity != request.identity else { return }
            if incomingBookRequest == nil { incomingBookRequest = request }
            else if !queuedBookRequests.contains(where: { $0.identity == request.identity }) { queuedBookRequests.append(request) }
            Task {
                if let current = reader {
                    let marker = importAccountContext
                    current.finishReadingTime()
                    guard await current.flushReadingTime() else { return }
                    let receipt = await current.flush()
                    guard marker == importAccountContext, reader === current, current.isCurrent(receipt) else { return }
                    reader = nil
                }
            }
        } catch { message = error.localizedDescription }
    }
    func finishIncomingBook(_ request: IncomingBookRequest) {
        guard incomingBookRequest?.id == request.id else { return }
        incomingBookRequest = nil
    }
    func nextIncomingBook() {
        guard incomingBookRequest == nil, !queuedBookRequests.isEmpty else { return }
        incomingBookRequest = queuedBookRequests.removeFirst()
    }
    func dismissIncomingBookPresentation(presentationAvailable: Bool) {
        guard presentationAvailable, let request = incomingBookRequest else { return }
        finishIncomingBook(request)
    }
    func addIncomingGift(_ request: IncomingBookRequest) async throws -> AcceptedBookGift {
        guard !busy, incomingBookRequest?.id == request.id, let owner = account?.id,
              case .gift(let token) = request.link else { throw LibraryError.invalid(L("请先登录自己的书房，当前导入链接已保留。")) }
        let marker = importAccountContext
        let receipt = try await cloud.acceptBookGift(token: token, ownerID: owner)
        guard marker == importAccountContext, incomingBookRequest?.id == request.id else { throw CancellationError() }
        Task {
            guard marker == importAccountContext else { return }
            await synchronize(force: true)
        }
        return receipt
    }

    func openIncomingGift(_ request: IncomingBookRequest, receipt: AcceptedBookGift) async throws {
        guard case .gift = request.link else { throw LibraryError.invalid(L("此链接不是可导入的书籍。")) }
        try await openIncomingReadingCopy(request, bookID: receipt.bookID, passageID: nil, expectedVersion: nil)
    }

    func acceptIncomingBook(_ request: IncomingBookRequest) async throws {
        guard case .read(let bookID, let passageID, let expectedVersion) = request.link else {
            throw LibraryError.invalid(L("此链接不是可导入的书籍。"))
        }
        try await openIncomingReadingCopy(request, bookID: bookID, passageID: passageID, expectedVersion: expectedVersion)
    }

    private func openIncomingReadingCopy(_ request: IncomingBookRequest, bookID: String, passageID: String?, expectedVersion: String?) async throws {
        guard !busy, incomingBookRequest?.id == request.id, let owner = account?.id else {
            throw LibraryError.invalid(L("请先登录自己的书房，当前导入链接已保留。"))
        }
        let marker = importAccountContext
        let remote = try await cloud.readableBook(bookID: bookID, ownerID: owner)
        guard marker == importAccountContext, incomingBookRequest?.id == request.id else { return }
        guard expectedVersion == nil || expectedVersion == remote.contentVersion else { throw LibraryError.invalid(L("此分享段落的公版版本已变化，请在网页中重新核对。")) }
        await reload()
        guard marker == importAccountContext, incomingBookRequest?.id == request.id else { return }
        let local = books.first { $0.cloud?.ownerID == owner && $0.cloud?.bookID == bookID && $0.cloud?.contentVersion == remote.contentVersion }
        let saved = passageID.flatMap { id in local?.chapters.first { $0.passages.contains { $0.id == id } } }
        if let local, passageID == nil || saved != nil {
            await open(local)
            if let passageID, let saved, let session = reader, session.book.id == local.id,
               let index = session.book.chapters.firstIndex(where: { $0.id == saved.id }) {
                session.go(to: index, anchor: ReadingAnchor(chapterID: saved.id, passageID: passageID))
            }
        } else {
            await openCloudBook(remote, passageID: passageID, isCurrent: {
                self.incomingBookRequest?.id == request.id && self.importAccountContext == marker
            })
        }
        guard marker == importAccountContext, let current = reader, current.book.cloud?.bookID == bookID else {
            throw LibraryError.invalid(L("书籍已在云端书房，暂时无法打开正文。请联网后重试。"))
        }
        finishIncomingBook(request)
    }
}

@MainActor struct IncomingBookImportPanel: View {
    @Environment(\.locale) private var interfaceLocale
    let request: IncomingBookRequest
    @Bindable var model: LibraryModel
    @State private var remote: CloudShelfBook?
    @State private var loading = false
    @State private var working = false
    @State private var error: String?
    @State private var accountSheet = false
    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            Group {
                if case .gift(let token) = request.link {
                    IncomingGiftLetter(request: request, token: token, model: model)
                } else {
                    importForm
                }
            }
        }
    }

    private var importForm: some View {
        Form {
            if let file = request.file {
                Section(L("将导入的文件")) { Label(file.url.lastPathComponent, systemImage: "doc.text").textSelection(.enabled) }
                Section {
                    Text(model.account == nil ? L("文件与阅读记录保存在此设备的本机书房。") : L("文件保存在当前账号的设备书房，不会自动上传。"))
                    Button(L("导入到此设备")) { model.importFile(file.url); model.finishIncomingBook(request) }
                        .disabled(model.busy || model.library == nil)
                }
            } else {
                if loading { ProgressView(L("正在核对书籍…")) }
                if let remote {
                    Section(L("将打开的书籍")) {
                        Text(remote.title).font(.title3.weight(.medium))
                        if !remote.author.isEmpty { Text(remote.author) }
                    }
                    Section { Text(L("打开当前账号可访问的正文阅读副本。这不提供原始文件，也不会导入其他人的阅读记录。")) }
                }
                Section {
                    if model.account == nil {
                        Button(L("登录后加入我的书房")) { accountSheet = true }.disabled(loading)
                        Text(L("登录期间会保留这条链接，登录后由你继续导入。")).font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button { Task { await accept() } } label: {
                            HStack {
                                Text(working ? L("正在加入书房…") : L("打开并下载阅读副本"))
                                if working { ProgressView() }
                            }
                        }.disabled(loading || working || model.busy || remote == nil)
                         .accessibilityIdentifier("shared-book-import-confirm")
                    }
                    if let email = model.account?.email {
                        Text(L("加入 ") + email + L(" 的书房")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button(L("重试核对")) { Task { await load() } }.disabled(loading || working)
                }
            }
        }.duplicateImportPrompt(model)
            .navigationTitle(L("在 Leafhour 中打开")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("稍后")) { model.finishIncomingBook(request) }.disabled(working)
                }
            }
            .interactiveDismissDisabled(working)
            .task(id: model.account?.id) { await load() }
            .sheet(isPresented: $accountSheet, onDismiss: { Task { await model.cancelNativeAuthentication() } }) {
                AccountScreen(model: model)
            }
    }
    private func load() async {
        guard !loading, request.file == nil else { return }
        let owner = model.account?.id
        loading = true; error = nil
        defer { loading = false }
        do {
            switch request.link {
            case .read(let id, _, _):
                guard let owner else { return }
                let book = try await model.cloud.readableBook(bookID: id, ownerID: owner)
                guard owner == model.account?.id else { return }
                remote = book
            default: break
            }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
    private func accept() async {
        guard !working else { return }
        working = true; error = nil
        defer { working = false }
        do { try await model.acceptIncomingBook(request) }
        catch { self.error = error.localizedDescription }
    }
}

@MainActor private struct IncomingGiftLetter: View {
    @Environment(\.locale) private var locale
    let request: IncomingBookRequest
    let token: String
    let model: LibraryModel

    @State private var gift: BookGift?
    @State private var opened = false
    @State private var loading = true
    @State private var working = false
    @State private var unavailable = false
    @State private var accountSheet = false
    @State private var accepted: AcceptedBookGift?
    @State private var error: String?
    @State private var package: GiftReadingPackageFile?
    @State private var exporting = false
    @State private var downloadProgress: Double?
    @State private var downloaded = false
    @State private var downloadTask: Task<Void, Never>?

    var body: some View {
        let _ = locale
        ScrollView {
            VStack(spacing: 20) {
                if let gift {
                    GiftLetterView(opened: $opened, title: gift.title, author: gift.author, description: gift.description,
                                   recipient: gift.recipient, sender: gift.sender, message: gift.message, date: gift.createdAt,
                                   quote: gift.quote, openIdentifier: "shared-book-open-letter") {
                        actions(for: gift)
                    }
                } else if loading {
                    ProgressView(L("正在打开赠书信…")).padding(32)
                } else {
                    GiftLetterPaper {
                        Text(unavailable ? L("这封赠书信已无法打开") : L("暂时无法打开赠书信"))
                            .font(.system(.title2, design: .serif))
                        if let error { Text(error).font(.subheadline).foregroundStyle(Color.giftMuted) }
                        if !unavailable {
                            Button(L("重试")) { Task { await load() } }.buttonStyle(GiftPrimaryButtonStyle())
                        }
                    }
                }
            }.frame(maxWidth: 540).padding(.horizontal, 20).padding(.vertical, 24)
             .frame(maxWidth: .infinity)
        }
        .background {
            RadialGradient(colors: [Color.giftAccent.opacity(0.25), Color.giftBackdrop], center: .topTrailing,
                           startRadius: 10, endRadius: 480).ignoresSafeArea()
        }
        .defaultScrollAnchor(.top)
        .foregroundStyle(Color.giftInk)
        .tint(Color.giftAccent)
        .navigationTitle(L("一份赠书")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("稍后")) { model.finishIncomingBook(request) }.disabled(working)
            }
        }
        .interactiveDismissDisabled(working)
        .task { await load() }
        .onChange(of: model.importAccountContext) { _, _ in accepted = nil }
        .onDisappear { downloadTask?.cancel() }
        .sheet(isPresented: $accountSheet, onDismiss: { Task { await model.cancelNativeAuthentication() } }) {
            AccountScreen(model: model)
        }
        .fileExporter(isPresented: $exporting, document: package, contentType: .json, defaultFilename: "leafhour-reading-package") { result in
            package = nil
            switch result {
            case .success: downloaded = true
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    @ViewBuilder private func actions(for gift: BookGift) -> some View {
        if let accepted {
            Button { run { try await model.openIncomingGift(request, receipt: accepted) } } label: {
                Label(working ? L("正在打开书籍…") : L("打开这本书"), systemImage: "arrow.up.right")
            }.buttonStyle(GiftPrimaryButtonStyle())
                .disabled(working || model.busy).accessibilityIdentifier("shared-book-read")
            Text(accepted.alreadyOwned ? L("这本书已在你的书房，阅读记录仍保留。") : L("已加入你的书房。"))
                .font(.footnote).foregroundStyle(Color.giftMuted).accessibilityIdentifier("shared-book-added")
        } else {
            Button {
                if model.account == nil { accountSheet = true }
                else { run { accepted = try await model.addIncomingGift(request) } }
            } label: {
                Label(working ? L("正在加入书房…") : L("加入我的书房"), systemImage: "arrow.up.right")
            }.buttonStyle(GiftPrimaryButtonStyle())
                .disabled(working || model.busy).accessibilityIdentifier("shared-book-import-confirm")
        }
        if let downloadProgress {
            ProgressView(value: downloadProgress) { Text(L("正在准备阅读包…")).font(.footnote) }
        } else {
            Button { download() } label: {
                Label(L("下载阅读包"), systemImage: "arrow.down")
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("shared-book-download")
                .disabled(exporting)
        }
        if gift.publicRead {
            Link(destination: model.cloud.baseURL.appendingPathComponent("read").appending(queryItems: [
                URLQueryItem(name: "book", value: gift.bookID)
            ])) {
                Text(L("先试读几页") + " ↗").font(.subheadline).frame(minHeight: 44)
            }.accessibilityIdentifier("shared-book-sample")
        }
        if downloaded { Text(L("阅读包已保存。")).font(.footnote).foregroundStyle(Color.giftMuted) }
        if let error { Text(error).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("shared-book-action-error") }
        Text(gift.includeTranslations
             ? L("整本书已提取的原文、已有的编辑注解与术语，以及分享时已有的译文；不包含原始文件、对方的私人笔记、草稿或阅读记录。")
             : L("整本书已提取的原文与已有的编辑注解、术语；不包含译文、原始文件、对方的私人笔记、草稿或阅读记录。"))
            .font(.footnote).foregroundStyle(Color.giftMuted).fixedSize(horizontal: false, vertical: true)
    }

    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        do { gift = try await model.cloud.bookGift(token: token) }
        catch is CancellationError {}
        catch { show(error) }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !working else { return }
        working = true; error = nil
        let context = model.importAccountContext
        Task {
            defer { working = false }
            do { try await action() }
            catch is CancellationError {}
            catch let failure as CloudRequestError where failure.status == 401 && context == model.importAccountContext {
                await model.signOut()
                if model.account == nil { accountSheet = true } else { show(failure) }
            }
            catch { show(error) }
        }
    }

    private func download() {
        guard downloadTask == nil else { return }
        error = nil; downloaded = false; downloadProgress = 0
        downloadTask = Task {
            defer { downloadProgress = nil; downloadTask = nil }
            do {
                let bytes = try await model.cloud.downloadGiftPackage(token: token) { fraction in
                    await MainActor.run { downloadProgress = fraction }
                }
                try Task.checkCancellation()
                package = GiftReadingPackageFile(data: bytes)
                exporting = true
            } catch is CancellationError {}
            catch { show(error) }
        }
    }

    private func show(_ failure: Error) {
        if (failure as? CloudRequestError)?.status == 404, accepted == nil {
            unavailable = true
            gift = nil
            error = L("链接可能已被收回。你已经收到的书仍在书房。")
        } else {
            error = failure.localizedDescription
        }
    }
}

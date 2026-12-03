import LeafhourCore
import SwiftUI
import UIKit

struct BookGiftDraft {
    var recipient = ""
    var message = ""
    var translations = true
    var quote: BookGiftQuote?
    var uncertain = false
}

@MainActor struct BookGiftComposer: View {
    let title: String
    let author: String
    let bookID: String
    let contentVersion: String?
    let ownerID: String
    let session: UUID
    let cloud: CloudLibraryClient
    @Binding var draft: BookGiftDraft
    var cover: BookCoverResource? = nil
    @State private var senderName: String?

    private enum Page { case writing, preview, sealed(BookGift), history }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    private enum Field { case recipient, message }
    @FocusState private var focus: Field?
    @State private var page = Page.writing
    @State private var rights = false
    @State private var previewOpened = false
    @State private var removedQuote: BookGiftQuote?
    @State private var preparingQuote = false
    @State private var sealing = false
    @State private var checkedHistory = false
    @State private var loadingHistory = false
    @State private var history: [BookGift] = []
    @State private var revoking: BookGift?
    @State private var revokeTarget: BookGift?
    @State private var notice: String?
    @State private var copied = false
    @State private var qr: UIImage?
    @State private var activity: NativeActivityItems?

    private var validDraft: Bool { BookGift.validDraft(recipient: draft.recipient, message: draft.message) }
    private var busy: Bool { sealing || revoking != nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        Color.clear.frame(height: 0).id("top").accessibilityHidden(true)
                        switch page {
                        case .writing: progressSteps(active: 0); writingPage
                        case .preview: progressSteps(active: 1); previewPage
                        case .sealed(let gift): progressSteps(active: 2); sealedPage(gift)
                        case .history:
                            Button(L("写信")) { move(to: .writing) }
                                .buttonStyle(.plain).frame(minHeight: 44).disabled(busy)
                            historyPage
                        }
                        if let notice {
                            Text(notice).font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("gift-composer-status")
                        }
                    }.frame(maxWidth: 520).padding(.horizontal, 22).padding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: pageName) { _, _ in proxy.scrollTo("top", anchor: .top) }
            }
            .background(Color.giftBackdrop)
            .foregroundStyle(Color.giftInk)
            .tint(Color.giftAccent)
            .navigationTitle(pageName).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("完成")) { dismiss() }.disabled(busy)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("完成")) { focus = nil }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if focus == nil { footer }
            }
            .interactiveDismissDisabled(busy)
            .task {
                guard let account = await cloud.activeAccount(), account.id == ownerID else { return }
                senderName = account.displayName
            }
            .sheet(item: $activity) { selection in
                NativeActivitySheet(selection: selection) { _, _ in }
            }
            .confirmationDialog(L("收回这封赠书信？"), isPresented: Binding(
                get: { revokeTarget != nil }, set: { if !$0 { revokeTarget = nil } }
            ), titleVisibility: .visible, presenting: revokeTarget) { gift in
                Button(L("收回赠书链接"), role: .destructive) { Task { await revoke(gift) } }
            } message: { _ in
                Text(L("链接会失效。对方已经收进书房的副本会保留。"))
            }
        }
    }

    private var pageName: String {
        switch page {
        case .writing: L("送出这本书")
        case .preview: L("预览赠书信")
        case .sealed: L("赠书信已封好")
        case .history: L("已送记录")
        }
    }

    private func progressSteps(active: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                stepLabels(active: active)
                Spacer(minLength: 0)
                historyButton
            }
            VStack(alignment: .leading, spacing: 3) {
                stepLabels(active: active)
                historyButton
            }
        }
    }

    private func stepLabels(active: Int) -> some View {
        HStack(spacing: 9) {
            step(L("写信"), current: active == 0)
            line
            step(L("收信预览"), current: active == 1)
            line
            step(L("封好寄出"), current: active == 2)
        }
    }

    private var historyButton: some View {
        Button { openHistory() } label: {
            Text(L("已送记录")).font(.footnote)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.giftAccent)
            .disabled(busy).accessibilityIdentifier("gift-history")
    }

    private func step(_ title: String, current: Bool) -> some View {
        Text(title).font(.caption.weight(current ? .semibold : .regular))
            .foregroundStyle(current ? Color.giftInk : Color.giftMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) {
                if current { Capsule().fill(Color.giftAccent).frame(height: 2) }
            }.accessibilityAddTraits(current ? .isSelected : [])
    }

    private var line: some View {
        Rectangle().fill(Color.giftMuted.opacity(0.4)).frame(maxWidth: 22).frame(height: 1)
            .accessibilityHidden(true)
    }

    private var writingPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            GiftLetterPaper(color: .giftWritingPaper) {
                bookHeading
                Divider()
                HStack(spacing: 12) {
                    Text(L("致")).font(handwriting).foregroundStyle(Color.giftMuted)
                    TextField(L("收信人（选填）"), text: $draft.recipient)
                        .font(handwriting).textContentType(.name).focused($focus, equals: .recipient)
                        .submitLabel(.done).onSubmit { focus = nil }
                        .frame(minHeight: 44).accessibilityIdentifier("gift-recipient")
                }
                Divider()
                TextField(L("这本书让我想起你。"), text: $draft.message, axis: .vertical)
                    .font(handwriting).lineSpacing(8).lineLimit(5...11).focused($focus, equals: .message)
                    .accessibilityLabel(L("赠言")).accessibilityIdentifier("gift-message")
                if !validDraft {
                    Text(L("收信人最多 80 字，赠言最多 500 字。")).font(.footnote).foregroundStyle(.red)
                }
                if let quote = draft.quote {
                    GiftQuoteBlock(quote: quote)
                    Button(L("移除摘录")) {
                        removedQuote = quote; draft.quote = nil; notice = nil
                    }.font(.footnote).frame(minHeight: 44)
                } else if let removedQuote {
                    Button(L("恢复摘录")) { draft.quote = removedQuote; notice = nil }
                        .font(.footnote).frame(minHeight: 44)
                } else {
                    Button { Task { await prepareQuote() } } label: {
                        Label(L("AI 帮我选一段原文"), systemImage: "quote.opening")
                            .font(.footnote).frame(minHeight: 44)
                        if preparingQuote { ProgressView().padding(.leading, 8) }
                    }.disabled(preparingQuote).accessibilityIdentifier("gift-prepare-quote")
                }
                Text(sender).font(handwriting).foregroundStyle(Color.giftMuted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Toggle(L("随书附上已有译文"), isOn: $draft.translations)
                .accessibilityIdentifier("gift-include-translations")
            scope
        }
    }

    private var previewPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            GiftLetterView(opened: $previewOpened, title: title, author: author, description: "",
                recipient: draft.recipient.trimmingCharacters(in: .whitespacesAndNewlines), sender: sender,
                message: draft.message.trimmingCharacters(in: .whitespacesAndNewlines), date: nil, quote: draft.quote,
                cover: cover, openIdentifier: "gift-preview-open") {
                    scope
                }
            Text(L("原始文件和私人阅读记录留在你的书房。任何拿到链接的人都可以收下这本书。"))
                .font(.footnote).foregroundStyle(Color.giftMuted)
            Toggle(L("我可以分享这份书籍内容"), isOn: $rights)
                .disabled(sealing).accessibilityIdentifier("gift-rights")
            if !sealing {
                Button(L("返回修改")) { move(to: .writing) }.frame(minHeight: 44)
            }
        }
    }

    private var sender: String {
        guard let senderName, senderName.utf16.count <= 80,
              !senderName.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 64 }) else { return L("一位读者") }
        let name = senderName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? L("一位读者") : name
    }

    private var handwriting: Font {
        locale.language.languageCode?.identifier == "zh"
            ? .custom("LXGWWenKaiLite-Regular", size: 21, relativeTo: .title3)
            : .system(.title3, design: .serif)
    }

    private var scope: some View {
        Text(draft.translations
             ? L("整本书的已提取原文、可分享的编辑注解与术语，以及已有译文。")
             : L("整本书的已提取原文，以及可分享的编辑注解与术语。"))
            .font(.footnote).foregroundStyle(Color.giftMuted)
    }

    private func sealedPage(_ gift: BookGift) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            envelope(gift)
            let url = gift.url(origin: cloud.baseURL)
            Button {
                Task {
                    guard await validateSession() else { return }
                    UIPasteboard.general.url = url
                    copied = true
                }
            } label: {
                Label(copied ? L("已复制链接") : L("复制赠书链接"), systemImage: copied ? "checkmark" : "link")
                    .frame(minHeight: 44)
            }.accessibilityIdentifier("gift-copy-link")
            Button {
                Task { if await validateSession() { openURL(url) } }
            } label: {
                Label(L("打开收件页"), systemImage: "arrow.up.right").frame(minHeight: 44)
            }
            Button {
                Task {
                    guard await validateSession() else { return }
                    if qr != nil { qr = nil; return }
                    do {
                        qr = try NativeShareCardRenderer.shareQRCode(url, excerpt: false, origin: cloud.baseURL)
                        if qr == nil { notice = L("二维码暂时无法生成，请使用完整文字或链接分享。") }
                    } catch { notice = error.localizedDescription }
                }
            } label: {
                Label(L("赠书二维码"), systemImage: "qrcode").frame(minHeight: 44)
            }
            if let qr {
                qrView(qr)
                Button {
                    Task { await shareEnvelope(gift, qr: qr) }
                } label: {
                    Label(L("分享带二维码的信封"), systemImage: "photo").frame(minHeight: 44)
                }
            }
            Button(L("再写一封")) {
                draft = BookGiftDraft(); removedQuote = nil; rights = false
                move(to: .writing)
            }.frame(minHeight: 44)
        }
    }

    private var historyPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if loadingHistory { ProgressView(L("正在读取已送记录…")) }
            else if history.isEmpty, notice == nil {
                Text(L("这本书还没有送出的赠书信。")).foregroundStyle(.secondary)
            }
            ForEach(history) { gift in
                GiftLetterPaper {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(gift.recipient.isEmpty ? L("赠书信") : gift.recipient).font(.headline)
                            if let date = gift.createdAt {
                                Text(date, format: .dateTime.year().month().day().locale(locale))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if gift.revoked {
                            Text(L("已收回")).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Menu {
                                Button(L("查看链接")) { move(to: .sealed(gift)) }
                                Button(L("收回赠书链接"), role: .destructive) { revokeTarget = gift }
                            } label: {
                                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
                            }.disabled(busy || loadingHistory).accessibilityLabel(L("赠书信操作"))
                        }
                    }
                }
            }
            if draft.uncertain, checkedHistory {
                Button(L("核对后返回修改")) {
                    draft.uncertain = false
                    move(to: .preview)
                }.frame(minHeight: 44)
            } else if !loadingHistory, notice != nil {
                Button(L("重新读取记录")) { Task { await loadHistory() } }.frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var footer: some View {
        switch page {
        case .writing:
            action(L("预览赠书信"), symbol: "envelope.open") {
                move(to: .preview)
            }.disabled(!validDraft || preparingQuote)
        case .preview:
            if draft.uncertain {
                action(L("核对已送记录"), symbol: "clock") { openHistory() }
            } else {
                action(sealing ? L("正在封信…") : L("封信并生成链接"), symbol: "seal") {
                    Task { await seal() }
                }.disabled(!rights || !validDraft || sealing)
            }
        case .sealed(let gift):
            action(L("分享赠书信"), symbol: "square.and.arrow.up") {
                Task {
                    guard await validateSession() else { return }
                    activity = NativeActivityItems(values: [gift.url(origin: cloud.baseURL)])
                }
            }
        case .history:
            EmptyView()
        }
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(GiftPrimaryButtonStyle()).padding(.horizontal, 22).padding(.vertical, 8)
            .frame(maxWidth: 564).frame(maxWidth: .infinity).background(Color.giftBackdrop)
            .accessibilityIdentifier("gift-primary-action")
    }

    private var bookHeading: some View {
        HStack(alignment: .center, spacing: 16) {
            ShelfBookCover(title: title, author: author, compact: true, resource: cover)
                .frame(width: 52, height: 70)
                .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(.title2, design: .serif).weight(.semibold))
                if !author.isEmpty { Text(author).font(.subheadline).foregroundStyle(.secondary) }
            }
        }.accessibilityElement(children: .combine)
    }

    private func move(to next: Page) {
        focus = nil; notice = nil; copied = false; qr = nil
        if case .preview = next { previewOpened = false }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { page = next }
    }

    private func validateSession() async -> Bool {
        do {
            try await cloud.validateBookGiftSession(ownerID: ownerID, session: session)
            return true
        } catch {
            dismiss()
            return false
        }
    }

    private func prepareQuote() async {
        guard !preparingQuote else { return }
        preparingQuote = true; notice = nil
        defer { preparingQuote = false }
        guard await validateSession() else { return }
        do {
            let prepared = try await cloud.prepareBookGiftQuote(bookID: bookID, ownerID: ownerID, contentVersion: contentVersion, session: session)
            guard case .writing = page else { return }
            draft.quote = prepared
            if prepared == nil { notice = L("这本书暂时没有适合附在信里的摘录。") }
        } catch { notice = error.localizedDescription }
    }

    private func seal() async {
        guard !busy, !draft.uncertain, rights, validDraft, case .preview = page else { return }
        sealing = true; notice = nil
        defer { sealing = false }
        guard await validateSession() else { return }
        do {
            let gift = try await cloud.createBookGift(bookID: bookID, ownerID: ownerID,
                includeTranslations: draft.translations, message: draft.message, recipient: draft.recipient, quote: draft.quote, session: session)
            draft = BookGiftDraft()
            rights = false
            removedQuote = nil
            move(to: .sealed(gift))
        } catch let error as CloudRequestError where [400, 401, 403, 404, 409, 413, 429].contains(error.status) {
            notice = error.localizedDescription
        } catch {
            draft.uncertain = true; checkedHistory = false
            notice = L("还没确认封信结果。先查看已送记录，再决定是否重试。")
        }
    }

    private func openHistory() {
        move(to: .history)
        Task { await loadHistory() }
    }

    private func loadHistory() async {
        guard !loadingHistory else { return }
        loadingHistory = true; notice = nil
        defer { loadingHistory = false }
        guard await validateSession() else { return }
        do {
            history = try await cloud.sentBookGifts(bookID: bookID, ownerID: ownerID, session: session)
            guard case .history = page else { return }
            if draft.uncertain {
                checkedHistory = true
                notice = L("请先核对是否已有刚才的赠书信，以免重复生成链接。")
            }
        } catch { notice = error.localizedDescription }
    }

    private func revoke(_ gift: BookGift) async {
        guard !busy, !loadingHistory else { return }
        revoking = gift
        defer { revoking = nil }
        guard await validateSession() else { return }
        do {
            try await cloud.revokeBookGift(token: gift.token, ownerID: ownerID, session: session)
            history.removeAll { $0.id == gift.id }
            await loadHistory()
        } catch { notice = error.localizedDescription }
    }

    private func shareEnvelope(_ gift: BookGift, qr: UIImage) async {
        guard await validateSession() else { return }
        let postcard = VStack(spacing: 18) {
            envelope(gift)
            qrView(qr)
        }.padding(20).frame(width: 360).background(Color.shelfPaper)
        let renderer = ImageRenderer(content: postcard.environment(\.locale, locale))
        renderer.scale = 3
        guard let image = renderer.uiImage else { return }
        activity = NativeActivityItems(values: [image, gift.url(origin: cloud.baseURL)])
    }

    private func qrView(_ image: UIImage) -> some View {
        Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
            .frame(width: 180, height: 180).padding(12).background(.white)
            .accessibilityLabel(L("赠书二维码"))
    }

    private func envelope(_ gift: BookGift) -> some View {
        GiftEnvelope(recipient: gift.recipient, sender: gift.sender, date: gift.createdAt) {
            GiftWaxSeal()
        }
    }
}

struct GiftLetterPaper<Content: View>: View {
    var color: Color = .giftPaper
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
            .foregroundStyle(Color.giftInk)
            .background { GiftPaperSurface(color: color).clipShape(RoundedRectangle(cornerRadius: 4)) }
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.giftMuted.opacity(0.17)) }
            .shadow(color: Color.giftInk.opacity(0.10), radius: 9, y: 4)
    }
}

struct GiftQuoteBlock: View {
    let quote: BookGiftQuote

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: quote.text).font(.system(.body, design: .serif)).lineSpacing(4)
            Text(quote.isAISelected ? L("AI 从原文中选出") : L("原文摘录"))
                .font(.caption).foregroundStyle(.secondary)
            if !quote.chapterTitle.isEmpty {
                Text(verbatim: quote.chapterTitle).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.leading, 12)
            .overlay(alignment: .leading) { Rectangle().fill(Color.giftAccent.opacity(0.55)).frame(width: 2) }
    }
}

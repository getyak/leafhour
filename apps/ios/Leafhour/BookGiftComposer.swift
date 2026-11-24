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

    private enum Page { case writing, preview, sealed(BookGift), history }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    private enum Field { case recipient, message }
    @FocusState private var focus: Field?
    @State private var page = Page.writing
    @State private var rights = false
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
                        case .writing: writingPage
                        case .preview: previewPage
                        case .sealed(let gift): sealedPage(gift)
                        case .history: historyPage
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
            .background(Color.shelfPaper)
            .navigationTitle(pageName).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("完成")) { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .primaryAction) {
                    switch page {
                    case .history:
                        Button(L("写信")) { move(to: .writing) }.disabled(busy)
                    default:
                        Button(L("已送记录")) { openHistory() }.disabled(busy)
                            .accessibilityIdentifier("gift-history")
                    }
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

    private var writingPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            GiftLetterPaper {
                bookHeading
                Divider()
                TextField(L("收信人（选填）"), text: $draft.recipient)
                    .textContentType(.name).focused($focus, equals: .recipient)
                    .submitLabel(.done).onSubmit { focus = nil }
                    .accessibilityIdentifier("gift-recipient")
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("写几句话给对方")).font(.subheadline).foregroundStyle(.secondary)
                    TextField(L("这本书让我想起你。"), text: $draft.message, axis: .vertical)
                        .font(.body).lineSpacing(4).lineLimit(4...10).focused($focus, equals: .message)
                        .accessibilityLabel(L("赠言")).accessibilityIdentifier("gift-message")
                    Text("\(draft.message.utf16.count) / 500").font(.caption.monospacedDigit())
                        .foregroundStyle(validDraft ? .secondary : Color.red)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if !validDraft {
                    Text(L("收信人最多 80 字，赠言最多 500 字。")).font(.footnote).foregroundStyle(.red)
                }
            }
            if let quote = draft.quote {
                GiftLetterPaper {
                    GiftQuoteBlock(quote: quote)
                    Button(L("移除摘录")) { draft.quote = nil; notice = nil }
                        .font(.subheadline).frame(minHeight: 44)
                }
            } else {
                Button { Task { await prepareQuote() } } label: {
                    Label(L("AI 帮我选一段原文"), systemImage: "quote.opening")
                        .frame(minHeight: 44)
                    if preparingQuote { ProgressView().padding(.leading, 8) }
                }.disabled(preparingQuote).accessibilityIdentifier("gift-prepare-quote")
            }
            Toggle(L("随书附上已有译文"), isOn: $draft.translations)
                .accessibilityIdentifier("gift-include-translations")
        }
    }

    private var previewPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            GiftLetterPaper {
                bookHeading
                Divider()
                let name = draft.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { Text(L("致 \(name)")).font(.headline) }
                let words = draft.message.trimmingCharacters(in: .whitespacesAndNewlines)
                if !words.isEmpty { Text(words).font(.body).lineSpacing(5).textSelection(.enabled) }
                if let quote = draft.quote { GiftQuoteBlock(quote: quote) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("随信附上的内容")).font(.headline)
                Text(draft.translations ? L("整本书的已提取原文、可分享的编辑注解与术语，以及已有译文。") : L("整本书的已提取原文，以及可分享的编辑注解与术语。"))
                    .font(.subheadline)
                Text(L("原始文件和私人阅读记录留在你的书房。任何拿到链接的人都可以收下这本书。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(L("我可以分享这份书籍内容"), isOn: $rights)
                .disabled(sealing).accessibilityIdentifier("gift-rights")
            if !sealing {
                Button(L("返回修改")) { move(to: .writing) }.frame(minHeight: 44)
            }
        }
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
                draft = BookGiftDraft(); rights = false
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
        }.buttonStyle(.borderedProminent).padding(.horizontal, 22).padding(.vertical, 8)
            .frame(maxWidth: 564).frame(maxWidth: .infinity).background(.bar)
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
        VStack(spacing: 12) {
            GiftEnvelope()
                .frame(width: 176, height: 104)
                .padding(.vertical, 14)
                .accessibilityHidden(true)
            Text(gift.title).font(.system(.title2, design: .serif).weight(.semibold))
            if !gift.recipient.isEmpty {
                Text(L("致 \(gift.recipient)")).foregroundStyle(.secondary)
            }
            Text(L("来自 ") + gift.sender).font(.footnote).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(22)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.12)) }
    }


}

struct GiftEnvelope: View {
    private let fold = Color(red: 0.60, green: 0.47, blue: 0.27)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(Color(red: 0.94, green: 0.87, blue: 0.73))
                .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height * 0.65)
                var lower = Path()
                lower.move(to: CGPoint(x: 0, y: size.height))
                lower.addLine(to: center)
                lower.addLine(to: CGPoint(x: size.width, y: size.height))
                context.stroke(lower, with: .color(fold.opacity(0.42)), lineWidth: 1)
                var flap = Path()
                flap.move(to: .zero)
                flap.addLine(to: CGPoint(x: size.width, y: 0))
                flap.addQuadCurve(to: center, control: CGPoint(x: size.width * 0.58, y: size.height * 0.65))
                flap.addQuadCurve(to: .zero, control: CGPoint(x: size.width * 0.42, y: size.height * 0.65))
                flap.closeSubpath()
                context.fill(flap, with: .color(Color(red: 0.98, green: 0.92, blue: 0.80)))
                context.stroke(flap, with: .color(fold.opacity(0.38)), lineWidth: 1)
            }.clipShape(RoundedRectangle(cornerRadius: 7))
            Image(systemName: "leaf.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(red: 0.96, green: 0.89, blue: 0.72))
                .frame(width: 36, height: 36)
                .background(Color(red: 0.24, green: 0.39, blue: 0.29), in: Circle())
                .shadow(color: .black.opacity(0.20), radius: 3, y: 2)
                .offset(y: 13)
        }
    }
}

struct GiftLetterPaper<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(scheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : Color(red: 1, green: 0.985, blue: 0.949),
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12)) }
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
            .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor.opacity(0.6)).frame(width: 2) }
    }
}

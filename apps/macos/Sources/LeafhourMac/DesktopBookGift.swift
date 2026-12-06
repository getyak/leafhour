import AppKit
import LeafhourCore
import SwiftUI

struct DesktopGiftSelection: Identifiable {
    let entry: ShelfEntry
    let bookID: String
    let ownerID: String
    var id: String { bookID }
}

@MainActor
struct DesktopBookGift: View {
    let selection: DesktopGiftSelection
    let library: DesktopLibrary
    let palette: ReadingPalette

    private enum Page { case writing, preview, sealed, history }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.writing
    @State private var historyReturn = Page.writing
    @State private var session: UUID?
    @State private var recipient = ""
    @State private var message = ""
    @State private var includeTranslations = true
    @State private var rights = false
    @State private var openedPreview = false
    @State private var sealedGift: BookGift?
    @State private var history: [BookGift] = []
    @State private var historyLoaded = false
    @State private var revokeTarget: BookGift?
    @State private var busy = false
    @State private var uncertain = false
    @State private var notice: String?
    @State private var copied = false

    private var book: PublicBookPresentation.Value { selection.entry.presentation }
    private var cloud: CloudLibraryClient { library.cloud }
    private var validDraft: Bool { BookGift.validDraft(recipient: recipient, message: message) }
    private var sheetColor: Color { palette.panel }
    private var envelopeColor: Color { palette.accent.opacity(0.095) }
    private var previewSender: String? {
        guard let name = library.account?.displayName, name.utf16.count <= 80,
              !name.unicodeScalars.contains(where: { $0.value < 32 || $0 == "@" }) else { return nil }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch page {
                    case .writing: writingPage
                    case .preview: previewPage
                    case .sealed: if let sealedGift { sealedPage(sealedGift) }
                    case .history: historyPage
                    }
                    if let notice {
                        Text(notice).font(.callout).foregroundStyle(palette.muted)
                            .textSelection(.enabled)
                    }
                }
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 656, height: 515)
        .foregroundStyle(palette.ink)
        .background(palette.paper)
        .interactiveDismissDisabled(busy)
        .task {
            do { session = try await cloud.bookGiftSession(ownerID: selection.ownerID) }
            catch { notice = error.localizedDescription }
        }
        .confirmationDialog("Revoke this gift link?", isPresented: Binding(
            get: { revokeTarget != nil }, set: { if !$0 { revokeTarget = nil } }
        ), titleVisibility: .visible, presenting: revokeTarget) { gift in
            Button("Revoke Gift Link", role: .destructive) { Task { await revoke(gift) } }
        } message: { _ in
            Text("The link will stop opening. Anyone who already saved a copy can keep reading it.")
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text(pageTitle).font(bookFont(25)).accessibilityAddTraits(.isHeader)
            Spacer()
            if page != .history {
                Button("Gift History") { Task { await openHistory() } }
                    .buttonStyle(.link)
                    .disabled(busy || session == nil)
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 16)
    }

    private var pageTitle: LocalizedStringKey {
        switch page {
        case .writing: "Send as a Gift"
        case .preview: "Preview the Gift Letter"
        case .sealed: "Your Gift Letter Is Sealed"
        case .history: "Gift History"
        }
    }

    private var writingPage: some View {
        HStack(alignment: .top, spacing: 24) {
            bookPlate.frame(width: 158)
            VStack(alignment: .leading, spacing: 11) {
                TextField("Recipient (optional)", text: $recipient)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("mac-gift-recipient")
                Text("Gift Note (optional)").font(.callout.weight(.medium))
                ZStack(alignment: .topLeading) {
                    if message.isEmpty {
                        Text("This book made me think of you.")
                            .foregroundStyle(palette.muted).padding(.top, 8).padding(.leading, 6)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    TextEditor(text: $message)
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("Gift Note (optional)")
                        .accessibilityIdentifier("mac-gift-note")
                }
                .font(bookFont(17))
                .frame(height: 102)
                .padding(6)
                .background(sheetColor, in: .rect(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(palette.line).allowsHitTesting(false) }
                if !validDraft {
                    Text("Use up to 80 characters for the recipient and 500 for the gift note.")
                        .font(.caption).foregroundStyle(palette.muted)
                }
                Toggle("Include available translations", isOn: $includeTranslations)
                Text("Your gift includes the book’s text. Your notes and reading history stay in your library.")
                    .font(.caption).foregroundStyle(palette.muted)
            }
        }
    }

    private var previewPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if openedPreview {
                HStack(alignment: .top, spacing: 24) {
                    bookPlate.frame(width: 158)
                    VStack(alignment: .leading, spacing: 13) {
                        Text(recipientLabel(recipient)).font(bookFont(21))
                        if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(message.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(bookFont(19)).lineSpacing(6).textSelection(.enabled)
                        }
                        if let sender = previewSender, !sender.isEmpty {
                            Text("From \(sender)").font(bookFont(15)).foregroundStyle(palette.muted)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(sheetColor, in: .rect(cornerRadius: 4))
                    .overlay { Rectangle().strokeBorder(palette.line).allowsHitTesting(false) }
                }
            } else {
                envelope(title: book.title, recipient: recipient, sender: previewSender)
                Button("Open Letter Preview") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { openedPreview = true }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("mac-gift-open-preview")
            }
            Text("Anyone with the link can open the letter and download the book.")
                .font(.callout).foregroundStyle(palette.muted)
            Toggle("I have permission to share this edition", isOn: $rights)
                .disabled(busy || uncertain)
                .accessibilityIdentifier("mac-gift-rights")
            if uncertain {
                Text("The gift link could not be confirmed. Check Gift History before trying again.")
                    .font(.callout).foregroundStyle(palette.muted)
            }
        }
    }

    private var bookPlate: some View {
        VStack(spacing: 9) {
            Group {
                if selection.entry.giftUsesPublicEdition,
                   selection.entry.bundledClassic != nil || selection.entry.remote?.coverPath?.hasPrefix("/book-covers/") == true {
                    ShelfCover(entry: selection.entry, library: library, palette: palette)
                } else {
                    CoverPlaceholder(title: book.title, author: book.author, palette: palette)
                        .clipShape(.rect(cornerRadius: 4))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 104, height: 153)
            .shadow(color: .black.opacity(0.19), radius: 7, x: 2, y: 5)
            Text(book.title).font(bookFont(17, weight: .medium))
            if !book.author.isEmpty {
                Text(book.author).font(.caption).foregroundStyle(palette.muted)
            }
        }
        .multilineTextAlignment(.center)
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(envelopeColor, in: .rect(cornerRadius: 4))
    }

    private func envelope(title: String, recipient: String, sender: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                Text(recipientLabel(recipient)).font(bookFont(17)).foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "book.closed")
                    .font(.system(size: 20, weight: .light)).foregroundStyle(palette.accent)
                    .frame(width: 43, height: 51)
                    .overlay { Rectangle().strokeBorder(palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [2, 2])) }
                    .accessibilityHidden(true)
            }
            Text(title).font(bookFont(30)).foregroundStyle(palette.ink)
            if let sender, !sender.isEmpty {
                Text("From \(sender)").font(bookFont(15)).foregroundStyle(palette.muted)
            }
        }
        .padding(22)
        .background(envelopeColor, in: .rect(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(palette.line).allowsHitTesting(false) }
    }

    private func recipientLabel(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? String(localized: "For You") : String(localized: "For \(name)")
    }

    private func sealedPage(_ gift: BookGift) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            envelope(title: gift.title, recipient: gift.recipient, sender: gift.sender)
            Text("Send the link to your recipient so they can open the letter and read the book.")
                .font(.callout).foregroundStyle(palette.muted)
            Link("Open Gift Letter", destination: gift.url(origin: cloud.baseURL))
        }
    }

    private var historyPage: some View {
        VStack(alignment: .leading, spacing: 11) {
            if busy && !historyLoaded {
                ProgressView().controlSize(.small)
            } else if historyLoaded && history.isEmpty {
                Text("No gift letters for this book yet.").foregroundStyle(palette.muted)
            }
            ForEach(history) { gift in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(recipientLabel(gift.recipient)).font(.headline)
                        if let date = gift.createdAt {
                            Text(date, format: .dateTime.year().month().day())
                                .font(.caption).foregroundStyle(palette.muted)
                        }
                    }
                    Spacer()
                    if gift.revoked {
                        Text("Revoked").foregroundStyle(palette.muted)
                    } else {
                        Link("Open Letter", destination: gift.url(origin: cloud.baseURL))
                        Button("Revoke…") { revokeTarget = gift }.disabled(busy)
                    }
                }
                Divider()
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            switch page {
            case .writing:
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            case .sealed:
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            case .preview:
                Button("Back to Writing") { page = .writing; rights = false; notice = nil }
                    .keyboardShortcut(.cancelAction).disabled(busy)
            case .history:
                Button("Back") {
                    if historyLoaded && uncertain { uncertain = false; rights = false }
                    page = historyReturn
                    notice = nil
                }.keyboardShortcut(.cancelAction).disabled(busy)
            }
            Spacer()
            switch page {
            case .writing:
                Button("Preview Gift Letter") { openedPreview = false; page = .preview; notice = nil }
                    .buttonStyle(.borderedProminent).disabled(!validDraft || session == nil)
            case .preview:
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Sealing gift letter…") }
                Button("Seal and Create Link") { Task { await seal() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!rights || busy || uncertain || session == nil)
                    .accessibilityIdentifier("mac-gift-seal")
            case .sealed:
                if let gift = sealedGift {
                    ShareLink(item: gift.url(origin: cloud.baseURL), subject: Text("A book for you: \(gift.title)")) {
                        Text("Share Gift Letter")
                    }
                    Button(copied ? "Gift Link Copied" : "Copy Gift Link") { copyLink(gift) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("mac-gift-copy")
                }
            case .history:
                Button("Refresh History") { Task { await loadHistory() } }.disabled(busy)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 26).padding(.vertical, 13)
    }

    private func seal() async {
        guard page == .preview, !busy, !uncertain, rights, validDraft, let session else { return }
        busy = true
        defer { busy = false }
        notice = nil
        do {
            sealedGift = try await cloud.createBookGift(bookID: selection.bookID, ownerID: selection.ownerID,
                includeTranslations: includeTranslations, message: message, recipient: recipient, session: session)
            page = .sealed
        } catch let error as CloudRequestError where [400, 401, 403, 404, 409, 413, 429].contains(error.status) {
            notice = error.localizedDescription
        } catch {
            uncertain = true
        }
    }

    private func openHistory() async {
        guard !busy else { return }
        historyReturn = page
        page = .history
        historyLoaded = false
        await loadHistory()
    }

    private func loadHistory() async {
        guard !busy, let session else { return }
        busy = true
        defer { busy = false }
        notice = nil
        do {
            history = try await cloud.sentBookGifts(bookID: selection.bookID, ownerID: selection.ownerID, session: session)
            historyLoaded = true
            if uncertain {
                notice = String(localized: "Check whether your letter is here before creating another link.")
            }
        } catch { notice = error.localizedDescription }
    }

    private func revoke(_ gift: BookGift) async {
        guard !busy, let session else { return }
        busy = true
        notice = nil
        do {
            try await cloud.revokeBookGift(token: gift.token, ownerID: selection.ownerID, session: session)
            if sealedGift?.id == gift.id {
                sealedGift = nil
                historyReturn = .writing
                rights = false
                copied = false
            }
            history.removeAll { $0.id == gift.id }
            busy = false
            await loadHistory()
        } catch {
            busy = false
            notice = error.localizedDescription
        }
    }

    private func copyLink(_ gift: BookGift) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        copied = pasteboard.setString(gift.url(origin: cloud.baseURL).absoluteString, forType: .string)
        notice = copied ? nil : String(localized: "The gift link could not be copied. Use Share Gift Letter to share it.")
    }
}

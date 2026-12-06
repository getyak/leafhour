import LeafhourCore
import SwiftUI

struct DesktopShelfDiscussion {
    struct Context: Decodable {
        let bookId: String
        var title: String
        let chapter: String
        let readAt: String?
    }

    var context: Context
    let questions: [String]
    var generated = true

    static func load(cloud: CloudLibraryClient, owner: String, locale: Locale) async throws -> Self? {
        let language = locale.language.languageCode?.identifier == "zh" ? "zh" : "en"
        let body = try CloudJSON.encode(["language": .string(language), "timeZone": .string(TimeZone.current.identifier)])
        let data = try await cloud.data(path: "/api/library/discussion", method: "POST", body: body,
                                        ownerID: owner, timeout: 29)
        struct Receipt: Decodable {
            let context: Context?
            let questions: [String]
        }
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard let context = receipt.context, !receipt.questions.isEmpty else { return nil }
        return Self(context: context, questions: receipt.questions)
    }

    func draft(for question: String) -> String {
        if context.chapter.isEmpty {
            return String(localized: "In “\(context.title)”: \(question)")
        }
        return String(localized: "About “\(context.title)” (\(context.chapter)): \(question)")
    }
}

enum ShelfConversationPresentation {
    case preview(DesktopShelfDiscussion?, loading: Bool, dock: (String?) -> Void)
    case inspector(bookDetails: (() -> Void)?)
}

struct DesktopShelfAgent: View {
    let library: DesktopLibrary
    let palette: ReadingPalette
    let availableSize: CGSize
    var signIn: () -> Void
    var dock: (String?) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presented = false
    @State private var discussion: DesktopShelfDiscussion?
    @State private var loading = true

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if presented {
                Color.clear.contentShape(Rectangle()).onTapGesture { setPresented(false) }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .trailing, spacing: 9) {
                if presented {
                    panel
                        .frame(width: max(1, min(416, availableSize.width - 32)),
                               height: max(1, min(372, availableSize.height - 84)))
                        .background(palette.panel, in: .rect(cornerRadius: 17))
                        .clipShape(.rect(cornerRadius: 17))
                        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(palette.line).allowsHitTesting(false) }
                        .shadow(color: .black.opacity(0.16), radius: 18, x: 0, y: 7)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
                        .onExitCommand { setPresented(false) }
                }
                launcher
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .onChange(of: library.account?.id) { _, _ in setPresented(false) }
    }

    private var launcher: some View {
        Button {
            if !presented {
                discussion = nil
                loading = true
            }
            setPresented(!presented)
        } label: {
            Image(systemName: "leaf")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.panel, in: Circle())
                .overlay { Circle().strokeBorder(palette.line).allowsHitTesting(false) }
                .contentShape(Circle())
                .shadow(color: .black.opacity(0.10), radius: 9, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reading Conversation")
        .accessibilityAddTraits(presented ? .isSelected : [])
        .accessibilityIdentifier("library-agent-launcher")
        .help("Reading Conversation")
        .disabled(library.working != nil)
    }

    @ViewBuilder private var panel: some View {
        if let conversation = library.shelfConversation, let owner = library.account?.id {
            ConversationPane(conversation: conversation, palette: palette, isActive: scenePhase == .active,
                             pauseBookAudio: { library.listening.pause() },
                             openSource: { _ in }, requestSignIn: requestSignIn,
                             close: { setPresented(false) },
                             shelfPresentation: .preview(discussion, loading: loading) { bookID in
                                 presented = false
                                 dock(bookID)
                             })
                .id(owner)
                .task(id: owner) { await loadDiscussion(owner: owner) }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Reading Conversation").font(bookFont(23)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    ShelfInspectorIcon(title: "Close Conversation", icon: "xmark") { setPresented(false) }
                }
                Text("Sign in to continue your reading conversations across devices.")
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Sign In", action: requestSignIn).buttonStyle(.borderedProminent)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func setPresented(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .desktopSidebarReveal) { presented = visible }
    }

    private func requestSignIn() {
        setPresented(false)
        signIn()
    }

    private func loadDiscussion(owner: String) async {
        let local = await library.localShelfDiscussion()
        guard !Task.isCancelled, library.account?.id == owner else { return }
        discussion = local
        let remote = try? await DesktopShelfDiscussion.load(cloud: library.cloud, owner: owner, locale: locale)
        guard !Task.isCancelled, library.account?.id == owner else { return }
        if var remote {
            let localDate = ReadingRecency.date(local?.context.readAt) ?? .distantPast
            let remoteDate = ReadingRecency.date(remote.context.readAt) ?? .distantPast
            if remoteDate >= localDate {
                if let entry = library.entries.first(where: { $0.id == remote.context.bookId }) {
                    remote.context.title = entry.presentation.title
                }
                discussion = remote
            }
        }
        loading = false
    }
}

struct DesktopDiscussionPreview: View {
    let discussion: DesktopShelfDiscussion?
    let loading: Bool
    let palette: ReadingPalette
    let select: (String) -> Void
    let openConversation: (() -> Void)?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Image(systemName: "leaf").foregroundStyle(palette.accent).accessibilityHidden(true)
                Text("Reading Conversation").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let openConversation {
                    ShelfInspectorIcon(title: "Open Conversation", icon: "sidebar.right", action: openConversation)
                }
                ShelfInspectorIcon(title: "Close Conversation", icon: "xmark", action: close)
            }
            if let context = discussion?.context {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: context.title).font(bookFont(25)).lineLimit(2)
                    if !context.chapter.isEmpty {
                        Text(verbatim: context.chapter).font(.callout).foregroundStyle(palette.muted).lineLimit(2)
                    }
                    Text(discussion?.generated == true ? "AI discussion points" : "From your reading on this Mac")
                        .font(.caption).foregroundStyle(palette.accent)
                }
            } else {
                Text("What shall we discuss?").font(bookFont(25))
            }
            if loading, discussion == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Finding discussion points…").font(.callout).foregroundStyle(palette.muted)
                }
                .frame(minHeight: 46, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    let prompts = discussion?.questions ?? [
                        String(localized: "What should I read next?"),
                        String(localized: "Help me find a book worth discussing.")
                    ]
                    ForEach(Array(prompts.enumerated()), id: \.offset) { index, question in
                        if index > 0 { Divider().overlay(palette.line) }
                        Button { select(discussion?.draft(for: question) ?? question) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(verbatim: question).font(.callout).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.left").font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent).accessibilityHidden(true)
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library-discussion-point-\(index)")
                    }
                }
                .padding(.horizontal, 12)
                .background(palette.accent.opacity(0.055), in: .rect(cornerRadius: 11))
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .accessibilityIdentifier("library-discussion-preview")
    }
}

struct DesktopShelfInspectorHeader: View {
    let palette: ReadingPalette
    let conversationSelected: Bool
    let showBook: (() -> Void)?
    let showConversation: (() -> Void)?
    var jumpToLatest: (() -> Void)?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                tab("Book Details", icon: "book.closed", selected: !conversationSelected, action: showBook)
                tab("Conversation", icon: "bubble.left", selected: conversationSelected, action: showConversation)
            }
            .padding(3)
            .background(palette.ink.opacity(0.05), in: .rect(cornerRadius: 10))
            Spacer(minLength: 0)
            if let jumpToLatest {
                ShelfInspectorIcon(title: "Jump to Latest Reply", icon: "arrow.down", action: jumpToLatest)
            }
            ShelfInspectorIcon(title: "Close Sidebar", icon: "xmark", action: close)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(palette.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-shelf-inspector")
    }

    private func tab(_ title: LocalizedStringKey, icon: String, selected: Bool, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minHeight: 26)
                .foregroundStyle(selected ? palette.accent : palette.muted)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 7).fill(palette.panel)
                            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!selected && action == nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduceMotion ? nil : .desktopSidebarFeedback, value: selected)
    }
}

private struct ShelfInspectorIcon: View {
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 27)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text(title))
        .help(title)
    }
}

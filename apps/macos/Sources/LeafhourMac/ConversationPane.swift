import AppKit
import LeafhourCore
import SwiftUI

struct ConversationPane: View {
    @Bindable var conversation: DesktopConversation
    var palette: ReadingPalette
    var isActive: Bool
    var openSource: (ReadingAnchor) -> Void
    var close: () -> Void
    @FocusState private var focused: Bool
    @State private var reviewSharing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.line).frame(height: 1)
            transcript
            Rectangle().fill(palette.line).frame(height: 1)
            composer
        }
        .foregroundStyle(palette.ink)
        .task(id: isActive) { if isActive { await conversation.updateScope() } }
        .onDisappear { conversation.persist() }
        .confirmationDialog("Enable Leafhour Reading AI?", isPresented: $reviewSharing, titleVisibility: .visible) {
            Button("Enable and Send") { Task { await conversation.enableReadingAI() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leafhour and its model providers may process your question and relevant excerpts. This account choice also applies on the web and iOS. Your private notes are outside the reading conversation’s scope.")
        }
    }

    private var header: some View {
        HStack {
            Label("Reading Conversation", systemImage: "bubble.left")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.accent)
            Spacer(minLength: 6)
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel("Close Conversation").help("Close Conversation")
        }.padding(13)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 23) {
                    if conversation.turns.isEmpty {
                        Image(systemName: "leaf").font(.system(size: 24, weight: .ultraLight)).foregroundStyle(palette.accent)
                        Text("Read a little deeper").font(bookFont(29))
                        Text("Ask a question about the page, or pick a passage from its context menu.")
                            .font(.system(size: 13)).foregroundStyle(palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("What is the main idea here?") {
                            conversation.draft = "What is the main idea in this passage?"
                            focused = true
                        }.buttonStyle(.link)
                    }
                    ForEach(conversation.turns) { turn in
                        turnView(turn).id(turn.id)
                    }
                    Color.clear.frame(height: 1).id("latest")
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: conversation.turns.count) { _, _ in
                if reduceMotion { proxy.scrollTo("latest", anchor: .bottom) }
                else { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("latest", anchor: .bottom) } }
            }
        }
    }

    private func turnView(_ turn: DesktopTurn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(turn.question).font(.system(size: 13, weight: .medium))
                .textSelection(.enabled).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            Label(turn.engine.name, systemImage: turn.engine.icon)
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.accent)
            if !turn.answer.isEmpty {
                Text(answerText(turn.answer)).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if conversation.activeID == turn.id, turn.answer.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for a reply…").font(.caption)
                }.foregroundStyle(palette.muted)
            }
            if let error = turn.error {
                Text(error).font(.caption).foregroundStyle(palette.muted).textSelection(.enabled)
                Button((turn.terminalCloudFailure == true ? "Ask again with " : "Retry with ") + turn.engine.name) { conversation.retry(turn) }
                    .buttonStyle(.link).disabled(conversation.activeID != nil)
            }
            if !turn.sources.isEmpty {
                DisclosureGroup("Answer Sources") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(turn.sources) { source in
                            VStack(alignment: .leading, spacing: 5) {
                                if !source.attribution.isEmpty {
                                    Text(verbatim: source.attribution).foregroundStyle(palette.muted)
                                }
                                Text(verbatim: source.quote).textSelection(.enabled)
                                if let destination = source.destination(in: conversation.session.book) {
                                    Button("View in Book", systemImage: "book") { openSource(destination) }
                                        .buttonStyle(.link)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.top, 8)
                }.font(.caption)
            }
            if !turn.answer.isEmpty && turn.error == nil && conversation.activeID != turn.id {
                Button("Copy Answer", systemImage: "document.on.document") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(turn.answer, forType: .string)
                }.buttonStyle(.borderless).font(.caption)
                ForEach(Array(turn.followUps.enumerated()), id: \.offset) { _, question in
                    Button(question) {
                        conversation.draft = question
                        conversation.send()
                    }.buttonStyle(.link).font(.caption).multilineTextAlignment(.leading)
                        .disabled(conversation.activeID != nil || conversation.unavailableReason != nil || !conversation.draft.isEmpty)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let text = conversation.attachedText {
                HStack {
                    Label(text, systemImage: "text.quote").font(.caption).lineLimit(2)
                    Spacer()
                    Button { conversation.attachment = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Remove Attached Passage")
                }.foregroundStyle(palette.accent)
            }
            if let error = conversation.error ?? conversation.unavailableReason {
                HStack {
                    Text(error).font(.caption).foregroundStyle(palette.muted)
                    if conversation.needsReadingAIConsent && conversation.settings.selected == .leafhour {
                        Button("Review") { reviewSharing = true }
                            .buttonStyle(.link)
                            .disabled(conversation.savingReadingAIConsent)
                    } else if conversation.unavailableReason != nil, conversation.settings.selected != .leafhour {
                        SettingsLink { Text("Settings") }.buttonStyle(.link)
                    }
                }
            } else {
                Text(conversation.settings.selected == .leafhour
                     ? "Leafhour · \(conversation.cloudScope == "library" ? "library and web" : "this book")"
                     : "Uses \(conversation.settings.selected.name) to send this passage, question and relevant earlier turns to its model provider.")
                    .font(.system(size: 10)).foregroundStyle(palette.muted)
            }
            TextField("Ask about this book", text: $conversation.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13))
                .lineLimit(2...6).focused($focused)
                .padding(8).background(palette.paper, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? palette.accent : palette.line))
            HStack {
                Picker("Engine", selection: Bindable(conversation.settings).selected) {
                    ForEach(Harness.allCases) { engine in
                        Label(engine.name, systemImage: engine.icon).tag(engine)
                    }
                }.labelsHidden().fixedSize().accessibilityLabel("Reading engine")
                Spacer()
                if conversation.activeID != nil {
                    Button("Stop", systemImage: "stop.circle") { Task { await conversation.stop() } }
                } else {
                    Button("Send", systemImage: "arrow.up", action: conversation.send)
                        .buttonStyle(DesktopActionStyle(palette: palette))
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(conversation.unavailableReason != nil || conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Send question (⌘↩)")
                }
            }
        }.padding(12)
    }

    private func answerText(_ text: String) -> AttributedString {
        let document = MarkdownDocument(source: text)
        var result = AttributedString(document.text)
        result.font = bookFont(17)
        for run in document.runs {
            guard let range = Range(run.range, in: document.text),
                  let start = AttributedString.Index(range.lowerBound, within: result),
                  let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            let style = run.style
            let size: CGFloat = style.heading == 0 ? 17 : 20
            var font: Font = style.code ? .system(size: 13, design: .monospaced) : bookFont(size, weight: style.bold || style.heading > 0 ? .semibold : .regular)
            if style.italic { font = font.italic() }
            result[start..<end].font = font
            if style.strikethrough { result[start..<end].strikethroughStyle = .single }
        }
        return result
    }
}

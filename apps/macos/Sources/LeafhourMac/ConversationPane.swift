import AppKit
import LeafhourCore
import SwiftUI

struct ConversationPane: View {
    @Bindable var conversation: DesktopConversation
    var palette: ReadingPalette
    var isActive: Bool
    var beginAnswerAudio: () -> Void = {}
    var openSource: (ReadingAnchor) -> Void
    var close: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focused: Bool
    @State private var reviewSharing = false
    @State private var followsLatest = true
    @State private var viewport: TranscriptViewport?
    @State private var latestRequest = UUID()

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header { jumpToLatest() }
                Rectangle().fill(palette.line).frame(height: 1)
                transcript(proxy: proxy)
                Rectangle().fill(palette.line).frame(height: 1)
                composer
            }
            .onChange(of: transcriptTail) { previous, current in
                let sentHere = current.activeID != nil && current.activeID != previous.activeID
                if sentHere || followsLatest { jumpToLatest() }
            }
        }
        .foregroundStyle(palette.ink)
        .task(id: isActive) {
            if isActive {
                conversation.settings.refreshConnections()
                await conversation.updateScope()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isActive { conversation.settings.refreshConnections() }
        }
        .onChange(of: conversation.settings.availableEngines) { _, _ in conversation.settings.refreshConnections() }
        .onChange(of: isActive) { _, active in if !active { conversation.flushComposer() } }
        .onChange(of: conversation.attachedSentence, initial: true) { _, sentence in
            if sentence != nil { focused = true }
        }
        .onDisappear {
            conversation.stopAnswerAudio()
            conversation.persist()
        }
        .confirmationDialog("Enable Leafhour Reading AI?", isPresented: $reviewSharing, titleVisibility: .visible) {
            Button("Enable and Send") { Task { await conversation.enableReadingAI() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leafhour and its model providers may process your question and relevant excerpts. This account choice also applies on the web and iOS. Your private notes are outside the reading conversation’s scope.")
        }
    }

    private func header(jump: @escaping () -> Void) -> some View {
        HStack {
            Label("Reading Conversation", systemImage: "bubble.left")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.accent)
            Spacer(minLength: 6)
            if !followsLatest, !conversation.turns.isEmpty {
                Button("Latest", systemImage: "arrow.down", action: jump)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .accessibilityLabel("Jump to Latest Reply")
                    .help("Jump to Latest Reply")
            }
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel("Close Conversation").help("Close Conversation")
        }.padding(13)
    }

    private func transcript(proxy: ScrollViewProxy) -> some View {
        anchoredTranscript(ScrollView {
            LazyVStack(alignment: .leading, spacing: 23) {
                if conversation.turns.isEmpty {
                    Image(systemName: "leaf").font(.system(size: 24, weight: .ultraLight)).foregroundStyle(palette.accent)
                    Text("Read a little deeper").font(bookFont(29))
                    Text("Ask a question about the page, or pick a passage from its context menu.")
                        .font(.system(size: 13)).foregroundStyle(palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("What is the main idea here?") {
                        conversation.draft = String(localized: "What is the main idea in this passage?")
                        focused = true
                    }.buttonStyle(.link)
                }
                ForEach(conversation.turns) { turn in
                    turnView(turn).id(turn.id)
                }
                Color.clear.frame(height: 1).id("latest")
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: TranscriptViewport?.self) { geometry in
                guard let visible = geometry.bounds(of: .scrollView(axis: .vertical)), visible.height > 0 else { return nil }
                return TranscriptViewport(contentHeight: geometry.size.height, visibleHeight: visible.height,
                                          offset: visible.minY, atLatest: geometry.size.height - visible.maxY < 44)
            } action: { next in
                guard let next else { return }
                defer { viewport = next }
                guard let viewport, viewport.atLatest != next.atLatest else { return }
                let unchangedLayout = viewport.contentHeight == next.contentHeight && viewport.visibleHeight == next.visibleHeight
                // Scrolling into older lazy rows can revise the height estimate
                // in the same update. Start following only at the visible end.
                if next.atLatest || unchangedLayout || next.offset < viewport.offset - 1 {
                    followsLatest = next.atLatest
                }
            }
        }, proxy: proxy)
    }

    @ViewBuilder private func anchoredTranscript(_ content: some View, proxy: ScrollViewProxy) -> some View {
        if #available(macOS 15, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .alignment)
                .defaultScrollAnchor(followsLatest ? .bottom : nil, for: .sizeChanges)
                .modifier(ConversationLatestEdge(request: latestRequest))
        } else {
            content.defaultScrollAnchor(followsLatest ? .bottom : .top)
                .onChange(of: latestRequest) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
        }
    }

    private func jumpToLatest() {
        followsLatest = true
        latestRequest = UUID()
    }

    private var transcriptTail: TranscriptTail {
        let latest = conversation.turns.last
        return TranscriptTail(id: latest?.id, replyText: latest?.replyText, error: latest?.error, activeID: conversation.activeID)
    }

    private struct TranscriptTail: Equatable {
        let id: String?
        let replyText: String?
        let error: String?
        let activeID: String?
    }

    private struct TranscriptViewport: Equatable {
        let contentHeight: CGFloat
        let visibleHeight: CGFloat
        let offset: CGFloat
        let atLatest: Bool
    }

    private func turnView(_ turn: DesktopTurn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                if let sentence = turn.sentence {
                    let quote = displayedQuote(sentence.text)
                    Label {
                        Text(verbatim: quote).lineLimit(3).help(quote)
                    } icon: {
                        Image(systemName: "text.quote")
                    }
                    .font(.caption).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Text(turn.question).font(.system(size: 13, weight: .medium))
            }
            .textSelection(.enabled).padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            HStack {
                Label(turn.engine.name, systemImage: turn.engine.icon)
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.accent)
                Spacer(minLength: 6)
                if turn.error == nil, conversation.activeID == turn.id || !turn.answer.isEmpty {
                    let listening = conversation.listeningAnswerID == turn.id
                    Button(listening ? String(localized: "Stop Listening to Answer") : String(localized: "Listen to Answer"),
                           systemImage: listening ? "stop.circle" : "speaker.wave.2") {
                        conversation.toggleAnswerAudio(turnID: turn.id, begin: beginAnswerAudio)
                    }
                    .buttonStyle(.borderless).font(.caption)
                }
            }
            if !turn.replyText.isEmpty {
                if turn.answer.isEmpty && conversation.activeID != turn.id {
                    Text("Partial Reply").font(.caption.weight(.semibold)).foregroundStyle(palette.muted)
                }
                let spoken = conversation.spokenAnswerSentence(turnID: turn.id)
                Text(answerText(turn.replyText, spoken: spoken)).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if conversation.activeID == turn.id, turn.replyText.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for a reply…").font(.caption)
                }.foregroundStyle(palette.muted)
            }
            if let error = turn.error {
                Text(error).font(.caption).foregroundStyle(palette.muted).textSelection(.enabled)
                if conversation.canRetry(turn) {
                    Button(turn.terminalCloudFailure == true
                           ? String(localized: "Ask again with \(turn.engine.name)")
                           : String(localized: "Retry with \(turn.engine.name)")) { conversation.retry(turn) }
                        .buttonStyle(.link).disabled(conversation.activeID != nil)
                }
            }
            if !turn.answer.isEmpty && !turn.sources.isEmpty {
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
                    Label {
                        Text(verbatim: displayedQuote(text))
                    } icon: {
                        Image(systemName: "text.quote")
                    }
                    .font(.caption).lineLimit(2)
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
                    } else if conversation.unavailableReason != nil {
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
                if conversation.settings.availableEngines.count > 1 {
                    Picker("Engine", selection: Bindable(conversation.settings).selected) {
                        ForEach(conversation.settings.availableEngines) { engine in
                            Label(engine.name, systemImage: engine.icon).tag(engine)
                        }
                    }.labelsHidden().fixedSize().accessibilityLabel("Reading engine")
                }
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

    private func displayedQuote(_ source: String) -> String {
        guard conversation.session.book.rendersMarkdown else { return source }
        return MarkdownDocument(source: source).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func answerText(_ text: String, spoken: AnswerSentenceBuffer.Sentence?) -> AttributedString {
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
        if let spoken, let range = DesktopSentenceTarget.range(in: result, displayRange: spoken.displayRange),
           String(result[range].characters).utf8.elementsEqual(spoken.text.utf8) {
            result[range].backgroundColor = palette.accent.opacity(0.14)
        }
        return result
    }
}

@available(macOS 15, *)
private struct ConversationLatestEdge: ViewModifier {
    let request: UUID
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content.scrollPosition($position)
            .onChange(of: request) { _, _ in position.scrollTo(edge: .bottom) }
    }
}

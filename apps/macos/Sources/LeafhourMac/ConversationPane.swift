import AppKit
import LeafhourCore
import SwiftUI

struct ConversationPane: View {
    @Bindable var conversation: DesktopConversation
    var palette: ReadingPalette
    var isActive: Bool
    var pauseBookAudio: () -> Void = {}
    var librarySourceAction: ((DesktopSource) -> (() -> Void)?)? = nil
    var openSource: (ReadingAnchor) -> Void
    var requestSignIn: () -> Void
    var close: () -> Void
    var readerSidebarTab: Binding<DesktopReaderSidebarTab>?
    var focusRequest: UUID?
    var onRemoveAttachment: () -> Void = {}
    var shelfPresentation: ShelfConversationPresentation?
    var onReflect: ((DesktopTurn) -> Void)?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @FocusState private var replyActionFocus: ReplyActionFocus?
    @State private var hoveredReply: String?
    @State private var copiedReply: String?
    @State private var copyRevision = 0
    @State private var dictation = DesktopVoiceDraft()
    @State private var reviewSharing = false
    @State private var showEngineOptions = false
    @State private var followUpsTurn: String?
    @State private var expandedSourceTurns: Set<String> = []
    @State private var followsLatest = true
    @State private var viewport: TranscriptViewport?
    @State private var latestRequest = UUID()

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                paneHeader
                if !isShelfPreview { transcript(proxy: proxy) }
                composer
            }
            .onChange(of: transcriptTail) { previous, current in
                let sentHere = current.activeID != nil && current.activeID != previous.activeID
                if !isShelfPreview, sentHere || followsLatest { jumpToLatest() }
            }
        }
        .foregroundStyle(palette.ink)
        .task(id: copyRevision) {
            guard copiedReply != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            copiedReply = nil
        }
        .task(id: isActive) {
            if isActive {
                if conversation.isLibrary { focused = true }
                conversation.settings.refreshConnections()
                await conversation.updateScope()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isActive { conversation.settings.refreshConnections() }
        }
        .onChange(of: conversation.settings.availableEngines) { _, _ in conversation.settings.refreshConnections() }
        .onChange(of: isActive, initial: true) { _, active in
            dictation.setWindowActive(active)
            if !active { conversation.flushComposer() }
        }
        .onChange(of: dictation.phase) { _, phase in
            if phase == .idle, isActive { focused = true }
        }
        .onChange(of: focusRequest, initial: true) { _, request in
            if request != nil { focused = true }
        }
        .onChange(of: conversation.attachedSentence, initial: true) { _, sentence in
            if sentence != nil { focused = true }
        }
        .onDisappear {
            dictation.cancel()
            conversation.stopAnswerAudio()
            conversation.persist()
        }
        .confirmationDialog("Enable Leafhour Reading AI?", isPresented: $reviewSharing, titleVisibility: .visible) {
            Button("Enable and Send") { Task { await conversation.enableReadingAI() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            if conversation.isLibrary && conversation.selectedEngine != .leafhour {
                Text(sharingDetails)
            } else {
                Text("Leafhour and its model providers may process your question and relevant excerpts. This account choice also applies on the web and iOS. Your private notes are outside the reading conversation’s scope.")
            }
        }
    }

    @ViewBuilder private var paneHeader: some View {
        if let readerSidebarTab {
            DesktopReaderSidebarHeader(tab: readerSidebarTab, palette: palette,
                                       jumpToLatest: canJumpToLatest ? jumpToLatest : nil, close: close)
        } else if case let .inspector(bookDetails) = shelfPresentation {
            DesktopShelfInspectorHeader(palette: palette, conversationSelected: true, showBook: bookDetails,
                                        showConversation: nil, jumpToLatest: canJumpToLatest ? jumpToLatest : nil,
                                        close: close)
        } else if case let .preview(discussion, loading, dock) = shelfPresentation {
            ScrollView {
                DesktopDiscussionPreview(discussion: discussion, loading: loading, palette: palette, select: selectDiscussion,
                                         openConversation: conversation.turns.isEmpty ? nil : { dock(discussion?.context.bookId) }, close: close)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            header { jumpToLatest() }
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    private func selectDiscussion(_ question: String) {
        if conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            conversation.draft = question
        } else if conversation.draft != question {
            conversation.draft += "\n" + question
        }
        focused = true
    }

    private func header(jump: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(conversation.isLibrary ? "Reading Conversation" : "Conversation")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if canJumpToLatest {
                iconButton("Jump to Latest Reply", symbol: "arrow.down", action: jump)
            }
            iconButton("Close Conversation", symbol: "xmark", action: close)
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
    }

    private var canJumpToLatest: Bool { !followsLatest && !conversation.turns.isEmpty }

    private var isShelfPreview: Bool {
        if case .preview = shelfPresentation { return true }
        return false
    }

    private var isShelfInspector: Bool {
        if case .inspector = shelfPresentation { return true }
        return false
    }

    private func sendQuestion() {
        guard conversation.send() else { return }
        if case let .preview(discussion, _, dock) = shelfPresentation { dock(discussion?.context.bookId) }
    }

    private func transcript(proxy: ScrollViewProxy) -> some View {
        anchoredTranscript(ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if conversation.turns.isEmpty, conversation.draft.isEmpty, conversation.attachedText == nil, !dictation.isActive {
                    Button {
                        conversation.draft = conversation.isLibrary
                            ? String(localized: "What should I read next?")
                            : String(localized: "What is the main idea in this passage?")
                        focused = true
                    } label: {
                        Label(conversation.isLibrary ? "What should I read next?" : "What is the main idea here?", systemImage: "arrow.up.left")
                            .font(.callout)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.07), in: Capsule())
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(conversation.turns) { turn in
                    turnView(turn).id(turn.id)
                }
                if #unavailable(macOS 15) {
                    Color.clear.frame(height: 1).id("latest")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: TranscriptViewport?.self) { geometry in
                if #available(macOS 15, *) { return nil }
                guard let visible = geometry.bounds(of: .scrollView(axis: .vertical)), visible.height > 0 else { return nil }
                return TranscriptViewport(contentHeight: geometry.size.height, visible: visible)
            } action: { next in
                guard let next else { return }
                if let viewport { updateFollowing(from: viewport, to: next) }
                viewport = next
            }
        }, proxy: proxy)
    }

    @ViewBuilder private func anchoredTranscript(_ content: some View, proxy: ScrollViewProxy) -> some View {
        if #available(macOS 15, *) {
            content.defaultScrollAnchor(followsLatest ? .bottom : .top, for: .initialOffset)
                .defaultScrollAnchor(isShelfInspector ? .top : .bottom, for: .alignment)
                .defaultScrollAnchor(followsLatest ? .bottom : .top, for: .sizeChanges)
                .onScrollGeometryChange(for: TranscriptViewport.self) { geometry in
                    TranscriptViewport(contentHeight: geometry.contentSize.height, visible: geometry.visibleRect)
                } action: { previous, next in
                    updateFollowing(from: previous, to: next)
                }
                .modifier(ConversationLatestEdge(request: latestRequest))
        } else {
            content.defaultScrollAnchor(followsLatest && !isShelfInspector ? .bottom : .top)
                .onChange(of: latestRequest) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
                .onAppear { if isShelfInspector { jumpToLatest() } }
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

    private func updateFollowing(from previous: TranscriptViewport, to next: TranscriptViewport) {
        if let follow = next.followChange(from: previous), followsLatest != follow {
            followsLatest = follow
        }
    }

    struct TranscriptViewport: Equatable {
        let contentHeight: CGFloat
        let visible: CGRect

        private var atLatest: Bool { contentHeight - visible.maxY < 44 }

        func followChange(from previous: Self) -> Bool? {
            guard visible.height > 0, previous.visible.height > 0 else { return nil }
            if atLatest { return true }
            // A lazy height estimate can move the end away before the reader
            // scrolls up. An upward move still leaves follow mode in that case.
            if visible.minY < previous.visible.minY - 1 { return false }
            if previous.atLatest, contentHeight == previous.contentHeight,
               visible.height == previous.visible.height { return false }
            return nil
        }
    }

    private struct ReplyActionFocus: Hashable {
        enum Control: Hashable { case listen, copy, reflect, followUps, sources }
        let turnID: String
        let control: Control
    }

    private func turnView(_ turn: DesktopTurn) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            questionBubble(turn)
            reply(turn)
        }
        .animation(isShelfInspector && !reduceMotion ? .desktopSidebarFeedback : nil, value: turn.replyText.isEmpty)
    }

    private func reply(_ turn: DesktopTurn) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: turn.engine.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .accessibilityAddTraits(.isHeader)
            if conversation.activeID == turn.id, let tool = conversation.activeReadingTool {
                readingToolProgress(tool)
            }
            if !turn.replyText.isEmpty {
                if turn.answer.isEmpty && conversation.activeID != turn.id {
                    Text("Partial Reply").font(.caption.weight(.medium)).foregroundStyle(palette.muted)
                }
                let spoken = conversation.spokenAnswerSentence(turnID: turn.id)
                Text(answerText(turn.replyText, spoken: spoken)).lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let error = turn.error {
                Text(error).font(.callout).foregroundStyle(palette.muted).textSelection(.enabled)
                if conversation.canRetry(turn) {
                    Button(turn.terminalCloudFailure == true
                           ? String(localized: "Ask again with \(turn.engine.name)")
                           : String(localized: "Retry with \(turn.engine.name)")) { conversation.retry(turn) }
                        .buttonStyle(.link).font(.callout).disabled(conversation.activeID != nil)
                }
            }
            if let plan = turn.readingPlan { savedPlan(plan) }
            if !turn.answer.isEmpty {
                ForEach(turn.readingSources ?? []) { source in
                    if let url = source.url(relativeTo: conversation.accountSourceBaseURL) {
                        Link(destination: url) {
                            Label(readingSourceTitle(source.kind), systemImage: "book.closed").font(.caption)
                        }
                        .accessibilityHint(source.dateRange)
                        if !source.dateRange.isEmpty {
                            Text(source.dateRange).font(.caption2).foregroundStyle(palette.muted)
                        }
                    }
                }
            }
            replyFooter(turn)
            if !turn.answer.isEmpty, !turn.sources.isEmpty, expandedSourceTurns.contains(turn.id) {
                answerSources(turn.sources)
            }
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredReply = turn.id }
            else if hoveredReply == turn.id { hoveredReply = nil }
        }
    }

    private func readingToolProgress(_ tool: ReadingToolUpdate) -> some View {
        let title: LocalizedStringKey = switch tool.kind {
        case .questions: "Searching Reading Questions"
        case .books: "Looking Up Books and Chapters"
        case .sources: "Finding Original Passages"
        case .citation: "Checking Citations"
        case .plan: "Looking Up Reading Plans"
        case .save: "Saving Reading Plan"
        }
        return HStack(spacing: 6) {
            if tool.status.isRunning {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: tool.status == .failed ? "exclamationmark.circle" : "checkmark.circle")
                    .accessibilityLabel(tool.status == .failed ? "Failed" : "Completed")
            }
            Text(title)
        }
        .font(.caption)
        .foregroundStyle(palette.muted)
        .accessibilityIdentifier("library-reading-tool-progress")
    }

    private func questionBubble(_ turn: DesktopTurn) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 22)
            VStack(alignment: .leading, spacing: 7) {
                if let text = conversation.quotedText(for: turn) {
                    quoteExcerpt(displayedQuote(text))
                }
                Text(turn.question)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
        }
    }

    private func quoteExcerpt(_ quote: String) -> some View {
        Text(verbatim: quote)
            .font(.caption)
            .foregroundStyle(palette.muted)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 8)
            .overlay(alignment: .leading) {
                Capsule().fill(palette.accent.opacity(0.32)).frame(width: 2)
            }
            .help(quote)
    }

    @ViewBuilder private func replyFooter(_ turn: DesktopTurn) -> some View {
        let active = conversation.activeID == turn.id
        let waiting = active && turn.replyText.isEmpty
        let canListen = turn.error == nil && (active || !turn.answer.isEmpty)
        let hasSources = !turn.answer.isEmpty && !turn.sources.isEmpty
        if waiting {
            HStack(spacing: isShelfInspector ? 7 : 2) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(isShelfInspector ? "Preparing a reply…" : "Waiting for a reply…").font(.caption)
            }
            .foregroundStyle(palette.muted)
        }
        if canListen || hasSources {
            let copied = copiedReply == turn.id
            let visible = copied || hoveredReply == turn.id || replyActionFocus?.turnID == turn.id
                || followUpsTurn == turn.id || conversation.listeningAnswerID == turn.id || voiceOver || switchControl
            HStack(spacing: 2) {
                if canListen {
                    let listening = conversation.listeningAnswerID == turn.id
                    iconButton(listening ? "Stop Listening to Answer" : "Listen to Answer",
                               symbol: listening ? "stop.circle" : "speaker.wave.2") {
                        conversation.toggleAnswerAudio(turnID: turn.id, begin: pauseBookAudio)
                    }
                    .disabled(dictation.isActive)
                    .focused($replyActionFocus, equals: ReplyActionFocus(turnID: turn.id, control: .listen))
                    if !active {
                        iconButton(copied ? "Answer Copied" : "Copy Answer", symbol: copied ? "checkmark" : "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            if NSPasteboard.general.setString(turn.answer, forType: .string) {
                                copiedReply = turn.id
                                copyRevision += 1
                            }
                        }
                        .focused($replyActionFocus, equals: ReplyActionFocus(turnID: turn.id, control: .copy))
                        if let onReflect {
                            iconButton("Worth Revisiting", symbol: "bookmark") { onReflect(turn) }
                                .focused($replyActionFocus, equals: ReplyActionFocus(turnID: turn.id, control: .reflect))
                        }
                        if !turn.followUps.isEmpty { followUpsButton(turn) }
                    }
                }
                if hasSources {
                    let expanded = expandedSourceTurns.contains(turn.id)
                    iconButton("Answer Sources", symbol: "text.quote") {
                        if expanded {
                            expandedSourceTurns.remove(turn.id)
                        } else {
                            expandedSourceTurns.insert(turn.id)
                        }
                    }
                    .accessibilityAddTraits(expanded ? .isSelected : [])
                    .focused($replyActionFocus, equals: ReplyActionFocus(turnID: turn.id, control: .sources))
                }
            }
            .foregroundStyle(palette.muted)
            // Preserve both the tab stops and the transcript height as the pointer moves.
            .opacity(visible ? 1 : 0.001)
            .allowsHitTesting(visible)
        }
    }

    private func followUpsButton(_ turn: DesktopTurn) -> some View {
        iconButton("Follow-up Questions", symbol: "text.bubble") { followUpsTurn = turn.id }
            .focused($replyActionFocus, equals: ReplyActionFocus(turnID: turn.id, control: .followUps))
            .popover(isPresented: Binding(
                get: { followUpsTurn == turn.id },
                set: { if !$0, followUpsTurn == turn.id { followUpsTurn = nil } }
            ), arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Follow-up Questions").font(.caption.weight(.semibold))
                    ForEach(Array(turn.followUps.enumerated()), id: \.offset) { _, question in
                        Button(question) {
                            followUpsTurn = nil
                            conversation.draft = question
                            conversation.send()
                        }
                        .buttonStyle(.link)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .disabled(dictation.isActive || conversation.activeID != nil || conversation.engineBlocker != nil
                                  || !conversation.draft.isEmpty)
                    }
                }
                .padding(14)
                .frame(width: 270, alignment: .leading)
            }
    }

    private func readingSourceTitle(_ kind: AccountReadingSource.Kind) -> String {
        switch kind {
        case .history: return String(localized: "Reading history")
        case .stats: return String(localized: "Reading calendar")
        case .progress: return String(localized: "Saved reading position")
        }
    }

    private func answerSources(_ sources: [DesktopSource]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(palette.line).frame(height: 1)
            ForEach(sources) { source in
                VStack(alignment: .leading, spacing: 5) {
                    if !source.attribution.isEmpty {
                        Text(verbatim: source.attribution).foregroundStyle(palette.muted)
                    }
                    Text(verbatim: source.quote).textSelection(.enabled)
                    if let book = conversation.session?.book, let destination = source.destination(in: book) {
                        Button("View in Book", systemImage: "book") { openSource(destination) }
                            .buttonStyle(.link)
                    } else if let action = librarySourceAction?(source) {
                        Button("View in Book", systemImage: "book", action: action)
                            .buttonStyle(.link)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.caption)
    }

    private var composer: some View {
        let outline = RoundedRectangle(cornerRadius: 10)
        let engineBlocker = conversation.engineBlocker
        return VStack(alignment: .leading, spacing: 8) {
            if let error = dictation.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                    .padding(.horizontal, 4)
            }
            if let error = conversation.error ?? engineBlocker?.message {
                composerNotice(error)
                    .padding(.horizontal, 4)
            }
            if engineBlocker == .signIn {
                Button("Sign In", action: requestSignIn)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("conversation-sign-in")
                    .padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let text = conversation.attachedText {
                    HStack(alignment: .top, spacing: 6) {
                        quoteExcerpt(displayedQuote(text))
                        Spacer(minLength: 0)
                        iconButton("Remove Attached Passage", symbol: "xmark") {
                            onRemoveAttachment()
                            conversation.attachment = nil
                        }
                    }
                    .padding(.leading, 5)
                }

                TextField(conversation.isLibrary ? "Ask about your library" : "Ask about this book", text: Binding(
                    get: { conversation.draft },
                    set: { text in
                        conversation.draft = text
                        dictation.clearError()
                    }
                ), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...6)
                    .focused($focused)
                    .accessibilityIdentifier("reading-conversation-composer")
                    .onKeyPress(phases: [.down, .repeat], action: handleComposerKey)
                    .disabled(dictation.isActive)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 5)

                HStack {
                    engineMenu
                    Spacer(minLength: 4)
                    dictationStatus
                    composerAction
                }
            }
            .padding(8)
            .background(palette.paper, in: outline)
            .overlay {
                outline.strokeBorder(focused ? palette.accent : palette.muted.opacity(0.42), lineWidth: focused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 13)
        .padding(.bottom, 12)
        .padding(.top, 4)
    }

    private func handleComposerKey(_ press: KeyPress) -> KeyPress.Result {
        // AppKit reports keypad Enter as U+0003.
        guard press.key == .return || press.characters == "\u{3}",
              let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
              !editor.hasMarkedText() else { return .ignored }

        let modifiers = press.modifiers.intersection([.shift, .command, .control, .option])
        switch modifiers {
        case .shift:
            editor.insertText("\n", replacementRange: editor.selectedRange())
        case []:
            if press.phase == .down { sendQuestion() }
        default:
            return .ignored
        }
        return .handled
    }

    private func savedPlan(_ plan: DesktopReadingPlan) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(plan.items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.title).fontWeight(.medium)
                            Spacer(minLength: 6)
                            Text("\(item.minutes) min").foregroundStyle(palette.muted)
                        }
                        if !item.detail.isEmpty {
                            Text(item.detail).foregroundStyle(palette.muted)
                        }
                    }
                }
                if let url = plan.url(relativeTo: conversation.accountSourceBaseURL) {
                    Link("Open Reading Plan", destination: url)
                }
            }
            .font(.caption)
            .padding(.top, 6)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Label(plan.title, systemImage: "checkmark.circle")
                    .fontWeight(.medium)
                Text("\(plan.minutes) min · Saved to Reading Plans")
                    .font(.caption2)
                    .foregroundStyle(palette.muted)
            }
            .font(.caption)
        }
        .padding(8)
        .background(palette.paper, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.line).allowsHitTesting(false) }
        .accessibilityIdentifier("saved-library-reading-plan")
    }

    private func composerNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message).fixedSize(horizontal: false, vertical: true)
            if conversation.needsReadingAIConsent {
                Button("Review") { reviewSharing = true }
                    .buttonStyle(.link)
                    .disabled(conversation.savingReadingAIConsent)
            } else if case .reconnect = conversation.engineBlocker {
                SettingsLink { Text("Settings") }.buttonStyle(.link)
            }
        }
        .font(.caption)
        .foregroundStyle(palette.muted)
    }

    private var engineMenu: some View {
        let engines = conversation.availableEngines
        let canSwitch = engines.count > 1
        let showsMenu = canSwitch || conversation.isLibrary
        return Button { showEngineOptions.toggle() } label: {
            HStack(spacing: 5) {
                Text(verbatim: conversation.selectedEngine.name).font(.system(size: 11, weight: .medium))
                Image(systemName: showsMenu ? "chevron.down" : "info.circle")
                    .font(.system(size: showsMenu ? 8 : 11, weight: .medium))
            }
            .foregroundStyle(palette.muted)
            .padding(.horizontal, 5)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reading engine")
        .accessibilityValue(conversation.selectedEngine.name)
        .accessibilityIdentifier("reading-engine-selector")
        .help("Reading engine")
        .popover(isPresented: $showEngineOptions, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 8) {
                if canSwitch {
                    ForEach(engines) { engine in
                        let selected = engine == conversation.selectedEngine
                        Button {
                            conversation.selectedEngine = engine
                            showEngineOptions = false
                            focused = true
                        } label: {
                            HStack {
                                Label(engine.name, systemImage: engine.icon)
                                Spacer()
                                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                            }
                            .frame(minHeight: 22)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("reading-engine-" + engine.id)
                    }
                    Divider()
                }
                Text(sharingDetails)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if conversation.isLibrary {
                    SettingsLink { Text("Configure Reading Engines…") }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            .padding(14)
            .frame(width: 240, alignment: .leading)
        }
    }

    private var sharingDetails: LocalizedStringKey {
        guard conversation.selectedEngine == .leafhour else {
            if conversation.isLibrary {
                return "\(conversation.selectedEngine.name) can send your question and relevant library results to its model provider."
            }
            return "Uses \(conversation.selectedEngine.name) to send this passage, question and relevant earlier turns to its model provider."
        }
        return conversation.cloudScope == "library"
            ? "Leafhour can use your library and the web to answer."
            : "Leafhour can use this book to answer."
    }

    @ViewBuilder private var composerAction: some View {
        switch dictation.phase {
        case .preparing:
            iconButton("Cancel Voice Input", symbol: "xmark", prominent: true, action: dictation.cancel)
        case .recording:
            iconButton("Finish Voice Input", symbol: "stop.fill", prominent: true, action: dictation.stop)
        case .finishing:
            ProgressView().controlSize(.small).frame(width: 30, height: 30).accessibilityHidden(true)
        case .idle:
            if conversation.activeID != nil {
                iconButton("Stop", symbol: "stop.fill", prominent: true) { Task { await conversation.stop() } }
            } else if conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                iconButton("Voice Input", symbol: "mic", prominent: true) {
                    Task {
                        await dictation.start(willRecord: {
                            conversation.stopAnswerAudio()
                            pauseBookAudio()
                        }, update: { [conversation] text in
                            conversation.draft = text
                        })
                    }
                }
            } else {
                iconButton("Send", symbol: "return", prominent: true, action: sendQuestion)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(conversation.engineBlocker != nil)
                    .help("Send question (↩ or ⌘↩). New line (⇧↩).")
            }
        }
    }

    @ViewBuilder private var dictationStatus: some View {
        switch dictation.phase {
        case .idle: EmptyView()
        case .preparing: Text("Preparing microphone…").font(.caption).foregroundStyle(palette.muted)
        case .recording: Text("Listening…").font(.caption).foregroundStyle(palette.accent)
        case .finishing: Text("Transcribing…").font(.caption).foregroundStyle(palette.muted)
        }
    }

    private func iconButton(_ title: LocalizedStringKey, symbol: String, prominent: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        }
        .buttonStyle(ConversationIconStyle(palette: palette, prominent: prominent))
        .accessibilityLabel(Text(title))
        .help(Text(title))
    }

    private func displayedQuote(_ source: String) -> String {
        guard conversation.session?.book.rendersMarkdown == true else { return source }
        return MarkdownDocument(source: source).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func answerText(_ text: String, spoken: AnswerSentenceBuffer.Sentence?) -> AttributedString {
        let document = MarkdownDocument(source: text)
        var result = AttributedString(document.text)
        result.font = bookFont(16)
        for run in document.runs {
            guard let range = Range(run.range, in: document.text),
                  let start = AttributedString.Index(range.lowerBound, within: result),
                  let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            let style = run.style
            let size: CGFloat = style.heading == 0 ? 16 : 19
            var font: Font = style.code ? .system(size: 13, design: .monospaced) : bookFont(size, weight: style.bold || style.heading > 0 ? .semibold : .regular)
            if style.italic { font = font.italic() }
            result[start..<end].font = font
            if style.strikethrough { result[start..<end].strikethroughStyle = .single }
        }
        if let spoken, let range = DesktopSentenceTarget.range(in: result, displayRange: spoken.displayRange),
           String(result[range].characters).utf8.elementsEqual(spoken.text.utf8) {
            result[range].backgroundColor = palette.accent.opacity(0.14)
        }
        let trailingBreaks = result.characters.reversed().prefix(while: \.isNewline).count
        result.characters.removeLast(trailingBreaks)
        return result
    }
}

private struct ConversationIconStyle: ButtonStyle {
    let palette: ReadingPalette
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let size: CGFloat = prominent ? 30 : 26
        return configuration.label
            .font(.system(size: prominent ? 13 : 11, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(prominent && enabled ? palette.paper : palette.muted.opacity(enabled ? 1 : 0.62))
            .background {
                if prominent {
                    Circle().fill(palette.accent.opacity(enabled ? 1 : 0.1))
                }
            }
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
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

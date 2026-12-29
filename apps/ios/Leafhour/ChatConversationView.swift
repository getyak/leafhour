import SwiftUI
import UIKit
import LeafhourCore
import AVFoundation
import Observation

/// User input owns intent; the bottom marker owns position.
struct ChatScrollLayout: Equatable {
    let container: CGSize
    let insets: EdgeInsets
}

@MainActor @Observable final class ChatScrollState {
    private(set) var followsLatest = true
    private(set) var isAtLatest = false
    private(set) var browsingRevision = 0
    @ObservationIgnored private var userScrolling = false
    @ObservationIgnored private var followedAtStart = true
    @ObservationIgnored private var layoutAtStart: ChatScrollLayout?
    @ObservationIgnored private var legacyGestureActive = false
    @ObservationIgnored private var legacyWaitingForIdle = false
    @ObservationIgnored private var legacyLayout: ChatScrollLayout?
    @ObservationIgnored private var legacySettlement: Task<Void, Never>?

    func updateBottomVisibility(_ visible: Bool) { isAtLatest = visible }
    func beginBrowsing(layout: ChatScrollLayout? = nil) {
        cancelLegacySettlement(); legacyGestureActive = false
        startBrowsing(layout: layout)
    }
    private func startBrowsing(layout: ChatScrollLayout?) {
        browsingRevision += 1
        followedAtStart = followsLatest; layoutAtStart = layout
        userScrolling = true; followsLatest = false
    }
    func endBrowsing(layout: ChatScrollLayout? = nil) {
        guard userScrolling else { return }
        userScrolling = false
        let resized = layoutAtStart != layout
        if isAtLatest && (!resized || followedAtStart) { resumeFollowing() }
        layoutAtStart = nil
    }
    func resumeFollowing() {
        cancelLegacySettlement(); legacyGestureActive = false
        followsLatest = true; userScrolling = false; layoutAtStart = nil
    }
    func pauseFollowing() {
        cancelLegacySettlement(); legacyGestureActive = false
        followsLatest = false; userScrolling = false; layoutAtStart = nil
    }
    func beginLegacyBrowsing(layout: ChatScrollLayout? = nil) {
        cancelLegacySettlement()
        if !legacyGestureActive { legacyGestureActive = true; startBrowsing(layout: layout) }
    }
    func endLegacyBrowsing(layout: ChatScrollLayout? = nil) {
        guard userScrolling else { return }
        legacyGestureActive = false; legacyWaitingForIdle = true; legacyLayout = layout
        settleLegacyScroll()
    }
    func updateLegacyBottomVisibility(_ visible: Bool, layout: ChatScrollLayout? = nil) {
        updateBottomVisibility(visible); legacyLayout = layout
        if legacyWaitingForIdle { settleLegacyScroll() }
    }
    func cancelLegacyBrowsing() {
        cancelLegacySettlement(); legacyGestureActive = false; userScrolling = false; layoutAtStart = nil
    }
    private func cancelLegacySettlement() {
        legacySettlement?.cancel(); legacySettlement = nil; legacyWaitingForIdle = false
    }
    private func settleLegacyScroll() {
        legacySettlement?.cancel()
        legacySettlement = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let layout = self.legacyLayout
            self.legacyWaitingForIdle = false; self.legacySettlement = nil
            self.endBrowsing(layout: layout)
        }
    }
}

private struct ChatBottomFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private struct ChatBottomMarker: ViewModifier {
    let position: ChatScrollState
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollVisibilityChange(threshold: 0.5) { position.updateBottomVisibility($0) }
                .onDisappear { position.updateBottomVisibility(false) }
        } else {
            content.background { GeometryReader { geometry in
                Color.clear.preference(key: ChatBottomFrameKey.self, value: geometry.frame(in: .named("conversation-scroll")))
            } }
        }
    }
}

private struct ChatScrollTracking: ViewModifier {
    let position: ChatScrollState
    @State private var fallbackLayout = ChatScrollLayout(container: .zero, insets: EdgeInsets())
    @State private var fallbackBottom: CGRect = .null
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollPhaseChange { _, phase, context in
                let layout = ChatScrollLayout(container: context.geometry.containerSize, insets: context.geometry.contentInsets)
                switch phase {
                case .tracking: position.beginBrowsing(layout: layout)
                case .interacting: break
                case .idle: position.endBrowsing(layout: layout)
                default: break
                }
            }
        } else {
            content.background { GeometryReader { geometry in
                Color.clear.onAppear { fallbackLayout = ChatScrollLayout(container: geometry.size, insets: geometry.safeAreaInsets) }
                    .onChange(of: ChatScrollLayout(container: geometry.size, insets: geometry.safeAreaInsets)) { _, layout in fallbackLayout = layout }
            } }
            .onPreferenceChange(ChatBottomFrameKey.self) { frame in
                fallbackBottom = frame; updateLegacyPosition(frame, layout: fallbackLayout)
            }
            .onChange(of: fallbackLayout) { _, layout in updateLegacyPosition(fallbackBottom, layout: layout) }
            .background(ChatLegacyScrollObserver(
                begin: { position.beginLegacyBrowsing(layout: fallbackLayout) },
                end: { position.endLegacyBrowsing(layout: fallbackLayout) }))
            .onDisappear { position.cancelLegacyBrowsing() }
        }
    }
    private func updateLegacyPosition(_ frame: CGRect, layout: ChatScrollLayout) {
        guard !frame.isNull, layout.container.height > 0 else { return }
        let visibleBottom = layout.container.height - max(0, layout.insets.bottom)
        position.updateLegacyBottomVisibility(frame.maxY <= visibleBottom + 44, layout: layout)
    }
}

/// Observe the existing vertical pan on iOS 17; adding a SwiftUI drag here
/// would also recognize horizontal movement and compete with the root pager.
private struct ChatLegacyScrollObserver: UIViewRepresentable {
    let begin: () -> Void
    let end: () -> Void
    func makeUIView(context: Context) -> ObserverView { ObserverView() }
    func updateUIView(_ view: ObserverView, context: Context) {
        view.begin = begin; view.end = end; view.attach()
    }
    static func dismantleUIView(_ view: ObserverView, coordinator: ()) { view.detach() }
    final class ObserverView: UIView {
        var begin: (() -> Void)?
        var end: (() -> Void)?
        private weak var scroll: UIScrollView?
        private var browsing = false
        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        override func layoutSubviews() { super.layoutSubviews(); attach() }
        func attach() {
            var ancestor = superview
            while let view = ancestor {
                if let candidate = view as? UIScrollView {
                    guard scroll !== candidate else { return }
                    detach(); scroll = candidate
                    candidate.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
                    return
                }
                ancestor = view.superview
            }
        }
        func detach() { scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:))); scroll = nil; browsing = false }
        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            let delta = pan.translation(in: self)
            if pan.state == .changed, !browsing, abs(delta.y) > 8, abs(delta.y) > abs(delta.x) {
                browsing = true; begin?()
            }
            if [.ended, .cancelled, .failed].contains(pan.state), browsing { browsing = false; end?() }
        }
    }
}

private struct ChatScrollAnchoring: ViewModifier {
    let followsLatest: Bool
    let marginal: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(marginal ? .top : .bottom, for: .alignment)
                .defaultScrollAnchor(followsLatest ? .bottom : nil, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(followsLatest ? .bottom : .top)
        }
    }
}

private struct ChatReadingEdges: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { content.scrollEdgeEffectHidden() }
        else { content }
        #else
        content
        #endif
    }
}

/// Configure only the owning history scroll view. Short conversations have no
/// empty drag range, and long conversations stop at their first/last message.
private struct ChatHistoryScrollBoundary: UIViewRepresentable {
    func makeUIView(context: Context) -> BoundaryView { BoundaryView() }
    func updateUIView(_ view: BoundaryView, context: Context) { view.attach() }
    final class BoundaryView: UIView {
        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        override func layoutSubviews() { super.layoutSubviews(); attach() }
        func attach() {
            var ancestor = superview
            while let view = ancestor {
                if let history = view as? UIScrollView {
                    history.bounces = false
                    history.alwaysBounceVertical = false
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

private struct ChatTargetFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { let next = nextValue(); if !next.isNull { value = next } }
}

/// One conversation surface serves both global Chat and an anchored selection.
private struct ChatAnswerSpeechSnapshot: Equatable {
    let turnID: String
    let text: String
    let isFinal: Bool
}

struct ChatConversationView: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var tools: ReaderCloudTools
    let cloud: CloudLibraryClient?
    var title = L("旁注")
    let bookTitle: String
    let source: String
    var sourceChapter = ""
    var canRemoveSource = false
    var sourceLabel = L("引用的原文")
    var localOnly = false
    var isLibraryConversation = false
    var isMarginalNote = false
    var startsAtLatest = false
    var readingGuide: ReadingGuideController? = nil
    var targetTurnID: String? = nil
    var onTargetDisplayed: ((String) -> Void)? = nil
    var onGuideFollowUp: ((ChatFollowUp) async -> Void)? = nil
    var onSignIn: (() -> Void)? = nil
    var onComposerFocusChange: ((Bool) -> Void)? = nil
    var sourceBook: LocalBook? = nil
    var reflectionBook: CloudShelfBook? = nil
    var onOpenSource: ((Int, ReadingAnchor, String) -> Void)? = nil
    var expandedSourcesTurnID: String? = nil
    var librarySourceAction: ((ChatAnswerSource) -> ChatAnswerSourceAction?)? = nil
    var autoLoad = true
    let load: () async -> Void
    let send: () async -> Void
    @State private var targetPlaced = false
    @State private var initialExchangePlaced = false
    @State private var historySize = CGSize.zero
    @State private var targetFrame = CGRect.null
    @State private var composerAwake = true
    @State private var didLoad = false
    @State private var sourceExpanded = false
    @State private var referenceExpanded = false
    @State private var voiceRecoveryExpanded = false
    @State private var speech = ChatSpeechRecorder()
    @State private var answerSpeech = ChatAnswerSpeech()
    @State private var sendingVoice = false
    @State private var scrollPosition = ChatScrollState()
    @State private var latestRequest = UUID()
    @State private var expandedQuestions = Set<String>()
    @State private var placedMarginalReply: String?
    @State private var selectingMessages = false
    @State private var selectedMessages = Set<String>()
    @State private var shareSelection: ChatShareSelection?
    @State private var messageNotice: String?
    @State private var focused = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorSchemeContrast) private var contrast
    private var shortHeight: Bool { verticalSizeClass == .compact }
    private var composerPrompt: String { isLibraryConversation ? L("和松鼠聊聊…") : L("写下此刻的问题") }
    private var composerLineLimit: Int {
        guard shortHeight else { return textSize.isAccessibilitySize ? 3 : 6 }
        return focused || sourceExpanded || referenceExpanded ? 1 : 3
    }
    private var canAsk: Bool {
        !localOnly && !sendingVoice && !tools.loading && !tools.generating && !tools.sendingFollowUp && tools.retry == nil && tools.canSubmitVoice && tools.conversationAvailable && !tools.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var speakingSnapshot: ChatAnswerSpeechSnapshot? {
        guard let id = answerSpeech.turnID, let turn = tools.turns.last(where: { $0.id == id }) else { return nil }
        return answerSpeechSnapshot(for: turn)
    }

    private func answerSpeechSnapshot(for turn: ReaderConversationTurn) -> ChatAnswerSpeechSnapshot? {
        if turn.status == "completed", let text = turn.answer, !text.isEmpty {
            return ChatAnswerSpeechSnapshot(turnID: turn.id, text: text, isFinal: true)
        }
        guard turn.id == activeTurnID, turn.status == "running", tools.generating || tools.loading else { return nil }
        return ChatAnswerSpeechSnapshot(turnID: turn.id, text: tools.responseText, isFinal: false)
    }

    private func speakAnswer(_ turn: ReaderConversationTurn) {
        if answerSpeech.turnID == turn.id { answerSpeech.stop(); return }
        guard !speech.isActive, !sendingVoice, let snapshot = answerSpeechSnapshot(for: turn) else { return }
        answerSpeech.onError = { showNotice(L("回答暂时无法播放。")) }
        answerSpeech.start(turnID: snapshot.turnID, text: snapshot.text, final: snapshot.isFinal)
    }

    var body: some View {
        let _ = interfaceLocale
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let readingGuide {
                        ReaderReadingGuideContent(controller: readingGuide, canSend: !tools.generating && !tools.loading && !tools.sendingFollowUp && tools.retry == nil, onFollowUp: { item in
                            scrollPosition.resumeFollowing()
                            await onGuideFollowUp?(item)
                        }).id("reading-guide-top")
                        Divider()
                    }
                    if tools.turns.count > 2 {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(tools.turns.dropLast(2)) { turn in conversationTurn(turn) }
                        }
                    }
                    // A long live exchange must not become the lazy stack's row
                    // height estimate. Measure it outside older, lazy history.
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(tools.turns.suffix(2)) { turn in conversationTurn(turn) }
                        status
                        Color.clear.frame(height: 1).modifier(ChatBottomMarker(position: scrollPosition)).id("chat-bottom")
                    }
                }.frame(maxWidth: isMarginalNote ? 600 : 680).padding(.horizontal, 20).padding(.vertical, isMarginalNote ? 12 : 20).frame(maxWidth: .infinity)
                    .background(ChatHistoryScrollBoundary())
            }.modifier(ChatReadingEdges()).accessibilityIdentifier("reader-conversation-history")
                .coordinateSpace(name: "conversation-scroll")
                .background { GeometryReader { geometry in
                    Color.clear.onAppear { historySize = geometry.size }.onChange(of: geometry.size) { _, size in historySize = size }
                } }
                .onPreferenceChange(ChatTargetFrameKey.self) { frame in targetFrame = frame; acknowledgeVisibleTarget() }
                .onChange(of: historySize) { _, _ in acknowledgeVisibleTarget() }
                .onChange(of: tools.quickQuestionStatus) { _, _ in acknowledgeVisibleTarget() }
                .onChange(of: didLoad) { _, ready in if ready { if targetTurnID != nil { placeTarget(proxy) } else { placeInitialExchange(proxy) } } }
                .onChange(of: tools.turns.count) { _, _ in placeTarget(proxy); placeInitialExchange(proxy) }
                .modifier(ChatScrollTracking(position: scrollPosition))
                .modifier(ChatScrollAnchoring(followsLatest: scrollPosition.followsLatest, marginal: isMarginalNote))
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) { if selectingMessages { selectionBar } else { composer } }
                .onChange(of: latestRequest) { _, _ in scroll(proxy) }
                .onChange(of: tools.turns.last?.id) { _, _ in
                    if !placeRunningMarginalExchange(proxy), !placeCompletedMarginalReply(proxy), scrollPosition.followsLatest { scroll(proxy) }
                }
                .onChange(of: tools.turns.last?.status) { _, _ in
                    if !placeRunningMarginalExchange(proxy), !placeCompletedMarginalReply(proxy), scrollPosition.followsLatest { scroll(proxy) }
                }
                .onChange(of: tools.generating) { _, value in if value && !placeRunningMarginalExchange(proxy) && scrollPosition.followsLatest { scroll(proxy) } }
                .onChange(of: tools.responseText) { _, value in
                    // Follow only from the bottom. Reading or selecting an earlier
                    // answer must not be interrupted by each incoming text delta.
                    if isMarginalNote, !value.isEmpty, let id = activeTurnID, placedMarginalReply != id {
                        placedMarginalReply = id
                        if scrollPosition.followsLatest { scrollPosition.pauseFollowing(); scrollToExchange(id, proxy: proxy) }
                    } else if scrollPosition.followsLatest { scroll(proxy, animated: false) }
                }
                .onChange(of: focused) { _, value in
                    onComposerFocusChange?(value)
                    if value && shortHeight { sourceExpanded = false; referenceExpanded = false }
                    if value && scrollPosition.followsLatest { scroll(proxy) }
                }
                .task {
                    await Task.yield()
                    if targetTurnID != nil { placeTarget(proxy) }
                    else if readingGuide != nil && tools.turns.isEmpty {
                        scrollPosition.pauseFollowing(); proxy.scrollTo("reading-guide-top", anchor: .top)
                    } else if !tools.turns.isEmpty {
                        placeInitialExchange(proxy)
                        // Keep the latest question together with the start of its answer.
                    } else if startsAtLatest {
                        scrollPosition.resumeFollowing(); scroll(proxy, animated: false)
                    } else if !placeCompletedMarginalReply(proxy), scrollPosition.followsLatest { scroll(proxy, animated: false) }
                }
        }.background(Color(uiColor: .systemBackground))
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .task {
                if autoLoad { await reload() }
                else { didLoad = true; if !tools.turns.isEmpty { composerAwake = false } }
            }
            .sheet(item: $shareSelection) { selection in ChatSharePanel(selection: selection) }
            .sensoryFeedback(.selection, trigger: tools.reactionRevision)
            .overlay(alignment: .top) {
                if let messageNotice { Text(messageNotice).font(.caption).padding(.horizontal, 14).padding(.vertical, 9).background(.regularMaterial, in: Capsule()).padding(.top, 8).allowsHitTesting(false).accessibilityIdentifier("chat-message-notice") }
            }
            .onChange(of: sourceExpanded) { _, expanded in if expanded && shortHeight { focused = false } }
            .onChange(of: referenceExpanded) { _, expanded in if expanded && shortHeight { focused = false } }
            .onChange(of: verticalSizeClass) { _, value in
                if value == .compact && focused { sourceExpanded = false; referenceExpanded = false }
            }
            .onChange(of: speakingSnapshot) { _, snapshot in
                if let snapshot {
                    answerSpeech.receive(turnID: snapshot.turnID, text: snapshot.text, final: snapshot.isFinal)
                } else { answerSpeech.stop() }
            }
            .onChange(of: tools.answerAudioStopRevision) { _, _ in answerSpeech.stop() }
            .onChange(of: tools.captureOwnerID) { _, _ in answerSpeech.stop() }
            .onChange(of: sourceBook?.sourceVersion) { _, _ in answerSpeech.stop() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { answerSpeech.stop() }
                if phase != .active && speech.recording { Task { await captureVoice(sendAfter: false) } }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active, didLoad, !localOnly, tools.canRefreshConversationReceipt else { return }
                await load()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
                let kind = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if kind == AVAudioSession.InterruptionType.began.rawValue {
                    answerSpeech.stop()
                    if speech.recording { Task { await captureVoice(sendAfter: false) } }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange)) { _ in
                if speech.needsCaptureRecovery { Task { await captureVoice(sendAfter: false) } }
            }
            .onDisappear {
                focused = false
                onComposerFocusChange?(false)
                if speech.isActive { tools.question = speech.cancel() }
                answerSpeech.stop()
                answerSpeech.onError = nil
            }
    }
    private func conversationTurn(_ turn: ReaderConversationTurn) -> some View {
        ChatTurnView(turn: turn, isQuickTarget: turn.id == targetTurnID,
            responseText: turn.id == activeTurnID ? tools.responseText : "",
            responding: turn.id == activeTurnID && turn.status == "running" && (tools.generating || tools.loading),
            responseStatus: tools.responseStatus,
            error: turn.id == failedTurnID ? tools.error : nil,
            retry: retryAction(for: turn),
            answerSpeaking: answerSpeech.turnID == turn.id,
            toggleAnswerSpeech: !selectingMessages && !speech.isActive && !sendingVoice && answerSpeechSnapshot(for: turn) != nil
                ? { speakAnswer(turn) } : nil,
            followUpsEnabled: !localOnly && tools.canSendFollowUps && !speech.isActive && !sendingVoice && !selectingMessages,
            onFollowUp: { item in
                guard !speech.isActive, !sendingVoice, !selectingMessages else { return }
                scrollPosition.resumeFollowing(); focused = false; composerAwake = false
                Task { await tools.sendFollowUp(item, parent: turn, cloud: cloud) }
            },
            resolveImage: { try await tools.generatedImageData($0, cloud: cloud) }, imageOwnerID: tools.captureOwnerID,
            resolveVoice: { try await tools.voiceURL($0, cloud: cloud) }, playbackAllowed: !speech.isActive,
            onReference: { role in tools.referenceMessage(turn, role: role); referenceExpanded = false; composerAwake = true; focused = true },
            onLike: { role in tools.toggleMessageLike(turnID: turn.id, role: role) },
            isLiked: { role in tools.isMessageLiked(turnID: turn.id, role: role) },
            reaction: { role in tools.messageReaction(turnID: turn.id, role: role) },
            onReact: { role, emoji in
                tools.setMessageReaction(turnID: turn.id, role: role, emoji: emoji)
                showNotice(tools.messageReaction(turnID: turn.id, role: role) == nil ? L("已取消标记") : L("已标记 · 下次发送时松鼠会看到"))
            },
            selecting: selectingMessages,
            isSelected: { role in selectedMessages.contains(turn.id + ":" + role) },
            onSelect: { role in
                selectingMessages = true; focused = false
                let key = turn.id + ":" + role
                if selectedMessages.contains(key) { selectedMessages.remove(key) } else { selectedMessages.insert(key) }
            },
            onShare: { role in presentShare(ids: [turn.id + ":" + role]) },
            sourceBook: sourceBook, reflectionBook: reflectionBook, onOpenSource: onOpenSource, accountSourceBaseURL: cloud?.baseURL,
            expandSources: turn.id == expandedSourcesTurnID, librarySourceAction: librarySourceAction,
            questionExpanded: Binding(get: { expandedQuestions.contains(turn.id) }, set: { expanded in
                if expanded { scrollPosition.pauseFollowing(); expandedQuestions.insert(turn.id) } else { expandedQuestions.remove(turn.id) }
            }))
            .id(turn.id)
    }
    private func retryAction(for turn: ReaderConversationTurn) -> (() -> Void)? {
        if tools.retry?.id == turn.id { return { retryRequest() } }
        if turn.status != "completed", tools.quickVoiceOutbox.contains(where: { $0.id == turn.id }) {
            return { Task { await tools.sendQueuedVoice(turn.id, cloud: cloud) } }
        }
        return nil
    }
    private var chosenMessages: [ChatShareMessage] { ChatShareMessage.ordered(tools.turns).filter { selectedMessages.contains($0.id) } }
    private var selectionBar: some View {
        VStack(spacing: 8) {
            HStack {
                Button(L("取消")) { selectingMessages = false; selectedMessages.removeAll() }.frame(minHeight: 44)
                Spacer()
                Text(L("已选 \(chosenMessages.count) 条")).font(.subheadline)
                Spacer()
                Button(L("全选")) { selectedMessages = Set(ChatShareMessage.ordered(tools.turns).map(\.id)) }.frame(minHeight: 44)
            }
            HStack(spacing: 16) {
                Button { UIPasteboard.general.string = chosenMessages.map(\.attributedText).joined(separator: "\n\n"); showNotice(L("已复制所选消息")) } label: { Label(L("复制"), systemImage: "doc.on.doc").frame(maxWidth: .infinity).frame(minHeight: 44) }
                Button { presentShare(ids: selectedMessages) } label: { Label(L("分享 / 转发"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).frame(minHeight: 44) }
            }.buttonStyle(.bordered).disabled(chosenMessages.isEmpty)
        }.padding(.horizontal, 20).padding(.bottom, 8).background(.bar)
    }
    private func presentShare(ids: Set<String>) {
        let all = ChatShareMessage.ordered(tools.turns), chosen = all.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        var before: String?, after: String?
        if chosen.count == 1, let index = all.firstIndex(where: { $0.id == chosen[0].id }) {
            if index > 0 { before = all[index - 1].contextExcerpt(fromEnd: true) }
            if index + 1 < all.count { after = all[index + 1].contextExcerpt(fromEnd: false) }
        }
        shareSelection = ChatShareSelection(title: bookTitle.isEmpty ? L("和松鼠的一段对话") : bookTitle, messages: chosen, before: before, after: after)
    }
    private func showNotice(_ text: String) {
        messageNotice = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if messageNotice == text { messageNotice = nil }
        }
    }
    private func reload() async {
        await load()
        if !Task.isCancelled { didLoad = true; if !tools.turns.isEmpty { composerAwake = false } }
    }
    private var composerIsCompact: Bool {
        !composerAwake && !focused && !tools.turns.isEmpty && tools.question.isEmpty && tools.pendingVoice == nil && tools.pendingMessageReference == nil && !speech.isActive && speech.error == nil && (tools.retry == nil || tools.generating || (tools.loading && tools.turns.last?.status == "running")) && tools.error == nil && tools.draftError == nil && !sendingVoice
    }
    private func submit() async {
        guard canAsk else { return }
        scrollPosition.resumeFollowing()
        focused = false; composerAwake = false
        await send()
    }
    private var activeTurnID: String? { tools.retry?.id ?? tools.turns.last?.id }
    private var failedTurnID: String? {
        if let retry = tools.retry, tools.turns.contains(where: { $0.id == retry.id }) { return retry.id }
        guard let last = tools.turns.last, last.status != "completed" else { return nil }
        return last.id
    }
    private func retryRequest() {
        guard let retry = tools.retry else { return }
        if answerSpeech.turnID == retry.id { answerSpeech.stop() }
        Task { await tools.perform(retry, cloud: cloud) }
    }
    private func acknowledgeVisibleTarget() {
        guard let targetTurnID, !targetFrame.isNull, historySize.height > 0,
              targetFrame.intersects(CGRect(origin: .zero, size: historySize)),
              tools.turns.contains(where: { $0.id == targetTurnID && $0.status == "completed" && $0.answer?.isEmpty == false }) else { return }
        onTargetDisplayed?(targetTurnID)
    }
    private func placeInitialExchange(_ proxy: ScrollViewProxy) {
        guard didLoad, targetTurnID == nil, !initialExchangePlaced,
              scrollPosition.browsingRevision == 0 else { return }
        initialExchangePlaced = true
        guard let last = tools.turns.last else { return }
        placedMarginalReply = last.id
        scrollPosition.pauseFollowing()
        Task { @MainActor in
            await Task.yield()
            guard scrollPosition.browsingRevision == 0, targetTurnID == nil,
                  tools.turns.last?.id == last.id else { return }
            proxy.scrollTo(last.id, anchor: .top)
        }
    }
    private func placeTarget(_ proxy: ScrollViewProxy) {
        guard !targetPlaced, let targetTurnID, tools.turns.contains(where: { $0.id == targetTurnID }) else { return }
        targetPlaced = true; placedMarginalReply = targetTurnID; scrollPosition.pauseFollowing()
        proxy.scrollTo(targetTurnID, anchor: .top)
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo("chat-reply-" + targetTurnID, anchor: .top)
        }
    }
    private func scroll(_ proxy: ScrollViewProxy, animated: Bool = true) {
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.2) : nil) { proxy.scrollTo("chat-bottom", anchor: .bottom) }
    }
    private func scrollToReply(_ id: String, proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("chat-reply-" + id, anchor: .top) }
    }
    private func scrollToExchange(_ id: String, proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
    }
    private func placeRunningMarginalExchange(_ proxy: ScrollViewProxy) -> Bool {
        guard isMarginalNote, scrollPosition.followsLatest, let last = tools.turns.last, last.status == "running" else { return false }
        placedMarginalReply = last.id
        scrollPosition.pauseFollowing()
        scrollToExchange(last.id, proxy: proxy)
        return true
    }
    private func placeCompletedMarginalReply(_ proxy: ScrollViewProxy) -> Bool {
        guard isMarginalNote, scrollPosition.followsLatest, let last = tools.turns.last,
              last.status == "completed", placedMarginalReply != last.id else { return false }
        placedMarginalReply = last.id
        scrollPosition.pauseFollowing()
        scrollToExchange(last.id, proxy: proxy)
        return true
    }
    private var showsLatest: Bool {
        !scrollPosition.followsLatest && !tools.turns.isEmpty
            && (!composerIsCompact || !scrollPosition.isAtLatest)
    }
    private func returnToLatest() { scrollPosition.resumeFollowing(); latestRequest = UUID() }
    private func latestButton(compact: Bool) -> some View {
        Button(action: returnToLatest) {
            Group {
                if compact { Image(systemName: "arrow.down").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44) }
                else { Label(L("回到最新"), systemImage: "arrow.down").font(.subheadline).lineLimit(1).frame(minHeight: 48) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
            .accessibilityLabel(L("回到最新")).accessibilityHint(L("返回对话底部，继续跟随回答"))
            .accessibilityIdentifier("chat-latest")
    }
    private var context: some View {
        HStack(alignment: .top, spacing: 6) {
            DisclosureGroup(isExpanded: $sourceExpanded) {
                ScrollView {
                    if shortHeight {
                        Text([bookTitle, sourceChapter, tools.chatContext?.sourceLabel ?? sourceLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption2).foregroundStyle(Color.primary.opacity(0.64)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(source).font(.subheadline).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }.frame(maxHeight: 140)
            } label: {
                if shortHeight {
                    HStack(spacing: 6) {
                        Image(systemName: "text.quote").foregroundStyle(Color.leafInk)
                        Text(tools.chatContext?.selection?.origin == "translation" ? L("译文") : L("原文")).foregroundStyle(Color.leafInk).fixedSize()
                        Text(sourceExpanded ? L("完整引用") : source).lineLimit(1)
                    }.font(.caption2).frame(minHeight: 44).contentShape(Rectangle())
                } else {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "text.quote").foregroundStyle(Color.leafInk).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        if !sourceExpanded { Text(source).font(.subheadline).foregroundStyle(.primary).lineLimit(1) }
                        HStack(spacing: 6) {
                            Text([bookTitle, sourceChapter].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                            if let context = tools.chatContext, context.quoteParts != nil { Text(context.sourceLabel).fixedSize() }
                            else if tools.chatContext?.selection?.origin == "translation" { Text(L("译文 · 随附原文")).fixedSize() }
                        }.font(.caption2).foregroundStyle(Color.primary.opacity(0.64))
                    }
                }
                }
            }.tint(Color.leafInk)
                .font(shortHeight ? .caption2 : .body)
            if (canRemoveSource || tools.chatContext?.selection != nil) && !tools.chatQuoteRemoved {
            Button { tools.removeChatSelection(); sourceExpanded = false } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.64)).accessibilityLabel(L("移除本次引用"))
                .accessibilityIdentifier("chat-remove-source").disabled(tools.generating || tools.loading || tools.retry != nil)
            }
        }.padding(.horizontal, 8).padding(.vertical, shortHeight ? 0 : 4)
            .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.22)).frame(width: 1).padding(.vertical, 6) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("chat-source-context")
    }
    @ViewBuilder private var voiceRecovery: some View {
        let pending = tools.pendingQuickRecording
        let drafts = unsentVoiceDrafts(excluding: pending?.recording.id.uuidString.lowercased())
        let count = drafts.count + (pending == nil ? 0 : 1)
        Group {
            if !isMarginalNote {
                voiceRecoveryDetails(drafts, pending: pending)
            } else if count > 0 {
                let title = L("未发送语音（\(count)）")
                VStack(alignment: .leading, spacing: 4) {
                    Button { voiceRecoveryExpanded.toggle() } label: {
                        HStack(spacing: 8) {
                            Label(title, systemImage: "waveform")
                            Spacer(minLength: 8)
                            Image(systemName: voiceRecoveryExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(title)
                        .accessibilityValue(voiceRecoveryExpanded ? L("已展开") : L("已收起"))
                        .accessibilityIdentifier("chat-unsent-voice")
                    if voiceRecoveryExpanded {
                        voiceRecoveryDetails(drafts, pending: pending)
                    }
                }
            }
        }.onChange(of: count) { _, newCount in
            if newCount == 0 { voiceRecoveryExpanded = false }
        }
    }

    @ViewBuilder private func voiceRecoveryDetails(_ drafts: [ReaderQuickVoiceDraft], pending: ReaderPendingQuickRecording?) -> some View {
        ForEach(drafts, id: \.id) { draft in
            outgoingVoice(draft, status: outgoingVoiceStatus(draft))
        }
        if let pending { pendingVoiceRecovery(pending) }
    }

    private func unsentVoiceDrafts(excluding pendingID: String?) -> [ReaderQuickVoiceDraft] {
        // A draft write can fail after retaining the original. In that case its
        // staged capture still owns the retry/export actions.
        var drafts = tools.queuedVoiceMessages.filter { $0.id != pendingID }
        // The retained draft still owns the retry after a definitive send
        // rejection clears the request, even if a failed turn is visible.
        if let retained = tools.quickVoiceDraft, retained.id != pendingID,
           !drafts.contains(where: { $0.id == retained.id }) {
            drafts.append(retained)
        }
        return drafts
    }

    private func outgoingVoiceStatus(_ draft: ReaderQuickVoiceDraft) -> String {
        if draft.transcription?.canSend == false { return L("识别未完成，未发送") }
        if draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("未识别到内容，未发送") }
        if tools.retry?.id == draft.id { return L("回复未完成") }
        return draft.sendAfterRetention == true && tools.error == nil ? L("等待发送…") : L("未发送")
    }

    private func pendingVoiceRecovery(_ pending: ReaderPendingQuickRecording) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !pending.recording.transcript.isEmpty { Text(pending.recording.transcript).font(.footnote).textSelection(.enabled) }
            HStack {
                Text(L("未发送")).font(.caption).foregroundStyle(.secondary)
                Button(L("重试")) { Task { await tools.retryQuickRecording(cloud: cloud) } }.disabled(tools.quickSubmitting)
                Spacer()
                ShareLink(item: pending.recording.url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel(L("导出原录音"))
            }.frame(minHeight: 44)
        }.accessibilityIdentifier("quick-recording-recovery")
    }

    @ViewBuilder private var status: some View {
        voiceRecovery

        if tools.generating && tools.turns.isEmpty { ProgressView(tools.responseStatus ?? L("正在回答…")).font(.caption).accessibilityIdentifier("chat-generating") }
        else if tools.turns.isEmpty && (tools.loading || !didLoad) { ProgressView(L("正在读取对话…")).font(.caption) }
        else if tools.turns.isEmpty && tools.error == nil {
            Text(isLibraryConversation ? L("书里的一句话，或此刻的一个念头。") : localOnly ? L("登录后可以继续提问，输入的文字会保留。") : L("想聊聊这段里的什么？"))
                .font(.subheadline).foregroundStyle(Color.primary.opacity(0.64)).padding(.vertical, 12)
                .accessibilityIdentifier(isLibraryConversation ? "chat-companion-greeting" : "reader-conversation-greeting")
        }
        if isLibraryConversation && localOnly {
            Button(L("登录后继续聊"), systemImage: "person.crop.circle") { onSignIn?() }.frame(minHeight: 44)
        } else if !localOnly && didLoad && !tools.loading && !tools.conversationAvailable && tools.error == nil {
            Button(L("重新连接")) { Task { await reload() } }.font(.subheadline).frame(minHeight: 44)
        }
        if let error = tools.error, failedTurnID == nil, !tools.generating {
            VStack(alignment: .leading, spacing: 4) {
                Text(error).font(.caption).foregroundStyle(Color.primary.opacity(0.64)).textSelection(.enabled)
                if tools.retry == nil { Button(L("重试")) { Task { await reload() } }.font(.subheadline).frame(minHeight: 44).disabled(tools.loading) }
            }.accessibilityIdentifier("reader-conversation-error")
        }
        if !isLibraryConversation && tools.retry != nil && !tools.turns.contains(where: { $0.id == tools.retry?.id }) && !tools.queuedVoiceMessages.contains(where: { $0.id == tools.retry?.id }) && !tools.generating {
            Button(L("重试"), systemImage: "arrow.clockwise") { retryRequest() }
                .font(.subheadline).frame(minHeight: 44).disabled(tools.loading)
        }
        if let error = tools.draftError {
            Text(error).font(.footnote).foregroundStyle(Color.primary.opacity(0.64))
            Button(L("重试保存与恢复草稿"), systemImage: "arrow.clockwise") { Task { await tools.retryConversationDraftSave(); await reload() } }.frame(minHeight: 44)
        }
    }
    private func outgoingVoice(_ draft: ReaderQuickVoiceDraft, status: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ChatVoiceMessageView(voice: draft.voice, resolve: { try await tools.voiceURL(draft.voice, cloud: cloud) }, playbackAllowed: !speech.isActive)
            if !draft.text.isEmpty { Text(draft.text).font(.subheadline).textSelection(.enabled) }
            HStack(spacing: 12) {
                Text(status).font(.caption).foregroundStyle(.secondary)
                if draft.transcription?.permitsTranscriptionRetry == false {
                    Text(L("实时转写未完成，原录音已保留。")).font(.caption).foregroundStyle(.secondary)
                } else if draft.transcription?.canSend == false || ([L("未发送"), L("回复未完成")].contains(status) && !draft.text.isEmpty) {
                    Button(L("重试")) {
                        if tools.retry?.id == draft.id { retryRequest() }
                        else { Task { await tools.sendQueuedVoice(draft.id, cloud: cloud) } }
                    }
                        .font(.caption).frame(minHeight: 44).disabled(tools.generating || tools.quickSubmitting)
                }
            }
        }.padding(.vertical, 8).accessibilityIdentifier("chat-outgoing-voice-" + draft.id)
    }
    @ViewBuilder private var composer: some View {
        if composerIsCompact {
            HStack(spacing: 12) {
                Button {
                    composerAwake = true; focused = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.pencil").font(.subheadline)
                        Text(L("继续问…")).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 0)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.64)).accessibilityIdentifier("chat-wake-composer")
                if showsLatest { latestButton(compact: true) }
                if tools.generating {
                    Button { Task { await tools.cancelConversation(cloud: cloud) } } label: {
                        Image(systemName: "stop.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L("停止回答")).accessibilityIdentifier("reader-question-send")
                }
            }.frame(maxWidth: 680).padding(.horizontal, 24).frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemBackground))
        } else { expandedComposer }
    }
    private var hasSourceContext: Bool {
        !source.isEmpty && !tools.chatQuoteRemoved && (canRemoveSource || tools.chatContext?.selection != nil)
    }
    private var canUpdateContext: Bool { tools.canUpdateChatContext && tools.pendingMessageReference == nil }
    private var hasComposerAttachments: Bool {
        hasSourceContext || tools.pendingMessageReference != nil || tools.pendingVoice != nil || canUpdateContext
    }
    private var compactAttachmentButton: some View {
        Button {
            focused = false
            sourceExpanded = hasSourceContext
            referenceExpanded = tools.pendingMessageReference != nil
        } label: {
            Image(systemName: "paperclip").font(.system(size: 18))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
            .accessibilityLabel(L("查看本次引用与附件"))
            .accessibilityHint(L("收起键盘，查看或移除已附加的内容；保留草稿"))
            .accessibilityIdentifier("chat-inspect-attachments")
    }
    private var attachmentLayout: AnyLayout {
        shortHeight ? AnyLayout(HStackLayout(alignment: .top, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
    }
    private func pendingReference(_ reference: ReaderMessageReference) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if shortHeight {
                    DisclosureGroup(isExpanded: $referenceExpanded) {
                        ScrollView {
                            Text(reference.text).font(.subheadline).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 140)
                    } label: {
                        Text(L("回复 ") + reference.authorLabel).font(.caption2).lineLimit(1).frame(minHeight: 44).contentShape(Rectangle())
                    }.font(.caption2)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                if isMarginalNote {
                    Image(systemName: "arrowshape.turn.up.left").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel(L("回复 ") + reference.authorLabel)
                } else { Text(L("回复 ") + reference.authorLabel).font(.caption2).foregroundStyle(Color.primary.opacity(0.64)) }
                        Text(reference.text).font(.subheadline).lineLimit(2)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { tools.pendingMessageReference = nil; referenceExpanded = false } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L("移除消息引用"))
        }.padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(Color.leafInk.opacity(0.4)).frame(width: 2) }
            .accessibilityIdentifier("chat-message-reference")
    }
    private var expandedComposer: some View {
        VStack(alignment: .leading, spacing: shortHeight ? 2 : 6) {
            if isLibraryConversation && !localOnly && !tools.loading && !tools.generating && !speech.isActive, let retry = tools.retry {
                Button(retry.preparing == true ? L("重试") : L("重试查看本次结果"), systemImage: "arrow.clockwise") { retryRequest() }
                    .font(.subheadline).frame(minHeight: 44).disabled(sendingVoice)
                    .accessibilityIdentifier("chat-retry-pending-send")
            }
            if hasComposerAttachments && !(shortHeight && focused) {
                attachmentLayout {
                    if hasSourceContext { context.frame(maxWidth: .infinity, alignment: .leading) }
                    if let reference = tools.pendingMessageReference { pendingReference(reference).frame(maxWidth: .infinity, alignment: .leading) }
                    if canUpdateContext {
                        Button(L("引用刚才选的文字"), systemImage: "text.quote") { tools.updateChatContext(); sourceExpanded = false }
                            .font(shortHeight ? .caption2 : .caption).lineLimit(1).frame(minHeight: 44)
                    }
                    if let voice = tools.pendingVoice {
                        HStack(spacing: 8) {
                            Label(L("语音 · \(max(1, voice.durationMs / 1000)) 秒"), systemImage: "waveform")
                                .font(shortHeight ? .caption2 : .caption).lineLimit(1)
                            Spacer(minLength: 0)
                            Button(L("移除语音"), systemImage: "xmark.circle.fill") { tools.pendingVoice = nil }
                                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(tools.generating || sendingVoice)
                            if !tools.canSubmitVoice && tools.canRetryVoiceTranscription {
                                Button(L("重试识别")) {
                                    Task {
                                        sendingVoice = true; defer { sendingVoice = false }
                                        do { try await tools.retryPendingVoiceTranscription(cloud: cloud); speech.error = nil }
                                        catch { speech.error = error.localizedDescription }
                                    }
                                }.font(.caption).disabled(sendingVoice)
                            }
                        }.foregroundStyle(Color.primary.opacity(0.64)).padding(.horizontal, shortHeight ? 0 : 12)
                    }
                }
            }
            if showsLatest && !shortHeight { HStack { Spacer(minLength: 0); latestButton(compact: false) } }
            if speech.isActive {
                VoiceCaptureBar(phase: speech.preparing ? .preparing : speech.finishing ? .finishing : .recording,
                                transcript: speech.transcript, startedAt: speech.startedAt,
                                cancellationArmed: false, paper: Color(uiColor: .systemBackground), releaseToSend: false,
                                inputLevel: speech.inputLevel, liveTranscribing: speech.liveTranscribing, recognitionNotice: speech.error,
                                onCancel: { tools.question = speech.cancel() },
                                onSend: { Task { await captureVoice(sendAfter: true) } })
            } else {
                HStack(alignment: .bottom, spacing: 4) {
                    if shortHeight && focused && hasComposerAttachments {
                        compactAttachmentButton
                    } else {
                    Button {
                        focused = false
                        let ownerID = tools.captureOwnerID
                        Task { await speech.start(draft: tools.question, contextualStrings: [], cloud: cloud, ownerID: ownerID) { tools.question = $0 } }
                    } label: {
                        Image(systemName: "mic.fill").font(.system(size: 17, weight: .medium))
                            .frame(width: 44, height: 44).contentShape(Rectangle()).foregroundStyle(Color.secondary)
                    }.buttonStyle(.plain).disabled(localOnly || tools.loading || tools.generating || tools.retry != nil || tools.pendingVoice != nil || sendingVoice)
                        .accessibilityLabel(L("语音输入")).accessibilityIdentifier("chat-microphone")
                    }
                    if focused {
                        Button { focused = false } label: {
                            Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 18)).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.64)).accessibilityLabel(L("收起键盘"))
                            .accessibilityIdentifier("chat-dismiss-keyboard")
                    } else if shortHeight && showsLatest {
                        latestButton(compact: true)
                    }
                    ChatComposerInput(
                        text: $tools.question, focused: $focused,
                        prompt: composerPrompt,
                        lineLimit: composerLineLimit
                    ) { Task { await submit() } }
                        .accessibilityAction(named: Text(L("收起键盘"))) { focused = false }
                        .overlay(alignment: .leading) {
                            if tools.question.isEmpty {
                                Text(composerPrompt).font(.body).foregroundStyle(.secondary).lineLimit(1)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .disabled(sendingVoice)
                        .layoutPriority(1)
                    sendControl
                }.padding(.horizontal, 4).padding(.vertical, 4)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .strokeBorder(focused ? Color.leafInk : Color.primary.opacity(contrast == .increased ? 0.55 : 0.14),
                                          lineWidth: contrast == .increased ? 2 : focused ? 1 : 0.5)
                            .allowsHitTesting(false)
                    }
            }
            if !speech.isActive, let error = speech.error { Text(error).font(.caption).foregroundStyle(Color.primary.opacity(0.64)).padding(.horizontal, 8) }
        }.frame(maxWidth: 680).padding(.horizontal, 16).padding(.vertical, shortHeight ? 2 : 10).frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemBackground))
            .background { GeometryReader { geometry in Color.clear.preference(key: CompanionComposerHeightKey.self, value: geometry.size.height) } }
    }
    private var sendControl: some View {
        let enabled = (canAsk || tools.generating) && !sendingVoice
        return Button {
            Task {
                if tools.generating { await tools.cancelConversation(cloud: cloud) }
                else { await submit() }
            }
        } label: {
            Group {
                if sendingVoice { ProgressView() }
                else {
                    Image(systemName: tools.generating ? "stop.fill" : "arrow.up")
                        .font(.system(size: tools.generating ? 13 : 17, weight: .semibold))
                        .foregroundStyle(enabled ? Color.white : Color.secondary)
                        .frame(width: 34, height: 34)
                        .background(enabled ? Color.leafFill : Color.primary.opacity(0.06), in: Circle())
                }
            }
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled)
            .accessibilityLabel(tools.generating ? L("停止回答") : L("发送消息"))
            .accessibilityIdentifier("reader-question-send")
    }

    private func captureVoice(sendAfter: Bool) async {
        guard !sendingVoice else { return }; sendingVoice = true; defer { sendingVoice = false }
        do {
            let recording = try await speech.finish()
            try await tools.attachVoice(recording, cloud: cloud)
            speech.error = nil
            sendingVoice = false
            guard tools.canSubmitVoice else { return }
            if sendAfter && !tools.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { await submit() }
            else if sendAfter { await tools.retainUnrecognizedVoice() }
        } catch is CancellationError { }
        catch { speech.error = error.localizedDescription }
    }
}

private struct ChatComposerInput: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let prompt: String
    let lineLimit: Int
    let onSubmit: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> InputView {
        let input = InputView()
        input.delegate = context.coordinator
        input.backgroundColor = .clear
        input.textColor = .label
        input.textContainer.lineFragmentPadding = 0
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        input.returnKeyType = .send
        input.accessibilityIdentifier = "reader-question"
        return input
    }

    func updateUIView(_ input: InputView, context: Context) {
        context.coordinator.editor = self
        input.onSubmit = onSubmit
        input.accessibilityLabel = prompt
        input.isEditable = context.environment.isEnabled
        if input.font != font { input.font = font }
        // Keep the whole 44-point resting row editable, including the space
        // above and below a single line. The text view owns those insets.
        let padding = max(0, (44 - ceil(font.lineHeight)) / 2)
        let insets = UIEdgeInsets(top: padding, left: 0, bottom: padding, right: 0)
        if input.textContainerInset != insets { input.textContainerInset = insets }
        if input.text != text, input.markedTextRange == nil { input.text = text }

        if focused != input.isFirstResponder {
            Task { @MainActor [weak input, weak coordinator = context.coordinator] in
                guard let input, let coordinator, input.window != nil else { return }
                if coordinator.editor.focused && input.isEditable {
                    input.becomeFirstResponder()
                } else {
                    input.resignFirstResponder()
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView input: InputView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fullHeight = input.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let lineHeight = ceil(font.lineHeight)
        let padding = input.textContainerInset.top + input.textContainerInset.bottom
        return CGSize(width: width, height: min(max(fullHeight, lineHeight + padding), lineHeight * CGFloat(lineLimit) + padding))
    }

    private var font: UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: ReaderTypography.category(for: dynamicTypeSize))
        return UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
    }

    final class InputView: UITextView {
        var onSubmit: (() -> Void)?

        override func insertText(_ text: String) {
            guard text == "\n" else {
                super.insertText(text)
                return
            }
            if markedTextRange != nil {
                unmarkText()
            } else {
                onSubmit?()
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var editor: ChatComposerInput

        init(_ editor: ChatComposerInput) { self.editor = editor }

        func textViewDidBeginEditing(_ input: UITextView) {
            if !editor.focused { editor.focused = true }
        }

        func textViewDidEndEditing(_ input: UITextView) {
            if editor.focused { editor.focused = false }
        }

        func textViewDidChange(_ input: UITextView) {
            if editor.text != input.text { editor.text = input.text }
        }
    }
}

struct ChatAnswerSource {
    enum Layer: String {
        case original, literal, interpretive

        var label: String {
            switch self {
            case .original: L("原文")
            case .literal: L("直译")
            case .interpretive: L("意译")
            }
        }
    }

    let quote: String
    let layer: Layer
    let location: String
    let isDraft: Bool
    let bookID: String?
    private let version: String?
    private let chapterID: String?
    private let passageID: String?

    init?(_ reference: CloudJSON) {
        guard let quote = reference["quote"].string, quote.utf8.count <= 24_576,
              !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let layerKey = reference["layer"].string, let layer = Layer(rawValue: layerKey) else { return nil }
        self.quote = quote
        self.layer = layer
        isDraft = layer != .original && reference["translationStatus"].string == "draft"
        bookID = reference["bookId"].string
        version = reference["contentVersion"].string
        chapterID = reference["chapterId"].string
        passageID = reference["passageId"].string
        location = [reference["bookTitle"], reference["chapterTitle"]].compactMap { value in
            guard value != .null else { return nil }
            return CloudShelfBook.title(value)
        }.joined(separator: " · ")
    }

    var requestedAnchor: ReadingAnchor? {
        guard let chapterID, let passageID, layer == .original else { return nil }
        return ReadingAnchor(chapterID: chapterID, passageID: passageID)
    }

    func matches(bookID: String, version: String) -> Bool {
        layer == .original && self.bookID == bookID && self.version == version
            && chapterID?.isEmpty == false && passageID?.isEmpty == false
    }

    func destination(in book: LocalBook) -> (chapterIndex: Int, anchor: ReadingAnchor)? {
        guard matches(bookID: book.cloud?.bookID ?? book.id, version: book.cloud?.contentVersion ?? book.sourceVersion),
              let chapterID, let passageID,
              let chapterIndex = book.chapters.firstIndex(where: { $0.id == chapterID }),
              let passage = book.chapters[chapterIndex].passages.first(where: { $0.id == passageID }),
              passage.resourcePath == nil, passage.text.range(of: quote, options: .literal) != nil else { return nil }
        let offset = SourceTextOffsets.uniqueScalarOffset(of: quote, in: passage.text) ?? 0
        return (chapterIndex, ReadingAnchor(chapterID: chapterID, passageID: passageID, characterOffset: offset))
    }
}

struct ChatAnswerSourceAction {
    let title: String
    let systemImage: String
    var enabled = true
    let open: () -> Void
}

private struct ChatAnswerSources: View {
    let references: [CloudJSON]
    let action: (ChatAnswerSource) -> ChatAnswerSourceAction?
    @State private var expanded: Bool

    init(references: [CloudJSON], action: @escaping (ChatAnswerSource) -> ChatAnswerSourceAction?,
         initiallyExpanded: Bool) {
        self.references = references
        self.action = action
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        let sources = references.compactMap(ChatAnswerSource.init)
        if !sources.isEmpty {
            DisclosureGroup(L("回答引用"), isExpanded: $expanded) {
                if expanded {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(sources.indices, id: \.self) { index in
                            let source = sources[index]
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: ([source.location, source.layer.label] + (source.isDraft ? [L("草稿")] : []))
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(verbatim: source.quote).font(.subheadline).textSelection(.enabled)
                                if let jump = action(source) {
                                    Button(jump.title, systemImage: jump.systemImage, action: jump.open)
                                        .font(.subheadline).frame(minHeight: 44).disabled(!jump.enabled)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.top, 8)
                }
            }
            .font(.subheadline)
            .accessibilityIdentifier("chat-answer-sources")
        }
    }
}

private struct ChatTurnView: View {
    @Environment(\.locale) private var interfaceLocale
    let turn: ReaderConversationTurn
    private let marginalNote = true
    var isQuickTarget = false
    var responseText = ""
    var responding = false
    var responseStatus: String?
    var error: String?
    var retry: (() -> Void)?
    var answerSpeaking = false
    var toggleAnswerSpeech: (() -> Void)?
    let followUpsEnabled: Bool
    let onFollowUp: (ChatFollowUp) -> Void
    let resolveImage: (ChatGeneratedImage) async throws -> Data
    let imageOwnerID: String?
    let resolveVoice: (ChatVoiceReceipt) async throws -> URL
    let playbackAllowed: Bool
    let onReference: (String) -> Void
    let onLike: (String) -> Void
    let isLiked: (String) -> Bool
    let reaction: (String) -> String?
    let onReact: (String, String) -> Void
    let selecting: Bool
    let isSelected: (String) -> Bool
    let onSelect: (String) -> Void
    let onShare: (String) -> Void
    var sourceBook: LocalBook? = nil
    var reflectionBook: CloudShelfBook? = nil
    var onOpenSource: ((Int, ReadingAnchor, String) -> Void)? = nil
    var accountSourceBaseURL: URL? = nil
    var expandSources = false
    var librarySourceAction: ((ChatAnswerSource) -> ChatAnswerSourceAction?)? = nil
    @Binding var questionExpanded: Bool
    private func readingSourceTitle(_ kind: AccountReadingSource.Kind) -> String {
        switch kind {
        case .history: return L("阅读历史")
        case .stats: return L("阅读日历")
        case .progress: return L("续读位置")
        }
    }
    private func sourceAction(_ source: ChatAnswerSource) -> ChatAnswerSourceAction? {
        if let sourceBook, let onOpenSource, let destination = source.destination(in: sourceBook) {
            return ChatAnswerSourceAction(title: L("在书中查看"), systemImage: "book") {
                onOpenSource(destination.chapterIndex, destination.anchor, turn.id)
            }
        }
        return librarySourceAction?(source)
    }
    private var foldsQuestion: Bool { turn.question.count > 240 }
    private var shownQuestion: String {
        foldsQuestion && !questionExpanded ? String(turn.question.prefix(96)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : turn.question
    }
    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 10) {
            if !turn.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || turn.voice != nil || turn.quote != nil {
            VStack(alignment: .leading, spacing: 5) {
                if let voice = turn.voice {
                    ChatVoiceMessageView(voice: voice, resolve: { try await resolveVoice(voice) }, playbackAllowed: playbackAllowed)
                }
                if let reference = turn.replyTo { ChatMessageReferenceView(reference: reference, marginalNote: marginalNote) }
                if let guide = turn.guideContext, guide.isResolved {
                    DisclosureGroup(L("引用的 AI 阅读前导 · 开篇取样")) {
                        Text(guide.text).font(.subheadline).textSelection(.enabled)
                    }.font(.caption).accessibilityIdentifier("chat-guide-context-" + turn.id)
                }
                if let quote = turn.quote { ChatSavedQuoteView(quote: quote) }
                ChatMarkdownView(source: shownQuestion, plainText: true, marginalNote: marginalNote, copySource: turn.question,
                    onReference: { onReference("user") }, onLike: { onLike("user") }, liked: isLiked("user"),
                    onReact: { onReact("user", $0) }, onSelectMessage: { onSelect("user") }, onShareMessage: { onShare("user") })
                    .accessibilityIdentifier("chat-user-message-" + turn.id)
                if foldsQuestion {
                    Button {
                        questionExpanded.toggle()
                    } label: {
                        Label(questionExpanded ? L("收起问题") : L("展开完整问题"), systemImage: questionExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
                        .accessibilityIdentifier("chat-question-expand")
                }
                reactionBadge(role: "user")
            }.padding(.vertical, 2)
                .foregroundStyle(.secondary)
                .padding(.leading, selecting ? 38 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) { if selecting { selectionButton(role: "user") } }
                .contextMenu { messageActions(role: "user", text: turn.question) }
                .accessibilityAction(named: Text(L("引用消息"))) { onReference("user") }
                .accessibilityAction(named: Text(L("多选消息"))) { onSelect("user") }
                .accessibilityAction(named: Text(L("分享消息"))) { onShare("user") }
                .accessibilityAction(named: Text(isLiked("user") ? L("取消点赞") : L("点赞"))) { onLike("user") }
            }
            VStack(alignment: .leading, spacing: 8) {
                if let answer = turn.answer, !answer.isEmpty {
                    ChatMarkdownView(source: answer, marginalNote: marginalNote,
                        onReference: turn.status == "completed" ? { onReference("assistant") } : nil,
                        onLike: { onLike("assistant") }, liked: isLiked("assistant"),
                        onReact: turn.status == "completed" ? { onReact("assistant", $0) } : nil, onSelectMessage: turn.status == "completed" ? { onSelect("assistant") } : nil, onShareMessage: turn.status == "completed" ? { onShare("assistant") } : nil)
                        .accessibilityAction(named: Text(L("引用消息"))) { if turn.status == "completed" { onReference("assistant") } }
                        .accessibilityAction(named: Text(isLiked("assistant") ? L("取消点赞") : L("点赞"))) { onLike("assistant") }
                        .accessibilityIdentifier("chat-assistant-message-" + turn.id)
                        .accessibilityAction(named: Text(L("多选消息"))) { onSelect("assistant") }
                        .accessibilityAction(named: Text(L("分享消息"))) { onShare("assistant") }
                } else if !responseText.isEmpty {
                    ChatMarkdownView(source: responseText, marginalNote: marginalNote)
                } else if let partialReply = turn.partialReply {
                    Text(L("回答未完成 · 暂存片段")).font(.caption).foregroundStyle(.secondary)
                    Text(partialReply).textSelection(.enabled).accessibilityIdentifier("chat-partial-reply-" + turn.id)
                }
                HStack(spacing: 18) {
                    if let toggleAnswerSpeech {
                        Button(action: toggleAnswerSpeech) {
                            Label(answerSpeaking ? L("停止播报") : L("听回答"),
                                  systemImage: answerSpeaking ? "stop.fill" : "speaker.wave.2")
                                .font(.caption.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
                            .accessibilityIdentifier("chat-listen-answer-" + turn.id)
                    }
                    if !selecting, let source = ReflectionSource(turn: turn, book: sourceBook, remote: reflectionBook) {
                        ReflectionCaptureButton(source: source).font(.caption.weight(.medium))
                    }
                }
                ForEach(turn.generatedImages ?? []) { image in
                    ChatGeneratedImageView(image: image, resolve: { try await resolveImage(image) })
                        .id((imageOwnerID ?? "") + image.id)
                }
                if turn.answer?.isEmpty == false {
                    reactionBadge(role: "assistant")
                    if turn.status == "completed" {
                        ChatAnswerSources(references: turn.sourceRefs ?? [], action: sourceAction,
                                          initiallyExpanded: expandSources)
                        if let accountSourceBaseURL {
                            ForEach(turn.readingSources ?? []) { source in
                                if let url = source.url(relativeTo: accountSourceBaseURL) {
                                    Link(destination: url) {
                                        Label(readingSourceTitle(source.kind), systemImage: "book.closed")
                                            .font(.caption).frame(minHeight: 44)
                                    }
                                    .accessibilityHint(source.dateRange)
                                    if !source.dateRange.isEmpty {
                                        Text(source.dateRange).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        ChatFollowUpButtons(items: turn.followUpSuggestions, enabled: followUpsEnabled, compact: marginalNote, onSend: onFollowUp)
                    }
                }
                if responding {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text(responseStatus ?? (responseText.isEmpty ? L("正在思考…") : L("正在回答…")))
                    }.font(.caption).foregroundStyle(Color.primary.opacity(0.64)).accessibilityIdentifier("chat-generating")
                } else if turn.status != "completed" {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(turn.isUnsent ? L("未发送") : error ?? (turn.status == "cancelled" ? L("已停止回答") : L("回答未完成")))
                            .font(.caption).foregroundStyle(Color.primary.opacity(0.64)).textSelection(.enabled)
                        if let retry {
                            Button(L("重试"), systemImage: "arrow.clockwise", action: retry)
                                .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("chat-turn-retry")
                        }
                    }.accessibilityIdentifier("reader-conversation-error")
                }
            }.padding(.vertical, 4)
                .padding(.leading, selecting ? 38 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) { if selecting, turn.answer != nil, turn.status == "completed" { selectionButton(role: "assistant") } }
                .contextMenu { if let answer = turn.answer, turn.status == "completed" { messageActions(role: "assistant", text: answer) } }
                .id("chat-reply-" + turn.id)
                    .background { if isQuickTarget { GeometryReader { geometry in
                        Color.clear.preference(key: ChatTargetFrameKey.self, value: geometry.frame(in: .named("conversation-scroll")))
                    } } }
        }
        .padding(14)
        .background(Color.primary.opacity(0.018), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("reader-conversation-turn-" + turn.id)
    }
    private func selectionButton(role: String) -> some View {
        Button { onSelect(role) } label: { Image(systemName: isSelected(role) ? "checkmark.circle.fill" : "circle").font(.title3).frame(width: 44, height: 44) }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
            .accessibilityLabel((isSelected(role) ? L("取消选择") : L("选择")) + (role == "user" ? L("我的消息") : L("松鼠的回答")))
    }
    @ViewBuilder private func reactionBadge(role: String) -> some View {
        if let emoji = reaction(role) {
            Button { onReact(role, emoji) } label: { Text(emoji).font(.subheadline).padding(.horizontal, 10).frame(minHeight: 44).background(Color(uiColor: .systemBackground).opacity(0.7), in: Capsule()) }
                .buttonStyle(.plain).accessibilityLabel(L("已标记 ") + emoji + L("，点按取消")).accessibilityIdentifier("chat-reaction-" + turn.id + ":" + role)
        }
    }
    @ViewBuilder private func messageActions(role: String, text: String) -> some View {
        if !turn.isUnsent {
            Button(L("引用"), systemImage: "arrowshape.turn.up.left") { onReference(role) }.disabled(role == "assistant" && turn.status != "completed")
        }
        Button(L("复制"), systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
        if !turn.isUnsent {
            Menu(L("表情")) { ForEach(ReaderCloudTools.reactionChoices, id: \.self) { emoji in Button(emoji) { onReact(role, emoji) } } }
        }
        Button(L("多选"), systemImage: "checkmark.circle") { onSelect(role) }
        Button(L("分享 / 转发"), systemImage: "square.and.arrow.up") { onShare(role) }
    }

}

private struct ChatSavedQuoteView: View {
    @Environment(\.locale) private var interfaceLocale
    let quote: ReaderTurnQuote
    @State private var expanded = false
    var body: some View {
        let _ = interfaceLocale
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(Array(quote.parts.enumerated()), id: \.offset) { _, part in
                VStack(alignment: .leading, spacing: 4) {
                    Text(part.label).font(.caption2).foregroundStyle(Color.primary.opacity(0.64))
                    Text(part.text).font(.subheadline).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        } label: {
            Label(quote.parts.map(\.text).joined(separator: "\n"), systemImage: "text.quote")
                .font(.caption).foregroundStyle(Color.primary.opacity(0.64)).lineLimit(2)
        }.padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1) }
            .accessibilityIdentifier("chat-saved-quote")
    }
}

private struct ChatMessageReferenceView: View {
    @Environment(\.locale) private var interfaceLocale
    let reference: ReaderMessageReference
    var marginalNote = false
    @State private var expanded = false
    var body: some View {
        let _ = interfaceLocale
        let replyAuthor = L("回复 ") + reference.authorLabel
        DisclosureGroup(isExpanded: $expanded) {
            Text(reference.text).font(.subheadline).lineSpacing(marginalNote ? 3 : 0).textSelection(.enabled)
        } label: {
            if marginalNote {
                Label(expanded ? replyAuthor : reference.text, systemImage: "arrowshape.turn.up.left")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityLabel(expanded ? replyAuthor : replyAuthor + "\n" + reference.text)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(replyAuthor).font(.caption2).foregroundStyle(Color.primary.opacity(0.64))
                    if !expanded { Text(reference.text).font(.caption).foregroundStyle(Color.primary.opacity(0.64)).lineLimit(2) }
                }
            }
        }.tint(.secondary).accessibilityIdentifier("chat-saved-message-reference")
    }
}

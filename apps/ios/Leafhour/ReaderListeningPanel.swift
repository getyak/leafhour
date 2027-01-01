import SwiftUI
import AVFoundation
import LeafhourCore

private enum ListeningSheet: Identifiable {
    case settings, contents, appearance, typography
    case speechConsent(cloud: CloudLibraryClient, ownerID: String, revision: UInt)
    var id: String {
        switch self {
        case .settings: "settings"
        case .contents: "contents"
        case .appearance: "appearance"
        case .typography: "typography"
        case .speechConsent: "speech-consent"
        }
    }
    var detents: Set<PresentationDetent> {
        switch self {
        case .settings, .typography: [.large]
        default: [.medium, .large]
        }
    }
    var showsDone: Bool {
        if case .speechConsent = self { return false }
        return true
    }
}

private struct ListeningNavigationIdleRequest: Equatable {
    let activity: UUID
    let eligible: Bool
}

private struct ListeningTrayHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct ReaderListeningContentsTarget: Equatable {
    let id = UUID()
    let chapterIndex: Int
    let anchor: ReadingAnchor?
    var original = false
}

/// A continuous bilingual transcript with an independently expanding playback tray.
struct ReaderListeningPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    @Bindable var speech: ReaderSpeech
    var quickAI: AnyView? = nil
    var quickCapture: ReaderQuickCapture? = nil
    var isActive = true
    var isPresented = true
    var contentsTarget: ReaderListeningContentsTarget? = nil
    var onRead: (() -> Void)? = nil
    var onContents: (() -> Void)? = nil
    var onBack: (() -> Void)? = nil
    var onStop: (() -> Void)? = nil
    var canEndListening = false
    var onAskSentence: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: ListeningSheet?
    @State private var paragraphHeights: [String: CGFloat] = [:]
    @State private var followsTranscript = true
    @State private var browsedAway = false
    @State private var controls = ReaderListeningControls()
    @State private var navigationActivity = UUID()
    @State private var controlsFocused = false
    @State private var pressedTransportControls: Set<String> = []
    @State private var expandedTrayClearance: CGFloat = 152
    @GestureState private var touchingTranscript = false
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.26))) private var trayDrag: CGFloat = 0
    @Namespace private var playerMotion
    @State private var selectedLines: Set<String> = []
    @State private var projection = ReaderListeningProjection()
    @State private var browsingChapterID: String?
    @State private var requestedScrollID: String?
    @State private var chosenStartAnchor: ReadingAnchor?
    @State private var appliedTargetID: UUID?
    @State private var choosingOriginal = false
    @State private var followRevision = UUID()
    @State private var selectionDismissalID = UUID()
    private var paper: Color { Color(uiColor: session.state.preferences.paperColor) }
    private var hasPlayback: Bool { speech.playing || speech.paused }
    private var rows: [ReaderListeningPassage] { projection.rows }
    private var chapterIndex: Int { projection.chapterIndex ?? session.chapterIndex }
    private var chapter: BookChapter { session.book.chapters[chapterIndex] }
    private var projectionRequest: ReaderListeningProjectionRequest {
        ReaderListeningProjectionRequest(session: session, speech: speech, browsingChapterID: browsingChapterID,
            forceOriginal: choosingOriginal && chosenStartAnchor != nil && !hasPlayback)
    }
    private var projectionReady: Bool { projection.isCurrent(projectionRequest.key) }
    private var idleResumePosition: ReaderListeningPosition? {
        guard !hasPlayback, browsingChapterID == nil else { return nil }
        return projection.resumePosition
    }
    private var activeID: String? { hasPlayback ? rows.first { $0.id == speech.passageID }?.id : nil }
    private var focusID: String? {
        if hasPlayback { return activeID }
        let candidate = chosenStartAnchor?.passageID ?? idleResumePosition?.passageID
            ?? (browsingChapterID == nil ? session.currentAnchor?.passageID : nil)
        return rows.first(where: { $0.id == candidate })?.id ?? rows.first?.id
    }
    private func idleOffset(_ row: ReaderListeningPassage) -> Int {
        if let saved = idleResumePosition, saved.passageID == row.id { return row.content.spokenOffset(at: saved.utf16Offset) }
        let anchor = chosenStartAnchor ?? (browsingChapterID == nil ? session.currentAnchor : nil)
        guard row.content.layer == "original", let anchor, anchor.passageID == row.id else { return 0 }
        return row.content.spokenOffset(at: SourceTextOffsets(row.content.source).utf16Offset(forScalarOffset: anchor.characterOffset))
    }
    private var hasComparison: Bool { rows.contains { $0.comparison != nil } }
    private var canLocate: Bool { hasPlayback && (browsedAway || !selectedLines.isEmpty) }
    private var navigationIdleRequest: ListeningNavigationIdleRequest {
        ListeningNavigationIdleRequest(activity: navigationActivity,
            eligible: isActive && scenePhase == .active && controls.navigationVisible && sheet == nil
                && selectedLines.isEmpty && !voiceOver && !speech.boosting && !controlsFocused
                && !touchingTranscript && pressedTransportControls.isEmpty && abs(trayDrag) < 1 && speech.message == nil
                && quickCapture?.isCapturing != true && quickCapture?.isPressed != true)
    }
    private func chapterTarget(_ delta: Int) -> String? {
        guard delta == -1 || delta == 1 else { return nil }
        if hasPlayback { return speech.chapterID(adjacentTo: chapter.id, delta: delta) }
        return delta == -1 ? projection.previousChapterID : projection.nextChapterID
    }
    private var trayAnimation: Animation? {
        reduceMotion ? nil : .smooth(duration: 0.28)
    }
    private var playerContent: some View {
        VStack(spacing: 0) {
            navigationHeader
            transcript
        }
        .overlay(alignment: .bottom) {
            paper.frame(height: 8).ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if canLocate {
                    Button(action: locatePlayback) {
                        Label(L("回到朗读"), systemImage: "arrow.down.to.line")
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(paper, in: Capsule())
                            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5) }
                    }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
                        .accessibilityIdentifier("reader-listening-locate")
                }
                playerTray
            }
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: ListeningTrayHeightKey.self, value: geometry.size.height)
                }
            }
            .onPreferenceChange(ListeningTrayHeightKey.self) { height in
                // Include the return-to-narration button when browsing. Tail
                // space never shrinks when the tray contracts or that button leaves.
                guard controls.navigationVisible, height.isFinite, height > 0 else { return }
                let clearance = max(expandedTrayClearance, ceil(height) + 24)
                if clearance != expandedTrayClearance { expandedTrayClearance = clearance }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .background(paper.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader-listening-portrait")
    }
    private var playerTray: some View {
        VStack(spacing: 0) {
            if controls.navigationVisible {
                Button(action: collapseTray) {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(L("收起播放控制"))
                    .accessibilityIdentifier("reader-listening-hide")
                transport.padding(.horizontal, 8)
                if verticalSizeClass != .compact {
                    commonBar.padding(.horizontal, 2).padding(.bottom, 4)
                }
            } else {
                HStack(spacing: 12) {
                    speedButton.frame(width: 54, height: 48)
                    playbackButton(compact: true)
                    Button(action: wakeNavigation) {
                        Image(systemName: "chevron.up").font(.system(size: 14, weight: .medium))
                            .frame(width: 44, height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
                        .accessibilityLabel(L("展开播放控制、目录与阅读设置"))
                        .accessibilityIdentifier("reader-listening-reveal")
                }.padding(6).accessibilityElement(children: .contain)
                    .accessibilityIdentifier("reader-listening-mini-transport")
            }
        }
        .frame(maxWidth: controls.navigationVisible ? 560 : 208)
        .background {
            RoundedRectangle(cornerRadius: 28).fill(paper)
                .overlay { RoundedRectangle(cornerRadius: 32).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.07), radius: 18, y: 5)
                .matchedGeometryEffect(id: "player-surface", in: playerMotion)
        }
        .offset(y: reduceMotion ? 0 : min(24, max(-12, trayDrag * 0.3)))
        .simultaneousGesture(DragGesture(minimumDistance: 10)
            .updating($trayDrag) { value, state, _ in
                if abs(value.translation.height) > abs(value.translation.width) { state = value.translation.height }
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                if value.predictedEndTranslation.height < -24 { wakeNavigation() }
                else if value.predictedEndTranslation.height > 24 { collapseTray() }
                else { navigationActivity = UUID() }
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader-listening-player-tray")
        .transaction { if reduceMotion { $0.animation = nil } }
    }
    @ViewBuilder var body: some View {
        let _ = interfaceLocale
        // A hidden player must not construct task IDs or observation arguments.
        // Saves in the reading surface otherwise repeatedly re-enter its parser.
        if isPresented { presentedPlayer }
        else { Color.clear }
    }
    private var presentedPlayer: some View {
        playerContent
        .navigationTitle(L("听书")).navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { destination in sheetContent(destination) }
        .task(id: isActive ? projectionRequest.key : nil) {
            guard isActive else { projection.cancel(); return }
            await projection.project(projectionRequest)
        }
        .task(id: navigationIdleRequest) {
            guard navigationIdleRequest.eligible else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled, navigationIdleRequest.eligible else { return }
            collapseTray()
        }
        .onChange(of: isActive) { _, active in
            if active { wakeNavigation() }
            else {
                projection.cancel()
                speech.endSpeedBoost(); selectedLines.removeAll(); selectionDismissalID = UUID()
            }
        }
        .onChange(of: contentsTarget, initial: true) { _, request in
            guard let request, request.id != appliedTargetID else { return }
            appliedTargetID = request.id
            changeChapter(request.chapterIndex, anchor: request.anchor)
            choosingOriginal = request.original
            wakeNavigation()
        }
        .onChange(of: speech.message) { _, message in if message != nil { wakeNavigation() } }
        .onChange(of: selectedLines.isEmpty) { _, empty in if !empty { wakeNavigation() } }
        .onChange(of: speech.playing) { _, playing in
            if playing, selectedLines.isEmpty, !voiceOver { chosenStartAnchor = nil; resumeFollowing() }
        }
        .onChange(of: voiceOver, initial: true) { _, enabled in
            if enabled {
                if browsingChapterID == nil, projectionReady { browsingChapterID = chapter.id }
                followsTranscript = false; wakeNavigation()
            }
        }
        .onChange(of: projection.chapterIndex) { _, _ in
            if voiceOver, browsingChapterID == nil { browsingChapterID = chapter.id }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { speech.endSpeedBoost() } }
        .onDisappear {
            projection.cancel()
            speech.endSpeedBoost()
            selectedLines.removeAll()
            selectionDismissalID = UUID()
            if choosingOriginal, chosenStartAnchor != nil {
                // Leaving an unplayed card must not hijack a later ordinary
                // listening request from a different page.
                choosingOriginal = false
                requestedScrollID = nil
                chosenStartAnchor = nil
                browsingChapterID = nil
                browsedAway = false
                resumeFollowing()
            }
        }
    }
    private func endListening() {
        if let onStop { onStop() } else { speech.stop() }
    }
    private var identityLayout: AnyLayout {
        verticalSizeClass == .compact
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
    }
    private var navigationHeader: some View {
        HStack(spacing: 4) {
            Button(action: { if let onBack { onBack() } else { returnToReading() } }) {
                Image(systemName: onBack == nil ? "chevron.left" : "chevron.down").font(.system(size: 18, weight: .regular))
                    .frame(width: 44, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(onBack == nil ? L("继续读") : L("返回书房，保留听书")).accessibilityIdentifier("reader-listening-return")
            identityLayout {
                Text(session.displayTitle).font(.subheadline.weight(.medium)).lineLimit(1)
                if session.displayChapterTitle(chapter) != session.displayTitle {
                    Text(session.displayChapterTitle(chapter)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityIdentifier("reader-listening-chapter-title")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reader-listening-identity")
            if hasComparison { comparisonToggle }
            Menu {
                Button(L("声音与语速"), systemImage: "waveform") { sheet = .settings }
                if verticalSizeClass == .compact {
                    Button(L("目录"), systemImage: "list.bullet", action: openContents)
                        .accessibilityIdentifier("reader-contents")
                    Button(L("外观"), systemImage: "circle.lefthalf.filled") { sheet = .appearance }
                    Button(L("排版"), systemImage: "textformat.size") { sheet = .typography }
                }
                if speech.highlight != nil, let onAskSentence {
                    Button(L("问这一句"), systemImage: "text.bubble", action: onAskSentence)
                        .accessibilityIdentifier("reader-listening-ask-sentence")
                }
                if hasPlayback || canEndListening { Button(L("结束听书"), systemImage: "stop") { endListening() } }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18))
                    .frame(width: 44, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(L("听书设置")).accessibilityIdentifier("reader-listening-settings")
            if onBack != nil {
                Button(action: returnToReading) {
                    Image(systemName: "book").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L("继续读")).accessibilityIdentifier("reader-listening-read")
            }
        }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
            .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 10)
            .background(paper).accessibilityElement(children: .contain)
    }
    private var comparisonToggle: some View {
        Button {
            var prefs = session.state.preferences
            prefs.listeningShowsComparison.toggle(); session.changePreferences(prefs)
            followRevision = UUID()
        } label: {
            Image(systemName: "character.bubble").font(.system(size: 18, weight: .regular))
                .foregroundStyle(session.state.preferences.listeningShowsComparison ? Color.leafInk : Color.secondary)
                .frame(width: 44, height: 52).contentShape(Rectangle())
        }.accessibilityLabel(L("对照"))
            .accessibilityValue(session.state.preferences.listeningShowsComparison ? L("开启") : L("关闭"))
            .accessibilityIdentifier("reader-listening-comparison-toggle")
    }
    private func returnToReading() {
        VideoAcceptanceFixture.traceReaderNavigation("listening-bar.read")
        speech.pause()
        if let onRead { onRead() } else { dismiss() }
    }
    private func wakeNavigation() {
        withAnimation(trayAnimation) { controls.wakeNavigation(); navigationActivity = UUID() }
    }
    private func retainTransportContact(_ pressed: Bool, id: String) {
        if pressed { pressedTransportControls.insert(id) }
        else { pressedTransportControls.remove(id) }
        navigationActivity = UUID()
    }
    private func collapseTray() {
        guard quickCapture?.isCapturing != true, quickCapture?.isPressed != true, !speech.boosting else { return }
        withAnimation(trayAnimation) { controls.sleepNavigation() }
    }
    private func pauseFollowing() {
        browsingChapterID = chapter.id; browsedAway = true; followsTranscript = false
    }
    private func resumeFollowing() {
        guard selectedLines.isEmpty, !voiceOver else { return }
        browsingChapterID = nil; browsedAway = false; followsTranscript = true; followRevision = UUID()
    }
    private func locatePlayback() {
        guard hasPlayback, let passageID = speech.passageID, speech.chapterID != nil else { return }
        // Locate changes the viewport only. The speech callback remains the
        // owner of its actual chapter, layer, sentence, speed and audio cursor.
        selectedLines.removeAll(); selectionDismissalID = UUID()
        browsingChapterID = nil; chosenStartAnchor = nil; browsedAway = false
        requestedScrollID = passageID; followsTranscript = true; followRevision = UUID()
    }
    private func moveChapter(_ delta: Int) {
        navigationActivity = UUID()
        guard projectionReady, selectedLines.isEmpty, let target = chapterTarget(delta) else { return }
        if hasPlayback {
            guard speech.selectChapter(target) else { return }
            browsingChapterID = nil; chosenStartAnchor = nil; browsedAway = false
            requestedScrollID = speech.passageID
            resumeFollowing()
        } else if let index = session.book.chapters.firstIndex(where: { $0.id == target }) { changeChapter(index) }
    }
    private var commonBar: some View {
        ReaderBottomBar(paper: paper, mode: .listening, framed: false, chapterAccessibilityValue: session.displayChapterTitle(chapter),
            onContents: openContents,
            onRead: returnToReading, onListen: wakeNavigation,
            onAppearance: { sheet = .appearance }, onTypography: { sheet = .typography },
            onInteraction: wakeNavigation,
            onFocusChange: { focused in controlsFocused = focused; if focused { wakeNavigation() } },
            controlsVisible: controls.navigationVisible)
    }
    private func openContents() {
        VideoAcceptanceFixture.traceReaderNavigation("listening-bar.contents")
        if let onContents { onContents() } else { sheet = .contents }
    }
    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 40) {
                    if rows.isEmpty {
                        if !projection.hasProjection { ProgressView(L("正在准备本章听书…")).padding(.vertical, 24) }
                        else { ContentUnavailableView(L("此处暂无可朗读文字"), systemImage: "text.magnifyingglass", description: Text(L("扫描页可返回书页继续阅读。"))) }
                    }
                    ForEach(rows) { row in
                        let current = row.id == speech.passageID && hasPlayback
                        let idle = !hasPlayback && row.id == focusID
                        VStack(alignment: .leading, spacing: 18) {
                        ReaderListeningText(text: row.content.text, preferences: session.state.preferences,
                            wordRange: current && row.content.text == speech.text ? speech.spokenWordRange : nil,
                            active: current || idle,
                            sentenceRange: current ? speech.transcriptSentenceRange(for: row.content) : idle ? row.content.sentence(at: idleOffset(row)) : nil,
                            follows: current && speech.playing && followsTranscript && selectedLines.isEmpty && !voiceOver,
                            paragraphHeight: paragraphHeights[row.id], bottomClearance: expandedTrayClearance,
                            followRevision: followRevision,
                            selectionDismissalID: selectionDismissalID,
                            onSeek: { offset in
                                guard projectionReady, selectedLines.isEmpty else { return }
                                if speech.seek(session, to: row.content.location(at: offset)) { chosenStartAnchor = nil; resumeFollowing() }
                            }, onSelection: { selected in
                                if selected { browsingChapterID = chapter.id; selectedLines.insert(row.id); browsedAway = true; followsTranscript = false }
                                else { selectedLines.remove(row.id) }
                            })
                        if session.state.preferences.listeningShowsComparison, let text = row.comparison {
                            ReaderListeningText(text: text, preferences: session.state.preferences,
                                selectionDismissalID: selectionDismissalID, secondary: true,
                                onSelection: { selected in
                                    let key = row.id + ":comparison"
                                    if selected {
                                        selectedLines.insert(key); browsingChapterID = chapter.id
                                        browsedAway = true; followsTranscript = false
                                    } else { selectedLines.remove(key) }
                                })
                                .padding(.leading, 14)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(Color.leafInk.opacity(0.16)).frame(width: 1)
                                }
                            }
                        }.id(row.id)
                        .background { GeometryReader { geometry in
                            Color.clear.preference(key: ListeningParagraphHeightKey.self, value: [row.id: geometry.size.height])
                        } }

                    }
                }.onPreferenceChange(ListeningParagraphHeightKey.self) {
                    let heights = paragraphHeights.merging($0) { _, current in current }
                    if heights != paragraphHeights { paragraphHeights = heights }
                }
                .background(ListeningScrollIntentObserver(onBrowse: pauseFollowing))
                .padding(.top, 24).padding(.bottom, expandedTrayClearance).frame(maxWidth: 600)
                .padding(.horizontal, typeSize.isAccessibilitySize ? 20 : 30).frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }.clipped().contentShape(Rectangle()).scrollIndicators(.hidden)
                .accessibilityIdentifier("reader-listening-transcript")
                .simultaneousGesture(TapGesture().onEnded { wakeNavigation() })
                .simultaneousGesture(DragGesture(minimumDistance: 12).updating($touchingTranscript) { _, state, _ in state = true })
                .onChange(of: rows.first?.id) { _, _ in
                    guard selectedLines.isEmpty else { return }
                    if let target = requestedScrollID, rows.contains(where: { $0.id == target }) { proxy.scrollTo(target, anchor: .top); requestedScrollID = nil }
                    else if voiceOver { return }
                    else if let focusID, followsTranscript { proxy.scrollTo(focusID, anchor: .top) }
                    else if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: requestedScrollID) { _, id in if let id, rows.contains(where: { $0.id == id }) { proxy.scrollTo(id, anchor: .top); requestedScrollID = nil } }
                .onChange(of: followsTranscript) { _, follows in if follows, let focusID { proxy.scrollTo(focusID, anchor: .top) } }
                .onChange(of: activeID) { _, id in
                    if speech.playing, followsTranscript, selectedLines.isEmpty, !voiceOver, let id {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.15)) }
                    }
                }
        }
    }
    private var transport: some View {
        VStack(spacing: 8) {
            if speech.speechConsentAccount(for: session) != nil {
                VStack(spacing: 0) {
                    Text(L("需要开启云端朗读")).font(.subheadline.weight(.medium))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { consentActions }
                        VStack(spacing: 0) { consentActions }
                    }
                }.padding(.top, 4).padding(.horizontal, 8)
            } else if let message = speech.displayMessage {
                VStack(spacing: 4) {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                    if speech.paused, NaturalNarrationVoice.isNatural(speech.voiceID) {
                        Button(L("改用系统声音")) { speech.continueWithSystemVoice() }
                            .font(.caption).frame(minHeight: 44).accessibilityIdentifier("reader-natural-use-system")
                    }
                }
            }
            HStack(spacing: 0) {
                speedButton.frame(width: 54, height: 52)
                Spacer(minLength: 4)
                Button { moveChapter(-1) } label: {
                    Image(systemName: "backward.end").font(.system(size: 19)).frame(width: 48, height: 52)
                }.accessibilityLabel(L("上一章")).accessibilityIdentifier("reader-speech-previous-chapter")
                    .disabled(quickCapture?.canBegin == false || !projectionReady || !selectedLines.isEmpty || chapterTarget(-1) == nil)
                    .buttonStyle(ReaderBottomBarPressStyle { retainTransportContact($0, id: "previous") })
                Spacer(minLength: 4)
                playbackButton(compact: false)
                Spacer(minLength: 4)
                Button { moveChapter(1) } label: {
                    Image(systemName: "forward.end").font(.system(size: 19)).frame(width: 48, height: 52)
                }.accessibilityLabel(L("下一章")).accessibilityIdentifier("reader-speech-next-chapter")
                    .disabled(quickCapture?.canBegin == false || !projectionReady || !selectedLines.isEmpty || chapterTarget(1) == nil)
                    .buttonStyle(ReaderBottomBarPressStyle { retainTransportContact($0, id: "next") })
                Spacer(minLength: 4)
                if let quickAI { quickAI.frame(width: 54, height: 52) }
                else { Color.clear.frame(width: 54, height: 52) }
            }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("reader-listening-transport")
    }
    @ViewBuilder private var consentActions: some View {
        Button(L("查看并开启"), action: openSpeechConsent)
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.leafInk)
            .frame(minHeight: 44).accessibilityIdentifier("reader-speech-consent-open")
        Button(L("改用系统声音")) { speech.continueWithSystemVoice() }
            .font(.subheadline).foregroundStyle(Color.leafInk)
            .frame(minHeight: 44).accessibilityIdentifier("reader-natural-use-system")
    }
    private func openSpeechConsent() {
        guard let account = speech.speechConsentAccount(for: session) else { return }
        wakeNavigation()
        sheet = .speechConsent(cloud: account.cloud, ownerID: account.ownerID, revision: speech.playbackCommandRevision)
    }
    private var speedButton: some View {
        ReaderListeningBoostButton(speech: speech, onSettings: { navigationActivity = UUID(); sheet = .settings },
            onPressChange: { retainTransportContact($0, id: "speed") })
            .allowsHitTesting(quickCapture?.canBegin != false)
            .disabled(quickCapture?.canBegin == false)
            .matchedGeometryEffect(id: "player-speed", in: playerMotion)
    }
    private func playbackButton(compact: Bool) -> some View {
        Button(action: togglePlayback) {
            ZStack {
                Circle().fill(Color.leafInk.opacity(0.07)).frame(width: compact ? 44 : 58, height: compact ? 44 : 58)
                if speech.playing && !speech.isOutputPlaying {
                    ProgressView().tint(Color.leafInk)
                } else {
                    Image(systemName: speech.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: compact ? 19 : 23, weight: .medium)).offset(x: speech.playing ? 0 : 1)
                }
            }.frame(width: compact ? 48 : 64, height: compact ? 48 : 64).contentShape(Rectangle())
        }.buttonStyle(ReaderBottomBarPressStyle { retainTransportContact($0, id: "play") }).foregroundStyle(Color.leafInk)
            .accessibilityLabel(speech.playing ? L("暂停朗读") : speech.paused ? L("继续朗读") : idleResumePosition != nil ? L("继续上次朗读") : L("从当前句开始朗读"))
            .accessibilityValue(speech.isOutputPlaying ? L("正在朗读 · \(speech.activeSentence)") : speech.playing ? L("正在准备声音") : L("已暂停"))
            .accessibilityIdentifier("reader-speech-play")
            .disabled(quickCapture?.canBegin == false || (!speech.playing && !projectionReady))
            .matchedGeometryEffect(id: "player-play", in: playerMotion)
    }
    private func togglePlayback() {
        navigationActivity = UUID()
        VideoAcceptanceFixture.traceReaderNavigation("listening.toggle-playback")
        if speech.speechConsentAccount(for: session) != nil { openSpeechConsent(); return }
        guard speech.playing || projectionReady else { return }
        // Directory intent is captured before following clears the browse state.
        let explicit = chosenStartAnchor.flatMap { anchor in rows.first { $0.id == anchor.passageID && $0.content.chapterID == anchor.chapterID } }
        guard !choosingOriginal || chosenStartAnchor == nil || explicit != nil else { return }
        let chapterStart = !hasPlayback || browsingChapterID != speech.chapterID
            ? rows.first(where: { $0.content.chapterID == browsingChapterID }) : nil
        let target = !speech.playing ? (explicit ?? chapterStart) : nil
        if let target {
            let content = target.content
            let scalar = chosenStartAnchor?.passageID == target.id && content.layer == "original" ? chosenStartAnchor?.characterOffset ?? 0 : 0
            let offset = SourceTextOffsets(content.source).utf16Offset(forScalarOffset: scalar)
            let location = ReaderSpeechLocation(chapterID: content.chapterID, passageID: content.passageID, layer: content.layer, snapshot: content.source, utf16Offset: offset)
            if speech.seek(session, to: location) { chosenStartAnchor = nil; resumeFollowing() }
        } else {
            let resumes = !speech.playing
            speech.toggle(session)
            if resumes, speech.playing { resumeFollowing() }
        }
    }
    private func changeChapter(_ index: Int, anchor: ReadingAnchor? = nil) {
        guard session.book.chapters.indices.contains(index), selectedLines.isEmpty else { return }
        choosingOriginal = false
        browsingChapterID = session.book.chapters[index].id
        requestedScrollID = anchor?.passageID; chosenStartAnchor = anchor; browsedAway = true; followsTranscript = false
    }
    @ViewBuilder private func sheetContent(_ destination: ListeningSheet) -> some View {
        NavigationStack {
            Group {
                switch destination {
                case .settings: settingsForm
                case .contents: ReaderContentsPanel(session: session, onJump: { index, anchor in changeChapter(index, anchor: anchor); sheet = nil })
                case .appearance: ReaderAppearancePanel(session: session)
                case .typography: ReaderPreferencesPanel(session: session)
                case .speechConsent(let cloud, let ownerID, let revision):
                    ReaderSpeechConsentSheet(cloud: cloud, ownerID: ownerID, onCancel: { sheet = nil }) {
                        sheet = nil
                        guard isActive, scenePhase == .active else { return }
                        speech.resumeAfterSpeechConsent(session, revision: revision)
                    }
                }
            }.toolbar {
                if destination.showsDone {
                    ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { sheet = nil } }
                }
            }
        }.presentationDetents(destination.detents)
    }
    private var settingsForm: some View {
        Form {
            Section {
                NavigationLink {
                    ReaderListeningVoiceChoices(session: session, speech: speech)
                } label: {
                    LabeledContent(L("朗读声音"), value: speech.voiceLabel)
                }.accessibilityIdentifier("reader-speech-voice-settings")
                ReaderSpeechSpeedControl(session: session, speech: speech)
            }
            if speech.bookAudioPreferenceAvailable {
                Section {
                    Toggle(L("上传后准备首章音频"), isOn: Binding(get: { speech.bookAudioAutoPrepareFirstChapter }, set: { speech.setBookAudioAutoPrepareFirstChapter($0) }))
                        .disabled(speech.bookAudioPreferenceSaving)
                    Text(L("首章文字会发送给语音服务，正文可先阅读。")).font(.footnote).foregroundStyle(.secondary)
                    if let notice = speech.bookAudioPreferenceNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Section(hasComparison ? L("对照与跟随") : L("逐句跟随")) {
                if hasComparison { Toggle(L("显示段落对照"), isOn: Binding(get: { session.state.preferences.listeningShowsComparison }, set: { value in var prefs = session.state.preferences; prefs.listeningShowsComparison = value; session.changePreferences(prefs) })) }
                Toggle(L("逐句跟随"), isOn: $followsTranscript)
                Text(hasComparison ? L("字体、字号、行距与纸面和阅读共用；对照开关只改变显示，不切换朗读语言。") : L("字体、字号、行距与纸面和阅读共用。")).font(.footnote).foregroundStyle(.secondary)
                Button(L("从当前书页重新开始"), systemImage: "play.circle") { browsingChapterID = nil; chosenStartAnchor = nil; speech.start(session, useSavedPosition: false); sheet = nil }
                    .accessibilityIdentifier("reader-speech-start-here")
                if hasPlayback || canEndListening { Button(L("结束听书"), systemImage: "stop.fill") { endListening(); sheet = nil } }
            }
            Section { Text(NaturalNarrationVoice.isNatural(speech.voiceID)
                ? (speech.usesBookAudioEdition ? L("首次准备时，当前片段与前方有限内容会发送给语音服务。已下载的声音可离线重听；退出账号会移除此设备的声音副本。锁屏与后台可以继续朗读；来电或音频中断会暂停。听书不计入阅读时长。") : L("当前播放片段会发送给所选语音服务，需要联网。锁屏与后台可以继续朗读；来电或音频中断会暂停。听书不计入阅读时长。"))
                : L("使用此设备的系统声音，不上传正文、不使用阅读点。锁屏与后台可以继续朗读；来电或音频中断会暂停，返回后由你继续。离线可用性取决于已安装的声音。听书不计入阅读时长。"))
                .font(.footnote).foregroundStyle(.secondary) }
        }.navigationTitle(L("声音与语速"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { speech.reconcileVoiceChoice(for: session) }
    }
}

private struct ReaderListeningVoiceChoices: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let session: ReaderSession
    let speech: ReaderSpeech

    private var cloudVoices: [NaturalNarrationVoice] {
        ReaderSpeech.visibleNaturalVoices(speech.availableNaturalVoices(for: session))
    }
    private var standardVoice: NaturalNarrationVoice? {
        cloudVoices.first { $0.usesBookAudioEdition == true }
    }
    private var selectedID: String {
        if speech.voiceID == "natural-seed", let standardVoice,
           standardVoice.provider == NaturalNarrationVoice.volcengineProvider {
            return standardVoice.id
        }
        return speech.voiceID
    }
    private var systemVoices: [AVSpeechSynthesisVoice] { speech.systemVoices(for: session) }

    var body: some View {
        let alternatives = cloudVoices.filter { $0.id != standardVoice?.id }
        List {
            if let standardVoice {
                Section {
                    choice(standardVoice.displayLabel, id: standardVoice.id)
                } header: {
                    Text(L("书籍标准朗读"))
                } footer: {
                    Text(L("已准备的声音可以下载，离线时也能重听。"))
                }
            }
            if !alternatives.isEmpty {
                Section {
                    ForEach(alternatives.filter { !NaturalNarrationVoice.isGemini($0.id) }) { voice in
                        choice(voice.displayLabel, id: voice.id, detail: voice.voiceName)
                    }
                    let gemini = alternatives.filter { NaturalNarrationVoice.isGemini($0.id) }
                    if !gemini.isEmpty {
                        DisclosureGroup("Gemini") {
                            ForEach(gemini) { voice in choice(voice.displayLabel, id: voice.id) }
                        }
                    }
                } header: {
                    Text(L("其他云端声音"))
                } footer: {
                    Text(L("使用时需要联网。"))
                }
            }
            Section {
                choice(L("自动匹配语言"), id: "")
                let grouped = Dictionary(grouping: systemVoices, by: \.language)
                if !grouped.isEmpty {
                    DisclosureGroup(L("更多系统声音")) {
                        ForEach(grouped.keys.sorted(), id: \.self) { language in
                            DisclosureGroup(locale.localizedString(forIdentifier: language) ?? language) {
                                ForEach(grouped[language] ?? [], id: \.identifier) { voice in
                                    choice(voice.name, id: voice.identifier)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text(L("本机声音"))
            } footer: {
                Text(L("设备上的系统声音可离线朗读。"))
            }
            if cloudVoices.isEmpty, let notice = speech.naturalVoiceNotice {
                Section { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(L("朗读声音")).navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, id: String, detail: String? = nil) -> some View {
        Button {
            if selectedID != id { speech.chooseVoice(id) }
            dismiss()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).foregroundStyle(.primary)
                    if let detail, detail != title {
                        Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selectedID == id {
                    Image(systemName: "checkmark").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.leafInk).accessibilityHidden(true)
                }
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(selectedID == id ? .isSelected : [])
        .accessibilityIdentifier("reader-speech-voice-\(id.isEmpty ? "system" : id)")
    }
}

private struct ReaderSpeechConsentSheet: View {
    let cloud: CloudLibraryClient
    let ownerID: String
    let onCancel: () -> Void
    let onContinue: () -> Void
    @State private var snapshot: AccountPrivacy?
    @State private var loading = true
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Text(L("朗读时，当前片段和后续少量正文会发送给所选语音服务。你可以随时在「隐私与 AI 服务」关闭云端朗读。"))
                if snapshot?.speechDisclosure == AccountPrivacy.volcengineSpeechDisclosure {
                    Text(L("使用豆包朗读时，待朗读的文字会发送到火山引擎中国区。"))
                }
            }
            Section {
                if loading || saving { ProgressView() }
                if let message { Text(message).foregroundStyle(.secondary) }
                if let snapshot, let grants = snapshot.grantsForEnablingSpeech {
                    Button(L(snapshot.grants.speech ? "继续朗读" : "同意并继续朗读")) {
                        confirm(snapshot, grants: grants)
                    }
                    .disabled(loading || saving)
                    .accessibilityIdentifier("reader-speech-consent-confirm")
                } else if !loading, snapshot == nil {
                    Button(L("重试")) { Task { await load() } }
                }
            }
        }
        .navigationTitle(L("云端朗读")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("取消"), action: onCancel).disabled(saving)
                    .accessibilityIdentifier("reader-speech-consent-cancel")
            }
        }
        .interactiveDismissDisabled(saving)
        .task { await load() }
    }

    private func load() async {
        loading = true; defer { loading = false }
        snapshot = nil; message = nil
        do {
            let current = try await cloud.accountPrivacy(ownerID: ownerID)
            guard !Task.isCancelled else { return }
            snapshot = current
            if current.grantsForEnablingSpeech == nil {
                message = L("目前无法开启云端朗读。请在账号的「隐私与 AI 服务」查看状态。")
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func confirm(_ displayed: AccountPrivacy, grants: AccountPrivacy.Grants) {
        guard !saving, !loading else { return }
        saving = true; message = nil
        Task {
            defer { saving = false }
            do {
                let current: AccountPrivacy
                if displayed.grants.speech {
                    current = try await cloud.accountPrivacy(ownerID: ownerID)
                } else {
                    current = try await cloud.saveAccountPrivacy(grants, stateVersion: displayed.stateVersion,
                        ownerID: ownerID, speechDisclosure: displayed.speechDisclosure)
                }
                guard await cloud.activeAccount()?.id == ownerID else { return }
                guard current.grantsForEnablingSpeech != nil, current.grants.speech,
                      current.speechDisclosure == displayed.speechDisclosure else {
                    await refreshChangedChoice()
                    return
                }
                onContinue()
            } catch {
                if (error as? CloudRequestError)?.status == 409 { await refreshChangedChoice() }
                else { message = error.localizedDescription }
            }
        }
    }

    private func refreshChangedChoice() async {
        await load()
        if message == nil { message = L("语音设置有更新，请重新确认。") }
    }
}

private struct ListeningParagraphHeightKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { _, next in next } }
}

private struct ListeningScrollIntentObserver: UIViewRepresentable {
    let onBrowse: () -> Void
    func makeUIView(context: Context) -> Observer { Observer() }
    func updateUIView(_ view: Observer, context: Context) { view.onBrowse = onBrowse; view.attach() }
    static func dismantleUIView(_ view: Observer, coordinator: ()) { view.detach() }
    final class Observer: UIView {
        var onBrowse: (() -> Void)?
        private weak var scroll: UIScrollView?
        private var reported = false
        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        override func layoutSubviews() { super.layoutSubviews(); attach() }
        func attach() {
            var node = superview
            while let current = node {
                if let candidate = current as? UIScrollView {
                    guard candidate !== scroll else { return }
                    detach(); scroll = candidate; candidate.panGestureRecognizer.addTarget(self, action: #selector(panned(_:))); return
                }
                node = current.superview
            }
        }
        func detach() { scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:))); scroll = nil }
        @objc private func panned(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { reported = false }
            let delta = gesture.translation(in: self)
            if gesture.state == .changed, !reported, abs(delta.y) > 12, abs(delta.y) > abs(delta.x) { reported = true; onBrowse?() }
        }
    }
}

import SwiftUI
import UIKit
import AVFoundation
import LeafhourCore

enum ReaderChrome: Equatable { case asleep, top, progress, tools }

/// Keep the native book surface alive underneath Chat. Repeated tool/status
/// changes must not traverse TextKit/PDFKit while that surface is covered.
/// Preserve the same content position and native view when freezing or returning.
struct ReaderBackgroundSurface<Content: View>: View, Equatable {
    let isCovered: Bool
    private let content: () -> Content
    @State private var frozen: Content?
    init(isCovered: Bool, @ViewBuilder content: @escaping () -> Content) { self.isCovered = isCovered; self.content = content }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.isCovered && rhs.isCovered }
    private var displayed: Content { isCovered ? frozen ?? content() : content() }
    var body: some View {
        displayed.onChange(of: isCovered, initial: true) { _, covered in
            frozen = covered ? content() : nil
        }
    }
}

/// Keep the controls' layout and give the visible branch a fresh native and
/// accessibility lifecycle. The opacity transition stays inside the overlay.
private struct ReaderChromeVisibility: ViewModifier {
    let isVisible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        Group {
            if isVisible { content.transition(.opacity) }
            else { content.hidden().transition(.identity) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isVisible)
    }
}
enum ReaderPanel: Identifiable {
    case contents, search, preferences, appearance, records, tools, listening, time, autoPage, translation, pageTranslation, introduction, readingGuide, bookmarks, conversation, bookInformation, note(SelectedQuote), source(SelectedQuote), passageTranslation(SelectedQuote), companion(SelectedQuote?), share(SelectedQuote?)
    case bookFeed(BookFeedEntry), shareParagraphs(ReaderParagraphBatch), reflection(ReflectionSource)
    var isCompanion: Bool { switch self { case .companion, .conversation, .readingGuide: true; default: false } }
    var isNoteEditor: Bool { if case .note = self { true } else { false } }
    var id: String {
        switch self {
        case .contents: "contents"; case .search: "search"; case .preferences: "preferences"; case .records: "records"
        case .time: "time"; case .appearance: "appearance"; case .tools: "tools"; case .listening: "listening"; case .translation: "translation"; case .pageTranslation: "page-translation"
        case .autoPage: "auto-page"; case .bookFeed: "book-feed"
        case .share(let quote): "share-" + (quote?.id ?? "book")
        case .shareParagraphs: "share-paragraphs"
        case .reflection(let source): "reflection-" + source.id
        case .readingGuide: "reading-guide"; case .bookmarks: "bookmarks"
        case .introduction: "introduction"; case .conversation: "conversation"; case .bookInformation: "book-information"
        case .passageTranslation(let quote): "passage-translation-" + quote.id
        case .note(let quote): "note-" + quote.id; case .source(let quote): "source-" + quote.id
        case .companion(let quote): "companion-" + (quote?.id ?? "current")
        }
    }
}
struct ReaderScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    let systemColorScheme: ColorScheme
    private let feedOwner: String
    var cloud: CloudLibraryClient? = nil
    var library: OfflineLibrary? = nil
    var loadAccountNotes: (() async throws -> ReadingNotesPreview?)? = nil
    private let playback: ListeningPlayback?
    private let onReturnToShelf: (() -> Void)?
    private let returnToConversation: Bool
    var positionConflict = false
    var cloudPosition: ReadingAnchor? = nil
    var resolvePosition: ((Bool) async -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var quietProgressHeight: CGFloat = 16
    @State private var chrome: ReaderChrome = .asleep
    @State private var showsFirstReadingTip: Bool
    @State private var returningToLibrary = false
    @State private var resolvingPosition = false
    @State private var panel: ReaderPanel?
    @State private var surfaceMode = ReaderSurfaceMode.reading
    @State private var hasOpenedListening = false
    @State private var listeningContentsTarget: ReaderListeningContentsTarget?
    @State private var speech = ReaderSpeech()
    @State private var autoPage = ReaderAutoPageController()
    @State private var readerIsTouching = false
    @State private var voiceOverRunning = UIAccessibility.isVoiceOverRunning
    @State private var startAutoPageOnDismiss = false
    @State private var speechNavigationID: UUID?
    @State private var tools = ReaderCloudTools()
    private struct HighlightSelection: Hashable {
        let ownerID: String
        let bookID: String
        let version: String
        let targetLanguage: ReadingLanguage?
        let quotes: [SelectedQuote]
    }
    @State private var pendingHighlights: [HighlightSelection: ReaderHighlightCapture] = [:]
    @State private var highlightSaving = false
    @State private var savedHighlights: [HighlightSelection: String] = [:]
    @State private var viewedTranslations = Set<String>()
    @State private var reading = ReaderReadingContent()
    @State private var guide = ReadingGuideController()
    @State private var readingNavigationID = UUID()
    @State private var conversationAutoLoad = true
    @State private var quickCapture = ReaderQuickCapture()
    @State private var fullScreenAI = false
    @State private var aiQuote: SelectedQuote?
    @State private var aiSpokenTranslationPart: ReaderChatQuotePart?
    @State private var aiParagraphs: ReaderParagraphBatch?
    @State private var aiTargetID: String?
    @State private var citationReturnTurnID: String?
    @State private var expandedSourcesTurnID: String?
    @State private var aiVoiceEntry = false
    @State private var recordingResumeRevision: UInt?
    @State private var aiPullVisual = ReaderAIPullVisual.idle
    @State private var aiPullContext: ReaderQuickQuestionContext?
    @State private var aiPullIntent = UUID()
    @State private var aiPullNavigationID: UUID?
    @State private var aiPullReadingNavigationID: UUID?
    @State private var voiceDrawerPresented = false

    @State private var bookmarkRanges: [ReaderBookmarkVisibleRange] = []
    @State private var bookmarkPull: ReaderBookmarkPullVisual = .idle
    @State private var bookmarkSavedID: UUID?
    @State private var bookmarkConfigurationID: UUID?
    @State private var bookmarkMessage: String?
    @State private var bookmarkSaving = false
    @State private var clockID = UUID()
    @State private var bottomBarFocused = false
    @State private var pagePosition: ReaderPagePosition?
    @State private var progressIndex: ReaderProgressIndex?
    @State private var progressVisible = false
    @State private var progressPulse = UUID()
    @State private var visiblePage: ReaderVisiblePage?
    @State private var recoveryExport: RecordsDocument?
    @State private var exportingRecovery = false
    @State private var recoveryExported = false
    @State private var recoveryExportError: String?
    @State private var selectionDismissalID = UUID()
    @State private var originalRevealNavigationID: UUID?
    @State private var feedVisit: BookFeedVisit
    @State private var feedLanding: BookFeedLanding?
    @State private var feedNavigationID: UUID?
    @State private var feedEmphasis: ReadingAnchor?
    @State private var paragraphCandidate: SelectedQuote?
    @State private var paragraphBatch: ReaderParagraphBatch?
    @State private var paragraphPageRequest: ReaderPageRequest?
    @State private var paragraphDockHeight: CGFloat = 108
    @State private var hasNativeTextSelection = false
    @State private var headerHeight: CGFloat = 44
    private enum ChromeFocus: Hashable { case back, bookInformation, tools }
    @FocusState private var focusedControl: ChromeFocus?
    init(session: ReaderSession, systemColorScheme: ColorScheme, cloud: CloudLibraryClient? = nil, library: OfflineLibrary? = nil, loadAccountNotes: (() async throws -> ReadingNotesPreview?)? = nil,
         positionConflict: Bool = false, cloudPosition: ReadingAnchor? = nil, resolvePosition: ((Bool) async -> Void)? = nil,
         conversationTools: ReaderCloudTools? = nil,
         playback: ListeningPlayback? = nil, initialMode: ReaderSurfaceMode = .reading, opensContents: Bool = false,
         returnToConversation: Bool = false, onReturnToShelf: (() -> Void)? = nil, feedOwner: String = "device",
         introducesReading: Bool = false, feedVisit: BookFeedVisit? = nil) {
        self.session = session; self.systemColorScheme = systemColorScheme; self.cloud = cloud; self.library = library
        self.loadAccountNotes = loadAccountNotes
        self.positionConflict = positionConflict
        self.cloudPosition = cloudPosition
        self.resolvePosition = resolvePosition
        self.playback = playback; self.onReturnToShelf = onReturnToShelf
        self.returnToConversation = returnToConversation
        self.feedOwner = feedOwner
        _speech = State(initialValue: playback?.speech(for: session) ?? ReaderSpeech())
        _surfaceMode = State(initialValue: initialMode)
        let landing = feedVisit?.landing
        _feedVisit = State(initialValue: feedVisit ?? BookFeedVisit())
        _feedLanding = State(initialValue: landing)
        _feedNavigationID = State(initialValue: landing == nil ? nil : session.navigationID)
        _showsFirstReadingTip = State(initialValue: introducesReading && landing == nil)
        _hasOpenedListening = State(initialValue: initialMode == .listening)
        _panel = State(initialValue: opensContents ? .contents : nil)
        _tools = State(initialValue: conversationTools ?? ReaderCloudTools())
        _originalRevealNavigationID = State(initialValue: returnToConversation || landing != nil ? session.navigationID : nil)
    }
    private var hasPDFText: Bool { session.chapter.passages.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var needsPDFSourceFallback: Bool { session.book.kind == .pdf && session.state.preferences.viewMode != .source && !hasPDFText }
    private var paper: Color { Color(uiColor: session.state.preferences.paperColor) }
    // These are page margins. Transient tools overlay the native viewport so
    // showing them keeps TextKit pagination and PDFKit page fitting intact.
    private var readingInsets: UIEdgeInsets {
        let quietBottom = max(24, session.state.preferences.alwaysShowReadingProgress ? quietProgressHeight + 8 : 8)
        return UIEdgeInsets(top: 4, left: 22, bottom: paragraphBatch == nil ? quietBottom : paragraphDockHeight + 10, right: 22)
    }
    private var presentedReader: some View {
        ReaderBackgroundSurface(isCovered: returningToLibrary || panel != nil || surfaceMode == .listening || fullScreenAI || scenePhase != .active) { readingSurface }.equatable()
        .preferredColorScheme(session.state.preferences.colorScheme(following: systemColorScheme))
        .statusBarHidden(true)
        .interactiveDismissDisabled(panel?.isCompanion != true && (session.saving || session.saveError != nil))
        .sheet(item: Binding<ReaderPanel?>(get: {
            guard let panel, panel.id != "contents", panel.id != "listening", panel.id != "book-feed" else { return nil }
            return panel
        }, set: { value in
            if value == nil && (panel?.id == "contents" || panel?.id == "listening" || panel?.id == "book-feed") { return }
            panel = value
        }), onDismiss: {
            bookmarkConfigurationID = nil
            hasNativeTextSelection = false; session.clearTransientSelection(); selectionDismissalID = UUID(); chrome = .asleep
            followVisiblePage()
            if startAutoPageOnDismiss { startAutoPageOnDismiss = false; beginAutoPaging() }
        }) { destination in
            ReaderPanelView(panel: destination, session: session, systemColorScheme: systemColorScheme, speech: speech, tools: tools, cloud: cloud, library: library, loadAccountNotes: loadAccountNotes, reading: reading, readingGuide: guide, activeBookmarkID: bookmarkConfigurationID ?? activeBookmark?.id, currentBookmarkCapture: bookmarkRanges.first?.capture, conversationAutoLoad: conversationAutoLoad,
                onJump: { index, anchor in jumpFromPanel(index, anchor: anchor) }, onCompanion: { showCompanion(currentQuote) },
                autoPage: autoPage, onAutoPageStart: startAutoPaging, onPresent: present, onUserNavigate: { reading.suspendForUserNavigation(); readingNavigationID = UUID() }, onPreparedConversation: presentPreparedGuideConversation,
                onOriginalNoteJump: { index, anchor in jumpFromPanel(index, anchor: anchor, revealingOriginal: true) },
                onOpenAnswerSource: openAnswerSource)
                .modifier(ReaderPanelPresentation(isCompanion: destination.isCompanion, isNoteEditor: destination.isNoteEditor, startsExpanded: destination.id == "time"))
        }
        .alert(session.saveError == nil ? L("阅读提示") : L("阅读记录"), isPresented: Binding(get: { session.message != nil || (session.noteEditorID == nil && session.saveMessage != nil) }, set: { if !$0 { session.message = nil; session.saveMessage = nil } })) {
            if session.saveError != nil {
                Button(L("重试保存")) { session.message = nil; session.saveMessage = nil; session.save() }
            } else {
                Button(L("知道了")) { session.message = nil; session.saveMessage = nil }
            }
        } message: { Text(session.message ?? session.saveMessage ?? "") }
    }
    private var readingSurface: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height.rounded() < 440
            let showingTop = chrome == .top || chrome == .tools
            let showingBottom = chrome == .progress || chrome == .tools
            bookSurface(pageInsets: readingInsets)
                .offset(y: reduceMotion ? 0 : bookmarkPull.displacement)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background { paper.ignoresSafeArea() }
                .overlay(alignment: .top) {
                    if surfaceMode == .reading {
                        readingControls(compact: compact, showingTop: showingTop, showingBottom: showingBottom)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if surfaceMode == .reading && !showingBottom && !showsFirstReadingTip { floatingProgress }
                }
                .overlay(alignment: .bottom) {
                    if showsFirstReadingTip, surfaceMode == .reading, chrome == .asleep,
                       session.selection == nil, panel == nil {
                        firstReadingTip
                            .padding(.horizontal, 16)
                            .padding(.bottom, 10)
                    }
                }
                .overlay(alignment: .top) {
                    if surfaceMode == .reading { chapterLoadingNotice.padding(.top, showingTop ? headerHeight + 6 : 12) }
                }
                .onChange(of: geometry.size) { _, _ in
                    autoPage.pause(.layout)
                    cancelAIPullPreview()
                }
                .onChange(of: dynamicTypeSize) { _, _ in autoPage.pause(.layout) }
        }
    }

    private var firstReadingTip: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "hand.tap")
                .font(.title3)
                .foregroundStyle(Color.leafInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("轻点页面，打开阅读工具")).font(.subheadline.weight(.semibold))
                Text(L("长按选中文字，可写笔记或问松鼠。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button {
                showsFirstReadingTip = false
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("关闭首次阅读提示"))
        }
        .padding(.leading, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: 460, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.10))
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("leafhour-first-reading-tip")
    }

    @ViewBuilder private var chapterLoadingNotice: some View {
        if session.loadingChapter {
            ProgressView(L("正在打开这一章…")).font(.footnote)
                .padding(.vertical, 8).padding(.horizontal, 12).background(.regularMaterial, in: Capsule())
        } else if session.chapterLoadError != nil {
            HStack(spacing: 10) {
                Text(L("暂时打不开这一章")).font(.footnote)
                Button(L("重试")) { session.retryChapter() }.font(.footnote.weight(.semibold))
            }
            .padding(.vertical, 8).padding(.horizontal, 12).background(.regularMaterial, in: Capsule())
        }
    }

    private func readingControls(compact: Bool, showingTop: Bool, showingBottom: Bool) -> some View {
        ZStack(alignment: .top) {
            if chrome == .asleep, activeBookmark != nil {
                VStack { HStack { Spacer(); bookmarkButton }.padding(.trailing, 4); Spacer() }
            }
            if bookmarkPull.feedback != .idle || bookmarkMessage != nil {
                ReaderBookmarkFeedbackView(pull: bookmarkPull, message: bookmarkMessage, canEdit: bookmarkSavedID != nil) {
                    bookmarkConfigurationID = bookmarkSavedID; present(.bookmarks)
                }
                .padding(.top, showingTop ? headerHeight + 6 : 6).padding(.horizontal, 16).zIndex(2)
            }
            VStack(spacing: 0) {
                navigationHeader(compact: compact).padding(.horizontal, 10)
                    .background(paper)
                    .background { chromeTapTarget }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    .modifier(ReaderChromeVisibility(isVisible: showingTop)).allowsHitTesting(showingTop).disabled(!showingTop).accessibilityHidden(!showingTop)
                    .overlay {
                        if !showingTop {
                            Button { wake(.top) } label: { Color.clear.frame(maxWidth: .infinity).frame(height: 44) }.allowsHitTesting(false)
                                .accessibilityLabel(L("显示书名、返回与阅读设置"))
                        }
                    }
                if showingTop { feedReturnControls }
                Spacer()
                ZStack(alignment: .bottom) {
                    ReaderGlassGroup {
                        VStack(spacing: compact ? 0 : 4) {
                            if let batch = paragraphBatch {
                                ReaderParagraphDock(batch: batch, paper: paper,
                                    onTurn: session.state.preferences.navigationMode == .paged ? turnSelectedPage : nil,
                                    onShare: { present(.shareParagraphs(batch)) }, onAI: { discussParagraphs(batch) },
                                    onSave: canSaveHighlight ? { saveHighlight(batch.quotes) } : nil, saveInProgress: highlightSaving, isSaved: isHighlightSaved(batch.quotes),
                                    onDone: closeParagraphSelection)
                                    .onGeometryChange(for: CGFloat.self) { min(220, $0.size.height.rounded(.up)) } action: { paragraphDockHeight = $0 }
                            } else if let quote = session.selection {
                                ReaderSelectionDock(quote: quote, paper: paper, onAI: { showCompanion(quote) },
                                    onNote: { showNote(quote) }, onReflect: { showReflection(quote) }, onSave: canSaveHighlight ? { saveHighlight([quote]) } : nil,
                                    saveInProgress: highlightSaving, isSaved: isHighlightSaved([quote]), onTranslate: { viewedTranslations.insert(quote.anchor.passageID); present(.passageTranslation(quote)) }, onShare: { present(.share(quote)) },
                                    onClear: { session.selection = nil; hasNativeTextSelection = false; selectionDismissalID = UUID() },
                                    onMultiple: paragraphCandidate.flatMap { candidate in
                                        guard ReaderParagraphBatch.sameParagraph(candidate, quote) || candidate.anchor.pageY != nil else { return nil }
                                        return { startParagraphSelection(candidate) }
                                    }, showsTranslation: session.state.preferences.viewMode != .translation,
                                    quickAI: AnyView(quickAIControl(unframed: false, selectedQuote: quote)))
                            } else {
                                HStack {
                                    Text(progressCaption).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                        .accessibilityLabel(progressDescription).accessibilityIdentifier("reader-progress-caption")
                                    Spacer()
                                    quickAIControl
                                }.padding(.horizontal, 6).padding(.bottom, 4)
                                ReaderReadingTransport(canPreviousChapter: session.chapterIndex > 0,
                                    canNextChapter: session.chapterIndex + 1 < session.book.chapters.count,
                                    onPreviousChapter: { jumpChapter(-1) }, onNextChapter: { jumpChapter(1) },
                                    onTranslatePage: { present(.pageTranslation) }, translationPreparing: translationPreparing, translationStatus: translationStatus,
                                    translationFollowing: reading.isFollowing || reading.automaticEnabled)
                                ReaderBottomBar(
                                    paper: paper, mode: .reading,
                                    chapterAccessibilityValue: progressDescription,
                                    listeningAccessibilityHint: speech.playing ? L("正在朗读，打开听书控制") : speech.paused ? L("听书已暂停，打开后可继续") : L("打开听书控制，点击播放后才开始"),
                                    onContents: { VideoAcceptanceFixture.traceReaderNavigation("reading-bar.contents"); present(.contents) },
                                    onRead: { VideoAcceptanceFixture.traceReaderNavigation("reading-bar.read"); autoPage.pause(.interaction); speech.pause(); progressVisible = false; chrome = .asleep },
                                    onListen: { present(.listening) },
                                    onAppearance: { present(.appearance) },
                                    onTypography: { present(.preferences) },
                                    onInteraction: { autoPage.pause(.interaction); clockID = UUID() },
                                    onFocusChange: { bottomBarFocused = $0; clockID = UUID() },
                                    controlsVisible: showingBottom
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, compact ? 4 : 6)
                    .background {
                        // Paper fades in before the floating controls so source
                        // ink never competes through the spaces between pills.
                        LinearGradient(stops: [.init(color: paper.opacity(0), location: 0),
                                               .init(color: paper, location: 0.35),
                                               .init(color: paper, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .padding(.top, -8).ignoresSafeArea(edges: .bottom)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .background { chromeTapTarget }
                    .modifier(ReaderChromeVisibility(isVisible: showingBottom || session.selection != nil || paragraphBatch != nil))
                    .allowsHitTesting(showingBottom || session.selection != nil || paragraphBatch != nil)
                    .disabled(!showingBottom && session.selection == nil && paragraphBatch == nil)
                    if !showingBottom && session.selection == nil && paragraphBatch == nil {
                        HStack(alignment: .bottom) {
                            quietReadingControl
                            Spacer(minLength: 0)
                        }.padding(.leading, 12).padding(.bottom, 4)
                    }
                }
            }
        }
    }

    private var chromeTapTarget: some View {
        // Gaps inside a visible toolbar must not turn the page underneath it.
        Color.clear.contentShape(Rectangle())
            .onTapGesture { clockID = UUID() }
            .accessibilityHidden(true)
    }

    @ViewBuilder private func bookSurface(pageInsets: UIEdgeInsets) -> some View {
        if session.book.kind == .pdf && (session.state.preferences.viewMode == .source || needsPDFSourceFallback) {
            PDFReadingView(session: session, pageInsets: pageInsets, selectionDismissalID: selectionDismissalID, onSelection: { quote in
                // PDFView can synchronously notify while its native selection is being cleared.
                guard paragraphBatch == nil else { return }
                if quote != nil || session.selection != nil { session.selection = quote }
                if quote != nil { session.protectOpeningPosition(); speech.userNavigated() }
            }, onParagraphCandidate: receiveParagraphCandidate, paragraphBatch: paragraphBatch, onToggleParagraph: toggleParagraph,
                onWake: wake, onReadingScroll: readingDidScroll, onPageChange: { pagePosition = $0 }, onVisiblePage: receiveVisiblePage,
                preparesFollowingTranslations: reading.needsAutomaticPagePreview(session, navigation: readingNavigationID),
                speechHighlight: speech.inlineHighlight, followsSpeech: speech.following && !speech.readerIsInteracting,
                onReadingPosition: { speech.updateVisible($0) }, onTouchActivity: readingTouchChanged,
                isReadingSurfaceActive: !returningToLibrary && surfaceMode == .reading && panel == nil && !fullScreenAI && !voiceDrawerPresented && scenePhase == .active,
                isSurfaceVisible: surfaceMode == .reading,
                pageRequest: paragraphPageRequest ?? autoPage.pageRequest, onPageRequestResult: receivePageRequest, onBookmark: addBookmark, onBookmarkPull: receiveBookmarkPull, onBookmarkViewport: { bookmarkRanges = $0 },
                onAIPullBegin: beginAIPull, onAIPull: receiveAIPull, onAIPullCommit: commitAIPull, onAIPullCancel: cancelAIPullPreview)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if needsPDFSourceFallback {
                    Text(L("此页没有可对照文字，先显示原页。"))
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24).padding(.vertical, 8).background(paper)
                        .accessibilityIdentifier("reader-pdf-source-fallback")
                }
            }
            // PDFKit's page controller scales into its complete bounds.
            // Give it an unobscured page instead of covering source lines.
            .padding(.top, session.state.preferences.navigationMode == .paged ? pageInsets.top : 0)
            .padding(.bottom, session.state.preferences.navigationMode == .paged || needsPDFSourceFallback ? pageInsets.bottom : 0)
        } else {
            TextReadingView(session: session, pageInsets: pageInsets, selectionDismissalID: selectionDismissalID, onNote: { showNote($0) }, onSource: { present(.source($0)) }, onExplain: { showCompanion($0) }, onWake: wake, onReadingScroll: readingDidScroll,
                onTranslate: { viewedTranslations.insert($0.anchor.passageID); present(.passageTranslation($0)) },
                onShare: { present(.share($0)) },
                onSelectionChange: { quote, active in
                    guard paragraphBatch == nil else { return }
                    session.selection = quote; hasNativeTextSelection = active
                    if active { session.protectOpeningPosition(); speech.userNavigated() }
                }, onParagraphCandidate: receiveParagraphCandidate, paragraphBatch: paragraphBatch, onToggleParagraph: toggleParagraph,
                onPageChange: { pagePosition = $0 }, onVisiblePage: receiveVisiblePage,
                preparesFollowingTranslations: reading.needsAutomaticPagePreview(session, navigation: readingNavigationID),
                translatingPassageIDs: reading.automaticPending, revealedTranslationIDs: reading.automaticArrivals,
                speechHighlight: speech.inlineHighlight, followsSpeech: speech.following && !speech.readerIsInteracting,
                onReadingPosition: { speech.updateVisible($0) }, onTouchActivity: readingTouchChanged,
                isReadingSurfaceActive: !returningToLibrary && surfaceMode == .reading && panel == nil && !fullScreenAI && !voiceDrawerPresented && scenePhase == .active,
                isSurfaceVisible: surfaceMode == .reading, translatedPassageIDs: viewedTranslations, originalRevealNavigationID: originalRevealNavigationID, feedEmphasis: feedEmphasis,
                pageRequest: paragraphPageRequest ?? autoPage.pageRequest, onPageRequestResult: receivePageRequest, onBookmark: addBookmark, onBookmarkPull: receiveBookmarkPull, onBookmarkViewport: { bookmarkRanges = $0 }, onBookmarkCapture: { addBookmark(capture: $0) },
                onAIPullBegin: beginAIPull, onAIPull: receiveAIPull, onAIPullCommit: commitAIPull, onAIPullCancel: cancelAIPullPreview)
        }
    }
    @ViewBuilder private var floatingProgress: some View {
        if panel == nil && session.selection == nil && paragraphBatch == nil && !hasNativeTextSelection && (progressVisible || session.state.preferences.alwaysShowReadingProgress) {
            Text(progressCaption).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(paper.opacity(0.96), in: Capsule())
                .padding(.trailing, 18)
                .padding(.bottom, 8)
                .allowsHitTesting(false).accessibilityLabel(progressDescription)
                .accessibilityIdentifier("reader-progress-caption")
        }
    }
    private var translationForeground: Bool {
        !returningToLibrary && scenePhase == .active && surfaceMode == .reading && panel?.isCompanion != true && panel?.id != "book-feed" && !fullScreenAI && !voiceDrawerPresented
    }
    private var readingRefreshKey: String {
        "\(session.chapter.id):\(session.state.preferences.viewMode.rawValue):\(session.translationSettings):\(session.packageVerificationPending):\(translationForeground)"
    }
    private var navigationReader: some View {
        NavigationStack {
            ZStack {
                presentedReader
                    .allowsHitTesting(!returningToLibrary && surfaceMode == .reading && panel == nil && !voiceDrawerPresented)
                    .accessibilityHidden(surfaceMode != .reading || panel?.id == "contents" || voiceDrawerPresented)
                if hasOpenedListening {
                    ReaderListeningPanel(session: session, speech: speech, quickAI: AnyView(quickAIControl(unframed: true)), quickCapture: quickCapture,
                        isActive: !returningToLibrary && surfaceMode == .listening && panel == nil && !fullScreenAI,
                        isPresented: surfaceMode == .listening, contentsTarget: listeningContentsTarget,
                        onRead: returnToReading, onContents: { present(.contents) },
                        onBack: playback == nil ? nil : { Task { await finishAndDismiss() } },
                        onStop: { if playback?.owns(speech) == true { playback?.stop() } else { speech.stop() } },
                        canEndListening: playback?.owns(speech) == true, onAskSentence: askSpokenSentence)
                        .allowsHitTesting(surfaceMode == .listening && panel == nil)
                        .accessibilityHidden(surfaceMode != .listening || panel?.id == "contents")
                }
            }
            .background(paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(session.state.preferences.colorScheme(following: systemColorScheme))
        .statusBarHidden(true)
        .overlay {
            if panel?.id == "contents" {
                ReaderContentsOverlay(session: session, onJump: { index, anchor in
                    reading.suspendForUserNavigation(); readingNavigationID = UUID()
                    if surfaceMode == .listening {
                        listeningContentsTarget = ReaderListeningContentsTarget(chapterIndex: index, anchor: anchor)
                    } else {
                        speech.userNavigated(); session.go(to: index, anchor: anchor)
                    }
                    closeContents()
                    session.recordReadingInteraction()
                }, onClose: closeContents, cloud: cloud, library: library,
                   onBookFeed: surfaceMode == .reading ? { entry in
                       reading.suspendForUserNavigation()
                       reading.setForeground(false)
                       present(.bookFeed(entry))
                   } : nil, requestTitle: { reading.requestAutomaticTitle($0, session: session, cloud: cloud) })
            }
        }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                if quickCapture.entryMode == .held && !voiceDrawerPresented {
                    ReaderVoiceCaptureBar(capture: quickCapture, paper: paper)
                }
                ReaderAIVoiceDrawer(capture: quickCapture, visual: aiPullVisual,
                    isPresented: voiceDrawerPresented, paper: paper,
                    onCancel: cancelVoiceDrawer, onSend: { quickCapture.finish() })
            }
        }
    }
    private func settleAtFeedSource(_ landing: BookFeedLanding) {
        showsFirstReadingTip = false
        progressVisible = false
        chrome = .asleep
        speech.pause()
        speech.userNavigated()
        if landing.listen { present(.listening) }
    }

    private func returnToReading() {
        VideoAcceptanceFixture.traceReaderNavigation("reader.return-to-reading")
        guard !returningToLibrary else { return }
        speech.pause(); surfaceMode = .reading; panel = nil; clockID = UUID()
        chrome = feedLanding == nil ? .tools : .asleep
        if listeningContentsTarget?.original == true, speech.highlight == nil, !speech.paused,
           feedLanding?.source.anchor == listeningContentsTarget?.anchor {
            feedNavigationID = session.navigationID
        }
        listeningContentsTarget = nil
        playback?.preferReader(true, for: speech)
        locateSpokenSentence()
        session.setReadingVisible(scenePhase == .active && !fullScreenAI)
        reading.setForeground(translationForeground)
    }
    private func closeContents() {
        VideoAcceptanceFixture.traceReaderNavigation("reader.close-contents")
        panel = nil; chrome = .tools; clockID = UUID()
        session.setReadingVisible(scenePhase == .active && surfaceMode == .reading && !speech.playing && !fullScreenAI)
    }
    private var feedPresentation: Binding<BookFeedEntry?> {
        Binding(get: {
            guard case .bookFeed(let entry) = panel else { return nil }
            return entry
        }, set: { value in
            if value == nil && panel?.id == "book-feed" { panel = nil }
        })
    }

    private var trackedReader: some View {
        navigationReader
        .fullScreenCover(isPresented: $fullScreenAI, onDismiss: {
            chrome = .asleep
            session.setReadingVisible(!returningToLibrary && scenePhase == .active && surfaceMode == .reading && panel == nil && !speech.playing)
            reading.setForeground(translationForeground)
            followSpeechChapter()
        }) {
            NavigationStack {
                ReaderConversationPanel(session: session, tools: tools, cloud: cloud, selection: aiQuote, paragraphBatch: aiParagraphs, library: library,
                                        readingGuide: !aiVoiceEntry && aiTargetID == nil && tools.pendingQuickRecording == nil && tools.quickVoiceDraft == nil ? guide : nil, targetTurnID: aiTargetID,
                                        startsAtLatest: aiVoiceEntry, onOpenSource: openAnswerSource, expandedSourcesTurnID: expandedSourcesTurnID,
                                        spokenTranslationPart: aiSpokenTranslationPart)
                    .toolbar { ToolbarItem(placement: .cancellationAction) {
                        Button { fullScreenAI = false } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                            .accessibilityLabel(L("继续读")).accessibilityIdentifier("reader-chat-return")
                    } }
            }.preferredColorScheme(session.state.preferences.colorScheme(following: systemColorScheme))
                .environment(\.readerContinueReading, { fullScreenAI = false })
        }
        .fullScreenCover(item: feedPresentation, onDismiss: {
            if panel == nil { followVisiblePage() }
        }) { entry in
            BookFeedScreen(book: session.book, owner: feedOwner, entry: entry, cloud: cloud,
                           visit: feedVisit, onContinue: { landing in
                               guard session.followBookFeedSource(landing.source) else { return false }
                               readingNavigationID = UUID()
                               feedLanding = landing
                               feedNavigationID = session.navigationID
                               originalRevealNavigationID = session.navigationID
                               panel = nil
                               settleAtFeedSource(landing)
                               return true
                           })
            .preferredColorScheme(session.state.preferences.colorScheme(following: systemColorScheme))
        }
        .onAppear {
            if let pending = feedVisit.landing {
                feedVisit.landing = nil
                settleAtFeedSource(pending)
            }
        }
        .modifier(ReaderTimeTracking(session: session, visible: !returningToLibrary && scenePhase == .active && surfaceMode == .reading && panel == nil && !fullScreenAI && !speech.playing))
        .safeAreaInset(edge: .top, spacing: 0) { remotePositionNotice }
        .task(id: feedNavigationID) {
            guard let id = feedNavigationID, id == session.navigationID, surfaceMode == .reading else {
                feedEmphasis = nil
                return
            }
            feedEmphasis = feedLanding?.source.anchor
            do { try await Task.sleep(for: .milliseconds(1600)) } catch { return }
            if feedNavigationID == id { feedEmphasis = nil }
        }
        .onChange(of: autoPageConditions, initial: true) { _, conditions in autoPage.update(conditions, navigationID: session.navigationID) }
        .onChange(of: session.navigationID) { _, id in
            if feedNavigationID != id { feedNavigationID = nil }
            invalidateAIVoiceSource()
            reading.suspendForUserNavigation()
            bookmarkRanges = []; bookmarkPull = .idle; bookmarkMessage = nil; bookmarkSavedID = nil; bookmarkConfigurationID = nil
            autoPage.update(autoPageConditions, navigationID: id)
        }
        .onChange(of: session.state.preferences) { old, new in
            if old != new { autoPage.pause(.layout) }
            if old.speechSpeed != new.speechSpeed { speech.speed = new.speechSpeed }
        }
    }
    private var progressTrackedReader: some View {
        trackedReader
        .task(id: session.book.sourceVersion) {
            let book = session.book
            let index = await Task.detached(priority: .utility) { ReaderProgressIndex(book: book) }.value
            if !Task.isCancelled { progressIndex = index }
        }
        .task(id: progressPulse) {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { progressVisible = false }
        }
    }
    private var translationTrackedReader: some View {
        progressTrackedReader
        .onChange(of: session.translationSettings) { _, _ in
            reading.translationSettingsChanged(session); tools.consent = nil; speech.stop()
        }
        .task(id: readingRefreshKey) { await refreshReadingContent() }
        .onChange(of: session.state.preferences.viewMode) { _, mode in
            closeParagraphSelection()
            speech.stop()
            readerIsTouching = false; speech.readerIsInteracting = false
            if mode == .source { reading.stop(); reading.cancelAutomatic(disarm: true); reading.offerFirstPassage = false }
            selectionDismissalID = UUID()
        }
        .onChange(of: tools.completedTranslation) { _, row in
            if let row { session.updateTranslations(ReaderReadingContent.translations([row], targetLanguage: session.translationSettings.targetLanguage)) }
        }
        .onChange(of: translationForeground) { _, active in
            reading.setForeground(active)
            if active { followVisiblePage() }
        }
        .onChange(of: reading.automaticEnabled) { _, enabled in
            if enabled { followVisiblePage() }
        }
        .onChange(of: reading.followingContinuation) { _, _ in followVisiblePage() }
    }
    private var synchronizedReader: some View {
        translationTrackedReader
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in voiceOverRunning = UIAccessibility.isVoiceOverRunning }
        .onChange(of: quickCapture.phase) { _, phase in
            if quickCapture.isCapturing { session.protectOpeningPosition() }
            if phase == .idle {
                if quickCapture.error == nil { voiceDrawerPresented = false; aiPullIntent = UUID(); aiPullContext = nil; aiPullVisual = .idle }
                if scenePhase == .active { resumeAfterQuickCapture(); clockID = UUID() }
            }
        }
        .onChange(of: focusedControl) { _, _ in clockID = UUID() }
        .onChange(of: session.selection?.id) { _, _ in clockID = UUID() }
        .onChange(of: hasNativeTextSelection) { _, _ in clockID = UUID() }
        .onChange(of: chrome) { _, value in
            clockID = UUID()
            if value == .asleep { focusedControl = nil; bottomBarFocused = false }
        }
        .onChange(of: session.chapterIndex) { _, _ in
            hasNativeTextSelection = false
            let belongsToSpeech = speechNavigationID == session.navigationID
            if belongsToSpeech { speechNavigationID = nil }
            if !belongsToSpeech && (speech.playing || speech.paused) { speech.userNavigated() }
            reading.enteredChapter(session.chapter.id)
            if chrome == .progress || chrome == .tools { clockID = UUID() }
        }
        .onChange(of: speech.inlineHighlight) { _, _ in followSpeechChapter() }
        .onChange(of: speech.following) { _, _ in followSpeechChapter() }
        .onChange(of: session.contentRevision) { _, _ in speech.contentChanged() }
        .onChange(of: session.state.preferences.translationVariant) { _, _ in speech.stop() }
        .onChange(of: panel?.isCompanion) { _, active in
            if active == true { speech.pause() }
        }
        .sensoryFeedback(.selection, trigger: panel?.id)
        .task(id: clockID) { await settleChrome() }
        .onChange(of: scenePhase) { _, phase in
            quickCapture.applicationStateChanged(active: phase == .active, background: phase == .background)
            if phase != .active { cancelAIPullPreview(); recordingResumeRevision = nil }
            else { followSpeechChapter(); Task { await tools.reconcileQuickQuestion(cloud: cloud) } }
            if phase != .active { readerIsTouching = false; speech.readerIsInteracting = false; speech.applicationDidBackground(); session.save(); chrome = .asleep }
        }
    }
    var body: some View {
        let _ = interfaceLocale
        Group {
            if let error = session.packageVerificationError { recoveryNotice(error) }
            else { synchronizedReader }
        }
        .onChange(of: session.packageVerificationError) { _, error in
            if error != nil {
                if playback?.owns(speech) == true { playback?.stop() }
                invalidateAIVoiceSource(); releaseReadingResources(); panel = nil; session.setReadingVisible(false)
            }
        }
        .task(id: "natural:\(session.book.id):\(session.book.cloud?.contentVersion ?? "device"):\(session.book.cloud?.ownerID ?? "device")") {
            await speech.prepareNaturalVoices(session, cloud: cloud)
        }
        .task(id: speechArtworkKey) {
            guard !returningToLibrary, session.packageVerificationError == nil else { return }
            let scheme = session.state.preferences.colorScheme(following: systemColorScheme)
            await speech.prepareArtwork(session, cloud: cloud, library: library, traits: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        }
        .task(id: "\(session.book.sourceVersion):\(session.packageVerificationPending):\(scenePhase):\(returningToLibrary)") {
            guard !returningToLibrary, scenePhase == .active, !session.packageVerificationPending, session.packageVerificationError == nil else { guide.cancel(); return }
            await guide.prepare(session: session, library: library, cloud: cloud)
        }
        .task(id: bookmarkMessage) {
            guard bookmarkMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(voiceOverRunning ? 10 : 5)) } catch { return }
            guard !Task.isCancelled else { return }; bookmarkMessage = nil
        }
        .onChange(of: speech.speed) { _, _ in if playback?.owns(speech) == true { playback?.persist() } }
        .onChange(of: speech.voiceID) { _, _ in if playback?.owns(speech) == true { playback?.persist() } }
        .onAppear {
            playback?.connect(session, speech: speech, library: library)
            quickCapture.applicationStateChanged(active: scenePhase == .active, background: scenePhase == .background)
            configureReading()
            followSpeechChapter()
        }
        .onChange(of: "\(session.book.id):\(session.book.sourceVersion):\(session.book.cloud?.ownerID ?? tools.captureOwnerID ?? "")") { _, _ in
            invalidateAIVoiceSource()
        }
        .task(id: "\(session.book.id):\(session.book.sourceVersion):\(session.packageVerificationPending):\(session.packageVerificationError ?? "")") {
            await tools.restoreQuickQuestion(session, cloud: cloud, library: library)
            await tools.reconcileQuickQuestion(cloud: cloud)
            guard !Task.isCancelled, !session.packageVerificationPending, session.packageVerificationError == nil else { return }
            await tools.sendQuickVoiceDraft(cloud: cloud, includeRetainedDraft: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                let revision = quickCapture.audioIntentRevision
                recordingResumeRevision = nil; quickCapture.interrupt(audioIntentRevision: revision)
            }
        }
        .onDisappear {
            if session.packageVerificationPending || session.packageVerificationError != nil { tools.invalidateQuickVoiceSource() }
            if !fullScreenAI { invalidateAIVoiceSource(); recordingResumeRevision = nil; releaseReadingResources() }
        }
    }
    private func recoveryNotice(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
            Text(L("书籍文件需要修复")).font(.title2)
            Text(error).font(.body).foregroundStyle(.secondary)
            Text(session.packageRecoveryRetained
                 ? L("刚才的阅读位置、笔记与草稿已单独保留。请回书房，在书籍详情中修复文件。")
                 : L("当前记录仍保留在这里。请先导出笔记与草稿，再返回书房修复文件。"))
                .font(.footnote).foregroundStyle(.secondary)
            Button(L("导出笔记与草稿"), systemImage: "square.and.arrow.up") {
                do {
                    recoveryExport = RecordsDocument(data: try JSONEncoder().encode(RecordsBackup(book: session.book, state: session.openingRecoverySnapshot)))
                    exportingRecovery = true
                } catch { recoveryExportError = error.localizedDescription }
            }.frame(minHeight: 44)
            Button(L("返回书房")) { dismiss() }.frame(minHeight: 44)
                .disabled(!session.packageRecoveryRetained && !recoveryExported)
            if let recoveryExportError { Text(recoveryExportError).font(.footnote).foregroundStyle(.secondary) }
        }.padding(28).frame(maxWidth: 560, maxHeight: .infinity, alignment: .leading)
            .frame(maxWidth: .infinity).background(paper.ignoresSafeArea())
            .interactiveDismissDisabled(!session.packageRecoveryRetained && !recoveryExported)
            .accessibilityIdentifier("reader-opening-recovery")
            .fileExporter(isPresented: $exportingRecovery, document: recoveryExport, contentType: .json, defaultFilename: "Leafhour-recovered-records") { result in
                switch result {
                case .success: recoveryExported = true; recoveryExportError = nil
                case .failure(let error): recoveryExportError = error.localizedDescription
                }
            }
    }
    private func releaseReadingResources() {
        autoPage.stop(); speech.readerIsInteracting = false
        if playback?.owns(speech) != true { speech.releasePresentation() }
        reading.stop(); reading.cancelAutomatic(disarm: true); guide.cancel()
        reading.requestPreparation = nil; reading.requestPassagePreparation = nil; reading.confirmPreparation = nil; reading.requestFollowingPreparation = nil
    }
    @ViewBuilder private var feedReturnControls: some View {
        if chrome == .tools, surfaceMode == .reading, panel == nil, !fullScreenAI,
                  feedLanding != nil, !positionConflict, let entry = BookFeedCatalog.entry(for: session.book) {
            HStack {
                Button(BookFeedText("回到活页", "Back to cards")(InterfaceLanguage.current())) {
                    reading.suspendForUserNavigation()
                    reading.setForeground(false)
                    present(.bookFeed(entry))
                }.frame(minHeight: 44).accessibilityIdentifier("reader-back-to-feed")
                Spacer()
                if session.bookFeedReturnAnchor != nil {
                    Button(BookFeedText("回到之前的位置", "Previous position")(InterfaceLanguage.current())) {
                        reading.suspendForUserNavigation()
                        speech.userNavigated()
                        session.returnFromBookFeedSource()
                        feedLanding = nil
                        chrome = .asleep
                    }.frame(minHeight: 44).accessibilityIdentifier("reader-book-feed-undo")
                }
            }.font(.subheadline).buttonStyle(.borderless)
                .frame(minHeight: 44).padding(.horizontal, 20).background(paper)
        }
    }

    @ViewBuilder private var remotePositionNotice: some View {
        if let turnID = citationReturnTurnID, surfaceMode == .reading, panel == nil, !fullScreenAI {
            HStack(spacing: 8) {
                Button(L("返回回答"), systemImage: "arrow.uturn.backward") {
                    _ = session.returnFromLookup()
                    showCompanion(nil, reopenAnswer: turnID)
                }
                    .font(.caption.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("reader-back-to-answer")
                if session.isInLookup {
                    Button(BookFeedText("回到之前的位置", "Previous position")(InterfaceLanguage.current())) {
                        _ = session.returnFromLookup()
                        citationReturnTurnID = nil
                        readingNavigationID = UUID()
                        speech.userNavigated()
                    }
                    .font(.caption).frame(minHeight: 44)
                    .accessibilityIdentifier("reader-return-lookup")
                }
                Spacer(minLength: 0)
                Button(L("继续读")) { _ = session.keepLookupPosition(); citationReturnTurnID = nil }
                    .font(.caption).frame(minHeight: 44)
                    .accessibilityIdentifier("reader-keep-source")
            }.padding(.horizontal, 16).background(paper)
        } else if positionConflict, let resolvePosition, surfaceMode == .reading, panel == nil, !fullScreenAI {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("阅读位置不同")).font(.caption)
                    if let cloudPosition, let location = session.readingPositionLocation(cloudPosition) {
                        let paragraph = location.paragraphNumber.map { L("第 \($0) 段") }
                        let detail = [location.chapterTitle, paragraph].compactMap { $0 }.joined(separator: " · ")
                        Label {
                            Text(verbatim: detail).lineLimit(1)
                        } icon: { Image(systemName: "icloud") }
                        .font(.caption2)
                        .accessibilityLabel(L("云端位置"))
                        .accessibilityValue(detail)
                        .accessibilityIdentifier("reader-position-cloud-location")
                    }
                }.foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Menu {
                    Button(L("从云端位置继续")) { resolveReadingPosition(false, using: resolvePosition) }
                    Button(L("使用此设备的位置")) { resolveReadingPosition(true, using: resolvePosition) }
                } label: {
                    Group {
                        if resolvingPosition {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L("选择阅读位置")).font(.caption.weight(.semibold))
                        }
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel(L(resolvingPosition ? "正在同步书房…" : "选择阅读位置"))
                .accessibilityIdentifier("reader-position-choice")
                .disabled(resolvingPosition)
            }.padding(.horizontal, 16).background(paper)
        } else if session.openingPositionUndo != nil {
            HStack(spacing: 8) {
                Text(L("已从另一台设备继续")).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(L("仍用此设备")) { session.undoOpeningPosition() }
                    .font(.caption).frame(minHeight: 44)
                    .accessibilityIdentifier("reader-resume-undo")
            }.padding(.horizontal, 16).background(paper)
                .task(id: session.openingPositionUndo?.key) {
                    let anchor = session.openingPositionUndo
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    if session.openingPositionUndo == anchor { session.openingPositionUndo = nil }
                }
        }
    }
    private func resolveReadingPosition(_ useDevice: Bool, using resolve: @escaping (Bool) async -> Void) {
        guard !resolvingPosition else { return }
        resolvingPosition = true
        Task {
            defer { resolvingPosition = false }
            await resolve(useDevice)
        }
    }

    private func settleChrome() async {
        guard chrome != .asleep, surfaceMode == .reading else { return }
        do { try await Task.sleep(for: .seconds(6)) } catch { return }
        guard !Task.isCancelled, !returningToLibrary, !bottomBarFocused, focusedControl == nil, panel == nil,
              session.selection == nil, paragraphBatch == nil, !hasNativeTextSelection, !quickCapture.isPressed, quickCapture.canBegin, !UIAccessibility.isVoiceOverRunning else { return }
        sleepChrome()
    }
    private func configureReading() {
        guard !returningToLibrary, session.packageVerificationError == nil else { return }
        speech.speed = session.state.preferences.speechSpeed
        autoPage.setInterval(session.state.preferences.autoPageInterval)
        tools.configure(library: library, localBookID: session.book.id)
        reading.setForeground(translationForeground)
        reading.requestFollowingPreparation = { present(.pageTranslation) }
        let reading = reading, session = session, cloud = cloud, library = library
        reading.requestPreparation = { [weak reading] in
            guard let reading else { return }
            Task { await reading.prepare(session, cloud: cloud, library: library, scope: .chapter) }
        }
        reading.requestPassagePreparation = { [weak reading] in
            guard let reading else { return }
            Task { await reading.prepare(session, cloud: cloud, library: library, scope: .passage) }
        }
        reading.confirmPreparation = { [weak reading] run in reading?.confirm(run, session: session, cloud: cloud, library: library) }
    }
    private func refreshReadingContent() async {
        guard translationForeground, !session.packageVerificationPending, session.packageVerificationError == nil else { return }
        await reading.refresh(session, cloud: cloud, library: library)
        guard !Task.isCancelled, translationForeground else { return }
        if reading.automaticEnabled { followVisiblePage(); return }
        if panel == nil {
            await reading.follow(session, cloud: cloud, library: library, page: visiblePage, userNavigationID: readingNavigationID)
        }
        guard panel?.id != "page-translation", !session.followingTranslationEnabled, reading.offerFirstPassage, session.state.preferences.viewMode != .source else { return }
        reading.offerFirstPassage = false
        if session.book.cloud != nil {
            await reading.prepare(session, cloud: cloud, library: library, scope: .passage)
        }
    }
    private func followSpeechChapter() {
        guard !returningToLibrary, scenePhase == .active, surfaceMode == .reading, panel == nil, !fullScreenAI,
              speech.following, speech.playing || speech.paused, !hasNativeTextSelection, !speech.readerIsInteracting,
              let highlight = speech.inlineHighlight, highlight.location.chapterID != session.chapter.id,
              let index = session.book.chapters.firstIndex(where: { $0.id == highlight.location.chapterID }) else { return }
        let offset = highlight.location.layer == "original" ? SourceTextOffsets(highlight.location.snapshot).scalarOffset(forUTF16Offset: highlight.location.utf16Offset) : 0
        session.go(to: index, anchor: ReadingAnchor(chapterID: highlight.location.chapterID, passageID: highlight.location.passageID, characterOffset: offset))
        speechNavigationID = session.navigationID
    }
    private func locateSpokenSentence() {
        guard speech.highlight != nil else { return }
        speech.following = true
        followSpeechChapter()
    }

    private func askSpokenSentence() {
        guard let quote = speech.currentSentenceQuote(in: session) else { return }
        showCompanion(quote.selection, spokenTranslationPart: quote.translatedPart, isSpokenSentence: true)
    }

    private var translationPreparing: Bool {
        session.state.preferences.viewMode != .source
            && (!reading.automaticPending.isEmpty || reading.running || (reading.isFollowing && (reading.loading || reading.refreshing)))
    }
    private var translationStatus: String? {
        guard session.state.preferences.viewMode != .source else { return nil }
        if reading.running && reading.totalCount > 0 {
            return L("正在翻译 · \(reading.completedCount)/\(reading.totalCount)")
        }
        if translationPreparing { return L("正在准备译文") }
        if reading.error != nil || reading.visibleTranslationNeedsCheck { return L("查看翻译问题") }
        if reading.isFollowing { return L("随读翻译已开启") }
        return nil
    }
    private var quietReadingControl: some View {
        HStack(spacing: 8) {
            if let status = translationStatus, !reading.automaticEnabled && translationPreparing || reading.error != nil || reading.visibleTranslationNeedsCheck {
                Button { present(.pageTranslation) } label: {
                    Image(systemName: translationPreparing ? "hourglass" : "exclamationmark.circle")
                        .font(.caption)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(status)
                .accessibilityHint(L("打开翻译设置"))
                .accessibilityIdentifier(translationPreparing ? "reader-translation-preparing" : "reader-translation-problem")
            }
            if autoPage.showsStatus && !speech.playing && !speech.paused {
                ReaderAutoPageStatusControl(controller: autoPage, onContinue: startAutoPaging, onSettings: { present(.autoPage) })
            }
        }.padding(.horizontal, 16)
    }
    @ViewBuilder private func navigationHeader(compact: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize && !compact {
            VStack(spacing: 0) {
                HStack {
                    backButton(compact: false)
                    Spacer(minLength: 8)
                    bookmarkButton
                    moreButton(compact: false)
                }
                bookTitleButton(compact: false)
            }
        } else {
            HStack(spacing: 4) {
                backButton(compact: compact)
                bookTitleButton(compact: compact)
                bookmarkButton
                moreButton(compact: compact)
            }
        }
    }
    private var activeBookmark: ReaderBookmark? { session.bookmarks(in: bookmarkRanges).first }
    private var bookmarkButton: some View {
        Button {
            if let activeBookmark { bookmarkConfigurationID = activeBookmark.id; present(.bookmarks) }
            else if let capture = bookmarkRanges.first?.capture { addBookmark(capture: capture) }
        } label: {
            Image(systemName: activeBookmark == nil ? "bookmark" : "bookmark.fill")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(activeBookmark?.color.swiftUIColor ?? Color.leafInk)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(bookmarkSaving || session.packageVerificationError != nil || bookmarkRanges.isEmpty)
            .accessibilityLabel(activeBookmark == nil ? L("添加当前位置书签") : L("编辑本页书签"))
            .accessibilityValue(activeBookmark.map { session.isBookmarkPersisted(id: $0.id) ? $0.color.name : L("书签尚未保存") } ?? L("尚未添加"))
            .accessibilityIdentifier("reader-bookmark")
            .contextMenu { Button(L("查看本书书签"), systemImage: "bookmark") { bookmarkConfigurationID = nil; present(.bookmarks) } }
    }
    private func receiveBookmarkPull(_ value: ReaderBookmarkPullVisual) {
        if value.feedback != .idle { bookmarkMessage = nil; bookmarkSavedID = nil }
        withAnimation(value.feedback == .idle && !reduceMotion ? .spring(response: 0.42, dampingFraction: 0.82) : nil) {
            bookmarkPull = value
        }
    }
    private func addBookmark(_ anchor: ReadingAnchor?) {
        guard let anchor else { bookmarkMessage = L("当前位置尚未准备好"); return }
        addBookmark(capture: ReaderBookmarkCapture(anchor: anchor))
    }
    private func addBookmark(capture: ReaderBookmarkCapture) {
        guard !bookmarkSaving else { return }
        bookmarkSaving = true
        let navigation = session.navigationID
        Task {
            let result = await session.addBookmark(capture: capture)
            bookmarkSaving = false
            guard session.navigationID == navigation else { return }
            bookmarkMessage = result.message
            switch result {
            case .saved(let id): bookmarkSavedID = id; UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .existing(let id): bookmarkSavedID = id
            default: bookmarkSavedID = nil
            }
            UIAccessibility.post(notification: .announcement, argument: result.message)
        }
    }
    private func backButton(compact: Bool) -> some View {
        Button { Task { await finishAndDismiss() } } label: {
            Group {
                if returningToLibrary { ProgressView() }
                else { Image(systemName: "arrow.left") }
            }.font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.leafInk)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.disabled(returningToLibrary)
            .accessibilityLabel(returningToLibrary ? L("正在保存阅读记录") : returnToConversation ? L("返回对话") : L("返回书房"))
            .focused($focusedControl, equals: .back)
            .accessibilityHidden(chrome != .top && chrome != .tools)
    }
    private func finishAndDismiss() async {
        guard !returningToLibrary else { return }
        returningToLibrary = true
        var didDismiss = false
        defer {
            if !didDismiss {
                returningToLibrary = false
                session.setReadingVisible(scenePhase == .active && surfaceMode == .reading && panel == nil && !fullScreenAI && !speech.playing)
                reading.setForeground(translationForeground)
            }
        }
        autoPage.pause(.panel)
        speech.applicationDidBackground(); playback?.persist()
        invalidateAIVoiceSource(); recordingResumeRevision = nil
        reading.setForeground(false); guide.cancel(); session.setReadingVisible(false)
        session.finishReadingTime()
        async let savedTime = session.flushReadingTime()
        async let savedState = session.flush()
        let (timeSaved, receipt) = await (savedTime, savedState)
        guard timeSaved else {
            session.message = session.readingTimeError ?? L("阅读时间尚未保存，请打开阅读工具重试。")
            return
        }
        if session.isCurrent(receipt) { didDismiss = true; onReturnToShelf?(); dismiss() }
    }
    private func bookTitleButton(compact: Bool) -> some View {
        Button { present(.bookInformation) } label: {
            // Navigation stays bounded at every text size. The information
            // sheet keeps the complete selectable title available on demand.
            if compact {
                Image(systemName: "info.circle").font(.system(size: 17, weight: .regular))
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            } else {
                Text(session.chapter.title.isEmpty ? session.displayTitle : session.displayChapterTitle(session.chapter)).font(.caption)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
        }.buttonStyle(.plain).foregroundStyle(.secondary)
            .focused($focusedControl, equals: .bookInformation)
            .accessibilityLabel(session.displayTitle)
            .accessibilityHint(L("查看完整书名、作者与来源格式"))
            .accessibilityIdentifier("reader-book-title")
            .accessibilityHidden(chrome != .top && chrome != .tools)
    }
    private func moreButton(compact: Bool) -> some View {
        Button { present(.tools) } label: {
            Label(L("更多"), systemImage: "ellipsis")
                .font(.system(size: 17, weight: .regular))
                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.leafInk).focused($focusedControl, equals: .tools)
            .accessibilityIdentifier("reader-more")
            .accessibilityHidden(chrome != .top && chrome != .tools)
    }
    private var progressDescription: String {
        let unit = session.book.kind == .pdf ? L("页") : L("章")
        return L("第 \(session.chapterIndex + 1) / \(session.book.chapters.count) \(unit) · \(session.displayChapterTitle(session.chapter)) · ") + progressCaption
    }
    private var progressCaption: String {
        if !session.book.hasOnlySomeChapters, let fraction = progressIndex?.fraction(chapterIndex: session.chapterIndex, anchor: session.currentAnchor) {
            return (session.book.kind == .pdf ? "" : L("约 ")) + "\(Int((fraction * 100).rounded()))%"
        }
        return L("第 \(session.chapterIndex + 1) / \(session.book.chapters.count) ") + (session.book.kind == .pdf ? L("页") : L("章"))
    }
    private func sleepChrome() {
        guard chrome != .asleep, !bottomBarFocused, focusedControl == nil, panel == nil, session.selection == nil, paragraphBatch == nil, !hasNativeTextSelection, !UIAccessibility.isVoiceOverRunning else { return }
        chrome = .asleep
    }
    private var speechArtworkKey: String {
        "\(InterfaceLanguage.current().rawValue):\(session.book.id):\(session.book.sourceVersion):\(session.book.cloud?.ownerID ?? "device"):\(session.state.preferences.theme):\(session.state.preferences.fontStyle.rawValue):\(session.state.preferences.latinFont.rawValue):\(systemColorScheme == .dark):\(returningToLibrary)"
    }
    private func receiveVisiblePage(_ page: ReaderVisiblePage?) {
        guard !returningToLibrary else { return }
        if let page, page.isCurrent(session) {
            visiblePage = page
            followVisiblePage()
        }
        else if visiblePage?.isCurrent(session) != true { visiblePage = nil }
    }
    private func followVisiblePage() {
        guard translationForeground, panel == nil, paragraphBatch == nil, let page = visiblePage, page.isCurrent(session) else { return }
        let marker = readingNavigationID
        if reading.automaticEnabled {
            reading.followAutomatically(page, navigation: marker, session: session, cloud: cloud, library: library)
            return
        }
        Task {
            guard translationForeground, panel == nil, paragraphBatch == nil, marker == readingNavigationID else { return }
            await reading.follow(session, cloud: cloud, library: library, page: page, userNavigationID: marker)
        }
    }
    private func jumpChapter(_ delta: Int) {
        let index = session.chapterIndex + delta
        guard session.book.chapters.indices.contains(index) else { return }
        reading.suspendForUserNavigation(); readingNavigationID = UUID()
        autoPage.pause(.interaction); speech.userNavigated(); session.go(to: index)
        hasNativeTextSelection = false; session.clearTransientSelection(); selectionDismissalID = UUID(); chrome = .tools; clockID = UUID()
    }
    private func revealProgress() { progressVisible = true; progressPulse = UUID() }
    private func readingDidScroll() {
        guard !returningToLibrary else { return }
        feedNavigationID = nil
        reading.suspendForUserNavigation()
        readingNavigationID = UUID()
        revealProgress()
        autoPage.pause(.interaction)
        session.recordReadingInteraction()
        speech.userNavigated()
        hasNativeTextSelection = false
        session.clearTransientSelection()
        selectionDismissalID = UUID()
        sleepChrome()
    }
    private func wake(_: ReaderChrome) {
        guard paragraphBatch == nil else { return }
        showsFirstReadingTip = false
        session.recordReadingInteraction()
        chrome = chrome == .tools ? .asleep : .tools
    }
    private func revealTools() {
        showsFirstReadingTip = false
        autoPage.pause(.interaction)
        chrome = .tools
        clockID = UUID()
    }
    private func jumpFromPanel(_ index: Int, anchor: ReadingAnchor?, revealingOriginal: Bool = false) {
        reading.suspendForUserNavigation()
        readingNavigationID = UUID()
        speech.userNavigated()
        let previous = session.navigationID
        session.go(to: index, anchor: anchor)
        if revealingOriginal, session.navigationID != previous {
            originalRevealNavigationID = session.navigationID
        }
        panel = nil
        session.setReadingVisible(scenePhase == .active && !speech.playing)
        session.recordReadingInteraction()
    }

    private func present(_ value: ReaderPanel) {
        session.protectOpeningPosition()
        if value.id == "contents" || value.id == "listening" {
            VideoAcceptanceFixture.traceReaderNavigation("reader.present.\(value.id)")
        }
        guard !returningToLibrary else { return }
        conversationAutoLoad = true; session.setReadingVisible(false); autoPage.pause(.panel)
        if value.id == "listening" {
            closeParagraphSelection()
            session.clearTransientSelection(); hasNativeTextSelection = false; selectionDismissalID = UUID()
            if let source = feedLanding?.source, source.excerpt != nil, feedNavigationID == session.navigationID {
                // Entering from an idea is an explicit source choice. Never let
                // independent resume or a previous translation override it.
                if speech.playing || speech.paused { speech.stop() }
                listeningContentsTarget = ReaderListeningContentsTarget(chapterIndex: source.chapterIndex,
                    anchor: source.anchor, original: true)
                feedNavigationID = nil
            }
            hasOpenedListening = true; surfaceMode = .listening; panel = nil; chrome = .tools
            playback?.preferReader(false, for: speech)
            reading.setForeground(false)
        } else { panel = value; chrome = value.id == "contents" ? .tools : .asleep }
    }
    private func presentPreparedGuideConversation() -> Bool {
        guard panel?.id == "reading-guide", scenePhase == .active, session.packageVerificationError == nil else { return false }
        present(.conversation); conversationAutoLoad = false; return true
    }
    private var autoPageConditions: ReaderAutoPageConditions {
        ReaderAutoPageConditions(isForeground: scenePhase == .active,
            isPaged: session.state.preferences.navigationMode == .paged,
            hasSelection: paragraphBatch != nil || session.selection != nil || hasNativeTextSelection,
            isTouching: readerIsTouching, hasPanel: panel != nil || surfaceMode == .listening || bottomBarFocused || focusedControl != nil,
            isListening: speech.playing, voiceOverEnabled: voiceOverRunning,
            hasAlert: session.message != nil || session.saveMessage != nil || reading.proposed != nil || tools.consent != nil)
    }
    private func readingTouchChanged(_ active: Bool) {
        speech.readerIsInteracting = active
        guard readerIsTouching != active else { return }
        readerIsTouching = active
        if active { autoPage.pause(.interaction) }
    }
    private func startAutoPaging() {
        speech.stop()
        focusedControl = nil; bottomBarFocused = false
        if session.state.preferences.navigationMode != .paged {
            var preferences = session.state.preferences; preferences.navigationMode = .paged
            session.changePreferences(preferences)
        }
        if panel != nil {
            startAutoPageOnDismiss = true; panel = nil
        } else { beginAutoPaging() }
    }
    private func beginAutoPaging() {
        autoPage.setInterval(session.state.preferences.autoPageInterval)
        autoPage.update(autoPageConditions, navigationID: session.navigationID)
        autoPage.start(); chrome = .asleep
    }
    private var canSaveHighlight: Bool { cloud != nil && session.book.cloud != nil }

    private func highlightSelection(_ quotes: [SelectedQuote]) -> HighlightSelection? {
        guard let identity = session.book.cloud else { return nil }
        return .init(ownerID: identity.ownerID, bookID: identity.bookID, version: identity.contentVersion,
                     targetLanguage: quotes.first?.origin == "translation" ? session.translationSettings.targetLanguage : nil,
                     quotes: quotes)
    }

    private func isHighlightSaved(_ quotes: [SelectedQuote]) -> Bool {
        highlightSelection(quotes).flatMap { savedHighlights[$0] } != nil
    }

    private func saveHighlight(_ quotes: [SelectedQuote]) {
        guard !highlightSaving, let cloud, let identity = session.book.cloud,
              let selection = highlightSelection(quotes) else { return }
        let capture: ReaderHighlightCapture
        do {
            capture = try ReaderHighlightCapture(id: UUID(), identity: identity, chapter: session.chapter,
                                                 quotes: quotes, translations: session.translations,
                                                 targetLanguage: session.translationSettings.targetLanguage)
        } catch {
            session.message = L("无法核对这段选文。请在同一章和文字层重新选择。")
            return
        }
        let pending = pendingHighlights[selection].flatMap { $0.matchesSelection(capture) ? $0 : nil } ?? capture
        pendingHighlights[selection] = pending
        highlightSaving = true
        Task { @MainActor in
            defer { highlightSaving = false }
            do {
                let receipt = try await cloud.saveReaderHighlight(pending, ownerID: identity.ownerID)
                guard session.book.cloud == identity else { return }
                pendingHighlights.removeValue(forKey: selection)
                if receipt.deletedAt != nil {
                    session.message = L("这条原句已在其他设备移除。")
                    return
                }
                savedHighlights[selection] = receipt.id
                UIAccessibility.post(notification: .announcement, argument: L("原句已保存"))
            } catch {
                guard session.book.cloud == identity else { return }
                session.message = L("无法确认原句已保存。请点保存重试。")
            }
        }
    }

    private func showReflection(_ quote: SelectedQuote) {
        let id = highlightSelection([quote]).flatMap { savedHighlights[$0] }
        present(.reflection(.init(book: session.book, selection: quote, highlightID: id)))
    }

    private func showNote(_ quote: SelectedQuote) {
        session.protectOpeningPosition()
        autoPage.pause(.panel)
        panel = .note(Self.noteEditorQuote(for: quote, drafts: session.state.drafts))
        chrome = .asleep
    }
    static func noteEditorQuote(for quote: SelectedQuote, drafts: [String: NoteDraft]) -> SelectedQuote {
        guard let draft = drafts[quote.id] else { return quote }
        return SelectedQuote(anchor: draft.anchor, text: draft.quote, origin: draft.quoteOrigin,
            variant: draft.quoteVariant, translationOffset: draft.quoteOffset)
    }
    private var currentQuote: SelectedQuote? {
        if let selected = session.selection { return selected }
        guard let passage = ReaderCloudTools.currentPassage(session) else { return nil }
        var source = "", count = 0
        for scalar in passage.text.unicodeScalars {
            guard count + scalar.utf16.count <= 2000 else { break }
            source.unicodeScalars.append(scalar); count += scalar.utf16.count
        }
        let visible = session.book.rendersMarkdown ? MarkdownDocument(source: source).text.trimmingCharacters(in: .whitespacesAndNewlines) : source
        return SelectedQuote(anchor: ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id), text: visible, sourceText: source)
    }
    private var quickAIControl: some View { quickAIControl(unframed: false) }
    private func quickAIControl(unframed: Bool, selectedQuote: SelectedQuote? = nil) -> some View {
        ReaderQuickAIButton(capture: quickCapture, tools: tools, paper: paper, unframed: unframed, selectedQuote: selectedQuote,
                            onOpen: { showCompanion(selectedQuote ?? currentQuote) }, onStart: beginQuickCapture,
                            onRelease: { cancelled in
                                if cancelled {
                                    quickCapture.cancel()
                                    resumeAfterQuickCapture()
                                } else { quickCapture.finish() }
                            })
            .onChange(of: quickCapture.isPressed) { _, _ in clockID = UUID() }
    }
    private func beginAIPull() -> Bool {
        session.protectOpeningPosition()
        guard !voiceDrawerPresented, quickCapture.canBegin, scenePhase == .active,
              !returningToLibrary, surfaceMode == .reading, panel == nil, !fullScreenAI,
              session.selection == nil, paragraphBatch == nil, !hasNativeTextSelection,
              session.state.preferences.navigationMode == .paged,
              !session.packageVerificationPending, session.packageVerificationError == nil,
              cloud != nil, library != nil, tools.canStartQuickQuestion,
              let context = ReaderQuickQuestionContext(session: session, quote: quickQuote,
                    ownerID: tools.captureOwnerID, includeQuote: true) else { return false }
        aiPullIntent = UUID(); aiPullContext = context
        aiPullNavigationID = session.navigationID; aiPullReadingNavigationID = readingNavigationID
        return true
    }
    private func receiveAIPull(_ visual: ReaderAIPullVisual) {
        guard !voiceDrawerPresented else { return }
        aiPullVisual = visual
        if visual.isTracking { autoPage.pause(.interaction); clockID = UUID() }
    }
    private func cancelAIPullPreview() {
        guard !voiceDrawerPresented else { return }
        aiPullIntent = UUID(); aiPullContext = nil
        aiPullVisual = ReaderAIPullVisual(distance: aiPullVisual.distance, isArmed: false,
            isTracking: false, velocity: aiPullVisual.velocity)
    }
    private func commitAIPull() {
        guard let context = aiPullContext, !voiceDrawerPresented, quickCapture.canBegin,
              scenePhase == .active, !returningToLibrary, panel == nil, !fullScreenAI,
              context.book.id == session.book.id, context.book.sourceVersion == session.book.sourceVersion,
              context.ownerID == (session.book.cloud?.ownerID ?? tools.captureOwnerID),
              aiPullNavigationID == session.navigationID, aiPullReadingNavigationID == readingNavigationID,
              surfaceMode == .reading, session.state.preferences.navigationMode == .paged,
              !session.packageVerificationPending, session.packageVerificationError == nil else {
            cancelAIPullPreview(); return
        }
        let marker = aiPullIntent
        Task { @MainActor in
            // Local credential read only; no history, network or provider await.
            let account = await cloud?.activeAccount()
            guard aiPullIntent == marker, aiPullContext != nil else { return }
            guard account?.id == context.ownerID, quickCapture.canBegin, scenePhase == .active,
                  !returningToLibrary, panel == nil, !fullScreenAI, surfaceMode == .reading,
                  session.state.preferences.navigationMode == .paged,
                  context.book.id == session.book.id, context.book.sourceVersion == session.book.sourceVersion,
                  context.ownerID == (session.book.cloud?.ownerID ?? tools.captureOwnerID),
                  aiPullNavigationID == session.navigationID, aiPullReadingNavigationID == readingNavigationID,
                  !session.packageVerificationPending, session.packageVerificationError == nil else {
                cancelAIPullPreview(); return
            }
            tools.configureQuickVoiceSource(session)
            voiceDrawerPresented = true; chrome = .asleep
            startQuickCapture(context: context, entryMode: .latched)
        }
    }
    private func cancelVoiceDrawer() {
        // Explicit Send has already transferred intent to finalization/retention.
        if quickCapture.phase != .finishing { quickCapture.cancel(); resumeAfterQuickCapture() }
        voiceDrawerPresented = false; aiPullIntent = UUID(); aiPullContext = nil; aiPullVisual = .idle
    }
    private func invalidateAIVoiceSource() {
        cancelAIPullPreview()
        quickCapture.invalidateSource()
        voiceDrawerPresented = false; aiPullIntent = UUID(); aiPullContext = nil; aiPullVisual = .idle
    }
    private func beginQuickCapture() {
        session.protectOpeningPosition()
        guard quickCapture.canBegin else { return }
        cancelAIPullPreview()
        tools.configureQuickVoiceSource(session)
        guard !session.packageVerificationPending, session.packageVerificationError == nil else {
            quickCapture.reportUnavailable(L("书籍文件尚未通过校验，请稍后再试。")); return
        }
        guard cloud != nil, library != nil, tools.canStartQuickQuestion,
              let context = ReaderQuickQuestionContext(session: session, quote: quickQuote, ownerID: tools.captureOwnerID, includeQuote: session.selection != nil) else {
            tools.error = cloud == nil ? L("请先登录自己的书房，再使用语音提问。") : L("此页暂时无法录音提问，点开 AI 查看已有消息。")
            quickCapture.reportUnavailable(tools.error ?? L("语音暂不可用，请稍后再试。"))
            return
        }
        startQuickCapture(context: context, entryMode: .held)
    }
    private func startQuickCapture(context: ReaderQuickQuestionContext, entryMode: ReaderQuickCapture.EntryMode) {
        autoPage.pause(.interaction); clockID = UUID()
        let cloud = cloud, library = library, tools = tools
        quickCapture.start(contextualStrings: [context.book.title, context.chapterTitle], cloud: cloud, ownerID: context.ownerID, entryMode: entryMode, beforeStart: { recordingResumeRevision = speech.suspendForQuickQuestion() }) { recording, submit in
            resumeAfterQuickCapture()
            await tools.submitQuickVoice(recording, context: context, cloud: cloud, library: library, send: submit)
        }
    }
    private func resumeAfterQuickCapture() {
        if let revision = recordingResumeRevision { speech.resumeAfterQuickQuestion(revision: revision, session: session, audioIntent: quickCapture.audioIntentRevision) }
        recordingResumeRevision = nil
    }
    private var quickQuote: SelectedQuote? {
        if let selected = session.selection { return selected }
        if surfaceMode == .listening, let location = speech.highlight?.location,
           let chapter = session.book.chapters.first(where: { $0.id == location.chapterID }),
           let passage = chapter.passages.first(where: { $0.id == location.passageID }) {
            // Quoting the author paragraph uses a truthful source anchor even
            // when listening to a translation with independent offsets.
            return SelectedQuote(anchor: .init(chapterID: chapter.id, passageID: passage.id), text: passage.text)
        }
        if let page = visiblePage, page.isCurrent(session), let id = page.passageIDs.first,
           let passage = session.chapter.passages.first(where: { $0.id == id }) {
            return SelectedQuote(anchor: .init(chapterID: session.chapter.id, passageID: id), text: passage.text)
        }
        return currentQuote
    }
    private func receiveParagraphCandidate(_ quote: SelectedQuote?) {
        if paragraphBatch == nil { paragraphCandidate = quote }
    }

    private func startParagraphSelection(_ quote: SelectedQuote) {
        toggleParagraph(quote, seed: nil)
    }

    private func toggleParagraph(_ quote: SelectedQuote, seed: SelectedQuote?) {
        guard !returningToLibrary, panel == nil, !fullScreenAI, surfaceMode == .reading else { return }
        var batch = paragraphBatch ?? ReaderParagraphBatch()
        if let seed, paragraphBatch == nil { batch.toggle(seed, in: session.book) }
        batch.toggle(quote, in: session.book)
        if paragraphBatch == nil {
            paragraphCandidate = nil
            session.protectOpeningPosition()
            autoPage.pause(.interaction)
            reading.suspendForUserNavigation(); readingNavigationID = UUID()
            speech.userNavigated()
            hasNativeTextSelection = false
            session.clearTransientSelection()
            selectionDismissalID = UUID()
            chrome = .asleep
        }
        paragraphBatch = batch
    }

    private func closeParagraphSelection() {
        paragraphBatch = nil
        paragraphPageRequest = nil
        followVisiblePage()
    }

    private func turnSelectedPage(_ direction: ReaderPageDirection) {
        guard paragraphBatch != nil, paragraphPageRequest == nil, panel == nil else { return }
        VideoAcceptanceFixture.traceReaderNavigation("paragraph turn requested")
        paragraphPageRequest = ReaderPageRequest(expectedNavigationID: session.navigationID, direction: direction, origin: .user)
    }

    private func receivePageRequest(_ id: UUID, _ outcome: ReaderPageRequestOutcome) {
        if case .settled = outcome, paragraphPageRequest?.id == id || autoPage.pageRequest?.id == id {
            feedNavigationID = nil
        }
        if paragraphPageRequest?.id == id {
            VideoAcceptanceFixture.traceReaderNavigation("paragraph turn result \(outcome)")
            paragraphPageRequest = nil
        }
        else {
            let owned = autoPage.pageRequest?.id == id
            autoPage.receive(id, outcome: outcome)
            if owned, case .settled = outcome, reading.automaticEnabled {
                reading.suspendForUserNavigation()
                readingNavigationID = UUID()
            }
        }
    }

    private func discussParagraphs(_ batch: ReaderParagraphBatch) {
        guard let quote = batch.primary else { return }
        guard batch.chatParts(in: session.book) != nil else {
            session.message = L("AI 引用需要同一章内可定位的段落。已选内容仍可复制或分享。")
            return
        }
        showCompanion(quote, paragraphs: batch)
    }

    private func openAnswerSource(_ index: Int, _ anchor: ReadingAnchor, _ turnID: String) {
        guard !returningToLibrary else { return }
        citationReturnTurnID = turnID
        reading.suspendForUserNavigation()
        readingNavigationID = UUID()
        speech.userNavigated()
        session.beginLookup()
        let previous = session.navigationID
        session.go(to: index, anchor: anchor, inLookup: true)
        if session.navigationID != previous { originalRevealNavigationID = session.navigationID }
        fullScreenAI = false
        panel = nil
    }

    private func showCompanion(_ quote: SelectedQuote?, paragraphs: ReaderParagraphBatch? = nil, reopenAnswer: String? = nil,
                               spokenTranslationPart: ReaderChatQuotePart? = nil, isSpokenSentence: Bool = false) {
        session.protectOpeningPosition()
        guard !quickCapture.isCapturing else { return }
        citationReturnTurnID = nil
        expandedSourcesTurnID = reopenAnswer
        session.setReadingVisible(false); autoPage.pause(.panel)
        let finishing = quickCapture.phase == .finishing
        aiVoiceEntry = !isSpokenSentence && reopenAnswer == nil && paragraphs == nil && (finishing || tools.quickQuestionStatus != .idle)
        aiTargetID = reopenAnswer ?? (aiVoiceEntry && !finishing ? tools.quickTargetID : nil)
        aiQuote = aiVoiceEntry ? nil : quote
        aiSpokenTranslationPart = aiVoiceEntry ? nil : spokenTranslationPart
        aiParagraphs = paragraphs
        quickCapture.dismissError()
        hasNativeTextSelection = false; session.selection = nil; selectionDismissalID = UUID()
        if paragraphs == nil { closeParagraphSelection() }
        focusedControl = nil; chrome = .asleep; fullScreenAI = true
    }
}

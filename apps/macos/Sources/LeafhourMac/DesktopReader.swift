import AppKit
import LeafhourCore
import Observation
import PDFKit
import SwiftUI

struct DesktopReader: View {
    let library: DesktopLibrary
    let session: ReaderSession
    let conversation: DesktopConversation
    var requestSignIn: () -> Void
    var listeningCompanion: DesktopListeningCompanion?
    var toggleListeningWindow: (() -> Void)?
    @Environment(\.colorScheme) private var appearance
    @Environment(\.scenePhase) private var scenePhase
    @State private var sidebar: DesktopReaderSidebarTab?
    @State private var selectedPassage: ReadingAnchor?
    @State private var composerFocusRequest: UUID?
    @State private var showContents = false
    @State private var visibleContentsChapters = Set<String>()
    @State private var showType = false
    @State private var showAtmosphere = false
    @State private var showShortcuts = false
    @State private var showFind = false
    @State private var showReadingTime = false
    @State private var findQuery = ""
    @State private var noteRequest: DesktopNotesRequest?
    @State private var reflectionTarget: DesktopReflectionTarget?
    @State private var notebookSelection = DesktopNotebookSelection()
    @State private var toolbarVisibility = DesktopReaderToolbarVisibility()
    @State private var pdfMode: Bool?
    @State private var pdfSelection: DesktopReflectionTarget?
    @State private var showListeningTranslation = true
    @State private var playbackScrollDeferred = false
    @State private var listeningRestore: DesktopSourceLine.Request?
    @State private var translation = DesktopReadingTranslation()
    private var readPDF: Bool { pdfMode ?? (session.book.kind == .pdf) }
    private var originalPDF: Binding<Bool> {
        Binding(get: { readPDF }, set: { pdfMode = $0 })
    }
    @State private var keyWindow = true
    @State private var readerWidth: CGFloat = 0
    @State private var options = DesktopReadingOptions()
    @State private var optionsKey: String?
    @State private var chromeRevealed = false
    @State private var progress = DesktopReadingProgress()
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var quiet: Bool {
        !readPDF && options.immersive && !chromeRevealed && !voiceOver && !showShortcuts && !showType && !showFind
            && !showAtmosphere && !showReadingTime && !showContents && sidebar == nil
    }

    private var paper: DesktopPaper { DesktopPaper(theme: session.state.preferences.theme) }
    private var palette: ReadingPalette { .init(theme: session.state.preferences.theme, appearance: appearance) }
    private var title: String { library.readerClassic?.title ?? session.displayTitle }
    private var author: String { library.readerClassic?.author ?? session.displayAuthor }
    private var windowActive: Bool { scenePhase == .active && keyWindow }
    private var listeningHere: Bool { library.listening.reader === session }
    private var followedListeningChapter: String? {
        guard listeningHere, !readPDF, !playbackScrollDeferred, library.listening.followAlong else { return nil }
        return library.listening.anchor?.chapterID
    }

    private var readingActive: Bool {
        windowActive && library.listening.phase != .playing
            && sidebar == nil && reflectionTarget == nil && !showShortcuts && !showType && !showAtmosphere && !showFind && !showReadingTime
    }
    private var sidebarTab: Binding<DesktopReaderSidebarTab> {
        Binding(get: { sidebar ?? .conversation }, set: { openSidebar($0) })
    }
    private var dimToolbar: Bool {
        toolbarVisibility.isDimmed && !showShortcuts && !showType && !showAtmosphere && !showFind && !showReadingTime
    }
    private var pageWidth: CGFloat {
        options.maximumWidth(session.state.preferences)
    }
    private var proseWidth: CGFloat {
        let inset = options.mode == .pages ? min(86, max(34, readerWidth * 0.069)) : ChapterPage.pageInset
        return options.pageWidth(available: max(0, readerWidth - 2 * inset), preferences: session.state.preferences)
    }
    private var usesColumns: Bool {
        options.columns(width: proseWidth, preferences: session.state.preferences) != nil
    }

    var body: some View {
        HSplitView {
            if showContents {
                DesktopContents(session: session, palette: palette,
                                scene: library.atmosphere.showsBackdrop ? library.atmosphere.scene : nil,
                                chapterTitle: { translation.title($0, in: session, library: library) },
                                navigate: { navigate(to: $0) }, visibleChapters: $visibleContentsChapters)
                    .frame(minWidth: 214, idealWidth: 238, maxWidth: 304)
                    .desktopSidebarReveal(from: .leading)
            }
            VStack(spacing: 0) {
                openingPositionNotice
                if readPDF {
                    NativePDF(session: session, surround: palette.paper, onUserScroll: { offset in
                        toolbarVisibility.update(offset: offset, userDriven: true)
                    }, onSelection: { pdfSelection = $0 })
                    .overlay(alignment: .bottomTrailing) {
                        if let pdfSelection {
                            Button("Worth Revisiting", systemImage: "bookmark") { reflect(pdfSelection) }
                                .buttonStyle(.borderedProminent)
                                .padding(16)
                        }
                    }
                    .onDisappear { pdfSelection = nil }
                } else {
                    ChapterPage(session: session, palette: palette, title: title, author: author, classic: library.readerClassic,
                                conversation: conversation, listening: library.listening, library: library,
                                translation: translation, translationActive: windowActive, contentsVisible: showContents,
                                contentsChapters: visibleContentsChapters, toolbarVisibility: toolbarVisibility,
                                pageWidth: pageWidth, proseWidth: proseWidth, usesColumns: usesColumns,
                                options: $options, progress: $progress, chromeRevealed: $chromeRevealed,
                                acceptsInput: !showShortcuts && !showType && !showAtmosphere && !showFind && !showReadingTime
                                    && !showContents && sidebar == nil && reflectionTarget == nil && library.working == nil,
                                showShortcuts: { showShortcuts = true },
                                navigateChapter: { navigate(to: $0) },
                                showListeningTranslation: showListeningTranslation,
                                playbackScrollDeferred: $playbackScrollDeferred, listeningRestore: listeningRestore,
                                selectedPassage: selectedPassage, onSelectPassage: selectPassage,
                                onClearPassage: clearPassageSelection,
                                onAsk: attachPassage, onAskSentence: attachSentence,
                                onListen: { anchor, offset in
                                    library.listening.play(session, passageID: anchor.passageID, sourceOffset: offset)
                                }, onNote: openNote, onReflect: reflect)
                }
                if listeningHere, library.listening.phase != .stopped {
                    ListeningBar(listening: library.listening, palette: palette, compact: !readPDF && (options.miniPlayer || quiet), locate: locateListening, ask: {
                        if let anchor = library.listening.anchor, let sentence = library.listening.sentence {
                            attachSentence(anchor, sentence.quote)
                        }
                    }, showTranslation: $showListeningTranslation, requestSignIn: requestSignIn,
                       companion: listeningCompanion, toggleCompanion: toggleListeningWindow)
                } else if quiet {
                    progressLabel.frame(height: 34)
                } else {
                    readerFooter
                }
                if let preparation = library.listening.chapterPreparation, preparation.reader === session,
                   preparation.chapterID == session.chapter.id {
                    ChapterAudioStatus(preparation: preparation, palette: palette,
                                       dismiss: library.listening.cancelChapterPreparation)
                }
            }
            .frame(minWidth: sidebar == nil ? 420 : 385, maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readerWidth = $0 }
            .background {
                if !readPDF, library.atmosphere.showsBackdrop,
                   let image = library.atmosphere.image(for: library.atmosphere.scene) {
                    DesktopAtmosphereBackdrop(image: image, protectedWidth: pageWidth + 2 * ChapterPage.pageInset)
                }
            }
            .background(palette.paper)
            .layoutPriority(1)

            if let sidebar {
                sidebarPane(sidebar)
                .frame(minWidth: 305, idealWidth: 360, maxWidth: 520)
                .background(palette.panel)
                .desktopSidebarReveal(from: .trailing)
            }
        }
        .navigationTitle(title)
        .toolbar { toolbar }
        .toolbar(quiet ? .hidden : .visible, for: .windowToolbar)
        .onAppear {
            let key = DesktopReadingOptions.key(owner: library.account?.id, book: session.book.id)
            optionsKey = key
            options = .read(library.readingDefaults, key: key)
        }
        .onChange(of: options) { _, value in
            if let optionsKey { value.save(library.readingDefaults, key: optionsKey) }
        }
        .sheet(item: $reflectionTarget) { target in
            if let store = library.reflections {
                DesktopReflectionEditor(library: library, store: store, palette: palette, target: target)
            }
        }
        .task { if session.book.cloud != nil { library.reflections?.refresh() } }
        .preferredColorScheme(paper == .system ? nil : paper.colorScheme(following: appearance))
        .disabled(library.working != nil)
        .onAppear {
            if library.takeReadingNotesRequest() { openSidebar(.notes) }
            session.setReadingVisible(readingActive)
            session.startAutomaticReadingTimeIfNeeded()
        }
        .onDisappear { session.setReadingVisible(false); translation.cancel() }
        .alert("Leafhour", isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {
            Button("OK", role: .cancel) { session.message = nil }
        } message: { Text(session.message ?? "") }
        .onChange(of: readingActive) { _, active in
            session.setReadingVisible(active)
            if active { session.startAutomaticReadingTimeIfNeeded() }
            else { Task { _ = await session.flushReadingTime() } }
        }
        .onChange(of: showContents) { _, visible in
            if visible {
                sidebar = nil
                showReadingTime = false
            }
        }
        .onChange(of: session.navigationID) { _, _ in selectedPassage = nil }
        .onChange(of: readPDF) { _, _ in
            selectedPassage = nil
            toolbarVisibility.reveal()
        }
        .onChange(of: DesktopListening.translationPreference(session.state.preferences)) { _, _ in
            library.listening.readingLayerChanged(in: session)
        }
        .onChange(of: session.translationSettings.targetLanguage) { _, _ in
            library.listening.readingLayerChanged(in: session)
        }
        .onChange(of: session.state.preferences.viewMode) { _, mode in
            if mode == .source { translation.cancel() }
        }
        .task(id: session.translationSettings.targetLanguage) {
            await translation.readCache(for: session, library: library)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            keyWindow = (event.object as? NSWindow)?.identifier?.rawValue == "reading-room"
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { event in
            // Closing a toolbar popover can resign its own panel after the
            // reading room has already become key again.
            if (event.object as? NSWindow)?.identifier?.rawValue == "reading-room" { keyWindow = false }
        }
        .task(id: scenePhase == .active && keyWindow) {
            if scenePhase == .active && keyWindow { await library.refreshActivePosition(for: session) }
        }
        .task(id: readingActive) {
            guard readingActive else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                session.startAutomaticReadingTimeIfNeeded()
                session.tickReadingTime()
            }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(12)) } catch { break }
                if scenePhase == .active && keyWindow { await library.refreshActivePosition(for: session) }
            }
        }
        .task(id: library.listeningLocationRequest) {
            if let position = library.listeningLocationRequest { locateListening(at: position) }
        }
        .onChange(of: followedListeningChapter, initial: true) { _, chapter in
            guard let chapter, chapter != session.chapter.id, let anchor = library.listening.anchor else { return }
            openListeningChapter(at: anchor)
        }
    }

    @ViewBuilder private func sidebarPane(_ tab: DesktopReaderSidebarTab) -> some View {
        switch tab {
        case .conversation:
            ConversationPane(conversation: conversation, palette: palette, isActive: windowActive,
                             pauseBookAudio: {
                                 library.listening.pause()
                                 library.atmosphere.stop()
                             }, openSource: { anchor in
                if listeningHere { library.listening.followAlong = false }
                conversation.openSourceInReader(anchor)
            }, requestSignIn: requestSignIn, close: { sidebar = nil }, readerSidebarTab: sidebarTab,
                             focusRequest: composerFocusRequest, onRemoveAttachment: {
                if selectedPassage == conversation.attachment { selectedPassage = nil }
            }, onReflect: { reflect(.answer($0, in: session.book)) })
        case .notes:
            VStack(spacing: 0) {
                DesktopReaderSidebarHeader(tab: sidebarTab, palette: palette, close: { sidebar = nil })
                DesktopReadingNotes(library: library, onReflect: reflect, session: session, loadAccountNotes: {
                    try await library.readingNotesPreview(for: session)
                }, onJump: openSavedNoteSource, onQuoteInChat: quoteNoteInChat, palette: palette,
                   request: $noteRequest, selection: $notebookSelection)
            }
        }
    }

    private func openSidebar(_ tab: DesktopReaderSidebarTab, followSelection: Bool = true) {
        if tab == .conversation {
            if followSelection, let selectedPassage, selectedPassage.chapterID == session.chapter.id {
                conversation.attachPassage(selectedPassage)
            } else if session.book.cloud == nil, session.currentAnchor == nil, conversation.attachment == nil {
                conversation.attachment = session.chapter.passages.first.map {
                    ReadingAnchor(chapterID: session.chapter.id, passageID: $0.id)
                }
            }
        }
        showContents = false
        showReadingTime = false
        sidebar = tab
    }

    private func toggleSidebar(_ tab: DesktopReaderSidebarTab) {
        if sidebar == tab { sidebar = nil }
        else { openSidebar(tab) }
    }

    private func selectLanguageMode(_ mode: ReaderViewMode) {
        var preferences = session.state.preferences
        preferences.viewMode = mode
        session.changePreferences(preferences)
        if mode == .source {
            translation.cancel()
        } else {
            let language = session.translationSettings.forReading(detected: session.detectedSourceLanguage)
            session.changeTranslationSettings(language)
            if readPDF { pdfMode = false }
            translation.activate()
        }
    }

    private func selectLayout(_ layout: ReaderParallelLayout) {
        var preferences = session.state.preferences
        preferences.parallelLayout = layout
        session.changePreferences(preferences)
        if layout == .columns && readPDF { pdfMode = false }
    }

    private func selectTranslationTarget(_ target: ReadingLanguage) {
        var language = session.translationSettings
        guard language.targetLanguage != target else { return }
        language.targetLanguage = target
        translation.cancel()
        session.changeTranslationSettings(language)
        if session.state.preferences.viewMode != .source { translation.activate() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { Task { await library.returnToShelf() } } label: { Label("Library", systemImage: "chevron.left") }
                .keyboardShortcut("[", modifiers: .command)
                .help("Library")
        }
        ToolbarItemGroup {
            Toggle(isOn: $showContents) {
                Label("Contents", systemImage: "list.bullet").readerToolbarLabel(dimToolbar && !showContents)
            }
                .toggleStyle(.button).help("Show or hide contents").keyboardShortcut("1", modifiers: [.command, .option])
            if session.book.kind == .pdf {
                Toggle(isOn: originalPDF) {
                    Label("Original PDF", systemImage: "doc.richtext").readerToolbarLabel(dimToolbar)
                }.toggleStyle(.button).help("Original PDF")
            }
            Button {
                showType = false
                showAtmosphere = false
                showFind = true
            } label: { Label("Find in Book", systemImage: "magnifyingglass").readerToolbarLabel(dimToolbar) }
                .keyboardShortcut("f", modifiers: .command)
                .help("Find in Book (⌘F)")
                .popover(isPresented: $showFind, arrowEdge: .bottom) {
                    DesktopBookFind(book: session.book, query: $findQuery) { anchor in
                        showFind = false
                        if readPDF { move(to: anchor) }
                        else { conversation.openSourceInReader(anchor) }
                    }
                }
            Button {
                showFind = false
                showAtmosphere = false
                showType.toggle()
            } label: { Label("Reading Appearance", systemImage: "textformat.size").readerToolbarLabel(dimToolbar) }
                .help("Typography, themes and translation")
                .accessibilityIdentifier("mac-reading-appearance")
                .popover(isPresented: $showType, arrowEdge: .bottom) {
                    DesktopReadingSettings(session: session, selectMode: selectLanguageMode,
                       selectTarget: selectTranslationTarget, selectLayout: selectLayout, options: $options, columnsFit: usesColumns,
                       translationProblem: translation.problem)
                        .transaction { $0.disablesAnimations = true }
                }
            Button {
                showFind = false
                showType = false
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { showAtmosphere.toggle() }
            } label: {
                Label("Reading Atmosphere", systemImage: library.atmosphere.wantsPlayback ? "waveform.circle.fill" : "waveform.circle")
                    .readerToolbarLabel(dimToolbar)
            }
            .help("Reading Atmosphere")
            .accessibilityIdentifier("mac-reading-atmosphere")
            .popover(isPresented: $showAtmosphere, arrowEdge: .bottom) {
                DesktopAtmospherePanel(atmosphere: library.atmosphere, palette: palette)
                    .transaction { $0.disablesAnimations = true }
            }
            if !readPDF {
                Button { showShortcuts.toggle() } label: {
                    Label("Reading shortcuts", systemImage: "keyboard").readerToolbarLabel(dimToolbar)
                }
                .help("Reading shortcuts (?)")
                .accessibilityIdentifier("mac-reading-shortcuts")
                .popover(isPresented: $showShortcuts, arrowEdge: .bottom) {
                    DesktopReadingShortcuts(mode: options.mode)
                }
            }
            if session.book.cloud != nil {
                Menu {
                    Button(action: toggleListening) { listeningLabel }
                    Button("Download Online Chapter Audio", systemImage: "arrow.down.circle") {
                        library.listening.prepareChapter(in: session)
                    }
                    .disabled(library.listening.phase == .playing || library.listening.isPreparingChapter)
                } label: {
                    listeningLabel.readerToolbarLabel(dimToolbar)
                } primaryAction: {
                    toggleListening()
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
            } else {
                Button(action: toggleListening) { listeningLabel.readerToolbarLabel(dimToolbar) }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
            Button {
                showFind = false
                showType = false
                showAtmosphere = false
                showReadingTime.toggle()
            } label: {
                Label("Reading Time", systemImage: "clock")
                    .readerToolbarLabel(dimToolbar)
            }
            .help("Reading Time")
            .accessibilityIdentifier("mac-reading-time")
            .popover(isPresented: $showReadingTime, arrowEdge: .bottom) {
                DesktopReadingTime(library: library, session: session, title: title) { showReadingTime = false }
            }
            Button { toggleSidebar(.notes) } label: {
                Label("Reading Notes", systemImage: "note.text")
                    .foregroundStyle(sidebar == .notes ? palette.accent : Color.primary)
                    .readerToolbarLabel(dimToolbar && sidebar != .notes)
            }.help("Reading Notes")
            .keyboardShortcut("2", modifiers: [.command, .option])
            .accessibilityAddTraits(sidebar == .notes ? .isSelected : [])
            .accessibilityIdentifier("mac-reading-notes")
            Button { toggleSidebar(.conversation) } label: {
                Label("Ask Leafhour", systemImage: sidebar == .conversation ? "bubble.left.fill" : "bubble.left")
                    .readerToolbarLabel(dimToolbar && sidebar != .conversation)
            }
                .keyboardShortcut("j", modifiers: .command)
                .accessibilityAddTraits(sidebar == .conversation ? .isSelected : [])
                .help("Open reading conversation")
        }
    }

    private var listeningLabel: some View {
        let playing = listeningHere && library.listening.phase == .playing
        return Label(playing ? String(localized: "Pause Listening") : String(localized: "Listen"),
                     systemImage: playing ? "pause.circle" : "headphones")
    }

    private func toggleListening() {
        if readPDF && !(listeningHere && library.listening.phase == .playing) { pdfMode = false }
        library.listening.toggle(session)
    }

    private var progressLabel: some View {
        HStack(spacing: 10) {
            if progress.pages == 0 || readPDF || readerWidth > 680 {
                Text("\(session.chapterIndex + 1) of \(session.book.chapters.count) sections")
            }
            if !readPDF && progress.chapter == session.chapter.id {
                if progress.pages > 0 {
                    if usesColumns && session.state.preferences.viewMode != .parallel {
                        Text("Spread \(progress.index + 1) of \(progress.pages)")
                    } else { Text("Page \(progress.index + 1) of \(progress.pages)") }
                } else {
                    Text(progress.fraction, format: .percent.precision(.fractionLength(0)))
                }
                if readerWidth > 560 && progress.minutes > 0 {
                    Text("~\(progress.minutes) min left")
                }
            }
        }
        .monospacedDigit().font(.system(size: 11)).foregroundStyle(palette.muted)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mac-reading-progress")
    }

    private func chapterLink(previous: Bool) -> some View {
        let caption = previous ? Text("Previous chapter") : Text("Next chapter")
        return HStack(spacing: 4) {
            if previous { Image(systemName: "chevron.left") }
            if options.mode == .pages && !readPDF && readerWidth >= 620 { caption.lineLimit(1) }
            if !previous { Image(systemName: "chevron.right") }
        }
        .frame(minWidth: 38, minHeight: 32)
        .contentShape(Rectangle())
    }

    private var readerFooter: some View {
        HStack(spacing: 10) {
            Button { navigate(to: session.chapterIndex - 1) } label: {
                chapterLink(previous: true)
            }
                .disabled(session.chapterIndex == 0)
                .accessibilityLabel("Previous chapter")
                .help("Previous chapter")
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Spacer()
            if session.loadingChapter { ProgressView("Opening chapter…").controlSize(.mini) }
            else if let error = session.chapterLoadError {
                Button("Retry Chapter") { session.retryChapter() }.buttonStyle(.link).help(error)
            }
            else if let work = library.working { ProgressView().controlSize(.mini); Text(work) }
            else {
                Button { showContents.toggle() } label: {
                    progressLabel
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .help("Show or hide contents")
                .accessibilityHint("Show or hide contents")
                .accessibilityAddTraits(showContents ? .isSelected : [])
            }
            if !readPDF, let source = conversation.revealedOriginal, session.currentAnchor?.passageID == source.passageID {
                Button("Show Translation") { conversation.showTranslationAtSource() }
                    .buttonStyle(.link)
            }
            if session.isInLookup {
                Button(String(localized: "Previous position")) {
                    if session.returnFromLookup() { session.recordReadingInteraction() }
                }
                .buttonStyle(.link)
                .help(String(localized: "Previous position"))
                .accessibilityIdentifier("mac-return-lookup")
            }
            Spacer()
            Button { navigate(to: session.chapterIndex + 1) } label: {
                chapterLink(previous: false)
            }
                .disabled(session.chapterIndex + 1 == session.book.chapters.count)
                .accessibilityLabel("Next chapter")
                .help("Next chapter")
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
        .foregroundStyle(palette.muted)
        .padding(.horizontal, 10).frame(minHeight: 34)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
    }

    @ViewBuilder private var openingPositionNotice: some View {
        if let conflict = library.readerPositionConflict {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Reading positions differ", systemImage: "arrow.triangle.2.circlepath")
                    if let anchor = conflict.remoteAnchor, let location = session.readingPositionLocation(anchor) {
                        let paragraph = location.paragraphNumber.map { String(localized: "Paragraph \($0)") }
                        let detail = [location.chapterTitle, paragraph].compactMap { $0 }.joined(separator: " · ")
                        Label {
                            Text(verbatim: detail).lineLimit(1)
                        } icon: { Image(systemName: "icloud") }
                        .font(.caption)
                        .accessibilityLabel("Cloud Position")
                        .accessibilityValue(detail)
                    }
                }.foregroundStyle(palette.muted)
                Spacer(minLength: 0)
                if library.resolvingReaderPosition { ProgressView().controlSize(.small) }
                Menu("Choose Position") {
                    Button("Use Cloud Position", systemImage: "icloud.and.arrow.down") {
                        Task { await library.resolveActivePosition(useDevice: false) }
                    }
                    Button("Keep This Mac’s Position", systemImage: "laptopcomputer") {
                        Task { await library.resolveActivePosition(useDevice: true) }
                    }
                }
                .fixedSize().disabled(library.resolvingReaderPosition)
            }
            .font(.callout)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(palette.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
        } else if let anchor = session.openingPositionUndo {
            HStack(spacing: 10) {
                Label("Continued from another device", systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(palette.muted)
                Spacer(minLength: 0)
                Button("Use this Mac’s position", systemImage: "arrow.uturn.backward") {
                    library.listening.stop()
                    session.undoOpeningPosition()
                }
                .buttonStyle(.link)
            }
            .font(.callout)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(palette.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
            .task(id: anchor.key) {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                if session.openingPositionUndo == anchor { session.openingPositionUndo = nil }
            }
        }
    }

    private func selectPassage(_ anchor: ReadingAnchor) {
        guard anchor.chapterID == session.chapter.id else { return }
        selectedPassage = anchor
        session.recordReadingInteraction()
        if sidebar == .conversation { conversation.attachPassage(anchor) }
    }

    private func clearPassageSelection(_ anchor: ReadingAnchor) {
        if selectedPassage == anchor { selectedPassage = nil }
    }

    private func attachPassage(_ anchor: ReadingAnchor) {
        conversation.attachPassage(anchor)
        composerFocusRequest = UUID()
        openSidebar(.conversation, followSelection: false)
    }

    private func attachSentence(_ anchor: ReadingAnchor, _ quote: String) {
        guard conversation.attachSentence(anchor, quote: quote) else { return }
        openSidebar(.conversation, followSelection: false)
    }

    private func locateListening() {
        if let position = library.listening.locationRequest() { locateListening(at: position) }
    }

    private func locateListening(at position: DesktopSourceLine.Request) {
        guard listeningHere, let index = session.book.chapters.firstIndex(where: { $0.id == position.anchor.chapterID }) else { return }
        pdfMode = false
        playbackScrollDeferred = false
        library.listening.followAlong = true
        navigate(to: index, anchor: position.anchor, userDriven: false)
        listeningRestore = DesktopSourceLine.Request(navigationID: session.navigationID, anchor: position.anchor,
                                                    translatedUTF16Offset: position.translatedUTF16Offset)
    }

    private func reflect(_ target: DesktopReflectionTarget) {
        session.protectOpeningPosition()
        if listeningHere { library.listening.followAlong = false }
        reflectionTarget = library.reflections?.resume(target)
    }

    private func openNote(_ anchor: ReadingAnchor) {
        guard let quote = DesktopReadingNotes.originalQuote(in: session, at: anchor) else { return }
        session.protectOpeningPosition()
        noteRequest = DesktopNotesRequest(quote: quote)
        openSidebar(.notes)
    }

    private func quoteNoteInChat(_ note: ReaderNote) {
        let title = String(localized: "Excerpt from my reading note")
        let limit = 1_200
        var length = 0
        let excerpt = note.body.prefix { character in
            length += character.utf16.count
            return length <= limit
        }
        var quoted = String(excerpt).components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
        if length > limit { quoted += "…" }
        let existing = conversation.draft
        if existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            conversation.attachment = nil
            conversation.attachPassage(note.anchor)
        }
        conversation.draft = (existing.isEmpty ? "" : existing + "\n\n") + title + "\n" + quoted + "\n\n"
        composerFocusRequest = UUID()
        openSidebar(.conversation, followSelection: false)
    }

    func openSavedNoteSource(_ note: ReaderNote) {
        if listeningHere { library.listening.followAlong = false }
        if note.quoteOrigin == "original" {
            conversation.openSourceInReader(note.anchor)
        } else {
            pdfMode = false
            move(to: note.anchor)
        }
    }

    private func openListeningChapter(at anchor: ReadingAnchor) {
        guard let index = session.book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return }
        navigate(to: index, anchor: anchor, userDriven: false)
    }

    private func move(to anchor: ReadingAnchor) {
        guard let index = session.book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return }
        navigate(to: index, anchor: anchor)
    }

    private func navigate(to index: Int, anchor: ReadingAnchor? = nil, userDriven: Bool = true) {
        guard session.book.chapters.indices.contains(index) else { return }
        session.go(to: index, anchor: anchor)
        if userDriven {
            toolbarVisibility.reveal()
            if listeningHere { library.listening.followAlong = false }
            session.recordReadingInteraction()
        }
    }
}

private struct ChapterPage: View {
    static let pageInset: CGFloat = 34


    let session: ReaderSession
    var palette: ReadingPalette
    var title: String
    var author: String
    var classic: DesktopClassic?
    let conversation: DesktopConversation
    let listening: DesktopListening
    let library: DesktopLibrary
    let translation: DesktopReadingTranslation
    var translationActive: Bool
    var contentsVisible: Bool
    var contentsChapters: Set<String>
    let toolbarVisibility: DesktopReaderToolbarVisibility
    let pageWidth: CGFloat
    let proseWidth: CGFloat
    let usesColumns: Bool
    @Binding var options: DesktopReadingOptions
    @Binding var progress: DesktopReadingProgress
    @Binding var chromeRevealed: Bool
    var acceptsInput: Bool
    var showShortcuts: () -> Void
    var navigateChapter: (Int) -> Void
    var showListeningTranslation: Bool
    @Binding var playbackScrollDeferred: Bool
    var listeningRestore: DesktopSourceLine.Request?
    var selectedPassage: ReadingAnchor?
    var onSelectPassage: (ReadingAnchor) -> Void
    var onClearPassage: (ReadingAnchor) -> Void
    var onAsk: (ReadingAnchor) -> Void
    var onAskSentence: (ReadingAnchor, String) -> Void
    var onListen: (ReadingAnchor, Int?) -> Void
    var onNote: (ReadingAnchor) -> Void
    var onReflect: (DesktopReflectionTarget) -> Void
    @State private var pendingRestore: UUID?
    @State private var restoredNavigation: UUID?
    @State private var laidOut = false
    @State private var lastTracked: String?
    @State private var userScrolling = false
    // Layout samples feed callbacks only. Invalidating the chapter for every
    // estimated lazy-row adjustment can start another round of measurements.
    @State private var frameCache = PassageFrameCache()
    private final class PassageFrameCache { var frames: [String: CGRect] = [:] }
    private var passageFrames: [String: CGRect] {
        get { frameCache.frames }
        nonmutating set { frameCache.frames = newValue }
    }
    @State private var viewportHeight: CGFloat = 0
    @State private var mountedJump: String?
    @State private var sourceRestore: DesktopSourceLine.Request?
    @State private var translationReflow: DesktopSourceLine.Reflow?
    @State private var contentRevision = 0
    @State private var priorChapterTitle = ""
    @State private var priorPreferences: ReaderPreferences?
    @State private var priorColumnLayout = false
    static let coordinateSpace = "LeafhourPage"
    private var revealedOriginal: ReadingAnchor? { conversation.revealedOriginal }
    private var spokenAnchor: ReadingAnchor? { listening.reader === session ? listening.anchor : nil }

    private func capturedReadingAnchor(for passage: Passage) -> ReadingAnchor {
        let preferences = session.state.preferences
        if preferences.viewMode == .translation, let translation = session.translations[passage.id] {
            let target = session.translationSettings.targetLanguage
            if let text = ReadingLocator.layerText(for: passage, layer: preferences.translationVariant.rawValue,
                                                   targetLanguage: target.rawValue, translation: translation,
                                                   currentTargetLanguage: target.rawValue),
               let offset = translatedText.translationOffset(in: passage.id, text: text),
               let anchor = DesktopReadingLocator.anchor(passage: passage, session: session, layer: preferences.translationVariant.rawValue,
                                                         targetLanguage: target, utf16Offset: offset) {
                return anchor
            }
            return ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id)
        }
        guard let offsets = visibleText.sourceOffsets(in: passage, markdown: session.book.rendersMarkdown) else {
            return ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id)
        }
        var anchor = ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id, characterOffset: offsets.scalar)
        if let text = ReadingLocator.layerText(for: passage, layer: "original", targetLanguage: nil, translation: nil) {
            anchor = ReadingLocator.locatorAnchor(anchor: anchor, layer: "original", targetLanguage: nil, text: text, utf16Offset: offsets.utf16)
        }
        return anchor
    }

    private func restoreRequest(for anchor: ReadingAnchor, navigationID: UUID? = nil) -> DesktopSourceLine.Request? {
        let navigation = navigationID ?? session.navigationID
        guard let layer = anchor.layer else {
            return anchor.characterOffset > 0 && anchor.pageY == nil && anchor.resourceY == nil
                ? DesktopSourceLine.Request(navigationID: navigation, anchor: anchor) : nil
        }
        guard let passage = session.book.chapters.first(where: { $0.id == anchor.chapterID })?.passages.first(where: { $0.id == anchor.passageID }) else {
            return DesktopSourceLine.Request(navigationID: navigation, anchor: anchor)
        }
        if layer == "original" {
            return DesktopSourceLine.Request(navigationID: navigation, anchor: anchor)
        }
        let preferences = session.state.preferences
        let target = session.translationSettings.targetLanguage
        let translation = session.translations[passage.id]
        if let offset = DesktopReadingLocator.resolvedTranslationOffset(anchor: anchor, passage: passage, translation: translation,
                                                                        variant: preferences.translationVariant, targetLanguage: target,
                                                                        onIssue: { message in library.error = message }) {
            return DesktopSourceLine.Request(navigationID: navigation, anchor: anchor, translatedUTF16Offset: offset)
        }
        return DesktopSourceLine.Request(navigationID: navigation, anchor: ReadingAnchor(chapterID: anchor.chapterID, passageID: anchor.passageID))
    }

    private var canResumeFollowing: Bool { !userScrolling && listening.phase == .playing }

    private var parallelColumns: Bool { usesColumns && session.state.preferences.viewMode == .parallel }
    private var flowingColumns: Bool { usesColumns && !parallelColumns }
    private var columns: DesktopColumnPair? {
        parallelColumns ? options.columns(width: proseWidth, preferences: session.state.preferences) : nil
    }
    @State private var chapterScroll = DesktopChapterScroll()
    @State private var keyboardMove: UUID?
    @State private var focus: DesktopReaderFocus?
    @State private var crossing: (chapter: Int, step: DesktopReadingStep)?
    @State private var pageWindow: DesktopPagePlan.Window?
    @State private var hoveredPassage: String?
    @State private var preview = false
    @State private var edgePull: CGFloat = 0
    @State private var pageStep: DesktopPageTurn?
    @State private var chapterMeasure = DesktopChapterMeasure()
    @State private var priorWidth: CGFloat = 0
    @State private var visibleText = DesktopVisibleText()
    @State private var translatedText = DesktopVisibleText()
    @State private var priorOptions = DesktopReadingOptions()
    private var spreads: [DesktopReadingSpread] { DesktopReadingSpread.chapter(pagePassages) }
    private struct NavigationLayout: Equatable {
        let navigationID: UUID
        let ready: Bool
        let flowingColumns: Bool
    }
    private var navigationLayout: NavigationLayout {
        .init(navigationID: session.navigationID, ready: proseWidth > 0 && viewportHeight > 0, flowingColumns: flowingColumns)
    }

    private var followedPassage: String? {
        guard listening.followAlong, !playbackScrollDeferred, pendingRestore == nil,
              let anchor = spokenAnchor, anchor.chapterID == session.chapter.id else { return nil }
        return anchor.passageID
    }

    private var pagePassages: ArraySlice<Passage> {
        let passages = session.chapter.passages
        guard let heading = passages.first, heading.heading,
              MarkdownDocument(source: heading.text).text.trimmingCharacters(in: .whitespacesAndNewlines) == session.chapter.title else {
            return passages[...]
        }
        // The chapter header already displays an identical source heading.
        let body = passages.dropFirst()
        if body.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) == session.chapter.title {
            return body.dropFirst()
        }
        return body
    }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if options.mode == .pages {
                    paginated
                } else {
                    scrolling(proxy)
                }
            }
            .focusedSceneValue(\.desktopReadingActions, DesktopReadingActions(
                mode: options.mode, immersive: options.immersive, showShortcuts: showShortcuts, toggle: {
                    options.immersive.toggle()
                    chromeRevealed = false
                }, step: { perform($0, using: proxy) }))
            .background {
                DesktopReaderInput(mode: options.mode, enabled: acceptsInput,
                                   ready: options.mode == .pages || scrollReady, step: { perform($0, using: proxy) }, pull: { edgePull = $0 }, showShortcuts: showShortcuts, preview: { preview = $0 }, reveal: { if options.immersive { chromeRevealed = $0 } })
            }
            .overlay {
                if let columns { DesktopColumnDivider(columns: columns, share: $options.sourceShare, color: palette.muted) }
            }
            .overlay(alignment: .bottom) {
                if preview && acceptsInput, let id = hoveredPassage ?? focus?.passage,
                   let passage = session.chapter.passages.first(where: { $0.id == id }), !passage.heading {
                    previewCard(passage)
                }
            }
            .onChange(of: acceptsInput) { _, enabled in if !enabled { preview = false; edgePull = 0 } }
            .onChange(of: session.navigationID, initial: true) { _, _ in
                hoveredPassage = nil
                keyboardMove = nil
                focus = nil
                chapterMeasure = DesktopChapterMeasure(session.chapter)
            }
            .onChange(of: options.mode) { previous, mode in
                edgePull = 0
                focus = nil
                keyboardMove = nil
                crossing = nil
                pageWindow = nil
                if mode == .focus, let id = DesktopReaderFocus.initial(pagePassages, requested: session.currentAnchor?.passageID) {
                    focus = DesktopReaderFocus(passage: id)
                }
                guard previous == .pages || mode == .pages else { return }
                pageStep = nil
                restoredNavigation = nil
                pendingRestore = nil
                sourceRestore = nil
                laidOut = false
                lastTracked = nil
                hoveredPassage = nil
            }
        }
        .foregroundStyle(palette.ink)
    }

    private var scrollReady: Bool {
        !session.loadingChapter && pendingRestore == nil && laidOut
    }

    private func perform(_ step: DesktopReadingStep, using proxy: ScrollViewProxy) {
        switch step {
        case let .page(direction) where options.mode == .pages:
            pageStep = DesktopPageTurn(direction: direction)
        case let .page(direction), let .line(direction):
            guard scrollReady else { return }
            let line = step == .line(direction)
            let result = chapterScroll.move(direction: direction, line: line)
            switch result {
            case .moved:
                detachPlayback()
                mountedJump = nil
                sourceRestore = nil
                session.protectOpeningPosition()
                session.recordReadingInteraction()
                keyboardMove = UUID()
            case .boundary:
                let destination = session.chapterIndex + direction
                guard !line, session.book.chapters.indices.contains(destination) else { return }
                crossing = (destination, step)
                navigateChapter(destination)
            case .unavailable: break
            }
        case .sentence, .paragraph: moveFocus(step, using: proxy)
        }
    }

    private func previewCard(_ passage: Passage) -> some View {
        let saved = session.translations[passage.id]
        let text = saved?.original == passage.text ? saved?.text(session.state.preferences.translationVariant) : nil
        return Group {
            if let text { Text(verbatim: text) } else { Text("Translation unavailable") }
        }
        .font(.body).lineLimit(8).padding(16)
        .frame(maxWidth: min(620, proseWidth), alignment: .leading)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(palette.line) }
        .shadow(color: .black.opacity(0.09), radius: 12, y: 4).padding(20)
        .allowsHitTesting(false)
    }

    private var spokenLayers: DesktopSpokenLayers? {
        guard let anchor = spokenAnchor, anchor.chapterID == session.chapter.id else { return nil }
        let layers = DesktopSpokenLayers(passage: anchor.passageID, variant: listening.spokenClip?.variant,
                                         showBoth: showListeningTranslation)
        let base = session.state.preferences
        return layers.applying(to: base) == base && anchor.passageID != revealedOriginal?.passageID ? nil : layers
    }

    private var paginated: some View {
        let layout = DesktopPagePlan.Layout(navigation: session.navigationID, revision: session.contentRevision,
            width: proseWidth, height: viewportHeight, preferences: session.state.preferences,
            options: options, revealed: revealedOriginal?.passageID, spoken: spokenLayers)
        return DesktopPagedChapter(session: session, start: pagePassages.startIndex, layout: layout,
            title: translation.title(session.chapter, in: session, library: library), bookTitle: title, palette: palette, turn: pageStep, edgePull: edgePull,
            playback: { followedPassage == nil ? nil : listening.pageLocation },
            cursor: DesktopPageCursor(defaults: library.readingDefaults,
                key: DesktopReadingOptions.key(owner: library.account?.id, book: session.book.id) + ".translatedCursor"),
            window: $pageWindow, progress: $progress, manual: detachPlayback, navigateChapter: navigateChapter,
            row: { passageRow($0, part: $1) })
        .coordinateSpace(name: Self.coordinateSpace)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
        .onPreferenceChange(PassageBounds.self) { frames in
            passageFrames = frames
            if !frames.isEmpty {
                laidOut = true
                requestTranslation()
            }
        }
        .onChange(of: pageWindow) { _, _ in requestTranslation() }
        .onChange(of: translation.activation) { _, _ in requestTranslation() }
        .onChange(of: translationActive) { _, active in
            if active { requestTranslation() } else { translation.invalidateWindow() }
        }
    }

    private func detachPlayback() {
        if listening.reader === session { listening.followAlong = false }
        if let selectedPassage { onClearPassage(selectedPassage) }
    }

    private func moveFocus(_ step: DesktopReadingStep, using proxy: ScrollViewProxy) {
        guard options.mode == .focus, !session.loadingChapter, !pagePassages.isEmpty else { return }
        let passages = pagePassages
        let current = focus?.passage ?? session.currentAnchor?.passageID
        var index = passages.firstIndex(where: { $0.id == current }) ?? passages.startIndex
        var hit: DesktopSentenceHit?
        var raw = 0
        var translated: Int?
        switch step {
        case let .paragraph(delta): index += delta
        case let .sentence(delta):
            while passages.indices.contains(index) {
                let passage = passages[index]
                let segment = ReadingLayers.segments(passage: passage, preferences: session.state.preferences,
                    translation: session.translations[passage.id]).first { !$0.isTranslation }
                let text = segment?.text ?? session.translations[passage.id]?.text(session.state.preferences.translationVariant) ?? passage.text
                let narration = DesktopNarrationText(text, usesMarkdown: segment != nil && session.book.rendersMarkdown)
                let count = narration.sentences.count
                let base = passage.id == current ? focus?.sentence?.index : nil
                let position = base.map { $0 + delta } ?? (delta < 0 ? count - 1 : 0)
                if narration.sentences.indices.contains(position) {
                    let start = narration.sentences[position].sourceOffset
                    if segment == nil { translated = start } else { raw = start }
                    hit = DesktopSentenceHit(index: position, count: count, translated: segment == nil)
                    break
                }
                index += delta
            }
        case .page, .line: return
        }
        guard passages.indices.contains(index) else {
            let destination = session.chapterIndex + (index < passages.startIndex ? -1 : 1)
            guard session.book.chapters.indices.contains(destination) else { return }
            crossing = (destination, step)
            navigateChapter(destination)
            return
        }
        detachPlayback()
        let passage = passages[index]
        let anchor = ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id,
                                   characterOffset: SourceTextOffsets(passage.text).scalarOffset(forUTF16Offset: raw))
        focus = DesktopReaderFocus(passage: passage.id, sentence: hit)
        progress = chapterMeasure.progress(passage.id)
        session.protectOpeningPosition()
        session.recordVisible(anchor, navigationID: session.navigationID)
        session.recordReadingInteraction()
        if current != passage.id || hit == nil { jump(to: passage.id, using: proxy) }
        if #available(macOS 15, *) {
            sourceRestore = DesktopSourceLine.Request(navigationID: session.navigationID, anchor: anchor,
                                                      translatedUTF16Offset: translated)
        }
    }

    // In short chapters a single screen can replace most of the measured
    // rows. Use exact heights so a keyboard jump cannot oscillate between
    // lazy estimates. Keep large chapters and resource-heavy books lazy.
    @ViewBuilder private func chapterStack<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        let passages = session.chapter.passages
        if passages.count <= 48 && passages.allSatisfy({ $0.resourcePath == nil })
            && passages.reduce(0, { $0 + $1.text.utf8.count }) <= 32768 {
            VStack(alignment: .leading, spacing: 20, content: rows)
        } else {
            LazyVStack(alignment: .leading, spacing: 20, content: rows)
        }
    }

    private var scrollingContent: some View {
        trackingUserScroll(ScrollView {
            chapterStack {
                VStack(alignment: .leading, spacing: 15) {
                    Text(title).font(bookFont(16)).italic().foregroundStyle(palette.muted)
                    Text(translation.title(session.chapter, in: session, library: library))
                        .font(bookFont(39, weight: .medium)).accessibilityAddTraits(.isHeader)
                    if !author.isEmpty { Text(author).font(.system(size: 12)).foregroundStyle(palette.muted) }
                    Rectangle().fill(palette.accent.opacity(0.38)).frame(width: 33, height: 1)
                }
                .padding(.bottom, 17)
                .id("chapter-heading")
                if parallelColumns {
                    comparisonHeadings
                }
                if flowingColumns {
                    ForEach(spreads) { spread in
                        if spread.passages.count > 1 {
                            DesktopReadingSpreadLayout(spacing: 20, heightLimit: max(420, viewportHeight - 48)) {
                                ForEach(spread.passages) { passageRow($0) }
                            }
                            .id(spread.id)
                        } else {
                            passageRow(spread.passages[spread.passages.startIndex])
                        }
                    }
                } else {
                    ForEach(pagePassages) { passageRow($0) }
                }
                Spacer().frame(height: 150).id("chapter-end")
            }
            .frame(maxWidth: pageWidth)
            .padding(.horizontal, Self.pageInset).padding(.top, DesktopChapterScroll.headingInset)
            .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .top)
            .background {
                if let selectedPassage {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { onClearPassage(selectedPassage) }
                        .accessibilityHidden(true)
                }
            }
            .background { DesktopChapterScrollMarker(owner: chapterScroll) }
            .coordinateSpace(name: DesktopSourceLine.contentSpace)
            .modifier(LegacyReaderScrollOffset { offset in
                toolbarVisibility.update(offset: offset, userDriven: laidOut && pendingRestore == nil)
            })
        })
    }

    private var translationViewport: some View {
        scrollingContent
            .onChange(of: session.chapter.id) { _, _ in toolbarVisibility.reveal() }
            .onChange(of: session.chapterLoadError) { _, error in if error != nil { crossing = nil } }
            .coordinateSpace(name: Self.coordinateSpace)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                viewportHeight = height
                if translation.needsWindow { requestTranslation() }
            }
            .onChange(of: proseWidth) { _, _ in
                if translation.needsWindow { requestTranslation() }
            }
            .onChange(of: translation.activation) { _, _ in requestTranslation() }
            .onChange(of: translationActive) { _, active in
                if active { requestTranslation() } else { translation.invalidateWindow() }
            }
            .onChange(of: session.loadingChapter) { _, loading in
                if loading { translation.invalidateWindow() }
            }
            .onChange(of: contentsVisible) { _, visible in
                if visible, translation.activation != nil {
                    translation.invalidateWindow()
                    requestTranslation()
                }
            }
            .onChange(of: contentsChapters) { _, chapters in
                guard contentsVisible, translation.activation != nil, session.book.chapters.count > 32, !chapters.isEmpty else { return }
                translation.invalidateWindow()
                requestTranslation()
            }
    }

    private func scrolling(_ proxy: ScrollViewProxy) -> some View {
        translationViewport
            .onChange(of: followedPassage, initial: true) { _, passage in
                guard let passage else { return }
                let visible = passageFrames[passage].map { $0.maxY > 0 && $0.minY < viewportHeight } == true
                if !visible {
                    let target = pagePassages.contains { $0.id == passage } ? passage : "chapter-heading"
                    jump(to: target, using: proxy)
                }
            }
            .onPreferenceChange(PassageBounds.self) { frames in
                updatePassages(frames, using: proxy)
            }
            .task(id: navigationLayout) { await restoreNavigation(using: proxy) }
            .task(id: keyboardMove) {
                // Clip-view scrolls do not produce SwiftUI gesture phases.
                // Sample the settled TextKit line, including within long paragraphs.
                guard keyboardMove != nil else { return }
                let revision = session.navigationID
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                guard revision == session.navigationID, pendingRestore == nil, !userScrolling,
                      let top = topPassage(in: passageFrames, flowing: flowingColumns),
                      let passage = pagePassages.first(where: { $0.id == top.key }) else { return }
                let anchor = capturedReadingAnchor(for: passage)
                lastTracked = passage.id
                if options.mode == .focus { focus = DesktopReaderFocus(passage: passage.id) }
                progress = chapterMeasure.progress(passage.id)
                session.recordVisible(anchor, navigationID: revision)
                requestTranslation()
            }
    }

    private func updatePassages(_ frames: [String: CGRect], using proxy: ScrollViewProxy) {
        let previousFrames = passageFrames
        passageFrames = frames
        preserveTranslationAnchor(from: previousFrames, using: proxy)
        if let mountedJump, frames[mountedJump] != nil {
            self.mountedJump = nil
            proxy.scrollTo(mountedJump, anchor: .top)
        }
        if #available(macOS 15, *) {
            if !userScrolling, translation.needsWindow { requestTranslation() }
        } else if translation.needsWindow || topPassage(in: frames, flowing: flowingColumns)?.key != lastTracked {
            requestTranslation()
        }
        guard laidOut, pendingRestore == nil,
              let visible = topPassage(in: frames, flowing: flowingColumns),
              visible.key != lastTracked else { return }
        // Geometry callbacks also report reflows. With scroll phases,
        // only a gesture or its momentum owns checkpoints.
        if #available(macOS 15, *) {
            guard userScrolling else { return }
        } else if followedPassage != nil {
            return
        }
        if options.mode == .focus { focus = DesktopReaderFocus(passage: visible.key) }
        lastTracked = visible.key
        progress = chapterMeasure.progress(visible.key)
        session.protectOpeningPosition()
        session.recordVisible(ReadingAnchor(chapterID: session.chapter.id, passageID: visible.key), navigationID: session.navigationID)
        session.recordReadingInteraction()
    }

    private func restoreNavigation(using proxy: ScrollViewProxy) async {
        let revision = navigationLayout.navigationID
        guard navigationLayout.ready, restoredNavigation != revision else { return }
        translation.invalidateWindow()
        pendingRestore = revision
        // The split view can briefly propose its minimum width when the book opens.
        // Let the real column tree mount before a lazy scroll attempts to find its target.
        do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
        let anchor = session.currentAnchor
        sourceRestore = nil
        mountedJump = nil
        lastTracked = anchor?.passageID
        let step = crossing?.chapter == session.chapterIndex ? crossing?.step : nil
        crossing = nil
        let backwards = step == .paragraph(-1) || step == .sentence(-1)
        let initial = DesktopReaderFocus.initial(pagePassages, requested: anchor?.passageID, backwards: backwards)
        progress = DesktopChapterMeasure(session.chapter).progress(initial ?? "")
        if step == .page(-1) {
            proxy.scrollTo("chapter-end", anchor: .bottom)
            pendingRestore = nil
            restoredNavigation = revision
            laidOut = true
            keyboardMove = UUID()
            return
        }
        if options.mode == .focus, let initial {
            focus = DesktopReaderFocus(passage: initial)
            if let step, step != .page(1) {
                pendingRestore = nil
                restoredNavigation = revision
                laidOut = true
                if case .sentence = step {
                    jump(to: initial, using: proxy)
                    moveFocus(step, using: proxy)
                } else {
                    moveFocus(.paragraph(0), using: proxy)
                }
                requestTranslation()
                return
            }
        }
        if let anchor, anchor.chapterID == session.chapter.id, session.chapter.passages.contains(where: { $0.id == anchor.passageID }) {
            let firstProse = session.chapterIndex == 1 ? classic?.firstProse(in: session.chapter)?.id : nil
            let atStart = anchor.passageID == pagePassages.first?.id || anchor.passageID == firstProse
            if !pagePassages.contains(where: { $0.id == anchor.passageID }) || (atStart && anchor.characterOffset == 0) {
                proxy.scrollTo("chapter-heading", anchor: .top)
            } else {
                jump(to: anchor.passageID, using: proxy)
            }
        } else { proxy.scrollTo("chapter-heading", anchor: .top) }
        // Mount the target row before reading its exact layout so the
        // paragraph jump cannot overwrite the last source-line restore.
        var lineRestore: DesktopSourceLine.Request?
        if #available(macOS 15, *), !userScrolling, let listeningRestore,
           listeningRestore.navigationID == revision, listeningRestore.anchor.chapterID == session.chapter.id {
            lineRestore = listeningRestore
        } else if #available(macOS 15, *), !userScrolling, let anchor, anchor.chapterID == session.chapter.id,
           anchor.pageY == nil, anchor.resourceY == nil,
           let passage = pagePassages.first(where: { $0.id == anchor.passageID }) {
            let translationLocator = anchor.layer != nil && anchor.layer != "original" && anchor.layerOffset != nil
            if translationLocator || anchor.characterOffset > 0 {
                let layers = ReadingLayers.segments(passage: passage, preferences: session.state.preferences,
                                                    translation: session.translations[passage.id])
                if translationLocator || spokenAnchor?.passageID == anchor.passageID || revealedOriginal == anchor
                    || layers.contains(where: { !$0.isTranslation }) {
                    lineRestore = restoreRequest(for: anchor, navigationID: revision)
                }
            }
        }
        if !flowingColumns { sourceRestore = lineRestore }
        do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
        if pendingRestore == revision {
            // A lazy spread can report estimated source-line coordinates until the
            // passage has been brought into view and the preceding spreads are measured.
            if flowingColumns, !userScrolling { sourceRestore = lineRestore }
            pendingRestore = nil
            restoredNavigation = revision
            laidOut = true
            requestTranslation()
        }
    }

    private func jump(to passageID: String, using proxy: ScrollViewProxy) {
        mountedJump = nil
        if flowingColumns, passageFrames[passageID] == nil,
           let spread = spreads.first(where: { $0.passages.contains { $0.id == passageID } }),
           spread.passages.count > 1 {
            // A far-away spread must be mounted before the proxy can see its passage IDs.
            mountedJump = passageID
            proxy.scrollTo(spread.id, anchor: .top)
        } else {
            proxy.scrollTo(passageID, anchor: .top)
        }
    }

    private var comparisonHeadings: some View {
        let sourceFirst = session.state.preferences.parallelOrder == .sourceFirst
        return HStack(spacing: DesktopTranslationViewport.columnGap) {
            Text(sourceFirst ? LocalizedStringKey("Original") : "Translation")
                .frame(width: columns?.left, alignment: .leading)
            Text(sourceFirst ? LocalizedStringKey("Translation") : "Original")
                .frame(width: columns?.right, alignment: .leading)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(palette.muted)
        .accessibilityAddTraits(.isHeader)
    }

    private func passageRow(_ passage: Passage, part: DesktopPageSlice? = nil) -> some View {
        let anchor = ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id)
        return PassageRow(session: session, passage: passage, palette: palette,
                   columns: columns, options: options, part: part, visibleText: part == nil ? visibleText : nil,
                   translatedText: part == nil ? translatedText : nil,
                   focused: options.mode == .focus && focus?.passage == passage.id ? focus : nil,
                   hover: { inside in
                       if inside { hoveredPassage = passage.id }
                       else if hoveredPassage == passage.id { hoveredPassage = nil }
                   },
                   revealsOriginal: revealedOriginal?.passageID == passage.id,
                   sourceRestore: sourceRestore?.anchor.passageID == passage.id ? sourceRestore : nil,
                   listening: spokenAnchor?.passageID == passage.id ? listening : nil,
                   followsPlayback: followedPassage == passage.id,
                   showListeningTranslation: showListeningTranslation,
                   translating: translation.pending.contains(passage.id),
                   revealTranslation: translation.revealed.contains(passage.id),
                   isSelected: selectedPassage == anchor,
                   selectPassage: {
                       if listening.reader === session { listening.followAlong = false }
                       onSelectPassage(anchor)
                   }, clearPassage: { onClearPassage(anchor) },
                   onSelectText: {
                       if listening.reader === session { listening.followAlong = false }
                       onClearPassage(anchor)
                   },
                   ask: { onAsk(anchor) }, askSentence: { sentence in
                       let offset = SourceTextOffsets(passage.text).scalarOffset(forUTF16Offset: sentence.sourceOffset)
                       onAskSentence(ReadingAnchor(chapterID: anchor.chapterID, passageID: anchor.passageID,
                                                   characterOffset: offset), sentence.quote)
                   }, listen: { onListen(anchor, $0) }, addNote: { onNote(anchor) }, reflect: onReflect)
            .id(passage.id)
            .background {
                GeometryReader { frame in
                    Color.clear.preference(key: PassageBounds.self, value: [passage.id: frame.frame(in: .named(Self.coordinateSpace))])
                }
            }
    }

    private func requestTranslation() {
        guard laidOut, pendingRestore == nil, translationActive else { return }
        if options.mode == .pages, pageWindow?.chapter != session.chapter.id { return }
        translation.request(.init(height: viewportHeight, width: proseWidth, frames: passageFrames,
                                  options: options, pages: options.mode == .pages ? pageWindow : nil),
                            session: session, library: library, contentsVisible: contentsVisible, contentsChapters: contentsChapters)
    }

    private func topPassage(in frames: [String: CGRect], flowing: Bool) -> (key: String, value: CGRect)? {
        let visible = frames.filter { $0.value.maxY > 20 && $0.value.minY < viewportHeight }
        if flowing, let first = pagePassages.first(where: { visible[$0.id] != nil }), let frame = visible[first.id] {
            return (first.id, frame)
        }
        return visible.min { $0.value.minY < $1.value.minY }
    }

    private func preserveTranslationAnchor(from previousFrames: [String: CGRect], using proxy: ScrollViewProxy) {
        let currentTitle = translation.title(session.chapter, in: session, library: library)
        let preferences = session.state.preferences
        let oldFlow = priorColumnLayout && priorPreferences?.viewMode != .parallel
        let changedColumns = priorColumnLayout != usesColumns || oldFlow != flowingColumns
        guard contentRevision != session.contentRevision || priorChapterTitle != currentTitle
                || priorPreferences != preferences || changedColumns || priorWidth != proseWidth || priorOptions != options else { return }
        contentRevision = session.contentRevision
        priorChapterTitle = currentTitle
        priorPreferences = preferences
        priorColumnLayout = usesColumns
        priorWidth = proseWidth
        priorOptions = options
        guard laidOut, !userScrolling, pendingRestore == nil, sourceRestore == nil, mountedJump == nil,
              let top = topPassage(in: previousFrames, flowing: oldFlow) else { return }
        if #available(macOS 15, *), let anchor = session.currentAnchor,
           anchor.passageID == top.key, top.value.minY < 0, passageFrames[top.key] != nil {
            if preferences.viewMode != .translation, anchor.characterOffset > 0 {
                sourceRestore = DesktopSourceLine.Request(navigationID: session.navigationID, anchor: anchor)
                return
            }
            if preferences.viewMode == .translation, let layer = anchor.layer, layer != "original", anchor.layerOffset != nil {
                sourceRestore = restoreRequest(for: anchor, navigationID: session.navigationID)
                return
            }
        }
        guard let updated = passageFrames[top.key] else {
            if changedColumns, pagePassages.contains(where: { $0.id == top.key }) {
                jump(to: top.key, using: proxy)
            }
            return
        }
        let proportional = top.value.minY < 0 ? top.value.minY * updated.height / max(1, top.value.height) : top.value.minY
        let retainedY = max(proportional, -max(0, updated.height - 22))
        let delta = updated.minY - retainedY
        if abs(delta) > 0.5 { translationReflow = DesktopSourceLine.Reflow(delta: delta) }
    }

    @ViewBuilder private func trackingUserScroll<Content: View>(_ view: Content) -> some View {
        if #available(macOS 15, *) {
            view.modifier(DesktopSourceLineScroller(request: sourceRestore, reflow: translationReflow) { request in
                if sourceRestore == request { sourceRestore = nil }
            })
            .onScrollGeometryChange(for: CGFloat.self, of: { geometry in
                ((geometry.contentOffset.y + geometry.contentInsets.top) / 4).rounded() * 4
            }, action: { _, offset in
                toolbarVisibility.update(offset: offset, userDriven: userScrolling && pendingRestore == nil)
            })
            .onScrollPhaseChange { _, phase in
                if phase == .idle && userScrolling, pendingRestore == nil,
                   let top = topPassage(in: passageFrames, flowing: flowingColumns),
                   let passage = pagePassages.first(where: { $0.id == top.key }) {
                    let anchor = capturedReadingAnchor(for: passage)
                    session.recordVisible(anchor, navigationID: session.navigationID)
                }
                userScrolling = phase == .interacting || (phase == .decelerating && userScrolling)
                if phase == .interacting {
                    translation.invalidateWindow()
                    if listening.reader === session, listening.phase != .stopped { playbackScrollDeferred = true }
                    sourceRestore = nil
                    mountedJump = nil
                    session.protectOpeningPosition()
                    session.recordReadingInteraction()
                }
                if phase == .idle { requestTranslation() }
            }
            .task(id: canResumeFollowing) {
                guard canResumeFollowing, playbackScrollDeferred else { return }
                do {
                    try await Task.sleep(for: .seconds(2))
                    playbackScrollDeferred = false
                } catch {}
            }
            .onDisappear { playbackScrollDeferred = false }
        } else {
            view
        }
    }
}

private struct LegacyReaderScrollOffset: ViewModifier {
    var update: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
        } else {
            content.onGeometryChange(for: CGFloat?.self) { geometry in
                geometry.bounds(of: .scrollView(axis: .vertical)).map { ($0.minY / 4).rounded() * 4 }
            } action: { offset in
                if let offset { update(offset) }
            }
        }
    }
}

private struct PassageBounds: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct PassageRow: View {
    let session: ReaderSession
    var passage: Passage
    var palette: ReadingPalette
    var columns: DesktopColumnPair?
    var options: DesktopReadingOptions
    var part: DesktopPageSlice?
    var visibleText: DesktopVisibleText?
    var translatedText: DesktopVisibleText?
    var focused: DesktopReaderFocus?
    var hover: (Bool) -> Void
    @State private var hovered = false
    @State private var hoveredSentence: DesktopSentenceHit?
    @Environment(\.colorSchemeContrast) private var contrast
    var revealsOriginal: Bool
    var sourceRestore: DesktopSourceLine.Request?
    var listening: DesktopListening?
    var followsPlayback: Bool
    var showListeningTranslation: Bool
    var translating: Bool
    var revealTranslation: Bool
    var isSelected: Bool
    var selectPassage: () -> Void
    var clearPassage: () -> Void
    var onSelectText: () -> Void
    var ask: () -> Void
    var askSentence: (DesktopSpokenSentence) -> Void
    var listen: (Int?) -> Void
    var addNote: () -> Void
    var reflect: (DesktopReflectionTarget) -> Void
    private var preferences: ReaderPreferences { session.state.preferences }
    private var listeningHere: Bool { listening != nil }
    private var spokenClip: DesktopSpokenClip? { listening?.spokenClip }
    private var visiblePreferences: ReaderPreferences {
        var visible = preferences
        if revealsOriginal { visible.viewMode = .source }
        if let part { return part.spoken?.applying(to: visible) ?? visible }
        guard listeningHere else { return visible }
        return DesktopSpokenLayers(passage: passage.id, variant: spokenClip?.variant,
                                   showBoth: showListeningTranslation).applying(to: visible)
    }
    private var parallelStyle: ReaderParallelStyle { visiblePreferences.parallelStyle }
    @State private var sourceExpanded = false
    @State private var revealedVariant: ReaderTranslationVariant?
    @State private var selectedTranslation = false

    private var canShowOriginal: Bool {
        preferences.viewMode == .translation && !listeningHere && !revealsOriginal && layers.first?.isTranslation == true
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            content
            if isSelected { passageTools }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { inside in
            hovered = inside
            hover(inside)
            if !inside { hoveredSentence = nil }
        }
        .background {
            if focused != nil || (hovered && preferences.viewMode == .parallel) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(palette.accent.opacity(focused != nil ? 0.10 : 0.055))
                    .padding(-6).allowsHitTesting(false)
            }
            if isSelected {
                RoundedRectangle(cornerRadius: 9)
                    .fill(palette.accent.opacity(0.06))
                    .padding(-7)
            }
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(palette.accent.opacity(0.55))
                    .padding(-7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .leading) {
            if translating {
                DesktopTranslationGutter(tint: palette.accent)
                    .offset(x: -15)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: session.translationSettings.targetLanguage) { _, _ in
            sourceExpanded = false
            revealedVariant = nil
        }
        .contextMenu {
            if !passage.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Listen from Here", systemImage: "headphones") { listen(nil) }
                Button("Ask About This Passage", systemImage: "bubble.left", action: ask)
                Button("Worth Revisiting", systemImage: "bookmark", action: reflectOnPassage)
                Button("Add Note to This Passage", systemImage: "note.text", action: addNote)
            }
        }
    }

    private var content: some View {
        Group {
            if let path = passage.resourcePath, session.canReadResource(path),
               let url = session.readableResourceURL(path), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: part?.illustrationHeight ?? 450)
                    .accessibilityLabel(passage.alternative ?? String(localized: "Book illustration"))
            } else {
                let segments = layers
                if let columns, !passage.heading, passage.resourcePath == nil,
                   !passage.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(alignment: .top, spacing: DesktopTranslationViewport.columnGap) {
                        let sourceFirst = preferences.parallelOrder == .sourceFirst
                        comparisonCell(segments, translation: !sourceFirst)
                            .frame(width: columns.left, alignment: .leading)
                        comparisonCell(segments, translation: sourceFirst)
                            .frame(width: columns.right, alignment: .leading)
                    }
                } else {
                    let isParallel = preferences.viewMode == .parallel || (segments.count > 1 && listeningHere)
                    VStack(alignment: .leading, spacing: isParallel ? 10 : 8) {
                        ForEach(segments, id: \.isTranslation) { segment in
                            layer(segment, isParallel: isParallel)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func comparisonCell(_ segments: [ReadingLayerSegment], translation: Bool) -> some View {
        if let segment = segments.first(where: { $0.isTranslation == translation }) {
            layer(segment, isParallel: true)
        } else if translation && !revealsOriginal && visiblePreferences.viewMode == .parallel
                    && (part == nil || session.translations[passage.id]?.text(preferences.translationVariant) == nil) {
            Text(translating ? LocalizedStringKey("Translating passage") : "Translation unavailable")
                .font(.caption)
                .foregroundStyle(palette.muted)
        } else {
            Color.clear.frame(height: 0).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func layer(_ segment: ReadingLayerSegment, isParallel: Bool) -> some View {
        if segment.isTranslation && isParallel {
            comparison(segment, style: parallelStyle)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                if !segment.isTranslation && sourceExpanded && canShowOriginal {
                    Button("Hide Original", systemImage: "chevron.up") { sourceExpanded = false }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(palette.accent)
                } else if !segment.isTranslation && revealsOriginal {
                    Text("Original").font(.caption).foregroundStyle(palette.muted)
                }
                prose(segment, ink: !segment.isTranslation && sourceExpanded && canShowOriginal ? palette.muted : palette.ink)
                    .modifier(DesktopTranslationReveal(animate: segment.isTranslation && revealTranslation))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var passageTools: some View {
        HStack(spacing: 1) {
            passageAction("Copy Passage", image: "document.on.document", perform: copyPassage)
            passageAction("Ask About This Passage", image: "bubble.left", perform: ask)
            passageAction("Listen from Here", image: "headphones") { listen(nil) }
            passageAction("Worth Revisiting", image: "bookmark", perform: reflectOnPassage)
            passageAction("Add Note to This Passage", image: "note.text", perform: addNote)
            if canShowOriginal {
                passageAction(sourceExpanded ? "Hide Original" : "Show Original", image: "text.quote") {
                    sourceExpanded.toggle()
                    if !sourceExpanded { selectedTranslation = true }
                }
            }
        }
        .padding(3)
        .background(palette.panel, in: Capsule())
        .overlay { Capsule().strokeBorder(palette.line).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Passage Actions")
    }

    private func passageAction(_ title: LocalizedStringKey, image: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: image)
                .labelStyle(.iconOnly)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 29, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .help(title)
    }

    private func reflectOnPassage() {
        let translated = selectedTranslation ? layers.first(where: { $0.isTranslation }) : nil
        let variant = spokenClip?.variant ?? preferences.translationVariant
        reflect(.capture(session.book, kind: "passage", passageID: passage.id,
                         excerpt: translated?.text ?? passage.text,
                         layer: translated == nil ? "original" : variant.rawValue))
    }

    private func copyPassage() {
        let translationHidden = preferences.viewMode == .parallel && parallelStyle == .reveal
            && revealedVariant != preferences.translationVariant
        let visible = layers.filter { !$0.isTranslation || !translationHidden }
        guard let segment = visible.first(where: { $0.isTranslation == selectedTranslation }) ?? visible.first else { return }
        let narration = DesktopNarrationText(segment.text, usesMarkdown: session.book.rendersMarkdown && !segment.isTranslation)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(narration.displayedText, forType: .string)
    }

    private func comparison(_ segment: ReadingLayerSegment, style: ReaderParallelStyle) -> some View {
        let revealed = revealedVariant == preferences.translationVariant
        return VStack(alignment: .leading, spacing: 6) {
            if style == .reveal {
                Button(revealed ? "Hide Translation" : "Reveal Translation", systemImage: revealed ? "eye.slash" : "eye") {
                    revealedVariant = revealed ? nil : preferences.translationVariant
                }
                .buttonStyle(.plain).font(.caption).foregroundStyle(palette.accent)
                .padding(.vertical, 4)
            }
            if style != .reveal || revealed {
                prose(segment, ink: style.ink(in: palette))
                    .modifier(DesktopTranslationReveal(animate: revealTranslation))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(DesktopTranslationTreatment(style: style, palette: palette))
    }

    private var layers: [ReadingLayerSegment] {
        let result = ReadingLayers.segments(passage: passage, preferences: visiblePreferences,
                                            translation: session.translations[passage.id], showingSource: sourceExpanded)
        guard let part else { return result }
        return result.filter { $0.isTranslation ? part.translation != nil : part.original != nil || sourceExpanded }
    }

    private func prose(_ segment: ReadingLayerSegment, ink: Color) -> some View {
        let narration = DesktopNarrationText(segment.text, usesMarkdown: session.book.rendersMarkdown && !segment.isTranslation)
        let size = options.textSize(preferences, translated: segment.isTranslation, heading: passage.heading)
        let font = desktopReadingFont(preferences.fontStyle, size: size, weight: passage.heading ? .semibold : .regular)
        let opacity = segment.isTranslation ? options.translationInk : options.sourceInk
        let color = hovered || focused != nil || contrast == .increased ? palette.ink : ink.opacity(opacity / 100)
        let document = DesktopProseDocument(narration: narration, font: font, lineSpacing: preferences.lineSpacing,
                                             color: NSColor(color))
        let range = segment.isTranslation ? part?.translation : part?.original
        let request = sourceRestore.flatMap { ($0.translatedUTF16Offset != nil) == segment.isTranslation ? $0 : nil }
        let sourceOffset = request.map {
            $0.translatedUTF16Offset ?? SourceTextOffsets(passage.text).utf16Offset(forScalarOffset: $0.anchor.characterOffset)
        }
        let displayOffset = sourceOffset.map { min(narration.displayOffset($0), max(0, document.text.length - 1)) }
        let variant = segment.isTranslation ? visiblePreferences.translationVariant : nil
        let details = variant.map { variant in
            let label = variant == .literal ? String(localized: "Literal translation") : String(localized: "Interpretive translation")
            return segment.status == "draft" ? String(localized: "\(label) · draft") : label
        }
        let status: String?
        if columns != nil { status = nil }
        else if translating { status = String(localized: "Translating passage") }
        else { status = segment.translationMissing ? String(localized: "Original · translation unavailable") : nil }
        return SelectablePassageProse(
            document: document, narration: narration, slice: range,
            visibleText: segment.isTranslation ? translatedText : visibleText, sourcePassage: passage.id,
            sentence: focused?.sentence ?? hoveredSentence, linkSentences: options.linkSentences && preferences.viewMode == .parallel,
            onHoverSentence: { hit in if hit != hoveredSentence { hoveredSentence = hit } },
            original: segment.isTranslation ? nil : passage.text,
            listening: listening, playbackSource: segment.text, playbackVariant: variant, followsPlayback: followsPlayback,
            palette: palette, sourceRestore: request, displayOffset: displayOffset,
            onSelectText: onSelectText,
            onPassageClick: !document.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? {
                selectedTranslation = segment.isTranslation
                selectPassage()
            } : nil,
            onClearPassage: isSelected ? clearPassage : nil,
            copyPassage: isSelected ? copyPassage : nil,
            listen: listen, ask: ask, askSelection: askSentence,
            reflectSelection: { selection in
                let layer = variant?.rawValue ?? "original"
                let source = "mac:\(layer):\(selection.sourceOffset):\(selection.quote.utf16.count)"
                reflect(.capture(session.book, kind: "highlight", sourceID: source, passageID: passage.id,
                                 excerpt: selection.quote, layer: layer))
            },
            originalAction: segment.isTranslation && canShowOriginal ? { sourceExpanded.toggle() } : nil,
            originalIsExpanded: sourceExpanded, translationDetails: details, status: status
        )
    }


}

private struct SelectablePassageProse: View {
    var document: DesktopProseDocument
    var narration: DesktopNarrationText
    var slice: NSRange?
    var visibleText: DesktopVisibleText?
    var sourcePassage: String?
    var sentence: DesktopSentenceHit?
    var linkSentences: Bool
    var onHoverSentence: (DesktopSentenceHit?) -> Void
    var original: String?
    var listening: DesktopListening?
    var playbackSource: String
    var playbackVariant: ReaderTranslationVariant?
    var followsPlayback: Bool
    var palette: ReadingPalette
    var sourceRestore: DesktopSourceLine.Request?
    var displayOffset: Int?
    var onSelectText: () -> Void
    var onPassageClick: (() -> Void)?
    var onClearPassage: (() -> Void)?
    var copyPassage: (() -> Void)?
    var listen: (Int?) -> Void
    var ask: () -> Void
    var askSelection: (DesktopSpokenSentence) -> Void
    var reflectSelection: (DesktopSpokenSentence) -> Void
    var originalAction: (() -> Void)?
    var originalIsExpanded: Bool
    var translationDetails: String?
    var status: String?
    @State private var selection: DesktopProseSelection?
    @State private var selectionReset = UUID()
    @State private var sourceLine: DesktopSourceLine.Position?
    @State private var playbackLine: CGRect?

    var body: some View {
        let playbackPoint = listening?.playbackOffset(in: playbackSource, variant: playbackVariant).map(narration.displayOffset)
        let range = NSIntersectionRange(slice ?? NSRange(location: 0, length: document.text.length),
                                        NSRange(location: 0, length: document.text.length))
        let text = slice == nil ? document.text : document.text.attributedSubstring(from: range)
        let point = playbackPoint.flatMap { NSLocationInRange($0, range) ? $0 - range.location : nil }
        DesktopSelectableProse(text: text, sourcePoint: displayOffset, playbackPoint: point,
                               followsPlayback: followsPlayback, selectionReset: selectionReset, onSelection: { value in
            selection = value.map { DesktopProseSelection(range: NSRange(location: range.location + $0.range.location,
                                                                          length: $0.range.length), rect: $0.rect) }
            if value != nil { onSelectText() }
        }, onSourceLine: { y in
            if let sourceRestore, let y {
                sourceLine = DesktopSourceLine.Position(request: sourceRestore, y: y)
            }
        }, onPlaybackLine: { line in
            if playbackLine != line { playbackLine = line }
        }, originalTitle: originalIsExpanded ? String(localized: "Hide Original") : String(localized: "Show Original"),
           onOriginal: originalAction, translationDetails: translationDetails, status: status,
           onPassageClick: onPassageClick, onClearPassage: onClearPassage, copyPassage: copyPassage,
           visibleText: visibleText, sourcePassage: sourcePassage,
           emphasis: sentence?.range(in: narration, slice: range, translated: original == nil, linked: linkSentences),
           onPoint: { offset in
               guard linkSentences, let offset else { onHoverSentence(nil); return }
               onHoverSentence(DesktopSentenceHit.at(offset + range.location, in: narration, translated: original == nil))
           })
        .overlay(alignment: .topLeading) {
            if point != nil, let line = playbackLine {
                Capsule()
                    .fill(palette.accent.opacity(listening?.phase == .playing ? 0.85 : 0.43))
                    .frame(width: 2, height: min(24, line.height * 0.68))
                    .offset(x: -12, y: line.midY - min(24, line.height * 0.68) / 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: DesktopSourceLine.LinePosition.self, value: sourceLine.flatMap { line in
                    guard line.request == sourceRestore else { return nil }
                    return DesktopSourceLine.Position(request: line.request,
                        y: geometry.frame(in: .named(DesktopSourceLine.contentSpace)).minY + line.y)
                })
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) {
            if let selection {
                GeometryReader { geometry in
                    let available = geometry.size.width
                    let top = geometry.frame(in: .named(ChapterPage.coordinateSpace)).minY + selection.rect.minY
                    let y = top > 52 ? selection.rect.minY - 23 : selection.rect.maxY + 23
                    let edge = min(195, available / 2)
                    let x = min(max(selection.rect.midX, edge), available - edge)
                    selectionTools(selection.range, compact: available < 390)
                        .fixedSize()
                        .position(x: x, y: y)
                }
            }
        }
    }

    @ViewBuilder private func selectionTools(_ range: NSRange, compact: Bool) -> some View {
        let selected = original.flatMap { narration.sourceSelection(range, in: $0) }
        HStack(spacing: 1) {
            if let selected {
                action("Listen from Selection", image: "play.fill", compact: compact) { listen(selected.sourceOffset) }
                action("Ask about Selection", image: "bubble.left", compact: compact) { askSelection(selected) }
            } else if original == nil {
                action("Listen to Original", image: "play.fill", compact: compact) { listen(0) }
                action("Ask About This Passage", image: "bubble.left", compact: compact, perform: ask)
            }
            if let selection = narration.sourceSelection(range, in: playbackSource) {
                action("Worth Revisiting", image: "bookmark") { reflectSelection(selection) }
            }
            if let originalAction {
                action(originalIsExpanded ? "Hide Original" : "Show Original", image: "text.quote", perform: originalAction)
            }
            action("Copy Selection", image: "document.on.document") {
                guard let range = Range(range, in: document.text.string) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(document.text.string[range]), forType: .string)
            }
        }
        .padding(4)
        .background(palette.panel, in: Capsule())
        .overlay { Capsule().strokeBorder(palette.line) }
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection Actions")
    }

    private func action(_ title: LocalizedStringKey, image: String, compact: Bool = false, perform: @escaping () -> Void) -> some View {
        Button {
            perform()
            if image != "document.on.document" {
                selection = nil
                selectionReset = UUID()
            }
        } label: {
            Group {
                if compact || image == "document.on.document" || image == "text.quote" || image == "bookmark" {
                    Label(title, systemImage: image).labelStyle(.iconOnly)
                } else {
                    Label(title, systemImage: image).labelStyle(.titleAndIcon)
                }
            }.font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8).frame(minHeight: 29)
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .help(title)
    }
}

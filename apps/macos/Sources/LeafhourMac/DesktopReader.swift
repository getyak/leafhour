import AppKit
import LeafhourCore
import Observation
import PDFKit
import SwiftUI

struct DesktopReader: View {
    let library: DesktopLibrary
    let session: ReaderSession
    let conversation: DesktopConversation
    @Environment(\.colorScheme) private var appearance
    @Environment(\.scenePhase) private var scenePhase
    @State private var drawer: Drawer?
    @State private var showContents = false
    @State private var showType = false
    @State private var showFind = false
    @State private var findQuery = ""
    @State private var notes: DesktopNotesRequest?
    @State private var pdfMode: Bool?
    private var readPDF: Bool { pdfMode ?? (session.book.kind == .pdf) }
    private var originalPDF: Binding<Bool> {
        Binding(get: { readPDF }, set: { pdfMode = $0 })
    }
    @State private var keyWindow = true

    private enum Drawer { case conversation }
    private var palette: ReadingPalette { .init(theme: session.state.preferences.theme, appearance: appearance) }
    private var title: String { library.readerClassic?.title ?? session.displayTitle }
    private var author: String { library.readerClassic?.author ?? session.displayAuthor }
    private var windowActive: Bool { scenePhase == .active && keyWindow }
    private var readingActive: Bool { windowActive && library.listening.phase != .playing }

    var body: some View {
        HSplitView {
            if showContents {
                contents.frame(minWidth: 172, idealWidth: 216, maxWidth: 285)
            }
            VStack(spacing: 0) {
                openingPositionNotice
                if readPDF {
                    NativePDF(session: session)
                } else {
                    ChapterPage(session: session, palette: palette, title: title, author: author, classic: library.readerClassic,
                                conversation: conversation,
                                onAsk: attachPassage, onListen: { library.listening.play(session, passageID: $0.passageID) },
                                onNote: openNote)
                }
                if library.listening.phase != .stopped || library.listening.error != nil {
                    ListeningBar(session: session, listening: library.listening, palette: palette) { anchor in
                        pdfMode = false
                        move(to: anchor)
                    }
                }
                readerFooter
            }
            .frame(minWidth: drawer == nil ? 420 : 385, maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.paper)
            .layoutPriority(1)

            if drawer == .conversation {
                ConversationPane(conversation: conversation, palette: palette, isActive: windowActive) { anchor in
                    conversation.openSourceInReader(anchor)
                } close: { drawer = nil }
                .frame(minWidth: 305, idealWidth: 360, maxWidth: 520)
                .background(palette.panel)
            }
        }
        .navigationTitle(title)
        .toolbar { toolbar }
        .sheet(item: $notes) { request in
            DesktopReadingNotes(session: session, initialQuote: request.quote, loadAccountNotes: {
                try await library.readingNotesPreview(for: session)
            }) { note in
                openSavedNoteSource(note)
            }
        }
        .disabled(library.working != nil)
        .onAppear {
            session.setReadingVisible(readingActive)
            session.startAutomaticReadingTimeIfNeeded()
        }
        .onDisappear { session.setReadingVisible(false) }
        .onChange(of: readingActive) { _, active in
            session.setReadingVisible(active)
            if active { session.startAutomaticReadingTimeIfNeeded() }
        }
        .onChange(of: showContents) { _, visible in if visible { drawer = nil } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            keyWindow = (event.object as? NSWindow)?.identifier?.rawValue == "reading-room"
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in keyWindow = false }
        .task(id: scenePhase == .active && keyWindow) {
            if scenePhase == .active && keyWindow { await library.refreshActivePosition(for: session) }
        }
        .task(id: readingActive) {
            guard readingActive else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                session.tickReadingTime()
            }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(12)) } catch { break }
                library.listening.checkpoint()
                if scenePhase == .active && keyWindow { await library.refreshActivePosition(for: session) }
            }
        }
        .onChange(of: library.listening.passageID) { _, id in
            guard !readPDF, library.listening.followAlong, let id,
                  let chapter = session.book.chapters.first(where: { $0.passages.contains { $0.id == id } }) else { return }
            move(to: ReadingAnchor(chapterID: chapter.id, passageID: id), listening: true)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { Task { await library.returnToShelf() } } label: { Label("Library", systemImage: "chevron.left") }
                .keyboardShortcut("[", modifiers: .command)
        }
        ToolbarItemGroup {
            Toggle(isOn: $showContents) { Label("Contents", systemImage: "list.bullet") }
                .toggleStyle(.button).help("Show or hide contents").keyboardShortcut("1", modifiers: [.command, .option])
            if session.book.kind == .pdf {
                Toggle(isOn: originalPDF) { Label("Original PDF", systemImage: "doc.richtext") }.toggleStyle(.button)
            }
            Button {
                showType = false
                showFind = true
            } label: { Label("Find in Book", systemImage: "magnifyingglass") }
                .keyboardShortcut("f", modifiers: .command)
                .help("Find in Book (⌘F)")
                .popover(isPresented: $showFind, arrowEdge: .bottom) {
                    DesktopBookFind(book: session.book, query: $findQuery) { anchor in
                        showFind = false
                        if readPDF { move(to: anchor) }
                        else { conversation.openSourceInReader(anchor) }
                    }
                }
            Button { showFind = false; showType.toggle() } label: { Label("Reading Appearance", systemImage: "textformat.size") }
                .popover(isPresented: $showType) { TypographyPane(session: session) }
                .help("Typography, themes and translation")
            Button { library.listening.toggle(session) } label: {
                Label(library.listening.phase == .playing ? String(localized: "Pause Listening") : String(localized: "Listen"),
                      systemImage: library.listening.phase == .playing ? "pause.circle" : "headphones")
            }.keyboardShortcut("l", modifiers: [.command, .option])
            Button { notes = DesktopNotesRequest(quote: nil) } label: {
                Label("Reading Notes", systemImage: "note.text")
            }.help("Reading Notes")
            Button {
                drawer = drawer == .conversation ? nil : .conversation
                if drawer != nil, session.book.cloud == nil, session.currentAnchor == nil {
                    conversation.attachment = session.chapter.passages.first.map { ReadingAnchor(chapterID: session.chapter.id, passageID: $0.id) }
                }
                if drawer != nil { showContents = false }
            } label: { Label("Ask Leafhour", systemImage: "bubble.left") }
                .keyboardShortcut("j", modifiers: .command)
                .help("Open reading conversation")
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Contents").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12)
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(session.book.chapters.enumerated()), id: \.element.id) { index, chapter in
                        Button {
                            navigate(to: index)
                        } label: {
                            Text(session.displayChapterTitle(chapter))
                                .font(.system(size: 12, weight: index == session.chapterIndex ? .semibold : .regular))
                                .foregroundStyle(index == session.chapterIndex ? palette.accent : palette.ink)
                                .lineLimit(3).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 5)
                    }
                }
                .listStyle(.sidebar)
                .onAppear { proxy.scrollTo(session.chapter.id, anchor: .center) }
            }
        }.padding(.top, 14)
    }

    private var readerFooter: some View {
        HStack(spacing: 10) {
            Button { navigate(to: session.chapterIndex - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(session.chapterIndex == 0)
                .accessibilityLabel("Previous chapter")
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Spacer()
            if session.loadingChapter { ProgressView("Opening chapter…").controlSize(.mini) }
            else if let error = session.chapterLoadError {
                Button("Retry Chapter") { session.retryChapter() }.buttonStyle(.link).help(error)
            }
            else if let work = library.working { ProgressView().controlSize(.mini); Text(work) }
            else { Text("\(session.chapterIndex + 1) of \(session.book.chapters.count) sections").monospacedDigit() }
            if !readPDF, let source = conversation.revealedOriginal, session.currentAnchor?.passageID == source.passageID {
                Button("Show Translation") { conversation.showTranslationAtSource() }
                    .buttonStyle(.link)
            }
            Spacer()
            Button { navigate(to: session.chapterIndex + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(session.chapterIndex + 1 == session.book.chapters.count)
                .accessibilityLabel("Next chapter")
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
        .foregroundStyle(palette.muted)
        .padding(.horizontal, 20).frame(height: 31)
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

    private func attachPassage(_ anchor: ReadingAnchor) {
        conversation.attachment = anchor
        showContents = false
        drawer = .conversation
    }

    private func openNote(_ anchor: ReadingAnchor) {
        guard let quote = DesktopReadingNotes.originalQuote(in: session, at: anchor) else { return }
        session.protectOpeningPosition()
        notes = DesktopNotesRequest(quote: quote)
    }

    func openSavedNoteSource(_ note: ReaderNote) {
        if note.quoteOrigin == "original" {
            conversation.openSourceInReader(note.anchor)
        } else {
            pdfMode = false
            move(to: note.anchor)
        }
    }

    private func move(to anchor: ReadingAnchor, listening: Bool = false) {
        guard let index = session.book.chapters.firstIndex(where: { $0.id == anchor.chapterID }) else { return }
        if listening, session.currentAnchor?.passageID == anchor.passageID { return }
        navigate(to: index, anchor: anchor, userDriven: !listening)
    }

    private func navigate(to index: Int, anchor: ReadingAnchor? = nil, userDriven: Bool = true) {
        guard session.book.chapters.indices.contains(index) else { return }
        session.go(to: index, anchor: anchor)
        if userDriven { session.recordReadingInteraction() }
    }
}

private struct ChapterPage: View {
    let session: ReaderSession
    var palette: ReadingPalette
    var title: String
    var author: String
    var classic: DesktopClassic?
    let conversation: DesktopConversation
    var onAsk: (ReadingAnchor) -> Void
    var onListen: (ReadingAnchor) -> Void
    var onNote: (ReadingAnchor) -> Void
    @State private var pendingRestore: UUID?
    @State private var laidOut = false
    @State private var lastTracked: String?
    @State private var userScrolling = false
    @State private var sourceRestore: DesktopSourceLine.Request?
    private let coordinateSpace = "LeafhourPage"
    private var revealedOriginal: ReadingAnchor? { conversation.revealedOriginal }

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
            trackingUserScroll(ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 15) {
                        Text(title).font(bookFont(16)).italic().foregroundStyle(palette.muted)
                        Text(session.displayChapterTitle(session.chapter))
                            .font(bookFont(39, weight: .medium)).accessibilityAddTraits(.isHeader)
                        if !author.isEmpty { Text(author).font(.system(size: 12)).foregroundStyle(palette.muted) }
                        Rectangle().fill(palette.accent.opacity(0.38)).frame(width: 33, height: 1)
                    }
                    .padding(.bottom, 17)
                    .id("chapter-heading")
                    ForEach(pagePassages) { passage in
                        let anchor = ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id)
                        PassageRow(session: session, passage: passage, palette: palette,
                                   revealsOriginal: revealedOriginal?.passageID == passage.id,
                                   sourceRestore: sourceRestore?.anchor.passageID == passage.id ? sourceRestore : nil,
                                   ask: { onAsk(anchor) }, listen: { onListen(anchor) }, addNote: { onNote(anchor) })
                            .id(passage.id)
                            .background {
                                GeometryReader { frame in
                                    Color.clear.preference(key: PassageBounds.self, value: [passage.id: frame.frame(in: .named(coordinateSpace))])
                                }
                            }
                    }
                    Spacer().frame(height: 150)
                }
                .frame(maxWidth: 665)
                .padding(.horizontal, 34).padding(.top, 43)
                .frame(maxWidth: .infinity)
                .coordinateSpace(name: DesktopSourceLine.contentSpace)
            })
            .coordinateSpace(name: coordinateSpace)
            .onPreferenceChange(PassageBounds.self) { frames in
                guard laidOut, pendingRestore == nil,
                      let visible = frames.filter({ $0.value.maxY > 20 }).min(by: { $0.value.minY < $1.value.minY }),
                      visible.key != lastTracked else { return }
                // Geometry callbacks also report reflows. With scroll phases,
                // only a gesture or its momentum owns checkpoints.
                if #available(macOS 15, *), !userScrolling { return }
                lastTracked = visible.key
                session.protectOpeningPosition()
                session.recordVisible(ReadingAnchor(chapterID: session.chapter.id, passageID: visible.key), navigationID: session.navigationID)
                session.recordReadingInteraction()
            }
            .task(id: session.navigationID) {
                let revision = session.navigationID
                pendingRestore = revision
                let anchor = session.state.anchor
                sourceRestore = nil
                lastTracked = anchor?.passageID
                await Task.yield()
                guard !Task.isCancelled else { return }
                if let anchor, anchor.chapterID == session.chapter.id, session.chapter.passages.contains(where: { $0.id == anchor.passageID }) {
                    let firstProse = session.chapterIndex == 1 ? classic?.firstProse(in: session.chapter)?.id : nil
                    let atStart = anchor.passageID == pagePassages.first?.id || anchor.passageID == firstProse
                    if !pagePassages.contains(where: { $0.id == anchor.passageID }) || (atStart && anchor.characterOffset == 0) {
                        proxy.scrollTo("chapter-heading", anchor: .top)
                    } else {
                        proxy.scrollTo(anchor.passageID, anchor: .top)
                    }
                } else { proxy.scrollTo("chapter-heading", anchor: .top) }
                // Mount the target row before reading its exact layout so the
                // paragraph jump cannot overwrite the last source-line restore.
                if #available(macOS 15, *), !userScrolling, let anchor, anchor.chapterID == session.chapter.id,
                   anchor.characterOffset > 0, anchor.pageY == nil, anchor.resourceY == nil,
                   let passage = pagePassages.first(where: { $0.id == anchor.passageID }) {
                    let layers = ReadingLayers.segments(passage: passage, preferences: session.state.preferences,
                                                        translation: session.translations[passage.id])
                    if revealedOriginal == anchor || layers.contains(where: { !$0.isTranslation }) {
                        sourceRestore = DesktopSourceLine.Request(navigationID: revision, anchor: anchor)
                    }
                }
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                if pendingRestore == revision { pendingRestore = nil; laidOut = true }
            }
        }
        .foregroundStyle(palette.ink)
    }

    @ViewBuilder private func trackingUserScroll<Content: View>(_ view: Content) -> some View {
        if #available(macOS 15, *) {
            view.modifier(DesktopSourceLineScroller(request: sourceRestore) { request in
                if sourceRestore == request { sourceRestore = nil }
            })
            .onScrollPhaseChange { _, phase in
                userScrolling = phase == .interacting || (phase == .decelerating && userScrolling)
                if phase == .interacting {
                    sourceRestore = nil
                    session.protectOpeningPosition()
                    session.recordReadingInteraction()
                }
            }
        } else {
            view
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
    var revealsOriginal: Bool
    var sourceRestore: DesktopSourceLine.Request?
    var ask: () -> Void
    var listen: () -> Void
    var addNote: () -> Void
    private var preferences: ReaderPreferences { session.state.preferences }
    @State private var sourceExpanded = false

    var body: some View {
        Group {
            if let path = passage.resourcePath, session.canReadResource(path),
               let url = session.readableResourceURL(path), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 450)
                    .accessibilityLabel(passage.alternative ?? String(localized: "Book illustration"))
            } else {
                let segments = ReadingLayers.segments(passage: passage, preferences: layerPreferences,
                                                      translation: session.translations[passage.id], showingSource: sourceExpanded)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        if revealsOriginal || segment.translationMissing || segment.isTranslation || segments.count > 1 {
                            Text(layerLabel(segment)).font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.muted)
                        }
                        prose(segment)
                    }
                    if preferences.viewMode == .translation, segments.first?.isTranslation == true {
                        Button(sourceExpanded ? String(localized: "Hide Original") : String(localized: "Show Original")) { sourceExpanded.toggle() }
                            .buttonStyle(.link).font(.caption)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !passage.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Ask About This Passage", systemImage: "bubble.left", action: ask)
                Button("Add Note to This Passage", systemImage: "note.text", action: addNote)
                Button("Listen from Here", systemImage: "headphones", action: listen)
                Button("Copy Original", systemImage: "document.on.document") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(passage.text, forType: .string)
                }
            }
        }
    }

    private var layerPreferences: ReaderPreferences {
        var visible = preferences
        if revealsOriginal { visible.viewMode = .source }
        return visible
    }

    @ViewBuilder private func prose(_ segment: ReadingLayerSegment) -> some View {
        let display = rendered(segment)
        if #available(macOS 15, *), let request = sourceRestore, !segment.isTranslation,
           let fragments = DesktopSourceLine.fragments(original: passage.text, displayed: String(display.characters),
                                                       scalarOffset: request.anchor.characterOffset, markdown: session.book.rendersMarkdown) {
            DesktopSourceLine.markLine(styled(DesktopSourceLine.markedText(fragments, displayed: display)), request: request)
        } else {
            styled(Text(display))
        }
    }

    private func styled(_ text: Text) -> some View {
        text
            .font(passage.heading ? bookFont(preferences.fontSize + 3, weight: .semibold) : readingFont)
            .lineSpacing(preferences.lineSpacing)
            .kerning(0.06)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func rendered(_ segment: ReadingLayerSegment) -> AttributedString {
        guard session.book.rendersMarkdown, !segment.isTranslation else { return AttributedString(segment.text) }
        let markdown = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
    }

    private var readingFont: Font {
        switch preferences.fontStyle {
        case .serif, .kai: bookFont(preferences.fontSize)
        case .sans: .system(size: preferences.fontSize)
        case .rounded: .system(size: preferences.fontSize, design: .rounded)
        }
    }

    private func layerLabel(_ segment: ReadingLayerSegment) -> String {
        if segment.translationMissing { return String(localized: "Original · translation unavailable") }
        if !segment.isTranslation { return String(localized: "Original") }
        let variant = preferences.translationVariant == .literal ? String(localized: "Literal translation") : String(localized: "Interpretive translation")
        return segment.status == "draft" ? String(localized: "\(variant) · draft") : variant
    }
}

private struct TypographyPane: View {
    let session: ReaderSession
    var body: some View {
        Form {
            Picker("Paper", selection: preference(\.theme)) {
                Text("System").tag("system"); Text("Paper").tag("paper"); Text("Sepia").tag("warm"); Text("Night").tag("night")
            }
            Picker("Typeface", selection: preference(\.fontStyle)) {
                Text("Book Serif").tag(ReaderFontStyle.serif); Text("System Sans").tag(ReaderFontStyle.sans)
                Text("Rounded").tag(ReaderFontStyle.rounded)
            }
            Slider(value: preference(\.fontSize), in: 15...39, step: 1) { Text("Text Size") }
            Slider(value: preference(\.lineSpacing), in: 3...18, step: 1) { Text("Line Spacing") }
            Picker("Language View", selection: preference(\.viewMode)) {
                Text("Original").tag(ReaderViewMode.source); Text("Translation").tag(ReaderViewMode.translation)
                Text("Parallel").tag(ReaderViewMode.parallel)
            }
            if session.state.preferences.viewMode != .source {
                Picker("Translation", selection: preference(\.translationVariant)) {
                    Text("Literal").tag(ReaderTranslationVariant.literal); Text("Interpretive").tag(ReaderTranslationVariant.interpretive)
                }
            }
        }
        .padding(16).frame(width: 323)
    }

    private func preference<T>(_ path: WritableKeyPath<ReaderPreferences, T>) -> Binding<T> {
        Binding(get: { session.state.preferences[keyPath: path] }, set: {
            var next = session.state.preferences
            next[keyPath: path] = $0
            session.changePreferences(next)
        })
    }
}

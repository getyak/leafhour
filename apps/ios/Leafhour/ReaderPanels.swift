import SwiftUI
import CoreText
import UIKit
import LeafhourCore

private struct ReaderContinueReadingKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}
extension EnvironmentValues {
    var readerContinueReading: (() -> Void)? {
        get { self[ReaderContinueReadingKey.self] }
        set { self[ReaderContinueReadingKey.self] = newValue }
    }
}

private struct ReaderPanelSaveGate: ViewModifier {
    let enabled: Bool
    let blocked: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.interactiveDismissDisabled(blocked) }
        else { content }
    }
}

struct ReaderPanelView: View {
    @Environment(LibraryModel.self) private var model: LibraryModel?
    @Environment(\.locale) private var interfaceLocale
    let panel: ReaderPanel
    @Bindable var session: ReaderSession
    let systemColorScheme: ColorScheme
    @Bindable var speech: ReaderSpeech
    @Bindable var tools: ReaderCloudTools
    let cloud: CloudLibraryClient?
    var library: OfflineLibrary? = nil
    var loadAccountNotes: (() async throws -> ReadingNotesPreview?)? = nil
    var reading: ReaderReadingContent? = nil
    var readingGuide: ReadingGuideController? = nil
    var activeBookmarkID: UUID? = nil
    var currentBookmarkCapture: ReaderBookmarkCapture? = nil
    var conversationAutoLoad = true
    let onJump: (Int, ReadingAnchor?) -> Void
    let onCompanion: () -> Void
    var autoPage: ReaderAutoPageController? = nil
    var onAutoPageStart: () -> Void = {}
    var onPresent: (ReaderPanel) -> Void = { _ in }
    var onUserNavigate: () -> Void = {}
    var onPreparedConversation: () -> Bool = { false }
    var onOriginalNoteJump: ((Int, ReadingAnchor) -> Void)? = nil
    var onOpenAnswerSource: ((Int, ReadingAnchor, String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    private var isNoteEditor: Bool { if case .note = panel { return true }; return false }
    private var isShare: Bool { switch panel { case .share, .shareParagraphs: true; default: false } }
    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            Group {
                switch panel {
                case .bookFeed: EmptyView() // Presented by ReaderScreen with its own navigation.
                case .contents:
                    ReaderContentsPanel(session: session, onJump: onJump, cloud: cloud, library: library)
                case .search: BookSearchPanel(session: session, onJump: onJump)
                case .preferences: ReaderPreferencesPanel(session: session, reading: reading)
                case .appearance: ReaderAppearancePanel(session: session)
                case .records:
                    ReaderRecordsPanel(session: session, onJump: onJump, loadAccountNotes: loadAccountNotes, onOriginalNoteJump: onOriginalNoteJump)
                case .tools: ReaderMorePanel(session: session, speech: speech, tools: tools, cloud: cloud, library: library, loadAccountNotes: loadAccountNotes, reading: reading, onJump: onJump, onCompanion: onCompanion,
                    onAutoPage: { onPresent(.autoPage) }, onShare: { onPresent(.share(nil)) }, onListen: { onPresent(.listening) }, onBookmarks: { onPresent(.bookmarks) }, onReadingGuide: { onPresent(.readingGuide) }, onTranslation: { onPresent(.pageTranslation) },
                    onOriginalNoteJump: onOriginalNoteJump)
                case .time: ReaderBookTimePanel(session: session, library: library, cloud: cloud)
                case .listening: ReaderListeningPanel(session: session, speech: speech)
                case .autoPage:
                    if let autoPage {
                        ReaderAutoPagePanel(controller: autoPage, interval: Binding(get: { session.state.preferences.autoPageInterval }, set: { value in
                            var preferences = session.state.preferences; preferences.autoPageInterval = value; session.changePreferences(preferences)
                        }), navigationMode: session.state.preferences.navigationMode, onStart: onAutoPageStart)
                    }
                case .share(let quote): ReaderSharePanel(session: session, quote: quote, cloud: cloud)
                case .shareParagraphs(let batch): ReaderSharePanel(session: session, quote: nil, cloud: nil, paragraphBatch: batch)
                case .translation: ReaderTranslationPanel(session: session, tools: tools, cloud: cloud)
                case .passageTranslation(let quote): ReaderTranslationPanel(session: session, tools: tools, cloud: cloud, quote: quote)
                case .pageTranslation:
                    if let reading { ReaderPageTranslationPanel(session: session, reading: reading, cloud: cloud, library: library) }
                case .bookmarks:
                    ReaderBookmarkPanel(session: session, initialBookmarkID: activeBookmarkID, currentCapture: currentBookmarkCapture, onJump: { onUserNavigate(); dismiss() })
                case .readingGuide:
                    ReaderConversationPanel(session: session, tools: tools, cloud: cloud, library: library, readingGuide: readingGuide, onOpenSource: onOpenAnswerSource)
                case .introduction: ReaderIntroductionPanel(session: session, tools: tools, cloud: cloud)
                case .conversation: ReaderConversationPanel(session: session, tools: tools, cloud: cloud, library: library, autoLoad: conversationAutoLoad, onOpenSource: onOpenAnswerSource)
                case .bookInformation: ReaderBookInformationPanel(session: session)
                case .note(let quote): NoteEditorPanel(quote: quote, session: session)
                case .companion(let quote):
                    ReaderConversationPanel(session: session, tools: tools, cloud: cloud, selection: quote, library: library, title: L("旁注"), readingGuide: readingGuide, onOpenSource: onOpenAnswerSource)
                case .reflection(let source):
                    if let model { ReflectionEditor(model: model, initial: source) }
                case .source(let quote):
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(L("作者原文")).font(.caption).foregroundStyle(.secondary)
                            Text(quote.sourceText ?? quote.text).font(.title3).textSelection(.enabled)
                            Text("\(session.book.title) · \(session.book.chapters.first { $0.id == quote.anchor.chapterID }?.title ?? "")").font(.footnote).foregroundStyle(.secondary)
                            Divider()
                            Text(L("原文与译文分别保留。已有译文可从阅读工具的“翻译”核对，未翻译的内容仍显示原文。")).font(.subheadline).foregroundStyle(.secondary)
                        }.padding(24)
                    }.navigationTitle(L("核对原文"))
                }
            }
            .modifier(ReaderPanelSaveGate(enabled: !isShare, blocked: !panel.isCompanion && (session.saving || session.saveError != nil)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                if !isNoteEditor && !isShare && panel.id != "page-translation" && panel.id != "bookmarks" {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: continueReading) {
                            if panel.isCompanion { Image(systemName: "xmark").frame(width: 44, height: 44) }
                            else { Text(L("继续读")).font(.body).frame(minHeight: 44).contentShape(Rectangle()) }
                        }.accessibilityLabel(L("继续读")).accessibilityIdentifier(panel.isCompanion ? "reader-chat-return" : "reader-panel-return")
                    }
                }
            }
        }
        .environment(\.readerContinueReading, continueReading)
        .preferredColorScheme(session.state.preferences.colorScheme(following: systemColorScheme))
        .presentationBackground(Color(uiColor: .systemBackground))
    }
    private func continueReading() {
        if panel.isCompanion { dismiss() }
        else { Task { let receipt = await session.flush(); if session.isCurrent(receipt) { dismiss() } } }
    }
}
struct ReaderBookInformationPanel: View {
    @Environment(\.locale) private var interfaceLocale
    let session: ReaderSession
    private var book: LocalBook { session.book }
    private var sourceFormat: String {
        let format = book.cloud?.sourceFormat.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (format.isEmpty ? book.kind.rawValue : format).uppercased()
    }
    var body: some View {
        let _ = interfaceLocale
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("书名")).font(.headline)
                    Button { UIPasteboard.general.string = book.title } label: {
                        Label(L("复制完整书名"), systemImage: "doc.on.doc").font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
                        .accessibilityIdentifier("reader-copy-book-title")
                    Text(session.displayTitle).font(.title2).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("reader-book-full-title")
                }
                metadata(L("作者"), value: session.displayAuthor.isEmpty ? L("未提供作者") : session.displayAuthor)
                metadata(L("来源格式"), value: sourceFormat)
                metadata(book.kind == .pdf ? L("页数") : L("章节数"), value: "\(book.chapters.count)")
                metadata(book.cloud == nil ? L("原始文件名") : L("阅读副本文件名"), value: book.originalFilename)
                    .accessibilityIdentifier("reader-book-original-filename")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                .textSelection(.enabled)
        }.accessibilityIdentifier("reader-book-information").navigationTitle(L("书籍信息"))
    }
    private func metadata(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(value).font(.body).fixedSize(horizontal: false, vertical: true)
        }
    }
}
struct BookSearchPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    let onJump: (Int, ReadingAnchor?) -> Void
    @State private var query = ""
    private struct Request: Equatable, Sendable {
        let bookID: String
        let query: String
    }
    private enum Outcome {
        case matches(Request, [BookSearchResult])
        case failed(Request)
    }
    @State private var outcome: Outcome?
    private var request: Request { Request(bookID: session.book.id, query: query.trimmingCharacters(in: .whitespacesAndNewlines)) }
    var body: some View {
        let _ = interfaceLocale
        let request = self.request
        List {
            if request.query.isEmpty { ContentUnavailableView(L("在整本书中找一句话"), systemImage: "magnifyingglass", description: Text(L("本机检索全部已导入章节。扫描 PDF 可能没有可检索文字。"))) }
            else if case let .matches(completed, results)? = outcome, completed == request {
                if results.isEmpty { ContentUnavailableView.search(text: request.query) }
                else {
                    Section {
                        ForEach(results) { result in
                            Button {
                                guard request == self.request else { return }
                                let anchor = result.anchor
                                let chapterIndex = result.chapterIndex
                                if session.book.kind == .pdf, session.state.preferences.viewMode == .source,
                                   let exact = PDFTextAnchor.locate(anchor, chapter: session.book.chapters[chapterIndex], at: chapterIndex, in: session.original) {
                                    onJump(chapterIndex, exact)
                                } else { onJump(chapterIndex, anchor) }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(session.book.chapters[result.chapterIndex].title).font(.caption).foregroundStyle(.secondary)
                                    (Text(result.excerpt.before) + Text(result.excerpt.match).bold() + Text(result.excerpt.after))
                                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.primary)
                                }.padding(.vertical, 6)
                            }
                        }
                    } header: { Text(L("找到 \(results.count) 段原文")).accessibilityIdentifier("book-search-count") }
                }
            }
            else if case let .failed(completed)? = outcome, completed == request {
                ContentUnavailableView(L("暂时无法搜索"), systemImage: "magnifyingglass", description: Text(L("请调整关键词后重试。")))
            } else { ProgressView(L("正在查找原文…")) }
        }.searchable(text: $query, prompt: L("搜索原文")).navigationTitle(L("书内搜索"))
            .task(id: request) { await load(request) }
    }
    @MainActor private func load(_ requested: Request) async {
        guard !Task.isCancelled, requested == request else { return }
        guard !requested.query.isEmpty else { outcome = nil; return }
        do {
            try await Task.sleep(for: .milliseconds(150))
            let results = try await BookSearch.matches(in: session.book.chapters, query: requested.query, markdown: session.book.rendersMarkdown)
            try Task.checkCancellation()
            guard requested == request else { return }
            outcome = .matches(requested, results)
        } catch is CancellationError {
            // Typing another query or dismissing the panel normally cancels this request.
        } catch {
            guard !Task.isCancelled, requested == request else { return }
            outcome = .failed(requested)
        }
    }
}
struct ReaderPreferencesPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.colorScheme) private var previewSystemScheme
    @State private var category: ReadingStyleCategory = .text
    @Bindable var session: ReaderSession
    var reading: ReaderReadingContent? = nil
    private var previewLayer: ReadingLayerSegment? {
        let passages = session.chapter.passages
        let current = passages.first { $0.id == session.currentAnchor?.passageID && !$0.heading && $0.resourcePath == nil && !$0.text.isEmpty }
        guard let passage = current ?? passages.first(where: { !$0.heading && $0.resourcePath == nil && !$0.text.isEmpty }) else { return nil }
        return ReadingLayers.segments(passage: passage, preferences: session.state.preferences, translation: session.translations[passage.id]).last
    }
    private var preview: String? { previewLayer.map { layer in
        let prefix = layer.isTranslation ? 0 : ReaderParagraphPresentation.leadingIndentUTF16(layer.text, kind: session.book.kind, heading: false)
        let text = (layer.text as NSString).substring(from: prefix)
        return (session.state.preferences.firstLineIndent == .twoCharacters ? "　　" : "") + Self.sourceExcerpt(text)
    } }
    private var previewTitle: String { previewLayer?.translationMissing == true ? L("暂无译文 · 原著预览") : previewLayer?.isTranslation == true ? L("译文预览") : L("原著预览") }
    private static func sourceExcerpt(_ source: String) -> String {
        let sample = source.prefix(120)
        let limit = sample.filter { !$0.isASCII }.count > sample.count / 4 ? 56 : 120
        let prefix = source.prefix(limit)
        guard prefix.endIndex != source.endIndex else { return source }
        func isASCIIWord(_ character: Character) -> Bool {
            character.isASCII && (character.isLetter || character.isNumber || character == "_" || character == "'" || character == "-")
        }
        var excerpt = prefix
        if let last = prefix.last, isASCIIWord(last), isASCIIWord(source[prefix.endIndex]),
           let boundary = prefix.lastIndex(where: { $0.isWhitespace }) {
            let tokenStart = source.index(after: boundary)
            let token = prefix[tokenStart...], complete = prefix[..<boundary]
            if token.allSatisfy(isASCIIWord), complete.contains(where: { !$0.isWhitespace }),
               source[tokenStart...].prefix(limit + 1).prefix(while: isASCIIWord).count <= limit {
                excerpt = complete
            }
        }
        if excerpt.contains(where: { !$0.isWhitespace }) {
            while excerpt.last?.isWhitespace == true { excerpt = excerpt.dropLast() }
        }
        return String(excerpt) + "…"
    }
    private var preferences: Binding<ReaderPreferences> {
        Binding(get: { session.state.preferences }, set: { session.changePreferences($0) })
    }
    private var reflowable: Bool { session.book.kind != .pdf || session.state.preferences.viewMode != .source }
    var body: some View {
        let _ = interfaceLocale
        Form {
            Section { ReadingStyleTabs(selection: $category) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            ReadingAppearanceControls(preferences: preferences, allowsTypography: reflowable, category: category)
            if let preview, reflowable, category != .reading {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(previewTitle).font(.caption2).foregroundStyle(.secondary)
                        TypographyPreview(text: preview, fontSize: session.state.preferences.fontSize, lineSpacing: session.state.preferences.lineSpacing, fontStyle: session.state.preferences.fontStyle, latinFont: session.state.preferences.latinFont)
                    }.padding(20).background(Color(uiColor: session.state.preferences.paperColor))
                        .environment(\.colorScheme, session.state.preferences.colorScheme(following: previewSystemScheme))
                }.listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            if category == .reading {
                ReaderContentControls(session: session, reading: reading)
                ReaderNavigationControls(preferences: preferences)
            }
            if !reflowable { Section { Text(L("PDF 保留原页和字体，可双指缩放；纸面主题用于页面周围。")).font(.footnote).foregroundStyle(.secondary) } }
        }.listSectionSpacing(16).scrollContentBackground(.hidden).background(Color(uiColor: .systemGroupedBackground))
            .accessibilityIdentifier("reader-preferences-form").navigationTitle(L("阅读风格"))
    }

    struct TypographyPreview: View {
        let text: String
        let fontSize: Double
        let lineSpacing: Double
        var fontStyle: ReaderFontStyle = .serif
        var latinFont: ReaderLatinFont = .automatic
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        private var font: Font {
            let traits = UITraitCollection(preferredContentSizeCategory: ReaderTypography.category(for: dynamicTypeSize))
            return Font(ReaderTypography.font(style: fontStyle, size: fontSize, traits: traits, latin: latinFont) as CTFont)
        }
        var body: some View {
            Text(text).font(font).foregroundStyle(Color.primary).lineSpacing(lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .accessibilityIdentifier("reading-type-preview")
        }
    }
}
struct ReaderContentSettings: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    var reading: ReaderReadingContent?
    var body: some View {
        let _ = interfaceLocale
        Form { ReaderContentControls(session: session, reading: reading) }
            .navigationTitle(L("阅读内容与译文")).modifier(ReaderToolContinuation())
    }
}
struct ReaderContentControls: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    var reading: ReaderReadingContent?
    var body: some View {
        let _ = interfaceLocale
        TranslationDisplayChoices(session: session) { mode in
            reading?.chooseAutomaticMode(mode, session: session)
        }
        if session.state.preferences.viewMode != .source {
            ReaderBookLanguageChoices(session: session).disabled(reading?.running == true)
        }
    }
}

struct ReaderAppearancePanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    var body: some View {
        let _ = interfaceLocale
        Form {
            Section { ReaderThemeChoices(session: session).padding(.vertical, 8) }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }.scrollContentBackground(.hidden).background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(L("纸面")).accessibilityIdentifier("reader-appearance-form")
    }
}
struct ReaderRecordsPanel: View {
    @Environment(LibraryModel.self) private var model: LibraryModel?
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    let onJump: (Int, ReadingAnchor?) -> Void
    var loadAccountNotes: (() async throws -> ReadingNotesPreview?)? = nil
    var onOriginalNoteJump: ((Int, ReadingAnchor) -> Void)? = nil
    @State private var editing: SelectedQuote?
    @State private var preview: ReadingNotesPreview?
    @State private var accountStatus: AccountNotesStatus?
    @State private var refreshID = UUID()
    private enum AccountNotesStatus { case fetching, cached, unavailable }
    private var notes: [ReaderNote] { preview?.notes ?? session.state.notes }
    var body: some View {
        let _ = interfaceLocale
        List {
            if let model {
                NavigationLink {
                    ReflectionList(model: model, book: session.book, jump: { index, anchor in
                        if let onOriginalNoteJump { onOriginalNoteJump(index, anchor) }
                        else { onJump(index, anchor) }
                    })
                } label: { Label(L("我的思考"), systemImage: "text.book.closed") }
            }
            if accountStatus == .cached || accountStatus == .unavailable {
                HStack {
                    Text(L(accountStatus == .cached ? "离线显示此前同步的笔记" : "暂时无法加载账号笔记"))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button(L("重试")) { refreshID = UUID() }
                        .buttonStyle(.borderless)
                }
            }
            if notes.isEmpty && session.state.drafts.isEmpty {
                if accountStatus == .fetching {
                    ProgressView(L("正在读取笔记…"))
                } else {
                    ContentUnavailableView(L("留下自己的想法"), systemImage: "square.and.pencil", description: Text(L("长按原文选字，再选择“记笔记”。草稿自动保存在本机。")))
                }
            }
            if !session.state.drafts.isEmpty {
                Section(L("未完成草稿")) {
                    ForEach(session.state.drafts.keys.sorted(), id: \.self) { key in
                        if let draft = session.state.drafts[key] {
                        Button { editing = SelectedQuote(anchor: draft.anchor, text: draft.quote, origin: draft.quoteOrigin, variant: draft.quoteVariant, translationOffset: draft.quoteOffset) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(location(draft.anchor)).font(.caption).foregroundStyle(.secondary)
                                Text(draft.body.isEmpty ? L("尚未写完") : draft.body).foregroundStyle(.primary).lineLimit(3)
                                Text((draft.quoteOrigin == "translation" ? L("译文 · ") : L("原文 · ")) + draft.quote).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                            }.padding(.vertical, 6)
                        }
                        }
                    }
                }
            }
            if !notes.isEmpty { Section {
                ForEach(notes.sorted { $0.modifiedAt > $1.modifiedAt }) { note in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(location(note.anchor)).font(.caption).foregroundStyle(Color.primary).fixedSize(horizontal: false, vertical: true)
                        Text(note.body).textSelection(.enabled)
                        ReflectionCaptureButton(source: .init(book: session.book, note: note))
                        if let sync = preview?.syncStatus[note.id] {
                            let waiting = sync == .pending
                            let status = L(waiting ? "已保存在此设备 · 等待同步" : "已保存在此设备 · 同步未确认")
                            Label(status, systemImage: waiting ? "icloud.and.arrow.up" : "exclamationmark.icloud")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityElement(children: .ignore).accessibilityLabel(status)
                                .accessibilityIdentifier("reader-note-sync-status")
                        }
                        Text((note.quoteOrigin == "translation" ? L("译文 · ") : L("原文 · ")) + note.quote).font(.footnote).foregroundStyle(Color.primary).lineLimit(3)
                        Text(note.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                            .font(.subheadline).foregroundStyle(Color.primary).fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(L("修改于 \(note.modifiedAt.formatted(date: .abbreviated, time: .shortened))"))
                        Button {
                            guard let index = session.book.chapters.firstIndex(where: { $0.id == note.anchor.chapterID }) else { return }
                            if note.quoteOrigin == "original", let onOriginalNoteJump {
                                onOriginalNoteJump(index, note.anchor)
                            } else {
                                onJump(index, note.anchor)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.uturn.backward").accessibilityHidden(true)
                                Text(L("回到原句")).font(.body).fixedSize(horizontal: false, vertical: true)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.borderless).accessibilityLabel(L("回到原句"))
                    }.padding(.vertical, 6)
                }
            } header: { Text(L("我的笔记")).foregroundStyle(Color.primary) } }
        }.accessibilityIdentifier("reader-records-list").navigationTitle(L("我的记录"))
            .task(id: refreshID) { await refreshAccountNotes() }
            .onChange(of: session.state.notes) { _, _ in
                preview = nil
                refreshID = UUID()
            }
            .sheet(item: $editing) { quote in
                NavigationStack { NoteEditorPanel(quote: quote, session: session) }
                    .presentationDetents([.large])
                    .presentationBackground(Color(uiColor: .systemBackground))
            }
    }
    private func refreshAccountNotes() async {
        guard let loadAccountNotes, session.book.cloud != nil else { return }
        accountStatus = .fetching
        do {
            let received = try await loadAccountNotes()
            guard !Task.isCancelled else { return }
            preview = received
            switch received?.availability {
            case .cached: accountStatus = .cached
            case .unavailable: accountStatus = .unavailable
            default: accountStatus = nil
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            preview = nil
            accountStatus = .unavailable
        }
    }
    private func location(_ anchor: ReadingAnchor) -> String {
        guard let chapter = session.book.chapters.first(where: { $0.id == anchor.chapterID }) else { return L("原文位置暂不可用") }
        guard let index = chapter.passages.firstIndex(where: { $0.id == anchor.passageID }) else { return chapter.title }
        return chapter.title + L(" · 第 \(index + 1) 段")
    }
}
struct NoteEditorPanel: View {
    @Environment(\.locale) private var interfaceLocale
    let quote: SelectedQuote
    @Bindable var session: ReaderSession
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var didLoad = false
    @State private var submissionID = UUID()
    @State private var showingQuote = false
    @FocusState private var editorFocused: Bool
    private enum PendingAction { case note, draft }
    @State private var pendingAction: PendingAction?
    private var noteIsPersisted: Bool { session.isNotePersisted(id: submissionID, body: text) }
    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 14) {
            DisclosureGroup(quote.origin == "translation" ? L("引用的译文") : L("作者原文"), isExpanded: $showingQuote) {
                ScrollView { Text(quote.text).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 120)
            }.font(.caption).foregroundStyle(.secondary)
            if !showingQuote { Text(quote.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            Divider()
            Text(L("我的笔记")).font(.caption).foregroundStyle(Color.leafInk)
            TextEditor(text: Binding(get: { text }, set: { text = $0; session.draft(quote, text: $0) }))
                .scrollContentBackground(.hidden).scrollDismissesKeyboard(.interactively)
                .focused($editorFocused).accessibilityLabel(L("我的笔记正文")).disabled(pendingAction != nil)
            Text(footer).font(.caption).foregroundStyle(.secondary)
        }.padding(22).navigationTitle(L("记下自己的想法")).navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(pendingAction != nil || session.saving || session.saveError != nil)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("保存笔记")) { submit(.note) }.disabled(pendingAction != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                ToolbarItem(placement: .cancellationAction) { Button(noteIsPersisted ? L("关闭") : L("保留草稿")) { submit(.draft) }.disabled(pendingAction != nil) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(L("收起键盘")) { editorFocused = false }.accessibilityLabel(L("收起笔记键盘")) }
            }
            .onAppear { session.noteEditorID = submissionID; if !didLoad { text = session.state.drafts[quote.id]?.body ?? ""; didLoad = true } }
            .task { await Task.yield(); editorFocused = true }
            .onDisappear { if session.noteEditorID == submissionID { session.noteEditorID = nil } }
    }
    private var footer: String {
        if case .note? = pendingAction { return L("正在保存笔记…") }
        if session.saveError != nil { return L("本次更改尚未全部保存，请保留此页并重试。") }
        if session.saving || pendingAction != nil { return L("正在保存本机草稿…") }
        return noteIsPersisted ? L("笔记已保存在此设备。") : L("草稿保存在此设备，关闭后可从“我的记录”找回")
    }
    private func submit(_ action: PendingAction) {
        guard pendingAction == nil else { return }
        editorFocused = false
        pendingAction = action
        Task {
            let submitted: Bool
            switch action {
            case .note: submitted = await session.saveNote(quote, text: text, id: submissionID)
            case .draft:
                session.keepNoteDraft(quote, text: text, submissionID: submissionID)
                submitted = true
            }
            let receipt = await session.flush()
            pendingAction = nil
            if submitted && session.isCurrent(receipt) { dismiss() }
        }
    }
}

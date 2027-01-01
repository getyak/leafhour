import SwiftUI
import LeafhourCore

struct GlobalChatScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var model: LibraryModel
    @Binding var bookID: String?
    @Binding var composerFocused: Bool
    @State private var choosing = false
    @State private var query = ""
    @State private var login = false
    @State private var answerSourceTask: Task<Void, Never>?
    @State private var openingSourceID: String?
    @State private var answerSourceUnavailable = false
    private var matchingBooks: [CloudShelfBook] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return model.cloudBooks }
        return model.cloudBooks.filter { $0.title.localizedStandardContains(term) || $0.author.localizedStandardContains(term) }
    }
    private var book: CloudShelfBook? { model.cloudBooks.first { $0.id == bookID } }
    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            Group {
                if let book, let owner = model.account?.id, case let tools = model.conversationTools(bookID: book.id) {
                    ChatConversationView(tools: tools, cloud: model.cloud, title: book.title, bookTitle: book.title,
                        source: tools.chatContext?.selection?.text ?? tools.chatContext?.original ?? "", sourceLabel: tools.chatContext.map { [$0.chapterTitle, $0.sourceLabel].filter { !$0.isEmpty }.joined(separator: " · ") } ?? L("引用的原文"),
                        onComposerFocusChange: { composerFocused = $0 }, reflectionBook: book, librarySourceAction: action(for:), load: {
                            await tools.restoreConversationDraft(identity: CloudBookIdentity(ownerID: owner, bookID: book.id, contentVersion: book.contentVersion, sourceFormat: ""), library: model.library)
                            await tools.loadConversation(book: book, ownerID: owner, cloud: model.cloud)
                        }, send: { await tools.prepareConversation(cloud: model.cloud) })
                        .id(book.id)
                } else {
                    let tools = model.conversationTools(bookID: ReaderCloudTools.libraryChatID)
                    ChatConversationView(tools: tools, cloud: model.cloud, title: L("松鼠 AI"), bookTitle: "", source: "",
                        localOnly: model.account == nil, isLibraryConversation: true, onSignIn: { login = true },
                        onComposerFocusChange: { composerFocused = $0 }, librarySourceAction: action(for:), load: {
                            guard let owner = model.account?.id else { return }
                            await tools.restoreConversationDraft(identity: ReaderCloudTools.libraryChatIdentity(ownerID: owner), library: model.library)
                            await tools.loadLibraryConversation(ownerID: owner, cloud: model.cloud)
                        }, send: {
                            guard let owner = model.account?.id else { login = true; return }
                            await tools.prepareLibraryConversation(ownerID: owner, cloud: model.cloud)
                        })
                }
            }.toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { if model.account == nil { login = true } else { choosing = true } } label: {
                        Image(systemName: "books.vertical").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L("选择对话的书")).accessibilityIdentifier("chat-switch-book")
                }
            }
            .sheet(isPresented: $choosing, onDismiss: { query = "" }) {
                NavigationStack {
                    let results = matchingBooks
                    List {
                        Button { bookID = nil; choosing = false } label: {
                            HStack(spacing: 12) {
                                Label(L("随手问一句"), systemImage: "leaf")
                                Spacer(minLength: 0)
                                if book == nil { Image(systemName: "checkmark").accessibilityHidden(true) }
                            }.frame(minHeight: 44).foregroundStyle(Color.leafInk).contentShape(Rectangle())
                        }.accessibilityAddTraits(book == nil ? .isSelected : [])
                        if model.syncing && model.cloudBooks.isEmpty { ProgressView(L("正在读取书房…")) }
                        else if model.cloudBooks.isEmpty {
                            ContentUnavailableView(L("书房里还没有书"), systemImage: "books.vertical", description: Text(L("可以直接和松鼠聊，之后再添加书籍。")))
                            if !model.syncStatus.isEmpty { Text(model.syncStatus).font(.footnote).foregroundStyle(.secondary) }
                            Button(L("重新读取书房")) { Task { await model.synchronize(force: true) } }.frame(minHeight: 44)
                        }
                        if !model.cloudBooks.isEmpty && results.isEmpty { ContentUnavailableView.search(text: query) }
                        ForEach(results) { book in
                            Button {
                                bookID = book.id; choosing = false
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "book.closed").foregroundStyle(Color.leafInk)
                                    VStack(alignment: .leading, spacing: 5) { Text(book.title).foregroundStyle(.primary); if !book.author.isEmpty { Text(book.author).font(.caption).foregroundStyle(.secondary) } }
                                    Spacer(minLength: 0)
                                    if bookID == book.id { Image(systemName: "checkmark").foregroundStyle(Color.leafInk).accessibilityHidden(true) }
                                }.frame(minHeight: 48).contentShape(Rectangle())
                            }.accessibilityAddTraits(bookID == book.id ? .isSelected : [])
                        }
                    }.searchable(text: $query, prompt: L("书名或作者")).navigationTitle(L("选择对话的书"))
                        .scrollDismissesKeyboard(.interactively)
                        .scrollContentBackground(.hidden).background(Color.shelfPaper)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("完成")) { choosing = false } } }
                }.presentationDetents([.large])
            }
            .sheet(isPresented: $login) { AccountScreen(model: model) }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let openingSourceID, model.openingCloudBookID == openingSourceID {
                    HStack {
                        ProgressView()
                        Text(L("正在打开原文…")).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                        Button(L("取消")) { answerSourceTask?.cancel() }.frame(minHeight: 44)
                            .accessibilityIdentifier("chat-source-open-cancel")
                    }.padding(.horizontal, 16).padding(.vertical, 4).background(.bar)
                }
            }
            .alert(L("暂时无法定位这条引文"), isPresented: $answerSourceUnavailable) {
                Button(L("知道了"), role: .cancel) {}
            }
        }
        .accessibilityIdentifier("global-chat-screen")
        .onDisappear { answerSourceTask?.cancel() }
    }

    private func action(for source: ChatAnswerSource) -> ChatAnswerSourceAction? {
        guard let access = model.answerSourceAccess(source) else { return nil }
        let remoteBookID: String?
        if case .downloadable(let book) = access { remoteBookID = book.id }
        else { remoteBookID = nil }
        return ChatAnswerSourceAction(title: L("在书中查看"), systemImage: "book",
                                      enabled: answerSourceTask == nil && !model.busy) {
            guard answerSourceTask == nil, !model.busy else { return }
            openingSourceID = remoteBookID
            let accountContext = model.importAccountContext
            answerSourceTask = Task {
                defer { answerSourceTask = nil; openingSourceID = nil }
                let opened = await model.openAnswerSource(source)
                if !opened, !Task.isCancelled, model.importAccountContext == accountContext {
                    answerSourceUnavailable = true
                }
            }
        }
    }
}

struct LeafhourRootScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var model: LibraryModel
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var tab = 0
    @State private var selectedAnotherTab = false
    @State private var navigationDepth = [false, false, false]
    @State private var shelfReturnID = UUID()
    @State private var companionBookID: String?
    @State private var chatComposerFocused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let _ = interfaceLocale
        RootTabPager(selection: $tab, pages: [
            AnyView(LibraryScreen(model: model, rootReturnID: shelfReturnID, allowsArrival: { tab == 0 && !selectedAnotherTab })
                .environment(\.rootNavigationDepthChanged, { navigationDepth[0] = $0 })),
            AnyView(GlobalChatScreen(model: model, bookID: $companionBookID, composerFocused: $chatComposerFocused)
                .id(model.importAccountContext).environment(model)),
            AnyView(MyReadingScreen(model: model).id(model.importAccountContext).environment(model).environment(\.rootNavigationDepthChanged, { navigationDepth[2] = $0 }))
        ], canSwipe: !navigationDepth[tab], reduceMotion: reduceMotion,
                     interfaceLanguage: InterfaceLanguage.resolve(selection: "system", preferred: [interfaceLocale.identifier.replacingOccurrences(of: "_", with: "-")]),
                     player: miniPlayer, hidesPlayerForComposer: tab == 1 && chatComposerFocused)
        .ignoresSafeArea()
        .onChange(of: model.importAccountContext) { _, _ in
            companionBookID = nil
            model.shelfBookFeedContinuation = nil
            model.shelfBookFeed = nil
        }
        .onChange(of: tab) { _, value in
            if value != 0 { selectedAnotherTab = true }
        }
        .onChange(of: model.incomingBookRequest?.id) { _, request in
            if request != nil { tab = 0 }
        }
            .fullScreenCover(item: $model.reader, onDismiss: {
                Task { await model.synchronize() }
            }) { session in
                let readingFromAnswer = model.readerOpensFromAnswer
                let syncIssue = model.syncIssues[session.book.id]
                ReaderScreen(session: session, systemColorScheme: systemColorScheme, cloud: model.account == nil ? nil : model.cloud, library: model.library,
                    loadAccountNotes: { try await model.readingNotesPreview(for: session) },
                    positionConflict: syncIssue?.positionConflict == true, cloudPosition: syncIssue?.remoteAnchor,
                    resolvePosition: { useDevice in await model.resolveActivePosition(useDevice: useDevice) },
                    conversationTools: model.conversationTools(bookID: session.book.cloud?.bookID ?? session.book.id),
                    playback: model.listening, initialMode: model.readerSurfaceMode, opensContents: model.listeningOpensContents,
                    returnToConversation: readingFromAnswer,
                    onReturnToShelf: {
                        if readingFromAnswer { tab = 1 }
                        else { tab = 0; shelfReturnID = UUID() }
                    }, feedOwner: model.account?.id ?? "device",
                    introducesReading: model.firstReadingGuideSessionID == session.id, feedVisit: model.readerFeedVisit).environment(model)
            }
            .fullScreenCover(item: $model.shelfBookFeed, onDismiss: continueFromShelfFeed) { request in
                BookFeedScreen(book: request.book, owner: request.owner, entry: request.entry, cloud: model.cloud,
                               visit: request.visit, onContinue: { landing in
                                   guard model.importAccountContext == request.contextID,
                                         model.shelfBookFeed?.id == request.id else { return false }
                                   guard request.entry.source == landing.source else { return false }
                                   request.visit.landing = landing
                                   model.shelfBookFeedContinuation = request
                                   model.shelfBookFeed = nil
                                   return true
                               })
            }
    }

    private func continueFromShelfFeed() {
        guard let request = model.shelfBookFeedContinuation else { return }
        Task {
            defer {
                if model.shelfBookFeedContinuation?.id == request.id { model.shelfBookFeedContinuation = nil }
            }
            guard model.importAccountContext == request.contextID else { return }
            guard let source = request.visit.landing?.source else { return }
            if await !model.openBookFeedSource(source, book: request.book),
               model.importAccountContext == request.contextID {
                model.message = L("书籍暂不可用")
            }
        }
    }
    private var miniPlayer: AnyView? {
        guard model.reader == nil, model.listening.session != nil else { return nil }
        return AnyView(ListeningMiniPlayer(playback: model.listening,
            open: { model.showListening() }, contents: { model.showListening(contents: true) },
            toggle: { Task { await model.toggleListening() } }))
    }
}

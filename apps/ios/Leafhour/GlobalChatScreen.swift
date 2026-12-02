import SwiftUI
import LeafhourCore

struct GlobalChatScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var model: LibraryModel
    @Binding var bookID: String?
    @Binding var composerFocused: Bool
    let openAnswerSource: (ChatAnswerSource) async -> Bool
    @State private var choosing = false
    @State private var query = ""
    @State private var login = false
    @State private var openingAnswerSource = false
    @State private var answerSourceUnavailable = false
    private var matchingBooks: [CloudShelfBook] { model.cloudBooks.filter { query.isEmpty || $0.title.localizedStandardContains(query) || $0.author.localizedStandardContains(query) } }
    private var book: CloudShelfBook? { model.cloudBooks.first { $0.id == bookID } }
    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            Group {
                if let book, let owner = model.account?.id, case let tools = model.conversationTools(bookID: book.id) {
                    ChatConversationView(tools: tools, cloud: model.cloud, title: book.title, bookTitle: book.title,
                        source: tools.chatContext?.selection?.text ?? tools.chatContext?.original ?? "", sourceLabel: tools.chatContext.map { [$0.chapterTitle, $0.sourceLabel].filter { !$0.isEmpty }.joined(separator: " · ") } ?? L("引用的原文"),
                        onComposerFocusChange: { composerFocused = $0 }, librarySourceAction: action(for:), load: {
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
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    List {
                        Button { bookID = nil; choosing = false } label: { Label(L("随手问一句"), systemImage: "leaf") }.frame(minHeight: 44)
                        if model.syncing && model.cloudBooks.isEmpty { ProgressView(L("正在读取书房…")) }
                        else if model.cloudBooks.isEmpty {
                            ContentUnavailableView(L("书房里还没有书"), systemImage: "books.vertical", description: Text(L("可以直接和松鼠聊，之后再添加书籍。")))
                            if !model.syncStatus.isEmpty { Text(model.syncStatus).font(.footnote).foregroundStyle(.secondary) }
                            Button(L("重新读取书房")) { Task { await model.synchronize(force: true) } }.frame(minHeight: 44)
                        }
                        if !model.cloudBooks.isEmpty && matchingBooks.isEmpty { ContentUnavailableView.search(text: query) }
                        ForEach(matchingBooks) { book in
                            Button {
                                bookID = book.id; choosing = false
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "book.closed").foregroundStyle(Color.leafInk)
                                    VStack(alignment: .leading, spacing: 5) { Text(book.title).foregroundStyle(.primary); if !book.author.isEmpty { Text(book.author).font(.caption).foregroundStyle(.secondary) } }
                                    Spacer(minLength: 0)
                                    if bookID == book.id { Image(systemName: "checkmark").foregroundStyle(Color.leafInk) }
                                }.frame(minHeight: 48)
                            }
                        }
                    }.searchable(text: $query, prompt: L("书名或作者")).navigationTitle(L("选择对话的书"))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("完成")) { choosing = false } } }
                }.presentationDetents([.large])
            }
            .sheet(isPresented: $login) { AccountScreen(model: model) }
            .alert(L("书籍暂不可用"), isPresented: $answerSourceUnavailable) {
                Button(L("知道了"), role: .cancel) {}
            }
        }.accessibilityIdentifier("global-chat-screen")
    }

    private func action(for source: ChatAnswerSource) -> (() -> Void)? {
        guard model.downloadedBook(for: source) != nil else { return nil }
        return {
            guard !openingAnswerSource else { return }
            openingAnswerSource = true
            let accountContext = model.importAccountContext
            Task {
                defer { openingAnswerSource = false }
                if await !openAnswerSource(source), model.importAccountContext == accountContext {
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
    @State private var navigationDepth = [false, false, false]
    @State private var shelfReturnID = UUID()
    @State private var companionBookID: String?
    @State private var chatComposerFocused = false
    @State private var readingFromAnswer = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let _ = interfaceLocale
        RootTabPager(selection: $tab, pages: [
            AnyView(LibraryScreen(model: model, rootReturnID: shelfReturnID).environment(\.rootNavigationDepthChanged, { navigationDepth[0] = $0 })),
            AnyView(GlobalChatScreen(model: model, bookID: $companionBookID, composerFocused: $chatComposerFocused,
                                     openAnswerSource: openAnswerSource).id(model.importAccountContext)),
            AnyView(MyReadingScreen(model: model).id(model.importAccountContext).environment(\.rootNavigationDepthChanged, { navigationDepth[2] = $0 }))
        ], canSwipe: !navigationDepth[tab], reduceMotion: reduceMotion,
                     interfaceLanguage: InterfaceLanguage.resolve(selection: "system", preferred: [interfaceLocale.identifier.replacingOccurrences(of: "_", with: "-")]),
                     player: miniPlayer, hidesPlayerForComposer: tab == 1 && chatComposerFocused)
        .ignoresSafeArea()
        .onChange(of: model.importAccountContext) { _, _ in
            companionBookID = nil
            readingFromAnswer = false
            model.shelfBookFeedContinuation = nil
            model.shelfBookFeed = nil
        }
        .onOpenURL { url in tab = 0; model.receiveIncomingURL(url) }
            .fullScreenCover(item: $model.reader, onDismiss: {
                readingFromAnswer = false
                Task { await model.reload(); await model.synchronize() }
            }) { session in
                ReaderScreen(session: session, systemColorScheme: systemColorScheme, cloud: model.account == nil ? nil : model.cloud, library: model.library, positionConflict: model.syncIssues[session.book.id]?.positionConflict == true, resolvePosition: { useDevice in Task { await model.resolveActivePosition(useDevice: useDevice) } }, conversationTools: model.conversationTools(bookID: session.book.cloud?.bookID ?? session.book.id),
                    playback: model.listening, initialMode: model.readerSurfaceMode, opensContents: model.listeningOpensContents,
                    returnToConversation: readingFromAnswer,
                    onReturnToShelf: {
                        if readingFromAnswer { tab = 1 }
                        else { tab = 0; shelfReturnID = UUID() }
                    }, feedOwner: model.account?.id ?? "device")
            }
            .fullScreenCover(item: $model.shelfBookFeed, onDismiss: continueFromShelfFeed) { request in
                BookFeedScreen(book: request.book, owner: request.owner, entry: request.entry, cloud: model.cloud,
                               original: {
                                   guard model.importAccountContext == request.contextID else { return nil }
                                   return await model.bookFeedOriginal(for: request.book)
                               },
                               onContinue: {
                                   guard model.importAccountContext == request.contextID,
                                         model.shelfBookFeed?.id == request.id else { return false }
                                   model.shelfBookFeedContinuation = request
                                   model.shelfBookFeed = nil
                                   return true
                               })
            }
    }

    private func openAnswerSource(_ source: ChatAnswerSource) async -> Bool {
        guard !readingFromAnswer else { return false }
        readingFromAnswer = true
        let opened = await model.openAnswerSource(source)
        if !opened { readingFromAnswer = false }
        return opened
    }

    private func continueFromShelfFeed() {
        guard let request = model.shelfBookFeedContinuation else { return }
        Task {
            defer {
                if model.shelfBookFeedContinuation?.id == request.id { model.shelfBookFeedContinuation = nil }
            }
            guard model.importAccountContext == request.contextID else { return }
            if await !model.openBookFeedSource(request.entry.source, book: request.book),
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

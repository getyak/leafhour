import SwiftUI
import LeafhourCore

struct ShelfBookFeedScreen: View {
    let book: LocalBook
    @Bindable var model: LibraryModel
    let entry: BookFeedEntry

    var body: some View {
        BookFeedScreen(book: book, owner: model.account?.id ?? "device", entry: entry,
                       original: { await model.bookFeedOriginal(for: book) },
                       onContinue: { await model.openBookFeedSource(entry.source, book: book) })
    }
}

struct BookFeedScreen: View {
    private enum Sheet: String, Identifiable {
        case index, interpretation, source
        var id: String { rawValue }
    }

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var storedProgress: Data
    @State private var visibleID: String?
    @State private var sheet: Sheet?
    @State private var sheetCard: BookFeedCard?
    @State private var pendingSelection: String?
    @State private var pendingContinuation = false
    @State private var openingReader = false
    @State private var readerError = false
    @State private var choices: [String: Int] = [:]

    let entry: BookFeedEntry
    let original: () async -> URL?
    let onContinue: () async -> Bool
    var showsClose = false

    private let cards = BookFeedEditorial.cards
    private let endID = "end-of-chapter"
    private var language: InterfaceLanguage { locale.language.languageCode?.identifier == "zh" ? .chinese : .english }
    private var cardIndex: Int { cards.firstIndex { $0.id == visibleID } ?? max(0, visibleID == endID ? cards.count - 1 : 0) }
    private var card: BookFeedCard { cards[cardIndex] }
    private var isEnding: Bool { visibleID == endID }
    private var progress: BookFeedProgress { (try? JSONDecoder().decode(BookFeedProgress.self, from: storedProgress)) ?? BookFeedProgress() }

    init(book: LocalBook, owner: String, entry: BookFeedEntry, showsClose: Bool = false,
         original: @escaping () async -> URL?, onContinue: @escaping () async -> Bool) {
        self.entry = entry
        self.original = original
        self.onContinue = onContinue
        self.showsClose = showsClose
        let storageKey = "leafhour.book-feed.v1.\(owner).\(book.id).\(book.sourceVersion).\(entry.id)"
        _storedProgress = AppStorage(wrappedValue: Data(), storageKey)
        let persisted = UserDefaults.standard.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(BookFeedProgress.self, from: $0) }
        _visibleID = State(initialValue: persisted?.restoredCard(in: BookFeedEditorial.cards.map(\.id)) ?? BookFeedEditorial.cards.first?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geometry in
                pages(paged: !typeSize.isAccessibilitySize && geometry.size.height >= 490)
            }
            actions
        }
        .background(Color.shelfPaper.ignoresSafeArea())
        .navigationTitle(copy("书中思想", "Book Ideas"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.shelfPaper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(copy("关闭", "Close"))
                        .accessibilityIdentifier("book-feed-close")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = .index } label: {
                    Label(copy("思想目录", "Ideas index"), systemImage: "list.bullet")
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }.accessibilityIdentifier("book-feed-index")
            }
        }
        .tint(Color.leafInk)
        .onChange(of: visibleID) { _, id in
            guard let id, cards.contains(where: { $0.id == id }), progress.lastCardID != id else { return }
            saveProgress { $0.lastCardID = id }
        }
        .sheet(item: $sheet, onDismiss: finishSheetDismissal) { destination in
            sheetContent(destination)
        }
        .disabled(openingReader)
        .overlay {
            if openingReader {
                ProgressView(copy("正在打开原文…", "Opening the reader…"))
                    .padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .task(id: openingReader) {
            guard openingReader else { return }
            let opened = await onContinue()
            if !Task.isCancelled { readerError = !opened }
            openingReader = false
        }
        .alert(copy("暂时无法继续阅读", "Couldn't open the reader"), isPresented: $readerError) {
            Button(copy("好", "OK"), role: .cancel) {}
        } message: {
            Text(copy("请检查书籍文件是否可用，再试一次。", "Check that the book file is available and try again."))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(BookFeedEditorial.title(language)).font(.subheadline.weight(.semibold))
                Spacer(minLength: 12)
                Text("\(cardIndex + 1) / \(cards.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel(copy("第 \(cardIndex + 1) 个，共 \(cards.count) 个思想", "Idea \(cardIndex + 1) of \(cards.count)"))
                    .accessibilityIdentifier("book-feed-position-\(card.id)")
                    .accessibilityHidden(isEnding)
            }
            Text(BookFeedEditorial.chapter(language)).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(cards.indices, id: \.self) { index in
                    Capsule().fill(Color.leafInk.opacity(index <= cardIndex ? 1 : 0.15)).frame(height: 3)
                }
            }.accessibilityHidden(true)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    private func pages(paged: Bool) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(cards) { item in
                    let choice = Binding(get: { choices[item.id] }, set: { choices[item.id] = $0 })
                    feedPage(BookFeedCardPage(card: item, language: language, choice: choice), paged: paged)
                        .id(item.id)
                }
                feedPage(ending, paged: paged).id(endID)
            }.scrollTargetLayout()
        }
        .scrollPosition(id: $visibleID, anchor: .top)
        .modifier(BookFeedPaging(isPaged: paged))
        .scrollIndicators(paged ? .hidden : .visible)
        .accessibilityIdentifier("book-feed-pages")
    }

    @ViewBuilder private func feedPage<Content: View>(_ content: Content, paged: Bool) -> some View {
        if paged {
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                // On short or narrow screens, preserve the full card even when
                // the user's chosen text size still uses the paging layout.
                ScrollView { content }
            }
            .frame(maxWidth: 560, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        } else {
            content.frame(maxWidth: 560).padding(.horizontal, 24).padding(.vertical, 28)
                .frame(maxWidth: .infinity)
        }
    }

    private var ending: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(Color.leafInk).accessibilityHidden(true)
            Text(copy("这一组读完了", "You've reached the end")).font(BookFeedType.heading(language))
                .accessibilityAddTraits(.isHeader)
            Text(copy("回到开篇，看看卡斯是怎样提出这两种游戏的。", "Return to the opening to see how Carse introduced the two kinds of games."))
                .font(.title3).foregroundStyle(.secondary)
            Button { sheet = .index } label: {
                Label(copy("回看思想与收藏", "Revisit ideas and saves"), systemImage: "list.bullet")
                    .frame(minHeight: 44)
            }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 24)
    }

    private var actions: some View {
        VStack(spacing: 5) {
            if isEnding {
                primary(copy("看原文", "Read the source"), icon: "book", id: "book-feed-source") { sheet = .source }
            } else {
                primary(copy("深入理解", "Explore the idea"), icon: "arrow.up.right", id: "book-feed-deep") {
                    sheetCard = card
                    sheet = .interpretation
                }
            }
            HStack(spacing: 4) {
                arrow("chevron.up", label: copy("上一张", "Previous idea"), id: "book-feed-previous", disabled: cardIndex == 0 && !isEnding) {
                    go(to: isEnding ? card.id : cards[max(0, cardIndex - 1)].id)
                }
                if !isEnding {
                    Spacer(minLength: 2)
                    Button { sheet = .source } label: {
                        Label(copy("看原文", "Source"), systemImage: "book").labelStyle(.titleAndIcon)
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("book-feed-source")
                    Spacer(minLength: 2)
                    let saved = progress.savedCardIDs.contains(card.id)
                    Button { saveProgress { $0.toggleSaved(card.id) } } label: {
                        Image(systemName: saved ? "bookmark.fill" : "bookmark")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(saved ? copy("取消收藏", "Remove save") : copy("收藏思想", "Save idea"))
                    .accessibilityIdentifier("book-feed-save")
                    Spacer(minLength: 2)
                } else { Spacer() }
                arrow("chevron.down", label: copy("下一张", "Next idea"), id: "book-feed-next", disabled: isEnding) {
                    go(to: cardIndex + 1 < cards.count ? cards[cardIndex + 1].id : endID)
                }
            }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24).padding(.top, 10)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            Color.shelfPaper.ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) { Divider() }
        }
    }

    private func primary(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 45).padding(.vertical, 3)
        }
        .buttonStyle(BookFeedActionStyle())
        .accessibilityIdentifier(id)
    }

    private func arrow(_ icon: String, label: String, id: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .opacity(disabled ? 0.3 : 1)
        }
        .disabled(disabled).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func sheetContent(_ destination: Sheet) -> some View {
        NavigationStack {
            Group {
                switch destination {
                case .index: index
                case .interpretation:
                    if let sheetCard {
                        BookFeedInterpretation(card: sheetCard, related: cards.first { $0.id == sheetCard.related }, language: language,
                                               onRelated: { chooseFromSheet(sheetCard.related) }, source: source)
                    }
                case .source: source
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(copy("关闭", "Close"), systemImage: "xmark") { sheet = nil }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("book-feed-sheet-close")
                }
            }
            .background(Color.shelfPaper.ignoresSafeArea())
        }
        .tint(Color.leafInk)
        .presentationDetents(destination == .source ? [.large] : [.medium, .large])
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
    }

    private var index: some View {
        let saved = cards.filter { progress.savedCardIDs.contains($0.id) }
        return List {
            if !saved.isEmpty {
                Section(copy("已收藏", "Saved")) {
                    ForEach(saved) { item in indexRow(item, saved: true) }
                }
            }
            Section(BookFeedEditorial.chapter(language)) {
                ForEach(cards) { item in indexRow(item, saved: false) }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(copy("思想目录", "Ideas index"))
    }

    private func indexRow(_ item: BookFeedCard, saved: Bool) -> some View {
        Button { chooseFromSheet(item.id) } label: {
            HStack(spacing: 12) {
                Text(item.title(language)).foregroundStyle(.primary)
                Spacer()
                if item.id == visibleID { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.frame(minHeight: 44)
        }
        .accessibilityAddTraits(item.id == visibleID ? .isSelected : [])
        .accessibilityIdentifier("book-feed-\(saved ? "saved" : "index")-\(item.id)")
    }

    private var source: BookFeedSourceScreen {
        BookFeedSourceScreen(source: entry.source, language: language, original: original) {
            pendingContinuation = true
            sheet = nil
        }
    }

    private func copy(_ chinese: String, _ english: String) -> String { BookFeedText(chinese, english)(language) }

    private func saveProgress(_ mutate: (inout BookFeedProgress) -> Void) {
        var updated = progress
        mutate(&updated)
        if let encoded = try? JSONEncoder().encode(updated) { storedProgress = encoded }
    }

    private func go(to id: String) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { visibleID = id }
    }

    private func chooseFromSheet(_ id: String) {
        pendingSelection = id
        sheet = nil
    }

    private func finishSheetDismissal() {
        if let pendingSelection { go(to: pendingSelection) }
        pendingSelection = nil
        sheetCard = nil
        if pendingContinuation {
            pendingContinuation = false
            openingReader = true
        }
    }
}

private struct BookFeedPaging: ViewModifier {
    let isPaged: Bool
    func body(content: Content) -> some View {
        if isPaged { content.scrollTargetBehavior(.paging) } else { content }
    }
}

enum BookFeedType {
    static func heading(_ language: InterfaceLanguage) -> Font {
        if language == .chinese { return .custom("NotoSerifSC-Regular", size: 36, relativeTo: .largeTitle) }
        return .system(.largeTitle, design: .serif, weight: .semibold)
    }
}

struct BookFeedActionStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 16)
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .background(Color.leafInk.opacity(configuration.isPressed ? 0.80 : 1), in: Capsule())
    }
}

private struct BookFeedCardPage: View {
    let card: BookFeedCard
    let language: InterfaceLanguage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var choice: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Capsule().fill(Color.leafInk).frame(width: 22, height: 2).accessibilityHidden(true)
                Text(card.topic(language)).font(.caption.weight(.semibold)).foregroundStyle(Color.leafInk)
            }
            Text(card.title(language))
                .font(BookFeedType.heading(language))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("book-feed-card-\(card.id)")
            Text(card.summary(language)).font(.title3).foregroundStyle(.primary)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            switch card.form {
            case .essay: EmptyView()
            case .comparison(let first, let second):
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 8) { sample(first); sample(second) }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            sample(first).frame(minWidth: 119)
                            sample(second).frame(minWidth: 119)
                        }
                        VStack(spacing: 8) { sample(first); sample(second) }
                    }
                }
            case .choice(let first, let second):
                VStack(alignment: .leading, spacing: 6) {
                    option(first, index: 0)
                    option(second, index: 1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
    }

    private func sample(_ example: BookFeedCard.Example) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(example.title(language)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.leafInk)
            Text(example.result(language)).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Color.leafInk.opacity(0.075), in: RoundedRectangle(cornerRadius: 14))
    }

    private func option(_ example: BookFeedCard.Example, index: Int) -> some View {
        let isSelected = choice == index
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.19)) { choice = isSelected ? nil : index }
            } label: {
                HStack(spacing: 10) {
                    Text(example.title(language)).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Image(systemName: isSelected ? "minus.circle" : "plus.circle").accessibilityHidden(true)
                }.frame(minHeight: 44).padding(.horizontal, 12).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .foregroundStyle(Color.leafInk)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("book-feed-choice-\(index)")
            if isSelected {
                Text(example.result(language)).font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.bottom, 10)
                    .accessibilityIdentifier("book-feed-choice-result")
            }
        }.background(Color.leafInk.opacity(isSelected ? 0.12 : 0.065), in: RoundedRectangle(cornerRadius: 12))
    }
}

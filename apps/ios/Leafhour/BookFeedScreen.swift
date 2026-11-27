import SwiftUI
import LeafhourCore

struct ShelfBookFeedRequest: Identifiable {
    let id = UUID()
    let book: LocalBook
    let entry: BookFeedEntry
    let contextID: UUID
    let owner: String
}

struct BookFeedScreen: View {
    private enum Sheet: String, Identifiable {
        case index, source, privacy
        var id: String { rawValue }
    }

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var storedProgress: Data
    @State private var visibleID: String?
    @State private var sheet: Sheet?
    @State private var pendingSelection: String?
    @State private var pendingContinuation = false
    @State private var openingReader = false
    @State private var readerError = false
    @State private var choices: [String: Int] = [:]
    @State private var expanded: Set<String> = []
    @State private var plays: [String: BookFeedPlay] = [:]
    @State private var activePlay: (cardID: String, id: UUID, task: Task<Void, Never>)?

    let entry: BookFeedEntry
    let owner: String
    let cloud: CloudLibraryClient?
    let original: () async -> URL?
    let onContinue: () async -> Bool

    private let cards = BookFeedEditorial.cards
    private let endID = "end-of-chapter"
    private var language: InterfaceLanguage { locale.language.languageCode?.identifier == "zh" ? .chinese : .english }
    private var activeIndex: Int? { cards.firstIndex { $0.id == visibleID } }
    private var progress: BookFeedProgress { (try? JSONDecoder().decode(BookFeedProgress.self, from: storedProgress)) ?? BookFeedProgress() }

    init(book: LocalBook, owner: String, entry: BookFeedEntry, cloud: CloudLibraryClient?,
         original: @escaping () async -> URL?, onContinue: @escaping () async -> Bool) {
        self.entry = entry
        self.owner = owner
        self.cloud = owner == "device" ? nil : cloud
        self.original = original
        self.onContinue = onContinue
        let storageKey = "leafhour.book-feed.v1.\(owner).\(book.id).\(book.sourceVersion).\(entry.id)"
        _storedProgress = AppStorage(wrappedValue: Data(), storageKey)
        let persisted = UserDefaults.standard.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(BookFeedProgress.self, from: $0) }
        _visibleID = State(initialValue: persisted?.restoredCard(in: BookFeedEditorial.cards.map(\.id)) ?? BookFeedEditorial.cards.first?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            GeometryReader { geometry in
                let deck = typeSize <= .xLarge && geometry.size.height >= 570
                stream(cardHeight: deck ? min(470, geometry.size.height * 0.61) : 0, snaps: deck)
            }
        }
        .background(Color.shelfPaper.ignoresSafeArea())
        .tint(Color.leafInk)
        .onChange(of: visibleID) { _, id in
            guard let id, activeIndex != nil, progress.lastCardID != id else { return }
            saveProgress { $0.lastCardID = id }
        }
        .sheet(item: $sheet, onDismiss: finishSheetDismissal) { destination in
            sheetContent(destination)
        }
        .onDisappear { cancelPlay() }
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

    private var bar: some View {
        HStack(spacing: 9) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(copy("关闭书中思想", "Close book ideas"))
                .accessibilityIdentifier("book-feed-close")

            VStack(alignment: .leading, spacing: 2) {
                Text(copy("书中思想", "Book Ideas")).font(.subheadline.weight(.semibold))
                Text(BookFeedEditorial.title(language)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let activeIndex {
                Text("\(activeIndex + 1) / \(cards.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel(copy("第 \(activeIndex + 1) 个，共 \(cards.count) 个思想", "Idea \(activeIndex + 1) of \(cards.count)"))
                    .accessibilityIdentifier("book-feed-position-\(cards[activeIndex].id)")
            }
            Button { sheet = .index } label: {
                Image(systemName: "list.bullet").font(.body.weight(.medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(copy("思想目录", "Ideas index"))
                .accessibilityIdentifier("book-feed-index")
        }.buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 4)
    }

    private func stream(cardHeight: CGFloat, snaps: Bool) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 10) {
                ForEach(cards) { card in
                    BookFeedCardView(
                        card: card,
                        language: language,
                        choice: choices[card.id],
                        agentAvailable: cloud != nil,
                        isVisibleCard: visibleID == card.id,
                        play: plays[card.id],
                        onMove: { startPlay(card.id, move: $0) },
                        onCancelPlay: { cancelPlay(cardID: card.id) },
                        onRestartPlay: { restartPlay(card.id) },
                        onPrivacy: { sheet = .privacy },
                        expanded: expanded.contains(card.id),
                        saved: progress.savedCardIDs.contains(card.id),
                        related: cards.first { $0.id == card.related },
                        onExpand: { toggleExplanation(for: card.id) },
                        onSave: { saveProgress { $0.toggleSaved(card.id) } },
                        onSource: { sheet = .source },
                        onJump: move
                    )
                    .frame(minHeight: cardHeight, alignment: .topLeading)
                    .background(BookFeedPalette.surface(card.theme, scheme: colorScheme), in: .rect(cornerRadius: 28))
                    .id(card.id)
                }
                ending.frame(minHeight: cardHeight, alignment: .topLeading).id(endID)
            }
            .scrollTargetLayout()
            .frame(maxWidth: 640)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.vertical, 6, for: .scrollContent)
        .scrollPosition(id: $visibleID, anchor: .top)
        .modifier(BookFeedScrollBehavior(isEnabled: snaps && !(visibleID.map { expanded.contains($0) || plays[$0] != nil } ?? false)))
        .scrollIndicators(snaps ? .hidden : .visible)
        .accessibilityIdentifier("book-feed-pages")
        .accessibilityAction(named: Text(copy("下一条思想", "Next idea"))) { navigateBy(1) }
        .accessibilityAction(named: Text(copy("上一条思想", "Previous idea"))) { navigateBy(-1) }
    }

    @Environment(\.colorScheme) private var colorScheme

    private func navigateBy(_ offset: Int) {
        let index = activeIndex ?? (visibleID == endID ? cards.count : 0)
        let next = index + offset
        guard next >= 0, next <= cards.count else { return }
        move(next == cards.count ? endID : cards[next].id)
    }

    private var ending: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(Color.leafInk).accessibilityHidden(true)
            Text(copy("把它带回书里", "Take the idea back to the book")).font(BookFeedType.heading(language))
                .accessibilityAddTraits(.isHeader)
            Text(copy("回到开篇，看看卡斯是怎样提出这两种游戏的。", "Return to the opening to see how Carse introduced the two kinds of games."))
                .font(.body).foregroundStyle(.secondary)
            Button { sheet = .source } label: {
                Label(copy("读开篇原文", "Read the opening"), systemImage: "text.book.closed").frame(minHeight: 44)
            }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sheetContent(_ destination: Sheet) -> some View {
        NavigationStack {
            Group {
                switch destination {
                case .index: index
                case .source:
                    BookFeedSourceScreen(source: entry.source, language: language, original: original) {
                        pendingContinuation = true
                        sheet = nil
                    }
                case .privacy:
                    if let cloud { AccountPrivacyScreen(cloud: cloud, ownerID: owner) }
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
        .presentationDetents(destination == .index ? [.medium, .large] : [.large])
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
        Button {
            pendingSelection = item.id
            sheet = nil
        } label: {
            HStack(spacing: 12) {
                Text(item.title(language)).foregroundStyle(.primary)
                Spacer()
                if item.id == visibleID { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.frame(minHeight: 44)
        }
        .accessibilityAddTraits(item.id == visibleID ? .isSelected : [])
        .accessibilityIdentifier("book-feed-\(saved ? "saved" : "index")-\(item.id)")
    }

    private func copy(_ chinese: String, _ english: String) -> String { BookFeedText(chinese, english)(language) }

    private func startPlay(_ cardID: String, move: BookFeedPlay.Move) {
        guard activePlay?.cardID != cardID else { return }
        let previous = plays[cardID]?.beat
        if previous == nil {
            withAnimation(cloud == nil && !reduceMotion ? .easeOut(duration: 0.20) : nil) {
                choices[cardID] = move.index
            }
        }
        guard let cloud else { return }
        cancelPlay()
        let id = UUID()
        let requestLanguage = language == .chinese ? "zh" : "en"
        plays[cardID] = BookFeedPlay(beat: previous, pending: move)
        let task = Task { @MainActor in
            do {
                let beat = try await cloud.playBookFeed(packID: entry.id, cardID: cardID, language: requestLanguage,
                                                       move: move.index, after: previous, ownerID: owner)
                guard !Task.isCancelled, activePlay?.id == id else { return }
                plays[cardID] = BookFeedPlay(beat: beat)
            } catch {
                guard !Task.isCancelled, activePlay?.id == id else { return }
                plays[cardID] = BookFeedPlay(beat: previous, failed: move, problem: .init(error))
            }
            activePlay = nil
        }
        activePlay = (cardID, id, task)
    }

    private func cancelPlay(cardID: String? = nil) {
        guard let activePlay, cardID == nil || activePlay.cardID == cardID else { return }
        self.activePlay = nil
        activePlay.task.cancel()
        if let beat = plays[activePlay.cardID]?.beat {
            plays[activePlay.cardID] = BookFeedPlay(beat: beat)
        } else {
            plays[activePlay.cardID] = nil
            choices[activePlay.cardID] = nil
        }
    }

    private func restartPlay(_ cardID: String) {
        cancelPlay(cardID: cardID)
        plays[cardID] = nil
        choices[cardID] = nil
    }

    private func saveProgress(_ mutate: (inout BookFeedProgress) -> Void) {
        var updated = progress
        mutate(&updated)
        if let encoded = try? JSONEncoder().encode(updated) { storedProgress = encoded }
    }

    private func move(_ id: String) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { visibleID = id }
    }

    private func toggleExplanation(for id: String) {
        if expanded.remove(id) == nil { expanded.insert(id) }
    }

    private func finishSheetDismissal() {
        if let pendingSelection { move(pendingSelection) }
        pendingSelection = nil
        if pendingContinuation {
            pendingContinuation = false
            openingReader = true
        }
    }
}

private struct BookFeedScrollBehavior: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if !isEnabled { content }
        else if #available(iOS 18.0, *) {
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        } else {
            content.scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        }
    }
}

enum BookFeedType {
    static func heading(_ language: InterfaceLanguage) -> Font {
        if language == .chinese { return .custom("NotoSerifSC-Regular", size: 35, relativeTo: .largeTitle) }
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

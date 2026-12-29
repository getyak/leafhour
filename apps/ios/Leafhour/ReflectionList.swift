import SwiftUI
import LeafhourCore

struct ReflectionList: View {
    @Environment(\.locale) private var locale
    let model: LibraryModel
    var book: LocalBook?
    var jump: ((Int, ReadingAnchor) -> Void)?
    @State private var snapshot = ReflectionSnapshot()
    @State private var query = ""
    @State private var revisitOnly = false
    @State private var syncFailed = false
    @State private var localFailed = false
    @State private var syncing = false

    private var items: [ReadingReflection] {
        snapshot.items.filter { item in
            let matchesBook = book == nil || (book?.cloud?.bookID ?? book?.id) == item.bookId
            return matchesBook && (!revisitOnly || item.revisit) &&
                (item.matches(query) || model.reflectionTitle(item.bookId).localizedStandardContains(query))
        }
    }
    private var drafts: [ReflectionMutation] {
        snapshot.drafts.filter { draft in
            let matchesBook = book == nil || (book?.cloud?.bookID ?? book?.id) == draft.bookId
            return matchesBook && draft.action == "create" && !revisitOnly &&
                (query.isEmpty || draft.text.localizedStandardContains(query) || draft.excerpt?.localizedStandardContains(query) == true)
        }
    }
    private var personalExport: String {
        items.filter { !$0.personalHistory.isEmpty }.map {
            $0.personalExport(title: model.reflectionTitle($0.bookId))
        }.joined(separator: "\n\n")
    }
    var body: some View {
        let _ = locale
        List {
            Picker(L("我的思考"), selection: $revisitOnly) {
                Text(L("全部")).tag(false)
                Text(L("留着再读")).tag(true)
            }.pickerStyle(.segmented).listRowBackground(Color.clear)
            if localFailed || syncFailed || !snapshot.pending.isEmpty {
                HStack {
                    Text(localFailed ? L("暂时无法读取草稿") : syncFailed ? L("暂时无法同步，已保留本机记录。") : L("已保存在此设备 · 等待同步"))
                        .foregroundStyle(.secondary).font(.footnote)
                    Spacer()
                    Button(L("重试")) { Task { await refresh() } }.disabled(syncing)
                }
            }
            if !drafts.isEmpty {
                Section(L("未完成草稿")) {
                    ForEach(drafts) { draft in
                        NavigationLink {
                            ReflectionEditor(model: model, initial: .init(mutation: draft, localOnly: snapshot.isLocal(draft.id)))
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(model.reflectionTitle(draft.bookId ?? "")).font(.caption).foregroundStyle(.secondary)
                                Text(draft.text).lineLimit(3)
                            }
                        }
                    }
                }
            }
            if items.isEmpty && drafts.isEmpty {
                if syncing { ProgressView().frame(maxWidth: .infinity) }
                else if !query.isEmpty { ContentUnavailableView.search(text: query) }
                else {
                    ContentUnavailableView(L("还没有思考记录"), systemImage: "text.book.closed",
                        description: Text(L("在选文、笔记或回答旁点「留着再读」，以后可以接着写。")))
                }
            }
            ForEach(items) { item in
                NavigationLink {
                    ReflectionEditor(model: model, initial: ReflectionSource(item: item, in: snapshot), openSource: open)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(model.reflectionTitle(item.bookId)).lineLimit(1)
                            Spacer()
                            Text(reflectionDate(item.updatedAt)).fixedSize(horizontal: false, vertical: true)
                        }.font(.caption).foregroundStyle(.secondary)
                        Text(item.prompt).font(.system(.body, design: .serif)).lineSpacing(4).lineLimit(3)
                        HStack {
                            Label(item.revisit ? L("留着再读") : L("已保存"), systemImage: item.revisit ? "bookmark.fill" : "checkmark")
                            if snapshot.isLocal(item.id) { Text(L("只保存在此设备")) }
                            if snapshot.drafts.contains(where: { $0.reflectionId == item.id }) { Text(L("未完成草稿")) }
                        }.font(.caption).foregroundStyle(Color.leafInk)
                    }.padding(.vertical, 6)
                }
                .swipeActions(allowsFullSwipe: false) {
                    Button(item.revisit ? L("取消再读") : L("留着再读")) { toggle(item) }.tint(.leafInk)
                }
            }
            if !personalExport.isEmpty {
                ShareLink(item: personalExport) {
                    Label(L("仅导出我的历次想法"), systemImage: "square.and.arrow.up").frame(minHeight: 44)
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.shelfPaper)
        .navigationTitle(L("我的思考")).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: L("搜索想法、问题和摘录"))
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func toggle(_ item: ReadingReflection) {
        guard let library = model.library else { return }
        let owner = model.account?.id
        let onlyHere = snapshot.isLocal(item.id)
        Task {
            do {
                snapshot = try await library.recordReflection(.revisit(reflectionId: item.id, revisit: !item.revisit,
                    bookId: item.bookId), ownerID: owner, localOnly: onlyHere)
                if !onlyHere { await refresh() }
            } catch { localFailed = true }
        }
    }

    private func refresh() async {
        guard !syncing, let library = model.library else { return }
        let owner = model.account?.id
        syncing = true
        defer { syncing = false }
        do {
            snapshot = try await library.reflectionSnapshot(ownerID: owner)
            localFailed = false
            guard let owner else { return }
            do {
                snapshot = try await library.syncReflections(ownerID: owner, client: model.cloud)
                syncFailed = false
            } catch {
                syncFailed = !Task.isCancelled
                snapshot = try await library.reflectionSnapshot(ownerID: owner)
            }
        } catch { localFailed = true }
    }

    private func open(_ item: ReadingReflection, localOnly: Bool) async -> Bool {
        if let book, let jump {
            guard let target = item.reflectionAnchor(in: book, localOnly: localOnly) else { return false }
            jump(target.index, target.anchor)
            return true
        }
        return await model.openReflection(item, localOnly: localOnly)
    }
}

struct ReflectionCaptureButton: View {
    @Environment(LibraryModel.self) private var model: LibraryModel?
    let source: ReflectionSource
    @State private var showing = false
    var body: some View {
        if let model {
            Button { showing = true } label: {
                Label(L("留着再读"), systemImage: "bookmark.circle").frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.borderless).foregroundStyle(Color.leafInk)
                .accessibilityIdentifier("reflection-capture")
                .sheet(isPresented: $showing) {
                    NavigationStack {
                        ReflectionEditor(model: model, initial: source)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button(L("关闭")) { showing = false } }
                            }
                    }.presentationDetents([.medium, .large])
                }
        }
    }
}

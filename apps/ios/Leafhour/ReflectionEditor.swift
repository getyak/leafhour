import SwiftUI
import UIKit
import LeafhourCore

/// Present from a selection, a note or a completed answer. The editor does
/// not navigate the reader or change its selection to recover an old draft.
struct ReflectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let model: LibraryModel
    let initial: ReflectionSource
    var openSource: ((ReadingReflection, Bool) async -> Bool)?
    @State private var source: ReflectionSource?
    @State private var words = ""
    @State private var revealed = false
    @State private var saving = false
    @State private var opening = false
    @State private var changingRevisit = false
    @State private var sourceUnavailable = false
    @State private var draftFailed = false
    @State private var loadFailed = false
    @State private var saveFailed = false
    @State private var draftWrite: Task<Void, Never>?
    @State private var choosingExcerpt = false
    @State private var writingID = UUID()
    private var trimmed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var tooLong: Bool { trimmed.utf16.count > 12_000 }

    var body: some View {
        let _ = locale
        ScrollView {
            if let source {
                VStack(alignment: .leading, spacing: 22) {
                    Text(model.reflectionTitle(source.mutation.bookId ?? ""))
                        .font(.subheadline).foregroundStyle(.secondary)
                    context(source)
                    writing(source)
                    if let item = source.item {
                        if !item.history.isEmpty {
                            DisclosureGroup(L("查看以前的想法"), isExpanded: $revealed) {
                                VStack(alignment: .leading, spacing: 18) {
                                    ForEach(item.history) { entry in
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Text(entry.origin == "user" ? L("我") : L("AI 内容"))
                                                Text(reflectionDate(entry.createdAt))
                                            }.font(.caption).foregroundStyle(.secondary)
                                            Text(entry.text).textSelection(.enabled).lineSpacing(5)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }.padding(.top, 12)
                            }.accessibilityIdentifier("reflection-reveal-history")
                        }
                        if item.passageId != nil, let openSource {
                            Button {
                                opening = true
                                Task {
                                    sourceUnavailable = !(await openSource(item, source.localOnly))
                                    opening = false
                                }
                            } label: {
                                Label(L("回到原句"), systemImage: "arrow.up.right").frame(minHeight: 44)
                            }.disabled(opening || saving)
                            if sourceUnavailable { Text(L("原文版本暂不可用，思考记录仍保留。")).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Button {
                            changeRevisit(item, localOnly: source.localOnly)
                        } label: {
                            Label(item.revisit ? L("保留想法，取消再读") : L("留着再读"), systemImage: item.revisit ? "bookmark.slash" : "bookmark")
                                .frame(minHeight: 44)
                        }.disabled(changingRevisit || saving)
                        if !item.personalHistory.isEmpty {
                            ShareLink(item: item.personalExport(title: model.reflectionTitle(item.bookId))) {
                                Label(L("仅导出我的历次想法"), systemImage: "square.and.arrow.up").frame(minHeight: 44)
                            }
                        }
                    }
                }
                .frame(maxWidth: 600, alignment: .leading).padding(22).frame(maxWidth: .infinity)
            } else if loadFailed {
                ContentUnavailableView(L("暂时无法读取草稿"), systemImage: "doc.badge.ellipsis")
            } else { ProgressView() }
        }.background(Color.shelfPaper).scrollDismissesKeyboard(.interactively)
            .navigationTitle(source?.item == nil ? L("留着再读") : L("后来的理解"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if let source {
                        Button(source.item == nil && trimmed.isEmpty ? L("仅存摘录") : L("保存")) { save(source) }
                            .disabled(saving || opening || tooLong || (trimmed.isEmpty && (source.item != nil || source.mutation.excerpt == nil)))
                            .accessibilityIdentifier("reflection-save")
                    }
                }
            }
            .interactiveDismissDisabled(saving || draftFailed)
            .task { await load() }
            .sheet(isPresented: $choosingExcerpt) {
                if let answer = source?.answer {
                    ReflectionExcerptPicker(answer: answer) { excerpt in
                        guard let current = source else { return }
                        let m = current.mutation
                        guard let book = m.bookId, let version = m.contentVersion else { return }
                        source = ReflectionSource(mutation: .create(id: m.id, bookId: book, contentVersion: version,
                            passageId: m.passageId, sourceKind: "answer", sourceId: m.sourceId, excerpt: excerpt,
                            question: m.question, sourceLayer: m.sourceLayer, quote: m.quote, text: words),
                            localOnly: current.localOnly, answer: answer)
                        persistDraft()
                    }
                }
            }
    }

    @ViewBuilder private func context(_ source: ReflectionSource) -> some View {
        let item = source.item
        let m = source.mutation
        let kind = item?.sourceKind ?? m.sourceKind
        let layer = item?.sourceLayer ?? m.sourceLayer
        let question = item?.question ?? m.question
        let excerpt = item?.excerpt ?? m.excerpt
        let quote = item?.quote ?? m.quote
        if let question {
            Text(question).font(.system(.title3, design: .serif).weight(.medium)).lineSpacing(5).textSelection(.enabled)
        }
        if let excerpt, excerpt != question {
            let title = reflectionSourceTitle(kind, layer)
            if item?.hidesSource == true {
                DisclosureGroup(title) {
                    Text(excerpt).frame(maxWidth: .infinity, alignment: .leading).lineSpacing(5).textSelection(.enabled).padding(.top, 10)
                }.accessibilityIdentifier("reflection-reveal-source")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(excerpt).lineSpacing(5).lineLimit(kind == "answer" && item == nil ? 5 : nil).textSelection(.enabled)
                    if let answer = source.answer {
                        Button(L("选取回答片段")) { choosingExcerpt = true }.frame(minHeight: 44)
                        if answer.utf16.count > 12_000 && excerpt == ReflectionMutation.excerpt(answer) {
                            Text(L("回答较长，只会保存开头片段。")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.leading, 14).overlay(alignment: .leading) { Rectangle().fill(Color.leafInk.opacity(0.45)).frame(width: 2) }
            }
        }
        if let quote, quote != excerpt {
            DisclosureGroup(item?.origin == "agent" ? L("保存的引文") : reflectionSourceTitle("passage", layer)) {
                Text(quote).lineSpacing(5).textSelection(.enabled).padding(.top, 10)
            }.font(.subheadline)
        } else if kind == "answer", item?.passageId == nil && m.passageId == nil {
            Text(L("仅有对话记录，没有原文位置。")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func writing(_ source: ReflectionSource) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(L("写下想法"), text: Binding(get: { words }, set: { words = $0; persistDraft() }), axis: .vertical)
                .lineLimit(4...12).textFieldStyle(.plain).lineSpacing(5).disabled(saving)
                .padding(14).background(Color.shelfTile, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("reflection-writing")
            if tooLong { Text(L("文字过长，请分次保存。")).foregroundStyle(.red) }
            if draftFailed || saveFailed {
                Text(L("保存失败，请保留文字并重试。")).foregroundStyle(.red)
                ShareLink(item: words) { Label(L("导出草稿"), systemImage: "square.and.arrow.up") }
            } else {
                Text(source.localOnly ? L("只保存在此设备") : L("草稿留在此设备，保存后同步到我的书房。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        guard source == nil, let library = model.library else { return }
        let scope = model.importAccountContext
        do {
            let snapshot = try await library.reflectionSnapshot(ownerID: model.account?.id)
            guard model.importAccountContext == scope else { return }
            let resolved = initial.resolved(in: snapshot)
            words = resolved.mutation.text
            source = resolved
        } catch { loadFailed = true }
    }

    private func persistDraft() {
        guard let source, let library = model.library else { return }
        let owner = model.account?.id
        let previous = draftWrite
        var draft = source.mutation
        draft.text = words
        let marker = UUID()
        writingID = marker
        draftWrite = Task {
            await previous?.value
            guard writingID == marker else { return }
            do {
                try await library.saveReflectionDraft(draft, ownerID: owner, localOnly: source.localOnly)
                draftFailed = false
            } catch { draftFailed = true }
        }
    }

    private func changeRevisit(_ item: ReadingReflection, localOnly: Bool) {
        guard let library = model.library, !changingRevisit else { return }
        let owner = model.account?.id, client = model.cloud
        changingRevisit = true
        Task {
            defer { changingRevisit = false }
            do {
                let snapshot = try await library.recordReflection(.revisit(reflectionId: item.id, revisit: !item.revisit,
                    bookId: item.bookId), ownerID: owner, localOnly: localOnly)
                source?.item = snapshot.items.first { $0.id == item.id }
                if let owner, !localOnly { _ = try? await library.syncReflections(ownerID: owner, client: client) }
            } catch { saveFailed = true }
        }
    }

    private func save(_ source: ReflectionSource) {
        guard let library = model.library, !saving else { return }
        let owner = model.account?.id, client = model.cloud
        var change = source.mutation
        change.text = trimmed
        saving = true
        Task {
            await draftWrite?.value
            do {
                try await library.recordReflection(change, ownerID: owner, localOnly: source.localOnly)
                dismiss()
                if let owner, !source.localOnly {
                    _ = try? await library.syncReflections(ownerID: owner, client: client)
                }
            } catch { saving = false; saveFailed = true }
        }
    }
}

func reflectionDate(_ value: String) -> String {
    ReadingRecency.date(value)?.formatted(date: .abbreviated, time: .shortened) ?? value
}

/// Native selection handles on iOS 17. The reader cannot rewrite the quoted answer.
private struct ReflectionExcerptPicker: View {
    @Environment(\.dismiss) private var dismiss
    let answer: String
    let choose: (String) -> Void
    @State private var selection = ""
    var body: some View {
        NavigationStack {
            VStack {
                SelectionText(answer: answer, selection: $selection)
                Text(L("长按选取要留下的句子。")).font(.footnote).foregroundStyle(.secondary)
                if selection.utf16.count > 12_000 { Text(L("请缩短选文。")).foregroundStyle(.red) }
            }.padding().navigationTitle(L("选取回答片段")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("使用选文")) {
                            if let excerpt = ReflectionMutation.excerpt(selection) { choose(excerpt); dismiss() }
                        }.disabled(selection.utf16.count > 12_000 || selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }

    private struct SelectionText: UIViewRepresentable {
        let answer: String
        @Binding var selection: String
        func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
        func makeUIView(context: Context) -> UITextView {
            let view = UITextView()
            view.font = .preferredFont(forTextStyle: .body)
            view.adjustsFontForContentSizeCategory = true
            view.isEditable = false
            view.isSelectable = true
            view.text = answer
            view.delegate = context.coordinator
            return view
        }
        func updateUIView(_ view: UITextView, context: Context) {}
        final class Coordinator: NSObject, UITextViewDelegate {
            let selection: Binding<String>
            init(selection: Binding<String>) { self.selection = selection }
            func textViewDidChangeSelection(_ textView: UITextView) {
                selection.wrappedValue = textView.selectedTextRange.flatMap(textView.text(in:)) ?? ""
            }
        }
    }
}

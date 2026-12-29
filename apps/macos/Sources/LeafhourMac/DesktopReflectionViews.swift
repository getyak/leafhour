import AppKit
import LeafhourCore
import SwiftUI
import UniformTypeIdentifiers

private func sourceLabel(_ kind: String?, layer: String?) -> String {
    switch kind {
    case "answer": String(localized: "AI Answer")
    case "annotation": String(localized: "AI Annotation")
    case "note", "comment": String(localized: "Reading Note")
    case "question": String(localized: "Question")
    default: layerLabel(layer)
    }
}

private func layerLabel(_ layer: String?) -> String {
    switch layer {
    case "original": String(localized: "Original")
    case "literal": String(localized: "Literal Translation")
    case "interpretive": String(localized: "Interpretive Translation")
    case "translation": String(localized: "Translation")
    default: String(localized: "Excerpt")
    }
}

@MainActor
private func bookTitle(_ id: String, in library: DesktopLibrary) -> String {
    if let remote = library.shelf?.books.first(where: { $0.id == id })
        ?? library.shelf?.archivedBooks.first(where: { $0.id == id }) {
        return ShelfEntry(id: id, local: nil, remote: remote).presentation.title
    }
    return library.localBooks.first { ($0.cloud?.bookID ?? $0.id) == id }?.title ?? id
}

enum DesktopReflectionMarkdown {
    enum Content { case personal, withSources, withAI }

    static func render(_ items: [ReadingReflection], content: Content, title: (String) -> String) -> String {
        var lines = ["# " + String(localized: "My Reflections")]
        for item in items {
            if content == .personal && !item.history.contains(where: { $0.origin == "user" }) { continue }
            lines += ["", "## " + title(item.bookId), "",
                      [item.bookId, item.contentVersion, item.passageId].compactMap { $0 }.joined(separator: " · ")]
            if content != .personal, let question = item.question { lines += ["", String(localized: "Question"), "", quoted(question)] }
            for entry in item.history where content == .withAI || entry.origin == "user" {
                let by = entry.origin == "user" ? String(localized: "My Words") : String(localized: "AI")
                lines += ["", "### " + by + " · " + entry.createdAt, "", entry.origin == "user" ? entry.text : quoted(entry.text)]
            }
            guard content != .personal else { continue }
            if let excerpt = item.excerpt, excerpt != item.question,
               content == .withAI || (!["answer", "annotation"].contains(item.sourceKind) && item.origin == "user") {
                lines += ["", sourceLabel(item.sourceKind, layer: item.sourceLayer), "", quoted(excerpt)]
            }
            if let quote = item.quote, quote != item.excerpt {
                lines += ["", layerLabel(item.sourceLayer), "", quoted(quote)]
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func quoted(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
    }
}

struct DesktopReflectionBrowser: View {
    let library: DesktopLibrary
    let store: DesktopReflections
    let palette: ReadingPalette
    var session: ReaderSession?
    var close: (() -> Void)?
    @State private var search = ""
    @State private var revisiting = false
    @State private var target: DesktopReflectionTarget?

    private var items: [ReadingReflection] {
        store.snapshot.items.filter { item in
            if let session, !item.belongs(to: session.book, local: store.snapshot.isLocal(item.id)) { return false }
            return (!revisiting || item.revisit) && (item.matches(search) || title(item.bookId).localizedStandardContains(search))
        }
    }

    private var drafts: [DesktopReflectionTarget] {
        store.snapshot.drafts.compactMap { mutation in
            let draft = DesktopReflectionTarget(mutation: mutation, localOnly: store.snapshot.isLocal(mutation.id))
            guard !revisiting, search.isEmpty || mutation.text.localizedStandardContains(search),
                  session.map({ draft.matches($0.book, snapshot: store.snapshot) }) ?? true else { return nil }
            return draft
        }
    }

    var body: some View {
        let rows = items, unsaved = drafts
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                if let close { backButton(palette: palette, action: close) }
                Text("My Reflections").font(bookFont(session == nil ? 32 : 23)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Menu {
                    Button("My Words Only") { export(rows, content: .personal) }
                        .disabled(!rows.contains { $0.history.contains { $0.origin == "user" } })
                    Button("With Sources") { export(rows, content: .withSources) }
                    Button("With Sources and AI Excerpts") { export(rows, content: .withAI) }
                } label: { Label("Export Markdown", systemImage: "square.and.arrow.up") }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
                .help("Export Markdown").disabled(rows.isEmpty)
            }
            HStack {
                TextField("Search Reflections", text: $search).textFieldStyle(.roundedBorder)
                Toggle("Worth Revisiting", isOn: $revisiting).toggleStyle(.button)
            }
            if let message = store.diskError {
                Text(message).font(.callout).foregroundStyle(palette.muted)
            }
            if store.syncFailed || !store.snapshot.pending.isEmpty {
                HStack {
                    Text(store.snapshot.pending.isEmpty ? "Showing saved reflections on this Mac." : "Saved on This Mac · Waiting to Sync")
                    Spacer()
                    Button("Retry") { store.refresh() }.disabled(store.syncing)
                }.font(.callout).foregroundStyle(palette.muted)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !unsaved.isEmpty {
                        Text("Drafts on This Mac").font(.caption.weight(.medium)).foregroundStyle(palette.muted)
                        ForEach(unsaved) { draft in
                            Button { target = draft } label: {
                                Label(draft.mutation.text, systemImage: "pencil").lineLimit(2)
                            }.buttonStyle(.plain)
                        }
                        Divider()
                    }
                    ForEach(rows) { row($0) }
                    if rows.isEmpty && unsaved.isEmpty {
                        if store.syncing { ProgressView().controlSize(.small) }
                        else if !search.isEmpty || revisiting {
                            Text("No Matching Reflections").foregroundStyle(palette.muted)
                        } else {
                            Text("Choose Worth Revisiting on a passage, note, or answer to keep it here.")
                                .font(.callout).foregroundStyle(palette.muted)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
        }
        .padding(session == nil ? 30 : 16)
        .frame(maxWidth: 780, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .background(session == nil ? palette.paper : palette.panel)
        .foregroundStyle(palette.ink)
        .task { if session?.book.cloud != nil || session == nil { store.refresh() } }
        .sheet(item: $target) { edit in
            DesktopReflectionEditor(library: library, store: store, palette: palette, target: edit)
        }
    }

    private func title(_ id: String) -> String {
        session?.displayTitle ?? bookTitle(id, in: library)
    }

    private func row(_ item: ReadingReflection) -> some View {
        let label = sourceLabel(item.sourceKind, layer: item.sourceLayer)
        let lead = item.question ?? (item.origin == "user" && !["answer", "annotation"].contains(item.sourceKind)
                                     ? item.excerpt : item.quote)
        return Button { target = store.review(item) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    if item.revisit { Image(systemName: "bookmark").accessibilityLabel("Worth Revisiting") }
                    Text(verbatim: title(item.bookId)).lineLimit(1)
                    Spacer(minLength: 6)
                    if let date = ReadingRecency.date(item.updatedAt) {
                        Text(date, format: .dateTime.year().month().day()).fixedSize()
                    }
                }.font(.caption).foregroundStyle(palette.muted)
                Text(verbatim: lead ?? label).font(bookFont(17, weight: .medium)).lineLimit(3)
                if lead != nil { Text(verbatim: label).font(.caption).foregroundStyle(palette.muted) }
                Divider().padding(.top, 5)
            }
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func export(_ items: [ReadingReflection], content: DesktopReflectionMarkdown.Content) {
        let markdown = DesktopReflectionMarkdown.render(items, content: content, title: title)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = String(localized: "My Reflections") + ".md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.begin { result in
            guard result == .OK, let url = panel.url, store === library.reflections else { return }
            do { try markdown.write(to: url, atomically: true, encoding: .utf8) }
            catch { library.error = error.localizedDescription }
        }
    }
}

struct DesktopReflectionEditor: View {
    let library: DesktopLibrary
    let store: DesktopReflections
    let palette: ReadingPalette
    @State var target: DesktopReflectionTarget
    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var busy = false
    @State private var unavailable = false
    @State private var confirmClosing = false
    @State private var selected: String?
    @FocusState private var writing: Bool

    private var m: ReflectionMutation { target.mutation }
    private var prior: ReadingReflection? { store.snapshot.items.first { $0.id == m.reflectionId } }
    private var empty: Bool { m.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var tooLong: Bool { m.text.utf16.count > 12_000 }
    private var kind: String? { prior?.sourceKind ?? m.sourceKind }
    private var layer: String? { prior?.sourceLayer ?? m.sourceLayer }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(m.action == "create" ? "Write a Thought" : "Later Reflections")
                    .font(bookFont(25, weight: .medium)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let prior {
                    Button {
                        busy = true
                        let update = ReflectionMutation.revisit(reflectionId: prior.id, revisit: !prior.revisit, bookId: prior.bookId)
                        Task {
                            await store.record(.init(mutation: update, localOnly: target.localOnly))
                            busy = false
                        }
                    } label: {
                        Label("Worth Revisiting", systemImage: prior.revisit ? "bookmark.fill" : "bookmark")
                    }
                    .buttonStyle(.borderless).accessibilityAddTraits(prior.revisit ? .isSelected : [])
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(verbatim: bookTitle(prior?.bookId ?? m.bookId ?? "", in: library)).lineLimit(1)
                        if let date = ReadingRecency.date(prior?.createdAt) {
                            Text(date, format: .dateTime.year().month().day()).fixedSize()
                        }
                    }.font(.caption).foregroundStyle(palette.muted)
                    if let question = prior?.question ?? m.question {
                        Text(verbatim: question).font(bookFont(19)).textSelection(.enabled)
                    } else if let prior, let quote = prior.quote, ["comment", "note", "annotation"].contains(prior.sourceKind) {
                        quotation(quote, label: layerLabel(layer))
                    }
                    if let prior {
                        if prior.origin == "user", ["passage", "highlight", "question"].contains(prior.sourceKind),
                           let excerpt = prior.excerpt, excerpt != prior.question {
                            quotation(excerpt, label: sourceLabel(kind, layer: layer))
                        }
                        if !prior.history.isEmpty || prior.quote != nil || prior.origin != "user"
                            || !["passage", "highlight", "question"].contains(prior.sourceKind) {
                            DisclosureGroup("Earlier thoughts and sources", isExpanded: $revealed) {
                                if revealed { history(prior) }
                            }
                        }
                    } else if let excerpt = m.excerpt {
                        if kind == "answer" { answer(target.fullAnswer ?? excerpt) }
                        else { quotation(excerpt, label: sourceLabel(kind, layer: layer)) }
                        if let quote = m.quote, quote != excerpt { quotation(quote, label: layerLabel(layer)) }
                    }
                    if kind == "answer" && (prior?.passageId ?? m.passageId) == nil {
                        Label("Conversation only · No verified passage", systemImage: "bubble.left").font(.caption)
                    }
                    if let prior, prior.passageId != nil {
                        Button("Return to Passage", systemImage: "arrow.turn.down.right") { open(prior) }
                            .buttonStyle(.link)
                        if unavailable {
                            Text("This passage or edition is unavailable. Your reflections are still here.").font(.callout)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 110, idealHeight: 184, maxHeight: 275)
            Text("My Words").font(.callout.weight(.medium))
            TextEditor(text: Binding(get: { m.text }, set: { value in
                target.mutation.text = value
                store.writeDraft(target)
            }))
            .scrollContentBackground(.hidden).padding(8)
            .font(bookFont(17)).lineSpacing(4)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(writing ? palette.accent : palette.line) }
            .focused($writing)
            .frame(minHeight: 95, idealHeight: 125, maxHeight: 250)
            .accessibilityLabel("My Words")
            if tooLong { Text("Shorten your text to 12,000 characters to save.").foregroundStyle(.red) }
            if let error = store.diskError {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.red)
                    Button("Copy Draft") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(m.text, forType: .string)
                    }
                }
            }
            HStack {
                Text(target.localOnly ? "Only on This Mac" : "Drafts stay on this Mac until you save.")
                    .font(.caption).foregroundStyle(palette.muted)
                Spacer()
                Button("Close") { close() }.keyboardShortcut(.cancelAction)
                Button(empty && m.action == "create" ? "Save for Later" : "Save") { save() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(tooLong || (empty && m.excerpt == nil))
            }
        }
        .padding(24).frame(minWidth: 500, idealWidth: 560, minHeight: 430, idealHeight: 515)
        .background(palette.paper).foregroundStyle(palette.ink).tint(palette.accent)
        .interactiveDismissDisabled(busy || store.diskError != nil)
        .disabled(busy)
        .onAppear { writing = true }
        .confirmationDialog("Close without saving the latest changes?", isPresented: $confirmClosing,
                            titleVisibility: .visible) {
            Button("Close Without Saving", role: .destructive) { dismiss() }
        }
    }

    private func answer(_ excerpt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AI Answer").foregroundStyle(palette.muted)
                if let selected, !selected.isEmpty, selected != excerpt, let book = m.bookId, let version = m.contentVersion {
                    Button("Keep Selection Only") {
                        let subset = ReflectionMutation.create(id: m.id, bookId: book, contentVersion: version,
                            passageId: m.passageId, sourceKind: "answer", sourceId: m.sourceId,
                            excerpt: selected, question: m.question, sourceLayer: m.sourceLayer, quote: m.quote, text: m.text)
                        let narrowed = DesktopReflectionTarget(mutation: subset, localOnly: target.localOnly)
                        if m.text.isEmpty { target = store.resume(narrowed) }
                        else {
                            target = narrowed
                            store.writeDraft(target)
                        }
                        self.selected = nil
                    }.buttonStyle(.link).disabled(selected.utf16.count > 12_000)
                } else if excerpt.utf16.count > 12_000 {
                    Text("Only the first 12,000 characters will be kept. Select a shorter excerpt to keep it instead.")
                } else {
                    Text("Select text to keep just that excerpt.").foregroundStyle(palette.muted)
                }
            }.font(.caption)
            DesktopSelectableProse(text: NSAttributedString(string: excerpt, attributes: [
                .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(palette.ink)
            ]), followsPlayback: false, onSelection: { selection in
                selected = selection.flatMap { Range($0.range, in: excerpt) }.flatMap {
                    String(excerpt[$0]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }, onSourceLine: { _ in }, onPlaybackLine: { _ in })
        }
    }

    private func history(_ item: ReadingReflection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(item.history) { entry in
                HStack {
                    Text(entry.origin == "user" ? "My Words" : "AI")
                    if let date = ReadingRecency.date(entry.createdAt) {
                        Text(date, format: .dateTime.year().month().day().hour().minute())
                    }
                }.font(.caption).foregroundStyle(palette.muted)
                Text(verbatim: entry.text).font(bookFont(16)).textSelection(.enabled)
            }
            if let excerpt = item.excerpt, item.origin != "user" || !["passage", "highlight", "question"].contains(item.sourceKind) {
                quotation(excerpt, label: sourceLabel(item.sourceKind, layer: item.sourceLayer))
            }
            if let quote = item.quote, quote != item.excerpt,
               item.question != nil || !["comment", "note", "annotation"].contains(item.sourceKind) {
                quotation(quote, label: layerLabel(item.sourceLayer))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    }

    private func quotation(_ text: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: label).font(.caption).foregroundStyle(palette.muted)
            Text(verbatim: text).font(bookFont(16)).lineSpacing(3).textSelection(.enabled)
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(palette.accent.opacity(0.4)).frame(width: 2) }
    }

    private func open(_ item: ReadingReflection) {
        busy = true
        Task {
            await store.flushDrafts()
            if store.diskError == nil {
                if await library.openReflectionSource(item, from: store) { dismiss() }
                else { unavailable = true }
            }
            busy = false
        }
    }

    private func close() {
        busy = true
        Task {
            await store.flushDrafts()
            if store.diskError == nil || m.text.isEmpty { dismiss() }
            else { confirmClosing = true }
            busy = false
        }
    }

    private func save() {
        busy = true
        Task {
            if await store.record(target) { dismiss() }
            busy = false
        }
    }
}

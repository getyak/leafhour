import AppKit
import LeafhourCore
import SwiftUI

struct DesktopNotesRequest: Identifiable {
    let quote: SelectedQuote
    let id = UUID()
}

struct DesktopNotebookSelection {
    var query = ""
    var chapterID: String?
    var groupByChapter = false
    var noteID: UUID?

    var isFiltering: Bool {
        chapterID != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func matches(body: String, quote: String, chapter: String?, chapterID: String) -> Bool {
        guard self.chapterID == nil || self.chapterID == chapterID else { return false }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [body, quote, chapter ?? ""].contains { $0.localizedStandardContains(term) }
    }
}

struct DesktopReadingNotes: View {
    let library: DesktopLibrary
    let onReflect: (DesktopReflectionTarget) -> Void
    @State private var browsingReflections = false
    @State private var browsingSources = false
    @State private var sources: [ReadingJournal.Note]?
    @State private var sourceFailed = false
    let session: ReaderSession
    let loadAccountNotes: () async throws -> ReadingNotesPreview?
    let onJump: (ReaderNote) -> Void
    let onQuoteInChat: (ReaderNote) -> Void
    let palette: ReadingPalette
    @Binding var request: DesktopNotesRequest?
    @Binding var selection: DesktopNotebookSelection
    @State private var accountNotes: ReadingNotesPreview?
    @State private var loadingAccount = false
    @State private var accountUnavailable = false
    @State private var refreshID = UUID()

    static func originalQuote(in session: ReaderSession, at anchor: ReadingAnchor) -> SelectedQuote? {
        guard let chapter = session.book.chapters.first(where: { $0.id == anchor.chapterID }),
              let passage = chapter.passages.first(where: { $0.id == anchor.passageID }),
              !passage.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let start = ReadingAnchor(chapterID: chapter.id, passageID: passage.id)
        if let draft = session.state.drafts[start.key] { return quote(from: draft) }
        var units = 0
        let excerpt = passage.text.prefix { character in
            units += character.utf16.count
            return units <= 4000
        }
        return SelectedQuote(anchor: start, text: String(excerpt), origin: "original")
    }

    private static func quote(from draft: NoteDraft) -> SelectedQuote {
        SelectedQuote(anchor: draft.anchor, text: draft.quote, origin: draft.quoteOrigin,
                      variant: draft.quoteVariant, translationOffset: draft.quoteOffset)
    }

    private var currentQuote: SelectedQuote? {
        let anchor = session.currentAnchor ?? session.chapter.passages.first { !$0.text.isEmpty }.map {
            ReadingAnchor(chapterID: session.chapter.id, passageID: $0.id)
        }
        return anchor.flatMap { Self.originalQuote(in: session, at: $0) }
    }

    private var drafts: [NoteDraft] {
        session.state.drafts.values.filter { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.id < $1.id }
    }
    private var savedNotes: [ReaderNote] { accountNotes?.notes ?? session.state.notes }
    private var accountNotesAreCached: Bool { accountNotes?.isCached == true }

    private var filteredNotes: [ReaderNote] {
        savedNotes.filter { matches(body: $0.body, quote: $0.quote, anchor: $0.anchor) }
            .sorted { ($0.modifiedAt, $0.id.uuidString) > ($1.modifiedAt, $1.id.uuidString) }
    }

    private var filteredDrafts: [NoteDraft] {
        drafts.filter { matches(body: $0.body, quote: $0.quote, anchor: $0.anchor) }
    }

    private var chaptersWithNotes: [BookChapter] {
        let ids = Set(savedNotes.map(\.anchor.chapterID) + drafts.map(\.anchor.chapterID))
        return session.book.chapters.filter { ids.contains($0.id) }
    }

    var body: some View {
        Group {
            if let request {
                DesktopNoteEditor(quote: request.quote, session: session, submissionID: request.id,
                                  chapterTitle: chapterTitle(request.quote.anchor), palette: palette) {
                    guard self.request?.id == request.id else { return }
                    accountNotes = nil
                    self.request = nil
                    refreshID = UUID()
                    selection.noteID = session.state.notes.contains(where: { $0.id == request.id }) ? request.id : nil
                }
                .id(request.id)
            } else if browsingReflections, let store = library.reflections {
                DesktopReflectionBrowser(library: library, store: store, palette: palette, session: session,
                                         close: { browsingReflections = false })
            } else if let openedNote = selection.noteID, let note = savedNotes.first(where: { $0.id == openedNote }) {
                noteDetail(note)
            } else {
                records
            }
        }
        .task(id: refreshID) { await refreshAccountNotes() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(palette.ink)
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Text("Notebook").font(bookFont(25, weight: .medium))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        if let currentQuote { edit(currentQuote) }
                    } label: {
                        Label("New Note", systemImage: "plus")
                    }
                    .buttonStyle(DesktopActionStyle(palette: palette))
                    .disabled(currentQuote == nil)
                    .help("Add Note at Current Passage")
                    .accessibilityIdentifier("mac-reader-add-note")
                }
                Text(verbatim: session.book.title)
                    .font(.callout).foregroundStyle(palette.muted).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("My Reflections", systemImage: "text.book.closed") { browsingReflections = true }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("mac-notebook-reflections")
                if !savedNotes.isEmpty || !drafts.isEmpty || selection.isFiltering {
                    searchAndFilters
                }
                if accountUnavailable || accountNotesAreCached {
                    HStack {
                        Text(accountNotesAreCached ? "Showing previously synced account notes." : "Account notes are temporarily unavailable.")
                            .font(.caption).foregroundStyle(palette.muted)
                        Button("Retry") { refreshID = UUID() }.disabled(loadingAccount)
                    }
                }
            }
            .padding(18)
            Rectangle().fill(palette.line).frame(height: 1)
                .accessibilityHidden(true)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if session.book.cloud != nil { notebookSources }
                    if !filteredDrafts.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            sectionTitle(Text("Drafts on This Mac"))
                            ForEach(filteredDrafts, id: \.id) { draft in
                                recordRow(draft.body, quote: draft.quote, origin: draft.quoteOrigin, caption: chapterTitle(draft.anchor), date: nil) {
                                    edit(Self.quote(from: draft))
                                }
                            }
                        }
                    }
                    if !filteredNotes.isEmpty {
                        if selection.groupByChapter && selection.chapterID == nil {
                            let groups = Dictionary(grouping: filteredNotes, by: \.anchor.chapterID)
                            ForEach(session.book.chapters.filter { groups[$0.id] != nil }, id: \.id) { chapter in
                                noteGroup(Text(verbatim: session.displayChapterTitle(chapter)), notes: groups[chapter.id] ?? [], showChapter: false)
                            }
                            let knownChapters = Set(session.book.chapters.map(\.id))
                            let unplaced = filteredNotes.filter { !knownChapters.contains($0.anchor.chapterID) }
                            if !unplaced.isEmpty { noteGroup(Text("Saved"), notes: unplaced) }
                        } else {
                            noteGroup(Text("Saved"), notes: filteredNotes, showChapter: selection.chapterID == nil)
                        }
                    }
                    if filteredDrafts.isEmpty && filteredNotes.isEmpty && !browsingSources {
                        if loadingAccount {
                            ProgressView("Loading account notes…").controlSize(.small)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(selection.isFiltering ? "No Matching Notes" : "No Reading Notes")
                                    .font(bookFont(19, weight: .medium))
                                if selection.isFiltering {
                                    Button("Clear Filters") { selection.query = ""; selection.chapterID = nil }
                                        .buttonStyle(.borderless).foregroundStyle(palette.accent)
                                } else {
                                    Text("Start with a thought about the current passage.")
                                        .font(.callout).foregroundStyle(palette.muted)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
    }

    private var notebookSources: some View {
        DisclosureGroup("Highlights and AI Annotations", isExpanded: $browsingSources) {
            if sourceFailed {
                Text("Saved excerpts are unavailable. Reopen this section to retry.")
                    .font(.caption).foregroundStyle(palette.muted)
            } else if let sources {
                if sources.isEmpty {
                    Text("No Saved Excerpts").font(.caption).foregroundStyle(palette.muted)
                }
                ForEach(sources) { note in
                    if let target = DesktopReflectionTarget.notebookSource(note, in: session.book) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note.kind == "annotation" ? "AI Annotation" : "Highlight")
                                .font(.caption.weight(.medium)).foregroundStyle(palette.muted)
                            Text(verbatim: target.mutation.excerpt ?? "").font(bookFont(15)).lineLimit(4)
                            Button("Worth Revisiting", systemImage: "bookmark") { onReflect(target) }
                                .buttonStyle(.link)
                            Divider()
                        }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: browsingSources) {
            guard browsingSources, let store = library.reflections else { return }
            sources = nil
            sourceFailed = false
            do {
                let notes = try await store.notebookSources(in: session.book)
                guard !Task.isCancelled, store === library.reflections else { return }
                sources = notes
            } catch { if !Task.isCancelled { sourceFailed = true } }
        }
    }

    private var searchAndFilters: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
                TextField("Search Notes", text: $selection.query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search Notes")
                    .accessibilityIdentifier("mac-reader-search-notes")
                if !selection.query.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") { selection.query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(palette.muted)
                }
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(palette.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Menu {
                    Picker("Filter by Chapter", selection: $selection.chapterID) {
                        Text("All Chapters").tag(nil as String?)
                        ForEach(chaptersWithNotes, id: \.id) { chapter in
                            Text(verbatim: session.displayChapterTitle(chapter)).tag(Optional(chapter.id))
                        }
                    }
                } label: {
                    Label {
                        if let chapter = session.book.chapters.first(where: { $0.id == selection.chapterID }) {
                            Text(verbatim: session.displayChapterTitle(chapter)).lineLimit(1)
                        } else {
                            Text("All Chapters")
                        }
                    } icon: {
                        Image(systemName: "line.3.horizontal.decrease")
                    }
                }
                .accessibilityLabel("Filter by Chapter")

                Spacer(minLength: 0)
                Menu {
                    Picker("Arrange Notes", selection: $selection.groupByChapter) {
                        Text("Most Recent").tag(false)
                        Text("By Chapter").tag(true)
                    }
                } label: {
                    Label("Arrange Notes", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                }
                .help("Arrange Notes")
            }
            .menuStyle(.borderlessButton)
            .foregroundStyle(palette.muted)
            .font(.caption.weight(.medium))
        }
    }

    private func matches(body: String, quote: String, anchor: ReadingAnchor) -> Bool {
        selection.matches(body: body, quote: quote, chapter: chapterTitle(anchor), chapterID: anchor.chapterID)
    }

    private func noteGroup(_ title: Text, notes: [ReaderNote], showChapter: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionTitle(title)
            ForEach(notes) { note in
                recordRow(note.body, quote: note.quote, origin: note.quoteOrigin, caption: showChapter ? chapterTitle(note.anchor) : nil, date: note.modifiedAt) {
                    selection.noteID = note.id
                }
            }
        }
    }

    private func recordRow(_ body: String, quote: String, origin: String?, caption: String?, date: Date?, action: @escaping () -> Void) -> some View {
        let hit = ReadingJournal.searchHit(in: body, quote: quote, query: selection.query)
        let document = MarkdownDocument(source: body)
        let rendered = document.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = (rendered.isEmpty ? body : rendered).split(whereSeparator: \.isNewline)
        let summary = lines.dropFirst().joined(separator: " ")
        return Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    if let hit {
                        if hit.isQuote {
                            Label(origin == "translation" ? "Quoted Translation" : "Source Quotation",
                                  systemImage: "quote.opening")
                                .font(.caption).foregroundStyle(palette.accent)
                        }
                        matchedText(hit).font(bookFont(15)).lineLimit(3).foregroundStyle(palette.ink)
                    } else {
                        Text(verbatim: String(lines.first ?? ""))
                            .font(bookFont(15, weight: .semibold))
                            .lineLimit(summary.isEmpty ? 2 : 1)
                            .foregroundStyle(palette.ink)
                        if !summary.isEmpty {
                            Text(verbatim: summary).font(.callout).lineLimit(1).foregroundStyle(palette.muted)
                        }
                    }
                    HStack(spacing: 6) {
                        if let caption { Text(verbatim: caption).lineLimit(1) }
                        Spacer(minLength: 0)
                        if let date { Text(date, format: .dateTime.month(.abbreviated).day()).fixedSize() }
                    }
                    .font(.caption).foregroundStyle(palette.muted)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.muted)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 10)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(DesktopNoteRowStyle(palette: palette))
    }

    private func matchedText(_ hit: ReadingJournal.SearchHit) -> Text {
        var match = AttributedString(hit.excerpt.match)
        match.backgroundColor = palette.accent.opacity(0.16)
        return Text(AttributedString(hit.excerpt.before) + match + AttributedString(hit.excerpt.after))
    }

    private func noteDetail(_ note: ReaderNote) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                backButton(palette: palette) { selection.noteID = nil }
                Spacer()
                Button("Copy Markdown", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note.body, forType: .string)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .foregroundStyle(palette.muted).help("Copy Markdown")
                Button("Quote in AI Chat", systemImage: "bubble.left") { onQuoteInChat(note) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .foregroundStyle(palette.accent).help("Quote in AI Chat")
            }
            .padding(18)
            Rectangle().fill(palette.line).frame(height: 1)
                .accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(note.modifiedAt, format: .dateTime.year().month(.wide).day())
                        .font(.caption).foregroundStyle(palette.muted)
                    DesktopNoteMarkdown(source: note.body, palette: palette)
                    Button("Worth Revisiting", systemImage: "bookmark") { onReflect(.note(note, in: session.book)) }
                        .buttonStyle(.borderless).foregroundStyle(palette.accent)
                    if let status = accountNotes?.syncStatus[note.id] {
                        let waiting = status == .pending
                        Label(waiting ? "Saved on This Mac · Waiting to Sync" : "Saved on This Mac · Sync Unconfirmed",
                              systemImage: waiting ? "icloud.and.arrow.up" : "exclamationmark.icloud")
                            .font(.caption).foregroundStyle(palette.muted)
                    }
                    if !note.quote.isEmpty {
                        DesktopNoteSource(excerpt: note.quote, translated: note.quoteOrigin == "translation",
                                          chapterTitle: chapterTitle(note.anchor), palette: palette)
                    }
                    if chapterTitle(note.anchor) != nil {
                        Button("Return to Passage", systemImage: "arrow.turn.down.right") { onJump(note) }
                            .buttonStyle(.borderless).foregroundStyle(palette.accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
        }
    }

    private func edit(_ quote: SelectedQuote) {
        session.protectOpeningPosition()
        request = DesktopNotesRequest(quote: quote)
    }

    private func sectionTitle(_ title: Text) -> some View {
        title.font(.caption.weight(.semibold)).foregroundStyle(palette.muted)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 4)
    }

    private func refreshAccountNotes() async {
        guard session.book.cloud != nil else { return }
        loadingAccount = true
        accountUnavailable = false
        do {
            let received = try await loadAccountNotes()
            guard !Task.isCancelled else { return }
            accountNotes = received
            accountUnavailable = received?.availability == .unavailable
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            accountNotes = nil
            accountUnavailable = true
        }
        loadingAccount = false
    }

    private func chapterTitle(_ anchor: ReadingAnchor) -> String? {
        session.book.chapters.first { $0.id == anchor.chapterID }.map { session.displayChapterTitle($0) }
    }
}

private struct DesktopNoteRowStyle: ButtonStyle {
    let palette: ReadingPalette
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(palette.ink.opacity(configuration.isPressed ? 0.10 : hovered ? 0.065 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.line).frame(height: 1).padding(.horizontal, 10)
                    .accessibilityHidden(true)
            }
            .onHover { hovered = $0 }
    }
}

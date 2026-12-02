import LeafhourCore
import SwiftUI

struct DesktopNotesRequest: Identifiable {
    let quote: SelectedQuote?
    let id = UUID()
}

struct DesktopReadingNotes: View {
    let session: ReaderSession
    let loadAccountNotes: () async throws -> ReadingNotesPreview?
    let onJump: (ReadingAnchor) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SelectedQuote?
    @State private var accountNotes: ReadingNotesPreview?
    @State private var loadingAccount = false
    @State private var accountUnavailable = false
    @State private var refreshID = UUID()

    init(session: ReaderSession, initialQuote: SelectedQuote?, loadAccountNotes: @escaping () async throws -> ReadingNotesPreview?,
         onJump: @escaping (ReadingAnchor) -> Void) {
        self.session = session
        self.loadAccountNotes = loadAccountNotes
        self.onJump = onJump
        _editing = State(initialValue: initialQuote)
    }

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

    var body: some View {
        Group {
            if let editing {
                DesktopNoteEditor(quote: editing, session: session) {
                    accountNotes = nil
                    self.editing = nil
                }
                    .id(editing.id)
            } else {
                records.task(id: refreshID) { await refreshAccountNotes() }
            }
        }
        .frame(width: 520, height: 465)
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Reading Notes").font(.title2.weight(.semibold))
                Spacer()
                Button("Add Note at Current Passage") {
                    if let currentQuote {
                        session.protectOpeningPosition()
                        editing = currentQuote
                    }
                }.disabled(currentQuote == nil)
            }
            if accountUnavailable || accountNotesAreCached {
                HStack {
                    Text(accountNotesAreCached ? "Showing previously synced account notes." : "Account notes are temporarily unavailable.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Retry") { refreshID = UUID() }.disabled(loadingAccount)
                }
            }
            if drafts.isEmpty && savedNotes.isEmpty {
                Group {
                    if loadingAccount {
                        ProgressView("Loading account notes…")
                    } else if !accountUnavailable {
                        ContentUnavailableView("No Reading Notes", systemImage: "note.text")
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if !drafts.isEmpty {
                            sectionTitle("Drafts on This Mac")
                            ForEach(drafts, id: \.id) { draft in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(draft.body).lineLimit(2)
                                    Button("Continue Draft") {
                                        session.protectOpeningPosition()
                                        editing = Self.quote(from: draft)
                                    }
                                }
                            }
                        }
                        if !savedNotes.isEmpty {
                            sectionTitle("Saved")
                            ForEach(savedNotes.sorted { $0.modifiedAt > $1.modifiedAt }) { note in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(note.body).textSelection(.enabled)
                                    if let status = accountNotes?.syncStatus[note.id] {
                                        let waiting = status == .pending
                                        Label(waiting ? String(localized: "Saved on This Mac · Waiting to Sync")
                                              : String(localized: "Saved on This Mac · Sync Unconfirmed"),
                                              systemImage: waiting ? "icloud.and.arrow.up" : "exclamationmark.icloud")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if !note.quote.isEmpty {
                                        Text(note.quoteOrigin == "translation" ? "Quoted Translation" : "Source Quotation")
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text(note.quote)
                                            .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                                            .textSelection(.enabled)
                                    }
                                    if let location = location(note.anchor) {
                                        Button {
                                            onJump(note.anchor)
                                            dismiss()
                                        } label: { Label(location, systemImage: "arrow.turn.down.right") }
                                        .buttonStyle(.borderless)
                                        .accessibilityHint("Return to passage")
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Divider()
        }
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

    private func location(_ anchor: ReadingAnchor) -> String? {
        guard let chapter = session.book.chapters.first(where: { $0.id == anchor.chapterID }),
              let index = chapter.passages.firstIndex(where: { $0.id == anchor.passageID }) else { return nil }
        return "\(session.displayChapterTitle(chapter)) · Paragraph \(index + 1)"
    }
}

private struct DesktopNoteEditor: View {
    let quote: SelectedQuote
    let session: ReaderSession
    let finished: () -> Void
    @State private var text = ""
    @State private var submissionID = UUID()
    @State private var pending = false
    @FocusState private var focused: Bool

    private var noteSaved: Bool { session.isNotePersisted(id: submissionID, body: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reading Note").font(.title2.weight(.semibold))
            Text(quote.origin == "translation" ? "Quoted Translation" : "Original Passage")
                .font(.caption).foregroundStyle(.secondary)
            ViewThatFits(in: .vertical) {
                excerpt.fixedSize(horizontal: false, vertical: true)
                ScrollView { excerpt }.frame(height: 86)
            }.frame(maxHeight: 86, alignment: .topLeading)
            Divider()
            Text("Your Note").font(.callout.weight(.medium))
            TextEditor(text: Binding(get: { text }, set: {
                text = $0
                session.draft(quote, text: $0)
            }))
            .font(.body)
            .accessibilityLabel("Your Note")
            .focused($focused)
            .disabled(pending)
            .padding(5)
            .background(.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary) }
            if pending {
                Text("Saving…").font(.caption).foregroundStyle(.secondary)
            } else if session.saveError != nil {
                Text("Your note couldn’t be saved. Try again before closing.")
                    .font(.caption).foregroundStyle(.red)
            } else if session.book.cloud != nil, text.utf16.count > 2000 {
                Text("This note exceeds the cloud limit of 2,000 characters and will stay on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(noteSaved ? "Done" : "Keep Draft") { submit(saveNote: false) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save Note") { submit(saveNote: true) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.disabled(pending)
        }
        .padding(24)
        .interactiveDismissDisabled(true)
        .onAppear {
            session.noteEditorID = submissionID
            text = session.state.drafts[quote.id]?.body ?? ""
        }
        .task {
            await Task.yield()
            focused = true
        }
        .onDisappear {
            if session.noteEditorID == submissionID { session.noteEditorID = nil }
        }
    }

    private var excerpt: some View {
        Text(quote.text).font(.callout).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func submit(saveNote: Bool) {
        guard !pending else { return }
        pending = true
        Task {
            let saved: Bool
            if saveNote {
                saved = await session.saveNote(quote, text: text, id: submissionID, clientPlatform: nil)
            } else {
                if !text.isEmpty || session.state.drafts[quote.id] != nil {
                    session.keepNoteDraft(quote, text: text, submissionID: submissionID)
                }
                saved = true
            }
            let receipt = await session.flush()
            pending = false
            if saved && session.isCurrent(receipt) { finished() }
        }
    }
}

import LeafhourCore
import SwiftUI

struct DesktopNoteEditor: View {
    let quote: SelectedQuote
    let session: ReaderSession
    let submissionID: UUID
    let chapterTitle: String?
    let palette: ReadingPalette
    let finished: () -> Void
    @State private var text = ""
    @State private var pending = false
    @State private var preview = false
    @FocusState private var focused: Bool

    private var noteSaved: Bool { session.isNotePersisted(id: submissionID, body: text) }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            backButton(palette: palette) { submit(saveNote: false) }
                .keyboardShortcut(.cancelAction).disabled(pending)
            Text("New Note")
                .font(bookFont(25, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            DesktopNoteSource(excerpt: quote.text, origin: quote.origin,
                              chapterTitle: chapterTitle, palette: palette)
            writingSurface
            feedback
            HStack {
                Spacer()
                Button("Save Note") { submit(saveNote: true) }
                    .buttonStyle(DesktopActionStyle(palette: palette))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!hasText || pending)
            }
        }
        .padding(18)
        .onAppear {
            session.noteEditorID = submissionID
            text = session.state.drafts[quote.id]?.body ?? ""
        }
        .task {
            await Task.yield()
            if !Task.isCancelled { focused = true }
        }
        .onDisappear {
            if session.noteEditorID == submissionID { session.noteEditorID = nil }
        }
    }

    private var writingSurface: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Note View", selection: $preview) {
                    Text("Write").tag(false)
                    Text("Preview").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .disabled(pending)
                Spacer()
                Text("Markdown").font(.caption).foregroundStyle(palette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true)

            if preview {
                ScrollView {
                    Group {
                        if hasText { DesktopNoteMarkdown(source: text, palette: palette) }
                        else { Text("Nothing to Preview Yet").foregroundStyle(palette.muted) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(13)
                }
            } else {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("What did this passage make you think about?")
                            .font(.system(size: 14)).foregroundStyle(palette.muted)
                            .padding(.top, 11).padding(.horizontal, 14)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    TextEditor(text: Binding(get: { text }, set: {
                        text = $0
                        session.draft(quote, text: $0)
                    }))
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(palette.ink)
                    .tint(palette.accent)
                    .padding(.horizontal, 9).padding(.vertical, 8)
                    .accessibilityLabel("Your Note")
                    .accessibilityIdentifier("mac-reader-note-editor")
                    .focused($focused)
                    .disabled(pending)
                }
            }
        }
        .frame(minHeight: 110, maxHeight: .infinity)
        .background(palette.paper, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focused && !preview ? palette.accent : palette.muted.opacity(0.42),
                              lineWidth: focused && !preview ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .onChange(of: preview) { _, showingPreview in
            if !showingPreview { focused = true }
        }
    }

    @ViewBuilder private var feedback: some View {
        if pending {
            Text("Saving…").font(.caption).foregroundStyle(palette.muted)
        } else if session.saveError != nil {
            Text("Your note couldn’t be saved. Try again before closing.").font(.caption).foregroundStyle(.red)
        } else if session.book.cloud != nil, text.utf16.count > 2000 {
            Text("This note exceeds the cloud limit of 2,000 characters and will stay on this Mac.")
                .font(.caption).foregroundStyle(palette.muted)
        } else if hasText && !noteSaved {
            Label("Draft on This Mac", systemImage: "pencil")
                .font(.caption).foregroundStyle(palette.muted)
        }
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

func backButton(palette: ReadingPalette, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Label("Notebook", systemImage: "chevron.left")
            .font(.system(size: 12, weight: .medium))
    }
    .buttonStyle(.borderless)
    .foregroundStyle(palette.accent)
    .accessibilityHint("Back to Notes")
}

struct DesktopNoteSource: View {
    let excerpt: String
    let origin: String?

    static func attribution(_ origin: String?) -> LocalizedStringKey {
        switch origin {
        case "translation": "Quoted Translation"
        case "original": "Source Quotation"
        default: "Excerpt"
        }
    }

    let chapterTitle: String?
    let palette: ReadingPalette
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "quote.opening")
                    Text(Self.attribution(origin)).fontWeight(.semibold)
                    if let chapterTitle {
                        Text(verbatim: chapterTitle).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(.caption)
                .foregroundStyle(palette.accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Collapse Quotation" : "Expand Quotation")

            if expanded {
                ViewThatFits(in: .vertical) {
                    sourceText.fixedSize(horizontal: false, vertical: true)
                    ScrollView { sourceText }.frame(height: 112)
                }
                .frame(maxHeight: 112, alignment: .topLeading)
            } else {
                sourceText.lineLimit(2)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(palette.accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 8))
    }

    private var sourceText: some View {
        Text(verbatim: excerpt)
            .font(bookFont(13)).lineSpacing(2)
            .foregroundStyle(palette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

struct DesktopNoteMarkdown: View {
    let source: String
    let palette: ReadingPalette

    var body: some View {
        Text(rendered)
            .foregroundStyle(palette.ink)
            .tint(palette.accent)
            .lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var rendered: AttributedString {
        let document = MarkdownDocument(source: source)
        if document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return AttributedString(source)
        }
        var output = AttributedString(document.text)
        for run in document.runs {
            guard let range = Range(run.range, in: document.text),
                  let start = AttributedString.Index(range.lowerBound, within: output),
                  let end = AttributedString.Index(range.upperBound, within: output) else { continue }
            let style = run.style
            let size: CGFloat = style.heading == 0 ? 15 : max(16, 23 - CGFloat(style.heading) * 2)
            var font: Font = style.code ? .system(size: 13, design: .monospaced)
                : bookFont(size, weight: style.bold ? .semibold : .regular)
            if style.italic || style.quoteDepth > 0 { font = font.italic() }
            output[start..<end].font = font
            if style.quoteDepth > 0 { output[start..<end].foregroundColor = palette.muted }
            if style.code { output[start..<end].backgroundColor = palette.ink.opacity(0.07) }
            if style.strikethrough { output[start..<end].strikethroughStyle = .single }
            if let link = style.link.flatMap(URL.init(string:)) {
                output[start..<end].link = link
            }
        }
        let trailingBreaks = output.characters.reversed().prefix(while: \.isNewline).count
        output.characters.removeLast(trailingBreaks)
        return output
    }
}

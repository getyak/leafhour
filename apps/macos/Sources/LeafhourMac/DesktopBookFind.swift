import LeafhourCore
import SwiftUI

struct DesktopBookFind: View {
    let book: LocalBook
    @Binding var query: String
    let select: (ReadingAnchor) -> Void
    @FocusState private var focused: Bool
    @State private var result: (query: String, matches: [BookSearchResult]?)?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Find in original text", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit {
                    if result?.query == term, let first = result?.matches?.first {
                        select(first.anchor)
                    }
                }
                .padding(12)
            if !term.isEmpty {
                Divider()
                searchResults
            }
        }
        .frame(width: 380)
        .onAppear { focused = true }
        .task(id: term) { await search() }
    }

    @ViewBuilder private var searchResults: some View {
        if let result, result.query == term {
            if let matches = result.matches {
                if matches.isEmpty {
                    Text("No matching passages").foregroundStyle(.secondary).padding(14)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(matches) { hit in
                                Button { select(hit.anchor) } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(book.chapters[hit.chapterIndex].title)
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        Text(emphasized(hit.excerpt)).font(.callout)
                                            .lineLimit(3)
                                    }
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider().padding(.horizontal, 12)
                            }
                        }
                    }
                    .frame(height: min(CGFloat(matches.count) * 68, 340))
                }
            } else {
                Text("Couldn’t search this book.").foregroundStyle(.secondary).padding(14)
            }
        } else {
            ProgressView().controlSize(.small).accessibilityLabel("Searching book").padding(14)
        }
    }

    private func emphasized(_ excerpt: SearchExcerpt) -> AttributedString {
        var match = AttributedString(excerpt.match)
        match.font = .callout.bold()
        return AttributedString(excerpt.before) + match + AttributedString(excerpt.after)
    }

    @MainActor private func search() async {
        let captured = term
        guard !captured.isEmpty else { result = nil; return }
        do {
            try await Task.sleep(for: .milliseconds(150))
            let matches = try await BookSearch.matches(in: book.chapters, query: captured, markdown: book.rendersMarkdown)
            guard !Task.isCancelled, term == captured else { return }
            result = (captured, matches)
        } catch {
            guard !Task.isCancelled, term == captured else { return }
            result = (captured, nil)
        }
    }
}

import AppKit
import LeafhourCore
import SwiftUI

struct DesktopFindResults {
    let query: String
    let matches: [BookSearchResult]?
    private(set) var index = 0

    init(query: String, matches: [BookSearchResult]?) {
        self.query = query
        self.matches = matches
    }

    var selected: BookSearchResult? {
        guard let matches, matches.indices.contains(index) else { return nil }
        return matches[index]
    }

    mutating func move(forward: Bool) {
        guard let count = matches?.count, count > 1 else { return }
        index = (index + (forward ? 1 : count - 1)) % count
    }
}

struct DesktopBookFind: View {
    let book: LocalBook
    @Binding var query: String
    let select: (ReadingAnchor) -> Void
    @FocusState private var focused: Bool
    @State private var result: DesktopFindResults?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField("Find in original text", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                        guard press.modifiers.isDisjoint(with: [.shift, .command, .control, .option]),
                              let editor = NSApp.keyWindow?.firstResponder as? NSTextView, !editor.hasMarkedText(),
                              result?.query == term, result?.selected != nil else { return .ignored }
                        result?.move(forward: press.key == .downArrow)
                        return .handled
                    }
                    .onSubmit {
                        if result?.query == term, let hit = result?.selected { select(hit.anchor) }
                    }
                if let result, result.query == term, let matches = result.matches, !matches.isEmpty {
                    Text("\(result.index + 1) of \(matches.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    ControlGroup {
                        Button("Previous Match", systemImage: "chevron.up") { self.result?.move(forward: false) }
                            .keyboardShortcut("g", modifiers: [.command, .shift])
                            .help("Previous Match")
                        Button("Next Match", systemImage: "chevron.down") { self.result?.move(forward: true) }
                            .keyboardShortcut("g", modifiers: .command)
                            .help("Next Match")
                    }
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .disabled(matches.count == 1)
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
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(matches.indices, id: \.self) { index in
                                    matchRow(matches[index], selected: index == result.index)
                                        .id(index)
                                }
                            }
                            .padding(6)
                        }
                        .onChange(of: result.index) { _, index in proxy.scrollTo(index) }
                    }
                    .id(result.query)
                    .frame(height: min(CGFloat(matches.count) * 84 + 12, 340))
                }
            } else {
                Text("Couldn’t search this book.").foregroundStyle(.secondary).padding(14)
            }
        } else {
            ProgressView().controlSize(.small).accessibilityLabel("Searching book").padding(14)
        }
    }

    private func matchRow(_ hit: BookSearchResult, selected: Bool) -> some View {
        Button { select(hit.anchor) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(book.chapters[hit.chapterIndex].title)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(emphasized(hit.excerpt)).font(.callout).lineSpacing(2).lineLimit(3)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.tint.opacity(selected ? 0.12 : 0), in: .rect(cornerRadius: 6))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(.tint).frame(width: 2, height: 18).accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
            result = DesktopFindResults(query: captured, matches: matches)
        } catch {
            guard !Task.isCancelled, term == captured else { return }
            result = DesktopFindResults(query: captured, matches: nil)
        }
    }
}

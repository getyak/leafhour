import Foundation
import LeafhourCore

/// Only an explicit capture creates a draft. Keep the excerpt separate from
/// the empty writing field, even for an answer without a verified quotation.
struct ReflectionSource: Identifiable {
    let mutation: ReflectionMutation
    let localOnly: Bool
    var item: ReadingReflection?
    var answer: String?
    var id: String { mutation.id }

    init(mutation: ReflectionMutation, localOnly: Bool, item: ReadingReflection? = nil, answer: String? = nil) {
        self.mutation = mutation
        self.localOnly = localOnly
        self.item = item
        self.answer = answer
    }

    init(book: LocalBook, selection: SelectedQuote, highlightID: String? = nil) {
        let identity = book.cloud
        let layer = selection.origin == "translation" ? selection.variant ?? "translation" : "original"
        let excerpt = ReflectionMutation.excerpt(selection.text)
        let original = selection.sourceText.flatMap(ReflectionMutation.excerpt)
        self.init(mutation: .create(bookId: identity?.bookID ?? book.id, contentVersion: identity?.contentVersion ?? book.sourceVersion,
            passageId: selection.anchor.passageID, sourceKind: highlightID == nil ? "passage" : "highlight",
            sourceId: highlightID ?? selection.id, excerpt: excerpt, sourceLayer: layer,
            quote: original == excerpt ? nil : original, text: ""), localOnly: identity == nil)
    }

    init(book: LocalBook, note: ReaderNote) {
        let identity = book.cloud
        let layer = note.quoteOrigin == "translation" ? note.quoteVariant ?? "translation" : note.quoteOrigin
        self.init(mutation: .create(bookId: identity?.bookID ?? book.id, contentVersion: identity?.contentVersion ?? book.sourceVersion,
            passageId: note.anchor.passageID, sourceKind: "comment", sourceId: note.id.uuidString.lowercased(),
            excerpt: ReflectionMutation.excerpt(note.body), sourceLayer: layer,
            quote: ReflectionMutation.excerpt(note.quote), text: ""), localOnly: identity == nil)
    }

    init?(note: ReadingJournal.Note, books: [LocalBook]) {
        guard !note.isDraft, let version = note.contentVersion else { return nil }
        let local = note.deviceLocal ? books.first(where: { $0.id == note.bookID && $0.sourceVersion == version }) : nil
        let identity = local?.cloud
        let raw = String(note.id.dropFirst(note.bookID.count + note.kind.count + 2))
        let sourceID = UUID(uuidString: raw)?.uuidString.lowercased() ?? raw
        let kind = note.kind == "note" ? "comment" : note.kind
        let layer = note.quoteAttribution == "作者原文" ? "original" : note.quoteAttribution == "译文引用" ? "translation" : nil
        let excerpt = ReflectionMutation.excerpt(note.text) ?? ReflectionMutation.excerpt(note.quote)
        self.init(mutation: .create(bookId: identity?.bookID ?? note.bookID, contentVersion: identity?.contentVersion ?? version,
            passageId: note.passageID, sourceKind: kind, sourceId: sourceID, excerpt: excerpt,
            question: kind == "question" ? excerpt : nil, sourceLayer: layer,
            quote: note.quote == excerpt ? nil : ReflectionMutation.excerpt(note.quote), text: ""),
            localOnly: note.deviceLocal && identity == nil)
    }

    init?(turn: ReaderConversationTurn, book: LocalBook?, remote: CloudShelfBook?) {
        guard turn.status == "completed", let text = turn.answer, let excerpt = ReflectionMutation.excerpt(text),
              let id = book?.cloud?.bookID ?? book?.id ?? remote?.id,
              let version = turn.contentVersion ?? book?.cloud?.contentVersion ?? book?.sourceVersion ?? remote?.contentVersion else { return nil }
        let reference = turn.sourceRefs?.compactMap(ChatAnswerSource.init).first { ref in
            guard ref.matches(bookID: id, version: version) else { return false }
            if let book, (book.cloud?.contentVersion ?? book.sourceVersion) == version,
               book.chapters.contains(where: { $0.id == ref.requestedAnchor?.chapterID && !$0.passages.isEmpty }) {
                return ref.destination(in: book) != nil
            }
            return true
        }
        let selected = turn.quote?.bookId == id && turn.contentVersion == version ? turn.quote?.parts.first : nil
        self.init(mutation: .create(bookId: id, contentVersion: version,
            passageId: reference?.requestedAnchor?.passageID ?? selected?.passageId,
            sourceKind: "answer", sourceId: turn.id, excerpt: excerpt, question: ReflectionMutation.excerpt(turn.question),
            sourceLayer: reference?.layer.rawValue ?? selected?.layer,
            quote: (reference?.quote ?? selected?.text).flatMap(ReflectionMutation.excerpt), text: ""),
            localOnly: book?.cloud == nil && remote == nil, answer: text)
    }

    init(item: ReadingReflection, in snapshot: ReflectionSnapshot) {
        let pending = snapshot.drafts.first { $0.reflectionId == item.id }
        self.init(mutation: pending ?? .append(reflectionId: item.id, text: "", bookId: item.bookId),
                  localOnly: snapshot.isLocal(item.id), item: item)
    }

    func resolved(in snapshot: ReflectionSnapshot) -> ReflectionSource {
        if let item { return Self(item: snapshot.items.first { $0.id == item.id } ?? item, in: snapshot) }
        let m = mutation
        if let match = snapshot.items.first(where: {
            $0.bookId == m.bookId && $0.contentVersion == m.contentVersion && $0.passageId == m.passageId &&
            $0.sourceKind == m.sourceKind && $0.sourceId == m.sourceId && $0.sourceLayer == m.sourceLayer && $0.excerpt == m.excerpt &&
            snapshot.isLocal($0.id) == localOnly
        }) { return Self(item: match, in: snapshot) }
        let draft = snapshot.drafts.first {
            $0.bookId == m.bookId && $0.contentVersion == m.contentVersion && $0.passageId == m.passageId &&
            $0.sourceKind == m.sourceKind && $0.sourceId == m.sourceId && $0.sourceLayer == m.sourceLayer && $0.excerpt == m.excerpt &&
            snapshot.isLocal($0.id) == localOnly
        }
        return Self(mutation: draft ?? m, localOnly: localOnly, answer: answer)
    }
}

extension ReadingReflection {
    func reflectionAnchor(in book: LocalBook, localOnly: Bool) -> (index: Int, anchor: ReadingAnchor)? {
        guard localOnly == (book.cloud == nil), (book.cloud?.bookID ?? book.id) == bookId,
              (book.cloud?.contentVersion ?? book.sourceVersion) == contentVersion,
              let passageId else { return nil }
        let matches = book.chapters.indices.filter { index in book.chapters[index].passages.contains { $0.id == passageId } }
        guard matches.count == 1, let index = matches.first,
              let passage = book.chapters[index].passages.first(where: { $0.id == passageId }) else { return nil }
        let fragment = quote ?? (sourceKind == "passage" || sourceKind == "highlight" ? excerpt : nil)
        let offset = sourceLayer == "original" ? fragment.flatMap { SourceTextOffsets.uniqueScalarOffset(of: $0, in: passage.text) } : nil
        return (index, .init(chapterID: book.chapters[index].id, passageID: passageId, characterOffset: offset ?? 0))
    }
    var hidesSource: Bool { sourceKind == "answer" || sourceKind == "annotation" || origin == "agent" }
    var prompt: String {
        question ?? (hidesSource ? quote : excerpt) ?? reflectionSourceTitle(sourceKind, sourceLayer)
    }
    var personalHistory: [Entry] { history.filter { $0.origin == "user" } }
    func personalExport(title: String) -> String {
        (["# " + title] + personalHistory.map { "## " + $0.createdAt + "\n\n" + $0.text }).joined(separator: "\n\n")
    }
}

func reflectionSourceTitle(_ kind: String?, _ layer: String?) -> String {
    switch kind {
    case "answer": L("AI 回答")
    case "annotation": L("AI 批注")
    case "question": L("提问")
    case "comment", "note": L("笔记")
    default:
        switch layer {
        case "literal": L("直译")
        case "interpretive": L("意译")
        case "translation": L("译文引用")
        case "original": L("作者原文")
        default: L("摘录")
        }
    }
}

@MainActor
extension LibraryModel {
    func reflectionTitle(_ bookID: String) -> String {
        if let local = books.first(where: { $0.id == bookID || $0.cloud?.bookID == bookID }) { return local.title }
        let catalog = cloudBooks + (accountShelf?.archivedBooks ?? [])
        return catalog.first(where: { $0.id == bookID })?.title ?? bookID
    }

}

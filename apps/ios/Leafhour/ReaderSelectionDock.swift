import SwiftUI
import UIKit
import LeafhourCore

/// A drop is a shortcut for the current native selection, not imported context.
enum ReaderSelectionDrop {
    static func accepts(_ items: [String], quote: SelectedQuote) -> Bool {
        items.count == 1 && !quote.text.isEmpty && items[0] == quote.text
    }
}

struct ReaderAIButton: View {
    @Environment(\.locale) private var interfaceLocale
    var paper: Color
    var quote: SelectedQuote?
    var onOpen: () -> Void
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let _ = interfaceLocale
        Button(action: onOpen) {
            VStack(spacing: 2) {
                Image(systemName: targeted ? "quote.bubble.fill" : "sparkles")
                    .font(.system(size: quote == nil ? 21 : 18, weight: .medium))
                if quote != nil { Text(L("AI 引用")).font(.caption2).fixedSize(horizontal: true, vertical: false) }
            }.frame(minWidth: quote == nil ? 48 : 64, minHeight: 48)
                .background(.primary.opacity(targeted ? 0.12 : 0), in: Capsule())
                .modifier(ReaderGlassSurface(paper: paper, cornerRadius: 24)).contentShape(Capsule())
        }.buttonStyle(.plain)
            .scaleEffect(targeted && !reduceMotion ? 1.08 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: targeted)
            .sensoryFeedback(.selection, trigger: targeted)
            .accessibilityLabel(quote == nil ? L("与 AI 聊这本书") : L("AI 引用"))
            .accessibilityHint(quote == nil ? L("打开这本书的聊天") : L("引用选文打开聊天，再输入问题；也可拖动选文引用"))
            .accessibilityIdentifier("reader-ai")
            .dropDestination(for: String.self) { items, _ in
                guard let quote, ReaderSelectionDrop.accepts(items, quote: quote) else { return false }
                onOpen(); return true
            } isTargeted: { targeted = $0 && quote != nil }
    }
}

struct ReaderSelectionDock: View {
    @Environment(\.locale) private var interfaceLocale
    let quote: SelectedQuote
    let paper: Color
    let onAI: () -> Void
    let onNote: () -> Void
    var onReflect: (() -> Void)? = nil
    var onSave: (() -> Void)? = nil
    var saveInProgress = false
    var isSaved = false
    let onTranslate: () -> Void
    let onShare: () -> Void
    let onClear: () -> Void
    var onMultiple: (() -> Void)? = nil
    var showsTranslation = true
    var quickAI: AnyView? = nil
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let _ = interfaceLocale
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "text.quote").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(quote.origin == "translation" ? L("选中的译文") : L("选中的原文"))
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(quote.text).font(.footnote).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .draggable(quote.text)
                .accessibilityElement(children: .combine)
                .accessibilityLabel((quote.origin == "translation" ? L("选中的译文，") : L("选中的原文，")) + quote.text)
                .accessibilityHint(L("点 AI 引用打开聊天，也可拖动选文引用"))
                .accessibilityIdentifier("reader-selection-drag")
                if let onReflect {
                    action(L("留着再读"), symbol: "bookmark.circle", id: "reader-selection-reflection", action: onReflect)
                }
                if let onMultiple {
                    Button(action: onMultiple) {
                        Label(L("多选"), systemImage: "checklist")
                            .font(.caption.weight(.semibold)).lineLimit(2)
                            .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("多选段落"))
                    .accessibilityIdentifier("reader-selection-multiple")
                } else {
                    Image(systemName: "hand.draw").font(.caption).accessibilityHidden(true)
                }
            }
            .padding(10).modifier(ReaderGlassSurface(paper: paper, cornerRadius: 18, interactive: false))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions(compact: false); Group { if let quickAI { quickAI } else { ReaderAIButton(paper: paper, quote: quote, onOpen: onAI) } } }.fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 10) { actions(compact: true); Group { if let quickAI { quickAI } else { ReaderAIButton(paper: paper, quote: quote, onOpen: onAI) } } }
            }

        }.accessibilityElement(children: .contain).accessibilityIdentifier("reader-selection-dock").onChange(of: quote) { _, _ in copied = false }
    }
    private func actions(compact: Bool) -> some View {
        HStack(spacing: 0) {
            action(copied ? L("已复制") : L("复制"), symbol: copied ? "checkmark" : "doc.on.doc", id: "reader-selection-copy") { UIPasteboard.general.string = quote.text; copied = true }
            if let onSave {
                action(isSaved ? L("原句已保存") : L("保存原句"), symbol: isSaved ? "bookmark.fill" : "bookmark",
                       id: "reader-selection-save", action: onSave).disabled(saveInProgress || isSaved)
            }
            if compact {
                Menu(L("更多选文操作"), systemImage: "ellipsis") {
                    Button(L("记笔记"), systemImage: "square.and.pencil", action: onNote)
                    if showsTranslation { Button(L("翻译此段"), systemImage: "character.book.closed", action: onTranslate) }
                    Button(L("分享摘录"), systemImage: "square.and.arrow.up", action: onShare)
                }.labelStyle(.iconOnly).font(.system(size: typeSize.isAccessibilitySize ? 26 : 20)).frame(minWidth: 44, minHeight: 44)
            } else {
                action(L("记笔记"), symbol: "square.and.pencil", id: "reader-selection-note", action: onNote)
                if showsTranslation { action(L("翻译此段"), symbol: "character.book.closed", id: "reader-selection-translate", action: onTranslate) }
                action(L("分享摘录"), symbol: "square.and.arrow.up", id: "reader-selection-share", action: onShare)
            }
            action(L("取消选择"), symbol: "xmark", id: "reader-selection-clear", action: onClear)
        }.padding(3).modifier(ReaderGlassSurface(paper: paper))
    }
    private func action(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: typeSize.isAccessibilitySize ? 26 : 20)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(id)
    }
}

/// Each item keeps its own source anchor. Joining text is only a presentation
/// step for copying or sharing, never a single attributed passage.
struct ReaderParagraphBatch: Equatable {
    private(set) var quotes: [SelectedQuote] = []
    var text: String { quotes.map(\.text).joined(separator: "\n\n") }
    var primary: SelectedQuote? { quotes.first }

    mutating func toggle(_ quote: SelectedQuote, in book: LocalBook) {
        if let index = quotes.firstIndex(where: { Self.sameParagraph($0, quote) }) {
            quotes.remove(at: index)
        } else {
            quotes.append(quote)
            func order(_ item: SelectedQuote) -> (Int, Int, Int, Int, Int) {
                let anchor = item.anchor
                let chapter = book.chapters.firstIndex { $0.id == anchor.chapterID }
                let passage = chapter.flatMap { book.chapters[$0].passages.firstIndex { $0.id == anchor.passageID } }
                return (chapter ?? Int.max, passage ?? Int.max, item.origin == "translation" ? 1 : 0,
                        anchor.characterOffset, item.translationOffset ?? 0)
            }
            quotes = quotes.map { ($0, order($0)) }.sorted { $0.1 < $1.1 }.map { $0.0 }
        }
    }

    func chatParts(in book: LocalBook) -> [ReaderChatQuotePart]? {
        guard let chapterID = primary?.anchor.chapterID,
              let chapter = book.chapters.first(where: { $0.id == chapterID }),
              quotes.allSatisfy({ $0.anchor.chapterID == chapterID }),
              Set(quotes.map(\.anchor.passageID)).count == quotes.count else { return nil }

        var parts: [ReaderChatQuotePart] = []
        for quote in quotes {
            guard let passage = chapter.passages.first(where: { $0.id == quote.anchor.passageID }),
                  let part = ReaderChatQuotePart(quote, in: passage.text) else { return nil }
            parts.append(part)
        }
        return parts
    }

    static func sameParagraph(_ lhs: SelectedQuote, _ rhs: SelectedQuote) -> Bool {
        lhs.anchor.chapterID == rhs.anchor.chapterID && lhs.anchor.passageID == rhs.anchor.passageID
            && lhs.origin == rhs.origin && lhs.variant == rhs.variant
            && (lhs.anchor.pageY == nil && rhs.anchor.pageY == nil || lhs.anchor.characterOffset == rhs.anchor.characterOffset)
    }
}

struct ReaderParagraphDock: View {
    @Environment(\.locale) private var interfaceLocale
    let batch: ReaderParagraphBatch
    let paper: Color
    let onTurn: ((ReaderPageDirection) -> Void)?
    let onShare: () -> Void
    let onAI: () -> Void
    var onSave: (() -> Void)? = nil
    var saveInProgress = false
    var isSaved = false
    let onDone: () -> Void
    @State private var copied = false

    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("已选 \(batch.quotes.count) 段"))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .accessibilityIdentifier("reader-paragraph-count")
                    Text(L("点按段落可增减，翻页后继续选"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let onTurn {
                    nav(title: L("上一页"), symbol: "chevron.left", id: "reader-paragraph-previous") { onTurn(.previous) }
                    nav(title: L("下一页"), symbol: "chevron.right", id: "reader-paragraph-next") { onTurn(.next) }
                }
                Button(action: onDone) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("结束选段"))
                .accessibilityIdentifier("reader-paragraph-done")
            }
            Divider().opacity(0.6)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { actions(compact: false) }.fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 4) { actions(compact: true) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .modifier(ReaderGlassSurface(paper: paper, cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader-paragraph-dock")
        .onChange(of: batch) { _, _ in copied = false }
        .sensoryFeedback(.selection, trigger: batch.quotes.count)
    }

    private func nav(title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(id)
    }

    @ViewBuilder private func actions(compact: Bool) -> some View {
        action(copied ? L("已复制") : L("复制"), symbol: copied ? "checkmark" : "doc.on.doc", id: "reader-paragraph-copy", compact: compact) {
            UIPasteboard.general.string = batch.text
            copied = true
        }
        if let onSave {
            action(isSaved ? L("原句已保存") : L("保存原句"), symbol: isSaved ? "bookmark.fill" : "bookmark",
                   id: "reader-paragraph-save", compact: compact, perform: onSave).disabled(saveInProgress || isSaved)
        }
        action(L("分享摘录"), symbol: "square.and.arrow.up", id: "reader-paragraph-share", compact: compact, perform: onShare)
        action(L("AI 引用"), symbol: "sparkles", id: "reader-paragraph-ai", compact: compact, perform: onAI)
    }

    private func action(_ title: String, symbol: String, id: String, compact: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Group {
                if compact { Image(systemName: symbol).font(.body) }
                else { Label(title, systemImage: symbol).font(.subheadline.weight(.medium)) }
            }
            .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(batch.quotes.isEmpty).accessibilityLabel(title).accessibilityIdentifier(id)
    }
}

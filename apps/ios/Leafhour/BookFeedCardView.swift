import SwiftUI
import LeafhourCore

struct BookFeedPalette {
    let ink: Color
    let secondary: Color
    let accent: Color
    let inset: Color
    let line: Color

    static func surface(_ theme: BookFeedCard.Theme, scheme: ColorScheme) -> Color {
        switch theme {
        case .forest: Color(red: 0.08, green: 0.19, blue: 0.16)
        case .ink: Color(red: 0.15, green: 0.16, blue: 0.27)
        case .sand:
            scheme == .dark ? Color(red: 0.23, green: 0.18, blue: 0.13) : Color(red: 0.96, green: 0.90, blue: 0.79)
        case .paper:
            scheme == .dark ? Color(red: 0.14, green: 0.16, blue: 0.14) : Color(red: 0.91, green: 0.94, blue: 0.89)
        }
    }

    init(theme: BookFeedCard.Theme, scheme: ColorScheme) {
        switch theme {
        case .forest:
            ink = Color(white: 0.97)
            secondary = Color(red: 0.79, green: 0.86, blue: 0.81)
            accent = Color(red: 0.76, green: 0.94, blue: 0.71)
        case .ink:
            ink = Color(white: 0.98)
            secondary = Color(red: 0.83, green: 0.83, blue: 0.91)
            accent = Color(red: 0.86, green: 0.84, blue: 1)
        case .sand:
            ink = .primary
            secondary = scheme == .dark ? Color(red: 0.88, green: 0.81, blue: 0.72) : Color(red: 0.36, green: 0.29, blue: 0.23)
            accent = scheme == .dark ? Color(red: 1, green: 0.79, blue: 0.57) : Color(red: 0.44, green: 0.24, blue: 0.10)
        case .paper:
            ink = .primary
            secondary = scheme == .dark ? Color(red: 0.75, green: 0.82, blue: 0.76) : Color(red: 0.30, green: 0.36, blue: 0.31)
            accent = .leafInk
        }
        inset = accent.opacity(0.10)
        line = accent.opacity(0.26)
    }
}

struct BookFeedCardView: View {
    let card: BookFeedCard
    let language: InterfaceLanguage
    let choice: Int?
    let agentAvailable: Bool
    let isVisibleCard: Bool
    let play: BookFeedPlay?
    let onMove: (BookFeedPlay.Move) -> Void
    let onCancelPlay: () -> Void
    let onRestartPlay: () -> Void
    let onPrivacy: () -> Void
    let expanded: Bool
    let saved: Bool
    let related: BookFeedCard?
    let onExpand: () -> Void
    let onSave: () -> Void
    let onSource: () -> Void
    let onJump: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var sceneValueSize = 47.0

    private var colors: BookFeedPalette { BookFeedPalette(theme: card.theme, scheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(card.topic(language))
                .font(.caption.weight(.semibold))
                .foregroundStyle(colors.accent)
            Text(card.title(language))
                .font(BookFeedType.heading(language))
                .foregroundStyle(colors.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("book-feed-card-\(card.id)")
            Text(card.summary(language)).font(.body)
                .lineSpacing(4).foregroundStyle(colors.secondary)

            VStack(alignment: .leading, spacing: 8) {
                if let play {
                    BookFeedPlayView(cardID: card.id, language: language, colors: colors, play: play, isVisibleCard: isVisibleCard,
                                     submit: onMove, cancel: onCancelPlay, restart: onRestartPlay, privacy: onPrivacy)
                }
                if play?.pending == nil && play?.beat == nil {
                    Text(agentAvailable && play == nil ? copy("选一步，Agent 即兴接招", "Make a move. The Agent plays it out.")
                         : copy("编辑示例", "Editorial example"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(colors.secondary)
                    interaction
                }
            }
            .padding(.top, 4)
            .sensoryFeedback(.selection, trigger: choice)
            .sensoryFeedback(.selection, trigger: play?.beat?.step)

            actions

            if expanded { interpretation }
        }
        .padding(.horizontal, 20).padding(.vertical, 21)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var interaction: some View {
        switch card.form {
        case .timeline(let first, let second):
            timeline([first, second])
        case .comparison(let first, let second):
            comparison([first, second])
        case .choice(let first, let second):
            options([first, second])
        case .reflection(let examples):
            options(examples)
        }
    }

    private func timeline(_ examples: [BookFeedCard.Example]) -> some View {
        let index = choice ?? 0
        let selected = examples[index]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                if let value = selected.value {
                    Text(value(language)).font(.system(size: sceneValueSize, weight: .medium, design: .serif))
                        .foregroundStyle(colors.ink)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 2)
                Image(systemName: selected.symbol).font(.system(.largeTitle, weight: .light))
                    .frame(minWidth: 48, minHeight: 48)
                    .foregroundStyle(colors.accent).accessibilityHidden(true)
            }
            feedback(selected, index: index)
                .frame(minHeight: typeSize.isAccessibilitySize ? nil : 46, alignment: .topLeading)
            adaptiveChoices {
                ForEach(examples.indices, id: \.self) { option(examples[$0], index: $0, selected: index, compact: true) }
            }
        }
        .padding(14).background(colors.inset, in: .rect(cornerRadius: 20))
    }

    private func comparison(_ examples: [BookFeedCard.Example]) -> some View {
        let index = choice ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            adaptiveChoices {
                ForEach(examples.indices, id: \.self) { option(examples[$0], index: $0, selected: index, compact: false) }
            }
            feedback(examples[index], index: index)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.inset, in: .rect(cornerRadius: 12))
        }
    }

    private func options(_ examples: [BookFeedCard.Example]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(examples.indices, id: \.self) { index in
                option(examples[index], index: index, selected: choice, compact: false)
            }
            if let choice {
                feedback(examples[choice], index: choice)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.inset, in: .rect(cornerRadius: 12))
            }
        }
    }

    private func adaptiveChoices<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout { content() }
    }

    private func option(_ example: BookFeedCard.Example, index: Int, selected: Int?, compact: Bool) -> some View {
        let active = selected == index
        return Button {
            onMove(.init(index: index, title: example.title(language)))
        } label: {
            HStack(spacing: 7) {
                Image(systemName: compact ? (active ? "circle.inset.filled" : "circle") : example.symbol)
                    .foregroundStyle(active ? colors.accent : colors.secondary)
                    .accessibilityHidden(true)
                Text(example.title(language)).font(.subheadline.weight(active ? .semibold : .medium))
                    .foregroundStyle(colors.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(active ? colors.inset : Color.clear, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(active ? colors.accent.opacity(0.8) : colors.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("book-feed-option-\(card.id)-\(index)")
    }

    private func feedback(_ example: BookFeedCard.Example, index: Int) -> some View {
        Text(example.result(language)).font(.subheadline)
            .foregroundStyle(colors.secondary)
            .lineSpacing(3).contentTransition(.opacity)
            .accessibilityIdentifier("book-feed-feedback-\(card.id)-\(index)")
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 13) {
                interpretationButton
                sourceButton
                Spacer(minLength: 0)
                saveButton
            }
            VStack(alignment: .leading, spacing: 1) {
                interpretationButton
                sourceButton
                saveButton
            }
        }
        .foregroundStyle(colors.accent)
        .buttonStyle(.plain)
    }

    private var interpretationButton: some View {
        Button(action: onExpand) {
            Label(expanded ? copy("收起解读", "Hide interpretation") : copy("解读", "Interpretation"),
                  systemImage: expanded ? "chevron.up" : "chevron.down")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("book-feed-deep-\(card.id)")
    }

    private var sourceButton: some View {
        Button(action: onSource) {
            Label(copy("原文", "Source"), systemImage: "text.book.closed")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("book-feed-source-\(card.id)")
    }

    private var saveButton: some View {
        Button(action: onSave) {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(saved ? copy("取消收藏", "Remove save") : copy("收藏思想", "Save idea"))
            .accessibilityIdentifier("book-feed-save-\(card.id)")
    }

    private var interpretation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(colors.line).frame(height: 1)
            Text(card.explanation(language)).font(.body).foregroundStyle(colors.ink).lineSpacing(4)
                .accessibilityIdentifier("book-feed-interpretation-\(card.id)")
            Text(card.distinction(language)).font(.subheadline).foregroundStyle(colors.secondary).lineSpacing(3)
            if let related {
                Button {
                    onJump(related.id)
                } label: {
                    Label(related.title(language), systemImage: "arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                }.buttonStyle(.plain).foregroundStyle(colors.accent)
            }
            if let url = URL(string: BookFeedEditorial.authorEssay) {
                Link(copy("卡斯对这本书的阐释", "Carse's essay about the book"), destination: url)
                    .font(.footnote).foregroundStyle(colors.accent).frame(minHeight: 44)
            }
        }
    }

    private func copy(_ chinese: String, _ english: String) -> String { BookFeedText(chinese, english)(language) }
}

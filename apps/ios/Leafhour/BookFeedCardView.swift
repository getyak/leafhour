import SwiftUI
import LeafhourCore

struct BookFeedPalette {
    let ink = Color.primary
    let secondary = Color.secondary
    let accent = Color.leafInk
    let line = Color.primary.opacity(0.17)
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
    let interacting: Bool
    let onInteraction: () -> Void
    let onSource: () -> Void
    let onListen: (() -> Void)?
    let onJump: (String) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var sceneValueSize = 32.0

    private let colors = BookFeedPalette()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text(card.topic(language)).tracking(1.6).font(.caption)
                Spacer()
                Text(BookFeedEditorial.sourceLabel(language)).font(.system(.caption, design: .serif))
            }.foregroundStyle(colors.accent)
            Text(card.title(language))
                .font(BookFeedType.heading(language))
                .foregroundStyle(colors.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("book-feed-card-\(card.id)")
            Text(card.summary(language))
                .font(BookFeedType.prose(language)).lineSpacing(8).foregroundStyle(colors.ink)
                .fixedSize(horizontal: false, vertical: true)

            if expanded { interpretation }
            Spacer(minLength: 4)
            Button(action: onInteraction) {
                HStack {
                    Text(interacting ? copy("收起情境", "Close exercise") : copy("试一试", "Try an exercise"))
                    Spacer()
                    Image(systemName: interacting ? "minus" : "plus").font(.caption)
                }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(colors.secondary)
            .accessibilityIdentifier("book-feed-exercise-\(card.id)")
            if interacting {
                if let play {
                    BookFeedPlayView(cardID: card.id, language: language, colors: colors, play: play, isVisibleCard: isVisibleCard,
                                     submit: onMove, cancel: onCancelPlay, restart: onRestartPlay, privacy: onPrivacy)
                }
                if play?.pending == nil && play?.beat == nil {
                    Text(agentAvailable && play == nil ? copy("选择后由 AI 续写", "AI continues after your choice")
                         : copy("编辑示例", "Editorial example"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(colors.secondary)
                    interaction
                }
            }
            Divider()
            actions
        }
        .padding(.horizontal, 23).padding(.top, 26).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .sensoryFeedback(.selection, trigger: choice)
        .sensoryFeedback(.selection, trigger: play?.beat?.step)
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
        .padding(.vertical, 6)
    }

    private func comparison(_ examples: [BookFeedCard.Example]) -> some View {
        let index = choice ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            adaptiveChoices {
                ForEach(examples.indices, id: \.self) { option(examples[$0], index: $0, selected: index, compact: false) }
            }
            feedback(examples[index], index: index)
                .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func options(_ examples: [BookFeedCard.Example]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(examples.indices, id: \.self) { index in
                option(examples[index], index: index, selected: choice, compact: false)
            }
            if let choice {
                feedback(examples[choice], index: choice)
                    .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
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
            .overlay(alignment: .bottom) { Rectangle().fill(active ? colors.accent : colors.line).frame(height: 0.5) }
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
                listenButton
                Spacer(minLength: 0)
                saveButton
            }
            VStack(alignment: .leading, spacing: 1) {
                interpretationButton
                sourceButton
                listenButton
                saveButton
            }
        }
        .foregroundStyle(colors.accent)
        .buttonStyle(.plain)
    }

    private var interpretationButton: some View {
        Button(action: onExpand) {
            Text(expanded ? copy("收起解读", "Hide notes") : copy("解读", "Notes"))
                .font(.subheadline).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("book-feed-deep-\(card.id)")
    }

    private var sourceButton: some View {
        Button(action: onSource) {
            Text(copy("原文", "Source")).font(.subheadline.weight(.medium))
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("book-feed-source-\(card.id)")
    }

    @ViewBuilder private var listenButton: some View {
        if let onListen {
            Button(action: onListen) {
                Text(copy("听这段", "Listen")).font(.subheadline)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("book-feed-listen-\(card.id)")
        }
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
            Text(card.explanation(language)).font(BookFeedType.prose(language)).foregroundStyle(colors.ink).lineSpacing(7)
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

import AppKit
import LeafhourCore
import SwiftUI

struct DesktopReadingSettings: View {
    private enum Tab: CaseIterable {
        case paper, typography, translation, layout, comparison

        var title: LocalizedStringKey {
            switch self {
            case .layout: "Layout"
            case .comparison: "Compare"
            case .typography: "Text"
            case .paper: "Paper"
            case .translation: "Translation"
            }
        }
    }

    let session: ReaderSession
    var selectMode: (ReaderViewMode) -> Void
    var selectTarget: (ReadingLanguage) -> Void
    var selectLayout: (ReaderParallelLayout) -> Void
    @Binding var options: DesktopReadingOptions
    var columnsFit: Bool
    var translationProblem: String?
    @Environment(\.colorScheme) private var systemAppearance
    @Environment(\.locale) private var interfaceLocale
    @State private var tab = Tab.paper
    @State private var previewRevealed = false
    private var preferences: ReaderPreferences { session.state.preferences }
    private var paper: DesktopPaper { DesktopPaper(theme: preferences.theme) }
    private var palette: ReadingPalette { ReadingPalette(theme: preferences.theme, appearance: systemAppearance) }
    private var systemPaperAppearance: ColorScheme {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Reading Appearance").font(bookFont(22, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            if options.mode == .pages && preferences.viewMode != .parallel {
                choices("Page layout", selection: Binding(get: { options.effectiveFacing(preferences) },
                                                         set: { options.facing = $0 })) {
                    Text("Automatic").tag(DesktopReadingOptions.Facing.auto)
                    Text("Single page").tag(DesktopReadingOptions.Facing.single)
                    Text("Facing pages").tag(DesktopReadingOptions.Facing.double)
                }
                .accessibilityIdentifier("mac-reading-layout")
                if options.effectiveFacing(preferences) == .double && !columnsFit {
                    Text("Widen the reading area to show two pages.").font(.caption).foregroundStyle(palette.muted)
                }
            } else {
                choices("Reading Layout", selection: Binding(get: { preferences.parallelLayout }, set: selectLayout)) {
                    Text("Single Column").tag(ReaderParallelLayout.stack)
                    Text("Two Columns").tag(ReaderParallelLayout.columns)
                }
                .accessibilityIdentifier("mac-reading-layout")
                if preferences.parallelLayout == .columns && !columnsFit {
                    Text("Widen the reading area to show two columns.")
                        .font(.caption).foregroundStyle(palette.muted)
                }
            }
            Picker("Reading Appearance", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            Group {
                switch tab {
                case .layout: layoutOptions
                case .comparison: comparisonOptions
                case .typography: typography
                case .paper: papers
                case .translation: translation
                }
            }
            .frame(minHeight: 218, alignment: .topLeading)
        }
        .padding(18)
        .frame(width: 386)
        .fixedSize(horizontal: false, vertical: true)
        .tint(palette.accent)
    }

    private var layoutOptions: some View {
        VStack(alignment: .leading, spacing: 13) {
            choices("Reading mode", selection: $options.mode) {
                Text("Scroll").tag(DesktopReadingOptions.Mode.scroll)
                Text("Pages").tag(DesktopReadingOptions.Mode.pages)
                Text("Focus").tag(DesktopReadingOptions.Mode.focus)
            }
            .accessibilityIdentifier("mac-reading-mode")
            if options.mode == .pages {
                choices("Page transition", selection: $options.motion) {
                    Text("Page curl").tag(DesktopReadingOptions.Motion.paper)
                    Text("Slide").tag(DesktopReadingOptions.Motion.slide)
                    Text("Fade").tag(DesktopReadingOptions.Motion.fade)
                    Text("None").tag(DesktopReadingOptions.Motion.instant)
                }
                Text("Press Space, swipe sideways or click a margin.").font(.caption).foregroundStyle(palette.muted)
            } else if options.mode == .focus {
                Text("Use ↑ ↓ for paragraphs and ← → for sentences.").font(.caption).foregroundStyle(palette.muted)
            }
            slider("Reading width (%)", value: $options.width, range: 75...145, identifier: "mac-reading-width")
            Toggle("Immersive reading", isOn: $options.immersive)
            if options.immersive {
                Text("Move the pointer to the top to show the toolbar.").font(.caption).foregroundStyle(palette.muted)
            }
            Toggle("Compact player", isOn: $options.miniPlayer)
        }
    }

    private var comparisonOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Original column width").font(.caption)
                Spacer()
                Text(options.sourceShare / 100, format: .percent).monospacedDigit()
                Button("Equal columns") { options.sourceShare = 50 }.controlSize(.small)
            }
            Slider(value: $options.sourceShare, in: 30...70, step: 1) { Text("Original column width") }
                .labelsHidden().controlSize(.small).accessibilityIdentifier("mac-column-width")
            Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    slider("Original size (%)", value: $options.sourceScale, range: 80...130, identifier: "mac-original-size")
                    slider("Translation size (%)", value: $options.translationScale, range: 80...130, identifier: "mac-translation-size")
                }
                GridRow {
                    slider("Original ink (%)", value: $options.sourceInk, range: 65...100, identifier: "mac-original-ink")
                    slider("Translation ink (%)", value: $options.translationInk, range: 65...100, identifier: "mac-translation-ink")
                }
            }
            if preferences.viewMode != .parallel || preferences.parallelLayout != .columns {
                Text("Column widths apply to parallel text in two columns.").font(.caption).foregroundStyle(palette.muted)
            }
            Toggle("Highlight matching sentences", isOn: $options.linkSentences)
            Text("Hold Option over a paragraph to preview its saved translation.").font(.caption).foregroundStyle(palette.muted)
        }
    }

    private var typography: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                ForEach([ReaderFontStyle.serif, .kai, .sans, .rounded], id: \.self) { font in
                    let selected = preferences.fontStyle == font
                    Button { update(\.fontStyle, to: font) } label: {
                        VStack(spacing: 4) {
                            Text(verbatim: "Aa")
                                .font(Font(desktopReadingFont(font, size: 20)))
                                .accessibilityHidden(true)
                            Text(fontTitle(font)).font(.caption)
                        }
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background {
                            RoundedRectangle(cornerRadius: 9)
                                .fill(palette.accent.opacity(selected ? 0.11 : 0.035))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(selected ? palette.accent : Color.primary.opacity(0.12), lineWidth: selected ? 1.5 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("mac-reading-font-" + font.rawValue)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Typeface")
            slider("Text Size", value: field(\.fontSize), range: 15...39, identifier: "mac-reading-font-size")
            slider("Line Spacing", value: field(\.lineSpacing), range: 3...18, identifier: "mac-reading-line-spacing")
        }
    }

    private var papers: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach([DesktopPaper.system, .paper, .warm, .sage, .mist, .sand, .rose, .dusk, .night], id: \.self) { choice in
                let selected = choice == paper
                let sample = ReadingPalette(theme: choice.rawValue, appearance: systemPaperAppearance)
                Button { update(\.theme, to: choice.rawValue) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Text(verbatim: "Aa").font(Font(desktopReadingFont(preferences.fontStyle, size: 23)))
                            Spacer(minLength: 0)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle.lefthalf.filled")
                                .font(.system(size: 11))
                                .foregroundStyle(sample.accent)
                                .opacity(selected || choice == .system ? 1 : 0)
                        }
                        .frame(height: 25)
                        .accessibilityHidden(true)
                        Text(choice.title).font(.system(size: 11, weight: selected ? .semibold : .regular))
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(sample.ink)
                    .background(sample.paper, in: .rect(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(selected ? sample.accent : sample.line, lineWidth: selected ? 1.5 : 1)
                    }
                    .contentShape(.rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("mac-reading-paper-" + choice.rawValue)
            }
        }
    }

    private var translation: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Language View").font(.system(size: 12, weight: .medium))
                    if let translationProblem {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(palette.muted)
                            .help(translationProblem)
                            .accessibilityLabel(translationProblem)
                    }
                }
                HStack(spacing: 2) {
                    languageMode(.source, title: "Original", icon: "text.alignleft")
                    languageMode(.parallel, title: "Parallel", icon: "rectangle.split.1x2")
                    languageMode(.translation, title: "Translation", icon: "character.book.closed")
                }
                .padding(2)
                .background(palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            }
            if preferences.viewMode != .source {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Translate to").font(.system(size: 12, weight: .medium)).accessibilityHidden(true)
                        Picker("Translate to", selection: Binding(get: { session.translationSettings.targetLanguage }, set: selectTarget)) {
                            let source = session.translationSettings.resolvedSource(detected: session.detectedSourceLanguage)
                            ForEach(ReadingLanguage.translationTargets.filter { $0 != source }, id: \.self) { language in
                                Text(verbatim: language.displayName(in: interfaceLocale)).tag(language)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu)
                        .accessibilityIdentifier("mac-translation-target")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    choices("Translation Style", selection: field(\.translationVariant)) {
                        Text("Literal").tag(ReaderTranslationVariant.literal)
                        Text("Interpretive").tag(ReaderTranslationVariant.interpretive)
                    }
                    .accessibilityIdentifier("mac-translation-variant")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if preferences.viewMode == .parallel {
                choices("Reading Order", selection: field(\.parallelOrder)) {
                    Text("Original First").tag(ReaderParallelOrder.sourceFirst)
                    Text("Translation First").tag(ReaderParallelOrder.translationFirst)
                }
                .accessibilityIdentifier("mac-parallel-order")
                stylePicker
                parallelPreview
            }
            if preferences.viewMode != .source {
                Text("AI translations are drafts. Passages without a translation show the original.")
                    .font(.caption).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if preferences.viewMode == .translation {
                Text("Secondary-click a passage to check the original.")
                    .font(.caption).foregroundStyle(palette.muted)
            }
        }
    }

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Parallel Style").font(.system(size: 12, weight: .medium))
            HStack(spacing: 5) {
                ForEach(ReaderParallelStyle.allCases, id: \.self) { style in
                    let selected = style == preferences.parallelStyle
                    Button { update(\.parallelStyle, to: style); previewRevealed = false } label: {
                        VStack(spacing: 5) {
                            Image(systemName: style.desktopIcon).font(.system(size: 14))
                                .accessibilityHidden(true)
                            Text(style.desktopTitle).font(.system(size: 10, weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selected ? palette.accent : palette.ink)
                        .background(palette.accent.opacity(selected ? 0.11 : 0.035), in: .rect(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? palette.accent : palette.line)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("mac-parallel-style-" + style.rawValue)
                }
            }
        }
    }

    private var parallelPreview: some View {
        let columns = preferences.parallelLayout == .columns
        let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        let style = preferences.parallelStyle
        return layout {
            if preferences.parallelOrder == .sourceFirst { previewSource }
            VStack(alignment: .leading, spacing: 6) {
                if style == .reveal {
                    Button(previewRevealed ? "Hide Translation" : "Reveal Translation") { previewRevealed.toggle() }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(palette.accent)
                }
                if style != .reveal || previewRevealed {
                    Text("The street was still quiet at daybreak.")
                        .font(bookFont(15)).foregroundStyle(style.ink(in: palette))
                        .accessibilityLabel("Translation sample: The street was still quiet at daybreak.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(DesktopTranslationTreatment(style: style, palette: palette))
            if preferences.parallelOrder == .translationFirst { previewSource }
        }
        .padding(12)
        .background(palette.paper, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.line).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Parallel Style Preview")
    }

    private var previewSource: some View {
        Text(verbatim: "At dawn, the street was still quiet.")
            .font(bookFont(15)).foregroundStyle(palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func languageMode(_ mode: ReaderViewMode, title: LocalizedStringKey, icon: String) -> some View {
        let selected = preferences.viewMode == mode
        return Button { selectMode(mode) } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.accent : palette.ink)
                .frame(maxWidth: .infinity, minHeight: 27)
                .background(selected ? palette.panel : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mac-reading-language-" + mode.rawValue)
    }

    private func slider(_ title: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>,
                        identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.muted)
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
                .accessibilityIdentifier(identifier)
        }
    }

    private func choices<Value: Hashable, Content: View>(_ title: LocalizedStringKey, selection: Binding<Value>,
                                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12, weight: .medium)).accessibilityHidden(true)
            Picker(title, selection: selection, content: content)
                .labelsHidden()
                .pickerStyle(.segmented)
        }
    }

    private func fontTitle(_ style: ReaderFontStyle) -> LocalizedStringKey {
        switch style {
        case .serif: "Serif"
        case .kai: "Kai"
        case .sans: "Sans"
        case .rounded: "Rounded"
        }
    }

    private func field<Value>(_ path: WritableKeyPath<ReaderPreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences[keyPath: path] }, set: { update(path, to: $0) })
    }

    private func update<Value>(_ path: WritableKeyPath<ReaderPreferences, Value>, to value: Value) {
        var next = preferences
        next[keyPath: path] = value
        session.changePreferences(next)
    }
}

extension ReaderParallelStyle {
    var desktopTitle: LocalizedStringKey {
        switch self {
        case .plain: "Plain"
        case .muted: "Muted"
        case .quote: "Side Rule"
        case .tint: "Tinted"
        case .reveal: "Reveal"
        }
    }

    var desktopIcon: String {
        switch self {
        case .plain: "text.alignleft"
        case .muted: "circle.lefthalf.filled"
        case .quote: "text.quote"
        case .tint: "rectangle.inset.filled"
        case .reveal: "eye"
        }
    }

    func ink(in palette: ReadingPalette) -> Color {
        self == .muted ? palette.muted : palette.ink
    }
}

struct DesktopTranslationTreatment: ViewModifier {
    let style: ReaderParallelStyle
    let palette: ReadingPalette

    func body(content: Content) -> some View {
        switch style {
        case .quote:
            content.padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(palette.accent.opacity(0.48)).frame(width: 2).allowsHitTesting(false)
                }
        case .tint:
            content.padding(10)
                .background(palette.accent.opacity(0.08), in: .rect(cornerRadius: 7))
        case .plain, .muted, .reveal:
            content
        }
    }
}

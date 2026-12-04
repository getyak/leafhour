import AppKit
import LeafhourCore
import SwiftUI

struct DesktopReadingSettings: View {
    private enum Tab: CaseIterable {
        case paper, typography, reading

        var title: LocalizedStringKey {
            switch self {
            case .typography: "Text"
            case .paper: "Paper"
            case .reading: "Reading"
            }
        }
    }

    let session: ReaderSession
    var selectMode: (ReaderViewMode) -> Void
    var translationProblem: String?
    var floatingPlayer: Binding<Bool>?
    @Environment(\.colorScheme) private var systemAppearance
    @State private var tab = Tab.paper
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
            Picker("Reading Appearance", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            Group {
                switch tab {
                case .typography: typography
                case .paper: papers
                case .reading: reading
                }
            }
            .frame(minHeight: 218, alignment: .topLeading)
        }
        .padding(18)
        .frame(width: 350)
        .tint(palette.accent)
    }

    private var typography: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                ForEach([ReaderFontStyle.serif, .kai, .sans, .rounded], id: \.self) { font in
                    let selected = preferences.fontStyle == font
                    Button { update(\.fontStyle, to: font) } label: {
                        VStack(spacing: 4) {
                            Text(verbatim: "Aa 永")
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

    private var reading: some View {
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
                choices("Translation Style", selection: field(\.translationVariant)) {
                    Text("Literal").tag(ReaderTranslationVariant.literal)
                    Text("Interpretive").tag(ReaderTranslationVariant.interpretive)
                }
            }
            if preferences.viewMode == .parallel {
                choices("Reading Order", selection: field(\.parallelOrder)) {
                    Text("Original First").tag(ReaderParallelOrder.sourceFirst)
                    Text("Translation First").tag(ReaderParallelOrder.translationFirst)
                }
            }
            if let floatingPlayer {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    Toggle("Floating Listening Player", isOn: floatingPlayer)
                        .toggleStyle(.switch)
                        .font(.system(size: 12, weight: .medium))
                        .accessibilityIdentifier("mac-reading-floating-player")
                    Text("Show the player when you return to the library or switch apps.")
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                }
            }
        }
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

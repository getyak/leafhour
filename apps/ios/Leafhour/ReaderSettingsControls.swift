import SwiftUI
import LeafhourCore

struct ReaderBookLanguageChoices: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    var onValidityChange: (Bool) -> Void = { _ in }
    private var source: ReadingLanguage? { session.translationSettings.resolvedSource(detected: session.detectedSourceLanguage) }
    var body: some View {
        let _ = interfaceLocale
        Section(L("翻译成")) {
            Picker(L("目标语言"), selection: Binding(get: { session.translationSettings.targetLanguage }, set: { language in
                var settings = session.translationSettings; settings.targetLanguage = language
                session.changeTranslationSettings(settings)
            })) {
                ForEach(ReadingLanguage.translationTargets.filter { $0 != source }, id: \.self) { language in
                    Text(verbatim: language.displayName(in: InterfaceLanguage.current().locale)).tag(language)
                }
            }.accessibilityIdentifier("reader-target-language")
            if source == nil {
                Text(L("暂时无法识别原文语言，仍可阅读已有译文。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            session.changeTranslationSettings(session.translationSettings.forReading(detected: session.detectedSourceLanguage))
            onValidityChange(session.translationSettings.isValid(detected: session.detectedSourceLanguage))
        }
        .onChange(of: session.translationSettings) { _, settings in
            onValidityChange(settings.isValid(detected: session.detectedSourceLanguage))
        }
    }
}

/// Chooses how to display the original and its translations.
struct TranslationDisplayChoices: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    var onModeSelected: (ReaderViewMode) -> Void = { _ in }
    private var preferences: Binding<ReaderPreferences> { Binding(get: { session.state.preferences }, set: { session.changePreferences($0) }) }
    var body: some View {
        let _ = interfaceLocale
        Section(L("怎么读")) {
            HStack(spacing: 4) {
                modeChoice(.source, title: L("原文"))
                modeChoice(.translation, title: L("译文"))
                modeChoice(.parallel, title: L("对照"))
            }.accessibilityElement(children: .contain).accessibilityIdentifier("reader-content-mode")
        }
        if session.state.preferences.viewMode != .source {
            Section {
                if session.state.preferences.viewMode == .parallel {
                    Picker(L("顺序"), selection: preferences.parallelOrder) {
                        Text(L("原文在前")).tag(ReaderParallelOrder.sourceFirst)
                        Text(L("译文在前")).tag(ReaderParallelOrder.translationFirst)
                    }.pickerStyle(.segmented).accessibilityIdentifier("reader-parallel-order")
                }
                Picker(L("译法"), selection: preferences.translationVariant) {
                    Text(L("直译")).tag(ReaderTranslationVariant.literal)
                    Text(L("意译")).tag(ReaderTranslationVariant.interpretive)
                }.accessibilityIdentifier("reader-page-translation-variant")
                if session.state.preferences.viewMode == .parallel {
                    DisclosureGroup {
                        VStack(alignment: .leading) {
                            Text(L("原文字号"))
                            Slider(value: preferences.parallelSourceScale, in: 0.8...1.2, step: 0.05)
                                .accessibilityLabel(L("对照原文字号")).accessibilityIdentifier("reader-parallel-source-scale")
                        }
                        VStack(alignment: .leading) {
                            Text(L("原文深浅"))
                            Slider(value: preferences.parallelSourceOpacity, in: 0.7...1, step: 0.05)
                                .accessibilityLabel(L("对照原文深浅")).accessibilityIdentifier("reader-parallel-source-opacity")
                        }
                        VStack(alignment: .leading) {
                            Text(L("段间距"))
                            Slider(value: preferences.parallelSpacing, in: 8...40, step: 2)
                                .accessibilityLabel(L("对照段间距")).accessibilityIdentifier("reader-parallel-spacing")
                        }
                    } label: { Label(L("对照排版"), systemImage: "textformat") }
                }
            } footer: {
                Text(L("AI 译文为草稿，缺译处显示原文。"))
            }
        }
    }
    private func modeChoice(_ mode: ReaderViewMode, title: String) -> some View {
        let selected = session.state.preferences.viewMode == mode
        return Button {
            var value = session.state.preferences; value.viewMode = mode; session.changePreferences(value)
            onModeSelected(mode)
        } label: {
            Text(title).frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("reader-content-mode-" + mode.rawValue)
    }

}

struct ReaderThemeChoices: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    var body: some View {
        let _ = interfaceLocale
        ReaderPaperChoices(preferences: Binding(get: { session.state.preferences }, set: { session.changePreferences($0) }))
    }
}

struct ReaderTranslationPreparation: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    @Bindable var reading: ReaderReadingContent
    var body: some View {
        let _ = interfaceLocale
        Section {
            if session.followingTranslationEnabled || reading.running {
                Text(reading.status ?? L("随读翻译已开启")).font(.subheadline)
                Button(L("停止随读翻译"), systemImage: "stop.circle") { reading.stopFollowing(session) }.frame(minHeight: 44)
            } else {
                Button(L("设置随读翻译"), systemImage: "character.book.closed") { reading.requestFollowingPreparation?() }
                    .frame(minHeight: 44).disabled(reading.requestFollowingPreparation == nil)
                    .accessibilityIdentifier("reader-follow-translation-settings")
            }
            if let error = reading.error { Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
        } header: { Text(L("AI 译文")) } footer: {
            Text(L("只翻译当前页及紧邻的最多两段。离开阅读时暂停，回到书页时继续。"))
        }
    }
}

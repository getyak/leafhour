import SwiftUI
import LeafhourCore

struct ReaderPageTranslationPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    @Bindable var reading: ReaderReadingContent
    let cloud: CloudLibraryClient?
    let library: OfflineLibrary?
    @Environment(\.dismiss) private var dismiss
    private var source: ReadingLanguage? {
        session.translationSettings.resolvedSource(detected: session.detectedSourceLanguage)
    }
    private var availableTargets: [ReadingLanguage] {
        ReadingLanguage.translationTargets.filter { $0 != source }
    }
    private var canTranslate: Bool {
        source != nil && session.book.cloud != nil && cloud != nil && library != nil
            && !session.packageVerificationPending && session.packageVerificationError == nil
    }

    var body: some View {
        let _ = interfaceLocale
        Form {
            if canTranslate {
                Section {
                    HStack(spacing: 10) {
                        ForEach(availableTargets.filter { $0 == .zh || $0 == .en }, id: \.self) { language in
                            Button { startTranslation(to: language) } label: {
                                Label(language.title, systemImage: "character.bubble")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("reader-translate-to-" + language.rawValue)
                        }
                    }
                    Menu(L("其他语言"), systemImage: "ellipsis") {
                        ForEach(availableTargets.filter { $0 != .zh && $0 != .en }, id: \.self) { language in
                            Button(language.title) { startTranslation(to: language) }
                        }
                    }.accessibilityIdentifier("reader-target-language")
                } header: {
                    Text(L("翻译成"))
                } footer: {
                    Text(L("选好语言即开始随读翻译，翻页时继续。每次最多 12 段，覆盖当前页和紧邻的最多两段，每段最多 1 阅读点。"))
                }
            } else {
                ReaderBookLanguageChoices(session: session)
            }
            TranslationDisplayChoices(session: session, onModeSelected: selectMode)
            if let error = reading.error {
                Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("reader-page-translation-error")
            }
        }.navigationTitle(L("阅读翻译"))
            .onAppear { reading.offerFirstPassage = false }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { reading.stopFollowing(); dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel(L("返回阅读")).accessibilityIdentifier("reader-follow-translation-close")
                }
                if reading.isFollowing || reading.running {
                    ToolbarItem(placement: .primaryAction) {
                        Button(L("停止翻译"), systemImage: "stop.circle") { reading.stopFollowing(); dismiss() }
                            .accessibilityIdentifier("reader-follow-translation-stop")
                    }
                }
            }
    }

    private func startTranslation(to language: ReadingLanguage) {
        guard canTranslate, availableTargets.contains(language) else { return }
        var settings = session.translationSettings
        settings.targetLanguage = language
        session.changeTranslationSettings(settings)
        if session.state.preferences.viewMode == .source {
            var preferences = session.state.preferences
            preferences.viewMode = .parallel
            session.changePreferences(preferences)
        }
        reading.armFollowing(session)
        dismiss()
    }

    private func selectMode(_ mode: ReaderViewMode) {
        if mode == .source { reading.stopFollowing() }
        else if canTranslate { reading.armFollowing(session) }
        dismiss()
    }
}

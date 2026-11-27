import SwiftUI
import LeafhourCore

struct ReaderPageTranslationPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
    private var activeTarget: ReadingLanguage? {
        reading.isFollowing ? session.translationSettings.targetLanguage : nil
    }
    private var canTranslate: Bool {
        source != nil && session.book.cloud != nil && cloud != nil && library != nil
            && !session.packageVerificationPending && session.packageVerificationError == nil
    }

    var body: some View {
        let _ = interfaceLocale
        Form {
            if reading.error != nil || reading.visibleTranslationNeedsCheck {
                Section {
                    Text(reading.error ?? L("本页有译文待核对。可以先读原文，或在翻译设置中重试。")).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        .accessibilityIdentifier("reader-page-translation-error")
                    let target = session.translationSettings.targetLanguage
                    if canTranslate, availableTargets.contains(target), !reading.running {
                        Button(session.followingTranslationEnabled ? L("重试") : L("开启随读翻译并重试"), systemImage: "arrow.clockwise") {
                            startTranslation(to: target, retry: true)
                        }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("reader-page-translation-retry")
                    }
                }
            }
            if canTranslate {
                Section {
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        ForEach(availableTargets.filter { $0 == .zh || $0 == .en }, id: \.self) { language in
                            let selected = activeTarget == language
                            Button { startTranslation(to: language) } label: {
                                Label(language.title, systemImage: selected ? "checkmark" : "character.bubble")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("reader-translate-to-" + language.rawValue)
                        }
                    }
                    Menu {
                        ForEach(availableTargets.filter { $0 != .zh && $0 != .en }, id: \.self) { language in
                            Button { startTranslation(to: language) } label: {
                                if activeTarget == language { Label(language.title, systemImage: "checkmark") }
                                else { Text(language.title) }
                            }
                        }
                    } label: {
                        Label(L("其他语言"), systemImage: "ellipsis")
                    }.accessibilityIdentifier("reader-target-language")
                } header: {
                    Text(L("翻译成"))
                } footer: {
                    Text(L("选择语言后，本书会随翻页继续翻译。每次最多 12 段，含紧邻最多两段。启用阅读点计费时，每段最多 1 阅读点。"))
                }
            } else {
                ReaderBookLanguageChoices(session: session)
            }
            TranslationDisplayChoices(session: session) { _ in dismiss() }
        }.navigationTitle(L("阅读翻译"))
            .onAppear { reading.offerFirstPassage = false }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel(L("返回阅读")).accessibilityIdentifier("reader-follow-translation-close")
                }
                if session.followingTranslationEnabled || reading.running {
                    ToolbarItem(placement: .primaryAction) {
                        Button(L("停止翻译"), systemImage: "stop.circle") { reading.stopFollowing(session); dismiss() }
                            .accessibilityIdentifier("reader-follow-translation-stop")
                    }
                }
            }
    }

    private func startTranslation(to language: ReadingLanguage, retry: Bool = false) {
        guard canTranslate, availableTargets.contains(language) else { return }
        if !retry, activeTarget == language { dismiss(); return }
        var settings = session.translationSettings
        settings.targetLanguage = language
        session.changeTranslationSettings(settings)
        if session.state.preferences.viewMode == .source {
            var preferences = session.state.preferences
            preferences.viewMode = .parallel
            session.changePreferences(preferences)
        }
        reading.armFollowing(session, retry: retry)
        dismiss()
    }
}

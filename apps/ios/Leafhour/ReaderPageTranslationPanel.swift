import SwiftUI
import LeafhourCore

struct ReaderPageTranslationPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    @Bindable var reading: ReaderReadingContent
    let cloud: CloudLibraryClient?
    let library: OfflineLibrary?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let _ = interfaceLocale
        Form {
            TranslationDisplayChoices(session: session, onModeSelected: choose)
            ReaderBookLanguageChoices(session: session)
            if let error = reading.error {
                Section {
                    Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        .accessibilityIdentifier("reader-page-translation-error")
                    if cloud != nil, library != nil, session.book.cloud != nil,
                       session.state.preferences.viewMode != .source {
                        Button(L("重试"), systemImage: "arrow.clockwise") {
                            choose(session.state.preferences.viewMode)
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("reader-follow-translation-retry")
                    }
                }
            }
        }.navigationTitle(L("阅读翻译"))
            .onAppear { reading.offerFirstPassage = false }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel(L("返回阅读")).accessibilityIdentifier("reader-follow-translation-close")
                }
            }
    }

    private func choose(_ mode: ReaderViewMode) {
        reading.chooseAutomaticMode(mode, session: session)
        dismiss()
    }
}

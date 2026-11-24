import SwiftUI
import LeafhourCore

struct ReaderPageTranslationPanel: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var session: ReaderSession
    @Bindable var reading: ReaderReadingContent
    let cloud: CloudLibraryClient?
    let library: OfflineLibrary?
    let page: ReaderVisiblePage?
    var userNavigationID: UUID? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var pagePreparationID: UUID?
    var body: some View {
        let _ = interfaceLocale
        Form {
            ReaderBookLanguageChoices(session: session)
            TranslationDisplayChoices(session: session, onModeSelected: selectMode)
            if session.state.preferences.viewMode != .source, !reading.isFollowing {
                Section {
                    if let run = reading.proposed {
                        Text(ReaderTranslationConfirmation.text(run, session: session)).font(.footnote)
                        Button(L("确认提交")) {
                            reading.confirm(run, session: session, cloud: cloud, library: library)
                            if reading.running { dismiss() }
                        }
                    } else {
                        Button(L("当前页翻译"), systemImage: "character.bubble") {
                            pagePreparationID = UUID()
                        }
                        .disabled(page?.isCurrent(session) != true || pagePreparationID != nil || reading.loading || reading.running || cloud == nil || library == nil)
                        .accessibilityIdentifier("reader-prepare-current-page")
                        if page?.isCurrent(session) != true {
                            Text(L("书页已变化，请从当前页重新准备译文。")).font(.footnote).foregroundStyle(.secondary)
                        } else if let status = reading.status {
                            Text(status).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let error = reading.error {
                Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("reader-page-translation-error")
            }
        }.navigationTitle(L("阅读翻译"))
            .onAppear { reading.offerFirstPassage = false }
            .task(id: pagePreparationID) {
                guard let id = pagePreparationID else { return }
                await reading.prepare(session, cloud: cloud, library: library, scope: .page, page: page)
                if pagePreparationID == id { pagePreparationID = nil }
            }
            .interactiveDismissDisabled(pagePreparationID != nil || reading.proposed != nil)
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
    private func selectMode(_ mode: ReaderViewMode) {
        if mode == .source { reading.stopFollowing() }
        else if cloud != nil, library != nil { reading.armFollowing(session) }
        dismiss()
    }
}

@MainActor enum ReaderTranslationConfirmation {
    static func text(_ run: ReaderTranslationRun, session: ReaderSession) -> String {
        let scope: String
        if run.recoverPendingOnly == true { scope = L("只核对上次未确认的一段，不继续后续段落") }
        else if run.pending != nil { scope = L("先核对上次未确认的一段") }
        else if run.plan.scope == .following { scope = L("当前页及紧邻的最多两段") }
        else if run.plan.scope == .page { scope = L("当前页涉及的完整段落") }
        else if run.plan.scope == .passage { scope = L("当前一段") }
        else { scope = L("原先明确选择的范围") }
        return L("本次范围：\(scope)，剩余 \(run.remainingParagraphCount) 段。每段最多 1 阅读点，提交前核对实际报价。已有双译不重做。进入后台或切回原版会停止。")
    }
}

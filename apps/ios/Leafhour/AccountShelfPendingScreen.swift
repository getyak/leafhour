import SwiftUI
import LeafhourCore

struct AccountShelfPendingScreen: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let _ = interfaceLocale
        NavigationStack {
            List {
                Section {
                    Text(L("书架调整先保存在此设备。另一台设备已经调整过书架时，请选择重新应用或放弃这次调整。原件、笔记和草稿始终保留。")).font(.footnote).foregroundStyle(.secondary)
                }
                if model.accountActions.isEmpty { Text(L("没有待同步的书架调整")) }
                ForEach(model.accountActions) { pending in
                    Section {
                        Text(bookTitle(pending)).font(.headline)
                        Text(actionTitle(pending.action))
                        Text(pending.conflict ? L("书架已在另一处更新") : L("待同步")).font(.caption).foregroundStyle(.secondary)
                        if let error = pending.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                        Button(pending.conflict ? L("按最新书架重新应用") : L("重试同步")) { Task { await model.retryAccountShelf(pending) } }.disabled(model.syncing)
                        Button(L("放弃这次调整"), role: .destructive) { Task { await model.discardAccountShelf(pending) } }.disabled(model.syncing)
                    }
                }
            }
            .navigationTitle(L("待同步调整"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
        }
    }
    private func bookTitle(_ pending: PendingAccountShelfAction) -> String {
        (model.cloudBooks + (model.accountShelf?.archivedBooks ?? [])).first { $0.id == pending.action.bookID }?.title ?? L("书架中的书籍")
    }
    private func actionTitle(_ action: AccountShelfAction) -> String {
        switch action { case .pin(_, let pinned): pinned ? L("置顶") : L("取消置顶"); case .archive: L("从书架移除"); case .restore: L("恢复到书架"); case .mark(_, _, let finished): finished ? L("标为已读完") : L("重新阅读") }
    }
}

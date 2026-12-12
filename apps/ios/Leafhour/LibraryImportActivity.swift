import SwiftUI
import LeafhourCore

extension LibraryModel {
    /// Validate the shelf that opened Files before opening even a security-scoped URL.
    func receivePickedBook(_ result: Result<URL, Error>, in context: UUID?) {
        guard context == importAccountContext else {
            message = L("账号已切换，请回到自己的书房重新选择。")
            return
        }
        switch result {
        case .success(let url): importFile(url)
        case .failure(let error): message = error.localizedDescription
        }
    }
}

/// Progress has its own observation scope so chapter updates do not rebuild the shelf.
@MainActor @Observable
final class LibraryImportActivity {
    let filename: String
    var title: String
    private(set) var isRunning = true
    private(set) var bookID: String?
    private(set) var status = L("正在保留原件…")
    private(set) var fraction: Double?
    private var lastUpdate = Date.distantPast
    private var completed = 0
    private var stage: ImportProgress.Stage = .retaining

    init(filename: String) { self.filename = filename; title = filename }
    func receive(_ update: ImportProgress) {
        guard isRunning else { return }
        guard update.stage.rawValue >= stage.rawValue, update.stage != stage || update.completed >= completed else { return }
        let now = Date()
        guard update.stage != stage || update.completed == update.total || now.timeIntervalSince(lastUpdate) >= 0.2 else { return }
        lastUpdate = now; stage = update.stage; completed = update.completed
        fraction = update.total > 0 ? Double(update.completed) / Double(update.total) : nil
        switch update.stage {
        case .retaining: status = L("正在保留原件…")
        case .extracting:
            status = update.total > 0 ? L("正在整理正文 · \(update.completed) / \(update.total)") : L("正在提取书名与正文…")
        case .verifying: status = L("正在校验并保存，马上就好…")
        }
    }
    func showStatus(_ text: String) {
        guard isRunning else { return }
        status = text; fraction = nil
    }
    /// Reading availability is independent of the upload's completion state.
    func allowReading(_ book: LocalBook) { bookID = book.id; title = book.title }
    func finish(book: LocalBook) {
        isRunning = false; bookID = book.id; title = book.title; fraction = nil
        status = L("已加入此设备，可以开始阅读")
    }
    func stop(cancelled: Bool, message: String) {
        isRunning = false; fraction = nil
        status = cancelled ? L("已取消，可从保留的原件重试") : message
    }
}

struct LibraryImportActivityView: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.dynamicTypeSize) private var textSize
    let activity: LibraryImportActivity
    let canCancel: Bool
    let cancel: () -> Void
    let dismiss: () -> Void
    let open: (String) -> Void

    var body: some View {
        let _ = interfaceLocale
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: activity.isRunning ? "book.closed" : activity.bookID != nil ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(Color.leafInk).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(activity.title).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(activity.status).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(textSize.isAccessibilitySize ? 3 : 2)
                    if activity.isRunning {
                        if let fraction = activity.fraction {
                            ProgressView(value: fraction).tint(.leafInk).accessibilityLabel(L("正文整理进度"))
                        } else {
                            ProgressView().controlSize(.mini).accessibilityLabel(activity.status)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 8)
        .background(Color.shelfPaper)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-import-activity")
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if let id = activity.bookID {
                Button { open(id) } label: {
                    Text(L("阅读")).font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("library-import-open")
            }
            if activity.isRunning && canCancel {
                Button(action: cancel) {
                    Text(L("取消")).font(.subheadline)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("library-import-cancel")
            } else if !activity.isRunning {
                Button(action: dismiss) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L("收起导入状态"))
            }
        }.tint(.leafInk)
    }
}

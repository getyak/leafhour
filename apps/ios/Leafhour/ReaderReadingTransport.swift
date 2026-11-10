import SwiftUI

/// Reading and listening share chapter navigation; page turns remain gestures.
struct ReaderReadingTransport: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var iconSize = 18.0
    let canPreviousChapter: Bool
    let canNextChapter: Bool
    let onPreviousChapter: () -> Void
    let onNextChapter: () -> Void
    let onTranslatePage: () -> Void
    var translationPreparing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let _ = interfaceLocale
        HStack(spacing: 2) {
            action(L("上一章"), symbol: "backward.end", id: "reader-previous-chapter", enabled: canPreviousChapter, run: onPreviousChapter)
            Button(action: onTranslatePage) {
                VStack(spacing: 3) {
                    Image(systemName: translationPreparing ? "leaf" : "character.book.closed").font(.system(size: iconSize))
                        .symbolEffect(.pulse, options: .repeating, isActive: translationPreparing && !reduceMotion)
                    if !dynamicTypeSize.isAccessibilitySize { Text(L("本页翻译")).font(.caption2) }
                }
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).padding(.vertical, 2).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L("当前页翻译")).accessibilityValue(translationPreparing ? L("正在准备译文") : "").accessibilityIdentifier("reader-page-translation")
            action(L("下一章"), symbol: "forward.end", id: "reader-next-chapter", enabled: canNextChapter, run: onNextChapter)
        }.padding(.horizontal, 6).foregroundStyle(.primary)
    }
    private func action(_ title: String, symbol: String, id: String, enabled: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: iconSize)).frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title).accessibilityIdentifier(id)
    }
}

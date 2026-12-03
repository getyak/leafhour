import SwiftUI

struct ReaderInlineListeningControls: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let playing: Bool
    let preparing: Bool
    let paused: Bool
    let canAsk: Bool
    let canLocate: Bool
    let available: Bool
    let toggle: () -> Void
    let locate: () -> Void
    let ask: () -> Void
    let openListening: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                Group {
                    if preparing { ProgressView().controlSize(.small) }
                    else { Image(systemName: playing ? "pause.fill" : "play.fill") }
                }.frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(playing ? L("暂停朗读") : paused ? L("继续朗读") : L("从当前句开始朗读"))
            .accessibilityValue(preparing ? L("正在准备声音") : "")
            .accessibilityIdentifier("reader-inline-listen")
            .disabled(!available)
            .contextMenu { Button(L("听书"), systemImage: "headphones", action: openListening) }
            if canLocate {
                Button(action: locate) {
                    Image(systemName: "location").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(L("回到朗读位置"))
                .accessibilityIdentifier("reader-inline-listen-locate")
            }
            if canAsk {
                Button(action: ask) {
                    HStack(spacing: 5) {
                        Image(systemName: "text.bubble")
                        if !typeSize.isAccessibilitySize { Text(L("问这一句")) }
                    }.padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(L("问这一句"))
                .accessibilityIdentifier("reader-inline-listen-ask")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Color.leafInk)
        .buttonStyle(.plain)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5).allowsHitTesting(false) }
    }
}

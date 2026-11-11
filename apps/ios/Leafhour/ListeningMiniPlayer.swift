import SwiftUI
import LeafhourCore

private struct ListeningKeyboardKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var listeningKeyboardVisible: Bool {
        get { self[ListeningKeyboardKey.self] }
        set { self[ListeningKeyboardKey.self] = newValue }
    }
}

struct ListeningMiniPlayer: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var playback: ListeningPlayback
    let open: () -> Void
    let contents: () -> Void
    let toggle: () -> Void
    @Environment(\.listeningKeyboardVisible) private var keyboardVisible
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize

    private var compact: Bool { playback.collapsed || keyboardVisible }
    var body: some View {
        let _ = interfaceLocale
        if let session = playback.session, let speech = playback.speech {
            HStack(spacing: 4) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        cover(speech)
                        if !compact {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(session.displayTitle).font(.subheadline.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                                Text(status(session, speech)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.leading, 8).padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("打开听书，") + session.displayTitle)
                .accessibilityIdentifier("listening-mini-open")
                Button(action: toggle) {
                    Image(systemName: speech.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold)).frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(speech.playing ? L("暂停听书") : L("继续听"))
                    .accessibilityIdentifier("listening-mini-play")
                if !compact && !typeSize.isAccessibilitySize {
                    Button(action: contents) {
                        Image(systemName: "list.bullet").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L("听书目录")).accessibilityIdentifier("listening-mini-contents")
                }
                if !keyboardVisible {
                    Button { playback.collapsed.toggle() } label: {
                        Image(systemName: compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 13)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(compact ? L("展开播放条") : L("收成小胶囊"))
                        .accessibilityIdentifier("listening-mini-collapse")
                }
            }
            .padding(.trailing, 6)
            .foregroundStyle(Color.primary)
            .background {
                if reduceTransparency { RoundedRectangle(cornerRadius: 24).fill(Color.shelfPaper) }
                else { RoundedRectangle(cornerRadius: 24).fill(.regularMaterial) }
            }
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.vertical, 6)
            .contextMenu {
                Button(L("结束听书"), systemImage: "stop.fill") { playback.stop() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(compact ? "listening-mini-capsule" : "listening-mini-bar")
        }
    }

    private func cover(_ speech: ReaderSpeech) -> some View {
        Group {
            if let image = speech.bookCoverImage { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "book.closed.fill").resizable().scaledToFit().padding(9).foregroundStyle(Color.leafInk).background(Color.leafFill.opacity(0.1)) }
        }.frame(width: 38, height: 42).clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
    }
    private func status(_ session: ReaderSession, _ speech: ReaderSpeech) -> String {
        if let error = speech.displayMessage { return error }
        if let notice = playback.notice { return notice }
        let chapterID = speech.chapterID ?? session.state.listeningPosition?.chapterID
        let chapter = session.displayChapterTitle(chapterID.flatMap { id in session.book.chapters.first { $0.id == id } } ?? session.chapter)
        let state = speech.playing ? (speech.isOutputPlaying ? L("正在听") : L("准备声音…")) : L("继续听")
        return chapter + " · " + state
    }
}

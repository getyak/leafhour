import SwiftUI
import LeafhourCore

struct BookFeedPlay {
    struct Move {
        let index: Int
        let title: String
    }

    enum Problem: Equatable {
        case consent, account, expired, busy, unavailable

        init(_ error: Error) {
            switch (error as? CloudRequestError)?.status {
            case 401, 403: self = .account
            case 410: self = .expired
            case 428: self = .consent
            case 429: self = .busy
            default: self = .unavailable
            }
        }
    }

    var beat: BookFeedBeat?
    var pending: Move?
    var failed: Move?
    var problem: Problem?
}

struct BookFeedPlayView: View {
    private enum Focus: Equatable, Hashable { case pending, result(Int), problem }
    @AccessibilityFocusState(for: .voiceOver) private var focus: Focus?

    let cardID: String
    let language: InterfaceLanguage
    let colors: BookFeedPalette
    let play: BookFeedPlay
    let isVisibleCard: Bool
    let submit: (BookFeedPlay.Move) -> Void
    let cancel: () -> Void
    let restart: () -> Void
    let privacy: () -> Void

    private func copy(_ chinese: String, _ english: String) -> String { BookFeedText(chinese, english)(language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            agentLabel
            if let pending = play.pending {
                pendingView(pending)
            } else {
                if let beat = play.beat { scene(beat) }
                if let failed = play.failed, let problem = play.problem { failure(failed, problem: problem) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.inset, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(colors.line) }
        .onChange(of: playFocus, initial: true) { _, value in
            if isVisibleCard { focus = value }
        }
    }

    private var playFocus: Focus? {
        if play.pending != nil { return .pending }
        if play.problem != nil { return .problem }
        return play.beat.map { .result($0.step) }
    }

    private var agentLabel: some View {
        Label(copy("Agent · 即兴情境", "Agent · Improvised scene"), systemImage: "sparkle")
            .font(.caption.weight(.semibold))
            .foregroundStyle(colors.accent)
    }

    private func pendingView(_ move: BookFeedPlay.Move) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: move.title)
                .font(.headline)
                .foregroundStyle(colors.ink)
            ProgressView(copy("Agent 正在推演下一步…", "The Agent is working out what happens next…"))
                .font(.subheadline)
                .tint(colors.accent)
                .foregroundStyle(colors.secondary)
                .accessibilityIdentifier("book-feed-agent-pending-\(cardID)")
                .accessibilityFocused($focus, equals: .pending)
            control(copy("取消", "Cancel"), icon: "xmark", action: cancel)
                .accessibilityIdentifier("book-feed-agent-cancel-\(cardID)")
        }
    }

    private func scene(_ beat: BookFeedBeat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(verbatim: beat.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(colors.ink)
            } icon: {
                Image(systemName: icon(beat.cue)).foregroundStyle(colors.accent).accessibilityHidden(true)
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("book-feed-agent-title-\(cardID)-\(beat.step)")
            .accessibilityFocused($focus, equals: .result(beat.step))
            Text(verbatim: beat.scene)
                .font(.subheadline)
                .lineSpacing(3)
                .foregroundStyle(colors.ink)
            if let lens = beat.lens {
                Text(verbatim: lens)
                    .font(.subheadline)
                    .lineSpacing(3)
                    .foregroundStyle(colors.secondary)
            }
            if play.problem == nil || play.problem == .busy || play.problem == .unavailable {
                if beat.cue == .ending {
                    control(copy("换个走法", "Try another path"), icon: "arrow.counterclockwise", action: restart)
                        .accessibilityIdentifier("book-feed-agent-replay-\(cardID)")
                } else {
                    ForEach(beat.choices.indices, id: \.self) { index in
                        Button {
                            submit(.init(index: index, title: beat.choices[index]))
                        } label: {
                            Label {
                                Text(verbatim: beat.choices[index])
                                    .multilineTextAlignment(.leading)
                                    .foregroundStyle(colors.ink)
                            } icon: {
                                Image(systemName: "arrow.turn.down.right").foregroundStyle(colors.accent)
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(colors.inset, in: .rect(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("book-feed-agent-option-\(cardID)-\(index)")
                    }
                }
            }
        }
    }

    @ViewBuilder private func failure(_ move: BookFeedPlay.Move, problem: BookFeedPlay.Problem) -> some View {
        Text(problemCopy(problem)).font(.subheadline).foregroundStyle(colors.secondary)
            .accessibilityIdentifier("book-feed-agent-error-\(cardID)")
            .accessibilityFocused($focus, equals: .problem)
        if problem == .consent {
            control(copy("隐私与 AI 服务", "Privacy and AI services"), icon: "hand.raised", action: privacy)
        }
        if problem == .expired {
            control(copy("重新开局", "Start again"), icon: "arrow.counterclockwise", action: restart)
        } else if problem != .account {
            control(copy("重试这一步", "Retry this move"), icon: "arrow.clockwise") { submit(move) }
                .accessibilityIdentifier("book-feed-agent-retry-\(cardID)")
        }
    }

    private func control(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(colors.accent)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func icon(_ cue: BookFeedBeat.Cue) -> String {
        switch cue {
        case .turn: "arrow.turn.down.right"
        case .tension: "arrow.left.arrow.right"
        case .opening: "door.left.hand.open"
        case .ending: "flag.checkered"
        }
    }

    private func problemCopy(_ problem: BookFeedPlay.Problem) -> String {
        switch problem {
        case .consent: copy("开启「阅读 AI」后，就能接着玩。", "Enable Reading AI to continue playing.")
        case .account: copy("请重新登录书房，继续 Agent 情境。", "Sign in again to continue the Agent scene.")
        case .expired: copy("这局情境过期了，可以重新开局。", "This scene expired. You can start again.")
        case .busy: copy("现在等候的人有点多，稍后再接着玩。", "The Agent is busy. Try again in a moment.")
        case .unavailable: copy("这一步暂时连不上 Agent，可以再试一次。", "The Agent couldn't respond. You can try this move again.")
        }
    }
}

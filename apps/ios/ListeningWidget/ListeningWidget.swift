import ActivityKit
import SwiftUI
import WidgetKit

@main struct LeafhourListeningWidgets: WidgetBundle {
    var body: some Widget { ListeningLiveActivity() }
}

struct ListeningLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningActivityAttributes.self) { context in
            ListeningActivityView(context: context)
                .activityBackgroundTint(Color(uiColor: .secondarySystemBackground))
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            DynamicIsland {
                // Keep all expanded text below the camera. Side regions have
                // device-dependent width and cannot host a growing timer.
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            stateSymbol(context.state).frame(width: 24)
                            identity(context.state).frame(maxWidth: .infinity, alignment: .leading)
                            ListeningElapsedTime(state: context.state)
                                .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(width: 52, alignment: .trailing)
                        }
                        ListeningActivityActions(sessionID: context.attributes.sessionID, state: context.state)
                    }.padding(.top, 6).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            } compactLeading: { stateSymbol(context.state).frame(width: 28, height: 28) }
              compactTrailing: {
                Image(systemName: context.state.phase == .playing ? "waveform" : context.state.phase == .paused ? "pause.fill" : "ellipsis")
                    .font(.caption).frame(width: 28, height: 28).accessibilityLabel(context.state.phase.label)
            } minimal: { stateSymbol(context.state).frame(width: 28, height: 28) }
                .keylineTint(.green.opacity(0.5))
        }
    }
}

private func identity(_ state: ListeningActivityAttributes.ContentState) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(state.title).font(.headline).lineLimit(1)
        if let chapter = state.chapter, !chapter.isEmpty, chapter != state.title { Text(chapter).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
    }.accessibilityElement(children: .combine)
}

private func stateSymbol(_ state: ListeningActivityAttributes.ContentState) -> some View {
    Image(systemName: state.phase.symbol)
        .foregroundStyle(.green)
        .accessibilityLabel(state.phase.label)
        .contentTransition(.symbolEffect(.replace))
}

private struct ListeningActivityView: View {
    let context: ActivityViewContext<ListeningActivityAttributes>
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                stateSymbol(context.state).font(.title3)
                identity(context.state)
                Spacer(minLength: 4)
                Text(context.state.phase.label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text("本次已听")
                ListeningElapsedTime(state: context.state)
                Spacer()
                Text(context.state.speed, format: .number.precision(.fractionLength(0...2))) + Text("×")
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
            ListeningActivityActions(sessionID: context.attributes.sessionID, state: context.state)
        }.padding(16)
            .animation(dimmed || reduceMotion ? nil : .easeInOut(duration: 0.25), value: context.state.phase)
    }
}

private struct ListeningElapsedTime: View {
    let state: ListeningActivityAttributes.ContentState
    var body: some View {
        Group {
            if state.phase == .playing, let start = state.outputTimerStartDate {
                Text(timerInterval: start...start.addingTimeInterval(8 * 3600), countsDown: false, showsHours: false)
            } else {
                let seconds = max(0, Int(state.elapsedOutputSeconds))
                Text("\(seconds / 60):\(String(format: "%02d", seconds % 60))")
            }
        }.monospacedDigit().accessibilityIdentifier("listening-output-elapsed")
    }
}

private struct ListeningActivityActions: View {
    let sessionID: String
    let state: ListeningActivityAttributes.ContentState
    private var paused: Bool { state.phase == .paused }
    var body: some View {
        HStack(spacing: 12) {
            Button(intent: ToggleListeningPlaybackIntent(sessionID: sessionID)) {
                Label(paused ? "继续" : "暂停", systemImage: paused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.35, blue: 0.30))
            Button(intent: StopListeningPlaybackIntent(sessionID: sessionID)) {
                Label("结束听书", systemImage: "xmark").frame(minHeight: 44)
            }.buttonStyle(.bordered).tint(.primary)
        }.font(.subheadline.weight(.medium))
    }
}

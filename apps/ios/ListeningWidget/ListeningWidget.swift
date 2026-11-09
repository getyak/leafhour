import ActivityKit
import SwiftUI
import WidgetKit

@main struct LeafhourListeningWidgets: WidgetBundle {
    var body: some Widget { ListeningLiveActivity() }
}

struct ListeningLiveActivity: Widget {
    private let readerURL = URL(string: "leafhour://listening")!
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningActivityAttributes.self) { context in
            ListeningReadingSummary(sessionID: context.attributes.sessionID, state: context.state)
                .activityBackgroundTint(Color(uiColor: .systemBackground))
                .activitySystemActionForegroundColor(.primary)
                .widgetURL(readerURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    ListeningReadingSummary(sessionID: context.attributes.sessionID, state: context.state, island: true)
                }
            } compactLeading: {
                ListeningReadingMark(phase: context.state.phase, progress: context.state.normalizedPassageProgress).frame(width: 28, height: 28)
            } compactTrailing: {
                ListeningReadingCompactPosition(state: context.state)
            } minimal: {
                ListeningReadingMark(phase: context.state.phase, progress: context.state.normalizedPassageProgress).frame(width: 28, height: 28)
            }.keylineTint(ListeningReadingPalette.accent(island: true).opacity(0.55))
                .widgetURL(readerURL)
        }
    }
}

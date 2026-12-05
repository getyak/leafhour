import SwiftUI
import Foundation
import AppIntents

/// A page folded into a leaf, shared by the actual widget and native previews.
struct ListeningReadingMark: View {
    let phase: ListeningActivityAttributes.Phase
    var island = true
    var progress: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static func presentationOpacity(phase: ListeningActivityAttributes.Phase, progress: Double?, reduceMotion: Bool) -> Double {
        guard phase == .playing else { return 0.82 }
        guard !reduceMotion, let progress, progress.isFinite else { return 1 }
        // WidgetKit animates actual data updates. The real spoken position
        // gives the mark a quiet pulse without timers or synthetic progress.
        return 0.92 + 0.08 * cos(min(1, max(0, progress)) * .pi * 6)
    }
    var body: some View {
        ZStack {
            ReadingLeaf().fill(ListeningReadingPalette.accent(island: island))
            Path { path in
                path.move(to: CGPoint(x: 5, y: 20))
                path.addQuadCurve(to: CGPoint(x: 20, y: 5), control: CGPoint(x: 11, y: 8))
            }.stroke(.white.opacity(0.65), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }.frame(width: 25, height: 25)
            .opacity(Self.presentationOpacity(phase: phase, progress: progress, reduceMotion: reduceMotion))
            .animation(reduceMotion ? nil : .easeInOut(duration: 1.4), value: progress)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: phase)
            .accessibilityLabel("Leafhour")
    }
    private struct ReadingLeaf: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.width * 0.14, y: rect.height * 0.80))
            path.addCurve(to: CGPoint(x: rect.width * 0.88, y: rect.height * 0.10),
                          control1: CGPoint(x: rect.width * 0.01, y: rect.height * 0.24),
                          control2: CGPoint(x: rect.width * 0.60, y: rect.height * 0.30))
            path.addCurve(to: CGPoint(x: rect.width * 0.14, y: rect.height * 0.80),
                          control1: CGPoint(x: rect.width * 0.95, y: rect.height * 0.71),
                          control2: CGPoint(x: rect.width * 0.67, y: rect.height * 0.99))
            path.closeSubpath()
            return path
        }
    }
}

enum ListeningReadingPalette {
    static func accent(island: Bool) -> Color {
        island ? Color(red: 0.72, green: 0.76, blue: 0.60) : Color(red: 0.24, green: 0.40, blue: 0.31)
    }
}

/// Compact Live Activities support opening the app, not independent intent buttons.
struct ListeningReadingCompactPosition: View {
    let state: ListeningActivityAttributes.ContentState
    var body: some View {
        Group {
            if let progress = state.compactProgress {
                Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1)
                    .overlay {
                        Circle().trim(from: 0, to: progress)
                            .stroke(ListeningReadingPalette.accent(island: true), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .accessibilityLabel(state.phase.localizedLabel(language: state.interfaceLanguage))
                    .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            } else {
                Image(systemName: state.phase.symbol)
                    .font(.caption2).accessibilityLabel(state.phase.localizedLabel(language: state.interfaceLanguage))
            }
        }.frame(width: 17, height: 17).frame(width: 28, height: 28)
    }
}

struct ListeningReadingMinimal: View {
    let state: ListeningActivityAttributes.ContentState
    var body: some View {
        ListeningReadingMark(phase: state.phase, progress: state.compactProgress)
            .frame(width: 28, height: 28)
            .overlay(alignment: .bottomTrailing) {
                if state.phase == .paused {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 7, weight: .bold))
                        .frame(width: 12, height: 12)
                        .background(.black, in: Circle())
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.phase.localizedLabel(language: state.interfaceLanguage))
    }
}

struct ListeningReadingSummary: View {
    let sessionID: String
    let state: ListeningActivityAttributes.ContentState
    var island = false
    var body: some View {
        if island {
            content.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                identity.frame(maxWidth: .infinity, alignment: .leading)
                control(.hide, "eye.slash", label: "隐藏听书实时活动")
                    .foregroundStyle(.secondary)
            }
            if let progress = state.normalizedPassageProgress {
                GeometryReader { geometry in
                    Capsule().fill(Color.primary.opacity(0.14))
                        .overlay(alignment: .leading) {
                            Capsule().fill(ListeningReadingPalette.accent(island: island))
                                .frame(width: geometry.size.width * progress)
                        }
                }.frame(height: 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ListeningCopy.text("本段朗读位置", language: state.interfaceLanguage))
                    .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            }
            HStack(spacing: 4) {
                control(.previousChapter, "backward.end.fill", label: "上一章", enabled: state.canPreviousChapter == true)
                let paused = state.phase == .paused
                control(paused ? .resume : .pause, paused ? "play.fill" : "pause.fill",
                        label: paused ? "继续朗读" : "暂停朗读", prominent: true)
                control(.nextChapter, "forward.end.fill", label: "下一章", enabled: state.canNextChapter == true)
                control(.stop, "stop.fill", label: "结束朗读")
                    .foregroundStyle(.secondary)
            }
        }.padding(.horizontal, island ? 6 : 16).padding(.vertical, island ? 4 : 12)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: state.phase.symbol)
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(state.phase.localizedLabel(language: state.interfaceLanguage))
                    .lineLimit(1)
                if state.speed != 1 {
                    Text("\(state.speed, format: .number.precision(.fractionLength(0...2)))×").monospacedDigit()
                }
            }.font(.caption2.weight(.medium)).foregroundStyle(.secondary)
            Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            if let chapter = state.chapter?.trimmingCharacters(in: .whitespacesAndNewlines),
               !chapter.isEmpty, chapter != state.title {
                Text(chapter).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private func control(_ action: ListeningPlaybackAction, _ icon: String, label: String,
                                      enabled: Bool = true, prominent: Bool = false) -> some View {
        let target = Image(systemName: icon)
            .font(.system(size: prominent ? 16 : 14, weight: .semibold))
            .frame(minWidth: 44, minHeight: 44)
            .frame(maxWidth: action == .hide ? nil : .infinity)
        if enabled {
            Button(intent: ListeningControlIntent(action, sessionID: sessionID)) {
                target.background {
                    if prominent {
                        Capsule()
                            .fill(ListeningReadingPalette.accent(island: island).opacity(island ? 0.25 : 0.14))
                            .frame(height: 28)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(ListeningCopy.text(label, language: state.interfaceLanguage))
                .accessibilityHint(action == .hide
                    ? ListeningCopy.text("保留当前播放状态", language: state.interfaceLanguage) : "")
        } else {
            target.opacity(0.35).accessibilityHidden(true)
        }
    }
}

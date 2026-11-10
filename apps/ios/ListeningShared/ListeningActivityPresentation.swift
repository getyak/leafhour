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

struct ListeningReadingToggle: View {
    var interfaceLanguage: String? = nil
    let sessionID: String
    let phase: ListeningActivityAttributes.Phase
    var body: some View {
        Button(intent: ToggleListeningPlaybackIntent(sessionID: sessionID)) {
            Image(systemName: phase == .paused ? "play.fill" : "pause.fill")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(ListeningCopy.text(phase == .paused ? "继续朗读" : "暂停朗读", language: interfaceLanguage))
    }
}

/// Compact Live Activities support opening the app, not independent intent buttons.
struct ListeningReadingCompactPosition: View {
    let state: ListeningActivityAttributes.ContentState
    var body: some View {
        Group {
            if let progress = state.normalizedPassageProgress {
                Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1)
                    .overlay {
                        Circle().trim(from: 0, to: progress)
                            .stroke(ListeningReadingPalette.accent(island: true), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .accessibilityLabel(ListeningCopy.text("本段朗读位置", language: state.interfaceLanguage))
                    .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            } else {
                Image(systemName: state.phase == .paused ? "pause" : state.phase == .playing ? "speaker.wave.1" : "ellipsis")
                    .font(.caption2).accessibilityLabel(state.phase.localizedLabel(language: state.interfaceLanguage))
            }
        }.frame(width: 17, height: 17).frame(width: 28, height: 28)
    }
}

struct ListeningReadingSummary: View {
    let sessionID: String
    let state: ListeningActivityAttributes.ContentState
    var island = false
    private var heading: String {
        let chapter = state.chapter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return chapter.isEmpty ? state.title : chapter
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ListeningReadingMark(phase: state.phase, island: island, progress: state.normalizedPassageProgress)
                Text(heading).font(.callout.weight(.regular)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(heading)
                ListeningReadingToggle(interfaceLanguage: state.interfaceLanguage, sessionID: sessionID, phase: state.phase)
                Button(intent: StopListeningPlaybackIntent(sessionID: sessionID)) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(ListeningCopy.text("结束朗读", language: state.interfaceLanguage))
            }
            if let progress = state.normalizedPassageProgress {
                GeometryReader { geometry in
                    Rectangle().fill(Color.primary.opacity(0.12))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(ListeningReadingPalette.accent(island: island))
                                .frame(width: geometry.size.width * progress)
                        }
                }.frame(height: 0.75)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ListeningCopy.text("本段朗读位置", language: state.interfaceLanguage))
                    .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            }
        }.padding(.horizontal, island ? 4 : 16).padding(.vertical, island ? 4 : 12)
    }
}

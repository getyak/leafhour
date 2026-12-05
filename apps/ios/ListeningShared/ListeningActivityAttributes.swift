import ActivityKit
import Foundation

struct ListeningActivityAttributes: ActivityAttributes {
    /// Random per-playback token; never an account or source identifier.
    var sessionID: String

    struct ContentState: Codable, Hashable, Sendable {
        var title: String
        var chapter: String?
        var phase: Phase
        var speed: Double
        var elapsedOutputSeconds: TimeInterval = 0
        var outputTimerStartDate: Date?
        /// Actual position within the spoken paragraph; never a book-duration estimate.
        var passageProgress: Double? = nil
        var interfaceLanguage: String? = nil
        var canPreviousChapter: Bool? = nil
        var canNextChapter: Bool? = nil
        var normalizedPassageProgress: Double? {
            guard let passageProgress, passageProgress.isFinite, (0...1).contains(passageProgress) else { return nil }
            return passageProgress
        }
        var compactProgress: Double? { phase == .playing ? normalizedPassageProgress : nil }
    }
    enum Phase: String, Codable, Hashable, Sendable {
        case preparing, playing, paused
        var label: String {
            localizedLabel(language: nil)
        }
        func localizedLabel(language: String?) -> String {
            switch self {
            case .preparing: ListeningCopy.text("准备声音", language: language)
            case .playing: ListeningCopy.text("听书中", language: language)
            case .paused: ListeningCopy.text("已暂停", language: language)
            }
        }
        var symbol: String {
            switch self { case .preparing: "speaker"; case .playing: "waveform"; case .paused: "pause.fill" }
        }
    }
}

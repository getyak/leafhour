import Foundation

public enum ReaderStylePreset: String, CaseIterable, Sendable {
    case classic, spacious, compact
    public var title: String {
        switch self { case .classic: InterfaceCopy.text("经典"); case .spacious: InterfaceCopy.text("舒展"); case .compact: InterfaceCopy.text("紧凑") }
    }
    public func applying(to preferences: ReaderPreferences) -> ReaderPreferences {
        var value = preferences
        switch self {
        case .classic: value.fontStyle = .serif; value.fontSize = 22; value.lineSpacing = 9
        case .spacious: value.fontStyle = .serif; value.fontSize = 26; value.lineSpacing = 13
        case .compact: value.fontStyle = .sans; value.fontSize = 20; value.lineSpacing = 6
        }
        return value
    }
    public static func matching(_ value: ReaderPreferences) -> Self? {
        allCases.first { preset in
            let candidate = preset.applying(to: value)
            return candidate.fontStyle == value.fontStyle && candidate.fontSize == value.fontSize && candidate.lineSpacing == value.lineSpacing
        }
    }
}

extension OfflineLibrary {
    public func readingPreferences() throws -> ReaderPreferences { try readerPreferences(legacy: nil) }
}

/// Installed fonts only. Automatic keeps the Latin face paired with the Chinese style.
public enum ReaderLatinFont: String, Codable, CaseIterable, Sendable {
    case automatic, georgia, palatino, baskerville, charter, system, rounded
    public var title: String {
        switch self {
        case .automatic: InterfaceCopy.text("自动搭配")
        case .georgia: "Georgia"
        case .palatino: "Palatino"
        case .baskerville: "Baskerville"
        case .charter: "Charter"
        case .system: "System Sans"
        case .rounded: "System Rounded"
        }
    }
}

public enum ReaderPaper: String, CaseIterable, Sendable {
    case paper, white, sage, mist, sand, rose, dusk, night, system
    public var title: String {
        switch self {
        case .paper: InterfaceCopy.text("暖纸"); case .white: InterfaceCopy.text("纯白"); case .sage: InterfaceCopy.text("青苔")
        case .mist: InterfaceCopy.text("雾蓝"); case .sand: InterfaceCopy.text("麦色"); case .rose: InterfaceCopy.text("浅杏")
        case .dusk: InterfaceCopy.text("暮色"); case .night: InterfaceCopy.text("夜读"); case .system: InterfaceCopy.text("系统")
        }
    }
    public var isDark: Bool { self == .night || self == .dusk }
}

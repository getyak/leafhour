import Foundation

/// Recognition follows the user's effective App language preferences, not the
/// book language or the region used to format dates and numbers.
public enum VoiceRecognitionSettings {
    public static func localeIdentifier(preferredLanguages: [String], supportedIdentifiers: [String], fallbackIdentifier: String) -> String? {
        let supported = supportedIdentifiers.sorted()
        for preference in preferredLanguages + [fallbackIdentifier] {
            let desired = Locale(identifier: preference)
            guard let language = desired.language.languageCode?.identifier else { continue }
            let exact = desired.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
            if let match = supported.first(where: { $0.replacingOccurrences(of: "_", with: "-").lowercased() == exact }) { return match }
            let script = desired.language.script?.identifier
            let defaultRegion = Locale(identifier: [language, script].compactMap { $0 }.joined(separator: "-")).language.maximalIdentifier
            let defaultRegionID = Locale(identifier: defaultRegion).region?.identifier
            let candidates = supported.compactMap { identifier -> (String, Int)? in
                let candidate = Locale(identifier: identifier)
                guard candidate.language.languageCode?.identifier == language,
                      candidate.language.script?.identifier == script else { return nil }
                let score = (candidate.region?.identifier == desired.region?.identifier ? 2 : 0)
                    + (candidate.region?.identifier == defaultRegionID ? 1 : 0)
                return (identifier, score)
            }
            if let match = candidates.max(by: { $0.1 < $1.1 }) { return match.0 }
        }
        return nil
    }

    /// Callers supply already authorized names or terms. This helper never
    /// reads source text, notes or history and adds no invented vocabulary.
    public static func contextualStrings(_ supplied: [String]) -> [String] {
        var phrases: [String] = [], seen = Set<String>(), characters = 0
        for phrase in supplied {
            let cleaned = phrase.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !cleaned.isEmpty, cleaned.utf16.count <= 80,
                  seen.insert(cleaned.lowercased()).inserted else { continue }
            guard phrases.count < 32, characters + cleaned.utf16.count <= 640 else { break }
            phrases.append(cleaned); characters += cleaned.utf16.count
        }
        return phrases
    }
}

/// A capture owns one meter. The audio tap only publishes a real RMS value at
/// most 15 times per second; invalidation is safe against an in-flight tap.
public final class VoiceInputLevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastPublication: TimeInterval?
    private var active = true
    public init() { }

    public func sample(rootMeanSquare: Double, at timestamp: TimeInterval) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard active, timestamp.isFinite else { return nil }
        if let lastPublication, timestamp - lastPublication < 1.0 / 15.0 { return nil }
        lastPublication = timestamp
        guard rootMeanSquare.isFinite, rootMeanSquare > 0 else { return 0 }
        // -60 dBFS is visually silent; -10 dBFS reaches the end of the meter.
        return min(1, max(0, (20 * log10(rootMeanSquare) + 60) / 50))
    }

    public func invalidate() {
        lock.lock(); defer { lock.unlock() }
        active = false
    }
}

import Foundation
import CryptoKit

public enum ReadingLocatorIssue: String, Equatable, Sendable {
    case invalid = "invalid"
    case versionChanged = "version_changed"
    case paragraphRemoved = "paragraph_removed"
    case originalMissing = "original_missing"
    case translationMissing = "translation_missing"
    case translationChanged = "translation_changed"
    case textChanged = "text_changed"
    case positionOutOfRange = "position_out_of_range"
    case contextMismatch = "context_mismatch"
    case ambiguousContext = "ambiguous_context"
}

public struct ReadingLocatorInspection: Equatable, Sendable {
    public let issue: ReadingLocatorIssue?
    public let candidates: [Int]
    public init(issue: ReadingLocatorIssue? = nil, candidates: [Int] = []) {
        self.issue = issue; self.candidates = candidates
    }
}

/// Shared Locator v2 contract with Web and the library service: exact UTF-16
/// offsets in the active text layer paired with a SHA-256 fingerprint and
/// bounded surrounding context. Legacy anchors without these fields keep their
/// existing source-scalar behavior.
public enum ReadingLocator {
    public static let version = 2
    public static let beforeLimit = 24
    public static let afterLimit = 40
    public static let layers = ["original", "literal", "interpretive"]

    public static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func context(for text: String, utf16Offset: Int) -> (before: String, after: String) {
        let string = text as NSString
        let length = string.length
        let offset = max(0, min(length, utf16Offset))
        let start = max(0, offset - beforeLimit)
        let end = min(length, offset + afterLimit)
        return (string.substring(with: NSRange(location: start, length: offset - start)),
                string.substring(with: NSRange(location: offset, length: end - offset)))
    }

    public static func validContext(before: String, after: String) -> Bool {
        before.utf16.count <= beforeLimit && after.utf16.count <= afterLimit && (!before.isEmpty || !after.isEmpty)
    }

    public static func contextMatches(text: String, utf16Offset: Int, before: String, after: String) -> Bool {
        let length = text.utf16.count
        guard validContext(before: before, after: after), utf16Offset >= 0, utf16Offset <= length else { return false }
        let actual = context(for: text, utf16Offset: utf16Offset)
        return actual.before == before && actual.after == after
    }

    public static func findContextCandidates(text: String, before: String, after: String) -> [Int] {
        guard validContext(before: before, after: after) else { return [] }
        let needle = before + after
        let source = text as NSString
        guard !needle.isEmpty, needle.utf16.count <= source.length else { return [] }
        var results: [Int] = [], search = NSRange(location: 0, length: source.length)
        while search.length >= needle.utf16.count {
            let found = source.range(of: needle, options: .literal, range: search)
            if found.location == NSNotFound { break }
            let offset = found.location + before.utf16.count
            let lower = max(0, offset - before.utf16.count)
            let upper = min(source.length, offset + after.utf16.count)
            let actualBefore = source.substring(with: NSRange(location: lower, length: offset - lower))
            let actualAfter = source.substring(with: NSRange(location: offset, length: upper - offset))
            if actualBefore == before && actualAfter == after { results.append(offset) }
            let next = found.location + 1
            search = NSRange(location: next, length: max(0, source.length - next))
        }
        return Array(Set(results)).sorted()
    }

    public static func scalarOffset(forUTF16Offset offset: Int, in text: String) -> Int? {
        guard offset >= 0, offset <= text.utf16.count else { return nil }
        var scalar = 0, utf16 = 0
        for value in text.unicodeScalars {
            if utf16 == offset { return scalar }
            if utf16 > offset { return nil }
            utf16 += value.value > 0xFFFF ? 2 : 1
            scalar += 1
        }
        return utf16 == offset ? scalar : nil
    }

    public static func utf16Offset(forScalarOffset scalarOffset: Int, in text: String) -> Int? {
        guard scalarOffset >= 0 else { return nil }
        var scalar = 0, utf16 = 0
        for value in text.unicodeScalars {
            if scalar == scalarOffset { return utf16 }
            utf16 += value.value > 0xFFFF ? 2 : 1
            scalar += 1
        }
        return scalar == scalarOffset ? utf16 : nil
    }

    public static func layerText(for passage: Passage, layer: String, targetLanguage: String?, translation: ReadingTranslation?, currentTargetLanguage: String? = nil) -> String? {
        if layer == "original" { return passage.text }
        guard layer == "literal" || layer == "interpretive", let variant = ReaderTranslationVariant(rawValue: layer) else { return nil }
        let target = targetLanguage ?? "zh"
        if let currentTargetLanguage, currentTargetLanguage != target { return nil }
        guard let translation, translation.original == passage.text else { return nil }
        if let savedTarget = translation.targetLanguage?.rawValue, savedTarget != target { return nil }
        guard let text = translation.text(variant), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    public static func inspect(_ anchor: ReadingAnchor, passage: Passage, translation: ReadingTranslation? = nil, currentTargetLanguage: String? = nil) -> ReadingLocatorInspection {
        guard anchor.hasReadingLocator else { return ReadingLocatorInspection() }
        guard anchor.locatorVersion == version,
              let layer = anchor.layer, layers.contains(layer),
              let offset = anchor.layerOffset, offset >= 0,
              let savedFingerprint = anchor.layerFingerprint, savedFingerprint.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let before = anchor.contextBefore, let after = anchor.contextAfter,
              validContext(before: before, after: after) else { return ReadingLocatorInspection(issue: .invalid) }
        let target = layer == "original" ? nil : (anchor.targetLanguage ?? "zh")
        if layer == "original" {
            if anchor.targetLanguage != nil { return ReadingLocatorInspection(issue: .invalid) }
        } else if !isTranslationTarget(anchor.targetLanguage) {
            return ReadingLocatorInspection(issue: .invalid)
        }
        guard let text = layerText(for: passage, layer: layer, targetLanguage: target, translation: translation, currentTargetLanguage: currentTargetLanguage) else {
            return ReadingLocatorInspection(issue: layer == "original" ? .originalMissing : .translationMissing)
        }
        if ReadingLocator.fingerprint(text) != savedFingerprint {
            let candidates = findContextCandidates(text: text, before: before, after: after)
            return ReadingLocatorInspection(issue: layer == "original" ? .textChanged : .translationChanged, candidates: candidates)
        }
        if offset > text.utf16.count {
            let candidates = findContextCandidates(text: text, before: before, after: after)
            return ReadingLocatorInspection(issue: .positionOutOfRange, candidates: candidates)
        }
        if !contextMatches(text: text, utf16Offset: offset, before: before, after: after) {
            let candidates = findContextCandidates(text: text, before: before, after: after)
            return ReadingLocatorInspection(issue: candidates.count > 1 ? .ambiguousContext : .contextMismatch, candidates: candidates)
        }
        return ReadingLocatorInspection()
    }

    public static func locatorAnchor(anchor: ReadingAnchor, layer: String, targetLanguage: String?, text: String, utf16Offset: Int) -> ReadingAnchor {
        let offset = max(0, min(text.utf16.count, utf16Offset))
        let context = context(for: text, utf16Offset: offset)
        var result = anchor
        result.layer = layer == "original" ? "original" : layer
        result.targetLanguage = layer == "original" ? nil : (targetLanguage ?? "zh")
        result.layerOffset = offset
        result.layerFingerprint = fingerprint(text)
        result.contextBefore = context.before
        result.contextAfter = context.after
        if layer == "original" {
            if let scalar = scalarOffset(forUTF16Offset: offset, in: text) { result.characterOffset = scalar }
        } else {
            result.characterOffset = 0
            result.resourceY = nil
            result.pageY = nil
        }
        return result
    }

    public static func sentenceRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
            let ns = NSRange(range, in: text)
            guard ns.length > 0 else { return }
            let value = text as NSString
            let slice = value.substring(with: ns)
            let leading = slice.prefix { $0.isWhitespace }.utf16.count
            let trimmed = slice.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                ranges.append(NSRange(location: ns.location + leading, length: trimmed.utf16.count))
            }
        }
        return ranges
    }

    /// Map an offset to the same sentence ordinal in another translation when
    /// both texts expose the same sentence count. Otherwise callers prompt or
    /// fall back to a paragraph anchor instead of guessing.
    public static func mappedSentenceOffset(from source: String, offset: Int, to target: String) -> Int? {
        let sourceRanges = sentenceRanges(in: source), targetRanges = sentenceRanges(in: target)
        guard !sourceRanges.isEmpty, sourceRanges.count == targetRanges.count else { return nil }
        guard let index = sourceRanges.firstIndex(where: { offset >= $0.location && offset < NSMaxRange($0) }) ?? sourceRanges.indices.last else { return nil }
        return targetRanges[index].location
    }

    /// Resolve a saved translation locator against the displayed translation.
    /// A unique context candidate recovers the moved sentence; ambiguity,
    /// missing text or a foreign target language returns nil with a prompt so
    /// callers fall back to the paragraph instead of guessing.
    public static func resolveTranslationOffset(anchor: ReadingAnchor, passage: Passage, translation: ReadingTranslation?,
                                                currentVariant: ReaderTranslationVariant, currentTargetLanguage: String,
                                                displayedVariant: ReaderTranslationVariant? = nil) -> ReadingLocatorResolution {
        guard let layer = anchor.layer, layer != "original", let savedVariant = ReaderTranslationVariant(rawValue: layer) else {
            return ReadingLocatorResolution(offset: nil, message: nil, recoveredFromContext: false)
        }
        if let anchorTarget = anchor.targetLanguage, anchorTarget != currentTargetLanguage {
            return ReadingLocatorResolution(offset: nil, message: "上次的译文位置属于另一种语言，已回到这一段开头。", recoveredFromContext: false)
        }
        guard let translation, let currentText = translation.text(currentVariant) else {
            return ReadingLocatorResolution(offset: nil, message: "当前段落的译文尚未就绪，已回到这一段开头。", recoveredFromContext: false)
        }
        let currentLayer = (displayedVariant ?? currentVariant).rawValue
        let length = currentText.utf16.count
        if layer == currentLayer {
            let inspection = inspect(anchor, passage: passage, translation: translation, currentTargetLanguage: currentTargetLanguage)
            if inspection.issue == nil, let offset = anchor.layerOffset {
                return ReadingLocatorResolution(offset: min(max(0, offset), length), message: nil, recoveredFromContext: false)
            }
            if inspection.candidates.count == 1, let candidate = inspection.candidates.first {
                return ReadingLocatorResolution(offset: min(max(0, candidate), length), message: "译文已变化，已按上下文核对到相近位置。", recoveredFromContext: true)
            }
            let message = inspection.issue == .ambiguousContext
                ? "上次的位置在当前译文中有多个相同上下文，已回到这一段开头。"
                : "上次的译文位置与当前译本不一致，已回到这一段开头。"
            return ReadingLocatorResolution(offset: nil, message: message, recoveredFromContext: false)
        }
        if let oldText = translation.text(savedVariant), let offset = anchor.layerOffset,
           let mapped = mappedSentenceOffset(from: oldText, offset: offset, to: currentText) {
            return ReadingLocatorResolution(offset: min(max(0, mapped), length), message: nil, recoveredFromContext: false)
        }
        return ReadingLocatorResolution(offset: nil, message: "译文已切换，已回到这一段开头。", recoveredFromContext: false)
    }
}

public struct ReadingLocatorResolution: Equatable, Sendable {
    public let offset: Int?
    public let message: String?
    public let recoveredFromContext: Bool
    public init(offset: Int?, message: String?, recoveredFromContext: Bool) {
        self.offset = offset; self.message = message; self.recoveredFromContext = recoveredFromContext
    }
}

public func isTranslationTarget(_ value: String?) -> Bool {
    guard let value, !value.isEmpty else { return false }
    if ["zh", "en", "ja", "ko", "fr", "de", "es"].contains(value) { return true }
    if value.hasPrefix("name:") { return value.count > 5 && value.count <= 75 }
    return false
}

public extension ReadingAnchor {
    /// Complete Locator v2 fields are present. Legacy anchors remain valid and
    /// keep using sourceCharacterOffset/withinParagraph.
    var hasReadingLocator: Bool {
        layer != nil || layerOffset != nil || layerFingerprint != nil || contextBefore != nil || contextAfter != nil || targetLanguage != nil
    }
    var locatorVersion: Int? {
        layer != nil && layerOffset != nil && layerFingerprint != nil && contextBefore != nil && contextAfter != nil ? ReadingLocator.version : nil
    }
}

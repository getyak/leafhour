import AppKit
import ImageIO
import LeafhourCore

/// All ranges belong to the full displayed attributed string, never a re-parsed
/// Markdown substring. Only source scalar offsets cross the session boundary.
struct DesktopPageSlice: Equatable {
    let passage: Int
    let original: NSRange?
    let translation: NSRange?
    let anchor: ReadingAnchor
    var column = 0
    var illustrationHeight: CGFloat?
    var spoken: DesktopSpokenLayers?
}

/// A page retains the layers it was measured with until its replacement is ready.
struct DesktopSpokenLayers: Equatable {
    var passage: String
    var variant: ReaderTranslationVariant?
    var showBoth: Bool

    func applying(to base: ReaderPreferences) -> ReaderPreferences {
        var result = base
        result.viewMode = showBoth ? .parallel : (variant == nil ? .source : .translation)
        if base.viewMode != .parallel { result.parallelOrder = .sourceFirst }
        if let variant { result.translationVariant = variant }
        if result.parallelStyle == .reveal { result.parallelStyle = .plain }
        return result
    }
}

/// A chapter start and the first original character can be several pages apart
/// when the translation comes first. Keep that distinction out of cloud anchors.
struct DesktopPageLocation: Equatable {
    var anchor: ReadingAnchor
    var translationOffset: Int?
    var exactSource = true

    static func playback(_ anchor: ReadingAnchor, source: String, variant: ReaderTranslationVariant?,
                         word: Int?, clipStart: Int?) -> Self {
        if variant != nil {
            return Self(anchor: anchor, translationOffset: word ?? clipStart ?? 0)
        }
        var result = anchor
        if let word { result.characterOffset = SourceTextOffsets(source).scalarOffset(forUTF16Offset: word) }
        return Self(anchor: result)
    }
}

extension DesktopPageSlice {
    var location: DesktopPageLocation {
        .init(anchor: anchor, translationOffset: original == nil ? translation?.location : nil)
    }
}

struct DesktopPagePlan {
    var pages: [[DesktopPageSlice]] = []
    var navigation: UUID?
    var measure = DesktopChapterMeasure()

    func index(for target: DesktopPageLocation?) -> Int {
        guard let target else { return 0 }
        let anchor = target.anchor
        let translationOffset = target.translationOffset
        var fallback: Int?
        for (index, page) in pages.enumerated() {
            for part in page where part.anchor.passageID == anchor.passageID {
                if !target.exactSource && anchor.characterOffset == 0 && translationOffset == nil { return index }
                if fallback == nil { fallback = index }
                if let translationOffset, let range = part.translation {
                    if NSLocationInRange(translationOffset, range) { return index }
                } else if part.original != nil, part.anchor.characterOffset <= anchor.characterOffset {
                    fallback = index
                }
            }
        }
        return fallback ?? 0
    }

    struct Window: Equatable {
        let chapter: String
        let visible: Set<String>
        let lastPassage: Int
        let pageCount: Int
    }

    func window(at index: Int) -> Window? {
        guard pages.indices.contains(index), let first = pages[index].first else { return nil }
        let last = min(index + 5, pages.count - 1)
        guard let end = pages[last].last else { return nil }
        return Window(chapter: first.anchor.chapterID, visible: Set(pages[index].map { $0.anchor.passageID }),
                      lastPassage: end.passage, pageCount: last - index + 1)
    }

    struct Layout: Equatable {
        var navigation: UUID
        var revision: Int
        var width: CGFloat
        var height: CGFloat
        var preferences: ReaderPreferences
        var options: DesktopReadingOptions
        var revealed: String?
        var spoken: DesktopSpokenLayers?
        var columns: DesktopColumnPair? { options.columns(width: width, preferences: preferences) }
        var topMargin: CGFloat { min(34, max(14, height * 0.043)) }
        var bodyHeight: CGFloat { max(100, height - 2 * topMargin - 44) }
        var flowing: Bool { columns != nil && preferences.viewMode != .parallel }
    }

    private struct Lines {
        struct Line { var range: NSRange; var height: CGFloat }
        var lines = ArraySlice<Line>()
        var padding: CGFloat = 0
        var narration: DesktopNarrationText?
        var height: CGFloat { lines.isEmpty ? 0 : padding + lines.reduce(0) { $0 + $1.height } }

        @MainActor init(_ segment: ReadingLayerSegment?, passage: Passage, layout: Layout,
                        preferences: ReaderPreferences, markdown: Bool) {
            guard let segment else { return }
            let translated = segment.isTranslation
            var width = layout.width
            if !passage.heading && passage.resourcePath == nil || layout.flowing {
                if let columns = layout.columns { width = translated ? columns.translation : columns.original }
            }
            if translated && preferences.viewMode == .parallel {
                switch preferences.parallelStyle {
                case .quote: width -= 12
                case .tint: width -= 20; padding = 20
                case .reveal: padding = 40
                default: break
                }
            }
            let size = layout.options.textSize(preferences, translated: translated, heading: passage.heading)
            let font = desktopReadingFont(preferences.fontStyle, size: size, weight: passage.heading ? .semibold : .regular)
            let displayed = DesktopNarrationText(segment.text, usesMarkdown: markdown && !translated)
            narration = displayed
            let document = DesktopProseDocument(narration: displayed, font: font, lineSpacing: preferences.lineSpacing, color: .labelColor)
            let storage = NSTextStorage(attributedString: document.text)
            let manager = NSLayoutManager()
            let container = NSTextContainer(containerSize: NSSize(width: max(1, floor(width)), height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            storage.addLayoutManager(manager)
            manager.addTextContainer(container)
            manager.ensureLayout(for: container)
            var result: [Line] = []
            manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, _, _, glyphs, _ in
                let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                if range.length > 0 { result.append(Line(range: range, height: ceil(rect.height))) }
            }
            lines = result[...]
        }

        mutating func take(_ budget: CGFloat, forceFirst: Bool) -> (range: NSRange?, height: CGFloat) {
            guard let start = lines.first?.range.location else { return (nil, 0) }
            let initial = lines
            var used = padding
            var end = start
            while let next = lines.first, used + next.height <= budget || (forceFirst && end == start) {
                used += next.height
                end = NSMaxRange(next.range)
                lines.removeFirst()
            }
            if lines.count == 1 && initial.count >= 4 {
                // Do not strand a single last line on the next page.
                lines = initial.suffix(2)
                used -= lines.first!.height
                end = lines.first!.range.location
            }
            guard end > start else { return (nil, 0) }
            return (NSRange(location: start, length: end - start), used)
        }
    }

    /// Break on paired passage boundaries whenever possible. A pair taller than a
    /// screen consumes both streams independently before admitting the next pair.
    // Read only the verified local image header during pagination. Leave
    // decoding and display to the visible row.
    static func imageSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    @MainActor static func make(layout: Layout, chapter: BookChapter, start: Int, markdown: Bool,
                                translations: [String: ReadingTranslation],
                                imageSize: (String) -> CGSize? = { _ in nil }) async throws -> Self {
        var plan = Self(navigation: layout.navigation, measure: DesktopChapterMeasure(chapter))
        let limit = layout.bodyHeight
        var remaining = limit
        var column = 0
        var page: [DesktopPageSlice] = []
        func advance() {
            if layout.flowing && column == 0 { column = 1 }
            else { if !page.isEmpty { plan.pages.append(page) }; page = []; column = 0 }
            remaining = limit
        }
        for index in chapter.passages.indices.dropFirst(start) {
            if index % 12 == 0 { try Task.checkCancellation(); await Task.yield() }
            let passage = chapter.passages[index]
            var preferences = layout.preferences
            if passage.id == layout.revealed { preferences.viewMode = .source }
            let spoken = layout.spoken?.passage == passage.id ? layout.spoken : nil
            if let spoken { preferences = spoken.applying(to: preferences) }
            let segments = ReadingLayers.segments(passage: passage, preferences: preferences, translation: translations[passage.id])
            var original = Lines(segments.first { !$0.isTranslation }, passage: passage, layout: layout,
                                 preferences: preferences, markdown: markdown)
            var translation = Lines(segments.first { $0.isTranslation }, passage: passage, layout: layout,
                                 preferences: preferences, markdown: markdown)
            let offsets = SourceTextOffsets(passage.text)
            let sideBySide = layout.preferences.viewMode == .parallel && layout.columns != nil
            let stacked = !sideBySide && !original.lines.isEmpty && !translation.lines.isEmpty
            let illustrationHeight = passage.resourcePath.map { path -> CGFloat in
                let cap = min(limit, 450)
                let width = layout.flowing ? layout.columns?.left ?? layout.width : layout.width
                guard let size = imageSize(path), size.width > 0, size.height > 0 else { return cap }
                return min(cap, max(1, ceil(width * size.height / size.width)))
            }
            let total = illustrationHeight ?? (stacked
                ? original.height + translation.height + 10 : max(original.height, translation.height, 22))
            if remaining < min(limit, total) {
                // A long monolingual paragraph can use the foot of a leaf.
                // Keep pairs, headings and illustrations together.
                let lines = original.lines.isEmpty ? translation.lines : original.lines
                let canSplit = preferences.viewMode != .parallel && !passage.heading && passage.resourcePath == nil
                    && lines.count >= 4 && remaining >= lines.prefix(2).reduce(CGFloat.zero) { $0 + $1.height }
                if !canSplit { advance() }
            }
            let translatedFirst = stacked && preferences.parallelOrder == .translationFirst
            repeat {
                var sourcePart: (range: NSRange?, height: CGFloat)
                var translatedPart: (range: NSRange?, height: CGFloat)
                if translatedFirst {
                    translatedPart = translation.take(remaining, forceFirst: true)
                    let budget = translation.lines.isEmpty ? remaining - translatedPart.height - 10 : 0
                    sourcePart = original.take(budget, forceFirst: translatedPart.range == nil)
                } else {
                    sourcePart = original.take(remaining, forceFirst: true)
                    let budget = stacked ? (original.lines.isEmpty ? remaining - sourcePart.height - 10 : 0) : remaining
                    translatedPart = translation.take(budget, forceFirst: !stacked || sourcePart.range == nil)
                }
                let raw = sourcePart.range.map { original.narration?.sourceOffset($0.location) ?? 0 }
                let offset = raw.map { offsets.scalarOffset(forUTF16Offset: $0) }
                    ?? (translatedFirst || original.narration == nil ? 0 : max(0, offsets.scalarCount - 1))
                let anchor = ReadingAnchor(chapterID: chapter.id, passageID: passage.id, characterOffset: offset)
                page.append(DesktopPageSlice(passage: index, original: sourcePart.range, translation: translatedPart.range,
                                             anchor: anchor, column: column, illustrationHeight: illustrationHeight, spoken: spoken))
                let used = stacked ? sourcePart.height + translatedPart.height + 10 : max(sourcePart.height, translatedPart.height)
                remaining -= (passage.resourcePath == nil ? max(22, used) : total) + 20
                if !original.lines.isEmpty || !translation.lines.isEmpty { advance() }
            } while !original.lines.isEmpty || !translation.lines.isEmpty
        }
        if !page.isEmpty { plan.pages.append(page) }
        return plan
    }
}

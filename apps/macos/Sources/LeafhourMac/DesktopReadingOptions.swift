import CryptoKit
import LeafhourCore
import SwiftUI

/// Window-specific choices should not change the layout on a paired phone.
struct DesktopReadingOptions: Codable, Equatable {
    enum Mode: String, Codable { case scroll, pages, focus }
    enum Motion: String, Codable { case paper, slide, fade, instant }
    enum Facing: String, Codable { case auto, single, double }
    var mode = Mode.pages
    var motion = Motion.paper
    func resolvedMotion(reduced: Bool) -> Motion { reduced ? .instant : motion }
    // Optional to retain old per-book choices when decoding v1.
    var facing: Facing?
    static let gutter: CGFloat = 70

    func effectiveFacing(_ preferences: ReaderPreferences) -> Facing {
        facing ?? (preferences.parallelLayout == .columns ? .double : .auto)
    }

    func pageWidth(available: CGFloat, preferences: ReaderPreferences) -> CGFloat {
        let single = 665 * width / 100
        guard mode == .pages, preferences.viewMode != .parallel else {
            return min(available, maximumWidth(preferences))
        }
        let candidate = min(available, 1050 * width / 100)
        return columns(width: candidate, preferences: preferences) == nil ? min(single, candidate) : candidate
    }
    var width: Double = 100
    var sourceShare: Double = 50
    var sourceScale: Double = 100
    var translationScale: Double = 100
    var sourceInk: Double = 100
    var translationInk: Double = 100
    var linkSentences = true
    var immersive = false
    var miniPlayer = false

    static func key(owner: String?, book: String) -> String {
        let identity = Data(((owner ?? "") + "\u{0}" + book).utf8)
        return "mac.reader.v1." + SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ defaults: UserDefaults, key: String) -> Self {
        guard let data = defaults.data(forKey: key), let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return decoded
    }

    func save(_ defaults: UserDefaults, key: String) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: key) }
    }

    func textSize(_ preferences: ReaderPreferences, translated: Bool, heading: Bool = false) -> CGFloat {
        let scale = translated ? translationScale : sourceScale
        return min(52, max(12, preferences.fontSize * scale / 100)) + (heading ? 3 : 0)
    }

    func maximumWidth(_ preferences: ReaderPreferences) -> CGFloat {
        (preferences.parallelLayout == .columns ? 1000 : 665) * width / 100
    }

    func columns(width: CGFloat, preferences: ReaderPreferences) -> DesktopColumnPair? {
        if mode == .pages && preferences.viewMode != .parallel {
            let facing = effectiveFacing(preferences)
            let em = textSize(preferences, translated: preferences.viewMode == .translation)
            let leaf = (width - Self.gutter) / 2
            guard facing != .single, leaf >= max(270, em * 12),
                  facing == .double || leaf >= max(395, em * 18) else { return nil }
            return DesktopColumnPair(original: leaf, translation: leaf, originalFirst: true)
        }
        guard preferences.parallelLayout == .columns else { return nil }
        let parallel = preferences.viewMode == .parallel
        let available = width - DesktopTranslationViewport.columnGap
        let source = textSize(preferences, translated: false)
        let translation = textSize(preferences, translated: true)
        let minimum = parallel ? (max(230, source * 11), max(230, translation * 11))
            : (max(250, max(source, translation) * 12), max(250, max(source, translation) * 12))
        guard width >= 560, available >= minimum.0 + minimum.1 else { return nil }
        let original = parallel ? min(available - minimum.1, max(minimum.0, (available * sourceShare / 100).rounded()))
            : available / 2
        return DesktopColumnPair(original: original, translation: available - original,
                                 originalFirst: preferences.parallelOrder == .sourceFirst)
    }
}

struct DesktopColumnPair: Equatable {
    var original: CGFloat
    var translation: CGFloat
    var originalFirst: Bool
    var left: CGFloat { originalFirst ? original : translation }
    var right: CGFloat { originalFirst ? translation : original }

    func share(after drag: CGFloat) -> Double {
        min(70, max(30, ((original + (originalFirst ? drag : -drag)) * 100 / (original + translation)).rounded()))
    }
}

struct DesktopColumnDivider: View {
    let columns: DesktopColumnPair
    @Binding var share: Double
    let color: Color
    @State private var hovered = false
    @State private var start: DesktopColumnPair?

    var body: some View {
        ZStack {
            Rectangle().fill(color.opacity(0.22)).frame(width: 1)
            Capsule().fill(color.opacity(0.75)).frame(width: 4, height: 42)
        }
        .opacity(hovered || start != nil ? 1 : 0)
        .frame(width: 16)
        .contentShape(Rectangle())
        .onHover { inside in
            hovered = inside
            if inside { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
        }
        .onTapGesture(count: 2) { share = 50 }
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if start == nil { start = columns }
                share = (start ?? columns).share(after: value.translation.width)
            }
            .onEnded { _ in start = nil })
        .accessibilityElement()
        .accessibilityLabel("Original column width")
        .accessibilityValue(Text(share / 100, format: .percent))
        .accessibilityAdjustableAction { direction in share = min(70, max(30, share + (direction == .increment ? 5 : -5))) }
        .accessibilityAction(named: "Equal columns") { share = 50 }
        .offset(x: (columns.left - columns.right) / 2)
    }
}

/// An oversized translated paragraph can span pages without another source
/// character. Keep that extra cursor local, scoped to this exact translation.
struct DesktopPageCursor {
    let defaults: UserDefaults
    let key: String

    private func fingerprint(_ anchor: ReadingAnchor, _ text: String) -> String {
        DesktopReadingOptions.key(owner: "\(anchor.chapterID)\u{0}\(anchor.passageID)\u{0}\(anchor.characterOffset)", book: text)
    }

    func save(_ location: DesktopPageLocation, text: String?) {
        guard let text, location.translationOffset != nil || location.anchor.characterOffset == 0 else {
            defaults.removeObject(forKey: key)
            return
        }
        var record: [String: Any] = ["match": fingerprint(location.anchor, text)]
        if let offset = location.translationOffset { record["offset"] = offset }
        defaults.set(record, forKey: key)
    }

    func restore(_ anchor: ReadingAnchor, text: String?) -> DesktopPageLocation? {
        guard let text, let record = defaults.dictionary(forKey: key),
              record["match"] as? String == fingerprint(anchor, text) else { return nil }
        let offset = record["offset"] as? Int
        if let offset, !(0 ..< text.utf16.count).contains(offset) { return nil }
        return .init(anchor: anchor, translationOffset: offset)
    }
}

import SwiftUI
import UIKit
import LeafhourCore

/// Native hold/selection and an independent short contact for sentence seeking.
/// Word paint changes color only: it never replaces text or clears a selection.
struct ReaderListeningText: UIViewRepresentable {
    let text: String
    let preferences: ReaderPreferences
    var wordRange: NSRange? = nil
    var active = false
    var sentenceRange: NSRange? = nil
    var follows = false
    var paragraphHeight: CGFloat? = nil
    var bottomClearance: CGFloat = 0
    var followRevision: UUID? = nil
    var selectionDismissalID: UUID? = nil
    var secondary = false
    var onSeek: ((Int) -> Void)? = nil
    var onSelection: (Bool) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var typeSize
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = ListeningTextView()
        view.onLayout = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }; coordinator?.requestFollow(in: view)
        }
        view.isEditable = false; view.isSelectable = true; view.isScrollEnabled = false
        view.backgroundColor = .clear; view.textContainerInset = .zero; view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        context.coordinator.install(view)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(view, category: ReaderTypography.category(for: typeSize))
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        context.coordinator.parent = self
        context.coordinator.prepareMeasurement(uiView, category: ReaderTypography.category(for: typeSize))
        return context.coordinator.size(uiView, width: width)
    }
    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        if view.selectedRange.length > 0 { coordinator.parent.onSelection(false) }
        coordinator.invalidate(); view.delegate = nil
    }
    @MainActor final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: ReaderListeningText
        private weak var view: UITextView?
        private var tap: ReaderShortTapGestureRecognizer?
        private var selectedAtStart = false
        private var disabled: [UITapGestureRecognizer] = []
        private var text = "", preferences: ReaderPreferences?, category: UIContentSizeCategory?
        private var typographySecondary: Bool?
        private var measuredWidth: CGFloat?, measured: CGSize?
        private struct Paint: Equatable {
            let sentence: NSRange?, word: NSRange?
            let secondary: Bool
        }
        private var paint: Paint?
        private var renderedAccessibilityLanguage: InterfaceLanguage?
        private var accessibilityHasSeek: Bool?
        private var updating = false
        private var followedRange: NSRange?
        private var followedRevision: UUID?
        private struct FollowGeometry: Equatable {
            let width: CGFloat, height: CGFloat, paragraph: CGFloat, clearance: CGFloat
            let insets: UIEdgeInsets
        }
        private var followedGeometry: FollowGeometry?
        private var followScheduled = false
        private var selectionDismissalID: UUID?
        init(_ parent: ReaderListeningText) { self.parent = parent; selectionDismissalID = parent.selectionDismissalID }
        func install(_ view: UITextView) {
            self.view = view
            let tap = ReaderShortTapGestureRecognizer(target: self, action: #selector(seek(_:)))
            tap.cancelsTouchesInView = false; tap.delegate = self; view.addGestureRecognizer(tap); self.tap = tap
        }
        func invalidate() { disabled.forEach { $0.isEnabled = true }; if let tap { view?.removeGestureRecognizer(tap) }; tap = nil }
        func update(_ view: UITextView, category: UIContentSizeCategory) {
            updating = true
            defer { updating = false }
            prepareText(view, category: category)
            if selectionDismissalID != parent.selectionDismissalID {
                selectionDismissalID = parent.selectionDismissalID
                if view.selectedRange.length > 0 {
                    view.selectedRange = NSRange(location: 0, length: 0)
                    view.resignFirstResponder()
                    DispatchQueue.main.async { [weak self] in self?.parent.onSelection(false) }
                }
            }
            updatePaint(view)
            let identifier = parent.secondary ? "reader-listening-comparison" : parent.active ? "reader-listening-active-sentence" : "reader-listening-sentence"
            if view.accessibilityIdentifier != identifier { view.accessibilityIdentifier = identifier }
            let language = InterfaceLanguage.current(), hasSeek = parent.onSeek != nil
            if renderedAccessibilityLanguage != language || accessibilityHasSeek != hasSeek {
                renderedAccessibilityLanguage = language; accessibilityHasSeek = hasSeek
                view.accessibilityCustomActions = !hasSeek ? [] : [UIAccessibilityCustomAction(name: L("从这句朗读"), actionHandler: { [weak self] _ in self?.parent.onSeek?(0); return true })]
            }
            refreshGestures(view)
            if followedRevision != parent.followRevision { followedRange = nil; followedRevision = parent.followRevision }
            if !parent.follows { followedRange = nil }
            else { requestFollow(in: view) }
        }
        /// SwiftUI can measure repeatedly before settling its view graph. Only
        /// changed text metrics belong here, never paint, actions or gestures.
        func prepareMeasurement(_ view: UITextView, category: UIContentSizeCategory) {
            updating = true
            defer { updating = false }
            prepareText(view, category: category)
        }
        private func prepareText(_ view: UITextView, category: UIContentSizeCategory) {
            if text != parent.text || preferences != parent.preferences || self.category != category || typographySecondary != parent.secondary {
                let textChanged = text != parent.text
                text = parent.text; preferences = parent.preferences; self.category = category
                typographySecondary = parent.secondary; measured = nil; paint = nil
                let font = ReaderTypography.font(style: parent.preferences.fontStyle, size: parent.preferences.fontSize * (parent.secondary ? 0.90 : 1),
                    traits: UITraitCollection(preferredContentSizeCategory: category), latin: parent.preferences.latinFont)
                let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = parent.preferences.lineSpacing
                let selection = view.selectedRange
                view.attributedText = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
                if !textChanged, selection.length > 0, NSMaxRange(selection) <= view.attributedText.length { view.selectedRange = selection }
                else if selection.length > 0 {
                    DispatchQueue.main.async { [weak self] in self?.parent.onSelection(false) }
                }
            }
        }
        private func updatePaint(_ view: UITextView) {
            let full = NSRange(location: 0, length: view.textStorage.length)
            let sentence = parent.sentenceRange.flatMap { $0.location >= 0 && NSMaxRange($0) <= full.length ? $0 : nil }
            let word = parent.wordRange.flatMap { $0.length > 0 && $0.location >= 0 && NSMaxRange($0) <= full.length && Range($0, in: text) != nil ? $0 : nil }
            let next = Paint(sentence: sentence, word: word, secondary: parent.secondary)
            guard paint != next else { return }
            paint = next
            view.textStorage.beginEditing()
            view.textStorage.addAttribute(.foregroundColor, value: parent.secondary ? UIColor.label.withAlphaComponent(0.74) : UIColor.label, range: full)
            view.textStorage.removeAttribute(.backgroundColor, range: full)
            if let sentence {
                view.textStorage.addAttribute(.foregroundColor, value: UIColor(Color.leafInk), range: sentence)
            }
            if let word {
                view.textStorage.addAttribute(.foregroundColor, value: UIColor(Color.leafInk), range: word)
            }
            view.textStorage.endEditing()
        }
        func requestFollow(in view: UITextView) {
            guard !followScheduled, parent.follows else { return }
            followScheduled = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.followScheduled = false
                guard let view, self.parent.follows, view.selectedRange.length == 0, !UIAccessibility.isVoiceOverRunning,
                      let sentence = self.parent.sentenceRange else { return }
                self.follow(sentence, in: view)
            }
        }
        private func follow(_ range: NSRange, in view: UITextView) {
            var ancestor = view.superview
            while let node = ancestor, !(node is UIScrollView) { ancestor = node.superview }
            guard let scroll = ancestor as? UIScrollView, !scroll.isDragging, !scroll.isDecelerating,
                  view.bounds.width > 0, view.bounds.height > 0, scroll.bounds.height > 0,
                  NSMaxRange(range) <= view.textStorage.length else { return }
            let geometry = FollowGeometry(width: scroll.bounds.width, height: scroll.bounds.height, paragraph: parent.paragraphHeight ?? view.bounds.height, clearance: parent.bottomClearance, insets: scroll.adjustedContentInset)
            guard followedRange != range || followedGeometry != geometry else { return }
            view.layoutManager.ensureLayout(for: view.textContainer)
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
            guard !rect.isEmpty else { return }
            let usableHeight = max(44, scroll.bounds.height - parent.bottomClearance)
            let sentence = view.convert(rect, to: scroll)
            let pair = view.convert(CGRect(x: 0, y: 0, width: view.bounds.width, height: geometry.paragraph), to: scroll)
            let shortPair = parent.paragraphHeight != nil && pair.height <= usableHeight * 0.78
            let target = shortPair ? pair : sentence
            let maximum = max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let y = min(maximum, max(-scroll.adjustedContentInset.top, target.minY - usableHeight * 0.18))
            // Consume only after native layout and the owning scroll view exist.
            followedRange = range; followedGeometry = geometry
            let safeTop = scroll.contentOffset.y + usableHeight * 0.12
            let safeBottom = scroll.contentOffset.y + usableHeight * 0.88
            if target.minY >= safeTop && target.maxY <= safeBottom { return }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: !UIAccessibility.isReduceMotionEnabled)
        }
        private func refreshGestures(_ view: UITextView) {
            if UIAccessibility.isVoiceOverRunning { disabled.forEach { $0.isEnabled = true }; disabled = []; return }
            // UIKit can install text gestures lazily after the first layout.
            let gestures = (view.gestureRecognizers ?? []) + view.interactions.compactMap { $0 as? UITextInteraction }.flatMap(\.gesturesForFailureRequirements)
            for gesture in gestures.compactMap({ $0 as? UITapGestureRecognizer }) where gesture.numberOfTapsRequired > 1 && gesture.isEnabled {
                disabled.append(gesture); gesture.isEnabled = false
            }
        }
        func size(_ view: UITextView, width: CGFloat) -> CGSize {
            if measuredWidth == width, let measured { return measured }
            measuredWidth = width; let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)); measured = size; return size
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !updating else { return }
            parent.onSelection(textView.selectedRange.length > 0)
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            selectedAtStart = (view?.selectedRange.length ?? 0) > 0
            return !UIAccessibility.isVoiceOverRunning && parent.onSeek != nil && !selectedAtStart && touch.type == .direct
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
        @objc private func seek(_ tap: ReaderShortTapGestureRecognizer) {
            guard tap.state == .ended, tap.isShortTap, !selectedAtStart, view?.selectedRange.length == 0 else { return }
            guard let view else { return }
            let point = tap.location(in: view)
            let glyph = view.layoutManager.glyphIndex(for: point, in: view.textContainer)
            guard glyph < view.layoutManager.numberOfGlyphs else { return }
            let rect = view.layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: view.textContainer)
            guard rect.insetBy(dx: -4, dy: -4).contains(point) else { return }
            parent.onSeek?(view.layoutManager.characterIndexForGlyph(at: glyph))
        }
    }
}

private final class ListeningTextView: UITextView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); onLayout?() }
}

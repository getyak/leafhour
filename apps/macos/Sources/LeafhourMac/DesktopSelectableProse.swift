import AppKit
import LeafhourCore
import SwiftUI

struct DesktopProseSelection: Equatable {
    var range: NSRange
    var rect: CGRect
}

/// Keep the native text system in charge of selecting, copying, links and keyboard selection.
struct DesktopSelectableProse: NSViewRepresentable {
    var text: NSAttributedString
    var sourcePoint: Int?
    var playbackPoint: Int?
    var followsPlayback: Bool
    var selectionReset: UUID? = nil
    var onSelection: (DesktopProseSelection?) -> Void
    var onSourceLine: (CGFloat?) -> Void
    var onPlaybackLine: (CGRect?) -> Void
    var originalTitle: String = ""
    var onOriginal: (() -> Void)? = nil
    var translationDetails: String? = nil
    var status: String? = nil
    var onPassageClick: (() -> Void)? = nil
    var onClearPassage: (() -> Void)? = nil
    var copyPassage: (() -> Void)? = nil
    var visibleText: DesktopVisibleText? = nil
    var sourcePassage: String? = nil
    var emphasis: NSRange? = nil
    var onPoint: ((Int?) -> Void)? = nil

    func makeNSView(context: Context) -> DesktopProseTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = DesktopProseTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        container.containerSize = NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setAccessibilityIdentifier("leafhour-mac-prose")
        return view
    }

    func updateNSView(_ view: DesktopProseTextView, context: Context) {
        view.onSelection = onSelection
        view.onPoint = onPoint
        visibleText?.track(view, passage: sourcePassage)
        view.onSourceLine = onSourceLine
        view.originalTitle = originalTitle
        view.onOriginal = onOriginal
        view.translationDetails = translationDetails
        view.onPassageClick = onPassageClick
        view.onClearPassage = onClearPassage
        view.copyPassage = copyPassage
        view.setAccessibilityLabel(status)
        // TextKit can normalize attributes in storage as lines enter the viewport.
        // Replacing it on every geometry update invalidates the lazy row again.
        if let storage = view.textStorage, view.renderedText?.isEqual(to: text) != true {
            view.renderedText = NSAttributedString(attributedString: text)
            let selection = view.selectedRange()
            let sameText = storage.string == text.string
            view.setEmphasis(nil)
            view.applyingDocument = true
            storage.setAttributedString(text)
            if sameText, selection.length > 0, NSMaxRange(selection) <= storage.length {
                view.setSelectedRange(selection)
            }
            view.applyingDocument = false
            view.invalidateIntrinsicContentSize()
        }
        if view.selectionReset != selectionReset {
            view.selectionReset = selectionReset
            view.clearSelection()
        }
        view.setEmphasis(emphasis)
        view.sourcePoint = sourcePoint
        view.playbackPoint = playbackPoint
        view.followsPlayback = followsPlayback
        view.onPlaybackLine = onPlaybackLine
        view.reportLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: DesktopProseTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let layout = view.layoutManager, let container = view.textContainer else { return nil }
        if container.containerSize.width != width { container.containerSize.width = width }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: max(1, ceil(layout.usedRect(for: container).maxY)))
    }
}

final class DesktopProseTextView: NSTextView {
    var onSelection: ((DesktopProseSelection?) -> Void)?
    var onSourceLine: ((CGFloat?) -> Void)?
    var sourcePoint: Int?
    var playbackPoint: Int?
    var followsPlayback = false
    var onPlaybackLine: ((CGRect?) -> Void)?
    var selectionReset: UUID?
    var originalTitle = ""
    var onOriginal: (() -> Void)?
    var translationDetails: String?
    var onPassageClick: (() -> Void)?
    var onClearPassage: (() -> Void)?
    var copyPassage: (() -> Void)?
    private var layoutReportPending = false
    private var reportedPlaybackLine: CGRect?
    var onPoint: ((Int?) -> Void)?
    var sourcePassage: String?
    private var hoverArea: NSTrackingArea?
    private var emphasis: NSRange?
    var renderedText: NSAttributedString?
    var applyingDocument = false
    private var trackingMouse = false
    private var trackingTextAction = false
    private var clearingSelection = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !trackingMouse, let onPoint, let manager = layoutManager, let container = textContainer else { return }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = manager.glyphIndex(for: point, in: container)
        guard glyph < manager.numberOfGlyphs, manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(point)
            else { onPoint(nil); return }
        onPoint(manager.characterIndexForGlyph(at: glyph))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPoint?(nil)
    }

    func setEmphasis(_ range: NSRange?) {
        guard range != emphasis, let manager = layoutManager else { return }
        if let emphasis, NSMaxRange(emphasis) <= (string as NSString).length {
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: emphasis)
        }
        emphasis = range
        if let range, NSMaxRange(range) <= (string as NSString).length {
            manager.addTemporaryAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.14),
                                          forCharacterRange: range)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let standard = super.menu(for: event)
        guard onOriginal != nil || translationDetails != nil else { return standard }
        let menu = standard?.copy() as? NSMenu ?? NSMenu()
        if menu.numberOfItems > 0 { menu.insertItem(.separator(), at: 0) }
        if onOriginal != nil {
            let original = NSMenuItem(title: originalTitle, action: #selector(toggleOriginal(_:)), keyEquivalent: "")
            original.target = self
            menu.insertItem(original, at: 0)
        }
        if let translationDetails {
            let details = NSMenuItem(title: translationDetails, action: nil, keyEquivalent: "")
            details.isEnabled = false
            menu.insertItem(details, at: 0)
        }
        return menu
    }

    @objc private func toggleOriginal(_ sender: Any?) { onOriginal?() }

    override func mouseDown(with event: NSEvent) {
        trackingMouse = true
        trackingTextAction = false
        onSelection?(nil)
        super.mouseDown(with: event)
        trackingMouse = false
        reportSelection()
        guard !trackingTextAction, selectedRange().length == 0, event.clickCount == 1,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let end = window?.mouseLocationOutsideOfEventStream,
              hypot(end.x - event.locationInWindow.x, end.y - event.locationInWindow.y) <= 4 else { return }
        onPassageClick?()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if trackingMouse && ranges.contains(where: { $0.rangeValue.length > 0 }) { trackingTextAction = true }
        if !applyingDocument && !trackingMouse && !clearingSelection && !stillSelecting { reportSelection() }
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        trackingTextAction = true
        super.clicked(onLink: link, at: charIndex)
    }

    override func copy(_ sender: Any?) {
        if selectedRange().length == 0, let copyPassage { copyPassage() }
        else { super.copy(sender) }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)), copyPassage != nil { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result {
            // The floating buttons get the mouse event before focus moves.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window?.firstResponder !== self else { return }
                self.clearSelection()
                self.onSelection?(nil)
            }
        }
        return result
    }

    override func cancelOperation(_ sender: Any?) {
        if selectedRange().length > 0 {
            clearSelection()
            onSelection?(nil)
        } else if let onClearPassage { onClearPassage() }
        else { super.cancelOperation(sender) }
    }

    func clearSelection() {
        let range = selectedRange()
        guard range.length > 0 else { return }
        clearingSelection = true
        setSelectedRange(NSRange(location: range.location, length: 0))
        clearingSelection = false
    }

    override func layout() {
        super.layout()
        reportLayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { reportLayout() }
    }

    func reportLayout() {
        guard !layoutReportPending, sourcePoint != nil || playbackPoint != nil || reportedPlaybackLine != nil else { return }
        layoutReportPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutReportPending = false
            if let line = self.line(at: self.sourcePoint) { self.onSourceLine?(line.minY) }
            let playbackLine = self.line(at: self.playbackPoint)
            if self.reportedPlaybackLine != playbackLine {
                self.reportedPlaybackLine = playbackLine
                self.onPlaybackLine?(playbackLine)
            }
            if let playbackLine, self.followsPlayback { self.follow(playbackLine) }
        }
    }

    private func line(at offset: Int?) -> CGRect? {
        guard let offset, let layout = layoutManager, let container = textContainer,
              offset >= 0, offset < (string as NSString).length, bounds.width > 1 else { return nil }
        layout.ensureLayout(for: container)
        let glyph = layout.glyphRange(forCharacterRange: NSRange(location: offset, length: 1), actualCharacterRange: nil)
        guard glyph.length > 0, glyph.location < layout.numberOfGlyphs else { return nil }
        return layout.lineFragmentUsedRect(forGlyphAt: glyph.location, effectiveRange: nil)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    private func follow(_ line: CGRect) {
        guard let scroll = enclosingScrollView, window != nil else { return }
        let clip = scroll.contentView
        let visible = clip.bounds
        guard visible.height > 1 else { return }
        let y = clip.convert(CGPoint(x: line.minX, y: line.midY), from: self).y
        guard let origin = Self.playbackScrollOrigin(lineY: y, visible: visible, flipped: clip.isFlipped) else { return }
        var target = visible
        target.origin.y = origin
        let constrained = clip.constrainBoundsRect(target).origin
        guard abs(constrained.y - visible.minY) > 0.5 else { return }
        clip.scroll(to: constrained)
        scroll.reflectScrolledClipView(clip)
    }

    static func playbackScrollOrigin(lineY: CGFloat, visible: CGRect, flipped: Bool) -> CGFloat? {
        // Keep the line visible without moving the page on each spoken word.
        let topInset = min(34, visible.height * 0.12)
        let bottomInset = min(66, visible.height * 0.20)
        let fromTop = flipped ? lineY - visible.minY : visible.maxY - lineY
        guard fromTop < topInset || fromTop > visible.height - bottomInset else { return nil }
        let readingLine = visible.height * 0.30
        return flipped ? lineY - readingLine : lineY - (visible.height - readingLine)
    }

    private func reportSelection() {
        guard window?.firstResponder === self else { return }
        let range = selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length,
              let layout = layoutManager, let container = textContainer else {
            onSelection?(nil)
            return
        }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        // Anchor the tools to the first line even when the selection spans several.
        var fragment = NSRange()
        _ = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &fragment)
        let firstLine = NSIntersectionRange(fragment, glyphs)
        let rect = layout.boundingRect(forGlyphRange: firstLine, in: container)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        onSelection?(DesktopProseSelection(range: range, rect: rect))
    }
}

/// AppKit layout uses the same projection and character offsets as narration.
struct DesktopProseDocument {
    let text: NSAttributedString

    init(narration: DesktopNarrationText, font: NSFont, lineSpacing: CGFloat, color: NSColor) {
        let displayed = narration.displayedText
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        let result = NSMutableAttributedString(string: displayed, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph, .kern: 0.06
        ])
        for run in narration.markdown?.runs ?? [] {
            let range = NSIntersectionRange(run.range, NSRange(location: 0, length: result.length))
            guard range.length > 0 else { continue }
            var styled = run.style.code ? NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular) : font
            if run.style.bold || run.style.heading > 0 { styled = NSFontManager.shared.convert(styled, toHaveTrait: .boldFontMask) }
            if run.style.italic { styled = NSFontManager.shared.convert(styled, toHaveTrait: .italicFontMask) }
            result.addAttribute(.font, value: styled, range: range)
            if run.style.strikethrough { result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
            if let link = run.style.link, let url = URL(string: link),
               let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
                result.addAttribute(.link, value: url, range: range)
            }
        }
        text = result
    }
}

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
    var highlight: NSRange?
    var highlightColor: NSColor
    var sourcePoint: Int?
    var selectionReset: UUID? = nil
    var onSelection: (DesktopProseSelection?) -> Void
    var onSourceLine: (CGFloat?) -> Void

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
        view.onSourceLine = onSourceLine
        if let storage = view.textStorage, !storage.isEqual(to: text) {
            let selection = view.selectedRange()
            let sameText = storage.string == text.string
            storage.setAttributedString(text)
            if sameText, selection.length > 0, NSMaxRange(selection) <= storage.length {
                view.setSelectedRange(selection)
            }
            view.invalidateIntrinsicContentSize()
        }
        if view.selectionReset != selectionReset {
            view.selectionReset = selectionReset
            view.clearSelection()
        }
        view.setSpokenRange(highlight, color: highlightColor)
        view.sourcePoint = sourcePoint
        view.reportSourceLine()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: DesktopProseTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let layout = view.layoutManager, let container = view.textContainer else { return nil }
        container.containerSize.width = width
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: max(1, ceil(layout.usedRect(for: container).maxY)))
    }
}

final class DesktopProseTextView: NSTextView {
    var onSelection: ((DesktopProseSelection?) -> Void)?
    var onSourceLine: ((CGFloat?) -> Void)?
    var sourcePoint: Int?
    var selectionReset: UUID?
    private var trackingMouse = false
    private var clearingSelection = false
    private var highlighted: NSRange?
    private var highlightColor: NSColor?

    override func mouseDown(with event: NSEvent) {
        trackingMouse = true
        onSelection?(nil)
        super.mouseDown(with: event)
        trackingMouse = false
        reportSelection()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !trackingMouse && !clearingSelection && !stillSelecting { reportSelection() }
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
        } else { super.cancelOperation(sender) }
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
        reportSourceLine()
    }

    func setSpokenRange(_ range: NSRange?, color: NSColor) {
        guard highlighted != range || highlightColor != color, let layout = layoutManager else { return }
        let length = (string as NSString).length
        if let highlighted, NSMaxRange(highlighted) <= length {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: highlighted)
        }
        highlighted = range
        highlightColor = color
        if let range, NSMaxRange(range) <= length {
            layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        }
    }

    func reportSourceLine() {
        guard let offset = sourcePoint, let layout = layoutManager, let container = textContainer,
              offset >= 0, offset < (string as NSString).length, bounds.width > 1 else { return }
        layout.ensureLayout(for: container)
        let glyph = layout.glyphRange(forCharacterRange: NSRange(location: offset, length: 1), actualCharacterRange: nil)
        guard glyph.length > 0, glyph.location < layout.numberOfGlyphs else { return }
        let line = layout.lineFragmentUsedRect(forGlyphAt: glyph.location, effectiveRange: nil)
        let y = line.minY + textContainerOrigin.y
        DispatchQueue.main.async { [weak self] in
            guard self?.sourcePoint == offset else { return }
            self?.onSourceLine?(y)
        }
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
        let displayed = narration.markdown != nil && narration.text.hasSuffix("\n")
            ? String(narration.text.dropLast()) : narration.text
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

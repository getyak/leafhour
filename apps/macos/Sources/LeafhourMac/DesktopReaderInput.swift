import AppKit
import LeafhourCore
import SwiftUI

enum DesktopReadingStep: Equatable {
    case page(Int), line(Int), paragraph(Int), sentence(Int)

    static func key(_ code: UInt16, mode: DesktopReadingOptions.Mode, modifiers: NSEvent.ModifierFlags = []) -> Self? {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        if code == 49 && flags == .shift { return .page(-1) }
        guard flags.isEmpty else { return nil }
        switch code {
        case 49, 121: return .page(1) // Space, Page Down
        case 116: return .page(-1)
        case 123, 124:
            let direction = code == 123 ? -1 : 1
            return mode == .focus ? .sentence(direction) : .page(direction)
        case 125, 126:
            let direction = code == 126 ? -1 : 1
            switch mode {
            case .pages: return .page(direction)
            case .scroll: return .line(direction)
            case .focus: return .paragraph(direction)
            }
        default: return nil
        }
    }
}

// Resolve the scroll view from inside the chapter, never from the window's
// first scroll view (which may be the contents, notes or conversation).
@MainActor final class DesktopChapterScroll {
    static let headingInset: CGFloat = 43
    weak var marker: NSView?

    enum Result { case moved, boundary, unavailable }

    func move(direction: Int, line: Bool) -> Result {
        guard let scroll = marker?.enclosingScrollView, let document = scroll.documentView else { return .unavailable }
        let clip = scroll.contentView
        let height = clip.bounds.height - scroll.contentInsets.top - scroll.contentInsets.bottom
        guard height > 0 else { return .unavailable }
        let distance = line ? min(48, height / 2) : max(height / 2, height - 48)
        var proposed = clip.bounds
        proposed.origin.y += (document.isFlipped ? 1 : -1) * CGFloat(direction) * distance
        let target = clip.constrainBoundsRect(proposed).origin
        // Opening a chapter aligns its heading to the top. The decorative
        // space above it should never consume a backward page turn.
        let remaining = abs(target.y - clip.bounds.minY)
        if !line && direction < 0 && remaining < distance && remaining <= Self.headingInset + 0.5 {
            return .boundary
        }
        guard remaining >= 0.5 else { return .boundary }
        // Commit each distinct key press immediately, even when two arrive
        // before SwiftUI's next layout pass.
        clip.scroll(to: target)
        scroll.reflectScrolledClipView(clip)
        return .moved
    }
}

struct DesktopChapterScrollMarker: NSViewRepresentable {
    let owner: DesktopChapterScroll
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { owner.marker = view }
}

struct DesktopPageSwipe {
    private var state = PageTurnSwipeState()

    var pull: CGFloat { CGFloat(state.pull) }

    mutating func consume(x dx: CGFloat, y dy: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                          timestamp: TimeInterval = 0, width: CGFloat = 390) -> Int? {
        let mapped: PageTurnSwipeState.Phase
        if phase.contains(.began) { mapped = .began }
        else if phase.contains(.cancelled) { mapped = .cancelled }
        else if phase.contains(.ended) { mapped = .ended }
        else if phase.contains(.changed) || !momentum.isEmpty { mapped = .changed }
        else { return nil }
        return state.consume(deltaX: Double(dx), deltaY: Double(dy), phase: mapped,
                             momentum: !momentum.isEmpty, timestamp: timestamp, width: Double(width))
    }
}

/// Routes trackpad scroll events through the shared swipe rule while an active
/// text selection or another responder keeps page turns blocked.
struct DesktopPageGestureRouter {
    private var swipe = DesktopPageSwipe()

    var pull: CGFloat { swipe.pull }

    mutating func reset() { swipe = DesktopPageSwipe() }

    mutating func consume(blocked: Bool, x dx: CGFloat, y dy: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                          timestamp: TimeInterval = 0, width: CGFloat = 390) -> Int? {
        guard !blocked else {
            reset()
            return nil
        }
        let direction = swipe.consume(x: dx, y: dy, phase: phase, momentum: momentum, timestamp: timestamp, width: width)
        if direction != nil || phase.contains(.ended) || phase.contains(.cancelled) || !momentum.isEmpty {
            reset()
        }
        return direction
    }
}

/// Observe only the reader window. Never claim key events from editors, controls,
/// modal sheets, active text selections or a different window (including the player).
struct DesktopReaderInput: NSViewRepresentable {
    var mode: DesktopReadingOptions.Mode
    var enabled: Bool
    var ready: Bool
    var pageWidth: CGFloat = 0
    var step: (DesktopReadingStep) -> Void
    var pull: (CGFloat) -> Void
    var showShortcuts: () -> Void
    var preview: (Bool) -> Void
    var reveal: (Bool) -> Void

    @MainActor static func blocksPageTurn(for responder: NSResponder?) -> Bool {
        if let text = responder as? NSTextView {
            return !(text is DesktopProseTextView) || text.isEditable || text.selectedRange().length != 0
        }
        return responder is NSControl
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    final class Surface: NSView {
        var input: DesktopReaderInput?
        private var monitor: Any?
        private var pages = DesktopPageGestureRouter()
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .flagsChanged, .mouseMoved]) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let input, let window, event.window === window, window.isKeyWindow else { return false }
            let point = convert(event.locationInWindow, from: nil)
            let top = isFlipped ? point.y : bounds.height - point.y
            if event.type == .mouseMoved {
                if top < 30 { input.reveal(true) }
                else if top > 95 { input.reveal(false) }
                return false
            }
            if event.type == .flagsChanged {
                input.preview(input.enabled && event.modifierFlags.intersection([.command,.option,.control,.shift]) == .option)
                return false
            }
            if pages.pull != 0 && (event.type == .keyDown || !bounds.contains(point)
                || event.phase.contains(.cancelled)) {
                pages.reset()
                input.pull(0)
            }
            guard input.enabled, window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command,.option,.control]).isEmpty else { return false }
            let blocked = DesktopReaderInput.blocksPageTurn(for: window.firstResponder)
            if blocked && event.type != .scrollWheel { return false }
            if event.type == .scrollWheel, !event.modifierFlags.contains(.shift), input.mode == .pages, bounds.contains(point), event.hasPreciseScrollingDeltas {
                let pageWidth = input.pageWidth > 0 ? input.pageWidth : bounds.width
                let direction = pages.consume(blocked: blocked, x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                              phase: event.phase, momentum: event.momentumPhase,
                                              timestamp: event.timestamp, width: pageWidth)
                input.pull(pages.pull)
                if let direction {
                    input.pull(0)
                    input.step(.page(direction))
                    return true
                }
                if event.phase.contains(.ended) || event.phase.contains(.cancelled) || !event.momentumPhase.isEmpty {
                    input.pull(0)
                }
            }
            guard event.type == .keyDown else { return false }
            if event.characters == "?" || event.characters == "？" {
                if !event.isARepeat { input.showShortcuts() }
                return true
            }
            guard input.ready, let step = DesktopReadingStep.key(event.keyCode, mode: input.mode, modifiers: event.modifierFlags) else { return false }
            if case .line = step { input.step(step) }
            else if !event.isARepeat { input.step(step) }
            return true
        }
    }
}

struct DesktopPageEdge: View {
    var previous: Bool
    var action: () -> Void
    @Environment(\.isFocused) private var focused
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.title2).opacity(hovered || focused ? 0.75 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(previous ? Text("Previous page") : Text("Next page"))
        .accessibilityIdentifier(previous ? "mac-previous-page" : "mac-next-page")
    }
}

struct DesktopReadingActions: FocusedValueKey {
    typealias Value = DesktopReadingActions
    let mode: DesktopReadingOptions.Mode
    let immersive: Bool
    var showShortcuts: () -> Void
    var toggle: () -> Void
    var step: (DesktopReadingStep) -> Void
}

extension FocusedValues {
    var desktopReadingActions: DesktopReadingActions? {
        get { self[DesktopReadingActions.self] }
        set { self[DesktopReadingActions.self] = newValue }
    }
}

struct DesktopReadingCommands: Commands {
    @FocusedValue(\.desktopReadingActions) private var reader

    var body: some Commands {
        CommandMenu("Reading") {
            Button(reader?.immersive == true ? "Exit immersive reading" : "Immersive reading") { reader?.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(reader == nil)
            Button("Reading shortcuts") { reader?.showShortcuts() }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(reader == nil)
            if let reader {
                Divider()
                Button(reader.mode == .pages ? "Previous page" : "Previous screen") { reader.step(.page(-1)) }
                Button(reader.mode == .pages ? "Next page" : "Next screen") { reader.step(.page(1)) }
            }
            if let reader, reader.mode == .focus {
                Divider()
                Button("Previous paragraph") { reader.step(.paragraph(-1)) }
                Button("Next paragraph") { reader.step(.paragraph(1)) }
                Button("Previous sentence") { reader.step(.sentence(-1)) }
                Button("Next sentence") { reader.step(.sentence(1)) }
            }
        }
    }
}

struct DesktopReadingShortcuts: View {
    let mode: DesktopReadingOptions.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reading shortcuts").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                row(mode == .pages ? "Next page" : "Next screen", "Space  ·  Page Down")
                row(mode == .pages ? "Previous page" : "Previous screen", "⇧ Space  ·  Page Up")
                if mode == .focus {
                    row("Previous / next sentence", "←   →")
                    row("Previous / next paragraph", "↑   ↓")
                } else {
                    row(mode == .pages ? "Previous / next page" : "Previous / next screen", "←   →")
                    row(mode == .pages ? "Previous / next page" : "Scroll up / down", "↑   ↓")
                }
                Divider()
                row("Previous / next chapter", "⌥⌘←   ⌥⌘→")
                row("Contents", "⌥⌘1")
                row("Find in Book", "⌘F")
                row("Immersive reading", "⇧⌘I")
                row("Reading Conversation", "⌘J")
                row("Pause / resume narration", "⇧⌘P")
                row("Reading shortcuts", "?   ⌘/")
            }
        }
        .padding(18).fixedSize()
    }

    private func row(_ title: LocalizedStringKey, _ keys: LocalizedStringKey) -> some View {
        GridRow {
            Text(title)
            Text(keys).monospacedDigit().foregroundStyle(.secondary).gridColumnAlignment(.trailing)
        }
    }
}

import AppKit
import SwiftUI

enum DesktopReadingStep: Equatable {
    case page(Int), paragraph(Int), sentence(Int)

    static func key(_ code: UInt16, mode: DesktopReadingOptions.Mode) -> Self? {
        switch (mode, code) {
        case (.pages, 123), (.pages, 116): .page(-1)
        case (.pages, 124), (.pages, 121): .page(1)
        case (.focus, 126): .paragraph(-1)
        case (.focus, 125): .paragraph(1)
        case (.focus, 123): .sentence(-1)
        case (.focus, 124): .sentence(1)
        default: nil
        }
    }
}

struct DesktopPageSwipe {
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var finished = false

    mutating func consume(x dx: CGFloat, y dy: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase) -> Int? {
        guard momentum.isEmpty else { return nil }
        if phase.contains(.began) { self = Self() }
        guard !finished, phase.contains(.began) || phase.contains(.changed) else { return nil }
        x += dx
        y += abs(dy)
        if y > 12 && y > abs(x) { finished = true }
        guard !finished, abs(x) >= 45, abs(x) > 1.6 * y else { return nil }
        finished = true
        return x < 0 ? 1 : -1
    }
}

/// Observe only the reader window. Never claim key events from editors, controls,
/// modal sheets, active text selections or a different window (including the player).
struct DesktopReaderInput: NSViewRepresentable {
    var mode: DesktopReadingOptions.Mode
    var enabled: Bool
    var step: (DesktopReadingStep) -> Void
    var preview: (Bool) -> Void
    var reveal: (Bool) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    final class Surface: NSView {
        var input: DesktopReaderInput?
        private var monitor: Any?
        private var swipe = DesktopPageSwipe()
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
            guard input.enabled, window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty else { return false }
            if let text = window.firstResponder as? NSTextView {
                guard text is DesktopProseTextView, !text.isEditable, text.selectedRange().length == 0 else { return false }
            } else if window.firstResponder is NSControl { return false }
            if event.type == .scrollWheel, input.mode == .pages, bounds.contains(point), event.hasPreciseScrollingDeltas {
                if let direction = swipe.consume(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                                 phase: event.phase, momentum: event.momentumPhase) {
                    input.step(.page(direction))
                    return true
                }
            }
            guard event.type == .keyDown, let step = DesktopReadingStep.key(event.keyCode, mode: input.mode) else { return false }
            if !event.isARepeat { input.step(step) }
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
            if let reader, reader.mode == .pages {
                Divider()
                Button("Previous page") { reader.step(.page(-1)) }
                Button("Next page") { reader.step(.page(1)) }
            } else if let reader, reader.mode == .focus {
                Divider()
                Button("Previous paragraph") { reader.step(.paragraph(-1)) }
                Button("Next paragraph") { reader.step(.paragraph(1)) }
                Button("Previous sentence") { reader.step(.sentence(-1)) }
                Button("Next sentence") { reader.step(.sentence(1)) }
            }
        }
    }
}

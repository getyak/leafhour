import UIKit
import OSLog
import LeafhourCore

/// A recognized upward drag owns its whole touch, including a later reversal.
/// Cancelling never resets the recognizer while that finger is still down.
@MainActor private final class ReaderAIPullPanRecognizer: UIPanGestureRecognizer {
    var onAdditionalContact: (() -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.count != 1 || event.allTouches?.count != 1 { onAdditionalContact?() }
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if event.allTouches?.count != 1 { onAdditionalContact?() }
        super.touchesMoved(touches, with: event)
    }
    func rejectCurrentTouch() {
        if state == .began || state == .changed { state = .cancelled }
        else if state == .possible { state = .failed }
    }
}

/// Paged-only input. PDFKit retains its scroll/zoom recognizers and delegates.
@MainActor final class ReaderAIPullGestureHandler: NSObject, UIGestureRecognizerDelegate {
    private weak var view: UIView?
    private weak var touchWindow: UIWindow?
    private let blocked: () -> Bool
    private let context: () -> String?
    private let readingRect: () -> CGRect
    private let onBegin: () -> Bool
    private let onChange: (ReaderAIPullVisual) -> Void
    private let onCommit: () -> Void
    private let onCancel: () -> Void
    private let pan = ReaderAIPullPanRecognizer()
    var recognizer: UIPanGestureRecognizer { pan }
    private var snapshot: (context: String, bounds: CGRect, reading: CGRect, windowBounds: CGRect, safeArea: UIEdgeInsets)?
    private var pull = ReaderAIPullState()
    private(set) var ownsTouch = false
    private var enabled = false
    private var invalidated = false
    private var publication = UUID()
    private var resignObserver: NSObjectProtocol?

    init(view: UIView, blocked: @escaping () -> Bool, context: @escaping () -> String?, readingRect: @escaping () -> CGRect,
         onBegin: @escaping () -> Bool, onChange: @escaping (ReaderAIPullVisual) -> Void,
         onCommit: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.view = view; self.blocked = blocked; self.context = context; self.readingRect = readingRect
        self.onBegin = onBegin; self.onChange = onChange; self.onCommit = onCommit; self.onCancel = onCancel
        super.init()
        pan.addTarget(self, action: #selector(panned(_:)))
        pan.minimumNumberOfTouches = 1; pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false; pan.delegate = self; pan.isEnabled = false
        pan.onAdditionalContact = { [weak self] in self?.rejectAdditionalContact() }
        view.addGestureRecognizer(pan)
        resignObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }
    deinit { if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) } }

    private func trace(_ event: String) {
        #if DEBUG
        guard Bundle.main.bundleIdentifier == "org.leafhour.reader.voice.testing",
              ProcessInfo.processInfo.arguments.contains("--reader-voice-ui") else { return }
        Logger(subsystem: "org.leafhour.get454", category: "gesture").notice("\(event, privacy: .public)")
        #endif
    }
    func configure(enabled: Bool) {
        self.enabled = enabled && !invalidated
        if !self.enabled || snapshot != nil && !isCurrent { cancel() }
        if pan.isEnabled != self.enabled { pan.isEnabled = self.enabled }
    }
    private var isCurrent: Bool {
        guard enabled, !invalidated, !blocked(), !UIAccessibility.isVoiceOverRunning,
              UIApplication.shared.applicationState == .active, let view, let window = touchWindow,
              view.window === window, let snapshot else { return false }
        return snapshot.context == context() && snapshot.bounds == view.bounds && snapshot.reading == readingRect()
            && snapshot.windowBounds == window.bounds && snapshot.safeArea == window.safeAreaInsets
    }
    /// Called for the initial contact, before any direction or capture is claimed.
    @discardableResult func prepare(point: CGPoint, hitView: UIView?) -> Bool {
        guard !ownsTouch else { rejectAdditionalContact(); return false }
        snapshot = nil; touchWindow = nil
        trace("prepare enabled=\(enabled) blocked=\(blocked()) active=\(UIApplication.shared.applicationState.rawValue)")
        guard enabled, !invalidated, !blocked(), !UIAccessibility.isVoiceOverRunning,
              UIApplication.shared.applicationState == .active, let view, let window = view.window,
              let source = context(), !ReaderEdgeTapHandler.isLink(at: point, in: view) else { return false }
        trace("prepare source valid")
        let body = readingRect(), screenPoint = view.convert(point, to: window)
        // Lower reading body, excluding side system gestures and the home edge.
        let safe = window.bounds.inset(by: UIEdgeInsets(top: 20, left: 20, bottom: max(34, window.safeAreaInsets.bottom + 12), right: 20))
        guard body.width > 0, body.height > 0, body.contains(point),
              point.y >= body.minY + body.height * 0.55, safe.contains(screenPoint) else { return false }
        var target = hitView
        while let current = target, current !== view {
            if current is UIControl { return false }
            target = current.superview
        }
        trace("prepare geometry accepted")
        snapshot = (source, view.bounds, body, window.bounds, window.safeAreaInsets); touchWindow = window
        return true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.type == .direct else { return false }
        return prepare(point: touch.location(in: view), hitView: touch.view)
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        start(translation: pan.translation(in: touchWindow), velocity: pan.velocity(in: touchWindow))
    }
    @discardableResult func start(translation: CGPoint, velocity: CGPoint = .zero) -> Bool {
        trace("start current=\(isCurrent) dx=\(translation.x) dy=\(translation.y) vy=\(velocity.y)")
        // UIKit asks once, sometimes before the pan has accumulated any points.
        // Direction can claim the touch; only the later distance can open audio.
        let up = -translation.y
        let upward = up > 8 ? up > abs(translation.x) * 1.6 : velocity.y < 0 && -velocity.y > abs(velocity.x) * 1.6
        guard isCurrent, upward else { snapshot = nil; touchWindow = nil; return false }
        guard onBegin() else { trace("root rejected begin"); snapshot = nil; touchWindow = nil; return false }
        trace("root accepted begin current=\(isCurrent)")
        // The root freezes context at begin. It must not change reading layout.
        guard isCurrent else { cancelPreviewAfterRejectedBegin(); return false }
        ownsTouch = true; publication = UUID(); pull.begin(eligible: true)
        _ = pull.change(up: Double(max(0, up)), across: Double(translation.x), velocity: Double(-velocity.y)); publish(pull.visual)
        return true
    }
    private func cancelPreviewAfterRejectedBegin() {
        ownsTouch = true; cancel()
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, let view, let owner = other.view,
              owner === view || owner.isDescendant(of: view) else { return false }
        return other is UILongPressGestureRecognizer
            || (other as? UITapGestureRecognizer).map { $0.numberOfTapsRequired > 1 } == true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // A one-finger pinch stays possible until lift. Waiting for it to fail
        // would defer the whole preview until release. Leave pinch eligible;
        // the second contact immediately revokes this single-touch owner.
        guard gestureRecognizer === pan, other is UIPinchGestureRecognizer,
              let view, let owner = other.view else { return false }
        return owner === view || owner.isDescendant(of: view)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, enabled, let view, let scroll = other.view as? UIScrollView,
              scroll === view || scroll.isDescendant(of: view) else { return false }
        return other === scroll.panGestureRecognizer
    }
    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        consume(state: pan.state, translation: pan.translation(in: touchWindow), velocity: pan.velocity(in: touchWindow))
    }
    func consume(state: UIGestureRecognizer.State, translation: CGPoint, velocity: CGPoint = .zero) {
        guard ownsTouch else { return }
        trace("consume state=\(state.rawValue) current=\(isCurrent) dy=\(translation.y)")
        guard isCurrent else { cancel(); return }
        switch state {
        case .began, .changed:
            let value = pull.change(up: Double(-translation.y), across: Double(translation.x), velocity: Double(-velocity.y))
            if !value.isTracking { cancel(); return }
            publish(value)
        case .ended:
            let value = pull.change(up: Double(-translation.y), across: Double(translation.x), velocity: Double(-velocity.y))
            let committed = pull.end()
            ownsTouch = false; snapshot = nil; touchWindow = nil; publication = UUID()
            onChange(ReaderAIPullVisual(distance: value.distance, isArmed: value.isArmed, isTracking: false, velocity: value.velocity))
            if committed { onCommit() } else { onCancel() }
        case .cancelled, .failed: cancel()
        default: break
        }
    }
    private func publish(_ visual: ReaderAIPullVisual) {
        let token = publication
        DispatchQueue.main.async { [weak self] in
            guard let self, self.publication == token, self.ownsTouch, self.isCurrent, self.pull.visual == visual else { return }
            self.onChange(visual)
        }
    }
    func rejectAdditionalContact() { cancel(); pan.rejectCurrentTouch() }
    func cancel() {
        let wasOwned = ownsTouch
        ownsTouch = false; pull.cancel(); snapshot = nil; touchWindow = nil
        publication = UUID(); let token = publication
        pan.rejectCurrentTouch()
        guard wasOwned else { return }
        // configure/cancel may run inside updateUIView. Publish outside that graph.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.publication == token, !self.ownsTouch else { return }
            self.onChange(.idle); self.onCancel()
        }
    }
    func invalidate() {
        cancel(); invalidated = true; enabled = false
        pan.onAdditionalContact = nil; pan.delegate = nil; pan.isEnabled = false
        view?.removeGestureRecognizer(pan); view = nil
    }
}

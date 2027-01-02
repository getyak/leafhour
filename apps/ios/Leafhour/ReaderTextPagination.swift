import UIKit
import LeafhourCore

struct ReaderPagePosition: Equatable {
    let index: Int
    let count: Int
    let chapterIndex: Int
    var isChapterComplete = true
}
enum ReaderPageDirection: Equatable { case previous, next }

/// Current-chapter screen origins derived from the real TextKit layout. Source
/// anchors remain the persisted position; these offsets are disposable geometry.
struct ReaderTextPagination {
    let origins: [CGFloat]
    @MainActor init(textView: UITextView, readingTop: CGFloat, bottomInset: CGFloat) {
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        textView.layoutIfNeeded()
        let minimum = -textView.adjustedContentInset.top
        let firstFont = textView.attributedText.length > 0 ? textView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil
        let defaultLine = (textView.font ?? firstFont ?? UIFont.preferredFont(forTextStyle: .body)).lineHeight
        let height = max(1, max(defaultLine, textView.bounds.height - readingTop - bottomInset))
        var result = [minimum]
        textView.layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: textView.layoutManager.numberOfGlyphs)) { _, used, _, glyphs, _ in
            guard glyphs.length > 0, used.height > 0, let current = result.last else { return }
            let start = used.minY + textView.textContainerInset.top - readingTop
            let end = used.maxY + textView.textContainerInset.top - readingTop
            guard end > current + height + 0.5 else { return }
            // Start the first line that cannot fit on a new screen. A forced
            // contentSize-derived final offset can put that screen mid-glyph.
            if start > current + 0.5 { result.append(start) }
            // Only a line containing an oversized attachment may be sliced.
            // Ordinary source lines retain a real line boundary as their origin.
            let characters = textView.layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var hasAttachment = false
            textView.attributedText.enumerateAttribute(.attachment, in: characters) { attachment, _, stop in
                if attachment != nil { hasAttachment = true; stop.pointee = true }
            }
            if hasAttachment {
                while let origin = result.last, end > origin + height + 0.5 {
                    result.append(origin + height)
                }
            }
        }
        origins = result
    }
    func index(at offset: CGFloat) -> Int {
        var lower = 0, upper = origins.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if origins[middle] <= offset + 0.5 { lower = middle + 1 } else { upper = middle }
        }
        return max(0, lower - 1)
    }
    func destination(_ direction: ReaderPageDirection, from offset: CGFloat) -> CGFloat? {
        let current = index(at: offset)
        if direction == .previous, offset > origins[current] + 1 { return origins[current] }
        let next = current + (direction == .next ? 1 : -1)
        return origins.indices.contains(next) ? origins[next] : nil
    }
}

@MainActor
final class ReaderPageTurnGestureHandler: NSObject, UIGestureRecognizerDelegate {
    private weak var view: UIView?
    private let blocked: () -> Bool
    private let onTurn: (ReaderPageDirection) -> Void
    private let prioritizesScrollViewPans: Bool
    var onBegin: ((ReaderPageDirection) -> Bool)?
    var onChange: ((CGFloat) -> Void)?
    var onEnd: ((Bool) -> Void)?
    var context: (() -> ReaderTapContext?)?
    private var contactBegan = false
    private var contactContext: ReaderTapContext?
    private var dragging: ReaderPageDirection?
    private var fallbackDirection: ReaderPageDirection?
    private(set) var recognizer: UIPanGestureRecognizer!
    var isEnabled: Bool {
        get { recognizer.isEnabled }
        set {
            guard recognizer.isEnabled != newValue else { return }
            if !newValue { cancel() }
            recognizer.isEnabled = newValue
        }
    }
    init(view: UIView, blocked: @escaping () -> Bool, onTurn: @escaping (ReaderPageDirection) -> Void, prioritizesScrollViewPans: Bool = false) {
        self.view = view; self.blocked = blocked; self.onTurn = onTurn
        self.prioritizesScrollViewPans = prioritizesScrollViewPans
        super.init()
        recognizer = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
        recognizer.minimumNumberOfTouches = 1; recognizer.maximumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = false; recognizer.delegate = self
        view.addGestureRecognizer(recognizer)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !blocked(), !UIAccessibility.isVoiceOverRunning, let view else { return false }
        var touched = touch.view
        while let current = touched, current !== view {
            if current is UIControl { return false }
            touched = current.superview
        }
        if ReaderEdgeTapHandler.isLink(at: touch.location(in: view), in: view) { return false }
        return true
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !blocked(), let pan = gestureRecognizer as? UIPanGestureRecognizer, let view else { return false }
        let velocity = pan.velocity(in: view)
        return abs(velocity.x) > abs(velocity.y) * 1.4
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard prioritizesScrollViewPans, gestureRecognizer === recognizer, let view,
              let scroll = other.view as? UIScrollView, scroll === view || scroll.isDescendant(of: view) else { return false }
        // Framework-created scroll views may change after layout. A public
        // dynamic failure rule keeps their delegates and zoom behavior intact.
        return other === scroll.panGestureRecognizer
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard prioritizesScrollViewPans, let view, let owner = other.view,
              owner === view || owner.isDescendant(of: view) else { return false }
        if let tap = other as? UITapGestureRecognizer { return tap.numberOfTapsRequired > 1 }
        return other is UILongPressGestureRecognizer
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard prioritizesScrollViewPans, let view, let owner = other.view,
              owner === view || owner.isDescendant(of: view) else { return false }
        return other is UIPinchGestureRecognizer
    }
    @objc private func handle(_ pan: UIPanGestureRecognizer) {
        complete(state: pan.state, translation: pan.translation(in: view), velocity: pan.velocity(in: view))
    }
    func complete(state: UIGestureRecognizer.State, translation: CGPoint, velocity: CGPoint = .zero) {
        if state == .began {
            guard recognizer.isEnabled, !blocked() else { return }
            contactBegan = true
            contactContext = context?()
            let direction: ReaderPageDirection = (translation.x == 0 ? velocity.x : translation.x) < 0 ? .next : .previous
            if onBegin?(direction) == true {
                dragging = direction; fallbackDirection = nil; onChange?(translation.x)
            } else {
                dragging = nil; fallbackDirection = direction
            }
            return
        }
        if contactBegan, let context, contactContext != context() { cancel(); return }
        if let direction = dragging {
            guard recognizer.isEnabled, !blocked() else { cancel(); return }
            onChange?(translation.x)
            if state == .changed { return }
            guard state == .ended || state == .cancelled || state == .failed else { return }
            let sign: CGFloat = direction == .next ? -1 : 1
            let distance = translation.x * sign, speed = velocity.x * sign
            let width = max(1, view?.bounds.width ?? 1)
            // A reversal at release returns to the source even after a long drag.
            let commit = PageTurnDecision.shouldCommit(distance: Double(distance), width: Double(width),
                                                       velocity: Double(speed), ended: state == .ended)
            dragging = nil; contactBegan = false; contactContext = nil; onEnd?(commit)
            return
        }
        guard state == .ended || state == .cancelled || state == .failed else { return }
        let eligible = onBegin == nil || (contactBegan && fallbackDirection != nil)
        let direction = fallbackDirection ?? (translation.x < 0 ? .next : .previous)
        contactBegan = false; contactContext = nil; fallbackDirection = nil
        guard eligible, state == .ended, recognizer.isEnabled, !blocked(),
              abs(translation.x) > abs(translation.y) * 1.4 else { return }
        let sign: CGFloat = direction == .next ? -1 : 1
        let distance = translation.x * sign, speed = velocity.x * sign
        let width = max(1, view?.bounds.width ?? 1)
        guard PageTurnDecision.shouldCommit(distance: Double(distance), width: Double(width),
                                            velocity: Double(speed), ended: true) else { return }
        onTurn(direction)
    }
    func cancel() {
        let wasDragging = dragging != nil
        dragging = nil; fallbackDirection = nil; contactBegan = false; contactContext = nil
        if wasDragging { onEnd?(false) }
    }
    func validateContext() {
        if contactBegan, let context, contactContext != context() { cancel() }
    }
    func invalidate() { cancel(); if let recognizer { view?.removeGestureRecognizer(recognizer) }; view = nil }
}

/// The one real native reader stays mounted. A synchronous opaque cover protects
/// asynchronous layout; only disposable snapshots move during the transition.
@MainActor final class ReaderPageCurlTransition {
    private var controller: UIPageViewController?
    private var cover: UIView?
    private var source: UIView?
    private var animator: UIViewPropertyAnimator?
    private var completion: ((Bool) -> Void)?
    private var generation = 0
    private var reduceMotionObserver: NSObjectProtocol?
    private var dragDirection: ReaderPageDirection?
    private var destination: UIView?
    var isInteractive: Bool { dragDirection != nil }
    var isActive: Bool { cover != nil || controller != nil }

    init() {
        reduceMotionObserver = NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard UIAccessibility.isReduceMotionEnabled, let self else { return }
                if self.isInteractive, self.completion == nil { self.cancel() }
                else if let animator = self.animator { animator.stopAnimation(false); animator.finishAnimation(at: .end) }
                else if self.completion != nil { self.finish(true) }
                // A cover waiting for asynchronous restoration must stay in place.
            }
        }
    }
    deinit { if let reduceMotionObserver { NotificationCenter.default.removeObserver(reduceMotionObserver) } }

    func snapshot(from view: UIView) -> UIView? {
        guard view.window != nil, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        return view.snapshotView(afterScreenUpdates: false)
    }

    /// Render an unmounted, bounded local page without changing the live reader.
    static func renderedPage(_ view: UITextView, paper: UIColor) -> UIView {
        view.layoutIfNeeded()
        let manager = view.layoutManager
        manager.ensureLayout(for: view.textContainer)
        let origin = CGPoint(x: view.textContainerInset.left - view.contentOffset.x,
                             y: view.textContainerInset.top - view.contentOffset.y)
        let visible = view.bounds.offsetBy(dx: -view.textContainerInset.left, dy: -view.textContainerInset.top)
        let glyphs = manager.glyphRange(forBoundingRect: visible, in: view.textContainer)
        let image = UIGraphicsImageRenderer(size: view.bounds.size).image { context in
            view.traitCollection.performAsCurrent {
                paper.setFill(); context.fill(CGRect(origin: .zero, size: view.bounds.size))
                // A scroll layer rendered offscreen can displace its tiled text
                // by the content offset. Draw the same TextKit glyphs directly
                // at their real viewport origin, including attachments/clipping.
                manager.drawBackground(forGlyphRange: glyphs, at: origin)
                manager.drawGlyphs(forGlyphRange: glyphs, at: origin)
                for control in view.subviews where control is UIControl {
                    context.cgContext.saveGState()
                    context.cgContext.translateBy(x: control.frame.minX - view.contentOffset.x, y: control.frame.minY - view.contentOffset.y)
                    control.layer.render(in: context.cgContext)
                    context.cgContext.restoreGState()
                }
            }
        }
        return UIImageView(image: image)
    }

    @discardableResult func beginInteractive(over view: UIView, direction: ReaderPageDirection,
                                             destination: UIView, paper: UIColor) -> Bool {
        guard !isActive, let before = snapshot(from: view) else { return false }
        protect(before, over: view, paper: paper)
        guard let cover, let source else { return false }
        dragDirection = direction; self.destination = destination
        destination.frame = cover.bounds; destination.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.insertSubview(destination, belowSubview: source)
        updateInteractive(translation: 0)
        return true
    }

    func updateInteractive(translation: CGFloat) {
        guard let direction = dragDirection, let cover, let source, animator == nil else { return }
        let sign: CGFloat = direction == .next ? -1 : 1
        let distance = min(cover.bounds.width, max(0, translation * sign)) * sign
        source.transform = CGAffineTransform(translationX: distance, y: 0)
        destination?.transform = CGAffineTransform(translationX: distance - sign * cover.bounds.width, y: 0)
    }

    func returnInteractive(completion: @escaping () -> Void) {
        guard isInteractive, let source else { completion(); return }
        self.completion = { _ in completion() }
        let sign: CGFloat = dragDirection == .next ? -1 : 1
        let width = cover?.bounds.width ?? 0
        let motion = UIViewPropertyAnimator(duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18, curve: .easeOut) {
            source.transform = .identity
            self.destination?.transform = CGAffineTransform(translationX: -sign * width, y: 0)
        }
        generation += 1; let token = generation; animator = motion
        motion.addCompletion { [weak self] _ in
            guard let self, self.generation == token else { return }; self.finish(false)
        }
        motion.startAnimation()
    }

    func protect(_ snapshot: UIView?, over view: UIView, paper: UIColor) {
        guard let snapshot, let container = view.superview else { return }
        cancel()
        let shield = UIView(frame: container.convert(view.bounds, from: view))
        shield.backgroundColor = paper; shield.isOpaque = true; shield.clipsToBounds = true
        shield.isUserInteractionEnabled = false; shield.accessibilityElementsHidden = true
        shield.accessibilityIdentifier = "reader-page-transition-cover"
        let page = UIView(frame: shield.bounds); page.backgroundColor = paper; page.isOpaque = true
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        snapshot.frame = page.bounds; snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        page.addSubview(snapshot); shield.addSubview(page); container.addSubview(shield)
        cover = shield; source = page
    }

    func animate(from before: UIView?, over view: UIView, direction: ReaderPageDirection,
                 paper: UIColor, style: ReaderPageAnimation = .slide, completion: @escaping (Bool) -> Void) {
        if cover == nil { protect(before, over: view, paper: paper) }
        self.completion = completion
        if isInteractive, let cover, let source {
            // The real destination has now settled. Keep both temporary pages
            // moving from their held positions, then reveal the mounted reader.
            let distance = cover.bounds.width * (direction == .next ? -1 : 1)
            let remaining = 1 - min(1, abs(source.transform.tx) / max(1, cover.bounds.width))
            let motion = UIViewPropertyAnimator(duration: UIAccessibility.isReduceMotionEnabled ? 0 : max(0.06, 0.20 * remaining), curve: .easeOut) {
                source.transform = CGAffineTransform(translationX: distance, y: 0)
                self.destination?.transform = .identity
            }
            generation += 1; let token = generation; animator = motion
            motion.addCompletion { [weak self] position in
                guard let self, self.generation == token else { return }; self.finish(position == .end)
            }
            motion.startAnimation(); return
        }
        guard let before, let cover, !UIAccessibility.isReduceMotionEnabled, style != .none,
              view.window != nil else { finish(true); return }
        generation += 1; let token = generation
        if style == .slide {
            guard let source else { finish(true); return }
            // Reveal the settled live page underneath one moving paper snapshot.
            // No second snapshot/afterScreenUpdates barrier or new controller is
            // needed on the normal turn path. The native hit-test surface stays put.
            view.layoutIfNeeded(); cover.backgroundColor = .clear; cover.isOpaque = false
            let distance = cover.bounds.width * (direction == .next ? 1 : -1)
            let motion = UIViewPropertyAnimator(duration: 0.20, curve: .easeOut) {
                source.transform = CGAffineTransform(translationX: -distance, y: 0)
            }
            animator = motion
            motion.addCompletion { [weak self] position in
                guard let self, self.generation == token else { return }
                self.finish(position == .end)
            }
            motion.startAnimation()
            return
        }
        guard let after = view.snapshotView(afterScreenUpdates: true) else { finish(true); return }
        guard let owner = Self.owner(of: view), let container = view.superview else { finish(true); return }
        let source = UIViewController(), destination = UIViewController()
        for (page, snapshot) in [(source, before), (destination, after)] {
            page.view.backgroundColor = paper
            page.view.frame = CGRect(origin: .zero, size: view.bounds.size)
            snapshot.frame = page.view.bounds; snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            page.view.addSubview(snapshot); page.view.accessibilityElementsHidden = true
        }
        let pager = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
            options: [.spineLocation: UIPageViewController.SpineLocation.min.rawValue])
        pager.isDoubleSided = false; pager.view.backgroundColor = paper
        pager.view.isUserInteractionEnabled = false; pager.view.accessibilityElementsHidden = true
        pager.view.frame = container.convert(view.bounds, from: view)
        owner.addChild(pager); container.addSubview(pager.view); pager.didMove(toParent: owner)
        pager.setViewControllers([source], direction: .forward, animated: false)
        pager.view.layoutIfNeeded(); controller = pager
        pager.setViewControllers([destination], direction: direction == .next ? .forward : .reverse, animated: true) { [weak self] finished in
            guard let self, self.generation == token else { return }; self.finish(finished)
        }
    }

    func cancel() { generation += 1; animator?.stopAnimation(true); finish(false) }
    private func finish(_ completed: Bool) {
        let callback = completion; completion = nil; animator = nil
        let pager = controller; controller = nil
        pager?.willMove(toParent: nil); pager?.view.removeFromSuperview(); pager?.removeFromParent()
        cover?.removeFromSuperview(); cover = nil; source = nil; destination = nil; dragDirection = nil
        callback?(completed)
    }
    private static func owner(of view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController { return controller }; responder = current.next
        }
        return nil
    }
}

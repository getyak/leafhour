import AppKit
import SwiftUI

/// A turn owns only the pixels of the two visible sheets. The new page is
/// already live, selectable and saved before the first display-link tick.
@MainActor final class DesktopPaperTurn {
    weak var overlay: LeafView?
    private var revision = 0
    private var from: CGImage?
    private var direction = 1
    private var spread = false

    func cancel() {
        revision += 1
        from = nil
        overlay?.stop()
    }

    func prepare(direction: Int, spread: Bool) {
        let interrupted = overlay?.running == true || from != nil
        cancel()
        guard !interrupted else { return }
        self.direction = direction
        self.spread = spread
        from = overlay?.snapshot()
    }

    func reveal() {
        guard from != nil else { return }
        let ticket = revision
        DispatchQueue.main.async { [weak self] in
            guard let self, ticket == self.revision, let previous = self.from else { return }
            self.from = nil
            guard let view = self.overlay, let current = view.snapshot(),
                  previous.width == current.width, previous.height == current.height else { return }
            view.start(first: self.direction == 1 ? previous : current,
                       second: self.direction == 1 ? current : previous,
                       reverse: self.direction < 0, spread: self.spread)
        }
    }

    final class LeafView: NSView {
        private var link: CADisplayLink?
        private var began: CFTimeInterval = 0
        private var reverse = false
        private var spread = false
        private var first: CGImage?
        private var second: CGImage?
        var running: Bool { link != nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { stop() }
            super.viewWillMove(toWindow: newWindow)
        }

        func snapshot() -> CGImage? {
            guard let window, let host = window.contentView, window.isVisible,
                  bounds.width > 0, bounds.height > 0 else { return nil }
            host.layoutSubtreeIfNeeded()
            let rect = convert(bounds, to: host)
            // Avoid two full-resolution bitmaps on oversized external displays.
            guard rect.width * rect.height * pow(window.backingScaleFactor, 2) <= 10_000_000,
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
            host.cacheDisplay(in: rect, to: bitmap)
            return bitmap.cgImage
        }

        private let surface = CALayer()
        private let under = CALayer()
        private let leaf = CALayer()
        private let edgeShadow = CAGradientLayer()
        private let fold = CALayer()
        private let glint = CAGradientLayer()
        private var strips: [CALayer] = []
        private var front = true

        private func withoutActions(_ body: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            body()
            CATransaction.commit()
        }

        func start(first: CGImage, second: CGImage, reverse: Bool, spread: Bool) {
            guard let layer else { return }
            self.first = first
            self.second = second
            self.reverse = reverse
            self.spread = spread
            withoutActions {
                surface.frame = bounds
                surface.masksToBounds = true
                layer.addSublayer(surface)
                for item in [under, leaf, edgeShadow, fold] { surface.addSublayer(item) }
                under.contents = second
                under.frame = bounds
                leaf.contents = first
                edgeShadow.colors = [CGColor(gray: 0, alpha: 0.25), CGColor(gray: 0, alpha: 0)]
                fold.addSublayer(glint)
                glint.colors = [CGColor(gray: 0, alpha: 0.14), CGColor(gray: 1, alpha: 0.09),
                               CGColor(gray: 0, alpha: 0.28)]
                glint.startPoint = CGPoint(x: 0, y: 0.5)
                glint.endPoint = CGPoint(x: 1, y: 0.5)
                fold.isHidden = spread
                if spread {
                    leaf.frame = CGRect(x: 0, y: 0, width: bounds.midX, height: bounds.height)
                    leaf.contentsRect = CGRect(x: 0, y: 0, width: 0.5, height: 1)
                    // All strips share two textures. Cropping a fresh bitmap
                    // per strip per frame stalls AppKit on Retina displays.
                    for _ in 0..<48 {
                        let part = CALayer()
                        part.anchorPoint = .zero
                        let tint = CALayer()
                        tint.backgroundColor = CGColor(gray: 0, alpha: 1)
                        part.addSublayer(tint)
                        strips.append(part)
                        surface.addSublayer(part)
                    }
                } else {
                    fold.contents = first
                    fold.contentsRect = CGRect(x: 0.99, y: 0, width: 0.002, height: 1)
                }
                front = reverse
                paint(reverse ? 1 : 0)
            }
            began = CACurrentMediaTime()
            let timer = displayLink(target: self, selector: #selector(tick))
            link = timer
            timer.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            link = nil
            first = nil
            second = nil
            withoutActions {
                surface.removeFromSuperlayer()
                for part in strips { part.removeFromSuperlayer() }
                strips.removeAll()
                under.contents = nil
                leaf.contents = nil
                fold.contents = nil
            }
        }

        @objc private func tick() {
            let t = CGFloat((CACurrentMediaTime() - began) / (spread ? 0.34 : 0.29))
            guard t < 1 else { stop(); return }
            let fraction = t * t * (3 - 2 * t)
            withoutActions { paint(reverse ? 1 - fraction : fraction) }
        }

        private func shade(edge: CGFloat, sign: CGFloat, lift: CGFloat) {
            let extent = 54 * lift
            edgeShadow.frame = CGRect(x: sign > 0 ? edge : edge - extent, y: 0,
                                      width: extent, height: bounds.height)
            edgeShadow.startPoint = CGPoint(x: sign > 0 ? 0 : 1, y: 0.5)
            edgeShadow.endPoint = CGPoint(x: sign > 0 ? 1 : 0, y: 0.5)
            edgeShadow.opacity = Float(lift)
        }

        private func paint(_ p: CGFloat) {
            let w = bounds.width, h = bounds.height
            let lift = sin(.pi * p)
            if !spread {
                let edge = w * (1 - p)
                let width = min(edge * 0.6, w * p, 78 * lift)
                let crease = edge - width * 0.62
                leaf.frame = CGRect(x: 0, y: 0, width: crease, height: h)
                leaf.contentsRect = CGRect(x: 0, y: 0, width: crease / w, height: 1)
                fold.frame = CGRect(x: crease - width, y: 0, width: width, height: h)
                glint.frame = fold.bounds
                shade(edge: crease, sign: 1, lift: lift)
                return
            }

            let faceChanged = front != (p <= 0.5)
            front = p <= 0.5
            let sign: CGFloat = front ? 1 : -1
            let halfTurn = min(p, 1 - p) * .pi
            let count = CGFloat(strips.count)
            let unit = w / (2 * count)
            var edge = w / 2
            var rise: CGFloat = 0
            let curl = min(40, h * 0.065) * lift
            for (i, part) in strips.enumerated() {
                let u = (CGFloat(i) + 0.5) / count
                let angle = halfTurn * (1 - 0.54 * lift * cos(halfTurn) * (1 - u))
                let width = unit * cos(angle)
                if faceChanged {
                    let src = front ? count + CGFloat(i) : count - 1 - CGFloat(i)
                    part.contents = front ? first : second
                    part.contentsRect = CGRect(x: src / (2 * count), y: 0, width: 0.5 / count, height: 1)
                    part.bounds = CGRect(x: 0, y: 0, width: unit, height: h)
                    part.sublayers?.first?.frame = part.bounds
                }
                let low = curl * pow(CGFloat(i) / count, 4)
                let high = curl * pow(CGFloat(i + 1) / count, 4)
                part.position = CGPoint(x: front ? edge : edge - width, y: (front ? low : high) - rise / 2)
                part.setAffineTransform(CGAffineTransform(a: (width + 0.35) / unit, b: sign * (high - low) / unit,
                                                           c: 0, d: 1 + rise / h, tx: 0, ty: 0))
                part.sublayers?.first?.opacity = Float(lift * (0.02 + 0.14 * pow(u, 3)))
                rise += unit * sin(angle) * 0.045
                edge += sign * width
            }
            shade(edge: edge, sign: sign, lift: lift)
        }
    }
}

struct DesktopPaperOverlay: NSViewRepresentable {
    let turn: DesktopPaperTurn
    func makeNSView(context: Context) -> DesktopPaperTurn.LeafView {
        let view = DesktopPaperTurn.LeafView()
        view.wantsLayer = true
        turn.overlay = view
        return view
    }
    func updateNSView(_ view: DesktopPaperTurn.LeafView, context: Context) { turn.overlay = view }
    static func dismantleNSView(_ view: DesktopPaperTurn.LeafView, coordinator: ()) { view.stop() }
}

import AppKit
import QuartzCore
import SwiftUI

/// The shelf's featured cover sits in a small, pointer-lit display rendered by Core Animation.
struct DesktopBookStage: View {
    let entry: ShelfEntry
    let cover: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointer: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let center = UnitPoint(x: 0.51 + (pointer?.x ?? 0) * 0.16, y: 0.32 + (pointer?.y ?? 0) * 0.18)
            ZStack {
                RadialGradient(colors: [Color(hex: 0xceb273).opacity(0.55), Color(hex: 0x8d8759).opacity(0.16), .clear],
                               center: center, startRadius: 12, endRadius: min(size.width * 0.63, size.height * 1.2))
                displayLines
                Ellipse()
                    .fill(.black.opacity(0.44))
                    .frame(width: size.width * 0.51, height: 23)
                    .blur(radius: 11)
                    .position(x: size.width * 0.51, y: size.height * 0.87)
                BookVolume(cover: cover, title: entry.title, author: entry.author,
                           letterArtwork: entry.bundledClassic != nil, pointer: pointer, reduceMotion: reduceMotion)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard !reduceMotion else { return }
                switch phase {
                case .active(let point):
                    guard size.width > 0, size.height > 0 else { return }
                    pointer = CGPoint(x: 2 * point.x / size.width - 1, y: 2 * point.y / size.height - 1)
                case .ended:
                    withAnimation(.easeOut(duration: 0.24)) { pointer = nil }
                }
            }
        }
        .onChange(of: reduceMotion) { _, reduced in if reduced { pointer = nil } }
    }

    private var displayLines: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.50, y: size.height * 0.46)
            let orbitColor = Color(hex: 0xe9d39c)
            for radius in [0.34, 0.41] {
                let r = min(size.width, size.height) * radius
                let ring = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
                context.stroke(Path(ellipseIn: ring), with: .color(orbitColor.opacity(0.16)), lineWidth: 0.75)
            }
            let rule = Path { path in
                path.move(to: CGPoint(x: 14, y: size.height * 0.87))
                path.addLine(to: CGPoint(x: size.width - 23, y: size.height * 0.87))
            }
            context.stroke(rule, with: .color(orbitColor.opacity(0.20)), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
    }
}

private struct BookVolume: NSViewRepresentable {
    let cover: NSImage?
    let title: String
    let author: String
    let letterArtwork: Bool
    let pointer: CGPoint?
    let reduceMotion: Bool

    func makeNSView(context: Context) -> BookVolumeView { BookVolumeView() }

    func updateNSView(_ view: BookVolumeView, context: Context) {
        view.updateCover(cover, title: title, author: author, letterArtwork: letterArtwork)
        view.tilt(toward: pointer, animated: !reduceMotion)
    }
}

private final class BookVolumeView: NSView {
    private let book = CATransformLayer()
    private let front = CALayer()
    private let pages = CAGradientLayer()
    private let foot = CAGradientLayer()
    private let spine = CAGradientLayer()
    private let back = CALayer()
    private let gloss = CAGradientLayer()
    private var texture: NSImage?
    private var coverText: [String] = []
    private var lettersArtwork = false
    private var pointer: CGPoint?
    private var staged = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(book)
        [back, spine, foot, pages, front].forEach(book.addSublayer)
        front.cornerRadius = 3
        front.masksToBounds = true
        front.addSublayer(gloss)
        back.backgroundColor = NSColor(srgbRed: 0.13, green: 0.23, blue: 0.17, alpha: 1).cgColor
        back.cornerRadius = 3
        setPaper(pages)
        setPaper(foot)
        spine.colors = [NSColor.black.cgColor, NSColor(srgbRed: 0.27, green: 0.32, blue: 0.21, alpha: 1).cgColor]
        spine.startPoint = CGPoint(x: 0, y: 0.5)
        spine.endPoint = CGPoint(x: 1, y: 0.5)
        gloss.colors = [NSColor.white.withAlphaComponent(0.27).cgColor,
                        NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.21).cgColor]
        gloss.locations = [0, 0.26, 1]
        gloss.startPoint = CGPoint(x: 0, y: 0.8)
        gloss.endPoint = CGPoint(x: 1, y: 0.2)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let height = min(bounds.height * 0.74, 189)
        let width = height / 1.48
        let depth = max(17, height * 0.16)
        let center = CGPoint(x: bounds.midX, y: bounds.midY + bounds.height * 0.04)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / 520
        layer?.sublayerTransform = perspective
        book.position = center
        book.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        for face in [front, back] {
            face.bounds = book.bounds
            face.position = CGPoint(x: width / 2, y: height / 2)
        }
        front.transform = CATransform3DMakeTranslation(0, 0, depth / 2)
        back.transform = CATransform3DTranslate(CATransform3DMakeRotation(.pi, 0, 1, 0), 0, 0, depth / 2)
        gloss.frame = front.bounds
        pages.bounds = CGRect(x: 0, y: 0, width: depth, height: height - 5)
        pages.position = CGPoint(x: width - 1, y: height / 2)
        pages.transform = CATransform3DMakeRotation(.pi / 2, 0, 1, 0)
        spine.bounds = CGRect(x: 0, y: 0, width: depth, height: height)
        spine.position = CGPoint(x: 1, y: height / 2)
        spine.transform = CATransform3DMakeRotation(-.pi / 2, 0, 1, 0)
        foot.bounds = CGRect(x: 0, y: 0, width: width - 1, height: depth)
        foot.position = CGPoint(x: width / 2, y: 1)
        foot.transform = CATransform3DMakeRotation(.pi / 2, 1, 0, 0)
        foot.startPoint = CGPoint(x: 0, y: 0)
        foot.endPoint = CGPoint(x: 0, y: 1)
        CATransaction.commit()
    }

    func updateCover(_ image: NSImage?, title: String, author: String, letterArtwork: Bool) {
        guard image !== texture || coverText != [title, author] || lettersArtwork != letterArtwork else { return }
        texture = image
        coverText = [title, author]
        lettersArtwork = letterArtwork
        let artwork: NSImage
        if let image, !letterArtwork { artwork = image }
        else { artwork = typesetCover(artwork: image, title: title, author: author) }
        var rect = CGRect(origin: .zero, size: artwork.size)
        front.contents = artwork.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        front.contentsGravity = .resizeAspectFill
    }

    func tilt(toward point: CGPoint?, animated: Bool) {
        let rest = CGPoint(x: 0, y: 0)
        let next = point ?? rest
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let previous = book.presentation()?.transform
        let x = (-9 + next.y * 12) * .pi / 180
        let y = (-29 + next.x * 15) * .pi / 180
        var transform = CATransform3DMakeRotation(-0.10, 0, 0, 1)
        transform = CATransform3DRotate(transform, y, 0, 1, 0)
        book.transform = CATransform3DRotate(transform, x, 1, 0, 0)
        gloss.opacity = Float(0.82 + next.x * 0.17)
        if !staged, animated {
            let arrival = CABasicAnimation(keyPath: "transform")
            arrival.fromValue = NSValue(caTransform3D: CATransform3DTranslate(book.transform, 0, -13, -34))
            arrival.duration = 0.52
            arrival.timingFunction = CAMediaTimingFunction(name: .easeOut)
            book.add(arrival, forKey: "arrival")
        } else if animated, point == nil, pointer != nil, let previous {
            let settle = CABasicAnimation(keyPath: "transform")
            settle.fromValue = NSValue(caTransform3D: previous)
            settle.duration = 0.28
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            book.add(settle, forKey: "settle")
        } else if point != nil || !animated {
            book.removeAnimation(forKey: "arrival")
            book.removeAnimation(forKey: "settle")
        }
        staged = true
        pointer = point
        CATransaction.commit()
    }

    private func setPaper(_ face: CAGradientLayer) {
        let paper = NSColor(srgbRed: 0.89, green: 0.82, blue: 0.66, alpha: 1)
        let shadow = NSColor(srgbRed: 0.65, green: 0.56, blue: 0.38, alpha: 1)
        face.colors = (0..<22).map { ($0 % 3 == 0 ? shadow : paper).cgColor }
        face.startPoint = CGPoint(x: 0, y: 0.5)
        face.endPoint = CGPoint(x: 1, y: 0.5)
    }

    private func typesetCover(artwork: NSImage?, title: String, author: String) -> NSImage {
        let size = CGSize(width: 400, height: 592)
        return NSImage(size: size, flipped: false) { rect in
            let ink: NSColor
            if let artwork {
                artwork.draw(in: rect)
                ink = NSColor(srgbRed: 0.13, green: 0.24, blue: 0.19, alpha: 1)
            } else {
                NSColor(srgbRed: 0.19, green: 0.30, blue: 0.24, alpha: 1).setFill()
                rect.fill()
                ink = NSColor(srgbRed: 0.93, green: 0.82, blue: 0.57, alpha: 1)
                ink.withAlphaComponent(0.55).setStroke()
                let frame = NSBezierPath(rect: rect.insetBy(dx: 23, dy: 23))
                frame.lineWidth = 2
                frame.stroke()
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            let titleStyle: [NSAttributedString.Key: Any] = [
                .font: NSFont(name: "Georgia", size: artwork == nil ? 43 : 31) ?? NSFont.systemFont(ofSize: 31),
                .foregroundColor: ink, .paragraphStyle: style
            ]
            (title as NSString).draw(with: CGRect(x: 34, y: artwork == nil ? 232 : 444, width: 332, height: artwork == nil ? 246 : 108),
                                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleStyle)
            (author as NSString).draw(in: CGRect(x: 35, y: artwork == nil ? 104 : 433, width: 330, height: 29),
                                      withAttributes: [.font: NSFont.systemFont(ofSize: 19), .foregroundColor: ink])
            return true
        }
    }
}

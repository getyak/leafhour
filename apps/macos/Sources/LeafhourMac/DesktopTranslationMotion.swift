
import SwiftUI

struct DesktopTranslationGutter: View {
    var tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            if reduceMotion {
                Capsule().fill(tint.opacity(0.46)).frame(height: min(18, height))
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let progress = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1.45) / 1.45
                    let length = min(33, height)
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.08), tint.opacity(0.64), tint.opacity(0.08)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(height: length)
                        .offset(y: max(0, height - length) * progress)
                }
            }
        }
        .frame(width: 2)
    }
}

struct DesktopTranslationReveal: ViewModifier {
    let animate: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opacity: Double

    init(animate: Bool) {
        self.animate = animate
        _opacity = State(initialValue: animate ? 0 : 1)
    }

    func body(content: Content) -> some View {
        content.opacity(reduceMotion || !animate ? 1 : opacity)
            .task {
                guard animate, !reduceMotion else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.22)) { opacity = 1 }
            }
    }
}

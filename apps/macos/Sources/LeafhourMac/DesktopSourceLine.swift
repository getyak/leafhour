import Foundation
import LeafhourCore
import SwiftUI

enum DesktopSourceLine {
    static let contentSpace = "LeafhourChapterContent"

    struct Request: Equatable, Sendable {
        let navigationID: UUID
        let anchor: ReadingAnchor
        var followIfOffscreen = false
        var translatedUTF16Offset: Int?
    }

    struct Position: Equatable, Sendable {
        let request: Request
        let y: CGFloat
    }

    struct Reflow: Equatable {
        let id = UUID()
        let delta: CGFloat
    }

    struct LinePosition: PreferenceKey {
        static var defaultValue: Position? { nil }
        static func reduce(value: inout Position?, nextValue: () -> Position?) {
            value = nextValue() ?? value
        }
    }
}

@available(macOS 15, *)
struct DesktopSourceLineScroller: ViewModifier {
    let request: DesktopSourceLine.Request?
    var reflow: DesktopSourceLine.Reflow?
    let didRestore: (DesktopSourceLine.Request) -> Void
    @State private var scrollPosition = ScrollPosition()
    @State private var visibleRect = CGRect.zero

    func body(content: Content) -> some View {
        content.scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in visibleRect = rect }
            .onChange(of: reflow) { _, reflow in
                guard let reflow else { return }
                scrollPosition.scrollTo(y: max(0, visibleRect.minY + reflow.delta))
            }
            .onPreferenceChange(DesktopSourceLine.LinePosition.self) { position in
                guard let position, position.request == request, position.y.isFinite else { return }
                let lineInView = position.y >= visibleRect.minY + 22 && position.y <= visibleRect.maxY - 55
                if !position.request.followIfOffscreen || !lineInView {
                    scrollPosition.scrollTo(y: max(0, position.y - 28))
                }
                didRestore(position.request)
            }
    }
}

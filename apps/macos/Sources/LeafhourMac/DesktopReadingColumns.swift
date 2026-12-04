import LeafhourCore
import SwiftUI

struct DesktopReadingSpread: Identifiable {
    struct ID: Hashable { let firstPassageID: String }

    let passages: ArraySlice<Passage>
    var id: ID { ID(firstPassageID: passages[passages.startIndex].id) }

    static func chapter(_ passages: ArraySlice<Passage>) -> [Self] {
        var spreads: [Self] = []
        var start = passages.startIndex
        func appendProse(through end: Int) {
            // Bounded groups let the surrounding lazy stack defer text layout.
            // Keep a single trailing paragraph with the preceding group.
            while end - start > 7 {
                let next = start + 6
                spreads.append(Self(passages: passages[start..<next]))
                start = next
            }
            if start < end {
                spreads.append(Self(passages: passages[start..<end]))
            }
        }
        for index in passages.indices where passages[index].heading || passages[index].resourcePath != nil {
            appendProse(through: index)
            spreads.append(Self(passages: passages[index...index]))
            start = index + 1
        }
        appendProse(through: passages.endIndex)
        return spreads
    }
}

/// Preserves passage order down the left column, then down the right.
struct DesktopReadingSpreadLayout: Layout {
    let spacing: CGFloat
    let heightLimit: CGFloat

    private struct Placement {
        let origin: CGPoint
        let width: CGFloat
    }

    static func split(heights: [CGFloat], spacing: CGFloat) -> Int {
        guard heights.count > 1 else { return heights.count }
        let weights = heights.map { $0 + spacing }
        let total = weights.reduce(0, +)
        var left: CGFloat = 0
        var best = (index: 1, imbalance: CGFloat.infinity)
        for index in 1..<weights.count {
            left += weights[index - 1]
            let imbalance = abs(total - 2 * left)
            if imbalance <= best.imbalance { best = (index, imbalance) }
        }
        return best.index
    }

    static func rows(heights: [CGFloat], spacing: CGFloat, heightLimit: CGFloat) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        while start < heights.count {
            var end = start + 1
            while end < heights.count {
                let proposed = Array(heights[start...end])
                let split = split(heights: proposed, spacing: spacing)
                let height = max(columnHeight(proposed.prefix(split), spacing: spacing),
                                 columnHeight(proposed.dropFirst(split), spacing: spacing))
                guard height <= heightLimit else { break }
                end += 1
            }
            result.append(start..<end)
            start = end
        }
        return result
    }

    private static func columnHeight(_ heights: ArraySlice<CGFloat>, spacing: CGFloat) -> CGFloat {
        heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * spacing
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (placements: [Placement], height: CGFloat) {
        let columnWidth = DesktopTranslationViewport.columnWidth(width)
        let proposal = ProposedViewSize(width: columnWidth, height: nil)
        let heights = subviews.map { $0.sizeThatFits(proposal).height }
        var placements: [Placement] = []
        var top: CGFloat = 0
        for row in Self.rows(heights: heights, spacing: spacing, heightLimit: heightLimit) {
            if row.count == 1 {
                // A long paragraph stays selectable as one passage and gets the full row.
                placements.append(.init(origin: CGPoint(x: 0, y: top), width: width))
                let height = subviews[row.lowerBound].sizeThatFits(.init(width: width, height: nil)).height
                top += height + spacing
                continue
            }

            let split = row.lowerBound + Self.split(heights: Array(heights[row]), spacing: spacing)
            var y = top
            for index in row {
                if index == split { y = top }
                let x = index < split ? 0 : columnWidth + DesktopTranslationViewport.columnGap
                placements.append(.init(origin: CGPoint(x: x, y: y), width: columnWidth))
                y += heights[index] + spacing
            }
            top += max(Self.columnHeight(heights[row.lowerBound..<split], spacing: spacing),
                       Self.columnHeight(heights[split..<row.upperBound], spacing: spacing)) + spacing
        }
        return (placements, max(0, top - spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 1000
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arranged = arrange(width: bounds.width, subviews: subviews)
        for (view, placement) in zip(subviews, arranged.placements) {
            view.place(at: CGPoint(x: bounds.minX + placement.origin.x, y: bounds.minY + placement.origin.y),
                       anchor: .topLeading, proposal: .init(width: placement.width, height: nil))
        }
    }
}
